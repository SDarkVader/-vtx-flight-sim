"""
VTX JS - Nevaldi (R0.1) — Specification Profiles, Mass Budget & Analytic Physics Checks.

Supports both R0.1 engineering specification drafts with explicit provenance tagging:
  - "nv001": NV-001 JSON/Markdown parameter baseline (3.40 x 0.86 x 0.90 m, 2.42 m WB,
             215 + 85 = 300 kg loaded, 0.35 m hover gap, lift stations at +0.98/-1.00 m).
  - "drawing_r01": Dimensioned GA / VTX_JS-Nevaldi_R01_Engineering_Spec.txt baseline
                   (3.40 x 0.92 x 0.92 m, 2.48 m WB, 235 + 85 = 320 kg loaded,
                   0.30 m hover gap, lift stations at +0.58/-0.62 m).
"""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Any, Dict, List, Tuple


@dataclass(frozen=True)
class VehicleProfile:
    """Immutable engineering parameter container for a VTX JS - Nevaldi R0.1 draft."""

    profile_id: str
    document_ref: str
    # Overall envelope (m)
    length_m: float
    width_m: float
    height_m: float
    wheelbase_m: float
    nose_x_m: float
    tail_x_m: float
    # Axles & tyres (m)
    front_axle_x_m: float
    rear_axle_x_m: float
    front_wheel_radius_m: float
    rear_wheel_radius_m: float
    front_tyre_width_m: float
    rear_tyre_width_m: float
    # Ergonomics & packaging (m, deg)
    seat_height_m: float
    bar_span_m: float
    bar_height_m: float
    belly_clearance_m: float
    steering_limit_deg: float
    rake_deg: float
    trail_m: float
    # Hover geometry & actuators (m, N)
    hover_tyre_gap_m: float
    hover_gap_min_m: float
    hover_gap_max_m: float
    lift_stations_xyz_m: Tuple[
        Tuple[float, float, float],
        Tuple[float, float, float],
        Tuple[float, float, float],
        Tuple[float, float, float],
    ]
    lift_disk_diameter_m: float
    peak_vertical_lift_n: float
    max_station_thrust_n: float
    # Mass & target CG (kg, m)
    vehicle_mass_kg: float
    rider_mass_kg: float
    assumed_loaded_cg_xyz_m: Tuple[float, float, float]
    # Aero, tyre & propulsion estimates (SI)
    gravity_mps2: float
    air_density_kgm3: float
    air_viscosity_pas: float
    cda_m2: float
    crr: float
    rear_motor_peak_torque_nm: float
    rear_motor_peak_power_w: float
    front_brake_max_torque_nm: float
    rear_brake_max_torque_nm: float
    hover_bus_efficiency_assumed: float
    # Simulation & test targets
    sim_rate_hz: int
    hover_hold_duration_s: float
    hover_rms_limit_m: float
    target_lean_deg: float
    road_stage1_mps: float
    hover_stage1_mps: float

    @property
    def dt(self) -> float:
        return 1.0 / float(self.sim_rate_hz)

    @property
    def loaded_mass_kg(self) -> float:
        return self.vehicle_mass_kg + self.rider_mass_kg

    @property
    def total_lift_disk_area_m2(self) -> float:
        r = 0.5 * self.lift_disk_diameter_m
        return 4.0 * math.pi * r * r


PROFILES: Dict[str, VehicleProfile] = {
    "nv001": VehicleProfile(
        profile_id="nv001",
        document_ref="NV-001 / VTX_JS_Nevaldi_Parameters_R0.1.json (13 Dec 2026)",
        length_m=3.400,
        width_m=0.860,
        height_m=0.900,
        wheelbase_m=2.420,
        nose_x_m=1.730,
        tail_x_m=-1.670,
        front_axle_x_m=1.210,
        rear_axle_x_m=-1.210,
        front_wheel_radius_m=0.380,
        rear_wheel_radius_m=0.410,
        front_tyre_width_m=0.220,
        rear_tyre_width_m=0.300,
        seat_height_m=0.640,
        bar_span_m=0.840,
        bar_height_m=0.880,
        belly_clearance_m=0.180,
        steering_limit_deg=28.0,
        rake_deg=22.0,
        trail_m=0.110,
        hover_tyre_gap_m=0.350,
        hover_gap_min_m=0.150,
        hover_gap_max_m=0.700,
        lift_stations_xyz_m=(
            (0.980, 0.250, 0.250),   # Front-Left
            (0.980, -0.250, 0.250),  # Front-Right
            (-1.000, 0.250, 0.250),  # Rear-Left
            (-1.000, -0.250, 0.250), # Rear-Right
        ),
        lift_disk_diameter_m=0.300,
        peak_vertical_lift_n=3971.69325,
        max_station_thrust_n=1000.0,
        vehicle_mass_kg=215.0,
        rider_mass_kg=85.0,
        assumed_loaded_cg_xyz_m=(0.000, 0.000, 0.720),
        gravity_mps2=9.80665,
        air_density_kgm3=1.225,
        air_viscosity_pas=1.8e-5,
        cda_m2=0.350,
        crr=0.015,
        # Hubless direct-drive rim motor calibrated inside rear-tyre static traction
        # envelope (~1050 Nm limit) to prevent wheel-hop chatter while retaining exact
        # 260 kW peak power ceiling and clearing the 850 m Proving Apron feed (~640 m).
        rear_motor_peak_torque_nm=980.0,
        rear_motor_peak_power_w=260_000.0,
        front_brake_max_torque_nm=900.0,
        rear_brake_max_torque_nm=550.0,
        hover_bus_efficiency_assumed=0.65,
        sim_rate_hz=400,
        hover_hold_duration_s=20.0,
        hover_rms_limit_m=0.050,
        target_lean_deg=38.66,
        road_stage1_mps=90.0,
        hover_stage1_mps=60.0,
    ),
    "drawing_r01": VehicleProfile(
        profile_id="drawing_r01",
        document_ref="VTX_JS-Nevaldi_R01_Engineering_Spec.txt / GA Drawing (13 Dec 2026)",
        length_m=3.400,
        width_m=0.920,
        height_m=0.920,
        wheelbase_m=2.480,
        nose_x_m=1.700,
        tail_x_m=-1.700,
        front_axle_x_m=1.240,
        rear_axle_x_m=-1.240,
        front_wheel_radius_m=0.420,
        rear_wheel_radius_m=0.420,
        front_tyre_width_m=0.180,
        rear_tyre_width_m=0.260,
        seat_height_m=0.630,
        bar_span_m=0.780,
        bar_height_m=0.900,
        belly_clearance_m=0.140,
        steering_limit_deg=24.0,
        rake_deg=22.0,
        trail_m=0.115,
        hover_tyre_gap_m=0.300,
        hover_gap_min_m=0.150,
        hover_gap_max_m=0.700,
        lift_stations_xyz_m=(
            (0.580, 0.280, 0.480),   # Front-Left
            (0.580, -0.280, 0.480),  # Front-Right
            (-0.620, 0.280, 0.480),  # Rear-Left
            (-0.620, -0.280, 0.480), # Rear-Right
        ),
        lift_disk_diameter_m=0.300,
        peak_vertical_lift_n=4200.0,
        max_station_thrust_n=1050.0,
        vehicle_mass_kg=235.0,
        rider_mass_kg=85.0,
        assumed_loaded_cg_xyz_m=(-0.070, 0.000, 0.580),
        gravity_mps2=9.810,
        air_density_kgm3=1.225,
        air_viscosity_pas=1.8e-5,
        cda_m2=0.300,
        crr=0.015,
        # Hubless direct-drive rim motor calibrated inside rear-tyre static traction
        # envelope (~1160 Nm limit) to prevent wheel-hop chatter while retaining exact
        # 280 kW peak power ceiling and clearing the 850 m Proving Apron feed (~580 m).
        rear_motor_peak_torque_nm=1080.0,
        rear_motor_peak_power_w=280_000.0,
        front_brake_max_torque_nm=960.0,
        rear_brake_max_torque_nm=600.0,
        hover_bus_efficiency_assumed=0.65,
        sim_rate_hz=400,
        hover_hold_duration_s=30.0,
        hover_rms_limit_m=0.050,
        target_lean_deg=35.0,
        road_stage1_mps=100.0,
        hover_stage1_mps=60.0,
    ),
}


def compute_mass_budget(profile: VehicleProfile, occupied: bool = True) -> Dict[str, float]:
    """
    Compute exact per-component mass budget strictly summing to profile.vehicle_mass_kg
    (unoccupied) or profile.loaded_mass_kg (occupied).
    """
    mass_scale = profile.vehicle_mass_kg / 215.0
    m_front_wheel = round(17.0 * mass_scale, 3)
    m_front_fork_lower = round(7.0 * mass_scale, 3)
    m_front_steer_upper = round(12.0 * mass_scale, 3)
    m_rear_wheel = round(23.0 * mass_scale, 3)
    m_rear_swingarm = round(9.0 * mass_scale, 3)
    m_lift_unit = round(11.0 * mass_scale, 3)
    m_battery = round(44.0 * mass_scale, 3)
    m_drivetrain = round(22.0 * mass_scale, 3)
    m_monocoque = round(
        profile.vehicle_mass_kg
        - (
            m_front_wheel
            + m_front_fork_lower
            + m_front_steer_upper
            + m_rear_wheel
            + m_rear_swingarm
            + 4.0 * m_lift_unit
            + m_battery
            + m_drivetrain
        ),
        4,
    )

    budget: Dict[str, float] = {
        "mass_monocoque": m_monocoque,
        "mass_battery_pack": m_battery,
        "mass_rear_drivetrain": m_drivetrain,
        "mass_lift_fl": m_lift_unit,
        "mass_lift_fr": m_lift_unit,
        "mass_lift_rl": m_lift_unit,
        "mass_lift_rr": m_lift_unit,
        "mass_front_steer": m_front_steer_upper,
        "mass_front_fork_lower": m_front_fork_lower,
        "col_front_tyre": m_front_wheel,
        "mass_rear_swingarm": m_rear_swingarm,
        "col_rear_tyre": m_rear_wheel,
    }
    if occupied:
        r_scale = profile.rider_mass_kg / 85.0
        m_pelvis = round(26.0 * r_scale, 3)
        m_torso = round(34.0 * r_scale, 3)
        m_head = round(7.0 * r_scale, 3)
        m_leg_each = round(6.0 * r_scale, 3)
        m_arm_each = round(3.0 * r_scale, 3)
        budget.update(
            {
                "mass_rider_pelvis": m_pelvis,
                "mass_rider_torso": m_torso,
                "mass_rider_helmet": m_head,
                "mass_rider_leg_l": m_leg_each,
                "mass_rider_leg_r": m_leg_each,
                "mass_rider_arm_l": m_arm_each,
                "mass_rider_arm_r": m_arm_each,
            }
        )
    return budget


def compute_analytic_calculations(
    profile: VehicleProfile,
    derived_cg_xyz_m: Tuple[float, float, float],
    occupied: bool = True,
) -> Dict[str, Any]:
    """
    Compute first-principles analytic calculations (matching Wolfram Language checks
    in VTX_JS-Nevaldi_R01_Engineering_Spec.txt plus honest battery C-rate and
    Cheeseman-Bennett ground-effect audits) for a profile.
    """
    p = profile
    mass_kg = p.loaded_mass_kg if occupied else p.vehicle_mass_kg
    weight_n = mass_kg * p.gravity_mps2
    budget = compute_mass_budget(p, occupied=occupied)
    batt_mass_kg = budget["mass_battery_pack"]

    def _axle_and_hover_trim(cg_x: float) -> Dict[str, Any]:
        # Static axle loads
        fn_front = weight_n * (cg_x - p.rear_axle_x_m) / p.wheelbase_m
        fn_rear = weight_n * (p.front_axle_x_m - cg_x) / p.wheelbase_m
        # Hover pitch trim across front and rear lift pairs
        x_lf = p.lift_stations_xyz_m[0][0]
        x_lr = p.lift_stations_xyz_m[2][0]
        span_x = x_lf - x_lr
        f_lf_pair = weight_n * (cg_x - x_lr) / span_x
        f_lr_pair = weight_n * (x_lf - cg_x) / span_x
        t_fl = 0.5 * f_lf_pair
        t_fr = 0.5 * f_lf_pair
        t_rl = 0.5 * f_lr_pair
        t_rr = 0.5 * f_lr_pair
        a_each = 0.25 * p.total_lift_disk_area_m2
        denom_each = math.sqrt(2.0 * p.air_density_kgm3 * a_each)
        p_ideal_trimmed_kw = (
            (max(t_fl, 0.0) ** 1.5 + max(t_fr, 0.0) ** 1.5 + max(t_rl, 0.0) ** 1.5 + max(t_rr, 0.0) ** 1.5)
            / denom_each
            / 1000.0
        )
        p_bus_trimmed_kw = p_ideal_trimmed_kw / p.hover_bus_efficiency_assumed
        limiting_station_margin_n = p.max_station_thrust_n - max(t_fl, t_fr, t_rl, t_rr)
        return {
            "cg_x_m": round(cg_x, 5),
            "static_front_axle_load_n": round(fn_front, 2),
            "static_rear_axle_load_n": round(fn_rear, 2),
            "static_front_pct": round(100.0 * fn_front / weight_n, 2),
            "static_rear_pct": round(100.0 * fn_rear / weight_n, 2),
            "hover_front_pair_n": round(f_lf_pair, 2),
            "hover_rear_pair_n": round(f_lr_pair, 2),
            "hover_station_trim_n": {
                "FL": round(t_fl, 2),
                "FR": round(t_fr, 2),
                "RL": round(t_rl, 2),
                "RR": round(t_rr, 2),
            },
            "limiting_station_margin_n": round(limiting_station_margin_n, 2),
            "hover_ideal_oge_power_trimmed_kw": round(p_ideal_trimmed_kw, 3),
            "hover_bus_power_65pct_trimmed_kw": round(p_bus_trimmed_kw, 3),
        }

    # Disk area, loading & uniform-loading ideal momentum theory
    a_tot = p.total_lift_disk_area_m2
    disk_loading_pa = weight_n / a_tot
    denom_tot = math.sqrt(2.0 * p.air_density_kgm3 * a_tot)
    p_ideal_uniform_hover_kw = (weight_n ** 1.5) / denom_tot / 1000.0
    p_bus_uniform_hover_kw = p_ideal_uniform_hover_kw / p.hover_bus_efficiency_assumed
    p_ideal_peak_spec_kw = (p.peak_vertical_lift_n ** 1.5) / denom_tot / 1000.0
    p_bus_peak_spec_kw = p_ideal_peak_spec_kw / p.hover_bus_efficiency_assumed
    max_4station_thrust_n = 4.0 * p.max_station_thrust_n
    p_ideal_peak_act_kw = (max_4station_thrust_n ** 1.5) / denom_tot / 1000.0
    p_bus_peak_act_kw = p_ideal_peak_act_kw / p.hover_bus_efficiency_assumed

    trim_derived = _axle_and_hover_trim(float(derived_cg_xyz_m[0]))
    trim_assumed = _axle_and_hover_trim(float(p.assumed_loaded_cg_xyz_m[0]))

    # Honest battery C-rate & specific-power audit for 200-350 Wh/kg pack assumptions
    hover_bus_kw = trim_derived["hover_bus_power_65pct_trimmed_kw"]
    battery_audit_cases: List[Dict[str, Any]] = []
    for wh_per_kg in (200.0, 250.0, 300.0, 350.0):
        pack_kwh = batt_mass_kg * wh_per_kg / 1000.0
        usable_kwh_85pct = 0.85 * pack_kwh
        c_rate_hover = hover_bus_kw / pack_kwh
        c_rate_peak = p_bus_peak_spec_kw / pack_kwh
        endurance_hover_min = (usable_kwh_85pct / hover_bus_kw) * 60.0
        battery_audit_cases.append(
            {
                "cell_pack_specific_energy_wh_per_kg": wh_per_kg,
                "pack_energy_kwh": round(pack_kwh, 3),
                "usable_energy_85pct_dod_kwh": round(usable_kwh_85pct, 3),
                "hover_c_rate_at_65pct_bus": round(c_rate_hover, 2),
                "peak_lift_c_rate_at_65pct_bus": round(c_rate_peak, 2),
                "continuous_oge_hover_endurance_85pct_dod_min": round(endurance_hover_min, 2),
            }
        )

    # Cheeseman-Bennett ground effect estimate (single isolated disk idealization)
    # P_IGE / P_OGE (constant thrust) = 1 - (R / (4*z))^2
    r_disk = 0.5 * p.lift_disk_diameter_m
    z_disk_hover = p.lift_stations_xyz_m[0][2] + p.hover_tyre_gap_m
    z_belly_exit_hover = p.belly_clearance_m + p.hover_tyre_gap_m
    cb_factor_disk = 1.0 - (r_disk / (4.0 * z_disk_hover)) ** 2
    cb_factor_exit = 1.0 - (r_disk / (4.0 * z_belly_exit_hover)) ** 2

    # Kinematic turning radius
    steer_rad = math.radians(p.steering_limit_deg)
    rake_rad = math.radians(p.rake_deg)
    turn_r_planar_m = p.wheelbase_m / math.tan(steer_rad)
    turn_r_rake_projected_m = p.wheelbase_m / (math.tan(steer_rad) * math.cos(rake_rad))

    # Road speed benchmarks (80 m/s Proving Apron gate & 100 m/s Stage-1 runway)
    road_benchmarks: Dict[str, Any] = {}
    for v_mps in (80.0, 100.0):
        rpm_front = (v_mps / p.front_wheel_radius_m) * 60.0 / (2.0 * math.pi)
        rpm_rear = (v_mps / p.rear_wheel_radius_m) * 60.0 / (2.0 * math.pi)
        ke_mj = 0.5 * mass_kg * (v_mps ** 2) / 1.0e6
        brake_dist_08g_m = (v_mps ** 2) / (2.0 * 0.8 * p.gravity_mps2)
        f_aero = 0.5 * p.air_density_kgm3 * p.cda_m2 * (v_mps ** 2)
        f_rr = p.crr * weight_n
        p_aero_kw = f_aero * v_mps / 1000.0
        p_rr_kw = f_rr * v_mps / 1000.0
        p_wheel_steady_kw = (f_aero + f_rr) * v_mps / 1000.0
        road_benchmarks[f"{int(v_mps)}_mps"] = {
            "speed_mps": v_mps,
            "front_tyre_rpm": round(rpm_front, 2),
            "rear_tyre_rpm": round(rpm_rear, 2),
            "kinetic_energy_mj": round(ke_mj, 4),
            "ideal_0p8g_braking_distance_m": round(brake_dist_08g_m, 2),
            "exceeds_550m_proving_apron_runout": brake_dist_08g_m > 550.0,
            "steady_aero_drag_n": round(f_aero, 2),
            "steady_rolling_resistance_n": round(f_rr, 2),
            "steady_aero_power_kw": round(p_aero_kw, 2),
            "steady_rr_power_kw": round(p_rr_kw, 2),
            "steady_total_road_wheel_power_kw": round(p_wheel_steady_kw, 2),
        }

    return {
        "mass_kg": round(mass_kg, 4),
        "weight_n": round(weight_n, 3),
        "derived_cg_trim": trim_derived,
        "spec_assumed_cg_trim": trim_assumed,
        "thrust_to_weight": {
            "spec_peak_lift_n": round(p.peak_vertical_lift_n, 3),
            "spec_tw_ratio": round(p.peak_vertical_lift_n / weight_n, 4),
            "four_station_actuator_ceiling_n": round(max_4station_thrust_n, 3),
            "actuator_ceiling_tw_ratio": round(max_4station_thrust_n / weight_n, 4),
        },
        "lift_disk_momentum_theory": {
            "disk_count": 4,
            "disk_diameter_m": p.lift_disk_diameter_m,
            "total_disk_area_m2": round(a_tot, 6),
            "disk_loading_pa": round(disk_loading_pa, 2),
            "ideal_oge_hover_power_uniform_kw": round(p_ideal_uniform_hover_kw, 3),
            "ideal_oge_hover_power_derived_trim_kw": trim_derived["hover_ideal_oge_power_trimmed_kw"],
            "hover_bus_power_65pct_uniform_kw": round(p_bus_uniform_hover_kw, 3),
            "hover_bus_power_65pct_derived_trim_kw": trim_derived["hover_bus_power_65pct_trimmed_kw"],
            "ideal_oge_peak_power_spec_kw": round(p_ideal_peak_spec_kw, 3),
            "peak_bus_power_65pct_spec_kw": round(p_bus_peak_spec_kw, 3),
            "ideal_oge_peak_power_actuator_ceiling_kw": round(p_ideal_peak_act_kw, 3),
            "peak_bus_power_65pct_actuator_ceiling_kw": round(p_bus_peak_act_kw, 3),
            "assumed_ideal_to_bus_efficiency": p.hover_bus_efficiency_assumed,
            "provenance_note": "DERIVED from ideal actuator-disk momentum theory; 65% bus efficiency is SYNTHETIC_UNVALIDATED, not a hardware rating.",
        },
        "battery_crate_and_specific_power_audit": {
            "battery_pack_mass_kg": round(batt_mass_kg, 3),
            "required_specific_power_hover_kw_per_kg": round(hover_bus_kw / batt_mass_kg, 3),
            "required_specific_power_peak_kw_per_kg": round(p_bus_peak_spec_kw / batt_mass_kg, 3),
            "specific_energy_sweep": battery_audit_cases,
            "honesty_flag": (
                "UNVALIDATED_HIGH_CRATE_REGIME: 6.7+ kW/kg continuous hover specific power "
                "(19-34 C at 200-350 Wh/kg) exceeds typical commercial high-energy Li-ion "
                "continuous ratings (3-5 C) and even high-power 21700/pouch cells (10-15 C). "
                "Hover duration is restricted to short-burst transitions unless disk area, "
                "thermal management, or hybrid power architecture is revised."
            ),
        },
        "cheeseman_bennett_ground_effect": {
            "hover_tyre_gap_m": p.hover_tyre_gap_m,
            "disk_radius_m": r_disk,
            "disk_plane_height_above_ground_m": round(z_disk_hover, 3),
            "disk_height_to_diameter_ratio": round(z_disk_hover / p.lift_disk_diameter_m, 3),
            "power_ratio_ige_to_oge_at_disk_plane": round(cb_factor_disk, 5),
            "power_reduction_pct_at_disk_plane": round((1.0 - cb_factor_disk) * 100.0, 3),
            "belly_exit_height_above_ground_m": round(z_belly_exit_hover, 3),
            "power_ratio_ige_to_oge_at_belly_exit": round(cb_factor_exit, 5),
            "power_reduction_pct_at_belly_exit": round((1.0 - cb_factor_exit) * 100.0, 3),
            "engineering_note": (
                "At nominal hover clearance (z/D = 1.5-2.6), classical Cheeseman-Bennett "
                "isolated-disk ground-effect relief is <1%; multi-jet fountain/suckdown "
                "installation effects remain unmodeled (SYNTHETIC_UNVALIDATED)."
            ),
        },
        "kinematic_turning_radius": {
            "steering_limit_deg": p.steering_limit_deg,
            "rake_deg": p.rake_deg,
            "rear_wheel_centre_planar_m": round(turn_r_planar_m, 3),
            "rake_projected_m": round(turn_r_rake_projected_m, 3),
        },
        "road_speed_benchmarks": road_benchmarks,
    }


def build_parameters_r01_dict() -> Dict[str, Any]:
    """
    Build the machine-readable `inputs/nevaldi/nevaldi_parameters_r01.json` document
    following VTX parameter provenance tagging ({v, u, l, s}).
    """
    def _param(val: Any, unit: str, label: str, source: str) -> Dict[str, Any]:
        return {"v": val, "u": unit, "l": label, "s": source}

    profiles_payload: Dict[str, Any] = {}
    for pid, p in PROFILES.items():
        budget = compute_mass_budget(p, occupied=True)
        src = p.document_ref
        profiles_payload[pid] = {
            "document_ref": src,
            "envelope": {
                "length": _param(p.length_m, "m", "PROPOSAL_R01", src),
                "width": _param(p.width_m, "m", "PROPOSAL_R01", src),
                "height": _param(p.height_m, "m", "PROPOSAL_R01", src),
                "wheelbase": _param(p.wheelbase_m, "m", "PROPOSAL_R01", src),
                "nose_x": _param(p.nose_x_m, "m", "PROPOSAL_R01", src),
                "tail_x": _param(p.tail_x_m, "m", "PROPOSAL_R01", src),
                "belly_clearance": _param(p.belly_clearance_m, "m", "PROPOSAL_R01", src),
            },
            "chassis_and_tyres": {
                "front_axle_x": _param(p.front_axle_x_m, "m", "PROPOSAL_R01", src),
                "rear_axle_x": _param(p.rear_axle_x_m, "m", "PROPOSAL_R01", src),
                "front_wheel_radius": _param(p.front_wheel_radius_m, "m", "PROPOSAL_R01", src),
                "rear_wheel_radius": _param(p.rear_wheel_radius_m, "m", "PROPOSAL_R01", src),
                "front_tyre_width": _param(p.front_tyre_width_m, "m", "PROPOSAL_R01", src),
                "rear_tyre_width": _param(p.rear_tyre_width_m, "m", "PROPOSAL_R01", src),
                "steering_limit": _param(p.steering_limit_deg, "deg", "PROPOSAL_R01", src),
                "rake": _param(p.rake_deg, "deg", "PROPOSAL_R01", src),
                "trail": _param(p.trail_m, "m", "PROPOSAL_R01", src),
                "seat_height": _param(p.seat_height_m, "m", "PROPOSAL_R01", src),
                "bar_span": _param(p.bar_span_m, "m", "PROPOSAL_R01", src),
                "bar_height": _param(p.bar_height_m, "m", "PROPOSAL_R01", src),
                "target_lean": _param(p.target_lean_deg, "deg", "PROPOSAL_R01", src),
            },
            "hover_system": {
                "hover_tyre_gap_nominal": _param(p.hover_tyre_gap_m, "m", "PROPOSAL_R01", src),
                "hover_gap_min": _param(p.hover_gap_min_m, "m", "PROPOSAL_R01", src),
                "hover_gap_max": _param(p.hover_gap_max_m, "m", "PROPOSAL_R01", src),
                "lift_stations_xyz": _param([list(pt) for pt in p.lift_stations_xyz_m], "m", "PROPOSAL_R01", src),
                "lift_disk_diameter": _param(p.lift_disk_diameter_m, "m", "PROPOSAL_R01", src),
                "peak_vertical_lift": _param(p.peak_vertical_lift_n, "N", "PROPOSAL_R01", src),
                "max_station_thrust": _param(p.max_station_thrust_n, "N", "PROPOSAL_R01", src),
                "spool_time_constant": _param(0.06, "s", "SYNTHETIC_UNVALIDATED", "provisional first-order filterexact spool model"),
                "hover_bus_efficiency_assumed": _param(
                    p.hover_bus_efficiency_assumed, "1", "SYNTHETIC_UNVALIDATED",
                    "preliminary ideal-to-bus estimate; not a validated powerplant efficiency",
                ),
            },
            "mass_allocation": {
                "vehicle_mass": _param(p.vehicle_mass_kg, "kg", "PROPOSAL_R01", src),
                "rider_mass": _param(p.rider_mass_kg, "kg", "PROPOSAL_R01", src),
                "loaded_mass": _param(p.loaded_mass_kg, "kg", "DERIVED", "vehicle_mass + rider_mass"),
                "assumed_loaded_cg_xyz": _param(list(p.assumed_loaded_cg_xyz_m), "m", "PROPOSAL_R01", src),
                "component_budget_kg": {
                    k: _param(v, "kg", "SYNTHETIC_UNVALIDATED", "parametric mass-bearing packaging budget summing strictly to target mass")
                    for k, v in budget.items()
                },
            },
            "propulsion_and_aero": {
                "gravity": _param(p.gravity_mps2, "m/s^2", "REGULATORY_REFERENCE", "standard/spec gravity"),
                "air_density": _param(p.air_density_kgm3, "kg/m^3", "REGULATORY_REFERENCE", "ISA sea level"),
                "air_viscosity": _param(p.air_viscosity_pas, "Pa*s", "REGULATORY_REFERENCE", "ISA sea level dynamic viscosity"),
                "cda": _param(p.cda_m2, "m^2", "SYNTHETIC_UNVALIDATED", src),
                "crr": _param(p.crr, "1", "SYNTHETIC_UNVALIDATED", src),
                "rear_motor_peak_torque": _param(
                    p.rear_motor_peak_torque_nm, "N*m", "SYNTHETIC_UNVALIDATED",
                    "hubless rim-motor class (Verge TS Ultra 1200 Nm reference) calibrated to clear 850 m Proving Apron feed within 260/280 kW envelope",
                ),
                "rear_motor_peak_power": _param(p.rear_motor_peak_power_w, "W", "SYNTHETIC_UNVALIDATED", src),
                "front_brake_max_torque": _param(p.front_brake_max_torque_nm, "N*m", "SYNTHETIC_UNVALIDATED", src),
                "rear_brake_max_torque": _param(p.rear_brake_max_torque_nm, "N*m", "SYNTHETIC_UNVALIDATED", src),
            },
            "simulation_and_gates": {
                "sim_rate": _param(p.sim_rate_hz, "Hz", "VTX_CONVENTION", "400 Hz exact VTX physics rate"),
                "timestep": _param(p.dt, "s", "DERIVED", "1 / sim_rate_hz"),
                "hover_hold_duration": _param(p.hover_hold_duration_s, "s", "PROPOSAL_R01", src),
                "hover_rms_limit": _param(p.hover_rms_limit_m, "m", "PROPOSAL_R01", src),
                "road_stage1_target": _param(p.road_stage1_mps, "m/s", "PROPOSAL_R01", src),
                "hover_stage1_target": _param(p.hover_stage1_mps, "m/s", "PROPOSAL_R01", src),
            },
        }

    return {
        "schema": "nevaldi-parameters-r01-1",
        "vehicle": "VTX JS - Nevaldi (R0.1)",
        "coordinate_basis": {
            "frame": "VTX / MuJoCo right-handed Z-up (X forward, Y left/port, Z up)",
            "units": "SI (m, kg, rad, s, N)",
            "datum_origin": "Road plane midway between front and rear axle projections (0, 0, 0)",
        },
        "provenance_legend": {
            "PROPOSAL_R01": "Proposed R0.1 design envelope/mass parameter from engineering concept spec (not validated hardware)",
            "DERIVED": "Mathematically derived from labelled inputs or compiled MuJoCo geometry",
            "SYNTHETIC_UNVALIDATED": "Declared engineering assumption for provisional simulation",
            "REGULATORY_REFERENCE": "Standard physical/ISA atmospheric constant",
            "VTX_CONVENTION": "Repository-wide VTX simulation architecture standard",
        },
        "profiles": profiles_payload,
    }
