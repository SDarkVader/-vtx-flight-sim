"""Offline checks for real Harpie, Ricochet, and the native control handoff.

Pass --game, --runtime and --output as in placement_backend.py. The default
checks the manual starts and guided tours separately. --only mission exercises
all five presets, a mesh roof and pilot transfers without any guided tour.
"""
import argparse
import asyncio
import json
import math
import os
from pathlib import Path
import sys
import time
from types import SimpleNamespace
from uuid import uuid4


def run_tour(family, world, seconds, site="cirque"):
    from coastal_tours import CoastalTour

    before = time.perf_counter()
    tour = CoastalTour(family, world, site)
    start = time.perf_counter()
    initial = tour.view()
    truth = initial["rendering_truth"]
    if family == "harpie":
        assert truth["velocity_enu_m_s"] == [0., 0., 0.]
        assert initial["harpie"]["contact"]["grounded"]
        assert len(truth["joint_rad"]) == 19
        assert math.dist(initial["departure"], truth["position_enu_m"][:2]) < .001
    else:
        boat = initial["boat"]
        assert boat["id"] == "ricochet-marina" and boat["dockedAt"] is None
        assert initial["boat_model"]["geometry_sha256"] == boat["configuration"]["geometry_sha256"]
        assert boat["profile_id"] == "rc01-planing-3pt-v1"
    moved = 0.
    pose = truth["body_poses"]["airframe"]["position"]
    gates = []
    for tick in range(1, 5*seconds + 1):
        tour.step(.2)
        current = tour.view()
        frame = current["rendering_truth"]
        assert current["active"] and not current["paused"], (site, tick, current.get("harpie", {}).get("outcome"))
        assert current["run_id"] == initial["run_id"] and current["vehicle_family"] == family
        assert math.isclose(frame["t_s"], tick*.2, abs_tol=1e-7)
        assert frame["provenance"] == truth["provenance"]
        location = frame["body_poses"]["airframe"]["position"]
        moved += math.dist(location, pose)
        pose = location
        if family == "ricochet":
            assert not current["boat"]["crashed"] and not current["boat"]["capsized"]
            assert current["boat"]["position"][1] < -1000
            if not gates or gates[-1] != tour.actor.gate:
                gates.append(tour.actor.gate)
        else:
            assert location[1] > 400
            if tick >= 25:
                assert current["harpie"]["release"] and not current["harpie"]["contact"]["terrain_contact"]
        if family == "harpie" and tick % 50 == 0:
            print(site, tick / 5, location[2], current["observation"]["gnss_velocity_mps"][2],
                  current["observation"].get("fuel_kg"), current["tour_controls"]["throttle"], flush=True)
        current.pop("boat_model", None)
        json.dumps(current, allow_nan=False)
    if family == "harpie":
        assert moved > (seconds-10)*40
        assert abs(current["observation"]["gnss_velocity_mps"][2]) < 2., (
            site, seconds, current["observation"]["gnss_velocity_mps"], current["harpie"]["propulsion"])
        assert not current["harpie"]["launch_assist"]
    elif seconds >= 264:
        assert gates[:12] == list(range(10)) + [0, 1] and moved > 1000
        assert tour.actor.craft.max_impact_n == 0.
    tour.step(0., {})
    held = tour.view()
    assert tour.manual and held["rendering_truth"] == frame
    assert current["tour_controls"] == held["tour_controls"]
    try:
        tour.step(.01, {"throttle": 1.1})
    except ValueError:
        pass
    else:
        raise AssertionError("Invalid throttle accepted")
    assert tour.view()["rendering_truth"] == frame
    patch = {"throttle": .4, "roll": -.17} if family == "harpie" else {"rudder_deg": -20., "throttle": .6}
    tour.step(.12, patch)
    tour.step(.12, {})
    after = tour.view()
    assert after["active"] and after["run_id"] == initial["run_id"]
    assert after["tour_controls"] == held["tour_controls"] | patch
    assert math.isclose(after["rendering_truth"]["t_s"], seconds+.24, abs_tol=1e-7)
    tour.step(.6)
    assert not tour.manual and tour.view()["active"]
    result = dict(family=family, site=site if family == "harpie" else "marina", duration_s=seconds,
                  gates=gates, travel_m=moved, start=truth["body_poses"]["airframe"], end=pose,
                  preparation_s=start-before, elapsed_s=time.perf_counter()-start,
                  release=current.get("harpie", {}).get("release"), provenance=truth["provenance"])
    print(json.dumps(result), flush=True)
    return result


async def mission(world, root, position=False):
    from fastapi import FastAPI, HTTPException
    from vtx import harpie_live as h
    import harpie_mission as module

    lab = SimpleNamespace(active=False, recovery_blocked=False, world=world)
    if position:
        from vtx.player_position import Positions
        lab.positions = Positions(root / "positions")
    native = SimpleNamespace(app=FastAPI(), get_lab=lambda: lab, harpie_session=h.HarpieSession(lambda: root))
    module.install(native)
    routes = {r.path.split("/")[-1]: r.endpoint for r in native.app.routes if r.path.startswith("/api/harpie")}
    assert module.observe(native) is None
    selected = await routes["select"]()
    assert selected["stage"] == "ready" and selected["harpie"]["contact"]["grounded"]
    assert {p["id"] for p in selected["release_sites"]} == {"tower", "cirque", "north", "east", "rim"}
    for xy in ([640., -1290.], [1.e6, 0.], [236.94, 2769.27]):
        try:
            await routes["place"](module.Placement(departure=xy, departure_heading_deg=90.))
        except HTTPException as error:
            assert error.status_code == 409 and native.harpie_session.stage == "ready"
        else:
            raise AssertionError("Invalid launch site accepted")
    starts = selected["release_sites"] + [
        dict(id="custom", departure=[-110., 2442.], departure_heading_deg=57.25)
    ]
    receipts = []
    for site in starts:
        if receipts:
            await routes["select"]()
        ready = await routes["place"](module.Placement(
            departure=site["departure"], departure_heading_deg=site["departure_heading_deg"]))
        assert ready["departure"] == site["departure"] and ready["harpie"]["contact"]["grounded"]
        assert ready["departure_heading_deg"] == site["departure_heading_deg"]
        # Check opt-in and the next default start on the same survey session.
        recording = not position or site["id"] in ("cirque", "east")
        options = {"engineering_recording": True} if position and recording else {}
        state = await routes["start"](module.Start(authority="manual", **options))
        assert state["recording_optional"] is position
        assert state["recording_mode"] == ("engineering" if recording else "off")
        session = native.harpie_session
        label = site["id"]
        receipt = await manual_start(native, routes, state, label)
        await transfer_control(native, routes, state)
        rid = state["run_id"]
        flight = root / "evidence" / "harpie-flights" / rid
        receipt["recording_mode"] = state["recording_mode"]
        if recording:
            metadata = json.loads((flight / "metadata.json").read_bytes())
            assert metadata["initial_speed_mps"] == 0. and metadata["proof"]["launch_site"]["id"] == label
            assert metadata["authority"] == "manual" and "assist" not in metadata["flight_control"]
            assert (flight / "events.jsonl").stat().st_size > 0
        else:
            assert not flight.exists()
        assert not session.engaged
        receipts.append(receipt)
        print("PASS manual start, input and transfers", json.dumps(receipt), flush=True)
    (root / "harpie_manual.json").write_text(json.dumps(receipts, indent=2, allow_nan=False), encoding="utf-8")


async def manual_start(native, routes, state, label):
    from vtx import harpie_live as h
    import harpie_mission as module

    session = native.harpie_session
    sim = session.simulator
    rid = state["run_id"]
    assert state["authority"] == "manual" and state["harpie"]["contact"]["grounded"]
    assert state["rendering_truth"]["velocity_enu_m_s"] == [0., 0., 0.]
    assert not state["harpie"]["launch_assist"] and state["harpie"]["launch_phase"] == "pilot"
    assert state["harpie"]["controls"]["throttle"] == 0.
    initial = state["rendering_truth"]["position_enu_m"]
    assert math.dist(initial[:2], state["departure"]) < 1.e-7
    expected = dict(throttle=0., pitch=0., roll=0., yaw=0., posture="standing")
    receipt = dict(site=label, run_id=rid, initial=initial, heading=state["departure_heading_deg"],
                   max_drift_m=0., frames=0, idle_throttle=0.)
    # Observe every command actually entering the unmodified MuJoCo step.
    # A heartbeat only renews the pilot lease. It contains no control values.
    original = sim.step

    def measured(command):
        assert command.phase == "manual"
        assert command.throttles and set(command.throttles.values()) == {0.}
        assert all(v == 0. for table in (command.tvc_pitch_rad, command.tvc_yaw_rad, command.elevon_rad)
                   for v in table.values())
        assert command.posture_rad == h.POSTURE_LIBRARY_RAD["standing"]
        original(command)
        receipt["frames"] += 1
        receipt["max_drift_m"] = max(receipt["max_drift_m"], math.dist(initial[:2], sim.data.qpos[:2]))

    # Hold past the previous automatic handoff on both the tower and a custom
    # mesh roof. Exercise every other preset beyond the old launch timeout.
    seconds = 21 if label in ("tower", "custom") else 6
    sim.step = measured
    try:
        for tick in range(seconds*50):
            if tick % 5 == 0:
                sample = await routes["command"](module.Controls(
                    run_id=rid, sequence=tick//5+1, authority_revision=0))
                info = sample["harpie"]
                assert not info["launch_assist"] and info["launch_phase"] == "pilot"
                assert info["release"] is None and info["contact"]["grounded"]
                assert all(info["controls"][k] == v for k, v in expected.items())
                joints = sample["rendering_truth"]["joint_rad"]
                assert len(joints) == 19 and all(map(math.isfinite, joints.values()))
            session.advance_wall(.02)
            assert session.active and not session.paused, session.outcome
    finally:
        sim.step = original
    assert receipt["frames"] == seconds*400 and receipt["max_drift_m"] < .01, receipt
    assert session.view()["harpie"]["contact"]["grounded"]
    receipt["idle_s"] = sim.data.time
    # Roll is the first explicit input. It must leave throttle at zero.
    before = session.view()
    override = await routes["command"](module.Controls(run_id=rid, sequence=500, roll=-.1))
    assert override["rendering_truth"] == before["rendering_truth"]
    assert override["harpie"]["controls"] == before["harpie"]["controls"] | {"roll": -.1, "sequence": 500}
    session.advance_wall(.02)
    assert session.pitch_targets["dorsal_left"] < 0. < session.pitch_targets["dorsal_right"]
    assert session.active and not session.view()["harpie"]["launch_assist"]
    return receipt


async def transfer_control(native, routes, state):
    from fastapi import HTTPException
    from vtx import harpie_live as h
    import harpie_mission as module

    session = native.harpie_session
    rid = state["run_id"]
    held = session.controls.model_dump()
    switched = await routes["pause"](module.Pause(run_id=rid, paused=True, authority="colin", authority_revision=0))
    assert switched["authority_revision"] == 1 and switched["paused"]
    await routes["pause"](module.Pause(run_id=rid, paused=False, authority_revision=1))
    controls = h.Controls(run_id=rid, sequence=999)
    try:
        await routes["command"](controls)
    except HTTPException as error:
        assert error.status_code == 409
    else:
        raise AssertionError("Manual command accepted under Colin authority")
    view = module.pilot(native, dict(run_id=rid, sequence=1000, roll=.12, authority_revision=1))
    assert "rendering_truth" not in view and view["authority"] == "colin"
    assert session.controls.model_dump() == held | dict(sequence=1000, roll=.12)
    for bad, status in (({"sequence": 1000}, 409), ({"sequence": 1001, "throttle": 5.0}, 422)):
        try:
            module.pilot(native, dict(run_id=rid, **bad))
        except HTTPException as exc:
            assert exc.status_code == status
        else:
            raise AssertionError("Invalid or stale pilot input accepted")
    before = session.view()["rendering_truth"]
    paused = await routes["pause"](module.Pause(run_id=rid, paused=True, authority="manual"))
    assert paused["paused"] and paused["authority"] == "manual"
    session.advance_wall(.02)
    after = await routes["pause"](module.Pause(run_id=rid, paused=False))
    assert before == after["rendering_truth"]
    try:
        module.pilot(native, dict(run_id=rid, sequence=2000))
    except HTTPException as error:
        assert error.status_code == 409
    else:
        raise AssertionError("Colin regained authority after a paused transfer")
    await routes["command"](h.Controls(run_id=rid, sequence=2000, throttle=.45, pitch=.07, roll=.13))
    session.advance_wall(.02)
    controls = session.view()["harpie"]["controls"]
    assert controls["roll"] == .13 and controls["pitch"] == .07 and controls["throttle"] == .45
    assert not session.view()["harpie"]["launch_assist"]
    session.last_command_time -= 2.
    session.advance_wall(.02)
    assert session.paused and session.pause_reason == "control_link_expired"
    done = await routes["end"](h.RunRequest(run_id=rid))
    assert done["stage"] == "ended" and module.observe(native) is None
    await routes["leave"](h.Leave(run_id=rid))
    assert not session.engaged


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("game", "runtime", "output"):
        parser.add_argument("--"+key, type=Path, required=True)
    parser.add_argument("--quick", action="store_true")
    parser.add_argument("--only", choices=("mission", "harpie", "ricochet"))
    parser.add_argument("--position", action="store_true", help="Exercise optional recording in manual missions")
    args = parser.parse_args()
    if args.position:
        os.environ.update(VTX_RECORDING_PROFILE="compact", VTX_PLAYER_SAVE="position")
    args.output.mkdir(exist_ok=True, parents=True)
    profile = args.output.resolve() / ("coastal-" + uuid4().hex[:10])
    profile.mkdir()
    os.environ.update(VTX_DATA_ROOT=str(profile), APPDATA=str(profile), LOCALAPPDATA=str(profile))
    game = args.game.resolve(strict=True)
    sys.dont_write_bytecode = True
    sys.path[:0] = [str(args.runtime.resolve(strict=True)), str(game/"src"), str(game)]
    import proving_access
    import meridian_grade
    import harpie_visual
    harpie_visual.install()
    from vtx.world import make_world, world_fingerprint
    proving_access.register()
    meridian_grade.register_pin()
    world = make_world(meridian_grade.ENVIRONMENT)
    assert world_fingerprint(world) == meridian_grade.PIN
    print("Offline profile", profile, flush=True)
    results = []
    if args.only in (None, "mission"):
        asyncio.run(mission(world, profile, args.position))
    if args.only in (None, "harpie"):
        for site in ("tower", "cirque", "north", "east", "rim"):
            results.append(run_tour("harpie", world, 21 if args.quick else 197, site))
    if args.only in (None, "ricochet"):
        results.append(run_tour("ricochet", world, 35 if args.quick else 264))
    (profile/"result.json").write_text(json.dumps(results, indent=2, allow_nan=False), encoding="utf-8")
    print("PASS coastal tours", profile, flush=True)


if __name__ == "__main__":
    main()
