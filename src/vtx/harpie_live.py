"""Manual Harpie on the active, pinned Vaderland Playgrounds world."""

from __future__ import annotations

import asyncio
from dataclasses import asdict, replace
from datetime import datetime, timezone
from hashlib import sha256
import json
import math
from pathlib import Path
import time
from typing import Annotated, Literal
from uuid import uuid4

from fastapi import APIRouter, HTTPException
import mujoco
import numpy as np
from pydantic import BaseModel, ConfigDict, Field

import harpie_study
from harpie_study.anthropometry import POSTURE_LIBRARY_RAD
from harpie_study.components import harpie_zipline_concept_config
from harpie_study.environment import EXPECTED_MUJOCO_VERSION, SIM_TIMESTEP_S, northwest_cirque_environment
from harpie_study.flight_controller import FlightControlCommand, HarpieFlightController
from harpie_study.simulator import HarpieMuJoCoSimulator
from harpie_study.spec_builder import build_harpie_asset_spec

from .cirque_stage import STAGE_FINGERPRINT
from .playgrounds import ENVIRONMENT as WORLD_ID
from .world import world_fingerprint


VARIANT = "harpie-zipline-concept"
LABEL = "Harpie · Cirque manual prototype"
WORLD_SHA256 = "3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c"
WORLD_PINS = {WORLD_ID: WORLD_SHA256,
              "vaderland-33-loop-approaches": "3246de7571f50e2af2fb7edaf41094db32ff590ca3ff6275e69efde70e85d607"}
STUDY_REVISION = "8d04aa11346af4c8400b67574584490e479e4146"
STUDY_SOURCE_SHA256 = "dc86c7c02e0c4671f40cae1040be23a976b8bc8c09a0afe7b52639e9f8e26bf1"
ASSET_XML_SHA256 = "7645f07a785e7130190a0af0abfd413a01753655299a31bc7be2ae5c89a508e4"
RENDER_ASSET = "/assets/harpie-zipline-physics.glb"
RENDER_ASSET_SHA256 = "43760d2c3f1005493dfe916133f1a0fd86b065c35a0f90060487e0cee65bb5d0"
RELEASE_SPEED_MPS = 4.0
SURFACE_RATE_RAD_S = math.radians(170.0)
POSTURE_RATE_RAD_S = 1.8
CONTROL_LEASE_S = 1.0
OUTER_CLEARANCE_M = 5.0
WEATHER = Literal["calm", "headwind", "crosswind-gust"]
POSTURE = Literal["standing", "swan_dive", "horizontal_prone"]


class Intent(BaseModel):
    model_config = ConfigDict(extra="forbid")


class Selection(Intent):
    weather: WEATHER = "calm"


class RunRequest(Intent):
    run_id: Annotated[str, Field(min_length=1, max_length=64)]


class Controls(RunRequest):
    sequence: Annotated[int, Field(ge=0, le=2**53 - 1, strict=True)]
    pitch: Annotated[float, Field(ge=-1.0, le=1.0, allow_inf_nan=False, strict=True)] = 0.0
    roll: Annotated[float, Field(ge=-1.0, le=1.0, allow_inf_nan=False, strict=True)] = 0.0
    yaw: Annotated[float, Field(ge=-1.0, le=1.0, allow_inf_nan=False, strict=True)] = 0.0
    throttle: Annotated[float, Field(ge=0.0, le=1.0, allow_inf_nan=False, strict=True)] = 0.18
    posture: POSTURE = "standing"


class Pause(RunRequest):
    paused: Annotated[bool, Field(strict=True)]


class Leave(Intent):
    run_id: Annotated[str, Field(min_length=1, max_length=64)] | None = None


def _hash_json(value) -> str:
    return sha256(json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()).hexdigest()


def _study_source_sha256():
    study = Path(harpie_study.__file__).parent
    digests = []
    for path in sorted(study.glob("*.py")):
        content = path.read_bytes().replace(b"\r\n", b"\n")
        digests.append(f"{path.name} {sha256(content).hexdigest()}\n")
    listing = "".join(digests)
    return sha256(listing.encode("ascii")).hexdigest()


def prepare_flight(world, weather: WEATHER):
    """Prove local parity, then build on the actual displayed world."""
    if world.id not in WORLD_PINS or world_fingerprint(world) != WORLD_PINS[world.id]:
        raise ValueError("Harpie requires the pinned Vaderland Playgrounds world.")
    if mujoco.__version__ != EXPECTED_MUJOCO_VERSION:
        raise ValueError(f"Harpie requires MuJoCo {EXPECTED_MUJOCO_VERSION}.")
    if _study_source_sha256() != STUDY_SOURCE_SHA256:
        raise ValueError("The Harpie physics sources differ from the linked study.")
    source = northwest_cirque_environment()
    study_world = source.terrain_world
    if world_fingerprint(study_world) != STAGE_FINGERPRINT:
        raise ValueError("The original Cirque survey fingerprint changed.")
    east, north = source.launch_direction_enu
    wind, gust = (0.0, 0.0, 0.0), (0.0, 0.0, 0.0)
    if weather == "headwind":
        wind = (-10.0 * east, -10.0 * north, 0.0)
    elif weather == "crosswind-gust":
        wind, gust = (-8.0 * north, 8.0 * east, 0.0), (-4.0 * north, 4.0 * east, -5.0)
    environment = replace(
        source, env_id=world.id, label=world.label, terrain_world=world,
        steady_wind_enu_m_s=wind, gust_amplitude_enu_m_s=gust,
        gust_start_s=16.0 if weather == "crosswind-gust" else 0.0,
        gust_duration_s=3.0 if weather == "crosswind-gust" else 0.0,
    )
    x0, x1, y0, y1 = source.survey_obstacle_bounds_m
    if (world.half, world.n) != (study_world.half, study_world.n):
        raise ValueError("The Cirque terrain lattice changed.")
    step = 2.0 * world.half / (world.n - 1)
    first_x, first_y = [math.floor((v + world.half) / step) for v in (x0, y0)]
    last_x, last_y = [math.ceil((v + world.half) / step) + 1 for v in (x1, y1)]
    local = np.ascontiguousarray(world.heights[first_y:last_y, first_x:last_x], dtype="<f8")
    originals = study_world.heights[first_y:last_y, first_x:last_x]
    obstacles = environment.survey_obstacles()
    if (not np.array_equal(local, originals)
            or world.heights.min() != study_world.heights.min()
            or world.heights.max() != study_world.heights.max()
            or obstacles != source.survey_obstacles()
            or world.vaderland["cirque_stage"] != study_world.vaderland["cirque_stage"]):
        raise ValueError("The active terrain, obstacle or ledge survey differs from the reviewed Cirque.")
    config = harpie_zipline_concept_config()
    xml = build_harpie_asset_spec(config).to_xml()
    if sha256(xml.encode()).hexdigest() != ASSET_XML_SHA256:
        raise ValueError("The Harpie assembly differs from the pinned 19-hinge model.")
    simulator = HarpieMuJoCoSimulator(environment, config, release_speed_m_s=RELEASE_SPEED_MPS)
    proof = dict(
        source_study_sha256=STUDY_SOURCE_SHA256, source_study_world_sha256=STAGE_FINGERPRINT,
        displayed_world_sha256=WORLD_PINS[world.id],
        terrain_samples_shape=list(local.shape), terrain_sha256=sha256(local.tobytes()).hexdigest(),
        obstacle_count=len(obstacles), obstacles_sha256=_hash_json(obstacles),
        physics_scene_sha256=sha256(simulator.scene_spec.to_xml().encode()).hexdigest(),
    )
    return simulator, proof


def _approach(target: float, previous: float, delta: float) -> float:
    return min(previous + delta, max(previous - delta, target))


class HarpieSession:
    """One manual session. The caller advances it on the shared physics clock."""

    def __init__(self, data_root=None):
        self.data_root = data_root
        self.stage = "unselected"
        self.active = False
        self.paused = False
        self.run_id = None
        self.simulator = None
        self.weather = None
        self.world = None
        self.proof = None
        self.outcome = None
        self.pause_reason = None
        self.last_command_time = 0.0
        self.sequence = -1
        self.controls = None
        self.accumulator = 0.0
        self.discarded_wall_s = 0.0
        self.frames = 0
        self.log_path = None
        self.provenance = None
        self.pitch_targets = {}
        self.yaw_targets = {}
        self.elevon_targets = {}
        self.posture_targets = dict(POSTURE_LIBRARY_RAD["standing"])

    @property
    def engaged(self):
        return self.stage != "unselected"

    def select(self, world, weather, simulator, proof):
        self.world = world
        self.weather = weather
        self.simulator = simulator
        self.proof = proof
        self.stage = "ready"
        self.provenance = dict(
            variant=VARIANT, revision=STUDY_REVISION, render_asset=RENDER_ASSET,
            render_asset_sha256=RENDER_ASSET_SHA256, model_xml_sha256=ASSET_XML_SHA256,
            config_sha256=_hash_json(asdict(simulator.config)),
        )
        engine_names = tuple(simulator.propulsion.engines)
        self.pitch_targets = dict.fromkeys(engine_names, 0.0)
        self.yaw_targets = dict.fromkeys(engine_names, 0.0)
        self.elevon_targets = dict.fromkeys(("left", "right"), 0.0)

    def _log(self, event, **fields):
        if self.log_path is None:
            return
        row = dict(event=event, run_id=self.run_id, t_s=float(self.simulator.data.time), **fields)
        with (self.log_path / "events.jsonl").open("a", encoding="utf-8") as stream:
            stream.write(json.dumps(row, allow_nan=False) + "\n")

    def start(self):
        if self.stage != "ready":
            raise HTTPException(409, "Prepare the pinned Harpie release before starting.")
        start_time = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S")
        run_id = f"harpie-{start_time}-{uuid4().hex[:8]}"
        if self.data_root is not None:
            path = Path(self.data_root()) / "evidence" / "harpie-flights" / run_id
            path.mkdir(parents=True, exist_ok=False)
            (path / "metadata.json").write_text(json.dumps({
                "variant": VARIANT, "config_sha256": self.provenance["config_sha256"],
                "study_revision": STUDY_REVISION, "weather": self.weather, "proof": self.proof,
                "release_position_enu_m": self.simulator.release_position_enu_m,
                "release_speed_mps": RELEASE_SPEED_MPS, "flight_control": "manual surfaces and throttle",
            }, indent=2), encoding="utf-8")
            self.log_path = path
        self.run_id = run_id
        self.controls = Controls(run_id=run_id, sequence=0)
        self.last_command_time = time.monotonic()
        self.stage, self.active = "flying", True
        self._log("manual_free_release")
        return self.view()

    def _require_run(self, run_id):
        if run_id != self.run_id or not self.active:
            raise HTTPException(409, "The Harpie flight is no longer active.")

    def command(self, controls: Controls):
        self._require_run(controls.run_id)
        if controls.sequence <= self.sequence:
            raise HTTPException(409, "The Harpie control sample is stale.")
        self.controls, self.sequence = controls, controls.sequence
        self.last_command_time = time.monotonic()
        return self.view()

    def set_paused(self, request: Pause):
        self._require_run(request.run_id)
        self.paused = request.paused
        self.pause_reason = "operator" if request.paused else None
        self.accumulator = 0.0
        self.last_command_time = time.monotonic()
        self._log("paused" if request.paused else "resumed")
        return self.view()

    def end(self, outcome):
        self.active, self.paused = False, False
        self.stage, self.outcome = "ended", outcome
        self.pause_reason = None
        self._log("ended", outcome=outcome)

    def leave(self, run_id):
        if self.active or self.stage == "loading":
            raise HTTPException(409, "Wait for preparation or end the active Harpie flight before leaving.")
        if run_id != self.run_id:
            raise HTTPException(409, "The Harpie selection changed. Refresh before leaving.")
        self.__init__(self.data_root)
        return self.view()

    def _manual_actuators(self):
        controls = self.controls
        config = self.simulator.config
        pitch_limit, yaw_limit = map(math.radians, (config.tvc_pitch_limit_deg, config.tvc_yaw_limit_deg))
        elevon_limit = math.radians(config.elevon_max_deg)
        max_delta = SIM_TIMESTEP_S * SURFACE_RATE_RAD_S

        # Use the surveyed study's signed differential surface allocation. The
        # input is the pilot stick directly. No attitude controller is called.
        for side, sign in (("left", 1.0), ("right", -1.0)):
            engine = "dorsal_" + side
            pitch = pitch_limit * float(np.clip(-0.98 * controls.pitch + sign * 0.34 * controls.roll, -1.0, 1.0))
            elevon = elevon_limit * float(np.clip(-0.85 * controls.pitch + sign * 0.65 * controls.roll, -1.0, 1.0))
            self.pitch_targets[engine] = _approach(pitch, self.pitch_targets[engine], max_delta)
            self.yaw_targets[engine] = _approach(yaw_limit * controls.yaw, self.yaw_targets[engine], max_delta)
            self.elevon_targets[side] = _approach(elevon, self.elevon_targets[side], max_delta)
        for name, target in POSTURE_LIBRARY_RAD[controls.posture].items():
            self.posture_targets[name] = _approach(target, self.posture_targets[name], SIM_TIMESTEP_S * POSTURE_RATE_RAD_S)
        return FlightControlCommand("manual", dict.fromkeys(self.pitch_targets, controls.throttle),
                                    self.pitch_targets, self.yaw_targets, self.elevon_targets, self.posture_targets)

    def advance_wall(self, elapsed_s):
        if not self.active or self.paused:
            return
        if time.monotonic() - self.last_command_time > CONTROL_LEASE_S:
            self.paused, self.pause_reason = True, "control_link_expired"
            self.accumulator = 0.0
            self._log("paused", reason=self.pause_reason)
            return
        backlog = self.accumulator + max(elapsed_s, 0.0)
        self.accumulator = min(backlog, 0.25)
        self.discarded_wall_s += backlog - self.accumulator
        sim = self.simulator
        steps = min(int((self.accumulator + 1e-12) / SIM_TIMESTEP_S), 8)
        for _ in range(steps):
            sim.step(self._manual_actuators())
            self.accumulator = max(0.0, self.accumulator - SIM_TIMESTEP_S)
            self.frames += 1
            if sim.contact_summary()["terrain_contact"]:
                self.end("terrain_contact")
                break
            x, y = sim.com_world_m()[:2]
            xmin, xmax, ymin, ymax = sim.env.survey_obstacle_bounds_m
            if not (xmin + OUTER_CLEARANCE_M < x < xmax - OUTER_CLEARANCE_M
                    and ymin + OUTER_CLEARANCE_M < y < ymax - OUTER_CLEARANCE_M):
                self.end("left_verified_collision_area")
                break
            if self.log_path is not None and self.frames % 40 == 0:
                self._log("manual_frame", controls=self.controls.model_dump(), telemetry=self.view()["harpie"])

    def view(self):
        common = dict(engaged=self.engaged, stage=self.stage, active=self.active,
                      paused=self.paused, run_id=self.run_id, authority="manual", time_scale=1.0)
        if self.simulator is None:
            return common
        sim = self.simulator
        model, data = sim.model, sim.data
        free = model.joint("harpie_free").id
        qpos = int(model.jnt_qposadr[free])
        qvel = int(model.jnt_dofadr[free])
        position = data.qpos[qpos:qpos + 3].tolist()
        quat = data.qpos[qpos + 3:qpos + 7].tolist()
        velocity = data.qvel[qvel:qvel + 3].tolist()
        joints = {model.joint(index).name.removeprefix("harpie_"): float(data.qpos[model.jnt_qposadr[index]])
                  for index in range(model.njnt) if index != free}
        attitude = HarpieFlightController.compute_attitude_and_rates(
            data.xmat[sim.torso_body_id].reshape(3, 3), sim.torso_omega_world_rad_s(),
            sim.com_velocity_world_m_s(),
        )
        # Only the study's stateless frame projection is reused. It measures
        # azimuth clockwise from East, so convert that to compass North.
        attitude_deg = [math.degrees(attitude[key]) for key in ("roll_rad", "pitch_rad", "yaw_rad")]
        attitude_deg[2] = (90.0 + attitude_deg[2]) % 360.0
        env = dict(key=self.world.id, id=self.world.id, version=self.world.version, seed=self.world.seed,
                   half_m=self.world.half, displayed_world_sha256=WORLD_PINS[self.world.id], label=self.world.label,
                   default_departure=self.world.default_departure, default_destination=self.world.default_destination)
        truth = dict(variant=VARIANT, t_s=float(data.time), position_enu_m=position,
                     quaternion_wxyz=quat, velocity_enu_m_s=velocity, joint_rad=joints,
                     body_poses={"airframe": {"position": position, "quaternion_wxyz": quat}},
                     provenance=self.provenance)
        observation = dict(observation_id=self.frames, t_s=float(data.time), baro_m=position[2],
                           gnss_velocity_mps=velocity, airspeed_mps=float(sim._last_airspeed_m_s),
                           roll_pitch_heading_deg=attitude_deg,
                           configuration={"airframe_variant": VARIANT, "config_sha256": self.provenance["config_sha256"],
                                          "airframe_revision": STUDY_REVISION})
        details = dict(weather=self.weather, control_sequence=self.sequence,
                       controls=self.controls.model_dump() if self.controls is not None else None,
                       actuators={**joints}, propulsion=sim.propulsion.summary(), contact=sim.contact_summary(),
                       clearance_m=sim.terrain_clearance_m(sim.com_world_m()), clearance_reference="centre_of_mass",
                       outcome=self.outcome, clock_lag_s=self.accumulator, discarded_wall_s=self.discarded_wall_s,
                       pause_reason=self.pause_reason, physics_frames=self.frames,
                       initial_release_speed_mps=RELEASE_SPEED_MPS, physics_hz=400, proof=self.proof)
        return {**common, "mode": "live" if self.active else "inspection",
                "inspection_selection_known": True, "environment": env, "observation": observation,
                "rendering_truth": truth, "harpie": details}


def harpie_router(session: HarpieSession, world, stock_active):
    router = APIRouter(prefix="/api/harpie")

    @router.get("")
    async def view():
        return session.view()

    @router.post("/select")
    async def select(request: Selection = Selection()):
        if stock_active():
            raise HTTPException(409, "Save or end the current stock flight before selecting Harpie.")
        if session.engaged:
            raise HTTPException(409, "Leave the previous Harpie selection before preparing another.")
        active_world = world()
        session.stage = "loading"
        try:
            simulator, proof = await asyncio.to_thread(prepare_flight, active_world, request.weather)
            if stock_active() or world() is not active_world:
                raise ValueError("The active aircraft or world changed while Harpie was preparing.")
            session.select(active_world, request.weather, simulator, proof)
        except ValueError as error:
            raise HTTPException(409, str(error)) from error
        finally:
            if session.stage == "loading":
                session.stage = "unselected"
        return session.view()

    @router.post("/start")
    async def start():
        if stock_active() or world() is not session.world:
            raise HTTPException(409, "The reviewed world and exclusive aircraft selection are required.")
        return session.start()

    @router.post("/command")
    async def command(request: Controls):
        return session.command(request)

    @router.post("/pause")
    async def pause(request: Pause):
        return session.set_paused(request)

    @router.post("/end")
    async def end(request: RunRequest):
        session._require_run(request.run_id)
        session.end("ended_by_pilot")
        return session.view()

    @router.post("/leave")
    async def leave(request: Leave = Leave()):
        return session.leave(request.run_id)

    return router
