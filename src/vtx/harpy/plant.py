"""Harpy 01 inspection fixture with world contacts and passive wing loads.

The archived standing operator/frame pose supplies rigid-body mass and inertia.
The wing surfaces are a provisional flat-plate model of the rendered outline.
Arm and foot booster sites mark the requested locations. Thrust and articulated
movement require characterized hardware and dynamic rig data.
"""

from __future__ import annotations

import math
from xml.etree import ElementTree as ET

import mujoco as mj
import numpy as np

from ..aircraft import DT
from ..atmosphere import standard_air_density
from ..scenery_mesh import add_static_mesh, finish_scenery, native_scenery


VARIANT = "harpy-01-cirque-experimental"
LABEL = "Harpy 01 · Experimental"
REFERENCE_SHA256 = "709262492d6e3381d511e32dd42c620e5aa868c4c3360209f652e050ebf41d7e"
OPERATOR_MASS_KG = 85.0
FRAME_MASS_KG = 25.0
MASS_KG = OPERATOR_MASS_KG + FRAME_MASS_KG
GRAVITY = 9.80665
RIDE_HEIGHT_M = 0.66
# Archived standing tensor, mapped from source left/posterior/up to forward/left/up.
STANDING_INERTIA = (24.34641701139204, 21.069317119861346, 4.746898937692175,
                    0.0, 0.3011086708733151, 0.0)
# Projected outline of the rigid wing in native/flight/harpy_rig.gd, measured
# in the local wing frame. The archive's separate 4 m² case is illustrative.
_WING_PROFILE = ((0.15, 0.0), (0.115, 0.42), (-0.10, 0.92), (-0.253, 1.005),
                 (-0.301, 0.82), (-0.253, 0.24), (-0.26, 0.0))
_GROUND = np.array((1, 0, 0, 0, 0, 0), dtype=np.uint8)
_DOWN = np.array((0.0, 0.0, -1.0))
_ZERO_MOMENT = np.zeros(3)


def _numbers(values):
    return " ".join(map(str, values))


def _section_properties(polygon):
    edges = tuple(zip(polygon, polygon[1:] + polygon[:1]))
    cross = tuple(a[0] * b[1] - a[1] * b[0] for a, b in edges)
    double_area = sum(cross)
    center = tuple(sum((a[i] + b[i]) * w for (a, b), w in zip(edges, cross)) / (3 * double_area)
                   for i in (0, 1))
    return abs(double_area) / 2, center


WING_SECTION_AREA_M2, _WING_CENTROID = _section_properties(_WING_PROFILE)
ATTACHMENTS = {
    f"{part}-{side}": (x, sign * y, z)
    for side, sign in (("left", 1), ("right", -1))
    for part, x, y, z in (("arm-booster", 0.35, 0.383, 0.212), ("foot-booster", 0.022, 0.167, -0.602))
}


def build_xml(world):
    """Share the world mesh and heightfield with the other native plants."""
    root = ET.Element("mujoco", model=VARIANT)
    ET.SubElement(root, "compiler", angle="radian", inertiafromgeom="false", fusestatic="false")
    ET.SubElement(root, "option", timestep=str(DT), gravity=f"0 0 {-GRAVITY}",
                  integrator="implicitfast", cone="elliptic")
    defaults = ET.SubElement(root, "default")
    ET.SubElement(defaults, "geom", friction=".85 .015 .003", condim="4", solref=".012 1",
                  solimp=".95 .999 .003", margin=".001")
    asset = ET.SubElement(root, "asset")
    ET.SubElement(asset, "hfield", name="terrain", nrow=str(world.n), ncol=str(world.n),
                  size=f"{world.half} {world.half} {world.height_scale_m} 2")
    bodies = ET.SubElement(root, "worldbody")
    terrain_contact = dict(contype="1", conaffinity="2", group="0")
    ET.SubElement(bodies, "geom", name="terrain", type="hfield", hfield="terrain", **terrain_contact)
    for obstacle in world.obstacles:
        name = obstacle["id"]
        kind = obstacle["kind"]
        if kind == "mesh":
            add_static_mesh(asset, bodies, obstacle, name=name, **terrain_contact)
        else:
            x, y, z = obstacle["half"]
            size = (x, y, z) if kind == "box" else (x, z)
            ET.SubElement(bodies, "geom", name=name, type=kind, size=_numbers(size),
                          pos=_numbers(obstacle["center"]), **terrain_contact)
    body = ET.SubElement(bodies, "body", name="harpy")
    ET.SubElement(body, "freejoint", name="free")
    ET.SubElement(body, "inertial", pos="0 0 0", mass=str(MASS_KG), fullinertia=_numbers(STANDING_INERTIA))
    harpy_contact = dict(contype="2", conaffinity="1", group="3")
    ET.SubElement(body, "geom", name="operator-and-frame", type="capsule", size=".27",
                  fromto="0 0 -.24 0 0 .51", **harpy_contact)
    for side, sign in (("left", 1), ("right", -1)):
        wing_center = (-0.015 + _WING_CENTROID[0], sign * (0.249 + _WING_CENTROID[1]), 0.25)
        ET.SubElement(body, "site", name=f"wing-pressure-{side}", pos=_numbers(wing_center), size=".02")
        ET.SubElement(body, "geom", name=f"wing-{side}", type="box", size=".21 .51 .055",
                      pos=f"-.08 {sign * .73} .25", **harpy_contact)
        for end, station in (("front", ".31"), ("rear", "-.31")):
            ET.SubElement(body, "geom", name=f"skid-{side}-{end}", type="sphere", size=".10",
                          pos=f"{station} {sign * .32} -.56", **harpy_contact)
    for name, center in ATTACHMENTS.items():
        ET.SubElement(body, "site", name=name, pos=_numbers(center), size=".03")
    if world.moving_scenery:
        finish_scenery(root, bodies)
    return ET.tostring(root, encoding="unicode")


class Harpy:
    """Select the staged inspection model and integrate its physical contacts."""

    def __init__(self, world):
        stage = world.vaderland.get("cirque_stage")
        if stage is None:
            raise ValueError("Harpy 01 requires the Northwest Cirque scenario.")
        ledge = stage["ledge"]
        ledge_top = ledge["center"][2] + ledge["half"][2]
        east, north = ledge["center"][:2]
        target_east, target_north = stage["airborne_profile"][0][:2]
        heading = math.atan2(target_north - north, target_east - east)
        self.ledge_id = ledge["id"]
        self.model = mj.MjModel.from_xml_string(build_xml(world))
        self.model.hfield_data[:] = (world.heights / self.model.hfield_size[0, 2]).ravel()
        self.data = mj.MjData(self.model)
        self.body_id = self.model.body("harpy").id
        self.wing_sites = tuple(self.model.site(f"wing-pressure-{side}").id for side in ("left", "right"))
        self.scenery = native_scenery(self.model, self.data, world)
        self.data.qpos[:3] = (east, north, ledge_top + RIDE_HEIGHT_M - 0.001)
        self.data.qpos[3:] = (math.cos(heading / 2), 0.0, 0.0, math.sin(heading / 2))
        mj.mj_forward(self.model, self.data)
        self._site_velocity = np.zeros(6)
        self._wing_forces = np.zeros((2, 3))

    def _apply_wing_loads(self):
        """Resolve pressure on each flat plate perpendicular to its local surface."""
        m, d = self.model, self.data
        density = standard_air_density(d.xipos[self.body_id, 2])
        d.qfrc_applied[:] = 0.0
        for index, site in enumerate(self.wing_sites):
            normal = d.site_xmat[site].reshape(3, 3)[:, 2]
            mj.mj_objectVelocity(m, d, mj.mjtObj.mjOBJ_SITE, site, self._site_velocity, 0)
            airspeed = self._site_velocity[3:]
            # Projected pressure of a two-sided plate. The normal-force proxy
            # coefficient is 2 sin(alpha), where alpha is local flow incidence.
            # Both lift and pressure drag emerge from resolving this force.
            pressure = -density * math.sqrt(float(airspeed @ airspeed)) * float(airspeed @ normal)
            force = self._wing_forces[index]
            force[:] = WING_SECTION_AREA_M2 * pressure * normal
            mj.mj_applyFT(m, d, force, _ZERO_MOMENT, d.site_xpos[site], self.body_id, d.qfrc_applied)

    def step(self):
        """Advance one 400 Hz integration step with gravity, contact and passive airflow."""
        if self.scenery:
            self.scenery.apply(self.data)
        mj.mj_step1(self.model, self.data)
        self._apply_wing_loads()
        mj.mj_step2(self.model, self.data)

    def support_contacts(self):
        """Yield solver contact indices and colliders for the four skid patches."""
        for index, contact in enumerate(self.data.contact):
            a, b = contact.geom
            if self.model.geom_bodyid[a] != self.body_id:
                a, b = b, a
            part = self.model.geom(a).name
            if self.model.geom_bodyid[a] == self.body_id and part.startswith("skid-"):
                yield index, part, self.model.geom(b).name

    def snapshot(self):
        d = self.data
        contact_geom = np.empty(1, dtype=np.int32)
        clearance = mj.mj_ray(self.model, d, d.qpos[:3], _DOWN, _GROUND, True, self.body_id, contact_geom)
        contacts = tuple(self.support_contacts())
        staged = any(target == self.ledge_id for _, _, target in contacts)
        return dict(variant=VARIANT, t_s=float(d.time), position_enu_m=d.qpos[:3].tolist(),
                    quaternion_wxyz=d.qpos[3:].tolist(), velocity_enu_m_s=d.qvel[:3].tolist(),
                    speed_m_s=float(np.linalg.norm(d.qvel[:3])), clearance_m=clearance if clearance >= 0 else None,
                    supported=bool(contacts), phase="staged" if staged else "passive",
                    simulation_only=True, launch_available=False,
                    capabilities=dict(passive_wing_loads=True, booster_thrust=False, articulated_controls=False))
