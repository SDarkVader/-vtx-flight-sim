"""Offline check of the road surface at the two regraded R08 approaches.

Pass the exported survey JSON. Intersect the full paved width with each
heightfield triangle rather than relying on centreline point samples.
"""
import json
from pathlib import Path
import sys

import numpy as np


def facets(h, road, centre, radius):
    """Resolve the gradient of every terrain facet touching the road strip."""
    peaks = np.zeros(2)
    points = np.asarray(road["points"])
    for a, b in zip(points[:-1], points[1:]):
        if np.linalg.norm(a - centre) > radius:
            continue
        forward = (b-a)/np.linalg.norm(b-a)
        side = forward[::-1] * [1., -1.]
        edge = side * road["width_m"] / 2
        quad = np.array([a-edge, a+edge, b+edge, b-edge])
        axes = np.array([forward, side, [1.,0.], [0.,1.], [1.,-1.]])
        lo, hi = (quad @ axes.T).min(0), (quad @ axes.T).max(0)
        start, stop = ((xy + 8000) // 20 for xy in (quad.min(0), quad.max(0)))
        for i in range(int(start[0]), int(stop[0])+1):
            for j in range(int(start[1]), int(stop[1])+1):
                for lr in (0, 1):
                    nodes = np.array([[i,j], [i+1,j+1], [i+lr,j+1-lr]])
                    proj = (nodes*20 - 8000) @ axes.T
                    if (proj.max(0) <= lo).any() or (proj.min(0) >= hi).any():
                        continue
                    z = h[nodes[:,1], nodes[:,0]]
                    gradient = np.linalg.solve((nodes[1:]-nodes[0])*20, z[1:]-z[0])
                    peaks = np.maximum(peaks, np.abs(axes[:2] @ gradient))
    return peaks


def check(payload):
    runtime = Path(__file__).resolve().parents[2] / "native/runtime"
    scenario = json.loads((runtime / "scenarios.json").read_bytes())["meridian"]
    assert payload["displayed_world_sha256"] == scenario["world_hash"]
    terrain = np.asarray(payload["heights_m"])
    assert terrain.shape == (801, 801)
    limits = {
        "East perimeter": (0.131, 0.111),
        "Eastern descent": (0.131, 0.128),
        "Terminal shore road": (0.121, 0.096),
    }
    for road in payload["vaderland"]["routes"]:
        name = road["name"]
        if name not in limits:
            continue
        limit = limits.pop(name)
        assert "deck_z_m" not in road
        peak = facets(terrain, road, np.zeros(2), 20000.)
        assert np.all(peak > 0) and np.all(peak <= limit), (name, peak, limit)
        print(name, "peak grade and crossfall (%)", (100 * peak).round(4))
    assert not limits, limits


if __name__ == "__main__":
    check(json.loads(Path(sys.argv[1]).read_bytes()))
