"""Offline checks for real Harpie, Ricochet, and the native control handoff.

Pass --game, --runtime and --output as in placement_backend.py. The default
checks the five launches and a complete Lantern circuit. --quick retains both
control transitions and the full tower dive and omits the long circuits.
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


async def mission(world, root):
    from fastapi import FastAPI, HTTPException
    from vtx import harpie_live as h
    import harpie_mission as module

    lab = SimpleNamespace(active=False, recovery_blocked=False, world=world)
    native = SimpleNamespace(app=FastAPI(), get_lab=lambda: lab, harpie_session=h.HarpieSession(lambda: root))
    module.install(native)
    routes = {r.path.split("/")[-1]: r.endpoint for r in native.app.routes if r.path.startswith("/api/harpie")}
    assert module.observe(native) is None
    selected = await routes["select"]()
    assert selected["stage"] == "ready" and selected["harpie"]["contact"]["grounded"]
    tower = next(row for row in selected["release_sites"] if row["id"] == "tower")
    for xy, heading in (([0., 0.], 90.), (tower["departure"], 180.)):
        try:
            await routes["place"](module.Placement(departure=xy, departure_heading_deg=heading))
        except HTTPException as error:
            assert error.status_code == 409 and native.harpie_session.stage == "ready"
        else:
            raise AssertionError("Invalid launch site accepted")
    ready = await routes["place"](module.Placement(departure=tower["departure"], departure_heading_deg=90.))
    assert ready["departure"] == tower["departure"] and ready["harpie"]["contact"]["grounded"]
    state = await routes["start"](module.Start(authority="manual"))
    rid = state["run_id"]
    assert state["authority"] == "manual" and state["harpie"]["launch_assist"]
    session = native.harpie_session
    # Record the real three-pose transition. A heartbeat must never count
    # as a pilot override. Keep commanded and physical angles separate.
    samples = []
    previous = h.POSTURE_LIBRARY_RAD["standing"]
    for sequence in range(960):
        if sequence < 500 and sequence % 2 == 0:
            samples.append(dict(session.view(), vehicle_family="harpie"))
        if sequence % 5 == 0:
            await routes["command"](module.Controls(run_id=rid, sequence=sequence, authority_revision=0))
        session.advance_wall(.02)
        assert session.active, session.outcome
        target = session.launch.last.posture_rad
        assert max(abs(previous[k] - target[k]) for k in target) <= h.POSTURE_RATE_RAD_S * .02 + 1e-8
        previous = target
        if not session.assist:
            break
    assert session.active and not session.assist
    release_s = session.launch.release["t_s"]
    assert len(samples) == 250
    for posture, at_s in (("standing", 0.), ("swan_dive", release_s + 2.),
                          ("horizontal_prone", release_s + 7.)):
        frame = min(samples, key=lambda v: abs(v["rendering_truth"]["t_s"] - at_s))
        actual = frame["rendering_truth"]["joint_rad"]
        assert frame["harpie"]["controls"]["posture"] == posture
        assert len(actual) == 19 and all(map(math.isfinite, actual.values()))
        print("MEASURED", posture, round(frame["rendering_truth"]["t_s"], 4),
              {k: round(math.degrees(v), 3) for k, v in actual.items()}, flush=True)
        if posture != "standing":
            for side in ("l", "r"):
                assert math.degrees(actual["knee_pitch_" + side]) > 5.
                assert math.degrees(actual["ankle_pitch_" + side]) > 14.
                assert math.degrees(actual["elbow_flex_" + side]) < -10.
            assert math.degrees(actual["neck_pitch"]) > 10.
    (root / "harpie_assisted.json").write_text(json.dumps(samples, allow_nan=False), encoding="utf-8")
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
    assert session.view()["harpie"]["controls"]["roll"] == .13
    session.last_command_time -= 2.
    session.advance_wall(.02)
    assert session.paused and session.pause_reason == "control_link_expired"
    done = await routes["end"](h.RunRequest(run_id=rid))
    assert done["stage"] == "ended" and module.observe(native) is None
    await routes["leave"](h.Leave(run_id=rid))
    assert not session.engaged
    metadata = json.loads((root/"evidence"/"harpie-flights"/rid/"metadata.json").read_bytes())
    assert metadata["initial_speed_mps"] == 0. and metadata["proof"]["launch_site"]["id"] == "tower"
    print("PASS assisted tower and pilot authority", before["t_s"], flush=True)
    await routes["select"]()
    state = await routes["start"]()
    rid = state["run_id"]
    for i in range(161):
        await routes["command"](h.Controls(run_id=rid, sequence=i))
        session.advance_wall(.02)
    assert session.phase() == "dive"
    previous = session.view()
    measured = previous["harpie"]["controls"]
    override = await routes["command"](h.Controls(run_id=rid, sequence=170, roll=-.1))
    assert override["rendering_truth"] == previous["rendering_truth"]
    assert override["harpie"]["controls"] == measured | {"roll": -.1, "sequence": 170}
    assert not session.assist and session.phase() == "pilot"
    session.advance_wall(.02)
    assert not session.assist and session.active
    await routes["end"](h.RunRequest(run_id=rid))
    await routes["leave"](h.Leave(run_id=rid))
    print("PASS immediate override in the dive", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("game", "runtime", "output"):
        parser.add_argument("--"+key, type=Path, required=True)
    parser.add_argument("--quick", action="store_true")
    parser.add_argument("--only", choices=("mission", "harpie", "ricochet"))
    args = parser.parse_args()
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
        asyncio.run(mission(world, profile))
    if args.only in (None, "harpie"):
        for site in ("tower", "cirque", "north", "east", "rim"):
            results.append(run_tour("harpie", world, 21 if args.quick else 197, site))
    if args.only in (None, "ricochet"):
        results.append(run_tour("ricochet", world, 35 if args.quick else 264))
    (profile/"result.json").write_text(json.dumps(results, indent=2, allow_nan=False), encoding="utf-8")
    print("PASS coastal tours", profile, flush=True)


if __name__ == "__main__":
    main()
