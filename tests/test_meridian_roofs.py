"""Quick tests for native Meridian roof footprints. Full solver checks in native/roof_placement.py."""
from pathlib import Path
import sys
from types import SimpleNamespace as Namespace

import mujoco as mj
import numpy as np
import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "src"), str(ROOT / "native/runtime")]
import meridian_roofs as roofs


def test_static_roof_geometry():
    shape = dict(role="architecture", center=[1., -2., 5.], half=[3., 3., 2.], landable=False)
    world = Namespace(obstacles=[dict(shape, kind="cylinder")])
    assert roofs._roof_at(world, 1., -2., 7.)
    assert not roofs._roof_at(world, 3.9, .9, 7.)
    planes = [[1., 1., 0., -3.], [-1., -1., 0., -3.], [1., -1., 0., -3.],
              [-1., 1., 0., -3.], [0., 0., 1., -2.], [0., 0., -1., -2.]]
    world.obstacles = [dict(shape, kind="mesh", planes=planes)]
    assert roofs._roof_at(world, 1., -2., 7.)
    assert not roofs._roof_at(world, 3., 0., 7.)
    assert not roofs._roof_at(world, 1., -2., 6.5)
    world.obstacles[0]["motion"] = {}
    assert not roofs._roof_at(world, 1., -2., 7.)


def test_compiled_footprint_uses_heading_and_tyre_edges():
    # The roof is narrow across X. An unsupported tyre edge or a ninety
    # degree turn leaves the same centre point above the same valid roof.
    roof = dict(role="architecture", kind="box", center=[0., 0., 4.], half=[.8, 2., 1.])
    shapes = {"tyre": 'type="cylinder" size=".1 .35" zaxis="0 1 0"', "foot": 'type="sphere" size=".05"'}
    geoms = "".join(f'<geom name="{prefix}_{pod}" {shapes[prefix]} group="1" '
                    f'pos="{x} {y} 0"/>' for prefix in ("tyre", "foot")
                    for pod, (x, y) in zip(roofs.PODS, ((1, .5), (1, -.5), (-1, .5), (-1, -.5))))
    model = mj.MjModel.from_xml_string(f"""<mujoco><worldbody>
        <geom type="box" size=".8 2 1" pos="0 0 4"/>
        <geom type="plane" size="10 10 .1"/>
        <body pos="0 0 6"><freejoint/>{geoms}</body></worldbody></mujoco>""")
    craft = Namespace(world=Namespace(obstacles=[roof]), model=model, data=mj.MjData(model),
                      gid={model.geom(i).name: i for i in range(model.ngeom)}, start_configuration="vtol")
    request = Namespace(departure=[0., 0.], airframe_variant="phantom-a10d")
    mj.mj_forward(model, craft.data)
    with pytest.raises(ValueError, match="unsupported"):
        roofs.check_support(craft, request, 5.)
    craft.data.qpos[3:7] = np.array([1., 0., 0., 1.]) / np.sqrt(2.)
    mj.mj_forward(model, craft.data)
    roofs.check_support(craft, request, 5.)
    craft.start_configuration = "road"
    with pytest.raises(ValueError, match="unsupported"):
        roofs.check_support(craft, request, 5.)
