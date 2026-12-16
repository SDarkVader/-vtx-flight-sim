"""Require bit-identical plant trajectories with and without pose readback.

Run offline with a private temporary directory. The Habilis input is the
30-second R07 channel sequence. No game session, launcher or user profile.
"""
from pathlib import Path
import hashlib
import sys

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
RUNTIME = ROOT / "native/runtime"
sys.path[:0] = [str(RUNTIME), str(ROOT / "src")]

from meridian_grade import make_meridian_world, PIN
from meridian_vehicles import Vehicle, NEUTRAL, SPAWNS, _command
from vtx.world import world_fingerprint


CHANNEL = [(11.8, 0., 0., False), (12.7, .12, 0., True), (13.2, .5, 0., True),
           (15.5, .9, 0., True), (16.5, 1., -.5, False), (17.7, 1., 0., False),
           (24.5, 1., .057, False), (26.1, 1., 1., False), (26.4, .35, .15, False),
           (30., .22, 0., True)]


def run(world, family, interval):
    v = Vehicle(RUNTIME, world, family)
    v.place(*(([-280., -1220.], 90.) if v.hydro else SPAWNS[family]))
    phases = CHANNEL if v.hydro else [(3., .1, 0., False)]
    trace = hashlib.sha256()
    for end, power, pitch, mode in phases:
        v.held = _command(v, dict(command=NEUTRAL | dict(power=power, pitch=pitch, mode=mode)))
        v.sequence += 1
        while v.ticks < round(end * 400):
            v.advance(8)
            if interval and v.ticks % interval == 0:
                arrays = (v.data.qpos, v.data.qvel, v.data.xpos, v.data.xmat, v.data.xquat)
                before = [a.copy() for a in arrays]
                v.snapshot()
                for left, right in zip(before, arrays):
                    np.testing.assert_array_equal(left, right)
            trace.update(v.data.qpos.tobytes())
            trace.update(v.data.qvel.tobytes())
    return trace.hexdigest()


if __name__ == "__main__":
    world = make_meridian_world()
    assert world_fingerprint(world) == PIN
    for family in ("habilis", "nevaldi-nv001"):
        reference = run(world, family, 0)
        for period in (8, 40):
            assert run(world, family, period) == reference, (family, period)
        print(family, reference)
