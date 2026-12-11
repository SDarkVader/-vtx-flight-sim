"""Vaderland steel bents and footings outside the Proving Apron loop surface."""
import numpy as np


def beam(masonry, name, a, b, half_width, skin='loopMetal'):
    direction = b - a
    direction /= np.linalg.norm(direction)
    reference = [1.0, 0.0, 0.0] if abs(direction[0]) < 0.85 else [0.0, 1.0, 0.0]
    u = np.cross(direction, reference)
    u *= half_width / np.linalg.norm(u)
    v = np.cross(direction, u)
    points = [end + i * u + j * v for end in (a, b) for i in (-1, 1) for j in (-1, 1)]
    masonry.hull(f'proving-loop-{name}', points, skin)
    masonry.solids[-1].update(role='support')


def footing(masonry, world, name, x, y, radius):
    ground = world.terrain_z(x, y)
    masonry.box(f'proving-loop-{name}', x, y, ground - 1.0, ground + 0.25, radius, radius, 'loopStone')
    masonry.solids[-1].update(role='foundation')
    return ground + 0.20


def column(masonry, world, name, x, y, cap, radius):
    base = footing(masonry, world, f'{name}-foot', x, y, radius * 1.75)
    beam(masonry, f'{name}-post', np.array([x, y, base]), np.array([x, y, cap]), radius)


def add_supports(masonry, world, arc, runout, paved_return):
    crown = arc[np.argmax(arc[:, 2])]
    ends = [np.array([crown[0], north, crown[2] + 2.5]) for north in (-4948.0, -4864.0)]
    beam(masonry, 'arc-crown-crossmember', *ends, 1.30)
    beam(masonry, 'arc-crown-trim', ends[0] + [1.35, 0.0, 0.6], ends[1] + [1.35, 0.0, 0.6], 0.15, 'loopGold')
    for number, end in enumerate(ends):
        x, y, z = end
        column(masonry, world, f'arc-crown-{number}', x, y, z, 1.65)
        for side in (-1.0, 1.0):
            outer_x = x + side * 15.0
            base = footing(masonry, world, f'arc-crown-{number}-brace-{int(side)}', outer_x, y, 2.0)
            beam(masonry, f'arc-crown-{number}-strut-{int(side)}',
                 np.array([outer_x, y, base]), end - [0.0, 0.0, 27.0], 0.58)

    for name, line, spacing_m in (('arc-foot', arc[84:174], 28.0), ('runout', runout, 37.0),
                                  ('return-ramp', paved_return, 31.0)):
        chain = np.r_[0.0, np.cumsum(np.linalg.norm(np.diff(line, axis=0), axis=1))]
        for index, station in enumerate(np.arange(spacing_m, chain[-1] - 8.0, spacing_m)):
            x, y, z = [float(np.interp(station, chain, values)) for values in line.T]
            if z < world.terrain_z(x, y) + 2.1:
                continue
            cap = z - 0.76
            column(masonry, world, f'{name}-{index}', x, y, cap, 1.2)
            beam(masonry, f'{name}-{index}-head', np.array([x, y - 4.7, cap - 0.47]),
                 np.array([x, y + 4.7, cap - 0.47]), 0.45)
