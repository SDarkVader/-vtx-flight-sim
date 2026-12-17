"""Native Ricochet helm on the existing harbour session and water clock."""

from __future__ import annotations

import asyncio
from copy import copy
from dataclasses import dataclass
from functools import wraps
from itertools import product
import math
from uuid import uuid4

from fastapi import APIRouter, HTTPException
import numpy as np


PROFILES = ("rc01-planing-3pt-v1", "rc01-hydrofoil-ski-v1")
HELM_FIELDS = ("throttle", "differential_thrust", "rudder_deg", "elevator_deg", "aileron_deg",
               "reverse_bucket", "ski_incidence_deg", "ski_differential_deg", "aft_ski_incidence_deg",
               "ecu_assist")


def _check_water(fleet, boat_id, point, yaw):
    """Project every staged MuJoCo geom onto the vessel's forward and port axes."""
    position, actual, _ = fleet._pose(boat_id)
    if math.dist(position[:2], point) > .001 or abs(math.remainder(actual - yaw, math.tau)) > 1e-6:
        raise ValueError("Harbour solver did not confirm the requested departure and heading.")
    gids = fleet.mappings[boat_id]["gids"]
    bounds = fleet.model.geom_aabb[gids]
    signs = np.array(list(product((-1., 1.), repeat=3)))
    corners = bounds[:, None, :3] + signs * bounds[:, None, 3:]
    rotations = fleet.data.geom_xmat[gids].reshape(-1, 3, 3)
    xyz = fleet.data.geom_xpos[gids, None] + corners @ rotations.transpose(0, 2, 1)
    c, s = math.cos(yaw), math.sin(yaw)
    axes = np.array([[c, -s], [s, c]])
    footprint = (xyz.reshape(-1, 3)[:, :2] - point) @ axes
    lo, hi = footprint.min(axis=0), footprint.max(axis=0)
    half = (hi - lo) * .5
    centre = point + axes @ ((hi + lo) * .5)

    # Every coastline segment, including small islands, must miss this rectangle.
    # The rectangle axes and segment normal form the three separating axes.
    world = fleet.world
    chart = world.harbour["layout"]
    for ring in [chart["outer"], *(island["ring"] for island in chart["islands"])]:
        vertices = (np.asarray(ring) * [1., -1.] + world.harbour["origin"][:2] - centre) @ axes
        delta = (np.roll(vertices, -1, axis=0) - vertices) * .5
        mid = vertices + delta
        overlap = np.all(abs(mid) <= half + abs(delta), axis=1)
        normals = delta[:, ::-1] * [-1., 1.]
        if np.any(overlap & (abs((mid * normals).sum(axis=1)) <= abs(normals) @ half)):
            raise ValueError("The entire Ricochet must fit in open water, clear of the shoreline.")

    # The shoreline alone does not guarantee enough depth for this profile.
    grid = np.meshgrid(*(np.linspace(a, b, 1 + math.ceil((b-a)/.2)) for a, b in zip(lo, hi)))
    x, y = (np.stack(grid, axis=-1).reshape(-1, 2) @ axes.T + point).T
    if not world.mask(x, y).all() or not (world.terrain_z_array(x, y) < xyz[..., 2].min()).all():
        raise ValueError("Select open water deep enough for the entire Ricochet.")


def install_worker():
    """Install in both the parent and the spawned harbour worker before it starts."""
    from vtx import harbour_session

    restart = harbour_session._restart_boat
    if getattr(restart, "_native_helm", False):
        return

    @wraps(restart)
    def with_bearing(world, fleet, body):
        # Original restarts still take a bare xy list. A worker without this
        # extension rejects a native position rather than silently ignoring yaw.
        position = body.get("position")
        if not isinstance(position, dict) or "departure_heading_deg" not in position:
            return restart(world, fleet, body)
        boat_id = body["boatId"]
        if boat_id != fleet.selectedId or body["profile"] != fleet.crafts[boat_id].profile_id:
            raise ValueError("Select the current hull and profile before placement.")
        heading, point = position["departure_heading_deg"], position["departure"]
        if type(heading) not in (int, float) or not 0 <= heading <= 360:
            raise ValueError("Enter a compass bearing between 0 and 360 degrees.")
        if position.get("placement_id"):
            from placement import resolve
            pose = resolve(world, point, heading, position)
            return restart(world, fleet, dict(boatId=boat_id, profile=body["profile"], position=point),
                           free_pose=pose)
        yaw = math.radians(90. - heading)
        # Keep type(fleet).restore and the original command log, wake, vessel
        # replacement, contact checks, and publication barrier. Override only the
        # initial heading lookup on an ephemeral view of the source fleet.
        source = copy(fleet)

        def departure_pose(selected):
            del source._pose
            xyz, _, velocity = fleet._pose(selected)
            return xyz, yaw, velocity

        source._pose = departure_pose
        staged = restart(world, source, dict(boatId=boat_id, profile=body["profile"], position=point))
        _check_water(staged, boat_id, point, yaw)
        return staged

    with_bearing._native_helm = True
    harbour_session._restart_boat = with_bearing


@dataclass
class Run:
    generation: str
    boat_id: str
    profile: str
    authority: str
    run_id: str
    sequence: int = -1
    authority_revision: int = 0
    recording: bool = True
    paused: bool = False


def _selected(state):
    return next((b for b in state["boats"] if b["id"] == state["selectedId"]), None)


class Helm:
    """Transient authority. No changes to legacy fleet snapshots or vehicle models."""
    def __init__(self, simulator):
        self.simulator = simulator
        self.run = None
        self.busy = False
        self.recording_optional = False
        self.lock = asyncio.Lock()

    def publish(self, state):
        boat = _selected(state)
        run = self.run
        if run and (state["generation"] != run.generation or state["selectedId"] != run.boat_id
                    or not boat or boat["profile_id"] != run.profile or state.get("error")
                    or boat["dockedAt"] or boat["crashed"] or boat["capsized"]):
            if run.recording and self.recording_optional:
                self.simulator.get_lab().harbour_session.set_recording(False)
            if run.paused:
                self.simulator.get_lab().harbour_session.worker.request("pause_helm", False)
            self.run = run = None
        if boat:
            boat.update(paused=bool(run and run.paused), active=bool(run), authority=run.authority if run else "manual",
                        recording_optional=self.recording_optional,
                        recording_mode=("engineering" if run.recording else "off") if run else None,
                        authority_revision=run.authority_revision if run else 0,
                        run_id=run.run_id if run else None, control_sequence=run.sequence if run else -1)
            root = getattr(self.simulator, "parked_positions", None)
            if root and not run and boat.get("profile_id") in PROFILES:
                import last_departure
                from meridian_grade import PIN
                variant = boat["profile_id"] + ":" + boat["id"]
                boat["last_departure"] = last_departure.read(root, "ricochet", variant, PIN)
            if hasattr(self.simulator, "pilot_info"):
                boat.update(self.simulator.pilot_info(boat))
        return state

    def apply(self, lab, request, pilot=False):
        session, world = lab.harbour_session, lab.world
        action = request.get("action")
        with session.lock:
            self.recording_optional = getattr(lab, "positions", None) is not None
            if self.recording_optional and self.run is None:
                session.set_recording(False)
            if not action:
                return self.publish(session.status(world, resume=False))
            harpie = getattr(self.simulator, "harpie_session", None)
            if lab.active or lab.recovery_blocked or (harpie and harpie.engaged):
                raise ValueError("Save or end the current flight before using the helm.")
            if action == "activate" and not self.run:
                return self.publish(session.act(world, "activate", {}))
            state = self.publish(session.status(world, resume=False))
            if not state["initialized"] or state.get("error"):
                raise ValueError(state.get("error") or "Activate the harbour first.")
            if not pilot and request.get("generation") != state["generation"]:
                raise ValueError("The harbour session changed. Select the vessel again.")
            boat_id = state["selectedId"] if pilot else request.get("boatId")
            if not isinstance(boat_id, str):
                raise ValueError("Select a Ricochet first.")
            if action == "select" and not self.run:
                return self.publish(session.act(world, action, dict(boatId=boat_id)))
            boat = _selected(state)
            if not boat or boat["id"] != boat_id:
                raise ValueError("The selected vessel changed.")
            profile = request.get("profile")
            if action == "set_profile" and not self.run and profile in PROFILES:
                return self.publish(session.act(world, action, dict(boatId=boat_id, profile=profile)))
            if not pilot and (profile != boat["profile_id"] or profile not in PROFILES):
                raise ValueError("Select the current Ricochet profile first.")
            authority = request.get("authority")
            if action == "place" and not self.run:
                point = request.get("departure")
                if (not isinstance(point, list) or len(point) != 2 or
                        any(type(x) not in (int, float) or not -world.half <= x <= world.half for x in point)):
                    raise ValueError("Choose an east and north position within the harbour.")
                position = dict(departure=point, departure_heading_deg=request.get("departure_heading_deg"))
                from placement import FIELDS, resolve
                receipt = None
                if "placement_id" in request:
                    receipt = resolve(world, point, position["departure_heading_deg"], request)
                    position.update({key:receipt[key] for key in FIELDS})
                body = dict(boatId=boat_id, profile=profile, position=position)
                state = session.act(world, "restart", body)
                if receipt:
                    receipt["position"] = _selected(state)["position"]
                    position["placement_receipt"] = receipt
                _selected(state).update(position)
                return self.publish(state)
            if action == "start" and not self.run:
                if boat["crashed"] or boat["capsized"] or authority not in ("manual", "colin"):
                    raise ValueError("Select a pilot and a serviceable Ricochet before starting.")
                requested = request.get("engineering_recording", False)
                if type(requested) is not bool:
                    raise ValueError("Expected an engineering recording choice.")
                recording = requested or not self.recording_optional
                journal_id = session.set_recording(recording) if self.recording_optional else None
                try:
                    if authority=="colin":
                        session.worker.request("pause_helm", True)
                    if boat["dockedAt"]:
                        state = session.act(world, "undock", dict(boatId=boat_id))
                except BaseException:
                    if authority=="colin":
                        session.worker.request("pause_helm", False)
                    if self.recording_optional:
                        session.set_recording(False)
                    raise
                self.run = Run(state["generation"], boat_id, profile, authority, "ricochet-" + (journal_id or uuid4().hex),
                               recording=recording, paused=authority=="colin")
                return self.publish(state)
            run = self.run
            if not run or request.get("run_id") != run.run_id:
                raise ValueError("The active helm changed. Refresh the current vessel.")
            revision = request.get("authority_revision", run.authority_revision)
            if type(revision) is not int or revision != run.authority_revision:
                raise ValueError("Helm authority changed. Refresh the current vessel.")
            if action == "authority" and authority in ("manual", "colin") and not pilot:
                if run.authority != authority:
                    session.worker.request("pause_helm", True)
                    run.paused = True
                    run.authority = authority
                    run.authority_revision += 1
            elif action == "pause" and type(request.get("paused")) is bool and not pilot:
                if not request["paused"]:
                    self.simulator.check_pilot_resume(run)
                session.worker.request("pause_helm", request["paused"])
                run.paused = request["paused"]
                state = session.status(world, resume=False)
            elif action == "command" and not run.paused and run.authority == ("colin" if pilot else "manual"):
                sequence = request.get("sequence")
                if type(sequence) is not int or sequence <= run.sequence:
                    raise ValueError("Expected an increasing helm command sequence.")
                command = request.get("command")
                if not isinstance(command, dict) or not command:
                    raise ValueError("Provide at least one helm control.")
                body = dict(boatId=boat_id, command=command)
                if pilot:
                    # The worker applies the command and returns its fleet pose
                    # before advancing the water clock. session.act() polls status
                    # again, which would stamp the receipt with a later step.
                    # The checked generation cannot change under session.lock.
                    state = session.worker.request(action, body)
                    state["generation"] = session.worker.generation
                else:
                    state = session.act(world, action, body)
                run.sequence = sequence
            elif action == "end":
                session.act(world, "command", dict(boatId=boat_id, command=dict(throttle=0.)))
                state = session.act(world, "save", {})
                root = getattr(self.simulator, "parked_positions", None)
                if root and not state.get("error"):
                    import last_departure
                    from meridian_grade import PIN
                    last_departure.parked_boat(root, PIN, world, _selected(state))
                if self.recording_optional:
                    session.set_recording(False)
                if run.paused:
                    session.worker.request("pause_helm", False)
                self.run = None
            else:
                raise ValueError("This action is unavailable under the current helm authority.")
            return self.publish(state)

    async def exchange(self, request=None, *, pilot=False):
        async with self.lock:
            self.busy = request is not None
            try:
                return await asyncio.to_thread(self.apply, self.simulator.get_lab(), request or {}, pilot)
            except (ValueError, KeyError, OSError) as exc:
                raise HTTPException(409, str(exc)) from exc
            finally:
                self.busy = False


def engaged(simulator):
    helm = getattr(simulator, "native_helm", None)
    return helm is not None and (helm.busy or helm.run is not None)


def _instruments(state):
    boat = _selected(state)
    if not boat or not boat["active"]:
        return None
    # Only the achieved angular feedback and saturation lamps shown at the
    # helm. Keep model poses, servo loads and environmental data out of this
    # interface, even if the fleet starts publishing extra telemetry.
    surfaces = boat["control_surfaces"]
    measured = {}
    saturated = []
    for key in ("rudder", "elevator", "aileron", "aft_ski", "skis"):
        channel = surfaces.get(key, {})
        if channel.get("saturated") is True:
            saturated.append(key)
        if key == "skis":
            for side in ("port", "stbd"):
                if side + "_achieved_deg" in channel:
                    measured[side + "_ski"] = channel[side + "_achieved_deg"]
        elif "achieved_deg" in channel:
            measured[key] = channel["achieved_deg"]
    limits = {field: {key: value for key, value in boat["surface_limits"][field].items()
                      if key in ("min", "max", "unit", "rate_per_s", "rate_deg_s", "max_deg")}
              for field in HELM_FIELDS if field in boat["surface_limits"]}
    return dict(vehicle_family="ricochet", paused=boat.get("paused", False), active=True, t_s=state["t_s"],
                heading_deg=(90. - math.degrees(boat["heading_rad"])) % 360.,
                command={key: boat["command"][key] for key in HELM_FIELDS if key in boat["command"]},
                surface_limits=limits, actuator_feedback_deg=measured,
                saturated_surfaces=saturated, ecu_mode=surfaces.get("ecu", {}).get("mode"),
                **{key: boat[key] for key in ("run_id", "authority", "authority_revision",
                                              "control_sequence", "speed_mps", "fuel_kg")})


async def observe(simulator):
    helm = getattr(simulator, "native_helm", None)
    if helm is None or not helm.run:
        return None
    return _instruments(await helm.exchange())


async def pilot(simulator, controls):
    if not isinstance(controls, dict):
        raise HTTPException(422, "Expected a Ricochet helm command.")
    fields = dict(controls)
    request = dict(action="command", run_id=fields.pop("run_id", None),
                   sequence=fields.pop("sequence", None), command=fields)
    if "authority_revision" in fields:
        request["authority_revision"] = fields.pop("authority_revision")
    result = _instruments(await simulator.native_helm.exchange(request, pilot=True))
    if not result:
        raise HTTPException(409, "The helm changed before command readback.")
    return result


def install(simulator):
    install_worker()
    if hasattr(simulator, "native_helm"):
        return
    helm = simulator.native_helm = Helm(simulator)
    router = APIRouter(prefix="/api/native/harbour")

    @router.get("")
    async def view():
        return await helm.exchange()

    @router.post("/action")
    async def action(request: dict):
        if request.get("action") not in ("activate", "select", "set_profile", "place", "start",
                                         "command", "authority", "pause", "end"):
            raise HTTPException(422, "Unknown Ricochet action.")
        return await helm.exchange(request)

    simulator.app.router.routes[:0] = router.routes
