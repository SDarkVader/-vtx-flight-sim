"""
VTX JS - Nevaldi (R0.1) — Automated 400 Hz Acceptance Gates (G01-G05),
Physics-Honesty Verification Checks, Visual-vs-Physics Parity Proof & Baseline Audit.
"""

from __future__ import annotations

import importlib.util
import math
import sys
from dataclasses import dataclass
from typing import Any, Dict, List, Optional

import mujoco
import numpy as np

from .plant import (
    ControlCommand,
    NevaldiController,
    NevaldiEnvironment,
    TelemetryFrame,
    VehicleMode,
    evaluate_kinematic_roll_contact_clearance,
    evaluate_static_lean_clearance,
)
from .profiles import VehicleProfile


@dataclass
class GateResult:
    gate_id: str
    title: str
    passed: bool
    summary: str
    metrics: Dict[str, Any]


def run_acceptance_gates(
    profile: VehicleProfile,
    occupied: bool = True,
    xml_path: Optional[str] = None,
    telemetry_by_gate: Optional[Dict[str, List[TelemetryFrame]]] = None,
    telemetry_stride: int = 4,
) -> List[GateResult]:
    """
    Execute verification gates G01 through G05 at 400 Hz:
      - G01: Geometry, SI datum, derived CG/inertia, PD check & static/kinematic lean clearance
      - G02: Static load settling, normal-force sum vs weight (+-2%), zero drift, zero hull hits
      - G03: Cornering stability (R=35 m @ 15 m/s), lean clearance & zero balance assist at speed
      - G04: Straight acceleration to 80 m/s gate & Proving Apron braking (<= 550 m runout)
      - G05: Hover lift-off, steady clearance hold (RMS <= 50 mm) + 6 m/s crosswind gust,
             forward hover cruise, and rolling Hover -> Road touchdown
    """
    results: List[GateResult] = []
    env = NevaldiEnvironment(profile, occupied=occupied, xml_path=xml_path)
    ctrl = NevaldiController(env)

    # --------------------------------------------------------------------------
    # GATE G01: Geometry, Datum, Derived Inertia & Lean Clearance
    # --------------------------------------------------------------------------
    env.reset()
    fw_pos = env.data.xpos[env.front_wheel_body_id].copy()
    rw_pos = env.data.xpos[env.rear_wheel_body_id].copy()
    measured_wb = float(fw_pos[0] - rw_pos[0])
    wb_err_mm = abs(measured_wb - profile.wheelbase_m) * 1000.0
    expected_mass = profile.loaded_mass_kg if occupied else profile.vehicle_mass_kg
    mass_err_kg = abs(env.total_mass_kg - expected_mass)
    min_lean_deg, limiting_geom = evaluate_static_lean_clearance(profile, env.model, env.data)
    kin_lean_deg, kin_geom = evaluate_kinematic_roll_contact_clearance(profile, env.model, env.data)
    i_diag = np.diag(env.inertia_chassis)
    eigvals = np.linalg.eigvalsh(0.5 * (env.inertia_chassis + env.inertia_chassis.T))
    is_pd = bool(np.all(eigvals > 0.0))

    g01_pass = (
        (wb_err_mm <= 5.0)
        and (mass_err_kg <= 0.5)
        and (min_lean_deg >= profile.target_lean_deg)
        and (kin_lean_deg >= profile.target_lean_deg)
        and is_pd
        and (abs(1.0 / env.model.opt.timestep - 400.0) < 1e-6)
    )
    results.append(
        GateResult(
            gate_id="G01",
            title="Geometry, SI Datum, Derived Inertia & Lean Clearance",
            passed=g01_pass,
            summary=(
                f"WB={measured_wb:.4f}m (err {wb_err_mm:.2f}mm), "
                f"Mass={env.total_mass_kg:.2f}kg, "
                f"Derived CG=({env.cg_chassis[0]:+.3f}, {env.cg_chassis[1]:+.3f}, {env.cg_chassis[2]:.3f})m "
                f"[spec assumed z={profile.assumed_loaded_cg_xyz_m[2]:.3f}m], "
                f"Lean clearance={min_lean_deg:.1f}deg analytic / {kin_lean_deg:.1f}deg kinematic ({limiting_geom})"
            ),
            metrics={
                "measured_wheelbase_m": round(measured_wb, 5),
                "wheelbase_err_mm": round(wb_err_mm, 4),
                "mass_kg": round(env.total_mass_kg, 4),
                "mass_err_kg": round(mass_err_kg, 6),
                "derived_cg_xyz_m": [round(float(v), 5) for v in env.cg_chassis],
                "Ixx_kgm2": round(float(i_diag[0]), 3),
                "Iyy_kgm2": round(float(i_diag[1]), 3),
                "Izz_kgm2": round(float(i_diag[2]), 3),
                "Ixz_kgm2": round(float(env.inertia_chassis[0, 2]), 3),
                "inertia_eigenvalues_kgm2": [round(float(e), 4) for e in eigvals],
                "inertia_positive_definite": is_pd,
                "analytic_lean_clearance_deg": round(min_lean_deg, 2),
                "analytic_limiting_geom": limiting_geom,
                "kinematic_roll_contact_deg": round(kin_lean_deg, 2),
                "kinematic_limiting_geom": kin_geom,
                "timestep_hz": round(1.0 / float(env.model.opt.timestep), 3),
            },
        )
    )

    # --------------------------------------------------------------------------
    # GATE G02: Static Load & Balance Settling (3.0 s at 400 Hz)
    # --------------------------------------------------------------------------
    env.reset()
    ctrl.reset()
    cmd_idle = ControlCommand(target_speed_mps=0.0, brake_fraction=0.2)
    frames_g02: List[TelemetryFrame] = []
    hull_hits_g02 = 0
    for step_i in range(int(3.0 * profile.sim_rate_hz)):
        fr = ctrl.step(cmd_idle)
        hull_hits_g02 += fr.hull_contacts
        if step_i % telemetry_stride == 0:
            frames_g02.append(fr)
    if telemetry_by_gate is not None:
        telemetry_by_gate["G02"] = frames_g02

    steady = frames_g02[-len(frames_g02) // 3 :]
    weight_n = env.total_mass_kg * profile.gravity_mps2
    avg_fn_f = float(np.mean([f.front_normal_n for f in steady]))
    avg_fn_r = float(np.mean([f.rear_normal_n for f in steady]))
    fn_sum = avg_fn_f + avg_fn_r
    load_err_pct = abs(fn_sum - weight_n) / weight_n * 100.0
    max_roll_g02 = max(abs(f.roll_deg) for f in steady)
    drift_m = math.hypot(steady[-1].pos_x, steady[-1].pos_y)

    g02_pass = (
        (load_err_pct <= 2.0)
        and (hull_hits_g02 == 0)
        and (max_roll_g02 < 2.0)
        and (drift_m < 0.15)
    )
    results.append(
        GateResult(
            gate_id="G02",
            title="Static Load Settling & Balance (3.0 s)",
            passed=g02_pass,
            summary=(
                f"Fn_total={fn_sum:.1f}N vs Weight={weight_n:.1f}N (err {load_err_pct:.2f}%), "
                f"F/R split={avg_fn_f/max(fn_sum,1)*100:.1f}%/{avg_fn_r/max(fn_sum,1)*100:.1f}%, "
                f"Max roll={max_roll_g02:.2f}deg, Drift={drift_m:.4f}m, Hull hits={hull_hits_g02}"
            ),
            metrics={
                "fn_total_n": round(fn_sum, 2),
                "weight_n": round(weight_n, 2),
                "load_err_pct": round(load_err_pct, 4),
                "front_normal_n": round(avg_fn_f, 2),
                "rear_normal_n": round(avg_fn_r, 2),
                "front_load_pct": round(avg_fn_f / max(fn_sum, 1.0) * 100.0, 2),
                "rear_load_pct": round(avg_fn_r / max(fn_sum, 1.0) * 100.0, 2),
                "max_roll_deg": round(max_roll_g02, 4),
                "drift_m": round(drift_m, 5),
                "susp_sag_front_mm": round(steady[-1].susp_f_m * 1000.0, 2),
                "susp_sag_rear_mm": round(steady[-1].susp_r_m * 1000.0, 2),
                "balance_assist_nm": round(steady[-1].balance_torque_nm, 3),
                "hull_contacts": hull_hits_g02,
            },
        )
    )

    # --------------------------------------------------------------------------
    # GATE G03: Cornering Stability & Lean Clearance (R=35 m @ 15 m/s)
    # --------------------------------------------------------------------------
    env.reset(init_speed_mps=8.0)
    ctrl.reset()
    v_turn = 15.0
    r_turn = 35.0
    yaw_rate_turn = v_turn / r_turn
    hull_hits_g03 = 0
    rolls_g03: List[float] = []
    steers_g03: List[float] = []
    speeds_g03: List[float] = []
    bal_at_speed: List[float] = []
    frames_g03: List[TelemetryFrame] = []
    for step_i in range(int(7.0 * profile.sim_rate_hz)):
        t_now = step_i * profile.dt
        yr_cmd = yaw_rate_turn * min(1.0, max(0.0, (t_now - 1.5) / 1.5))
        fr = ctrl.step(ControlCommand(target_speed_mps=v_turn, target_yaw_rate_radps=yr_cmd))
        hull_hits_g03 += fr.hull_contacts
        if telemetry_by_gate is not None and step_i % telemetry_stride == 0:
            frames_g03.append(fr)
        if t_now >= 3.5:
            rolls_g03.append(fr.roll_deg)
            steers_g03.append(fr.steer_deg)
            speeds_g03.append(math.hypot(fr.vel_x, fr.vel_y))
            bal_at_speed.append(abs(fr.balance_torque_nm))
    if telemetry_by_gate is not None:
        telemetry_by_gate["G03"] = frames_g03

    avg_lean = abs(float(np.mean(rolls_g03)))
    max_lean = max(abs(r) for r in rolls_g03)
    avg_speed_g03 = float(np.mean(speeds_g03))
    max_bal_trq = max(bal_at_speed)
    expected_lean = math.degrees(math.atan2(v_turn ** 2, profile.gravity_mps2 * r_turn))
    g03_pass = (
        (hull_hits_g03 == 0)
        and (abs(avg_lean - expected_lean) < 6.0)
        and (max_lean < 42.0)
        and (max_bal_trq == 0.0)
    )
    results.append(
        GateResult(
            gate_id="G03",
            title="Cornering Stability & Lean Clearance (R=35 m @ 15 m/s)",
            passed=g03_pass,
            summary=(
                f"Steady lean={avg_lean:.1f}deg (analytic {expected_lean:.1f}deg, peak {max_lean:.1f}deg), "
                f"Speed={avg_speed_g03:.2f}m/s, Balance assist at speed={max_bal_trq:.1f}Nm, Hull hits={hull_hits_g03}"
            ),
            metrics={
                "steady_lean_deg": round(avg_lean, 2),
                "analytic_lean_deg": round(expected_lean, 2),
                "peak_lean_deg": round(max_lean, 2),
                "avg_steer_deg": round(float(np.mean(steers_g03)), 3),
                "steady_ground_speed_mps": round(avg_speed_g03, 2),
                "max_balance_assist_at_speed_nm": round(max_bal_trq, 4),
                "hull_contacts": hull_hits_g03,
            },
        )
    )

    # --------------------------------------------------------------------------
    # GATE G04: Straight Speed Ladder (80 m/s Gate) & Proving Apron Braking
    # --------------------------------------------------------------------------
    env.reset(init_speed_mps=0.0)
    ctrl.reset()
    gate_speed_mps = 80.0
    hull_hits_g04 = 0
    max_speed_reached = 0.0
    rpm_at_peak = 0.0
    peak_wheel_kw = 0.0
    brake_start_x = 0.0
    brake_start_v = 0.0
    brake_start_t = 0.0
    braking = False
    stop_x = 0.0
    stop_t = 0.0
    max_slip_g04 = 0.0
    frames_g04: List[TelemetryFrame] = []

    for step_i in range(int(30.0 * profile.sim_rate_hz)):
        if not braking:
            fr = ctrl.step(ControlCommand(target_speed_mps=gate_speed_mps))
            speed_now = math.hypot(fr.vel_x, fr.vel_y)
            if speed_now > max_speed_reached:
                max_speed_reached = speed_now
                rpm_at_peak = fr.wheel_r_rpm
            peak_wheel_kw = max(peak_wheel_kw, fr.road_wheel_power_kw)
            max_slip_g04 = max(max_slip_g04, abs(fr.rear_slip_ratio))
            if speed_now >= gate_speed_mps - 0.5 or step_i >= int(16.0 * profile.sim_rate_hz):
                braking = True
                brake_start_x = fr.pos_x
                brake_start_v = speed_now
                brake_start_t = fr.sim_time_s
        else:
            fr = ctrl.step(ControlCommand(target_speed_mps=0.0, brake_fraction=1.0))
            if fr.vel_x <= 0.5:
                stop_x = fr.pos_x
                stop_t = fr.sim_time_s
                if telemetry_by_gate is not None:
                    frames_g04.append(fr)
                break
        hull_hits_g04 += fr.hull_contacts
        if telemetry_by_gate is not None and step_i % telemetry_stride == 0:
            frames_g04.append(fr)
    if telemetry_by_gate is not None:
        telemetry_by_gate["G04"] = frames_g04

    stop_dist_m = max(0.0, (stop_x if stop_x > 0.0 else fr.pos_x) - brake_start_x)
    brake_dur_s = max(0.0, (stop_t if stop_t > 0.0 else fr.sim_time_s) - brake_start_t)
    mean_brake_g = (
        (brake_start_v / max(brake_dur_s, 1e-6)) / profile.gravity_mps2
        if brake_dur_s > 0.0
        else 0.0
    )
    ideal_08g_dist = (brake_start_v ** 2) / (2.0 * 0.8 * profile.gravity_mps2)
    analytic_rpm = (max_speed_reached / profile.rear_wheel_radius_m) * 60.0 / (2.0 * math.pi)
    g04_pass = (
        (max_speed_reached >= 78.0)
        and (stop_dist_m <= 550.0)
        and (hull_hits_g04 == 0)
        and (abs(fr.roll_deg) < 8.0)
        and (peak_wheel_kw <= profile.rear_motor_peak_power_w / 1000.0 + 1.0)
    )
    results.append(
        GateResult(
            gate_id="G04",
            title="Road Acceleration to 80 m/s Gate & Proving Apron Braking",
            passed=g04_pass,
            summary=(
                f"Peak v={max_speed_reached:.1f}m/s ({rpm_at_peak:.0f} rear RPM vs {analytic_rpm:.0f} ideal), "
                f"Accel dist={brake_start_x:.1f}m (Apron feed 850m) in {brake_start_t:.2f}s, "
                f"Stop dist={stop_dist_m:.1f}m (ideal 0.8g={ideal_08g_dist:.1f}m, Apron limit 550m), "
                f"Peak wheel P={peak_wheel_kw:.1f}kW, Hull hits={hull_hits_g04}"
            ),
            metrics={
                "peak_speed_mps": round(max_speed_reached, 2),
                "rear_rpm_at_peak": round(rpm_at_peak, 1),
                "analytic_rear_rpm": round(analytic_rpm, 1),
                "accel_dist_to_gate_m": round(brake_start_x, 1),
                "accel_time_to_gate_s": round(brake_start_t, 2),
                "braking_entry_mps": round(brake_start_v, 2),
                "stop_dist_m": round(stop_dist_m, 1),
                "ideal_0p8g_stop_dist_m": round(ideal_08g_dist, 1),
                "mean_braking_decel_g": round(mean_brake_g, 3),
                "peak_wheel_power_kw": round(peak_wheel_kw, 2),
                "max_rear_slip_ratio": round(max_slip_g04, 4),
                "energy_used_kj": round(fr.cumulative_energy_kj, 1),
                "final_roll_deg": round(fr.roll_deg, 3),
                "hull_contacts": hull_hits_g04,
            },
        )
    )

    # --------------------------------------------------------------------------
    # GATE G05: Hover Lift-off, Steady Hold + 6 m/s Wind, Cruise & Touchdown
    # --------------------------------------------------------------------------
    env.reset(init_speed_mps=0.0)
    ctrl.reset()
    hold_dur = profile.hover_hold_duration_s
    t_lift_cmd = 1.0
    t_steady_start = 4.0
    t_steady_end = t_steady_start + hold_dur
    t_cruise_end = t_steady_end + 3.5
    t_total = t_cruise_end + 4.0

    steady_gap_errs: List[float] = []
    steady_contacts = 0
    steady_sat_steps = 0
    steady_ideal_kw: List[float] = []
    steady_bus_kw: List[float] = []
    steady_max_roll = 0.0
    steady_max_pitch = 0.0
    hull_hits_g05 = 0
    max_hover_v = 0.0
    touchdown_max_fn = 0.0
    frames_g05: List[TelemetryFrame] = []

    n_steps = int(t_total * profile.sim_rate_hz)
    for step_i in range(n_steps):
        t_now = step_i * profile.dt
        if (t_steady_start + 0.4 * hold_dur) <= t_now <= (t_steady_start + 0.4 * hold_dur + 4.0):
            env.wind_world_mps = np.array([0.0, 6.0, 0.0])
        else:
            env.wind_world_mps = np.zeros(3)

        if t_now < t_lift_cmd:
            cmd = ControlCommand(request_hover=False, target_speed_mps=0.0)
        elif t_now < t_steady_end:
            cmd = ControlCommand(
                request_hover=True,
                target_speed_mps=0.0,
                target_hover_gap_m=profile.hover_tyre_gap_m,
            )
        elif t_now < t_cruise_end:
            cmd = ControlCommand(
                request_hover=True,
                target_speed_mps=18.0,
                target_hover_gap_m=profile.hover_tyre_gap_m,
            )
        else:
            cmd = ControlCommand(request_hover=False, target_speed_mps=10.0)

        fr = ctrl.step(cmd)
        hull_hits_g05 += fr.hull_contacts
        if telemetry_by_gate is not None and step_i % telemetry_stride == 0:
            frames_g05.append(fr)

        if t_steady_start <= t_now <= t_steady_end:
            steady_gap_errs.append(fr.tyre_clearance_m - profile.hover_tyre_gap_m)
            steady_max_roll = max(steady_max_roll, abs(fr.roll_deg))
            steady_max_pitch = max(steady_max_pitch, abs(fr.pitch_deg))
            if (fr.front_normal_n + fr.rear_normal_n) > 5.0:
                steady_contacts += 1
            if max(fr.lift_act_fl_n, fr.lift_act_fr_n, fr.lift_act_rl_n, fr.lift_act_rr_n) >= (
                profile.max_station_thrust_n - 5.0
            ):
                steady_sat_steps += 1
            steady_ideal_kw.append(fr.hover_ideal_power_kw)
            steady_bus_kw.append(fr.hover_bus_power_kw)
        elif t_steady_end < t_now <= t_cruise_end:
            max_hover_v = max(max_hover_v, math.hypot(fr.vel_x, fr.vel_y))
        elif t_now > t_cruise_end:
            touchdown_max_fn = max(touchdown_max_fn, fr.front_normal_n + fr.rear_normal_n)

    if telemetry_by_gate is not None:
        telemetry_by_gate["G05"] = frames_g05

    env.wind_world_mps = np.zeros(3)
    rms_gap_err = float(np.sqrt(np.mean(np.square(steady_gap_errs))))
    avg_ideal_kw = float(np.mean(steady_ideal_kw))
    avg_bus_kw = float(np.mean(steady_bus_kw))
    sat_pct = 100.0 * steady_sat_steps / max(len(steady_gap_errs), 1)
    touchdown_g = touchdown_max_fn / (env.total_mass_kg * profile.gravity_mps2)

    g05_pass = (
        (rms_gap_err <= profile.hover_rms_limit_m)
        and (steady_contacts == 0)
        and (sat_pct < 5.0)
        and (hull_hits_g05 == 0)
        and (ctrl.mode == VehicleMode.ROAD)
        and (touchdown_g < 3.5)
        and (max_hover_v >= 10.0)
    )
    results.append(
        GateResult(
            gate_id="G05",
            title=f"Hover Hold ({hold_dur:.0f}s + 6 m/s Wind), Cruise & Rolling Touchdown",
            passed=g05_pass,
            summary=(
                f"RMS gap err={rms_gap_err*1000:.1f}mm (limit {profile.hover_rms_limit_m*1000:.0f}mm), "
                f"Steady contacts={steady_contacts}, Sat={sat_pct:.1f}%, "
                f"Hover P ideal/bus={avg_ideal_kw:.1f}/{avg_bus_kw:.1f}kW, "
                f"Cruise v={max_hover_v:.1f}m/s, Touchdown peak={touchdown_g:.2f}g, End mode={ctrl.mode.value}"
            ),
            metrics={
                "hold_duration_s": hold_dur,
                "target_hover_gap_m": profile.hover_tyre_gap_m,
                "rms_gap_err_mm": round(rms_gap_err * 1000.0, 2),
                "rms_gap_limit_mm": round(profile.hover_rms_limit_m * 1000.0, 1),
                "steady_contacts": steady_contacts,
                "saturation_pct": round(sat_pct, 2),
                "steady_max_roll_deg": round(steady_max_roll, 3),
                "steady_max_pitch_deg": round(steady_max_pitch, 3),
                "hover_ideal_power_kw": round(avg_ideal_kw, 2),
                "hover_bus_power_kw": round(avg_bus_kw, 2),
                "cruise_peak_speed_mps": round(max_hover_v, 2),
                "touchdown_peak_g": round(touchdown_g, 3),
                "end_mode": ctrl.mode.value,
                "hull_contacts": hull_hits_g05,
                "total_energy_kj": round(fr.cumulative_energy_kj, 1),
                "transitions": ctrl.transition_count,
            },
        )
    )

    return results


def run_zero_power_freefall_check(
    profile: VehicleProfile,
    occupied: bool = True,
    xml_path: Optional[str] = None,
    drop_height_m: float = 5.0,
    duration_s: float = 0.25,
) -> Dict[str, Any]:
    """
    Mandatory physics-honesty test: drop vehicle from z = 5.0 m with ALL actuators
    zeroed and verify composite COM vertical acceleration matches -g within < 0.5%
    (with aero drag) AND exact vacuum drop matches -g to machine precision (< 1e-4%).
    Also reports chassis-body vertical acceleration (which includes ~0.06% internal
    reaction from preloaded suspension droop).
    """
    env = NevaldiEnvironment(profile, occupied=occupied, xml_path=xml_path)
    n_steps = int(round(duration_s * profile.sim_rate_hz))
    t_total = n_steps * profile.dt

    # 1. With physical directional aero drag active
    env.reset(init_speed_mps=0.0, init_z_offset_m=drop_height_m)
    z_start = float(env.data.xpos[env.chassis_id][2])
    for _ in range(n_steps):
        env.data.ctrl[:] = 0.0
        contacts = env.read_contacts()
        env.apply_external_aero_and_rolling_resistance(contacts)
        mujoco.mj_step(env.model, env.data)
    mujoco.mj_fwdVelocity(env.model, env.data)
    mujoco.mj_subtreeVel(env.model, env.data)
    vz_aero_com = float(env.data.subtree_linvel[env.chassis_id, 2])
    vz_aero_chassis = float(env.data.qvel[2])
    z_end_aero = float(env.data.xpos[env.chassis_id][2])
    az_aero_com = vz_aero_com / t_total
    az_aero_chassis = vz_aero_chassis / t_total
    err_aero_pct = abs(az_aero_com - (-profile.gravity_mps2)) / profile.gravity_mps2 * 100.0
    err_aero_chassis_pct = abs(az_aero_chassis - (-profile.gravity_mps2)) / profile.gravity_mps2 * 100.0

    # 2. Pure vacuum drop (no aero forces applied)
    env.reset(init_speed_mps=0.0, init_z_offset_m=drop_height_m)
    for _ in range(n_steps):
        env.data.ctrl[:] = 0.0
        env.data.qfrc_applied[:] = 0.0
        mujoco.mj_step(env.model, env.data)
    mujoco.mj_fwdVelocity(env.model, env.data)
    mujoco.mj_subtreeVel(env.model, env.data)
    vz_vac_com = float(env.data.subtree_linvel[env.chassis_id, 2])
    az_vac_com = vz_vac_com / t_total
    err_vac_pct = abs(az_vac_com - (-profile.gravity_mps2)) / profile.gravity_mps2 * 100.0

    passed = (
        (err_aero_pct < 0.5)
        and (err_aero_chassis_pct < 0.5)
        and (err_vac_pct < 1e-4)
        and (z_end_aero < z_start)
    )
    return {
        "passed": passed,
        "drop_height_m": drop_height_m,
        "duration_s": t_total,
        "expected_gravity_mps2": -profile.gravity_mps2,
        "with_aero_end_vz_com_mps": round(vz_aero_com, 6),
        "with_aero_avg_az_com_mps2": round(az_aero_com, 6),
        "with_aero_err_pct": round(err_aero_pct, 5),
        "with_aero_chassis_err_pct": round(err_aero_chassis_pct, 5),
        "vacuum_end_vz_com_mps": round(vz_vac_com, 8),
        "vacuum_avg_az_com_mps2": round(az_vac_com, 8),
        "vacuum_err_pct": float(f"{err_vac_pct:.3e}"),
    }


def run_unoccupied_check(
    profile: VehicleProfile,
    xml_path: Optional[str] = None,
) -> Dict[str, Any]:
    """
    Verify exact unoccupied mass (215 kg nv001 / 235 kg drawing_r01), derived CG,
    positive-definite inertia tensor, and 3.0 s static settling.
    """
    env = NevaldiEnvironment(profile, occupied=False, xml_path=xml_path)
    ctrl = NevaldiController(env)
    env.reset()
    ctrl.reset()

    eigvals = np.linalg.eigvalsh(0.5 * (env.inertia_chassis + env.inertia_chassis.T))
    is_pd = bool(np.all(eigvals > 0.0))

    cmd_idle = ControlCommand(target_speed_mps=0.0, brake_fraction=0.2)
    hull_hits = 0
    steady_frames: List[TelemetryFrame] = []
    n_steps = int(3.0 * profile.sim_rate_hz)
    for i in range(n_steps):
        fr = ctrl.step(cmd_idle)
        hull_hits += fr.hull_contacts
        if i >= (2 * n_steps) // 3:
            steady_frames.append(fr)

    weight_n = env.total_mass_kg * profile.gravity_mps2
    avg_fn_f = float(np.mean([f.front_normal_n for f in steady_frames]))
    avg_fn_r = float(np.mean([f.rear_normal_n for f in steady_frames]))
    fn_sum = avg_fn_f + avg_fn_r
    load_err_pct = abs(fn_sum - weight_n) / weight_n * 100.0
    max_roll = max(abs(f.roll_deg) for f in steady_frames)
    drift_m = math.hypot(steady_frames[-1].pos_x, steady_frames[-1].pos_y)
    mass_err_kg = abs(env.total_mass_kg - profile.vehicle_mass_kg)

    passed = (
        (mass_err_kg <= 1e-3)
        and is_pd
        and (load_err_pct <= 2.0)
        and (hull_hits == 0)
        and (max_roll < 2.0)
        and (drift_m < 0.15)
    )
    return {
        "passed": passed,
        "mass_kg": round(env.total_mass_kg, 4),
        "expected_mass_kg": profile.vehicle_mass_kg,
        "mass_err_kg": round(mass_err_kg, 6),
        "derived_cg_xyz_m": [round(float(v), 5) for v in env.cg_chassis],
        "inertia_diag_kgm2": [round(float(v), 3) for v in np.diag(env.inertia_chassis)],
        "inertia_ixz_kgm2": round(float(env.inertia_chassis[0, 2]), 3),
        "inertia_positive_definite": is_pd,
        "fn_total_n": round(fn_sum, 2),
        "weight_n": round(weight_n, 2),
        "load_err_pct": round(load_err_pct, 4),
        "front_load_pct": round(avg_fn_f / max(fn_sum, 1.0) * 100.0, 2),
        "rear_load_pct": round(avg_fn_r / max(fn_sum, 1.0) * 100.0, 2),
        "susp_sag_front_mm": round(steady_frames[-1].susp_f_m * 1000.0, 2),
        "susp_sag_rear_mm": round(steady_frames[-1].susp_r_m * 1000.0, 2),
        "max_roll_deg": round(max_roll, 4),
        "drift_m": round(drift_m, 5),
        "hull_contacts": hull_hits,
    }


def run_static_self_collision_check(profile: VehicleProfile, occupied: bool = True) -> Dict[str, Any]:
    """
    Build the model with `<contact><exclude>` DISABLED and verify ZERO geometric overlap
    between `col_hull_*` and both tyres at static pose AND at full steering lock.
    """
    env = NevaldiEnvironment(profile, occupied=occupied, include_contact_excludes=False)
    tyre_ids = {env.front_tyre_geom_id, env.rear_tyre_geom_id}

    def _count_self_hits(steer_deg: float) -> List[Dict[str, Any]]:
        env.reset(init_z_offset_m=0.25)  # lift off ground to isolate internal contacts only
        env.data.qpos[env.qpos_steer] = math.radians(steer_deg)
        mujoco.mj_forward(env.model, env.data)
        hits = []
        for c_i in range(env.data.ncon):
            con = env.data.contact[c_i]
            g1, g2 = int(con.geom1), int(con.geom2)
            if (g1 in env.hull_geom_ids and g2 in tyre_ids) or (
                g2 in env.hull_geom_ids and g1 in tyre_ids
            ):
                n1 = mujoco.mj_id2name(env.model, mujoco.mjtObj.mjOBJ_GEOM, g1)
                n2 = mujoco.mj_id2name(env.model, mujoco.mjtObj.mjOBJ_GEOM, g2)
                hits.append({"geom1": n1, "geom2": n2, "dist_m": round(float(con.dist), 5)})
        return hits

    hits_center = _count_self_hits(0.0)
    hits_left = _count_self_hits(profile.steering_limit_deg)
    hits_right = _count_self_hits(-profile.steering_limit_deg)
    passed = (len(hits_center) == 0) and (len(hits_left) == 0) and (len(hits_right) == 0)
    return {
        "passed": passed,
        "static_center_self_contacts": hits_center,
        "full_left_steer_self_contacts": hits_left,
        "full_right_steer_self_contacts": hits_right,
    }


def run_visual_parity_check(
    profile: VehicleProfile,
    physics_xml_path: str,
    visual_xml_path: str,
    sim_duration_s: float = 6.0,
) -> Dict[str, Any]:
    """
    Prove bit-for-bit (< 1e-12) equivalence between physics-only MJCF and
    sculpted-OBJ visual-mesh-attached MJCF across:
      1. Compiled mass, 3D CG, and full 3x3 inertia tensor,
      2. A multi-mode 400 Hz trajectory exercising Road accel, cornering, Hover lift-off,
         6 m/s crosswind gust, Hover cruise, and Rolling Touchdown!
    """
    env_p = NevaldiEnvironment(profile, occupied=True, xml_path=physics_xml_path)
    env_v = NevaldiEnvironment(profile, occupied=True, xml_path=visual_xml_path)

    mass_diff = abs(env_p.total_mass_kg - env_v.total_mass_kg)
    cg_diff = float(np.max(np.abs(env_p.cg_chassis - env_v.cg_chassis)))
    inertia_diff = float(np.max(np.abs(env_p.inertia_chassis - env_v.inertia_chassis)))

    ctrl_p = NevaldiController(env_p)
    ctrl_v = NevaldiController(env_v)
    env_p.reset()
    env_v.reset()
    ctrl_p.reset()
    ctrl_v.reset()

    max_qpos_diff = 0.0
    max_qvel_diff = 0.0
    max_act_diff = 0.0
    max_fn_diff = 0.0
    max_rf_diff = 0.0

    n_steps = int(round(sim_duration_s * profile.sim_rate_hz))
    for step_i in range(n_steps):
        t = step_i * profile.dt
        # Crosswind gust during hover segment
        wind = np.array([0.0, 6.0, 0.0]) if (3.0 <= t <= 4.0) else np.zeros(3)
        env_p.wind_world_mps = wind
        env_v.wind_world_mps = wind

        if t < 1.5:
            cmd = ControlCommand(target_speed_mps=16.0, target_yaw_rate_radps=0.25, request_hover=False)
        elif t < 4.2:
            cmd = ControlCommand(
                target_speed_mps=12.0,
                request_hover=True,
                target_hover_gap_m=profile.hover_tyre_gap_m,
            )
        else:
            cmd = ControlCommand(target_speed_mps=8.0, request_hover=False)

        fr_p = ctrl_p.step(cmd)
        fr_v = ctrl_v.step(cmd)

        max_qpos_diff = max(max_qpos_diff, float(np.max(np.abs(env_p.data.qpos - env_v.data.qpos))))
        max_qvel_diff = max(max_qvel_diff, float(np.max(np.abs(env_p.data.qvel - env_v.data.qvel))))
        max_act_diff = max(max_act_diff, float(np.max(np.abs(env_p.data.act - env_v.data.act))))
        max_fn_diff = max(
            max_fn_diff,
            abs(fr_p.front_normal_n - fr_v.front_normal_n),
            abs(fr_p.rear_normal_n - fr_v.rear_normal_n),
        )
        max_rf_diff = max(max_rf_diff, abs(fr_p.tyre_clearance_m - fr_v.tyre_clearance_m))

    tol = 1e-12
    passed = (
        mass_diff < tol
        and cg_diff < tol
        and inertia_diff < tol
        and max_qpos_diff < tol
        and max_qvel_diff < tol
        and max_act_diff < tol
        and max_fn_diff < tol
        and max_rf_diff < tol
    )
    return {
        "passed": passed,
        "steps_compared": n_steps,
        "duration_s": sim_duration_s,
        "physics_xml": physics_xml_path,
        "visual_xml": visual_xml_path,
        "visual_mesh_geom_count": int(
            sum(
                1
                for g in range(env_v.model.ngeom)
                if env_v.model.geom_type[g] == mujoco.mjtGeom.mjGEOM_MESH
            )
        ),
        "mass_abs_diff_kg": mass_diff,
        "cg_max_abs_diff_m": cg_diff,
        "inertia_max_abs_diff_kgm2": inertia_diff,
        "trajectory_max_qpos_diff": max_qpos_diff,
        "trajectory_max_qvel_diff": max_qvel_diff,
        "trajectory_max_act_diff": max_act_diff,
        "trajectory_max_contact_fn_diff_n": max_fn_diff,
        "trajectory_max_clearance_diff_m": max_rf_diff,
        "tolerance": tol,
    }


def run_baseline_reference_audit(reference_script_path: str) -> Dict[str, Any]:
    """
    Execute a read-only diagnostic audit of the unmodified uploaded reference script
    (`VTX_JS_-_Nevaldi_Provisional_MuJoCo_Simulation_Model.py`) on both profiles,
    capturing exact baseline G01-G05 outcomes and quantitative root-cause diagnostics.
    """
    mod_name = "_nevaldi_baseline_ref_audit"
    spec = importlib.util.spec_from_file_location(mod_name, reference_script_path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"Unable to load reference script: {reference_script_path}")
    ref = importlib.util.module_from_spec(spec)
    sys.modules[mod_name] = ref
    spec.loader.exec_module(ref)

    profile_audits: Dict[str, Any] = {}
    for pid in ("nv001", "drawing_r01"):
        p = ref.PROFILES[pid]
        env = ref.NevaldiEnvironment(p, occupied=True)
        env.reset()

        # 1. Step-0 self-collision penetration audit
        step0_self_contacts = []
        for c_i in range(env.data.ncon):
            con = env.data.contact[c_i]
            g1 = mujoco.mj_id2name(env.model, mujoco.mjtObj.mjOBJ_GEOM, int(con.geom1)) or ""
            g2 = mujoco.mj_id2name(env.model, mujoco.mjtObj.mjOBJ_GEOM, int(con.geom2)) or ""
            if g1.startswith("col_hull_") or g2.startswith("col_hull_"):
                step0_self_contacts.append(
                    {"geom1": g1, "geom2": g2, "penetration_mm": round(float(con.dist) * 1000.0, 2)}
                )

        # 2. First 1.0 s launch explosion probe
        ctrl = ref.NevaldiController(env)
        env.reset()
        ctrl.reset()
        peak_fn_n = 0.0
        peak_z_m = 0.0
        min_susp_f_mm = 0.0
        min_susp_r_mm = 0.0
        for _ in range(400):
            fr = ctrl.step(ref.ControlCommand(target_speed_mps=0.0, brake_fraction=0.2))
            peak_fn_n = max(peak_fn_n, fr.front_normal_n, fr.rear_normal_n)
            peak_z_m = max(peak_z_m, fr.pos_z)
            min_susp_f_mm = min(min_susp_f_mm, fr.susp_f_m * 1000.0)
            min_susp_r_mm = min(min_susp_r_mm, fr.susp_r_m * 1000.0)

        # 3. Passive built-in MuJoCo fluid drag & excessive wheel damping at v=40 m/s
        env.reset(init_speed_mps=40.0, init_z_offset_m=1.0)
        mujoco.mj_forward(env.model, env.data)
        passive_fluid_fx_40mps = float(env.data.qfrc_passive[0])
        passive_fw_torque_40mps = float(env.data.qfrc_passive[env.dof_fw])
        passive_rw_torque_40mps = float(env.data.qfrc_passive[env.dof_rw])
        expected_cda_fx_40mps = -0.5 * p.air_density_kgm3 * p.cda_m2 * (40.0 ** 2)

        # 4. Exact unmodified baseline G01-G05 gate results
        gate_results = ref.run_acceptance_gates(p, occupied=True)
        profile_audits[pid] = {
            "step0_hull_tyre_self_collisions": step0_self_contacts,
            "first_1s_explosion_peak_single_tyre_fn_n": round(peak_fn_n, 1),
            "first_1s_launch_apex_z_m": round(peak_z_m, 3),
            "first_1s_min_susp_front_mm": round(min_susp_f_mm, 1),
            "first_1s_min_susp_rear_mm": round(min_susp_r_mm, 1),
            "mujoco_builtin_fluid_drag_at_40mps_n": round(passive_fluid_fx_40mps, 2),
            "expected_physical_cda_drag_at_40mps_n": round(expected_cda_fx_40mps, 2),
            "phantom_fluid_drag_multiplier": round(
                abs(passive_fluid_fx_40mps / expected_cda_fx_40mps), 2
            ),
            "wheel_passive_torque_at_40mps_nm": {
                "front": round(passive_fw_torque_40mps, 2),
                "rear": round(passive_rw_torque_40mps, 2),
            },
            "baseline_rear_motor_peak_torque_nm": p.rear_motor_peak_torque_nm,
            "gates": {
                r.gate_id: {
                    "passed": r.passed,
                    "title": r.title,
                    "summary": r.summary,
                    "metrics": r.metrics,
                }
                for r in gate_results
            },
        }

    return {
        "reference_script": reference_script_path,
        "mujoco_version": mujoco.__version__,
        "root_causes_identified": [
            {
                "id": "BUG-01",
                "severity": "CRITICAL",
                "title": "Non-adjacent chassis-to-wheel self-collision & 112-231 mm hull-tyre geometric overlap",
                "mechanism": (
                    "MuJoCo automatically excludes collisions only between direct parent-child bodies. "
                    "front_wheel (3 hops from chassis) and rear_wheel (2 hops from chassis) collided "
                    "at t=0 with col_hull_upper, col_hull_nose, and col_hull_tail (112-231 mm penetration), "
                    "injecting 200-465 kN impulsive forces at step 2 that launched the 300-320 kg bike "
                    "3.45-4.46 m airborne, forced suspension sliders past their -55 mm stops to -186..-241 mm, "
                    "rolled nv001 to 92.2 deg, and spun drawing_r01 180 deg in yaw (causing G05 world-X cruise "
                    "velocity to read 0.0 m/s because it accelerated along -X, followed by a 131.2 g crash)."
                ),
                "fix": (
                    "Reshaped col_hull_upper, col_hull_nose, and col_hull_tail cleanly outside the front/rear "
                    "wheel arches (verified zero static & full-steer overlap even without excludes) AND added "
                    "explicit <contact><exclude> pairs for internal multi-hop body pairs while preserving live "
                    "hull-to-ground contact detection."
                ),
            },
            {
                "id": "BUG-02",
                "severity": "HIGH",
                "title": "Double-counted & visual-geom-inflated MuJoCo built-in fluid drag (density=1.225)",
                "mechanism": (
                    "Setting density=1.225 and viscosity=1.8e-5 in MJCF <option> activated MuJoCo's built-in "
                    "box-fluid drag model across all ~70 geoms (including zero-mass vis_* bodywork, 24 spinning "
                    "wheel ring capsules, and internal mass blocks), injecting -900.5 N phantom chassis drag at "
                    "40 m/s (2.63x physical CdA drag) ON TOP of explicit mj_applyFT CdA drag (3.63x total!) "
                    "and making visual geometry alter dynamics (violating visual-vs-physics parity)."
                ),
                "fix": (
                    "Set density='0' viscosity='0' in MJCF <option> while retaining full physical directional "
                    "CdA aerodynamic drag + crosswind via mj_applyFT at the true composite CG (using rho=1.225 kg/m^3)."
                ),
            },
            {
                "id": "BUG-03",
                "severity": "MEDIUM",
                "title": "Excessive wheel-axle viscous damping (0.12/0.15 N*m*s/rad) & under-torqued rim motor (680/720 N*m)",
                "mechanism": (
                    "Wheel hinge damping of 0.12/0.15 N*m*s/rad imposed ~138 N (~11 kW) of unphysical viscous "
                    "bearing drag at 80 m/s on top of explicit Crr=0.015 rolling resistance. Simultaneously, "
                    "pairing 680/720 N*m peak wheel torque with a 260/280 kW motor placed the constant-power "
                    "corner speed at 157 m/s, capping wheel power to ~102 kW at 62 m/s and requiring >1,320 m "
                    "(>26 s) to reach 80 m/s—failing the 850 m Proving Apron feed and 16 s G04 window."
                ),
                "fix": (
                    "Set realistic sealed wheel bearing damping to 0.005 N*m*s/rad and aligned hubless rim-motor "
                    "peak torque inside the chatter-free rear-tyre static traction envelope (980 N*m nv001 / "
                    "1080 N*m drawing_r01, zero wheel hop) while retaining the exact 260 kW / 280 kW power ceiling "
                    "and clearing the 850 m Proving Apron feed cleanly (~580-640 m)."
                ),
            },
            {
                "id": "BUG-04",
                "severity": "LOW",
                "title": "World-X speed metric in circular G03 turn & approximate springref preload",
                "mechanism": (
                    "G03 logged world vel_x instead of ground speed hypot(vel_x, vel_y) after a ~120 deg turn, "
                    "and build_nevaldi_mjcf hardcoded unsprung masses (24/32 kg) and assumed CG X for springref."
                ),
                "fix": (
                    "Logged true ground speed hypot(vel_x, vel_y) in G03/G05 and computed springref from exact "
                    "scaled unsprung masses and exact mass-budget longitudinal CG (reducing static sag error to <=1 mm)."
                ),
            },
        ],
        "profiles": profile_audits,
    }
