"""Inspect R09 placements through loopback without a running cockpit or solver clock.

From a disposable copy, run with packaged Python and a fresh private output directory:
python -B tests/native/placement_survey_http.py --output <new folder> --group <name>
Each group owns its own server, session and JSON report. No lifespan or live controls.
"""

import argparse
from pathlib import Path
import hashlib
import http.client
import json
import math
import os
import secrets
import socket
import sys
import tempfile
import threading
import time
import traceback

import numpy as np
import uvicorn

ROOT = Path(__file__).resolve().parents[2]
NATIVE = ROOT / "native/runtime"
sys.path[:0] = [str(NATIVE), str(ROOT / "src"), str(ROOT)]
import proving_access

proving_access.register()
import boat_mission

boat_mission.install_worker()

# Surveyed ring centreline vertices at 25%, 50%, 75%, and the bearing to the
# next vertex. Source ring.json SHA256 e17b64d777fccd6d39fc023043f8b2a36230dcef9620eac3009657c5f1e09d22.
LINKS = [
    ["Northbank Run", 0.25, [-2.8567, 3675.4125], 103.24999],
    ["Northbank Run", 0.5, [558.8611, 3732.8107], 82.886382],
    ["Northbank Run", 0.75, [1126.4856, 3747.6728], 95.56505],
    ["Founders Bend", 0.25, [1959.5019, 2837.6311], 169.548296],
    ["Founders Bend", 0.5, [1972.1001, 2516.1525], 191.694011],
    ["Founders Bend", 0.75, [1814.5631, 2243.7737], 221.328676],
    ["Glassworks Drop", 0.25, [1798.0394, 1449.3534], 187.211067],
    ["Glassworks Drop", 0.5, [1533.2496, 1175.099], 241.372334],
    ["Glassworks Drop", 0.75, [1180.5144, 1024.8128], 254.455106],
    ["Lantern Cut", 0.25, [-1078.5728, 959.9141], 267.529985],
    ["Lantern Cut", 0.5, [-1333.2387, 1061.5336], 322.758932],
    ["Lantern Cut", 0.75, [-1395.8468, 1326.6236], 8.349125],
]
WATER = [
    [640.0, -1290.0],
    [-3800.0, -2400.0],
    [-6950.0, -4500.0],
    [-1350.0, -5900.0],
    [-4150.0, -6950.0],
    [400.0, -2050.0],
    [-5550.0, -3450.0],
    [1100.0, -6600.0],
]
ROOFS = [
    ("courtyard-1570", [-1287.0, 1498.7], 7.125),
    ("courtyard-1597", [-1337.3, 1166.1], 192.49),
    ("courtyard-273", [415.8, 3751.3], 217.625),
    ("courtyard-362", [288.0, 3628.1], 312.625),
    ("ward-07-07-2-crown", [55.04, 3712.83], 0.0),
    ("ward-07-05-1-crown", [217.83, 2769.27], 143.875),
    ("ward-08-05-2-crown", [458.78, 2813.24], 89.75),
    ("meridian-twist-0-floor-7", [-110.0, 2442.0], 57.25),
]
GROUPS = (
    "harpie-roofs",
    "r6-roofs",
    "phantom-a10d-roofs",
    "harpie",
    "ricochet",
    "habilis",
    "nv",
    "r6",
    "phantom-a10d",
    "nv-links",
    "r6-links",
    "phantom-a10d-links",
)


def run():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--group", choices=GROUPS, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    session = args.output.resolve()
    session.mkdir(parents=True, exist_ok=False)
    os.chdir(session)
    for key in ("APPDATA", "LOCALAPPDATA", "TEMP", "TMP", "VTX_NATIVE_DATA_ROOT"):
        (session / key).mkdir()
        os.environ[key] = str(session / key)
    tempfile.tempdir = os.environ["TEMP"]
    scenario = json.loads((NATIVE / "scenarios.json").read_bytes())["meridian"]
    key = secrets.token_urlsafe(32)
    os.environ.update(
        VTX_DATA_ROOT=str(session),
        VTX_DEFAULT_ENVIRONMENT=scenario["environment"],
        VTX_CLOUD_ACCESS_TOKEN=key,
        VTX_ENFORCE_RELEASE="0",
        VTX_UNIFIED_VADERLAND="1",
    )
    os.environ.pop("VERCEL", None)
    from vtx import live_server as s
    from vtx import player_position
    import harpie_visual, r6_placement, meridian_grade, meridian_freight, meridian_roofs, ovb_service
    import harpie_launch, harpie_mission, meridian_vehicles, mission_authority

    harpie_visual.install()
    r6_placement.install(s)
    meridian_grade.register_pin()
    s._UNIFIED_WORLD = meridian_grade.ENVIRONMENT
    meridian_freight.install_departures(s, ROOT)
    ovb_service.install(s, NATIVE)
    harpie_mission.install(s)
    boat_mission.install(s)
    seat = meridian_vehicles.install(s, NATIVE)
    mission_authority.install(s, session)
    import air_tours

    lab = s.get_lab()
    lab.positions = player_position.Positions(session / "positions")
    assert (
        lab.data_root == session
        and lab._displayed_world_sha256 == scenario["world_hash"] == meridian_grade.PIN
    )
    sources = [
        Path(x.__file__)
        for x in (
            s,
            air_tours,
            harpie_visual,
            r6_placement,
            meridian_grade,
            meridian_freight,
            meridian_roofs,
            ovb_service,
            harpie_launch,
            harpie_mission,
            boat_mission,
            meridian_vehicles,
            mission_authority,
        )
    ]
    paths = [p.relative_to(ROOT) for p in sources]

    def hashes():
        return {str(p): hashlib.sha256((ROOT / p).read_bytes()).hexdigest() for p in paths}

    result = dict(
        scenario=scenario,
        session=str(session),
        runtime=s.RUNTIME_SOURCE_SHA256,
        sources=hashes(),
        checks=[],
        errors=[],
    )

    def publish():
        (session / "receipts.json").write_text(json.dumps(result, indent=2), encoding="utf8")

    print("World", lab._displayed_world_sha256, "Runtime", s.RUNTIME_SOURCE_SHA256, flush=True)
    assert scenario["world_hash"] == "cf2d1224884f4222fb01713d0e73e8cb81709f92f4e4e11555be089bccb2b8bd"
    assert (
        result["runtime"]
        == json.loads((ROOT / "inputs/flight_revisions.json").read_bytes())["integrated_runtime_sha256"]
    )
    result["group"] = args.group
    alpine = lab.world.vaderland["meridian_alpine"]
    gates = alpine["checkpoints"]
    modelpts = np.asarray(alpine["points"], dtype=np.float32)
    stations = np.array(alpine["stations_m"])
    mid = (stations[:-1] + stations[1:]) * 0.5
    airroads = []
    for gate in gates:
        diff = np.abs((gate["station_m"] - mid) % alpine["length_m"] - 108.0)
        i = int(diff.argmin())
        a, b = modelpts[i : i + 2, :2]
        en = ((a + b) * 0.5).astype(float).round(2).tolist()
        hdg = round(math.degrees(math.atan2(*(b - a))) % 360.0, 1)
        airroads.append(dict(departure=en, departure_heading_deg=hdg))
        print("approach", gate["index"], i, en, hdg)
    decks = []
    roads = []
    for gate in gates:
        a = gate["yaw_rad"]
        origin = np.array(gate["center"][:2], dtype=np.float32)
        along = np.array([math.cos(a), math.sin(a)], dtype=np.float32)
        across = np.array([math.sin(a), -math.cos(a)], dtype=np.float32)

        def point(xy, heading):
            return dict(departure=xy.astype(float).tolist(), departure_heading_deg=heading % 360)

        decks.append(point(origin + 12.5 * across, 180.0 - math.degrees(a)))
        roads.append(point(origin - 35 * along, 90.0 - math.degrees(a)))
    assert len(roads) == len(decks) == 5

    def attempt(name, fn, *args):
        try:
            fn(*args)
        except Exception:
            result["errors"].append([name, traceback.format_exc()])
            traceback.print_exc()
        publish()

    def post(path, body, expected=200, auth=True):
        headers = {"Content-Type": "application/json"}
        if auth:
            headers["Authorization"] = "Bearer " + key
        assert addr[0] == "127.0.0.1"
        conn = http.client.HTTPConnection(*addr, timeout=120)
        start = time.monotonic()
        label = {k: v for k, v in body.items() if k != "generation"}
        print("POST", path, label, flush=True)
        try:
            conn.request("POST", path, json.dumps(body), headers)
            resp = conn.getresponse()
            payload = resp.read()
            row = dict(
                path=path,
                request=label,
                authenticated=auth,
                expected=expected,
                http=resp.status,
                bytes=len(payload),
                duration_s=round(time.monotonic() - start, 3),
            )
            result["checks"].append(row)
            if resp.status != 200:
                row["detail"] = payload.decode("utf8", "replace")[:500]
            print("REPLY", resp.status, row.get("detail", ""), row["duration_s"], flush=True)
            assert resp.status == expected and len(payload) < 8 * 1024 * 1024, row
            return json.loads(payload), row
        finally:
            conn.close()

    def confirm(v, r):
        assert not v["active"] and v["run_id"] is None
        assert math.dist(v["departure"], r["departure"]) < 1.0e-6
        assert abs(math.remainder(v["departure_heading_deg"] - r["departure_heading_deg"], 360.0)) < 0.001

    def air(variant, point, deck=None, roof=None):
        cfg = "vtol" if deck is not None or roof else "road"
        req = dict(
            airframe_variant=variant,
            environment=lab.world.id,
            start_configuration=cfg,
            ignore_scenery_collisions=False,
            **point,
        )
        v, row = post("/api/model-preview", req)
        a = lab.aircraft
        assert (
            v["mode"] == "inspection"
            and v["inspection_selection_known"]
            and not v["active"]
            and not v["paused"]
            and v["run_id"] is None
        )
        assert (
            v["environment"]["displayed_world_sha256"] == meridian_grade.PIN
            and v["environment"]["id"] == lab.world.id
        )
        assert v["departure_heading_deg"] == point["departure_heading_deg"]
        selected = json.loads(lab.inspection_path.read_bytes())["request"]
        assert selected["airframe_variant"] == variant and selected["departure"] == point["departure"]
        frame = v["rendering_truth"]
        assert frame.get("variant", frame.get("provenance", {}).get("airframe_variant")) == variant
        assert math.dist(frame["body_poses"]["airframe"]["position"][:2], point["departure"]) < 0.002
        assert a.data.time == 0 and not np.any(a.data.qvel) and all(c.dist >= 0 for c in a.data.contact)
        assert math.dist(a.data.qpos[:2], point["departure"]) < 1e-7
        mat = a.data.xmat[a.bids["airframe"]].reshape(3, 3)
        fw = -mat[:, 1] if variant == "r6" else mat[:, 0]
        heading = math.degrees(math.atan2(*fw[:2])) % 360
        assert abs(math.remainder(heading - point["departure_heading_deg"], 360.0)) < 0.001
        row.update(pose=a.data.qpos[:7].tolist(), heading=heading, deck=deck)
        if variant == "r6":
            row["ledger"] = a.provenance["ledger_sha256"]
            assert row["ledger"] == "787b032b82c724984a88df596e81708687a5ae5f4d23396113e88fc1a162ab3e"
            a.set_command(dict(engine=1.0))
        else:
            assert (
                a._identity["verified"] and a.start_configuration == cfg and v["start_configuration"] == cfg
            )
        # On graded roads, individual suspension feet unload briefly as the
        # powered plant settles. Verify simultaneous six-foot contact over
        # the last quarter-second rather than sampling one solver instant.
        history = []
        for step in range(400):
            a.step()
            if variant == "r6" and step >= 300:
                active = {int(g) for c in a.data.contact if c.efc_address >= 0 for g in c.geom}
                history.append(len(active.intersection(a.foot_geoms)))
        contacts = {int(g) for c in a.data.contact if c.efc_address >= 0 for g in c.geom}
        names = sorted(a.model.geom(g).name for g in contacts)
        row.update(
            contact=names,
            drift_m=math.dist(a.data.qpos[:2], point["departure"]),
            speed_mps=float(np.linalg.norm(a.data.qvel[:3])),
        )
        print("CONTACT", row["contact"], row["drift_m"], row["speed_mps"], flush=True)
        assert not a.crashed and row["drift_m"] < 0.065 and row["speed_mps"] < 0.03
        if variant == "r6":
            row["feet_last_100"] = [history.count(i) for i in range(7)]
            assert history.count(6) > 50, row["feet_last_100"]
            row["max_unsupported_s"] = (
                max(map(len, "".join(" " if feet else "." for feet in history).split()), default=0)
                * a.model.opt.timestep
            )
            assert row["max_unsupported_s"] < 0.02
            if not args.group.endswith("-links"):
                assert set(a.foot_geoms) <= contacts
        else:
            assert a.support_count() == 4
        if roof:
            assert roof in names, names
            row["roof"] = roof
        if deck is not None:
            prefix = (f"alpine-{deck}-" if deck else "") + "f01-"
            assert set([prefix + "throat", prefix + "nose"]) <= set(names)
            gate = gates[deck]
            theta = gate["yaw_rad"]
            saved = lab.inspection_path.read_bytes()
            for offset, reason in [(7.5, "structure"), (27.5, "edge")] + (
                [(19.5, "cargo")] if deck == 0 else []
            ):
                xy = (
                    np.array(gate["center"][:2]) + offset * np.array([math.sin(theta), -math.cos(theta)])
                ).tolist()
                denied, _ = post("/api/model-preview", dict(req, departure=xy), 422)
                assert (
                    reason in denied["detail"]
                    and lab.aircraft is a
                    and lab.inspection_path.read_bytes() == saved
                )
        else:
            saved = lab.inspection_path.read_bytes()
            for xy in [[640.0, -1290.0], [125.0, 125.0], [1e6, 0.0]] + ([[104.0, 2301.0]] if roof else []):
                post("/api/model-preview", dict(req, departure=xy), 422)
                assert lab.aircraft is a and lab.inspection_path.read_bytes() == saved

    def harpie_roofs():
        selected, _ = post("/api/harpie/select", dict(weather="calm"))
        assert selected["harpie"]["proof"]["launch_site"]["id"] == "cirque"
        session_h = s.harpie_session
        try:
            for roof, xy, heading in ROOFS + [
                ("meridian-exchange-2-floor-2", [104.0, 2314.0], 359.99),
                ("tower-cab-roof", [116., -235.], 37.5),
                ("ward-07-05-1-crown", [236.53, 2768.89], 90.01),
                ("ward-07-05-1-crown", [217.83, 2769.27], 17.01),
            ]:
                req = dict(weather="headwind", departure=xy, departure_heading_deg=heading)
                v, row = post("/api/harpie/place", req)
                confirm(v, req)
                assert v["stage"] == "ready" and not v["paused"] and v["harpie"]["weather"] == "headwind"
                h = session_h.simulator
                assert h.data.time == 0 and not np.any(h.data.qvel)
                report = h.contact_summary()
                proof = v["harpie"]["proof"]
                assert proof["launch_surface"]["id"] == roof and proof["launch_site"]["id"] == "custom"
                assert (
                    proof["initial_speed_mps"] == 0
                    and proof["displayed_world_sha256"] == meridian_grade.PIN
                )
                row.update(
                    site=roof,
                    normal_n=float(report["ledge_normal_n"]),
                    pose=h.data.qpos[:7].tolist(),
                    kind=proof["launch_surface"]["kind"],
                    scene=proof["physics_scene_sha256"],
                    moving=h.model.nmocap,
                )
                assert report["grounded"] and row["normal_n"] > 1 and math.dist(h.data.qpos[:2], xy) < 1e-7
                assert abs(h.data.qpos[2] - lab.world.surface_z(*xy) + 0.0001) < 1e-7
                fw = h.data.xmat[h.torso_body_id].reshape(3, 3)[:, 0]
                row["heading"] = math.degrees(math.atan2(*fw[:2])) % 360.0
                assert abs(math.remainder(row["heading"] - heading, 360.0)) < 0.001
                assert h.model.nmocap > 0
                print(
                    "SUPPORTED", roof, row["kind"], row["pose"], row["heading"], row["normal_n"], flush=True
                )
            old = h.data.qpos.copy()
            for xy in [
                WATER[0],
                [1.0e6, 0.0],
                [104.0, 2301.0],
                [236.94, 2769.27],
                [470.28, 2813.24],
                [-2.8567, 3675.4125],
            ]:
                post("/api/harpie/place", dict(req, departure=xy), 409)
                assert session_h.simulator is h and np.array_equal(h.data.qpos, old)
            st, row = post("/api/harpie/start", dict(authority="manual"))
            assert (
                st["active"]
                and st["harpie"]["launch_phase"] == "pilot"
                and not st["harpie"]["launch_assist"]
            )
            assert not np.any(h.data.qvel) and np.array_equal(old, h.data.qpos)
            post("/api/harpie/place", req, 409)
            motion = h.data.mocap_pos.copy()
            session_h.advance_wall(0.02)
            row.update(frames=session_h.frames, normal_n=float(h.contact_summary()["ledge_normal_n"]))
            assert session_h.active and row["frames"] == 8 and row["normal_n"] > 1
            assert not np.array_equal(h.data.mocap_pos, motion)
        finally:
            leave = {}
            if session_h.active:
                post("/api/harpie/end", dict(run_id=session_h.run_id))
            if session_h.run_id:
                leave.update(run_id=session_h.run_id)
            post("/api/harpie/leave", leave)

    def harpie():
        selected, _ = post("/api/harpie/select", dict(weather="calm"))
        try:
            assert len(selected["release_sites"]) == 5
            for site in selected["release_sites"]:
                req = dict(
                    weather="calm",
                    departure=site["departure"],
                    departure_heading_deg=site["departure_heading_deg"],
                )
                v, row = post("/api/harpie/place", req)
                confirm(v, req)
                assert v["stage"] == "ready" and not v["paused"] and v["harpie"]["weather"] == "calm"
                h = s.harpie_session.simulator
                assert h.data.time == 0 and not np.any(h.data.qvel)
                report = h.contact_summary()
                row.update(
                    site=site["id"], normal_n=float(report["ledge_normal_n"]), pose=h.data.qpos[:7].tolist()
                )
                assert (
                    report["grounded"]
                    and row["normal_n"] > 1
                    and math.dist(h.data.qpos[:2], req["departure"]) < 0.001
                )
                row["heading"] = (90.0 - math.degrees(h.env.launch_heading_rad)) % 360
                assert abs(math.remainder(row["heading"] - req["departure_heading_deg"], 360.0)) < 0.001
                post("/api/harpie/place", dict(req, departure=[1.0e6, 0.0]), 409)
                assert s.harpie_session.simulator is h
            for xy in [[0.0, 800.0], WATER[0], *[r[2] for r in LINKS if r[1] == 0.5]]:
                post("/api/harpie/place", dict(req, departure=xy), 409)
                assert s.harpie_session.simulator is h
        finally:
            post("/api/harpie/leave", {})

    def manual(family, points, bad):
        path = "/api/native/meridian-vehicle"
        v, _ = post(path, dict(action="select", family=family))
        for point in points:
            req = dict(
                action="place", family=family, generation=v["generation"], run_id=v["run_id"], **point
            )
            v, row = post(path, req)
            confirm(v, req)
            assert (
                v["vehicle_family"] == family
                and v["mode"] == "inspection"
                and v["environment"]["displayed_world_sha256"] == meridian_grade.PIN
            )
            m = seat.vehicle
            assert m.data.ncon == 0 and m.data.time == 0 and not np.any(m.data.qvel)
            row.update(
                commit=v["meridian_vehicle"]["commit"],
                pose=m.data.qpos[:7].tolist(),
                heading=v["observation"]["roll_pitch_heading_deg"][2],
            )
            assert (
                math.dist(m.data.qpos[:2], point["departure"]) < 0.001
                and abs(math.remainder(row["heading"] - point["departure_heading_deg"], 360.0)) < 0.001
            )
            post(path, req, 409)
            assert seat.vehicle is m
        for xy in bad:
            old = m.data.qpos.copy()
            post(path, dict(req, generation=v["generation"], departure=xy), 409)
            assert seat.vehicle is m and np.array_equal(old, m.data.qpos)

    def ricochet():
        path = "/api/native/harbour/action"
        st, _ = post(path, dict(action="activate"))
        gen = st["generation"]
        assert lab.harbour_session.rate == 0.0
        for i, boat in enumerate(("ricochet-airport", "ricochet-marina")):
            sel = dict(boatId=boat, generation=gen)
            st, _ = post(path, dict(action="select", **sel))
            for j, profile in enumerate(boat_mission.PROFILES):
                hull = dict(**sel, profile=profile)
                if boat_mission._selected(st)["profile_id"] != profile:
                    st, _ = post(path, dict(action="set_profile", **hull))
                for k in range(2):
                    n = 4 * i + 2 * j + k
                    point = WATER[n]
                    hdg = 17.125 + n * 43.625
                    req = dict(action="place", departure=point, departure_heading_deg=hdg, **hull)
                    st, row = post(path, req)
                    b = boat_mission._selected(st)
                    confirm(b, req)
                    row.update(
                        xyz=b["position"],
                        heading=(90.0 - math.degrees(b["heading_rad"])) % 360.0,
                        solver_s=st["t_s"],
                        profile=b["profile_id"],
                    )
                    assert (
                        row["profile"] == profile
                        and st["generation"] == gen
                        and b["id"] == boat
                        and b["dockedAt"] is None
                    )
                    assert (
                        math.dist(b["position"][:2], point) < 1e-6
                        and abs(math.remainder(row["heading"] - hdg, 360.0)) < 0.001
                    )
                    bad = roads[i * 2 + j]["departure"] if k else LINKS[3 * (i * 2 + j) + 1][2]
                    post(path, dict(req, departure=bad), 409)
                    current = boat_mission._selected(lab.harbour_session.status(lab.world, resume=False))
                    assert current["id"] == boat and current["profile_id"] == profile
                    assert (
                        current["position"] == b["position"] and current["heading_rad"] == b["heading_rad"]
                    )

    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        addr = sock.getsockname()
        server = uvicorn.Server(
            uvicorn.Config(s.app, host=addr[0], port=addr[1], lifespan="off", access_log=False)
        )
        th = threading.Thread(target=server.run, kwargs={"sockets": [sock]}, daemon=True)
        th.start()
        try:
            until = time.monotonic() + 15
            while not server.started:
                assert th.is_alive() and time.monotonic() < until
                time.sleep(0.02)
            post("/api/model-preview", {}, 401, False)
            group = args.group
            links = [dict(departure=p, departure_heading_deg=h) for _, _, p, h in LINKS]
            if group == "harpie-roofs":
                attempt("Harpie roofs", harpie_roofs)
            elif group.endswith("-roofs"):
                for roof, xy, heading in ROOFS:
                    attempt(
                        roof,
                        air,
                        group.removesuffix("-roofs"),
                        dict(departure=xy, departure_heading_deg=heading),
                        None,
                        roof,
                    )
            elif group == "harpie":
                attempt("Harpie", harpie)
            elif group == "ricochet":
                attempt("Ricochet", ricochet)
            elif group == "habilis":
                water = [
                    dict(departure=p, departure_heading_deg=8.125 + i * 46.5) for i, p in enumerate(WATER)
                ]
                attempt(group, manual, group, water, [[0.0, 800.0], roads[0]["departure"], LINKS[1][2]])
            elif group in ("nv", "nv-links"):
                samples = (
                    links
                    if group.endswith("-links")
                    else roads
                    + [
                        dict(departure=[-5163.8, 3200.0], departure_heading_deg=90.0),
                        dict(departure=[-546.0, -154.0], departure_heading_deg=75.0),
                    ]
                )
                attempt(group, manual, "nevaldi-nv001", samples, [WATER[0], [1.0e6, 0.0]])
            else:
                var = group.removesuffix("-links")
                if group.endswith("-links"):
                    for i, pt in enumerate(links):
                        attempt(" ".join(map(str, LINKS[i][:2])), air, var, pt)
                else:
                    for i, pt in enumerate(airroads):
                        attempt(f"F01 approach {i}", air, var, pt)
                        attempt(f"F01 deck {i}", air, var, decks[i], i)
            assert not lab.active and lab.run_id is None and not lab.checkpoint_path.exists()
            assert (
                not (session / "evidence/flights").exists()
                and not seat.active
                and not s.harpie_session.engaged
                and not boat_mission.engaged(s)
            )
        finally:
            server.should_exit = True
            th.join(10)
            lab.harbour_session.close()
            result.update(
                closed=not th.is_alive(),
                unchanged_sources=result["sources"] == hashes(),
                reviewed_pin=s.world_fingerprint(lab.world) == meridian_grade.PIN,
            )
            publish()
            assert not th.is_alive()
    print(len(result["checks"]), "requests", len(result["errors"]), "errors", session, flush=True)
    assert (
        not result["errors"] and result["reviewed_pin"] and result["unchanged_sources"] and result["closed"]
    )


if __name__ == "__main__":
    run()
