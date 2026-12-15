"""Shared F01 checkpoint geometry, surveyed in ENU metres.

The station centreline passes 7.50 m to the left of the landing table datum.
Re-use the actual 45 convex F01 bearing, structure and crane solids. The 33
separate curved road pieces belong only to the original mountain switchback.
The additional stations use the straight, solid decks in meridian_alpine.
"""
from math import cos, sin

import numpy as np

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
