"""Offline integration of the native helm with a disposable stock fleet worker."""

import asyncio
from contextlib import nullcontext
import math
import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from uuid import uuid4

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "native" / "runtime"), os.environ.get("VTX_QA_SRC", str(ROOT / "src"))]

from fastapi import FastAPI, HTTPException
from vtx.harbour_session import HarbourSession
from vtx.world import make_world
import boat_mission as helm
import proving_access


async def reject(op, message):
    try:
        await op
    except HTTPException as exc:
        assert exc.status_code == 409 and message in exc.detail, exc.detail
    else:
        raise AssertionError(f"Accepted invalid request, expected {message!r}")


async def probe(session):
    world = make_world("vaderland-33-meridian")
    lab = SimpleNamespace(world=world, harbour_session=session, active=False, recovery_blocked=False)
    simulator = SimpleNamespace(app=FastAPI(), get_lab=lambda: lab, harpie_session=SimpleNamespace(engaged=False))
    helm.install(simulator)
    helm.install(simulator)
    endpoints = {r.path: r.endpoint for r in simulator.app.routes}
    action = endpoints["/api/native/harbour/action"]
    view = endpoints["/api/native/harbour"]
    assert await helm.observe(simulator) is None and not helm.engaged(simulator)
    assert not (await view())["initialized"]
    state = await action(dict(action="activate"))
    generation = state["generation"]
    boat_id = "ricochet-airport"
    selection = dict(boatId=boat_id, generation=generation)
    hull = dict(**selection, profile=helm.PROFILES[0])
    original = await action(dict(action="select", **selection))
    if helm._selected(original)["profile_id"] != hull["profile"]:
        original = await action(dict(action="set_profile", **hull))
    other = next(b for b in original["boats"] if b["id"] != boat_id)
    assert helm._selected(original)["dockedAt"]
    print("Confirmed the original two-boat fleet and selected profile.", flush=True)

    water = world.harbour["timeTrial"]["position"]
    place = dict(action="place", departure=water, departure_heading_deg=90., **hull)
    await reject(action(dict(place, generation="old")), "session changed")
    await reject(action(dict(place, profile=helm.PROFILES[1])), "current Ricochet profile")
    await reject(action(dict(place, boatId=other["id"])), "selected vessel")
    simulator.harpie_session.engaged = True
    await reject(action(place), "current flight")
    simulator.harpie_session.engaged = False
    lab.active = True
    await reject(action(place), "current flight")
    lab.active = False
    await reject(action(dict(place, departure=[0., 3000.])), "harbour water")
    await reject(action(dict(place, departure_heading_deg=float("nan"))), "compass bearing")
    # Choose a point 5 cm from the exact coast, inside the mask but with
    # too little clearance for the hull even at a tangent.
    ox, oy = world.harbour["origin"][:2]
    edge = next([ox+x+dx, oy-y+dy] for x, y in world.harbour["layout"]["outer"]
                for dx, dy in ((.05, 0), (-.05, 0), (0, .05), (0, -.05))
                if world.harbour_water_mask(ox+x+dx, oy-y+dy))
    await reject(action(dict(place, departure=edge)), "insufficient clearance")
    assert helm._selected(await view())["dockedAt"] == helm._selected(original)["dockedAt"]
    assert not helm.engaged(simulator)

    placed = await action(place)
    boat = helm._selected(placed)
    assert not boat["active"] and boat["run_id"] is None and boat["dockedAt"] is None
    assert placed["generation"] == generation and placed["t_s"] == original["t_s"]
    assert boat["departure"] == water and boat["departure_heading_deg"] == 90.
    assert math.dist(boat["position"][:2], water) < 1e-6 and abs(boat["heading_rad"]) < 1e-6
    assert next(b for b in placed["boats"] if b["id"] == other["id"]) == other
    print("Confirmed water, heading, clearance, retained moorings, fleet, and clock.", flush=True)

    live = await action(dict(action="start", authority="colin", **hull))
    run = helm._selected(live)["run_id"]
    assert helm.engaged(simulator) and run
    instruments = await helm.observe(simulator)
    assert set(instruments) == {"vehicle_family", "paused", "active", "t_s", "heading_deg", "run_id",
                                "authority", "control_sequence", "speed_mps", "fuel_kg", "command", "surface_limits",
                                "authority_revision", "actuator_feedback_deg", "saturated_surfaces", "ecu_mode"}
    assert instruments["run_id"] == run and instruments["authority"] == "colin"
    assert instruments["authority_revision"] == 0
    assert {"rudder", "aileron", "elevator"} <= set(instruments["actuator_feedback_deg"])
    assert abs(instruments["heading_deg"] - 90.) < 1e-5
    manual = dict(action="command", run_id=run, sequence=2, command=dict(throttle=.2), **hull)
    await reject(action(manual), "current helm authority")
    await reject(action(place), "active helm changed")
    pilot = dict(run_id=run, sequence=1, throttle=.3, rudder_deg=10.)
    await reject(helm.pilot(simulator, dict(pilot, run_id="stale")), "active helm changed")
    await reject(helm.pilot(simulator, dict(pilot, throttle=2.)), "Invalid harbour control")
    result = await helm.pilot(simulator, pilot)
    assert result["control_sequence"] == 1 and result["command"]["throttle"] == .3
    await reject(helm.pilot(simulator, pilot), "increasing")
    switched = await action(dict(action="authority", authority="manual", run_id=run, **hull))
    assert helm._selected(switched)["authority"] == "manual"
    await reject(helm.pilot(simulator, dict(pilot, sequence=2)), "current helm authority")
    assert helm._selected(await action(manual))["command"]["throttle"] == .2
    await reject(action(manual), "increasing")
    control = dict(action="authority", authority="colin", run_id=run, **hull)
    await reject(action(dict(control, authority_revision=0)), "authority changed")
    switched = await action(dict(control, authority_revision=1))
    assert helm._selected(switched)["authority_revision"] == 2
    assert helm._selected(await action(control))["authority_revision"] == 2
    await reject(helm.pilot(simulator, dict(pilot, sequence=3, authority_revision=0)), "authority changed")
    result = await helm.pilot(simulator, dict(run_id=run, sequence=3, authority_revision=2, rudder_deg=-5.))
    assert result["command"]["throttle"] == .2 and result["command"]["rudder_deg"] == -5.
    end = dict(action="end", run_id=run, **hull)
    await reject(action(dict(end, authority_revision=0)), "authority changed")
    saved = await action(end)
    assert saved["saved"] and helm._selected(saved)["command"]["throttle"] == 0.
    assert not helm.engaged(simulator) and await helm.observe(simulator) is None
    second = await action(dict(action="start", authority="manual", **hull))
    new_run = helm._selected(second)["run_id"]
    assert new_run != run
    await reject(action(end), "active helm changed")
    await action(dict(end, run_id=new_run))
    print("PASS Ricochet mission, exclusive pilot authority, fresh run and sequence, stop and save.")


if __name__ in ("__main__", "__mp_main__"):
    proving_access.register()
    helm.install_worker()
    if __name__ == "__main__":
        if output := os.getenv("VTX_QA_OUTPUT"):
            folder = Path(output).resolve() / ("helm-" + uuid4().hex[:10])
            folder.mkdir(parents=True)
            context = nullcontext(str(folder))
        else:
            context = TemporaryDirectory(prefix="native-helm-")
        with context as scratch:
            os.environ["VTX_DATA_ROOT"] = scratch
            fleet = HarbourSession(scratch, "vaderland-33-meridian")
            try:
                asyncio.run(probe(fleet))
            finally:
                fleet.close()
