"""Deterministic 400 Hz MuJoCo physics & H01-H05 acceptance gate tests for VTX JS-Habilis (R0.1)."""

from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np
import pytest

from habilis.gates import (
    DEFAULT_REPORT_PATH,
    DEFAULT_XML_PATH,
    run_h01_static_and_parity,
    run_h02_zero_power_surfacing,
    run_h03_skim_slam_and_breach,
    run_h04_submerged_sprint_depth_slalom,
    run_h05_roll_arrest_energy_and_cmg_benchmark,
)
from habilis.hydro_cmg_plant import (
    CMGController,
    HabilisParams,
    HabilisWaterEnv,
    RHO_FRESHWATER_15C,
    RHO_SEAWATER_COASTAL,
    aero_euler_to_quat_wxyz,
    mat_to_aero_euler,
    myring_radius,
)

REPO_ROOT = Path(__file__).resolve().parents[2]
XML_PATH = REPO_ROOT / DEFAULT_XML_PATH
REPORT_PATH = REPO_ROOT / DEFAULT_REPORT_PATH


def test_myring_hull_geometry_and_fluid_presets() -> None:
    """Verify exact Myring (1976) L/D=6.0 envelope integrals and VTX fluid datum presets."""
    s = np.linspace(0.0, 4.800, 48001)
    r = myring_radius(s)
    dr_ds = np.gradient(r, s)
    _trapz = getattr(np, "trapezoid", None) or np.trapz  # type: ignore[attr-defined]
    vol_outer = float(_trapz(math.pi * r * r, s))
    s_wet = float(_trapz(2.0 * math.pi * r * np.sqrt(1.0 + dr_ds * dr_ds), s))

    assert abs(float(np.max(r)) - 0.400) < 1e-6
    assert abs(vol_outer - 1.3569) < 0.002
    assert abs(s_wet - 8.366) < 0.015

    env_lake_fresh = HabilisWaterEnv.ricochet_lake_freshwater()
    assert env_lake_fresh.z_surf == 0.0
    assert env_lake_fresh.water_depth_m == 10.50
    assert env_lake_fresh.rho_water == pytest.approx(RHO_FRESHWATER_15C)

    env_vad_sea = HabilisWaterEnv.vaderland_seawater()
    assert env_vad_sea.z_surf == 7.0
    assert env_vad_sea.water_depth_m == 6.10
    assert env_vad_sea.rho_water == pytest.approx(RHO_SEAWATER_COASTAL)


def test_scissored_cmg_exact_zero_yaw_and_regenerative_balance() -> None:
    """Verify exact 3D scissored CMG kinematics: tau_z === 0, non-singular workspace, peak torque 5,969.7 N*m."""
    params = HabilisParams()
    omega_w = params.cmg_rpm * 2.0 * math.pi / 60.0
    h_single = params.cmg_rotor_inertia_kgm2 * omega_w
    cmg = CMGController(h_single, params)

    assert cmg.two_h == pytest.approx(1989.91, rel=1e-3)
    tau_peak = cmg.precession_torque_from_rates(0.0, 0.0, 0.0, -params.cmg_slew_limit_rad_s)
    assert tau_peak[0] == pytest.approx(5969.7, rel=1e-3)
    assert tau_peak[2] == 0.0

    # Sweep entire +/-55 deg workspace: exact unsaturated inversion & zero yaw torque
    for gx_deg in (-55.0, -25.0, 0.0, 25.0, 55.0):
        for gy_deg in (-55.0, -25.0, 0.0, 25.0, 55.0):
            gx, gy = math.radians(gx_deg), math.radians(gy_deg)
            h_vec = cmg.h_net(gx, gy)
            assert h_vec[2] == 0.0
            gxd, gyd = cmg.solve_gimbal_rates(gx, gy, 500.0, -400.0)
            assert abs(gxd) <= params.cmg_slew_limit_rad_s + 1e-12
            assert abs(gyd) <= params.cmg_slew_limit_rad_s + 1e-12
            tau = cmg.precession_torque_from_rates(gx, gy, gxd, gyd)
            assert tau[2] == 0.0
            assert tau[0] == pytest.approx(500.0, abs=1e-9)
            assert tau[1] == pytest.approx(-400.0, abs=1e-9)

            # High-torque slew saturation stays strictly within +/-3.0 rad/s and tau_z === 0
            gxd_hi, gyd_hi = cmg.solve_gimbal_rates(gx, gy, 4000.0, -3000.0)
            assert abs(gxd_hi) <= params.cmg_slew_limit_rad_s + 1e-12
            assert abs(gyd_hi) <= params.cmg_slew_limit_rad_s + 1e-12
            tau_hi = cmg.precession_torque_from_rates(gx, gy, gxd_hi, gyd_hi)
            assert tau_hi[2] == 0.0


def test_aero_euler_quaternion_roundtrip() -> None:
    """Verify pilot Z-up Euler sign convention (+pitch = nose up, +roll = right wing down)."""
    for r_deg, p_deg, y_deg in ((0.0, 0.0, 0.0), (25.0, -28.5, 40.0), (-60.0, 15.0, -110.0)):
        q = aero_euler_to_quat_wxyz(math.radians(r_deg), math.radians(p_deg), math.radians(y_deg))
        w, x, y, z = q
        rot = np.array(
            [
                [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
            ],
            dtype=np.float64,
        )
        r_out, p_out, y_out = mat_to_aero_euler(rot)
        assert math.degrees(r_out) == pytest.approx(r_deg, abs=1e-6)
        assert math.degrees(p_out) == pytest.approx(p_deg, abs=1e-6)
        assert math.degrees(y_out) == pytest.approx(y_deg, abs=1e-6)


def test_gate_h01_static_buoyancy_and_visual_parity() -> None:
    """H01: Occupied & unoccupied mass/CG/buoyancy/SPD inertia, 0 self-collisions, 0.0 visual-vs-physics parity."""
    res = run_h01_static_and_parity(XML_PATH)
    assert res["passed"], f"H01 failed: {json.dumps(res, indent=2)}"
    assert res["options"]["density"] == 0.0
    assert res["options"]["viscosity"] == 0.0
    assert res["occupied"]["mass_kg"] == pytest.approx(1282.0, abs=1.0)
    assert res["unoccupied"]["mass_kg"] == pytest.approx(1197.0, abs=1.0)
    assert res["occupied"]["max_self_collisions"] == 0
    assert res["unoccupied"]["self_collisions"] == 0
    assert res["occupied"]["spd"] is True
    assert res["unoccupied"]["spd"] is True
    assert res["occupied"]["dx_cg_cb_mm"] <= 5.0
    assert abs(res["occupied"]["reserve_buoyancy_seawater_pct"] - 3.63) <= 0.25
    assert res["occupied"]["reserve_buoyancy_freshwater_pct"] > 0.80
    assert res["visual_vs_physics_parity_400steps"]["max_abs_qpos_diff"] <= 1e-12
    assert res["visual_vs_physics_parity_400steps"]["max_abs_qvel_diff"] <= 1e-12


def test_gate_h02_zero_power_fail_safe_surfacing() -> None:
    """H02: Zero-power climb from 4.5 m in seawater (<12 s) & VTX 999.1 freshwater (<20 s), settling upright."""
    res = run_h02_zero_power_surfacing(XML_PATH)
    assert res["passed"], f"H02 failed: {json.dumps(res, indent=2)}"
    sea = res["seawater_1025_vaderland"]
    fresh = res["freshwater_999_1_ricochet"]
    assert sea["surface_reach_s"] < 12.0
    assert fresh["surface_reach_s"] < 20.0
    assert abs(sea["final_roll_deg"]) < 2.0
    assert abs(sea["final_pitch_deg"]) < 3.0
    assert abs(fresh["final_roll_deg"]) < 2.0
    assert abs(fresh["final_pitch_deg"]) < 3.0
    assert sea["bus_energy_drawn_j"] == 0.0
    assert fresh["bus_energy_drawn_j"] == 0.0


def test_gate_h03_skim_wave_slam_and_spear_reentry() -> None:
    """H03: Over-water skim >=35 m/s @ <=320 kW, active CMG slam <10 deg vs passive ~35-45 deg, spear <35 kN."""
    res = run_h03_skim_slam_and_breach(XML_PATH)
    assert res["passed"], f"H03 failed: {json.dumps(res, indent=2)}"
    assert res["surface_skim"]["steady_speed_mps"] >= 35.0
    assert res["surface_skim"]["shaft_power_kw"] <= 320.5
    assert res["wave_slam_rejection"]["active_cmg_lock"]["peak_roll_deg"] < 10.0
    assert 30.0 <= res["wave_slam_rejection"]["passive"]["peak_roll_deg"] <= 52.0
    assert res["airborne_spear_reentry"]["spear_peak_slam_kn"] < 35.0
    assert res["airborne_spear_reentry"]["belly_flop_peak_slam_kn"] > 100.0
    assert -34.0 <= res["airborne_spear_reentry"]["entry_pitch_deg"] <= -23.0


def test_gate_h04_submerged_sprint_depth_hold_and_slalom() -> None:
    """H04: Swept sprint >=25 m/s (<=320 kW, <=3.5 C), 2.5 m depth hold (+/-0.25 m), 18 m/s slalom R<=18.5 m."""
    res = run_h04_submerged_sprint_depth_slalom(XML_PATH)
    assert res["passed"], f"H04 failed: {json.dumps(res, indent=2)}"
    assert res["submerged_sprint"]["steady_speed_mps"] >= 25.0
    assert res["submerged_sprint"]["shaft_power_kw"] <= 320.5
    assert res["submerged_sprint"]["c_rate"] <= 3.5
    assert res["depth_hold_2_5m"]["max_abs_depth_error_m"] <= 0.25
    assert res["depth_hold_2_5m"]["min_keel_clearance_m"] >= 1.50
    assert res["slalom_turn_18mps"]["turn_radius_m"] <= 18.5


def test_gate_h05_barrel_roll_arrest_horizon_lock_energy_and_cmg_benchmark() -> None:
    """H05: 360 deg barrel roll >=240 deg/s, <=0.15 s arrest, |dyaw|<3 deg, Horizon-Lock +/-3 deg, desat <15 deg, <2% energy, Option A vs B."""
    res = run_h05_roll_arrest_energy_and_cmg_benchmark(XML_PATH)
    assert res["passed"], f"H05 failed: {json.dumps(res, indent=2)}"
    br = res["barrel_roll_and_arrest"]
    assert abs(br["cumulative_roll_deg"]) >= 360.0
    assert br["peak_roll_rate_deg_s"] >= 240.0
    assert br["arrest_time_to_5deg_s"] <= 0.15
    assert br["max_arrest_yaw_delta_deg"] < 3.0
    assert br["max_horizon_lock_cradle_roll_deg"] <= 3.0
    assert br["desat_time_to_15deg_s"] <= 5.0
    assert br["energy_ledger"]["closure_error_pct"] < 2.0
    assert res["whirlpool_7_5mps"]["finite"] is True
    bench = res["cmg_option_a_vs_b_benchmark"]
    assert "option_a_explicit_10k_rpm" in bench
    assert "option_b_analytical_wrench" in bench
    assert bench["recommended_r01_fidelity"] in ("analytical_option_b", "explicit_spin_option_a")


def test_verification_report_json_and_trajectory() -> None:
    """Verify generated habilis_verification_report.json contains all passing gates, Option A/B, and 30 fps 8 s trajectory."""
    assert REPORT_PATH.exists(), f"Missing report file: {REPORT_PATH}"
    report = json.loads(REPORT_PATH.read_text(encoding="utf-8"))
    assert report["all_passed"] is True
    assert report["sim_freq_hz"] == 400
    assert set(report["gates"].keys()) == {"H01", "H02", "H03", "H04", "H05"}
    for gate_id, gdata in report["gates"].items():
        assert gdata["passed"] is True, f"Report gate {gate_id} did not pass"
    traj = report["dual_mode_trajectory_30fps"]
    assert traj["fps"] == 30
    assert traj["duration_s"] == pytest.approx(8.0)
    assert traj["frame_count"] >= 240
    assert len(traj["frames"]) == traj["frame_count"]
