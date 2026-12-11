"""Add a separately versioned, level eastern approach to the Proving Apron."""

import math

import numpy as np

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


def make_access_world(seed=41031):
    world = survey.make_world(BASE, seed)
    if survey.world_fingerprint(world) != BASE_HASH:
        raise ValueError("The eastern approach requires the reviewed Playgrounds survey.")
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
    world.id = world.environment_key = ENVIRONMENT
    world.version = VERSION
    world.label = "Vaderland Playgrounds · Proving Apron East"
    world.default_departure = START[:]
    world.default_destination = list(profile["finish"])
    return world


def register():
    survey.ENVIRONMENTS[ENVIRONMENT] = make_access_world
    survey.ENVIRONMENT_ALIASES[ENVIRONMENT] = ENVIRONMENT
