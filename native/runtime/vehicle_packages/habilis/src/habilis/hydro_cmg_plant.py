"""Live 400 Hz MuJoCo dual-medium hydrodynamics, aerodynamics & scissored CMG plant for VTX JS-Habilis (R0.1).

Strictly compatible with VTX JS-Series MuJoCo conventions:
- `density="0" viscosity="0"` on `<option>` so MuJoCo never double-counts fluid forces.
- All hydrodynamic, aerodynamic, propulsion, and analytical CMG wrenches are injected
  explicitly via `mj.mj_applyFT(...)` into `d.qfrc_applied` (zeroing `d.qfrc_applied`
  and `d.xfrc_applied` every step).
- Right-handed VTX Z-up body frame: +X forward (nose), +Y port (left), +Z up.
  Pilot pitch convention: positive `theta_up_rad` = nose UP, negative = nose DOWN.
  Positive `phi_rad` = right-wing-down (CW looking forward along +X).
  Positive `psi_rad` = yaw left (CCW around +Z).

References:
- `02_physics_and_gyro_spec.md` (VTX JS-Habilis R0.1 specification)
- `src/vtx/water/datum.py` (`RHO_FRESHWATER_15C = 999.1 kg/m^3`, `G_SI = 9.80665 m/s^2`, `RHO_AIR_ISA = 1.225 kg/m^3`)
"""

from __future__ import annotations

import math
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable, Literal

import mujoco as mj
import numpy as np

# VTX SI datum constants (aligned with src/vtx/water/datum.py, read-only)
G_SI = 9.80665
RHO_FRESHWATER_15C = 999.1
NU_FRESHWATER_15C = 1.139e-6
RHO_SEAWATER_COASTAL = 1025.0
NU_SEAWATER_COASTAL = 1.19e-6
RHO_AIR_ISA = 1.225
P_ATM_SI = 101325.0
P_VAP_15C = 1705.0
DT_400HZ = 0.0025


def _clamp(val: float, lo: float, hi: float) -> float:
    return lo if val < lo else (hi if val > hi else val)


def _cross3(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    a0, a1, a2 = float(a[0]), float(a[1]), float(a[2])
    b0, b1, b2 = float(b[0]), float(b[1]), float(b[2])
    return np.array(
        [
            a1 * b2 - a2 * b1,
            a2 * b0 - a0 * b2,
            a0 * b1 - a1 * b0,
        ],
        dtype=np.float64,
    )


def _wrap_angle(rad: float) -> float:
    return (rad + math.pi) % (2.0 * math.pi) - math.pi


def mat_to_aero_euler(rot: np.ndarray) -> tuple[float, float, float]:
    """Extract (roll_phi, pitch_theta_up, yaw_psi) in radians from Z-up rotation matrix.

    Conventions:
    - `roll_phi > 0`: starboard down / port up (right-hand around +X).
    - `pitch_theta_up > 0`: nose UP (+X body tilted toward +Z world, i.e. R[2, 0] = +sin(theta_up)).
    - `yaw_psi > 0`: nose left / CCW around +Z world.
    """
    sin_theta = _clamp(float(rot[2, 0]), -1.0, 1.0)
    theta_up = math.asin(sin_theta)
    phi = math.atan2(float(rot[2, 1]), float(rot[2, 2]))
    psi = math.atan2(float(rot[1, 0]), float(rot[0, 0]))
    return phi, theta_up, psi


def aero_euler_to_quat_wxyz(roll_phi: float, pitch_theta_up: float, yaw_psi: float) -> np.ndarray:
    """Convert (roll_phi, pitch_theta_up, yaw_psi) to MuJoCo [w, x, y, z] quaternion.

    R = R_z(psi) @ R_y(-pitch_theta_up) @ R_x(roll_phi).
    """
    cr = math.cos(0.5 * roll_phi)
    sr = math.sin(0.5 * roll_phi)
    cp = math.cos(-0.5 * pitch_theta_up)
    sp = math.sin(-0.5 * pitch_theta_up)
    cy = math.cos(0.5 * yaw_psi)
    sy = math.sin(0.5 * yaw_psi)
    w = cy * cp * cr + sy * sp * sr
    x = cy * cp * sr - sy * sp * cr
    y = cy * sp * cr + sy * cp * sr
    z = sy * cp * cr - cy * sp * sr
    q = np.array([w, x, y, z], dtype=np.float64)
    return q / max(float(np.linalg.norm(q)), 1e-12)


def myring_radius(
    s: np.ndarray | float,
    length_m: float = 4.800,
    r_max: float = 0.400,
    a_m: float = 1.632,
    n_exp: float = 1.45,
    b_m: float = 0.480,
    c_m: float = 2.688,
    tail_half_angle_deg: float = 10.0,
) -> np.ndarray:
    """Exact 3-segment Myring (1976) laminar torpedo body-of-revolution radius r(s)."""
    s_arr = np.asarray(s, dtype=np.float64)
    s_clamped = np.clip(s_arr, 0.0, length_m)
    r = np.zeros_like(s_clamped, dtype=np.float64)

    # Nose: 0 <= s <= a
    m_nose = s_clamped <= a_m
    if np.any(m_nose):
        xi = (s_clamped[m_nose] - a_m) / a_m
        r[m_nose] = r_max * np.power(np.maximum(0.0, 1.0 - xi * xi), 1.0 / n_exp)

    # Parallel midbody: a < s <= a + b
    m_mid = (s_clamped > a_m) & (s_clamped <= a_m + b_m)
    if np.any(m_mid):
        r[m_mid] = r_max

    # Cubic tail: a + b < s <= L
    m_tail = s_clamped > a_m + b_m
    if np.any(m_tail):
        u = s_clamped[m_tail] - (a_m + b_m)
        tan_t = math.tan(math.radians(tail_half_angle_deg))
        c2 = c_m * c_m
        c3 = c2 * c_m
        r_tail = (
            r_max
            - (3.0 * r_max / c2 - tan_t / c_m) * (u * u)
            + (2.0 * r_max / c3 - tan_t / c2) * (u * u * u)
        )
        r[m_tail] = np.maximum(0.0, r_tail)

    return r


@dataclass
class HabilisWaterEnv:
    """Configurable VTX dual-medium water environment (RicochetLakeWorld or Vaderland 33)."""

    name: str = "ricochet_lake_seawater"
    z_surf: float = 0.0  # 0.0 m (RicochetLakeWorld) or +7.0 m (Vaderland 33)
    water_depth_m: float = 10.50  # 10.50 m (RicochetLakeWorld) or 6.10 m (Vaderland 33)
    rho_water: float = RHO_SEAWATER_COASTAL  # 1025.0 seawater or 999.1 VTX freshwater
    nu_water: float = NU_SEAWATER_COASTAL
    rho_air: float = RHO_AIR_ISA
    g: float = G_SI
    p_atm: float = P_ATM_SI
    p_vap: float = P_VAP_15C

    # Optional wave model (travelling or standing)
    wave_amp_m: float = 0.0
    wave_period_s: float = 3.2
    wave_dir_rad: float = 0.0
    wave_standing: bool = False

    # Uniform background current (world m/s)
    current_vel_world: tuple[float, float, float] = (0.0, 0.0, 0.0)

    # Optional Burgers-Rott whirlpool (matches RicochetLakeWorld 7.5 m/s swirl)
    whirlpool_enabled: bool = False
    whirlpool_center_xy: tuple[float, float] = (0.0, 0.0)
    whirlpool_core_radius_m: float = 12.0
    whirlpool_max_swirl_mps: float = 7.5
    whirlpool_sink_mps: float = 0.25

    @property
    def z_bed(self) -> float:
        return self.z_surf - self.water_depth_m

    @classmethod
    def ricochet_lake_seawater(cls, **overrides: Any) -> "HabilisWaterEnv":
        return cls(
            name="ricochet_lake_seawater",
            z_surf=0.0,
            water_depth_m=10.50,
            rho_water=RHO_SEAWATER_COASTAL,
            nu_water=NU_SEAWATER_COASTAL,
            **overrides,
        )

    @classmethod
    def ricochet_lake_freshwater(cls, **overrides: Any) -> "HabilisWaterEnv":
        return cls(
            name="ricochet_lake_freshwater",
            z_surf=0.0,
            water_depth_m=10.50,
            rho_water=RHO_FRESHWATER_15C,
            nu_water=NU_FRESHWATER_15C,
            **overrides,
        )

    @classmethod
    def vaderland_seawater(cls, **overrides: Any) -> "HabilisWaterEnv":
        return cls(
            name="vaderland_33_seawater",
            z_surf=7.0,
            water_depth_m=6.10,
            rho_water=RHO_SEAWATER_COASTAL,
            nu_water=NU_SEAWATER_COASTAL,
            **overrides,
        )

    @classmethod
    def vaderland_freshwater(cls, **overrides: Any) -> "HabilisWaterEnv":
        return cls(
            name="vaderland_33_freshwater",
            z_surf=7.0,
            water_depth_m=6.10,
            rho_water=RHO_FRESHWATER_15C,
            nu_water=NU_FRESHWATER_15C,
            **overrides,
        )

    @property
    def is_calm_uniform(self) -> bool:
        return self.wave_amp_m <= 1e-9 and not (
            self.whirlpool_enabled and self.whirlpool_max_swirl_mps > 1e-6
        )

    def sample_point_scalar(
        self, pt_world: np.ndarray, t: float
    ) -> tuple[float, float, float, float]:
        """Fast single-point water elevation & velocity (eta, vx, vy, vz)."""
        if self.is_calm_uniform:
            cv = self.current_vel_world
            return self.z_surf, cv[0], cv[1], cv[2]
        eta, _, vel, _ = self.sample_points(pt_world[None, :], t)
        return float(eta[0]), float(vel[0, 0]), float(vel[0, 1]), float(vel[0, 2])

    def sample_points(
        self, pts_world: np.ndarray, t: float
    ) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
        """Vectorized water surface elevation, bed Z, velocity, and acceleration at (N, 3) points."""
        n = pts_world.shape[0]
        if self.is_calm_uniform:
            eta = np.full(n, self.z_surf, dtype=np.float64)
            z_bed = np.full(n, self.z_bed, dtype=np.float64)
            vel = np.empty((n, 3), dtype=np.float64)
            cv = self.current_vel_world
            vel[:, 0] = cv[0]
            vel[:, 1] = cv[1]
            vel[:, 2] = cv[2]
            acc = np.zeros((n, 3), dtype=np.float64)
            return eta, z_bed, vel, acc

        x = pts_world[:, 0]
        y = pts_world[:, 1]
        z = pts_world[:, 2]

        eta = np.full(n, self.z_surf, dtype=np.float64)
        z_bed = np.full(n, self.z_bed, dtype=np.float64)
        vel = np.empty((n, 3), dtype=np.float64)
        cv = self.current_vel_world
        vel[:, 0] = cv[0]
        vel[:, 1] = cv[1]
        vel[:, 2] = cv[2]
        acc = np.zeros((n, 3), dtype=np.float64)

        if self.wave_amp_m > 1e-9 and self.wave_period_s > 0.1:
            omega = 2.0 * math.pi / self.wave_period_s
            k = (omega * omega) / self.g
            cx = math.cos(self.wave_dir_rad)
            cy = math.sin(self.wave_dir_rad)
            proj = x * cx + y * cy
            depth_below = np.maximum(0.0, self.z_surf - z)
            atten = np.exp(-k * np.minimum(depth_below, 25.0))
            if self.wave_standing:
                cos_kx = np.cos(k * proj)
                sin_kx = np.sin(k * proj)
                cos_wt = math.cos(omega * t)
                sin_wt = math.sin(omega * t)
                eta += self.wave_amp_m * cos_kx * cos_wt
                # Standing-wave linear orbital velocity & acceleration
                u_h = -self.wave_amp_m * omega * sin_kx * sin_wt * atten
                w_v = -self.wave_amp_m * omega * cos_kx * sin_wt * atten
                a_h = -self.wave_amp_m * omega * omega * sin_kx * cos_wt * atten
                a_v = -self.wave_amp_m * omega * omega * cos_kx * cos_wt * atten
                vel[:, 0] += u_h * cx
                vel[:, 1] += u_h * cy
                vel[:, 2] += w_v
                acc[:, 0] += a_h * cx
                acc[:, 1] += a_h * cy
                acc[:, 2] += a_v
            else:
                phase = k * proj - omega * t
                cos_p = np.cos(phase)
                sin_p = np.sin(phase)
                eta += self.wave_amp_m * cos_p
                u_h = self.wave_amp_m * omega * cos_p * atten
                w_v = self.wave_amp_m * omega * sin_p * atten
                a_h = self.wave_amp_m * omega * omega * sin_p * atten
                a_v = -self.wave_amp_m * omega * omega * cos_p * atten
                vel[:, 0] += u_h * cx
                vel[:, 1] += u_h * cy
                vel[:, 2] += w_v
                acc[:, 0] += a_h * cx
                acc[:, 1] += a_h * cy
                acc[:, 2] += a_v

        if self.whirlpool_enabled and self.whirlpool_max_swirl_mps > 1e-6:
            dx = x - self.whirlpool_center_xy[0]
            dy = y - self.whirlpool_center_xy[1]
            r = np.hypot(dx, dy)
            rc = max(self.whirlpool_core_radius_m, 0.5)
            rn = r / rc
            # Burgers-Rott peak at r = rc: 1.3979 * (1 - exp(-1.2564)) = 1.000
            exp_term = np.exp(-1.2564 * rn * rn)
            v_theta = np.where(
                rn > 1e-4,
                self.whirlpool_max_swirl_mps * (1.3979 / np.maximum(rn, 1e-4)) * (1.0 - exp_term),
                self.whirlpool_max_swirl_mps * 1.3979 * 1.2564 * rn,
            )
            inv_r = 1.0 / np.maximum(r, 1e-4)
            # Counter-clockwise swirl (-dy/r, +dx/r)
            vel[:, 0] += -v_theta * dy * inv_r
            vel[:, 1] += v_theta * dx * inv_r
            vel[:, 2] += -self.whirlpool_sink_mps * exp_term
            # Free-surface depression inside vortex funnel (bounded)
            eta -= np.minimum(0.35 * (v_theta * v_theta) / self.g, 0.85)

        return eta, z_bed, vel, acc


@dataclass
class HabilisParams:
    """Locked R0.1 physical parameters from 02_physics_and_gyro_spec.md."""

    length_m: float = 4.800
    diameter_m: float = 0.800
    r_max_m: float = 0.400
    v_outer_m3: float = 1.3569
    v_disp_sealed_m3: float = 1.29614  # yields 1328.54 kg seawater (+3.63%) & 1294.97 kg freshwater (+1.01%)
    cb_body_m: tuple[float, float, float] = (0.3219, 0.0, 0.0)
    frontal_area_m2: float = math.pi * 0.400 * 0.400  # 0.502655 m^2
    s_wet_hull_m2: float = 8.366
    form_factor_hull: float = 1.1345
    form_factor_app: float = 1.30
    junction_allowance: float = 1.04
    delta_cf: float = 2.0e-4
    cd_crossflow_hull: float = 0.85

    # Nominal trim ballast (40 L already inside compiled 1,282 kg wet mass; range 0..90 L)
    nominal_ballast_l: float = 40.0
    max_ballast_l: float = 90.0
    ballast_cg_body_m: tuple[float, float, float] = (0.515, 0.0, -0.065)

    # Lamb (1932) L/D = 6.00 bare-hull added mass + wing added mass
    ma_hull_x_kg: float = 60.0
    ma_hull_y_kg: float = 1218.4
    ma_hull_z_kg: float = 1218.4
    ia_hull_x_kgm2: float = 8.0
    ia_hull_y_kgm2: float = 1199.1
    ia_hull_z_kgm2: float = 1199.1
    ma_wing_z_deployed_kg: float = 140.0
    ma_wing_z_swept_kg: float = 35.0
    ia_wing_x_deployed_kgm2: float = 48.0
    ia_wing_x_swept_kgm2: float = 18.0
    munk_viscous_relief: float = 0.35

    # Main hydro-wings (2x tapered NACA 0010, cam-coupled sweep + retract)
    wing_root_x_m: float = 0.100
    wing_root_y_m: float = 0.380
    wing_sweep_deployed_rad: float = math.radians(20.0)
    wing_sweep_swept_rad: float = math.radians(58.0)
    wing_retract_max_m: float = 0.255
    wing_pitch_limit_rad: float = math.radians(18.0)
    wing_area_deployed_total_m2: float = 0.431
    wing_area_swept_total_m2: float = 0.231
    wing_swet_deployed_total_m2: float = 0.880
    wing_swet_swept_total_m2: float = 0.472
    wing_span_deployed_m: float = 2.100
    wing_span_swept_m: float = 1.260
    wing_chord_mean_m: float = 0.310
    oswald_e: float = 0.80

    # Cruciform X-tail (4x at +/-45, +/-135 deg)
    xtail_hub_x_m: float = -1.680
    xtail_area_total_m2: float = 0.330
    xtail_swet_total_m2: float = 0.680
    xtail_chord_m: float = 0.220
    xtail_limit_rad: float = math.radians(25.0)

    # Coaxial 7+5 shrouded tail pump-jet
    shroud_x_m: float = -2.150
    shroud_radius_m: float = 0.240
    shroud_swet_m2: float = 0.720
    jet_annulus_area_m2: float = 0.1144
    p_cont_shaft_w: float = 320000.0
    p_boost_shaft_w: float = 450000.0
    boost_duration_s: float = 15.0
    eta_elec: float = 0.93
    eta_prop_submerged: float = 0.86
    eta_prop_surface: float = 0.78
    battery_kwh: float = 100.0
    diff_roll_kick_max_nm: float = 1200.0
    nominal_rotor_rpm: float = 1800.0

    # ISA dry hull aerodynamic drag areas
    aero_cda_x_m2: float = 0.115
    aero_cda_yz_m2: float = 2.80

    # Dual-gimbal scissored CMG
    cmg_rotor_inertia_kgm2: float = 0.9501
    cmg_rpm: float = 10000.0
    cmg_gimbal_limit_rad: float = math.radians(60.0)
    cmg_slew_limit_rad_s: float = 3.00
    cmg_brake_release_s: float = 0.015
    cmg_desat_rate_max_rad_s: float = 0.25

    # Inner cockpit cradle
    cradle_torque_limit_nm: float = 180.0
    cradle_sport_bank_limit_rad: float = math.radians(30.0)


@dataclass
class ControlCommand:
    """High-level pilot / autopilot command input to HabilisPlant."""

    throttle: float = 0.0  # [-1.0, 1.0] (negative = reverse)
    overboost: bool = False  # True -> 450 kW (15 s budget), False -> 320 kW
    pitch_cmd_rad: float = 0.0  # Desired nose-up pitch (+ = nose up, - = nose down)
    roll_cmd_rad: float = 0.0  # Desired bank angle in LOCK/SPORT (+ = right wing down)
    yaw_cmd: float = 0.0  # [-1.0, 1.0] direct rudder/yaw (+ = yaw left/CCW)
    roll_rate_cmd_rad_s: float = 0.0  # Active barrel-roll rate target in FREE-ROLL
    wing_sweep_mode: Literal["AUTO", "DEPLOY", "SWEEP"] = "AUTO"
    wing_collective_rad: float | None = None  # Optional direct wing pitch override (+ = nose up lift)
    wing_diff_rad: float | None = None  # Optional direct differential wing roll override
    xtail_pitch_rad: float | None = None  # Optional direct X-tail pitch override
    xtail_yaw_rad: float | None = None  # Optional direct X-tail yaw override
    xtail_roll_rad: float | None = None  # Optional direct X-tail roll override
    cmg_mode: Literal["LOCK", "SPORT", "FREE-ROLL", "OFF"] = "LOCK"
    cradle_mode: Literal["HORIZON-LOCK", "SPORT-BANK", "HULL-LOCK"] = "HORIZON-LOCK"
    trim_ballast_l: float = 40.0  # [0.0, 90.0] L; 40.0 = nominal race trim, 0.0 = emergency blow
    depth_hold_m: float | None = None  # Optional active depth hold (m below z_surf)
    skim_hold: bool = False  # Active over-water foil-assisted skim height/trim hold
    desaturate_cmg: bool = True  # Outer-loop CMG momentum desaturation
    zero_power: bool = False  # Hard 0 W power fail-safe (disables thrust, CMG, servos)


@dataclass
class CMGState:
    gamma_x: float = 0.0
    gamma_y: float = 0.0
    gamma_dot_x: float = 0.0
    gamma_dot_y: float = 0.0
    brake_locked_y: bool = False
    brake_release_timer_s: float = 0.0
    was_free_rolling: bool = False
    arresting: bool = False
    arrest_start_t: float | None = None
    tau_cmg_body: np.ndarray = field(default_factory=lambda: np.zeros(3, dtype=np.float64))
    h_net_body: np.ndarray = field(default_factory=lambda: np.zeros(3, dtype=np.float64))
    gimbal_power_w: float = 0.0  # positive = motoring, negative = regenerating


class CMGController:
    """Exact 3D Scissored Dual-Gimbal CMG Controller with zero yaw cross-coupling.

    Kinematics (exact match to 02_physics_and_gyro_spec.md §4.1):
      H_net(gx, gy) = [ 2*H*sin(gy),  -2*H*sin(gx)*cos(gy),  0 ]^T
      dH_net/dt     = [ 2*H*cos(gy)*gy_dot,
                       -2*H*cos(gx)*cos(gy)*gx_dot + 2*H*sin(gx)*sin(gy)*gy_dot,
                        0 ]^T
      tau_CMG_hull  = -dH_net/dt - omega_b x H_net
    """

    def __init__(self, h_single_nms: float, params: HabilisParams) -> None:
        self.h_single = float(h_single_nms)
        self.two_h = 2.0 * self.h_single
        self.params = params
        self.state = CMGState()

    def reset(self, gamma_x: float = 0.0, gamma_y: float = 0.0) -> None:
        self.state = CMGState(gamma_x=float(gamma_x), gamma_y=float(gamma_y))
        self.state.h_net_body = self.h_net(self.state.gamma_x, self.state.gamma_y)

    def h_net(self, gx: float, gy: float) -> np.ndarray:
        return np.array(
            [
                self.two_h * math.sin(gy),
                -self.two_h * math.sin(gx) * math.cos(gy),
                0.0,
            ],
            dtype=np.float64,
        )

    def precession_torque_from_rates(
        self, gx: float, gy: float, gx_dot: float, gy_dot: float
    ) -> np.ndarray:
        """Return -dH_net/dt in body frame (exact 2-axis roll+pitch, tau_z === 0)."""
        tau_x = -self.two_h * math.cos(gy) * gy_dot
        tau_y = (
            self.two_h * math.cos(gx) * math.cos(gy) * gx_dot
            - self.two_h * math.sin(gx) * math.sin(gy) * gy_dot
        )
        return np.array([tau_x, tau_y, 0.0], dtype=np.float64)

    def solve_gimbal_rates(
        self, gx: float, gy: float, tau_x_des: float, tau_y_des: float
    ) -> tuple[float, float]:
        """Exact non-singular inverse Jacobian for |gx|, |gy| <= 60 deg."""
        lim = self.params.cmg_gimbal_limit_rad
        rmax = self.params.cmg_slew_limit_rad_s
        cos_gy = max(math.cos(gy), 0.25)
        cos_gx = max(math.cos(gx), 0.25)

        gy_dot = _clamp(-tau_x_des / (self.two_h * cos_gy), -rmax, rmax)

        # Soft stop limiting near +/- 60 deg so gimbal decelerates smoothly
        margin = math.radians(2.5)
        if gy > lim - margin and gy_dot > 0.0:
            gy_dot *= max(0.0, (lim - gy) / margin)
        elif gy < -lim + margin and gy_dot < 0.0:
            gy_dot *= max(0.0, (lim + gy) / margin)

        gx_dot = _clamp(
            (tau_y_des + self.two_h * math.sin(gx) * math.sin(gy) * gy_dot)
            / (self.two_h * cos_gx * cos_gy),
            -rmax,
            rmax,
        )
        if gx > lim - margin and gx_dot > 0.0:
            gx_dot *= max(0.0, (lim - gx) / margin)
        elif gx < -lim + margin and gx_dot < 0.0:
            gx_dot *= max(0.0, (lim + gx) / margin)

        return gx_dot, gy_dot

    def step(
        self,
        dt: float,
        t: float,
        cmd: ControlCommand,
        phi: float,
        theta_up: float,
        omega_b: np.ndarray,
        is_airborne: bool,
        can_desat: bool,
        pitch_target_rad: float | None = None,
    ) -> tuple[np.ndarray, float, float, float]:
        """Compute gimbal rates, advance gimbal angles, and return (tau_cmg_body, desat_roll_trim, desat_pitch_trim, gimbal_power_w)."""
        st = self.state
        p, q, _r = float(omega_b[0]), float(omega_b[1]), float(omega_b[2])
        lim = self.params.cmg_gimbal_limit_rad
        theta_ref = cmd.pitch_cmd_rad if pitch_target_rad is None else pitch_target_rad

        if cmd.zero_power or cmd.cmg_mode == "OFF":
            st.gamma_dot_x = 0.0
            st.gamma_dot_y = 0.0
            st.brake_locked_y = True
            st.h_net_body = self.h_net(st.gamma_x, st.gamma_y)
            st.tau_cmg_body = np.zeros(3, dtype=np.float64)
            st.gimbal_power_w = 0.0
            return st.tau_cmg_body.copy(), 0.0, 0.0, 0.0

        desat_roll_bias_nm = 0.0
        desat_pitch_bias_nm = 0.0
        gx_dot = 0.0
        gy_dot = 0.0

        if cmd.cmg_mode == "FREE-ROLL":
            if abs(cmd.roll_rate_cmd_rad_s) > 0.05:
                # Active barrel-roll spin: Y-gimbal electromagnetic brake LOCKS gamma_dot_y = 0
                st.brake_locked_y = True
                st.was_free_rolling = True
                st.arresting = False
                st.brake_release_timer_s = 0.0
                # Lightly damp pitch rate without fighting hull roll orientation
                tau_y_des = -2200.0 * q
                gx_dot, _ = self.solve_gimbal_rates(st.gamma_x, st.gamma_y, 0.0, tau_y_des)
                gy_dot = 0.0
            else:
                # Stick released -> brake release latency (15 ms) then regenerative snap-arrest
                if st.was_free_rolling and not st.arresting:
                    st.brake_release_timer_s += dt
                    if st.brake_release_timer_s >= self.params.cmg_brake_release_s - 1e-9:
                        st.brake_locked_y = False
                        st.arresting = True
                        st.arrest_start_t = t
                    else:
                        st.brake_locked_y = True
                if st.brake_locked_y:
                    gx_dot, gy_dot = 0.0, 0.0
                else:
                    # Pure high-authority regenerative rate arrest down to < 3.5 deg/s
                    # (do not slam phi back across 180 deg before roll rate is arrested!)
                    if st.arresting or abs(p) > math.radians(3.5):
                        tau_x_des = -5200.0 * p
                        if abs(p) < math.radians(3.5):
                            st.was_free_rolling = False
                            st.arresting = False
                    else:
                        phi_err = _wrap_angle(phi - cmd.roll_cmd_rad)
                        tau_x_des = -1800.0 * _clamp(phi_err, -0.35, 0.35) - 2400.0 * p
                    tau_y_des = 6000.0 * (theta_up - theta_ref) - 2600.0 * q
                    gx_dot, gy_dot = self.solve_gimbal_rates(
                        st.gamma_x, st.gamma_y, tau_x_des, tau_y_des
                    )
        else:
            st.brake_locked_y = False
            st.was_free_rolling = False
            st.arresting = False
            st.brake_release_timer_s = 0.0
            phi_err = _wrap_angle(phi - cmd.roll_cmd_rad)
            theta_err = theta_up - theta_ref

            if cmd.cmg_mode == "LOCK":
                if is_airborne:
                    kp_phi, kd_phi = 15500.0, 2500.0
                    kp_th, kd_th = 18000.0, 5200.0
                elif cmd.desaturate_cmg and can_desat:
                    # Cooperative submerged cruise/desat: strong roll disturbance rejection
                    # while hydro-surfaces share steady roll/pitch trim so gimbals unwind cleanly
                    kp_phi = 7500.0
                    kd_phi = 2200.0
                    kp_th = 2400.0
                    kd_th = 1800.0
                    phi_err = _clamp(phi_err, -0.25, 0.25)
                    theta_err = _clamp(theta_err, -0.15, 0.15)
                else:
                    # Full-authority wave-slam rejection (3,200 N*m pulse -> <10 deg vs ~40 deg passive)
                    kp_phi, kd_phi = 15500.0, 2500.0
                    kp_th, kd_th = 12000.0, 4200.0
            else:
                # SPORT mode: crisp bank-to-turn roll tracking; release pitch-axis authority when
                # banked into a hydro-carve turn so body-Y turn rate q is not opposed by CMG
                kp_phi = 9500.0
                kd_phi = 1900.0
                bank_pitch_scale = 0.0 if cmd.xtail_pitch_rad is not None else (math.cos(phi) ** 2)
                kp_th = 7500.0 * bank_pitch_scale
                kd_th = 2800.0 * bank_pitch_scale

            tau_x_des = -kp_phi * phi_err - kd_phi * p
            tau_y_des = +kp_th * theta_err - kd_th * q
            gx_dot, gy_dot = self.solve_gimbal_rates(
                st.gamma_x, st.gamma_y, tau_x_des, tau_y_des
            )

        # Outer-loop desaturation when in water, not actively arresting, and |gamma| > deadband
        if (
            cmd.desaturate_cmg
            and can_desat
            and not st.brake_locked_y
            and not st.arresting
            and abs(p) < math.radians(15.0)
        ):
            r_desat = self.params.cmg_desat_rate_max_rad_s
            rmax = self.params.cmg_slew_limit_rad_s
            if abs(st.gamma_y) > math.radians(0.5):
                gy_desat = _clamp(-2.4 * st.gamma_y, -r_desat, r_desat)
                gy_dot = _clamp(gy_dot + gy_desat, -rmax, rmax)
                # Hydrodynamic surfaces counter the small desaturation bleed torque
                desat_roll_bias_nm = +self.two_h * math.cos(st.gamma_y) * gy_desat
            if abs(st.gamma_x) > math.radians(0.5):
                gx_desat = _clamp(-2.4 * st.gamma_x, -r_desat, r_desat)
                gx_dot = _clamp(gx_dot + gx_desat, -rmax, rmax)
                desat_pitch_bias_nm = -self.two_h * math.cos(st.gamma_x) * math.cos(st.gamma_y) * gx_desat

        # Integrate gimbal angles with hard mechanical stop clamping
        gx_next = _clamp(st.gamma_x + gx_dot * dt, -lim, lim)
        gy_next = _clamp(st.gamma_y + gy_dot * dt, -lim, lim)
        gx_dot_eff = (gx_next - st.gamma_x) / dt
        gy_dot_eff = (gy_next - st.gamma_y) / dt

        # Midpoint kinematics for second-order work-energy conservation
        gx_mid = 0.5 * (st.gamma_x + gx_next)
        gy_mid = 0.5 * (st.gamma_y + gy_next)
        h_mid = self.h_net(gx_mid, gy_mid)
        tau_prec = self.precession_torque_from_rates(gx_mid, gy_mid, gx_dot_eff, gy_dot_eff)
        # Exact 3D Euler reaction torque: tau_CMG = -dH_net/dt - omega_b x H_net
        tau_coriolis = -_cross3(omega_b, h_mid)
        tau_total = tau_prec + tau_coriolis

        # Mechanical power supplied BY gimbal motors into hull-CMG system (tau_cmg . omega_b):
        # positive = motoring (accelerating hull), negative = regenerative braking (arresting hull)!
        # Note (omega_b x H_mid) . omega_b == 0 identically.
        gimbal_power_w = float(
            tau_total[0] * omega_b[0] + tau_total[1] * omega_b[1] + tau_total[2] * omega_b[2]
        )

        st.gamma_x = gx_next
        st.gamma_y = gy_next
        st.gamma_dot_x = gx_dot_eff
        st.gamma_dot_y = gy_dot_eff
        st.h_net_body = self.h_net(gx_next, gy_next)
        st.tau_cmg_body = tau_total
        st.gimbal_power_w = gimbal_power_w
        return tau_total, desat_roll_bias_nm, desat_pitch_bias_nm, gimbal_power_w


@dataclass
class EnergyLedger:
    """Work-energy closure ledger tracking mechanical + electrical/CMG channels at 400 Hz."""

    e_mech_start_j: float = 0.0
    e_mech_now_j: float = 0.0
    ke_rigid_j: float = 0.0
    pe_grav_j: float = 0.0

    # Cumulative work done ON the MuJoCo rigid-body system (Joules)
    w_buoyancy_j: float = 0.0
    w_hydro_drag_lift_j: float = 0.0
    w_added_mass_j: float = 0.0
    w_slamming_j: float = 0.0
    w_aero_j: float = 0.0
    w_propulsion_j: float = 0.0
    w_cmg_hull_j: float = 0.0
    w_actuators_j: float = 0.0
    w_passive_joints_j: float = 0.0
    w_external_dist_j: float = 0.0

    # Electrical & CMG regenerative energy accounting (Joules)
    e_bus_prop_drawn_j: float = 0.0
    e_shaft_prop_j: float = 0.0
    e_cmg_gimbal_motor_j: float = 0.0
    e_cmg_gimbal_regen_j: float = 0.0

    # Absolute work magnitude scale (prevents near-zero denominator when net delta E ~ 0)
    w_abs_scale_j: float = 0.0

    @property
    def total_work_j(self) -> float:
        return (
            self.w_buoyancy_j
            + self.w_hydro_drag_lift_j
            + self.w_added_mass_j
            + self.w_slamming_j
            + self.w_aero_j
            + self.w_propulsion_j
            + self.w_cmg_hull_j
            + self.w_actuators_j
            + self.w_passive_joints_j
            + self.w_external_dist_j
        )

    @property
    def delta_e_mech_j(self) -> float:
        return self.e_mech_now_j - self.e_mech_start_j

    @property
    def residual_j(self) -> float:
        return self.delta_e_mech_j - self.total_work_j

    @property
    def closure_error_pct(self) -> float:
        denom = max(self.w_abs_scale_j, abs(self.delta_e_mech_j), 100.0)
        return 100.0 * abs(self.residual_j) / denom

    def to_dict(self) -> dict[str, float]:
        return {
            "delta_e_mech_j": round(self.delta_e_mech_j, 3),
            "total_work_j": round(self.total_work_j, 3),
            "residual_j": round(self.residual_j, 4),
            "closure_error_pct": round(self.closure_error_pct, 5),
            "w_buoyancy_j": round(self.w_buoyancy_j, 3),
            "w_hydro_drag_lift_j": round(self.w_hydro_drag_lift_j, 3),
            "w_added_mass_j": round(self.w_added_mass_j, 3),
            "w_slamming_j": round(self.w_slamming_j, 3),
            "w_aero_j": round(self.w_aero_j, 3),
            "w_propulsion_j": round(self.w_propulsion_j, 3),
            "w_cmg_hull_j": round(self.w_cmg_hull_j, 3),
            "w_actuators_j": round(self.w_actuators_j, 3),
            "w_passive_joints_j": round(self.w_passive_joints_j, 3),
            "w_external_dist_j": round(self.w_external_dist_j, 3),
            "e_bus_prop_drawn_j": round(self.e_bus_prop_drawn_j, 3),
            "e_shaft_prop_j": round(self.e_shaft_prop_j, 3),
            "e_cmg_gimbal_motor_j": round(self.e_cmg_gimbal_motor_j, 3),
            "e_cmg_gimbal_regen_j": round(self.e_cmg_gimbal_regen_j, 3),
        }


@dataclass
class StepTelemetry:
    """Comprehensive per-step 400 Hz physics telemetry snapshot."""

    t_s: float
    pos_world_m: np.ndarray
    vel_world_mps: np.ndarray
    vel_body_mps: np.ndarray
    omega_body_rad_s: np.ndarray
    quat_wxyz: np.ndarray
    roll_deg: float
    pitch_deg: float
    yaw_deg: float
    speed_mps: float
    depth_m: float
    keel_clearance_m: float
    submerged_fraction: float
    submerged_volume_m3: float
    wetted_area_m2: float
    bed_blockage_mult: float
    wing_span_m: float
    wing_sweep_deg: float
    wing_retract_m: float
    wing_cl_mean: float
    cavitation_sigma: float
    thrust_n: float
    drag_total_n: float
    lift_total_n: float
    slamming_force_n: float
    shaft_power_kw: float
    bus_power_kw: float
    c_rate: float
    eta_prop: float
    shroud_wet_fraction: float
    cmg_gamma_x_deg: float
    cmg_gamma_y_deg: float
    cmg_tau_body_nm: np.ndarray
    cmg_gimbal_power_w: float
    cradle_joint_rad: float
    cradle_world_roll_deg: float
    rotor_rpm: tuple[float, float]
    energy_closure_pct: float


class HabilisPlant:
    """Live 400 Hz MuJoCo dual-medium simulator plant for VTX JS-Habilis (R0.1)."""

    def __init__(
        self,
        xml_path: str | Path,
        env: HabilisWaterEnv | None = None,
        params: HabilisParams | None = None,
        cmg_fidelity: Literal["analytical_option_b", "explicit_spin_option_a"] = "analytical_option_b",
        name_prefix: str = "",
        n_hull_slices: int = 24,
    ) -> None:
        self.xml_path = Path(xml_path)
        self.model = mj.MjModel.from_xml_path(str(self.xml_path))
        self.data = mj.MjData(self.model)
        self.env = env if env is not None else HabilisWaterEnv.ricochet_lake_seawater()
        self.params = params if params is not None else HabilisParams()
        self.cmg_fidelity = cmg_fidelity
        self.prefix = name_prefix
        self.dt = float(self.model.opt.timestep)

        self._bind_model()
        self._build_hull_slices(n_hull_slices)

        # Extract compiled composite mass, inertia, and CMG wheel inertia
        mj.mj_forward(self.model, self.data)
        self.compiled_mass_kg = float(np.sum(self.model.body_mass[1:]))
        self.compiled_cg_body, self.compiled_inertia_cg = self.compute_composite_inertia()

        cmg1_bid = self.bids.get("cmg1_rotor", -1)
        if cmg1_bid >= 0:
            iw_compiled = float(self.model.body_inertia[cmg1_bid, 2])
            if iw_compiled > 0.05:
                self.cmg_iw = iw_compiled
            else:
                self.cmg_iw = self.params.cmg_rotor_inertia_kgm2
        else:
            self.cmg_iw = self.params.cmg_rotor_inertia_kgm2

        self.cmg_omega_w = self.params.cmg_rpm * 2.0 * math.pi / 60.0
        self.cmg = CMGController(self.cmg_iw * self.cmg_omega_w, self.params)

        # Internal state
        self.t = 0.0
        self.step_count = 0
        self.boost_energy_used_s = 0.0
        self.depth_int_err = 0.0
        self.skim_int_err = 0.0
        self.unwrapped_hull_roll = 0.0
        self._prev_phi_wrapped = 0.0
        self._virtual_rotor_angle = 0.0
        self._ext_disturbance_fn: Callable[[float, "HabilisPlant"], tuple[np.ndarray, np.ndarray]] | None = None
        self.ledger = EnergyLedger()
        self.last_telemetry: StepTelemetry | None = None

        # Pre-allocate reusable buffers for speed
        self._tmp_mqvel = np.zeros(self.model.nv, dtype=np.float64)
        self._zero3 = np.zeros(3, dtype=np.float64)
        self._body_masses_1 = self.model.body_mass[1:].copy()
        self._i_diag_cg = np.maximum(np.diag(self.compiled_inertia_cg), 1.0).copy()
        self._ballast_cg_arr = np.asarray(self.params.ballast_cg_body_m, dtype=np.float64)
        self._shroud_pos_b = np.array([self.params.shroud_x_m, 0.0, 0.0], dtype=np.float64)
        self._planing_pos_b = np.array([0.15, 0.0, -0.36], dtype=np.float64)
        self._r_slice_dx = (self._slice_pos_body[:, 0] - float(self.compiled_cg_body[0])).copy()
        self._r_slice_dz = (self._slice_pos_body[:, 2] - float(self.compiled_cg_body[2])).copy()
        self._slice_x_b = self._slice_pos_body[:, 0].copy()
        self._v_disp_sum = float(np.sum(self._slice_dv))
        self._swet_hull_sum = float(np.sum(self._slice_swet))
        self._cb_body_exact = (self._slice_dv @ self._slice_pos_body) / max(self._v_disp_sum, 1e-12)
        self._cb_rel_cg_b = (self._cb_body_exact - self.compiled_cg_body).copy()
        self._slice_k_cf_base = (-0.5 * self.params.cd_crossflow_hull * self._slice_aproj).copy()
        self._xtail_precomp = tuple(
            (
                jn,
                math.cos(ang),
                math.sin(ang),
                np.array([0.0, -math.sin(ang), math.cos(ang)], dtype=np.float64),
                np.array([self.params.xtail_hub_x_m, 0.33 * math.cos(ang), 0.33 * math.sin(ang)], dtype=np.float64),
            )
            for jn, ang in (
                ("j_xtail_ul", math.radians(45.0)),
                ("j_xtail_ur", math.radians(135.0)),
                ("j_xtail_ll", math.radians(-45.0)),
                ("j_xtail_lr", math.radians(-135.0)),
            )
        )

        self.reset()

    def _obj_id(self, obj_type: mj.mjtObj, base_name: str) -> int:
        candidates = [f"{self.prefix}{base_name}", base_name]
        for cand in candidates:
            oid = mj.mj_name2id(self.model, obj_type, cand)
            if oid >= 0:
                return int(oid)
        return -1

    def _bind_model(self) -> None:
        body_names = [
            "hull_outer",
            "cockpit_cradle",
            "wing_port_root",
            "wing_port_blade",
            "wing_stbd_root",
            "wing_stbd_blade",
            "xtail_ul",
            "xtail_ur",
            "xtail_ll",
            "xtail_lr",
            "rotor_fore",
            "rotor_aft",
            "cmg1_gim_x",
            "cmg1_gim_y",
            "cmg1_rotor",
            "cmg2_gim_x",
            "cmg2_gim_y",
            "cmg2_rotor",
        ]
        self.bids: dict[str, int] = {
            name: self._obj_id(mj.mjtObj.mjOBJ_BODY, name) for name in body_names
        }
        self.hull_bid = self.bids["hull_outer"]
        if self.hull_bid < 0:
            raise ValueError(f"Could not find 'hull_outer' body in {self.xml_path}")

        joint_names = [
            "j_root_free",
            "j_cockpit_roll",
            "j_sweep_l",
            "j_retract_l",
            "j_wing_pitch_l",
            "j_sweep_r",
            "j_retract_r",
            "j_wing_pitch_r",
            "j_xtail_ul",
            "j_xtail_ur",
            "j_xtail_ll",
            "j_xtail_lr",
            "j_rotor_fore",
            "j_rotor_aft",
            "j_cmg1_gx",
            "j_cmg1_gy",
            "j_cmg1_spin",
            "j_cmg2_gx",
            "j_cmg2_gy",
            "j_cmg2_spin",
        ]
        self.jids: dict[str, int] = {}
        self.qpos_adr: dict[str, int] = {}
        self.dof_adr: dict[str, int] = {}
        self.jnt_axis: dict[str, np.ndarray] = {}
        for name in joint_names:
            jid = self._obj_id(mj.mjtObj.mjOBJ_JOINT, name)
            self.jids[name] = jid
            if jid >= 0:
                self.qpos_adr[name] = int(self.model.jnt_qposadr[jid])
                self.dof_adr[name] = int(self.model.jnt_dofadr[jid])
                self.jnt_axis[name] = self.model.jnt_axis[jid].copy()

        # Map actuators automatically by scanning model actuator -> target joint
        self.act_by_joint: dict[str, tuple[int, str, float, tuple[float, float]]] = {}
        self.aids: dict[str, int] = {}
        for aid in range(self.model.nu):
            aname = mj.mj_id2name(self.model, mj.mjtObj.mjOBJ_ACTUATOR, aid) or f"act_{aid}"
            bare_a = aname[len(self.prefix):] if self.prefix and aname.startswith(self.prefix) else aname
            self.aids[bare_a] = aid
            jid = int(self.model.actuator_trnid[aid, 0])
            if jid >= 0:
                jname = mj.mj_id2name(self.model, mj.mjtObj.mjOBJ_JOINT, jid) or ""
                bare_j = jname[len(self.prefix):] if self.prefix and jname.startswith(self.prefix) else jname
                btype = int(self.model.actuator_biastype[aid])
                gain = float(self.model.actuator_gainprm[aid, 0])
                b1 = float(self.model.actuator_biasprm[aid, 1])
                b2 = float(self.model.actuator_biasprm[aid, 2])
                if btype == int(mj.mjtBias.mjBIAS_AFFINE) and abs(b1) > 1e-6:
                    kind = "position"
                elif btype == int(mj.mjtBias.mjBIAS_AFFINE) and abs(b2) > 1e-6:
                    kind = "velocity"
                else:
                    kind = "motor"
                ctrl_lim = (
                    (float(self.model.actuator_ctrlrange[aid, 0]), float(self.model.actuator_ctrlrange[aid, 1]))
                    if bool(self.model.actuator_ctrllimited[aid])
                    else (-1e9, 1e9)
                )
                self.act_by_joint[bare_j] = (aid, kind, gain if abs(gain) > 1e-9 else 1.0, ctrl_lim)

        site_names = ["imu_site", "cg_ref_site", "cob_ref_site", "nose_sonar_site", "jet_thrust_site"]
        self.sids: dict[str, int] = {
            name: self._obj_id(mj.mjtObj.mjOBJ_SITE, name) for name in site_names
        }

        # Detect CMG rotor spin axis signs so Option A spins +Z and -Z accurately
        ax1 = self.jnt_axis.get("j_cmg1_spin", np.array([0.0, 0.0, 1.0]))
        ax2 = self.jnt_axis.get("j_cmg2_spin", np.array([0.0, 0.0, -1.0]))
        self._cmg1_spin_sign = 1.0 if ax1[2] >= 0.0 else -1.0
        self._cmg2_spin_sign = 1.0 if ax2[2] < 0.0 else -1.0  # +1 if axis is -Z, -1 if axis is +Z

    def _build_hull_slices(self, n_slices: int) -> None:
        """Precompute exact 24-slice Myring hull quadrature normalized to exact V_disp, CoB, S_wet."""
        L = self.params.length_m
        edges = np.linspace(0.0, L, n_slices + 1)
        x_centers = np.zeros(n_slices, dtype=np.float64)
        r_means = np.zeros(n_slices, dtype=np.float64)
        ds_arr = np.zeros(n_slices, dtype=np.float64)
        dv_sealed = np.zeros(n_slices, dtype=np.float64)
        ds_wet = np.zeros(n_slices, dtype=np.float64)
        da_proj = np.zeros(n_slices, dtype=np.float64)
        slope_abs = np.zeros(n_slices, dtype=np.float64)

        for i in range(n_slices):
            s0, s1 = float(edges[i]), float(edges[i + 1])
            s_sub = np.linspace(s0, s1, 101)
            r_sub = myring_radius(s_sub, length_m=L, r_max=self.params.r_max_m)
            dr_ds = np.gradient(r_sub, s_sub)
            x_sub = 0.5 * L - s_sub

            _trapz = getattr(np, "trapezoid", None) or np.trapz  # type: ignore[attr-defined]
            vol_sub = math.pi * r_sub * r_sub
            # Free-flood cones: s < 0.550 m and s > 3.750 m contribute zero sealed hull volume
            sealed_mask = (s_sub >= 0.550) & (s_sub <= 3.750)
            dv_i = float(_trapz(vol_sub * sealed_mask, s_sub))
            area_sub = 2.0 * math.pi * r_sub * np.sqrt(1.0 + dr_ds * dr_ds)
            ds_i = float(_trapz(area_sub, s_sub))
            ap_i = float(_trapz(2.0 * r_sub, s_sub))

            x_centers[i] = float(0.5 * L - 0.5 * (s0 + s1))
            r_means[i] = max(float(np.mean(r_sub)), 0.015)
            ds_arr[i] = s1 - s0
            dv_sealed[i] = dv_i
            ds_wet[i] = ds_i
            da_proj[i] = ap_i
            slope_abs[i] = float(np.mean(np.abs(dr_ds)))

        # Add solid appendage displaced volumes at their longitudinal stations (spec §3.1)
        for x_app, v_app in ((0.10, 0.0180), (-1.68, 0.0070), (-2.15, 0.0160)):
            idx = int(np.argmin(np.abs(x_centers - x_app)))
            dv_sealed[idx] += v_app

        # Normalize sealed volume and tiny first-moment trim so integral matches spec §3.1 to <0.1 mm
        dv_sealed *= self.params.v_disp_sealed_m3 / max(float(np.sum(dv_sealed)), 1e-9)
        x_cb_cur = float(np.dot(x_centers, dv_sealed) / np.sum(dv_sealed))
        x_cb_tgt = float(self.params.cb_body_m[0])
        dx_cb = x_cb_tgt - x_cb_cur
        if abs(dx_cb) > 1e-6:
            # Tiny linear tilt preserving total sum exactly
            var_x = float(np.dot((x_centers - x_cb_cur) ** 2, dv_sealed) / np.sum(dv_sealed))
            if var_x > 1e-6:
                dv_sealed *= 1.0 + (dx_cb / var_x) * (x_centers - x_cb_cur)
                dv_sealed = np.maximum(dv_sealed, 0.0)
                dv_sealed *= self.params.v_disp_sealed_m3 / float(np.sum(dv_sealed))

        ds_wet *= self.params.s_wet_hull_m2 / max(float(np.sum(ds_wet)), 1e-9)

        self._slice_pos_body = np.column_stack(
            [x_centers, np.zeros(n_slices), np.zeros(n_slices)]
        ).astype(np.float64)
        self._slice_r = r_means
        self._slice_ds = ds_arr
        self._slice_dv = dv_sealed
        self._slice_swet = ds_wet
        self._slice_aproj = da_proj
        self._slice_slope = slope_abs
        self._slice_is_planing = (
            (0.5 * L - x_centers >= 1.40) & (0.5 * L - x_centers <= 3.30)
        ).astype(np.float64)

    def compute_composite_inertia(self) -> tuple[np.ndarray, np.ndarray]:
        """Compute exact composite CG (in hull_outer body frame) and 3x3 inertia tensor about CG."""
        mj.mj_forward(self.model, self.data)
        hull_pos = self.data.xpos[self.hull_bid].copy()
        hull_rot = self.data.xmat[self.hull_bid].reshape(3, 3).copy()

        m_tot = 0.0
        mr_sum = np.zeros(3, dtype=np.float64)
        body_items: list[tuple[float, np.ndarray, np.ndarray]] = []
        for b in range(1, self.model.nbody):
            mb = float(self.model.body_mass[b])
            if mb <= 0.0:
                continue
            r_b = hull_rot.T @ (self.data.xipos[b] - hull_pos)
            r_mat_b = hull_rot.T @ self.data.ximat[b].reshape(3, 3)
            i_local = r_mat_b @ np.diag(self.model.body_inertia[b]) @ r_mat_b.T
            m_tot += mb
            mr_sum += mb * r_b
            body_items.append((mb, r_b, i_local))

        cg_body = mr_sum / max(m_tot, 1e-12)
        i_cg = np.zeros((3, 3), dtype=np.float64)
        eye3 = np.eye(3, dtype=np.float64)
        for mb, r_b, i_local in body_items:
            d_vec = r_b - cg_body
            i_cg += i_local + mb * (float(np.dot(d_vec, d_vec)) * eye3 - np.outer(d_vec, d_vec))
        return cg_body, i_cg

    def _mechanical_energy(self) -> tuple[float, float, float]:
        """Exact MuJoCo rigid-body KE + gravitational PE (works with or without mjENBL_ENERGY)."""
        mj.mj_mulM(self.model, self.data, self._tmp_mqvel, self.data.qvel)
        ke = 0.5 * float(np.dot(self.data.qvel, self._tmp_mqvel))
        pe = -float(self._body_masses_1 @ (self.data.xipos[1:] @ self.model.opt.gravity))
        return ke + pe, ke, pe

    def set_external_disturbance(
        self, fn: Callable[[float, "HabilisPlant"], tuple[np.ndarray, np.ndarray]] | None
    ) -> None:
        """Register optional external world-frame (force_N, torque_Nm_body) disturbance callback."""
        self._ext_disturbance_fn = fn

    def reset(
        self,
        pos_world: tuple[float, float, float] | None = None,
        roll_deg: float = 0.0,
        pitch_deg: float = 0.0,
        yaw_deg: float = 0.0,
        vel_body: tuple[float, float, float] = (0.0, 0.0, 0.0),
        omega_body: tuple[float, float, float] = (0.0, 0.0, 0.0),
        wings_swept: bool = False,
        cmg_gamma_deg: tuple[float, float] = (0.0, 0.0),
    ) -> None:
        """Reset MuJoCo state, fluid/CMG controllers, and work-energy ledger cleanly."""
        mj.mj_resetData(self.model, self.data)
        self.data.qfrc_applied[:] = 0.0
        self.data.xfrc_applied[:] = 0.0
        self.data.ctrl[:] = 0.0

        p0 = (
            np.asarray(pos_world, dtype=np.float64)
            if pos_world is not None
            else np.array([0.0, 0.0, self.env.z_surf - 2.5], dtype=np.float64)
        )
        roll_r = math.radians(roll_deg)
        pitch_r = math.radians(pitch_deg)
        yaw_r = math.radians(yaw_deg)
        q0 = aero_euler_to_quat_wxyz(roll_r, pitch_r, yaw_r)

        qadr = self.qpos_adr.get("j_root_free", 0)
        dadr = self.dof_adr.get("j_root_free", 0)
        self.data.qpos[qadr : qadr + 3] = p0
        self.data.qpos[qadr + 3 : qadr + 7] = q0

        # Set wing sweep & coupled retraction consistently
        sweep_val = (
            self.params.wing_sweep_swept_rad if wings_swept else self.params.wing_sweep_deployed_rad
        )
        retract_val = self.params.wing_retract_max_m if wings_swept else 0.0
        for jn, val in (
            ("j_sweep_l", sweep_val),
            ("j_sweep_r", sweep_val),
            ("j_retract_l", retract_val),
            ("j_retract_r", retract_val),
        ):
            if jn in self.qpos_adr:
                # Respect joint range signs automatically
                jid = self.jids[jn]
                lo, hi = float(self.model.jnt_range[jid, 0]), float(self.model.jnt_range[jid, 1])
                if bool(self.model.jnt_limited[jid]) and hi <= 1e-6 and lo < 0.0:
                    self.data.qpos[self.qpos_adr[jn]] = float(np.clip(-val, lo, hi))
                else:
                    self.data.qpos[self.qpos_adr[jn]] = float(np.clip(val, lo, hi)) if bool(self.model.jnt_limited[jid]) else val

        # Initialize cockpit cradle level to world horizon
        if "j_cockpit_roll" in self.qpos_adr:
            self.data.qpos[self.qpos_adr["j_cockpit_roll"]] = -roll_r

        # Initialize CMG gimbal angles
        gx0 = math.radians(cmg_gamma_deg[0])
        gy0 = math.radians(cmg_gamma_deg[1])
        self.cmg.reset(gamma_x=gx0, gamma_y=gy0)
        for jn, val in (
            ("j_cmg1_gx", +gx0),
            ("j_cmg1_gy", +gy0),
            ("j_cmg2_gx", -gx0),
            ("j_cmg2_gy", -gy0),
        ):
            if jn in self.qpos_adr:
                self.data.qpos[self.qpos_adr[jn]] = val

        mj.mj_forward(self.model, self.data)
        rot = self.data.xmat[self.hull_bid].reshape(3, 3).copy()
        v_w = rot @ np.asarray(vel_body, dtype=np.float64)
        w_b = np.asarray(omega_body, dtype=np.float64)
        self.data.qvel[dadr : dadr + 3] = v_w
        self.data.qvel[dadr + 3 : dadr + 6] = w_b

        # Keep cradle world-stationary at reset if hull starts rolling
        if "j_cockpit_roll" in self.dof_adr:
            self.data.qvel[self.dof_adr["j_cockpit_roll"]] = -float(w_b[0])

        # Option A: spin up both physical 10,000 RPM flywheel rotors in MuJoCo
        if self.cmg_fidelity == "explicit_spin_option_a":
            if "j_cmg1_spin" in self.dof_adr:
                self.data.qvel[self.dof_adr["j_cmg1_spin"]] = self._cmg1_spin_sign * self.cmg_omega_w
            if "j_cmg2_spin" in self.dof_adr:
                self.data.qvel[self.dof_adr["j_cmg2_spin"]] = self._cmg2_spin_sign * self.cmg_omega_w

        mj.mj_forward(self.model, self.data)
        self.t = 0.0
        self.step_count = 0
        self.boost_energy_used_s = 0.0
        self.depth_int_err = 0.0
        self.skim_int_err = 0.0
        self.unwrapped_hull_roll = roll_r
        self._prev_phi_wrapped = _wrap_angle(roll_r)
        self._virtual_rotor_angle = 0.0

        e0, ke0, pe0 = self._mechanical_energy()
        self.ledger = EnergyLedger(
            e_mech_start_j=e0,
            e_mech_now_j=e0,
            ke_rigid_j=ke0,
            pe_grav_j=pe0,
        )
        self.last_telemetry = None

    def _joint_state(self, name: str) -> tuple[float, float]:
        if name not in self.qpos_adr:
            return 0.0, 0.0
        return float(self.data.qpos[self.qpos_adr[name]]), float(self.data.qvel[self.dof_adr[name]])

    def _drive_joint(
        self,
        joint_name: str,
        q_des: float,
        qd_des: float = 0.0,
        kp: float = 250.0,
        kd: float = 25.0,
        tau_ff: float = 0.0,
        tau_limit: float | None = None,
    ) -> None:
        """Command a joint cleanly whether its compiled actuator is position, velocity, or motor."""
        info = self.act_by_joint.get(joint_name)
        if info is None:
            return
        aid, kind, gain, (lo, hi) = info
        if kind == "position":
            self.data.ctrl[aid] = _clamp(q_des, lo, hi)
        elif kind == "velocity":
            q_cur, _ = self._joint_state(joint_name)
            v_cmd = qd_des + 12.0 * (q_des - q_cur)
            self.data.ctrl[aid] = _clamp(v_cmd, lo, hi)
        else:
            q_cur, qd_cur = self._joint_state(joint_name)
            tau = tau_ff + kp * (q_des - q_cur) + kd * (qd_des - qd_cur)
            if tau_limit is not None:
                tau = _clamp(tau, -tau_limit, tau_limit)
            self.data.ctrl[aid] = _clamp(tau / gain, lo, hi)

    def _solve_pump_jet(
        self,
        throttle: float,
        overboost: bool,
        u_rel: float,
        f_shroud_wet: float,
        rho_w: float,
    ) -> tuple[float, float, float, float]:
        """Solve actuator-disk momentum theory for coaxial 7+5 shrouded pump-jet.

        Returns (thrust_N, shaft_power_W, eta_p, bus_power_W).
        """
        th = _clamp(throttle, -1.0, 1.0)
        if abs(th) < 1e-5 or f_shroud_wet < 0.05:
            return 0.0, 0.0, 0.0, 0.0

        p_max = self.params.p_cont_shaft_w
        if overboost and self.boost_energy_used_s < self.params.boost_duration_s:
            p_max = self.params.p_boost_shaft_w
        p_shaft = abs(th) * p_max

        # Smooth shroud aeration factor when partially surfaced (ventral ram-scoop diffuser reaches full feed at >=18% shroud wet)
        aeration_disk = _clamp((f_shroud_wet - 0.04) / 0.14, 0.0, 1.0)
        a_eff = self.params.jet_annulus_area_m2 * max(aeration_disk, 0.05)
        eta_0 = (
            self.params.eta_prop_surface
            + (self.params.eta_prop_submerged - self.params.eta_prop_surface)
            * _clamp((f_shroud_wet - 0.50) / 0.45, 0.0, 1.0)
        )
        # Apply aeration shaft-power cap when partially ventilated
        p_shaft_eff = p_shaft * (0.30 + 0.70 * aeration_disk)
        p_hyd = eta_0 * p_shaft_eff

        v_in = max(u_rel, 0.0)
        # Solve 0.25 * rho * A_eff * (vj + v_in) * (vj^2 - v_in^2) = p_hyd via Newton
        coeff = 0.25 * rho_w * a_eff
        target = p_hyd / max(coeff, 1e-6)
        # Initial guess from exact static bollard or high-speed asymptote
        vj = max(v_in + 0.5, (target + v_in**3) ** (1.0 / 3.0))
        for _ in range(6):
            f_val = (vj + v_in) * (vj * vj - v_in * v_in) - target
            df_val = 3.0 * vj * vj + 2.0 * v_in * vj - v_in * v_in
            step = f_val / max(df_val, 1e-6)
            vj = max(v_in + 1e-4, vj - step)
            if abs(step) < 1e-9:
                break

        thrust_mag = 0.5 * rho_w * a_eff * (vj * vj - v_in * v_in)
        if th < 0.0:
            thrust = -0.45 * thrust_mag
        else:
            thrust = thrust_mag

        eta_p = (
            (thrust_mag * v_in / max(p_shaft_eff, 1.0))
            if v_in > 0.2
            else eta_0 * 0.5
        )
        bus_power = p_shaft_eff / self.params.eta_elec
        return float(thrust), float(p_shaft_eff), float(eta_p), float(bus_power)

    @staticmethod
    def _ittc57_cf(re: float, delta_cf: float) -> float:
        re_c = max(re, 2.0e4)
        denom = math.log10(re_c) - 2.0
        return 0.075 / (denom * denom) + delta_cf

    @staticmethod
    def _foil_cl_cd(
        alpha: float,
        cl_alpha: float,
        ar_eff: float,
        oswald_e: float,
        sigma: float,
    ) -> tuple[float, float]:
        """Thin NACA 0010 hydrofoil lift/drag with smooth stall (>14 deg) & cavitation clamp."""
        a_abs = abs(alpha)
        stall_angle = math.radians(14.0)
        # Smooth stall blend
        w_stall = 1.0 / (1.0 + math.exp(-(a_abs - stall_angle) / math.radians(3.5)))
        cl_lin = cl_alpha * math.sin(alpha) * math.cos(alpha)
        cl_post = 1.05 * math.sin(2.0 * alpha)
        cl = (1.0 - w_stall) * cl_lin + w_stall * cl_post

        # Smooth cavitation clamp when sigma < -Cp_min(alpha)
        cp_min_mag = 0.22 + 0.85 * abs(cl)
        if sigma < cp_min_mag:
            cav_scale = _clamp(sigma / max(cp_min_mag, 0.1), 0.35, 1.0)
            cl *= cav_scale

        cd_ind = (cl * cl) / max(math.pi * oswald_e * ar_eff, 1.0)
        cd_stall = 1.35 * (math.sin(alpha) ** 2) * w_stall
        return float(cl), float(cd_ind + cd_stall)

    def step(self, cmd: ControlCommand | None = None) -> StepTelemetry:
        """Advance the MuJoCo simulation by one 400 Hz timestep (0.0025 s) via explicit mj_applyFT."""
        if cmd is None:
            cmd = ControlCommand()

        d = self.data
        m = self.model
        p = self.params
        env = self.env
        dt = self.dt

        # Zero all external forces before populating this step's physical wrenches
        d.qfrc_applied[:] = 0.0
        d.xfrc_applied[:] = 0.0

        # Snapshot pre-step body kinematics and generalized velocities for midpoint work ledger
        hull_pos = d.xpos[self.hull_bid].copy()
        hull_rot = d.xmat[self.hull_bid].reshape(3, 3).copy()
        hull_quat = d.xquat[self.hull_bid].copy()
        cg_world = hull_pos + hull_rot @ self.compiled_cg_body

        dadr = self.dof_adr.get("j_root_free", 0)
        vel_w_hull = d.qvel[dadr : dadr + 3].copy()
        omega_b = d.qvel[dadr + 3 : dadr + 6].copy()
        omega_w = hull_rot @ omega_b
        vel_w_cg = vel_w_hull + _cross3(omega_w, cg_world - hull_pos)
        vel_b_cg = hull_rot.T @ vel_w_cg
        qvel_pre = d.qvel.copy()

        u_b, v_b, w_b = float(vel_b_cg[0]), float(vel_b_cg[1]), float(vel_b_cg[2])
        speed = math.sqrt(u_b * u_b + v_b * v_b + w_b * w_b)
        phi, theta_up, psi = mat_to_aero_euler(hull_rot)

        # Track continuous unwrapped hull roll for Horizon-Lock cockpit cradle
        d_phi = _wrap_angle(phi - self._prev_phi_wrapped)
        self.unwrapped_hull_roll += d_phi
        self._prev_phi_wrapped = phi

        # ------------------------------------------------------------------
        # 1. Sample water environment on 24 Myring hull slices
        # ------------------------------------------------------------------
        r_s = self._slice_r
        r20 = float(hull_rot[2, 0])
        hz = float(hull_pos[2])
        calm_fully_sub = (
            env.is_calm_uniform
            and (hz + 0.5 * p.length_m * abs(r20) + p.r_max_m < env.z_surf - 0.01)
        )
        if calm_fully_sub:
            sub_vol = self._v_disp_sum
            sub_frac = 1.0
            s_wet_hull_now = self._swet_hull_sum
            is_airborne = False
            mean_eta = env.z_surf
            depth_cg = mean_eta - float(cg_world[2])
            keel_z = hz - 0.5 * p.length_m * abs(r20) - p.r_max_m
            # Exact slice minimum keel z for keel_clear
            slice_z = hz + r20 * self._slice_x_b
            keel_z = float((slice_z - r_s).min())
            keel_clear = max(keel_z - env.z_bed, 0.05)
        else:
            slice_world = hull_pos[None, :] + self._slice_pos_body @ hull_rot.T
            eta_s, zbed_s, vw_s, aw_s = env.sample_points(slice_world, self.t)

            # Circular-segment submergence fraction & vertical centroid offset per slice
            h_s = eta_s - slice_world[:, 2]
            u_sub = np.clip(h_s / r_s, -1.0, 1.0)
            acos_neg_u = np.arccos(-u_sub)
            sqrt_1m_u2 = np.sqrt(np.maximum(0.0, 1.0 - u_sub * u_sub))
            area_frac = (acos_neg_u + u_sub * sqrt_1m_u2) / math.pi
            wet_arc_frac = acos_neg_u / math.pi

            denom_seg = np.maximum(acos_neg_u + u_sub * sqrt_1m_u2, 1e-6)
            z_seg_off = np.where(
                (u_sub > -0.999) & (u_sub < 0.999),
                -(2.0 / 3.0) * r_s * (sqrt_1m_u2**3) / denom_seg,
                np.where(u_sub <= -0.999, -r_s, 0.0),
            )

            dv_sub = self._slice_dv * area_frac
            sub_vol = float(dv_sub.sum())
            sub_frac = _clamp(sub_vol / max(p.v_disp_sealed_m3, 1e-6), 0.0, 1.0)
            s_wet_hull_now = float((self._slice_swet * wet_arc_frac).sum())
            is_airborne = sub_frac < 0.01

            mean_eta = float(eta_s.mean())
            depth_cg = mean_eta - float(cg_world[2])
            keel_z = float((slice_world[:, 2] - r_s).min())
            keel_clear = max(keel_z - float(zbed_s.min()), 0.05)

        # Keel-clearance bottom blockage factor (fixes hydrodynamics.py Caveat 1)
        if sub_frac > 0.02:
            f_bed = _clamp(
                1.0 + 0.25 / (max(keel_clear / p.diameter_m, 0.45) ** 2),
                1.0,
                2.2,
            )
        else:
            f_bed = 1.0

        # ------------------------------------------------------------------
        # 2. Smoothly clipped dual-fluid buoyancy + adjustable trim ballast
        # ------------------------------------------------------------------
        f_buoy_w = np.zeros(3, dtype=np.float64)
        tau_buoy_w = np.zeros(3, dtype=np.float64)
        if calm_fully_sub:
            fb_val = env.rho_water * env.g * sub_vol
            f_buoy_w[2] = fb_val
            cb_arm_w = hull_rot @ self._cb_rel_cg_b
            tau_buoy_w[0] = float(cb_arm_w[1]) * fb_val
            tau_buoy_w[1] = -float(cb_arm_w[0]) * fb_val
        elif sub_vol > 1e-8:
            cob_pts_w = slice_world.copy()
            cob_pts_w[:, 2] += z_seg_off
            fb_val = env.rho_water * env.g * sub_vol
            f_buoy_w[2] = fb_val
            cob_world = (dv_sub @ cob_pts_w) / sub_vol
            cb_arm_w = cob_world - cg_world
            tau_buoy_w[0] = float(cb_arm_w[1]) * fb_val
            tau_buoy_w[1] = -float(cb_arm_w[0]) * fb_val

        # Trim ballast deviation from nominal 40 L already built into compiled 1,282 kg mass
        ballast_l = _clamp(cmd.trim_ballast_l, 0.0, p.max_ballast_l)
        delta_m_ballast = (ballast_l - p.nominal_ballast_l) * (env.rho_water / 1000.0)
        if abs(delta_m_ballast) > 1e-9:
            f_ballast_w = np.array([0.0, 0.0, -delta_m_ballast * env.g], dtype=np.float64)
            ballast_pt_w = hull_pos + hull_rot @ self._ballast_cg_arr
            tau_ballast_w = _cross3(ballast_pt_w - cg_world, f_ballast_w)
            f_buoy_total_w = f_buoy_w + f_ballast_w
            tau_buoy_total_w = tau_buoy_w + tau_ballast_w
        else:
            f_buoy_total_w = f_buoy_w
            tau_buoy_total_w = tau_buoy_w

        # ------------------------------------------------------------------
        # 3. Wing sweep/retract state & active autopilot targets
        # ------------------------------------------------------------------
        q_sweep_l, _ = self._joint_state("j_sweep_l")
        q_retract_l, _ = self._joint_state("j_retract_l")
        sweep_abs = abs(q_sweep_l)
        retract_abs = abs(q_retract_l)
        sweep_span_range = max(p.wing_sweep_swept_rad - p.wing_sweep_deployed_rad, 1e-4)
        sweep_frac = _clamp((sweep_abs - p.wing_sweep_deployed_rad) / sweep_span_range, 0.0, 1.0)
        retract_frac = _clamp(retract_abs / p.wing_retract_max_m, 0.0, 1.0)
        eff_retract = max(retract_frac, 0.5 * (sweep_frac + retract_frac))

        wing_area_total = (
            p.wing_area_deployed_total_m2 * (1.0 - eff_retract)
            + p.wing_area_swept_total_m2 * eff_retract
        )
        wing_swet_total = (
            p.wing_swet_deployed_total_m2 * (1.0 - eff_retract)
            + p.wing_swet_swept_total_m2 * eff_retract
        )
        wing_span_now = (
            p.wing_span_deployed_m * (1.0 - eff_retract)
            + p.wing_span_swept_m * eff_retract
        )

        # Target wing sweep command
        if cmd.wing_sweep_mode == "SWEEP":
            target_sweep = p.wing_sweep_swept_rad
        elif cmd.wing_sweep_mode == "DEPLOY":
            target_sweep = p.wing_sweep_deployed_rad
        else:
            if (sub_frac > 0.75 and speed > 19.5) or (
                cmd.cmg_mode == "FREE-ROLL" and abs(cmd.roll_rate_cmd_rad_s) > 0.1
            ):
                target_sweep = p.wing_sweep_swept_rad
            else:
                target_sweep = p.wing_sweep_deployed_rad

        # Compute shared depth-hold / skim-hold pitch target BEFORE CMG step so CMG & X-tail cooperate
        pitch_target_rad = cmd.pitch_cmd_rad
        wing_coll_des = 0.0
        if not cmd.zero_power:
            if cmd.depth_hold_m is not None and not is_airborne:
                depth_err = cmd.depth_hold_m - depth_cg
                self.depth_int_err = _clamp(self.depth_int_err + depth_err * dt, -3.0, 3.0)
                vz_w = float(vel_w_cg[2])
                pitch_target_rad = _clamp(
                    -0.24 * depth_err - 0.08 * self.depth_int_err - 0.14 * vz_w,
                    math.radians(-14.0),
                    math.radians(14.0),
                )
                q_dyn_sub = max(0.5 * env.rho_water * u_b * u_b, 500.0)
                buoy_net_z = float(f_buoy_total_w[2]) - self.compiled_mass_kg * env.g
                f_dive_req = -buoy_net_z - 900.0 * depth_err - 350.0 * self.depth_int_err - 1400.0 * vz_w
                cos_phi = math.cos(phi)
                f_z_body_req = (f_dive_req / cos_phi) if abs(cos_phi) > 0.35 else 0.0
                cl_req = f_z_body_req / max(q_dyn_sub * wing_area_total, 100.0)
                wing_coll_des = _clamp(cl_req / 4.2, -math.radians(12.0), math.radians(12.0))
            elif cmd.skim_hold and not is_airborne:
                # Over-water foil-assisted skim: hold CG ~ +0.140 m (hull centerline ~ +0.215 m above z_surf)
                # at +4.2 deg trim so ~85% of hull rides clear (S_wet ~ 1.7-2.4 m^2) while aft pump-jet stays immersed
                z_target = mean_eta + 0.140
                z_err = z_target - float(cg_world[2])
                vz_w = float(vel_w_cg[2])
                self.skim_int_err = _clamp(self.skim_int_err + z_err * dt, -0.5, 0.5)
                pitch_target_rad = _clamp(
                    math.radians(4.2) - 0.06 * vz_w,
                    math.radians(2.8),
                    math.radians(5.8),
                )
                q_dyn_skim = max(0.5 * env.rho_water * u_b * u_b, 2000.0)
                f_lift_req = (
                    self.compiled_mass_kg * env.g
                    - float(f_buoy_total_w[2])
                    + 45000.0 * z_err
                    + 12000.0 * self.skim_int_err
                    - 8000.0 * vz_w
                )
                cl_req = f_lift_req / max(q_dyn_skim * wing_area_total * 0.50, 150.0)
                # Subtract hull pitch theta_up since horizontal skim flow already imparts alpha_flow ~ +theta_up
                wing_coll_des = _clamp(cl_req / 4.2 - theta_up, math.radians(-16.0), math.radians(14.0))

        # ------------------------------------------------------------------
        # 4. CMG Controller (Option B analytical OR Option A explicit spin)
        # ------------------------------------------------------------------
        can_desat = (not is_airborne) and (sub_frac > 0.25)
        tau_cmg_b_analytical, desat_roll_nm, desat_pitch_nm, cmg_gimbal_power_w = self.cmg.step(
            dt=dt,
            t=self.t,
            cmd=cmd,
            phi=phi,
            theta_up=theta_up,
            omega_b=omega_b,
            is_airborne=is_airborne,
            can_desat=can_desat,
            pitch_target_rad=pitch_target_rad,
        )

        # Drive physical CMG gimbal joints in MuJoCo to match scissored (+gx,+gy) and (-gx,-gy)
        if not cmd.zero_power:
            gx_c, gy_c = self.cmg.state.gamma_x, self.cmg.state.gamma_y
            gxd_c, gyd_c = self.cmg.state.gamma_dot_x, self.cmg.state.gamma_dot_y
            if self.cmg_fidelity == "explicit_spin_option_a":
                kp_gx, kd_gx, kp_gy, kd_gy = 3200.0, 220.0, 5500.0, 380.0
            else:
                kp_gx, kd_gx, kp_gy, kd_gy = 420.0, 36.0, 420.0, 36.0
            for jn, qd_t, vd_t, kp_g, kd_g, tlim in (
                ("j_cmg1_gx", +gx_c, +gxd_c, kp_gx, kd_gx, 2000.0),
                ("j_cmg1_gy", +gy_c, +gyd_c, kp_gy, kd_gy, 6500.0),
                ("j_cmg2_gx", -gx_c, -gxd_c, kp_gx, kd_gx, 2000.0),
                ("j_cmg2_gy", -gy_c, -gyd_c, kp_gy, kd_gy, 6500.0),
            ):
                self._drive_joint(jn, qd_t, vd_t, kp=kp_g, kd=kd_g, tau_limit=tlim)
        else:
            # Zero-power fail-safe: command 0 torque on motors and hold current angle on position servos
            for jn, (aid, kind, _gain, (lo, hi)) in self.act_by_joint.items():
                if kind == "position":
                    q_cur, _ = self._joint_state(jn)
                    d.ctrl[aid] = _clamp(q_cur, lo, hi)
                else:
                    d.ctrl[aid] = 0.0

        if self.cmg_fidelity == "analytical_option_b":
            # Keep physical CMG spin rotors frozen (zero double-counting); apply exact analytical wrench
            for jn in ("j_cmg1_spin", "j_cmg2_spin"):
                if jn in self.dof_adr:
                    d.qvel[self.dof_adr[jn]] = 0.0
            tau_cmg_b_applied = tau_cmg_b_analytical
        else:
            # Option A: Let MuJoCo integrate the 10,000 RPM spinning rigid bodies directly!
            tau_cmg_b_applied = np.zeros(3, dtype=np.float64)

        # ------------------------------------------------------------------
        # 5. Control-Surface Actuator Commands (Main Wings + Cruciform X-Tail)
        # ------------------------------------------------------------------
        xtail_pitch_des = 0.0
        xtail_yaw_des = _clamp(cmd.yaw_cmd, -1.0, 1.0) * math.radians(18.0)
        wing_diff_des = 0.0
        xtail_roll_des = 0.0

        if not cmd.zero_power:
            # Pitch rate & angle stabilization on X-tail
            theta_err = theta_up - pitch_target_rad
            if cmd.skim_hold and not is_airborne:
                xtail_pitch_des = _clamp(
                    0.045 - 4.5 * theta_err + 0.55 * float(omega_b[1]),
                    -p.xtail_limit_rad,
                    p.xtail_limit_rad,
                )
            else:
                xtail_pitch_des = _clamp(
                    -1.8 * theta_err + 0.55 * float(omega_b[1]),
                    -p.xtail_limit_rad,
                    p.xtail_limit_rad,
                )
            # Add CMG desaturation pitch bleed onto X-tail
            if abs(desat_pitch_nm) > 1.0 and speed > 4.0 and not is_airborne:
                q_dyn_t = max(0.5 * env.rho_water * speed * speed, 1000.0)
                xtail_pitch_des = _clamp(
                    xtail_pitch_des - desat_pitch_nm / max(q_dyn_t * 0.65 * 2.0, 500.0),
                    -p.xtail_limit_rad,
                    p.xtail_limit_rad,
                )

            # Differential roll control for FREE-ROLL spin or cooperative CMG desaturation
            if cmd.cmg_mode == "FREE-ROLL" and abs(cmd.roll_rate_cmd_rad_s) > 0.05:
                p_err = cmd.roll_rate_cmd_rad_s - float(omega_b[0])
                wing_diff_des = _clamp(
                    0.14 * p_err + 0.04 * cmd.roll_rate_cmd_rad_s,
                    -math.radians(16.0),
                    math.radians(16.0),
                )
                xtail_roll_des = _clamp(
                    0.18 * p_err + 0.05 * cmd.roll_rate_cmd_rad_s,
                    -math.radians(20.0),
                    math.radians(20.0),
                )
            elif cmd.desaturate_cmg and can_desat and cmd.cmg_mode == "LOCK" and speed > 4.0:
                q_dyn_w = max(0.5 * env.rho_water * speed * speed, 1000.0)
                phi_err_h = _wrap_angle(phi - cmd.roll_cmd_rad)
                tau_roll_hydro = desat_roll_nm - 4200.0 * _clamp(phi_err_h, -0.6, 0.6) - 550.0 * float(omega_b[0])
                # Exact physical roll effectiveness of main wings + X-tail (deployed or swept)
                roll_eff = max(q_dyn_w * (wing_area_total * 1.18 + p.xtail_area_total_m2 * 0.60), 400.0)
                delta_roll_cmd = _clamp(tau_roll_hydro / roll_eff, -math.radians(14.0), math.radians(14.0))
                wing_diff_des = delta_roll_cmd
                xtail_roll_des = delta_roll_cmd
            elif abs(desat_roll_nm) > 1.0 and speed > 4.0 and not is_airborne:
                q_dyn_w = max(0.5 * env.rho_water * speed * speed, 1000.0)
                roll_eff = max(q_dyn_w * (wing_area_total * 1.18 + p.xtail_area_total_m2 * 0.60), 400.0)
                wing_diff_des = _clamp(desat_roll_nm / roll_eff, -math.radians(10.0), math.radians(10.0))

            # Explicit pilot/test overrides take priority when provided
            if cmd.wing_collective_rad is not None:
                wing_coll_des = _clamp(cmd.wing_collective_rad, -p.wing_pitch_limit_rad, p.wing_pitch_limit_rad)
            if cmd.wing_diff_rad is not None:
                wing_diff_des = _clamp(cmd.wing_diff_rad, -p.wing_pitch_limit_rad, p.wing_pitch_limit_rad)
            if cmd.xtail_pitch_rad is not None:
                xtail_pitch_des = _clamp(cmd.xtail_pitch_rad, -p.xtail_limit_rad, p.xtail_limit_rad)
            if cmd.xtail_yaw_rad is not None:
                xtail_yaw_des = _clamp(cmd.xtail_yaw_rad, -p.xtail_limit_rad, p.xtail_limit_rad)
            if cmd.xtail_roll_rad is not None:
                xtail_roll_des = _clamp(cmd.xtail_roll_rad, -p.xtail_limit_rad, p.xtail_limit_rad)

            # Drive sweep actuators (respecting joint sign convention in MJCF)
            for jn in ("j_sweep_l", "j_sweep_r"):
                jid = self.jids.get(jn, -1)
                if jid >= 0:
                    lo, hi = float(m.jnt_range[jid, 0]), float(m.jnt_range[jid, 1])
                    q_sw_tgt = -target_sweep if (bool(m.jnt_limited[jid]) and hi <= 1e-6 and lo < 0.0) else target_sweep
                    self._drive_joint(jn, q_sw_tgt, kp=300.0, kd=30.0)

            # Drive wing pitch actuators: +wing_coll_des = positive lift (+Z_b), +wing_diff_des = right-wing-down roll (+X_b)
            wp_l = _clamp(wing_coll_des + wing_diff_des, -p.wing_pitch_limit_rad, p.wing_pitch_limit_rad)
            wp_r = _clamp(wing_coll_des - wing_diff_des, -p.wing_pitch_limit_rad, p.wing_pitch_limit_rad)
            self._drive_joint("j_wing_pitch_l", wp_l, kp=320.0, kd=24.0)
            self._drive_joint("j_wing_pitch_r", wp_r, kp=320.0, kd=24.0)

            # Drive 4x cruciform X-tail actuators (UL, UR, LL, LR)
            xt_lim = p.xtail_limit_rad
            self._drive_joint("j_xtail_ul", _clamp(xtail_pitch_des + xtail_yaw_des + xtail_roll_des, -xt_lim, xt_lim), kp=260.0, kd=20.0)
            self._drive_joint("j_xtail_ur", _clamp(xtail_pitch_des - xtail_yaw_des - xtail_roll_des, -xt_lim, xt_lim), kp=260.0, kd=20.0)
            self._drive_joint("j_xtail_ll", _clamp(xtail_pitch_des - xtail_yaw_des + xtail_roll_des, -xt_lim, xt_lim), kp=260.0, kd=20.0)
            self._drive_joint("j_xtail_lr", _clamp(xtail_pitch_des + xtail_yaw_des - xtail_roll_des, -xt_lim, xt_lim), kp=260.0, kd=20.0)

        # ------------------------------------------------------------------
        # 6. Roll-Decoupled Inner Pilot Cockpit Cradle Control
        # ------------------------------------------------------------------
        q_cradle, qd_cradle = self._joint_state("j_cockpit_roll")
        cradle_bid = self.bids.get("cockpit_cradle", -1)
        if cradle_bid >= 0:
            cradle_rot = d.xmat[cradle_bid].reshape(3, 3)
            cradle_world_roll, _, _ = mat_to_aero_euler(cradle_rot)
        else:
            cradle_world_roll = _wrap_angle(phi + q_cradle)

        # World-frame roll rate of cradle along hull X axis
        cradle_world_p = float(omega_b[0]) + qd_cradle
        if not cmd.zero_power:
            if cmd.cradle_mode == "HORIZON-LOCK":
                target_world_roll = 0.0
                target_world_p = 0.0
            elif cmd.cradle_mode == "SPORT-BANK":
                target_world_roll = _clamp(
                    0.5 * phi, -p.cradle_sport_bank_limit_rad, p.cradle_sport_bank_limit_rad
                )
                target_world_p = 0.5 * float(omega_b[0]) if abs(phi) < 2.0 * p.cradle_sport_bank_limit_rad else 0.0
            else:  # HULL-LOCK
                target_world_roll = phi
                target_world_p = float(omega_b[0])

            # Bearing friction feedforward + crisp world-horizon PD (within +/-180 N*m limit)
            cradle_jid = self.jids.get("j_cockpit_roll", -1)
            b_damp = float(m.dof_damping[self.dof_adr["j_cockpit_roll"]]) if cradle_jid >= 0 else 0.0
            err_roll = _wrap_angle(target_world_roll - cradle_world_roll)
            err_p = target_world_p - cradle_world_p
            tau_cradle = _clamp(
                b_damp * qd_cradle + 1600.0 * err_roll + 150.0 * err_p,
                -p.cradle_torque_limit_nm,
                p.cradle_torque_limit_nm,
            )
            c_info = self.act_by_joint.get("j_cockpit_roll")
            if c_info is not None:
                aid_c, kind_c, gain_c, (lo_c, hi_c) = c_info
                if kind_c == "position":
                    d.ctrl[aid_c] = _clamp(q_cradle + err_roll, lo_c, hi_c)
                else:
                    d.ctrl[aid_c] = _clamp(tau_cradle / gain_c, lo_c, hi_c)
        else:
            c_info = self.act_by_joint.get("j_cockpit_roll")
            if c_info is not None:
                d.ctrl[c_info[0]] = 0.0

        # ------------------------------------------------------------------
        # 7. Hull Viscous/Form/Cross-Flow Drag, Planing Lift, Spray & Slamming
        # ------------------------------------------------------------------
        if calm_fully_sub:
            cv = env.current_vel_world
            if cv[0] == 0.0 and cv[1] == 0.0 and cv[2] == 0.0:
                mean_vw = self._zero3
                v_rel_cg_w = vel_w_cg
                v_rel_cg_b = vel_b_cg
            else:
                mean_vw = np.asarray(cv, dtype=np.float64)
                v_rel_cg_w = vel_w_cg - mean_vw
                v_rel_cg_b = hull_rot.T @ v_rel_cg_w
            mean_aw = self._zero3
        else:
            w_slice = self._slice_swet * wet_arc_frac
            w_sum = float(w_slice.sum())
            if w_sum > 1e-6:
                mean_vw = (w_slice @ vw_s) / w_sum
                mean_aw = (w_slice @ aw_s) / w_sum
            else:
                mean_vw = self._zero3
                mean_aw = self._zero3
            v_rel_cg_w = vel_w_cg - mean_vw
            v_rel_cg_b = hull_rot.T @ v_rel_cg_w
        u_rel = float(v_rel_cg_b[0])

        f_drag_lift_w = np.zeros(3, dtype=np.float64)
        tau_drag_lift_w = np.zeros(3, dtype=np.float64)
        f_slam_w = np.zeros(3, dtype=np.float64)
        tau_slam_w = np.zeros(3, dtype=np.float64)
        drag_total_n = 0.0
        lift_total_n = 0.0

        # (7a) Axial viscous + Hoerner form drag on wetted hull
        if s_wet_hull_now > 1e-4 and abs(u_rel) > 1e-4:
            re_hull = abs(u_rel) * p.length_m / max(env.nu_water, 1e-8)
            cf_hull = self._ittc57_cf(re_hull, p.delta_cf)
            d_hull_x = (
                0.5
                * env.rho_water
                * u_rel
                * abs(u_rel)
                * cf_hull
                * p.form_factor_hull
                * s_wet_hull_now
                * p.junction_allowance
                * f_bed
            )
            f_drag_lift_w += (-d_hull_x) * hull_rot[:, 0]
            drag_total_n += abs(d_hull_x)

        # (7b) Vectorized cross-flow strip drag
        if calm_fully_sub:
            ob0, ob1, ob2 = float(omega_b[0]), float(omega_b[1]), float(omega_b[2])
            vb_y = float(v_rel_cg_b[1]) + ob2 * self._r_slice_dx - ob0 * self._r_slice_dz
            vb_z = float(v_rel_cg_b[2]) - ob1 * self._r_slice_dx
            v_perp_mag = np.hypot(vb_y, vb_z)
            k_cf_s = (env.rho_water * f_bed) * self._slice_k_cf_base * v_perp_mag
            fy_b = k_cf_s * vb_y
            fz_b = k_cf_s * vb_z
            sum_fy = float(fy_b.sum())
            sum_fz = float(fz_b.sum())
            tx_b = float(-(self._r_slice_dz @ fy_b))
            ty_b = float(-(self._r_slice_dx @ fz_b))
            tz_b = float(self._r_slice_dx @ fy_b)
            f_drag_lift_w += sum_fy * hull_rot[:, 1] + sum_fz * hull_rot[:, 2]
            tau_drag_lift_w += tx_b * hull_rot[:, 0] + ty_b * hull_rot[:, 1] + tz_b * hull_rot[:, 2]
        else:
            r_arms_s = slice_world - cg_world[None, :]
            ow0, ow1, ow2 = float(omega_w[0]), float(omega_w[1]), float(omega_w[2])
            v_slice_w = np.empty_like(r_arms_s)
            v_slice_w[:, 0] = vel_w_cg[0] + (ow1 * r_arms_s[:, 2] - ow2 * r_arms_s[:, 1]) - vw_s[:, 0]
            v_slice_w[:, 1] = vel_w_cg[1] + (ow2 * r_arms_s[:, 0] - ow0 * r_arms_s[:, 2]) - vw_s[:, 1]
            v_slice_w[:, 2] = vel_w_cg[2] + (ow0 * r_arms_s[:, 1] - ow1 * r_arms_s[:, 0]) - vw_s[:, 2]
            v_slice_b = v_slice_w @ hull_rot

            v_perp_mag = np.hypot(v_slice_b[:, 1], v_slice_b[:, 2])
            k_cf_s = (env.rho_water * f_bed) * self._slice_k_cf_base * area_frac * v_perp_mag
            f_cf_y_b = k_cf_s * v_slice_b[:, 1]
            f_cf_z_b = k_cf_s * v_slice_b[:, 2]
            f_cf_w = np.outer(f_cf_y_b, hull_rot[:, 1]) + np.outer(f_cf_z_b, hull_rot[:, 2])
            f_drag_lift_w[0] += float(f_cf_w[:, 0].sum())
            f_drag_lift_w[1] += float(f_cf_w[:, 1].sum())
            f_drag_lift_w[2] += float(f_cf_w[:, 2].sum())
            tau_drag_lift_w[0] += float((r_arms_s[:, 1] * f_cf_w[:, 2] - r_arms_s[:, 2] * f_cf_w[:, 1]).sum())
            tau_drag_lift_w[1] += float((r_arms_s[:, 2] * f_cf_w[:, 0] - r_arms_s[:, 0] * f_cf_w[:, 2]).sum())
            tau_drag_lift_w[2] += float((r_arms_s[:, 0] * f_cf_w[:, 1] - r_arms_s[:, 1] * f_cf_w[:, 0]).sum())

        # Bare hull skin-friction roll damping + smooth free-surface wave-radiation damping
        if s_wet_hull_now > 1e-4:
            hull_wet_ratio = s_wet_hull_now / p.s_wet_hull_m2
            tau_hull_roll_b = -(22.0 + 38.0 * abs(float(omega_b[0]))) * float(omega_b[0]) * hull_wet_ratio
            if sub_frac > 0.02 and (not calm_fully_sub or depth_cg < 1.8):
                prox_rad = math.exp(-max(depth_cg, 0.0) / 0.35) if depth_cg < 1.8 else 0.0
                surf_rad = max(_clamp((1.0 - sub_frac) / 0.02, 0.0, 1.0), prox_rad)
            else:
                surf_rad = 0.0
            if surf_rad > 1e-5:
                f_drag_lift_w += (
                    (-220.0 * surf_rad * float(v_rel_cg_b[1])) * hull_rot[:, 1]
                    + (-420.0 * surf_rad * float(v_rel_cg_b[2])) * hull_rot[:, 2]
                )
                tau_drag_lift_w += (
                    tau_hull_roll_b * hull_rot[:, 0]
                    + (-1250.0 * surf_rad * float(omega_b[1])) * hull_rot[:, 1]
                    + (-650.0 * surf_rad * float(omega_b[2])) * hull_rot[:, 2]
                )
            else:
                tau_drag_lift_w += tau_hull_roll_b * hull_rot[:, 0]

        # (7c) Surface ventral planing lift & spray drag (when partially surfaced)
        is_skimming = (not calm_fully_sub) and (sub_frac > 0.02) and (sub_frac < 0.94)
        if is_skimming and u_rel > 2.0:
            # Narrow ventral micro-chine rails (spec §2.1, Z = -0.392 m) using exact circular waterline chord
            belly_wet = self._slice_is_planing * np.where(u_sub > -0.999, sqrt_1m_u2, 0.0)
            a_belly = float((self._slice_aproj * 0.32 * belly_wet).sum())
            alpha_plane = _clamp(theta_up + math.radians(1.0), 0.0, math.radians(16.0))
            if a_belly > 0.02 and alpha_plane > 0.0:
                cl_plane = 0.35 * math.sin(alpha_plane) * math.cos(alpha_plane)
                l_plane = 0.5 * env.rho_water * (u_rel * u_rel) * a_belly * cl_plane
                r_pl_w = hull_rot @ self._planing_pos_b - (cg_world - hull_pos)
                f_drag_lift_w[2] += l_plane
                tau_drag_lift_w[0] += float(r_pl_w[1]) * l_plane
                tau_drag_lift_w[1] -= float(r_pl_w[0]) * l_plane
                lift_total_n += l_plane
                d_pl_x = l_plane * math.tan(alpha_plane)
                f_drag_lift_w += (-d_pl_x) * hull_rot[:, 0]
                drag_total_n += d_pl_x

            skim_bell = math.sin(math.pi * _clamp(sub_frac, 0.0, 1.0)) ** 0.75
            a_spray = 0.0024 * skim_bell
            d_spray = 0.5 * env.rho_water * (u_rel * u_rel) * a_spray
            f_drag_lift_w += (-d_spray) * hull_rot[:, 0]
            drag_total_n += d_spray

        # (7d) Wave-entry von Karman slamming (flat belly-flop ~148 kN vs spear ~15.9 kN at 21 m/s)
        if not calm_fully_sub:
            piercing = (h_s > -r_s) & (h_s < 0.85 * r_s)
            if np.any(piercing):
                v_down_w = np.maximum(-v_slice_w[:, 2], 0.0)
                axis_x_w = hull_rot[:, 0]
                v_dot_ax = v_slice_w @ axis_x_w
                v_norm_vec = v_slice_w - np.outer(v_dot_ax, axis_x_w)
                v_norm_down = np.maximum(-v_norm_vec[:, 2], 0.0)

                d_pen = np.clip((h_s + r_s) / r_s, 0.0, 1.85)
                entry_win = np.where(
                    piercing & (d_pen < 1.0),
                    np.sqrt(np.maximum(1.0 - d_pen, 0.0)),
                    0.0,
                )
                # Textbook von Karman circular-cylinder slamming: (pi/2) * rho * R * ds * v_n^2 (~148 kN flat belly-flop)
                f_belly_s = (0.5 * math.pi) * env.rho_water * r_s * self._slice_ds * entry_win * (v_norm_down * v_norm_down)
                # Axial slender-cone spear entry slamming (~8-16 kN aligned at -28.5..-30 deg, 21 m/s)
                a_cross_s = math.pi * r_s * r_s
                pierce_band = np.where(piercing, np.exp(-((h_s / np.maximum(r_s, 0.08)) ** 2)), 0.0)
                pierce_norm = pierce_band / max(float(pierce_band.sum()), 1.0)
                f_spear_s = (
                    0.5
                    * env.rho_water
                    * 0.145
                    * a_cross_s
                    * pierce_norm
                    * np.where(v_down_w > 1.0, (v_dot_ax * v_dot_ax) * max(-float(axis_x_w[2]), 0.0), 0.0)
                )
                f_slam_pts = -np.outer(f_spear_s, axis_x_w)
                f_slam_pts[:, 2] += f_belly_s
                f_slam_w[0] = float(f_slam_pts[:, 0].sum())
                f_slam_w[1] = float(f_slam_pts[:, 1].sum())
                f_slam_w[2] = float(f_slam_pts[:, 2].sum())
                tau_slam_w[0] = float((r_arms_s[:, 1] * f_slam_pts[:, 2] - r_arms_s[:, 2] * f_slam_pts[:, 1]).sum())
                tau_slam_w[1] = float((r_arms_s[:, 2] * f_slam_pts[:, 0] - r_arms_s[:, 0] * f_slam_pts[:, 2]).sum())
                tau_slam_w[2] = float((r_arms_s[:, 0] * f_slam_pts[:, 1] - r_arms_s[:, 1] * f_slam_pts[:, 0]).sum())

        # ------------------------------------------------------------------
        # 8. Lifting Hydrofoils: Main Hydro-Wings (2x) + Cruciform X-Tail (4x) + Shroud
        # ------------------------------------------------------------------
        wing_cl_sum = 0.0
        wing_cl_cnt = 0
        min_sigma = 99.0
        s_wet_app_now = 0.0

        b_eff_wing = 1.72 * (1.0 - eff_retract) + 1.02 * eff_retract
        ar_wing = (b_eff_wing * b_eff_wing) / max(wing_area_total, 0.05)
        cos_sw = math.cos(sweep_abs)
        cl_alpha_wing = (2.0 * math.pi * cos_sw * ar_wing) / (ar_wing + 2.0 * cos_sw)
        s_wing_side = 0.5 * wing_area_total
        swet_wing_side = 0.5 * wing_swet_total

        q_wp_l, _ = self._joint_state("j_wing_pitch_l")
        q_wp_r, _ = self._joint_state("j_wing_pitch_r")
        semi_len = 0.695 * (1.0 - eff_retract) + 0.440 * eff_retract
        y_ac_wing = p.wing_root_y_m + 0.45 * semi_len * cos_sw
        x_ac_wing = p.wing_root_x_m - 0.35 * semi_len * math.sin(sweep_abs)

        # Unpack rotation matrix & body-frame kinematics once for zero-allocation appendage loop
        r00, r01, r02 = float(hull_rot[0, 0]), float(hull_rot[0, 1]), float(hull_rot[0, 2])
        r10, r11, r12 = float(hull_rot[1, 0]), float(hull_rot[1, 1]), float(hull_rot[1, 2])
        r20, r21, r22 = float(hull_rot[2, 0]), float(hull_rot[2, 1]), float(hull_rot[2, 2])
        hx, hy, hz_p = float(hull_pos[0]), float(hull_pos[1]), float(hull_pos[2])
        cgx_b, cgy_b, cgz_b = float(self.compiled_cg_body[0]), float(self.compiled_cg_body[1]), float(self.compiled_cg_body[2])
        ob0, ob1, ob2 = float(omega_b[0]), float(omega_b[1]), float(omega_b[2])
        is_calm = env.is_calm_uniform
        if is_calm:
            cvx, cvy, cvz = env.current_vel_world
            v_cg_bx = float(vel_b_cg[0]) - (r00 * cvx + r10 * cvy + r20 * cvz)
            v_cg_by = float(vel_b_cg[1]) - (r01 * cvx + r11 * cvy + r21 * cvz)
            v_cg_bz = float(vel_b_cg[2]) - (r02 * cvx + r12 * cvy + r22 * cvz)
            z_surf_c = env.z_surf
        else:
            vcgw0, vcgw1, vcgw2 = float(vel_w_cg[0]), float(vel_w_cg[1]), float(vel_w_cg[2])
            ow0_a, ow1_a, ow2_a = float(omega_w[0]), float(omega_w[1]), float(omega_w[2])
            cgw0, cgw1, cgw2 = float(cg_world[0]), float(cg_world[1]), float(cg_world[2])

        f_app_bx = 0.0
        f_app_by = 0.0
        f_app_bz = 0.0
        t_app_bx = 0.0
        t_app_by = 0.0
        t_app_bz = 0.0
        rho_w = env.rho_water
        nu_w_safe = max(env.nu_water, 1e-8)
        g_si = env.g
        p_atm_m_vap = env.p_atm - env.p_vap
        app_visc_mult = p.form_factor_app * p.junction_allowance * f_bed

        for side_sign, q_wp in ((+1.0, q_wp_l), (-1.0, q_wp_r)):
            py_b = side_sign * y_ac_wing
            pz_w = hz_p + r20 * x_ac_wing + r21 * py_b
            if is_calm:
                h_wing = z_surf_c - pz_w
            else:
                p_ac_w = np.array([hx + r00 * x_ac_wing + r01 * py_b, hy + r10 * x_ac_wing + r11 * py_b, pz_w], dtype=np.float64)
                eta_w_s, vwx, vwy, vwz = env.sample_point_scalar(p_ac_w, self.t)
                h_wing = eta_w_s - pz_w

            if h_wing >= 0.0:
                wet_w = 1.0
            elif h_wing > -0.28 and not is_airborne:
                wet_w = ((h_wing + 0.28) / 0.28) ** 1.25
            else:
                wet_w = 0.0

            if wet_w > 1e-4:
                s_wet_app_now += swet_wing_side * wet_w
                rx_b = x_ac_wing - cgx_b
                ry_b = py_b - cgy_b
                rz_b = -cgz_b
                if is_calm:
                    u_l = v_cg_bx + ob1 * rz_b - ob2 * ry_b
                    w_l = v_cg_bz + ob0 * ry_b - ob1 * rx_b
                else:
                    raw0 = float(p_ac_w[0]) - cgw0
                    raw1 = float(p_ac_w[1]) - cgw1
                    raw2 = pz_w - cgw2
                    vlw0 = vcgw0 + ow1_a * raw2 - ow2_a * raw1 - vwx
                    vlw1 = vcgw1 + ow2_a * raw0 - ow0_a * raw2 - vwy
                    vlw2 = vcgw2 + ow0_a * raw1 - ow1_a * raw0 - vwz
                    u_l = r00 * vlw0 + r10 * vlw1 + r20 * vlw2
                    w_l = r02 * vlw0 + r12 * vlw1 + r22 * vlw2
                spd_l = math.hypot(u_l, w_l)
                if spd_l > 0.25:
                    q_loc = 0.5 * rho_w * spd_l * spd_l
                    sigma_w = (p_atm_m_vap + rho_w * g_si * max(h_wing, 0.0)) / max(q_loc, 1.0)
                    if sigma_w < min_sigma:
                        min_sigma = sigma_w

                    alpha_flow = math.atan2(-w_l, max(abs(u_l), 0.25))
                    cl_w, cd_i_w = self._foil_cl_cd(alpha_flow + q_wp, cl_alpha_wing, ar_wing, p.oswald_e, sigma_w)
                    wing_cl_sum += cl_w
                    wing_cl_cnt += 1

                    cf_w = self._ittc57_cf(spd_l * p.wing_chord_mean_m / nu_w_safe, p.delta_cf)
                    d_visc_w = q_loc * cf_w * swet_wing_side * wet_w * app_visc_mult
                    qs_w = q_loc * s_wing_side * wet_w
                    l_mag = qs_w * cl_w
                    d_tot_w = d_visc_w + qs_w * cd_i_w

                    c_af = math.cos(alpha_flow)
                    s_af = math.sin(alpha_flow)
                    sgn_u = 1.0 if u_l >= 0.0 else -1.0
                    fx_b = -sgn_u * (d_tot_w * c_af - l_mag * s_af)
                    fz_b = l_mag * c_af + d_tot_w * s_af
                    f_app_bx += fx_b
                    f_app_bz += fz_b
                    t_app_bx += ry_b * fz_b
                    t_app_by += rz_b * fx_b - rx_b * fz_b
                    t_app_bz -= ry_b * fx_b
                    drag_total_n += d_tot_w
                    lift_total_n += r20 * fx_b + r22 * fz_b

        # Cruciform X-tail (4x all-moving fins at +/-45, +/-135 deg)
        s_fin = 0.25 * p.xtail_area_total_m2
        swet_fin = 0.25 * p.xtail_swet_total_m2
        ar_fin = 3.2
        cl_alpha_fin = (2.0 * math.pi * ar_fin) / (ar_fin + 2.0)
        xt_x = p.xtail_hub_x_m
        rx_f = xt_x - cgx_b

        for jn, ey, ez, _e_t, p_fin_b in self._xtail_precomp:
            py_f = 0.33 * ey
            pz_f = 0.33 * ez
            pz_fw = hz_p + r20 * xt_x + r21 * py_f + r22 * pz_f
            if is_calm:
                h_fin = z_surf_c - pz_fw
            else:
                p_fin_w = np.array(
                    [
                        hx + r00 * xt_x + r01 * py_f + r02 * pz_f,
                        hy + r10 * xt_x + r11 * py_f + r12 * pz_f,
                        pz_fw,
                    ],
                    dtype=np.float64,
                )
                eta_f_s, vfx, vfy, vfz = env.sample_point_scalar(p_fin_w, self.t)
                h_fin = eta_f_s - pz_fw
            wet_f = _clamp((h_fin + 0.14) / 0.18, 0.0, 1.0) if not is_airborne else 0.0
            if wet_f > 1e-4:
                s_wet_app_now += swet_fin * wet_f
                ry_f = py_f - cgy_b
                rz_f = pz_f - cgz_b
                if is_calm:
                    u_f = v_cg_bx + ob1 * rz_f - ob2 * ry_f
                    vy_f = v_cg_by + ob2 * rx_f - ob0 * rz_f
                    vz_f = v_cg_bz + ob0 * ry_f - ob1 * rx_f
                else:
                    raf0 = float(p_fin_w[0]) - cgw0
                    raf1 = float(p_fin_w[1]) - cgw1
                    raf2 = pz_fw - cgw2
                    vlw0 = vcgw0 + ow1_a * raf2 - ow2_a * raf1 - vfx
                    vlw1 = vcgw1 + ow2_a * raf0 - ow0_a * raf2 - vfy
                    vlw2 = vcgw2 + ow0_a * raf1 - ow1_a * raf0 - vfz
                    u_f = r00 * vlw0 + r10 * vlw1 + r20 * vlw2
                    vy_f = r01 * vlw0 + r11 * vlw1 + r21 * vlw2
                    vz_f = r02 * vlw0 + r12 * vlw1 + r22 * vlw2
                vt_f = vy_f * (-ez) + vz_f * ey
                spd_f = math.hypot(u_f, vt_f)
                if spd_f > 0.25:
                    q_f = 0.5 * rho_w * spd_f * spd_f
                    sigma_f = (p_atm_m_vap + rho_w * g_si * max(h_fin, 0.0)) / max(q_f, 1.0)
                    if sigma_f < min_sigma:
                        min_sigma = sigma_f

                    delta_t = (
                        _clamp((-ey) * xtail_pitch_des + ez * xtail_yaw_des + xtail_roll_des, -p.xtail_limit_rad, p.xtail_limit_rad)
                        if not cmd.zero_power
                        else 0.0
                    )
                    alpha_flow_f = math.atan2(-vt_f, max(abs(u_f), 0.25))
                    cl_f, cd_i_f = self._foil_cl_cd(alpha_flow_f + delta_t, cl_alpha_fin, ar_fin, 0.78, sigma_f)

                    cf_f = self._ittc57_cf(spd_f * p.xtail_chord_m / nu_w_safe, p.delta_cf)
                    d_visc_f = q_f * cf_f * swet_fin * wet_f * app_visc_mult
                    qs_f = q_f * s_fin * wet_f
                    l_f = qs_f * cl_f
                    d_tot_f = d_visc_f + qs_f * cd_i_f

                    fx_fb = -d_tot_f if u_f >= 0.0 else d_tot_f
                    fy_fb = l_f * (-ez)
                    fz_fb = l_f * ey
                    f_app_bx += fx_fb
                    f_app_by += fy_fb
                    f_app_bz += fz_fb
                    t_app_bx += ry_f * fz_fb - rz_f * fy_fb
                    t_app_by += rz_f * fx_fb - rx_f * fz_fb
                    t_app_bz += rx_f * fy_fb - ry_f * fx_fb
                    drag_total_n += d_tot_f

        # Shrouded tail duct viscous drag + ring-wing stabilizing lift
        sh_x = p.shroud_x_m
        pz_shw = hz_p + r20 * sh_x
        if is_calm:
            h_sh = z_surf_c - pz_shw
        else:
            p_shr_w = np.array([hx + r00 * sh_x, hy + r10 * sh_x, pz_shw], dtype=np.float64)
            eta_sh_s, vsx, vsy, vsz = env.sample_point_scalar(p_shr_w, self.t)
            h_sh = eta_sh_s - pz_shw
        u_sh = _clamp(h_sh / p.shroud_radius_m, -1.0, 1.0)
        f_shroud_wet = (math.acos(-u_sh) + u_sh * math.sqrt(max(0.0, 1.0 - u_sh * u_sh))) / math.pi
        rx_sh = sh_x - cgx_b
        rz_sh = -cgz_b
        if f_shroud_wet > 1e-4:
            s_wet_app_now += p.shroud_swet_m2 * f_shroud_wet
            if is_calm:
                u_sh_v = v_cg_bx + ob1 * rz_sh
                vy_sh = v_cg_by + ob2 * rx_sh - ob0 * rz_sh
                vz_sh = v_cg_bz - ob1 * rx_sh
            else:
                rash0 = float(p_shr_w[0]) - cgw0
                rash1 = float(p_shr_w[1]) - cgw1
                rash2 = pz_shw - cgw2
                vlw0 = vcgw0 + ow1_a * rash2 - ow2_a * rash1 - vsx
                vlw1 = vcgw1 + ow2_a * rash0 - ow0_a * rash2 - vsy
                vlw2 = vcgw2 + ow0_a * rash1 - ow1_a * rash0 - vsz
                u_sh_v = r00 * vlw0 + r10 * vlw1 + r20 * vlw2
                vy_sh = r01 * vlw0 + r11 * vlw1 + r21 * vlw2
                vz_sh = r02 * vlw0 + r12 * vlw1 + r22 * vlw2
            spd_sh = math.sqrt(u_sh_v * u_sh_v + vy_sh * vy_sh + vz_sh * vz_sh)
            if spd_sh > 0.25:
                q_sh = 0.5 * rho_w * spd_sh * spd_sh
                cf_sh = self._ittc57_cf(spd_sh * 0.48 / nu_w_safe, p.delta_cf)
                d_sh = q_sh * cf_sh * p.shroud_swet_m2 * f_shroud_wet * app_visc_mult
                k_ring = -0.5 * rho_w * 0.38 * f_shroud_wet * abs(u_sh_v)
                fx_sh = -math.copysign(d_sh, u_sh_v) if abs(u_sh_v) > 1e-3 else 0.0
                fy_sh = k_ring * vy_sh
                fz_sh = k_ring * vz_sh
                f_app_bx += fx_sh
                f_app_by += fy_sh
                f_app_bz += fz_sh
                t_app_bx -= rz_sh * fy_sh
                t_app_by += rz_sh * fx_sh - rx_sh * fz_sh
                t_app_bz += rx_sh * fy_sh
                drag_total_n += d_sh

        # Transform combined appendage body wrench to world frame ONCE
        f_drag_lift_w[0] += r00 * f_app_bx + r01 * f_app_by + r02 * f_app_bz
        f_drag_lift_w[1] += r10 * f_app_bx + r11 * f_app_by + r12 * f_app_bz
        f_drag_lift_w[2] += r20 * f_app_bx + r21 * f_app_by + r22 * f_app_bz
        tau_drag_lift_w[0] += r00 * t_app_bx + r01 * t_app_by + r02 * t_app_bz
        tau_drag_lift_w[1] += r10 * t_app_bx + r11 * t_app_by + r12 * t_app_bz
        tau_drag_lift_w[2] += r20 * t_app_bx + r21 * t_app_by + r22 * t_app_bz

        # ------------------------------------------------------------------
        # 9. Aerodynamic Drag on Exposed Dry Hull Fraction (ISA 1.225 kg/m^3)
        # ------------------------------------------------------------------
        f_dry = _clamp(1.0 - sub_frac, 0.0, 1.0)
        if f_dry > 1e-5 and speed > 1e-4:
            fa_x = -0.5 * env.rho_air * f_dry * p.aero_cda_x_m2 * abs(u_b) * u_b
            fa_y = -0.5 * env.rho_air * f_dry * p.aero_cda_yz_m2 * abs(v_b) * v_b
            fa_z = -0.5 * env.rho_air * f_dry * p.aero_cda_yz_m2 * abs(w_b) * w_b
            f_aero_w = np.array(
                [
                    r00 * fa_x + r01 * fa_y + r02 * fa_z,
                    r10 * fa_x + r11 * fa_y + r12 * fa_z,
                    r20 * fa_x + r21 * fa_y + r22 * fa_z,
                ],
                dtype=np.float64,
            )
            drag_total_n += abs(fa_x)
        else:
            f_aero_w = self._zero3
        tau_aero_w = self._zero3

        # ------------------------------------------------------------------
        # 10. Coaxial 7+5 Shrouded Pump-Jet Thrust + Differential Roll Kick
        # ------------------------------------------------------------------
        if cmd.zero_power:
            thrust_n, shaft_w, eta_p, bus_w = 0.0, 0.0, 0.0, 0.0
            diff_roll_nm = 0.0
            rotor_rpm_pair = (0.0, 0.0)
        else:
            shroud_eff_wet = max(f_shroud_wet, 0.65 * sub_frac) if is_skimming else f_shroud_wet
            thrust_n, shaft_w, eta_p, bus_w = self._solve_pump_jet(
                throttle=cmd.throttle,
                overboost=cmd.overboost,
                u_rel=u_rel,
                f_shroud_wet=shroud_eff_wet,
                rho_w=rho_w,
            )
            if cmd.overboost and shaft_w > p.p_cont_shaft_w + 100.0:
                self.boost_energy_used_s += dt

            if cmd.cmg_mode == "FREE-ROLL" and abs(cmd.roll_rate_cmd_rad_s) > 0.05:
                p_err = cmd.roll_rate_cmd_rad_s - ob0
                diff_roll_nm = _clamp(
                    650.0 * p_err + 180.0 * cmd.roll_rate_cmd_rad_s,
                    -p.diff_roll_kick_max_nm,
                    p.diff_roll_kick_max_nm,
                )
            else:
                diff_roll_nm = 0.0

            base_rpm = p.nominal_rotor_rpm * math.sqrt(max(abs(cmd.throttle), 0.0))
            rpm_diff = 350.0 * (diff_roll_nm / p.diff_roll_kick_max_nm)
            rotor_rpm_pair = (base_rpm + rpm_diff, -(base_rpm - rpm_diff))

            for jn, rpm_val in (("j_rotor_fore", rotor_rpm_pair[0]), ("j_rotor_aft", rotor_rpm_pair[1])):
                if jn in self.dof_adr:
                    omega_r = rpm_val * 2.0 * math.pi / 60.0
                    self._drive_joint(jn, 0.0, qd_des=omega_r, kp=0.0, kd=0.5, tau_limit=40.0)

        if thrust_n != 0.0 or diff_roll_nm != 0.0:
            # In body frame: F_prop_b = (thrust_n, 0, 0), r_jet_b = (rx_sh, 0, rz_sh) -> tau_prop_b = (diff_roll_nm, rz_sh * thrust_n, 0)
            f_prop_w = np.array([r00 * thrust_n, r10 * thrust_n, r20 * thrust_n], dtype=np.float64)
            tp_by = rz_sh * thrust_n
            tau_prop_w = np.array(
                [
                    r00 * diff_roll_nm + r01 * tp_by,
                    r10 * diff_roll_nm + r11 * tp_by,
                    r20 * diff_roll_nm + r21 * tp_by,
                ],
                dtype=np.float64,
            )
        else:
            f_prop_w = self._zero3
            tau_prop_w = self._zero3

        # Optional external disturbance (e.g., H03 wave-slam 3,200 N*m pulse)
        if self._ext_disturbance_fn is not None:
            f_ext_w, tau_ext_b = self._ext_disturbance_fn(self.t, self)
            f_ext_w = np.asarray(f_ext_w, dtype=np.float64)
            tau_ext_w = hull_rot @ np.asarray(tau_ext_b, dtype=np.float64)
        else:
            f_ext_w = self._zero3
            tau_ext_w = self._zero3

        if tau_cmg_b_applied[0] != 0.0 or tau_cmg_b_applied[1] != 0.0 or tau_cmg_b_applied[2] != 0.0:
            tc0, tc1, tc2 = float(tau_cmg_b_applied[0]), float(tau_cmg_b_applied[1]), float(tau_cmg_b_applied[2])
            tau_cmg_w = np.array(
                [r00 * tc0 + r01 * tc1 + r02 * tc2, r10 * tc0 + r11 * tc1 + r12 * tc2, r20 * tc0 + r21 * tc1 + r22 * tc2],
                dtype=np.float64,
            )
        else:
            tau_cmg_w = self._zero3

        # ------------------------------------------------------------------
        # 11. Coupled Lamb (1932) Added-Mass & Viscous-Relieved Munk Moment
        #     Algebraically closed scalar solve for unconditional 400 Hz stability!
        # ------------------------------------------------------------------
        m_eff = self.compiled_mass_kg + delta_m_ballast
        if sub_frac > 1e-4:
            ma_z_wing = p.ma_wing_z_deployed_kg * (1.0 - eff_retract) + p.ma_wing_z_swept_kg * eff_retract
            ia_x_wing = p.ia_wing_x_deployed_kgm2 * (1.0 - eff_retract) + p.ia_wing_x_swept_kgm2 * eff_retract
            am_scale = sub_frac * (rho_w / RHO_SEAWATER_COASTAL)
            ma_x = p.ma_hull_x_kg * am_scale
            ma_y = p.ma_hull_y_kg * am_scale
            ma_z = (p.ma_hull_z_kg + ma_z_wing) * am_scale
            if keel_clear < 1.5 * p.diameter_m:
                ma_z *= min(1.0 + 0.35 / max(keel_clear / p.diameter_m, 0.45), 1.8)
            ia_x = (p.ia_hull_x_kgm2 + ia_x_wing) * am_scale
            ia_y = p.ia_hull_y_kgm2 * am_scale
            ia_z = p.ia_hull_z_kgm2 * am_scale

            fow0 = float(f_buoy_total_w[0] + f_drag_lift_w[0] + f_slam_w[0] + f_aero_w[0] + f_prop_w[0] + f_ext_w[0])
            fow1 = float(f_buoy_total_w[1] + f_drag_lift_w[1] + f_slam_w[1] + f_aero_w[1] + f_prop_w[1] + f_ext_w[1])
            fow2 = float(f_buoy_total_w[2] + f_drag_lift_w[2] + f_slam_w[2] + f_aero_w[2] + f_prop_w[2] + f_ext_w[2]) - self.compiled_mass_kg * g_si
            tow0 = float(tau_buoy_total_w[0] + tau_drag_lift_w[0] + tau_slam_w[0] + tau_prop_w[0] + tau_cmg_w[0] + tau_ext_w[0])
            tow1 = float(tau_buoy_total_w[1] + tau_drag_lift_w[1] + tau_slam_w[1] + tau_prop_w[1] + tau_cmg_w[1] + tau_ext_w[1])
            tow2 = float(tau_buoy_total_w[2] + tau_drag_lift_w[2] + tau_slam_w[2] + tau_prop_w[2] + tau_cmg_w[2] + tau_ext_w[2])

            fob0 = r00 * fow0 + r10 * fow1 + r20 * fow2
            fob1 = r01 * fow0 + r11 * fow1 + r21 * fow2
            fob2 = r02 * fow0 + r12 * fow1 + r22 * fow2
            tob0 = r00 * tow0 + r10 * tow1 + r20 * tow2
            tob1 = r01 * tow0 + r11 * tow1 + r21 * tow2
            tob2 = r02 * tow0 + r12 * tow1 + r22 * tow2

            if calm_fully_sub:
                awb0 = awb1 = awb2 = 0.0
            else:
                maw0, maw1, maw2 = float(mean_aw[0]), float(mean_aw[1]), float(mean_aw[2])
                awb0 = r00 * maw0 + r10 * maw1 + r20 * maw2
                awb1 = r01 * maw0 + r11 * maw1 + r21 * maw2
                awb2 = r02 * maw0 + r12 * maw1 + r22 * maw2

            vrb0, vrb1, vrb2 = float(v_rel_cg_b[0]), float(v_rel_cg_b[1]), float(v_rel_cg_b[2])
            pam0, pam1, pam2 = ma_x * vrb0, ma_y * vrb1, ma_z * vrb2
            fcor0 = -(ob1 * pam2 - ob2 * pam1)
            fcor1 = -(ob2 * pam0 - ob0 * pam2)
            fcor2 = -(ob0 * pam1 - ob1 * pam0)
            vd0 = (fob0 - m_eff * (ob1 * w_b - ob2 * v_b) + fcor0 + ma_x * awb0) / (m_eff + ma_x)
            vd1 = (fob1 - m_eff * (ob2 * u_b - ob0 * w_b) + fcor1 + ma_y * awb1) / (m_eff + ma_y)
            vd2 = (fob2 - m_eff * (ob0 * v_b - ob1 * u_b) + fcor2 + ma_z * awb2) / (m_eff + ma_z)
            fam0 = -ma_x * (vd0 - awb0) + fcor0
            fam1 = -ma_y * (vd1 - awb1) + fcor1
            fam2 = -ma_z * (vd2 - awb2) + fcor2

            id0, id1, id2 = float(self._i_diag_cg[0]), float(self._i_diag_cg[1]), float(self._i_diag_cg[2])
            mr = p.munk_viscous_relief
            tm0 = -mr * (vrb1 * pam2 - vrb2 * pam1)
            tm1 = -mr * (vrb2 * pam0 - vrb0 * pam2)
            tm2 = -mr * (vrb0 * pam1 - vrb1 * pam0)
            iaw0, iaw1, iaw2 = ia_x * ob0, ia_y * ob1, ia_z * ob2
            tcor0 = -(ob1 * iaw2 - ob2 * iaw1)
            tcor1 = -(ob2 * iaw0 - ob0 * iaw2)
            tcor2 = -(ob0 * iaw1 - ob1 * iaw0)
            iw0, iw1, iw2 = id0 * ob0, id1 * ob1, id2 * ob2
            wd0 = (tob0 - (ob1 * iw2 - ob2 * iw1) + tcor0 + tm0) / (id0 + ia_x)
            wd1 = (tob1 - (ob2 * iw0 - ob0 * iw2) + tcor1 + tm1) / (id1 + ia_y)
            wd2 = (tob2 - (ob0 * iw1 - ob1 * iw0) + tcor2 + tm2) / (id2 + ia_z)
            tam0 = -ia_x * wd0 + tcor0 + tm0
            tam1 = -ia_y * wd1 + tcor1 + tm1
            tam2 = -ia_z * wd2 + tcor2 + tm2

            f_am_w = np.array(
                [r00 * fam0 + r01 * fam1 + r02 * fam2, r10 * fam0 + r11 * fam1 + r12 * fam2, r20 * fam0 + r21 * fam1 + r22 * fam2],
                dtype=np.float64,
            )
            tau_am_w = np.array(
                [r00 * tam0 + r01 * tam1 + r02 * tam2, r10 * tam0 + r11 * tam1 + r12 * tam2, r20 * tam0 + r21 * tam1 + r22 * tam2],
                dtype=np.float64,
            )
        else:
            f_am_w = self._zero3
            tau_am_w = self._zero3

        # ------------------------------------------------------------------
        # 12. Apply ALL Physical Wrenches via Explicit mj.mj_applyFT
        # ------------------------------------------------------------------
        f_total_apply_w = (
            f_buoy_total_w + f_drag_lift_w + f_slam_w + f_aero_w + f_prop_w + f_am_w + f_ext_w
        )
        tau_total_apply_w = (
            tau_buoy_total_w
            + tau_drag_lift_w
            + tau_slam_w
            + tau_prop_w
            + tau_am_w
            + tau_cmg_w
            + tau_ext_w
        )
        mj.mj_applyFT(
            m,
            d,
            f_total_apply_w,
            tau_total_apply_w,
            cg_world,
            self.hull_bid,
            d.qfrc_applied,
        )

        # Advance MuJoCo 400 Hz implicitfast integrator
        mj.mj_step(m, d)
        self.step_count += 1
        self.t = self.step_count * dt

        # ------------------------------------------------------------------
        # 13. Post-step Kinematics & Midpoint Work-Energy Closure Ledger
        # ------------------------------------------------------------------
        hull_pos_post = d.xpos[self.hull_bid].copy()
        hull_rot_post = d.xmat[self.hull_bid].reshape(3, 3).copy()
        cg_world_post = hull_pos_post + hull_rot_post @ self.compiled_cg_body
        vel_w_hull_post = d.qvel[dadr : dadr + 3].copy()
        omega_b_post = d.qvel[dadr + 3 : dadr + 6].copy()
        omega_w_post = hull_rot_post @ omega_b_post
        vel_w_cg_post = vel_w_hull_post + _cross3(omega_w_post, cg_world_post - hull_pos_post)
        vel_b_cg_post = hull_rot_post.T @ vel_w_cg_post

        # Midpoint generalized & Cartesian velocities for O(dt^2) energy closure
        v_cg_mid = 0.5 * (vel_w_cg + vel_w_cg_post)
        w_mid = 0.5 * (omega_w + omega_w_post)
        qvel_mid = 0.5 * (qvel_pre + d.qvel)

        vx_m, vy_m, vz_m = float(v_cg_mid[0]), float(v_cg_mid[1]), float(v_cg_mid[2])
        wx_m, wy_m, wz_m = float(w_mid[0]), float(w_mid[1]), float(w_mid[2])

        dw_buoy = (f_buoy_total_w[0] * vx_m + f_buoy_total_w[1] * vy_m + f_buoy_total_w[2] * vz_m + tau_buoy_total_w[0] * wx_m + tau_buoy_total_w[1] * wy_m + tau_buoy_total_w[2] * wz_m) * dt
        dw_hydro = (f_drag_lift_w[0] * vx_m + f_drag_lift_w[1] * vy_m + f_drag_lift_w[2] * vz_m + tau_drag_lift_w[0] * wx_m + tau_drag_lift_w[1] * wy_m + tau_drag_lift_w[2] * wz_m) * dt
        dw_am = (f_am_w[0] * vx_m + f_am_w[1] * vy_m + f_am_w[2] * vz_m + tau_am_w[0] * wx_m + tau_am_w[1] * wy_m + tau_am_w[2] * wz_m) * dt
        dw_slam = (f_slam_w[0] * vx_m + f_slam_w[1] * vy_m + f_slam_w[2] * vz_m + tau_slam_w[0] * wx_m + tau_slam_w[1] * wy_m + tau_slam_w[2] * wz_m) * dt
        dw_aero = (f_aero_w[0] * vx_m + f_aero_w[1] * vy_m + f_aero_w[2] * vz_m) * dt
        dw_prop = (f_prop_w[0] * vx_m + f_prop_w[1] * vy_m + f_prop_w[2] * vz_m + tau_prop_w[0] * wx_m + tau_prop_w[1] * wy_m + tau_prop_w[2] * wz_m) * dt
        dw_cmg = (tau_cmg_w[0] * wx_m + tau_cmg_w[1] * wy_m + tau_cmg_w[2] * wz_m) * dt
        dw_ext = (f_ext_w[0] * vx_m + f_ext_w[1] * vy_m + f_ext_w[2] * vz_m + tau_ext_w[0] * wx_m + tau_ext_w[1] * wy_m + tau_ext_w[2] * wz_m) * dt
        dw_act = float(np.dot(d.qfrc_actuator, qvel_mid)) * dt
        dw_pass = float(np.dot(d.qfrc_passive, qvel_mid)) * dt

        e_now, ke_now, pe_now = self._mechanical_energy()
        led = self.ledger
        led.e_mech_now_j = e_now
        led.ke_rigid_j = ke_now
        led.pe_grav_j = pe_now
        led.w_buoyancy_j += float(dw_buoy)
        led.w_hydro_drag_lift_j += float(dw_hydro)
        led.w_added_mass_j += float(dw_am)
        led.w_slamming_j += float(dw_slam)
        led.w_aero_j += float(dw_aero)
        led.w_propulsion_j += float(dw_prop)
        led.w_cmg_hull_j += float(dw_cmg)
        led.w_actuators_j += dw_act
        led.w_passive_joints_j += dw_pass
        led.w_external_dist_j += float(dw_ext)
        led.w_abs_scale_j += (
            abs(float(dw_buoy))
            + abs(float(dw_hydro))
            + abs(float(dw_am))
            + abs(float(dw_slam))
            + abs(float(dw_aero))
            + abs(float(dw_prop))
            + abs(float(dw_cmg))
            + abs(dw_act)
            + abs(dw_pass)
            + abs(float(dw_ext))
        )
        led.e_bus_prop_drawn_j += bus_w * dt
        led.e_shaft_prop_j += shaft_w * dt
        if cmg_gimbal_power_w >= 0.0:
            led.e_cmg_gimbal_motor_j += cmg_gimbal_power_w * dt
        else:
            led.e_cmg_gimbal_regen_j += (-cmg_gimbal_power_w) * dt

        # Post-step orientation & cradle roll telemetry
        phi_post, theta_post, psi_post = mat_to_aero_euler(hull_rot_post)
        if cradle_bid >= 0:
            cradle_roll_post, _, _ = mat_to_aero_euler(d.xmat[cradle_bid].reshape(3, 3))
        else:
            cradle_roll_post = _wrap_angle(phi_post + self._joint_state("j_cockpit_roll")[0])

        speed_post = math.sqrt(
            float(
                vel_b_cg_post[0] * vel_b_cg_post[0]
                + vel_b_cg_post[1] * vel_b_cg_post[1]
                + vel_b_cg_post[2] * vel_b_cg_post[2]
            )
        )
        slam_mag = math.sqrt(float(f_slam_w[0] * f_slam_w[0] + f_slam_w[1] * f_slam_w[1] + f_slam_w[2] * f_slam_w[2]))
        tel = StepTelemetry(
            t_s=self.t,
            pos_world_m=hull_pos_post,
            vel_world_mps=vel_w_cg_post,
            vel_body_mps=vel_b_cg_post,
            omega_body_rad_s=omega_b_post,
            quat_wxyz=d.xquat[self.hull_bid].copy(),
            roll_deg=math.degrees(phi_post),
            pitch_deg=math.degrees(theta_post),
            yaw_deg=math.degrees(psi_post),
            speed_mps=speed_post,
            depth_m=mean_eta - float(cg_world_post[2]),
            keel_clearance_m=keel_clear,
            submerged_fraction=sub_frac,
            submerged_volume_m3=sub_vol,
            wetted_area_m2=s_wet_hull_now + s_wet_app_now,
            bed_blockage_mult=f_bed,
            wing_span_m=wing_span_now,
            wing_sweep_deg=math.degrees(sweep_abs),
            wing_retract_m=retract_abs,
            wing_cl_mean=(wing_cl_sum / wing_cl_cnt) if wing_cl_cnt > 0 else 0.0,
            cavitation_sigma=min_sigma if min_sigma < 90.0 else 99.0,
            thrust_n=thrust_n,
            drag_total_n=drag_total_n,
            lift_total_n=lift_total_n,
            slamming_force_n=slam_mag,
            shaft_power_kw=shaft_w / 1000.0,
            bus_power_kw=bus_w / 1000.0,
            c_rate=bus_w / (p.battery_kwh * 1000.0),
            eta_prop=eta_p,
            shroud_wet_fraction=f_shroud_wet,
            cmg_gamma_x_deg=math.degrees(self.cmg.state.gamma_x),
            cmg_gamma_y_deg=math.degrees(self.cmg.state.gamma_y),
            cmg_tau_body_nm=tau_cmg_b_applied.copy(),
            cmg_gimbal_power_w=cmg_gimbal_power_w,
            cradle_joint_rad=self._joint_state("j_cockpit_roll")[0],
            cradle_world_roll_deg=math.degrees(cradle_roll_post),
            rotor_rpm=rotor_rpm_pair,
            energy_closure_pct=led.closure_error_pct,
        )
        self.last_telemetry = tel
        return tel
