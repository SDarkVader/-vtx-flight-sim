"""Offline NV-001 hill starts. Argument: path to staged R10 package."""
import math
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

import mujoco as mj
import numpy as np

game = Path(sys.argv[1]) / "game"
sys.path[:0] = [str(Path.cwd() / "native/runtime"), str(game), str(game / "src")]
from meridian_vehicles import package, NV_NEUTRAL
from nevaldi_manual import fit_stand, ManualNV001

spec, location, module = package(game, "nevaldi-nv001")


def trial(grade, cross, power, brake=1., release=True, delay=0):
    tree = ET.parse(location / spec["xml"])
    root = tree.getroot()
    fit_stand(root)
    root.find("option").set("integrator", "implicit")
    root.find("./worldbody/geom[@name='ground']").set(
        "euler", f"{math.atan(cross)} {-math.atan(grade)} 0")
    with tempfile.TemporaryDirectory() as temp:
        path = Path(temp) / "hill.xml"
        tree.write(path)
        env = module.NevaldiEnvironment(module.PROFILES["nv001"], xml_path=str(path))
    env.reset(init_z_offset_m=.012)
    driver = ManualNV001(env, module)
    d = env.data
    pitch = -math.atan(grade) / 2
    d.qpos[3:7] = [math.cos(pitch), 0, math.sin(pitch), 0]
    d.qvel[3] = .02
    mj.mj_forward(env.model, d)
    cmd = dict(NV_NEUTRAL, brake=brake)
    for _ in range(1200):
        driver.step(cmd)
    parked = d.qpos[0]
    up = d.body("chassis").xmat[8]
    cmd.update(stand_deployed=not release)
    for _ in range(delay):
        driver.step(cmd)
    cmd.update(brake=0., power=power)
    low = parked
    for _ in range(800):
        driver.step(cmd)
        low = min(d.qpos[0], low)
    print(grade, cross, power, brake, release, delay,
          np.round([parked, up, parked-low, d.qpos[0]-parked, d.body("chassis").xmat[8],
                    d.joint("parking_hinge").qpos[0]], 3), flush=True)


    assert not d.ctrl[env.model.actuator("act_balance_roll").id]
    assert np.isfinite(d.qpos).all()
    assert abs(d.joint("parking_hinge").qpos[0] - (1.57 if release else 0)) < .1
    if brake:
        assert abs(parked) < .08 and up > .95
    return d.qpos[0] - parked, d.body("chassis").xmat[8], parked - low


for slope in (0, .05, .10, .15, .20):
    distance, upright, rollback = trial(slope, 0, .6)
    assert distance > 4 and upright > .95 and rollback < .01
distance, upright, rollback = trial(.10, 0, .001)
assert distance < -.5 and upright < .5
assert trial(.10, 0, .6, brake=0)[2] > .1
trial(.10, 0, .6, release=False)
trial(.10, .03, .6)
trial(.10, -.03, .6)
for delay in (40, 120, 200):
    trial(.10, 0, .6, delay=delay)
trial(.10, 0, .001, release=False)
