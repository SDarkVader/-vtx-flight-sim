"""Native bearing and surveyed launch supports for new stock R6 placements."""

from copy import copy
from functools import wraps
from itertools import product
import math

import mujoco as mj
import numpy as np

MERIDIAN = "vaderland-33-meridian"
_GROUND = np.array([1, 0, 0, 0, 0, 0], dtype=np.uint8)
_DOWN = np.array([0., 0., -1.])
_CORNERS = np.array(list(product((-1., 1.), repeat=3)))
# Original provisional six-foot relief and edge tests are applied in the
# support plane. Limit grade separately using the available gear stroke.
_RELIEF_M = .065


def _slope(xy, heights):
    return np.linalg.lstsq(xy - xy.mean(axis=0), heights - heights.mean(), rcond=None)[0]


def _survey(world, point, purpose, variant, validate):
    """Keep the world validator (including water, vertical column and roof edges).

    A uniform grade is not a step. Subtract just the local incline for the
    validator's height differences, leaving its centre height and all solids
    unchanged. The compiled plant independently checks the actual footprint.
    """
    x, y = point.x_m, point.y_m
    if max(abs(x), abs(y)) > world.half - 8:
        return validate(world, point, purpose, variant)
    a = np.arange(6) * (math.pi / 3)
    xy = np.column_stack((x + 1.9 * np.cos(a), y + 1.9 * np.sin(a)))
    dz = _slope(xy, np.array([world.surface_z(*p) for p in xy]))
    survey = copy(world)
    survey.surface_z = lambda e, n: float(world.surface_z(e, n) - dz @ [e-x, n-y])
    return validate(survey, point, purpose, variant)


def _fit_feet(craft, heading, terrain_z):
    m, d = craft.model, craft.data
    shoes = craft.foot_geoms
    if len(shoes) != 6 or any(m.geom_type[g] != mj.mjtGeom.mjGEOM_BOX for g in shoes):
        raise ValueError("The R6 six-foot contact geometry could not be verified")
    travel = min(np.ptp(m.jnt_range[craft.jids[f"gear{i}_stroke"]]) for i in range(1, 7))
    origin_z = terrain_z + 3.

    def surface(xy):
        hit = mj.mj_ray(m, d, np.array([*xy, origin_z]), _DOWN, _GROUND, True, -1, None)
        if hit < 0 or not math.isfinite(hit):
            raise ValueError("No surveyed surface under an R6 foot")
        return origin_z - hit

    xy = d.geom_xpos[shoes, :2].copy()
    heights = np.array([surface(p) for p in xy])
    dz = _slope(xy, heights)
    # A grade requiring more than a full stroke from edge to edge is
    # unsuitable even if the least-squares residual happens to be zero.
    if np.ptp(heights) > travel or 3.8 * np.linalg.norm(dz) > travel:
        raise ValueError("Slope across R6 feet exceeds the surveyed gear travel")
    normal = np.array([-dz[0], -dz[1], 1.])
    normal /= np.linalg.norm(normal)
    yaw = math.radians(heading)
    nose_xy = np.array([math.sin(yaw), math.cos(yaw)])
    nose = np.array([*nose_xy, dz @ nose_xy])
    nose /= np.linalg.norm(nose)
    # The R6 nose is local -Y. Keep the horizontal bearing exact.
    axes = np.column_stack((np.cross(normal, nose), -nose, normal))
    mj.mju_mat2Quat(d.qpos[3:7], axes.ravel())
    mj.mj_forward(m, d)
    offsets = []
    for g in shoes:
        corners = d.geom_xpos[g] + (_CORNERS * m.geom_size[g]) @ d.geom_xmat[g].reshape(3, 3).T
        bottom = corners[np.argsort(corners @ normal)[:4]]
        offsets.append(max(surface(p[:2]) - p[2] for p in [*bottom, bottom.mean(axis=0)]))
    if np.ptp(offsets) > _RELIEF_M:
        raise ValueError("R6 feet span a step beyond the six-foot support limit")
    d.qpos[2] += max(offsets) + .01
    mj.mj_forward(m, d)
    if any(c.dist < 0 for c in d.contact):
        raise ValueError("R6 placement overlaps collision geometry")

    # Let the passive suspension settle on a disposable MuJoCo state.
    # Never run a clock, burn fuel or advance the inspection / launch data.
    probe = copy(d)
    support = set(shoes)
    for _ in range(round(1. / m.opt.timestep)):
        craft.contact_step(m, probe)
        touched = set()
        for c in probe.contact:
            if c.efc_address < 0:
                continue
            for g in c.geom:
                if m.geom_group[g] == 1:
                    if g not in support:
                        raise ValueError("R6 body or rotor touches scenery as the gear settles")
                    touched.add(g)
    if (touched != support or not np.isfinite(probe.qpos).all()
            or np.linalg.norm(probe.qpos[:2] - d.qpos[:2]) > _RELIEF_M
            or np.linalg.norm(probe.qvel[:3]) > .03):
        raise ValueError("R6 suspension cannot settle on all six feet here")


def install(simulator):
    """Use one placement convention for inspection, selection restore and launch."""
    original = simulator.place_at_departure
    if getattr(original, "_native_r6_heading", False):
        return
    validate = simulator.landing_support

    @wraps(validate)
    def landing_support(world, point, purpose, variant):
        if variant == "r6" and purpose == "departure" and world.environment_key == MERIDIAN:
            return _survey(world, point, purpose, variant, validate)
        return validate(world, point, purpose, variant)

    @wraps(original)
    def place_at_departure(aircraft, request, terrain_z):
        if getattr(request, "placement_id", None):
            from placement import place_aircraft
            return place_aircraft(aircraft, request)
        if request.airframe_variant != "r6":
            return original(aircraft, request, terrain_z)
        fitted = aircraft.world.environment_key == MERIDIAN
        if request.departure_heading_deg is None and not fitted:
            return original(aircraft, request, terrain_z)
        heading = 180. if request.departure_heading_deg is None else request.departure_heading_deg
        if not math.isfinite(heading):
            raise ValueError("R6 departure bearing must be finite")
        heading %= 360.
        result = original(aircraft, request, terrain_z)
        half_angle = .5 * math.radians(180. - heading)
        aircraft.data.qpos[3:7] = [math.cos(half_angle), 0., 0., math.sin(half_angle)]
        mj.mj_forward(aircraft.model, aircraft.data)
        if fitted:
            _fit_feet(aircraft, heading, terrain_z)
        aircraft.departure_heading_deg = heading
        return result

    place_at_departure._native_r6_heading = True
    simulator.landing_support = landing_support
    simulator.place_at_departure = place_at_departure
