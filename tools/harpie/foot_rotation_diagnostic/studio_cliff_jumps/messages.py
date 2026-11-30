"""Shared messages for 33-DOF articulated Harpie cliff-jump & wingsuit-accommodation simulator."""

import dataclasses
from mujoco.studio import messages


@dataclasses.dataclass(frozen=True)
class JumpConfig(messages.Snapshot):
  """UI -> sim: jump scenario, pilot arm/body control inputs, muscle & wingsuit compliance."""

  jump_type: str = 'running_base_jump'
  arm_extension: float = 0.55       # 0 = tucked on grips, 1 = full outstretched wingsuit flare
  arm_asymmetry: float = 0.0        # -1 = left arm flared into slipstream, +1 = right arm flared
  leg_straddle: float = 0.35        # 0 = streamlined together, 1 = wide spread-eagle track
  muscle_compliance: float = 0.55   # 0 = stiff athletic hold, 1 = relaxed (limbs yield strongly to aero/G)
  use_cambered_aerofoils: bool = True
  auto_loop_s: float = 16.0


@dataclasses.dataclass(frozen=True)
class RestartJumpEvent(messages.Event):
  """UI -> sim: immediately re-launch the selected jump from the 500 m cliff."""


@dataclasses.dataclass(frozen=True)
class ForceVector3D:
  origin: tuple[float, float, float]
  tip: tuple[float, float, float]
  kind: str  # 'wing_aero' | 'winglet' | 'thrust' | 'limb_aero'


@dataclasses.dataclass(frozen=True)
class JumpTelemetry(messages.Snapshot):
  """sim -> UI: live 33-DOF solver kinematics, per-limb aero forces, wing flex & COM/foot metrics."""

  jump_type: str = 'running_base_jump'
  phase: str = 'exit_and_dive'
  sim_time: float = 0.0
  mujoco_version: str = ''
  total_mass_kg: float = 113.0
  internal_dofs: int = 33
  neq: int = 0
  ncon: int = 0
  altitude_m: float = 500.0
  drop_m: float = 0.0
  airspeed_m_s: float = 0.0
  vz_m_s: float = 0.0
  alpha_deg: float = 0.0
  pitch_deg: float = 90.0
  roll_deg: float = 0.0
  omega_mag: float = 0.0
  pilot_g_total: float = 1.0
  total_aero_n: float = 0.0
  limb_aero_n: float = 0.0
  total_thrust_n: float = 0.0
  wing_flex_l_deg: float = 0.0
  wing_flex_r_deg: float = 0.0
  wing_sweep_l_deg: float = 0.0
  elevon_left_deg: float = 0.0
  elevon_right_deg: float = 0.0
  tvc_pitch_deg: float = 0.0
  neck_pitch_deg: float = 0.0
  neck_yaw_deg: float = 0.0
  shldr_abd_l_deg: float = 0.0
  shldr_abd_r_deg: float = 0.0
  elbow_l_deg: float = 0.0
  hip_l_deg: float = 0.0
  hip_abd_l_deg: float = 0.0
  knee_l_deg: float = 0.0
  xpos: tuple[float, float, float] = (0.0, 0.0, 500.0)
  subtree_com: tuple[float, float, float] = (0.0, 0.0, 501.0)
  com_shift_mm: float = 0.0
  # Live 400 Hz composite articulated inertia tensor about subtree_com in root body frame (kg*m^2)
  ixx_kg_m2: float = 0.0
  iyy_kg_m2: float = 0.0
  izz_kg_m2: float = 0.0
  ixz_kg_m2: float = 0.0
  # Live 400 Hz posture-coupled Max Munk (1924) moments & effective fineness
  eff_body_len_m: float = 1.75
  munk_k_diff: float = 0.0
  munk_pitch_nm: float = 0.0
  munk_yaw_nm: float = 0.0
  # Live 400 Hz solver real-time performance
  step_time_us: float = 0.0
  realtime_factor: float = 0.0
  v_feet_rel_com_m_s: float = 0.0
  expected_omega_x_r_m_s: float = 0.0
  icr_dist_com_m: float = 0.0
  icr_dist_feet_m: float = 0.0
  force_vectors: tuple[ForceVector3D, ...] = ()
