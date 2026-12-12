"""Native Harpie routes. Retain the authenticated app and its one physics clock."""

from __future__ import annotations

import asyncio
from datetime import datetime, timezone
import json
import math
import time
from typing import Annotated, Literal
from uuid import uuid4

from fastapi import APIRouter, HTTPException
from pydantic import Field, ValidationError

from vtx import harpie_live as h
from harpie_visual import instruments_and_flow
from harpie_launch import GroundLaunch, pilot_trim, prepare_grounded, sites


Coordinate = Annotated[float, Field(allow_inf_nan=False, strict=True)]
Revision = Annotated[int, Field(ge=0, strict=True)]


class Placement(h.Selection):
    departure: tuple[Coordinate, Coordinate]
    departure_heading_deg: Coordinate


class Start(h.Intent):
    authority: Literal["manual", "colin"] = "manual"


class Pause(h.Pause):
    authority: Literal["manual", "colin"] | None = None
    authority_revision: Revision | None = None


class Controls(h.Controls):
    authority_revision: Revision | None = None


class End(h.RunRequest):
    authority_revision: Revision | None = None


class SurveySession(h.HarpieSession):
    def __init__(self, data_root=None):
        super().__init__(data_root)
        self.authority = "manual"
        self.authority_revision = 0
        self.release_sites = []
        self.launch = None
        self.assist = False

    def select(self, world, weather, simulator, proof):
        super().select(world, weather, simulator, proof)
        self.release_sites = sites(world)
        self.launch = GroundLaunch(simulator)

    def start(self, authority="manual"):
        if self.stage != "ready":
            raise HTTPException(409, "Prepare Harpie on a surveyed surface first.")
        run_id = "harpie-" + datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S") + "-" + uuid4().hex[:8]
        if self.data_root is not None:
            path = self.data_root() / "evidence" / "harpie-flights" / run_id
            path.mkdir(parents=True, exist_ok=False)
            metadata = dict(variant=h.VARIANT, config_sha256=self.provenance["config_sha256"],
                            study_revision=h.STUDY_REVISION, weather=self.weather, proof=self.proof,
                            start_position_enu_m=self.simulator.data.qpos[:3].tolist(), initial_speed_mps=0.,
                            flight_control=("ground launch assist then pilot surfaces and throttle"
                                            if authority == "manual" else "direct pilot surfaces and throttle"),
                            authority=authority)
            (path / "metadata.json").write_text(json.dumps(metadata, indent=2), encoding="utf-8")
            self.log_path = path
        self.run_id, self.authority = run_id, authority
        self.controls = h.Controls(run_id=run_id, sequence=0)
        self.last_command_time = time.monotonic()
        # Colin starts on the surveyed skids and must command the departure.
        self.stage, self.active, self.assist = "flying", True, authority == "manual"
        self._log("ground_launch", authority=authority, launch_assist=self.assist,
                  support=self.simulator.contact_summary())
        return self.view()

    def view(self):
        result = instruments_and_flow(super().view(), self.simulator)
        result.update(authority=self.authority, authority_revision=self.authority_revision,
                      release_sites=self.release_sites)
        if self.launch is not None:
            location = self.proof["launch_site"]
            result.update(departure=location["departure"], departure_heading_deg=location["departure_heading_deg"])
            result["harpie"].update(initial_release_speed_mps=0., launch_assist=self.assist and self.active,
                                    launch_phase=self.phase(), release=self.launch.release)
            if self.assist and self.launch.last:
                result["harpie"]["controls"].update(pilot_trim(self.simulator, self.launch.last))
        return result

    def phase(self):
        if not self.active:
            return self.stage
        if not self.assist:
            return "pilot"
        if self.launch.release is None:
            return "ground_run"
        if self.simulator.data.time - self.launch.release["t_s"] < 5.:
            return "dive"
        return "pullout"

    def _handover(self, cmd):
        self.assist = False
        if cmd is not None:
            self.pitch_targets = dict(cmd.tvc_pitch_rad)
            self.yaw_targets = dict(cmd.tvc_yaw_rad)
            self.elevon_targets = dict(cmd.elevon_rad)
            self.posture_targets = dict(cmd.posture_rad)
            self.controls = h.Controls(run_id=self.run_id, sequence=max(0, self.sequence),
                                       **pilot_trim(self.simulator, cmd))
        self._log("pilot_control", authority=self.authority, release=self.launch.release)

    def check_revision(self, fields):
        revision = fields.get("authority_revision", self.authority_revision)
        if type(revision) is not int or revision != self.authority_revision:
            raise HTTPException(409, "Harpie authority changed. Observe again before issuing controls.")

    def receive(self, controls, authority):
        if not self.active or self.authority != authority or self.paused:
            raise HTTPException(409, "Only the current pilot may command an unpaused Harpie.")
        if not isinstance(controls, dict):
            raise HTTPException(422, "Expected a Harpie control sample.")
        self.check_revision(controls)
        controls = {k: v for k, v in controls.items() if k != "authority_revision"}
        # A heartbeat contains only identity and sequence. Explicit control
        # fields take the stick immediately, including in the initial dive.
        patch = controls.keys() - {"run_id", "sequence"}
        held = self.controls.model_dump(exclude={"run_id", "sequence"})
        if self.assist and self.launch.last is not None:
            held = pilot_trim(self.simulator, self.launch.last)
        try:
            command = h.Controls.model_validate(held | controls)
        except ValidationError as exc:
            raise HTTPException(422, "Invalid Harpie controls, run id or sequence.") from exc
        self._require_run(command.run_id)
        if command.sequence <= self.sequence:
            raise HTTPException(409, "The Harpie control sample is stale.")
        if self.assist and patch:
            self._handover(self.launch.last)
        return self.command(command)

    def pause(self, request):
        self._require_run(request.run_id)
        self.check_revision(request.model_dump(exclude_unset=True))
        if request.authority is not None:
            if not request.paused:
                raise HTTPException(409, "Take control with the flight paused.")
            if self.authority != request.authority:
                if self.assist:
                    self._handover(self.launch.last)
                self.authority = request.authority
                self.authority_revision += 1
                self._log("pilot_takeover", authority=self.authority, authority_revision=self.authority_revision)
        return self.set_paused(request)

    def _actuators(self):
        if not self.assist:
            return self._manual_actuators()
        # Complete the pullout before handing a level aircraft to the stick.
        cmd = self.launch.guided()
        if self.launch.release is not None and self.simulator.data.time >= self.launch.release["t_s"] + 15.:
            self._handover(cmd)
        return cmd

    def advance_wall(self, elapsed_s):
        if not self.active or self.paused:
            return
        # Only the human input link streams continuously. A Colin decision
        # may take longer than one second. Keep integrating held actuator
        # requests until the next decision or an explicit pilot takeover.
        if self.authority == "manual" and time.monotonic() - self.last_command_time > h.CONTROL_LEASE_S:
            self.paused, self.pause_reason = True, "control_link_expired"
            self.accumulator = 0.
            self._log("paused", reason=self.pause_reason)
            return
        backlog = self.accumulator + max(elapsed_s, 0.)
        self.accumulator = min(backlog, .25)
        self.discarded_wall_s += backlog - self.accumulator
        for _ in range(min(int((self.accumulator + 1e-12) / h.SIM_TIMESTEP_S), 8)):
            self.simulator.step(self._actuators())
            self.accumulator = max(0., self.accumulator - h.SIM_TIMESTEP_S)
            self.frames += 1
            reason = self.launch.outcome(assisted=self.assist)
            if reason:
                self.end(reason)
                break
            if self.log_path is not None and self.frames % 40 == 0:
                snapshot = self.view()
                self._log("manual_frame" if self.authority == "manual" else "colin_frame",
                          controls=self.controls.model_dump(), telemetry=snapshot["harpie"],
                          rendering_truth=snapshot["rendering_truth"])


def observe(simulator):
    """Pilot instruments only. Keep render poses and the survey out of AI input."""
    session = simulator.harpie_session
    if not isinstance(session, SurveySession) or not session.active:
        return None
    view = session.view()
    instruments = view["observation"]
    controls = view["harpie"]["controls"]
    return dict(run_id=session.run_id, active=True, paused=session.paused,
                authority=session.authority, control_sequence=session.sequence,
                authority_revision=session.authority_revision,
                command={k: controls[k] for k in ("roll", "pitch", "yaw", "throttle", "posture")},
                launch_assist=session.assist, launch_phase=session.phase(), vehicle_family="harpie",
                **{key: instruments[key] for key in (
                    "observation_id", "t_s", "baro_m", "fuel_kg", "gnss_velocity_mps",
                    "airspeed_mps", "roll_pitch_heading_deg",
                )})


def pilot(simulator, controls):
    """Fenced Colin command on the existing clock. Require run id and sequence."""
    session = simulator.harpie_session
    if not isinstance(session, SurveySession) or not session.active:
        raise HTTPException(409, "No active Harpie flight.")
    if not isinstance(controls, dict):
        raise HTTPException(422, "Expected a Harpie control sample.")
    session.receive(controls, "colin")
    return observe(simulator)


def install(simulator):
    """Install before app startup. Both stock exclusion and clock use this instance."""
    current = simulator.harpie_session
    if current is None or isinstance(current, SurveySession):
        return
    if current.engaged:
        raise RuntimeError("Cannot replace an engaged Harpie session")
    session = SurveySession(current.data_root)
    router = APIRouter(prefix="/api/harpie")

    def unavailable():
        lab = simulator.get_lab()
        return lab.active or lab.recovery_blocked

    async def prepare(world, weather, site, heading=None):
        if unavailable() or session.active or session.stage == "loading":
            raise HTTPException(409, "Save or end the active flight before placing Harpie.")
        previous = session.stage
        session.stage = "loading"
        try:
            sim, proof = await asyncio.to_thread(prepare_grounded, world, weather, site, heading)
            if unavailable() or simulator.get_lab().world is not world:
                raise HTTPException(409, "The world changed during preparation.")
            session.select(world, weather, sim, proof)
        except ValueError as exc:
            raise HTTPException(409, str(exc)) from exc
        finally:
            if session.stage == "loading":
                session.stage = previous
        return session.view()

    @router.get("")
    async def view():
        return session.view()

    @router.post("/select")
    async def select(request: h.Selection = h.Selection()):
        if session.engaged:
            raise HTTPException(409, "Leave the previous Harpie selection first.")
        return await prepare(simulator.get_lab().world, request.weather, "cirque")

    @router.post("/place")
    async def place(request: Placement):
        if session.stage != "ready" or session.world is not simulator.get_lab().world:
            raise HTTPException(409, "Select Harpie in this world before placing it.")
        nearest = min(session.release_sites, key=lambda row: math.dist(request.departure, row["departure"]))
        if math.dist(request.departure, nearest["departure"]) > .01:
            raise HTTPException(409, "Select a surveyed launch surface.")
        return await prepare(session.world, request.weather, nearest["id"], request.departure_heading_deg)

    @router.post("/start")
    async def start(request: Start = Start()):
        if unavailable() or simulator.get_lab().world is not session.world:
            raise HTTPException(409, "The selected world and exclusive aircraft selection are required.")
        return session.start(request.authority)

    @router.post("/command")
    async def command(request: Controls):
        return session.receive(request.model_dump(exclude_unset=True), "manual")

    @router.post("/pause")
    async def pause(request: Pause):
        return session.pause(request)

    @router.post("/end")
    async def end(request: End):
        session._require_run(request.run_id)
        session.check_revision(request.model_dump(exclude_unset=True))
        session.end("ended_by_pilot")
        return session.view()

    @router.post("/leave")
    async def leave(request: h.Leave = h.Leave()):
        return session.leave(request.run_id)

    simulator.harpie_session = session
    simulator.app.router.routes[:0] = router.routes
