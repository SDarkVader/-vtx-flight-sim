"""Physical survey of the original F01 passage and its mountain checkpoints."""
import json
import math
from pathlib import Path
import sys
from types import SimpleNamespace
from xml.etree import ElementTree as ET

import mujoco as mj
import numpy as np
import pytest

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ROOT / "native/runtime"
sys.path[:0] = [str(ROOT/"src"), str(RUNTIME)]
import meridian_freight as freight
import meridian_alpine as alpine
from vtx.scenery_mesh import add_static_mesh


def _chart():
    points, _, internal, _, _ = alpine._profile()
    _, _, stops = alpine._survey(points,internal)
    return SimpleNamespace(
        obstacles=json.loads((RUNTIME/"station_contacts.json").read_bytes()),
        vaderland={"meridian_alpine": {"checkpoints": stops}}, _shells=[])


def _survey():
    # Take both edges of each physical panel, independent of route metadata.
    lane = sorted((s for s in _chart().obstacles if s['id'].startswith('f01-lane-')),
                  key=lambda s: int(s['id'].split('-')[-1]))
    panels = np.array([np.asarray(s['vertices'])[[3,1,5,7]]+s["center"]
                       for s in lane]).reshape(-1,2,2,3)
    np.testing.assert_allclose(panels[:-1,1],panels[1:,0],rtol=0,atol=1e-6)
    return np.concatenate([panels[:,0],panels[-1:,1]])


def test_actual_f01_distances():
    lane = _survey().mean(axis=1)
    points, _, internal, _, _ = alpine._profile()
    stations, length, stops = alpine._survey(points,internal)
    loop = np.vstack([stops[0]["center"],lane[1:-1],points,stops[0]["center"]])
    chain = np.r_[0.,np.cumsum(np.linalg.norm(np.diff(loop[:,:2],axis=0),axis=1))]
    np.testing.assert_allclose(lane[[0,-1]],points[[-1,0]],atol=1e-6,rtol=0.)
    assert abs(chain[-1]-length)<1e-5
    np.testing.assert_allclose(stations,chain[len(lane)-1:-1],atol=1e-5,rtol=0.)
    targets = np.arange(len(stops))*chain[-1]/len(stops)
    np.testing.assert_allclose([s["station_m"] for s in stops],targets,atol=1e-5,rtol=0.)
    centres = np.column_stack([np.interp(targets,chain,col) for col in loop.T])
    np.testing.assert_allclose([s["center"] for s in stops],centres,atol=1e-5,rtol=0.)


def test_station_transforms():
    chart = _chart()
    original = json.dumps(chart.obstacles, sort_keys=True)
    by_id = {obs["id"]: obs for obs in chart.obstacles}
    freight.install_freight(chart)
    assert json.dumps(chart.obstacles[:len(by_id)], sort_keys=True) == original
    assert len(chart._shells) == 4*45
    assert len(set(obs["id"] for obs in chart.obstacles)) == len(chart.obstacles)
    assert sum(s["id"].startswith("f01-") for s in chart.obstacles) == 78
    for stop in chart.vaderland["meridian_alpine"]["checkpoints"][1:]:
        copies = [p for p in chart.obstacles if p.get("checkpoint") == stop["index"]]
        assert len(copies)==45 and sum(x["landable"] for x in copies)==5
        c,s = math.cos(stop["yaw_rad"]),math.sin(stop["yaw_rad"])
        direct = np.array([[c,-s,0.],[s,c,0.],[0.,0.,1.]])
        for piece in copies:
            source = by_id[piece["source"]]
            assert piece["faces"] == source["faces"]
            assert not piece["source"].startswith(freight.ROAD_IDS)
            p = np.asarray(piece["vertices"])
            planes = np.asarray(piece["planes"])
            assert np.max(p @ planes[:,:3].T + planes[:,3]) < 2e-8
            assert np.max(abs(p)-piece["half"]) <= 0.
            # Recover the original F01 frame independently at every vertex.
            model = (p + piece["center"] - stop["center"]) @ direct
            actual = (model+[0.,7.5,0.]) @ freight._basis(freight.YAW).T + freight.ORIGIN
            target = np.asarray(source["vertices"]) + source["center"]
            np.testing.assert_allclose(actual,target,atol=2e-8,rtol=0.)
    with pytest.raises(ValueError):
        freight.install_freight(chart)


def test_portals_and_road():
    chart = _chart()
    freight.install_freight(chart)
    xml = ET.Element("mujoco")
    asset = ET.SubElement(xml,"asset")
    body = ET.SubElement(xml,"worldbody")
    for solid in chart.obstacles:
        if solid["id"].startswith("f01-") or solid.get("role")=="freight-copy":
            add_static_mesh(asset,body,solid,name=solid["id"])
    gauge = ET.SubElement(body,"body")
    ET.SubElement(gauge,"freejoint")
    ET.SubElement(gauge,"geom",type="sphere",size=".075",mass="1",group="1")
    m = mj.MjModel.from_xml_string(ET.tostring(xml,encoding="unicode"))
    d = mj.MjData(m)
    samples = blocked = 0
    for stop in chart.vaderland["meridian_alpine"]["checkpoints"]:
        p = np.asarray(stop["center"])
        back = freight._basis(stop["yaw_rad"]).T
        for along in range(-19,20):
            for offset in (-3.85,0.,3.85):
                for z in (.20,2.4,5.45):
                    d.qpos[:3] = p + [along,offset,z] @ back
                    mj.mj_forward(m,d)
                    assert not d.ncon, (stop["index"],along,offset,z)
                    samples += 1
        for offset in (-4.4,4.4):
            d.qpos[:3] = p + [5.,offset,1.] @ back
            mj.mj_forward(m,d)
            assert d.ncon, (stop["index"],offset)
            blocked += 1
    assert samples==1755 and blocked==10
    # Probe the full original deck to 3 mm from both joints. Avoid a ray
    # exactly on the shared edge between two convex contact sections.
    edges = _survey()
    length = np.linalg.norm(np.diff(edges.mean(axis=1),axis=0),axis=1)
    chain = np.r_[0.,np.cumsum(length)]
    down = np.array([0.,0.,-1.])
    group = np.array([1,0,0,0,0,0],dtype=np.uint8)
    hit = np.zeros(1,dtype=np.int32)
    touched = set()
    for t in np.r_[np.arange(.003,chain[-1]-.003,.2),chain[-1]-.003]:
        i = np.searchsorted(chain,t)-1
        left,right = edges[i]+(edges[i+1]-edges[i])*((t-chain[i])/length[i])
        lateral = (left-right)/np.linalg.norm(left-right)
        for offset in (-3.65,0.,3.65):
            ray = (left+right)/2+offset*lateral+[0.,0.,1.2]
            distance = mj.mj_ray(m,d,ray,down,group,True,-1,hit)
            assert abs(distance-1.2)<.001, (t,offset,distance)
            touched.add(m.geom(hit[0]).name)
    assert touched=={f"f01-lane-{i}" for i in range(11)}
