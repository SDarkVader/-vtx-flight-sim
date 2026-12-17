"""Shared F01 checkpoint geometry, surveyed in ENU metres.

The station centreline passes 7.50 m to the left of the landing table datum.
Re-use the actual 45 convex F01 bearing, structure and crane solids. The 33
separate curved road pieces belong only to the original mountain switchback.
The additional stations use the straight, solid decks in meridian_alpine.
"""
from collections import Counter
from copy import copy
from functools import wraps
import json
from math import cos, hypot, sin
from pathlib import Path

import numpy as np
from scipy.spatial import ConvexHull

from vtx.mission_selection import SurfaceDecision

# Same roof and vertical approach margins as TestWorld.validate.
EDGE_M = 4.5
COLUMN_M = 5.5

ORIGIN = np.array([-3340., 5760., 224.614691])
YAW = 1.40144952123068
ROAD_OFFSET = np.array([0., 7.5, 0.])
ROAD_IDS = ("f01-lane-", "f01-left-", "f01-right-")


def _basis(angle):
    c, s = cos(angle), sin(angle)
    return np.array([[c, -s, 0.], [s, c, 0.], [0., 0., 1.]])


def _copy(solid, number, datum, rotation):
    # An orthogonal transformation preserves the source winding, plane
    # distances and hull rather than fitting a new mesh to rounded points.
    vertices = np.round(np.asarray(solid["vertices"]) @ rotation.T, 9)
    planes = np.asarray(solid["planes"], dtype=float).copy()
    planes[:, :3] = np.round(planes[:, :3] @ rotation.T, 12)
    center = datum + rotation @ (np.asarray(solid["center"])-ORIGIN)
    return dict(solid, id=f"alpine-{number}-{solid['id']}", role="freight-copy",
                source=solid["id"], checkpoint=number,
                center=np.round(center, 9).tolist(),
                half=np.max(np.abs(vertices), axis=0).tolist(),
                vertices=vertices.tolist(), planes=planes.tolist(),
                faces=[face.copy() for face in solid["faces"]])


def install_freight(world):
    """Install distinct physical copies without creating cargo or site records."""
    stops = world.vaderland["meridian_alpine"]["checkpoints"]
    if [stop["index"] for stop in stops] != list(range(5)):
        raise ValueError("F01 and four surveyed checkpoints required")
    source = [s for s in world.obstacles if s.get("role") == "station"
              and s["id"].startswith("f01-") and not s["id"].startswith(ROAD_IDS)]
    if (len(source) != 45 or len({s["id"] for s in source}) != 45
            or any(s["kind"] != "mesh" for s in source)
            or any(s.get("role") == "freight-copy" for s in world.obstacles)):
        raise ValueError("Expected the original F01 structure only")
    frame = _basis(YAW)
    if (np.linalg.norm(stops[0]["center"] - (ORIGIN + frame @ ROAD_OFFSET)) > .005
            or np.linalg.norm(_basis(stops[0]["yaw_rad"])-frame) > 1.e-5):
        raise ValueError("First checkpoint misses the measured F01 lane")
    copies = []
    for stop in stops[1:]:
        basis = _basis(stop["yaw_rad"])
        datum = np.asarray(stop["center"]) - basis @ ROAD_OFFSET
        rotation = basis @ frame.T
        copies.extend(_copy(s, stop["index"], datum, rotation) for s in source)
    world.obstacles.extend(copies)
    world._shells.extend((s, np.asarray(s["planes"])) for s in copies)


def _outline(solid):
    points = np.asarray(solid["vertices"])[:, :2] + solid["center"][:2]
    return ConvexHull(points)


def _inside(hull, xy):
    return np.all(hull.equations[:, :2] @ xy + hull.equations[:, 2] <= 1.e-6)


def _distance(edges, xy):
    a, b = np.asarray(edges).transpose(1, 0, 2)
    delta = b - a
    t = np.sum((xy - a) * delta, axis=1) / np.sum(delta * delta, axis=1)
    return np.linalg.norm(xy - a - np.clip(t, 0., 1.)[:, None] * delta, axis=1).min()


def _deck_departure(world, point, variant, gate, cargo, validate):
    # The nose and throat are flush. Check the exterior of their union,
    # not the axis-aligned bounds of each slab or the trusses underneath.
    xy = np.array([point.x_m, point.y_m])
    prefix = f"alpine-{gate}-f01-" if gate else "f01-"
    # The scenery-off world keeps the height index but omits contacts.
    # Refuse unsupported deck starts instead of seating on the road below.
    solids = world.obstacles or (o for o, _ in world._shells)
    station = {o["id"]: o for o in solids if o["id"].startswith(prefix)}
    panels = [station[prefix + part] for part in ("nose", "throat")]
    hulls = [_outline(panel) for panel in panels]
    if not any(_inside(hull, xy) for hull in hulls):
        return validate(world, point, "departure", variant)
    if not world.obstacles:
        return SurfaceDecision(False, "Enable scenery collisions to start on the F01 cargo deck")
    z = panels[0]["center"][2] + panels[0]["half"][2]
    if not all(o["landable"] and abs(o["center"][2] + o["half"][2] - z) < 1.e-6
               for o in panels):
        return SurfaceDecision(False, "F01 cargo deck is not level and supported")
    edges = Counter(tuple(sorted(map(tuple, edge.round(6))))
                    for hull in hulls for edge in hull.points[hull.simplices])
    if _distance([edge for edge, count in edges.items() if count == 1], xy) < EDGE_M:
        return SurfaceDecision(False, "F01 deck edge: insufficient rotor and gear margin")
    # Keep the full vertical column clear, including angled beams, canopy
    # and loads. The copies have no cargo. Cargo lives outside the plant.
    for o in station.values():
        if o["center"][2] + o["half"][2] > z + 1.e-6:
            hull = _outline(o)
            if _inside(hull, xy) or _distance(hull.points[hull.simplices], xy) < COLUMN_M:
                return SurfaceDecision(False, "F01 structure blocks the vertical departure column")
    if gate == 0 and any(np.linalg.norm(xy - center) < COLUMN_M + radius for center, radius in cargo):
        return SurfaceDecision(False, "F01 cargo blocks the vertical departure column")

    # Only the station's box tests have been superseded. Retain its exact
    # surface meshes, all other obstacles and the normal water, gear and
    # footprint checks. Never edit the shared world or the physical model.
    local = copy(world)
    local.obstacles = [o for o in world.obstacles if o["id"] not in station]
    result = validate(local, point, "departure", variant)
    if result.valid and abs(result.terrain_z_m - z) > .001:
        return SurfaceDecision(False, "F01 deck height differs from the surface survey")
    return result


def install_departures(simulator, root):
    """Use the same survey for preflight, launch and position validation."""
    from meridian_grade import ENVIRONMENT, PIN

    import meridian_roofs

    validate = simulator.landing_support
    if getattr(validate, "_freight_departures", False):
        return
    sites = json.loads(Path(__file__).with_name("ovb_sites.json").read_bytes())
    specs = json.loads((root / "assets/vtx_ovb/vtx_asset_specs_r02.json").read_bytes())
    radii = {a["code"]: hypot(*a["outer_dims_vtx_m"][:2]) / 2 for a in specs["cargo_assets"]}
    cargo = [(s["enu_m"][:2], radii[s["code"]]) for s in sites["sites"] if s["support"] == "f01-nose"]
    if sites["world_sha256"] != PIN or len(cargo) != 6:
        raise ValueError("F01 requires the six surveyed Meridian loads")

    def check_surface(world, point, purpose, variant):
        # A single Phantom departure samples only once. Keep its direct path.
        # Repeated footprint queries benefit from the existing bounded surface
        # index. Filter only surface_z on a disposable copy, after deck checks.
        if (world.environment_key == ENVIRONMENT and variant in ("r6", "phantom-a10d")
                and (purpose == "destination" or (purpose == "departure" and variant == "r6"))):
            from air_tours import _SurfaceIndex
            local = copy(world)
            local.surface_z = _SurfaceIndex(world).surface_z
            return validate(local, point, purpose, variant)
        return validate(world, point, purpose, variant)

    @wraps(validate)
    def landing_support(world, point, purpose, variant):
        if (purpose == "departure" and variant in ("r6", "phantom-a10d")
                and world.environment_key == ENVIRONMENT):
            for gate in world.vaderland["meridian_alpine"]["checkpoints"]:
                x, y, _ = gate["center"]
                if hypot(point.x_m - x, point.y_m - y) < 35.:
                    return _deck_departure(world, point, variant, gate["index"], cargo, check_surface)
            result = check_surface(world, point, purpose, variant)
            return meridian_roofs.survey(world, point, variant, validate, result)
        return check_surface(world, point, purpose, variant)

    place = simulator.place_at_departure

    @wraps(place)
    def place_at_departure(aircraft, request, terrain_z):
        result = place(aircraft, request, terrain_z)
        if (not getattr(request, "placement_id", None) and request.airframe_variant in ("r6", "phantom-a10d")
                and aircraft.world.environment_key == ENVIRONMENT):
            meridian_roofs.check_support(aircraft, request, terrain_z)
        return result

    simulator.place_at_departure = place_at_departure
    landing_support._freight_departures = True
    simulator.landing_support = landing_support
