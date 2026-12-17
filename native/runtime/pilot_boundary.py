"""Role boundary for native Meridian. The exported pilot credential is never a cockpit credential."""
import asyncio
import hmac
import json
import math
import time

import placement_policy
from collections import OrderedDict

from fastapi.responses import JSONResponse

STATUS = set("run_id active paused authority pilot_owner pending_pilot pilot_epoch vehicle_family airframe_variant objective".split())
ROUTES = {("GET", "/api/pilot/status"), ("GET", "/api/observe"),
          ("POST", "/api/pilot/handover"), ("POST", "/api/action")}
INSTRUMENTS = set("""
t_s gnss_xy_m baro_m radar_altimeter_m airspeed_m_s velocity_world_m_s velocity_body_m_s attitude_deg
body_rates_deg_s weight_on_wheels fan_rpm pod_tilt_deg leg_extension_m wing_state flap_deg canard_pitch_deg
generator_kw buffer_soc fuel_kg stability_mode warning_lamps faults observation_id run_id vehicle_family
launch_assist launch_phase airspeed_mps roll_pitch_heading_deg heading_deg speed_mps control_sequence
attitude_xyz_deg gyro_body_deg_s gnss_velocity_mps radar_clearance_m rotor_rpm collective_feedback_deg
tilt_feedback_deg gear_compression_m cabin_feedback_deg cabin_heading_body_deg cabin_level_enabled
cabin_level_powered cabin_level_limited engine_shaft_kw velocity_body_mps shaft_torque_nm
time_scale active paused authority authority_revision pilot_epoch tyre_contact radar_altimeter_ground_reference_m
leg_compression_m aileron_deg canard_fold_deg power_unmet_kw saturated_surfaces ecu_mode command_lease_s
command_lease_remaining_s command_mode
""".split())
SENSORS = set("""rotor_rpm shaft_power_kw wing_sweep_deg cradle_world_roll_deg depth_m keel_clearance_m
boost_remaining_s mode steer_deg front_normal_n rear_normal_n tyre_clearance_m rear_drive_torque_nm
front_brake_torque_nm road_wheel_power_kw stand_rad stand_contact stand_rate_rad_s""".split())
CONTROLS = set("""engine throttle tilt_deg collective_deg collective pitch roll yaw rudder_deg aileron_deg
elevator_deg differential_thrust reverse_bucket ski_incidence_deg ski_differential_deg aft_ski_incidence_deg
ecu_assist posture flap_deg canard_pitch_deg leg_extension_m pod_tilt_deg wing_deg brakes wheel_drive
canard_fold_deg thrust steering brake booster_throttle aileron_trim_deg vertical_speed_m_s stability_mode wing canard_fold airbrake power lift stand_deployed mode overboost roll_rate_deg_s wing_sweep_mode
wing_collective_deg wing_diff_deg xtail_pitch_deg xtail_yaw_deg xtail_roll_deg cmg_mode cradle_mode
trim_ballast_l depth_hold_m desaturate_cmg zero_power""".split())


def safe_value(v):
    if isinstance(v, list):
        return len(v) <= 64 and all(safe_value(i) for i in v)
    return v is None or isinstance(v, (str, bool, int)) or isinstance(v, float) and math.isfinite(v)


def fields(body, names):
    if not isinstance(body, dict):
        return {}
    return {k: v for k, v in body.items() if k in names and safe_value(v)}


def project_structured(packet, data):
    if not isinstance(data, dict):
        return
    for field, keys in (
        ("attitude_deg", ("roll", "pitch", "yaw")),
        ("body_rates_deg_s", ("p", "q", "r")),
        ("wing_state", ("left", "right")),
    ):
        raw = data.get(field)
        if not isinstance(raw, dict):
            continue
        clean = {}
        for key in keys:
            value = raw.get(key)
            if field == "wing_state":
                if type(value) is str:
                    clean[key] = value
            elif type(value) is int or (type(value) is float and math.isfinite(value)):
                clean[key] = value
        packet[field] = clean


def project(path, data):
    if path in ("/api/pilot/status", "/api/pilot/handover"):
        allowed = STATUS if path.endswith("/status") else {"run_id", "pilot_id", "pilot_epoch", "epoch", "objective", "pending"}
        result = fields(data, allowed)
        if isinstance(data.get("objective"), dict):
            result["objective"] = fields(data["objective"], {"id", "run_id", "text", "status"})
        return result
    if path == "/api/action":
        return fields(data, {"accepted", "sequence", "apply_t_s"})
    packet = fields(data, INSTRUMENTS)
    project_structured(packet, data)
    for key, keys in (("mission", {"departure", "destination", "departure_heading_deg", "landing_requested"}),
                      ("configuration", {"airframe_variant", "config_sha256"}),
                      ("vehicle_sensors", SENSORS), ("command", CONTROLS),
                      ("actuator_feedback_deg", {"rudder","aileron","elevator","aft_ski","port_ski","stbd_ski"})):
        if key in data:
            packet[key] = fields(data[key], keys)
    limits = data.get("surface_limits")
    if isinstance(limits, dict):
        packet["surface_limits"] = {key: fields(entry, {"min","max","unit","rate_per_s","rate_deg_s","max_deg"})
                                    for key,entry in limits.items() if key in CONTROLS and isinstance(entry,dict)}
    return packet


def blocked(message="Operation unavailable in this mode", code=403):
    return JSONResponse({"detail": message}, status_code=code)


class PilotBoundary:
    def __init__(self, cockpit, pilot, developer, status, invalidate):
        self.cockpit, self.pilot, self.developer = cockpit, pilot, developer
        self.status, self.invalidate = status, invalidate
        self.lock = asyncio.Lock()
        self.diagnosing = False
        self.reviewed_runs = set()  # IDs only, including parked sessions revisited in this process.
        self.owner = self.sample = None
        self.receipts = OrderedDict()
        self.parked = {}
        self.policy = dict(placement="free", altitude=True, pointer=True, ai=True, recording=True)
        self.owner_mode = True
        self.starts, self.locked = (), None
        self.last_sample = None

    def authorized(self, req, token):
        return token and hmac.compare_digest(req.headers.get("authorization","").encode(), ("Bearer "+token).encode())

    async def pilot_request(self, req, next_call):
        path = req.url.path
        if (req.method, path) not in ROUTES or self.diagnosing:
            return blocked()
        client = req.headers.get("x-vtx-pilot-client", "")
        if len(client) != 64 or any(c not in "0123456789abcdef" for c in client):
            return blocked()
        state = await self.status()
        run = (state.get("run_id"), state.get("pilot_epoch"))
        if path != "/api/pilot/status" and (not state.get("active") or state.get("authority") != "colin"):
            return blocked("The operator must assign a live AI seat")
        if req.method == "POST":
            try:
                body = await req.json()
            except ValueError:
                return blocked()
            if not isinstance(body, dict):
                return blocked()
            if path == "/api/pilot/handover":
                if state.get("pilot_owner") or state.get("pending_pilot") or not state.get("paused"):
                    return blocked("Pause and release the occupied seat before reassignment", 409)
                if body.get("run_id") != run[0] or body.get("expected_epoch") != run[1]:
                    return blocked()
            else:
                if (self.owner != (client, run) or state.get("paused") or body.get("authority") != "colin"
                        or body.get("expected_run_id") != run[0] or body.get("pilot_run_id") != run[0]
                        or body.get("pilot_epoch") != run[1] or body.get("pilot_id") != state.get("pilot_owner")
                        or not self.sample or self.sample[0] != body.get("observation_id")
                        or time.monotonic() - self.sample[1] > 5.0):
                    return blocked("Fresh instruments and the current pilot seat are required", 409)
        # Authenticate only the allowlisted operation to the existing inner application.
        req.scope["headers"] = [(k,v) for k,v in req.scope["headers"] if k.lower() not in
                                (b"authorization", b"cookie", b"x-vtx-pilot-client")]
        req.scope["headers"].append((b"authorization", ("Bearer "+self.cockpit).encode()))
        response = await next_call(req)
        if response.status_code != 200:
            return blocked("Pilot operation refused. Review the current seat and instruments.", response.status_code)
        raw = json.loads(b"".join([chunk async for chunk in response.body_iterator]))
        result = project(path, raw)
        if path == "/api/action":
            self.sample = None
        elif path == "/api/pilot/handover":
            self.owner = (client, (run[0], result.get("pilot_epoch", result.get("epoch"))))
            self.sample = None
        elif path == "/api/observe" and self.owner == (client, run) and not state.get("paused"):
            if result.get("run_id") != run[0] or result.get("pilot_epoch") != run[1]:
                return blocked("Pilot changed during observation", 409)
            oid = result.get("observation_id")
            if oid is None or type(oid) not in (str, int):
                return blocked("No observation identifier", 409)
            if self.last_sample != (run, oid):
                self.last_sample = (run, oid)
                self.sample = (oid, time.monotonic())
        # Inspection revokes the seat. A new epoch cannot certify an isolated pilot context.
        if run[0] in self.reviewed_runs:
            result["engineering_only"] = True
        return JSONResponse(result)

    async def transition(self, req):
        if req.method != "POST" or not self.authorized(req, self.developer):
            return blocked()
        try:
            body = await req.json()
        except ValueError:
            return blocked("Invalid request", 400)
        if not isinstance(body,dict):
            return blocked()
        if req.url.path == "/api/native/permissions":
            policy = body.get("policy", {})
            if (not isinstance(policy,dict) or set(policy) != set(self.policy) or policy["placement"] not in ("free", "presets", "locked")
                    or any(type(policy[k]) is not bool for k in policy if k != "placement")
                    or type(body.get("owner")) is not bool):
                return blocked("Invalid permission set", 422)
            try:
                starts = placement_policy.parse_starts(body.get("starts", []))
                locked = placement_policy.parse_starts([body["locked_start"]])[0] if body.get("locked_start") else None
            except ValueError:
                return blocked("Invalid approved start", 422)
            if not body["owner"] and ((policy["placement"] == "locked" and not locked)
                                      or (policy["placement"] == "presets" and not starts)):
                return blocked("Select an approved start first", 422)
            self.starts, self.locked = starts, locked
            self.policy, self.owner_mode = policy, body["owner"]
            return JSONResponse(body)
        state = await self.status()
        if not state.get("active") or not state.get("paused") or body.get("run_id") != state.get("run_id"):
            return blocked("Pause the current run first", 409)
        if type(body.get("inspect")) is not bool:
            return blocked()
        if body["inspect"]:
            try:
                await self.invalidate()
            except OSError:
                return blocked("Cannot preserve the engineering classification", 503)
            self.reviewed_runs.add(state["run_id"])
            self.owner = self.sample = None
        self.diagnosing = body["inspect"]
        return JSONResponse({"diagnostics": self.diagnosing, "engineering_only": True})

    async def dispatch(self, req, next_call):
        path = req.url.path
        if self.authorized(req, self.pilot):
            async with self.lock:
                return await self.pilot_request(req, next_call)
        if path in ("/api/native/diagnostics", "/api/native/permissions"):
            async with self.lock:
                return await self.transition(req)
        if not self.authorized(req, self.cockpit):
            return blocked()
        if req.method == "POST" or path.startswith(("/api/experiment", "/api/runs", "/api/data", "/api/native/flight-records")):
            async with self.lock:
                return await self.cockpit_request(req, next_call)
        return await self.cockpit_request(req, next_call)

    async def cockpit_request(self, req, next_call):
        path = req.url.path
        if path in ("/api/pilot/handover", "/api/objective", "/api/complete-objective"):
            return blocked()
        if path.startswith(("/api/experiment", "/api/runs", "/api/data", "/api/native/flight-records")):
            state = await self.status()
            if state.get("active") and (not state.get("paused") or not self.diagnosing or req.method != "GET"):
                return blocked("Pause and enter diagnostics first")
        if req.method != "POST":
            return await next_call(req)
        try:
            body = await req.json() if await req.body() else {}
        except ValueError:
            return blocked("Invalid request", 400)
        if not isinstance(body, dict):
            return blocked()
        if path == "/api/action" and body.get("authority") == "colin":
            return blocked()
        action = body.get("action")
        adapter = path in ("/api/native/meridian-vehicle", "/api/native/harbour/action")
        slot = "harpie" if path.startswith("/api/harpie/") else path
        beginning = (adapter and action == "start") or path == "/api/harpie/start"
        if self.diagnosing and not (adapter and action == "poll" and "command" not in body):
            return blocked("Leave diagnostics first", 409)
        if not self.owner_mode:
            policy = self.policy
            if body.get("authority") == "colin" and not policy["ai"]:
                return blocked()
            if body.get("engineering_recording") and not policy["recording"]:
                return blocked()
            if beginning and (policy["placement"] != "free" or not policy["altitude"]):
                parked = self.parked.get(slot)
                if parked is None or not placement_policy.allows(self.starts, self.locked, policy["placement"],
                        parked, altitude=policy["altitude"], pointer=policy["pointer"]):
                    return blocked("Confirm an approved departure before starting")
            if "placement_id" in body:
                value = body["placement_id"]
                if not isinstance(value, str) or len(value) != 32 or any(c not in "0123456789abcdef" for c in value):
                    return blocked("Invalid placement request")
            if ("departure" in body or path in ("/api/mission", "/api/harpie/place")
                    or body.get("action") == "place" or "placement_id" in body):
                candidate = dict(body, start=body.get("departure"), heading_deg=body.get("departure_heading_deg"))
                if "surface_z_m" in body and not policy["pointer"] and policy["placement"] == "free":
                    return blocked()
                if not placement_policy.allows(self.starts, self.locked, policy["placement"], candidate,
                                               altitude=policy["altitude"], pointer=policy["pointer"]):
                    return blocked("This departure is not approved")
            if policy["placement"] != "free" and path in ("/api/retry", "/api/restart-flight"):
                return blocked("Use an approved start")
        key = body.get("placement_id")
        if not key or path == "/api/mission":
            response = await next_call(req)
            if response.status_code == 200:
                if beginning or path == "/api/mission":
                    self.receipts.clear()
                if path in ("/api/harpie/select","/api/harpie/leave") or (adapter and action in ("select","activate","restart","end")):
                    self.parked.pop(slot,None)
                if path == "/api/harpie/place" or (adapter and action == "place"):
                    self.parked[slot] = dict(body, start=body.get("departure"), heading_deg=body.get("departure_heading_deg"))
            return response
        if not isinstance(key, str) or len(key)>128:
            return blocked()
        # Coalesce Retries without re-running any plant reset or replaying superseded views.
        fingerprint = (path,json.dumps(body, sort_keys=True))
        if key in self.receipts:
            prior, data = self.receipts[key]
            if prior != fingerprint or data is None:
                return blocked("Placement superseded",409)
            return JSONResponse(data)
        response = await next_call(req)
        if response.status_code != 200:
            return response
        data = json.loads(b"".join([chunk async for chunk in response.body_iterator]))
        if self.receipts:
            last = next(reversed(self.receipts))
            self.receipts[last] = (self.receipts[last][0], None)
        self.receipts[key] = (fingerprint,data)
        if adapter or path == "/api/harpie/place":
            self.parked[slot] = dict(body, start=body.get("departure"), heading_deg=body.get("departure_heading_deg"))
        if len(self.receipts)>128:
            self.receipts.popitem(last=False)
        return JSONResponse(data)


def install(simulator, cockpit, pilot, developer):
    status = next(route.endpoint for route in simulator.app.routes if getattr(route, "path", None) == "/api/pilot/status")
    # Set before the first Laboratory is constructed, including startup recovery.
    if hasattr(simulator, "Laboratory"):
        simulator.Laboratory.scoped_checkpoint_seats = True
    boundary = PilotBoundary(cockpit, pilot, developer, status, simulator.invalidate_pilot)
    boundary.reviewed_runs = getattr(simulator, "reviewed_runs", boundary.reviewed_runs)
    simulator.app.middleware("http")(boundary.dispatch)
    return boundary
