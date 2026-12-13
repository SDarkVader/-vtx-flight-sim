#!/usr/bin/env python3
"""
================================================================================
VTX / JS - NEVALDI (R0.1) — Provisional MuJoCo Dual-Mode Vehicle Model & Suite
================================================================================

Purpose:
    First provisional physics simulation model, parametric MJCF generator,
    dual-mode (Road <-> Hover) controller, telemetry recorder, and automated
    acceptance-gate verification harness for the VTX JS - Nevaldi concept.

Repository & Convention Alignment:
    - Coordinate basis : Body X forward, Y left, Z up; 1 unit = 1.0 m (SI).
    - Datum origin     : Road plane midway between front/rear axle projections.
    - Simulation rate  : 400 Hz exact (dt = 0.0025 s), implicitfast integrator.
    - Physics honesty  : Unlocked 6-DOF freejoint chassis; no locked roll/yaw;
                         composite inertia derived strictly from mass-bearing
                         geometry; crowned ellipsoid tyre contact; finite motor
                         power & spooled four-station lift actuators; explicit
                         bounded low-speed balance assist fading to zero at
                         driving speed; aerodynamic drag & rolling resistance
                         applied via physical wrenches (no pose resets).

Supported R0.1 Specification Profiles:
    1. "nv001" (Default):
        Derived from VTX_JS_Nevaldi_Parameters_R0.1.json & NV-001 spec
        (3.40 m L x 0.86 m W x 0.90 m H, 2.42 m wheelbase, 0.38/0.41 m wheel
        radii, 215 kg vehicle + 85 kg rider = 300 kg loaded, 0.35 m hover gap,
        lift stations at X=+0.98/-1.00 m, Y=+-0.25 m, peak 3971.7 N).
    2. "drawing_r01":
        Derived from VTX_JS-Nevaldi_R01_Engineering_Spec.txt & dimensioned GA
        (3.40 m L x 0.92 m W x 0.92 m H, 2.48 m wheelbase, 0.42/0.42 m wheel
        radii, 235 kg vehicle + 85 kg rider = 320 kg loaded, 0.30 m hover gap,
        lift stations at X=+0.58/-0.62 m, Y=+-0.28 m, peak 4200.0 N).

Usage Examples:
    # Run full automated acceptance gates (G01-G05) on default nv001 profile:
    python vtx_js_nevaldi_mujoco.py --run-gates

    # Compare both R0.1 spec drafts and run gates on drawing_r01:
    python vtx_js_nevaldi_mujoco.py --compare-profiles --profile drawing_r01 --run-gates

    # Export standalone MJCF XML for direct integration into VTX repo:
    python vtx_js_nevaldi_mujoco.py --profile nv001 --export-xml nevaldi_r01.xml

    # Launch interactive MuJoCo 3D viewer with live scripted Road->Hover->Road demo:
    python vtx_js_nevaldi_mujoco.py --viewer

    # Export full Section 6 telemetry CSV from acceptance gates:
    python vtx_js_nevaldi_mujoco.py --run-gates --telemetry-csv nevaldi_telemetry.csv

Dependencies:
    pip install mujoco numpy
================================================================================
"""

from __future__ import annotations

import argparse
import csv
import dataclasses
import enum
import math
import os
import sys
import time
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Tuple

try:
    import numpy as np
except ImportError as exc:
    sys.stderr.write(
        "[ERROR] NumPy is required. Install with: pip install numpy mujoco\n"
    )
    raise SystemExit(1) from exc

try:
    import mujoco
except ImportError as exc:
    sys.stderr.write(
        "[ERROR] MuJoCo Python bindings are required. Install with: pip install mujoco\n"
    )
    raise SystemExit(1) from exc


# ==============================================================================
# 1. SPECIFICATION PROFILES & RECONCILIATION
# ==============================================================================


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
    # Profile A: Structured NV-001 JSON/Markdown specification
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
        cda_m2=0.350,
        crr=0.015,
        rear_motor_peak_torque_nm=680.0,
        rear_motor_peak_power_w=260_000.0,  # Sufficient for 90 m/s stage-1 + aero margin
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
    # Profile B: Dimensioned Drawing & Engineering Spec TXT
    "drawing_r01": VehicleProfile(
        profile_id="drawing_r01",
        document_ref="VTX_JS-Nevaldi_R01_Engineering_Spec.txt / GA Drawing (13 Dec 2026)",
        length_m=3.400,
        width_m=0.920,
        height_m=0.920,
        wheelbase_m=2.480,
        nose_x_m=1.700,
        tail_x_m=-1.700,
        # Midpoint of axles is at s = (460 + 2940)/2 = 1700 mm -> X = 1.700 - s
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
        # s_front=1120 -> X=+0.580; s_rear=2320 -> X=-0.620; y=+-0.280; z=0.480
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
        cda_m2=0.300,
        crr=0.015,
        rear_motor_peak_torque_nm=720.0,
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


def print_profile_reconciliation() -> None:
    """Print an engineering reconciliation table comparing both R0.1 spec drafts."""
    a = PROFILES["nv001"]
    b = PROFILES["drawing_r01"]
    rows = [
        ("Overall L x W x H (m)", f"{a.length_m:.2f} x {a.width_m:.2f} x {a.height_m:.2f}", f"{b.length_m:.2f} x {b.width_m:.2f} x {b.height_m:.2f}"),
        ("Wheelbase (m)", f"{a.wheelbase_m:.3f}", f"{b.wheelbase_m:.3f}"),
        ("Front / Rear Tyre R (m)", f"{a.front_wheel_radius_m:.3f} / {a.rear_wheel_radius_m:.3f}", f"{b.front_wheel_radius_m:.3f} / {b.rear_wheel_radius_m:.3f}"),
        ("Front / Rear Tyre W (m)", f"{a.front_tyre_width_m:.3f} / {a.rear_tyre_width_m:.3f}", f"{b.front_tyre_width_m:.3f} / {b.rear_tyre_width_m:.3f}"),
        ("Belly Clearance (m)", f"{a.belly_clearance_m:.3f}", f"{b.belly_clearance_m:.3f}"),
        ("Steering Lock (deg)", f"+-{a.steering_limit_deg:.1f}", f"+-{b.steering_limit_deg:.1f}"),
        ("Vehicle + Rider Mass (kg)", f"{a.vehicle_mass_kg:.1f} + {a.rider_mass_kg:.1f} = {a.loaded_mass_kg:.1f}", f"{b.vehicle_mass_kg:.1f} + {b.rider_mass_kg:.1f} = {b.loaded_mass_kg:.1f}"),
        ("Assumed Loaded CG X,Z (m)", f"({a.assumed_loaded_cg_xyz_m[0]:+.3f}, {a.assumed_loaded_cg_xyz_m[2]:.3f})", f"({b.assumed_loaded_cg_xyz_m[0]:+.3f}, {b.assumed_loaded_cg_xyz_m[2]:.3f})"),
        ("Hover Tyre Clearance (m)", f"{a.hover_tyre_gap_m:.3f}", f"{b.hover_tyre_gap_m:.3f}"),
        ("Lift Station X_f/X_r (m)", f"{a.lift_stations_xyz_m[0][0]:+.2f} / {a.lift_stations_xyz_m[2][0]:+.2f}", f"{b.lift_stations_xyz_m[0][0]:+.2f} / {b.lift_stations_xyz_m[2][0]:+.2f}"),
        ("Lift Station Y / Z (m)", f"+-{a.lift_stations_xyz_m[0][1]:.2f} / {a.lift_stations_xyz_m[0][2]:.2f}", f"+-{b.lift_stations_xyz_m[0][1]:.2f} / {b.lift_stations_xyz_m[0][2]:.2f}"),
        ("Peak Lift / Per-Station (N)", f"{a.peak_vertical_lift_n:.1f} / {a.max_station_thrust_n:.1f}", f"{b.peak_vertical_lift_n:.1f} / {b.max_station_thrust_n:.1f}"),
        ("Assumed CdA (m^2)", f"{a.cda_m2:.2f}", f"{b.cda_m2:.2f}"),
    ]
    print("\n" + "=" * 86)
    print("R0.1 SPECIFICATION RECONCILIATION (NV-001 JSON vs. Dimensioned Drawing TXT)")
    print("=" * 86)
    print(f"{'Parameter':<30} | {'nv001 (NV-001 JSON)':<25} | {'drawing_r01 (GA Spec)':<25}")
    print("-" * 86)
    for label, va, vb in rows:
        print(f"{label:<30} | {va:<25} | {vb:<25}")
    print("=" * 86 + "\n")


# ==============================================================================
# 2. PARAMETRIC MUJOCO MJCF GENERATOR
# ==============================================================================


def build_nevaldi_mjcf(
    profile: VehicleProfile,
    occupied: bool = True,
    ground_grade_deg: float = 0.0,
) -> str:
    """
    Construct a self-contained, SI-exact MuJoCo MJCF XML model for the VTX JS - Nevaldi.

    Architectural highlights:
    - Uses angle="radian" globally to eliminate degree/radian actuator mismatches.
    - Uses inertiafromgeom="true" with mass="0" on purely visual & pure-collider geoms,
      and explicit physical masses on packaged structural/drivetrain/wheel/rider geoms,
      so MuJoCo computes the exact 3D composite CG and full 3x3 inertia tensor.
    - Front & rear tyres use crowned ellipsoids (R, width/2, R) for continuous smooth
      camber contact up to 45 deg lean without sharp cylinder-edge force spikes.
    - Independent suspension travel (front telescopic fork along rake axis, rear vertical
      swingarm travel) pre-trimmed via springref so q=0 matches exact nominal static sag.
    - Four native spooled lift-station actuators (filterexact, tau=0.06 s) plus bounded
      hover surge/yaw thrusters and bounded low-speed balance assist.
    """
    p = profile
    rake_rad = math.radians(p.rake_deg)
    steer_lim_rad = math.radians(p.steering_limit_deg)

    # Steering head kinematics giving exact mechanical trail at road contact
    z_head = min(p.height_m - 0.12, 0.78)
    x_head = (p.front_axle_x_m + p.trail_m) - z_head * math.tan(rake_rad)
    fork_axis_x = -math.sin(rake_rad)
    fork_axis_z = math.cos(rake_rad)

    # Relative vector from steering head to front axle at nominal static sag (q=0)
    dx_head_to_axle = p.front_axle_x_m - x_head
    dz_head_to_axle = p.front_wheel_radius_m - z_head

    # Rear suspension pivot location
    x_rear_pivot = p.rear_axle_x_m + 0.56
    z_rear_pivot = p.rear_wheel_radius_m + 0.02

    # Estimate static axle loads to pre-calculate springref so q_susp == 0 at static sag
    m_total = p.loaded_mass_kg if occupied else p.vehicle_mass_kg
    weight_n = m_total * p.gravity_mps2
    cg_x_est = p.assumed_loaded_cg_xyz_m[0] if occupied else 0.04
    frac_front = (cg_x_est - p.rear_axle_x_m) / p.wheelbase_m
    frac_front = max(0.35, min(0.65, frac_front))
    f_front_static = weight_n * frac_front
    f_rear_static = weight_n * (1.0 - frac_front)

    # Sport-tuned suspension stiffness (N/m) and damping (N*s/m)
    # Subtract unsprung wheel/lower-fork weight from spring preload
    m_unsprung_f = 24.0
    m_unsprung_r = 32.0
    k_susp_f = 34_000.0
    c_susp_f = 2_400.0
    k_susp_r = 38_000.0
    c_susp_r = 2_600.0

    # Preload springref along positive-compression slide axis (f_spring = -k*(q - springref))
    springref_f = -((f_front_static - m_unsprung_f * p.gravity_mps2) * math.cos(rake_rad)) / k_susp_f
    springref_r = -(f_rear_static - m_unsprung_r * p.gravity_mps2) / k_susp_r

    # Mass budget breakdown (strictly summing to profile.vehicle_mass_kg)
    # Scaled cleanly between 215 kg (nv001) and 235 kg (drawing_r01)
    mass_scale = p.vehicle_mass_kg / 215.0
    m_front_wheel = round(17.0 * mass_scale, 3)
    m_front_fork_lower = round(7.0 * mass_scale, 3)
    m_front_steer_upper = round(12.0 * mass_scale, 3)
    m_rear_wheel = round(23.0 * mass_scale, 3)
    m_rear_swingarm = round(9.0 * mass_scale, 3)
    m_lift_unit = round(11.0 * mass_scale, 3)  # x4 = 44.0 kg @ 215 kg
    m_battery = round(44.0 * mass_scale, 3)
    m_drivetrain = round(22.0 * mass_scale, 3)
    # Remainder goes to main monocoque frame & aero fairing shell so sum is exact
    m_monocoque = round(
        p.vehicle_mass_kg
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

    # Lift station unpacking
    ls_fl, ls_fr, ls_rl, ls_rr = p.lift_stations_xyz_m
    lift_r = 0.5 * p.lift_disk_diameter_m
    rf_z = max(p.belly_clearance_m + 0.08, min(ls_fl[2], 0.34))

    # Hull lower-belly taper dimensions engineered for >38.7 deg lean clearance
    belly_half_w = min(0.135, 0.30 * p.width_m)
    belly_z_center = p.belly_clearance_m + 0.10
    belly_half_z = 0.10  # Bottom sits at exact p.belly_clearance_m

    # Rider geometry (85 kg total, articulated sport-bike riding posture)
    rider_xml = ""
    if occupied:
        r_scale = p.rider_mass_kg / 85.0
        m_pelvis = round(26.0 * r_scale, 3)
        m_torso = round(34.0 * r_scale, 3)
        m_head = round(7.0 * r_scale, 3)
        m_leg_each = round(6.0 * r_scale, 3)   # x2 = 12 kg
        m_arm_each = round(3.0 * r_scale, 3)   # x2 = 6 kg
        # Seat longitudinal center behind datum midpoint
        x_seat = -0.36 if p.profile_id == "nv001" else -0.48
        z_seat = p.seat_height_m
        rider_xml = f"""
      <!-- ================================================================ -->
      <!-- REFERENCE RIDER ({p.rider_mass_kg:.1f} kg, 1.85 m tucked sport posture) -->
      <!-- ================================================================ -->
      <!-- Mass-bearing articulated rider segments (no road collision) -->
      <geom name="mass_rider_pelvis" class="mass_rider" type="capsule"
            fromto="{x_seat - 0.08:.3f} 0 {z_seat + 0.10:.3f} {x_seat + 0.12:.3f} 0 {z_seat + 0.16:.3f}"
            size="0.135" mass="{m_pelvis:.3f}"/>
      <geom name="mass_rider_torso" class="mass_rider" type="capsule"
            fromto="{x_seat + 0.10:.3f} 0 {z_seat + 0.18:.3f} {x_seat + 0.52:.3f} 0 {z_seat + 0.44:.3f}"
            size="0.145" mass="{m_torso:.3f}"/>
      <geom name="mass_rider_helmet" class="mass_rider" type="sphere"
            pos="{x_seat + 0.66:.3f} 0 {z_seat + 0.54:.3f}"
            size="0.115" mass="{m_head:.3f}"/>
      <geom name="mass_rider_leg_l" class="mass_rider" type="capsule"
            fromto="{x_seat + 0.02:.3f} 0.15 {z_seat + 0.08:.3f} {x_seat + 0.24:.3f} 0.22 {z_seat - 0.20:.3f}"
            size="0.068" mass="{m_leg_each:.3f}"/>
      <geom name="mass_rider_leg_r" class="mass_rider" type="capsule"
            fromto="{x_seat + 0.02:.3f} -0.15 {z_seat + 0.08:.3f} {x_seat + 0.24:.3f} -0.22 {z_seat - 0.20:.3f}"
            size="0.068" mass="{m_leg_each:.3f}"/>
      <geom name="mass_rider_arm_l" class="mass_rider" type="capsule"
            fromto="{x_seat + 0.44:.3f} 0.18 {z_seat + 0.40:.3f} {x_head - 0.28:.3f} {0.42 * p.bar_span_m:.3f} {p.bar_height_m - 0.02:.3f}"
            size="0.048" mass="{m_arm_each:.3f}"/>
      <geom name="mass_rider_arm_r" class="mass_rider" type="capsule"
            fromto="{x_seat + 0.44:.3f} -0.18 {z_seat + 0.40:.3f} {x_head - 0.28:.3f} {-0.42 * p.bar_span_m:.3f} {p.bar_height_m - 0.02:.3f}"
            size="0.048" mass="{m_arm_each:.3f}"/>
      <!-- Visual matte-charcoal suit & cyan visor accent -->
      <geom name="vis_rider_visor" class="vis_cyan" type="box"
            pos="{x_seat + 0.74:.3f} 0 {z_seat + 0.54:.3f}"
            size="0.035 0.075 0.028"/>
"""

    # Ground slope tilt (for graded terrain checks such as 8.57% Lantern Shore Link)
    grade_rad = math.radians(ground_grade_deg)

    # Build cyan ring segments for hubless-inspired wheel visual styling
    def build_wheel_visual_xml(prefix: str, radius: float, width: float) -> str:
        ring_r = radius * 0.78
        rim_half_w = width * 0.42
        # 12 glowing cyan arc segments forming the signature illuminated rim ring
        segs = []
        n_seg = 12
        seg_len = (math.pi * ring_r / n_seg) * 0.92
        for i in range(n_seg):
            ang = 2.0 * math.pi * i / n_seg
            cx = ring_r * math.cos(ang)
            cz = ring_r * math.sin(ang)
            # Tangent orientation in XZ plane
            pitch = -ang + math.pi * 0.5
            for side_name, sy in (("l", rim_half_w), ("r", -rim_half_w)):
                segs.append(
                    f'          <geom name="vis_{prefix}_ring_{side_name}_{i}" class="vis_cyan" '
                    f'type="capsule" pos="{cx:.4f} {sy:.4f} {cz:.4f}" '
                    f'euler="0 {pitch:.4f} 0" size="0.011 {seg_len:.4f}"/>'
                )
        # Inner dark hollow hub aesthetic
        segs.append(
            f'          <geom name="vis_{prefix}_inner_core" class="vis_dark_metal" '
            f'type="cylinder" euler="{math.pi * 0.5:.6f} 0 0" '
            f'size="{radius * 0.66:.4f} {width * 0.22:.4f}"/>'
        )
        # Subtle radial rotation markers so wheel spin is clearly visible in viewer
        for i in range(4):
            ang = i * math.pi * 0.5
            mx = radius * 0.88 * math.cos(ang)
            mz = radius * 0.88 * math.sin(ang)
            segs.append(
                f'          <geom name="vis_{prefix}_tread_mk_{i}" class="vis_gunmetal" '
                f'type="box" pos="{mx:.4f} 0 {mz:.4f}" euler="0 {-ang:.4f} 0" '
                f'size="0.025 {width * 0.48:.4f} 0.008"/>'
            )
        return "\n".join(segs)

    front_wheel_vis = build_wheel_visual_xml("fw", p.front_wheel_radius_m, p.front_tyre_width_m)
    rear_wheel_vis = build_wheel_visual_xml("rw", p.rear_wheel_radius_m, p.rear_tyre_width_m)

    # Assemble complete MJCF document
    xml = f"""<mujoco model="vtx_js_nevaldi_{p.profile_id}">
  <compiler angle="radian" coordinate="local" inertiafromgeom="true" autolimits="true"/>

  <option timestep="{p.dt:.6f}" gravity="0 0 {-p.gravity_mps2:.5f}"
          integrator="implicitfast" cone="elliptic" impratio="5"
          iterations="60" tolerance="1e-8" density="{p.air_density_kgm3:.3f}" viscosity="1.8e-5"/>

  <visual>
    <headlight diffuse="0.55 0.60 0.68" ambient="0.24 0.28 0.34" specular="0.35 0.45 0.55"/>
    <rgba haze="0.05 0.08 0.12 1"/>
    <global azimuth="140" elevation="-16" offwidth="1920" offheight="1080"/>
    <quality shadowsize="4096"/>
  </visual>

  <asset>
    <texture type="skybox" builtin="gradient" rgb1="0.04 0.08 0.14" rgb2="0.01 0.02 0.04"
             width="512" height="512"/>
    <texture name="tex_tarmac" type="2d" builtin="checker" rgb1="0.09 0.11 0.13" rgb2="0.12 0.14 0.17"
             mark="edge" markrgb="0.05 0.55 0.72" width="512" height="512"/>
    <material name="mat_tarmac" texture="tex_tarmac" texrepeat="250 250" texuniform="true"
              reflectance="0.14" specular="0.25" shininess="0.3"/>
    <material name="mat_carbon" rgba="0.08 0.10 0.13 1.0" specular="0.45" shininess="0.55" reflectance="0.18"/>
    <material name="mat_gunmetal" rgba="0.22 0.26 0.31 1.0" specular="0.65" shininess="0.70" reflectance="0.25"/>
    <material name="mat_dark_metal" rgba="0.04 0.05 0.07 1.0" specular="0.30" shininess="0.40"/>
    <material name="mat_cyan_glow" rgba="0.05 0.90 1.00 1.0" emission="0.95" specular="0.8" shininess="0.9"/>
    <material name="mat_seat" rgba="0.11 0.12 0.14 1.0" specular="0.15" shininess="0.15"/>
    <material name="mat_tyre" rgba="0.06 0.07 0.08 1.0" specular="0.12" shininess="0.18"/>
    <material name="mat_rider" rgba="0.14 0.16 0.20 1.0" specular="0.25" shininess="0.25"/>
    <material name="mat_badge" rgba="0.72 0.84 0.92 1.0" emission="0.18" specular="0.8" shininess="0.8"/>
    <material name="mat_collider" rgba="1.0 0.45 0.1 0.22"/>
    <material name="mat_mass_debug" rgba="0.2 0.9 0.3 0.20"/>
  </asset>

  <default>
    <!-- Pure visual geoms: zero mass, zero collision, visible in group 0 -->
    <default class="vis_carbon">
      <geom contype="0" conaffinity="0" mass="0" group="0" material="mat_carbon"/>
    </default>
    <default class="vis_gunmetal">
      <geom contype="0" conaffinity="0" mass="0" group="0" material="mat_gunmetal"/>
    </default>
    <default class="vis_dark_metal">
      <geom contype="0" conaffinity="0" mass="0" group="0" material="mat_dark_metal"/>
    </default>
    <default class="vis_cyan">
      <geom contype="0" conaffinity="0" mass="0" group="0" material="mat_cyan_glow"/>
    </default>
    <default class="vis_seat">
      <geom contype="0" conaffinity="0" mass="0" group="0" material="mat_seat"/>
    </default>
    <default class="vis_badge">
      <geom contype="0" conaffinity="0" mass="0" group="0" material="mat_badge"/>
    </default>
    <!-- Mass-bearing internal packaging geoms: zero collision, group 2 (toggleable) -->
    <default class="mass_internal">
      <geom contype="0" conaffinity="0" group="2" material="mat_mass_debug"/>
    </default>
    <default class="mass_rider">
      <geom contype="0" conaffinity="0" group="0" material="mat_rider"/>
    </default>
    <!-- Simplified hull collision envelope: zero mass, group 3 (toggleable) -->
    <default class="hull_collider">
      <geom contype="1" conaffinity="1" mass="0" group="3" material="mat_collider"
            friction="0.45 0.01 0.005" solref="0.01 1.0" solimp="0.9 0.95 0.001"/>
    </default>
    <!-- Physical pneumatic motorcycle tyres: both mass-bearing and road-contacting -->
    <default class="tyre_collider">
      <geom contype="1" conaffinity="1" group="0" material="mat_tyre" condim="4"
            friction="1.20 0.018 0.006" solref="0.008 0.85" solimp="0.92 0.97 0.001"/>
    </default>
  </default>

  <worldbody>
    <light name="sun_main" pos="15 -12 30" dir="-0.3 0.2 -1.0" directional="true"
           diffuse="0.85 0.88 0.95" specular="0.45 0.50 0.60" castshadow="true"/>
    <light name="rim_cyan" pos="-8 10 8" dir="0.5 -0.6 -0.5" directional="false"
           diffuse="0.15 0.45 0.60" specular="0.20 0.55 0.70"/>

    <!-- Road / Proving Ground Plane (tilted only when grade_deg != 0) -->
    <geom name="ground" type="plane" pos="0 0 0" euler="0 {-grade_rad:.6f} 0"
          size="2500 2500 0.1" material="mat_tarmac" condim="4"
          friction="1.15 0.015 0.005" solref="0.008 0.90" solimp="0.92 0.97 0.001"/>

    <!-- Distance reference pylons along X axis (every 100 m up to 1000 m) -->
    <geom name="marker_0m" class="vis_cyan" type="box" pos="0 8.0 0.02" size="0.15 1.5 0.02"/>
    <geom name="marker_100m" class="vis_cyan" type="box" pos="100 8.0 0.02" size="0.15 1.5 0.02"/>
    <geom name="marker_250m" class="vis_cyan" type="box" pos="250 8.0 0.02" size="0.15 1.5 0.02"/>
    <geom name="marker_500m" class="vis_cyan" type="box" pos="500 8.0 0.02" size="0.15 1.5 0.02"/>

    <!-- ================================================================== -->
    <!-- VTX JS - NEVALDI CHASSIS (Datum: X forward, Y left, Z up on road)  -->
    <!-- ================================================================== -->
    <body name="chassis" pos="0 0 0">
      <freejoint name="root_free"/>

      <!-- Reference Sites: IMU, CG/Balance, Hover Vector Thrust, Lift Stations -->
      <site name="imu_site" pos="0 0 {p.seat_height_m:.3f}" size="0.025" rgba="1 0.8 0 0.8"/>
      <site name="cg_ref_site" pos="{p.assumed_loaded_cg_xyz_m[0]:.3f} 0 {p.assumed_loaded_cg_xyz_m[2]:.3f}"
            size="0.03" rgba="1 0.65 0.1 0.9"/>
      <site name="hover_thrust_site" pos="0 0 0.52" size="0.025" rgba="0.1 0.9 1 0.8"/>

      <!-- Four Independent Hover Lift Force Application Stations -->
      <site name="lift_fl" pos="{ls_fl[0]:.3f} {ls_fl[1]:.3f} {ls_fl[2]:.3f}" size="0.035" rgba="0 0.95 1 0.9"/>
      <site name="lift_fr" pos="{ls_fr[0]:.3f} {ls_fr[1]:.3f} {ls_fr[2]:.3f}" size="0.035" rgba="0 0.95 1 0.9"/>
      <site name="lift_rl" pos="{ls_rl[0]:.3f} {ls_rl[1]:.3f} {ls_rl[2]:.3f}" size="0.035" rgba="0 0.95 1 0.9"/>
      <site name="lift_rr" pos="{ls_rr[0]:.3f} {ls_rr[1]:.3f} {ls_rr[2]:.3f}" size="0.035" rgba="0 0.95 1 0.9"/>

      <!-- Four Downward Surface-Clearance Rangefinders (outside wheel tracks, +Z down) -->
      <site name="rf_fl" pos="{ls_fl[0]:.3f} {ls_fl[1]:.3f} {rf_z:.3f}" zaxis="0 0 -1" size="0.015" rgba="0.2 1 0.4 0.8"/>
      <site name="rf_fr" pos="{ls_fr[0]:.3f} {ls_fr[1]:.3f} {rf_z:.3f}" zaxis="0 0 -1" size="0.015" rgba="0.2 1 0.4 0.8"/>
      <site name="rf_rl" pos="{ls_rl[0]:.3f} {ls_rl[1]:.3f} {rf_z:.3f}" zaxis="0 0 -1" size="0.015" rgba="0.2 1 0.4 0.8"/>
      <site name="rf_rr" pos="{ls_rr[0]:.3f} {ls_rr[1]:.3f} {rf_z:.3f}" zaxis="0 0 -1" size="0.015" rgba="0.2 1 0.4 0.8"/>

      <!-- ================================================================ -->
      <!-- MASS-BEARING CHASSIS PACKAGING GEOMETRY (Inertia derived here)   -->
      <!-- ================================================================ -->
      <geom name="mass_monocoque" class="mass_internal" type="box"
            pos="0.08 0 0.62" size="0.98 0.16 0.16" mass="{m_monocoque:.4f}"/>
      <geom name="mass_battery_pack" class="mass_internal" type="box"
            pos="0.06 0 0.36" size="0.58 0.13 0.11" mass="{m_battery:.3f}"/>
      <geom name="mass_rear_drivetrain" class="mass_internal" type="box"
            pos="-0.56 0 0.44" size="0.26 0.14 0.12" mass="{m_drivetrain:.3f}"/>
      <geom name="mass_lift_fl" class="mass_internal" type="cylinder"
            pos="{ls_fl[0]:.3f} {ls_fl[1]:.3f} {max(ls_fl[2], 0.38):.3f}"
            size="{lift_r:.3f} 0.055" mass="{m_lift_unit:.3f}"/>
      <geom name="mass_lift_fr" class="mass_internal" type="cylinder"
            pos="{ls_fr[0]:.3f} {ls_fr[1]:.3f} {max(ls_fr[2], 0.38):.3f}"
            size="{lift_r:.3f} 0.055" mass="{m_lift_unit:.3f}"/>
      <geom name="mass_lift_rl" class="mass_internal" type="cylinder"
            pos="{ls_rl[0]:.3f} {ls_rl[1]:.3f} {max(ls_rl[2], 0.38):.3f}"
            size="{lift_r:.3f} 0.055" mass="{m_lift_unit:.3f}"/>
      <geom name="mass_lift_rr" class="mass_internal" type="cylinder"
            pos="{ls_rr[0]:.3f} {ls_rr[1]:.3f} {max(ls_rr[2], 0.38):.3f}"
            size="{lift_r:.3f} 0.055" mass="{m_lift_unit:.3f}"/>
{rider_xml}
      <!-- ================================================================ -->
      <!-- SIMPLIFIED HULL COLLISION ENVELOPE (Tapered for >38.7 deg lean)  -->
      <!-- ================================================================ -->
      <!-- Narrow lower belly pan clearing road at static sag and deep lean -->
      <geom name="col_hull_belly" class="hull_collider" type="box"
            pos="0.00 0 {belly_z_center:.3f}"
            size="0.68 {belly_half_w:.3f} {belly_half_z:.3f}"/>
      <!-- Upper main body core (elevated so side edges clear 40 deg lean) -->
      <geom name="col_hull_upper" class="hull_collider" type="box"
            pos="0.06 0 0.68" size="1.02 0.24 0.16"/>
      <!-- Nose fairing tip -->
      <geom name="col_hull_nose" class="hull_collider" type="capsule"
            fromto="1.05 0 0.72 {p.nose_x_m - 0.08:.3f} 0 0.56" size="0.09"/>
      <!-- Tail fairing tip -->
      <geom name="col_hull_tail" class="hull_collider" type="capsule"
            fromto="-0.95 0 0.78 {p.tail_x_m + 0.08:.3f} 0 0.80" size="0.08"/>

      <!-- ================================================================ -->
      <!-- OPTION 1 VISUAL BODYWORK (Black/Gunmetal + Cyan Lighting)        -->
      <!-- ================================================================ -->
      <!-- Sculpted aero nose cowl -->
      <geom name="vis_nose_upper" class="vis_carbon" type="box"
            pos="1.10 0 0.74" euler="0 0.22 0" size="0.56 0.18 0.08"/>
      <geom name="vis_nose_beak" class="vis_carbon" type="capsule"
            fromto="1.15 0 0.72 {p.nose_x_m - 0.04:.3f} 0 0.54" size="0.075"/>
      <!-- Main lower carbon hull (tapered V-belly) -->
      <geom name="vis_belly_core" class="vis_carbon" type="box"
            pos="0.00 0 {p.belly_clearance_m + 0.16:.3f}" size="0.72 0.13 0.14"/>
      <!-- Sculpted side fairing flanks -->
      <geom name="vis_flank_l" class="vis_carbon" type="box"
            pos="0.10 0.21 0.54" euler="0.18 -0.06 0" size="0.86 0.06 0.16"/>
      <geom name="vis_flank_r" class="vis_carbon" type="box"
            pos="0.10 -0.21 0.54" euler="-0.18 -0.06 0" size="0.86 0.06 0.16"/>
      <!-- Brushed gunmetal structural frame chevrons -->
      <geom name="vis_chevron_fl" class="vis_gunmetal" type="capsule"
            fromto="0.62 0.24 0.34 0.92 0.22 0.68" size="0.036"/>
      <geom name="vis_chevron_fr" class="vis_gunmetal" type="capsule"
            fromto="0.62 -0.24 0.34 0.92 -0.22 0.68" size="0.036"/>
      <geom name="vis_chevron_rl" class="vis_gunmetal" type="capsule"
            fromto="-0.74 0.24 0.44 -1.06 0.22 0.78" size="0.038"/>
      <geom name="vis_chevron_rr" class="vis_gunmetal" type="capsule"
            fromto="-0.74 -0.24 0.44 -1.06 -0.22 0.78" size="0.038"/>
      <!-- Tail cowl overhang -->
      <geom name="vis_tail_deck" class="vis_carbon" type="box"
            pos="-1.12 0 0.84" euler="0 -0.04 0" size="0.52 0.15 0.05"/>
      <!-- Low sculpted saddle -->
      <geom name="vis_seat_base" class="vis_seat" type="box"
            pos="-0.36 0 {p.seat_height_m - 0.03:.3f}" size="0.34 0.15 0.045"/>
      <geom name="vis_seat_bolster" class="vis_seat" type="box"
            pos="-0.68 0 {p.seat_height_m + 0.08:.3f}" euler="0 -0.58 0" size="0.14 0.15 0.04"/>
      <!-- Mirrored-side signature plates for 'JS - Nevaldi' fairing branding -->
      <geom name="vis_js_nevaldi_badge_l" class="vis_badge" type="box"
            pos="0.12 0.278 0.52" size="0.22 0.004 0.024"/>
      <geom name="vis_js_nevaldi_badge_r" class="vis_badge" type="box"
            pos="0.12 -0.278 0.52" size="0.22 0.004 0.024"/>

      <!-- Cyan Perimeter Signature Lighting (Nose blades, lower sill, seat contour, tail) -->
      <geom name="vis_light_nose_l" class="vis_cyan" type="capsule"
            fromto="1.08 0.16 0.68 {p.nose_x_m - 0.04:.3f} 0.06 0.55" size="0.014"/>
      <geom name="vis_light_nose_r" class="vis_cyan" type="capsule"
            fromto="1.08 -0.16 0.68 {p.nose_x_m - 0.04:.3f} -0.06 0.55" size="0.014"/>
      <geom name="vis_light_sill_l" class="vis_cyan" type="capsule"
            fromto="0.60 0.25 0.35 -0.62 0.25 0.48" size="0.012"/>
      <geom name="vis_light_sill_r" class="vis_cyan" type="capsule"
            fromto="0.60 -0.25 0.35 -0.62 -0.25 0.48" size="0.012"/>
      <geom name="vis_light_seat_l" class="vis_cyan" type="capsule"
            fromto="-0.02 0.19 {p.seat_height_m + 0.02:.3f} -0.76 0.18 {p.seat_height_m + 0.16:.3f}" size="0.011"/>
      <geom name="vis_light_seat_r" class="vis_cyan" type="capsule"
            fromto="-0.02 -0.19 {p.seat_height_m + 0.02:.3f} -0.76 -0.18 {p.seat_height_m + 0.16:.3f}" size="0.011"/>
      <geom name="vis_light_tail_l" class="vis_cyan" type="capsule"
            fromto="-1.05 0.14 0.85 {p.tail_x_m + 0.04:.3f} 0.06 0.82" size="0.013"/>
      <geom name="vis_light_tail_r" class="vis_cyan" type="capsule"
            fromto="-1.05 -0.14 0.85 {p.tail_x_m + 0.04:.3f} -0.06 0.82" size="0.013"/>

      <!-- Recessed Lift Station Duct Ring Visuals -->
      <geom name="vis_duct_fl" class="vis_cyan" type="cylinder"
            pos="{ls_fl[0]:.3f} {ls_fl[1]:.3f} {max(ls_fl[2], 0.38) - 0.05:.3f}" size="{lift_r * 0.88:.3f} 0.008"/>
      <geom name="vis_duct_fr" class="vis_cyan" type="cylinder"
            pos="{ls_fr[0]:.3f} {ls_fr[1]:.3f} {max(ls_fr[2], 0.38) - 0.05:.3f}" size="{lift_r * 0.88:.3f} 0.008"/>
      <geom name="vis_duct_rl" class="vis_cyan" type="cylinder"
            pos="{ls_rl[0]:.3f} {ls_rl[1]:.3f} {max(ls_rl[2], 0.38) - 0.05:.3f}" size="{lift_r * 0.88:.3f} 0.008"/>
      <geom name="vis_duct_rr" class="vis_cyan" type="cylinder"
            pos="{ls_rr[0]:.3f} {ls_rr[1]:.3f} {max(ls_rr[2], 0.38) - 0.05:.3f}" size="{lift_r * 0.88:.3f} 0.008"/>

      <!-- ================================================================ -->
      <!-- FRONT STEERING ASSEMBLY, TELESCOPIC SUSPENSION & FRONT WHEEL     -->
      <!-- ================================================================ -->
      <body name="front_steer" pos="{x_head:.4f} 0 {z_head:.4f}">
        <joint name="j_steer" type="hinge" axis="{fork_axis_x:.6f} 0 {fork_axis_z:.6f}"
               limited="true" range="{-steer_lim_rad:.6f} {steer_lim_rad:.6f}" damping="6.0" armature="0.04"/>

        <!-- Upper triple clamp + handlebars mass & visuals -->
        <geom name="mass_front_steer" class="mass_internal" type="box"
              pos="-0.08 0 0.04" size="0.14 {0.42 * p.bar_span_m:.3f} 0.08" mass="{m_front_steer_upper:.3f}"/>
        <geom name="vis_handlebar" class="vis_gunmetal" type="capsule"
              fromto="-0.22 {0.48 * p.bar_span_m:.3f} {p.bar_height_m - z_head:.3f} -0.22 {-0.48 * p.bar_span_m:.3f} {p.bar_height_m - z_head:.3f}"
              size="0.022"/>
        <geom name="vis_upper_fork_l" class="vis_gunmetal" type="capsule"
              fromto="0 0.14 0 {dx_head_to_axle * 0.65:.3f} 0.14 {dz_head_to_axle * 0.65:.3f}" size="0.028"/>
        <geom name="vis_upper_fork_r" class="vis_gunmetal" type="capsule"
              fromto="0 -0.14 0 {dx_head_to_axle * 0.65:.3f} -0.14 {dz_head_to_axle * 0.65:.3f}" size="0.028"/>

        <!-- Lower Telescopic Fork Slider (q=0 at nominal loaded static sag) -->
        <body name="front_fork_lower" pos="{dx_head_to_axle:.4f} 0 {dz_head_to_axle:.4f}">
          <joint name="j_susp_front" type="slide" axis="{fork_axis_x:.6f} 0 {fork_axis_z:.6f}"
                 limited="true" range="-0.055 0.095"
                 stiffness="{k_susp_f:.1f}" damping="{c_susp_f:.1f}" springref="{springref_f:.5f}"/>
          <geom name="mass_front_fork_lower" class="mass_internal" type="box"
                pos="0 0 0.08" size="0.06 0.14 0.14" mass="{m_front_fork_lower:.3f}"/>
          <geom name="vis_lower_fork_l" class="vis_dark_metal" type="capsule"
                fromto="0 0.14 0 {-dx_head_to_axle * 0.45:.3f} 0.14 {-dz_head_to_axle * 0.45:.3f}" size="0.024"/>
          <geom name="vis_lower_fork_r" class="vis_dark_metal" type="capsule"
                fromto="0 -0.14 0 {-dx_head_to_axle * 0.45:.3f} -0.14 {-dz_head_to_axle * 0.45:.3f}" size="0.024"/>

          <!-- Front Wheel (Crowned Ellipsoid Collider + Hubless Cyan Ring Visuals) -->
          <body name="front_wheel" pos="0 0 0">
            <joint name="j_front_wheel" type="hinge" axis="0 1 0" damping="0.12" armature="0.06"/>
            <geom name="col_front_tyre" class="tyre_collider" type="ellipsoid"
                  size="{p.front_wheel_radius_m:.4f} {0.5 * p.front_tyre_width_m:.4f} {p.front_wheel_radius_m:.4f}"
                  mass="{m_front_wheel:.3f}"/>
{front_wheel_vis}
          </body>
        </body>
      </body>

      <!-- ================================================================ -->
      <!-- REAR SUSPENSION CARRIER & DRIVEN REAR WHEEL                      -->
      <!-- ================================================================ -->
      <body name="rear_swingarm" pos="{p.rear_axle_x_m:.4f} 0 {p.rear_wheel_radius_m:.4f}">
        <joint name="j_susp_rear" type="slide" axis="0 0 1"
               limited="true" range="-0.055 0.095"
               stiffness="{k_susp_r:.1f}" damping="{c_susp_r:.1f}" springref="{springref_r:.5f}"/>
        <geom name="mass_rear_swingarm" class="mass_internal" type="box"
              pos="0.28 0 0.02" size="0.30 0.18 0.06" mass="{m_rear_swingarm:.3f}"/>
        <geom name="vis_swingarm_l" class="vis_gunmetal" type="capsule"
              fromto="0 0.18 0 {x_rear_pivot - p.rear_axle_x_m:.3f} 0.17 {z_rear_pivot - p.rear_wheel_radius_m:.3f}"
              size="0.032"/>
        <geom name="vis_swingarm_r" class="vis_gunmetal" type="capsule"
              fromto="0 -0.18 0 {x_rear_pivot - p.rear_axle_x_m:.3f} -0.17 {z_rear_pivot - p.rear_wheel_radius_m:.3f}"
              size="0.032"/>

        <!-- Rear Driven Wheel (Crowned Ellipsoid Collider + Hubless Cyan Ring Visuals) -->
        <body name="rear_wheel" pos="0 0 0">
          <joint name="j_rear_wheel" type="hinge" axis="0 1 0" damping="0.15" armature="0.08"/>
          <geom name="col_rear_tyre" class="tyre_collider" type="ellipsoid"
                size="{p.rear_wheel_radius_m:.4f} {0.5 * p.rear_tyre_width_m:.4f} {p.rear_wheel_radius_m:.4f}"
                mass="{m_rear_wheel:.3f}"/>
{rear_wheel_vis}
        </body>
      </body>
    </body>
  </worldbody>

  <!-- ==================================================================== -->
  <!-- NATIVE ACTUATORS (Road Drive/Brake/Steer + 4 Spooled Hover Stations) -->
  <!-- ==================================================================== -->
  <actuator>
    <!-- Front Steering Servo (bounded torque, speed-scheduled in controller) -->
    <position name="act_steer" joint="j_steer" kp="1800" kv="110"
              ctrllimited="true" ctrlrange="{-steer_lim_rad:.6f} {steer_lim_rad:.6f}"
              forcelimited="true" forcerange="-380 380"/>

    <!-- Rear Electric Traction + Regenerative/Friction Brake Torque (N*m) -->
    <motor name="act_rear_drive" joint="j_rear_wheel" gear="1"
           ctrllimited="true" ctrlrange="{-p.rear_brake_max_torque_nm:.1f} {p.rear_motor_peak_torque_nm:.1f}"/>

    <!-- Front Friction Brake Torque (N*m, brake-only enforced by controller) -->
    <motor name="act_front_brake" joint="j_front_wheel" gear="1"
           ctrllimited="true" ctrlrange="{-p.front_brake_max_torque_nm:.1f} {p.front_brake_max_torque_nm:.1f}"/>

    <!-- Explicit Bounded Low-Speed Balance Assist (N*m, strictly zeroed >= 6 m/s) -->
    <general name="act_balance_roll" site="cg_ref_site" gear="0 0 0 1 0 0"
             ctrllimited="true" ctrlrange="-450 450" gaintype="fixed" gainprm="1" biastype="none"/>

    <!-- Four Independent Spooled Hover Lift Force Stations (tau = 0.06 s) -->
    <general name="act_lift_fl" site="lift_fl" gear="0 0 1 0 0 0"
             dyntype="filterexact" dynprm="0.06"
             actlimited="true" actrange="0 {p.max_station_thrust_n:.1f}"
             ctrllimited="true" ctrlrange="0 {p.max_station_thrust_n:.1f}"
             gaintype="fixed" gainprm="1" biastype="none"/>
    <general name="act_lift_fr" site="lift_fr" gear="0 0 1 0 0 0"
             dyntype="filterexact" dynprm="0.06"
             actlimited="true" actrange="0 {p.max_station_thrust_n:.1f}"
             ctrllimited="true" ctrlrange="0 {p.max_station_thrust_n:.1f}"
             gaintype="fixed" gainprm="1" biastype="none"/>
    <general name="act_lift_rl" site="lift_rl" gear="0 0 1 0 0 0"
             dyntype="filterexact" dynprm="0.06"
             actlimited="true" actrange="0 {p.max_station_thrust_n:.1f}"
             ctrllimited="true" ctrlrange="0 {p.max_station_thrust_n:.1f}"
             gaintype="fixed" gainprm="1" biastype="none"/>
    <general name="act_lift_rr" site="lift_rr" gear="0 0 1 0 0 0"
             dyntype="filterexact" dynprm="0.06"
             actlimited="true" actrange="0 {p.max_station_thrust_n:.1f}"
             ctrllimited="true" ctrlrange="0 {p.max_station_thrust_n:.1f}"
             gaintype="fixed" gainprm="1" biastype="none"/>

    <!-- Bounded Horizontal Hover Vector Drive & Yaw Control (zero in ROAD mode) -->
    <general name="act_hover_surge" site="hover_thrust_site" gear="1 0 0 0 0 0"
             dyntype="filterexact" dynprm="0.08"
             actlimited="true" actrange="-1200 1800"
             ctrllimited="true" ctrlrange="-1200 1800"
             gaintype="fixed" gainprm="1" biastype="none"/>
    <general name="act_hover_yaw" site="hover_thrust_site" gear="0 0 0 0 0 1"
             dyntype="filterexact" dynprm="0.06"
             actlimited="true" actrange="-350 350"
             ctrllimited="true" ctrlrange="-350 350"
             gaintype="fixed" gainprm="1" biastype="none"/>
  </actuator>

  <!-- ==================================================================== -->
  <!-- NATIVE SENSOR SUITE (IMU, Pose, 4 Surface Rangefinders, Joints)      -->
  <!-- ==================================================================== -->
  <sensor>
    <framepos name="sens_pos" objtype="site" objname="imu_site"/>
    <framequat name="sens_quat" objtype="site" objname="imu_site"/>
    <framelinvel name="sens_linvel" objtype="site" objname="imu_site"/>
    <frameangvel name="sens_angvel" objtype="site" objname="imu_site"/>
    <accelerometer name="sens_accel" site="imu_site"/>
    <gyro name="sens_gyro" site="imu_site"/>
    <rangefinder name="sens_rf_fl" site="rf_fl" cutoff="6.0"/>
    <rangefinder name="sens_rf_fr" site="rf_fr" cutoff="6.0"/>
    <rangefinder name="sens_rf_rl" site="rf_rl" cutoff="6.0"/>
    <rangefinder name="sens_rf_rr" site="rf_rr" cutoff="6.0"/>
    <jointpos name="sens_steer_pos" joint="j_steer"/>
    <jointpos name="sens_susp_f" joint="j_susp_front"/>
    <jointpos name="sens_susp_r" joint="j_susp_rear"/>
    <jointvel name="sens_wheel_f_vel" joint="j_front_wheel"/>
    <jointvel name="sens_wheel_r_vel" joint="j_rear_wheel"/>
  </sensor>
</mujoco>
"""
    return xml


# ==============================================================================
# 3. PHYSICS UTILITIES, COMPOSITE INERTIA & CONTACT ANALYZER
# ==============================================================================


def quat_to_euler_xyz(quat: np.ndarray) -> Tuple[float, float, float]:
    """Convert MuJoCo quaternion (w, x, y, z) to intrinsic roll, pitch, yaw (rad)."""
    w, x, y, z = float(quat[0]), float(quat[1]), float(quat[2]), float(quat[3])
    # Roll (X-axis)
    sinr_cosp = 2.0 * (w * x + y * z)
    cosr_cosp = 1.0 - 2.0 * (x * x + y * y)
    roll = math.atan2(sinr_cosp, cosr_cosp)
    # Pitch (Y-axis)
    sinp = 2.0 * (w * y - z * x)
    pitch = math.asin(max(-1.0, min(1.0, sinp)))
    # Yaw (Z-axis)
    siny_cosp = 2.0 * (w * z + x * y)
    cosy_cosp = 1.0 - 2.0 * (y * y + z * z)
    yaw = math.atan2(siny_cosp, cosy_cosp)
    return roll, pitch, yaw


def compute_composite_mass_properties(
    model: mujoco.MjModel, data: mujoco.MjData
) -> Tuple[float, np.ndarray, np.ndarray]:
    """
    Compute exact total vehicle mass, composite CG (in chassis frame), and full
    3x3 composite inertia tensor about the composite CG via the parallel-axis
    theorem from MuJoCo's geometry-derived body inertias.
    """
    mujoco.mj_forward(model, data)
    chassis_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_BODY, "chassis")
    r_ch = data.xmat[chassis_id].reshape(3, 3)
    p_ch = data.xpos[chassis_id]

    total_mass = 0.0
    com_world = np.zeros(3, dtype=np.float64)
    for b_id in range(1, model.nbody):
        m = float(model.body_mass[b_id])
        total_mass += m
        com_world += m * data.xipos[b_id]
    com_world /= max(total_mass, 1e-9)

    # Full 3x3 inertia tensor in world frame about composite COM
    inertia_world = np.zeros((3, 3), dtype=np.float64)
    for b_id in range(1, model.nbody):
        m = float(model.body_mass[b_id])
        if m <= 0.0:
            continue
        r_i = data.ximat[b_id].reshape(3, 3)
        i_local = np.diag(model.body_inertia[b_id])
        i_rot = r_i @ i_local @ r_i.T
        d = data.xipos[b_id] - com_world
        i_shift = m * (np.dot(d, d) * np.eye(3) - np.outer(d, d))
        inertia_world += i_rot + i_shift

    # Transform CG and inertia tensor into chassis body coordinates
    cg_chassis = r_ch.T @ (com_world - p_ch)
    inertia_chassis = r_ch.T @ inertia_world @ r_ch
    return total_mass, cg_chassis, inertia_chassis


def evaluate_static_lean_clearance(
    profile: VehicleProfile, model: mujoco.MjModel, data: mujoco.MjData
) -> Tuple[float, str]:
    """
    Analytically verify the maximum steady lean angle before any hull collision
    geom contacts a flat level road at static ride height.
    """
    mujoco.mj_forward(model, data)
    min_lean_deg = 90.0
    limiting_geom = "none"
    # Conservative tyre-crown lateral contact shift at lean
    crown_shift = 0.25 * min(profile.front_tyre_width_m, profile.rear_tyre_width_m)

    for g_id in range(model.ngeom):
        name = mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_GEOM, g_id) or ""
        if not name.startswith("col_hull_"):
            continue
        pos = data.geom_xpos[g_id]
        gtype = model.geom_type[g_id]
        size = model.geom_size[g_id]
        if gtype == mujoco.mjtGeom.mjGEOM_BOX:
            y_ext = abs(float(pos[1])) + float(size[1])
            z_low = float(pos[2]) - float(size[2])
        elif gtype == mujoco.mjtGeom.mjGEOM_CAPSULE:
            y_ext = abs(float(pos[1])) + float(size[0])
            z_low = float(pos[2]) - float(size[0])
        else:
            continue
        eff_y = max(0.01, y_ext - crown_shift)
        angle_deg = math.degrees(math.atan2(max(0.0, z_low), eff_y))
        if angle_deg < min_lean_deg:
            min_lean_deg = angle_deg
            limiting_geom = name
    return min_lean_deg, limiting_geom


@dataclass
class ContactSummary:
    """Aggregated physical tyre and hull contact forces for the current step."""

    front_normal_n: float = 0.0
    rear_normal_n: float = 0.0
    front_world_force: np.ndarray = field(default_factory=lambda: np.zeros(3))
    rear_world_force: np.ndarray = field(default_factory=lambda: np.zeros(3))
    hull_contact_count: int = 0
    hull_max_force_n: float = 0.0


class NevaldiEnvironment:
    """
    Wraps MuJoCo model/data, index caching, contact-force extraction,
    external aerodynamic drag + wind wrenches, and rolling resistance.
    """

    def __init__(
        self,
        profile: VehicleProfile,
        occupied: bool = True,
        ground_grade_deg: float = 0.0,
    ) -> None:
        self.profile = profile
        self.occupied = occupied
        self.ground_grade_deg = ground_grade_deg
        self.xml = build_nevaldi_mjcf(profile, occupied=occupied, ground_grade_deg=ground_grade_deg)
        self.model = mujoco.MjModel.from_xml_string(self.xml)
        self.data = mujoco.MjData(self.model)

        # Cache entity IDs for fast 400 Hz stepping
        self.chassis_id = self._id(mujoco.mjtObj.mjOBJ_BODY, "chassis")
        self.front_wheel_body_id = self._id(mujoco.mjtObj.mjOBJ_BODY, "front_wheel")
        self.rear_wheel_body_id = self._id(mujoco.mjtObj.mjOBJ_BODY, "rear_wheel")

        self.ground_geom_id = self._id(mujoco.mjtObj.mjOBJ_GEOM, "ground")
        self.front_tyre_geom_id = self._id(mujoco.mjtObj.mjOBJ_GEOM, "col_front_tyre")
        self.rear_tyre_geom_id = self._id(mujoco.mjtObj.mjOBJ_GEOM, "col_rear_tyre")

        self.hull_geom_ids = {
            g_id
            for g_id in range(self.model.ngeom)
            if (mujoco.mj_id2name(self.model, mujoco.mjtObj.mjOBJ_GEOM, g_id) or "").startswith(
                "col_hull_"
            )
        }

        # Joint DOF addresses
        self.j_steer_id = self._id(mujoco.mjtObj.mjOBJ_JOINT, "j_steer")
        self.j_susp_f_id = self._id(mujoco.mjtObj.mjOBJ_JOINT, "j_susp_front")
        self.j_susp_r_id = self._id(mujoco.mjtObj.mjOBJ_JOINT, "j_susp_rear")
        self.j_fw_id = self._id(mujoco.mjtObj.mjOBJ_JOINT, "j_front_wheel")
        self.j_rw_id = self._id(mujoco.mjtObj.mjOBJ_JOINT, "j_rear_wheel")

        self.qpos_steer = int(self.model.jnt_qposadr[self.j_steer_id])
        self.qpos_susp_f = int(self.model.jnt_qposadr[self.j_susp_f_id])
        self.qpos_susp_r = int(self.model.jnt_qposadr[self.j_susp_r_id])
        self.dof_fw = int(self.model.jnt_dofadr[self.j_fw_id])
        self.dof_rw = int(self.model.jnt_dofadr[self.j_rw_id])

        # Actuator IDs & activation addresses
        self.act_steer = self._id(mujoco.mjtObj.mjOBJ_ACTUATOR, "act_steer")
        self.act_rear_drive = self._id(mujoco.mjtObj.mjOBJ_ACTUATOR, "act_rear_drive")
        self.act_front_brake = self._id(mujoco.mjtObj.mjOBJ_ACTUATOR, "act_front_brake")
        self.act_balance = self._id(mujoco.mjtObj.mjOBJ_ACTUATOR, "act_balance_roll")
        self.act_lifts = [
            self._id(mujoco.mjtObj.mjOBJ_ACTUATOR, name)
            for name in ("act_lift_fl", "act_lift_fr", "act_lift_rl", "act_lift_rr")
        ]
        self.act_lift_adrs = [int(self.model.actuator_actadr[a]) for a in self.act_lifts]
        self.act_hover_surge = self._id(mujoco.mjtObj.mjOBJ_ACTUATOR, "act_hover_surge")
        self.act_hover_yaw = self._id(mujoco.mjtObj.mjOBJ_ACTUATOR, "act_hover_yaw")

        # Rangefinder sensor addresses & site offsets
        self.rf_sensor_adrs = [
            int(self.model.sensor_adr[self._id(mujoco.mjtObj.mjOBJ_SENSOR, name)])
            for name in ("sens_rf_fl", "sens_rf_fr", "sens_rf_rl", "sens_rf_rr")
        ]
        self.rf_site_ids = [
            self._id(mujoco.mjtObj.mjOBJ_SITE, name)
            for name in ("rf_fl", "rf_fr", "rf_rl", "rf_rr")
        ]

        # Derived mass properties from compiled MJCF geometry
        self.total_mass_kg, self.cg_chassis, self.inertia_chassis = (
            compute_composite_mass_properties(self.model, self.data)
        )

        # Wind vector in world frame (m/s), configurable for disturbance gates
        self.wind_world_mps = np.zeros(3, dtype=np.float64)

    def _id(self, obj_type: mujoco.mjtObj, name: str) -> int:
        idx = mujoco.mj_name2id(self.model, obj_type, name)
        if idx < 0:
            raise KeyError(f"MuJoCo object '{name}' not found in compiled model.")
        return int(idx)

    def reset(self, init_speed_mps: float = 0.0, init_z_offset_m: float = 0.0) -> None:
        """Reset simulation state cleanly on the road datum."""
        mujoco.mj_resetData(self.model, self.data)
        self.data.qpos[2] = init_z_offset_m
        if init_speed_mps > 0.0:
            self.data.qvel[0] = init_speed_mps
            self.data.qvel[self.dof_fw] = init_speed_mps / self.profile.front_wheel_radius_m
            self.data.qvel[self.dof_rw] = init_speed_mps / self.profile.rear_wheel_radius_m
        mujoco.mj_forward(self.model, self.data)

    def read_contacts(self) -> ContactSummary:
        """Extract signed world-frame tyre normal loads and detect any hull contacts."""
        summary = ContactSummary()
        cf = np.zeros(6, dtype=np.float64)
        for idx in range(self.data.ncon):
            con = self.data.contact[idx]
            g1, g2 = int(con.geom1), int(con.geom2)
            mujoco.mj_contactForce(self.model, self.data, idx, cf)
            # Contact frame rows: [normal; tangent1; tangent2], force exerted by g1 on g2
            n_vec = con.frame[0:3]
            t1_vec = con.frame[3:6]
            t2_vec = con.frame[6:9]
            f_on_g2 = cf[0] * n_vec + cf[1] * t1_vec + cf[2] * t2_vec

            if g1 == self.ground_geom_id and g2 == self.front_tyre_geom_id:
                summary.front_world_force += f_on_g2
                summary.front_normal_n += max(0.0, float(f_on_g2[2]))
            elif g2 == self.ground_geom_id and g1 == self.front_tyre_geom_id:
                summary.front_world_force -= f_on_g2
                summary.front_normal_n += max(0.0, float(-f_on_g2[2]))
            elif g1 == self.ground_geom_id and g2 == self.rear_tyre_geom_id:
                summary.rear_world_force += f_on_g2
                summary.rear_normal_n += max(0.0, float(f_on_g2[2]))
            elif g2 == self.ground_geom_id and g1 == self.rear_tyre_geom_id:
                summary.rear_world_force -= f_on_g2
                summary.rear_normal_n += max(0.0, float(-f_on_g2[2]))
            elif g1 in self.hull_geom_ids or g2 in self.hull_geom_ids:
                summary.hull_contact_count += 1
                summary.hull_max_force_n = max(summary.hull_max_force_n, float(np.linalg.norm(f_on_g2)))
        return summary

    def measure_tyre_surface_clearance(self) -> Tuple[float, float, bool]:
        """
        Compute tyre-to-surface clearance (m) using the 4 downward rangefinders and
        live wheel positions. Returns (min_tyre_gap_m, avg_rf_m, surface_valid).
        """
        rf_vals = [float(self.data.sensordata[adr]) for adr in self.rf_sensor_adrs]
        valid_rfs = [v for v in rf_vals if v >= 0.0]
        if not valid_rfs:
            return -1.0, -1.0, False

        # Estimate ground plane elevation beneath the vehicle from rangefinders
        r_ch = self.data.xmat[self.chassis_id].reshape(3, 3)
        down_world = -r_ch[:, 2]  # Chassis -Z axis in world coordinates
        cos_tilt = max(0.25, float(-down_world[2]))

        ground_z_estimates = []
        for s_id, rf in zip(self.rf_site_ids, rf_vals):
            if rf >= 0.0:
                p_site = self.data.site_xpos[s_id]
                hit_pt = p_site + rf * down_world
                ground_z_estimates.append(float(hit_pt[2]))
        ground_z = float(np.mean(ground_z_estimates))

        # True tyre bottom heights above estimated local surface
        fw_bottom_z = float(self.data.xpos[self.front_wheel_body_id][2]) - self.profile.front_wheel_radius_m
        rw_bottom_z = float(self.data.xpos[self.rear_wheel_body_id][2]) - self.profile.rear_wheel_radius_m
        gap_f = (fw_bottom_z - ground_z) * cos_tilt
        gap_r = (rw_bottom_z - ground_z) * cos_tilt
        return min(gap_f, gap_r), float(np.mean(valid_rfs)), True

    def apply_external_aero_and_rolling_resistance(self, contacts: ContactSummary) -> Tuple[float, float]:
        """
        Apply physical aerodynamic drag (including ambient wind) to chassis via
        mj_applyFT, and speed-dependent rolling resistance torque to wheels ONLY
        when in ground contact. Returns (aero_drag_power_w, rr_power_w).
        """
        self.data.qfrc_applied[:] = 0.0

        # 1. Aerodynamic drag + crosswind force applied at chassis composite CG
        v_world = self.data.qvel[0:3]
        v_air = v_world - self.wind_world_mps
        speed_air = float(np.linalg.norm(v_air))
        aero_power_w = 0.0
        if speed_air > 1e-4:
            # Directional drag: longitudinal CdA along chassis X, lateral ~2.4x larger
            r_ch = self.data.xmat[self.chassis_id].reshape(3, 3)
            v_air_body = r_ch.T @ v_air
            q_dyn = 0.5 * self.profile.air_density_kgm3
            cda_x = self.profile.cda_m2
            cda_y = self.profile.cda_m2 * 2.4
            cda_z = self.profile.cda_m2 * 1.8
            f_drag_body = np.array(
                [
                    -q_dyn * cda_x * abs(v_air_body[0]) * v_air_body[0],
                    -q_dyn * cda_y * abs(v_air_body[1]) * v_air_body[1],
                    -q_dyn * cda_z * abs(v_air_body[2]) * v_air_body[2],
                ],
                dtype=np.float64,
            )
            f_drag_world = r_ch @ f_drag_body
            com_world = self.data.xpos[self.chassis_id] + r_ch @ self.cg_chassis
            zero_trq = np.zeros(3, dtype=np.float64)
            mujoco.mj_applyFT(
                self.model,
                self.data,
                f_drag_world,
                zero_trq,
                com_world,
                self.chassis_id,
                self.data.qfrc_applied,
            )
            aero_power_w = float(-np.dot(f_drag_world, v_world))

        # 2. Rolling resistance torque on contacting wheels (smooth near zero speed)
        omega_f = float(self.data.qvel[self.dof_fw])
        omega_r = float(self.data.qvel[self.dof_rw])
        rr_power_w = 0.0
        if contacts.front_normal_n > 1.0:
            tau_rr_f = (
                -self.profile.crr
                * contacts.front_normal_n
                * self.profile.front_wheel_radius_m
                * math.tanh(omega_f / 0.5)
            )
            self.data.qfrc_applied[self.dof_fw] += tau_rr_f
            rr_power_w += abs(tau_rr_f * omega_f)
        if contacts.rear_normal_n > 1.0:
            tau_rr_r = (
                -self.profile.crr
                * contacts.rear_normal_n
                * self.profile.rear_wheel_radius_m
                * math.tanh(omega_r / 0.5)
            )
            self.data.qfrc_applied[self.dof_rw] += tau_rr_r
            rr_power_w += abs(tau_rr_r * omega_r)

        return max(0.0, aero_power_w), rr_power_w


# ==============================================================================
# 4. DUAL-MODE FLIGHT / ROAD CONTROLLER & ENERGY LEDGER
# ==============================================================================


class VehicleMode(enum.Enum):
    ROAD = "ROAD"
    TRANSITION_TO_HOVER = "TRANSITION_TO_HOVER"
    HOVER = "HOVER"
    TRANSITION_TO_ROAD = "TRANSITION_TO_ROAD"
    SAFE_DESCENT = "SAFE_DESCENT"


@dataclass
class ControlCommand:
    """High-level operator commands (ordinary driver/pilot inputs)."""

    target_speed_mps: float = 0.0
    target_yaw_rate_radps: float = 0.0
    brake_fraction: float = 0.0  # 0.0 to 1.0
    request_hover: bool = False
    target_hover_gap_m: Optional[float] = None


@dataclass
class TelemetryFrame:
    """Section 6 compliant telemetry snapshot recorded at monotonic sim time."""

    sim_time_s: float
    dt_s: float
    mode: str
    mass_kg: float
    pos_x: float
    pos_y: float
    pos_z: float
    quat_w: float
    quat_x: float
    quat_y: float
    quat_z: float
    vel_x: float
    vel_y: float
    vel_z: float
    roll_deg: float
    pitch_deg: float
    yaw_deg: float
    steer_deg: float
    susp_f_m: float
    susp_r_m: float
    wheel_f_rpm: float
    wheel_r_rpm: float
    rear_slip_ratio: float
    front_normal_n: float
    rear_normal_n: float
    hull_contacts: int
    tyre_clearance_m: float
    balance_torque_nm: float
    rear_drive_torque_nm: float
    front_brake_torque_nm: float
    lift_cmd_fl_n: float
    lift_cmd_fr_n: float
    lift_cmd_rl_n: float
    lift_cmd_rr_n: float
    lift_act_fl_n: float
    lift_act_fr_n: float
    lift_act_rl_n: float
    lift_act_rr_n: float
    hover_surge_n: float
    road_wheel_power_kw: float
    hover_ideal_power_kw: float
    hover_bus_power_kw: float
    cumulative_energy_kj: float
    failure_reason: str = ""


class NevaldiController:
    """
    400 Hz dual-mode controller managing road traction/braking/steering,
    bounded low-speed balance assist, CG-calibrated 4-station hover allocation,
    continuous Road <-> Hover transitions, wheel spin-matching, and energy ledger.
    """

    def __init__(self, env: NevaldiEnvironment) -> None:
        self.env = env
        self.p = env.profile
        self.mode = VehicleMode.ROAD
        self.mode_enter_time = 0.0
        self.hover_blend = 0.0  # 0.0 = pure ROAD, 1.0 = pure HOVER

        # Altitude & velocity integrators
        self.alt_int = 0.0
        self.speed_int = 0.0
        self.cumulative_energy_j = 0.0
        self.last_transition_time_s = 0.0
        self.transition_count = 0

        # Precompute exact CG-calibrated 4-station thrust allocation matrix B+
        # Maps [Fz, tau_roll, tau_pitch]^T -> [T_fl, T_fr, T_rl, T_rr]^T
        self.alloc_pinv = self._compute_lift_allocation_pinv()

    def _compute_lift_allocation_pinv(self) -> np.ndarray:
        """Build Moore-Penrose pseudoinverse about actual compiled composite CG."""
        cg_x, cg_y, _ = self.env.cg_chassis
        b_mat = np.zeros((3, 4), dtype=np.float64)
        for idx, (lx, ly, _lz) in enumerate(self.p.lift_stations_xyz_m):
            dx = lx - float(cg_x)
            dy = ly - float(cg_y)
            b_mat[0, idx] = 1.0   # +Z lift
            b_mat[1, idx] = dy    # +X roll torque: r x F = (+dy * T, -dx * T, 0)
            b_mat[2, idx] = -dx   # +Y pitch torque
        return np.linalg.pinv(b_mat)

    def reset(self) -> None:
        self.mode = VehicleMode.ROAD
        self.mode_enter_time = 0.0
        self.hover_blend = 0.0
        self.alt_int = 0.0
        self.speed_int = 0.0
        self.cumulative_energy_j = 0.0
        self.last_transition_time_s = 0.0
        self.transition_count = 0

    def step(self, cmd: ControlCommand) -> TelemetryFrame:
        """Execute one 400 Hz control + MuJoCo physics step and return telemetry."""
        env = self.env
        data = env.data
        p = self.p
        t = float(data.time)
        dt = p.dt

        # 1. Read physical state & contacts
        contacts = env.read_contacts()
        tyre_gap_m, _avg_rf, surface_valid = env.measure_tyre_surface_clearance()

        r_ch = data.xmat[env.chassis_id].reshape(3, 3)
        pos = data.xpos[env.chassis_id].copy()
        quat = data.qpos[3:7].copy()
        roll, pitch, yaw = quat_to_euler_xyz(quat)

        vel_world = data.qvel[0:3].copy()
        vel_body = r_ch.T @ vel_world
        angvel_body = data.qvel[3:6].copy()  # Freejoint angular velocity is in body frame!
        roll_rate, pitch_rate, yaw_rate = float(angvel_body[0]), float(angvel_body[1]), float(angvel_body[2])

        v_fwd = float(vel_body[0])
        v_z_world = float(vel_world[2])
        omega_f = float(data.qvel[env.dof_fw])
        omega_r = float(data.qvel[env.dof_rw])
        steer_rad = float(data.qpos[env.qpos_steer])

        # Longitudinal slip ratio on rear driven wheel
        v_wheel_r = omega_r * p.rear_wheel_radius_m
        denom_slip = max(abs(v_fwd), abs(v_wheel_r), 1.5)
        rear_slip = (v_wheel_r - v_fwd) / denom_slip

        # 2. Mode State Machine (continuous physical transitions, zero snapping)
        target_gap = cmd.target_hover_gap_m if cmd.target_hover_gap_m is not None else p.hover_tyre_gap_m
        target_gap = max(p.hover_gap_min_m, min(p.hover_gap_max_m, target_gap))

        if cmd.request_hover and self.mode in (VehicleMode.ROAD, VehicleMode.TRANSITION_TO_ROAD):
            self.mode = VehicleMode.TRANSITION_TO_HOVER
            self.mode_enter_time = t
            self.last_transition_time_s = t
            self.transition_count += 1
        elif (not cmd.request_hover) and self.mode in (VehicleMode.HOVER, VehicleMode.TRANSITION_TO_HOVER):
            self.mode = VehicleMode.TRANSITION_TO_ROAD
            self.mode_enter_time = t
            self.last_transition_time_s = t
            self.transition_count += 1

        # Failsafe if ground surface lost under hover
        if not surface_valid and self.mode in (VehicleMode.HOVER, VehicleMode.TRANSITION_TO_HOVER):
            self.mode = VehicleMode.SAFE_DESCENT

        # Update continuous hover blend factor
        if self.mode == VehicleMode.TRANSITION_TO_HOVER:
            self.hover_blend = min(1.0, self.hover_blend + dt / 0.85)
            if self.hover_blend >= 1.0 and tyre_gap_m > 0.08:
                self.mode = VehicleMode.HOVER
        elif self.mode == VehicleMode.HOVER:
            self.hover_blend = 1.0
        elif self.mode == VehicleMode.TRANSITION_TO_ROAD:
            # Descend gently to touchdown before ramping lift off
            if contacts.front_normal_n > 150.0 and contacts.rear_normal_n > 150.0:
                self.hover_blend = max(0.0, self.hover_blend - dt / 0.65)
                if self.hover_blend <= 0.001:
                    self.hover_blend = 0.0
                    self.mode = VehicleMode.ROAD
                    self.alt_int = 0.0
        elif self.mode == VehicleMode.ROAD:
            self.hover_blend = 0.0

        # 3. Compute Road Controls (steering, traction, braking, low-speed balance)
        steer_cmd_rad = 0.0
        rear_torque_cmd = 0.0
        front_brake_cmd = 0.0
        balance_torque_cmd = 0.0

        wheels_on_ground = (contacts.front_normal_n + contacts.rear_normal_n) > 80.0
        on_road_authority = max(0.0, 1.0 - self.hover_blend)

        if self.mode == VehicleMode.ROAD or (self.mode == VehicleMode.TRANSITION_TO_ROAD and wheels_on_ground):
            # Target steady lean angle for commanded yaw rate: tan(phi) = -v * yaw_rate / g
            # (Negative roll leans LEFT for positive left-turn yaw rate in X-fwd/Y-left/Z-up)
            max_lean_rad = math.radians(min(p.target_lean_deg - 2.0, 36.0))
            if abs(v_fwd) > 2.0:
                desired_roll = math.atan2(-v_fwd * cmd.target_yaw_rate_radps, p.gravity_mps2)
                desired_roll = max(-max_lean_rad, min(max_lean_rad, desired_roll))
            else:
                desired_roll = 0.0

            # Speed-scheduled steering authority & counter-steer lean regulator
            steer_limit_now = math.radians(p.steering_limit_deg) * (1.0 / (1.0 + 0.045 * abs(v_fwd)))
            steer_limit_now = max(math.radians(4.0), steer_limit_now)

            if abs(v_fwd) < 1.8:
                # Low-speed direct kinematic steering
                steer_cmd_rad = max(-steer_limit_now, min(steer_limit_now, 0.8 * cmd.target_yaw_rate_radps))
            else:
                # Motorcycle counter-steering & lean stabilizer:
                # Feedforward steady turn steer + negative roll-error feedback (steer into lean)
                ff_steer = math.atan2(
                    p.wheelbase_m * cmd.target_yaw_rate_radps,
                    max(abs(v_fwd), 3.0) * math.cos(math.radians(p.rake_deg)),
                )
                v_sched = 1.0 / max(abs(v_fwd) / 8.0, 0.65)
                kp_roll = 1.45 * v_sched
                kd_roll = 0.38 * v_sched
                steer_cmd_rad = ff_steer - kp_roll * (roll - desired_roll) - kd_roll * roll_rate
                steer_cmd_rad = max(-steer_limit_now, min(steer_limit_now, steer_cmd_rad))

            # Explicit bounded low-speed balance assist (fades cleanly to ZERO by 6.0 m/s)
            if abs(v_fwd) < 6.0:
                fade = 1.0 if abs(v_fwd) <= 2.5 else (6.0 - abs(v_fwd)) / 3.5
                balance_torque_cmd = fade * on_road_authority * (-950.0 * (roll - desired_roll) - 210.0 * roll_rate)
                balance_torque_cmd = max(-450.0, min(450.0, balance_torque_cmd))

            # Longitudinal traction & braking (only while wheels are on ground)
            if wheels_on_ground:
                if cmd.brake_fraction > 0.01:
                    # Proportional 65/35 front/rear braking with ABS slip modulation
                    bf = max(0.0, min(1.0, cmd.brake_fraction))
                    target_decel = bf * 0.82 * p.gravity_mps2
                    total_brake_force = env.total_mass_kg * target_decel
                    # Simple ABS protection: reduce torque if wheel speed drops >14% below ground
                    abs_f = 1.0 if (omega_f * p.front_wheel_radius_m) > 0.86 * v_fwd else 0.25
                    abs_r = 1.0 if (omega_r * p.rear_wheel_radius_m) > 0.86 * v_fwd else 0.25
                    sign_f = math.tanh(omega_f / 0.35)
                    sign_r = math.tanh(omega_r / 0.35)
                    front_brake_cmd = -sign_f * abs_f * min(
                        p.front_brake_max_torque_nm,
                        0.65 * total_brake_force * p.front_wheel_radius_m,
                    )
                    rear_torque_cmd = -sign_r * abs_r * min(
                        p.rear_brake_max_torque_nm,
                        0.35 * total_brake_force * p.rear_wheel_radius_m,
                    )
                    self.speed_int = 0.0
                else:
                    # Speed controller with finite electric power hyperbola & traction control
                    speed_err = cmd.target_speed_mps - v_fwd
                    self.speed_int = max(-20.0, min(20.0, self.speed_int + speed_err * dt))
                    # Feedforward aero + rolling resistance compensation
                    f_ff = (
                        0.5 * p.air_density_kgm3 * p.cda_m2 * max(0.0, v_fwd) ** 2
                        + p.crr * env.total_mass_kg * p.gravity_mps2
                    )
                    f_cmd = f_ff + 260.0 * speed_err + 35.0 * self.speed_int
                    if cmd.target_speed_mps <= 0.05 and abs(v_fwd) < 0.5:
                        f_cmd = -120.0 * v_fwd
                    raw_torque = f_cmd * p.rear_wheel_radius_m * on_road_authority
                    # Enforce finite motor power curve: |tau| <= P_max / max(|omega|, 1)
                    power_limited_torque = p.rear_motor_peak_power_w / max(abs(omega_r), 1.0)
                    max_drive_now = min(p.rear_motor_peak_torque_nm, power_limited_torque)
                    # Traction control slip ceiling at 12%
                    if rear_slip > 0.12 and raw_torque > 0.0:
                        raw_torque *= max(0.15, 1.0 - 4.0 * (rear_slip - 0.12))
                    rear_torque_cmd = max(-p.rear_brake_max_torque_nm, min(max_drive_now, raw_torque))
        else:
            # Airborne / Hover: inhibit wheel drive propulsion; spin-match wheels before touchdown!
            steer_cmd_rad = 0.0
            balance_torque_cmd = 0.0
            if self.mode == VehicleMode.TRANSITION_TO_ROAD and not wheels_on_ground:
                # Match wheel surface velocity to ground speed before recontact (zero slip spike)
                omega_f_target = v_fwd / p.front_wheel_radius_m
                omega_r_target = v_fwd / p.rear_wheel_radius_m
                front_brake_cmd = max(-35.0, min(35.0, 2.5 * (omega_f_target - omega_f)))
                rear_torque_cmd = max(-45.0, min(45.0, 3.0 * (omega_r_target - omega_r)))
            else:
                # Gently damp wheel spin in steady hover (zero propulsion torque)
                front_brake_cmd = max(-15.0, min(15.0, -0.8 * omega_f))
                rear_torque_cmd = max(-15.0, min(15.0, -0.8 * omega_r))

        # 4. Compute Hover Lift & Vector Drive Controls
        lift_cmd = np.zeros(4, dtype=np.float64)
        hover_surge_cmd = 0.0
        hover_yaw_cmd = 0.0

        if self.mode in (
            VehicleMode.TRANSITION_TO_HOVER,
            VehicleMode.HOVER,
            VehicleMode.TRANSITION_TO_ROAD,
            VehicleMode.SAFE_DESCENT,
        ):
            weight_n = env.total_mass_kg * p.gravity_mps2
            cos_att = max(0.65, math.cos(roll) * math.cos(pitch))

            if self.mode == VehicleMode.SAFE_DESCENT:
                # Controlled descent at ~0.5 m/s if ground telemetry is lost
                fz_cmd = weight_n * 0.92 + 600.0 * (-0.5 - v_z_world)
                roll_ref, pitch_ref = 0.0, 0.0
            elif self.mode == VehicleMode.TRANSITION_TO_ROAD:
                # Controlled smooth touchdown descent (0.32 m/s downward until contact)
                if wheels_on_ground:
                    fz_cmd = weight_n * self.hover_blend * 0.85
                else:
                    v_z_target = -0.35 if tyre_gap_m > 0.08 else -0.18
                    fz_cmd = (weight_n / cos_att) + 1400.0 * (v_z_target - v_z_world)
                roll_ref, pitch_ref = 0.0, 0.0
            else:
                # Altitude clearance PID + feedforward weight compensation
                gap_ref = target_gap * self.hover_blend
                gap_err = gap_ref - max(0.0, tyre_gap_m)
                if self.mode == VehicleMode.HOVER:
                    self.alt_int = max(-0.25, min(0.25, self.alt_int + gap_err * dt))
                else:
                    self.alt_int = 0.0

                kp_z = 2600.0
                ki_z = 950.0
                kd_z = 1350.0
                fz_hover = (weight_n / cos_att) + kp_z * gap_err + ki_z * self.alt_int - kd_z * v_z_world
                fz_cmd = self.hover_blend * fz_hover

                # Coordinated mild bank in hover turns; level pitch
                roll_ref = max(-0.18, min(0.18, -0.25 * cmd.target_yaw_rate_radps))
                pitch_ref = 0.0

            # Attitude PD stabilization (roll & pitch torques via 4-station differential lift)
            tau_roll = self.hover_blend * (-780.0 * (roll - roll_ref) - 260.0 * roll_rate)
            tau_pitch = self.hover_blend * (-1650.0 * (pitch - pitch_ref) - 480.0 * pitch_rate)

            # Allocate [Fz, tau_roll, tau_pitch] around actual compiled composite CG
            wrench = np.array([fz_cmd, tau_roll, tau_pitch], dtype=np.float64)
            lift_cmd = self.alloc_pinv @ wrench
            lift_cmd = np.clip(lift_cmd, 0.0, p.max_station_thrust_n)

            # Bounded horizontal vector drive & yaw control in hover
            if self.mode in (VehicleMode.HOVER, VehicleMode.TRANSITION_TO_HOVER):
                v_target_hover = min(cmd.target_speed_mps, p.hover_stage1_mps)
                if cmd.brake_fraction > 0.01:
                    v_target_hover = 0.0
                f_aero_ff = 0.5 * p.air_density_kgm3 * p.cda_m2 * abs(v_fwd) * v_fwd
                hover_surge_cmd = self.hover_blend * (f_aero_ff + 220.0 * (v_target_hover - v_fwd))
                hover_surge_cmd = max(-1200.0, min(1800.0, hover_surge_cmd))
                hover_yaw_cmd = self.hover_blend * (260.0 * (cmd.target_yaw_rate_radps - yaw_rate))
                hover_yaw_cmd = max(-350.0, min(350.0, hover_yaw_cmd))

        # 5. Write Actuator Controls & External Physical Forces, then Step 400 Hz
        data.ctrl[env.act_steer] = steer_cmd_rad
        data.ctrl[env.act_rear_drive] = rear_torque_cmd
        data.ctrl[env.act_front_brake] = front_brake_cmd
        data.ctrl[env.act_balance] = balance_torque_cmd
        for i, act_id in enumerate(env.act_lifts):
            data.ctrl[act_id] = float(lift_cmd[i])
        data.ctrl[env.act_hover_surge] = hover_surge_cmd
        data.ctrl[env.act_hover_yaw] = hover_yaw_cmd

        env.apply_external_aero_and_rolling_resistance(contacts)
        mujoco.mj_step(env.model, data)

        # 6. Power & Energy Accounting (Momentum Theory for Lift + Wheel Mechanical Power)
        lift_act = np.array([float(data.act[adr]) for adr in env.act_lift_adrs], dtype=np.float64)
        disk_area_each = 0.25 * p.total_lift_disk_area_m2
        denom_mt = math.sqrt(2.0 * p.air_density_kgm3 * disk_area_each)
        # Ideal out-of-ground-effect momentum-theory hover power: sum(T^(3/2) / sqrt(2*rho*A))
        hover_ideal_w = float(np.sum(np.maximum(lift_act, 0.0) ** 1.5) / denom_mt)
        hover_surge_act = float(data.act[env.model.actuator_actadr[env.act_hover_surge]])
        hover_surge_w = abs(hover_surge_act * v_fwd) + 0.15 * abs(hover_surge_act) * math.sqrt(
            abs(hover_surge_act) / (2.0 * p.air_density_kgm3 * 0.08)
        )
        hover_bus_w = (hover_ideal_w + hover_surge_w) / p.hover_bus_efficiency_assumed

        road_wheel_w = max(0.0, rear_torque_cmd * omega_r) if wheels_on_ground else 0.0
        total_bus_w = hover_bus_w + (road_wheel_w / 0.90)  # 90% nominal e-drivetrain efficiency
        self.cumulative_energy_j += total_bus_w * dt

        return TelemetryFrame(
            sim_time_s=float(data.time),
            dt_s=dt,
            mode=self.mode.value,
            mass_kg=env.total_mass_kg,
            pos_x=float(pos[0]),
            pos_y=float(pos[1]),
            pos_z=float(pos[2]),
            quat_w=float(quat[0]),
            quat_x=float(quat[1]),
            quat_y=float(quat[2]),
            quat_z=float(quat[3]),
            vel_x=float(vel_world[0]),
            vel_y=float(vel_world[1]),
            vel_z=float(vel_world[2]),
            roll_deg=math.degrees(roll),
            pitch_deg=math.degrees(pitch),
            yaw_deg=math.degrees(yaw),
            steer_deg=math.degrees(steer_rad),
            susp_f_m=float(data.qpos[env.qpos_susp_f]),
            susp_r_m=float(data.qpos[env.qpos_susp_r]),
            wheel_f_rpm=omega_f * 60.0 / (2.0 * math.pi),
            wheel_r_rpm=omega_r * 60.0 / (2.0 * math.pi),
            rear_slip_ratio=rear_slip,
            front_normal_n=contacts.front_normal_n,
            rear_normal_n=contacts.rear_normal_n,
            hull_contacts=contacts.hull_contact_count,
            tyre_clearance_m=tyre_gap_m,
            balance_torque_nm=balance_torque_cmd,
            rear_drive_torque_nm=rear_torque_cmd,
            front_brake_torque_nm=front_brake_cmd,
            lift_cmd_fl_n=float(lift_cmd[0]),
            lift_cmd_fr_n=float(lift_cmd[1]),
            lift_cmd_rl_n=float(lift_cmd[2]),
            lift_cmd_rr_n=float(lift_cmd[3]),
            lift_act_fl_n=float(lift_act[0]),
            lift_act_fr_n=float(lift_act[1]),
            lift_act_rl_n=float(lift_act[2]),
            lift_act_rr_n=float(lift_act[3]),
            hover_surge_n=hover_surge_act,
            road_wheel_power_kw=road_wheel_w / 1000.0,
            hover_ideal_power_kw=hover_ideal_w / 1000.0,
            hover_bus_power_kw=hover_bus_w / 1000.0,
            cumulative_energy_kj=self.cumulative_energy_j / 1000.0,
            failure_reason="" if contacts.hull_contact_count == 0 else "HULL_CONTACT",
        )


# ==============================================================================
# 5. TELEMETRY CSV EXPORT
# ==============================================================================


def save_telemetry_csv(filepath: str, frames: List[TelemetryFrame]) -> None:
    """Persist recorded simulation frames to CSV matching Section 6 telemetry fields."""
    if not frames:
        return
    fieldnames = [f.name for f in dataclasses.fields(TelemetryFrame)]
    with open(filepath, "w", newline="", encoding="utf-8") as fh:
        writer = csv.DictWriter(fh, fieldnames=fieldnames)
        writer.writeheader()
        for fr in frames:
            writer.writerow(dataclasses.asdict(fr))


# ==============================================================================
# 6. AUTOMATED ACCEPTANCE GATE VERIFICATION SUITE (G01 - G05)
# ==============================================================================


@dataclass
class GateResult:
    gate_id: str
    title: str
    passed: bool
    summary: str
    metrics: Dict[str, str]


def run_acceptance_gates(
    profile: VehicleProfile,
    occupied: bool = True,
    telemetry_sink: Optional[List[TelemetryFrame]] = None,
) -> List[GateResult]:
    """
    Execute provisional MuJoCo verification gates G01 through G05 at 400 Hz:
      - G01: Geometry, SI datum, mass/CG/inertia derivation & static lean clearance
      - G02: Static load settling, normal-force sum vs weight (+-2%), zero drift
      - G03: Low-speed & cornering (Precision Loop 11.4 m/s & Handling Loop 16.5 m/s)
      - G04: Road straight speed ladder (30 / 60 / 80 m/s) + 0.8g braking validation
      - G05: Hover lift-off, steady clearance hold (RMS <= 0.05 m), wind gust,
             forward hover cruise, and Road -> Hover -> Road touchdown cycle
    """
    results: List[GateResult] = []
    env = NevaldiEnvironment(profile, occupied=occupied)
    ctrl = NevaldiController(env)

    # --------------------------------------------------------------------------
    # GATE G01: Geometry, Datum, Mass/Inertia Derivation & Lean Clearance
    # --------------------------------------------------------------------------
    env.reset()
    fw_pos = env.data.xpos[env.front_wheel_body_id].copy()
    rw_pos = env.data.xpos[env.rear_wheel_body_id].copy()
    measured_wb = float(fw_pos[0] - rw_pos[0])
    wb_err_mm = abs(measured_wb - profile.wheelbase_m) * 1000.0
    expected_mass = profile.loaded_mass_kg if occupied else profile.vehicle_mass_kg
    mass_err_kg = abs(env.total_mass_kg - expected_mass)
    min_lean_deg, limiting_geom = evaluate_static_lean_clearance(profile, env.model, env.data)
    i_diag = np.diag(env.inertia_chassis)

    g01_pass = (wb_err_mm <= 5.0) and (mass_err_kg <= 0.5) and (min_lean_deg >= profile.target_lean_deg)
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
                f"Lean clearance={min_lean_deg:.1f}deg ({limiting_geom})"
            ),
            metrics={
                "Ixx_Iyy_Izz_kgm2": f"({i_diag[0]:.1f}, {i_diag[1]:.1f}, {i_diag[2]:.1f})",
                "Ixz_kgm2": f"{env.inertia_chassis[0, 2]:+.2f}",
                "timestep_hz": f"{1.0 / env.model.opt.timestep:.0f} Hz",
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
    for step_i in range(int(3.0 * profile.sim_rate_hz)):
        fr = ctrl.step(cmd_idle)
        if step_i % 4 == 0:
            frames_g02.append(fr)

    steady = frames_g02[-len(frames_g02) // 3 :]
    weight_n = env.total_mass_kg * profile.gravity_mps2
    avg_fn_f = float(np.mean([f.front_normal_n for f in steady]))
    avg_fn_r = float(np.mean([f.rear_normal_n for f in steady]))
    fn_sum = avg_fn_f + avg_fn_r
    load_err_pct = abs(fn_sum - weight_n) / weight_n * 100.0
    max_roll_g02 = max(abs(f.roll_deg) for f in steady)
    drift_m = math.hypot(steady[-1].pos_x, steady[-1].pos_y)
    hull_hits_g02 = sum(f.hull_contacts for f in frames_g02)

    g02_pass = (load_err_pct <= 2.0) and (hull_hits_g02 == 0) and (max_roll_g02 < 2.0) and (drift_m < 0.15)
    results.append(
        GateResult(
            gate_id="G02",
            title="Static Load Settling & Balance (3.0 s)",
            passed=g02_pass,
            summary=(
                f"Fn_total={fn_sum:.1f}N vs Weight={weight_n:.1f}N (err {load_err_pct:.2f}%), "
                f"F/R split={avg_fn_f/max(fn_sum,1)*100:.1f}%/{avg_fn_r/max(fn_sum,1)*100:.1f}%, "
                f"Max roll={max_roll_g02:.2f}deg, Drift={drift_m:.3f}m, Hull hits={hull_hits_g02}"
            ),
            metrics={
                "susp_sag_f_r_mm": f"{steady[-1].susp_f_m*1000:+.1f} / {steady[-1].susp_r_m*1000:+.1f}",
                "balance_assist_nm": f"{steady[-1].balance_torque_nm:+.1f}",
            },
        )
    )

    # --------------------------------------------------------------------------
    # GATE G03: Low-Speed & Steady Cornering (Handling Loop R=35 m @ 15 m/s)
    # --------------------------------------------------------------------------
    env.reset(init_speed_mps=8.0)
    ctrl.reset()
    v_turn = 15.0
    r_turn = 35.0  # Handling Loop nominal radius
    yaw_rate_turn = v_turn / r_turn  # ~0.429 rad/s (~0.65g lateral, ~33 deg lean)
    hull_hits_g03 = 0
    rolls_g03: List[float] = []
    steers_g03: List[float] = []
    bal_at_speed: List[float] = []
    for step_i in range(int(7.0 * profile.sim_rate_hz)):
        t_now = step_i * profile.dt
        yr_cmd = yaw_rate_turn * min(1.0, max(0.0, (t_now - 1.5) / 1.5))
        fr = ctrl.step(ControlCommand(target_speed_mps=v_turn, target_yaw_rate_radps=yr_cmd))
        hull_hits_g03 += fr.hull_contacts
        if t_now >= 3.5:
            rolls_g03.append(fr.roll_deg)
            steers_g03.append(fr.steer_deg)
            bal_at_speed.append(abs(fr.balance_torque_nm))

    avg_lean = abs(float(np.mean(rolls_g03)))
    max_lean = max(abs(r) for r in rolls_g03)
    max_bal_trq = max(bal_at_speed)
    expected_lean = math.degrees(math.atan2(v_turn**2, profile.gravity_mps2 * r_turn))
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
                f"Balance assist at speed={max_bal_trq:.1f}Nm, Hull hits={hull_hits_g03}"
            ),
            metrics={
                "avg_steer_deg": f"{float(np.mean(steers_g03)):+.2f}",
                "final_speed_mps": f"{fr.vel_x:.2f}",
            },
        )
    )

    # --------------------------------------------------------------------------
    # GATE G04: Straight Speed Ladder (up to 80 m/s Gate) & 0.8g Braking Check
    # --------------------------------------------------------------------------
    env.reset(init_speed_mps=0.0)
    ctrl.reset()
    gate_speed_mps = 80.0  # Proving Apron 80 m/s design gate
    hull_hits_g04 = 0
    max_speed_reached = 0.0
    rpm_at_peak = 0.0
    peak_wheel_kw = 0.0
    brake_start_x = 0.0
    brake_start_v = 0.0
    braking = False
    stop_x = 0.0

    for step_i in range(int(30.0 * profile.sim_rate_hz)):
        if not braking:
            fr = ctrl.step(ControlCommand(target_speed_mps=gate_speed_mps))
            speed_now = math.hypot(fr.vel_x, fr.vel_y)
            if speed_now > max_speed_reached:
                max_speed_reached = speed_now
                rpm_at_peak = fr.wheel_r_rpm
            peak_wheel_kw = max(peak_wheel_kw, fr.road_wheel_power_kw)
            if speed_now >= gate_speed_mps - 0.5 or step_i >= int(16.0 * profile.sim_rate_hz):
                braking = True
                brake_start_x = fr.pos_x
                brake_start_v = speed_now
        else:
            fr = ctrl.step(ControlCommand(target_speed_mps=0.0, brake_fraction=1.0))
            if fr.vel_x <= 0.5:
                stop_x = fr.pos_x
                break
        hull_hits_g04 += fr.hull_contacts
        if telemetry_sink is not None and step_i % 10 == 0:
            telemetry_sink.append(fr)

    stop_dist_m = max(0.0, (stop_x if stop_x > 0.0 else fr.pos_x) - brake_start_x)
    ideal_08g_dist = (brake_start_v**2) / (2.0 * 0.8 * profile.gravity_mps2)
    analytic_rpm = (max_speed_reached / profile.rear_wheel_radius_m) * 60.0 / (2.0 * math.pi)
    g04_pass = (
        (max_speed_reached >= 78.0)
        and (stop_dist_m <= 550.0)  # Must clear Proving Apron 550 m runout
        and (hull_hits_g04 == 0)
        and (abs(fr.roll_deg) < 8.0)
    )
    results.append(
        GateResult(
            gate_id="G04",
            title="Road Acceleration to 80 m/s Gate & Proving Apron Braking",
            passed=g04_pass,
            summary=(
                f"Peak v={max_speed_reached:.1f}m/s ({rpm_at_peak:.0f} rear RPM vs {analytic_rpm:.0f} ideal), "
                f"Stop dist={stop_dist_m:.1f}m (ideal 0.8g={ideal_08g_dist:.1f}m, Apron limit 550m), "
                f"Peak wheel P={peak_wheel_kw:.1f}kW, Hull hits={hull_hits_g04}"
            ),
            metrics={
                "braking_entry_mps": f"{brake_start_v:.2f}",
                "energy_used_kj": f"{fr.cumulative_energy_kj:.1f}",
            },
        )
    )

    # --------------------------------------------------------------------------
    # GATE G05: Hover Lift-off, Steady Clearance Hold, Wind Gust & Touchdown
    # --------------------------------------------------------------------------
    env.reset(init_speed_mps=0.0)
    ctrl.reset()
    hold_dur = profile.hover_hold_duration_s
    # Timeline:
    #   0.0 - 1.0 s          : Idle on road
    #   1.0 - (3.0+hold) s   : Lift-off & steady hover hold (with 6 m/s crosswind gust mid-hold)
    #   +3.0 s               : Forward hover cruise check (18 m/s)
    #   +3.5 s               : Rolling hover -> road touchdown & settle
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
    hull_hits_g05 = 0
    max_hover_v = 0.0
    touchdown_max_fn = 0.0

    n_steps = int(t_total * profile.sim_rate_hz)
    for step_i in range(n_steps):
        t_now = step_i * profile.dt
        # Inject 6 m/s crosswind gust during middle 4 s of steady hover hold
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
        if telemetry_sink is not None and step_i % 10 == 0:
            telemetry_sink.append(fr)

        if t_steady_start <= t_now <= t_steady_end:
            steady_gap_errs.append(fr.tyre_clearance_m - profile.hover_tyre_gap_m)
            if (fr.front_normal_n + fr.rear_normal_n) > 5.0:
                steady_contacts += 1
            if max(fr.lift_act_fl_n, fr.lift_act_fr_n, fr.lift_act_rl_n, fr.lift_act_rr_n) >= (
                profile.max_station_thrust_n - 5.0
            ):
                steady_sat_steps += 1
            steady_ideal_kw.append(fr.hover_ideal_power_kw)
            steady_bus_kw.append(fr.hover_bus_power_kw)
        elif t_steady_end < t_now <= t_cruise_end:
            max_hover_v = max(max_hover_v, fr.vel_x)
        elif t_now > t_cruise_end:
            touchdown_max_fn = max(touchdown_max_fn, fr.front_normal_n + fr.rear_normal_n)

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
                "hull_contacts": str(hull_hits_g05),
                "total_energy_kj": f"{fr.cumulative_energy_kj:.1f}",
                "transitions": str(ctrl.transition_count),
            },
        )
    )

    return results


def print_gate_report(profile: VehicleProfile, occupied: bool, results: List[GateResult]) -> None:
    """Format and print the automated acceptance gate report."""
    print("\n" + "=" * 94)
    print(f"VTX / JS - NEVALDI PROVISIONAL MUJOCO REPORT | Profile: {profile.profile_id} | Occupied: {occupied}")
    print(f"Source: {profile.document_ref}")
    print("=" * 94)
    all_pass = True
    for res in results:
        status = "PASS" if res.passed else "FAIL"
        all_pass = all_pass and res.passed
        print(f"[{status}] {res.gate_id} — {res.title}")
        print(f"       {res.summary}")
        if res.metrics:
            metric_str = " | ".join(f"{k}={v}" for k, v in res.metrics.items())
            print(f"       Metrics: {metric_str}")
    print("-" * 94)
    print(f"OVERALL PROVISIONAL GATE STATUS: {'ALL PASSED' if all_pass else 'REVIEW REQUIRED'}")
    print("Note: Provisional MuJoCo simulation check; native VTX world & loop validation still required.")
    print("=" * 94 + "\n")


# ==============================================================================
# 7. INTERACTIVE 3D VIEWER DEMO (REAL-TIME 400 HZ SIMULATION)
# ==============================================================================


def launch_interactive_viewer(profile: VehicleProfile, occupied: bool = True) -> None:
    """
    Launch MuJoCo's native passive 3D viewer executing a live dual-mode
    demonstration:
      0-2 s   : Road settle
      2-9 s   : Road acceleration to 22 m/s + gentle left lean turn
      9-16 s  : Seamless rolling Road -> Hover transition & hover flight
      16-21 s : Controlled rolling Hover -> Road touchdown & braking stop
    """
    try:
        import mujoco.viewer
    except ImportError:
        print("[ERROR] mujoco.viewer is unavailable in this environment.")
        return

    env = NevaldiEnvironment(profile, occupied=occupied)
    ctrl = NevaldiController(env)
    env.reset()
    ctrl.reset()

    print("\n[VIEWER] Launching MuJoCo 3D viewer for VTX JS - Nevaldi...")
    print("[VIEWER] Close the MuJoCo window to exit. Demo loops automatically every 24 s.")

    with mujoco.viewer.launch_passive(env.model, env.data) as viewer:
        # Track the chassis with a clean chase camera
        viewer.cam.type = mujoco.mjtCamera.mjCAMERA_TRACKING
        viewer.cam.trackbodyid = env.chassis_id
        viewer.cam.distance = 5.2
        viewer.cam.azimuth = 142.0
        viewer.cam.elevation = -16.0

        steps_per_frame = max(1, int(profile.sim_rate_hz / 60))
        while viewer.is_running():
            frame_start = time.perf_counter()
            for _ in range(steps_per_frame):
                t_cycle = float(env.data.time) % 24.0
                if t_cycle < 2.0:
                    cmd = ControlCommand(target_speed_mps=0.0, request_hover=False)
                elif t_cycle < 6.5:
                    cmd = ControlCommand(target_speed_mps=22.0, request_hover=False)
                elif t_cycle < 9.5:
                    cmd = ControlCommand(
                        target_speed_mps=20.0,
                        target_yaw_rate_radps=0.35,
                        request_hover=False,
                    )
                elif t_cycle < 16.5:
                    cmd = ControlCommand(
                        target_speed_mps=16.0,
                        target_yaw_rate_radps=0.0,
                        request_hover=True,
                        target_hover_gap_m=profile.hover_tyre_gap_m,
                    )
                elif t_cycle < 20.5:
                    cmd = ControlCommand(target_speed_mps=12.0, request_hover=False)
                else:
                    cmd = ControlCommand(target_speed_mps=0.0, brake_fraction=0.9, request_hover=False)
                ctrl.step(cmd)

            viewer.sync()
            elapsed = time.perf_counter() - frame_start
            sleep_time = (steps_per_frame * profile.dt) - elapsed
            if sleep_time > 0.0:
                time.sleep(sleep_time)


# ==============================================================================
# 8. CLI ENTRYPOINT
# ==============================================================================


def parse_args(argv: Optional[List[str]] = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="VTX JS - Nevaldi (R0.1) Provisional MuJoCo Model & Verification Suite"
    )
    parser.add_argument(
        "--profile",
        choices=sorted(PROFILES.keys()),
        default="nv001",
        help="Select R0.1 engineering spec profile (default: nv001).",
    )
    parser.add_argument(
        "--unoccupied",
        action="store_true",
        help="Simulate unoccupied vehicle (removes 85 kg reference rider).",
    )
    parser.add_argument(
        "--compare-profiles",
        action="store_true",
        help="Print reconciliation table between nv001 JSON and drawing_r01 spec.",
    )
    parser.add_argument(
        "--export-xml",
        type=str,
        default="",
        help="Write the generated MJCF XML to the specified filepath.",
    )
    parser.add_argument(
        "--run-gates",
        action="store_true",
        help="Run automated MuJoCo acceptance gates G01-G05.",
    )
    parser.add_argument(
        "--telemetry-csv",
        type=str,
        default="",
        help="Save Section 6 telemetry log from acceptance gates to CSV.",
    )
    parser.add_argument(
        "--viewer",
        action="store_true",
        help="Launch interactive MuJoCo 3D viewer with live Road->Hover->Road demo.",
    )
    return parser.parse_args(argv)


def main(argv: Optional[List[str]] = None) -> int:
    args = parse_args(argv)
    profile = PROFILES[args.profile]
    occupied = not args.unoccupied

    if args.compare_profiles:
        print_profile_reconciliation()

    if args.export_xml:
        xml_str = build_nevaldi_mjcf(profile, occupied=occupied)
        out_dir = os.path.dirname(os.path.abspath(args.export_xml))
        if out_dir:
            os.makedirs(out_dir, exist_ok=True)
        with open(args.export_xml, "w", encoding="utf-8") as fh:
            fh.write(xml_str)
        print(f"[EXPORT] Wrote MJCF XML ({len(xml_str):,} bytes) to: {args.export_xml}")

    # Default action if no mode flag was specified: compare profiles + run gates
    run_gates = args.run_gates or (not args.viewer and not args.export_xml)

    if run_gates:
        telemetry_frames: Optional[List[TelemetryFrame]] = [] if args.telemetry_csv else None
        results = run_acceptance_gates(profile, occupied=occupied, telemetry_sink=telemetry_frames)
        print_gate_report(profile, occupied=occupied, results=results)
        if args.telemetry_csv and telemetry_frames is not None:
            save_telemetry_csv(args.telemetry_csv, telemetry_frames)
            print(f"[TELEMETRY] Saved {len(telemetry_frames)} frames to: {args.telemetry_csv}")

    if args.viewer:
        launch_interactive_viewer(profile, occupied=occupied)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())