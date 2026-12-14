"""Independent native tour solvers with a single fenced passenger/control seat.

Separate from Laboratory, the pilot observation API and flight archives.
There is no independent listener. Only the existing authenticated native
session can request a seat. A control transfer never recreates a plant.
"""
from __future__ import annotations

import asyncio
import json
import math
import os
from pathlib import Path
import secrets
import subprocess
import sys
import time

FAMILIES = ("phantom", "r6", "harpie", "ricochet")
LEASE = 1.5
PERIOD = 0.04


def _encode(value):
    def scalar(v):
        if hasattr(v,"tolist"):
            return v.tolist()
        raise TypeError(type(v).__name__)
    return json.dumps(value, separators=(",",":"), allow_nan=False, default=scalar).encode("utf-8")


def run_worker(root, family, scenario):
    # Redirect engine diagnostics away from the binary frame stream.
    stream = sys.stdout.buffer
    sys.stdout = sys.stderr
    sys.path[:0] = [str(Path(__file__).parent), str(root), str(root / "src")]
    from proving_access import register
    register()
    if family == "harpie":
        import harpie_visual
        harpie_visual.install()
    from vtx.world import make_world, world_fingerprint
    if scenario["environment"] == "vaderland-33-meridian":
        import meridian_grade
        meridian_grade.register_pin()
    world = make_world(scenario["environment"])
    if world_fingerprint(world) != scenario["world_hash"]:
        raise ValueError("Unverified tour survey")
    if family in ("phantom","r6"):
        from air_tours import AirTour as Tour
    else:
        from coastal_tours import CoastalTour as Tour
    actor = Tour(family, world)
    generation = secrets.token_hex(12)
    sent_model = False
    for packet in sys.stdin.buffer:
        order = json.loads(packet)
        controls = order.get("controls")
        # Direct R6 takeovers can arrive mid-turn. Keep the guided trim
        # updating until the first actual pilot input rather than freezing it.
        awaiting = family == "r6" and controls == {} and not actor.manual
        actor.step(float(order["dt"]), None if awaiting else controls)
        view = dict(actor.view())
        if view["vehicle_family"] != family:
            raise ValueError("Vehicle identity changed")
        if sent_model:
            view.pop("boat_model",None)
        sent_model = sent_model or "boat_model" in view
        view["tour_generation"] = generation
        view["tour_manual"] = controls is not None and not awaiting
        view["awaiting_input"] = awaiting
        stream.write(_encode(view) + b"\n")
        stream.flush()


class Worker:
    """One paced solver clock per family. Never skip integration steps."""

    def __init__(self, family):
        self.family = family
        self.view = None
        self.manual = False
        self.patch = {}
        self.busy = {}
        self.stamp = 0.
        self.model = None
        self.problem = ""
        self.process = None

    def fresh(self):
        return self.view is not None and time.monotonic() - self.stamp < LEASE

    async def run(self, root, scenario, folder):
        env = dict(os.environ, VTX_DATA_ROOT=str(folder), OPENBLAS_NUM_THREADS="1",
                   OMP_NUM_THREADS="1", MKL_NUM_THREADS="1", PYTHONDONTWRITEBYTECODE="1")
        for k in ("VTX_CLOUD_ACCESS_TOKEN","OPENAI_API_KEY","VTX_UNIFIED_VADERLAND"):
            env.pop(k,None)
        try:
            with (folder / (self.family+".log")).open("ab") as log:
                proc = await asyncio.create_subprocess_exec(
                    sys.executable, "-B", str(Path(__file__).absolute()), str(root), self.family,
                    json.dumps(scenario), cwd=root, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                    stderr=log, limit=12*1024*1024, creationflags=getattr(subprocess,"CREATE_NO_WINDOW",0))
                self.process = proc
                last = None
                while True:
                    now = time.monotonic()
                    if last is not None and now-last < PERIOD:
                        await asyncio.sleep(PERIOD-(now-last))
                    now = time.monotonic()
                    dt = min(0.10, now-last) if last else 0.
                    last = now
                    self.busy, self.patch = self.patch, {}
                    proc.stdin.write(_encode(dict(dt=dt,controls=self.busy if self.manual else None))+b"\n")
                    await proc.stdin.drain()
                    line = await asyncio.wait_for(proc.stdout.readline(),timeout=90 if not self.view else 10)
                    if not line:
                        raise RuntimeError("Solver stopped")
                    view = json.loads(line)
                    if view["vehicle_family"] != self.family or not view.get("rendering_truth"):
                        raise ValueError("Mismatched tour telemetry")
                    if "boat_model" in view:
                        self.model = view.pop("boat_model")
                        last = None
                    self.view = view
                    self.stamp = time.monotonic()
                    self.busy = {}
                    if not view.get("active",True):
                        # Keep the actual final state during inspection. Never
                        # pass a subsequent flight off as the commanded one.
                        self.problem = self.family + " tour ended"
                        return
        except (ValueError, OSError, RuntimeError, asyncio.TimeoutError, KeyError) as exc:
            self.problem = self.family + " unavailable (" + type(exc).__name__ + ")"
            print(self.problem, file=sys.stderr)
        finally:
            if self.process:
                if self.process.returncode is None:
                    self.process.stdin.close()
                    try:
                        await asyncio.wait_for(self.process.wait(), timeout=2)
                    except asyncio.TimeoutError:
                        if self.process.returncode is None:
                            self.process.terminate()
                        await self.process.wait()


def _safe(value, depth=0):
    if isinstance(value, (int,float)):
        return math.isfinite(value) and abs(value)<1e6
    if isinstance(value,str):
        return len(value)<96
    return depth<2 and isinstance(value,list) and len(value)<=16 and all(_safe(x,depth+1) for x in value)


class Fleet:
    def __init__(self, root, scenario, folder):
        self.root = root
        self.scenario = scenario
        self.folder = folder
        self.workers = {k:Worker(k) for k in FAMILIES}
        self.family = self.mode = self.generation = ""
        self.last_contact = 0.
        self.tasks = []
        self.worker_task = None
        self.prepared = ""
        self.last_interest = 0.
        self.prepare_lock = asyncio.Lock()
        self.serial = 0

    def leave(self):
        if self.family:
            owner = self.workers[self.family]
            owner.manual = False
            owner.patch.clear()
        self.family = self.mode = self.generation = ""

    def expire(self):
        if self.family:
            owner = self.workers[self.family]
            if not owner.fresh() or time.monotonic()-self.last_contact > LEASE:
                self.leave()

    def exchange(self, body, enabled):
        self.expire()
        self.last_contact = time.monotonic()
        action = body.get("action",{})
        reason = ""
        if not enabled:
            self.leave()
            reason = "Return to an idle cockpit first"
        elif action:
            name, role = action.get("family"),action.get("mode")
            worker = self.workers.get(name)
            serial = int(action.get("serial",-1))
            if serial < self.serial:
                reason = "Outdated tour request"
            elif role=="leave" and name==self.family:
                self.leave()
                self.serial = serial
            elif not worker or not worker.fresh() or action.get("generation")!=worker.view["tour_generation"] or worker.problem:
                reason = "Tour no longer available"
            elif role in ("ride","control") and (not self.family or self.family==name and
                    (self.mode=="ride" or self.mode==role and self.serial==serial)):
                self.serial = serial
                self.family, self.mode, self.generation = name,role,worker.view["tour_generation"]
                worker.manual = role=="control"
            else:
                reason = "Leave your current seat first"
        elif self.family and (body.get("family"),body.get("mode"),body.get("serial")) != (self.family,self.mode,self.serial):
            # A response was lost, or the cockpit has returned to its own
            # plane. Never apply inputs from an older seat to this generation.
            self.leave()
        held = {}
        if self.family:
            owner = self.workers[self.family]
            held = dict(owner.view.get("tour_controls",{}))
            if self.mode == "control" and not action:
                patch = body.get("controls",{})
                if not all(k in held and _safe(v) for k,v in patch.items()):
                    reason = "Invalid control input"
                elif self.family=="ricochet" and patch:
                    limits = owner.view["boat"]["surface_limits"]
                    if all(k in limits and type(v) in (int,float) and
                           limits[k]["min"]<=v<=limits[k]["max"] for k,v in patch.items()):
                        owner.patch.update(patch)
                    else:
                        reason = "Helm input outside physical range"
                elif self.family=="harpie" and patch:
                    from vtx.harpie_live import Controls
                    try:
                        Controls.model_validate(dict(held | patch, run_id=owner.view["run_id"], sequence=1))
                        owner.patch.update(patch)
                    except ValueError:
                        reason = "Invalid Harpie control"
                elif self.family in ("r6","phantom") and patch:
                    try:
                        owner.patch.update(self.validate_controls(self.family, held, patch))
                    except ValueError:
                        reason = "Control outside physical range"
                else:
                    owner.patch.update(patch)
            held.update(owner.busy)
            held.update(owner.patch)
        views = {k:w.view for k,w in self.workers.items() if w.fresh()}
        boat = self.workers["ricochet"]
        if "ricochet" in views and boat.model and body.get("boat_generation")!=boat.view["tour_generation"]:
            views["ricochet"] = dict(boat.view, boat_model=boat.model)
        failure = next((w.problem for w in self.workers.values() if w.problem), "")
        return dict(views=views, world_hash=self.scenario["world_hash"], family=self.family,
                    mode=self.mode, held=held, reason=reason or failure)

    async def prepare(self, name):
        # Only one seat can be occupied. Don't build four MuJoCo worlds
        # alongside a parked player, especially while loading the harbour.
        async with self.prepare_lock:
            if self.family or name == self.prepared:
                return
            if self.worker_task:
                self.worker_task.cancel()
                await asyncio.gather(self.worker_task, return_exceptions=True)
                self.workers[self.prepared] = Worker(self.prepared)
                self.worker_task = None
            self.prepared = name
            if name:
                actor = self.workers[name]
                self.worker_task = asyncio.create_task(actor.run(self.root, self.scenario, self.folder))

    async def _watch(self):
        while True:
            self.expire()
            if self.prepared and not self.family and time.monotonic() - self.last_interest > 4.:
                await self.prepare("")
            await asyncio.sleep(0.2)

    def start(self):
        if not self.tasks:
            # Warm up validation imports before starting the seat lease clock.
            from air_tours import validate_controls
            self.validate_controls = validate_controls
            self.folder.mkdir(exist_ok=True,parents=True)
            self.tasks.append(asyncio.create_task(self._watch()))

    async def close(self):
        if self.worker_task:
            self.tasks.append(self.worker_task)
        for task in self.tasks:
            task.cancel()
        await asyncio.gather(*self.tasks,return_exceptions=True)
        self.tasks.clear()


def install(simulator,root,scenario,session):
    from fastapi import APIRouter, Response
    fleet = Fleet(root,scenario,session/"tour-workers")
    router = APIRouter()

    @router.post("/api/native/mission-tours")
    async def exchange(body: dict):
        lab = simulator.get_lab()
        import boat_mission
        enabled = not (boat_mission.engaged(simulator) or lab.active or lab.recovery_blocked or getattr(simulator.harpie_session,"active",False))
        if not isinstance(body.get("controls",{}),dict) or not isinstance(body.get("action",{}),dict):
            return Response(status_code=400)
        fleet.start()
        try:
            requested = body.get("prepare", "")
            if requested and requested not in FAMILIES:
                return Response(status_code=400)
            if enabled and requested and not fleet.family:
                fleet.last_interest = time.monotonic()
                await fleet.prepare(requested)
            result = fleet.exchange(body,enabled)
            if not fleet.family and not requested and fleet.prepared:
                await fleet.prepare("")
        except (TypeError, ValueError, OverflowError):
            return Response(status_code=400)
        return Response(_encode(result),media_type="application/json")

    # Before the website's catch-all mount, using its existing auth middleware.
    simulator.app.router.routes[0:0] = router.routes
    return fleet


if __name__ == "__main__":
    run_worker(Path(sys.argv[1]),sys.argv[2],json.loads(sys.argv[3]))
