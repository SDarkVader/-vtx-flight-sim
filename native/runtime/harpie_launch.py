"""Ground starts for the pinned Harpie study on surveyed Vaderland surfaces."""
from __future__ import annotations

from dataclasses import dataclass
from hashlib import sha256
import math

import mujoco
import numpy as np

from harpie_study.environment import CliffEnvironmentConfig
from vtx import harpie_live as h

# Each direction is normal to the edge so both skid rails leave together.
# Site, visible name, survey obstacle, compass heading, orbit centre and sense.
_SITES = {
    "cirque": ("Northwest Cirque", "cirque-launch-ledge", 180., -5954., 4300., -1),
    "north": ("North Ridge", "harpie-north-ledge", 180., -140., 4950., -1),
    "east": ("East Ridge", "harpie-east-ledge", 180., 2480., 4750., 1),
    "rim": ("Eastern Rim", "harpie-rim-ledge", 180., 5940., 2600., 1),
    "tower": ("Meridian East Crown", "ward-07-05-1-crown", 90., 1837., 1769.27, 1),
}
SETBACK_M = 0.37


def sites(world):
    boxes = {o["id"]: o for o in world.obstacles if o["kind"] == "box"}
    result = []
    for key, (label, obstacle, heading, *_) in _SITES.items():
        if obstacle not in boxes:
            continue
        box = boxes[obstacle]
        x, y, z = box["center"]
        a, b, c = box["half"]
        xy = [x + a - SETBACK_M, y] if heading == 90 else [x, y - b + SETBACK_M]
        result.append(dict(id=key, name=label, departure=xy, departure_heading_deg=heading, altitude_m=z+c))
    return result


@dataclass(frozen=True)
class _LaunchSurvey(CliffEnvironmentConfig):
    site: str = "cirque"

    @property
    def survey_obstacle_bounds_m(self):
        _, _, _, cx, cy, _ = _SITES[self.site]
        x, y = self.ledge_center_xy_m
        # Include the actual downwind obstacle field, too. A crosswind can
        # advect the aircraft outside the calm orbit during its pullout.
        margin = 800. if any(self.gust_amplitude_enu_m_s) else 32.
        return (min(x-32., cx-1180.), min(self.terrain_world.half, max(x+margin, cx+1180.)),
                min(y-32., cy-1180.), min(self.terrain_world.half, max(y+margin, cy+1180.)))

    def local_scene(self):
        # The stock study builder creates launch_ledge. Do not duplicate its
        # collider when the selected ledge is a real roof or another cliff.
        selected = _SITES[self.site][1]
        return tuple(o for o in super().survey_obstacles() if o["id"] != selected)

    def survey_obstacles(self):
        return tuple(o for o in self.local_scene() if o["kind"] != "mesh")


@dataclass(frozen=True)
class _RoofSurvey(_LaunchSurvey):
    roof_id: str = ""

    @property
    def survey_obstacle_bounds_m(self):
        # Custom starts have no prescribed route. Keep a local survey in
        # every direction and enforce the same collision boundary in flight.
        half = self.terrain_world.half
        x, y = self.ledge_center_xy_m
        return (max(-half, x-1800.), min(half, x+1800.),
                max(-half, y-1800.), min(half, y+1800.))

    def local_scene(self):
        x0, x1, y0, y1 = self.survey_obstacle_bounds_m
        result = []
        for o in self.terrain_world.obstacles:
            x, y, _ = o["center"]
            a, b, _ = o["half"]
            # Include entire motion groups even if their initial poses are
            # outside the local area. Keep the Cirque shelf as a solid too.
            if o["id"] != self.roof_id and ("motion" in o or
                    (x+a >= x0 and x-a <= x1 and y+b >= y0 and y-b <= y1)):
                result.append(o)
        return tuple(result)


def _roof_at(world, departure):
    x, y = departure
    if max(abs(x), abs(y)) > world.half - h.OUTER_CLEARANCE_M:
        raise ValueError("Outside the surveyed collision area")
    z = world.surface_z(x, y)
    for o in world.obstacles:
        if "motion" in o or (not o.get("landable") and o.get("role") != "architecture"):
            continue
        cx, cy, cz = o["center"]
        a, b, c = o["half"]
        if abs(x-cx) > a or abs(y-cy) > b or abs(cz+c-z) > 1e-5:
            continue
        if o["kind"] == "cylinder" and math.hypot(x-cx, y-cy) > a:
            continue
        if o["kind"] == "mesh":
            # A bounding rectangle is not the top of a convex shell.
            planes = np.asarray(o["planes"])
            if (not np.any(planes[:, 2] > 1.-1e-9)
                    or np.any(planes[:, :3] @ [x-cx, y-cy, c] + planes[:, 3] > 1e-5)):
                continue
        return o
    raise ValueError("Choose a level, exposed roof or surveyed launch ledge")


def _check_support(sim):
    # Ray-test the actual boot and skid corners against the compiled survey.
    # A normal force at just one corner cannot prove a valid starting pose.
    m, d = sim.model, sim.data
    group = np.array([1, 0, 0, 0, 0, 0], dtype=np.uint8)
    down = np.array([0., 0., -1.])
    hit = np.zeros(1, dtype=np.int32)
    count = 0
    for g in range(m.ngeom):
        name = m.geom(g).name
        if not name.endswith("_col") or not name.startswith(("harpie_exo_skid_rail", "harpie_boot")):
            continue
        count += 1
        for u, v in ((-1,-1), (1,-1), (-1,1), (1,1)):
            offset = m.geom_size[g] * [u, v, -1]
            corner = d.geom_xpos[g] + d.geom_xmat[g].reshape(3, 3) @ offset
            origin = np.array([*corner[:2], sim.env.ledge_top_z_m + .1])
            distance = mujoco.mj_ray(m, d, origin, down, group, True, -1, hit)
            if hit[0] != sim.ledge_geom_id or abs(distance - .1) > .001:
                raise ValueError("The roof must support both Harpie skids and boots")
    if count != 4:
        raise ValueError("Harpie skid or boot geometry unavailable")


class _RoofSimulator(h.HarpieMuJoCoSimulator):
    def step(self, cmd=None):
        if self.scenery is not None:
            self.scenery.apply(self.data)
        super().step(cmd)


def _add_scenery(sim, scene, roof=None):
    # The study starts with a box. Replace that exact collider for round or
    # mesh roofs before compiling the survey. Never leave a proxy underneath.
    spec = sim.scene_spec
    if roof is not None:
        ledge = spec.geom("launch_ledge")
        if roof["kind"] == "marker":
            # Keep the study's geom index but never introduce a proxy roof.
            ledge.contype = 0
            ledge.conaffinity = 0
            ledge.rgba = [0., 0., 0., 0.]
        elif roof["kind"] == "cylinder":
            ledge.type = mujoco.mjtGeom.mjGEOM_CYLINDER
            ledge.size = [roof["half"][0], roof["half"][2], 0.]
        elif roof["kind"] == "mesh":
            spec.add_mesh(name=roof["id"], uservert=np.ravel(roof["vertices"]), userface=np.ravel(roof["faces"]))
            ledge.type = mujoco.mjtGeom.mjGEOM_MESH
            ledge.meshname = roof["id"]
        sim.scenery = None
    elif any("motion" in o for o in scene):
        raise ValueError("Moving scenery is outside this launch survey")
    meshes = [o for o in scene if o["kind"] == "mesh"]
    if not meshes and roof is None:
        return
    bodies = {}
    for o in meshes:
        spec.add_mesh(name=o["id"], uservert=np.ravel(o["vertices"]), userface=np.ravel(o["faces"]))
        parent, pos = spec.worldbody, o["center"]
        if motion := o.get("motion"):
            key = "environment-" + motion["name"]
            if key not in bodies:
                bodies[key] = parent.add_body(name=key, mocap=True, pos=motion["origin"])
            parent, pos = bodies[key], np.subtract(pos, motion["origin"])
        parent.add_geom(name=o["id"], type=mujoco.mjtGeom.mjGEOM_MESH, meshname=o["id"],
                        pos=pos, group=0, contype=1, conaffinity=2, condim=4,
                        friction=[0.85, 0.015, 0.003], solref=[0.012, 1.0],
                        solimp=[0.95, 0.999, 0.003, 0.5, 2.0], margin=0.001)
    if bodies:
        spec.nuserdata = 6
    sim.model = model = spec.compile()
    sim.data = mujoco.MjData(model)
    sim._const_data = mujoco.MjData(model)
    sim.ledge_geom_id = model.geom("launch_ledge").id
    sim._terrain_geom_ids = {i for i in range(model.ngeom) if model.geom_contype[i] != 0
                             and (model.geom_bodyid[i] == 0 or model.body_mocapid[model.geom_bodyid[i]] >= 0)}
    if bodies:
        from vtx.scenery_mesh import MovingScenery
        sim.scenery = MovingScenery(model, sim.data, sim.env.terrain_world)
    sim._sync_fuel_body_mass(force=True)
    mujoco.mj_forward(model, sim.data)


def prepare_grounded(world, weather, site="cirque", heading=None, departure=None, placement=None):
    if world.id not in h.WORLD_PINS or h.world_fingerprint(world) != h.WORLD_PINS[world.id]:
        raise ValueError("Ground launch requires a verified Vaderland survey")
    if mujoco.__version__ != h.EXPECTED_MUJOCO_VERSION or h._study_source_sha256() != h.STUDY_SOURCE_SHA256:
        raise ValueError("The reviewed Harpie study or MuJoCo version changed")
    config = h.harpie_zipline_concept_config()
    if sha256(h.build_harpie_asset_spec(config).to_xml().encode()).hexdigest() != h.ASSET_XML_SHA256:
        raise ValueError("Harpie assembly does not match the 19-hinge model")
    if departure is not None:
        if world.id != "vaderland-33-meridian" or heading is None or not math.isfinite(heading):
            raise ValueError("Choose a valid Meridian roof and heading")
        if placement:
            from placement import finish_pose, resolve
            receipt = resolve(world, departure, heading, placement)
            level = receipt["surface_z_m"] + receipt["height_offset_m"]
            box = dict(id="custom", kind="marker", center=[*departure, level - .5], half=[1., 1., .5])
        else:
            box = _roof_at(world, departure)
        site, bearing = "custom", heading % 360.
        location = dict(id=site, name=box["id"], departure=list(departure),
                        departure_heading_deg=bearing, altitude_m=box["center"][2]+box["half"][2])
        survey, simulator = _RoofSurvey, _RoofSimulator
        options = dict(roof_id=box["id"])
    else:
        location = next((row for row in sites(world) if row["id"] == site), None)
        if location is None:
            raise ValueError("The selected Harpie launch site is unavailable")
        _, key, bearing, *_ = _SITES[site]
        if heading is not None and (not math.isfinite(heading) or abs(math.remainder(heading-bearing, 360)) > 0.001):
            raise ValueError("Choose the surveyed outbound heading for this edge")
        box = next(o for o in world.obstacles if o["id"] == key)
        survey, simulator = _LaunchSurvey, h.HarpieMuJoCoSimulator
        options = {}
    angle = math.radians(90. - bearing)
    east, north = math.cos(angle), math.sin(angle)
    wind = gust = (0., 0., 0.)
    if weather == "headwind":
        wind = (-10.*east, -10.*north, 0.)
    elif weather == "crosswind-gust":
        wind, gust = (-8.*north, 8.*east, 0.), (-4.*north, 4.*east, -5.)
    elif weather != "calm":
        raise ValueError("Unknown Harpie weather")
    bounds = (-float(world.half), float(world.half))
    env = survey(
        **options,
        site=site, env_id=world.id, label=world.label, terrain_world=world,
        ledge_center_xy_m=tuple(box["center"][:2]), ledge_half_xy_m=tuple(box["half"][:2]),
        ledge_top_z_m=location["altitude_m"], ledge_thickness_m=2.*box["half"][2],
        launch_heading_rad=angle, cliff_face_x_m=None, valley_floor_z_m=float(world.heights.min()),
        valley_extent_x_m=bounds, valley_extent_y_m=bounds, steady_wind_enu_m_s=wind,
        gust_amplitude_enu_m_s=gust, gust_start_s=16. if weather == "crosswind-gust" else 0.,
        gust_duration_s=3. if weather == "crosswind-gust" else 0.,
    )
    # Same 0.1 mm seating tolerance as the study's grounded spawn.
    spawn = (*location["departure"], env.ledge_top_z_m - 0.0001)
    sim = simulator(env, config, spawn_pos_enu=spawn)
    scene = env.local_scene()
    _add_scenery(sim, scene, box if departure is not None else None)
    if placement:
        location["placement_receipt"] = finish_pose(sim.model, sim.data, receipt)
    elif departure is not None:
        _check_support(sim)
    contact = sim.contact_summary()
    if not placement and (not contact["grounded"] or contact["ledge_normal_n"] <= 1.0 or np.any(sim.data.qvel)
            or GroundLaunch(sim).outcome() is not None):
        raise ValueError("The Harpie does not have stable support at this site")
    proof = dict(source_study_sha256=h.STUDY_SOURCE_SHA256, source_study_world_sha256=h.STAGE_FINGERPRINT,
                 displayed_world_sha256=h.WORLD_PINS[world.id], terrain_samples_shape=list(world.heights.shape),
                 terrain_sha256=sha256(np.ascontiguousarray(world.heights, dtype="<f8").tobytes()).hexdigest(),
                 obstacle_count=len(scene), obstacles_sha256=h._hash_json(scene),
                 physics_scene_sha256=sha256(sim.scene_spec.to_xml().encode()).hexdigest(),
                 launch_site=location, launch_surface=box, initial_speed_mps=0.)
    return sim, proof


def pilot_trim(sim, cmd):
    """Project engine targets into the stock manual stick and single throttle."""
    pitch = math.radians(sim.config.tvc_pitch_limit_deg)
    yaw = math.radians(sim.config.tvc_yaw_limit_deg)
    left, right = (cmd.tvc_pitch_rad["dorsal_" + side] / pitch for side in ("left", "right"))
    posture = min(
        h.POSTURE_LIBRARY_RAD,
        key=lambda name: sum((cmd.posture_rad[key] - value) ** 2
                             for key, value in h.POSTURE_LIBRARY_RAD[name].items()),
    )
    return dict(throttle=sum(cmd.throttles.values()) / len(cmd.throttles),
                pitch=_stick(-(left + right) / 1.96), roll=_stick((left - right) / 0.68),
                yaw=_stick(sum(cmd.tvc_yaw_rad.values()) / (len(cmd.tvc_yaw_rad) * yaw)),
                posture=posture)


def _stick(value):
    return max(-1.0, min(1.0, value))


class GroundLaunch:
    """Observe contact and release. No actuator commands or launch timer."""

    def __init__(self, sim):
        self.sim = sim
        self.release = None

    def _track_release(self):
        if self.release is not None:
            return
        sim = self.sim
        pos = sim.com_world_m()
        distance = sim.env.launch_downrange_m(*pos[:2]) - sim.env.launch_edge_downrange_m
        if sim.env.site == "custom":
            # An arbitrary roof has no prescribed travel axis. Measure actual
            # separation from the surface, including a departure to the side.
            clearance = sim.terrain_clearance_m(pos)
            distance = 0. if clearance is None else clearance
        if distance > 1.35 and not sim.contact_summary()["terrain_contact"]:
            self.release = dict(t_s=float(sim.data.time), position_enu_m=pos.tolist(),
                                velocity_enu_m_s=sim.com_velocity_world_m_s().tolist())

    def outcome(self):
        sim = self.sim
        self._track_release()
        if sim.contact_summary()["terrain_contact"]:
            if self.release is not None:
                return "terrain_contact"
            for contact in sim.data.contact:
                for gid in contact.geom:
                    name = sim.model.geom(int(gid)).name
                    if name != "launch_ledge" and not name.startswith(("harpie_exo_skid_rail", "harpie_boot")):
                        return "terrain_contact"
        x, y = sim.com_world_m()[:2]
        x0, x1, y0, y1 = sim.env.survey_obstacle_bounds_m
        m = h.OUTER_CLEARANCE_M
        if not (x0+m < x < x1-m and y0+m < y < y1-m):
            return "left_verified_collision_area"
        return None


class GuidedTourLaunch(GroundLaunch):
    """Opt-in coastal passenger tours only. Never used for a pilot start."""

    def __init__(self, sim):
        super().__init__(sim)
        self.pitch = 0.
        self.last = None
        self.assisting = True
        self.fcs = h.HarpieFlightController(
            sim.config, phase="straight_and_level", launch_heading_rad=-sim.env.launch_heading_rad,
            target_altitude_m=sim.env.ledge_top_z_m-95.,
        )

    def _pitch(self, goal, kp, kd):
        sim = self.sim
        r = sim.data.xmat[sim.torso_body_id].reshape(3, 3)
        forward = sim.env.launch_direction_enu
        pitch = math.pi/2 - math.atan2(float(np.dot(r[:2, 2], forward)), r[2, 2])
        q = -float(np.dot(r[:, 1], sim.torso_omega_world_rad_s()))
        return kp * (pitch - math.radians(goal)) + kd * q

    def command(self):
        if not self.assisting:
            return None
        sim = self.sim
        now = float(sim.data.time)
        self._track_release()
        if self.release is None:
            target = math.radians(22.) if now < 1.6 else self._pitch(73., 0.8, 0.35)
        elif now - self.release["t_s"] < 5.:
            target = self._pitch(10., 1.4, 0.56)
        else:
            self.assisting = False
            self.fcs._last_tvc_pitch = dict(self.last.tvc_pitch_rad)
            return None
        limit = math.radians(sim.config.tvc_pitch_limit_deg)
        self.pitch = h._approach(max(-limit, min(limit, target)), self.pitch, h.SURFACE_RATE_RAD_S*h.SIM_TIMESTEP_S)
        engines = sim.propulsion.engines
        # Share the study's actuator history with the pullout. Staying in
        # standing trim after release skipped the entire airborne dive pose.
        posture = self.fcs._blend_posture(
            "swan_dive" if self.release is not None else "standing",
            h.SIM_TIMESTEP_S, rate_rad_s=h.POSTURE_RATE_RAD_S,
        )
        self.last = h.FlightControlCommand(
            "ground_launch", dict.fromkeys(engines, .18 if now < .5 else 1.),
            dict.fromkeys(engines, self.pitch), dict.fromkeys(engines, 0.),
            {"left": 0., "right": 0.}, posture,
        )
        return self.last

    def guided(self):
        cmd = self.command()
        if cmd is not None:
            return cmd
        sim = self.sim
        sensors = sim.read_onboard_sensors()
        x, y = sensors["pos_com_world"][:2]
        _, _, _, cx, cy, sense = _SITES[sim.env.site]
        if (x >= cx if sim.env.site == "tower" else y <= cy) or self.fcs.target_heading_rad is not None:
            # The Harpie controller measures angles clockwise from east.
            radial = math.hypot(x-cx, y-cy)
            error = max(-.3, min(.3, (radial-1000.)/500.))
            self.fcs.target_heading_rad = sense * (math.pi/2 + .43 + error) - math.atan2(y-cy, x-cx)
        self.last = self.fcs.step(
            t_s=float(sim.data.time), dt=h.SIM_TIMESTEP_S, grounded=sim.contact_summary()["grounded"],
            distance_past_ledge_m=sim.env.launch_downrange_m(x, y) - sim.env.launch_edge_downrange_m,
            **sensors,
        )
        return self.last

    def outcome(self, assisted=True):
        reason = super().outcome()
        if not reason and assisted and self.release is None and self.sim.data.time > 5.:
            return "launch_not_clear"
        return reason
