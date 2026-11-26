"""Export a reusable asset and run the Harpie 400 Hz offline MuJoCo study.

The surveyed Northwest Cirque matrix and synthetic regression cases have
independent results. Invoke with a fresh --output-dir for each receipt.
"""
from __future__ import annotations

import argparse
import dataclasses
import hashlib
import json
import math
from pathlib import Path
import sys

import mujoco
import numpy as np

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT / "src") not in sys.path:
    sys.path.insert(0, str(ROOT / "src"))

from vtx.cirque_stage import ARRIVAL_XY, STAGE_FINGERPRINT, STAGE_VERSION
from harpie_study import (
    HARPY_PROVENANCE,
    HarpieFlightController,
    HarpieMuJoCoSimulator,
    analyze_longitudinal_stability_and_trim,
    build_harpie_asset_spec,
    clear_drop_3000m_environment,
    compute_assembly_cg_and_cb,
    evaluate_wing_spar_structure,
    harpie_mk2_ground_up_config,
    harpy_01_archive_baseline_config,
    hg4930_realistic_sensor_config,
    northwest_cirque_environment,
    operator_standing_cg_cb_inertia,
    verify_mujoco_environment,
)
from harpie_study.components import harpie_zipline_concept_config, pod_mount_layout
from harpie_study.environment import synthetic_cirque_environment


def audit_reusable_asset_spec(spec: mujoco.MjSpec) -> dict:
    """Verify reusable MjSpec asset obeys MuJoCo asset construction standards."""
    root_body = spec.worldbody.first_body()
    model = spec.compile()
    data = mujoco.MjData(model)
    mujoco.mj_forward(model, data)

    visual_issues = []
    collision_issues = []
    site_issues = []
    for g in range(model.ngeom):
        grp = int(model.geom_group[g])
        name = model.geom(g).name
        if grp == 2:
            if model.geom_contype[g] != 0 or model.geom_conaffinity[g] != 0:
                visual_issues.append(f"{name}: non-zero contact bitmask")
        elif grp == 3:
            alpha = float(model.geom_rgba[g, 3])
            if alpha <= 0.0:
                collision_issues.append(f"{name}: invisible alpha=0")
    for s in range(model.nsite):
        if int(model.site_group[s]) == 4:
            if float(model.site_rgba[s, 3]) <= 0.0:
                site_issues.append(f"{model.site(s).name}: invisible alpha=0")
            if float(data.site_xpos[s, 2]) < 0.0:
                site_issues.append(f"{model.site(s).name}: buried below floor z={data.site_xpos[s, 2]:.4f} m")

    has_freejoint = any(model.jnt_type[j] == mujoco.mjtJoint.mjJNT_FREE for j in range(model.njnt))
    name_matches = root_body.name == spec.modelname
    return {
        "model_name": spec.modelname,
        "root_body_name": root_body.name,
        "root_name_matches_model": name_matches,
        "root_pos": list(root_body.pos),
        "root_quat": list(root_body.quat),
        "root_zero_transform": bool(np.allclose(root_body.pos, [0, 0, 0]) and np.allclose(root_body.quat, [1, 0, 0, 0])),
        "reusable_omits_freejoint": not has_freejoint,
        "nbody": int(model.nbody),
        "njnt": int(model.njnt),
        "nu": int(model.nu),
        "total_mass_kg": round(float(np.sum(model.body_mass[1:])), 4),
        "mujoco_subtree_com_m": [round(float(x), 5) for x in data.subtree_com[1]],
        "visual_geom_issues": visual_issues,
        "collision_geom_issues": collision_issues,
        "site_issues": site_issues,
        "standards_passed": bool(
            name_matches
            and not has_freejoint
            and np.allclose(root_body.pos, [0, 0, 0])
            and np.allclose(root_body.quat, [1, 0, 0, 0])
            and not visual_issues
            and not collision_issues
            and not site_issues
        ),
    }


def run_ledge_support_check(env, cfg) -> dict:
    """Verify stable standing contact on the Northwest Cirque cliff ledge with zero jump."""
    cfg = dataclasses.replace(cfg, powered_flight_enabled=False)
    sim = HarpieMuJoCoSimulator(env, cfg, flight_idle_staged=False)
    for _ in range(round(1.0 / sim.model.opt.timestep)):
        sim.step(None)
    con = sim.contact_summary()
    com = sim.com_world_m()
    vel = sim.com_velocity_world_m_s()
    expected_weight = sim.total_mass_kg() * 9.80665
    buoy_n = sim._last_buoyancy_n
    return {
        "t_s": round(float(sim.data.time), 3),
        "ncon": con["ncon"],
        "ledge_normal_n": round(con["ledge_normal_n"], 2),
        "air_buoyancy_n": round(buoy_n, 3),
        "expected_weight_n": round(expected_weight, 2),
        "archimedes_residual_n": round((con["ledge_normal_n"] + buoy_n) - expected_weight, 3),
        "com_z_msl_m": round(float(com[2]), 4),
        "speed_m_s": round(float(np.linalg.norm(vel)), 5),
        "imu_gz": round(sim._last_g_loads["gz"], 4),
        "supported": bool(
            abs((con["ledge_normal_n"] + buoy_n) - expected_weight) < 2.0
            and float(np.linalg.norm(vel)) < 0.01
        ),
    }


def summarize_sim(res) -> dict:
    d = dataclasses.asdict(res)
    d.pop("telemetry")
    return d


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", required=True, type=Path, help="New directory for the asset and JSON evidence")
    parser.add_argument("--matrix", choices=("all", "surveyed", "synthetic"), default="all")
    args = parser.parse_args()
    output_dir = args.output_dir.resolve()
    try:
        output_dir.mkdir(parents=True, exist_ok=False)
    except FileExistsError:
        parser.error(f"Output directory already exists: {output_dir}")

    env_report = verify_mujoco_environment()
    cfg_mk2 = harpie_mk2_ground_up_config()
    cfg_concept = harpie_zipline_concept_config()
    cfg_old = harpy_01_archive_baseline_config()

    assets = {}
    for profile, cfg in (("zipline_concept", cfg_concept), ("historical_mk2", cfg_mk2)):
        spec = build_harpie_asset_spec(cfg)
        asset_filename = f"{profile}_model.xml"
        xml = spec.to_xml().encode("utf-8")
        (output_dir / asset_filename).write_bytes(xml)
        assets[profile] = {
            "xml": asset_filename,
            "sha256": hashlib.sha256(xml).hexdigest(),
            **audit_reusable_asset_spec(spec),
        }

    asset_audit = assets["historical_mk2"]
    concept_mass = compute_assembly_cg_and_cb(cfg_concept)
    survey = northwest_cirque_environment()
    concept_stability = analyze_longitudinal_stability_and_trim(
        cfg_concept,
        concept_mass["cg_body_m"][2],
        concept_mass["cb_body_m"][2],
        survey.ledge_top_z_m,
        cg_x_body_m=concept_mass["cg_body_m"][0],
    )

    # Anthropometry, CG, CB, Stability & Structural Trade Studies
    op_anthro = operator_standing_cg_cb_inertia()
    mk2_cg_cb_full = compute_assembly_cg_and_cb(cfg_mk2, fuel_kg=cfg_mk2.fuel_load_kg)
    mk2_cg_cb_empty = compute_assembly_cg_and_cb(cfg_mk2, fuel_kg=0.0)
    old_cg_cb = compute_assembly_cg_and_cb(cfg_old)

    stab_mk2 = analyze_longitudinal_stability_and_trim(
        cfg_mk2, asset_audit["mujoco_subtree_com_m"][2], mk2_cg_cb_full["cb_body_m"][2], 2177.0,
        cg_x_body_m=asset_audit["mujoco_subtree_com_m"][0],
    )
    stab_mk2_3200 = analyze_longitudinal_stability_and_trim(
        cfg_mk2, asset_audit["mujoco_subtree_com_m"][2], mk2_cg_cb_full["cb_body_m"][2], 3200.0,
        cg_x_body_m=asset_audit["mujoco_subtree_com_m"][0],
    )
    stab_old = analyze_longitudinal_stability_and_trim(
        cfg_old, old_cg_cb["cg_body_m"][2], old_cg_cb["cb_body_m"][2], 2177.0,
        cg_x_body_m=old_cg_cb["cg_body_m"][0],
    )

    spar_checks = {
        "archive_6061_t6_2g": evaluate_wing_spar_structure(110.0, 1.00, 2.0, "al_6061_t6", 0.060, 0.030, 0.002, 0.002, torsion_nm=50.0, fitting_factor=1.0),
        "archive_6061_t6_6g_mk2_loads": evaluate_wing_spar_structure(cfg_mk2.total_mass_kg, 1.30, 6.0, "al_6061_t6", 0.060, 0.030, 0.002, 0.002, torsion_nm=80.0, fitting_factor=1.15),
        "mk2_toray_t1100g_6g_limit": evaluate_wing_spar_structure(cfg_mk2.total_mass_kg, 1.30, 6.0, "toray_t1100g_3960", 0.075, 0.072, 0.0045, 0.0025, torsion_nm=80.0, fitting_factor=1.15),
        "mk2_toray_t1100g_9g_ultimate": evaluate_wing_spar_structure(cfg_mk2.total_mass_kg, 1.30, 9.0, "toray_t1100g_3960", 0.075, 0.072, 0.0045, 0.0025, torsion_nm=120.0, fitting_factor=1.15),
    }

    ledge_support = run_ledge_support_check(survey, cfg_concept)

    forward = survey.launch_direction_enu
    headwind = (-10.0 * float(forward[0]), -10.0 * float(forward[1]), 0.0)
    crosswind = (-8.0 * float(forward[1]), 8.0 * float(forward[0]), 0.0)
    crosswind_gust = (-4.0 * float(forward[1]), 4.0 * float(forward[0]), -5.0)
    surveyed_scenarios = [
        ("nominal", survey, cfg_concept, 35.0, None, None, True, None, None),
        ("headwind_10mps", northwest_cirque_environment(steady_wind_enu_m_s=headwind),
         cfg_concept, 35.0, None, None, True, None, None),
        ("crosswind_8mps_and_gust", northwest_cirque_environment(
            steady_wind_enu_m_s=crosswind, gust_amplitude_enu_m_s=crosswind_gust,
            gust_start_s=16.0, gust_duration_s=3.0),
         cfg_concept, 35.0, None, None, True, None, None),
        ("right_dorsal_engine_out_t6s", survey, cfg_concept, 35.0, [(6.0, "dorsal_right")], None, True, None, None),
    ]

    synthetic_scenarios = [
        ("nominal_synthetic_cirque_2177m", synthetic_cirque_environment(), cfg_mk2, 35.0, None, None, True, None, None),
        ("high_alt_synthetic_3200m_3000m_drop", clear_drop_3000m_environment(), cfg_mk2, 35.0, None, None, True, None, None),
        ("crosswind_8mps_and_gust", synthetic_cirque_environment(steady_wind_enu_m_s=(0.0, 8.0, 0.0), gust_amplitude_enu_m_s=(0.0, 4.0, -5.0), gust_start_s=16.0, gust_duration_s=3.0), cfg_mk2, 35.0, None, None, True, None, None),
        ("low_fuel_1p5kg_cg_shift", synthetic_cirque_environment(), harpie_mk2_ground_up_config(fuel_load_kg=1.5), 35.0, None, None, True, None, None),
        ("cold_start_low_idle_jump", synthetic_cirque_environment(), cfg_mk2, 35.0, None, None, False, None, None),
        ("single_aft_engine_flameout_pullout_t6s", synthetic_cirque_environment(), cfg_mk2, 35.0, [(6.0, "aft_right")], None, True, None, None),
        ("single_arm_engine_flameout_pullout_t6s", synthetic_cirque_environment(), cfg_mk2, 35.0, [(6.0, "arm_right")], None, True, None, None),
        ("tvc_pitch_jam_8deg_aft_right_t8s", synthetic_cirque_environment(), cfg_mk2, 35.0, None, [(8.0, "aft_right", math.radians(8.0))], True, None, None),
        (
            "combined_worst_case_flameout_wind_gust_imu_16ms",
            synthetic_cirque_environment(steady_wind_enu_m_s=(0.0, 10.0, 0.0), gust_amplitude_enu_m_s=(0.0, 5.0, -6.0), gust_start_s=14.0, gust_duration_s=3.0),
            cfg_mk2,
            35.0,
            [(6.0, "aft_right")],
            None,
            True,
            hg4930_realistic_sensor_config(transport_delay_s=0.016, seed=42),
            None,
        ),
        ("heading_110deg_coordinated_turn", synthetic_cirque_environment(), cfg_mk2, 45.0, None, None, True, None, HarpieFlightController(cfg_mk2, target_heading_rad=math.radians(110.0))),
        ("pure_tvc_only_no_elevons", synthetic_cirque_environment(), dataclasses.replace(cfg_mk2, elevon_area_fraction=0.0, elevon_max_deg=0.0), 35.0, None, None, True, None, None),
        ("locked_tvc_and_no_elevons", synthetic_cirque_environment(), dataclasses.replace(cfg_mk2, tvc_pitch_limit_deg=0.0, tvc_yaw_limit_deg=0.0, elevon_area_fraction=0.0, elevon_max_deg=0.0), 20.0, None, None, True, None, None),
        ("power_off_passive_freefall", synthetic_cirque_environment(), dataclasses.replace(cfg_mk2, powered_flight_enabled=False), 14.0, None, None, False, None, None),
        ("archive_harpy01_0p636m2_baseline", synthetic_cirque_environment(), cfg_old, 22.0, None, None, True, None, None),
    ]

    flight_matrices = {}
    surveyed_traces = {}
    for name, scenarios in (("surveyed", surveyed_scenarios), ("synthetic", synthetic_scenarios)):
        if args.matrix not in ("all", name):
            continue
        results = {}
        for case, env, cfg, duration, flameouts, jams, idle, sensors, controller in scenarios:
            sim = HarpieMuJoCoSimulator(
                env, cfg, flight_idle_staged=idle, sensor_config=sensors, release_speed_m_s=4.0,
            )
            result = sim.run_base_jump_mission(
                duration_s=duration, controller=controller, sample_interval_s=0.1,
                flameout_events=flameouts, tvc_jam_events=jams,
            )
            results[case] = {
                **summarize_sim(result),
                "steady_wind_enu_m_s": env.steady_wind_enu_m_s,
                "gust_amplitude_enu_m_s": env.gust_amplitude_enu_m_s,
                "gust_start_s": env.gust_start_s,
                "gust_duration_s": env.gust_duration_s,
                "pre_spooled_at_release": idle,
                "sensor_config": dataclasses.asdict(sim.sensor_config),
                "final_engine_state": sim.propulsion.summary()["per_engine"],
                "engine_flameouts": flameouts or [],
                "thrust_vector_jams": jams or [],
            }
            if name == "surveyed":
                surveyed_traces[case] = result.telemetry
            agl = f"{result.min_agl_m:.2f} m" if result.min_agl_m is not None else "uncovered"
            print(
                f"{name}/{case}: level={result.reached_straight_and_level} "
                f"hold={result.level_hold_duration_s:.1f} s, minimum COM AGL={agl}, "
                f"terrain impact={result.terrain_impact_after_jump}, "
                f"airborne push-off steps={result.airborne_pushoff_steps}",
                flush=True,
            )
        flight_matrices[name] = results

    report = {
        "provenance": HARPY_PROVENANCE,
        "mujoco_environment_check": env_report,
        "reusable_assets": assets,
        "zipline_concept_inputs": {
            "variant_id": cfg_concept.variant_id,
            "parameters": dataclasses.asdict(cfg_concept),
            "assembly_mass_kg": cfg_concept.total_mass_kg,
            "equipment_wet_mass_kg": cfg_concept.total_mass_kg - cfg_concept.operator_mass_kg,
            "sea_level_max_thrust_n": cfg_concept.max_sl_thrust_n,
            "engine_slots": [pod["name"] for pod in pod_mount_layout(cfg_concept)],
            "assembly_cg_cb": concept_mass,
            "quasi_steady_longitudinal_estimate": {
                key: value for key, value in concept_stability.items() if key != "trim_polar"
            },
            "assumptions": (
                "Hypothetical simulation inputs. The 28 kg wet equipment allocation is a concept "
                "target and the thrust inputs do not establish available hardware or airworthiness."
            ),
        },
        "operator_anthropometry_14seg": op_anthro,
        "assembly_cg_cb_full_fuel": mk2_cg_cb_full,
        "assembly_cg_cb_empty_fuel": mk2_cg_cb_empty,
        "stability_harpie_mk2_2177m": {k: v for k, v in stab_mk2.items() if k != "trim_polar"},
        "stability_harpie_mk2_3200m": {k: v for k, v in stab_mk2_3200.items() if k != "trim_polar"},
        "stability_archive_harpy01_2177m": {k: v for k, v in stab_old.items() if k != "trim_polar"},
        "wing_spar_structural_checks": spar_checks,
        "ledge_standing_contact_check": ledge_support,
        "surveyed_course": {
            "env_id": survey.env_id,
            "world_version": STAGE_VERSION,
            "world_fingerprint": STAGE_FINGERPRINT,
            "collision_obstacle_bounds_enu_m": survey.survey_obstacle_bounds_m,
            "ledge_east_north_m": survey.ledge_center_xy_m,
            "ledge_top_msl_m": survey.ledge_top_z_m,
            "dry_finish_east_north_m": ARRIVAL_XY,
            "dry_finish_elevation_msl_m": survey.valley_floor_z_m,
            "relief_m": survey.vertical_relief_m,
            "launch_heading_enu_deg": math.degrees(survey.launch_heading_rad),
        },
        "flight_matrices": flight_matrices,
        "surveyed_10hz_trajectories": surveyed_traces,
        "verification_scope": (
            "The release speed is a simulation initial condition. Metrics cover the release, "
            "attitude transition and attempted level hold. COM AGL is a vertical point clearance. "
            "Full rigid-body contact is checked separately by the collision solver."
        ),
    }

    out_path = output_dir / "harpie_flight_study_report.json"
    out_path.write_text(json.dumps(report, indent=2, allow_nan=False), encoding="utf-8")
    print(f"Wrote {out_path} and both model XML files")
    print(f"Asset audit: {all(asset['standards_passed'] for asset in assets.values())}, ledge supported: {ledge_support['supported']}")


if __name__ == "__main__":
    main()
