"""Meridian adapters for the two owner-pinned 400 Hz VTX-Lab packages.

No replacement model is chosen on failure. Each session
has one owner of mj_step, the Habilis plant or the direct NV-001 driver.
"""
import asyncio
from dataclasses import asdict
import hashlib
import importlib
import json
import math
from pathlib import Path
import sys
import tempfile
import time
from uuid import uuid4
import xml.etree.ElementTree as ET

from fastapi import APIRouter, HTTPException
import mujoco as mj
import numpy as np

from meridian_grade import ENVIRONMENT, PIN, VERSION
from vtx.harbour_water import HarbourWorld
from vtx.scenery_mesh import add_static_mesh, finish_scenery, native_scenery
from vtx.world import world_fingerprint

MANIFEST = "d9985c430fbc7ff444c2624d7beb40f715247cdd429893f27b5aa0ae84425201"
SPAWNS = {"habilis": ([640., -1290.], 90.), "nevaldi-nv001": ([0., 800.], 0.)}
NEUTRAL = dict(power=0., yaw=0., pitch=0., roll=0., brake=0., mode=False)
NV_NEUTRAL = dict(NEUTRAL, lift=0., stand_deployed=True)
HABILIS_NEUTRAL = dict(
    NEUTRAL, overboost=False, roll_rate_deg_s=0., wing_sweep_mode="AUTO",
    wing_collective_deg=None, wing_diff_deg=None, xtail_pitch_deg=None,
    xtail_yaw_deg=None, xtail_roll_deg=None, cmg_mode="LOCK",
    cradle_mode="HORIZON-LOCK", trim_ballast_l=40., depth_hold_m=None,
    desaturate_cmg=True, zero_power=False,
)
HABILIS_MODES = {
    "wing_sweep_mode": ("AUTO", "DEPLOY", "SWEEP"),
    "cmg_mode": ("LOCK", "SPORT", "FREE-ROLL", "OFF"),
    "cradle_mode": ("HORIZON-LOCK", "SPORT-BANK", "HULL-LOCK"),
}
# Original stick units are 0.25 rad of pitch and 0.5 rad of bank. Allow the
# exact angle editors to reach the full Euler ranges, including inverted bank.
# Round the wire boundary outwards for Godot's JSON representation of tau.
HABILIS_RANGES = {
    "pitch": (-6.28318530718, 6.28318530718), "roll": (-6.28318530718, 6.28318530718),
    "brake": (0., 0.),  # Older neutral packets include this unused field.
    "roll_rate_deg_s": (-360., 360.), "trim_ballast_l": (0., 90.),
    "wing_collective_deg": (-18., 18.), "wing_diff_deg": (-18., 18.),
    "xtail_pitch_deg": (-25., 25.), "xtail_yaw_deg": (-25., 25.), "xtail_roll_deg": (-25., 25.),
}
HZ = 400


def package(root, family):
    base = Path(root) / "vehicle_packages"
    manifest = (base / "manifest.json").read_bytes()
    if hashlib.sha256(manifest).hexdigest() != MANIFEST or family not in SPAWNS:
        raise ValueError("Unknown Meridian vehicle or unverified vehicle registry.")
    spec = json.loads(manifest)[family]
    name = spec["package"]
    location = base / name
    for filename, expected in spec["files"].items():
        if hashlib.sha256((location / filename).read_bytes()).hexdigest() != expected:
            raise ValueError("Vehicle package verification failed: " + filename)
    source = str(location.resolve() / "src")
    if source not in sys.path:
        sys.path.insert(0, source)
    module = importlib.import_module(name)
    for key, loaded in list(sys.modules.items()):
        if key == name or key.startswith(name + "."):
            if not Path(loaded.__file__).resolve().is_relative_to(source):
                raise ValueError("A different package has already been imported: " + key)
    return spec, location, module


def _compose(world, source, path, *, bike=False):
    """Keep vehicle bodies and contact constants. Attach the actual survey and solids."""
    tree = ET.parse(source)
    root = tree.getroot()
    if bike:
        from nevaldi_manual import fit_stand
        fit_stand(root)
        # Include velocity derivatives of the spinning wheels' gyroscopic
        # forces. implicitfast can add energy during an airborne tumble.
        root.find("option").set("integrator", "implicit")
    asset, body = root.find("asset"), root.find("worldbody")
    low = float(world.heights.min())
    span = float(world.heights.max()) - low
    ET.SubElement(asset, "hfield", name="terrain", nrow=str(world.n), ncol=str(world.n),
                  size=f"{world.half} {world.half} {span} 2")
    ground = body.find("geom[@name='ground']")
    if ground is None:
        ground = ET.SubElement(body, "geom", name="lab_bed", contype="1", conaffinity="1", condim="3",
                               friction=".45 .005 .0005", solref=".01 1", solimp=".9 .95 .001")
    for key in ("quat", "euler", "size"):
        ground.attrib.pop(key, None)
    ground.attrib.update(type="hfield", hfield="terrain", pos=f"0 0 {low}")
    contact = {k: ground.get(k, v) for k, v in
               dict(contype="1", conaffinity="1", condim="3", group="0").items()}
    ground.set("group", "5")
    # Cathedral cuts away the coarse terrain beneath its local road mesh.
    # Include its actual replacement field in both contact and placement rays.
    if getattr(world, "contact_hfield", None):
        world.add_contact_geometry(asset, body)
        road = body.find(f"geom[@name='{world.contact_hfield}']")
        if road is None:
            raise ValueError("Missing local Speedway contact surface")
        road.attrib.update({k: v for k, v in ground.attrib.items()
                            if k in {"contype", "conaffinity", "condim", "group", "friction", "solref", "solimp"}})
    for item in world.obstacles:
        # Reserve a ray group for actual world geometry, excluding the vehicle.
        role = item.get("role")
        overhead = ((role == "avenue-arch" and item.get("part") in ("lintel", "bend"))
                    or (role == "meridian-alpine" and item.get("part") in ("roof","liner","collar"))
                    or (role == "meridian-rib" and item.get("part") in
                        ("crown", "vault", "hood", "arch", "hanger", "brace"))
                    or role in ("freight-copy", "meridian-summit")
                    or (role == "station" and item["id"].startswith("f01-")
                        and not item["id"].startswith(("f01-lane-", "f01-left-", "f01-right-"))))
        contact["group"] = "4" if overhead else "5"
        if item["kind"] == "mesh":
            add_static_mesh(asset, body, item, name=item["id"], **contact)
        else:
            size = item["half"] if item["kind"] == "box" else item["half"][::2]
            ET.SubElement(body, "geom", name=item["id"], type=item["kind"],
                          pos=" ".join(map(str, item["center"])), size=" ".join(map(str, size)), **contact)
    finish_scenery(root, body)
    tree.write(path, encoding="utf-8")
    return ((world.heights - low) / span).ravel()


def _hydro(module, path, chart):
    class MeridianWater(module.HabilisWaterEnv):
        @property
        def is_calm_uniform(self):
            # A wet/dry interface is never an infinite flat ocean.
            return False

        def sample_points(self, points, t):
            eta, bed, velocity, acceleration = super().sample_points(points, t)
            x, y = points[:, :2].T
            dry = ~chart.mask(x, y)
            bed[:] = chart.terrain_z_array(x, y)
            eta[dry] = -10000.
            velocity[dry] = 0.
            acceleration[dry] = 0.
            return eta, bed, velocity, acceleration

    defaults = asdict(module.HabilisWaterEnv.vaderland_freshwater())
    level = chart.harbour["waterLevelM"]
    water = MeridianWater(**(defaults | dict(z_surf=level, water_depth_m=level - chart.z_min,
                                            current_vel_world=(0., 0., 0.))))
    plant = module.HabilisPlant(path, env=water)
    return plant, plant


def _road(module, path, world):
    from nevaldi_manual import ManualNV001

    class MeridianRoad(module.NevaldiEnvironment):
        def read_contacts(self):
            summary = super().read_contacts()
            # The authored road/deck is a second tyre support in addition
            # to the stock ground geom. Preserve the stock sign conventions.
            for i, c in enumerate(self.data.contact):
                a, b = int(c.geom1), int(c.geom2)
                sign = 1
                if b in deck_ids:
                    a, b = b, a
                    sign = -1
                if a not in deck_ids or b not in (self.front_tyre_geom_id, self.rear_tyre_geom_id):
                    continue
                f = np.zeros(6)
                mj.mj_contactForce(self.model, self.data, i, f)
                force = sign * (c.frame.reshape(3, 3).T @ f[:3])
                if b == self.front_tyre_geom_id:
                    summary.front_world_force += force
                    summary.front_normal_n += max(0., force[2])
                else:
                    summary.rear_world_force += force
                    summary.rear_normal_n += max(0., force[2])
            return summary

    env = MeridianRoad(module.PROFILES["nv001"], xml_path=str(path))
    deck_ids = {env.model.geom(o["id"]).id for o in world.obstacles
                if o.get("landable") or o["id"].startswith("vertical-loop-full-")}
    if getattr(world, "contact_hfield", None):
        deck_ids.add(env.model.geom(world.contact_hfield).id)
    return env, ManualNV001(env, module, getattr(world, "contact_step", mj.mj_step))


def _poses(data, ids):
    return {name: [data.xpos[i].tolist(), data.xquat[i].tolist()] for name, i in ids.items()}


def _number(value, low, high):
    return type(value) in (int, float) and low <= value <= high


def _hydro_command(module, a):
    def override(field):
        return None if a[field] is None else math.radians(a[field])

    return module.ControlCommand(
        throttle=a["power"], overboost=a["overboost"], yaw_cmd=a["yaw"],
        pitch_cmd_rad=a["pitch"] * .25, roll_cmd_rad=a["roll"] * .5,
        roll_rate_cmd_rad_s=math.radians(a["roll_rate_deg_s"]),
        wing_sweep_mode=a["wing_sweep_mode"],
        wing_collective_rad=override("wing_collective_deg"), wing_diff_rad=override("wing_diff_deg"),
        xtail_pitch_rad=override("xtail_pitch_deg"), xtail_yaw_rad=override("xtail_yaw_deg"),
        xtail_roll_rad=override("xtail_roll_deg"), cmg_mode=a["cmg_mode"],
        cradle_mode=a["cradle_mode"], trim_ballast_l=a["trim_ballast_l"],
        depth_hold_m=a["depth_hold_m"], skim_hold=a["mode"],
        desaturate_cmg=a["desaturate_cmg"], zero_power=a["zero_power"],
    )


class RunFault(ValueError):
    """An invalid physics step cannot be published or retried."""


class Vehicle:
    def __init__(self, root, world, family):
        spec, location, module = package(root, family)
        self.spec, self.module, self.family = spec, module, family
        self.hydro = family == "habilis"
        self.half_extent = float(world.half)
        self.world = world
        self.chart = HarbourWorld(world)
        self._overlaps_water = world.harbour_overlaps
        self.supports = {o["id"] for o in world.obstacles if o.get("landable") or o["id"].startswith("vertical-loop-full-deck-")} | {"ground"}
        with tempfile.TemporaryDirectory(prefix="vtx-meridian-") as scratch:
            xml = Path(scratch) / "survey.xml"
            heights = _compose(world, location / spec["xml"], xml, bike=not self.hydro)
            self.plant, self.owner = (_hydro(module, xml, self.chart) if self.hydro
                                      else _road(module, xml, world))
            self.composed_hash = hashlib.sha256(xml.read_bytes()).hexdigest()
        self.model, self.data = self.plant.model, self.plant.data
        if getattr(world, "contact_hfield", None):
            world.load_contact_geometry(self.model)
            self.supports.add(world.contact_hfield)
        # The package ground is offset by the survey minimum. Only fill its
        # own slice, preserving the separately normalised contact field.
        begin = self.model.hfield_adr[self.model.hfield("terrain").id]
        self.model.hfield_data[begin:begin + heights.size] = heights
        self.scenery = native_scenery(self.model, self.data, world)
        if self.model.opt.timestep != 1 / HZ:
            raise ValueError("The original 400 Hz solver timebase is required.")
        if not self.hydro:
            self.stand_feet = {self.model.geom(f"stand_foot_{side}").id for side in (-1, 1)}
        skin = (location / spec["skin"]).read_bytes()
        glb = json.loads(skin[20:20 + int.from_bytes(skin[12:16], "little")])
        names = {node.get("name") for node in glb["nodes"]}
        self.ids = {self.model.body(i).name: i for i in range(1, self.model.nbody)
                    if self.model.body(i).name in names}
        if spec["body"] not in self.ids or len(self.ids) != (18 if self.hydro else 6):
            raise ValueError("The selected model does not match its GLB rig.")
        rest = mj.MjData(self.model)
        mj.mj_kinematics(self.model, rest)
        # Keep one pose buffer per selected rig. mj_kinematics refreshes
        # transforms (and normalizes quaternions) in its data argument. The
        # display polling rate must never change the next plant step.
        self._pose_data = rest
        self.rig = dict(root=spec["body"], rest=_poses(rest, self.ids),
                        skin=spec["package"] + "/" + spec["skin"],
                        glb_sha256=spec["files"][spec["skin"]],
                        model_xml_sha256=spec["files"][spec["xml"]],
                        commit=spec["commit"], composed_sha256=self.composed_hash)

    def _support(self, xy, yaw):
        # The two tyre patches and wheelbase must lie on a continuous surveyed
        # surface. Use compiled geoms, so an elevated road supersedes the land.
        group = np.array([0, 0, 0, 0, 0, 1], dtype=np.uint8)
        down = np.array([0., 0., -1.])
        hit = np.zeros(1, dtype=np.int32)
        along = np.array([math.cos(yaw), math.sin(yaw)])
        across = np.array([-along[1], along[0]])
        heights = []
        for distance in (-1.21, 0., 1.21):
            for lateral in (-.17, 0., .17):
                point = np.asarray(xy) + distance*along + lateral*across
                distance_to = mj.mj_ray(self.model, self.data, np.array([*point, 3000.]),
                                        down, group, True, -1, hit)
                if distance_to < 0 or self.model.geom(hit[0]).name not in self.supports:
                    raise ValueError("An obstacle blocks the NV-001 departure.")
                if self.model.geom(hit[0]).name == "ground" and self._overlaps_water(*point, .35):
                    raise ValueError("NV-001 needs a dry bank or a supported road above the water.")
                heights.append(3000. - distance_to)
        z = np.array(heights).reshape(3, 3)
        slope = (z[2,1] - z[0,1]) / 2.42
        pitch = -math.atan(slope)
        if abs(slope) > .32 or np.ptp(z - np.array([-1.21, 0., 1.21])[:,None]*slope) > .095:
            raise ValueError("The NV-001 tyres cannot fit this uneven surface or edge.")
        return float((z[2,1] + z[0,1]) / 2 + .012), pitch

    def place(self, xy, heading, placement=None):
        from placement import finish_pose, resolve
        self.placement_receipt = None
        self.placement = placement
        if placement:
            receipt = resolve(self.world, xy, heading, placement)
            elevation = receipt["surface_z_m"] + receipt["height_offset_m"]
            heading = receipt["departure_heading_deg"]
            if self.hydro:
                self.plant.reset(pos_world=(*xy, elevation), yaw_deg=90. - heading)
            else:
                self.plant.reset(init_z_offset_m=elevation)
                self.owner.reset(airborne=receipt["height_offset_m"] > 0.)
                self.data.qpos[:2] = xy
                yaw = math.radians(90. - heading) / 2
                self.data.qpos[3:7] = [math.cos(yaw), 0., 0., math.sin(yaw)]
            if self.scenery:
                self.scenery.apply(self.data)
            self.placement_receipt = finish_pose(self.model, self.data, receipt)
        else:
            self._preset(xy, heading)
        self._park(xy, heading)

    def _preset(self, xy, heading):
        if not (isinstance(xy, list) and len(xy) == 2
                and all(_number(v, -self.chart.half + 4, self.chart.half - 4) for v in xy)
                and _number(heading, 0., 360.)):
            raise ValueError("Choose a valid position and compass heading within Meridian.")
        # Validate the whole spawn envelope, including the deployed wings.
        radius = 2.6 if self.hydro else 1.7
        offsets = np.linspace(-radius, radius, 31)
        x, y = np.meshgrid(xy[0] + offsets, xy[1] + offsets)
        wet = self.chart.mask(x, y)
        bed = self.chart.terrain_z_array(x, y)
        if self.hydro:
            level = self.chart.harbour["waterLevelM"]
            if not wet.all() or bed.max() > level - 3.5:
                raise ValueError("Select deep open water for the whole Habilis.")
            self.plant.reset(pos_world=(*xy, level - 2.5), yaw_deg=90. - heading)
        else:
            yaw = math.radians(90. - heading)
            mj.mj_forward(self.model, self.data)
            elevation, pitch = self._support(xy, yaw)
            if wet.any() and elevation <= self.chart.harbour["waterLevelM"] + .05:
                raise ValueError("NV-001 requires land or a supported deck above water.")
            self.plant.reset(init_z_offset_m=elevation)
            self.owner.reset()
            self.data.qpos[:2] = xy
            c, s = math.cos(yaw/2), math.sin(yaw/2)
            cp, sp = math.cos(pitch/2), math.sin(pitch/2)
            self.data.qpos[3:7] = [c*cp, -s*sp, c*sp, s*cp]
        if self.scenery:
            self.scenery.apply(self.data)
        mj.mj_forward(self.model, self.data)
        if self.data.ncon:
            raise ValueError("The vehicle intersects Meridian geometry. Choose clear space.")

    def _park(self, xy, heading):
        self.xy, self.heading = xy, heading
        self.generation, self.run_id = uuid4().hex, None
        self.sequence, self.ticks, self.paused = -1, 0, False
        self.held, self.report = (HABILIS_NEUTRAL if self.hydro else NV_NEUTRAL).copy(), None
        if not self.hydro:
            self.held["stand_deployed"] = self.owner.initial_stand_down
        self.scrape = None
        self.authority, self.authority_revision, self.recording = "manual", 0, False

    def _road_scrape(self):
        """Strong, sliding NV-001 hull contact against a surveyed road surface."""
        for i, contact in enumerate(self.data.contact):
            if contact.efc_address < 0:
                continue
            a, b = map(int, contact.geom)
            sign = 1.
            if a in self.plant.hull_geom_ids:
                a, b, sign = b, a, -1.
            if b not in self.plant.hull_geom_ids or self.model.geom(a).name not in self.supports:
                continue
            force = np.empty(6)
            mj.mj_contactForce(self.model, self.data, i, force)
            if force[0] < 50.:
                continue
            normal = sign * contact.frame[:3]
            jac = np.empty((3, self.model.nv))
            mj.mj_jac(self.model, self.data, jac, None, contact.pos, int(self.model.geom_bodyid[b]))
            velocity = jac @ self.data.qvel
            tangent = velocity - normal * (velocity @ normal)
            if np.linalg.norm(tangent) >= 3.:
                road = contact.pos - 0.5 * contact.dist * normal
                return [road.tolist(), normal.tolist(), tangent.tolist()]
        return None

    def _road_tyre_clearance(self):
        """Resolve the road under each axle for the NV-001 display only."""
        e, d = self.plant, self.data
        original = self.report.tyre_clearance_m
        if original == -1.:  # No valid rangefinder return.
            return original
        # The package uses one mean ground elevation for both wheels. On
        # grades this puts the lower tyre below ground by half the rise.
        # Start at the axles so an overhead deck cannot become the floor.
        group = np.array([0, 0, 0, 0, 0, 1], dtype=np.uint8)
        down = np.array([0., 0., -1.])
        hit = np.empty(1, dtype=np.int32)
        heights, gaps = [], []
        for body, radius in ((e.front_wheel_body_id, e.profile.front_wheel_radius_m),
                             (e.rear_wheel_body_id, e.profile.rear_wheel_radius_m)):
            centre = d.xpos[body]
            distance = mj.mj_ray(self.model, d, centre, down, group, True, -1, hit)
            if distance < 0. or self.model.geom(hit[0]).name not in self.supports:
                return original
            heights.append(centre[2] - distance)
            gaps.append(distance - radius)
        if abs(heights[0] - heights[1]) < 1.e-6:
            return original
        # Retain the package tilt convention and signed contact deflection.
        return min(gaps) * max(.25, float(d.xmat[e.chassis_id, 8]))

    def advance(self, ticks):
        cmd = _hydro_command(self.module, self.held) if self.hydro else self.held
        for _ in range(ticks):
            if self.scenery:
                self.scenery.apply(self.data)
            self.report = self.owner.step(cmd)
            self.ticks += 1
            if not self.hydro:
                # A solver reset or a departed survey ends this run. Never
                # integrate another poll on invalid state or move the bike back.
                d = self.data
                if (not math.isclose(d.time, self.ticks / HZ, abs_tol=1e-6, rel_tol=0.)
                        or not np.isfinite(d.qpos).all() or not np.isfinite(d.qvel).all()
                        or not np.isfinite(d.qacc).all()):
                    raise RunFault("NV-001 solver lost stability")
                if max(abs(d.qpos[0]), abs(d.qpos[1])) > self.half_extent:
                    raise RunFault("NV-001 left the surveyed world")
                if self.report.hull_contacts and self.scrape is None:
                    self.scrape = self._road_scrape()
        if self.hydro and (abs(self.data.time - self.ticks/HZ) > 1e-6 or not np.isfinite(self.data.qpos).all()):
            raise ValueError("Invalid solver state or time. End the run and reselect the vehicle.")

    def _keel_clearance(self, hull, rotation):
        # Circular sections lie in the hull YZ plane. Project world down
        # into that plane to find each section's lowest point, including
        # its XY shift under pitch. Vertical hulls have level sections.
        down = -rotation[2, 1:]
        length = math.hypot(*down)
        if length:
            down /= length
        centres = hull + self.plant._slice_pos_body @ rotation.T
        keel = centres + self.plant._slice_r[:, None] * (rotation[:, 1:] @ down)
        # Pair each point with its own survey height. The plant's floored
        # blockage estimate uses a single bed minimum for the whole hull.
        bed = self.chart.terrain_z_array(*keel[:, :2].T)
        return float((keel[:, 2] - bed).min())

    def snapshot(self):
        pose = self._pose_data
        pose.qpos[:] = self.data.qpos
        if self.model.nmocap:
            pose.mocap_pos[:] = self.data.mocap_pos
            pose.mocap_quat[:] = self.data.mocap_quat
        mj.mj_kinematics(self.model, pose)
        poses = _poses(pose, self.ids)
        root, t = self.spec["body"], float(self.data.time)
        xyz, q = poses[root]
        speed = float(np.linalg.norm(self.data.qvel[:3]))
        live = self.run_id is not None
        metrics = {}
        if self.report:
            fields = (["submerged_fraction", "thrust_n",
                        "lift_total_n", "drag_total_n", "roll_deg", "pitch_deg", "rotor_rpm",
                        "shaft_power_kw", "wing_sweep_deg", "cradle_world_roll_deg"]
                      if self.hydro else ["mode", "steer_deg", "front_normal_n", "rear_normal_n",
                                          "tyre_clearance_m", "hull_contacts", "hover_surge_n",
                                          "rear_drive_torque_nm", "front_brake_torque_nm", "road_wheel_power_kw"])
            metrics = {key: getattr(self.report, key) for key in fields}
            if self.hydro:
                # The plant averages hull samples that include dry-mask sentinels.
                # Read signed depth at the same post-step CG as the plant instead.
                # A breach over water has negative depth. On land there is no depth.
                hull = self.plant.hull_bid
                rotation = self.data.xmat[hull].reshape(3, 3)
                x, y, z = self.data.xpos[hull] + rotation @ self.plant.compiled_cg_body
                level = self.plant.env.z_surf
                if self.chart.mask(x, y) and self.chart.terrain_z(x, y) < level:
                    metrics["depth_m"] = level - float(z)
                    metrics["keel_clearance_m"] = self._keel_clearance(self.data.xpos[hull], rotation)
                metrics.update(cmg_tau_body_nm=self.report.cmg_tau_body_nm.tolist(),
                               boost_remaining_s=max(0., self.plant.params.boost_duration_s
                                                     - self.plant.boost_energy_used_s))
            else:
                metrics.update(self.owner.feedback())
                metrics["tyre_clearance_m"] = self._road_tyre_clearance()
        if not self.hydro:
            metrics["stand_contact"] = any(
                c.efc_address >= 0 and self.stand_feet.intersection(c.geom)
                for c in self.data.contact)
            metrics["stand_rate_rad_s"] = float(self.data.joint("parking_hinge").qvel[0])
            metrics["stand_rad"] = float(self.data.joint("parking_hinge").qpos[0])
        vehicle = self.rig | dict(body=poses, speed=speed, ticks=self.ticks, telemetry=metrics)
        if self.hydro:
            vehicle["max_depth_m"] = self.plant.env.water_depth_m
        if self.scrape is not None and live and not self.paused:
            vehicle["scrape"] = self.scrape
        self.scrape = None
        mat = pose.xmat[self.ids[root]].reshape(3, 3)
        attitude = [math.degrees(math.atan2(mat[2,1], mat[2,2])),
                    math.degrees(math.asin(float(np.clip(mat[2,0], -1., 1.)))),
                    math.degrees(math.atan2(mat[0,0], mat[1,0])) % 360.]
        obs = dict(t_s=t, configuration=dict(airframe_variant=self.family),
                   gnss_xy_m=xyz[:2], baro_m=xyz[2], velocity_world_m_s=self.data.qvel[:3].tolist(),
                   roll_pitch_heading_deg=attitude)
        frame = dict(position=xyz, quaternion_wxyz=q)
        truth = dict(variant=self.family, t_s=t, body_poses={"airframe":frame}, command=self.held.copy())
        return dict(vehicle_family=self.family, meridian_vehicle=vehicle, rendering_truth=truth,
                    observation=obs,
                    environment=dict(id=ENVIRONMENT, version=VERSION, displayed_world_sha256=PIN),
                    authority=self.authority, authority_revision=self.authority_revision, active=live, paused=self.paused,
                    recording_optional=True, recording_mode=("engineering" if self.recording else "off") if live else None,
                    mode="live" if live else "inspection", inspection_selection_known=True,
                    run_id=self.run_id, generation=self.generation, sequence=self.sequence,
                    placement_receipt=self.placement_receipt,
                    departure=self.xy, departure_heading_deg=self.heading, held=self.held.copy(), t=t)


def _command(vehicle, request):
    patch = request.get("command")
    schema = HABILIS_NEUTRAL if vehicle.hydro else NV_NEUTRAL
    if not isinstance(patch, dict) or not patch.keys() <= schema.keys():
        raise ValueError("Invalid manual vehicle command.")
    fields = vehicle.held | patch
    for key, value in fields.items():
        if isinstance(schema[key], bool):
            valid = type(value) is bool
        elif vehicle.hydro and key in HABILIS_MODES:
            valid = value in HABILIS_MODES[key]
        elif schema[key] is None and value is None:
            # JSON null disengages just this override, distinct from a zero target.
            continue
        elif vehicle.hydro and key == "depth_hold_m":
            valid = _number(value, 0., vehicle.plant.env.water_depth_m)
        elif vehicle.hydro:
            valid = _number(value, *HABILIS_RANGES.get(key, (-1., 1.)))
        else:
            valid = _number(value, 0. if key in ("brake", "lift", "power") else -1., 1.)
        if not valid:
            raise ValueError("Invalid " + key + " command.")
    return fields


SENSORS = {
    "habilis": ("rotor_rpm", "shaft_power_kw", "wing_sweep_deg", "cradle_world_roll_deg",
                "depth_m", "keel_clearance_m", "boost_remaining_s"),
    "nevaldi-nv001": ("mode", "steer_deg", "front_normal_n", "rear_normal_n",
                      "tyre_clearance_m", "rear_drive_torque_nm", "front_brake_torque_nm",
                      "road_wheel_power_kw", "stand_rad", "stand_contact", "stand_rate_rad_s"),
}


def instruments(view):
    # Read the last committed cockpit sample. Observing never advances the solver.
    family = view["vehicle_family"]
    rig = view["meridian_vehicle"]
    measured = rig["telemetry"]
    return dict(view["observation"], vehicle_family=family, paused=view["paused"],
                active=view["active"], run_id=view["run_id"], authority=view["authority"],
                authority_revision=view["authority_revision"], control_sequence=view["sequence"],
                speed_mps=rig["speed"], command=view["held"],
                vehicle_sensors={k: measured[k] for k in SENSORS[family] if k in measured})


async def observe(simulator):
    session = simulator.meridian_session
    async with session.lock:
        return instruments(session.last_view) if session.active else None


async def pilot(simulator, controls):
    session = simulator.meridian_session
    async with session.lock:
        if not session.active:
            raise HTTPException(409, "The vehicle run has ended.")
        v = session.vehicle
        controls = controls.copy()
        message = dict(action="poll", family=v.family, generation=v.generation, authority="colin",
                       run_id=controls.pop("run_id"), sequence=controls.pop("sequence"),
                       authority_revision=controls.pop("authority_revision"), command=controls)
        try:
            view = await asyncio.to_thread(session.exchange, session.world, message, pilot=True)
        except (ValueError, OSError) as exc:
            raise HTTPException(409, str(exc)) from exc
        if view.get("run_fault"):
            raise HTTPException(409, "Vehicle physics stopped. Review the paused run.")
        return instruments(view)


class Session:
    """One seat per private server. A lost heartbeat cannot drive an unattended craft."""
    def __init__(self, root):
        self.root = root
        self.data_root = None
        self.positions = None
        self.last_sample = None
        self.log_path = None
        self.vehicle = self.world = None
        self.lock = asyncio.Lock()
        self.last_view = None
        self.stop_reason = None

    @property
    def active(self):
        return self.vehicle is not None and self.vehicle.run_id is not None

    def record(self, event, view):
        if self.log_path is None:
            return
        key = (view["meridian_vehicle"]["ticks"], view["sequence"], view["authority_revision"], view["paused"])
        if event == "poll" and key == self.last_sample:
            return
        frame = dict(event=event, t_s=view["t"], run_id=view["run_id"], sequence=view["sequence"],
                     pilot=view["authority"], authority_revision=view["authority_revision"], paused=view["paused"],
                     ticks=key[0], observation=view["observation"], command=view["held"],
                     telemetry=view["meridian_vehicle"]["telemetry"], body=view["meridian_vehicle"]["body"],
                     fault=view.get("run_fault"))
        try:
            with (self.log_path / "frames.jsonl").open("a", encoding="utf-8") as stream:
                stream.write(json.dumps(frame, allow_nan=False, separators=(",",":"))+"\n")
            self.last_sample = key
        except (OSError, ValueError, TypeError):
            self.vehicle.paused = True
            self.stop_reason = "Engineering recording failed. The run is paused."
            self.last_view = dict(view, paused=True, run_fault=self.stop_reason)

    def exchange(self, world, body, *, pilot=False):
        action, family = body.get("action"), body.get("family")
        if not isinstance(family, str) or family not in SPAWNS or body.get("authority", "manual") not in ("manual","colin"):
            raise ValueError("Select the original Meridian vehicle and a valid pilot.")
        v = self.vehicle
        if action != "select" and (v is None or self.world is not world or v.family != family
                or v.generation != body.get("generation") or v.run_id != body.get("run_id")):
            raise ValueError("The vehicle, world or run has changed.")
        if action in ("select", "place") and not self.active:
            if world.environment_key != ENVIRONMENT or world_fingerprint(world) != PIN:
                raise ValueError(f"The verified Meridian world {VERSION} is required.")
            xy, heading = SPAWNS[family]
            if action == "place" and not {"departure", "departure_heading_deg"} <= body.keys():
                raise ValueError("Select a position and bearing.")
            # Build off to the side. Invalid positions leave the existing inspection intact.
            staged = Vehicle(self.root, world, family)
            from placement import FIELDS
            fields = {k: body[k] for k in FIELDS if k in body} if "placement_id" in body else None
            staged.place(body.get("departure", xy), body.get("departure_heading_deg", heading), fields)
            self.vehicle, self.world = staged, world
            view = staged.snapshot()
            if self.positions:
                import last_departure
                view["last_departure"] = last_departure.read(self.positions, family, family, PIN)
            return view
        if v is None:
            raise ValueError("Select a vehicle first.")
        if self.stop_reason and action in ("poll", "pause", "authority"):
            return self.last_view
        if action == "start" and not self.active:
            requested = body.get("engineering_recording", False)
            if type(requested) is not bool or (requested and self.data_root is None):
                raise ValueError("A recording choice and available storage are required.")
            run = uuid4().hex
            authority = body.get("authority", "manual")
            if requested:
                path = Path(self.data_root) / "evidence" / "meridian-flights" / run
                path.mkdir(parents=True, exist_ok=False)
                metadata = dict(run_id=run, family=family, vehicle=v.rig, world=PIN,
                                authority=authority, departure=v.xy, heading_deg=v.heading, solver_hz=HZ)
                (path / "metadata.json").write_text(json.dumps(metadata, allow_nan=False), encoding="utf-8")
                self.log_path, self.last_sample = path, None
            v.run_id, v.authority, v.recording = run, authority, requested
            v.paused = authority == "colin"
            self.clock = time.monotonic()
        elif action == "authority" and self.active and body.get("authority") in ("manual","colin"):
            if body.get("authority_revision") != v.authority_revision or body["authority"] == v.authority:
                raise ValueError("Refresh vehicle authority.")
            v.authority = body["authority"]
            v.authority_revision += 1
            v.paused = True
        elif action == "pause" and self.active and type(body.get("paused")) is bool:
            if body.get("authority_revision", v.authority_revision) != v.authority_revision:
                raise ValueError("Refresh vehicle authority.")
            v.paused = body["paused"]
            self.clock = time.monotonic()
        elif action == "end" and self.active:
            if self.positions and not self.stop_reason:
                import last_departure
                last_departure.parked_road(self.positions, PIN, world, self.last_view, False)
            self.record("end", self.last_view)
            self.log_path = None
            if self.stop_reason:
                mj.mj_resetData(v.model, v.data)
            v.place(v.xy, v.heading, v.placement)
            self.stop_reason = None
        elif action == "poll":
            if "command" in body:
                if (not self.active or v.paused or type(body.get("sequence")) is not int
                        or v.authority != ("colin" if pilot else "manual")
                        or body.get("authority_revision", 0) != v.authority_revision
                        or body["sequence"] != v.sequence + 1):
                    raise ValueError("Invalid manual control sequence or inactive vehicle.")
                command = _command(v, body)
            if self.active and not v.paused:
                # Demand-driven fixed steps. Keep fractional carry, never extrapolate
                # a stale input across a disconnect, never change the solver timestep.
                now = time.monotonic()
                self.clock = max(self.clock, now - .125)
                n = max(0, int((now - self.clock) * HZ))
                # Charge this interval once, even if the client retries.
                self.clock += n / HZ
                try:
                    v.advance(n)
                except RunFault as fault:
                    v.paused = True
                    self.stop_reason = str(fault)
                    rig = self.last_view["meridian_vehicle"].copy()
                    rig.pop("scrape", None)
                    self.last_view = dict(self.last_view, paused=True, run_fault=self.stop_reason,
                                          meridian_vehicle=rig)
                    self.record("fault", self.last_view)
                    return self.last_view
                if "command" in body:
                    v.held = command
                    v.sequence += 1
        else:
            raise ValueError("End the active run before changing the vehicle or departure.")
        self.last_view = v.snapshot()
        if action == "end" and self.positions:
            import last_departure
            self.last_view["last_departure"] = last_departure.read(self.positions, family, family, PIN)
        self.record(action, self.last_view)
        if action == "poll" and not v.hydro and self.active and not v.paused:
            # A slow impact solve can consume several 40 ms control periods.
            # Do not feed that backlog into the next poll as a burst of LIVE
            # time. Preserve fractional ticks and normal network spacing.
            overdue = int((time.monotonic() - self.clock) * HZ) - HZ // 25
            if overdue > 0:
                self.clock += overdue / HZ
        return self.last_view


def install(simulator, root):
    """Use the native authenticated loopback app, never a second lab server."""
    import boat_mission
    from fastapi.responses import JSONResponse

    router = APIRouter()
    seat = Session(root)
    seat.positions = getattr(simulator, "parked_positions", None)
    simulator.meridian_session = seat

    @simulator.app.middleware("http")
    async def exclusive(request, call_next):
        path = request.url.path
        if request.method == "POST" and (seat.active or seat.lock.locked()) and (
                path in simulator._HARPIE_STOCK_MUTATIONS or path.startswith("/api/harpie/")
                or path == "/api/native/harbour/action"):
            return JSONResponse({"detail": "End the current Meridian vehicle run first."}, status_code=409)
        return await call_next(request)

    @router.post("/api/native/meridian-vehicle")
    async def action(request: dict):
        async with seat.lock:
            lab = simulator.get_lab()
            if (lab.active or lab.recovery_blocked or boat_mission.engaged(simulator)
                    or getattr(simulator.harpie_session, "engaged", False)):
                raise HTTPException(409, "Resolve recovery or end the active flight first.")
            try:
                seat.data_root = getattr(lab, "data_root", None)
                if request.get("action") == "pause" and request.get("paused") is False and seat.active:
                    if hasattr(simulator, "check_pilot_resume"):
                        simulator.check_pilot_resume(seat.vehicle)
                    elif seat.vehicle.authority=="colin":
                        raise ValueError("External pilot unavailable.")
                view = await asyncio.to_thread(seat.exchange, lab.world, request)
                return dict(view, **simulator.pilot_info(view)) if hasattr(simulator, "pilot_info") else view
            except (ValueError, KeyError, OSError, ImportError) as exc:
                raise HTTPException(409, str(exc)) from exc

    simulator.app.router.routes[:0] = router.routes
    return seat
