"""One authenticated pilot protocol for the native Missions panel.

The existing laboratory retains Phantom and R6 authority. The adapter only
owns the identity and observation fence for the remaining native vehicle families.
"""
import asyncio
from collections import deque
import inspect
import json
import time
import uuid

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import JSONResponse

import boat_mission
import harpie_mission
from vtx.pilot_policy import observation_error

SCHEMAS = {"harpie": "harpie-1", "ricochet": "ricochet-1"}
FIELDS = {
    "harpie": {"pitch","roll","yaw","throttle","posture"},
    "ricochet": {"throttle","differential_thrust","rudder_deg","elevator_deg","aileron_deg",
                 "reverse_bucket","ski_incidence_deg","ski_differential_deg","aft_ski_incidence_deg","ecu_assist"},
}
ENVELOPE = {"schema","expected_run_id","pilot_run_id","authority","pilot_id","pilot_epoch","observation_id","reason"}


async def resolve(value):
    return await value if inspect.isawaitable(value) else value


def reject_unless(condition, message, status=409):
    if not condition:
        raise HTTPException(status, message)


def install(simulator, directory):
    router = APIRouter()
    lock = asyncio.Lock()
    seat = {}
    samples = deque(maxlen=128)
    serial = 0
    archive = directory / "pilot-decisions.jsonl"

    def record(kind, body):
        if not seat["recording"]:
            return
        with archive.open("a", encoding="utf-8") as stream:
            stream.write(json.dumps(dict(wall_time=time.time(), event=kind, run_id=seat["run_id"],
                                         epoch=seat["pilot_epoch"], payload=body), allow_nan=False)+"\n")

    road_session = getattr(simulator, "meridian_session", None)
    if road_session is not None:
        import meridian_vehicles
        for family, neutral in (("habilis", meridian_vehicles.HABILIS_NEUTRAL),
                                ("nevaldi-nv001", meridian_vehicles.NV_NEUTRAL)):
            SCHEMAS[family] = family+"-1"
            FIELDS[family] = set(neutral) - ({"brake"} if family=="habilis" else set())

    def pilot_info(view):
        current = (view.get("run_id") and view["run_id"] == seat.get("run_id")
                   and view["authority_revision"] == seat.get("revision"))
        return dict(pilot_owner=seat.get("pilot_owner") if current else None,
                    pilot_epoch=seat.get("pilot_epoch", 0) if current else 0)

    def check_resume(run):
        if run.authority == "colin":
            reject_unless(seat.get("pilot_owner") and run.run_id == seat["run_id"]
                          and run.authority_revision == seat["revision"],
                          "Awaiting a pilot. Take control or assign Colin before resuming.")
        samples.clear()

    simulator.pilot_info = pilot_info
    simulator.check_pilot_resume = check_resume

    async def source():
        if road_session is not None and road_session.active:
            family, module = road_session.vehicle.family, meridian_vehicles
        elif boat_mission.engaged(simulator):
            family, module = "ricochet", boat_mission
        elif getattr(simulator.harpie_session, "active", False):
            family, module = "harpie", harpie_mission
        else:
            return None, None
        packet = await resolve(module.observe(simulator))
        reject_unless(packet and packet.get("active") and packet.get("run_id"), "Mission changed")
        run = packet["run_id"]
        if run != seat.get("run_id"):
            seat.clear()
            recording = (simulator.harpie_session.log_path is not None if family == "harpie"
                         else simulator.native_helm.run.recording if family=="ricochet"
                         else road_session.vehicle.recording)
            seat.update(run_id=run, pilot_epoch=0, pilot_owner=None, objective=None, recording=recording,
                        last_id=None, authority=packet["authority"], revision=packet["authority_revision"])
            samples.clear()
        # A manual takeover and return can happen between consecutive external polls.
        if seat["revision"] != packet["authority_revision"] or seat["authority"] != packet["authority"]:
            seat.update(authority=packet["authority"], revision=packet["authority_revision"],
                        pilot_epoch=seat["pilot_epoch"]+1, pilot_owner=None, last_id=None)
            samples.clear()
        packet = dict(packet, vehicle_family=family)
        return module, packet

    async def invalidate_pilot():
        from flight_archive import mark_reviewed
        # Paused diagnostics revoke all earlier grants, observations and pending inputs.
        async with lock:
            module, data = await source()
            if module:
                reject_unless(data["paused"], "Pause before diagnostics.")
                mark_reviewed(directory, data["run_id"], seat["recording"])
                samples.clear()
                seat.update(pilot_epoch=seat["pilot_epoch"]+1, pilot_owner=None, last_id=None)
                return
            lab = simulator.get_lab()
            reject_unless(not lab.active or lab.paused, "Pause before diagnostics.")
            if lab.active:
                mark_reviewed(directory, lab.run_id, lab.log_path is not None)
                lab.pilot_owner = lab.pending_pilot = lab.fallback_controller = lab.fallback_status = None
                lab.pilot_epoch += 1
                lab.observations.clear()
                lab.last_obs = None
                for row in lab.action_log[lab.next_pending_action:]:
                    row["cancelled"] = True

    simulator.invalidate_pilot = invalidate_pilot

    # These two calls can now be Harpie pilot calls. Each stock fallback below
    # still applies the original selection fence before passing to Laboratory.
    simulator._HARPIE_STOCK_MUTATIONS = simulator._HARPIE_STOCK_MUTATIONS - {
        "/api/pilot/handover", "/api/action"}

    @simulator.app.middleware("http")
    async def guard(request: Request, call_next):
        if request.method == "POST" and boat_mission.engaged(simulator) and (
                request.url.path in simulator._HARPIE_STOCK_MUTATIONS or
                request.url.path.startswith("/api/harpie/")):
            return JSONResponse({"detail":"End the current helm session first"}, status_code=409)
        return await call_next(request)

    @router.post("/api/operator")
    async def operator(request: dict):
        async with lock:
            simulator.require_stock_controls()
            reject_unless(request.keys() <= {"run_id", "authority", "paused", "time_scale",
                                             "stability_assist", "experimental_assist_wire"},
                          "Unknown operator field", 422)
            reject_unless("paused" not in request or type(request["paused"]) is bool, "Invalid pause", 422)
            for key, lo in (("time_scale", .01), ("stability_assist", 0.)):
                if key in request:
                    reject_unless(type(request[key]) in (float, int) and lo <= request[key] <= 1,
                                  "Invalid " + key, 422)
            lab = simulator.get_lab()
            if "run_id" in request:
                reject_unless(lab.active and request["run_id"] == lab.run_id, "Flight changed")
            if request.get("paused") is False and request.get("authority",lab.authority)=="colin":
                reject_unless(lab.authority=="colin" and lab.pilot_owner, "Awaiting a pilot before resume.")
            return await simulator.operator(request)

    @router.get("/api/pilot/status")
    async def status():
        async with lock:
            module, data = await source()
            if not module:
                return await simulator.pilot_status()
            return dict(active=True, paused=data["paused"], vehicle_family=data["vehicle_family"],
                        airframe_variant=data.get("configuration",{}).get("airframe_variant", data["vehicle_family"]),
                        **{k:seat[k] for k in ("run_id","pilot_owner","pilot_epoch","authority","objective")})

    @router.post("/api/pilot/handover")
    async def handover(request: dict):
        async with lock:
            module, data = await source()
            if not module:
                simulator.require_stock_controls()
                return await simulator.pilot_handover(request)
            reject_unless(request.keys() <= {"pilot_id", "run_id", "expected_epoch"}, "Invalid handover", 422)
            pilot = request.get("pilot_id")
            reject_unless(isinstance(pilot,str) and 1<=len(pilot.strip())<=100, "Invalid pilot",422)
            reject_unless(data["authority"]=="colin" and request.get("run_id")==seat["run_id"]
                          and type(request.get("expected_epoch")) is int
                          and request["expected_epoch"]==seat["pilot_epoch"], "Pilot ownership changed")
            samples.clear()
            seat.update(pilot_owner=pilot.strip(), pilot_epoch=seat["pilot_epoch"]+1, last_id=None)
            record("handover", request)
            return dict(run_id=data["run_id"],pilot_id=seat["pilot_owner"],
                        pilot_epoch=seat["pilot_epoch"],objective=seat["objective"])

    @router.get("/api/observe")
    async def observe():
        nonlocal serial
        async with lock:
            module, data = await source()
            if not module:
                observation = await simulator.observe()
                lab = simulator.get_lab()
                # Acceptance precedes the actual switch by at least 20 simulated ms.
                # Never label a cancelled row, or a newer row than the sample, as applied.
                applied = next((row["sequence"] for row in reversed(lab.action_log)
                                if row.get("applied") and not row.get("cancelled")
                                and row["apply_t_s"] <= observation["t_s"]), None)
                info = dict(control_sequence=applied, pilot_epoch=lab.pilot_epoch)
                if observation.get("configuration", {}).get("airframe_variant") in ("r6", "r6-argon-20261103"):
                    # Laboratory.integrate uses the acceptance time of the last control.
                    info.update(command_mode="feather_collective_on_expiry", command_lease_s=5.0,
                                command_lease_remaining_s=round(max(0., 5. - (observation["t_s"] - lab.last_command_time)), 3))
                return dict(observation, **info)
            serial += 1
            data.update(observation_id=serial, pilot_epoch=seat["pilot_epoch"])
            if not data["paused"] and seat["pilot_owner"]:
                samples.append((serial, data["t_s"]))
            record("observation",data)
            return data

    @router.post("/api/objective")
    async def objective(request: dict):
        async with lock:
            module, data = await source()
            if not module:
                return await simulator.set_objective(request)
            reject_unless(request.get("run_id")==data["run_id"], "Flight changed")
            text = request.get("text")
            reject_unless(isinstance(text,str) and 1<=len(text.strip())<=1000,"Invalid objective",422)
            seat["objective"] = dict(id=uuid.uuid4().hex,run_id=data["run_id"],text=text.strip(),status="pending")
            record("objective",seat["objective"])
            return seat["objective"]

    @router.post("/api/action")
    async def action(request: Request):
        # A sender still uploading a command must not hold up operator pause.
        # Request.json() below and in the stock handler reuse this cached body.
        await request.body()
        async with lock:
            module, data = await source()
            if not module:
                simulator.require_stock_controls()
                # The operator can pause after the pilot checked status. Fence
                # new Colin inputs under the operator lock, without changing
                # manual control or cancelling inputs accepted before pause.
                lab = simulator.get_lab()
                reject_unless(not (lab.paused and lab.authority == "colin"),
                              "Flight paused. Resume and observe again before issuing pilot controls.")
                return await simulator.action(request)
            try:
                body = await request.json()
                # The JSON decoder also accepts NaN and overflowing exponents.
                # Reject them before writing a receipt or changing actuator state.
                json.dumps(body, allow_nan=False)
            except (ValueError, RecursionError):
                raise HTTPException(422, "Invalid command JSON")
            reject_unless(isinstance(body,dict), "Expected a command",422)
            family = data["vehicle_family"]
            reject_unless(not data["paused"] and body.get("authority")==seat["authority"]=="colin" and
                          seat["pilot_owner"] and body.get("pilot_id")==seat["pilot_owner"] and
                          body.get("pilot_run_id")==data["run_id"]==body.get("expected_run_id") and
                          type(body.get("pilot_epoch")) is int and body["pilot_epoch"]==seat["pilot_epoch"],
                          "Current mission and pilot seat required")
            keys = body.keys()-ENVELOPE
            reason = body.get("reason")
            heartbeat = family == "harpie" and data.get("launch_assist") and not keys
            reject_unless(body.get("schema")==SCHEMAS[family] and (keys or heartbeat) and keys<=FIELDS[family]
                          and isinstance(reason,str) and 3<=len(reason.strip())<=2000, "Invalid pilot action",422)
            oid = body.get("observation_id")
            stamp = dict(samples).get(oid) if type(oid) is int else None
            error = observation_error(None if stamp is None else {"t_s":stamp},data["t_s"],data["run_id"],
                                      body["expected_run_id"],body["pilot_run_id"],oid,seat["last_id"])
            reject_unless(not error,error)
            controls = {k:body[k] for k in keys}
            controls.update(run_id=data["run_id"], sequence=data["control_sequence"]+1,
                            authority_revision=data["authority_revision"])
            record("requested",body)
            after = await resolve(module.pilot(simulator,controls))
            seat["last_id"] = oid
            record("readback",after)
            return dict(accepted=True, sequence=controls["sequence"], apply_t_s=after["t_s"])

    simulator.app.router.routes[0:0] = router.routes
