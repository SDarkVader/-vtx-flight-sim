"""Survey the actual integrated alpine route, including compiled contact faces."""
from collections import Counter
from pathlib import Path
import sys
from xml.etree import ElementTree as ET

import mujoco as mj
import numpy as np
import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT/"src"), str(ROOT/"native/runtime")]
import meridian_alpine as alpine
import meridian_grade
from vtx.scenery_mesh import add_static_mesh
from vtx.world import world_fingerprint


@pytest.fixture(scope="module")
def chart():
    world = meridian_grade.make_meridian_world()
    assert world_fingerprint(world) == meridian_grade.PIN
    return world


def _solids(chart):
    return [s for s in chart.obstacles if s.get("role") == "meridian-alpine"]


def _vertices(solid):
    return np.asarray(solid["center"]) + solid["vertices"]


def test_convex_hulls_and_f01_seams(chart):
    parts = _solids(chart)
    assert Counter(s["part"] for s in parts) == dict(
        deck=1179, wall=368, liner=2944, collar=1088, rock=368, roof=184)
    assert len(set(s["id"] for s in parts)) == len(parts)
    for solid in parts:
        assert solid["landable"] == (solid["part"] == "deck")
        vertices, planes = (np.asarray(solid[k]) for k in ("vertices","planes"))
        assert (planes[:, :3] @ vertices.T + planes[:, 3:]).max() < 2.e-6
        a,b,c = vertices[np.asarray(solid["faces"])].transpose(1,0,2)
        assert (np.sum(np.cross(b-a,c-a)*a, axis=1)>0.).all()
    deck = [_vertices(s) for s in parts if s["part"] == "deck"]
    for a,b in zip(deck,deck[1:]):
        np.testing.assert_allclose(a[[3,2,7,6]],b[[0,1,4,5]],atol=1.e-7,rtol=0.)
    original = {s["id"]: _vertices(s) for s in chart.obstacles if s["id"].startswith("f01-lane-")}
    assert len(original) == 11
    for name, seam in (("f01-lane-0",deck[-1][[6,7]]),("f01-lane-10",deck[0][[4,5]])):
        for p in seam:
            assert np.linalg.norm(original[name]-p,axis=1).min() < .0001
    # Existing stations and routes can coexist with the new circuit. The
    # matching F01 joints are the only planned contacts with the old chart.
    prior = chart.obstacles[:chart.obstacles.index(parts[0])]
    old = [o for o in prior if not o["id"].startswith("f01-")]
    xy = np.asarray([o["center"][:2] for o in old])
    extent = np.asarray([o["half"][:2] for o in old])
    nearby = xy[:,1]+extent[:,1] >= 5280.
    for s in parts:
        gap = np.abs(xy[nearby]-s["center"][:2])-extent[nearby]-s["half"][:2]
        assert np.all(gap.max(axis=1)>5.), s["id"]
    with pytest.raises(ValueError, match="already installed"):
        alpine.install_alpine(chart)


def test_even_distribution_and_grades(chart):
    route = chart.vaderland["meridian_alpine"]
    stations = np.array(route["stations_m"])
    width = np.array(route["widths_m"])
    p = np.array(route["points"])
    assert len(route["checkpoints"]) == 5
    assert (width.min(), width.max()) == (8.,16.)
    assert 15115. < route["length_m"] < 15116.
    step = np.diff(p, axis=0)
    ds = np.linalg.norm(step[:,:2],axis=1)
    np.testing.assert_allclose(ds,np.diff(stations),atol=3.e-7,rtol=0.)
    # Independently recover the original F01 leg from its physical top
    # faces. A straight chord across the structure misses the curved exit.
    freight = {s["id"]:s for s in chart.obstacles if s["id"].startswith("f01-lane-")}
    through = 0.
    for i in range(11):
        v = _vertices(freight[f"f01-lane-{i}"])
        top = v[v[:,2]==v[:,2].max(),:2]
        start,end = top[:2].mean(0),top[2:].mean(0)
        if i == 0:
            approach = np.linalg.norm(np.array(route["checkpoints"][0]["center"][:2])-start)
        else:
            np.testing.assert_allclose(start,last,atol=2.e-7,rtol=0.)
        through += np.linalg.norm(end-start)
        last = end
    physical = through-approach+np.r_[0.,np.cumsum(ds)]
    total = through+ds.sum()
    assert abs(total-route["length_m"]) < .00001
    np.testing.assert_allclose(stations,physical,atol=.00001,rtol=0.)
    for reach in route["gaps"]+route["galleries"]+route["tunnels"]:
        assert abs(reach["start_m"]-physical[reach["first"]]) < .00001
        assert abs(reach["end_m"]-physical[reach["last"]]) < .00001
    grade = step[:,2]/ds
    assert np.max(abs(grade)) < .085
    assert np.max(abs(np.diff(grade))) < .006
    for i,cp in enumerate(route["checkpoints"]):
        assert abs(cp["station_m"] - i*route["length_m"]/5.) < 1.e-6
        x,y,z = cp["center"]
        assert abs(z-chart.terrain_z(x,y)-.30)<1.e-6
        if i:
            measured = [np.interp(i*total/5.,physical,a) for a in p.T]
            np.testing.assert_allclose(measured,cp["center"],atol=.00001,rtol=0.)
            fore = np.array([np.cos(cp["yaw_rad"]),np.sin(cp["yaw_rad"]),0.])
            for offset in (-49.,0.,29.):
                s = cp["station_m"]+offset
                actual = [np.interp(s,stations,a) for a in p.T]
                np.testing.assert_allclose(actual,cp["center"]+offset*fore,atol=1.e-6,rtol=0.)
                assert np.interp(s,stations,width) == 8.


def test_terrain_survey_and_daylight(chart):
    route = chart.vaderland["meridian_alpine"]
    deck = [_vertices(s)[4:] for s in _solids(chart) if s["part"] == "deck"]
    # Survey every pavement edge and three interior paths at <=4 m intervals.
    margin = np.inf
    for quad in deck:
        for t in np.linspace(0.,1.,5):
            left,right = (1.-t)*quad[:2]+t*quad[[3,2]]
            for x,y,z in np.linspace(left,right,5):
                margin = min(margin,z-chart.terrain_z(x,y))
    assert margin > .05
    assert len(route["gaps"]) == 2
    assert {g["side"] for g in route["galleries"]} == {-1,1}
    for gap in route["gaps"]:
        x,y,z = deck[(gap["first"]+gap["last"])//2].mean(0)
        assert z-chart.terrain_z(x,y)>80.


def test_compiled_apertures_and_road_surfaces(chart):
    xml = ET.Element("mujoco")
    asset = ET.SubElement(xml,"asset")
    body = ET.SubElement(xml,"worldbody")
    parts = _solids(chart)
    others = [s for s in chart.obstacles if s["kind"]=="mesh"
              and s["center"][1]>5280. and s.get("role")!="meridian-alpine"]
    for solid in parts+others:
        add_static_mesh(asset,body,solid,name=solid["id"])
    model = mj.MjModel.from_xml_string(ET.tostring(xml,encoding="unicode"))
    data = mj.MjData(model)
    mj.mj_forward(model,data)
    hit = np.zeros(1,dtype=np.int32)
    up = np.array([0.,0.,1.])

    def ray(position,direction,part):
        dist = mj.mj_ray(model,data,position,direction,None,True,-1,hit)
        assert dist > 0 and model.geom(hit[0]).name.startswith("alpine-"+part+"-")
        return dist

    tunnels = chart.vaderland["meridian_alpine"]["tunnels"]
    assert len(tunnels) == 4
    assert [(b["spring_m"], b["rise_m"]) for b in tunnels] == [(2.25,9.),(4.85,4.60)]*2
    covered = set(i for bore in tunnels for i in range(bore["first"],bore["last"]))
    assert len(covered) == 184
    for solid in parts:
        if solid["part"] != "deck":
            continue
        quad = _vertices(solid)[4:]
        p = quad.mean(0)
        assert abs(ray(p+up,-up,"deck")-1.)<.0001
        if solid["section"] in covered:
            rib = next(b for b in tunnels if b["first"]<=solid["section"]<b["last"])
            middle_ring = (solid["section"] in rib["ring_sections"] and
                           solid["section"] not in (rib["first"],rib["last"]-1))
            radius = 8.70 if middle_ring else 9.
            theta = np.arange(9)*np.pi/17
            crown = rib["rise_m"] + radius - 9.
            expected = rib["spring_m"]+crown*np.sin(theta[-1])
            assert abs(ray(p+up,up,"collar" if middle_ring else "roof")+1.-expected)<.0001
            left = (quad[0]-quad[1])/16.
            for side in (left,-left):
                assert abs(ray(p+up,side,"wall")-9.)<.0001
                for offset in (1.,3.,5.,7.,7.5,8.):
                    height = rib["spring_m"]+np.interp(offset,radius*np.cos(theta[::-1]),crown*np.sin(theta[::-1]))
                    observed = ray(p+up+side*offset,up,"collar" if middle_ring else "liner")+1.
                    assert abs(observed-height)<.0001 and observed > 5.5
