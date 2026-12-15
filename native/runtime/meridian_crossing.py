"""Exchange Boulevard express deck over Meridian Avenue.

The median lane leaves both outer carriageways open at ground level. Chainage
increases east. Each mesh has eight ENU vertices in the same order, lower
start-left, start-right, end-right, end-left and then upper in that order.
"""
import math

import numpy as np


R03_PIN = "671a9ee2c8fb5e7f294eb4da5fd66767f056582c322536e21a5edc7f78c55197"
RUN_M = 230
STEP_M = 5
CROSSFALL = .0095
SLAB_M = 1.65
RAIL_M = .48
AXIS = np.array([1., .067]) / math.hypot(1., .067)
LEFT = np.array([-AXIS[1], AXIS[0]])
# Outward winding in ENU. All four vertices of each face must be coplanar.
QUADS = ((0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5),
         (2, 3, 7, 6), (3, 0, 4, 7))


def _solid(part, section, side, bottom, top):
    points = np.round(np.vstack([bottom, top]), 7)
    center = np.round((points.min(0) + points.max(0)) * .5, 8)
    local = np.round(points - center, 8)
    faces, planes = [], []
    for a, b, c, d in QUADS:
        normal = np.cross(local[b]-local[a], local[c]-local[a])
        normal /= np.linalg.norm(normal)
        offset = -normal @ local[a]
        if not offset < 0 or abs(normal @ local[d] + offset) > 2.e-6:
            raise ValueError(f"Invalid {part} contact at station {section}")
        faces.extend(([a, b, c], [a, c, d]))
        planes.append([*normal, offset])
    return dict(id=f"exchange-{part}-{section:03d}-{side}", kind="mesh",
                role="meridian-crossing", part=part, section=section, side=side,
                center=center.tolist(), half=np.max(abs(local), axis=0).tolist(),
                vertices=local.tolist(), faces=faces, planes=np.round(planes, 10).tolist(),
                landable=part == "deck", color="#374656" if part == "deck" else "#263140")


def _intersection(routes):
    roads = {item["name"]: item for item in routes}
    exchange = roads["Exchange Boulevard"]
    avenue = roads["Meridian Avenue"]
    if exchange["width_m"] != 58 or avenue["width_m"] != 70:
        raise ValueError("Exchange requires the surveyed Meridian right of way")
    e = np.asarray(exchange["points"])
    n = np.asarray(avenue["points"])
    x = -40.
    for _ in range(8):
        y = np.interp(x, e[:, 0], e[:, 1])
        x = np.interp(y, n[:, 1], n[:, 0])
    return np.round([x, y], 7)


def _alignment(world, origin):
    stations = np.arange(-RUN_M, RUN_M+1, STEP_M)
    xy = origin + stations[:, None] * AXIS
    bed = world.terrain_z
    # Bury the tips, including their outer corners. The rolling contact then
    # follows max(heightfield, ramp) with no exposed step in either direction.
    low = np.array([bed(*p) - .024 for p in xy[[0, -1]]])
    first = [(bed(*(xy[0]+AXIS*3)) - bed(*xy[0]))/3,
             (bed(*(xy[-1]-AXIS*3)) - bed(*xy[-1]))/3]
    side = (stations > 0).astype(int)
    # Two Hermite vertical curves tangent to the ground at either approach
    # and sharing a horizontal crown over the centre of Meridian Avenue.
    crown = bed(*origin) + 13.0
    u = 1. - np.abs(stations)/RUN_M
    z = low[side] + (crown-low[side])*u*u*(3.-2.*u) + np.array(first)[side]*RUN_M*u*(1.-u)**2
    width = 15. + 4.*u*u*(3.-2.*u)
    points = np.column_stack([xy, z]).round(7)
    return stations, points, width.round(7)


def install_crossing(world):
    """Add the deck and contacts together, without regrading the older streets."""
    if "meridian_crossing" in world.vaderland:
        raise ValueError("Exchange crossing already installed")
    origin = _intersection(world.vaderland["routes"])
    stations, points, widths = _alignment(world, origin)
    across = np.array([*LEFT, CROSSFALL])
    down = np.array([0., 0., SLAB_M])
    solids = []

    for i, (p, q) in enumerate(zip(points, points[1:])):
        w, v = widths[i:i+2] * .5

        def strip(l0, r0, l1, r1):
            return np.array([p+l0*across, p+r0*across, q+r1*across, q+l1*across])

        deck = strip(w, -w, v, -v)
        solids.append(_solid("deck", i, 0, deck-down, deck))
        # Start each barrier behind the toes. A short splay leads from the
        # open approaches to the full height of the parapet.
        station = stations[i] + .5 * STEP_M
        if abs(station) < RUN_M-10:
            height = np.clip((RUN_M-10 - abs(stations[i:i+2]))/10., .11, 1.) * 1.12
            lift = np.zeros((4, 3))
            lift[:, 2] = height[[0, 0, 1, 1]]
            for side in (-1, 1):
                offset = (side-1)*RAIL_M*.5
                left, right = side*w-offset, side*v-offset
                foot = strip(left, left-RAIL_M, right, right-RAIL_M)
                solids.append(_solid("rail", i, side, foot, foot+lift))

        # Close off the low triangular cavity beneath the ramps. Two pairs
        # of splayed columns carry the central span outside the entire 70 m
        # street. The remaining space can be driven through on the lower road.
        if 105 < abs(station) < 185:
            top = strip(w-.26, .26-w, v-.26, .26-v) - down
            floor = top.copy()
            floor[:, 2] = min(min(world.terrain_z(*a[:2]) for a in top)-.7, top[:, 2].min()-.3)
            solids.append(_solid("abutment", i, 0, floor, top))
        elif abs(station) == 52.5:
            for side in (-1, 1):
                top = strip(side*5.1+3.6, side*5.1-3.6, side*5.1+3.6, side*5.1-3.6) - down
                floor = strip(side*3.7+1.35, side*3.7-1.35, side*3.7+1.35, side*3.7-1.35)
                # Follow the same longitudinal grade at the foot, keeping
                # each inclined face planar through the depth of the column.
                floor[:, 2] += min(world.terrain_z(*a[:2])-a[2] for a in floor) - .8
                solids.append(_solid("pier", i, side, floor, top))

    world.obstacles.extend(solids)
    world._shells.extend((o, np.asarray(o["planes"])) for o in solids)
    world.vaderland["meridian_crossing"] = dict(
        name="Exchange Boulevard", parent_sha256=R03_PIN, crossing_xy=origin.tolist(),
        points=points.tolist(), widths_m=widths.tolist(), stations_m=stations.tolist(),
        heading_deg=round(math.degrees(math.atan2(*AXIS)), 9),
        crossfall=CROSSFALL, rail_width_m=RAIL_M, slab_m=SLAB_M)
