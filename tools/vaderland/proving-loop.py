"""Bake the optional Proving Apron Grand Loop without changing the source world."""
import argparse
import gzip
import json
import math
from pathlib import Path
import runpy
import sys

import numpy as np
from scipy.integrate import solve_ivp

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'src'))
sys.path.insert(0, str(Path(__file__).resolve().parent))
from drafting import Masonry
from vtx.live_server import world_fingerprint
from vtx.vaderland import PACK
from vtx.world import make_world

compile_supports = runpy.run_path(str(Path(__file__).with_name('proving-loop-supports.py')))['add_supports']

WORLD_SHA = '3333e153ac809f473db60750c57f181207e0378e99e078a872a9a3d854317bed'
ID = 'proving-apron-grand-loop'
WIDTH = 14.0
DECK_TOP = 164.7
ANCHOR = np.array([4475.0, -4890.0, DECK_TOP])
ROTATION = np.array([-1.0, -1.0, 1.0])
GATE_SPEED = 80.0
GRAVITY = 9.80665
FEED_LENGTH = 850.0
BRAKING_LENGTH = 550.0
RETURN_RAMP_LENGTH = 146.0
FEATHER_LENGTH = 0.32
FEATHER_DROP = 0.035


def distances(points):
    return np.r_[0.0, np.cumsum(np.linalg.norm(np.diff(points, axis=0), axis=1))]


def quintic(u):
    return u**3 * (10.0 + u * (-15.0 + 6.0 * u))


def powered_arc():
    """The surveyed powered-8 profile. Its ideal work allowance shapes the geometry only."""
    shoulder_load = 2.16
    base_load = 2.12
    crown_load = 0.70
    gravity_for_design = GRAVITY - 1.35

    def integrate(u, state):
        angle = math.tau * u * u * (3.0 - 2.0 * u)
        angle_rate = 12.0 * math.pi * u * (1.0 - u)
        sine, cosine = np.sin(angle), np.cos(angle)
        shoulder = (2.0 * sine**2 / (1.0 + sine**2))**2
        load = base_load + (shoulder_load - base_load) * shoulder
        load += (crown_load - load) * (0.5 - 0.5 * cosine)**5
        speed_squared = GATE_SPEED**2 - 2.0 * gravity_for_design * state[1]
        radius = speed_squared / (GRAVITY * max(0.08, load - cosine))
        radius = 41.0 + 0.5 * ((radius - 41.0) + np.hypot(radius - 41.0, 4.0))
        step = radius * angle_rate + 70.0 * np.exp(-26.0 * min(u, 1.0 - u))
        return step * cosine, step * sine

    integrator = solve_ivp(integrate, (0.0, 1.0), (0.0, 0.0), rtol=3e-8, atol=3e-8,
                           dense_output=True, max_step=0.008)
    assert integrator.success
    u = np.linspace(0.0, 1.0, 5001)
    x, z = integrator.sol(u)
    z -= z[-1] * u**2 * (3.0 - 2.0 * u)
    planar_station = distances(np.column_stack((x, z)))
    t = planar_station / planar_station[-1]
    line = np.column_stack((x, 32.0 * t**2 * (3.0 - 2.0 * t), z))
    station = distances(line)
    samples = np.linspace(0.0, station[-1], math.ceil(station[-1] / 0.9) + 1)
    return np.column_stack([np.interp(samples, station, axis) for axis in line.T])


def orthogonal_edges(path, width):
    tangent = np.gradient(path, distances(path), axis=0)
    tangent /= np.linalg.norm(tangent, axis=1)[:, None]
    lateral = np.tile([0.0, 1.0, 0.0], (len(path), 1))
    lateral -= tangent[:, 1, None] * tangent
    lateral /= np.linalg.norm(lateral, axis=1)[:, None]
    normal = np.cross(tangent, lateral)
    edges = np.stack((path - lateral * width / 2.0, path + lateral * width / 2.0), axis=1)
    return edges, normal


def flat_plan_edges(line, width):
    vector = np.gradient(line[:, :2], axis=0)
    lateral = np.column_stack((-vector[:, 1], vector[:, 0]))
    lateral /= np.linalg.norm(lateral, axis=1)[:, None]
    return np.stack((line[:, :2] - lateral * width / 2.0, line[:, :2] + lateral * width / 2.0), axis=1)


def terrain_at(world, points):
    return np.asarray([world.terrain_z(x, y) for x, y in points.reshape(-1, 2)]).reshape(points.shape[:-1])


def with_height(points, z):
    return np.concatenate((points, z[..., None]), axis=-1)


def add_slabs(masonry, name, center, edges, normals, first_index=0):
    """Recess the overlap beyond each end so tyres cannot strike an internal vertical cap."""
    bottom = edges - normals[:, None, :] * 0.70
    for i in range(first_index, len(edges) - 1):
        tangent = center[i + 1] - center[i]
        tangent /= np.linalg.norm(tangent)
        lead = edges[i] - tangent * FEATHER_LENGTH - normals[i] * FEATHER_DROP
        trail = edges[i + 1] + tangent * FEATHER_LENGTH - normals[i + 1] * FEATHER_DROP
        corners = np.vstack((lead, edges[i:i + 2].reshape(-1, 3), trail, bottom[i:i + 2].reshape(-1, 3)))
        masonry.hull(f'proving-loop-deck-{name}-{i:04d}', corners, 'loopBed', landable=True)
        masonry.solids[-1].update(role='deck', section=name, station_index=i)


def section(center, edges, width=WIDTH, **details):
    return {'centerline_enu': center.round(7).tolist(), 'left_enu': edges[:, 1].round(7).tolist(),
            'right_enu': edges[:, 0].round(7).tolist(), 'width_m': width, **details}


def local_sections():
    approach = np.array([[-FEED_LENGTH, 0.0, 0.0]])
    arc = powered_arc()
    runout_x = np.r_[np.arange(4.0, BRAKING_LENGTH, 4.0), BRAKING_LENGTH]
    runout = arc[-1] + np.column_stack((runout_x, np.zeros((len(runout_x), 2))))
    path = np.vstack((approach, arc, runout))
    approach_end = len(approach)
    arc_end = approach_end + len(arc) - 1
    deck_edges, normals = orthogonal_edges(path, WIDTH)
    deck_edges = ANCHOR + deck_edges * ROTATION
    normals *= ROTATION
    path = ANCHOR + path * ROTATION
    return [(name, path[indices], deck_edges[indices], normals[indices]) for name, indices in (
        ('approach', slice(0, approach_end + 1)), ('arc', slice(approach_end, arc_end + 1)),
        ('runout', slice(arc_end, len(path))))]


def return_ramp(world, exit_point, shared_edge, survey):
    xy = np.asarray(survey['return_xy_enu'])
    assert np.linalg.norm(xy[0] - exit_point[:2]) < 0.001
    xy[0] = exit_point[:2]
    station = distances(xy)
    ground = terrain_at(world, xy)
    blend = quintic(np.minimum(1.0, station / RETURN_RAMP_LENGTH))
    center = with_height(xy, DECK_TOP + blend * (ground - DECK_TOP))
    plan = flat_plan_edges(center, WIDTH)
    top = with_height(plan, DECK_TOP + blend[:, None] * (terrain_at(world, plan) - DECK_TOP))
    top[0] = shared_edge
    terrain_station = int(np.searchsorted(station, RETURN_RAMP_LENGTH))
    return center, top, terrain_station


def make_routes(sections, survey):
    def plan(name, step=1):
        points = sections[name]['centerline_enu']
        kept = points[::step]
        if kept[-1] != points[-1]:
            kept.append(points[-1])
        return [point[:2] for point in kept]

    return [
        {'name': 'Proving Apron Grand Loop access', 'kind': 'road', 'points': plan('approach'),
         'width_m': WIDTH, 'surface': 'paved', 'section': 'approach'},
        {'name': 'Proving Apron Grand Loop deck', 'kind': 'road', 'points': plan('arc', 8),
         'width_m': WIDTH, 'surface': 'bridge', 'section': 'arc'},
        {'name': 'Proving Apron Grand Loop braking straight', 'kind': 'road', 'points': plan('runout'),
         'width_m': WIDTH, 'surface': 'bridge', 'section': 'runout'},
        {'name': 'Proving Apron Grand Loop return to ' + survey['gallery_route'], 'kind': 'road',
         'points': plan('return', 3),
         'width_m': WIDTH, 'surface': 'paved', 'section': 'return'},
    ]


def build(world):
    if world_fingerprint(world) != WORLD_SHA:
        raise ValueError('Grand Loop authoring requires unchanged Vaderland 33.1 terrain and scenery')
    survey = json.loads((PACK / 'proving-loop-survey.json').read_bytes())
    masonry = Masonry()
    sections = {}
    for name, center, top, normals in local_sections():
        if name == 'approach':
            sections[name] = section(center, top, terrain_from_index=0, terrain_through_index=len(center) - 1)
            continue
        if name == 'arc':
            # The native apron supplies support at the tangent until the ramp definitively lifts off.
            clear = top[:, :, 2] - terrain_at(world, top[:, :, :2])
            first = int(np.flatnonzero(np.max(clear[1:], axis=1) >= 0.002)[0])
            sections[name] = section(center, top, first_collision_station_index=first)
        else:
            first = 0
            sections[name] = section(center, top)
            road, road_top, terrain_station = return_ramp(world, center[-1], top[-1], survey)
        add_slabs(masonry, name, center, top, normals, first_index=first)
    return_normals = np.tile([0.0, 0.0, 1.0], (terrain_station + 1, 1))
    add_slabs(masonry, 'return', road[:terrain_station + 1], road_top[:terrain_station + 1], return_normals)
    sections['return'] = section(road, road_top, terrain_from_index=terrain_station, terrain_through_index=len(road) - 1)
    compile_supports(masonry, world, np.asarray(sections['arc']['centerline_enu']),
                     np.asarray(sections['runout']['centerline_enu']), road[:terrain_station + 1])
    gallery = next(route for route in world.vaderland['routes'] if route['name'] == survey['gallery_route'])
    tie = next(i for i, point in enumerate(gallery['points']) if np.linalg.norm(road[-1, :2] - point) < 0.003)
    finish = gallery['points'][tie + 8]
    routes = make_routes(sections, survey)
    return {'id': ID, 'units': 'm', 'world_fingerprint_before_overlay': WORLD_SHA, 'routes': routes,
            'solids': masonry.solids, 'profile': {'start': [5317.0, -4890.0],
                'start_heading_deg': 270.0, 'start_surface_m': DECK_TOP,
                'finish': finish, 'gallery_tie': road[-1, :2].tolist(), 'collision_feather_length_m': FEATHER_LENGTH,
                'collision_feather_recess_m': FEATHER_DROP, 'braking_length_m': BRAKING_LENGTH, 'sections': sections}}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=PACK / 'proving-loop.json.gz')
    args = parser.parse_args()
    payload = build(make_world('vaderland-33'))
    encoded = json.dumps(payload, separators=(',', ':'), allow_nan=False).encode()
    args.output.write_bytes(gzip.compress(encoded, mtime=0))
    print(f'Wrote {len(payload["solids"])} solids to {args.output}')


if __name__ == '__main__':
    main()
