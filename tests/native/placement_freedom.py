"""Offline R10 native departure matrix. No flight clock, sockets, or installed data."""
import asyncio
import json
import math
import os
from pathlib import Path
import sys
import tempfile

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
RUNTIME = ROOT / "native/runtime"


async def post(app, route, payload):
    # Drive the actual FastAPI ASGI routes without opening a port or starting
    # the live-clock lifespan task. No physics steps or flight commands.
    messages = []
    raw = json.dumps(payload).encode()
    async def receive():
        if receive.sent:
            await asyncio.Event().wait()
        receive.sent = True
        return {"type": "http.request", "body": raw, "more_body": False}
    receive.sent = False
    async def send(msg):
        messages.append(msg)
    scope = dict(type="http", asgi={"version": "3.0", "spec_version": "2.4"},
                 http_version="1.1", method="POST", scheme="http", path=route,
                 raw_path=route.encode(), query_string=b"", root_path="",
                 headers=[(b"content-type", b"application/json")],
                 client=("127.0.0.1", 1234), server=("127.0.0.1", 80))
    await app(scope, receive, send)
    response = b"".join(item.get("body", b"") for item in messages)
    assert messages[0]["status"] == 200, (route, messages[0]["status"], response[:240])
    return json.loads(response)


def run(profile):
    sys.path[:0] = [str(RUNTIME), str(ROOT / "src"), str(ROOT)]
    os.environ.update(VTX_DATA_ROOT=str(profile), VTX_DEFAULT_ENVIRONMENT="vaderland-33-meridian",
                      VTX_UNIFIED_VADERLAND="1", VTX_ENFORCE_RELEASE="0")
    os.environ.pop("VERCEL", None)
    import proving_access
    proving_access.register()
    import meridian_grade, meridian_freight, r6_placement, meridian_vehicles, placement
    from vtx import live_server as s
    from vtx.harbour_water import HarbourWorld

    meridian_grade.register_pin()
    s._UNIFIED_WORLD = meridian_grade.ENVIRONMENT
    r6_placement.install(s)
    meridian_freight.install_departures(s, ROOT)
    os.environ["VTX_RECORDING_PROFILE"] = "compact"
    lab = s.get_lab()
    lab.positions = s.player_position.Positions(profile / "positions")
    world = lab.world
    assert lab.data_root == profile and lab._displayed_world_sha256 == meridian_grade.PIN
    gate = world.vaderland["meridian_alpine"]["checkpoints"][0]
    angle = gate["yaw_rad"]
    cargo = [gate["center"][0]+12.5*math.sin(angle), gate["center"][1]-12.5*math.cos(angle)]
    chart = HarbourWorld(world)
    x, y = np.meshgrid(np.arange(-2000., 2000., 10.), np.arange(-4000., -900., 10.))
    depth = chart.harbour["waterLevelM"] - chart.terrain_z_array(x, y)
    water = chart.mask(x, y)
    def wet(lo, hi):
        for i in np.flatnonzero(water & (depth > lo) & (depth < hi)):
            xy = [float(x.flat[i]), float(y.flat[i])]
            if world.surface_z(*xy) < chart.harbour["waterLevelM"]:
                return xy
        raise AssertionError("Missing test water")
    bridge = next(o for o in world.obstacles if "Falls bridge-deck-main" in o["id"])
    test = dict(cargo=cargo, roof=[116., -235.], slope=[-5954., 4300.],
                bridge=bridge["center"][:2], shallow=wet(.05, 2.), deep=wet(5., 90.),
                land=[0., 800.], edge=[990.45, 3322.42])
    heading = 37.5
    if sys.argv[1:] == ["http"]:
        for family in ("phantom-a10d", "r6"):
            for name in ("cargo", "deep", "roof"):
                xy = test[name]
                options = dict(airframe_variant=family, departure=xy, departure_heading_deg=heading,
                               environment=world.id, placement_world=world.id, placement_id=family+"-"+name)
                if name == "cargo":
                    options["surface_z_m"] = gate["center"][2]+7.6
                if name == "deep":
                    options["height_offset_m"] = -2.
                parked = asyncio.run(post(s.app, "/api/model-preview", dict(options, start_configuration="vtol")))
                started = asyncio.run(post(s.app, "/api/mission", dict(options, phantom={"start_configuration":"vtol"})))
                assert lab.active and lab.position_run and lab.run_id
                assert lab.aircraft.placement_receipt == parked["placement_receipt"]
                assert lab.aircraft.placement_receipt["placement_id"] == options["placement_id"]
                np.testing.assert_allclose(lab.aircraft.data.qpos[:2], xy)
                ended = asyncio.run(post(s.app, "/api/stop", {"run_id": lab.run_id}))
                assert not lab.active and ended["position_skipped"]
                print(family, name, "HTTP preview/start/stop", flush=True)
        print("PASS HTTP", flush=True)
        return
    for family in (sys.argv[1:] or ["phantom-a10d", "r6", "nevaldi-nv001", "habilis", "harpie", "ricochet"]):
        if family in meridian_vehicles.SPAWNS:
            v = meridian_vehicles.Vehicle(RUNTIME, world, family)
        if family == "ricochet":
            import boat_mission
            from vtx import harbour_session, harbour_fleet
            boat_mission.install_worker()
            fleet = harbour_fleet.HarbourFleet(world)
            key = fleet.selectedId
        for name, xy in test.items():
            fields = dict(placement_world=world.id, placement_id=family+"-"+name,
                          height_offset_m=-2. if name == "deep" else 0.)
            if name == "cargo":
                fields["surface_z_m"] = gate["center"][2]+7.6
            if family in ("phantom-a10d", "r6"):
                options = dict(airframe_variant=family, departure=xy, departure_heading_deg=heading,
                               environment=world.id, start_configuration="vtol", **fields)
                view = asyncio.run(s.model_preview(options))
                receipt = view["placement_receipt"]
                data = lab.aircraft.data
            elif family in meridian_vehicles.SPAWNS:
                v.place(xy, heading, fields)
                receipt, data = v.placement_receipt, v.data
            elif family == "harpie":
                from harpie_launch import prepare_grounded
                sim, proof = prepare_grounded(world, "calm", "custom", heading, xy, fields)
                receipt, data = proof["launch_site"]["placement_receipt"], sim.data
            else:
                body = dict(boatId=key, profile=fleet.crafts[key].profile_id,
                            position=dict(departure=xy, departure_heading_deg=heading, **fields))
                fleet = harbour_session._restart_boat(world, fleet, body)
                data = fleet.crafts[key].data
                receipt = placement.resolve(world, xy, heading, fields)
                receipt["position"] = fleet._pose(key)[0].tolist()
            assert receipt["placement_id"] == fields["placement_id"]
            assert receipt["departure_heading_deg"] == heading
            assert data.time == 0. and not np.any(data.qvel)
            np.testing.assert_allclose(receipt["position"], data.qpos[:3], atol=1e-7, rtol=0)
            np.testing.assert_allclose(receipt["position"][:2], xy, atol=1e-7, rtol=0)
            if name == "edge" and family in ("phantom-a10d", "r6"):
                # All previous placements, including F01, must yield to this one.
                options.pop("start_configuration")
                lab.start(s.Mission(**options, phantom={"start_configuration":"vtol"}))
                np.testing.assert_allclose(lab.aircraft.data.qpos[:3], receipt["position"])
                assert lab.position_run and lab.stop("End parked test")["position_skipped"]
                assert not lab.active and lab.retry_hint["request"]["placement_id"] == fields["placement_id"]
            print(family, name, receipt["position"], "surface", receipt["surface_z_m"], flush=True)
    print("PASS R10", flush=True)


if __name__ == "__main__":
    run(Path(tempfile.mkdtemp(prefix="r10-placement-")))
