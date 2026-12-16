"""Flat, static building roofs for native Meridian aircraft departures."""

from copy import copy
from itertools import product
from math import hypot

import mujoco as mj
import numpy as np

from vtx.mission_selection import SurfaceDecision
from vtx.phantom.geometry import PODS
from vtx.phantom.terrain_ray import GROUND_GROUP

_DOWN = np.array([0., 0., -1.])
_CORNERS = np.array(list(product((-1., 1.), repeat=3)))
_EPS = 1.e-5


def _roof_at(world, x, y, z):
    """Test a real top face. A mesh's bounding rectangle is not its roof."""
    for o in world.obstacles:
        if o.get("role") != "architecture" or "motion" in o:
            continue
        cx, cy, cz = o["center"]
        a, b, c = o["half"]
        if abs(cz + c - z) > _EPS or abs(x-cx) > a or abs(y-cy) > b:
            continue
        if o["kind"] == "box":
            return True
        if o["kind"] == "cylinder" and hypot(x-cx, y-cy) <= a:
            return True
        if o["kind"] == "mesh":
            planes = np.asarray(o["planes"])
            if (np.any(planes[:, 2] > 1. - 1.e-9)
                    and np.all(planes @ [x-cx, y-cy, c, 1.] <= _EPS)):
                return True
    return False


def survey(world, point, variant, validate, original):
    """Recheck false exclusions from stacked floors and rectangular edge margins.

    Keep the original height queries, water, boundary, swept envelope and
    vertical column checks. The full, unmodified world goes into MuJoCo.
    """
    from air_tours import _SurfaceIndex

    if original.valid or not world.obstacles:
        return original
    x, y = point.x_m, point.y_m
    surface = _SurfaceIndex(world).surface_z
    z = surface(x, y)
    if not _roof_at(world, x, y, z):
        return original
    local = copy(world)
    local.surface_z = surface
    # Only exempt the flat roof and buried storeys from the AABB loop.
    # Obstructions, including parapets and moving solids, remain in it.
    local.obstacles = [o for o in world.obstacles if "motion" in o
                       or o["center"][2] + o["half"][2] > z + _EPS
                       or (o.get("role") != "architecture"
                           and o["center"][2] + o["half"][2] >= z - _EPS)]
    result = validate(local, point, "departure", variant)
    if not result.valid:
        return result
    return SurfaceDecision(True, "Roof approach clear; gear support checked at placement", z)


def _patches(craft, variant):
    """World-space contact points at the actual fitted heading and configuration."""
    m, d = craft.model, craft.data
    if variant == "r6":
        for g in craft.foot_geoms:
            corners = d.geom_xpos[g] + (_CORNERS * m.geom_size[g]) @ d.geom_xmat[g].reshape(3, 3).T
            bottom = corners[np.argsort(corners[:, 2])[:4]]
            yield from bottom[:, :2]
            yield bottom[:, :2].mean(axis=0)
    else:
        road = craft.start_configuration == "road"
        for pod in PODS:
            g = craft.gid[("tyre_" if road else "foot_") + pod]
            center = d.geom_xpos[g, :2]
            yield center
            if road:
                axle = d.geom_xmat[g].reshape(3, 3)[:2, 2]
                yield center - axle * m.geom_size[g, 1]
                yield center + axle * m.geom_size[g, 1]


def check_support(craft, request, z):
    """Never let a missing corner settle on a lower storey or on the ground."""
    if not _roof_at(craft.world, *request.departure, z):
        return
    for xy in _patches(craft, request.airframe_variant):
        depth = mj.mj_ray(craft.model, craft.data, np.array([*xy, z + 1.]), _DOWN,
                          GROUND_GROUP, True, -1, None)
        if not np.isfinite(depth) or abs(depth - 1.) > .002:
            raise ValueError("Roof edge: the selected heading leaves landing gear unsupported")
