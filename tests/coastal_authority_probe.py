"""Offline in-process authority and direct-actuator regression. Never opens a listener.

The QA pilot is deterministic instrumentation for this test only. It cannot
connect to a user's simulator and does not demonstrate a live model flight.
"""

import argparse
import asyncio
import hashlib
import json
import math
import os
from pathlib import Path
import secrets
import sys
from uuid import uuid4


async def send(app, path, body=None, status=200, *, token=None, client=None):
    """Exercise the actual ASGI middleware and handlers without a network client."""
    headers = [(b"authorization", b"Bearer " + (token or os.environ["VTX_CLOUD_ACCESS_TOKEN"]).encode()),
               (b"content-type", b"application/json")]
    if client:
        headers.append((b"x-vtx-pilot-client", client.encode()))
    scope = dict(type="http", asgi={"version": "3.0", "spec_version": "2.4"}, http_version="1.1",
                 method="GET" if body is None else "POST", path=path, scheme="http",
                 query_string=b"", headers=headers, server=("qa.invalid", 80))
    request = dict(type="http.request", body=b"" if body is None else json.dumps(body).encode())
    response = []

    async def receive():
        nonlocal request
        if request is None:
            await asyncio.Event().wait()
        message, request = request, None
        return message

    async def collect(message):
        response.append(message)

    await app(scope, receive, collect)
    payload = b"".join(m.get("body", b"") for m in response)
    assert response[0]["status"] == status, (path, response[0]["status"], payload[:300])
    return json.loads(payload)


class Trial:
    def __init__(self, simulator, family, uid):
        self.simulator, self.family, self.uid = simulator, family, uid
        self.reviewed = False

    async def call(self, path, *args):
        return await send(self.simulator.app, path, *args)

    async def take_seat(self, name):
        before = await self.call("/api/pilot/status")
        assert before["active"] and before["run_id"] == self.uid and before["authority"] == "colin"
        request = dict(run_id=self.uid, expected_epoch=before["pilot_epoch"], pilot_id=name)
        await self.call("/api/pilot/handover", dict(request, undeclared=True), 422)
        self.seat = await self.call("/api/pilot/handover", request)
        assert self.seat["pilot_epoch"] == before["pilot_epoch"] + 1
        await self.call("/api/pilot/handover", request, 409)

    async def sample(self):
        packet = await self.call("/api/observe")
        common = {"vehicle_family", "paused", "active", "authority", "authority_revision", "control_sequence",
                  "run_id", "observation_id", "t_s", "pilot_epoch", "command"}
        if self.family == "harpie":
            sensors = {"baro_m", "fuel_kg", "gnss_velocity_mps", "airspeed_mps", "roll_pitch_heading_deg",
                       "launch_assist", "launch_phase"}
            assert set(packet["command"]) == {"pitch", "roll", "yaw", "posture", "throttle"}
            assert not packet["launch_assist"] and packet["launch_phase"] == "pilot"
            assert math.isfinite(packet["fuel_kg"]) and packet["fuel_kg"] >= 0.
        else:
            sensors = {"heading_deg", "speed_mps", "fuel_kg", "surface_limits",
                       "actuator_feedback_deg", "saturated_surfaces", "ecu_mode"}
            allowed = {"throttle", "differential_thrust", "rudder_deg", "elevator_deg", "aileron_deg",
                       "reverse_bucket", "ski_incidence_deg", "ski_differential_deg", "aft_ski_incidence_deg",
                       "ecu_assist"}
            assert packet["command"].keys() <= allowed and packet["surface_limits"].keys() <= allowed
            assert packet["actuator_feedback_deg"].keys() <= {"rudder", "aileron", "elevator", "aft_ski",
                                                               "port_ski", "stbd_ski"}
            for limits in packet["surface_limits"].values():
                assert limits.keys() <= {"min", "max", "unit", "rate_per_s", "rate_deg_s", "max_deg"}
        if self.reviewed:
            assert packet["engineering_only"] is True
            common = common | {"engineering_only"}
        assert set(packet) == common | sensors, set(packet) ^ (common | sensors)
        assert packet["active"] and not packet["paused"] and packet["vehicle_family"] == self.family
        assert packet["run_id"] == self.uid and packet["pilot_epoch"] == self.seat["pilot_epoch"]
        return packet

    def decision(self, observed, **command):
        return dict(schema=self.family+"-1", authority="colin", expected_run_id=self.uid, pilot_run_id=self.uid,
                    pilot_id=self.seat["pilot_id"], pilot_epoch=self.seat["pilot_epoch"],
                    observation_id=observed["observation_id"], reason="Offline actuator response regression",
                    **command)

    async def command(self, observed, **command):
        body = self.decision(observed, **command)
        result = await self.call("/api/action", body)
        assert result["accepted"] and result["sequence"] == observed["control_sequence"] + 1
        return body

    async def transfers(self, change, resume, revision=0):
        await self.take_seat("pre-diagnostics")
        await self.simulator.invalidate_pilot()
        self.reviewed = getattr(self.simulator, "scoped_probe", False)
        after = await self.call("/api/pilot/status")
        assert after["paused"] and after["pilot_owner"] is None and after["pilot_epoch"] > self.seat["pilot_epoch"]
        await self.take_seat("offline-a")
        await resume(revision)
        earlier = await self.sample()
        first = await self.sample()
        stale = self.decision(earlier, throttle=.1)
        await self.call("/api/action", dict(stale, expected_run_id="other"), 409)
        await self.call("/api/action", dict(stale, observation_id=-1), 409)
        await self.call("/api/action", dict(self.decision(first, throttle=.1), position_enu_m=[0, 0, 0]), 422)
        for bad in (float("nan"), float("inf"), -float("inf")):
            await self.call("/api/action", self.decision(first, throttle=bad), 422)
        applied = await self.command(first, throttle=first["command"]["throttle"])
        await self.call("/api/action", applied, 409)
        await self.call("/api/action", stale, 409)
        pending = await self.sample()
        old_seat = self.decision(pending, throttle=.1)
        if getattr(self.simulator, "scoped_probe", False):
            await self.call("/api/pilot/handover", dict(run_id=self.uid, pilot_id="offline-b",
                            expected_epoch=self.seat["pilot_epoch"]), 409)
        else:
            await self.take_seat("offline-b")
            await self.call("/api/action", old_seat, 409)
            await self.call("/api/action", self.decision(pending, throttle=.1), 409)
        renewed = await self.sample()
        assert renewed["command"] == pending["command"]
        delayed = self.decision(renewed, throttle=.1)
        # Two authority changes between polls. The same run and authority must
        # still invalidate both the old seat and every pending observation.
        await change(renewed["authority_revision"])
        await self.call("/api/action", delayed, 409)
        after = await self.call("/api/pilot/status")
        assert after["pilot_owner"] is None and after["pilot_epoch"] > renewed["pilot_epoch"]
        await self.take_seat("offline-c")
        await resume(renewed["authority_revision"]+2)
        await self.call("/api/action", self.decision(renewed, throttle=.1), 409)
        resumed = await self.sample()
        assert resumed["authority_revision"] == renewed["authority_revision"] + 2
        assert resumed["command"] == first["command"] and resumed["control_sequence"] == pending["control_sequence"]
        print("PASS", self.family, "stale observation, wrong run, epoch, takeover and resumption", flush=True)


def check_idle(session):
    pos = session.simulator.com_world_m().copy()
    session.last_command_time -= 20.
    drift = 0.
    for _ in range(1000):
        session.advance_wall(.02)
        assert session.active and not session.paused and session.simulator.contact_summary()["grounded"]
        drift = max(drift, math.dist(session.simulator.com_world_m(), pos))
    assert abs(session.simulator.data.time - 20.) < .001 and session.sequence == -1 and drift < .002
    assert not session.view()["harpie"]["launch_assist"] and session.launch.release is None
    return drift


def all_departures(world):
    from harpie_launch import prepare_grounded, sites
    from harpie_mission import SurveySession
    for weather in ("calm", "crosswind-gust", "headwind"):
        for site in sites(world):
            session = SurveySession()
            session.select(world, weather, *prepare_grounded(world, weather, site["id"]))
            from harpie_mission import Pause
            session.start("colin")
            session.pause(Pause(run_id=session.run_id, paused=False))
            peak = check_idle(session)
            print("PASS idle", weather, site["id"], "peak motion", round(peak, 6), flush=True)


def record_segment(session, frames):
    # One-way evidence for --vtx-visual-route. Never feed these frames back
    # to the pilot. Two short cuts, sampled at 25 Hz in simulated time.
    t = round(float(session.simulator.data.time), 4)
    if 20. <= t < 27. or 54. <= t < 57.:
        view = session.view()
        frames.append(dict(view, vehicle_family="harpie"))


async def harpie_orbit(trial, session, tower, initial, frames):
    """Calm-weather QA only. Use the launch brief and the instrument stream."""
    def clip(value, lo=-1., hi=1.):
        return max(lo, min(hi, value))

    def wrap(angle):
        return math.remainder(angle, 360.)

    east, north = tower["departure"]
    for a, b in zip(initial, initial[1:]):
        dt = b["t_s"] - a["t_s"]
        east += .5 * dt * (a["gnss_velocity_mps"][0] + b["gnss_velocity_mps"][0])
        north += .5 * dt * (a["gnss_velocity_mps"][1] + b["gnss_velocity_mps"][1])
    dt = .04
    obs = initial[-1]
    prev = obs["roll_pitch_heading_deg"]
    oldvel = obs["gnss_velocity_mps"]
    speed_i = alt_i = pitch_i = roll_i = bank = arc = 0.
    orbit = False
    for idx in range(3000):
        record_segment(session, frames)
        t = obs["t_s"]
        u, v, w = vel = obs["gnss_velocity_mps"]
        roll, pitch, yaw = att = obs["roll_pitch_heading_deg"]
        if idx:
            east += (oldvel[0] + u) * dt * .5
            north += (oldvel[1] + v) * dt * .5
        oldvel = vel
        p, q, r = [wrap(b - a) / dt for a, b in zip(prev, att)]
        alt = obs["baro_m"]
        speed = obs["airspeed_mps"]
        # Intercept the clockwise circuit, with heading lead and limited
        # radial correction. Bound roll angle and slew to protect lift.
        orbit |= east >= 1650.
        heading = 90.
        if orbit:
            radius = math.hypot(east - 1650., north - 1980.)
            tangent = 90. + math.degrees(math.atan2(east - 1650., north - 1980.))
            heading = tangent + clip((radius - 785.) * .105, -24., 24.) + 23.
            arc += wrap(yaw - prev[2])
        prev = att
        if obs["fuel_kg"] <= .40:
            assert .39 < obs["fuel_kg"] and arc > 360. and t > 130.
            assert abs(alt - 232.) < .5 and abs(speed - 54.) < .2
            assert session.active and not session.view()["harpie"]["launch_assist"]
            assert obs["control_sequence"] == initial[-1]["control_sequence"] + idx
            print("PASS Harpie direct circuit", dict(t_s=t, heading_travel_deg=arc, baro_m=alt,
                  airspeed_mps=speed, fuel_kg=obs["fuel_kg"], east_m=east, north_m=north,
                  commands=idx, bank_deg=roll), flush=True)
            return obs
        err = wrap(heading - yaw)
        bank += clip(1.27 * err - bank, -19 * dt, 19 * dt)
        bank = clip(bank, -42., 42.)
        turn_rate = math.degrees(9.81 / max(32., speed) * math.tan(math.radians(bank)))
        speed_err = 54. - speed
        throttle = clip(.34 + .031 * speed_err + .014 * speed_i, .29, .88)
        if .29 < throttle < .88 or (throttle == .29 and speed_err > 0):
            speed_i = clip(speed_i + dt * speed_err, -6., 18.)
        # Command a climb slope, adding incidence for the measured bank.
        # Blend out the launch attitude over the first few seconds.
        alt_i = clip(alt_i + dt * (232. - alt), -40., 40.)
        vz = clip(.29 * (232. - alt) + .04 * alt_i, -5., 6.)
        gamma = math.degrees(math.atan2(w, max(30., math.hypot(u, v))))
        slope = math.degrees(math.atan2(vz, max(speed, 30.)))
        trim = clip(7.8 * (52. / max(speed, 30.))**2 / max(math.cos(math.radians(roll)), .75), 2.5, 12.)
        goal = clip(trim + slope + 1.2 * (slope - gamma), -7., 16.5)
        goal = max(16. - (t - 30.) * 6., goal)
        pitch_i = clip(pitch_i + dt * (goal - pitch), -22., 22.)
        roll_i = clip(roll_i + dt * (bank - roll), -14., 14.)
        blend = clip((t - 30.) * .6, 0, 1)
        pitch_in = clip((.018 + .015 * blend) * (goal - pitch) - (.005 + .002 * blend) * q + .009 * pitch_i)
        roll_in = clip(.028 * (bank - roll) - .004 * p + .004 * roll_i)
        yaw_in = clip(.012 * (turn_rate - r) + (.002 * err if not orbit else .002 * bank))
        await trial.command(obs, throttle=throttle, pitch=pitch_in, roll=roll_in, yaw=yaw_in)
        session.advance_wall(.02)
        session.advance_wall(.02)
        assert session.active, session.outcome
        obs = await trial.sample()
    raise AssertionError("Fuel reserve was never reached")


async def harpie(simulator, orbit=False, *, handoff_only=False, options=None, authority="colin"):
    async def operator(path, *args):
        return await send(simulator.app, "/api/harpie/" + path, *args)

    session = simulator.harpie_session
    choice = await operator("select", {})
    tower = next(site for site in choice["release_sites"] if site["id"] == "tower")
    await operator("place", dict(departure=tower["departure"], departure_heading_deg=tower["departure_heading_deg"]))
    v = await operator("start", dict(authority=authority, **(options or {})))
    if options is not None:
        check_mode(v, options)
    uid = v["run_id"]
    trial = Trial(simulator, "harpie", uid)
    assert v["harpie"]["contact"]["grounded"] and not v["harpie"]["launch_assist"]
    assert v["paused"] == (authority == "colin")
    if authority == "manual":
        session.advance_wall(.02)
        v = await operator("pause", dict(run_id=uid, paused=True, authority="colin", authority_revision=0))
    await operator("pause", dict(run_id=uid, paused=False, authority_revision=v["authority_revision"]), 409)

    async def transfer(revision):
        pose = session.view()["rendering_truth"]
        manual = dict(run_id=uid, authority_revision=revision, authority="manual", paused=True)
        await operator("pause", dict(manual, paused=False), 409)
        switched = await operator("pause", manual)
        assert switched["paused"] and switched["authority"] == "manual"
        session.advance_wall(.02)
        await operator("pause", manual, 409)
        await operator("end", dict(run_id=uid, authority_revision=revision), 409)
        await operator("pause", dict(manual, authority_revision=revision+1, authority="colin"))
        assert session.view()["rendering_truth"] == pose

    async def resume(revision):
        pose = session.view()["rendering_truth"]
        resumed = await operator("pause", dict(run_id=uid, paused=False, authority_revision=revision))
        assert resumed["rendering_truth"] == pose and not resumed["paused"]
        if not revision:
            check_idle(session)

    await trial.transfers(transfer, resume, v["authority_revision"])
    start = await trial.sample()
    if handoff_only:
        assert start["command"]["throttle"] == 0. and not start["launch_assist"]
        if options is not None:
            check_mode(session.view(), options)
        await operator("end", dict(run_id=uid, authority_revision=start["authority_revision"]))
        await operator("leave", dict(run_id=uid))
        return uid
    frames = []
    initial = [start]
    previous = start["roll_pitch_heading_deg"][1]
    low = start["baro_m"]
    rotated = flying = False
    # A stress test for repeated control requests at 12.5 Hz. Only the named
    # instrument channels are read. No plant or rendering data enters decisions.
    for _ in range(125):
        obs = await trial.sample()
        initial.append(obs)
        pitch = obs["roll_pitch_heading_deg"][1]
        rate = (pitch-previous)/.08
        previous = pitch
        rotated |= pitch < 82.
        flying |= obs["gnss_velocity_mps"][0] > 4.
        target = .6*(pitch-18.) + .17*rate if flying else .8*(pitch-73.) + .35*rate if rotated else 22.
        stick = min(1., max(-1., -target/(.98*35.)))
        await trial.command(obs, throttle=1., pitch=stick)
        for step in range(4):
            if orbit and step % 2 == 0:
                record_segment(session, frames)
            session.advance_wall(.02)
        low = min(low, obs["baro_m"])
    final = await trial.sample()
    release = session.launch.release
    assert release and release["t_s"] > start["t_s"] and not session.simulator.contact_summary()["grounded"]
    assert final["gnss_velocity_mps"][0] > 50. and final["gnss_velocity_mps"][2] > 2.
    display = session.view()
    assert final["fuel_kg"] == display["harpie"]["propulsion"]["fuel_remaining_kg"] < start["fuel_kg"]
    assert display["observation"]["fuel_kg"] == final["fuel_kg"]
    assert math.isclose(math.hypot(*display["harpie_airflow_enu_m_s"]),
                        math.hypot(*session.simulator.com_velocity_world_m_s()), rel_tol=1e-7)
    assert final["baro_m"] > low + 5. and final["control_sequence"] == start["control_sequence"] + 125
    print("PASS Harpie direct East Crown", dict(release_s=release["t_s"], low_baro_m=low,
          final_baro_m=final["baro_m"], velocity=final["gnss_velocity_mps"]), flush=True)
    if orbit:
        final = await harpie_orbit(trial, session, tower, initial + [final], frames)
        assert len(frames) == 250
        with (session.log_path / "harpie_views.json").open("x", encoding="utf-8") as output:
            json.dump(frames, output, allow_nan=False)
    await operator("end", dict(run_id=uid, authority_revision=final["authority_revision"]))
    await operator("leave", dict(run_id=uid))


async def ricochet(simulator, *, options=None, authority="colin"):
    import boat_mission as helm
    lab = simulator.get_lab()
    path = "/api/native/harbour/action"
    activate = await send(simulator.app, path, dict(action="activate"))
    hull = dict(boatId="ricochet-airport", generation=activate["generation"], profile=helm.PROFILES[0])

    async def operator(action, status=200, **params):
        return helm._selected(await send(simulator.app, path, dict(hull, action=action, **params), status))

    state = await operator("select")
    if state["profile_id"] != hull["profile"]:
        await operator("set_profile")
    await operator("place", departure=lab.world.harbour["timeTrial"]["position"], departure_heading_deg=90.)
    started = await operator("start", authority=authority, **(options or {}))
    if options is not None:
        check_mode(started, options)
    hull["run_id"] = started["run_id"]
    trial = Trial(simulator, "ricochet", hull["run_id"])
    assert started["paused"] == (authority == "colin")
    if authority == "manual":
        started = await operator("authority", authority="colin", authority_revision=0)
    await trial.call("/api/harbour/action", dict(action="command", command=dict(throttle=1.), **hull), 409)

    async def transfer(revision):
        manual = await operator("authority", authority="manual", authority_revision=revision)
        assert manual["authority"] == "manual"
        restored = await operator("authority", authority="colin", authority_revision=revision+1)
        assert restored["run_id"] == trial.uid and restored["authority"] == "colin"

    async def resume(revision):
        resumed = await operator("pause", paused=False, authority_revision=revision)
        assert not resumed["paused"]

    assert started["paused"]
    await trial.transfers(transfer, resume, started["authority_revision"])
    lab.harbour_session.set_rate(1.)
    initial = await trial.sample()
    await trial.command(initial, throttle=.15, rudder_deg=8.)

    async def advance(start):
        for _ in range(80):
            await asyncio.sleep(.05)
            obs = await trial.sample()
            if obs["t_s"] >= start["t_s"] + .35:
                return obs
        raise AssertionError("Water worker did not advance")

    moved = await advance(initial)
    assert moved["actuator_feedback_deg"]["rudder"] > 1., moved
    await trial.command(moved, rudder_deg=-6.)
    final = await advance(moved)
    assert final["command"]["throttle"] == .15 and final["actuator_feedback_deg"]["rudder"] < -1., final
    assert final["control_sequence"] == initial["control_sequence"] + 2
    print("PASS Ricochet measured rudder", moved["actuator_feedback_deg"], final["actuator_feedback_deg"], flush=True)
    if options is not None:
        check_mode(helm._selected(await simulator.native_helm.exchange()), options)
    await operator("end", authority_revision=final["authority_revision"])
    lab.harbour_session.set_rate(0.)
    return hull["run_id"]


def check_mode(state, options):
    expected = "engineering" if options.get("engineering_recording") else "off"
    assert state["recording_optional"] and state["recording_mode"] == expected


def recording_files(profile):
    # The fleet's explicit current and save checkpoints are independent of recording.
    return {p: hashlib.sha256(p.read_bytes()).hexdigest() for p in profile.rglob("*")
            if p.is_file() and (p.name == "pilot-decisions.jsonl" or
                                {"evidence", "harbour-journal", "harbour-history"}.intersection(p.parts))}


async def recording_cycle(simulator, profile):
    from vtx.player_position import Positions
    lab = simulator.get_lab()
    lab.positions = Positions(profile / "positions")
    lab.harbour_session.set_recording(False)
    decisions = profile / "pilot-decisions.jsonl"
    for family in ("harpie", "ricochet"):
        for options, authority in [({}, "colin")] + [(dict(engineering_recording=record), who)
                                     for record in (True, False) for who in ("manual", "colin")]:
            before = recording_files(profile)
            if family == "harpie":
                uid = await harpie(simulator, handoff_only=True, options=options, authority=authority)
            else:
                uid = await ricochet(simulator, options=options, authority=authority)
                assert not lab.harbour_session.recording and lab.harbour_session.saved.is_file()
            from flight_archive import reviewed
            assert reviewed(profile, uid) == bool(options.get("engineering_recording"))
            after = recording_files(profile)
            changed = [p for p in after if after[p] != before.get(p)]
            if options.get("engineering_recording"):
                assert decisions in changed
                rows = [json.loads(row) for row in decisions.read_text().splitlines()]
                kinds = {row["event"] for row in rows if row["run_id"] == uid}
                assert {"handover", "observation", "requested"} <= kinds, kinds
                if family == "harpie":
                    flight = profile / "evidence" / "harpie-flights" / uid
                    assert flight / "metadata.json" in changed and flight / "events.jsonl" in changed
                else:
                    journal, = [p for p in changed if p.parent.name == "harbour-journal"]
                    events = [json.loads(line)["kind"] for line in journal.read_text().splitlines()]
                    assert events[0] == "start" and events[-1] == "end" and "helm" in events, events
            else:
                assert before == after, (uid, changed)
            print("PASS recording", family, authority, options, uid, [p.name for p in changed], flush=True)


async def run(args, profile):
    import boat_mission
    import harpie_mission
    import harpie_visual
    import meridian_grade
    import mission_authority
    from vtx import live_server as simulator
    from vtx.world import world_fingerprint

    harpie_visual.install()
    simulator._UNIFIED_WORLD = meridian_grade.ENVIRONMENT
    harpie_mission.install(simulator)
    boat_mission.install(simulator)
    simulator.parked_positions = profile / "positions"
    mission_authority.install(simulator, profile)
    if args.scoped:
        global send
        from pilot_fixture import secure
        simulator.scoped_probe = True
        send = secure(simulator, send)
    lab = simulator.get_lab()
    try:
        assert lab.data_root == profile and not lab.active and world_fingerprint(lab.world) == meridian_grade.PIN
        if args.only == "recording":
            await recording_cycle(simulator, profile)
            return
        if args.only == "harpie-handoff":
            await harpie(simulator, handoff_only=True)
            return
        if args.only == "idle":
            all_departures(lab.world)
            return
        if args.only != "ricochet":
            await harpie(simulator, args.only == "harpie-orbit")
        if args.only not in ("harpie", "harpie-orbit"):
            await ricochet(simulator)
    finally:
        for harbour in lab._harbours.values():
            harbour.close()
        if lab.audit_file:
            lab.audit_file.close()
        simulator.close_recorders()


if __name__ in ("__main__", "__mp_main__"):
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("game", "runtime", "output"):
        parser.add_argument("--" + key, type=Path, required=True)
    parser.add_argument("--scoped", action="store_true")
    parser.add_argument("--only", choices=("harpie", "harpie-orbit", "ricochet", "idle", "harpie-handoff", "recording"))
    args = parser.parse_args()
    if __name__ == "__main__":
        if args.only == "recording":
            os.environ.update(VTX_RECORDING_PROFILE="compact", VTX_PLAYER_SAVE="position")
        profile = args.output.resolve() / ("authority-" + uuid4().hex[:10])
        profile.mkdir(parents=True)
        print("Offline QA profile", profile, flush=True)
        os.environ.update(VTX_DATA_ROOT=str(profile), APPDATA=str(profile), LOCALAPPDATA=str(profile),
                          VTX_CLOUD_ACCESS_TOKEN=secrets.token_hex(24), VTX_UNIFIED_VADERLAND="1",
                          VTX_DEFAULT_ENVIRONMENT="vaderland-33-meridian", VTX_ENFORCE_RELEASE="0")
    game = args.game.resolve(strict=True)
    sys.dont_write_bytecode = True
    sys.path[:0] = [str(args.runtime.resolve(strict=True)), str(game/"src"), str(game)]
    import proving_access
    import meridian_grade
    import boat_mission
    proving_access.register()
    meridian_grade.register_pin()
    boat_mission.install_worker()
    if __name__ == "__main__":
        asyncio.run(run(args, profile))
