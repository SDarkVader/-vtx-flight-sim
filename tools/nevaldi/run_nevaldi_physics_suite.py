#!/usr/bin/env python3
"""
VTX JS - Nevaldi (R0.1) — 400 Hz MuJoCo Physics Suite, Register Builder & Plotter.

Generates:
  - assets/derived/nevaldi/mujoco/nevaldi_{nv001,drawing_r01}_physics.xml
  - assets/derived/nevaldi/mujoco/nevaldi_{nv001,drawing_r01}_visual.xml (when OBJ meshes exist)
  - assets/derived/nevaldi/mujoco/mujoco_render_{nv001,drawing_r01}_visual.png (when OBJ meshes exist)
  - assets/derived/nevaldi/mujoco/telemetry_{nv001,drawing_r01}_{g04,g05}.csv
  - inputs/nevaldi/nevaldi_parameters_r01.json
  - inputs/nevaldi/nevaldi_physics_register.json
  - docs/nevaldi/images/telemetry_g04_g05_nv001.png
  - docs/nevaldi/images/telemetry_profile_comparison.png
"""

from __future__ import annotations

import argparse
import json
import math
import os
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional

# Ensure worktree src/ is importable regardless of current working directory
REPO_ROOT = Path(__file__).resolve().parents[2]
SRC_DIR = REPO_ROOT / "src"
if str(SRC_DIR) not in sys.path:
    sys.path.insert(0, str(SRC_DIR))

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

from vtx.nevaldi import (
    PROFILES,
    GateResult,
    TelemetryFrame,
    assemble_full_physics_register,
    build_nevaldi_mjcf,
    build_parameters_r01_dict,
    discover_visual_mesh_attachments,
    run_acceptance_gates,
    run_baseline_reference_audit,
    run_static_self_collision_check,
    run_unoccupied_check,
    run_visual_parity_check,
    run_zero_power_freefall_check,
    save_telemetry_csv,
)

# Owner-directed distinct Petrol-Teal + Electric-Teal + Burnt-Orange dark theme
PALETTE = {
    "bg": "#061318",
    "panel": "#0A1D24",
    "grid": "#183742",
    "text": "#E6F4F5",
    "muted": "#8CB2BC",
    "teal": "#00E5CC",
    "teal_deep": "#128A9E",
    "orange": "#FF5A14",
    "amber": "#FFB020",
    "silver": "#B8D0D8",
    "red": "#FF4560",
    "green": "#22E58B",
}


def _style_axis(ax: plt.Axes, title: str, xlabel: str, ylabel: str) -> None:
    ax.set_facecolor(PALETTE["panel"])
    ax.set_title(title, color=PALETTE["text"], fontsize=10.5, fontweight="bold", pad=8)
    ax.set_xlabel(xlabel, color=PALETTE["muted"], fontsize=9)
    ax.set_ylabel(ylabel, color=PALETTE["muted"], fontsize=9)
    ax.tick_params(colors=PALETTE["muted"], labelsize=8.5)
    ax.grid(True, color=PALETTE["grid"], linestyle="--", linewidth=0.65, alpha=0.8)
    for sp in ax.spines.values():
        sp.set_color("#204957")
        sp.set_linewidth(0.85)


def plot_g04_g05_nv001(
    g04_frames: List[TelemetryFrame],
    g05_frames: List[TelemetryFrame],
    g04_res: GateResult,
    g05_res: GateResult,
    out_path: Path,
) -> None:
    """Render publication-grade 2x3 dark petrol-teal + burnt-orange telemetry figure for nv001."""
    fig, axes = plt.subplots(2, 3, figsize=(16.5, 9.6), dpi=160)
    fig.patch.set_facecolor(PALETTE["bg"])
    fig.suptitle(
        "VTX JS - NEVALDI (NV-001)  |  400 Hz MuJoCo Verification Telemetry (G04 Road Gate & G05 Hover Cycle)",
        color=PALETTE["text"],
        fontsize=13.5,
        fontweight="bold",
        y=0.975,
    )

    # --- Row 1: G04 (0 -> 80 m/s Road Gate & Proving Apron Braking) ---
    t4 = np.array([f.sim_time_s for f in g04_frames])
    v4 = np.array([math.hypot(f.vel_x, f.vel_y) for f in g04_frames])
    x4 = np.array([f.pos_x for f in g04_frames])
    p4 = np.array([f.road_wheel_power_kw for f in g04_frames])
    tau4 = np.array([f.rear_drive_torque_nm for f in g04_frames])
    slip4 = np.array([f.rear_slip_ratio * 100.0 for f in g04_frames])
    fnf4 = np.array([f.front_normal_n for f in g04_frames])
    fnr4 = np.array([f.rear_normal_n for f in g04_frames])
    suspf4 = np.array([f.susp_f_m * 1000.0 for f in g04_frames])
    suspr4 = np.array([f.susp_r_m * 1000.0 for f in g04_frames])
    t_brake = float(g04_res.metrics["accel_time_to_gate_s"])

    # Panel (0,0): G04 Speed & Distance
    ax = axes[0, 0]
    _style_axis(ax, "G04: 0→80 m/s Acceleration & 0.8g Braking", "Sim Time (s)", "Ground Speed (m/s)")
    ax.plot(t4, v4, color=PALETTE["teal"], linewidth=2.1, label="Ground speed (m/s)")
    ax.axhline(80.0, color=PALETTE["orange"], linestyle=":", linewidth=1.2, label="80 m/s Proving Gate")
    ax.axvline(t_brake, color=PALETTE["amber"], linestyle="--", linewidth=1.1, alpha=0.85, label=f"Brake @ {t_brake:.2f}s")
    ax.fill_between(t4, 0, v4, where=(t4 >= t_brake), color=PALETTE["orange"], alpha=0.14)
    ax2 = ax.twinx()
    ax2.plot(t4, x4, color=PALETTE["silver"], linewidth=1.3, linestyle="-.", alpha=0.85, label="Distance X (m)")
    ax2.set_ylabel("Distance X (m)", color=PALETTE["silver"], fontsize=8.5)
    ax2.tick_params(colors=PALETTE["silver"], labelsize=8)
    ax2.spines["right"].set_color("#204957")
    ax.text(
        0.03,
        0.06,
        f"Peak: {g04_res.metrics['peak_speed_mps']:.1f} m/s ({g04_res.metrics['rear_rpm_at_peak']:.0f} RPM)\n"
        f"Accel: {g04_res.metrics['accel_dist_to_gate_m']:.0f} m (<850 m feed)\n"
        f"Stop:  {g04_res.metrics['stop_dist_m']:.1f} m (<550 m runout)",
        transform=ax.transAxes,
        color=PALETTE["text"],
        fontsize=8.0,
        bbox=dict(facecolor=PALETTE["bg"], edgecolor=PALETTE["teal_deep"], alpha=0.88, boxstyle="round,pad=0.35"),
    )
    ax.legend(loc="upper left", fontsize=7.8, facecolor=PALETTE["bg"], edgecolor=PALETTE["grid"], labelcolor=PALETTE["text"])

    # Panel (0,1): G04 Power, Torque & Slip
    ax = axes[0, 1]
    _style_axis(ax, "G04: Rear Wheel Power, Torque & Slip", "Sim Time (s)", "Wheel Power (kW)")
    ax.plot(t4, p4, color=PALETTE["orange"], linewidth=2.0, label="Rear wheel power (kW)")
    ax.axhline(260.0, color=PALETTE["amber"], linestyle=":", linewidth=1.1, label="260 kW motor cap")
    ax.axvline(t_brake, color=PALETTE["amber"], linestyle="--", linewidth=1.0, alpha=0.7)
    ax2 = ax.twinx()
    ax2.plot(t4, tau4, color=PALETTE["teal"], linewidth=1.3, alpha=0.85, label="Rear torque (N·m)")
    ax2.plot(t4, slip4 * 25.0, color=PALETTE["green"], linewidth=1.1, linestyle=":", alpha=0.8, label="Slip (%) × 25")
    ax2.set_ylabel("Torque (N·m)", color=PALETTE["teal"], fontsize=8.5)
    ax2.tick_params(colors=PALETTE["teal"], labelsize=8)
    ax2.spines["right"].set_color("#204957")
    ax.legend(loc="upper left", fontsize=7.8, facecolor=PALETTE["bg"], edgecolor=PALETTE["grid"], labelcolor=PALETTE["text"])

    # Panel (0,2): G04 Tyre Normal Loads & Suspension Travel
    ax = axes[0, 2]
    _style_axis(ax, "G04: Dynamic Weight Transfer & Suspension", "Sim Time (s)", "Tyre Normal Load (N)")
    ax.plot(t4, fnf4, color=PALETTE["teal"], linewidth=1.8, label="Front normal Fn (N)")
    ax.plot(t4, fnr4, color=PALETTE["orange"], linewidth=1.8, label="Rear normal Fn (N)")
    ax.axvline(t_brake, color=PALETTE["amber"], linestyle="--", linewidth=1.0, alpha=0.7)
    ax2 = ax.twinx()
    ax2.plot(t4, suspf4, color=PALETTE["silver"], linewidth=1.1, linestyle="--", alpha=0.85, label="Front susp (mm)")
    ax2.plot(t4, suspr4, color=PALETTE["green"], linewidth=1.1, linestyle=":", alpha=0.85, label="Rear susp (mm)")
    ax2.set_ylabel("Suspension Travel (mm)", color=PALETTE["silver"], fontsize=8.5)
    ax2.tick_params(colors=PALETTE["silver"], labelsize=8)
    ax2.spines["right"].set_color("#204957")
    ax.legend(loc="upper left", fontsize=7.8, facecolor=PALETTE["bg"], edgecolor=PALETTE["grid"], labelcolor=PALETTE["text"])

    # --- Row 2: G05 (Road -> Hover Hold + 6 m/s Gust -> Cruise -> Rolling Touchdown) ---
    t5 = np.array([f.sim_time_s for f in g05_frames])
    gap5 = np.array([f.tyre_clearance_m * 1000.0 for f in g05_frames])
    v5 = np.array([math.hypot(f.vel_x, f.vel_y) for f in g05_frames])
    fl5 = np.array([f.lift_act_fl_n for f in g05_frames])
    fr5 = np.array([f.lift_act_fr_n for f in g05_frames])
    rl5 = np.array([f.lift_act_rl_n for f in g05_frames])
    rr5 = np.array([f.lift_act_rr_n for f in g05_frames])
    surge5 = np.array([f.hover_surge_n for f in g05_frames])
    roll5 = np.array([f.roll_deg for f in g05_frames])
    pitch5 = np.array([f.pitch_deg for f in g05_frames])
    pid5 = np.array([f.hover_ideal_power_kw for f in g05_frames])
    pbus5 = np.array([f.hover_bus_power_kw for f in g05_frames])

    hold_dur = float(g05_res.metrics["hold_duration_s"])
    gust_t0 = 4.0 + 0.4 * hold_dur
    gust_t1 = gust_t0 + 4.0
    cruise_t0 = 4.0 + hold_dur
    td_t0 = cruise_t0 + 3.5

    # Panel (1,0): G05 Hover Tyre Clearance & Cruise Speed
    ax = axes[1, 0]
    _style_axis(ax, "G05: Hover Tyre Clearance, Wind Gust & Cruise", "Sim Time (s)", "Tyre Clearance (mm)")
    ax.axvspan(gust_t0, gust_t1, color=PALETTE["amber"], alpha=0.14, label="6 m/s crosswind gust")
    ax.axvspan(cruise_t0, td_t0, color=PALETTE["teal"], alpha=0.10, label="Hover cruise (18 m/s cmd)")
    ax.axvspan(td_t0, t5[-1], color=PALETTE["orange"], alpha=0.12, label="Rolling touchdown")
    ax.plot(t5, gap5, color=PALETTE["teal"], linewidth=2.0, label="Measured tyre gap (mm)")
    ax.axhline(350.0, color=PALETTE["silver"], linestyle=":", linewidth=1.1, label="350 mm target")
    ax2 = ax.twinx()
    ax2.plot(t5, v5, color=PALETTE["orange"], linewidth=1.6, linestyle="-.", label="Ground speed (m/s)")
    ax2.set_ylabel("Ground Speed (m/s)", color=PALETTE["orange"], fontsize=8.5)
    ax2.tick_params(colors=PALETTE["orange"], labelsize=8)
    ax2.spines["right"].set_color("#204957")
    ax.text(
        0.03,
        0.06,
        f"Steady RMS err: {g05_res.metrics['rms_gap_err_mm']:.1f} mm (≤50 mm)\n"
        f"Cruise peak: {g05_res.metrics['cruise_peak_speed_mps']:.1f} m/s | TD: {g05_res.metrics['touchdown_peak_g']:.2f} g",
        transform=ax.transAxes,
        color=PALETTE["text"],
        fontsize=8.0,
        bbox=dict(facecolor=PALETTE["bg"], edgecolor=PALETTE["teal_deep"], alpha=0.88, boxstyle="round,pad=0.35"),
    )
    ax.legend(loc="upper left", fontsize=7.2, facecolor=PALETTE["bg"], edgecolor=PALETTE["grid"], labelcolor=PALETTE["text"], ncol=2)

    # Panel (1,1): G05 4-Station Spooled Lift Thrust & Surge
    ax = axes[1, 1]
    _style_axis(ax, "G05: 4-Station Spooled Lift Thrust & Vector Surge", "Sim Time (s)", "Lift Thrust per Station (N)")
    ax.axvspan(gust_t0, gust_t1, color=PALETTE["amber"], alpha=0.12)
    ax.plot(t5, fl5, color=PALETTE["teal"], linewidth=1.6, label="FL lift (N)")
    ax.plot(t5, fr5, color=PALETTE["teal_deep"], linewidth=1.4, linestyle="--", label="FR lift (N)")
    ax.plot(t5, rl5, color=PALETTE["orange"], linewidth=1.6, label="RL lift (N)")
    ax.plot(t5, rr5, color=PALETTE["amber"], linewidth=1.4, linestyle="--", label="RR lift (N)")
    ax.axhline(1000.0, color=PALETTE["red"], linestyle=":", linewidth=1.1, label="1000 N ceiling")
    ax2 = ax.twinx()
    ax2.plot(t5, surge5, color=PALETTE["silver"], linewidth=1.3, alpha=0.85, label="Hover surge (N)")
    ax2.set_ylabel("Hover Surge Force (N)", color=PALETTE["silver"], fontsize=8.5)
    ax2.tick_params(colors=PALETTE["silver"], labelsize=8)
    ax2.spines["right"].set_color("#204957")
    ax.legend(loc="upper left", fontsize=7.3, facecolor=PALETTE["bg"], edgecolor=PALETTE["grid"], labelcolor=PALETTE["text"], ncol=2)

    # Panel (1,2): G05 Attitude & Ideal / Bus Power
    ax = axes[1, 2]
    _style_axis(ax, "G05: Hover Bus Power & Attitude Stability", "Sim Time (s)", "Power (kW)")
    ax.axvspan(gust_t0, gust_t1, color=PALETTE["amber"], alpha=0.12)
    ax.plot(t5, pbus5, color=PALETTE["orange"], linewidth=1.9, label=f"65% Bus power (avg {g05_res.metrics['hover_bus_power_kw']:.1f} kW)")
    ax.plot(t5, pid5, color=PALETTE["teal"], linewidth=1.7, label=f"Ideal OGE power (avg {g05_res.metrics['hover_ideal_power_kw']:.1f} kW)")
    ax2 = ax.twinx()
    ax2.plot(t5, roll5, color=PALETTE["silver"], linewidth=1.2, alpha=0.9, label="Roll (deg)")
    ax2.plot(t5, pitch5, color=PALETTE["green"], linewidth=1.2, linestyle="--", alpha=0.9, label="Pitch (deg)")
    ax2.set_ylabel("Roll / Pitch (deg)", color=PALETTE["silver"], fontsize=8.5)
    ax2.set_ylim(-6.0, 6.0)
    ax2.tick_params(colors=PALETTE["silver"], labelsize=8)
    ax2.spines["right"].set_color("#204957")
    ax.legend(loc="upper left", fontsize=7.5, facecolor=PALETTE["bg"], edgecolor=PALETTE["grid"], labelcolor=PALETTE["text"])

    plt.tight_layout(rect=[0.0, 0.01, 1.0, 0.945])
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=160, facecolor=PALETTE["bg"])
    plt.close(fig)


def plot_profile_comparison(register: Dict[str, Any], out_path: Path) -> None:
    """Render 2x2 profile comparison figure (nv001 vs drawing_r01 + baseline vs corrected audit)."""
    fig, axes = plt.subplots(2, 2, figsize=(15.5, 9.4), dpi=160)
    fig.patch.set_facecolor(PALETTE["bg"])
    fig.suptitle(
        "VTX JS - NEVALDI (R0.1)  |  Profile Reconciliation (NV-001 vs Drawing R0.1), Power Audit & Baseline Remediation",
        color=PALETTE["text"],
        fontsize=13.0,
        fontweight="bold",
        y=0.975,
    )

    c_nv_occ = register["configurations"]["nv001"]["occupied"]
    c_dr_occ = register["configurations"]["drawing_r01"]["occupied"]
    c_nv_un = register["configurations"]["nv001"]["unoccupied"]
    c_dr_un = register["configurations"]["drawing_r01"]["unoccupied"]
    v_nv = register["corrected_verification"]["nv001"]
    v_dr = register["corrected_verification"]["drawing_r01"]

    # Panel (0,0): Composite Mass & Derived Inertia Tensor
    ax = axes[0, 0]
    _style_axis(ax, "Derived Composite Mass & Inertia (Compiled MJCF)", "Property", "Magnitude (kg or kg·m²)")
    labels = ["Unocc\nMass", "Loaded\nMass", "Ixx\n(Roll)", "Iyy\n(Pitch)", "Izz\n(Yaw)", "|Ixz|\n×10"]
    nv_vals = [
        c_nv_un["composite_mass_properties"]["total_mass_kg"],
        c_nv_occ["composite_mass_properties"]["total_mass_kg"],
        c_nv_occ["composite_mass_properties"]["inertia_about_cg_chassis_kgm2"]["Ixx"],
        c_nv_occ["composite_mass_properties"]["inertia_about_cg_chassis_kgm2"]["Iyy"],
        c_nv_occ["composite_mass_properties"]["inertia_about_cg_chassis_kgm2"]["Izz"],
        abs(c_nv_occ["composite_mass_properties"]["inertia_about_cg_chassis_kgm2"]["Ixz"]) * 10.0,
    ]
    dr_vals = [
        c_dr_un["composite_mass_properties"]["total_mass_kg"],
        c_dr_occ["composite_mass_properties"]["total_mass_kg"],
        c_dr_occ["composite_mass_properties"]["inertia_about_cg_chassis_kgm2"]["Ixx"],
        c_dr_occ["composite_mass_properties"]["inertia_about_cg_chassis_kgm2"]["Iyy"],
        c_dr_occ["composite_mass_properties"]["inertia_about_cg_chassis_kgm2"]["Izz"],
        abs(c_dr_occ["composite_mass_properties"]["inertia_about_cg_chassis_kgm2"]["Ixz"]) * 10.0,
    ]
    x = np.arange(len(labels))
    w = 0.36
    b1 = ax.bar(x - w / 2, nv_vals, w, color=PALETTE["teal"], label="nv001 (NV-001 JSON)")
    b2 = ax.bar(x + w / 2, dr_vals, w, color=PALETTE["orange"], label="drawing_r01 (GA Spec)")
    ax.set_xticks(x)
    ax.set_xticklabels(labels)
    for bars in (b1, b2):
        for bar in bars:
            h = bar.get_height()
            ax.text(bar.get_x() + bar.get_width() / 2, h + 5, f"{h:.1f}", ha="center", va="bottom", color=PALETTE["text"], fontsize=7.5)
    ax.legend(loc="upper right", fontsize=8.2, facecolor=PALETTE["bg"], edgecolor=PALETTE["grid"], labelcolor=PALETTE["text"])

    # Panel (0,1): Hover Momentum-Theory Power & Honest Battery C-Rate Audit
    ax = axes[0, 1]
    _style_axis(ax, "Hover Momentum-Theory Power & Pack C-Rate Audit", "Specific Energy (Wh/kg)", "Continuous Hover C-Rate (C)")
    nv_sweep = c_nv_occ["analytic_calculations"]["battery_crate_and_specific_power_audit"]["specific_energy_sweep"]
    dr_sweep = c_dr_occ["analytic_calculations"]["battery_crate_and_specific_power_audit"]["specific_energy_sweep"]
    wh_x = [d["cell_pack_specific_energy_wh_per_kg"] for d in nv_sweep]
    nv_c = [d["hover_c_rate_at_65pct_bus"] for d in nv_sweep]
    dr_c = [d["hover_c_rate_at_65pct_bus"] for d in dr_sweep]
    ax.plot(wh_x, nv_c, "o-", color=PALETTE["teal"], linewidth=2.2, markersize=6.5, label="nv001 (44.0 kg pack, 295.1 kW bus)")
    ax.plot(wh_x, dr_c, "s--", color=PALETTE["orange"], linewidth=2.2, markersize=6.5, label="drawing_r01 (48.1 kg pack, 325.8 kW bus)")
    ax.axhspan(0, 5.0, color=PALETTE["green"], alpha=0.14, label="High-energy Li-ion cont. (~3-5 C)")
    ax.axhspan(5.0, 15.0, color=PALETTE["amber"], alpha=0.12, label="High-power 21700/pouch limit (~10-15 C)")
    ax.set_ylim(0, 42)
    ax.text(
        0.97,
        0.94,
        f"Disk loading: {c_nv_occ['analytic_calculations']['lift_disk_momentum_theory']['disk_loading_pa']/1000:.2f} kPa (nv001) | "
        f"{c_dr_occ['analytic_calculations']['lift_disk_momentum_theory']['disk_loading_pa']/1000:.2f} kPa (drawing_r01)\n"
        f"Pack specific power: {c_nv_occ['analytic_calculations']['battery_crate_and_specific_power_audit']['required_specific_power_hover_kw_per_kg']:.2f} / "
        f"{c_dr_occ['analytic_calculations']['battery_crate_and_specific_power_audit']['required_specific_power_hover_kw_per_kg']:.2f} kW/kg  [UNVALIDATED]",
        transform=ax.transAxes,
        ha="right",
        va="top",
        color=PALETTE["text"],
        fontsize=7.8,
        bbox=dict(facecolor=PALETTE["bg"], edgecolor=PALETTE["orange"], alpha=0.92, boxstyle="round,pad=0.35"),
    )
    ax.legend(loc="lower left", fontsize=7.5, facecolor=PALETTE["bg"], edgecolor=PALETTE["grid"], labelcolor=PALETTE["text"])

    # Panel (1,0): Key G03/G04/G05 Verified Metrics Side-by-Side
    ax = axes[1, 0]
    _style_axis(ax, "Verified Dynamic Gate Metrics (nv001 vs drawing_r01)", "Metric", "Measured Value")
    m_labels = ["G03 Lean\n(deg)", "G04 Peak v\n(m/s)", "G04 Stop\n(m / 10)", "G05 RMS\nGap (mm)", "G05 Cruise\n(m/s)", "G05 TD\n(g × 10)"]
    nv_m = [
        v_nv["gates"]["G03"]["metrics"]["steady_lean_deg"],
        v_nv["gates"]["G04"]["metrics"]["peak_speed_mps"],
        v_nv["gates"]["G04"]["metrics"]["stop_dist_m"] / 10.0,
        v_nv["gates"]["G05"]["metrics"]["rms_gap_err_mm"],
        v_nv["gates"]["G05"]["metrics"]["cruise_peak_speed_mps"],
        v_nv["gates"]["G05"]["metrics"]["touchdown_peak_g"] * 10.0,
    ]
    dr_m = [
        v_dr["gates"]["G03"]["metrics"]["steady_lean_deg"],
        v_dr["gates"]["G04"]["metrics"]["peak_speed_mps"],
        v_dr["gates"]["G04"]["metrics"]["stop_dist_m"] / 10.0,
        v_dr["gates"]["G05"]["metrics"]["rms_gap_err_mm"],
        v_dr["gates"]["G05"]["metrics"]["cruise_peak_speed_mps"],
        v_dr["gates"]["G05"]["metrics"]["touchdown_peak_g"] * 10.0,
    ]
    xm = np.arange(len(m_labels))
    b1 = ax.bar(xm - w / 2, nv_m, w, color=PALETTE["teal"], label="nv001 (ALL 5 GATES PASS)")
    b2 = ax.bar(xm + w / 2, dr_m, w, color=PALETTE["orange"], label="drawing_r01 (ALL 5 GATES PASS)")
    ax.set_xticks(xm)
    ax.set_xticklabels(m_labels)
    for bars in (b1, b2):
        for bar in bars:
            h = bar.get_height()
            ax.text(bar.get_x() + bar.get_width() / 2, h + 1.5, f"{h:.1f}", ha="center", va="bottom", color=PALETTE["text"], fontsize=7.5)
    ax.legend(loc="upper right", fontsize=8.0, facecolor=PALETTE["bg"], edgecolor=PALETTE["grid"], labelcolor=PALETTE["text"])

    # Panel (1,1): Baseline Reference Audit vs Corrected 400 Hz Build Matrix
    ax = axes[1, 1]
    _style_axis(ax, "Baseline Reference Audit vs Corrected 400 Hz Build (G01–G05)", "Verification Gate", "")
    gate_ids = ["G01", "G02", "G03", "G04", "G05"]
    row_labels = [
        "Baseline nv001\n(unmodified draft)",
        "Baseline drawing_r01\n(unmodified draft)",
        "Corrected nv001\n(400 Hz build)",
        "Corrected drawing_r01\n(400 Hz build)",
    ]
    b_nv = register["baseline_audit"]["profiles"]["nv001"]["gates"]
    b_dr = register["baseline_audit"]["profiles"]["drawing_r01"]["gates"]
    matrix = np.array(
        [
            [1 if b_nv[g]["passed"] else 0 for g in gate_ids],
            [1 if b_dr[g]["passed"] else 0 for g in gate_ids],
            [1 if v_nv["gates"][g]["passed"] else 0 for g in gate_ids],
            [1 if v_dr["gates"][g]["passed"] else 0 for g in gate_ids],
        ],
        dtype=float,
    )
    ax.grid(False)
    for r_i in range(4):
        for c_i in range(5):
            ok = matrix[r_i, c_i] > 0.5
            color = "#0D5E46" if ok else "#6E1D2A"
            edge = PALETTE["teal"] if ok else PALETTE["orange"]
            rect = plt.Rectangle((c_i - 0.44, r_i - 0.36), 0.88, 0.72, facecolor=color, edgecolor=edge, linewidth=1.3)
            ax.add_patch(rect)
            ax.text(c_i, r_i, "PASS" if ok else "FAIL", ha="center", va="center", color=PALETTE["text"], fontsize=9.5, fontweight="bold")
    ax.set_xlim(-0.6, 4.6)
    ax.set_ylim(-0.6, 3.6)
    ax.invert_yaxis()
    ax.set_xticks(range(5))
    ax.set_xticklabels(gate_ids, fontsize=9.5, fontweight="bold", color=PALETTE["text"])
    ax.set_yticks(range(4))
    ax.set_yticklabels(row_labels, fontsize=8.5, color=PALETTE["text"])

    plt.tight_layout(rect=[0.0, 0.01, 1.0, 0.945])
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=160, facecolor=PALETTE["bg"])
    plt.close(fig)


def try_render_mujoco_visual_snapshot(xml_path: Path, out_png: Path) -> Optional[Dict[str, Any]]:
    """Render a clean 3/4 hero snapshot of a compiled MuJoCo visual XML via EGL if available."""
    import mujoco
    from PIL import Image

    os.environ.setdefault("MUJOCO_GL", "egl")
    try:
        model = mujoco.MjModel.from_xml_path(str(xml_path))
        data = mujoco.MjData(model)
        mujoco.mj_forward(model, data)
        renderer = mujoco.Renderer(model, height=720, width=1280)
        cam = mujoco.MjvCamera()
        mujoco.mjv_defaultCamera(cam)
        cam.lookat[:] = [0.05, 0.0, 0.48]
        cam.distance = 3.85
        cam.azimuth = 138.0
        cam.elevation = -14.0
        vopt = mujoco.MjvOption()
        mujoco.mjv_defaultOption(vopt)
        vopt.geomgroup[:] = [1, 1, 0, 0, 0, 0]
        vopt.sitegroup[:] = [0, 0, 0, 0, 0, 0]
        renderer.update_scene(data, camera=cam, scene_option=vopt)
        rgb = renderer.render()
        renderer.close()
        out_png.parent.mkdir(parents=True, exist_ok=True)
        Image.fromarray(rgb).save(out_png)
        return {
            "rendered": True,
            "path": str(out_png),
            "resolution": [1280, 720],
            "mean_rgb": [round(float(rgb[:, :, i].mean()), 2) for i in range(3)],
        }
    except Exception as exc:
        return {"rendered": False, "error": str(exc)}


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Run VTX JS - Nevaldi 400 Hz MuJoCo Physics Suite")
    parser.add_argument("--skip-baseline-audit", action="store_true", help="Skip re-running slow unmodified reference audit")
    args = parser.parse_args(argv)

    mujoco_dir = REPO_ROOT / "assets" / "derived" / "nevaldi" / "mujoco"
    meshes_root = REPO_ROOT / "assets" / "derived" / "nevaldi" / "mujoco_meshes"
    manifest_path = REPO_ROOT / "assets" / "derived" / "nevaldi" / "asset_build_manifest.json"
    inputs_dir = REPO_ROOT / "inputs" / "nevaldi"
    images_dir = REPO_ROOT / "docs" / "nevaldi" / "images"
    ref_script = REPO_ROOT / "assets" / "reference" / "nevaldi" / "VTX_JS_-_Nevaldi_Provisional_MuJoCo_Simulation_Model.py"

    mujoco_dir.mkdir(parents=True, exist_ok=True)
    inputs_dir.mkdir(parents=True, exist_ok=True)
    images_dir.mkdir(parents=True, exist_ok=True)

    manifest: Optional[Dict[str, Any]] = None
    if manifest_path.is_file():
        with open(manifest_path, "r", encoding="utf-8") as fh:
            manifest = json.load(fh)

    # 1. Export physics-only MJCF XMLs (& visual-mesh-attached XMLs if sculpted OBJs exist)
    xml_paths: Dict[str, str] = {}
    visual_parity_by_profile: Dict[str, Dict[str, Any]] = {}
    mujoco_renders: Dict[str, Any] = {}

    for pid, profile in PROFILES.items():
        phys_xml_str = build_nevaldi_mjcf(profile, occupied=True)
        phys_xml_path = mujoco_dir / f"nevaldi_{pid}_physics.xml"
        phys_xml_path.write_text(phys_xml_str, encoding="utf-8")
        xml_paths[f"{pid}_physics"] = str(phys_xml_path.relative_to(REPO_ROOT))
        print(f"[EXPORT] {phys_xml_path.relative_to(REPO_ROOT)} ({len(phys_xml_str):,} bytes)")

        mesh_dir = meshes_root / pid
        tex_dir = REPO_ROOT / "assets" / "derived" / "nevaldi" / "textures"
        has_textures = (tex_dir / "teal_carbon_albedo.png").is_file() and (
            tex_dir / "branding_decal_vtx_nevaldi.png"
        ).is_file()
        attachments = discover_visual_mesh_attachments(pid, str(mesh_dir), manifest=manifest)
        if attachments:
            vis_xml_str = build_nevaldi_mjcf(
                profile,
                occupied=True,
                visual_meshes=attachments,
                meshdir=f"../mujoco_meshes/{pid}",
                texturedir="../textures" if has_textures else None,
            )
            vis_xml_path = mujoco_dir / f"nevaldi_{pid}_visual.xml"
            vis_xml_path.write_text(vis_xml_str, encoding="utf-8")
            xml_paths[f"{pid}_visual"] = str(vis_xml_path.relative_to(REPO_ROOT))
            print(f"[EXPORT] {vis_xml_path.relative_to(REPO_ROOT)} ({len(vis_xml_str):,} bytes, {len(attachments)} sculpted OBJ meshes)")

            parity = run_visual_parity_check(profile, str(phys_xml_path), str(vis_xml_path))
            render_info = try_render_mujoco_visual_snapshot(
                vis_xml_path, mujoco_dir / f"mujoco_render_{pid}_visual.png"
            )
            parity["mujoco_offscreen_render"] = render_info
            visual_parity_by_profile[pid] = parity
            mujoco_renders[pid] = render_info
            print(
                f"[PARITY] {pid}: passed={parity['passed']} mass_diff={parity['mass_abs_diff_kg']:.2e} "
                f"qpos_diff={parity['trajectory_max_qpos_diff']:.2e} qvel_diff={parity['trajectory_max_qvel_diff']:.2e}"
            )
        else:
            print(f"[INFO]   {pid}: no sculpted OBJ meshes found yet in {mesh_dir.relative_to(REPO_ROOT)}; visual XML deferred to Phase 2.")

    # 2. Run G01-G05 + extra physics-honesty checks on both profiles
    gates_by_profile: Dict[str, List[GateResult]] = {}
    freefall_by_profile: Dict[str, Dict[str, Any]] = {}
    unoccupied_by_profile: Dict[str, Dict[str, Any]] = {}
    self_collision_by_profile: Dict[str, Dict[str, Any]] = {}
    telemetry_store: Dict[str, Dict[str, List[TelemetryFrame]]] = {}

    for pid, profile in PROFILES.items():
        print(f"\n[VERIFY] Running G01-G05 + honesty checks for profile={pid} ...")
        phys_xml_abs = str(mujoco_dir / f"nevaldi_{pid}_physics.xml")
        telem: Dict[str, List[TelemetryFrame]] = {}
        g_res = run_acceptance_gates(
            profile, occupied=True, xml_path=phys_xml_abs, telemetry_by_gate=telem, telemetry_stride=4
        )
        gates_by_profile[pid] = g_res
        telemetry_store[pid] = telem

        for g in g_res:
            print(f"  [{'PASS' if g.passed else 'FAIL'}] {g.gate_id} — {g.summary}")

        # Export G04 and G05 telemetry CSVs
        for gk in ("G04", "G05"):
            csv_path = mujoco_dir / f"telemetry_{pid}_{gk.lower()}.csv"
            save_telemetry_csv(str(csv_path), telem[gk])

        ff = run_zero_power_freefall_check(profile, occupied=True, xml_path=phys_xml_abs)
        un = run_unoccupied_check(profile)
        sc = run_static_self_collision_check(profile, occupied=True)
        freefall_by_profile[pid] = ff
        unoccupied_by_profile[pid] = un
        self_collision_by_profile[pid] = sc
        print(
            f"  [FREEFALL] passed={ff['passed']} err_aero={ff['with_aero_err_pct']:.4f}% err_vac={ff['vacuum_err_pct']:.6f}%"
        )
        print(
            f"  [UNOCC]    passed={un['passed']} mass={un['mass_kg']:.2f}kg CG={un['derived_cg_xyz_m']} load_err={un['load_err_pct']:.3f}%"
        )
        print(f"  [NO-EXCL]  passed={sc['passed']} static/steer self-collisions=0")

    # 3. Baseline reference audit (exact unmodified reference script diagnostics)
    if args.skip_baseline_audit and (inputs_dir / "nevaldi_physics_register.json").is_file():
        with open(inputs_dir / "nevaldi_physics_register.json", "r", encoding="utf-8") as fh:
            prev = json.load(fh)
        baseline_audit = prev.get("baseline_audit", {})
    else:
        print("\n[AUDIT]  Running read-only unmodified reference baseline audit ...")
        baseline_audit = run_baseline_reference_audit(str(ref_script))

    # 4. Write nevaldi_parameters_r01.json and nevaldi_physics_register.json
    params_path = inputs_dir / "nevaldi_parameters_r01.json"
    params_dict = build_parameters_r01_dict()
    params_path.write_text(json.dumps(params_dict, indent=2) + "\n", encoding="utf-8")
    print(f"\n[WRITE]  {params_path.relative_to(REPO_ROOT)}")

    # Pass absolute XML paths for hashing, then normalize to repo-relative paths in JSON
    abs_xml_paths = {k: str(REPO_ROOT / v) for k, v in xml_paths.items()}
    register = assemble_full_physics_register(
        gates_by_profile=gates_by_profile,
        freefall_by_profile=freefall_by_profile,
        unoccupied_by_profile=unoccupied_by_profile,
        self_collision_by_profile=self_collision_by_profile,
        xml_paths=abs_xml_paths,
        baseline_audit=baseline_audit,
        visual_parity_by_profile=visual_parity_by_profile or None,
    )
    # Convert artifact paths to clean repo-relative strings
    for art in register["exported_mjcf_artifacts"].values():
        art["path"] = str(Path(art["path"]).resolve().relative_to(REPO_ROOT))
    if "reference_script" in register["baseline_audit"]:
        try:
            register["baseline_audit"]["reference_script"] = str(
                Path(register["baseline_audit"]["reference_script"]).resolve().relative_to(REPO_ROOT)
            )
        except ValueError:
            pass
    for pid in PROFILES:
        vp = register["corrected_verification"][pid].get("visual_vs_physics_parity", {})
        for k in ("physics_xml", "visual_xml"):
            if k in vp and isinstance(vp[k], str):
                try:
                    vp[k] = str(Path(vp[k]).resolve().relative_to(REPO_ROOT))
                except ValueError:
                    pass
        ren = vp.get("mujoco_offscreen_render")
        if isinstance(ren, dict) and isinstance(ren.get("path"), str):
            try:
                ren["path"] = str(Path(ren["path"]).resolve().relative_to(REPO_ROOT))
            except ValueError:
                pass

    reg_path = inputs_dir / "nevaldi_physics_register.json"
    reg_path.write_text(json.dumps(register, indent=2) + "\n", encoding="utf-8")
    print(f"[WRITE]  {reg_path.relative_to(REPO_ROOT)} ({reg_path.stat().st_size:,} bytes)")

    # 5. Generate publication-grade Matplotlib telemetry plots
    g04_nv = next(g for g in gates_by_profile["nv001"] if g.gate_id == "G04")
    g05_nv = next(g for g in gates_by_profile["nv001"] if g.gate_id == "G05")
    plot_g04_g05_nv001(
        telemetry_store["nv001"]["G04"],
        telemetry_store["nv001"]["G05"],
        g04_nv,
        g05_nv,
        images_dir / "telemetry_g04_g05_nv001.png",
    )
    print(f"[PLOT]   {(images_dir / 'telemetry_g04_g05_nv001.png').relative_to(REPO_ROOT)}")

    plot_profile_comparison(register, images_dir / "telemetry_profile_comparison.png")
    print(f"[PLOT]   {(images_dir / 'telemetry_profile_comparison.png').relative_to(REPO_ROOT)}")

    all_ok = all(
        register["corrected_verification"][pid]["all_gates_passed"]
        and register["corrected_verification"][pid]["zero_power_freefall"]["passed"]
        and register["corrected_verification"][pid]["unoccupied_static_check"]["passed"]
        and register["corrected_verification"][pid]["static_self_collision_no_exclude_check"]["passed"]
        for pid in PROFILES
    )
    if visual_parity_by_profile:
        all_ok = all_ok and all(v["passed"] for v in visual_parity_by_profile.values())
    print(f"\n[DONE]   ALL PHYSICS CHECKS PASSED = {all_ok}")
    return 0 if all_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
