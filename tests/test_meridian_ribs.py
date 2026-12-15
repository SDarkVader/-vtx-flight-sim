"""Check both valley bridges and the two one-sided alpine gallery apertures."""
from collections import Counter
from pathlib import Path
import sys
from xml.etree import ElementTree as ET

import mujoco as mj
import numpy as np
import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT/"src"), str(ROOT/"native/runtime")]
import meridian_grade
from vtx.scenery_mesh import add_static_mesh
from vtx.world import world_fingerprint


@pytest.fixture(scope="module")
def chart():
    world = meridian_grade.make_meridian_world()
    assert world_fingerprint(world) == meridian_grade.PIN
    return world


def _ribs(chart):
    return [s for s in chart.obstacles if s.get("role") == "meridian-rib"]


def _vertices(solid):
    return np.asarray(solid["center"]) + solid["vertices"]


def test_structural_contacts(chart):
    ribs = _ribs(chart)
    course = chart.vaderland["meridian_alpine"]
    assert course["ribs"] == len(ribs) == len({s["id"] for s in ribs})
    assert Counter(s["part"] for s in ribs) == dict(abutment=4,foot=6,bearing=6,arch=256,
        sill=256,hanger=246,crown=37,hood=66,vault=304,post=34,retaining=66)
    assert [gap["spans"] for gap in course["gaps"]] == [2,3]
    assert {g["side"] for g in course["galleries"]} == {-1,1}
    for s in ribs:
        assert s["kind"] == "mesh" and not s["landable"]
        v = np.asarray(s["vertices"])
        planes = np.asarray(s["planes"])
        assert np.max(planes[:,:3] @ v.T + planes[:,3:]) <= .000002
        a,b,c = v[np.asarray(s["faces"])].transpose(1,0,2)
        assert np.all(np.sum(np.cross(b-a,c-a)*a,axis=1)>0.)
        if s["part"] in ("foot","abutment"):
            p = _vertices(s)
            # Each leg penetrates the surveyed ground at all four corners.
            for x,y,z in p[[0,1,4,5]]:
                assert chart.terrain_z(x,y)-z>2.
        elif s["part"] == "arch":
            assert s["side"] in (-1,1)
    # Check the shared seams of all linked arch and sill segments.
    for part in ("arch","sill"):
        for side in (-1,1):
            members = [_vertices(s) for s in ribs if s["part"] == part and s["side"] == side]
            for index,(a,b) in enumerate(zip(members,members[1:]),1):
                if index != 56:  # separate bridge
                    np.testing.assert_allclose(a[[3,2,7,6]],b[[0,1,4,5]],rtol=0.,atol=1.e-7)


def test_compiled_apertures(chart):
    course = chart.vaderland["meridian_alpine"]
    p = np.array(course["points"])
    chainage = np.array(course["stations_m"])
    xml = ET.Element("mujoco")
    asset = ET.SubElement(xml,"asset")
    body = ET.SubElement(xml,"worldbody")
    ribs = _ribs(chart)
    for s in ribs:
        add_static_mesh(asset,body,s,name=s["id"])
    model = mj.MjModel.from_xml_string(ET.tostring(xml,encoding="unicode"))
    data = mj.MjData(model)
    mj.mj_forward(model,data)
    hit = np.zeros(1,dtype=np.int32)
    up = np.array([0.,0.,1.])

    def ray(origin,direction):
        dist = mj.mj_ray(model,data,origin,direction,None,True,-1,hit)
        return dist if dist>=0. else np.inf

    for reach in course["gaps"]+course["galleries"]:
        a,b = reach["first"],reach["last"]
        d = p[b]-p[a]
        left = np.array([-d[1],d[0],0.])/np.linalg.norm(d[:2])
        side = reach["side"]
        start,end = chainage[a],chainage[b]
        # Include the centre plane of every rib perpendicular to the road.
        locations = list(np.arange(start+.05,end,.5))
        for item in ribs:
            delta = item["center"]-p[a]
            s = start+delta[:2]@d[:2]/np.linalg.norm(d[:2])
            if start<s<end and abs(delta@left)<12.:
                locations.append(s)
        for s in locations:
            origin = np.array([np.interp(s,chainage,v) for v in p.T])
            # A 14 m by 6 m envelope stays clear down the entire carriageway.
            for offset in (-7.,0.,7.):
                clearance = ray(origin+offset*left+.05*up,up)+.05
                assert clearance>6.
                if side:
                    assert clearance<=9.001
            for h in (.20, 3., 5.99):
                for sign in (-1,1):
                    dist = ray(origin+h*up,sign*left)
                    assert dist>7.
                    if sign==side:
                        assert abs(dist-8.)<.001
                    elif not side and h==.20:
                        # A ray coplanar with a shared face can pass through
                        # the exact edge. Verify both sides of that joint,
                        # together with the exact seam check above.
                        if dist>7.511:
                            tangent = d/np.linalg.norm(d[:2])
                            for eps in (-.001,.001):
                                if s+eps<start or s+eps>end:
                                    continue  # Beyond the end of the sill.
                                adjacent = ray(origin+h*up+eps*tangent,sign*left)
                                assert 7.<adjacent<=7.511
