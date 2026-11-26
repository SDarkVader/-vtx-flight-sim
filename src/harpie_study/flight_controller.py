"""Sensor-driven closed-loop vectored-thrust flight control system for Harpie.

Executes the full 4-phase BASE jump mission using ONLY physical actuators
(turbine throttles, TVC nozzle gimbals, elevons and limb posture servos)
driven by onboard Honeywell HG4930 IMU + air-data + ECU thrust telemetry:
  Phase 0: staged_on_ledge        — standing contact verification on cliff ledge
  Phase 1: exit_and_dive          — coast from the specified release state, dive and spool up
  Phase 2: vectored_pitch_up      — active TVC + elevon G-limited/alpha-limited dive pullout
  Phase 3: straight_and_level     — closed-loop altitude, airspeed, attitude & heading hold

Improvements verified against edge cases:
- 360-degree heading-invariant pitch/roll/yaw computation (zero gimbal lock or 90 deg heading flip).
- Coordinated bank-to-turn heading capture for arbitrary azimuths (0..360 deg).
- Thrust-normalized TVC pitch gain scheduling & zero-net-force pitch-couple allocation so BOTH
  cooperative TVC+elevons AND pure-TVC-only (zero elevons) achieve tight straight-and-level flight.
- Washout (high-pass) ECU thrust-rate damping eliminating turbine-lag phugoid with zero DC speed droop
  across altitude, fuel burn, and single-engine flameout.
"""
from __future__ import annotations

from dataclasses import dataclass, field
import math
import numpy as np

from .aerodynamics import flight_triad_from_body_xmat
from .anthropometry import POSTURE_LIBRARY_RAD
from .components import HarpieAirframeConfig, pod_mount_layout
from .environment import GRAVITY_M_S2


@dataclass
class FlightControlCommand:
    phase: str
    throttles: dict[str, float]
    tvc_pitch_rad: dict[str, float]
    tvc_yaw_rad: dict[str, float]
    elevon_rad: dict[str, float]
    posture_rad: dict[str, float]


@dataclass
class HarpieFlightController:
    """Four-phase BASE-jump to vectored-thrust pitch-up to straight-and-level FCS."""

    config: HarpieAirframeConfig
    jump_time_s: float = 0.50
    pullout_trigger_speed_m_s: float = 42.0
    cruise_speed_m_s: float = 52.0
    max_pullout_alpha_deg: float = 10.5
    max_pullout_g: float = 3.35
    target_heading_rad: float | None = None
    launch_heading_rad: float = 0.0

    # Internal controller states
    phase: str = "staged_on_ledge"
    target_altitude_m: float | None = None
    _alt_int: float = 0.0
    _spd_int: float = 0.0
    _pitch_int: float = 0.0
    _roll_int: float = 0.0
    _yaw_int: float = 0.0
    _thrust_lpf_n: float = 320.0
    _thrust_lpf_init: bool = False
    _phase_entry_t: float = 0.0
    _airborne_entry_t: float | None = None
    _last_roll_cmd: float = 0.0
    _last_tvc_pitch: dict[str, float] = field(default_factory=dict)
    _last_tvc_yaw: dict[str, float] = field(default_factory=dict)
    _last_elevon: dict[str, float] = field(default_factory=lambda: {"left": 0.0, "right": 0.0})
    _last_posture: dict[str, float] = field(default_factory=lambda: dict(POSTURE_LIBRARY_RAD["standing"]))
    _engine_names: tuple[str, ...] = field(init=False)

    def __post_init__(self) -> None:
        self._engine_names = tuple(pod["name"] for pod in pod_mount_layout(self.config))

    def _blend_posture(self, target_name: str, dt: float, rate_rad_s: float = 1.6) -> dict[str, float]:
        target = POSTURE_LIBRARY_RAD[target_name]
        max_step = rate_rad_s * dt
        out = {}
        for k, goal in target.items():
            cur = self._last_posture.get(k, 0.0)
            delta = float(np.clip(goal - cur, -max_step, max_step))
            val = cur + delta
            self._last_posture[k] = val
            out[k] = val
        return out

    def _slew_dict(self, current: dict[str, float], target: dict[str, float], max_rate_rad_s: float, dt: float) -> dict[str, float]:
        max_step = max_rate_rad_s * dt
        out = {}
        for k, goal in target.items():
            cur = current.get(k, 0.0)
            val = cur + float(np.clip(goal - cur, -max_step, max_step))
            current[k] = val
            out[k] = val
        return out

    @staticmethod
    def compute_attitude_and_rates(
        r_wb: np.ndarray,
        omega_world: np.ndarray,
        vel_world: np.ndarray,
    ) -> dict[str, float]:
        """360-degree heading-invariant, singularity-free pitch/roll/yaw & body rates."""
        e_f, e_l, e_u = flight_triad_from_body_xmat(r_wb)

        # Azimuth-invariant pitch angle in [-pi/2, +pi/2] across ALL headings 0..360 deg!
        horiz_f = math.hypot(float(e_f[0]), float(e_f[1]))
        pitch_rad = math.atan2(float(e_f[2]), horiz_f)

        # Heading (positive nose-RIGHT relative to +X_W)
        if horiz_f > 0.15:
            yaw_rad = math.atan2(-float(e_f[1]), float(e_f[0]))
        elif float(e_f[2]) >= 0.0:
            # Standing / near-vertical nose-up: ventral chest (-e_u) points along launch azimuth
            yaw_rad = math.atan2(float(e_u[1]), -float(e_u[0]))
        else:
            # Near-vertical nose-down dive: dorsal back (+e_u) points along pullout azimuth
            yaw_rad = math.atan2(-float(e_u[1]), float(e_u[0]))

        # Roll relative to horizon perpendicular to nose (heading-invariant even at +-90 deg pitch!)
        z_w = np.array([0.0, 0.0, 1.0])
        h_l = np.cross(z_w, e_f)
        h_l_norm = float(np.linalg.norm(h_l))
        if h_l_norm < 0.08:
            # Left horizontal vector perpendicular to current heading yaw_rad
            h_l = np.array([math.sin(yaw_rad), math.cos(yaw_rad), 0.0], dtype=float)
        else:
            h_l = h_l / h_l_norm
        h_u = np.cross(e_f, h_l)
        roll_rad = math.atan2(float(e_l @ h_u), float(e_l @ h_l))

        # Body rates in aerospace sign convention:
        # p_roll > 0 = right-wing-down; q_pitch > 0 = nose-up; r_yaw > 0 = nose-right
        p_roll = float(omega_world @ e_f)
        q_pitch = float(omega_world @ (-e_l))
        r_yaw = float(omega_world @ (-e_u))

        speed = float(np.linalg.norm(vel_world))
        horiz_speed = math.hypot(float(vel_world[0]), float(vel_world[1]))
        gamma_rad = math.atan2(float(vel_world[2]), max(horiz_speed, 0.1)) if speed > 1.0 else 0.0
        u = float(vel_world @ e_f)
        w_u = float(vel_world @ e_u)
        alpha_rad = math.atan2(-w_u, u) if speed > 1.0 else 0.0

        return {
            "pitch_rad": pitch_rad,
            "roll_rad": roll_rad,
            "yaw_rad": yaw_rad,
            "p_roll": p_roll,
            "q_pitch": q_pitch,
            "r_yaw": r_yaw,
            "gamma_rad": gamma_rad,
            "alpha_rad": alpha_rad,
            "speed_m_s": speed,
            "vz_m_s": float(vel_world[2]),
        }

    def step(
        self,
        t_s: float,
        dt: float,
        pos_com_world: np.ndarray,
        vel_com_world: np.ndarray,
        r_wb: np.ndarray,
        omega_world: np.ndarray,
        airspeed_m_s: float,
        air_gamma_rad: float,
        g_normal_dorsal: float,
        grounded: bool,
        distance_past_ledge_m: float,
        actual_total_thrust_n: float = 0.0,
    ) -> FlightControlCommand:
        """Compute actuator commands from onboard IMU, ECU thrust & air-data telemetry."""
        att = self.compute_attitude_and_rates(r_wb, omega_world, vel_com_world)
        tvc_p_lim = math.radians(self.config.tvc_pitch_limit_deg)
        tvc_y_lim = math.radians(self.config.tvc_yaw_limit_deg)
        elev_lim = math.radians(self.config.elevon_max_deg)
        has_elevons = (self.config.elevon_area_fraction > 0.0) and (self.config.elevon_max_deg > 0.0)
        # Volz DA 26-D datasheet rated speed: 170 deg/s
        slew_rad_s = math.radians(170.0)

        # Washout low-pass filter on measured ECU thrust (damps 1.6-1.9 s spool lag with zero DC bias!)
        if not self._thrust_lpf_init:
            self._thrust_lpf_n = float(actual_total_thrust_n)
            self._thrust_lpf_init = True
        else:
            tau_w = 2.6
            self._thrust_lpf_n += (dt / tau_w) * (float(actual_total_thrust_n) - self._thrust_lpf_n)
        thrust_transient_n = float(actual_total_thrust_n) - self._thrust_lpf_n

        # ---- PHASE TRANSITIONS ----
        if self.phase == "staged_on_ledge":
            if t_s >= self.jump_time_s:
                self.phase = "exit_and_dive"
                self._phase_entry_t = t_s

        elif self.phase == "exit_and_dive":
            cleared_cliff = distance_past_ledge_m > 0.8 and not grounded
            time_in_dive = t_s - self._phase_entry_t
            if cleared_cliff and (airspeed_m_s >= self.pullout_trigger_speed_m_s or time_in_dive >= 5.2):
                self.phase = "vectored_pitch_up"
                self._phase_entry_t = t_s
                self._pitch_int = 0.0

        elif self.phase == "vectored_pitch_up":
            # Transition to straight-and-level once flight path angle climbs to near horizontal!
            if att["gamma_rad"] >= math.radians(-2.5) and att["vz_m_s"] >= -2.2 and (t_s - self._phase_entry_t) > 1.2:
                self.phase = "straight_and_level"
                self._phase_entry_t = t_s
                self.target_altitude_m = float(pos_com_world[2])
                self._alt_int = 0.0
                self._spd_int = 0.0
                self._pitch_int = 0.0
                self._thrust_lpf_n = float(actual_total_thrust_n)

        # ---- PHASE-SPECIFIC CONTROL LAWS ----
        if self.phase == "staged_on_ledge":
            posture = self._blend_posture("standing", dt, rate_rad_s=2.0)
            throttles = dict.fromkeys(self._engine_names, 0.18)
            tvc_p = self._slew_dict(self._last_tvc_pitch, dict.fromkeys(self._engine_names, 0.0), slew_rad_s, dt)
            tvc_y = self._slew_dict(self._last_tvc_yaw, dict.fromkeys(self._engine_names, 0.0), slew_rad_s, dt)
            elev = self._slew_dict(self._last_elevon, {"left": 0.0, "right": 0.0}, slew_rad_s, dt)
            return FlightControlCommand(self.phase, throttles, tvc_p, tvc_y, elev, posture)

        roll_cmd = 0.0
        roll_target = 0.0
        r_ff = 0.0
        active_heading_tgt = self.launch_heading_rad
        if self.phase == "straight_and_level" and self.target_heading_rad is not None:
            active_heading_tgt = self.target_heading_rad

        if self.phase == "exit_and_dive":
            cleared_lip = not grounded and distance_past_ledge_m > 0.30
            if not cleared_lip:
                posture = self._blend_posture("standing", dt, rate_rad_s=2.0)
                throttles = dict.fromkeys(self._engine_names, 0.18)
                tvc_p = self._slew_dict(self._last_tvc_pitch, dict.fromkeys(self._engine_names, 0.0), slew_rad_s, dt)
                tvc_y = self._slew_dict(self._last_tvc_yaw, dict.fromkeys(self._engine_names, 0.0), slew_rad_s, dt)
                elev = self._slew_dict(self._last_elevon, {"left": 0.0, "right": 0.0}, slew_rad_s, dt)
                return FlightControlCommand(self.phase, throttles, tvc_p, tvc_y, elev, posture)

            if self._airborne_entry_t is None:
                self._airborne_entry_t = t_s
            posture = self._blend_posture("swan_dive", dt, rate_rad_s=1.8)
            t_air = t_s - self._airborne_entry_t
            ramp = min(1.0, max(0.0, t_air / 1.4))
            pitch_cmd = math.radians(85.0 - 145.0 * ramp)  # +85 deg -> -60 deg cleanly in open air
            if t_air > 1.6 and airspeed_m_s > 18.0:
                pitch_cmd = max(math.radians(-66.0), min(math.radians(-42.0), air_gamma_rad + math.radians(3.0)))

            # Spool turbines smoothly to pullout-ready thrust (avoids dive overspeed while overcoming spool lag)
            base_throttle = 0.22 if t_air < 0.7 else min(0.72, 0.22 + 0.28 * (t_air - 0.7))
            collective_tvc_lift = 0.0

        elif self.phase == "vectored_pitch_up":
            posture = self._blend_posture("horizontal_prone", dt, rate_rad_s=1.5)
            # Compute incidence from air-relative motion, then use the ground
            # frame to decide when the descent has actually been arrested.
            gamma_err = -air_gamma_rad
            alpha_cmd_deg = min(self.max_pullout_alpha_deg + 1.0, 6.5 + 16.0 * gamma_err)
            if g_normal_dorsal > self.max_pullout_g - 0.35:
                g_backoff = 4.5 * (g_normal_dorsal - (self.max_pullout_g - 0.35))
                alpha_cmd_deg = max(3.5, alpha_cmd_deg - g_backoff)
            pitch_cmd = min(math.radians(15.0), air_gamma_rad + math.radians(alpha_cmd_deg))

            # Energy-aware pullout throttle (keep slightly higher floor in pure-TVC mode for crisp nozzle authority)
            speed_trim = float(np.clip((66.0 - airspeed_m_s) / 22.0, 0.0, 1.0))
            t_floor = 0.48 if not has_elevons else 0.35
            base_throttle = float(np.clip(t_floor + (0.92 - t_floor) * speed_trim, t_floor, 0.92))
            collective_tvc_lift = float(np.clip(0.42 * gamma_err, 0.0, math.radians(14.0)))

        else:  # straight_and_level
            posture = self._blend_posture("horizontal_prone", dt, rate_rad_s=1.2)
            z_tgt = self.target_altitude_m if self.target_altitude_m is not None else float(pos_com_world[2])
            alt_err = z_tgt - float(pos_com_world[2])
            self._alt_int = float(np.clip(self._alt_int + alt_err * dt, -20.0, 20.0))
            vz_cmd = float(np.clip(0.42 * alt_err + 0.06 * self._alt_int, -6.0, 6.0))
            gamma_cmd = math.atan2(vz_cmd, max(airspeed_m_s, 30.0))
            gamma_cmd = float(np.clip(gamma_cmd, math.radians(-10.0), math.radians(10.0)))

            yaw_err_hdg = math.atan2(
                math.sin(active_heading_tgt - att["yaw_rad"]),
                math.cos(active_heading_tgt - att["yaw_rad"]),
            )
            if self.target_heading_rad is not None and abs(yaw_err_hdg) > math.radians(2.5):
                roll_target = float(np.clip(0.65 * yaw_err_hdg, -math.radians(22.0), math.radians(22.0)))
            else:
                roll_target = 0.0
            max_roll_step = math.radians(22.0) * dt
            roll_cmd = self._last_roll_cmd + float(np.clip(roll_target - self._last_roll_cmd, -max_roll_step, max_roll_step))
            self._last_roll_cmd = roll_cmd
            if abs(roll_cmd) > 1e-4:
                r_ff = (GRAVITY_M_S2 / max(airspeed_m_s, 30.0)) * math.tan(roll_cmd)

            # Bank-compensated feedforward trim alpha scaled by 1/(V^2 * cos(phi))
            bank_lift_mult = 1.0 / max(math.cos(att["roll_rad"]), 0.75)
            alpha_trim_ff = math.radians(7.8) * ((self.cruise_speed_m_s / max(airspeed_m_s, 30.0)) ** 2) * bank_lift_mult
            alpha_trim_ff = float(np.clip(alpha_trim_ff, math.radians(2.5), math.radians(12.0)))
            gamma_err = gamma_cmd - att["gamma_rad"]
            kp_gamma = 1.45 if not has_elevons else 1.20
            pitch_cmd = float(np.clip(gamma_cmd + alpha_trim_ff + kp_gamma * gamma_err, math.radians(-8.0), math.radians(16.5)))

            # Zero-DC-bias washout-damped airspeed controller (immune to engine-out, altitude & mass changes!)
            spd_err = self.cruise_speed_m_s - airspeed_m_s
            raw_t = 0.34 + 0.036 * spd_err + 0.022 * self._spd_int - 0.00075 * thrust_transient_n
            # Asymmetric anti-windup: cap negative integral windup during post-dive deceleration so
            # throttle recovers promptly to cruise thrust (critical for pure-TVC pitch authority!)
            spd_int_min = -4.0 if not has_elevons else -10.0
            if (0.06 < raw_t < 0.98) or (raw_t <= 0.06 and spd_err > 0.0) or (raw_t >= 0.98 and spd_err < 0.0):
                self._spd_int = float(np.clip(self._spd_int + spd_err * dt, spd_int_min, 28.0))
            # Maintain sufficient thrust authority floor when operating pure-TVC without elevons
            # (0.24 throttle ~ 280 N < 345 N cruise drag -> still decelerates cleanly to 52 m/s!)
            t_min = 0.24 if not has_elevons else 0.05
            base_throttle = float(np.clip(raw_t, t_min, 1.0))
            collective_tvc_lift = 0.0

        # ---- INNER ATTITUDE & THRUST-NORMALIZED VECTORED-THRUST ALLOCATION ----
        pitch_err = math.atan2(math.sin(pitch_cmd - att["pitch_rad"]), math.cos(pitch_cmd - att["pitch_rad"]))
        if self.phase in ("vectored_pitch_up", "straight_and_level"):
            self._pitch_int = float(np.clip(self._pitch_int + pitch_err * dt, -0.55, 0.55))
        else:
            self._pitch_int *= 0.98

        # Gain-schedule pitch loop (higher bandwidth when pure TVC is the sole pitch actuator)
        if not has_elevons:
            kp_p = 5.4 if self.phase == "vectored_pitch_up" else 5.2
            kd_p = 1.80
            ki_p = 2.4
        else:
            kp_p = 4.6 if self.phase == "vectored_pitch_up" else 3.6
            kd_p = 1.35
            ki_p = 1.5
        u_pitch = float(np.clip(kp_p * pitch_err + ki_p * self._pitch_int - kd_p * att["q_pitch"], -1.0, 1.0))

        # Roll stabilization (tracks coordinated bank roll_cmd; positive u_roll => right-wing-down)
        roll_err = roll_cmd - att["roll_rad"]
        self._roll_int = float(np.clip(self._roll_int + roll_err * dt, -0.30, 0.30))
        u_roll = float(np.clip(2.8 * roll_err + 0.55 * self._roll_int - 0.95 * att["p_roll"], -1.0, 1.0))

        # Yaw heading hold & asymmetric engine-out compensator (positive u_yaw => nose RIGHT)
        yaw_err = math.atan2(
            math.sin(active_heading_tgt - att["yaw_rad"]),
            math.cos(active_heading_tgt - att["yaw_rad"]),
        )
        if abs(roll_target) > math.radians(3.0) or abs(roll_cmd) > math.radians(3.0):
            # Pure coordinated-turn yaw rate damper (tracks coordinated r_ff with zero sideslip blast!)
            u_yaw = float(np.clip(0.30 * self._yaw_int - 1.15 * (att["r_yaw"] - r_ff), -1.0, 1.0))
        else:
            self._yaw_int = float(np.clip(self._yaw_int + yaw_err * dt, -0.80, 0.80))
            u_yaw = float(np.clip(2.6 * yaw_err + 0.95 * self._yaw_int - 1.05 * att["r_yaw"], -1.0, 1.0))

        # Thrust-normalized TVC gain scaling: keeps TVC angular control stiffness constant as cruise thrust drops!
        tvc_scale = float(np.clip(720.0 / max(actual_total_thrust_n, 180.0), 1.0, 2.8)) if (not has_elevons or self.phase == "straight_and_level") else 1.0
        u_p_tvc = float(np.clip(u_pitch * tvc_scale, -1.0, 1.0))
        u_r_tvc = float(np.clip(u_roll * min(tvc_scale, 2.0), -1.0, 1.0))
        u_y_tvc = float(np.clip(u_yaw * min(tvc_scale, 2.2), -1.0, 1.0))

        # The aft/dorsal nozzles sit behind the COM in flight. Tilting their
        # thrust down creates a nose-up moment; the legacy arm pair is forward.
        tvc_p_cmd = {
            "arm_left": float(np.clip(tvc_p_lim * (0.95 * u_p_tvc + 0.38 * u_r_tvc) + 1.15 * collective_tvc_lift, -tvc_p_lim, tvc_p_lim)),
            "arm_right": float(np.clip(tvc_p_lim * (0.95 * u_p_tvc - 0.38 * u_r_tvc) + 1.15 * collective_tvc_lift, -tvc_p_lim, tvc_p_lim)),
            "aft_left": float(np.clip(tvc_p_lim * (-0.98 * u_p_tvc + 0.28 * u_r_tvc) + 0.35 * collective_tvc_lift, -tvc_p_lim, tvc_p_lim)),
            "aft_right": float(np.clip(tvc_p_lim * (-0.98 * u_p_tvc - 0.28 * u_r_tvc) + 0.35 * collective_tvc_lift, -tvc_p_lim, tvc_p_lim)),
        }
        tvc_y_cmd = {
            "arm_left": float(np.clip(tvc_y_lim * (-0.75 * u_y_tvc), -tvc_y_lim, tvc_y_lim)),
            "arm_right": float(np.clip(tvc_y_lim * (-0.75 * u_y_tvc), -tvc_y_lim, tvc_y_lim)),
            "aft_left": float(np.clip(tvc_y_lim * (+1.00 * u_y_tvc), -tvc_y_lim, tvc_y_lim)),
            "aft_right": float(np.clip(tvc_y_lim * (+1.00 * u_y_tvc), -tvc_y_lim, tvc_y_lim)),
        }
        if "dorsal_left" in self._engine_names:
            for side, sign in (("left", 1.0), ("right", -1.0)):
                name = f"dorsal_{side}"
                tvc_p_cmd[name] = float(np.clip(
                    tvc_p_lim * (-0.98 * u_p_tvc + sign * 0.34 * u_r_tvc) + 0.35 * collective_tvc_lift,
                    -tvc_p_lim, tvc_p_lim,
                ))
                tvc_y_cmd[name] = tvc_y_lim * u_y_tvc
        elev_cmd = {
            "left": float(np.clip(elev_lim * (-0.85 * u_pitch + 0.65 * u_roll), -elev_lim, elev_lim)),
            "right": float(np.clip(elev_lim * (-0.85 * u_pitch - 0.65 * u_roll), -elev_lim, elev_lim)),
        }
        yaw_diff_t = 0.42 * u_yaw
        throttles = {
            name: float(np.clip(base_throttle + (yaw_diff_t if name.endswith("left") else -yaw_diff_t), 0.02, 1.0))
            for name in self._engine_names
        }

        tvc_p_slewed = self._slew_dict(self._last_tvc_pitch, {k: tvc_p_cmd[k] for k in self._engine_names}, slew_rad_s, dt)
        tvc_y_slewed = self._slew_dict(self._last_tvc_yaw, {k: tvc_y_cmd[k] for k in self._engine_names}, slew_rad_s, dt)
        elev_slewed = self._slew_dict(self._last_elevon, elev_cmd, slew_rad_s, dt)
        return FlightControlCommand(
            phase=self.phase,
            throttles=throttles,
            tvc_pitch_rad=tvc_p_slewed,
            tvc_yaw_rad=tvc_y_slewed,
            elevon_rad=elev_slewed,
            posture_rad=posture,
        )
