"""Build the separately versioned approaches to the Proving Apron Grand Loop."""

import math

import numpy as np
from scipy.spatial import ConvexHull

from vtx import world as survey


ENVIRONMENT = "vaderland-33-proving-east-access"
VERSION = "33.1-proving-east-r1"
BASE = "vaderland-33-playgrounds"
BASE_HASH = "3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c"
LEVEL_M = 164.7
WIDTH_M = 14.0
STAGING_EAST = 6420.0
START = [6380.4, -4890.0]
APPROACH_NAME = "Proving Apron eastern run-up"
CONNECTOR_NAME = "Proving Apron eastern link"
WEST_TURN_X = -6140.0
WEST_START = [WEST_TURN_X + 40.0, -4922.0]
WEST_APPROACH = "Proving Apron western run-up"
WEST_CONNECTOR = "Proving Apron western link"


def alignment(apron_entry, junction):
    """Join the original road to a slow turn, then the westbound acceleration straight."""
    start = np.asarray(junction, dtype=float)
    end = np.asarray([5235.0, -4680.0])
    controls = np.array([start, start + [146.0, -10.0], end - [220.0, 0.0], end])
    u = np.linspace(0.0, 1.0, 61)[:, None]
    turn_in = (1-u)**3 * controls[0] + 3*u*(1-u)**2 * controls[1] + 3*u**2*(1-u) * controls[2] + u**3 * controls[3]
    service_straight = np.column_stack((np.linspace(end[0], STAGING_EAST, 82)[1:], np.full(81, end[1])))
    theta = np.linspace(0.0, math.pi, 49)[1:]
    staging_turn = np.column_stack((STAGING_EAST + 105.0 * np.sin(theta), -4785.0 + 105.0 * np.cos(theta)))
    link = np.vstack((turn_in, service_straight, staging_turn)).round(6)
    approach = np.column_stack((np.linspace(STAGING_EAST, apron_entry[0], 76), np.full(76, apron_entry[1]))).round(6)
    return {"east-link": link, "east-run-up": approach}


def section(points):
    tangent = np.gradient(points, axis=0)
    tangent[-1] = [-1.0, 0.0]
    lateral = np.column_stack((-tangent[:, 1], tangent[:, 0]))
    lateral *= (WIDTH_M * 0.5 / np.linalg.norm(lateral, axis=1))[:, None]

    def at_level(xy):
        return np.column_stack((xy, np.full(len(xy), LEVEL_M))).round(6).tolist()

    # The authored loop's left/right edges use the local transverse convention.
    return {"centerline_enu": at_level(points), "left_enu": at_level(points + lateral),
            "right_enu": at_level(points - lateral), "width_m": WIDTH_M}


def grade_terrain(world, paths):
    step = 2.0 * world.half / (world.n - 1)
    all_points = np.concatenate(tuple(paths.values()))
    core = WIDTH_M * 0.5 + math.sqrt(2.0) * step
    shoulder = core + 66.0
    low = np.floor((all_points.min(axis=0) - shoulder + world.half) / step).astype(int)
    high = np.ceil((all_points.max(axis=0) + shoulder + world.half) / step).astype(int) + 1
    x, y = np.meshgrid(np.arange(low[0], high[0]) * step - world.half,
                       np.arange(low[1], high[1]) * step - world.half)
    samples = np.stack((x, y), axis=-1)
    distance_squared = np.full(x.shape, np.inf)
    for points in paths.values():
        for start, end in zip(points[:-1], points[1:]):
            run = end - start
            distance = samples - start
            u = np.clip(np.sum(distance * run, axis=-1) / (run @ run), 0.0, 1.0)
            offset = distance - u[:, :, None] * run
            distance_squared = np.minimum(distance_squared, np.sum(offset * offset, axis=-1))
    ratio = np.clip((np.sqrt(distance_squared) - core) / (shoulder - core), 0.0, 1.0)
    merge = ratio**3 * (10.0 + ratio * (-15.0 + 6.0 * ratio))
    patch = world.heights[low[1]:high[1], low[0]:high[0]]
    graded = (LEVEL_M + merge * (patch - LEVEL_M)).round(7)
    patch[ratio < 1.0] = graded[ratio < 1.0]


def _extend_east(world):
    profile = world.vaderland["proving_loop"]
    routes = world.vaderland["routes"]
    source = next(route for route in routes if route["name"] == "Proving ground access")
    apron_entry = profile["sections"]["approach"]["centerline_enu"][0][:2]
    paths = alignment(apron_entry, source["points"][-1])
    grade_terrain(world, paths)
    for key, name in (("east-link", CONNECTOR_NAME), ("east-run-up", APPROACH_NAME)):
        points = paths[key]
        profile["sections"][key] = section(points)
        routes.append({"name": name, "kind": "road", "points": points.tolist(), "width_m": WIDTH_M,
                       "surface": "paved", "section": key})
    world.vaderland["places"].append({"name": "Proving Apron eastern run-up", "point": START[:]})
    world.vaderland["playgrounds_source"] = {"id": BASE, "version": world.version, "sha256": BASE_HASH}


def make_access_world(seed=41031):
    world = survey.make_world(BASE, seed)
    if survey.world_fingerprint(world) != BASE_HASH:
        raise ValueError("The eastern approach requires the reviewed Playgrounds survey.")
    _extend_east(world)
    profile = world.vaderland["proving_loop"]
    world.id = world.environment_key = ENVIRONMENT
    world.version = VERSION
    world.label = "Vaderland Playgrounds · Proving Apron East"
    world.default_departure = START[:]
    world.default_destination = list(profile["finish"])
    return world


def _west_sections(world, sections):
    """Follow the survey west out of the loop, round the hairpin and back to Gallery East."""
    end_x, y, level = sections["runout"]["centerline_enu"][-1]
    # The feeder drops to the existing hillside on its last 600 m. At x=2900
    # the ground is a single plane across the road, including the grid seam.
    radius, tie_x = 100.0, 2900.0
    feeder_y = y + 2 * radius
    x = np.r_[np.linspace(WEST_TURN_X, tie_x - 600, 141), np.arange(tie_x - 580, tie_x + 1, 20)]
    t = np.clip((x - tie_x + 600) / 600, 0, 1)
    ease = t*t*(3 - 2*t)
    turn = np.linspace(0, math.pi, 61)[:-1]
    # Rejoin the northbound tangent of the original return before its long right turn.
    original = sections["return"]
    join = 160
    join_x, join_y, _ = original["centerline_enu"][join]
    bend = join_y - feeder_y
    tangent_x = join_x - bend
    angle = np.linspace(0, math.pi / 2, 41)[:-1]
    run, link, road = ({"width_m": WIDTH_M} for _ in range(3))
    for key, offset in (("centerline_enu", 0.0), ("left_enu", WIDTH_M / 2), ("right_enu", -WIDTH_M / 2)):
        # Cross-sections are normal to the analytic tangents, including both turn joins.
        run[key] = [[float(east), y - offset, level] for east in np.linspace(end_x, WEST_TURN_X, 161)]
        arc = np.column_stack((WEST_TURN_X - (radius + offset)*np.sin(turn),
                               y + radius - (radius + offset)*np.cos(turn), np.full_like(turn, level)))
        height = level + ease * (world.terrain_z(tie_x, feeder_y + offset) - level)
        straight = np.column_stack((x, np.full_like(x, feeder_y + offset), height))
        link[key] = np.vstack((arc, straight)).round(7).tolist()
        east = np.linspace(tie_x, tangent_x, 11)[:-1]
        north = np.column_stack((tangent_x + (bend - offset)*np.sin(angle),
                                 join_y - (bend - offset)*np.cos(angle)))
        xy = np.vstack((np.column_stack((east, np.full_like(east, feeder_y + offset))), north))
        road[key] = [[float(a), float(b), world.terrain_z(a, b)] for a, b in xy.round(7)] + original[key][join:]
    road.update(terrain_from_index=0, terrain_through_index=len(road["centerline_enu"]) - 1)
    return {"west-run-up": run, "west-link": link, "return": road}


def _hull(name, vertices, deck=False):
    """One convex solid shared by the solver, the site selector and the native renderer."""
    vertices = np.round(vertices, 7)
    center = (vertices.max(axis=0) + vertices.min(axis=0)) / 2
    local = (vertices - center).round(8)
    hull = ConvexHull(local)
    faces = hull.simplices.copy()
    a, b, c = local[faces].transpose(1, 0, 2)
    reverse = np.sum(np.cross(b-a, c-a) * hull.equations[:, :3], axis=1) < 0
    faces[reverse] = faces[reverse, ::-1]
    return dict(id="proving-loop-" + name, kind="mesh", finish="shell",
                center=center.round(8).tolist(), half=np.max(abs(local), axis=0).tolist(),
                vertices=local.tolist(), faces=faces.tolist(),
                planes=np.unique(hull.equations.round(11), axis=0).tolist(),
                role="deck" if deck else "support", landable=deck,
                skin="loopBed" if deck else "loopStone", color="#40505a" if deck else "#756e61")


def _viaduct(world, profile, key):
    """Span the sound above the existing shoreline. Keep the loop's recessed collision seams."""
    course = profile["sections"][key]
    pairs = np.stack((course["left_enu"], course["right_enu"]), axis=1)
    overlap = profile["collision_feather_length_m"]
    recess = [0, 0, profile["collision_feather_recess_m"]]
    last_pier = None
    for i, (start, end) in enumerate(zip(pairs[:-1], pairs[1:])):
        edge = end - start
        cap = edge * (overlap / np.linalg.norm(edge, axis=1))[:, None]
        top = np.vstack((start, end))
        vertices = np.vstack((top, top - [0, 0, 1.25], start - cap - recess, end + cap - recess))
        deck = _hull(f"deck-{key}-{i:04d}", vertices, deck=True)
        deck.update(section=key, station_index=i)
        yield deck

        # Space piers by distance so the finer curve and ramp samples do not create walls.
        xy = start[:, :2].mean(axis=0)
        if last_pier is not None and np.linalg.norm(xy - last_pier) < 48.0:
            continue
        last_pier = xy
        across = (start[0, :2] - start[1, :2]) / WIDTH_M
        along = np.array([across[1], -across[0]])
        base = world.terrain_z(*xy)
        head = start[:, 2].min() - 1.0
        if head - base < 1.0:
            continue
        sides = np.array([[-1], [-1], [1], [1]]) * along
        ends = np.array([[-1], [1], [1], [-1]]) * across
        foot = xy + 2.6*sides + 2.8*ends
        cap = xy + 2.6*sides + 5.2*ends
        bottom = min(world.terrain_z(*point) for point in foot) - 1.0
        yield _hull(f"{key}-pier-{i:04d}", np.vstack((
            np.column_stack((foot, np.full(4, bottom))), np.column_stack((cap, np.full(4, head))))))


def extend_approaches(world):
    """Extend a fresh Playgrounds survey in place. The caller assigns the new world identity."""
    _extend_east(world)
    profile = world.vaderland["proving_loop"]
    profile.update(west_start=WEST_START[:], east_start=START[:])
    sections = profile["sections"]
    sections.update(_west_sections(world, sections))
    routes = world.vaderland["routes"]
    road = next(route for route in routes if route.get("section") == "return")
    road["points"] = [point[:2] for point in sections["return"]["centerline_enu"]]
    # Retire only the descending exit turn and its two supports. The original
    # braking straight and every station of the loop itself remain intact.
    retired = {o["id"] for o in world.obstacles if o["id"].startswith(
        ("proving-loop-deck-return-", "proving-loop-return-ramp-"))}
    world.obstacles[:] = [o for o in world.obstacles if o["id"] not in retired]
    world._shells[:] = [(o, planes) for o, planes in world._shells if o["id"] not in retired]
    for key, name in (("west-run-up", WEST_APPROACH), ("west-link", WEST_CONNECTOR)):
        points = [point[:2] for point in sections[key]["centerline_enu"]]
        routes.append(dict(name=name, kind="road", points=points, width_m=WIDTH_M, surface="bridge", section=key))
        for hull in _viaduct(world, profile, key):
            world.obstacles.append(hull)
            world._shells.append((hull, np.asarray(hull["planes"])))
    world.vaderland["places"].append({"name": WEST_APPROACH, "point": WEST_START[:]})


APPROACHES = "vaderland-33-loop-approaches"
APPROACHES_VERSION = "33.1-loop-approaches-r1"


def make_approaches_world(seed=41031):
    world = survey.make_world(BASE, seed)
    if survey.world_fingerprint(world) != BASE_HASH:
        raise ValueError("The Grand Loop approaches require the reviewed Playgrounds survey.")
    extend_approaches(world)
    world.id = world.environment_key = APPROACHES
    world.version = APPROACHES_VERSION
    world.label = "Vaderland Playgrounds · Grand Loop approaches"
    return world


def register():
    from meridian_grade import ENVIRONMENT as avenue, make_meridian_world
    survey.ENVIRONMENTS[avenue] = make_meridian_world
    survey.ENVIRONMENT_ALIASES[avenue] = avenue
    survey.ENVIRONMENTS[APPROACHES] = make_approaches_world
    survey.ENVIRONMENT_ALIASES[APPROACHES] = APPROACHES
    survey.ENVIRONMENTS[ENVIRONMENT] = make_access_world
    survey.ENVIRONMENT_ALIASES[ENVIRONMENT] = ENVIRONMENT
