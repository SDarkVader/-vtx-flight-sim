"""Check the Exchange route against the physical ground, hulls and compiled tyre surfaces."""
from pathlib import Path
import sys
from xml.etree import ElementTree as ET

import mujoco as mj
import numpy as np
import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT/"src"), str(ROOT/"native/runtime")]
import meridian_crossing as bridge
import meridian_grade
from vtx.scenery_mesh import add_static_mesh
from vtx.world import world_fingerprint


@pytest.fixture(scope="module")
def chart():
    world = meridian_grade.make_meridian_world()
    assert world_fingerprint(world) == meridian_grade.PIN
    return world


def _crossing(world):
    return [o for o in world.obstacles if o.get("role") == "meridian-crossing"]


def _vertices(solid):
    return np.asarray(solid["center"]) + solid["vertices"]


def test_shared_geometry(chart):
    parts = _crossing(chart)
    assert len(parts) == 304
    assert len({s["id"] for s in parts}) == len(parts)
    assert sum(s["part"] == "rail" for s in parts) == 176
    assert sum(s["part"] == "pier" for s in parts) == 4
    assert sum(s["part"] == "abutment" for s in parts) == 32
    deck = [s for s in parts if s["part"] == "deck"]
    assert len(deck) == 92
    for s in parts:
        assert s["landable"] == (s["part"] == "deck")
        planes = np.asarray(s["planes"])
        xyz = np.asarray(s["vertices"])
        assert np.max(planes[:, :3] @ xyz.T + planes[:, 3:]) < .000002
        for i, face in enumerate(s["faces"]):
            a, b, c = xyz[face]
            assert np.dot(np.cross(b-a, c-a), planes[i//2, :3]) > 0
    for a, b in zip(deck, deck[1:]):
        # Upper and lower edges of each physical section must coincide.
        np.testing.assert_allclose(_vertices(a)[[3, 2, 7, 6]], _vertices(b)[[0, 1, 4, 5]],
                                   rtol=0., atol=1e-7)
    # Exclude interceptions with any previous surveyed solid, including
    # moving structures at their surveyed position, even at AABB resolution.
    other = [s for s in chart.obstacles if s.get("role") != "meridian-crossing"]
    xy = np.array([s["center"][:2] for s in other])
    bounds = np.array([s["half"][:2] for s in other])
    footprint = np.vstack([_vertices(s)[:, :2] for s in deck])
    lo, hi = footprint.min(0), footprint.max(0)
    nearby = ((xy+bounds >= lo-5) & (xy-bounds <= hi+5)).all(axis=1)
    for s in parts:
        gap = abs(xy[nearby]-s["center"][:2])-bounds[nearby]-s["half"][:2]
        assert np.all(gap.max(1) > 2.), s["id"]


def test_ties_and_profile(chart):
    info = chart.vaderland["meridian_crossing"]
    assert info["parent_sha256"] == bridge.R03_PIN
    points = np.asarray(info["points"])
    widths = np.asarray(info["widths_m"])
    road = next(r for r in chart.vaderland["routes"] if r["name"] == "Exchange Boulevard")
    x, y = np.asarray(road["points"])[:, :2].T
    margins = road["width_m"]/2 - abs(points[:, 1] - np.interp(points[:, 0], x, y)) - widths/2
    assert margins.min() > 16.
    assert (min(widths), max(widths)) == (15., 19.)
    step = np.diff(points, axis=0)
    grade = step[:, 2]/np.linalg.norm(step[:, :2], axis=1)
    assert abs(grade).max() < .09 and abs(np.diff(grade)).max() < .007
    across = np.array([*bridge.LEFT, bridge.CROSSFALL])
    for p in (points, points[::-1]):
        for i in (0, 1, 2, 3):
            d = []
            for off in np.linspace(-widths[i]/2, widths[i]/2, 51):
                a, b, z = p[i] + across * off
                d.append(z - chart.terrain_z(a,b))
            if i == 0:
                assert -.04 < min(d) and max(d) < -.01
            if i == 2:
                assert min(d) > 0.
            if i:
                assert np.min(np.subtract(d, last)) > 0.
            last = d
    with pytest.raises(ValueError, match="already installed"):
        bridge.install_crossing(chart)


def test_solver_and_lower_road_clearance(chart):
    xml = ET.Element("mujoco")
    asset = ET.SubElement(xml, "asset")
    body = ET.SubElement(xml, "worldbody")
    parts = _crossing(chart)
    for o in parts:
        add_static_mesh(asset, body, o, name=o["id"])
    model = mj.MjModel.from_xml_string(ET.tostring(xml, encoding="unicode"))
    data = mj.MjData(model)
    mj.mj_forward(model, data)
    hit = np.zeros(1, dtype=np.int32)
    up = np.array([0., 0., 1.])

    def ray(pos, direction):
        dist = mj.mj_ray(model, data, pos, direction, None, True, -1, hit)
        assert dist > 0 and model.geom(hit[0]).name.startswith("exchange-deck-")
        return dist

    for o in parts:
        if o["part"] != "deck":
            continue
        centre = _vertices(o)[4:].mean(0)
        assert abs(ray(centre+up*2, -up) - 2.) < .0001
        if centre[2] > chart.terrain_z(*centre[:2])+.05:
            assert abs(chart.surface_z(*centre[:2])-centre[2]) < .0001
    avenue = next(r for r in chart.vaderland["routes"] if r["name"] == "Meridian Avenue")
    x, y = np.asarray(avenue["points"])[:, :2].T
    origin = np.asarray(chart.vaderland["meridian_crossing"]["crossing_xy"])
    clearance = []
    for dist in np.linspace(-36., 36., 145):
        for offset in (-8., -4., 0., 4., 8.):
            p = origin + bridge.AXIS*dist + bridge.LEFT*offset
            assert abs(np.interp(p[1],y,x) - p[0]) < 38.
            clearance.append(ray(np.array([*p, chart.terrain_z(*p)]), up))
    assert min(clearance) > 10.
    for s in parts:
        if s["part"] not in ("pier", "abutment"):
            continue
        corners = _vertices(s)
        assert min(abs(corners[:, 0]-np.interp(corners[:, 1], y, x))) > 45.
