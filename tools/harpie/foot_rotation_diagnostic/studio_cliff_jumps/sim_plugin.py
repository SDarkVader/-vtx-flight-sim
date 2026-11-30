"""33-DOF Full-Physics Articulated Harpie Cliff-Jump & Wingsuit Accommodation Simulator.

Iteratively extends the isolated Studio MjSpec (keeping `src/harpie_study` untouched and
conserving exact 113.000 kg 14-segment anthropometric mass distribution) with:
  1. Multi-axis anatomical joints (33 internal DOFs total):
     - 3-DOF Neck (pitch, yaw, roll)
     - 3-DOF Shoulders (pitch, abduct, axial rotation) + Elbow flex + 2-DOF Wrists (pitch, roll)
     - 3-DOF Hips (pitch, abduct/straddle, axial rotation) + Knee flex + 2-DOF Ankles (pitch, roll)
     - 2-DOF Compliant Aeroelastic Wing Root Mounts (dihedral bending + sweep accommodation)
     - 2x Actuated Elevons + 2x 2-Axis Gimbaled Dorsal TVC Nozzles
  2. Direct per-limb aerodynamic drag & crossflow lift forces applied via `mj_applyFT` onto
     each articulated human body segment (arms, forearms, hands, thighs, shanks, feet, head)
     so the pilot's limbs physically bow, trail, and exert real roll/yaw/pitch moments on the
     aircraft when extended or asymmetrically flared into the slipstream.
  3. Compliant human muscle PD actuators + wingsuit dihedral/sweep accommodation that visibly
     flex under 2-3 g pullout loads and arm/body movement.
  4. Five distinct 500 m cliff jump scenarios with automatic COM-tracking camera.
"""

from __future__ import annotations

import math
from pathlib import Path
import sys
import time

import messages as user_messages
import mujoco
from mujoco.studio import messages
from mujoco.studio import plugin
import numpy as np

_REPO_SRC = Path(__file__).resolve().parents[4] / 'src'
if str(_REPO_SRC) not in sys.path:
  sys.path.insert(0, str(_REPO_SRC))

from harpie_study.aerodynamics import (
    compute_aero_panel_force,
    compute_fuselage_body_forces_and_munk,
    compute_winglet_force,
    effective_body_fineness_ratio,
    finite_swept_wing_cl_alpha,
    flight_triad_from_body_xmat,
    lamb_apparent_mass_factors,
    munk_pitching_moment_nm,
)
from harpie_study.anthropometry import POSTURE_LIBRARY_RAD, REST_JOINT_CENTERS_BODY_M, compute_assembly_cg_and_cb
from harpie_study.components import harpie_zipline_concept_config, wing_trapezoid_strips
from harpie_study.environment import GRAVITY_M_S2, isa_atmosphere
from harpie_study.flight_controller import HarpieFlightController
from harpie_study.propulsion import HarpiePropulsionSystem
from harpie_study.spec_builder import build_harpie_asset_spec, harpie_root_body_name

CLIFF_TOP_Z = 500.0


def _mh60_reflex_section(n_pts: int = 14) -> tuple[np.ndarray, np.ndarray]:
  beta = np.linspace(0.0, math.pi, n_pts)
  s = 0.5 * (1.0 - np.cos(beta))
  t = 0.105
  yt = 5.0 * t * (
      0.2969 * np.sqrt(np.maximum(s, 0.0))
      - 0.1260 * s
      - 0.3516 * (s ** 2)
      + 0.2843 * (s ** 3)
      - 0.1015 * (s ** 4)
  )
  yc = 0.024 * np.sin(math.pi * s) * (1.0 - 0.85 * s) - 0.008 * (s ** 2) * (1.0 - s) * 4.0
  x_upper = -(yc + yt)
  x_lower = -(yc - yt)
  return np.concatenate([s[::-1], s[1:-1]]), np.concatenate([x_upper[::-1], x_lower[1:-1]])


def _build_swept_airfoil_wing_mesh(cfg, sign: float, wing_com: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
  half_span = 0.5 * cfg.wing_span_m
  tan_le = math.tan(math.radians(cfg.wing_le_sweep_deg))
  c_r, c_t = cfg.wing_root_chord_m, cfg.wing_tip_chord_m
  y_in_el = wing_trapezoid_strips(cfg)['elevon']['y_in_m']
  s_loop, x_loop = _mh60_reflex_section(14)
  n_ring = len(s_loop)

  y_stations = [
      (0.0, False), (0.22, False), (0.45, False), (0.68, False), (y_in_el - 0.002, False),
      (y_in_el, True), (1.15, True), (1.38, True), (1.60, True), (half_span, True),
  ]
  rings = []
  for y_abs, is_trimmed in y_stations:
    c_full = c_r + (y_abs / half_span) * (c_t - c_r)
    c_used = c_full * (1.0 - cfg.elevon_area_fraction) if is_trimmed else c_full
    z_le = cfg.wing_root_le_z_body_m - y_abs * tan_le
    ring = np.zeros((n_ring, 3), dtype=np.float32)
    ring[:, 0] = (x_loop * c_full).astype(np.float32)
    ring[:, 1] = float(sign * y_abs - wing_com[1])
    ring[:, 2] = (z_le - s_loop * c_used - wing_com[2]).astype(np.float32)
    rings.append(ring)

  verts = np.vstack(rings)
  faces = []
  n_st = len(rings)
  for st in range(n_st - 1):
    b0, b1 = st * n_ring, (st + 1) * n_ring
    for j in range(n_ring):
      jn = (j + 1) % n_ring
      if sign > 0:
        faces.append([b0 + j, b1 + j, b1 + jn])
        faces.append([b0 + j, b1 + jn, b0 + jn])
      else:
        faces.append([b0 + j, b1 + jn, b1 + j])
        faces.append([b0 + j, b0 + jn, b1 + jn])
  rc = verts[:n_ring].mean(axis=0, keepdims=True)
  tc = verts[(n_st - 1) * n_ring:].mean(axis=0, keepdims=True)
  ir, it = len(verts), len(verts) + 1
  verts = np.vstack([verts, rc, tc])
  for j in range(n_ring):
    jn = (j + 1) % n_ring
    if sign > 0:
      faces.append([ir, jn, j])
      faces.append([it, (n_st - 1) * n_ring + j, (n_st - 1) * n_ring + jn])
    else:
      faces.append([ir, j, jn])
      faces.append([it, (n_st - 1) * n_ring + jn, (n_st - 1) * n_ring + j])
  return verts.astype(np.float32), np.asarray(faces, dtype=np.int32)


def _build_elevon_airfoil_mesh(cfg, sign: float) -> tuple[np.ndarray, np.ndarray]:
  half_span = 0.5 * cfg.wing_span_m
  tan_le = math.tan(math.radians(cfg.wing_le_sweep_deg))
  c_r, c_t = cfg.wing_root_chord_m, cfg.wing_tip_chord_m
  sweep_te_rad = math.atan(tan_le - (c_r - c_t) / half_span)
  el = wing_trapezoid_strips(cfg)['elevon']
  half_b = 0.5 * el['span_m'] / max(math.cos(sweep_te_rad), 0.5)
  chord = el['chord_m']
  ps = np.array([0.0, 0.12, 0.35, 0.70, 1.0, 0.70, 0.35, 0.12], dtype=np.float32)
  px = np.array([0.0, -0.020, -0.017, -0.008, 0.0, 0.007, 0.015, 0.018], dtype=np.float32)
  n_ring = len(ps)
  rings = []
  for y_loc, sc in ((-half_b, 1.18 if sign > 0 else 0.78), (half_b, 0.78 if sign > 0 else 1.18)):
    ring = np.zeros((n_ring, 3), dtype=np.float32)
    ring[:, 0] = px * sc
    ring[:, 1] = float(y_loc)
    ring[:, 2] = -ps * chord * sc
    rings.append(ring)
  verts = np.vstack(rings)
  faces = []
  for j in range(n_ring):
    jn = (j + 1) % n_ring
    faces.append([j, n_ring + j, n_ring + jn])
    faces.append([j, n_ring + jn, jn])
  c0, c1 = verts[:n_ring].mean(axis=0, keepdims=True), verts[n_ring:].mean(axis=0, keepdims=True)
  i0, i1 = len(verts), len(verts) + 1
  verts = np.vstack([verts, c0, c1])
  for j in range(n_ring):
    jn = (j + 1) % n_ring
    faces.append([i0, jn, j])
    faces.append([i1, n_ring + j, n_ring + jn])
  return verts.astype(np.float32), np.asarray(faces, dtype=np.int32)


def _add_servo(spec: mujoco.MjSpec, name: str, jnt: str, kp: float, kv: float, lim_nm: float, lo: float, hi: float) -> None:
  act = spec.add_actuator(name=name, target=jnt, trntype=mujoco.mjtTrn.mjTRN_JOINT)
  act.set_to_position(kp=kp, kv=kv)
  act.forcelimited = True
  act.forcerange = [-lim_nm, lim_nm]
  act.ctrllimited = True
  act.ctrlrange = [lo, hi]


def _upgrade_to_33dof_biomechanics_and_wingsuit(asset_spec: mujoco.MjSpec, cfg, cambered_wings: bool) -> None:
  """Add complex multi-axis human joints, aeroelastic wing mounts & cohesive articulated visuals.

  Preserves exact 113.000 kg mass and all `body_ipos` / `body_inertia` tensors from `spec_builder.py`.
  """
  vis_cls = asset_spec.find_default('visual')
  asset_spec.add_material(name='wingsuit_membrane', rgba=[0.18, 0.25, 0.30, 0.88], roughness=0.65, metallic=0.10)

  # ---- 1. 3-DOF NECK (add yaw + roll alongside existing neck_pitch) ----
  head_body = asset_spec.body('head_neck')
  head_body.add_joint(
      name='neck_yaw', type=mujoco.mjtJoint.mjJNT_HINGE, axis=[0.0, 0.0, 1.0],
      range=[math.radians(-55.0), math.radians(55.0)], damping=[1.5, 0.0, 0.0], armature=0.015,
  )
  head_body.add_joint(
      name='neck_roll', type=mujoco.mjtJoint.mjJNT_HINGE, axis=[1.0, 0.0, 0.0],
      range=[math.radians(-30.0), math.radians(30.0)], damping=[1.5, 0.0, 0.0], armature=0.015,
  )
  _add_servo(asset_spec, 'act_neck_yaw', 'neck_yaw', 38.0, 5.0, 22.0, math.radians(-55.0), math.radians(55.0))
  _add_servo(asset_spec, 'act_neck_roll', 'neck_roll', 38.0, 5.0, 22.0, math.radians(-30.0), math.radians(30.0))

  # ---- 2. 3-DOF SHOULDERS + 2-DOF WRISTS + 3-DOF HIPS + 2-DOF ANKLES + ARTICULATED WINGSUIT MEMBRANES ----
  for side_name, s, sign in (('left', 'l', 1.0), ('right', 'r', -1.0)):
    # 3rd shoulder DOF: axial rotation along humerus + wider abduction envelope for full wingsuit arm extension!
    sh_abd = asset_spec.joint(f'shoulder_abduct_{s}')
    if sh_abd is not None:
      sh_abd.range = [math.radians(-20.0), math.radians(105.0)]
    act_abd = asset_spec.actuator(f'act_shoulder_abduct_{s}')
    if act_abd is not None:
      act_abd.ctrlrange = [math.radians(-20.0), math.radians(105.0)]

    ua_body = asset_spec.body(f'upper_arm_{s}')
    ua_body.add_joint(
        name=f'shoulder_rot_{s}', type=mujoco.mjtJoint.mjJNT_HINGE, axis=[0.0, 0.0, sign],
        range=[math.radians(-65.0), math.radians(65.0)], damping=[2.0, 0.0, 0.0], armature=0.02,
    )
    _add_servo(asset_spec, f'act_shoulder_rot_{s}', f'shoulder_rot_{s}', 45.0, 6.0, 35.0, math.radians(-65.0), math.radians(65.0))

    # Visual wingsuit arm-wing gusset membrane riding directly on upper_arm & forearm!
    p_sh = np.array(REST_JOINT_CENTERS_BODY_M[f'upperarm_{s}'])
    p_el = np.array(REST_JOINT_CENTERS_BODY_M[f'lowerarm_{s}'])
    el_rel = p_el - p_sh
    ua_body.add_geom(
        vis_cls, name=f'wingsuit_arm_web_{s}_vis',
        type=mujoco.mjtGeom.mjGEOM_BOX,
        pos=[float(0.5 * el_rel[0] - 0.04), float(0.45 * el_rel[1]), float(0.55 * el_rel[2] - 0.06)],
        size=[0.012, 0.095, 0.14], material='wingsuit_membrane',
    )

    # 2-DOF Wrist on hand_{l,r} (pitch + roll for control-grip interaction!)
    ha_body = asset_spec.body(f'hand_{s}')
    ha_body.add_joint(
        name=f'wrist_pitch_{s}', type=mujoco.mjtJoint.mjJNT_HINGE, axis=[0.0, 1.0, 0.0],
        range=[math.radians(-55.0), math.radians(55.0)], damping=[0.8, 0.0, 0.0], armature=0.008,
    )
    ha_body.add_joint(
        name=f'wrist_roll_{s}', type=mujoco.mjtJoint.mjJNT_HINGE, axis=[0.0, 0.0, sign],
        range=[math.radians(-45.0), math.radians(45.0)], damping=[0.8, 0.0, 0.0], armature=0.008,
    )
    _add_servo(asset_spec, f'act_wrist_pitch_{s}', f'wrist_pitch_{s}', 20.0, 2.5, 14.0, math.radians(-55.0), math.radians(55.0))
    _add_servo(asset_spec, f'act_wrist_roll_{s}', f'wrist_roll_{s}', 20.0, 2.5, 14.0, math.radians(-45.0), math.radians(45.0))

    # 3-DOF Hip: add hip_abduct (spread-eagle straddle!) + hip_rot (axial thigh rotation)
    th_body = asset_spec.body(f'thigh_{s}')
    th_body.add_joint(
        name=f'hip_abduct_{s}', type=mujoco.mjtJoint.mjJNT_HINGE, axis=[sign, 0.0, 0.0],
        range=[math.radians(-12.0), math.radians(42.0)], damping=[5.0, 0.0, 0.0], armature=0.04,
    )
    th_body.add_joint(
        name=f'hip_rot_{s}', type=mujoco.mjtJoint.mjJNT_HINGE, axis=[0.0, 0.0, sign],
        range=[math.radians(-35.0), math.radians(35.0)], damping=[3.5, 0.0, 0.0], armature=0.03,
    )
    _add_servo(asset_spec, f'act_hip_abduct_{s}', f'hip_abduct_{s}', 220.0, 28.0, 120.0, math.radians(-12.0), math.radians(42.0))
    _add_servo(asset_spec, f'act_hip_rot_{s}', f'hip_rot_{s}', 140.0, 18.0, 80.0, math.radians(-35.0), math.radians(35.0))

    # 2-DOF Ankle: add ankle_roll (inversion/eversion)
    ft_body = asset_spec.body(f'foot_{s}')
    ft_body.add_joint(
        name=f'ankle_roll_{s}', type=mujoco.mjtJoint.mjJNT_HINGE, axis=[sign, 0.0, 0.0],
        range=[math.radians(-22.0), math.radians(22.0)], damping=[1.5, 0.0, 0.0], armature=0.015,
    )
    _add_servo(asset_spec, f'act_ankle_roll_{s}', f'ankle_roll_{s}', 65.0, 8.0, 45.0, math.radians(-22.0), math.radians(22.0))

    # Replace rigid torso-bolted visual leg booms/skids with articulated thigh/shank exo struts & wingsuit leg gusset!
    for old_name in (f'exo_leg_boom_{side_name}_vis', f'exo_skid_rail_{side_name}_vis'):
      g = asset_spec.geom(old_name)
      if g is not None:
        asset_spec.delete(g)
    p_hip = np.array(REST_JOINT_CENTERS_BODY_M[f'thigh_{s}'])
    p_kn = np.array(REST_JOINT_CENTERS_BODY_M[f'calf_{s}'])
    p_an = np.array(REST_JOINT_CENTERS_BODY_M[f'foot_{s}'])
    kn_rel, an_rel = p_kn - p_hip, p_an - p_kn
    th_body.add_geom(
        vis_cls, name=f'exo_thigh_strut_{s}_vis', type=mujoco.mjtGeom.mjGEOM_CAPSULE,
        fromto=[-0.06, sign * 0.088, 0.0, float(kn_rel[0] - 0.05), float(kn_rel[1] + sign * 0.078), float(kn_rel[2])],
        size=[0.015, 0.0, 0.0], material='ti64_hardware',
    )
    th_body.add_geom(
        vis_cls, name=f'wingsuit_leg_web_{s}_vis', type=mujoco.mjtGeom.mjGEOM_BOX,
        pos=[float(0.5 * kn_rel[0] - 0.02), float(0.5 * kn_rel[1] - sign * 0.055), float(0.5 * kn_rel[2])],
        size=[0.014, 0.055, 0.19], material='wingsuit_membrane',
    )
    sh_body = asset_spec.body(f'shank_{s}')
    sh_body.add_geom(
        vis_cls, name=f'exo_knee_clevis_{s}_vis', type=mujoco.mjtGeom.mjGEOM_SPHERE,
        pos=[-0.04, sign * 0.078, 0.0], size=[0.028, 0.0, 0.0], material='aerospace_amber',
    )
    sh_body.add_geom(
        vis_cls, name=f'exo_shank_strut_{s}_vis', type=mujoco.mjtGeom.mjGEOM_CAPSULE,
        fromto=[-0.04, sign * 0.078, 0.0, float(an_rel[0] - 0.03), float(an_rel[1] + sign * 0.068), float(an_rel[2])],
        size=[0.014, 0.0, 0.0], material='ti64_hardware',
    )

  # ---- 3. 2-DOF COMPLIANT AEROELASTIC WING-ROOT MOUNTS (Dihedral Lift Flex + Sweep Accommodation) ----
  # Placed at the dorsal spine wing root (y = +-0.18 m in torso frame) so real lift bends wings upward (-X_B = +e_U)
  # AND subtle sweep accommodates arm extension & asymmetric shoulder motion!
  for side_name, sign in (('left', 1.0), ('right', -1.0)):
    wing_body = asset_spec.body(f'wing_{side_name}')
    wing_com = np.array([cfg.wing_dorsal_x_body_m, sign * cfg.y_mac_m, cfg.wing_ac_z_body_m - 0.04])
    root_hinge_local = [0.0, float(sign * 0.18 - wing_com[1]), float(1.15 - wing_com[2])]

    # Dihedral flex about +Z_B (for left +Y wing, negative rotation about +Z_B bends tip toward -X_B = dorsal UP!)
    # So axis = [0, 0, -sign] gives POSITIVE dihedral_flex_angle = upward aerodynamic wing bending on BOTH sides!
    wing_body.add_joint(
        name=f'wing_dihedral_flex_{side_name}',
        type=mujoco.mjtJoint.mjJNT_HINGE,
        pos=root_hinge_local,
        axis=[0.0, 0.0, -sign],
        range=[math.radians(-6.0), math.radians(16.0)],
        stiffness=2800.0,     # Realistic carbon spar elastic bending compliance (~7-10 deg at 2.8g pullout!)
        damping=[75.0, 0.0, 0.0],
        armature=0.08,
    )
    # Sweep accommodation about +X_B (allows wing root to sweep +/- 6 deg to accommodate arm extension & flare!)
    wing_body.add_joint(
        name=f'wing_sweep_flex_{side_name}',
        type=mujoco.mjtJoint.mjJNT_HINGE,
        pos=root_hinge_local,
        axis=[sign, 0.0, 0.0],
        range=[math.radians(-8.0), math.radians(10.0)],
        stiffness=1800.0,
        damping=[55.0, 0.0, 0.0],
        armature=0.05,
    )
    # Light active compliance actuator on sweep so pilot shoulder/arm extension gently sweeps/accommodates the wing!
    _add_servo(
        asset_spec, f'act_wing_sweep_{side_name}', f'wing_sweep_flex_{side_name}',
        kp=650.0, kv=45.0, lim_nm=320.0, lo=math.radians(-8.0), hi=math.radians(10.0),
    )

    if cambered_wings:
      for tag in ('b0', 'b1', 'b2', 'b3', 'spar'):
        g = asset_spec.geom(f'wing_{side_name}_{tag}_vis')
        if g is not None:
          asset_spec.delete(g)
      w_verts, w_faces = _build_swept_airfoil_wing_mesh(cfg, sign, wing_com)
      w_mesh = asset_spec.add_mesh(name=f'mh60_wing_{side_name}_mesh', uservert=w_verts.flatten(), userface=w_faces.flatten())
      w_mesh.inertia = mujoco.mjtMeshInertia.mjMESH_INERTIA_SHELL
      wing_body.add_geom(
          vis_cls, name=f'wing_{side_name}_mh60_vis',
          type=mujoco.mjtGeom.mjGEOM_MESH, meshname=w_mesh.name, material='im7_wing_shell',
      )

      el_body = asset_spec.body(f'elevon_{side_name}')
      el_old = asset_spec.geom(f'elevon_{side_name}_vis')
      if el_old is not None:
        asset_spec.delete(el_old)
      e_verts, e_faces = _build_elevon_airfoil_mesh(cfg, sign)
      e_mesh = asset_spec.add_mesh(name=f'mh60_elevon_{side_name}_mesh', uservert=e_verts.flatten(), userface=e_faces.flatten())
      e_mesh.inertia = mujoco.mjtMeshInertia.mjMESH_INERTIA_SHELL
      el_body.add_geom(
          vis_cls, name=f'elevon_{side_name}_mh60_vis',
          type=mujoco.mjtGeom.mjGEOM_MESH, meshname=e_mesh.name, material='aerospace_amber',
      )


# Per-limb aerodynamic projected areas (m^2) for direct wind forces on the human body segments!
_LIMB_AERO_TABLE: tuple[tuple[str, float, float], ...] = (
    # (body_name_suffix, drag_area_cda_m2, crossflow_lift_area_m2)
    ('head_neck', 0.028, 0.014),
    ('upper_arm_l', 0.048, 0.042),   # Includes wingsuit arm-wing gusset membrane!
    ('forearm_l', 0.036, 0.030),
    ('hand_l', 0.014, 0.012),
    ('upper_arm_r', 0.048, 0.042),
    ('forearm_r', 0.036, 0.030),
    ('hand_r', 0.014, 0.012),
    ('thigh_l', 0.068, 0.052),       # Includes wingsuit leg gusset!
    ('shank_l', 0.044, 0.028),
    ('foot_l', 0.026, 0.018),
    ('thigh_r', 0.068, 0.052),
    ('shank_r', 0.044, 0.028),
    ('foot_r', 0.026, 0.018),
)


class SimPlugin(plugin.SimPlugin):
  """33-DOF high-altitude Harpie cliff-jump simulator with per-limb aero & wingsuit flex."""

  jump_type: str = 'running_base_jump'
  arm_extension: float = 0.55
  arm_asymmetry: float = 0.0
  leg_straddle: float = 0.35
  muscle_compliance: float = 0.55
  use_cambered_aerofoils: bool = True
  auto_loop_s: float = 16.0

  root_body_name: str = 'harpie_harpie_zipline_concept'
  free_joint_name: str = 'harpie_free'

  cfg = None
  propulsion: HarpiePropulsionSystem | None = None
  fcs: HarpieFlightController | None = None
  cl_alpha: float = 0.0
  total_displaced_vol: float = 0.0
  com_local0: np.ndarray | None = None
  _base_limb_gains: dict[str, tuple[float, float]] | None = None
  _vel_buf: np.ndarray | None = None
  _last_force_vectors: tuple[user_messages.ForceVector3D, ...] = ()
  _last_aero_n: float = 0.0
  _last_limb_aero_n: float = 0.0
  _last_thrust_n: float = 0.0
  _last_alpha_deg: float = 0.0
  _last_airspeed: float = 0.0
  _last_phase: str = 'exit_and_dive'
  _last_ixx: float = 0.0
  _last_iyy: float = 0.0
  _last_izz: float = 0.0
  _last_ixz: float = 0.0
  _last_eff_len_m: float = 1.75
  _last_munk_k_diff: float = 0.0
  _last_munk_pitch_nm: float = 0.0
  _last_munk_yaw_nm: float = 0.0
  _step_t0_ns: int = 0
  _step_us_ema: float = 200.0
  _step_count: int = 0

  def build_spec(self) -> mujoco.MjSpec:
    cfg = harpie_zipline_concept_config()
    self.cfg = cfg
    root_name = harpie_root_body_name(cfg)
    self.root_body_name = f'harpie_{root_name}'
    self.free_joint_name = 'harpie_free'

    spec = mujoco.MjSpec()
    spec.modelname = f'harpie_33dof_{self.jump_type}'
    spec.compiler.degree = False
    spec.compiler.autolimits = True
    spec.compiler.inertiafromgeom = mujoco.mjtInertiaFromGeom.mjINERTIAFROMGEOM_FALSE
    spec.compiler.balanceinertia = True

    spec.option.timestep = 0.0025
    spec.option.integrator = mujoco.mjtIntegrator.mjINT_IMPLICITFAST
    spec.option.cone = mujoco.mjtCone.mjCONE_ELLIPTIC
    spec.option.impratio = 10.0
    spec.option.gravity = [0.0, 0.0, -GRAVITY_M_S2]

    spec.visual.headlight.diffuse = [0.70, 0.70, 0.72]
    spec.visual.headlight.ambient = [0.38, 0.40, 0.43]
    spec.visual.headlight.specular = [0.22, 0.22, 0.24]
    spec.visual.rgba.haze = [0.16, 0.26, 0.36, 1.0]
    spec.visual.map.zfar = 4000.0

    spec.add_texture(
        type=mujoco.mjtTexture.mjTEXTURE_SKYBOX,
        builtin=mujoco.mjtBuiltin.mjBUILTIN_GRADIENT,
        rgb1=[0.28, 0.50, 0.76],
        rgb2=[0.07, 0.12, 0.20],
        width=512,
        height=3072,
    )
    spec.add_texture(
        name='valley_grid',
        type=mujoco.mjtTexture.mjTEXTURE_2D,
        builtin=mujoco.mjtBuiltin.mjBUILTIN_CHECKER,
        mark=mujoco.mjtMark.mjMARK_EDGE,
        rgb1=[0.20, 0.28, 0.24],
        rgb2=[0.16, 0.23, 0.19],
        markrgb=[0.42, 0.52, 0.48],
        width=300,
        height=300,
    )
    valley_mat = spec.add_material(name='valley_mat', texrepeat=[180, 180], texuniform=True, reflectance=0.05)
    valley_mat.textures[mujoco.mjtTextureRole.mjTEXROLE_RGB] = 'valley_grid'
    spec.add_material(name='cliff_rock', rgba=[0.36, 0.39, 0.42, 1.0], roughness=0.90, metallic=0.02)
    spec.add_material(name='cliff_band', rgba=[0.52, 0.56, 0.58, 1.0], roughness=0.80, metallic=0.05)
    spec.add_material(name='launch_lip', rgba=[0.95, 0.58, 0.14, 1.0], roughness=0.45, metallic=0.15)
    spec.add_material(name='altitude_ring', rgba=[0.18, 0.80, 0.85, 0.35], roughness=0.35, metallic=0.10)

    spec.worldbody.add_light(
        pos=[120.0, -90.0, CLIFF_TOP_Z + 350.0],
        dir=[-0.35, 0.25, -0.90],
        type=mujoco.mjtLightType.mjLIGHT_DIRECTIONAL,
    )
    spec.worldbody.add_geom(
        name='valley_floor', type=mujoco.mjtGeom.mjGEOM_PLANE,
        pos=[0.0, 0.0, 0.0], size=[0.0, 0.0, 10.0],
        contype=1, conaffinity=2, material='valley_mat',
    )
    spec.worldbody.add_geom(
        name='launch_cliff_massif', type=mujoco.mjtGeom.mjGEOM_BOX,
        pos=[-22.0, 0.0, 0.5 * CLIFF_TOP_Z], size=[20.0, 28.0, 0.5 * CLIFF_TOP_Z],
        contype=1, conaffinity=2, material='cliff_rock',
    )
    spec.worldbody.add_geom(
        name='launch_ledge_lip', type=mujoco.mjtGeom.mjGEOM_BOX,
        pos=[-2.2, 0.0, CLIFF_TOP_Z - 0.15], size=[0.35, 10.0, 0.16],
        contype=0, conaffinity=0, material='launch_lip',
    )
    for z_mark in range(50, int(CLIFF_TOP_Z), 25):
      spec.worldbody.add_geom(
          name=f'cliff_band_{z_mark}', type=mujoco.mjtGeom.mjGEOM_BOX,
          pos=[-1.95, 0.0, float(z_mark)], size=[0.12, 26.0, 0.45],
          contype=0, conaffinity=0,
          material='cliff_band' if (z_mark % 50 == 0) else 'launch_lip',
      )
    for x_gate in (40.0, 90.0, 150.0, 220.0, 300.0, 400.0):
      for side_tag, y_pos in (('l', 32.0), ('r', -32.0)):
        spec.worldbody.add_geom(
            name=f'downrange_pylon_{side_tag}_{int(x_gate)}',
            type=mujoco.mjtGeom.mjGEOM_CYLINDER,
            pos=[x_gate, y_pos, 180.0], size=[0.8, 180.0, 0.0],
            contype=0, conaffinity=0, material='altitude_ring',
        )

    asset_spec = build_harpie_asset_spec(cfg)
    _upgrade_to_33dof_biomechanics_and_wingsuit(asset_spec, cfg, self.use_cambered_aerofoils)

    root_body = asset_spec.worldbody.first_body()
    root_body.add_freejoint(name='free')
    root_body.add_camera(
        name='chase_com',
        mode=mujoco.mjtCamLight.mjCAMLIGHT_TRACKCOM,
        pos=[-2.8, -3.6, 2.2],
        xyaxes=[0.79, -0.61, 0.0, 0.24, 0.31, 0.92],
    )

    spawn_frame = spec.worldbody.add_frame(pos=[0.5, 0.0, CLIFF_TOP_Z + 0.05], quat=[1.0, 0.0, 0.0, 0.0])
    spec.attach(asset_spec, frame=spawn_frame, prefix='harpie_')
    return spec

  def _apply_muscle_compliance(self, model: mujoco.MjModel) -> None:
    """Scale human limb PD gains so limbs physically yield to aerodynamic & G-load forces!"""
    if self._base_limb_gains is None:
      self._base_limb_gains = {}
      for i in range(model.nu):
        aname = model.actuator(i).name
        if any(k in aname for k in ('neck', 'shoulder', 'elbow', 'wrist', 'hip', 'knee', 'ankle')):
          kp0 = float(model.actuator_gainprm[i, 0])
          kv0 = float(-model.actuator_biasprm[i, 2])
          self._base_limb_gains[aname] = (kp0, kv0)
    # compliance=0 -> 1.0x athletic stiffness; compliance=1 -> 0.18x relaxed (visible wind bow & G-lag!)
    scale_kp = 1.0 - 0.82 * float(np.clip(self.muscle_compliance, 0.0, 1.0))
    scale_kv = math.sqrt(scale_kp)
    for aname, (kp0, kv0) in self._base_limb_gains.items():
      aid = model.actuator(aname).id
      # In MuJoCo position actuator: gainprm[0] = kp, biasprm[1] = -kp, biasprm[2] = -kv
      # Lower base hip/knee stiffness from rigid 1400 down to realistic human tone (~280 Nm/rad max)
      base_kp = min(kp0, 280.0)
      base_kv = min(kv0, 32.0)
      kp_eff = base_kp * scale_kp
      kv_eff = base_kv * scale_kv
      model.actuator_gainprm[aid, 0] = kp_eff
      model.actuator_biasprm[aid, 1] = -kp_eff
      model.actuator_biasprm[aid, 2] = -kv_eff

  def _set_joint_posture(self, data: mujoco.MjData, posture: dict[str, float], set_qpos: bool = False) -> None:
    for jname in ('neck_pitch', 'neck_yaw', 'neck_roll'):
      val = posture.get(jname, 0.0)
      if set_qpos:
        data.joint(f'harpie_{jname}').qpos[0] = val
      data.actuator(f'harpie_act_{jname}').ctrl[0] = val
    for s in ('l', 'r'):
      for jbase in (
          'shoulder_pitch', 'shoulder_abduct', 'shoulder_rot', 'elbow_flex',
          'wrist_pitch', 'wrist_roll', 'hip_pitch', 'hip_abduct', 'hip_rot',
          'knee_pitch', 'ankle_pitch', 'ankle_roll',
      ):
        val = posture.get(f'{jbase}_{s}', posture.get(jbase, 0.0))
        if set_qpos:
          data.joint(f'harpie_{jbase}_{s}').qpos[0] = val
        data.actuator(f'harpie_act_{jbase}_{s}').ctrl[0] = val

  def _init_jump(self, model: mujoco.MjModel, data: mujoco.MjData) -> None:
    cfg = self.cfg
    self.propulsion = HarpiePropulsionSystem(cfg, flight_idle_staged=True)
    self.fcs = HarpieFlightController(cfg)
    self.fcs.launch_heading_rad = 0.0
    self.fcs.phase = 'exit_and_dive'
    self.cl_alpha = finite_swept_wing_cl_alpha(cfg)
    cb = compute_assembly_cg_and_cb(cfg, fuel_kg=self.propulsion.fuel_kg)
    self.total_displaced_vol = float(cb['total_displaced_volume_m3'])
    self._base_limb_gains = None
    self._apply_muscle_compliance(model)
    self._vel_buf = np.zeros(6, dtype=float)
    self._step_count = 0

    mujoco.mj_resetData(model, data)
    qpos_free = data.joint(self.free_joint_name).qpos
    qvel_free = data.joint(self.free_joint_name).qvel

    if self.jump_type == 'running_base_jump':
      qvel_free[:] = [4.5, 0.0, 1.2, 0.0, 0.35, 0.0]
      self._set_joint_posture(data, {
          'neck_pitch': math.radians(12.0),
          'shoulder_pitch_l': math.radians(-38.0), 'shoulder_pitch_r': math.radians(15.0),
          'shoulder_abduct': math.radians(24.0),
          'elbow_flex_l': math.radians(-42.0), 'elbow_flex_r': math.radians(-18.0),
          'hip_pitch_l': math.radians(-34.0), 'hip_pitch_r': math.radians(18.0),
          'hip_abduct': math.radians(10.0),
          'knee_pitch_l': math.radians(42.0), 'knee_pitch_r': math.radians(12.0),
          'ankle_pitch': math.radians(15.0),
      }, set_qpos=True)

    elif self.jump_type == 'standing_step_off':
      qvel_free[:] = [0.4, 0.0, 0.0, 0.0, 0.15, 0.0]
      self._set_joint_posture(data, POSTURE_LIBRARY_RAD['standing'], set_qpos=True)

    elif self.jump_type == 'tuck_dive_extension':
      a = math.radians(38.0)
      qpos_free[3:7] = [math.cos(0.5 * a), 0.0, math.sin(0.5 * a), 0.0]
      qvel_free[:] = [5.2, 0.0, -0.5, 0.0, 1.15, 0.0]
      self._set_joint_posture(data, {
          'neck_pitch': math.radians(-16.0),
          'shoulder_pitch': math.radians(-82.0), 'shoulder_abduct': math.radians(8.0),
          'elbow_flex': math.radians(-100.0),
          'hip_pitch': math.radians(-76.0), 'hip_abduct': math.radians(6.0),
          'knee_pitch': math.radians(106.0), 'ankle_pitch': math.radians(28.0),
      }, set_qpos=True)

    elif self.jump_type == 'backflip_recovery':
      omega_y = -2.35
      v_com_init = np.array([5.5, 0.0, 1.8])
      r_com_approx = np.array([-0.028, 0.0, 0.994])
      v_xpos_init = v_com_init - np.cross(np.array([0.0, omega_y, 0.0]), r_com_approx)
      qvel_free[:] = [v_xpos_init[0], v_xpos_init[1], v_xpos_init[2], 0.0, omega_y, 0.0]
      self._set_joint_posture(data, {
          'neck_pitch': math.radians(38.0),
          'shoulder_pitch': math.radians(-62.0), 'shoulder_abduct': math.radians(24.0),
          'elbow_flex': math.radians(-80.0),
          'hip_pitch': math.radians(-66.0), 'hip_abduct': math.radians(12.0),
          'knee_pitch': math.radians(94.0), 'ankle_pitch': math.radians(24.0),
      }, set_qpos=True)

    elif self.jump_type == 'crosswind_banked_exit':
      self.fcs.target_heading_rad = math.radians(32.0)
      bank = math.radians(14.0)
      qpos_free[3:7] = [math.cos(0.5 * bank), 0.0, 0.0, math.sin(0.5 * bank)]
      qvel_free[:] = [4.8, -0.8, 0.6, 0.25, 0.45, 0.0]
      self._set_joint_posture(data, {
          'neck_pitch': math.radians(18.0), 'neck_yaw': math.radians(-20.0), 'neck_roll': math.radians(12.0),
          'shoulder_pitch_l': math.radians(-28.0), 'shoulder_pitch_r': math.radians(-6.0),
          'shoulder_abduct_l': math.radians(52.0), 'shoulder_abduct_r': math.radians(18.0),
          'elbow_flex_l': math.radians(-12.0), 'elbow_flex_r': math.radians(-42.0),
          'hip_pitch_l': math.radians(-16.0), 'hip_pitch_r': math.radians(10.0),
          'hip_abduct_l': math.radians(22.0), 'hip_abduct_r': math.radians(12.0),
          'knee_pitch_l': math.radians(22.0), 'knee_pitch_r': math.radians(8.0),
          'ankle_pitch': math.radians(18.0),
      }, set_qpos=True)

    mujoco.mj_forward(model, data)
    bd = data.body(self.root_body_name)
    r_wb = bd.xmat.reshape(3, 3).copy()
    self.com_local0 = r_wb.T @ (bd.subtree_com - bd.xpos)
    self._last_phase = 'exit_and_dive'
    self._last_thrust_n = 0.0

  @messages.handler
  def on_load_model(self, event: messages.LoadModelEvent) -> bool:
    if event.path:
      return False
    spec = self.build_spec()
    self.handle.set_model(spec)
    return True

  @messages.handler
  def on_post_model(self, event: messages.PostModelEvent) -> None:
    self._init_jump(event.model, event.data)
    self._publish_telemetry(event.model, event.data)

  @messages.handler
  def on_hot_reload(self, event: messages.HotReloadEvent) -> None:
    if self in event.plugins:
      self.handle.reload()

  @messages.handler
  def on_config(self, snapshot: user_messages.JumpConfig) -> None:
    rebuild = (
        snapshot.jump_type != self.jump_type
        or snapshot.use_cambered_aerofoils != self.use_cambered_aerofoils
    )
    self.jump_type = snapshot.jump_type
    self.arm_extension = snapshot.arm_extension
    self.arm_asymmetry = snapshot.arm_asymmetry
    self.leg_straddle = snapshot.leg_straddle
    self.muscle_compliance = snapshot.muscle_compliance
    self.use_cambered_aerofoils = snapshot.use_cambered_aerofoils
    self.auto_loop_s = snapshot.auto_loop_s
    if rebuild:
      self.handle.reload()

  @messages.handler
  def on_restart(self, event: user_messages.RestartJumpEvent) -> None:
    del event
    self.handle.reload()

  def _compute_pilot_posture(
      self, t_s: float, cmd_posture: dict[str, float], roll_rad: float, alpha_rad: float, yaw_rate: float
  ) -> tuple[dict[str, float], float, float]:
    """Compute coupled 27-DOF human posture + left/right wingsuit sweep accommodation targets."""
    p = dict(cmd_posture)

    # User-driven arm extension & asymmetric slipstream flare + leg straddle
    ext = float(np.clip(self.arm_extension, 0.0, 1.0))
    asym = float(np.clip(self.arm_asymmetry, -1.0, 1.0))
    strad = float(np.clip(self.leg_straddle, 0.0, 1.0))

    ext_l = float(np.clip(ext + 0.55 * max(0.0, -asym), 0.0, 1.0))
    ext_r = float(np.clip(ext + 0.55 * max(0.0, asym), 0.0, 1.0))

    # Full arm extension abducts shoulders outward to ~78 deg, straightens elbows (-8 deg), rotates palms into airflow!
    p['shoulder_abduct_l'] = math.radians(10.0 + 70.0 * ext_l)
    p['shoulder_abduct_r'] = math.radians(10.0 + 70.0 * ext_r)
    p['shoulder_pitch_l'] = p['shoulder_pitch'] - math.radians(18.0 * ext_l)
    p['shoulder_pitch_r'] = p['shoulder_pitch'] - math.radians(18.0 * ext_r)
    p['shoulder_rot_l'] = math.radians(-25.0 * ext_l)
    p['shoulder_rot_r'] = math.radians(-25.0 * ext_r)
    p['elbow_flex_l'] = math.radians(-58.0 * (1.0 - ext_l) - 6.0 * ext_l)
    p['elbow_flex_r'] = math.radians(-58.0 * (1.0 - ext_r) - 6.0 * ext_r)
    p['wrist_pitch_l'] = math.radians(18.0 * ext_l - 12.0 * (1.0 - ext_l))
    p['wrist_pitch_r'] = math.radians(18.0 * ext_r - 12.0 * (1.0 - ext_r))
    p['wrist_roll_l'] = math.radians(16.0 * asym)
    p['wrist_roll_r'] = math.radians(-16.0 * asym)

    # Anatomical hip straddle & ankle tracking
    p['hip_abduct_l'] = math.radians(4.0 + 30.0 * strad)
    p['hip_abduct_r'] = math.radians(4.0 + 30.0 * strad)
    p['hip_rot_l'] = math.radians(10.0 * strad)
    p['hip_rot_r'] = math.radians(10.0 * strad)
    p['ankle_roll_l'] = math.radians(10.0 * strad)
    p['ankle_roll_r'] = math.radians(10.0 * strad)

    # Jump-specific biomechanical sequences
    if self.jump_type == 'tuck_dive_extension' and t_s < 2.2:
      w = max(0.0, min(1.0, (2.2 - t_s) / 0.9))
      for s in ('l', 'r'):
        p[f'shoulder_pitch_{s}'] = w * math.radians(-82.0) + (1.0 - w) * p[f'shoulder_pitch_{s}']
        p[f'shoulder_abduct_{s}'] = w * math.radians(8.0) + (1.0 - w) * p[f'shoulder_abduct_{s}']
        p[f'elbow_flex_{s}'] = w * math.radians(-100.0) + (1.0 - w) * p[f'elbow_flex_{s}']
        p[f'hip_pitch_{s}'] = w * math.radians(-74.0) + (1.0 - w) * p['hip_pitch']
        p[f'hip_abduct_{s}'] = w * math.radians(6.0) + (1.0 - w) * p[f'hip_abduct_{s}']
        p[f'knee_pitch_{s}'] = w * math.radians(104.0) + (1.0 - w) * p['knee_pitch']

    elif self.jump_type == 'backflip_recovery' and t_s < 2.2:
      if t_s < 1.15:
        for s in ('l', 'r'):
          p[f'shoulder_pitch_{s}'] = math.radians(-62.0)
          p[f'shoulder_abduct_{s}'] = math.radians(22.0)
          p[f'elbow_flex_{s}'] = math.radians(-82.0)
          p[f'hip_pitch_{s}'] = math.radians(-66.0)
          p[f'hip_abduct_{s}'] = math.radians(10.0)
          p[f'knee_pitch_{s}'] = math.radians(94.0)
      else:
        # Full spread-eagle skydiver arrest!
        w = max(0.0, min(1.0, (2.2 - t_s) / 1.05))
        for s in ('l', 'r'):
          p[f'shoulder_abduct_{s}'] = w * math.radians(88.0) + (1.0 - w) * p[f'shoulder_abduct_{s}']
          p[f'elbow_flex_{s}'] = w * math.radians(-6.0) + (1.0 - w) * p[f'elbow_flex_{s}']
          p[f'hip_abduct_{s}'] = w * math.radians(36.0) + (1.0 - w) * p[f'hip_abduct_{s}']
          p[f'hip_pitch_{s}'] = w * math.radians(16.0) + (1.0 - w) * p['hip_pitch']

    elif self.jump_type == 'running_base_jump' and t_s < 1.1:
      w = max(0.0, 1.0 - t_s / 1.1)
      p['hip_pitch_l'] = p['hip_pitch'] - w * math.radians(32.0)
      p['hip_pitch_r'] = p['hip_pitch'] + w * math.radians(20.0)
      p['knee_pitch_l'] = p['knee_pitch'] + w * math.radians(40.0)
      p['knee_pitch_r'] = p['knee_pitch'] + w * math.radians(10.0)
      p['shoulder_pitch_l'] = p['shoulder_pitch_l'] - w * math.radians(28.0)
      p['shoulder_pitch_r'] = p['shoulder_pitch_r'] + w * math.radians(18.0)

    # Dynamic roll/turn coupling: pilot looks into the turn (neck yaw/roll) & shifts legs/arms WITH bank!
    bank = float(np.clip(roll_rad, -0.6, 0.6))
    p['neck_yaw'] = float(np.clip(-0.75 * bank - 0.35 * yaw_rate, math.radians(-48.0), math.radians(48.0)))
    p['neck_roll'] = float(np.clip(0.45 * bank, math.radians(-24.0), math.radians(24.0)))
    p['neck_pitch'] = float(np.clip(p['neck_pitch'] + 0.38 * alpha_rad, math.radians(-26.0), math.radians(48.0)))
    if abs(bank) > 0.02:
      p['shoulder_abduct_l'] += 0.35 * max(0.0, bank)
      p['shoulder_abduct_r'] += 0.35 * max(0.0, -bank)
      p['hip_pitch_l'] = p.get('hip_pitch_l', p['hip_pitch']) - 0.32 * bank
      p['hip_pitch_r'] = p.get('hip_pitch_r', p['hip_pitch']) + 0.32 * bank
      p['knee_pitch_l'] = p.get('knee_pitch_l', p['knee_pitch']) + 0.40 * max(0.0, bank)
      p['knee_pitch_r'] = p.get('knee_pitch_r', p['knee_pitch']) + 0.40 * max(0.0, -bank)

    # Wingsuit sweep accommodation: extending/flaring an arm pulls that side's compliant wing root gently forward/aft!
    wing_sweep_l = math.radians(5.5 * (ext_l - 0.4) - 2.5 * bank)
    wing_sweep_r = math.radians(5.5 * (ext_r - 0.4) + 2.5 * bank)
    return p, wing_sweep_l, wing_sweep_r

  def _compute_composite_inertia_400hz(self, model: mujoco.MjModel, data: mujoco.MjData, r_wb: np.ndarray, com_w: np.ndarray) -> tuple[float, float, float, float]:
    """Compute exact 400 Hz composite 3x3 inertia tensor about subtree_com in root body frame."""
    # Vectorized over all 23 moving bodies (indices 1..nbody-1): ultra-fast (~25 us at 400 Hz!)
    masses = model.body_mass[1:]                        # (N,)
    inert_diag = model.body_inertia[1:]                 # (N, 3)
    rmats = data.ximat[1:].reshape(-1, 3, 3)            # (N, 3, 3)
    r_rel = data.xipos[1:] - com_w                      # (N, 3)
    # Rotated local inertia: sum_i R_i diag(I_i) R_i^T
    i_rot = np.einsum('nij,nj,nkj->ik', rmats, inert_diag, rmats)
    # Parallel-axis shift: sum_i m_i (||r_i||^2 I_3 - r_i r_i^T)
    r_sq = np.sum(r_rel * r_rel, axis=1)
    i_pat = float(np.dot(masses, r_sq)) * np.eye(3) - np.einsum('n,ni,nj->ij', masses, r_rel, r_rel)
    i_body = r_wb.T @ (i_rot + i_pat) @ r_wb
    return float(i_body[0, 0]), float(i_body[1, 1]), float(i_body[2, 2]), float(i_body[0, 2])

  @messages.handler
  def on_pre_step(self, event: messages.PreStepEvent) -> None:
    self._step_t0_ns = time.perf_counter_ns()
    model, data = event.model, event.data
    if self.fcs is None or self.propulsion is None:
      self._init_jump(model, data)

    # Keep live muscle compliance slider responsive without needing full model reload!
    self._apply_muscle_compliance(model)

    t_s = float(data.time)
    dt = float(model.opt.timestep)
    if self.auto_loop_s > 3.0 and (t_s >= self.auto_loop_s or float(data.body(self.root_body_name).subtree_com[2]) < 12.0):
      self._init_jump(model, data)
      t_s = 0.0

    data.qfrc_applied[:] = 0.0
    data.xfrc_applied[:] = 0.0

    bd = data.body(self.root_body_name)
    root_id = model.body(self.root_body_name).id
    r_wb = bd.xmat.reshape(3, 3).copy()
    com_w = bd.subtree_com.copy()
    mujoco.mj_subtreeVel(model, data)
    vel_com_w = bd.subtree_linvel.copy()
    free_qvel = data.joint(self.free_joint_name).qvel.copy()
    omega_w = r_wb @ free_qvel[3:]

    wind_w = (
        np.array([0.0, -10.0 - 2.5 * math.sin(1.4 * t_s), -1.2 * math.cos(1.1 * t_s)], dtype=float)
        if self.jump_type == 'crosswind_banked_exit'
        else np.zeros(3, dtype=float)
    )

    alt_msl = 1677.0 + float(com_w[2])
    atm = isa_atmosphere(alt_msl)
    air_vel_w = vel_com_w - wind_w
    airspeed = float(np.linalg.norm(air_vel_w))
    air_gamma = math.atan2(float(air_vel_w[2]), math.hypot(float(air_vel_w[0]), float(air_vel_w[1]))) if airspeed > 1.0 else 0.0
    accel_b = data.sensor('harpie_imu_accel').data.copy()
    g_normal_dorsal = -float(accel_b[0]) / GRAVITY_M_S2

    cmd = self.fcs.step(
        t_s=t_s, dt=dt, pos_com_world=com_w, vel_com_world=vel_com_w,
        r_wb=r_wb, omega_world=omega_w, airspeed_m_s=airspeed, air_gamma_rad=air_gamma,
        g_normal_dorsal=g_normal_dorsal, grounded=data.ncon > 0,
        distance_past_ledge_m=float(com_w[0]) + 2.5, actual_total_thrust_n=self._last_thrust_n,
    )
    if self.jump_type == 'backflip_recovery' and t_s < 1.25:
      cmd.throttles = dict.fromkeys(self.propulsion.engines, 0.22)
      cmd.tvc_pitch_rad = dict.fromkeys(self.propulsion.engines, 0.0)
      cmd.tvc_yaw_rad = dict.fromkeys(self.propulsion.engines, 0.0)
      cmd.elevon_rad = {'left': 0.0, 'right': 0.0}
      self._last_phase = 'backflip_exit'
    else:
      self._last_phase = cmd.phase

    att_now = HarpieFlightController.compute_attitude_and_rates(r_wb, omega_w, vel_com_w)
    posture, wing_sweep_l, wing_sweep_r = self._compute_pilot_posture(
        t_s, cmd.posture_rad, att_now['roll_rad'], att_now['alpha_rad'], att_now['r_yaw'],
    )
    self._set_joint_posture(data, posture, set_qpos=False)

    # Wingsuit sweep accommodation servos + elevons + 2-axis TVC gimbals
    data.actuator('harpie_act_wing_sweep_left').ctrl[0] = wing_sweep_l
    data.actuator('harpie_act_wing_sweep_right').ctrl[0] = wing_sweep_r
    data.actuator('harpie_act_elevon_left').ctrl[0] = cmd.elevon_rad['left']
    data.actuator('harpie_act_elevon_right').ctrl[0] = cmd.elevon_rad['right']
    for ename in self.propulsion.engines:
      data.actuator(f'harpie_act_tvc_pitch_{ename}').ctrl[0] = cmd.tvc_pitch_rad[ename]
      data.actuator(f'harpie_act_tvc_yaw_{ename}').ctrl[0] = cmd.tvc_yaw_rad[ename]

    # ---- 1. 400 Hz Live Composite Inertia Tensor & Dynamic Posture-Coupled Munk Moment ----
    self._last_ixx, self._last_iyy, self._last_izz, self._last_ixz = self._compute_composite_inertia_400hz(
        model, data, r_wb, com_w,
    )
    # Measure live articulated head-to-boot length along +Z_B so tucking dynamically reduces L/d & Munk (k2 - k1)!
    p_head_b = r_wb.T @ (data.body('harpie_head_neck').xipos - bd.xpos)
    p_foot_l_b = r_wb.T @ (data.body('harpie_foot_l').xipos - bd.xpos)
    p_foot_r_b = r_wb.T @ (data.body('harpie_foot_r').xipos - bd.xpos)
    z_foot_min = min(float(p_foot_l_b[2]), float(p_foot_r_b[2]))
    eff_len_m = float(np.clip(float(p_head_b[2]) - z_foot_min + 0.14, 0.90, 1.95))
    self._last_eff_len_m = eff_len_m

    e_f, e_l, e_u = flight_triad_from_body_xmat(r_wb)
    force_vecs: list[user_messages.ForceVector3D] = []

    cb_site = data.site('harpie_buoyancy_cb_site')
    f_buoy = np.array([0.0, 0.0, atm.density_kg_m3 * self.total_displaced_vol * GRAVITY_M_S2])
    mujoco.mj_applyFT(model, data, f_buoy, np.zeros(3), cb_site.xpos, root_id, data.qfrc_applied)

    cp_id = model.site('harpie_fuselage_aero_cp').id
    mujoco.mj_objectVelocity(model, data, mujoco.mjtObj.mjOBJ_SITE, cp_id, self._vel_buf, 0)
    v_cp_rel = self._vel_buf[3:] - wind_w
    f_body, tau_body_static, munk_p_static, munk_y_static, alpha_b, beta_b = compute_fuselage_body_forces_and_munk(
        v_rel_world=v_cp_rel, omega_world=omega_w,
        e_f=e_f, e_l=e_l, e_u=e_u, atm=atm, config=self.cfg,
    )
    # Replace static-length Munk couple with live 400 Hz posture-coupled Munk couple using live eff_len_m!
    q_cp = 0.5 * atm.density_kg_m3 * float(v_cp_rel @ v_cp_rel)
    munk_p_dyn, k_diff_dyn = munk_pitching_moment_nm(q_cp, self.cfg.fuselage_displaced_volume_m3, eff_len_m, alpha_b)
    munk_y_dyn, _ = munk_pitching_moment_nm(q_cp, self.cfg.fuselage_displaced_volume_m3, eff_len_m, beta_b)
    self._last_munk_k_diff = k_diff_dyn
    self._last_munk_pitch_nm = munk_p_dyn
    self._last_munk_yaw_nm = munk_y_dyn
    tau_body = tau_body_static + (munk_p_dyn - munk_p_static) * (-e_l) + (munk_y_dyn - munk_y_static) * (+e_u)
    # Torso carries 65% of baseline body drag + live posture-coupled Munk couple; articulated limbs carry their own live aero!
    mujoco.mj_applyFT(model, data, 0.65 * f_body, tau_body, data.site('harpie_fuselage_aero_cp').xpos, root_id, data.qfrc_applied)

    # ---- 2. DIRECT PER-LIMB AERODYNAMIC DRAG & CROSSFLOW FORCES ON ARTICULATED HUMAN SEGMENTS! ----
    limb_aero_total = np.zeros(3, dtype=float)
    for seg_suffix, cda_seg, lift_area in _LIMB_AERO_TABLE:
      bname = f'harpie_{seg_suffix}'
      bid = model.body(bname).id
      mujoco.mj_objectVelocity(model, data, mujoco.mjtObj.mjOBJ_BODY, bid, self._vel_buf, 0)
      v_seg_rel = self._vel_buf[3:] - wind_w
      spd2 = float(v_seg_rel @ v_seg_rel)
      if spd2 < 1.0:
        continue
      spd = math.sqrt(spd2)
      v_hat = v_seg_rel / spd
      # Segment longitudinal axis = local Z axis of the segment body in world frame
      seg_z_w = data.body(bname).xmat.reshape(3, 3)[:, 2]
      sin_inc_sq = max(0.0, 1.0 - float(v_hat @ seg_z_w) ** 2)
      q_seg = 0.5 * atm.density_kg_m3 * spd2
      # Crossflow drag scales strongly when a limb extends broadside into the airflow!
      cda_eff = cda_seg * (0.28 + 0.95 * sin_inc_sq)
      f_drag = -q_seg * cda_eff * v_hat
      # Small membrane crossflow lift perpendicular to flow in body plane
      lift_dir = np.cross(v_hat, e_l)
      ln = float(np.linalg.norm(lift_dir))
      f_lift = (q_seg * lift_area * 0.25 * math.sin(2.0 * alpha_b)) * (lift_dir / ln) if ln > 1e-6 else np.zeros(3)
      f_seg = f_drag + f_lift
      p_seg = data.body(bname).xipos.copy()
      mujoco.mj_applyFT(model, data, f_seg, np.zeros(3), p_seg, bid, data.qfrc_applied)
      limb_aero_total += f_seg
      # Visualize live airflow force acting directly on arms, hands, thighs, and feet!
      if seg_suffix in ('upper_arm_l', 'upper_arm_r', 'forearm_l', 'forearm_r', 'thigh_l', 'thigh_r', 'foot_l', 'foot_r'):
        f_mag = float(np.linalg.norm(f_seg))
        if f_mag > 2.5:
          tip = p_seg + np.clip(f_seg * 0.0085, -0.85, 0.85)
          force_vecs.append(user_messages.ForceVector3D(
              origin=(float(p_seg[0]), float(p_seg[1]), float(p_seg[2])),
              tip=(float(tip[0]), float(tip[1]), float(tip[2])),
              kind='limb_aero',
          ))

    # ---- 3. 4-Strip Swept Reflex Wing Panels (applied directly onto compliant wing_{left,right} bodies!) ----
    strips = wing_trapezoid_strips(self.cfg)
    s_in, c_in = float(strips['inner']['area_m2']), float(strips['inner']['mac_m'])
    s_out, c_out = float(strips['outer']['area_m2']), float(strips['outer']['mac_m'])
    aero_total = f_buoy + 0.65 * f_body + limb_aero_total

    for side_name, sname, area, chord, has_el in (
        ('left', 'harpie_wing_ac_left_in', s_in, c_in, False),
        ('left', 'harpie_wing_ac_left_out', s_out, c_out, True),
        ('right', 'harpie_wing_ac_right_in', s_in, c_in, False),
        ('right', 'harpie_wing_ac_right_out', s_out, c_out, True),
    ):
      sid = model.site(sname).id
      mujoco.mj_objectVelocity(model, data, mujoco.mjtObj.mjOBJ_SITE, sid, self._vel_buf, 0)
      elev = float(data.joint(f'harpie_elevon_{side_name}_hinge').qpos[0]) if has_el else 0.0
      # Use EACH wing body's own live flexed orientation so aeroelastic dihedral changes lift vector direction!
      w_rwb = data.body(f'harpie_wing_{side_name}').xmat.reshape(3, 3)
      we_f, we_l, we_u = flight_triad_from_body_xmat(w_rwb)
      f_panel, tau_panel = compute_aero_panel_force(
          v_rel_world=self._vel_buf[3:] - wind_w,
          e_f=we_f, e_l=we_l, e_u=we_u,
          rho=atm.density_kg_m3, area_m2=area, chord_m=chord, elevon_rad=elev,
          config=self.cfg, cl_alpha=self.cl_alpha,
      )
      p_site = data.site(sname).xpos.copy()
      mujoco.mj_applyFT(model, data, f_panel, tau_panel, p_site, int(model.site(sname).bodyid[0]), data.qfrc_applied)
      aero_total = aero_total + f_panel
      if float(np.linalg.norm(f_panel)) > 4.0:
        tip = p_site + np.clip(f_panel * 0.0020, -1.6, 1.6)
        force_vecs.append(user_messages.ForceVector3D(
            origin=(float(p_site[0]), float(p_site[1]), float(p_site[2])),
            tip=(float(tip[0]), float(tip[1]), float(tip[2])),
            kind='wing_aero',
        ))

    # ---- 4. Tip Winglets ----
    for wname in ('harpie_winglet_left_site', 'harpie_winglet_right_site'):
      wid = model.site(wname).id
      mujoco.mj_objectVelocity(model, data, mujoco.mjtObj.mjOBJ_SITE, wid, self._vel_buf, 0)
      f_wl = compute_winglet_force(self._vel_buf[3:] - wind_w, e_f, e_l, e_u, atm.density_kg_m3, self.cfg.winglet_area_each_m2)
      p_wl = data.site(wname).xpos.copy()
      mujoco.mj_applyFT(model, data, f_wl, np.zeros(3), p_wl, int(model.site(wname).bodyid[0]), data.qfrc_applied)
      aero_total = aero_total + f_wl
      if float(np.linalg.norm(f_wl)) > 3.0:
        tip = p_wl + np.clip(f_wl * 0.006, -1.0, 1.0)
        force_vecs.append(user_messages.ForceVector3D(
            origin=(float(p_wl[0]), float(p_wl[1]), float(p_wl[2])),
            tip=(float(tip[0]), float(tip[1]), float(tip[2])),
            kind='winglet',
        ))

    # ---- 5. Twin Dorsal TVC Jets ----
    mach = airspeed / max(atm.speed_of_sound_m_s, 100.0)
    tvc_defl = {
        ename: math.hypot(
            float(data.joint(f'harpie_tvc_pitch_{ename}').qpos[0]),
            float(data.joint(f'harpie_tvc_yaw_{ename}').qpos[0]),
        )
        for ename in self.propulsion.engines
    }
    thrusts = self.propulsion.step(dt, cmd.throttles, tvc_defl, atm, mach)
    thrust_total = np.zeros(3, dtype=float)
    for ename, t_mag in thrusts.items():
      if t_mag <= 0.0:
        continue
      sname = f'harpie_nozzle_exit_{ename}'
      bname = f'harpie_nozzle_{ename}'
      p_noz = data.site(sname).xpos.copy()
      thrust_dir = data.site(sname).xmat.reshape(3, 3)[:, 2].copy()
      f_t = t_mag * thrust_dir
      mujoco.mj_applyFT(model, data, f_t, np.zeros(3), p_noz, model.body(bname).id, data.qfrc_applied)
      thrust_total += f_t
      plume_len = min(1.5, 0.16 + 0.0020 * t_mag)
      tip = p_noz - plume_len * thrust_dir
      force_vecs.append(user_messages.ForceVector3D(
          origin=(float(p_noz[0]), float(p_noz[1]), float(p_noz[2])),
          tip=(float(tip[0]), float(tip[1]), float(tip[2])),
          kind='thrust',
      ))

    self._last_force_vectors = tuple(force_vecs)
    self._last_aero_n = float(np.linalg.norm(aero_total))
    self._last_limb_aero_n = float(np.linalg.norm(limb_aero_total))
    self._last_thrust_n = float(np.linalg.norm(thrust_total))
    self._last_alpha_deg = math.degrees(alpha_b)
    self._last_airspeed = airspeed

  @messages.handler
  def on_post_step(self, event: messages.PostStepEvent) -> None:
    if self._step_t0_ns > 0:
      dt_us = (time.perf_counter_ns() - self._step_t0_ns) * 1e-3
      self._step_us_ema = 0.95 * self._step_us_ema + 0.05 * dt_us
    self._step_count += 1
    if self._step_count % 4 == 0:
      self._publish_telemetry(event.model, event.data)

  def _publish_telemetry(self, model: mujoco.MjModel, data: mujoco.MjData) -> None:
    bm = model.body(self.root_body_name)
    bd = data.body(self.root_body_name)
    xpos = bd.xpos.copy()
    com = bd.subtree_com.copy()
    r_wb = bd.xmat.reshape(3, 3).copy()
    com_local = r_wb.T @ (com - xpos)
    mujoco.mj_subtreeVel(model, data)
    v_com = bd.subtree_linvel.copy()

    free_qvel = data.joint(self.free_joint_name).qvel.copy()
    v_origin = free_qvel[:3]
    omega_w = r_wb @ free_qvel[3:]
    omega_mag = float(np.linalg.norm(omega_w))

    att = HarpieFlightController.compute_attitude_and_rates(r_wb, omega_w, v_com)
    v_feet_rel_com = float(np.linalg.norm(v_origin - v_com))
    expected_wx_r = float(np.linalg.norm(np.cross(omega_w, com - xpos)))

    icr_com = 0.0
    icr_feet = 0.0
    w2 = float(omega_w @ omega_w)
    if w2 > 1e-4:
      v_rel_orig = v_origin - v_com
      p_icr = xpos + np.cross(omega_w, v_rel_orig) / w2
      w_hat = omega_w / math.sqrt(w2)
      dc = p_icr - com
      df = p_icr - xpos
      icr_com = float(np.linalg.norm(dc - float(dc @ w_hat) * w_hat))
      icr_feet = float(np.linalg.norm(df - float(df @ w_hat) * w_hat))

    com_shift_mm = float(np.linalg.norm(com_local - self.com_local0) * 1000.0) if self.com_local0 is not None else 0.0
    accel_b = data.sensor('harpie_imu_accel').data.copy()
    g_total = float(np.linalg.norm(accel_b)) / GRAVITY_M_S2

    self.handle.send_to_viewer(
        user_messages.JumpTelemetry(
            jump_type=self.jump_type,
            phase=self._last_phase,
            sim_time=float(data.time),
            mujoco_version=mujoco.__version__,
            total_mass_kg=float(bm.subtreemass[0]),
            internal_dofs=int(model.nv - 6),
            neq=int(model.neq),
            ncon=int(data.ncon),
            altitude_m=float(com[2]),
            drop_m=max(0.0, CLIFF_TOP_Z - float(com[2])),
            airspeed_m_s=self._last_airspeed,
            vz_m_s=float(v_com[2]),
            alpha_deg=self._last_alpha_deg,
            pitch_deg=math.degrees(att['pitch_rad']),
            roll_deg=math.degrees(att['roll_rad']),
            omega_mag=omega_mag,
            pilot_g_total=g_total,
            total_aero_n=self._last_aero_n,
            limb_aero_n=self._last_limb_aero_n,
            total_thrust_n=self._last_thrust_n,
            wing_flex_l_deg=math.degrees(float(data.joint('harpie_wing_dihedral_flex_left').qpos[0])),
            wing_flex_r_deg=math.degrees(float(data.joint('harpie_wing_dihedral_flex_right').qpos[0])),
            wing_sweep_l_deg=math.degrees(float(data.joint('harpie_wing_sweep_flex_left').qpos[0])),
            elevon_left_deg=math.degrees(float(data.joint('harpie_elevon_left_hinge').qpos[0])),
            elevon_right_deg=math.degrees(float(data.joint('harpie_elevon_right_hinge').qpos[0])),
            tvc_pitch_deg=math.degrees(float(data.joint('harpie_tvc_pitch_dorsal_left').qpos[0])),
            neck_pitch_deg=math.degrees(float(data.joint('harpie_neck_pitch').qpos[0])),
            neck_yaw_deg=math.degrees(float(data.joint('harpie_neck_yaw').qpos[0])),
            shldr_abd_l_deg=math.degrees(float(data.joint('harpie_shoulder_abduct_l').qpos[0])),
            shldr_abd_r_deg=math.degrees(float(data.joint('harpie_shoulder_abduct_r').qpos[0])),
            elbow_l_deg=math.degrees(float(data.joint('harpie_elbow_flex_l').qpos[0])),
            hip_l_deg=math.degrees(float(data.joint('harpie_hip_pitch_l').qpos[0])),
            hip_abd_l_deg=math.degrees(float(data.joint('harpie_hip_abduct_l').qpos[0])),
            knee_l_deg=math.degrees(float(data.joint('harpie_knee_pitch_l').qpos[0])),
            xpos=(float(xpos[0]), float(xpos[1]), float(xpos[2])),
            subtree_com=(float(com[0]), float(com[1]), float(com[2])),
            com_shift_mm=com_shift_mm,
            ixx_kg_m2=self._last_ixx,
            iyy_kg_m2=self._last_iyy,
            izz_kg_m2=self._last_izz,
            ixz_kg_m2=self._last_ixz,
            eff_body_len_m=self._last_eff_len_m,
            munk_k_diff=self._last_munk_k_diff,
            munk_pitch_nm=self._last_munk_pitch_nm,
            munk_yaw_nm=self._last_munk_yaw_nm,
            step_time_us=self._step_us_ema,
            realtime_factor=(float(model.opt.timestep) * 1e6) / max(self._step_us_ema, 1.0),
            v_feet_rel_com_m_s=v_feet_rel_com,
            expected_omega_x_r_m_s=expected_wx_r,
            icr_dist_com_m=icr_com,
            icr_dist_feet_m=icr_feet,
            force_vectors=self._last_force_vectors,
        )
    )
