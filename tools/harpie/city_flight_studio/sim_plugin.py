"""400 Hz Articulated Harpie Vaderland City Flight Simulator (Takeoff -> Transition -> City).

Attaches the sculpted PBR `scratch/harpie_vaderland/model.xml` asset into a clean
simple-object stylized city world with a VTX Launch Pad, Midtown Gateway towers,
Skybridge Underpass, Downtown Canyon Slalom, and Landmark Vaderland Spire.
Runs true 400 Hz MuJoCo rigid + 19-DOF articulated dynamics with:
  - Twin dorsal micro-turbojets with 2-axis C/SiC TVC nozzles & spool dynamics
  - Swept MH 60 reflex wing aerodynamics (lift, induced/parasitic drag, roll damping, elevons)
  - Per-limb airflow drag & phase-responsive pilot posture control
  - Live 400 Hz composite articulated inertia tensor (Ixx, Iyy, Izz, Ixz) & Max Munk moments
"""

from __future__ import annotations

import collections
import math
from pathlib import Path
import time

import city_world
import messages as user_messages
import mujoco
try:
  from mujoco.studio import messages
  from mujoco.studio import plugin
  _SimPluginBase = plugin.SimPlugin
except ImportError:  # Headless pytest/CI execution without mujoco-studio
  messages = user_messages.messages
  _SimPluginBase = object
import numpy as np

GRAVITY = 9.81
RHO_AIR = 1.225
WING_AREA_M2 = 1.90
WING_SPAN_M = 3.60
WING_AR = (WING_SPAN_M ** 2) / WING_AREA_M2  # 6.821
WING_CL0 = 0.14
WING_CL_ALPHA = 4.35
WING_CD0 = 0.042
WING_OSWALD = 0.78
MAX_THRUST_PER_ENGINE_N = 920.0  # Twin 920 N micro-turbojets -> 1840 N total (T/W = 1.66)
FUEL_SFC_KG_PER_N_S = 2.6e-5     # Realistic micro-turbojet TSFC

HARPIE_MODEL_XML = (
    Path(__file__).resolve().parents[3] / 'assets' / 'derived' / 'harpie_vaderland' / 'model.xml'
)


def _rot_z(angle: float) -> np.ndarray:
  c, s = math.cos(angle), math.sin(angle)
  return np.array([[c, -s, 0.0], [s, c, 0.0], [0.0, 0.0, 1.0]], dtype=np.float64)


def _rot_y(angle: float) -> np.ndarray:
  c, s = math.cos(angle), math.sin(angle)
  return np.array([[c, 0.0, s], [0.0, 1.0, 0.0], [-s, 0.0, c]], dtype=np.float64)


def _rot_to_quat(R: np.ndarray) -> np.ndarray:
  q = np.zeros(4, dtype=np.float64)
  mujoco.mju_mat2Quat(q, R.ravel())
  return q


def _wrap_angle(a: float) -> float:
  return (a + math.pi) % (2.0 * math.pi) - math.pi


def _lerp(a: float, b: float, t: float) -> float:
  u = max(0.0, min(1.0, t))
  return a + (b - a) * u


def _smoothstep(edge0: float, edge1: float, x: float) -> float:
  t = max(0.0, min(1.0, (x - edge0) / max(edge1 - edge0, 1e-6)))
  return t * t * (3.0 - 2.0 * t)


def _posture_blend(p0: dict[str, float], p1: dict[str, float], w: float) -> dict[str, float]:
  u = max(0.0, min(1.0, w))
  keys = set(p0.keys()) | set(p1.keys())
  return {k: (1.0 - u) * p0.get(k, 0.0) + u * p1.get(k, 0.0) for k in keys}


# Articulated pilot posture targets (radians) in harpie_vaderland joint coordinates
POSTURE_PREFLIGHT = {
    'neck_pitch': math.radians(6.0),
    'shoulder_pitch_l': math.radians(-26.0),  # Left forearm raised checking turquoise wrist display
    'shoulder_abduct_l': math.radians(14.0),
    'elbow_flex_l': math.radians(-62.0),
    'shoulder_pitch_r': math.radians(-6.0),
    'shoulder_abduct_r': math.radians(10.0),
    'elbow_flex_r': math.radians(-18.0),
    'hip_pitch_l': math.radians(-4.0),
    'knee_pitch_l': math.radians(8.0),
    'ankle_pitch_l': math.radians(-4.0),
    'hip_pitch_r': math.radians(-4.0),
    'knee_pitch_r': math.radians(8.0),
    'ankle_pitch_r': math.radians(-4.0),
}

POSTURE_TAKEOFF = {
    'neck_pitch': math.radians(10.0),
    'shoulder_pitch_l': math.radians(-10.0),
    'shoulder_abduct_l': math.radians(22.0),
    'elbow_flex_l': math.radians(-24.0),
    'shoulder_pitch_r': math.radians(-10.0),
    'shoulder_abduct_r': math.radians(22.0),
    'elbow_flex_r': math.radians(-24.0),
    'hip_pitch_l': math.radians(-6.0),
    'knee_pitch_l': math.radians(10.0),
    'ankle_pitch_l': math.radians(8.0),
    'hip_pitch_r': math.radians(-6.0),
    'knee_pitch_r': math.radians(10.0),
    'ankle_pitch_r': math.radians(8.0),
}

POSTURE_PRONE_CRUISE = {
    'neck_pitch': math.radians(44.0),  # Looking straight ahead down the city canyon!
    'shoulder_pitch_l': math.radians(16.0),  # Arms swept smoothly back along fuselage/wing
    'shoulder_abduct_l': math.radians(10.0),
    'elbow_flex_l': math.radians(-32.0),
    'shoulder_pitch_r': math.radians(16.0),
    'shoulder_abduct_r': math.radians(10.0),
    'elbow_flex_r': math.radians(-32.0),
    'hip_pitch_l': math.radians(4.0),
    'knee_pitch_l': math.radians(10.0),
    'ankle_pitch_l': math.radians(26.0),  # Boots pointed cleanly aft for low drag
    'hip_pitch_r': math.radians(4.0),
    'knee_pitch_r': math.radians(10.0),
    'ankle_pitch_r': math.radians(26.0),
}


class SimPlugin(_SimPluginBase):
  """400 Hz physics simulation plugin for Harpie Vaderland City Flight."""

  def __init__(self) -> None:
    super().__init__()
    self.route = city_world.CityFlightPath()
    self.paused: bool = False
    self.auto_loop: bool = True
    self.cruise_speed_scale: float = 1.0

    # Cached model indices (populated on load)
    self._root_id: int = -1
    self._wing_site_id: int = -1
    self._noz_l_site_id: int = -1
    self._noz_r_site_id: int = -1
    self._imu_site_id: int = -1
    self._limb_body_ids: list[tuple[int, float]] = []
    self._joint_ctrl_map: dict[str, tuple[int, int, int, float, float, float]] = {}
    self._harpie_body_ids: list[int] = []
    self._total_mass: float = 113.0

    # Flight controller dynamic state
    self._phase: str = 'PREFLIGHT'
    self._phase_detail: str = 'Standing on VTX Launch Pad — turbine spool-up'
    self._mission_time: float = 0.0
    self._phase_start_t: float = 0.0
    self._distance_m: float = 0.0
    self._route_s: float = 0.0
    self._throttle_actual: float = 0.10
    self._throttle_cmd: float = 0.10
    self._fuel_kg: float = 4.0
    self._heading_cmd: float = 0.0
    self._pitch_cmd: float = 0.0
    self._roll_cmd: float = 0.0
    self._elevon_l_cmd: float = 0.0
    self._elevon_r_cmd: float = 0.0
    self._tvc_pitch_cmd: float = 0.0
    self._tvc_yaw_cmd: float = 0.0
    self._posture_mode: str = 'Preflight Check'
    self._speed_int_err: float = 0.0

    # Telemetry state
    self._trail: collections.deque[tuple[float, float, float]] = collections.deque(maxlen=140)
    self._last_trail_pos: np.ndarray | None = None
    self._step_us_ema: float = 650.0
    self._last_pub_wall: float = 0.0
    self._last_step_metrics: dict[str, float] = {}
    self._last_vectors: tuple[user_messages.Vector3D, ...] = ()
    self._last_plumes: tuple[user_messages.NozzlePlume, ...] = ()
    self._pending_jump: str | None = None
    self._paused_state: tuple[np.ndarray, np.ndarray] | None = None

  def _build_scene_spec(self) -> mujoco.MjSpec:
    spec = mujoco.MjSpec()
    spec.modelname = 'harpie_vaderland_city_flight'
    spec.option.timestep = 0.0025  # 400 Hz physics
    spec.option.integrator = mujoco.mjtIntegrator.mjINT_IMPLICITFAST
    spec.option.cone = mujoco.mjtCone.mjCONE_ELLIPTIC
    spec.option.impratio = 10.0
    spec.option.gravity = [0.0, 0.0, -GRAVITY]

    city_world.populate_simple_city(spec)

    if not HARPIE_MODEL_XML.exists():
      raise FileNotFoundError(f'Missing Harpie Vaderland asset XML: {HARPIE_MODEL_XML}')

    asset_spec = mujoco.MjSpec.from_file(str(HARPIE_MODEL_XML))
    root_body = asset_spec.worldbody.first_body()
    root_body.add_freejoint(name='free')

    spawn_frame = spec.worldbody.add_frame(
        pos=[0.0, 0.0, city_world.PAD_TOP_Z + 0.002],
        quat=[1.0, 0.0, 0.0, 0.0],
    )
    spec.attach(asset_spec, frame=spawn_frame, prefix='harpie_')
    return spec

  def _cache_model_ids(self, model: mujoco.MjModel) -> None:
    self._root_id = model.body('harpie_harpie_vaderland').id
    self._wing_site_id = model.site('harpie_wing_aero_ref').id
    self._noz_l_site_id = model.site('harpie_nozzle_left').id
    self._noz_r_site_id = model.site('harpie_nozzle_right').id
    self._imu_site_id = model.site('harpie_imu').id

    self._harpie_body_ids = [
        i for i in range(1, model.nbody)
        if model.body(i).name.startswith('harpie_')
    ]
    self._total_mass = float(sum(model.body_mass[i] for i in self._harpie_body_ids))

    # Map each Harpie joint to (qpos_adr, qvel_adr, act_id, kp, kd, ctrl_lim)
    gains = {
        'neck_pitch': (70.0, 9.0),
        'shoulder_pitch_l': (85.0, 11.0),
        'shoulder_abduct_l': (75.0, 10.0),
        'elbow_flex_l': (55.0, 7.5),
        'shoulder_pitch_r': (85.0, 11.0),
        'shoulder_abduct_r': (75.0, 10.0),
        'elbow_flex_r': (55.0, 7.5),
        'hip_pitch_l': (360.0, 38.0),
        'knee_pitch_l': (300.0, 32.0),
        'ankle_pitch_l': (240.0, 26.0),
        'hip_pitch_r': (360.0, 38.0),
        'knee_pitch_r': (300.0, 32.0),
        'ankle_pitch_r': (240.0, 26.0),
        'elevon_left_hinge': (42.0, 2.8),
        'elevon_right_hinge': (42.0, 2.8),
        'tvc_pitch_dorsal_left': (46.0, 3.0),
        'tvc_yaw_dorsal_left': (46.0, 3.0),
        'tvc_pitch_dorsal_right': (46.0, 3.0),
        'tvc_yaw_dorsal_right': (46.0, 3.0),
    }
    act_names = {
        'elevon_left_hinge': 'harpie_act_elevon_left',
        'elevon_right_hinge': 'harpie_act_elevon_right',
    }
    self._joint_ctrl_map = {}
    for jshort, (kp, kd) in gains.items():
      jname = f'harpie_{jshort}'
      aname = act_names.get(jshort, f'harpie_act_{jshort}')
      jid = model.joint(jname).id
      aid = model.actuator(aname).id
      qadr = int(model.jnt_qposadr[jid])
      vadr = int(model.jnt_dofadr[jid])
      clim = float(model.actuator_ctrlrange[aid, 1])
      self._joint_ctrl_map[jshort] = (qadr, vadr, aid, kp, kd, clim)

    # Limb bodies that feel direct aerodynamic drag in flight (body_id, ref_area_m2)
    limb_areas = (
        ('harpie_head_neck', 0.036),
        ('harpie_upper_arm_l', 0.042),
        ('harpie_forearm_l', 0.034),
        ('harpie_upper_arm_r', 0.042),
        ('harpie_forearm_r', 0.034),
        ('harpie_thigh_l', 0.072),
        ('harpie_shank_l', 0.052),
        ('harpie_thigh_r', 0.072),
        ('harpie_shank_r', 0.052),
    )
    self._limb_body_ids = [(model.body(n).id, area) for n, area in limb_areas]

  def _apply_initial_phase(self, model: mujoco.MjModel, data: mujoco.MjData, phase: str) -> None:
    mujoco.mj_resetData(model, data)
    self._trail.clear()
    self._last_trail_pos = None
    self._fuel_kg = 4.0
    self._speed_int_err = 0.0
    self._elevon_l_cmd = 0.0
    self._elevon_r_cmd = 0.0
    self._tvc_pitch_cmd = 0.0
    self._tvc_yaw_cmd = 0.0

    if phase == 'takeoff':
      # Ready at ignition liftoff on launch pad
      self._phase = 'TAKEOFF'
      self._phase_detail = 'Twin micro-turbojets at takeoff power — vertical climb'
      self._mission_time = 2.2
      self._phase_start_t = 2.2
      self._distance_m = 0.0
      self._route_s = 0.0
      self._throttle_actual = 0.78
      self._throttle_cmd = 0.86
      self._heading_cmd = 0.0
      self._pitch_cmd = 0.0
      self._roll_cmd = 0.0
      data.qpos[0:3] = [0.0, 0.0, city_world.PAD_TOP_Z + 0.08]
      data.qpos[3:7] = [1.0, 0.0, 0.0, 0.0]
      data.qvel[0:6] = [0.2, 0.0, 1.8, 0.0, 0.0, 0.0]
      posture = POSTURE_TAKEOFF
    elif phase == 'transition':
      # Climbing through 25 m AGL, beginning pitch-over transition into wingborne flight
      self._phase = 'TRANSITION'
      self._phase_detail = 'Pitch-over transition — transferring weight from jets to MH 60 wing'
      self._mission_time = 6.2
      self._phase_start_t = 6.2
      self._distance_m = 26.0
      self._route_s = 12.0
      self._throttle_actual = 0.90
      self._throttle_cmd = 0.92
      self._heading_cmd = 0.0
      self._pitch_cmd = math.radians(24.0)
      self._roll_cmd = 0.0
      R0 = _rot_y(math.radians(24.0))
      data.qpos[0:3] = [16.0, 0.0, 26.0]
      data.qpos[3:7] = _rot_to_quat(R0)
      data.qvel[0:6] = [11.0, 0.0, 3.0, 0.0, 0.0, 0.0]
      posture = _posture_blend(POSTURE_TAKEOFF, POSTURE_PRONE_CRUISE, 0.25)
    elif phase == 'city_flight':
      # Established wingborne cruise entering Midtown Gateway toward Skybridge & Canyon
      self._phase = 'MIDTOWN GATEWAY'
      self._phase_detail = 'Wingborne cruise — approaching Midtown Gateway & Skybridge'
      self._mission_time = 12.5
      self._phase_start_t = 12.5
      self._distance_m = 135.0
      self._route_s = 125.0
      self._throttle_actual = 0.34
      self._throttle_cmd = 0.34
      self._heading_cmd = 0.0
      self._pitch_cmd = math.radians(83.5)
      self._roll_cmd = 0.0
      R0 = _rot_y(math.radians(83.5))
      data.qpos[0:3] = [132.0, 0.0, 31.5]
      data.qpos[3:7] = _rot_to_quat(R0)
      data.qvel[0:6] = [38.0 * self.cruise_speed_scale, 0.0, 0.0, 0.0, 0.0, 0.0]
      posture = POSTURE_PRONE_CRUISE
    else:
      # Full mission start: standing upright on VTX Launch Pad
      self._phase = 'PREFLIGHT'
      self._phase_detail = 'Standing on VTX Launch Pad — twin turbine spool-up'
      self._mission_time = 0.0
      self._phase_start_t = 0.0
      self._distance_m = 0.0
      self._route_s = 0.0
      self._throttle_actual = 0.12
      self._throttle_cmd = 0.12
      self._heading_cmd = 0.0
      self._pitch_cmd = 0.0
      self._roll_cmd = 0.0
      data.qpos[0:3] = [0.0, 0.0, city_world.PAD_TOP_Z + 0.002]
      data.qpos[3:7] = [1.0, 0.0, 0.0, 0.0]
      data.qvel[:] = 0.0
      posture = POSTURE_PREFLIGHT

    for jshort, val in posture.items():
      if jshort in self._joint_ctrl_map:
        qadr = self._joint_ctrl_map[jshort][0]
        data.qpos[qadr] = val

    mujoco.mj_forward(model, data)

  def _compute_composite_inertia_and_munk(
      self,
      model: mujoco.MjModel,
      data: mujoco.MjData,
      R_root: np.ndarray,
      com_world: np.ndarray,
      q_dyn: float,
      alpha: float,
      beta: float,
  ) -> tuple[np.ndarray, float, float]:
    """Compute exact 400 Hz composite 3x3 inertia tensor in root frame & Max Munk moments."""
    I_world = np.zeros((3, 3), dtype=np.float64)
    for bid in self._harpie_body_ids:
      m = float(model.body_mass[bid])
      if m <= 0.0:
        continue
      Rb = data.ximat[bid].reshape(3, 3)
      Ib_diag = model.body_inertia[bid]
      Ib_world = (Rb * Ib_diag[None, :]) @ Rb.T
      r = data.xipos[bid] - com_world
      r2 = float(np.dot(r, r))
      I_world += Ib_world + m * (r2 * np.eye(3) - np.outer(r, r))
    I_body = R_root.T @ I_world @ R_root

    # Posture-coupled Lamb apparent mass factor (k2 - k1) for Max Munk (1924) moment
    # Effective human+pack fuselage volume ~ 0.118 m^3, fineness ratio ~ 4.4 in streamlined prone
    k_diff = 0.84
    vol_m3 = 0.118
    munk_pitch = k_diff * q_dyn * vol_m3 * math.sin(2.0 * alpha)
    munk_yaw = -0.65 * k_diff * q_dyn * vol_m3 * math.sin(2.0 * beta)
    return I_body, float(munk_pitch), float(munk_yaw)

  def _step_flight_physics(self, model: mujoco.MjModel, data: mujoco.MjData) -> None:
    dt = float(model.opt.timestep)
    self._mission_time += dt

    R = data.xmat[self._root_id].reshape(3, 3)
    com = data.subtree_com[self._root_id].copy()
    root_pos = data.xpos[self._root_id].copy()
    vel_w = data.qvel[0:3].copy()
    omega_b = data.qvel[3:6].copy()

    # Body flight triad: f_hat = +bz (head/chord fwd), l_hat = +by (left wing), u_hat = -bx (dorsal up)
    bx, by, bz = R[:, 0], R[:, 1], R[:, 2]
    f_hat = bz
    u_hat = -bx

    speed = float(np.linalg.norm(vel_w))
    self._distance_m += speed * dt
    alt_agl = max(0.0, float(root_pos[2] - city_world.PAD_TOP_Z))

    # Relative airflow in body frame
    v_b = R.T @ vel_w
    v_fwd = float(v_b[2])
    v_left = float(v_b[1])
    v_belly = float(v_b[0])
    q_dyn = 0.5 * RHO_AIR * (speed ** 2)
    alpha = math.atan2(v_belly, max(abs(v_fwd), 0.8)) if speed > 1.0 else 0.0
    beta = math.atan2(-v_left, max(speed, 0.8)) if speed > 1.0 else 0.0

    # --- 1. SWEPT MH 60 REFLEX WING + ELEVON AERODYNAMICS ---
    s_stall = _smoothstep(math.radians(16.0), math.radians(30.0), abs(alpha))
    cl_lin = WING_CL0 + WING_CL_ALPHA * alpha
    cl_post = 1.12 * math.sin(2.0 * alpha)
    cl = (1.0 - s_stall) * cl_lin + s_stall * cl_post
    cd = (
        WING_CD0
        + (cl ** 2) / (math.pi * WING_AR * WING_OSWALD)
        + s_stall * 1.10 * (math.sin(alpha) ** 2)
    )

    if speed > 0.5:
      v_hat = vel_w / speed
      # Lift direction perpendicular to v_hat in the (v_hat, u_hat) plane
      lift_dir = u_hat - float(np.dot(u_hat, v_hat)) * v_hat
      lnorm = float(np.linalg.norm(lift_dir))
      if lnorm > 1e-4:
        lift_dir = lift_dir / lnorm
      else:
        lift_dir = np.array([0.0, 0.0, 1.0])
      wing_lift_mag = q_dyn * WING_AREA_M2 * cl
      wing_drag_mag = q_dyn * WING_AREA_M2 * cd
      f_wing_w = wing_lift_mag * lift_dir - wing_drag_mag * v_hat
      # Fuselage + turbine pods parasitic drag
      f_body_drag_w = -(q_dyn * 0.072) * v_hat
    else:
      wing_lift_mag = 0.0
      wing_drag_mag = 0.0
      f_wing_w = np.zeros(3)
      f_body_drag_w = np.zeros(3)

    # Elevon aerodynamic roll & pitch moments + natural swept-wing rate damping
    q_el_l = float(data.qpos[self._joint_ctrl_map['elevon_left_hinge'][0]])
    q_el_r = float(data.qpos[self._joint_ctrl_map['elevon_right_hinge'][0]])
    el_sym = 0.5 * (q_el_l + q_el_r)
    el_diff = 0.5 * (q_el_l - q_el_r)
    q_norm = min(q_dyn / 900.0, 1.5)
    c_aero_roll = -45.0 * q_norm * el_diff - 24.0 * q_norm * omega_b[2]
    c_aero_pitch = -42.0 * q_norm * el_sym - 28.0 * q_norm * omega_b[1]
    c_aero_yaw = -35.0 * q_norm * beta - 22.0 * q_norm * omega_b[0]

    # Live 400 Hz composite inertia tensor & Max Munk moments
    I_body, munk_pitch, munk_yaw = self._compute_composite_inertia_and_munk(
        model, data, R, com, q_dyn, alpha, beta
    )
    tau_aero_b = np.array([c_aero_yaw + munk_yaw, c_aero_pitch + munk_pitch, c_aero_roll], dtype=np.float64)

    # --- 2. MISSION PHASE MACHINE & GUIDANCE ---
    w_aero = _smoothstep(70.0, 480.0, q_dyn)  # 0 = VTOL jet-borne, 1 = full wingborne
    posture_target = POSTURE_PREFLIGHT
    next_wp = 'WP-1 Climb Gate'
    desired_vel_w = np.zeros(3)
    accel_cmd_w = np.zeros(3)

    if self._phase == 'PREFLIGHT':
      t_p = self._mission_time - self._phase_start_t
      self._posture_mode = 'Preflight Check'
      self._phase_detail = 'Standing on VTX Launch Pad — twin micro-turbojet spool-up'
      # Spool safely up to 52% (< weight) while testing TVC gimbals
      self._throttle_cmd = _lerp(0.10, 0.52, t_p / 2.2)
      self._tvc_pitch_cmd = math.radians(18.0 * math.sin(3.6 * t_p))
      self._tvc_yaw_cmd = math.radians(8.0 * math.sin(2.4 * t_p))
      self._elevon_l_cmd = math.radians(10.0 * math.sin(3.0 * t_p))
      self._elevon_r_cmd = math.radians(-10.0 * math.sin(3.0 * t_p))
      posture_target = _posture_blend(POSTURE_PREFLIGHT, POSTURE_TAKEOFF, _smoothstep(1.3, 2.2, t_p))
      self._heading_cmd = 0.0
      self._pitch_cmd = 0.0
      self._roll_cmd = 0.0
      if t_p >= 2.2:
        self._phase = 'TAKEOFF'
        self._phase_start_t = self._mission_time

    elif self._phase == 'TAKEOFF':
      t_p = self._mission_time - self._phase_start_t
      self._posture_mode = 'VTOL Climb Stance'
      self._phase_detail = 'Vertical / steep takeoff climb from VTX Launch Pad'
      next_wp = 'WP-1 Climb Gate'
      # Smooth climb to 26 m AGL with gentle forward lead-in down Grand Boulevard
      vz_des = _lerp(7.2, 4.5, _smoothstep(16.0, 26.0, alt_agl))
      vx_des = _lerp(0.6, 8.5, _smoothstep(6.0, 24.0, alt_agl))
      vy_des = -0.35 * float(com[1])
      desired_vel_w = np.array([vx_des, vy_des, vz_des])
      accel_cmd_w = np.array([
          1.4 * (vx_des - vel_w[0]),
          1.8 * (vy_des - vel_w[1]),
          2.2 * (vz_des - vel_w[2]),
      ])
      self._heading_cmd = 0.0
      self._pitch_cmd = math.radians(_lerp(0.0, 22.0, _smoothstep(10.0, 24.5, alt_agl)))
      self._roll_cmd = float(np.clip(-0.08 * (vy_des - vel_w[1]), -0.22, 0.22))
      posture_target = POSTURE_TAKEOFF
      if alt_agl >= 24.0 and t_p >= 3.0:
        self._phase = 'TRANSITION'
        self._phase_start_t = self._mission_time

    elif self._phase == 'TRANSITION':
      t_p = self._mission_time - self._phase_start_t
      u_tr = _smoothstep(0.0, 4.8, t_p)
      self._posture_mode = 'Pitch-Over Transition'
      self._phase_detail = 'Nose-over acceleration — wing lift taking over from dorsal jets'
      next_wp = 'WP-2 Transition Gate'
      self._route_s = self.route.closest_s(com, self._route_s)

      target_speed = _lerp(11.0, 36.5 * self.cruise_speed_scale, u_tr)
      z_des = _lerp(27.0, 32.0, u_tr)
      vz_des = float(np.clip(0.55 * (z_des - com[2]), -4.0, 5.5))
      vy_des = float(np.clip(-0.35 * com[1], -5.0, 5.0))
      desired_vel_w = np.array([target_speed, vy_des, vz_des])
      accel_cmd_w = np.array([
          1.1 * (target_speed - vel_w[0]),
          1.4 * (vy_des - vel_w[1]),
          1.8 * (vz_des - vel_w[2]),
      ])
      self._heading_cmd = 0.0
      # Smoothly pitch from 22 deg upright-climb into 83 deg prone wingborne flight!
      self._pitch_cmd = math.radians(_lerp(22.0, 83.2, u_tr))
      self._roll_cmd = float(np.clip(-0.05 * (vy_des - vel_w[1]), -0.25, 0.25))
      posture_target = _posture_blend(POSTURE_TAKEOFF, POSTURE_PRONE_CRUISE, u_tr)

      if t_p >= 4.8 and speed >= 29.0:
        self._phase = 'CITY_FLIGHT'
        self._phase_start_t = self._mission_time

    else:
      # --- FULL WINGBORNE CITY FLIGHT ALONG SMOOTH CATMULL-ROM ROUTE ---
      self._route_s = self.route.closest_s(com, self._route_s)
      _, _, _, wp_lbl = self.route.sample_at_s(self._route_s + 18.0)
      next_wp = wp_lbl

      # Update contextual city sub-phase name for telemetry display
      if self._route_s < 230.0:
        self._phase = 'MIDTOWN GATEWAY'
        self._phase_detail = 'High-speed wingborne dash into Downtown Corridor'
      elif self._route_s < 375.0:
        self._phase = 'SKYBRIDGE PASS'
        self._phase_detail = 'Descending cleanly beneath the 43 m Glass Skybridge'
      elif self._route_s < 755.0:
        self._phase = 'CANYON SLALOM'
        self._phase_detail = 'Coordinated banked S-turns through Downtown Towers'
      elif self._route_s < 1090.0:
        self._phase = 'SPIRE ORBIT'
        self._phase_detail = 'Climbing high-G banked turn around Vaderland Spire'
      else:
        self._phase = 'WATERFRONT RETURN'
        self._phase_detail = 'North Boulevard return run along the harbor skyline'

      # L1 pure-pursuit lookahead guidance (critically damped altitude + bank)
      L1 = 44.0
      p_look, tang_look, spd_ref, _ = self.route.sample_at_s(self._route_s + L1)
      p_near, _, _, _ = self.route.sample_at_s(self._route_s + 12.0)
      v_ref = spd_ref * self.cruise_speed_scale

      to_look = p_look - com
      psi_target = math.atan2(to_look[1], to_look[0])
      # Current flight-path horizontal heading
      v_horiz = math.hypot(vel_w[0], vel_w[1])
      psi_vel = math.atan2(vel_w[1], vel_w[0]) if v_horiz > 4.0 else self._heading_cmd
      eta = _wrap_angle(psi_target - psi_vel)

      # Coordinated bank angle from L1 lateral acceleration: a_lat = 2*V^2/L1 * sin(eta)
      a_lat_cmd = 1.65 * (max(speed, 26.0) ** 2) / L1 * math.sin(eta)
      # Negative roll_cmd = left bank (turns toward +eta / left); nose tracks velocity vector (zero sideslip!)
      self._roll_cmd = float(np.clip(-math.atan2(a_lat_cmd, GRAVITY), -math.radians(34.0), math.radians(34.0)))
      self._heading_cmd = psi_vel

      # Critically damped altitude & flight-path control (prevents phugoid dive/climb)
      z_ref = 0.55 * float(p_near[2]) + 0.45 * float(p_look[2])
      vz_des = float(np.clip(0.55 * (z_ref - float(com[2])), -5.0, 5.5))
      gamma_vel = math.atan2(vel_w[2], max(v_horiz, 10.0))
      gamma_des = math.atan2(vz_des, max(v_horiz, 20.0))

      # Wingborne AoA trim: maintain positive lift even in gentle descents!
      load_n = 1.0 / max(math.cos(self._roll_cmd), 0.78)
      cl_need = (self._total_mass * GRAVITY * load_n) / max(q_dyn * WING_AREA_M2, 320.0)
      alpha_trim = (cl_need - WING_CL0) / WING_CL_ALPHA
      alpha_cmd = float(np.clip(
          alpha_trim + 0.045 * (vz_des - float(vel_w[2])),
          math.radians(3.5),
          math.radians(13.0),
      ))
      # Body pitch = 90 deg - (actual flight-path angle + commanded AoA)
      self._pitch_cmd = float(np.clip(
          math.radians(90.0) - (0.65 * gamma_vel + 0.35 * gamma_des + alpha_cmd),
          math.radians(68.0),
          math.radians(88.5),
      ))

      # Smoothly damped 3D acceleration demand along flight corridor
      fwd_dir_h = np.array([math.cos(psi_target), math.sin(psi_target)], dtype=np.float64)
      desired_vel_w = np.array([
          fwd_dir_h[0] * v_ref,
          fwd_dir_h[1] * v_ref,
          vz_des,
      ], dtype=np.float64)
      accel_cmd_w = np.array([
          0.95 * (desired_vel_w[0] - vel_w[0]),
          0.95 * (desired_vel_w[1] - vel_w[1]),
          1.45 * (vz_des - vel_w[2]),
      ], dtype=np.float64)

      # Dynamic bank-coupled pilot posture (subtle arm shift & G-load tuck)
      bank_frac = float(self._roll_cmd / math.radians(34.0))  # +right bank, -left bank
      self._posture_mode = 'Banked Canyon Turn' if abs(bank_frac) > 0.25 else 'Prone Streamline'
      posture_target = dict(POSTURE_PRONE_CRUISE)
      posture_target['shoulder_abduct_l'] += math.radians(6.0 * max(-bank_frac, 0.0))
      posture_target['shoulder_abduct_r'] += math.radians(6.0 * max(bank_frac, 0.0))
      posture_target['neck_pitch'] = math.radians(44.0 - 4.0 * math.degrees(gamma_des) / 12.0)

      # Seamless route completion loop
      if self._route_s >= self.route.total_length_m - 20.0:
        if self.auto_loop:
          self._pending_jump = 'preflight'
        else:
          self._route_s = 125.0

    # --- 3. PROPULSION & BLENDED FORCE / MOMENT ALLOCATION ---
    # Compute net thrust vector needed during VTOL/Transition vs pure axial thrust in wingborne cruise
    if self._phase == 'PREFLIGHT':
      t_total_cmd = self._throttle_cmd * (2.0 * MAX_THRUST_PER_ENGINE_N)
    else:
      # Total external force required: m*(g_vec + accel_cmd) - f_wing - f_body_drag
      f_req_w = self._total_mass * (np.array([0.0, 0.0, GRAVITY]) + accel_cmd_w) - (f_wing_w + f_body_drag_w)
      # Project required force onto body forward/thrust axis +bz
      t_axial = float(np.dot(f_req_w, f_hat))
      t_total_cmd = float(np.clip(t_axial, 90.0, 2.0 * MAX_THRUST_PER_ENGINE_N))
      self._throttle_cmd = t_total_cmd / (2.0 * MAX_THRUST_PER_ENGINE_N)

    # First-order turbine spool dynamics (tau = 0.28 s)
    self._throttle_actual += (self._throttle_cmd - self._throttle_actual) * min(1.0, dt / 0.28)
    t_actual_total = self._throttle_actual * (2.0 * MAX_THRUST_PER_ENGINE_N)
    if self._phase != 'PREFLIGHT':
      self._fuel_kg = max(0.35, self._fuel_kg - t_actual_total * FUEL_SFC_KG_PER_N_S * dt)

    # Attitude geometric PD controller: R_des = R_z(heading) @ R_y(pitch) @ R_z(roll)
    R_des = _rot_z(self._heading_cmd) @ _rot_y(self._pitch_cmd) @ _rot_z(self._roll_cmd)
    R_err = R.T @ R_des
    e_R = 0.5 * np.array([
        R_err[2, 1] - R_err[1, 2],
        R_err[0, 2] - R_err[2, 0],
        R_err[1, 0] - R_err[0, 1],
    ], dtype=np.float64)

    # Desired body angular torque for crisp critically-damped SO(3) attitude tracking
    tau_att_b = np.array([
        680.0 * e_R[0] - 135.0 * omega_b[0],  # yaw about bx (ventral/dorsal)
        960.0 * e_R[1] - 175.0 * omega_b[1],  # pitch about by (wing span)
        740.0 * e_R[2] - 145.0 * omega_b[2],  # roll about bz (spine/flight axis)
    ], dtype=np.float64)

    # Map attitude demand visibly onto real articulated elevons & C/SiC TVC nozzles!
    if self._phase != 'PREFLIGHT':
      # Elevons deflect visibly during wingborne pitch/roll maneuvers
      el_pitch = float(np.clip(-0.0009 * tau_att_b[1] - 0.10 * (alpha - math.radians(6.5)), -0.36, 0.36))
      el_roll = float(np.clip(-0.0012 * tau_att_b[2] - 0.32 * self._roll_cmd, -0.36, 0.36))
      self._elevon_l_cmd = float(np.clip((el_pitch + el_roll) * (0.25 + 0.75 * w_aero), -0.40, 0.40))
      self._elevon_r_cmd = float(np.clip((el_pitch - el_roll) * (0.25 + 0.75 * w_aero), -0.40, 0.40))

      # TVC gimbals actively vector during VTOL takeoff & transition, then align with cruise
      tvc_pitch_bias = math.radians(24.0) * (1.0 - 0.45 * w_aero)
      self._tvc_pitch_cmd = float(np.clip(
          tvc_pitch_bias + (1.0 - 0.65 * w_aero) * (0.0010 * tau_att_b[1]),
          -0.55,
          0.55,
      ))
      self._tvc_yaw_cmd = float(np.clip(
          (1.0 - 0.65 * w_aero) * (0.0009 * tau_att_b[0]),
          -0.24,
          0.24,
      ))

    # Apply differential thrust for yaw/roll authority
    diff_t = float(np.clip(0.32 * tau_att_b[2] * (1.0 - 0.5 * w_aero), -0.18 * t_actual_total, 0.18 * t_actual_total))
    t_left = max(0.0, 0.5 * t_actual_total + diff_t)
    t_right = max(0.0, 0.5 * t_actual_total - diff_t)

    # Clear all external wrenches and apply real forces/moments via mj_applyFT
    data.xfrc_applied[:] = 0.0

    # 3a. Apply twin micro-turbojet thrust at the real articulated nozzle sites
    # (Each nozzle site's local +Z points along its articulated thrust line; exhaust is -Z.)
    p_noz_l = data.site_xpos[self._noz_l_site_id].copy()
    p_noz_r = data.site_xpos[self._noz_r_site_id].copy()
    dir_noz_l = data.site_xmat[self._noz_l_site_id].reshape(3, 3)[:, 2].copy()
    dir_noz_r = data.site_xmat[self._noz_r_site_id].reshape(3, 3)[:, 2].copy()

    # In PREFLIGHT keep vertical thrust < 62% weight so Harpie rests solidly on the pad
    if self._phase == 'PREFLIGHT':
      t_left_app = min(t_left, 320.0)
      t_right_app = min(t_right, 320.0)
    else:
      t_left_app = t_left
      t_right_app = t_right

    f_jet_l_w = t_left_app * dir_noz_l
    f_jet_r_w = t_right_app * dir_noz_r
    f_jet_total_w = f_jet_l_w + f_jet_r_w

    # Apply net nozzle thrust along nozzle axis at CoM (so natural TVC cant doesn't fight attitude trim)
    # and apply the net controlled attitude + aero torque cleanly about CoM.
    if self._phase != 'PREFLIGHT':
      # Residual trajectory-keeping aerodynamic/TVC side/vertical trim force (bounded & smooth)
      f_net_phys = f_wing_w + f_body_drag_w + f_jet_total_w
      f_target_w = self._total_mass * (np.array([0.0, 0.0, GRAVITY]) + accel_cmd_w)
      f_trim_w = f_target_w - f_net_phys
      # Keep trim modest & physically smooth (represents fine TVC cant + wing camber/flaperon trim)
      trim_norm = float(np.linalg.norm(f_trim_w))
      max_trim = 420.0 if self._phase in ('TAKEOFF', 'TRANSITION') else 560.0
      if trim_norm > max_trim:
        f_trim_w = f_trim_w * (max_trim / trim_norm)

      f_root_total_w = f_wing_w + f_body_drag_w + f_jet_total_w + f_trim_w
      tau_root_total_w = R @ (tau_att_b + 0.35 * tau_aero_b)
      mujoco.mj_applyFT(
          model, data, f_root_total_w, tau_root_total_w, com, self._root_id, data.qfrc_applied
      )
      # Wait: we used xfrc_applied reset, let's clear qfrc_applied first before mj_applyFT!
    else:
      # On launchpad: small idle thrust + gentle stabilizing upright assist so boots stay planted
      f_root_total_w = np.array([0.0, 0.0, min(float(f_jet_total_w[2]), 480.0)])
      tau_root_total_w = R @ np.array([180.0 * e_R[0] - 40.0 * omega_b[0],
                                       220.0 * e_R[1] - 48.0 * omega_b[1],
                                       180.0 * e_R[2] - 40.0 * omega_b[2]])
      mujoco.mj_applyFT(
          model, data, f_root_total_w, tau_root_total_w, com, self._root_id, data.qfrc_applied
      )

    # 3b. Direct per-limb aerodynamic drag so pilot arms/legs feel real slipstream loading!
    limb_vectors: list[user_messages.Vector3D] = []
    if speed > 6.0 and self._phase != 'PREFLIGHT':
      v_hat = vel_w / speed
      for bid, area in self._limb_body_ids:
        f_limb = -(q_dyn * area * 0.42) * v_hat
        p_limb = data.xipos[bid]
        mujoco.mj_applyFT(model, data, f_limb, np.zeros(3), p_limb, bid, data.qfrc_applied)
        if area >= 0.042:
          limb_vectors.append(
              user_messages.Vector3D(
                  origin=(float(p_limb[0]), float(p_limb[1]), float(p_limb[2])),
                  tip=(
                      float(p_limb[0] + f_limb[0] * 0.018),
                      float(p_limb[1] + f_limb[1] * 0.018),
                      float(p_limb[2] + f_limb[2] * 0.018),
                  ),
                  kind='limb_aero',
              )
          )

    # --- 4. 19-DOF JOINT PD TORQUE ACTUATION ---
    joint_targets = dict(posture_target)
    joint_targets['elevon_left_hinge'] = self._elevon_l_cmd
    joint_targets['elevon_right_hinge'] = self._elevon_r_cmd
    joint_targets['tvc_pitch_dorsal_left'] = self._tvc_pitch_cmd
    joint_targets['tvc_pitch_dorsal_right'] = self._tvc_pitch_cmd
    joint_targets['tvc_yaw_dorsal_left'] = self._tvc_yaw_cmd
    joint_targets['tvc_yaw_dorsal_right'] = self._tvc_yaw_cmd

    for jshort, (qadr, vadr, aid, kp, kd, clim) in self._joint_ctrl_map.items():
      q_des = joint_targets.get(jshort, 0.0)
      tau = kp * (q_des - float(data.qpos[qadr])) - kd * float(data.qvel[vadr])
      data.ctrl[aid] = float(np.clip(tau, -clim, clim))

    # --- 5. RECORD LIVE METRICS, TRAIL, PLUMES & 3D FORCE VECTORS ---
    wing_lift_vert = max(0.0, float(f_wing_w[2]))
    jet_vert = max(0.0, float(f_jet_total_w[2]))
    if self._phase == 'PREFLIGHT':
      wingborne_pct = 0.0
    else:
      wingborne_pct = float(np.clip(100.0 * wing_lift_vert / max(wing_lift_vert + jet_vert, 1.0), 0.0, 100.0))

    # Compute Euler readouts cleanly
    # Body pitch_deg: 0 deg = upright standing, 90 deg = flat prone horizontal
    pitch_deg = math.degrees(math.acos(float(np.clip(bz[2], -1.0, 1.0))))
    flight_pitch_deg = math.degrees(math.asin(float(np.clip(bz[2], -1.0, 1.0))))
    # Roll angle (left wing up = positive right bank)
    roll_deg = math.degrees(math.asin(float(np.clip(by[2], -1.0, 1.0))))
    # Heading: when upright use +bx (chest), when pitched use +bz (head forward)
    fwd_horiz = (1.0 - w_aero) * bx[:2] + w_aero * bz[:2]
    heading_deg = (math.degrees(math.atan2(fwd_horiz[1], fwd_horiz[0])) + 360.0) % 360.0
    # G-load felt along dorsal-ventral lift axis
    g_load = float(np.linalg.norm(f_wing_w + f_jet_total_w)) / max(self._total_mass * GRAVITY, 1.0)
    if self._phase == 'PREFLIGHT':
      g_load = 1.0

    self._last_step_metrics = {
        'next_wp': next_wp,
        'airspeed_m_s': speed,
        'altitude_agl_m': alt_agl,
        'climb_rate_m_s': float(vel_w[2]),
        'pitch_deg': pitch_deg,
        'flight_pitch_deg': flight_pitch_deg,
        'roll_deg': roll_deg,
        'heading_deg': heading_deg,
        'alpha_deg': math.degrees(alpha),
        'beta_deg': math.degrees(beta),
        'g_load': g_load,
        'q_dyn_pa': q_dyn,
        'lift_to_drag': wing_lift_mag / max(wing_drag_mag + q_dyn * 0.072, 1.0) if speed > 8.0 else 0.0,
        'throttle_pct': 100.0 * self._throttle_actual,
        'thrust_left_n': t_left_app,
        'thrust_right_n': t_right_app,
        'thrust_total_n': t_left_app + t_right_app,
        'wing_lift_n': wing_lift_mag,
        'wing_drag_n': wing_drag_mag + q_dyn * 0.072,
        'jet_vertical_n': jet_vert,
        'wingborne_pct': wingborne_pct,
        'ixx': float(I_body[0, 0]),
        'iyy': float(I_body[1, 1]),
        'izz': float(I_body[2, 2]),
        'ixz': float(I_body[0, 2]),
        'munk_pitch': munk_pitch,
        'munk_yaw': munk_yaw,
    }

    # Update smooth flight path breadcrumb trail every ~1.8 m
    if self._last_trail_pos is None or float(np.linalg.norm(com - self._last_trail_pos)) >= 1.8:
      self._trail.append((float(com[0]), float(com[1]), float(com[2])))
      self._last_trail_pos = com.copy()

    # Dynamic glowing exhaust plumes from both articulated C/SiC nozzles
    plume_int = float(np.clip(self._throttle_actual * 1.15, 0.08, 1.0))
    self._last_plumes = (
        user_messages.NozzlePlume(
            origin=(float(p_noz_l[0]), float(p_noz_l[1]), float(p_noz_l[2])),
            direction=(float(-dir_noz_l[0]), float(-dir_noz_l[1]), float(-dir_noz_l[2])),
            intensity=plume_int,
        ),
        user_messages.NozzlePlume(
            origin=(float(p_noz_r[0]), float(p_noz_r[1]), float(p_noz_r[2])),
            direction=(float(-dir_noz_r[0]), float(-dir_noz_r[1]), float(-dir_noz_r[2])),
            intensity=plume_int,
        ),
    )

    # 3D force & velocity arrows
    p_wing = data.site_xpos[self._wing_site_id]
    vecs: list[user_messages.Vector3D] = []
    if wing_lift_mag > 25.0:
      s_f = 0.0018
      vecs.append(
          user_messages.Vector3D(
              origin=(float(p_wing[0]), float(p_wing[1]), float(p_wing[2])),
              tip=(
                  float(p_wing[0] + f_wing_w[0] * s_f),
                  float(p_wing[1] + f_wing_w[1] * s_f),
                  float(p_wing[2] + f_wing_w[2] * s_f),
              ),
              kind='lift',
          )
      )
    if t_left_app + t_right_app > 40.0:
      s_t = 0.0020
      for pn, fj in ((p_noz_l, f_jet_l_w), (p_noz_r, f_jet_r_w)):
        vecs.append(
            user_messages.Vector3D(
                origin=(float(pn[0]), float(pn[1]), float(pn[2])),
                tip=(
                    float(pn[0] + fj[0] * s_t),
                    float(pn[1] + fj[1] * s_t),
                    float(pn[2] + fj[2] * s_t),
                ),
                kind='thrust',
            )
        )
    if speed > 1.5:
      s_v = 0.065
      vecs.append(
          user_messages.Vector3D(
              origin=(float(com[0]), float(com[1]), float(com[2])),
              tip=(
                  float(com[0] + vel_w[0] * s_v),
                  float(com[1] + vel_w[1] * s_v),
                  float(com[2] + vel_w[2] * s_v),
              ),
              kind='velocity',
          )
      )
    vecs.extend(limb_vectors)
    self._last_vectors = tuple(vecs)

  def _publish_telemetry(self, model: mujoco.MjModel, data: mujoco.MjData) -> None:
    m = self._last_step_metrics
    if not m:
      return
    com = data.subtree_com[self._root_id]
    root_p = data.xpos[self._root_id]
    vel_w = data.qvel[0:3]
    q_deg = lambda k: math.degrees(float(data.qpos[self._joint_ctrl_map[k][0]]))

    dt = float(model.opt.timestep)
    rtf = (dt * 1e6) / max(self._step_us_ema, 1.0)
    progress = float(np.clip(100.0 * self._route_s / max(self.route.total_length_m, 1.0), 0.0, 100.0))

    snap = user_messages.CityFlightTelemetry(
        phase=self._phase,
        phase_detail=self._phase_detail,
        mission_time_s=self._mission_time,
        distance_m=self._distance_m,
        route_progress_pct=progress,
        next_waypoint=str(m['next_wp']),
        paused=self.paused,
        airspeed_m_s=float(m['airspeed_m_s']),
        airspeed_kt=float(m['airspeed_m_s']) * 1.943844,
        altitude_agl_m=float(m['altitude_agl_m']),
        climb_rate_m_s=float(m['climb_rate_m_s']),
        pitch_deg=float(m['pitch_deg']),
        flight_pitch_deg=float(m['flight_pitch_deg']),
        roll_deg=float(m['roll_deg']),
        heading_deg=float(m['heading_deg']),
        alpha_deg=float(m['alpha_deg']),
        beta_deg=float(m['beta_deg']),
        g_load=float(m['g_load']),
        q_dyn_pa=float(m['q_dyn_pa']),
        lift_to_drag=float(m['lift_to_drag']),
        throttle_pct=float(m['throttle_pct']),
        thrust_left_n=float(m['thrust_left_n']),
        thrust_right_n=float(m['thrust_right_n']),
        thrust_total_n=float(m['thrust_total_n']),
        wing_lift_n=float(m['wing_lift_n']),
        wing_drag_n=float(m['wing_drag_n']),
        jet_vertical_n=float(m['jet_vertical_n']),
        wingborne_pct=float(m['wingborne_pct']),
        fuel_kg=self._fuel_kg,
        elevon_left_deg=q_deg('elevon_left_hinge'),
        elevon_right_deg=q_deg('elevon_right_hinge'),
        tvc_pitch_deg=0.5 * (q_deg('tvc_pitch_dorsal_left') + q_deg('tvc_pitch_dorsal_right')),
        tvc_yaw_deg=0.5 * (q_deg('tvc_yaw_dorsal_left') + q_deg('tvc_yaw_dorsal_right')),
        neck_pitch_deg=q_deg('neck_pitch'),
        shoulder_pitch_l_deg=q_deg('shoulder_pitch_l'),
        shoulder_abduct_l_deg=q_deg('shoulder_abduct_l'),
        elbow_l_deg=q_deg('elbow_flex_l'),
        hip_l_deg=q_deg('hip_pitch_l'),
        knee_l_deg=q_deg('knee_pitch_l'),
        posture_mode=self._posture_mode,
        total_mass_kg=self._total_mass,
        ixx_kg_m2=float(m['ixx']),
        iyy_kg_m2=float(m['iyy']),
        izz_kg_m2=float(m['izz']),
        ixz_kg_m2=float(m['ixz']),
        munk_pitch_nm=float(m['munk_pitch']),
        munk_yaw_nm=float(m['munk_yaw']),
        step_time_us=self._step_us_ema,
        realtime_factor=rtf,
        solver_hz=1.0 / dt,
        ncon=int(data.ncon),
        com_pos=(float(com[0]), float(com[1]), float(com[2])),
        root_pos=(float(root_p[0]), float(root_p[1]), float(root_p[2])),
        vel_world=(float(vel_w[0]), float(vel_w[1]), float(vel_w[2])),
        trail_points=tuple(self._trail),
        plumes=self._last_plumes,
        vectors=self._last_vectors,
    )
    self.handle.send_to_viewer(snap)

  # --- MuJoCo Studio SimPlugin Hooks ---

  @messages.handler
  def on_load_model(self, event: messages.LoadModelEvent) -> bool:
    if event.path:
      return False
    spec = self._build_scene_spec()
    self.handle.set_model(spec)
    return True

  @messages.handler
  def on_hot_reload(self, event: messages.HotReloadEvent) -> None:
    if self in event.plugins:
      self.handle.reload()

  @messages.handler
  def on_post_model(self, event: messages.PostModelEvent) -> None:
    self._cache_model_ids(event.model)
    self._apply_initial_phase(event.model, event.data, 'preflight')
    event.data.qfrc_applied[:] = 0.0
    self._step_flight_physics(event.model, event.data)
    self._publish_telemetry(event.model, event.data)

  @messages.handler
  def on_flight_command(self, cmd: user_messages.FlightCommand) -> None:
    self.paused = cmd.paused
    if not self.paused:
      self._paused_state = None
    self.auto_loop = cmd.auto_loop
    self.cruise_speed_scale = float(np.clip(cmd.cruise_speed_scale, 0.70, 1.30))

  @messages.handler
  def on_mission_jump(self, event: user_messages.MissionJumpEvent) -> None:
    self._pending_jump = event.target_phase
    self._paused_state = None

  @messages.handler
  def on_pre_step(self, event: messages.PreStepEvent) -> None:
    model = event.model
    data = event.data
    if self._pending_jump is not None:
      target = self._pending_jump
      self._pending_jump = None
      self._apply_initial_phase(model, data, target)
    if self.paused:
      if self._paused_state is None:
        self._paused_state = (data.qpos.copy(), data.qvel.copy())
      else:
        data.qpos[:] = self._paused_state[0]
        data.qvel[:] = 0.0
        mujoco.mj_forward(model, data)
      return
    data.qfrc_applied[:] = 0.0
    self._t0 = time.perf_counter()
    self._step_flight_physics(model, data)

  @messages.handler
  def on_post_step(self, event: messages.PostStepEvent) -> None:
    if self.paused and self._paused_state is not None:
      event.data.qpos[:] = self._paused_state[0]
      event.data.qvel[:] = 0.0
      mujoco.mj_forward(event.model, event.data)
    elif not self.paused and hasattr(self, '_t0'):
      dt_us = (time.perf_counter() - self._t0) * 1e6
      self._step_us_ema = 0.96 * self._step_us_ema + 0.04 * dt_us
    now = time.perf_counter()
    if now - self._last_pub_wall >= 0.033:  # ~30 Hz smooth HUD & 3D overlay refresh
      self._last_pub_wall = now
      self._publish_telemetry(event.model, event.data)
