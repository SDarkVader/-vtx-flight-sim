"""Session-local magnetic freight. Read vehicle poses, never edit the plant.

The payload clock follows the count of 400 Hz ticks on the selected Phantom.
The existing flight clock, lease, checkpoints and recorded controls stay separate.
"""
from __future__ import annotations

import asyncio
import json
import math
from pathlib import Path

from fastapi import HTTPException
from fastapi.routing import APIRoute

from ovb_load import Load


class Support:
    """Index the immutable survey. Query the upper face below the load.

    Use a local support plane for this first pass. Open passages must not put
    the load on top of the roof when moving underneath it.
    """
    def __init__(self, world, sites):
        self.terrain = world.terrain_z
        self.aprons = [s["enu_m"] for s in sites if s["support"] == "hardstanding"]
        self.cells = {}
        for solid in world.obstacles:
            if solid.get("motion") or solid["kind"] not in ("box", "mesh", "cylinder"):
                continue
            x, y, _ = solid["center"]
            a, b, _ = solid["half"]
            for i in range(math.floor((x-a)/32), math.floor((x+a)/32)+1):
                for j in range(math.floor((y-b)/32), math.floor((y+b)/32)+1):
                    self.cells.setdefault((i, j), []).append(solid)

    @staticmethod
    def _top(solid, x, y):
        cx, cy, cz = solid["center"]
        a, b, c = solid["half"]
        dx, dy = x-cx, y-cy
        if abs(dx) > a or abs(dy) > b:
            return None
        if solid["kind"] == "cylinder" and dx*dx+dy*dy > a*a:
            return None
        if solid["kind"] != "mesh":
            return cz+c
        lo, hi = -c, c
        for u, v, w, d in solid["planes"]:
            gap = dx*u + dy*v + d
            if w > 1e-8:
                hi = min(hi, -gap/w)
            elif w < -1e-8:
                lo = max(lo, -gap/w)
            elif gap > 1e-5:
                return None
            if lo > hi+1e-5:
                return None
        return cz + hi

    def height(self, centre):
        x, y, z = centre
        floor = self.terrain(x, y)
        for a, b, top in self.aprons:
            if abs(a-x) < 3 and abs(b-y) < 3:
                floor = max(floor, top)
        for o in self.cells.get((math.floor(x/32), math.floor(y/32)), ()):
            if o["center"][2]+o["half"][2] <= floor:
                continue
            top = self._top(o, x, y)
            if top is not None and floor < top <= z + .015:
                floor = top
        return floor


class Freight:
    def __init__(self, root: Path, world, run, sites_path=None):
        self.root = root
        manifest = json.loads((sites_path or Path(__file__).with_name("ovb_sites.json")).read_bytes())
        specs = json.loads((root/"assets/vtx_ovb/vtx_asset_specs_r02.json").read_bytes())
        self.sites = {s["id"]: s for s in manifest["sites"]}
        self.offsets = {c["code"]: next(p["pos"] for p in c["parts"] if p["role"] == "plate") for c in specs["cargo_assets"]}
        self.world, self.run = world, run
        self.floors = None
        self.loads = {}
        self.live = self.held = ""
        self.notice = ""
        self.seq = 0
        self.tick = None
        self.previous = None
        self.surface = 0.
        self.slow_ticks = 0

    def pickup(self, key):
        if key in self.loads:
            return self.loads[key].plate_enu
        site = self.sites[key]
        x, y, z = site["enu_m"]
        a, b, c = self.offsets[site["code"]]
        cs, sn = math.cos(site["yaw_rad"]), math.sin(site["yaw_rad"])
        return [x+a*cs-b*sn, y+a*sn+b*cs, z+c]

    def nearest(self, position):
        nearest, best, offset = "", math.inf, [0., 0., 0.]
        for key in self.sites:
            if key in self.loads and self.loads[key].broken:
                continue
            delta = [a-b for a, b in zip(self.pickup(key), position)]
            radius = math.hypot(*delta[:2])
            rank = radius + (0 if -8 <= delta[2] <= -1.6 else 10 + abs(delta[2]))
            if rank < best:
                nearest, best, offset = key, rank, delta
        return nearest, offset

    def _start(self, key, delta, speed, tick):
        if self.live:
            return "Wait for the previous load to settle"
        if not key or math.hypot(*delta[:2]) > 1.35 or not 1.6 <= -delta[2] <= 8:
            return "Align over the pickup plate at 1.6–8 m"
        if speed > 3:
            return "Slow to 3 m/s or less"
        if self.floors is None:
            self.floors = Support(self.world, self.sites.values())
        site = self.sites[key]
        if key not in self.loads:
            self.loads[key] = Load(self.root, site["code"], site["enu_m"], site["yaw_rad"])
        load = self.loads[key]
        self.surface = self.floors.height(load.center_enu)
        self.sling_floor = self.surface
        self.origin = load.plate_enu
        self.coupled_at = tick
        self.slow_ticks = 0
        self.live = self.held = key
        return "Magnet engaged"

    def _release(self, tick, message):
        self.held = ""
        self.released_at = tick
        self.notice = message

    def _advance(self, tick, position):
        if not self.live:
            return
        load = self.loads[self.live]
        gap = tick - self.tick
        # Never drag a load through a lost stream or a resumed checkpoint.
        if gap > 200 and self.held:
            self._release(tick, "Telemetry gap · magnet released")
        for i in range(1, min(gap, 200)+1):
            now = tick-gap+i
            if i == 1 or now % 4 == 0:
                self.surface = self.floors.height(load.center_enu)
            target = None
            if self.held:
                craft = [p+(q-p)*i/gap for p, q in zip(self.previous, position)]
                seconds = (now-self.coupled_at)*.0025
                # Raise vertically before taking transverse strain. A compliant
                # four metre sling shortens for low hovers and gentle set-downs.
                climb = min(max(seconds/1.4, 0.), 1.)
                across = min(max((seconds-.42)/1.18, 0.), 1.)
                climb *= climb*(3-2*climb)
                across *= across*(3-2*across)
                target = [a+(b-a)*across for a, b in zip(self.origin[:2], craft[:2])]
                # A roof edge changes contact height instantly. Only the reel's
                # reference follows at up to 0.8 m/s, easing in the last 20 cm.
                # Otherwise one 400 Hz tick can pull a clear load off the magnet.
                self.sling_floor += max(-.002, min(.002, (self.surface-self.sling_floor)*.01))
                plate_height = self.offsets[load.code][2]
                rest = plate_height + self.sling_floor
                clearance = max(0., craft[2]-rest-2.25)
                # Ease onto the last 30 cm without an abrupt hard stop.
                slack = max(clearance*.66, clearance-1.75)
                if slack < .30:
                    t = slack/.30
                    slack *= t*(2.-t)
                height = max(plate_height + self.surface, rest + slack) + .002
                target.append(self.origin[2]+(height-self.origin[2])*climb)
            load.step(target, self.surface)
            if self.held and (not load.held or load.broken):
                self._release(now, "Load separated")
            if not self.held:
                self.slow_ticks = self.slow_ticks+1 if load.speed_mps < .085 else 0
                if self.slow_ticks >= 240 and now-self.released_at >= 500:
                    self.live = ""
                    self.notice = f"{load.broken} welds broken" if load.broken else "Load set down"
                    break

    def update(self, tick, position, speed, action, seq):
        if self.tick is not None and tick < self.tick:
            raise ValueError("Flight clock changed")
        self._advance(tick, position)
        self.tick, self.previous = tick, position
        key, delta = self.nearest(position)
        if action != "poll" and seq > self.seq:
            self.seq = seq
            if action == "lift":
                self.notice = self._start(key, delta, speed, tick)
            elif self.held:
                self._release(tick, "Released")
        return dict(run_id=self.run, seq=seq, active=bool(self.live), held=self.held,
                    nearest=key, delta=delta, status=self.notice,
                    plate=self.pickup(self.held) if self.held else [],
                    poses={k: load.poses() for k, load in self.loads.items()})


def install(simulator, root: Path):
    """Authenticated local backend, only for a current manually flown Phantom."""
    lock = asyncio.Lock()
    freight = None
    pin = json.loads((root/"ovb_sites.json").read_bytes())["world_sha256"]

    def current(run):
        simulator.require_stock_controls()
        lab = simulator.get_lab()
        if not (lab.active and lab.run_id == run and not lab.paused and lab.authority == "manual"
                and lab._displayed_world_sha256 == pin and not getattr(lab.aircraft, "crashed", True)
                and simulator.phantom_live.is_phantom_variant(lab.aircraft.variant)):
            raise HTTPException(409, "Manual Phantom flight required")
        return lab

    async def operate(request: dict):
        nonlocal freight
        run, action, seq = request.get("run_id"), request.get("action"), request.get("seq")
        if (set(request) != {"run_id", "action", "seq"} or not isinstance(run, str) or not run
                or action not in ("lift", "poll", "drop") or type(seq) is not int or seq < 0):
            raise HTTPException(422, "Invalid cargo action")
        async with lock:
            lab = current(run)
            aircraft = lab.aircraft
            if freight is None or freight.run != run or freight.world is not lab.world:
                freight = Freight(root, lab.world, run)
            data = aircraft.data
            tick = round(float(data.time)*400)
            pos = data.xpos[aircraft.bids["airframe"]].tolist()
            speed = math.hypot(*data.qvel[:3])
            try:
                result = await asyncio.to_thread(freight.update, tick, pos, speed, action, seq)
            except ValueError as exc:
                raise HTTPException(409, str(exc)) from exc
            current(run)
            return result

    # The native host has already mounted a catch-all frontend at "/".
    simulator.app.router.routes.insert(0, APIRoute("/api/native/ovb", operate, methods=["POST"]))
