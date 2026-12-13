"""Offline Meridian R02 station contact regression. No simulator or save profile."""
from pathlib import Path
import math
import sys
import json
from xml.etree import ElementTree as ET

import mujoco as mj
import numpy as np

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ROOT / "native/runtime"
sys.path[:0] = [str(ROOT/"src"),str(RUNTIME)]
import proving_access, meridian_grade, ovb_service
from vtx.scenery_mesh import add_static_mesh


def test_station_contacts():
    world = meridian_grade.make_meridian_world()
    assert proving_access.survey.world_fingerprint(world) == meridian_grade.PIN
    sites = json.loads((RUNTIME/"ovb_sites.json").read_bytes())["sites"]
    support = ovb_service.Support(world, sites)
    assert len({s["id"] for s in sites}) == 45
    for station in ("west", "east", "f01"):
        assert {s["code"] for s in sites if s["id"].startswith(station+"-")} == {
            "C01","C02","C03","C04","C05","C06"}
    assert len({o["id"] for o in world.obstacles if o.get("role")=="station"}) == 490
    for site in sites:
        x,y,z = site["enu_m"]
        assert abs(support.height([x,y,z+.5])-z) < .001, site["id"]
    # Compile the same solids passed to the Phantom plant, at their world coordinates.
    xml = ET.Element("mujoco")
    ET.SubElement(xml,"option",timestep="0.0025")
    asset = ET.SubElement(xml,"asset")
    body = ET.SubElement(xml,"worldbody")
    for o in world.obstacles:
        if o.get("role") != "station":
            continue
        if o["kind"] == "mesh":
            add_static_mesh(asset,body,o)
        else:
            ET.SubElement(body,"geom",name=o["id"],type="box",pos=" ".join(map(str,o["center"])),
                          size=" ".join(map(str,o["half"])))
    probe = ET.SubElement(body,"body")
    ET.SubElement(probe,"freejoint")
    ET.SubElement(probe,"geom",type="sphere",size=".25",mass="8")
    model = mj.MjModel.from_xml_string(ET.tostring(xml,encoding="unicode"))
    data = mj.MjData(model)
    for site in sites[-18:]:
        mj.mj_resetData(model,data)
        x,y,z = site["enu_m"]
        data.qpos[:3] = [x,y,z+.6]
        mj.mj_step(model,data,nstep=400)
        assert abs(data.qpos[2]-z-.25)<.007, (site["id"],data.qpos)
    a = 1.40144952123068
    def local(x,y,z):
        return [-3340+x*math.cos(a)-y*math.sin(a),5760+x*math.sin(a)+y*math.cos(a),224.614691+z]
    for x in range(-49,49):
        angle = min(max(0,(x-20)/12),math.pi/6)
        tail = max(0,x-20-2*math.pi)
        for side in (-1.5,0,1.5):
            px = min(x,20)+(12+side)*math.sin(angle)+tail*math.cos(angle)
            py = -4.5+(12+side)*math.cos(angle)-tail*math.sin(angle)
            p = local(px,py,0)
            assert world.terrain_z(*p[:2])<=p[2],(x,side,world.terrain_z(*p[:2]))
            assert abs(support.height(local(px,py,.35))-p[2])<.001
            for h in [.35,2,4.95]:
                data.qpos[:3] = local(px,py,h)
                mj.mj_forward(model,data)
                assert not data.ncon,(x,side,h)
    for p,contact in [((0,7.5,7.5),False),((14.95,7.5,5.58),True),((0,7.5,.2),True),
                      ((0,-12,7.8),True),((8.5,-10,14.5),True),((0,11.56,3),True)]:
        data.qpos[:3] = local(*p)
        mj.mj_forward(model,data)
        assert bool(data.ncon)==contact,p
    print(model.ngeom-1,"station solids, 45 supported cargo sites, 18 drop probes, 882 clearance samples passed")


if __name__ == "__main__":
    test_station_contacts()
