"""Guided Cirque and Lantern tours on the original offline VTX plants.

Guidance commands the same actuators as the pilot. Neither role changes the
MuJoCo state, reloads a craft, or uses the live flight and checkpoint sessions.
"""
from __future__ import annotations

import math
from uuid import uuid4

from vtx import harpie_live as harpie
from vtx.harbour_fleet import DT as WATER_DT, HarbourFleet
from vtx.harbour_session import _public_fleet
from vtx.world import world_fingerprint

from harpie_visual import instruments_and_flow
from harpie_launch import GuidedTourLaunch, pilot_trim, prepare_grounded


class CoastalTour:
    """A single worker's persistent vehicle, advanced in its native fixed steps."""

    def __init__(self, family, world, site="cirque", heading=None):
        self.family = family
        if family == "harpie":
            self.actor = _Cirque(world, site, heading)
        elif family == "ricochet":
            self.actor = _Lantern(world)
        else:
            raise ValueError("Unknown coastal vehicle")
        self.remainder = 0.0

    @property
    def t_s(self):
        plant = self.actor.sim if self.family == "harpie" else self.actor.fleet
        return float(plant.data.time)

    @property
    def manual(self):
        return not self.actor.guided

    def step(self, dt: float, controls: dict | None = None):
        if not math.isfinite(dt) or dt < 0.0:
            raise ValueError("Invalid tour time step")
        if controls is not None and not isinstance(controls, dict):
            raise ValueError("Expected a pilot control patch")
        actor = self.actor
        if not actor.active:
            return
        actor.set_controls(controls)
        self.remainder += dt
        count = int((self.remainder + 1e-12) / actor.interval)
        self.remainder = max(0.0, self.remainder - count * actor.interval)
        for _ in range(count):
            actor.tick()
            if not actor.active:
                break

    def view(self):
        return self.actor.view()


def _limit(value):
    return max(-1.0, min(1.0, value))


class _Cirque:
    interval = harpie.SIM_TIMESTEP_S

    def __init__(self, world, site, heading):
        self.sim, proof = prepare_grounded(world, "calm", site, heading)
        self.session = harpie.HarpieSession()
        self.session.select(world, "calm", self.sim, proof)
        self.session.start()
        self.launch = GuidedTourLaunch(self.sim)
        self.fcs = self.launch.fcs
        self.guided = True
        self.last = None

    @property
    def active(self):
        return self.session.active

    def _pilot_trim(self):
        if self.last is None or not self.guided:
            return self.session.controls.model_dump(exclude={"sequence", "run_id"})
        return pilot_trim(self.sim, self.last)

    def set_controls(self, patch):
        if patch is not None:
            session = self.session
            if patch.keys() - {"pitch", "roll", "yaw", "posture", "throttle"}:
                raise ValueError("Unknown Harpie control")
            controls = harpie.Controls(run_id=session.run_id, sequence=session.sequence + 1,
                                        **(self._pilot_trim() | patch))
            if self.guided and self.last is not None:
                session.pitch_targets = dict(self.last.tvc_pitch_rad)
                session.yaw_targets = dict(self.last.tvc_yaw_rad)
                session.elevon_targets = dict(self.last.elevon_rad)
                session.posture_targets = dict(self.last.posture_rad)
            session.controls, session.sequence = controls, controls.sequence
        elif not self.guided and self.last is not None:
            # Rejoin with the existing physical surfaces and slew limiter history.
            self.fcs._last_tvc_pitch = dict(self.last.tvc_pitch_rad)
            self.fcs._last_tvc_yaw = dict(self.last.tvc_yaw_rad)
            self.fcs._last_elevon = dict(self.last.elevon_rad)
            self.fcs._last_posture = dict(self.last.posture_rad)
        self.guided = patch is None

    def tick(self):
        if self.guided:
            self.last = self.launch.guided()
        else:
            self.last = self.session._manual_actuators()
        self.sim.step(self.last)
        self.session.frames += 1
        outcome = self.launch.outcome(assisted=self.guided)
        if outcome:
            self.session.end(outcome)

    def view(self):
        result = instruments_and_flow(self.session.view(), self.sim)
        held = self._pilot_trim()
        result.update(vehicle_family="harpie", held=held, tour_controls=held)
        result.update(self.session.proof["launch_site"])
        result["harpie"].update(initial_release_speed_mps=0., launch_assist=self.guided and self.launch.assisting,
                                release=self.launch.release)
        result["harpie"]["controls"].update(held)
        return result


class _Lantern:
    interval = WATER_DT
    vessel = "ricochet-marina"

    def __init__(self, world):
        fingerprint = world_fingerprint(world)
        if fingerprint != harpie.WORLD_PINS.get(world.id):
            raise ValueError("The harbour tour requires a reviewed Vaderland survey")
        self.environment = dict(key=world.id, id=world.id, version=world.version, seed=world.seed,
                                half_m=world.half, displayed_world_sha256=fingerprint, label=world.label,
                                default_departure=world.default_departure, default_destination=world.default_destination)
        self.fleet = HarbourFleet(world, vessels=[dict(
            id=self.vessel, name="Ricochet · Lantern Marina", variant="ricochet-concept-a",
            profile="rc01-planing-3pt-v1", berth_id="lantern-marina-ricochet",
        )])
        self.fleet.select(self.vessel)
        self.fleet.release(self.vessel)
        self.run_id = "ricochet-" + uuid4().hex
        self.model = self.fleet.visual_geometry(self.vessel)
        self.craft = self.fleet.crafts[self.vessel]
        self.trim = dict(self.craft.command)
        # Leave via Lantern's north approach and follow the authored sound
        # course between its physical gate posts. The ordinary harbour-loop
        # chart cuts through those posts and the ferry piers in a wide hull.
        chart = next(route for route in world.harbour["layout"]["routes"] if route["id"] == "harbour-loop")
        self.gates = [self.fleet.world.to_world(chart["points"][7])]
        self.gates.extend(gate["center"][:2] for gate in world.harbour["timeTrial"]["gates"])
        self.gates.append((738, -1180))
        self.gate = 0
        self.guided = True
        self.departing = True

    @property
    def active(self):
        return not (self.craft.crashed or self.craft.capsized)

    def set_controls(self, patch):
        if patch:
            self.fleet.action(self.vessel, patch)
        self.guided = patch is None

    def _guide(self):
        position, heading, velocity = self.fleet._pose(self.vessel)
        if self.departing:
            if position[1] < -1170.5:
                return self.trim | dict(throttle=0.84, reverse_bucket=1.0)
            self.departing = False
        x, y = self.gates[self.gate]
        if math.hypot(x - position[0], y - position[1]) < (7.0 if self.gate >= 6 else 11.0):
            self.gate = (self.gate + 1) % len(self.gates)
            x, y = self.gates[self.gate]
        bearing = math.atan2(y - position[1], x - position[0])
        error = math.remainder(bearing - heading, math.tau)
        turn = _limit(2.3 * error - 1.5 * velocity[2])
        target = 4.1 if self.gate >= 6 else 5.3
        speed = math.hypot(velocity[3], velocity[4])
        throttle = max(0.28, min(0.8, 0.71 + 0.17 * (target - speed)))
        if abs(error) >= 0.65:
            throttle = min(0.47, throttle)
        return self.trim | dict(throttle=throttle, rudder_deg=30.0 * turn, differential_thrust=turn)

    def tick(self):
        if self.guided and self.fleet.step_count % 10 == 0:
            self.fleet.action(self.vessel, self._guide())
        self.fleet.step()

    def view(self):
        fleet = _public_fleet(self.fleet)
        boat = fleet["boats"][0]
        truth = dict(variant=boat["variant"], t_s=fleet["t_s"], body_poses=boat["body_poses"],
                     provenance=boat["configuration"] | dict(profile_id=boat["profile_id"],
                                                             model_revision=boat["model_revision"]))
        observation = dict(t_s=fleet["t_s"], configuration=dict(airframe_variant=boat["variant"]))
        return dict(vehicle_family="ricochet", run_id=self.run_id, authority="manual", paused=False, time_scale=1.0,
                    mode="live" if self.active else "inspection", active=self.active,
                    environment=self.environment, boat=boat, harbour=fleet, boat_model=self.model,
                    observation=observation, rendering_truth=truth, held=boat["command"],
                    tour_controls=boat["command"])
