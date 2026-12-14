"""Bake visual footway wear into spare A of the surveyed Meridian court field.

The RGB survey, road network, terrain heights and contacts remain authoritative.
Use the native meridian.json, then pass --check to reproduce without writing.
"""
import argparse
import hashlib
import json
from pathlib import Path

import numpy as np

FIELD = Path(__file__).resolve().parents[2] / "native/world/meridian-courts.bin"
ORIGINAL = "8a9dbf4c8d6386c5ae110b4aa6a2451e3499a354eaac4e6e635a460387ea55d2"
SURVEY = "79ad672bce465326f0d94c3b9d8e7e114e1498acee29fea9b2b6723de3ffe9a9"
ORIGIN = np.array([-3300., 1400.])
CELL = 8.
RADIUS = 16.


def height(terrain, p):
    # South-first 20 m survey. Use the actual two triangles for screening steep grades.
    grid = (p + 8000.) / 20.
    i, j = grid.astype(int).T
    x, y = (grid - np.floor(grid)).T
    a, b = terrain[j, i], terrain[j, i + 1]
    c, d = terrain[j + 1, i], terrain[j + 1, i + 1]
    return np.where(x > y, (1.-x)*a + (x-y)*b + y*d, (1.-y)*a + (y-x)*c + x*d)


def trace(start, extent, goals, field, terrain):
    # A shallow bending approach to an actual street shoulder. Try the closest
    # kerbs first. Leave a lot alone if reaching it would cut through a neighbour.
    offsets = goals - start
    distances = np.hypot(*offsets.T)
    nearest = np.min(distances)
    if nearest < min(extent) + 17. or nearest > 360.:
        return None
    nearby = np.flatnonzero(distances <= min(360., nearest + 84.))
    tried = []
    for idx in nearby[np.argsort(distances[nearby], kind="stable")]:
        dest = goals[idx]
        if any(np.linalg.norm(dest - previous) < 28. for previous in tried):
            continue
        tried.append(dest)
        if len(tried) > 9:
            break
        run = offsets[idx]
        length = distances[idx]
        side = np.array([-run[1], run[0]]) / length
        t = np.linspace(0., 1., 1 + int(np.ceil(length / 4.)))[:, None]
        for bend in (1., -1., 0.):
            points = start + run*t + side*bend*min(.09 * length, 21.)*(4.*t*(1.-t))
            cells = ((points-ORIGIN) / CELL).astype(int)
            if np.any(cells < 2) or np.any(cells >= [823, 448]):
                continue
            i, j = cells.T
            outside = np.any(np.abs(points-start) > extent + 10., axis=1)
            if np.any(field[j[outside], i[outside], 1] > 70):
                continue
            if np.any((np.abs(points[:, 0]+1254) < 62.) & (np.abs(points[:, 1]-1632) < 54.)):
                continue
            if np.max(np.abs(np.diff(height(terrain, points)))) > .25*length/(len(t)-1):
                continue
            return points
    return None


def stamp(alpha, points):
    # Squared distance interpolates smoothly through bends at the 8 m field pitch.
    lo = np.floor((points.min(axis=0) - RADIUS - ORIGIN) / CELL).astype(int)
    hi = np.ceil((points.max(axis=0) + RADIUS - ORIGIN) / CELL).astype(int)
    i, j = lo
    x, y = hi
    grid = ORIGIN + (np.mgrid[i:x, j:y].T + .5)*CELL
    distance2 = np.full(grid.shape[:2], RADIUS**2)
    for a, b in zip(points, points[1:]):
        u = b-a
        v = grid-a
        f = np.clip((v @ u) / (u @ u), 0., 1.)
        distance2 = np.minimum(distance2, np.sum((v - f[..., None]*u)**2, axis=-1))
    patch = alpha[j:y, i:x]
    np.maximum(patch, np.rint(255.*(1. - distance2 / RADIUS**2)).astype(np.uint8), out=patch)


def bake(world):
    if world["displayed_world_sha256"] != SURVEY:
        raise ValueError("Expected the native Meridian grade survey")
    field = np.fromfile(FIELD, dtype=np.uint8).reshape(450, 825, 4)
    field[:, :, 3] = 0
    if hashlib.sha256(field.tobytes()).hexdigest() != ORIGINAL:
        raise ValueError("Court RGB changed. Check the new geometry before baking.")
    terrain = np.asarray(world["heights_m"])
    goals = ORIGIN + CELL*(np.argwhere(field[:, :, 2] >= 248)[:, ::-1]+.5)
    accepted = 0
    for o in world["obstacles"]:
        if not o["id"].startswith("ward-") or o.get("parent") or o.get("role") != "architecture":
            continue
        start = np.array(o["center"][:2])
        if np.any(start < [-3150, 1560]) or np.any(start > [3150, 4850]):
            continue
        points = trace(start, np.array(o["half"][:2]), goals, field, terrain)
        if points is not None:
            stamp(field[:, :, 3], points)
            accepted += 1
    print(f"{accepted} ward links, {np.count_nonzero(field[:, :, 3])} changed path samples")
    return field.tobytes()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("world", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    output = bake(json.loads(args.world.read_text(encoding="utf-8")))
    if args.check:
        if output != FIELD.read_bytes():
            raise SystemExit("Stale ward footway bake")
    else:
        FIELD.write_bytes(output)
    print(hashlib.sha256(output).hexdigest())
