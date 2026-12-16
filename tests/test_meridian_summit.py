"""Offline contact and clearance checks on the actual Scree Pass alignment."""
from pathlib import Path
import sys
from xml.etree import ElementTree as ET

import mujoco as mj
import numpy as np
import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT/"src"), str(ROOT/"native/runtime")]
import meridian_grade
from meridian_summit import install_summit
from vtx.scenery_mesh import add_static_mesh


@pytest.fixture(scope="module")
def chart():
    world = meridian_grade.make_meridian_world()
    if "meridian_summit" not in world.vaderland:
        before = world.heights.copy()
        install_summit(world)
        np.testing.assert_array_equal(world.heights, before)
    station = world.vaderland["meridian_summit"]
    solids = [s for s in world.obstacles if s.get("role") == "meridian-summit"]
    return world, station, solids


def test_station_footprint(chart):
    world, station, solids = chart
    count = station["sections"]
    assert count == len(solids) == len({s["id"] for s in solids})
    assert count == sum(s.get("role") == "meridian-summit" for s, _ in world._shells)
    assert {s["part"] for s in solids} == {
        "stone", "sill", "glass", "eaves", "drum", "mast", "beacon", "fin", "bow", "board", "rail"}
    for s in solids:
        assert s["kind"] == "mesh" and not s["landable"]
        vertices = np.asarray(s["vertices"])
        planes = np.asarray(s["planes"])
        assert (planes[:, :3] @ vertices.T + planes[:, 3:]).max() < .000002
        a, b, c = vertices[np.asarray(s["faces"])].transpose(1, 0, 2)
        assert (np.sum(np.cross(b-a, c-a)*a, axis=1) > 0.).all()
        if s["part"] == "stone":
            for east, north, z in vertices[:4] + s["center"]:
                assert world.terrain_z(east, north) > z + 2.
    with pytest.raises(ValueError, match="already installed"):
        install_summit(world)


def test_downhill_start(chart):
    world, station, _ = chart
    road = next(r for r in world.vaderland["routes"] if r["name"] == "Scree pass")
    path = np.asarray(road["points"][-6:][::-1])
    origin = path[0]
    down = path[1]-origin
    down /= np.linalg.norm(down)
    assert station["width_m"] == road["width_m"] == 11
    assert abs(np.degrees(np.arctan2(*down))-station["heading_deg"]) < 1.e-6
    np.testing.assert_allclose(station["axis"], down, rtol=0., atol=1.e-10)
    np.testing.assert_allclose(station["origin"], [*origin, world.terrain_z(*origin)], rtol=0., atol=1.e-6)
    for key, distance in (("spawn", 12.), ("line", 32.)):
        np.testing.assert_allclose(station[key], origin+distance*down, rtol=0., atol=1.e-6)
        # Check against each segment of the actual surveyed curve.
        xy = np.asarray(station[key])
        errors = []
        for a, b in zip(path, path[1:]):
            t = np.clip((xy-a)@(b-a)/((b-a)@(b-a)), 0., 1.)
            errors.append(np.linalg.norm(xy-(a+t*(b-a))))
        assert min(errors) < .02
    assert world.terrain_z(*station["spawn"]) > world.terrain_z(*station["line"]) + 3.


def test_compiled_opening_and_contact(chart):
    world, station, solids = chart
    xml = ET.Element("mujoco")
    asset = ET.SubElement(xml, "asset")
    body = ET.SubElement(xml, "worldbody")
    for s in solids:
        add_static_mesh(asset, body, s, name=s["id"])
    probe = ET.SubElement(body, "body")
    ET.SubElement(probe, "freejoint")
    ET.SubElement(probe, "geom", type="sphere", size=".18", mass="8")
    model = mj.MjModel.from_xml_string(ET.tostring(xml, encoding="unicode"))
    data = mj.MjData(model)
    mj.mj_forward(model, data)
    origin = np.asarray(station["origin"])
    down = np.array([*station["axis"], 0.])
    left = np.array([-down[1], down[0], 0.])
    up = np.array([0., 0., 1.])
    hit = np.zeros(1, dtype=np.int32)
    # Check a full 11 m by 6 m aperture over the unmodified sloping track.
    for distance in np.arange(-20., 38., .25):
        for u in (-5.5, -4., 0., 4., 5.5):
            p = origin + down*distance + left*u
            p[2] = world.terrain_z(*p[:2])
            above = mj.mj_ray(model, data, p, up, None, True, -1, hit)
            assert above < 0. or above > 6., (distance, u, above)
        for height in (.3, 2., 5.99):
            for side in (-1., 1.):
                start = origin+down*distance
                start[2] = world.terrain_z(*start[:2])+height
                width = mj.mj_ray(model, data, start, left*side, None, True, -1, hit)
                assert width < 0. or width > 5.5
    # Contact, not just a ray. Touch the timing board, the guard rail
    # and one of the downhill feet. A sphere on the actual line stays clear.
    for s, u, h, part in ((32., 0., 2.5, "board"), (14., 6.2, -1.8, "rail"),
                          (20., -6.7, 1., "bow"), (32., 0., -3.8, None)):
        data.qpos[:3] = origin+down*s+left*u+up*h
        mj.mj_forward(model, data)
        hits = {solids[i]["part"] for c in data.contact for i in c.geom if i < len(solids)}
        assert hits == ({part} if part else set())
