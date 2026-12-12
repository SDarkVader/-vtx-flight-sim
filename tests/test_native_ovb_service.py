"""Offline integration of the native freight service and all six R0.2 loads.

Run from the checkout with python -B tests/test_native_ovb_service.py -v.
Optionally set VTX_OVB_SURVEY to the staged Meridian JSON to verify the
pickup sites against the real terrain samples and obstacle index.
Only scenery support and the 400 Hz vehicle telemetry stream are fixtures.
No simulator, web server, player files, recorded flight or installation is used.
"""
import json
import math
import os
from pathlib import Path
import shutil
import struct
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from fastapi import FastAPI
from fastapi.staticfiles import StaticFiles
import numpy as np


ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ROOT / "native/runtime"
ASSETS = ROOT / "assets/vtx_ovb"
MANIFEST = json.loads((RUNTIME / "ovb_sites.json").read_bytes())
SITES = MANIFEST["sites"]
CATALOGUE = {a["id"]: a for a in json.loads((ASSETS / "manifest.json").read_bytes())["assets"]}
CODES = ("C01", "C02", "C03", "C04", "C05", "C06")
sys.path.insert(0, str(RUNTIME))
try:
    from ovb_service import Freight, Support, install
finally:
    sys.path.pop(0)


class ProjectedSurvey:
    """Flat local surfaces at the surveyed heights, without any live world dependency."""

    def __init__(self):
        self.obstacles = []
        self.patches = []
        for site in SITES:
            x, y, z = site["enu_m"]
            if site["support"] == "terrain":
                self.patches.append((x, y, z))
            elif site["support"] != "hardstanding":
                self.obstacles.append(dict(kind="box", center=[x, y, z-.25], half=[1.8, 1.8, .25]))

    def terrain_z(self, x, y):
        return next((z for a, b, z in self.patches if abs(x-a) < 2 and abs(y-b) < 2), 0.)


def glb_nodes(code):
    raw = (ASSETS / CATALOGUE[code]["glb"]).read_bytes()
    size, = struct.unpack_from("<I", raw, 12)
    return {node["name"] for node in json.loads(raw[20:20+size])["nodes"]}


def site_survey():
    filename = os.environ.get("VTX_OVB_SURVEY")
    if not filename:
        return ProjectedSurvey()
    sys.path.insert(0, str(ROOT / "src"))
    try:
        from vtx.world import TestWorld
    finally:
        sys.path.pop(0)
    data = json.loads(Path(filename).read_bytes())
    if data["displayed_world_sha256"] != MANIFEST["world_sha256"]:
        raise ValueError("Expected the approved native Meridian survey")
    # Reuse the world's exact triangular interpolation without generating
    # the default airfield, starting a simulator or mutating the source.
    world = object.__new__(TestWorld)
    world.half = data["half_m"]
    world.heights = np.asarray(data["heights_m"])
    world.n = len(world.heights)
    world.obstacles = data["obstacles"]
    return world


class FreightTests(unittest.TestCase):
    def setUp(self):
        self.world = ProjectedSurvey()

    def test_pickup_projection_and_support_at_every_site(self):
        world = site_survey()
        service = Freight(ROOT, world, "map")
        support = Support(world, SITES)
        self.assertEqual(set(service.sites), {s["id"] for s in SITES})
        self.assertEqual({s["code"] for s in SITES}, set(CODES))
        for site in SITES:
            key = site["id"]
            with self.subTest(key=key):
                x, y, z = service.pickup(key)
                self.assertAlmostEqual(support.height([x, y, z]), site["enu_m"][2])
                self.assertEqual(service.nearest([x, y, z+4])[0], key)
                # Compare the rotated pickup used for selection with the real
                # compiled model, including the 210 mm lateral offset on C05.
                fresh = Freight(ROOT, world, "pickup")
                fresh.floors = support
                result = fresh.update(0, [x, y, z+4], 0., "lift", 1)
                self.assertEqual(result["held"], key)
                np.testing.assert_allclose(result["plate"], [x, y, z], atol=1e-8, rtol=0.)
                self.assertEqual(set(result["poses"][key]), glb_nodes(site["code"]))
                for pose in result["poses"][key].values():
                    self.assertEqual(len(pose), 7)
                    self.assertAlmostEqual(math.hypot(*pose[3:]), 1.)

    def test_no_roof_jump_below_portal_and_sloped_mesh(self):
        self.world.obstacles.extend([
            dict(kind="box", center=[0, 0, 10], half=[10, 10, 1]),
            dict(kind="mesh", center=[0, 0, 2], half=[4, 4, 2],
                 planes=[[.25, 0., 1., -1.], [0., 0., -1., -2.]]),
            dict(kind="cylinder", center=[0, 0, 5], half=[1, 1, 1]),
            dict(kind="box", center=[0, 0, 12], half=[8, 8, 1], motion="lift"),
        ])
        support = Support(self.world, [])
        self.assertAlmostEqual(support.height([2., 0., 3.]), 2.5)
        self.assertAlmostEqual(support.height([.9, .9, 8.]), 2.775)
        self.assertEqual(support.height([0., 0., 8.]), 6.)
        self.assertEqual(support.height([0., 0., 14.]), 11.)
        self.assertEqual(support.height([12., 0., 20.]), 0.)

    def test_limits_replay_and_stream_gap(self):
        service = Freight(ROOT, self.world, "clock")
        x, y, z = service.pickup("atc-C01")
        pos = [x, y, z+4]
        for seq, (offset, altitude, speed) in enumerate(
                [(1.5, 4., 0.), (0., 1., 0.), (0., 9., 0.), (0., 4., 3.1)], 1):
            state = service.update(0, [x+offset, y, z+altitude], speed, "lift", seq)
            self.assertFalse(state["active"])
            self.assertFalse(state["poses"])
        before = pos.copy()
        first = service.update(20, pos, 0., "lift", 5)
        self.assertEqual(first["held"], "atc-C01")
        self.assertEqual(pos, before)
        # An old action arriving in the same flight tick is idempotent.
        self.assertEqual(first["poses"], service.update(20, pos, 0., "drop", 4)["poses"])
        self.assertEqual(service.update(20, pos, 0., "drop", 5)["held"], "atc-C01")
        with self.assertRaises(ValueError):
            service.update(19, pos, 0., "poll", 5)
        gap = service.update(221, [x+90., y, z+20], 0., "poll", 5)
        self.assertFalse(gap["held"])
        self.assertLess(abs(service.pickup("atc-C01")[0]-x), .02)
        self.assertFalse(Freight(ROOT, self.world, "new").update(0, pos, 0., "poll", 0)["poses"])

    def _wait_for_rest(self, service, tick, position):
        for offset in range(20, 4001, 20):
            state = service.update(tick+offset, position, 0., "poll", 2)
            if not state["active"]:
                return tick+offset, state
        self.fail("Freight did not settle within ten simulated seconds")

    def test_gentle_transfer_set_down_and_resume(self):
        for code in CODES:
            key = "atc-" + code
            with self.subTest(code=code):
                service = Freight(ROOT, self.world, "transfer")
                x, y, z = service.pickup(key)
                # First lift cleanly. Move 1 m laterally only after clearing
                # the ground, then ease from hover to the short sling height.
                for tick in range(0, 2801, 20):
                    lateral = .5-.5*math.cos(math.pi * min(1., max(0., (tick-800)/800)))
                    descent = .5-.5*math.cos(math.pi * max(0., (tick-1600)/1200))
                    pos = [x+lateral, y, z+3.2-descent]
                    state = service.update(tick, pos, 0., "poll" if tick else "lift", 1)
                    self.assertEqual(state["held"], key, (tick, state["status"]))
                self.assertLess(abs(state["plate"][0] - x - 1.), .01)
                self.assertLess(abs(state["plate"][2] - z), .015)
                self.assertFalse(service.update(tick, pos, 0., "drop", 2)["held"])
                resumed_at, rest = self._wait_for_rest(service, tick, pos)
                self.assertEqual(service.loads[key].broken, 0)
                again = service.update(resumed_at, pos, 0., "lift", 3)
                self.assertEqual(again["held"], key)
                self.assertEqual(again["poses"], rest["poses"])
                self.assertEqual(service.update(resumed_at + 20, pos, 0., "poll", 3)["held"], key)

    def test_level_carry_over_roof_edge_and_back(self):
        # A 2.5 m step under a load already 3.75 m clear of terrain
        # used to change the reel target by 73 cm in one physics tick.
        for code in CODES:
            key = "atc-" + code
            with self.subTest(code=code):
                world = ProjectedSurvey()
                service = Freight(ROOT, world, "crossing")
                x, y, z = service.pickup(key)
                world.obstacles.append(dict(kind="box", center=[x+5., y, 1.25], half=[3., 2., 1.25]))
                for tick in range(0, 4001, 20):
                    phase = math.pi * max(0., (tick-800)/1600)
                    pos = [x+2.-2.*math.cos(phase), y, z+7.75]
                    speed = abs(math.sin(phase))*math.pi/2.
                    state = service.update(tick, pos, speed, "poll" if tick else "lift", 1)
                    self.assertEqual(state["held"], key, (tick, state["status"]))
                    if tick >= 800:
                        self.assertGreater(state["plate"][2] - z, 3.7)
                    if tick == 2400:
                        self.assertAlmostEqual(service.surface, 2.5)
                self.assertEqual(service.surface, 0.)
                self.assertEqual(service.loads[key].broken, 0)

    def test_high_release_breaks_individual_welds_for_all_six(self):
        for code in CODES:
            key = "atc-" + code
            with self.subTest(code=code):
                service = Freight(ROOT, self.world, "drop", sites_path=RUNTIME / "ovb_sites.json")
                x, y, z = service.pickup(key)
                pos = [x, y, z+7.75]
                for tick in range(0, 801, 20):
                    state = service.update(tick, pos, 0., "poll" if tick else "lift", 1)
                    self.assertEqual(state["held"], key)
                self.assertGreater(state["plate"][2] - z, 3.)
                self.assertFalse(service.update(tick, pos, 0., "drop", 2)["held"])
                load = service.loads[key]
                self.assertFalse(load.broken)
                _, settled = self._wait_for_rest(service, tick, pos)
                self.assertGreater(load.broken, 0)
                self.assertEqual(load.broken, len({event["weld"] for event in load.events}))
                self.assertTrue(all(event["tick"] > tick for event in load.events))
                self.assertNotEqual(settled["nearest"], key)
                parts = settled["poses"][key]
                self.assertEqual(set(parts), glb_nodes(code))
                self.assertTrue(np.isfinite(list(parts.values())).all())
                self.assertGreater(np.linalg.norm(np.ptp(np.asarray(list(parts.values()))[:, :2], axis=0)), .25)


class FreightEndpointTests(unittest.IsolatedAsyncioTestCase):
    """Run the real POST route in-process. No TCP socket or live credentials."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        shutil.copyfile(RUNTIME / "ovb_sites.json", root / "ovb_sites.json")
        target = root / "assets/vtx_ovb"
        (target / "fragments").mkdir(parents=True)
        for name in ("manifest.json", "vtx_asset_specs_r02.json", "fragments/C01.xml"):
            shutil.copyfile(ASSETS / name, target / name)
        manifest = json.loads((root / "ovb_sites.json").read_bytes())
        self.app = FastAPI()
        # The packaged frontend is already mounted before native extensions register.
        self.app.mount('/', StaticFiles(directory=root, html=True), name='frontend')
        self.data = SimpleNamespace(time=1., xpos=np.array([[116., -250., 4.]]), qvel=np.zeros(6))
        aircraft = SimpleNamespace(data=self.data, bids={"airframe": 0}, crashed=False, variant="phantom")
        self.lab = SimpleNamespace(active=True, paused=False, authority="manual", aircraft=aircraft,
                                   _displayed_world_sha256=manifest["world_sha256"], world=ProjectedSurvey(),
                                   run_id="flight-1")
        self.stock_controls = Mock()
        install(SimpleNamespace(app=self.app, get_lab=lambda: self.lab, require_stock_controls=self.stock_controls,
                                phantom_live=SimpleNamespace(is_phantom_variant=lambda v: v == "phantom")), root)

    async def post(self, action, seq, status=200, run="flight-1", **extra):
        request = json.dumps(dict(action=action, seq=seq, run_id=run, **extra)).encode()
        messages = []

        async def receive():
            return {"type": "http.request", "body": request, "more_body": False}

        async def send(message):
            messages.append(message)

        before = self.data.time, self.data.xpos.tobytes(), self.data.qvel.tobytes()
        await self.app({"type": "http", "method": "POST", "path": "/api/native/ovb", "query_string": b"",
                        "headers": [(b"content-type", b"application/json")]}, receive, send)
        self.assertEqual(before, (self.data.time, self.data.xpos.tobytes(), self.data.qvel.tobytes()))
        self.assertEqual(messages[0]["status"], status, messages)
        return json.loads(b"".join(m.get("body", b"") for m in messages))

    async def test_run_authority_pause_and_request_contract(self):
        await self.post("lift", 1, 409, run="not-this-flight")
        for obj, key, value in [(self.lab, "active", False), (self.lab, "paused", True),
                                (self.lab, "authority", "auto"), (self.lab, "_displayed_world_sha256", "other"),
                                (self.lab.aircraft, "crashed", True), (self.lab.aircraft, "variant", "not-phantom")]:
            with self.subTest(key=key), patch.object(obj, key, value):
                await self.post("lift", 1, 409)
        await self.post("lift", True, 422)
        await self.post("drop", -1, 422)
        await self.post("teleport", 1, 422)
        await self.post("lift", 1, 422, position=[0, 0, 0])
        self.assertFalse((await self.post("poll", 1))["poses"])
        self.stock_controls.assert_called()

    async def test_manual_lift_pause_retransmit_then_new_run(self):
        original = await self.post("lift", 2)
        self.assertEqual(original["held"], "atc-C01")
        self.assertEqual(set(original["poses"]["atc-C01"]), glb_nodes("C01"))
        with patch.object(self.lab, "paused", True):
            await self.post("drop", 3, 409)
        for seq in (1, 2):
            stale = await self.post("drop", seq)
            self.assertEqual(original["poses"], stale["poses"])
            self.assertEqual(original["held"], stale["held"])
        self.data.time += .25
        resumed = await self.post("poll", 2)
        self.assertGreater(resumed["plate"][2], original["plate"][2])
        self.data.time = .5
        await self.post("poll", 2, 409)
        self.data.time = 1.25
        self.assertFalse((await self.post("drop", 3))["held"])
        self.lab.run_id = "flight-2"
        await self.post("lift", 4, 409)
        fresh = await self.post("poll", 0, run="flight-2")
        self.assertFalse(fresh["active"])
        self.assertEqual(fresh["poses"], {})


if __name__ == "__main__":
    unittest.main()
