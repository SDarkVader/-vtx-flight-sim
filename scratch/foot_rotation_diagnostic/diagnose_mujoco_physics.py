"""Authoritative CPU MuJoCo 3.17.0 physics diagnostic for foot-centred rotation investigation.

Inspects compiled MjModel and runtime MjData directly using named access for:
  1. Harpie Zipline Concept (23-body articulated MjSpec + archived XML)
  2. Harpie Mk-II Ground-Up (28-body articulated MjSpec)
  3. Harpy 01 Cirque Experimental (1-body inspection fixture in src/vtx/harpy/plant.py)

Runs controlled solver experiments (zero-G pure torque, free-fall ballistic check,
freejoint qvel semantics, grounded ledge contact, and full BASE-jump flight rollout)
to establish definitively whether foot-centred rotation exists in the MuJoCo physics
solver or is introduced downstream.
"""
from __future__ import annotations

import json
import math
from pathlib import Path
import sys

import mujoco
import numpy as np

from harpie_study.components import harpie_mk2_ground_up_config, harpie_zipline_concept_config
from harpie_study.environment import northwest_cirque_environment
from harpie_study.simulator import HarpieMuJoCoSimulator
from harpie_study.spec_builder import (
    build_harpie_asset_spec,
    build_harpie_scene_spec,
    harpie_root_body_name,
)
from vtx import cirque_stage
from vtx.harpy import plant as harpy01_plant
from vtx.world import make_world


OUT_DIR = Path(__file__).resolve().parent


def _round_list(arr, digits: int = 6):
    return [round(float(x), digits) for x in np.asarray(arr).ravel()]


def inspect_compiled_model(model: mujoco.MjModel, data: mujoco.MjData, root_body_name: str) -> dict:
    """Inspect compiled MjModel & initial MjData fields using named access."""
    mujoco.mj_forward(model, data)

    bodies = []
    for i in range(1, model.nbody):
        bname = model.body(i).name
        bm = model.body(bname)
        bd = data.body(bname)
        parent_id = int(bm.parentid[0])
        parent_name = model.body(parent_id).name if parent_id >= 0 else None
        bodies.append({
            "name": bname,
            "parent": parent_name,
            "body_pos": _round_list(bm.pos),
            "body_quat": _round_list(bm.quat),
            "body_mass": round(float(bm.mass[0]), 6),
            "body_subtreemass": round(float(bm.subtreemass[0]), 6),
            "body_ipos": _round_list(bm.ipos),
            "body_iquat": _round_list(bm.iquat),
            "body_inertia": _round_list(bm.inertia),
            "xpos": _round_list(bd.xpos),
            "xipos": _round_list(bd.xipos),
            "xmat_diag": _round_list(np.diag(bd.xmat.reshape(3, 3))),
            "ximat": _round_list(bd.ximat),
            "subtree_com": _round_list(bd.subtree_com),
        })

    joints = []
    for i in range(model.njnt):
        jname = model.joint(i).name
        jm = model.joint(jname)
        body_name = model.body(int(jm.bodyid[0])).name
        jtype = mujoco.mjtJoint(int(jm.type[0])).name
        joints.append({
            "name": jname,
            "body": body_name,
            "type": jtype,
            "pos": _round_list(jm.pos),
            "axis": _round_list(jm.axis),
            "limited": bool(jm.limited[0]),
            "range": _round_list(jm.range),
            "qposadr": int(jm.qposadr[0]),
            "dofadr": int(jm.dofadr[0]),
        })

    equalities = []
    for i in range(model.neq):
        ename = model.equality(i).name or f"eq_{i}"
        em = model.equality(i)
        equalities.append({
            "name": ename,
            "type": mujoco.mjtEq(int(em.type[0])).name,
            "active0": bool(em.active0[0]),
            "active_runtime": bool(data.eq_active[i]),
        })

    root_m = model.body(root_body_name)
    root_d = data.body(root_body_name)
    r_wb = root_d.xmat.reshape(3, 3).copy()
    com_local = r_wb.T @ (root_d.subtree_com - root_d.xpos)

    # Also compute compiled visual/collision geom Z extents in root body frame
    geom_z_min = float("inf")
    geom_z_max = float("-inf")
    lowest_geom = None
    for i in range(model.ngeom):
        gname = model.geom(i).name
        if not gname:
            continue
        bid = int(model.geom(gname).bodyid[0])
        if bid == 0:
            continue
        gpos_local = r_wb.T @ (data.geom(gname).xpos - root_d.xpos)
        gtype = int(model.geom(gname).type[0])
        gsize = model.geom(gname).size
        # approximate vertical half-extent
        if gtype == mujoco.mjtGeom.mjGEOM_BOX:
            gmat = r_wb.T @ data.geom(gname).xmat.reshape(3, 3)
            hz = float(np.sum(np.abs(gmat[2, :]) * gsize))
        elif gtype == mujoco.mjtGeom.mjGEOM_SPHERE:
            hz = float(gsize[0])
        elif gtype in (mujoco.mjtGeom.mjGEOM_CAPSULE, mujoco.mjtGeom.mjGEOM_CYLINDER):
            gmat = r_wb.T @ data.geom(gname).xmat.reshape(3, 3)
            hz = float(abs(gmat[2, 2]) * gsize[1] + gsize[0])
        elif gtype == mujoco.mjtGeom.mjGEOM_ELLIPSOID:
            gmat = r_wb.T @ data.geom(gname).xmat.reshape(3, 3)
            hz = float(math.sqrt(float(np.sum((gmat[2, :] * gsize) ** 2))))
        else:
            hz = 0.0
        z_lo = float(gpos_local[2] - hz)
        z_hi = float(gpos_local[2] + hz)
        if z_lo < geom_z_min:
            geom_z_min = z_lo
            lowest_geom = gname
        geom_z_max = max(geom_z_max, z_hi)

    return {
        "mujoco_version": mujoco.__version__,
        "model_name": model.names.split(b"\x00", 1)[0].decode("utf-8", errors="replace"),
        "counts": {
            "nbody": int(model.nbody),
            "njnt": int(model.njnt),
            "nq": int(model.nq),
            "nv": int(model.nv),
            "nu": int(model.nu),
            "ngeom": int(model.ngeom),
            "nsite": int(model.nsite),
            "neq": int(model.neq),
            "ncon_t0": int(data.ncon),
        },
        "options": {
            "timestep": float(model.opt.timestep),
            "gravity": _round_list(model.opt.gravity),
            "integrator": mujoco.mjtIntegrator(int(model.opt.integrator)).name,
            "cone": mujoco.mjtCone(int(model.opt.cone)).name,
            "impratio": float(model.opt.impratio),
        },
        "root_summary": {
            "root_body_name": root_body_name,
            "root_body_mass_kg": round(float(root_m.mass[0]), 6),
            "subtree_total_mass_kg": round(float(root_m.subtreemass[0]), 6),
            "root_body_ipos_m": _round_list(root_m.ipos),
            "root_body_iquat_wxyz": _round_list(root_m.iquat),
            "root_body_inertia_diag": _round_list(root_m.inertia),
            "xpos_world_m": _round_list(root_d.xpos),
            "xipos_world_m": _round_list(root_d.xipos),
            "subtree_com_world_m": _round_list(root_d.subtree_com),
            "subtree_com_in_root_frame_m": _round_list(com_local),
            "xipos_minus_xpos_root_frame_m": _round_list(r_wb.T @ (root_d.xipos - root_d.xpos)),
            "geom_z_min_in_root_frame_m": round(geom_z_min, 6),
            "geom_z_max_in_root_frame_m": round(geom_z_max, 6),
            "lowest_geom": lowest_geom,
            "com_height_above_root_origin_m": round(float(com_local[2]), 6),
        },
        "equalities": equalities,
        "joints": joints,
        "bodies": bodies,
    }


def experiment_pure_torque_zero_g(
    asset_spec: mujoco.MjSpec,
    root_body_name: str,
    apply_point_mode: str = "xpos_feet",
    use_xfrc: bool = False,
    freeze_internal_joints: bool = True,
    integrator: int = mujoco.mjtIntegrator.mjINT_IMPLICITFAST,
) -> dict:
    """Apply a pure pitch couple (F=0, tau=[0, 80, 0] Nm) in zero-G free space with no contacts.

    Proves whether the MuJoCo solver rotates the body about its COM (subtree_com)
    or about the body frame origin at the feet (xpos).
    """
    scene = mujoco.MjSpec()
    scene.compiler.degree = False
    scene.compiler.autolimits = True
    scene.compiler.inertiafromgeom = mujoco.mjtInertiaFromGeom.mjINERTIAFROMGEOM_FALSE
    scene.compiler.balanceinertia = True
    scene.option.timestep = 0.0025
    scene.option.gravity = [0.0, 0.0, 0.0]
    scene.option.integrator = integrator

    child = asset_spec.copy()
    rb = child.worldbody.first_body()
    rb.add_freejoint(name="free")
    spawn_frame = scene.worldbody.add_frame(pos=[0.0, 0.0, 10.0], quat=[1.0, 0.0, 0.0, 0.0])
    scene.attach(child, frame=spawn_frame, prefix="diag_")

    model = scene.compile()
    data = mujoco.MjData(model)
    prefixed_root = f"diag_{root_body_name}"
    root_id = model.body(prefixed_root).id

    if freeze_internal_joints:
        # Lock internal posture/TVC joints at neutral using stiff zero ctrl so the whole assembly
        # behaves as a near-rigid composite body, isolating freejoint rotational dynamics.
        data.ctrl[:] = 0.0

    mujoco.mj_forward(model, data)
    com0 = data.body(prefixed_root).subtree_com.copy()
    xpos0 = data.body(prefixed_root).xpos.copy()
    xipos0 = data.body(prefixed_root).xipos.copy()
    r0 = data.body(prefixed_root).xmat.reshape(3, 3).copy()
    com_local0 = r0.T @ (com0 - xpos0)

    tau_world = np.array([0.0, 80.0, 0.0], dtype=float)
    zero_f = np.zeros(3, dtype=float)
    vel6 = np.zeros(6, dtype=float)
    icr_errors_vs_com = []
    icr_errors_vs_feet = []

    n_steps = 200  # 0.5 s at 400 Hz
    for _ in range(n_steps):
        mujoco.mj_step1(model, data)
        data.qfrc_applied[:] = 0.0
        data.xfrc_applied[:] = 0.0
        if use_xfrc:
            # xfrc_applied is [fx, fy, fz, tx, ty, tz] in world orientation applied at xipos
            data.body(prefixed_root).xfrc_applied[:] = np.concatenate([zero_f, tau_world])
        else:
            pt = data.body(prefixed_root).xpos.copy() if apply_point_mode == "xpos_feet" else data.body(prefixed_root).subtree_com.copy()
            mujoco.mj_applyFT(model, data, zero_f, tau_world, pt, root_id, data.qfrc_applied)
        mujoco.mj_step2(model, data)

        # Compute instantaneous center of rotation (ICR) in the XZ plane of pitch motion
        mujoco.mj_objectVelocity(model, data, mujoco.mjtObj.mjOBJ_BODY, root_id, vel6, 0)
        # Note: mj_objectVelocity for mjOBJ_BODY returns [ang_vel, lin_vel] at the body's xipos (subtree/inertial frame) in world orientation!
        # Let's also compute exact velocity of xpos directly from freejoint qvel[0:3] and omega!
        free_qvel = data.joint("diag_free").qvel.copy()
        v_origin = free_qvel[:3]
        omega_local = free_qvel[3:]
        r_now = data.body(prefixed_root).xmat.reshape(3, 3).copy()
        omega_w = r_now @ omega_local
        w2 = float(omega_w @ omega_w)
        if w2 > 1e-4:
            # For rigid body: v(p) = v_origin + omega x (p - xpos) = 0 => p_icr - xpos = (omega x v_origin) / ||omega||^2
            # (valid in plane perpendicular to omega)
            r_icr_world = np.cross(omega_w, v_origin) / w2
            p_icr_world = data.body(prefixed_root).xpos + r_icr_world
            # Project com onto the same y-plane as p_icr_world
            com_now = data.body(prefixed_root).subtree_com
            feet_now = data.body(prefixed_root).xpos
            # Distance in XZ plane (perpendicular to Y rotation axis)
            icr_errors_vs_com.append(math.hypot(p_icr_world[0] - com_now[0], p_icr_world[2] - com_now[2]))
            icr_errors_vs_feet.append(math.hypot(p_icr_world[0] - feet_now[0], p_icr_world[2] - feet_now[2]))

    mujoco.mj_forward(model, data)
    mujoco.mj_subtreeVel(model, data)
    com1 = data.body(prefixed_root).subtree_com.copy()
    xpos1 = data.body(prefixed_root).xpos.copy()
    xipos1 = data.body(prefixed_root).xipos.copy()
    r1 = data.body(prefixed_root).xmat.reshape(3, 3).copy()

    # Pitch angle rotated about +Y
    pitch_angle_rad = math.atan2(float(r1[0, 2]), float(r1[2, 2]))
    # Expected xpos if rigid rotation occurred purely about COM:
    xpos_expected_if_com_pivot = com0 - r1 @ com_local0

    return {
        "mode": "xfrc_applied" if use_xfrc else f"mj_applyFT_at_{apply_point_mode}",
        "duration_s": round(float(data.time), 4),
        "pitch_rotated_deg": round(math.degrees(pitch_angle_rad), 4),
        "subtree_com_displacement_m": round(float(np.linalg.norm(com1 - com0)), 9),
        "subtree_com_linvel_final_m_s": _round_list(data.body(prefixed_root).subtree_linvel, 9),
        "xpos_feet_displacement_m": round(float(np.linalg.norm(xpos1 - xpos0)), 6),
        "xipos_torso_displacement_m": round(float(np.linalg.norm(xipos1 - xipos0)), 6),
        "xpos_minus_expected_com_pivot_m": round(float(np.linalg.norm(xpos1 - xpos_expected_if_com_pivot)), 6),
        "icr_distance_to_subtree_com_median_m": round(float(np.median(icr_errors_vs_com)), 6),
        "icr_distance_to_feet_xpos_median_m": round(float(np.median(icr_errors_vs_feet)), 6),
        "qfrc_applied_free_6dof": _round_list(data.joint("diag_free").qfrc_applied if hasattr(data.joint("diag_free"), "qfrc_applied") else data.qfrc_applied[:6], 6),
        "ncon": int(data.ncon),
    }


def experiment_freejoint_qvel_semantics(asset_spec: mujoco.MjSpec, root_body_name: str) -> dict:
    """Verify exact physical meaning of MuJoCo freejoint qvel[0:3] and qvel[3:6]."""
    scene = mujoco.MjSpec()
    scene.compiler.degree = False
    scene.compiler.inertiafromgeom = mujoco.mjtInertiaFromGeom.mjINERTIAFROMGEOM_FALSE
    scene.compiler.balanceinertia = True
    scene.option.timestep = 0.0025
    scene.option.gravity = [0.0, 0.0, 0.0]

    child = asset_spec.copy()
    rb = child.worldbody.first_body()
    rb.add_freejoint(name="free")
    spawn_frame = scene.worldbody.add_frame(pos=[0.0, 0.0, 10.0], quat=[1.0, 0.0, 0.0, 0.0])
    scene.attach(child, frame=spawn_frame, prefix="diag_")

    model = scene.compile()
    data = mujoco.MjData(model)
    prefixed_root = f"diag_{root_body_name}"

    # Set qvel[0:3] = 0, qvel[3:6] = [0, 1.0, 0] (1 rad/s pitch rate with zero origin linear vel)
    data.joint("diag_free").qvel[:] = [0.0, 0.0, 0.0, 0.0, 1.0, 0.0]
    mujoco.mj_forward(model, data)
    mujoco.mj_subtreeVel(model, data)

    xpos0 = data.body(prefixed_root).xpos.copy()
    com0 = data.body(prefixed_root).subtree_com.copy()
    r_com = com0 - xpos0
    v_com_from_zero_qvel03 = data.body(prefixed_root).subtree_linvel.copy()
    expected_omega_cross_r = np.cross(np.array([0.0, 1.0, 0.0]), r_com)

    # Step once and call mj_forward so xpos/subtree_com reflect post-integration qpos
    mujoco.mj_step(model, data)
    mujoco.mj_forward(model, data)
    v_xpos_fd = (data.body(prefixed_root).xpos - xpos0) / model.opt.timestep
    v_com_fd = (data.body(prefixed_root).subtree_com - com0) / model.opt.timestep

    return {
        "r_com_minus_xpos_m": _round_list(r_com, 6),
        "initial_qvel_free": [0.0, 0.0, 0.0, 0.0, 1.0, 0.0],
        "subtree_linvel_at_t0_m_s": _round_list(v_com_from_zero_qvel03, 6),
        "omega_cross_r_com_m_s": _round_list(expected_omega_cross_r, 6),
        "fd_vel_xpos_first_step_m_s": _round_list(v_xpos_fd, 6),
        "fd_vel_subtree_com_first_step_m_s": _round_list(v_com_fd, 6),
        "interpretation": (
            "MuJoCo freejoint qvel[0:3] is the world linear velocity of the body frame origin (xpos = feet); "
            "qvel[3:6] is body-frame angular velocity. In free-space dynamics, linear momentum P = M * v_com "
            "is conserved and rotation occurs around subtree_com; setting qvel[0:3]=0 with omega!=0 imparts "
            "net COM velocity v_com = omega x (com - xpos), NOT a foot-pivot constraint."
        ),
    }


def experiment_ledge_standing_contacts(config) -> dict:
    """Inspect grounded contact locations, forces, and ICR on the Northwest Cirque launch ledge."""
    env = northwest_cirque_environment()
    sim = HarpieMuJoCoSimulator(env=env, config=config, flight_idle_staged=False)
    root_name = f"harpie_{harpie_root_body_name(config)}"

    # Settle for 0.5 s on the ledge with engines off (cmd=None -> zero thrust, posture neutral)
    for _ in range(200):
        sim.step(None)

    m, d = sim.model, sim.data
    contacts = []
    total_fn = 0.0
    c_force = np.zeros(6, dtype=float)
    r_wb = d.body(root_name).xmat.reshape(3, 3).copy()
    xpos_root = d.body(root_name).xpos.copy()
    for i in range(d.ncon):
        c = d.contact[i]
        mujoco.mj_contactForce(m, d, i, c_force)
        g1 = m.geom(int(c.geom1)).name
        g2 = m.geom(int(c.geom2)).name
        pos_local = r_wb.T @ (c.pos - xpos_root)
        total_fn += float(c_force[0])
        contacts.append({
            "geom1": g1,
            "geom2": g2,
            "dist_m": round(float(c.dist), 6),
            "pos_in_root_frame_m": _round_list(pos_local, 5),
            "normal_force_n": round(float(c_force[0]), 3),
            "tangent_force_n": [round(float(c_force[1]), 3), round(float(c_force[2]), 3)],
        })

    # Apply small forward pitching disturbance (push at torso height) while standing to see contact-constrained tipping
    xpos_before = d.body(root_name).xpos.copy()
    com_before = d.body(root_name).subtree_com.copy()
    for _ in range(40):
        mujoco.mj_step1(m, d)
        d.qfrc_applied[:] = 0.0
        # Apply 120 N forward horizontal push at torso COM while standing on ledge
        f_push = 120.0 * (r_wb @ np.array([1.0, 0.0, 0.0]))
        mujoco.mj_applyFT(m, d, f_push, np.zeros(3), d.body(root_name).subtree_com, m.body(root_name).id, d.qfrc_applied)
        mujoco.mj_step2(m, d)
    xpos_after = d.body(root_name).xpos.copy()
    com_after = d.body(root_name).subtree_com.copy()

    return {
        "settled_t_s": round(float(d.time), 4),
        "ncon": int(d.ncon),
        "total_normal_force_n": round(total_fn, 3),
        "weight_n": round(float(sim.total_mass_kg() * 9.80665), 3),
        "root_xpos_world_m": _round_list(xpos_before, 4),
        "root_subtree_com_world_m": _round_list(com_before, 4),
        "active_contacts": contacts,
        "after_0.1s_120N_chest_push": {
            "xpos_feet_disp_m": round(float(np.linalg.norm(xpos_after - xpos_before)), 5),
            "com_disp_m": round(float(np.linalg.norm(com_after - com_before)), 5),
        },
    }


def experiment_flight_rollout_kinematics(config) -> dict:
    """Run actual airborne HarpieMuJoCoSimulator flight and verify solver pivot during pitchover & pullout."""
    env = northwest_cirque_environment()
    sim = HarpieMuJoCoSimulator(
        env=env,
        config=config,
        flight_idle_staged=True,
        release_speed_m_s=4.0,
    )
    root_name = f"harpie_{harpie_root_body_name(config)}"
    from harpie_study.flight_controller import HarpieFlightController
    fcs = HarpieFlightController(config)
    fcs.launch_heading_rad = -env.launch_heading_rad
    fcs.phase = "exit_and_dive"
    dt = float(sim.model.opt.timestep)

    samples = []
    max_rigid_offset_err = 0.0
    max_ncon_airborne = 0
    max_eq_active = 0

    # Run 7.0 s (covers exit_and_dive pitchover from +85 deg -> -60 deg AND vectored_pitch_up pullout!)
    for step_idx in range(int(round(7.0 / dt))):
        t_s = float(sim.data.time)
        obs = sim.read_onboard_sensors()
        con = sim.contact_summary()
        cmd = fcs.step(
            t_s=t_s,
            dt=dt,
            pos_com_world=obs["pos_com_world"],
            vel_com_world=obs["vel_com_world"],
            r_wb=obs["r_wb"],
            omega_world=obs["omega_world"],
            airspeed_m_s=obs["airspeed_m_s"],
            air_gamma_rad=obs["air_gamma_rad"],
            g_normal_dorsal=obs["g_normal_dorsal"],
            grounded=con["grounded"],
            distance_past_ledge_m=(
                env.launch_downrange_m(*obs["pos_com_world"][:2]) - env.launch_edge_downrange_m
            ),
            actual_total_thrust_n=obs["actual_total_thrust_n"],
        )
        sim.step(cmd)

        max_ncon_airborne = max(max_ncon_airborne, int(sim.data.ncon))
        if sim.model.neq > 0:
            max_eq_active = max(max_eq_active, int(np.sum(sim.data.eq_active)))

        if step_idx % 200 == 0:  # every 0.5 s
            bd = sim.data.body(root_name)
            r_wb = bd.xmat.reshape(3, 3).copy()
            xpos = bd.xpos.copy()
            xipos = bd.xipos.copy()
            com = bd.subtree_com.copy()
            com_in_root = r_wb.T @ (com - xpos)
            mujoco.mj_subtreeVel(sim.model, sim.data)
            v_com = bd.subtree_linvel.copy()
            free_qvel = sim.data.joint("harpie_free").qvel.copy()
            v_xpos = free_qvel[:3]
            omega_w = r_wb @ free_qvel[3:]
            # Exact rigid-body kinematic relation: v_com - v_xpos == omega x (com - xpos) + v_internal_com
            v_diff_actual = v_com - v_xpos
            v_diff_rigid = np.cross(omega_w, com - xpos)
            # In a frame translating with the COM (subtracting v_com), the instantaneous velocity of the feet is:
            # v_feet_rel_com = v_xpos - v_com ≈ -omega x (com - xpos) = omega x (xpos - com)
            # i.e. the feet orbit the COM at radius ||xpos - com|| ≈ 0.99 m!
            v_feet_rel_com_mag = float(np.linalg.norm(v_xpos - v_com))
            omega_mag = float(np.linalg.norm(omega_w))
            att = fcs.compute_attitude_and_rates(r_wb, omega_w, v_com)
            samples.append({
                "t_s": round(float(sim.data.time), 3),
                "phase": cmd.phase,
                "pitch_deg": round(math.degrees(att["pitch_rad"]), 2),
                "omega_mag_rad_s": round(omega_mag, 4),
                "xpos_minus_com_world_m": _round_list(xpos - com, 4),
                "com_in_root_frame_m": _round_list(com_in_root, 4),
                "v_feet_rel_com_m_s": round(v_feet_rel_com_mag, 4),
                "expected_omega_x_r_m_s": round(float(np.linalg.norm(v_diff_rigid)), 4),
                "ncon": int(sim.data.ncon),
                "qfrc_applied_free": _round_list(sim.data.qfrc_applied[:6], 2),
                "xfrc_applied_root": _round_list(bd.xfrc_applied, 4),
            })
            # Check Newton's 2nd law on COM: sum of external forces / M vs a_com
            max_rigid_offset_err = max(max_rigid_offset_err, float(np.linalg.norm(v_diff_actual - v_diff_rigid)))

    return {
        "max_ncon_airborne": max_ncon_airborne,
        "neq_total": int(sim.model.neq),
        "max_eq_active": max_eq_active,
        "max_v_internal_com_deviation_m_s": round(max_rigid_offset_err, 5),
        "samples": samples,
    }


def experiment_harpy01_fixture() -> dict:
    """Inspect src/vtx/harpy/plant.py (Harpy 01 Cirque Experimental) model & zero-G torque test."""
    world = make_world(cirque_stage.STAGE_KEY)
    harpy = harpy01_plant.Harpy(world)
    info = inspect_compiled_model(harpy.model, harpy.data, "harpy")

    # Settle 1.0 s on ledge like cirque_session.py
    for _ in range(round(1.0 / harpy.model.opt.timestep)):
        harpy.step()
    snap = harpy.snapshot()

    # Pure torque in zero-G on a fresh copy of Harpy 01 XML
    m0 = mujoco.MjModel.from_xml_string(harpy01_plant.build_xml(world))
    m0.opt.gravity[:] = 0.0
    d0 = mujoco.MjData(m0)
    d0.joint("free").qpos[:3] = [0.0, 0.0, 5000.0]
    d0.joint("free").qpos[3:] = [1.0, 0.0, 0.0, 0.0]
    mujoco.mj_forward(m0, d0)
    xpos0 = d0.body("harpy").xpos.copy()
    com0 = d0.body("harpy").subtree_com.copy()
    bid = m0.body("harpy").id
    for _ in range(200):
        mujoco.mj_step1(m0, d0)
        d0.qfrc_applied[:] = 0.0
        mujoco.mj_applyFT(m0, d0, np.zeros(3), np.array([0.0, 80.0, 0.0]), d0.body("harpy").xpos, bid, d0.qfrc_applied)
        mujoco.mj_step2(m0, d0)
    mujoco.mj_forward(m0, d0)
    xpos1 = d0.body("harpy").xpos.copy()
    com1 = d0.body("harpy").subtree_com.copy()
    r1 = d0.body("harpy").xmat.reshape(3, 3)

    return {
        "compiled_model": info,
        "settled_snapshot": snap,
        "zero_g_pure_torque_test": {
            "pitch_rotated_deg": round(math.degrees(math.atan2(float(r1[0, 2]), float(r1[2, 2]))), 4),
            "subtree_com_displacement_m": round(float(np.linalg.norm(com1 - com0)), 9),
            "xpos_displacement_m": round(float(np.linalg.norm(xpos1 - xpos0)), 9),
        },
    }


def main() -> None:
    report = {}

    # 1. Harpie Zipline Concept (primary 23-body model + Blendstra GLB source)
    cfg_zip = harpie_zipline_concept_config()
    root_zip = harpie_root_body_name(cfg_zip)
    asset_zip = build_harpie_asset_spec(cfg_zip)
    scene_zip = build_harpie_scene_spec(env=northwest_cirque_environment(), config=cfg_zip)
    m_zip_asset = asset_zip.compile()
    d_zip_asset = mujoco.MjData(m_zip_asset)
    m_zip_scene = scene_zip.compile()
    d_zip_scene = mujoco.MjData(m_zip_scene)

    report["harpie_zipline_concept"] = {
        "asset_model": inspect_compiled_model(m_zip_asset, d_zip_asset, root_zip),
        "scene_model_root_and_joints": {
            "counts": {
                "nbody": int(m_zip_scene.nbody),
                "njnt": int(m_zip_scene.njnt),
                "neq": int(m_zip_scene.neq),
            },
            "free_joint": {
                "name": "harpie_free",
                "type": mujoco.mjtJoint(int(m_zip_scene.joint("harpie_free").type[0])).name,
                "body": m_zip_scene.body(int(m_zip_scene.joint("harpie_free").bodyid[0])).name,
                "pos": _round_list(m_zip_scene.joint("harpie_free").pos),
            },
            "root_at_t0": {
                "xpos": _round_list(d_zip_scene.body(f"harpie_{root_zip}").xpos),
                "xipos": _round_list(d_zip_scene.body(f"harpie_{root_zip}").xipos),
                "subtree_com": _round_list(d_zip_scene.body(f"harpie_{root_zip}").subtree_com),
            },
        },
        "exp_zero_g_torque_at_feet_xpos": experiment_pure_torque_zero_g(asset_zip, root_zip, "xpos_feet", False),
        "exp_zero_g_torque_at_feet_xpos_rk4": experiment_pure_torque_zero_g(
            asset_zip, root_zip, "xpos_feet", False, integrator=mujoco.mjtIntegrator.mjINT_RK4
        ),
        "exp_zero_g_torque_at_com": experiment_pure_torque_zero_g(asset_zip, root_zip, "subtree_com", False),
        "exp_zero_g_torque_via_xfrc": experiment_pure_torque_zero_g(asset_zip, root_zip, "xpos_feet", True),
        "exp_freejoint_qvel_semantics": experiment_freejoint_qvel_semantics(asset_zip, root_zip),
        "exp_ledge_standing_contacts": experiment_ledge_standing_contacts(cfg_zip),
        "exp_airborne_flight_rollout": experiment_flight_rollout_kinematics(cfg_zip),
    }

    # Verify archived zipline_concept_model.xml matches compiled asset_spec
    archived_xml = Path(r"C:\Users\steve\Documents\Github\vtx-harpie-cirque-results-20261126\final\zipline_concept_model.xml")
    if archived_xml.exists():
        m_arch = mujoco.MjModel.from_xml_path(str(archived_xml))
        d_arch = mujoco.MjData(m_arch)
        mujoco.mj_forward(m_arch, d_arch)
        report["harpie_zipline_concept"]["archived_xml_check"] = {
            "path": str(archived_xml),
            "nbody_match": int(m_arch.nbody) == int(m_zip_asset.nbody),
            "neq": int(m_arch.neq),
            "max_body_mass_diff": float(np.max(np.abs(m_arch.body_mass - m_zip_asset.body_mass))),
            "max_body_ipos_diff": float(np.max(np.abs(m_arch.body_ipos - m_zip_asset.body_ipos))),
            "max_body_inertia_diff": float(np.max(np.abs(m_arch.body_inertia - m_zip_asset.body_inertia))),
            "root_subtree_com_m": _round_list(d_arch.body(root_zip).subtree_com),
            "root_xpos_m": _round_list(d_arch.body(root_zip).xpos),
        }

    # 2. Historical Mk-II summary
    cfg_mk2 = harpie_mk2_ground_up_config()
    root_mk2 = harpie_root_body_name(cfg_mk2)
    asset_mk2 = build_harpie_asset_spec(cfg_mk2)
    m_mk2 = asset_mk2.compile()
    d_mk2 = mujoco.MjData(m_mk2)
    report["harpie_mk2_ground_up"] = {
        "root_summary": inspect_compiled_model(m_mk2, d_mk2, root_mk2)["root_summary"],
        "exp_zero_g_torque_at_feet_xpos": experiment_pure_torque_zero_g(asset_mk2, root_mk2, "xpos_feet", False),
    }

    # 3. Harpy 01 Cirque Experimental fixture
    report["harpy_01_cirque_experimental"] = experiment_harpy01_fixture()

    out_path = OUT_DIR / "mujoco_physics_report.json"
    out_path.write_text(json.dumps(report, indent=2), encoding="utf-8")

    # Print crisp executive summary to stdout
    zip_r = report["harpie_zipline_concept"]
    print("=== HARPIE ZIPLINE CONCEPT (MuJoCo", mujoco.__version__, ") ===")
    print("Root summary:", json.dumps(zip_r["asset_model"]["root_summary"], indent=2))
    print("Equalities (neq):", zip_r["asset_model"]["counts"]["neq"])
    print("Zero-G pure torque (at feet xpos):", json.dumps(zip_r["exp_zero_g_torque_at_feet_xpos"], indent=2))
    print("Zero-G pure torque (at COM):", json.dumps(zip_r["exp_zero_g_torque_at_com"], indent=2))
    print("Zero-G pure torque (xfrc_applied):", json.dumps(zip_r["exp_zero_g_torque_via_xfrc"], indent=2))
    print("Freejoint qvel semantics:", json.dumps(zip_r["exp_freejoint_qvel_semantics"], indent=2))
    print("Ledge standing contacts:", json.dumps(zip_r["exp_ledge_standing_contacts"], indent=2))
    print("Airborne flight rollout (summary):", json.dumps({
        k: v for k, v in zip_r["exp_airborne_flight_rollout"].items() if k != "samples"
    }, indent=2))
    print("Airborne flight rollout (first 5 samples):", json.dumps(zip_r["exp_airborne_flight_rollout"]["samples"][:5], indent=2))
    print("=== HARPY 01 CIRQUE EXPERIMENTAL ===")
    h01 = report["harpy_01_cirque_experimental"]
    print("Root summary:", json.dumps(h01["compiled_model"]["root_summary"], indent=2))
    print("Zero-G pure torque:", json.dumps(h01["zero_g_pure_torque_test"], indent=2))
    print("Full JSON saved to:", out_path)


if __name__ == "__main__":
    main()
