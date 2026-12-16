"""Scree Pass. Build two hillside galleries and a vaulted starting grid.

Metres in the terminal tangent frame. S increases downhill, U points to the
rider's left, H is height relative to the surveyed end of the original road.
There is no new deck. The unmodified heightfield carries the tyres.
"""
from math import atan2, cos, degrees, pi, sin

import numpy as np

from meridian_alpine import _hull


def install_summit(world):
    if "meridian_summit" in world.vaderland:
        raise ValueError("Summit station already installed")
    road = next(r for r in world.vaderland["routes"] if r["name"] == "Scree pass")
    before, origin = np.asarray(road["points"][-2:], dtype=float)
    if road["width_m"] != 11 or tuple(origin) != (-7050., 4520.) or tuple(before) != (-7046.26, 4512.41):
        raise ValueError("Scree Pass terminal alignment changed")
    down = (before-origin) / np.linalg.norm(before-origin)
    left = np.array([-down[1], down[0]])
    datum = world.terrain_z(*origin)
    blocks = []

    def emit(part, vertices):
        corners = [[*(origin + s*down + u*left), datum + h] for u, h, s in vertices]
        index = len(blocks)
        solid = _hull(part, index, 0, corners)
        solid.update(id=f"scree-{part}-{index:03d}", role="meridian-summit")
        blocks.append(solid)

    def beam(part, start, end, profile):
        emit(part, [(u, h, s) for s in (start, end) for u, h in profile])

    def bar(part, start, end, a, b, low, high):
        beam(part, start, end, [(a, low), (b, low), (b, high), (a, high)])

    def oval(part, axis, rear, front, low, high, r1, r2, count=10):
        # Parallel chord cuts make solid floor plates, including the rounded
        # ends. The half-step leaves a short straight at each outer edge.
        def chord(i, h, radius):
            t = pi*((i+.5)/(count+1)-.5)
            u, x = axis + radius*sin(t), radius*cos(t)
            return [(u, h, rear-x), (u, h, front+x)]
        for i in range(count):
            emit(part, [p for h, r in ((low, r1), (high, r2))
                        for p in chord(i, h, r) + chord(i+1, h, r)[::-1]])

    # The longer gallery overlooks the canyon. The opposite end carries
    # the flared observation room and its smaller raised clerestory.
    for side in (-1, 1):
        axis = 20.*side
        tail = 16. if side < 0 else 9.
        oval("stone", axis, -17., tail, -8., 1.4, 12., 11.4)
        oval("sill", axis, -17., tail, 1.4, 2.1, 11.4, 12.1)
        oval("glass", axis, -17., tail, 2.1, 6.1, 11., 11.7)
        oval("eaves", axis, -17., tail, 6.1, 7., 12.8, 12.35)
        oval("glass", axis, -17., tail, 7., 10.9, 10.4, 10.9)
        oval("eaves", axis, -17., tail, 10.9, 12., 13., 12.1)
    oval("drum", 21., -7., -7., 12., 17., 6.3, 9.2, 14)
    oval("sill", 21., -7., -7., 17., 18.2, 9.2, 12., 14)
    oval("glass", 21., -7., -7., 18.2, 22.8, 10.8, 12.2, 14)
    oval("eaves", 21., -7., -7., 22.8, 24., 13.4, 12., 14)
    oval("glass", 21., -7., -7., 24., 25.85, 5.2, 4.7)
    oval("eaves", 21., -7., -7., 25.85, 26.4, 5.5, 5.)
    bar("mast", -7.32, -6.68, 20.68, 21.32, 26.4, 33.8)
    bar("beacon", -7.45, -6.55, 20.55, 21.45, 33.8, 34.45)

    # A high gallery across the road, supported by the first pair of ribs.
    bar("sill", -12., 1., -11., 11., 8.26, 8.92)
    bar("glass", -11.6, .6, -11., 11., 8.92, 11.9)
    bar("eaves", -12.5, 1.5, -12., 12., 11.9, 12.8)

    # On the lower roof a family of steel fins rises out of the terrace,
    # sweeping from the low inner eave towards the cliff.
    for s in (-19., -13., -7., -1., 5., 11., 17.):
        def blade(j):
            t = j/10.
            u = -9.-23.*t
            h = 11.5+6.8*sin(pi*t)*(.43+t)
            return [(u, h), (u, h+.85)]
        for j in range(10):
            beam("fin", s-.52, s+.52, blade(j)+blade(j+1)[::-1])

    # The last two ribs carry the timing board. Vary the spring line over
    # the changing gradient while keeping both verges clear of the piers.
    for s, crown, depth in [(-11., 8.26, 2.), (0., 8.26, 2.), (10., 9.1, 1.6),
                            (20., 7.6, 1.6), (30., 5.2, 1.2), (33., 5.2, 1.2)]:
        a, b = s-depth/2, s+depth/2
        spring = crown-4.7
        for side in (-1, 1):
            def joint(i):
                t = i*pi/16
                return [(side*(2.+r*cos(t)), spring+r*sin(t)) for r in (4.7, 5.85)]
            beam("bow", a, b, [(side*6.7, -8.), (side*8.45, -8.)] + joint(0)[::-1])
            for i in range(8):
                beam("bow", a, b, joint(i) + joint(i+1)[::-1])
        beam("bow", a, b, [(-2., crown), (-2., crown+1.15),
                            (2., crown+1.15), (2., crown)])
    bar("board", 29., 34., -6.75, 6.75, 2.6, 5.25)
    for side in (-1, 1):
        # Low guide lights follow the fall of the original track.
        for a, b in ((-15., 0.), (0., 18.), (18., 36.)):
            def edge(s):
                h = world.terrain_z(*(origin+s*down+side*6.4*left))-datum
                return [(u*side, h+z, s) for u, z in
                        ((6.26, -1.), (6.82, -1.), (6.82, 1.), (6.26, 1.))]
            emit("rail", edge(a)+edge(b))

    world.obstacles.extend(blocks)
    world._shells.extend((item, np.asarray(item["planes"])) for item in blocks)
    world.vaderland["meridian_summit"] = dict(
        origin=[*origin.tolist(), round(datum, 7)], axis=down.round(12).tolist(),
        width_m=road["width_m"], heading_deg=round(degrees(atan2(*down)), 9),
        spawn=(origin+12.*down).round(7).tolist(), line=(origin+32.*down).round(7).tolist(),
        sections=len(blocks))
