"""Independent rigid deltas from packaged MuJoCo state, offline only."""
import json
from pathlib import Path
import sys
import mujoco as mj
import numpy as np

game = Path(sys.argv[1]).resolve() / "game"
sys.path[:0] = [str(game), str(game / "src")]
from meridian_grade import make_meridian_world
from meridian_vehicles import Vehicle, SPAWNS, _command

axes = np.array([[1, 0, 0], [0, 0, 1], [0, -1, 0]])
world = make_meridian_world()
cases = []
for family in SPAWNS:
    vehicle = Vehicle(game, world, family)
    vehicle.place(*SPAWNS[family])
    vehicle.run_id = "offline-inspection"
    model = vehicle.model
    joints = {}
    for jid in range(model.njnt):
        body = int(model.jnt_bodyid[jid])
        parent = int(model.body_parentid[body])
        if parent == 0:
            continue
        kind = {int(mj.mjtJoint.mjJNT_HINGE): "hinge",
                int(mj.mjtJoint.mjJNT_SLIDE): "slide"}[int(model.jnt_type[jid])]
        key = model.body(body).name
        if key not in vehicle.ids or model.body(parent).name not in vehicle.ids:
            raise ValueError(f"Unmapped joint {model.joint(jid).name}")
        joints[model.joint(jid).name] = (key, body, parent, kind)
    assert len(joints) == (19 if family == "habilis" else 5)
    joint_rest = {}
    samples = []
    initial = {}
    for tick in (0, 12, 48, 120, 240):
        if tick:
            sign = 1 if tick < 120 else -1
            controls = dict(power=.56, yaw=.48 * sign)
            if family == "habilis":
                controls.update(wing_sweep_mode="SWEEP", wing_collective_deg=12.*sign,
                                wing_diff_deg=3., xtail_pitch_deg=5., xtail_yaw_deg=-4.)
            vehicle.held = _command(vehicle, {"command": controls})
            vehicle.advance(tick - vehicle.ticks)
        state = mj.MjData(vehicle.model)
        state.qpos[:] = vehicle.data.qpos
        state.mocap_pos[:] = vehicle.data.mocap_pos
        state.mocap_quat[:] = vehicle.data.mocap_quat
        mj.mj_forward(vehicle.model, state)
        changes = {}
        for name, index in vehicle.ids.items():
            pos = axes @ state.xpos[index]
            rot = axes @ state.xmat[index].reshape(3,3)
            start_pos, start_rot = initial.setdefault(name, (pos, rot))
            rotation = rot @ start_rot.T
            changes[name] = np.column_stack((rotation, pos - rotation @ start_pos)).flatten().tolist()
        relative = {}
        for name, (key, body, parent, kind) in joints.items():
            pr = state.xmat[parent].reshape(3, 3)
            r = pr.T @ state.xmat[body].reshape(3, 3)
            p = pr.T @ (state.xpos[body] - state.xpos[parent])
            p0, r0, to_world = joint_rest.setdefault(key, (p, r, axes @ pr))
            dr = to_world @ (r @ r0.T) @ to_world.T
            dp = to_world @ (p - p0)
            relative[name] = dict(body=key, parent=model.body(parent).name,
                                  kind=kind, name=name, rotation=dr.ravel().tolist(),
                                  displacement=dp.tolist())
        samples.append(dict(view=vehicle.snapshot(), changes=changes, relative=relative))
    print(family, list(initial), flush=True)
    cases.append(samples)
Path(sys.argv[2]).write_text(json.dumps(cases,allow_nan=False))
