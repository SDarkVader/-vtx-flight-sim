"""Offline Harpie tests for the 400 Hz solver, concept asset and legacy model.

Surveyed scene tests check actual MuJoCo elevations and scenario outcomes.
Synthetic fixtures exercise the historical controller, faults and no-force cases.
"""
from __future__ import annotations

import dataclasses
import math
import mujoco
import numpy as np
import pytest

from vtx.cirque_stage import AIRBORNE_ROUTE, ARRIVAL_XY, LEDGE_TOP_M, LEDGE_XY, STAGE_KEY
from harpie_study import (
    ACTUATOR_CATALOG,
    HUMAN_SEGMENTS_85KG,
    HarpieFlightController,
    HarpieMuJoCoSimulator,
    analyze_longitudinal_stability_and_trim,
    build_harpie_asset_spec,
    build_harpie_scene_spec,
    clear_drop_3000m_environment,
    compute_assembly_cg_and_cb,
    evaluate_pilot_g_loads,
    evaluate_wing_spar_structure,
    harpie_mk2_ground_up_config,
    harpie_root_body_name,
    harpy_01_archive_baseline_config,
    hg4930_realistic_sensor_config,
    isa_atmosphere,
    lamb_apparent_mass_factors,
    munk_pitching_moment_nm,
    northwest_cirque_environment,
    operator_standing_cg_cb_inertia,
    verify_mujoco_environment,
)
from harpie_study.aerodynamics import compute_fuselage_body_forces_and_munk
from harpie_study.components import harpie_zipline_concept_config, pod_mount_layout
from harpie_study.environment import GRAVITY_M_S2, synthetic_cirque_environment, wind_velocity_enu
from harpie_study.propulsion import ENGINE_ORDER, HarpiePropulsionSystem


def test_mujoco_environment_and_isa_atmosphere():
    report = verify_mujoco_environment(require_exact_version=True)
    assert report["environment_ready"] is True
    assert report["mujoco_version"] == "3.17.0"
    assert report["has_mjspec"] is True
    assert report["mjspec_smoke_compile_ok"] is True
    assert report["timestep_s"] == 0.0025

    atm_sl = isa_atmosphere(0.0)
    atm_cirque = isa_atmosphere(2177.0)
    atm_high = isa_atmosphere(3200.0)
    assert math.isclose(atm_sl.density_kg_m3, 1.225, abs_tol=1e-3)
    assert 0.98 < atm_cirque.density_kg_m3 < 1.00
    assert atm_high.density_kg_m3 < atm_cirque.density_kg_m3 < atm_sl.density_kg_m3
    assert atm_high.speed_of_sound_m_s < atm_sl.speed_of_sound_m_s
    assert atm_cirque.dynamic_viscosity_pa_s > 1.5e-5


def test_wind_gust_profile_bounds():
    env = northwest_cirque_environment(
        steady_wind_enu_m_s=(0.0, 5.0, 0.0),
        gust_amplitude_enu_m_s=(0.0, 3.0, -4.0),
        gust_start_s=10.0,
        gust_duration_s=4.0,
    )
    assert np.allclose(wind_velocity_enu(env, 9.5), [0.0, 5.0, 0.0])
    assert np.allclose(wind_velocity_enu(env, 12.0), [0.0, 8.0, -4.0])  # peak of 1-cosine gust
    assert np.allclose(wind_velocity_enu(env, 14.5), [0.0, 5.0, 0.0])


def test_reusable_mjspec_asset_standards_clearance_and_mass_conservation():
    cfg = harpie_mk2_ground_up_config()
    spec = build_harpie_asset_spec(cfg)
    root = spec.worldbody.first_body()
    expected_root = harpie_root_body_name(cfg)
    assert spec.modelname == expected_root
    assert root.name == expected_root
    assert np.allclose(root.pos, [0.0, 0.0, 0.0])
    assert np.allclose(root.quat, [1.0, 0.0, 0.0, 0.0])

    # Honest actuator mass ledger: TVC hardware mass strictly exceeds 8x Volz DA 26-D servos alone
    volz_m = ACTUATOR_CATALOG["volz_da26_d"].mass_kg
    assert cfg.tvc_hardware_mass_total_kg >= 8.0 * volz_m + 1.5

    model = spec.compile()
    data = mujoco.MjData(model)
    mujoco.mj_forward(model, data)

    # Reusable model.xml MUST omit freejoint
    assert all(model.jnt_type[j] != mujoco.mjtJoint.mjJNT_FREE for j in range(model.njnt))
    # Exact mass conservation across all 28 bodies
    assert math.isclose(float(np.sum(model.body_mass[1:])), cfg.total_mass_kg, abs_tol=1e-4)

    # Visual geoms (group=2) are non-colliding; collision geoms (group=3) and sites (group=4) are visible & above floor
    for g in range(model.ngeom):
        grp = int(model.geom_group[g])
        if grp == 2:
            assert model.geom_contype[g] == 0 and model.geom_conaffinity[g] == 0
        elif grp == 3:
            assert 0.30 <= float(model.geom_rgba[g, 3]) <= 0.65
    for s in range(model.nsite):
        if int(model.site_group[s]) == 4:
            assert 0.25 <= float(model.site_rgba[s, 3]) <= 0.60
            assert float(data.site_xpos[s, 2]) > 0.0, f"Site {model.site(s).name} buried below floor!"

    # Aft C/SiC nozzle exit sites clear the cliff floor by > 10 cm
    for side in ("left", "right"):
        sid_aft = model.site(f"nozzle_exit_aft_{side}").id
        assert float(data.site_xpos[sid_aft, 2]) > 0.10

    # Neck pitch positive angle (+32 deg) extends head dorsally so visor faces FORWARD (+Z_B) in prone flight!
    jid_neck = model.joint("neck_pitch").id
    data.qpos[model.jnt_qposadr[jid_neck]] = math.radians(32.0)
    mujoco.mj_forward(model, data)
    visor_vec = data.geom_xpos[model.geom("helmet_visor_vis").id] - data.geom_xpos[model.geom("helmet_shell_vis").id]
    assert float(visor_vec[2]) > 0.03, f"Neck pitch +32 deg pointed visor backward: {visor_vec}"

    # Scene composition attaches freejoint cleanly and preserves TVC thrust-vector sign convention
    scene = build_harpie_scene_spec(synthetic_cirque_environment(), cfg)
    sm = scene.compile()
    sd = mujoco.MjData(sm)
    jid = sm.joint("harpie_tvc_pitch_aft_left").id
    sd.qpos[sm.jnt_qposadr[jid]] = math.radians(20.0)
    mujoco.mj_forward(sm, sd)
    sid = sm.site("harpie_nozzle_exit_aft_left").id
    thrust_dir = sd.site_xmat[sid].reshape(3, 3)[:, 2]
    assert np.allclose(thrust_dir, [-math.sin(math.radians(20.0)), 0.0, math.cos(math.radians(20.0))], atol=1e-3)


def test_anthropometry_14_segments_cg_cb_exact_match_and_g_loads():
    assert len(HUMAN_SEGMENTS_85KG) == 14
    op = operator_standing_cg_cb_inertia()
    assert math.isclose(op["mass_kg"], 85.0, abs_tol=1e-6)
    assert op["positive_definite"] is True
    assert 0.99 < op["cg_body_m"][2] < 1.03
    assert abs(op["cg_body_m"][1]) < 1e-9
    assert 0.075 < op["displaced_volume_m3"] < 0.086

    # Cross-check analytical assembly CG against MuJoCo `data.subtree_com` (< 1 mm!) and exact ISA buoyancy
    cfg = harpie_mk2_ground_up_config()
    cg_cb = compute_assembly_cg_and_cb(cfg)
    am = build_harpie_asset_spec(cfg).compile()
    ad = mujoco.MjData(am)
    mujoco.mj_forward(am, ad)
    assert np.allclose(cg_cb["cg_body_m"], ad.subtree_com[1], atol=1e-3)
    expected_buoy_2177 = isa_atmosphere(2177.0).density_kg_m3 * cg_cb["total_displaced_volume_m3"] * GRAVITY_M_S2
    assert math.isclose(cg_cb["cirque_2177m_buoyancy_n"], expected_buoy_2177, abs_tol=1e-6)

    # Directional simulation load sign verification
    g_stand = evaluate_pilot_g_loads(np.array([0.0, 0.0, GRAVITY_M_S2]))
    assert math.isclose(g_stand["gz"], 1.0, abs_tol=1e-6)
    assert math.isclose(g_stand["gx"], 0.0, abs_tol=1e-6)
    g_pull = evaluate_pilot_g_loads(np.array([-3.5 * GRAVITY_M_S2, 0.0, 0.0]))
    assert math.isclose(g_pull["gx"], -3.5, abs_tol=1e-6)
    assert g_pull["within_simulation_load_limits"] is True
    g_high = evaluate_pilot_g_loads(np.array([-5.5 * GRAVITY_M_S2, 0.0, 0.0]))
    assert g_high["within_simulation_load_limits"] is False
    assert g_high["within_6g_structural_limit"] is True


def test_munk_moment_lamb_limits_and_3d_destabilizing_pitch_and_yaw_signs():
    k1_sph, k2_sph, diff_sph = lamb_apparent_mass_factors(1.0)
    assert math.isclose(k1_sph, 0.5, abs_tol=1e-6)
    assert math.isclose(k2_sph, 0.5, abs_tol=1e-6)
    assert math.isclose(diff_sph, 0.0, abs_tol=1e-6)

    k1_rod, k2_rod, diff_rod = lamb_apparent_mass_factors(100.0)
    assert k1_rod < 0.01 and k2_rod > 0.99 and diff_rod > 0.98

    m_pos, k_diff = munk_pitching_moment_nm(1500.0, 0.132, 1.85, math.radians(15.0))
    m_neg, _ = munk_pitching_moment_nm(1500.0, 0.132, 1.85, math.radians(-15.0))
    m_45, _ = munk_pitching_moment_nm(1500.0, 0.132, 1.85, math.radians(45.0))
    m_0, _ = munk_pitching_moment_nm(1500.0, 0.132, 1.85, 0.0)
    assert 0.80 < k_diff < 0.88
    assert m_pos > 0.0 and math.isclose(m_neg, -m_pos, rel_tol=1e-9)
    assert m_45 > m_pos and math.isclose(m_0, 0.0, abs_tol=1e-12)

    # Verify 3D Munk YAW torque is strictly DESTABILIZING:
    # Nose rotated +10 deg LEFT of airflow (beta > 0) must receive torque along +e_u (pushing nose further LEFT!)
    th = math.radians(10.0)
    e_f = np.array([math.cos(th), math.sin(th), 0.0])
    e_l = np.array([-math.sin(th), math.cos(th), 0.0])
    e_u = np.array([0.0, 0.0, 1.0])
    _, tau_w, _, my, _, beta = compute_fuselage_body_forces_and_munk(
        np.array([50.0, 0.0, 0.0]), np.zeros(3), e_f, e_l, e_u, isa_atmosphere(2177.0), harpie_mk2_ground_up_config()
    )
    assert beta > 0.0 and my > 40.0
    assert float(tau_w @ e_u) > 40.0, "Munk yaw couple must be destabilizing (+e_u), not stabilizing!"


def test_stability_and_structural_trade_mk2_vs_harpy01_archive():
    cfg_mk2 = harpie_mk2_ground_up_config()
    cfg_old = harpy_01_archive_baseline_config()

    am = build_harpie_asset_spec(cfg_mk2).compile()
    ad = mujoco.MjData(am)
    mujoco.mj_forward(am, ad)
    cg_cb_mk2 = compute_assembly_cg_and_cb(cfg_mk2)
    stab_mk2 = analyze_longitudinal_stability_and_trim(
        cfg_mk2, float(ad.subtree_com[1, 2]), cg_cb_mk2["cb_body_m"][2], 2177.0,
        cg_x_body_m=float(ad.subtree_com[1, 0]),
    )
    assert stab_mk2["statically_stable_with_munk"] is True
    assert stab_mk2["static_margin_with_munk_mac"] > 0.04
    assert stab_mk2["level_flight_feasible"] is True
    assert stab_mk2["best_cruise_point"]["l_over_d"] > 4.0
    assert stab_mk2["best_cruise_point"]["wing_drag_pitch_moment_nm"] > 10.0

    cg_cb_old = compute_assembly_cg_and_cb(cfg_old)
    stab_old = analyze_longitudinal_stability_and_trim(cfg_old, cg_cb_old["cg_body_m"][2], cg_cb_old["cb_body_m"][2], 2177.0)
    assert stab_old["statically_stable_with_munk"] is False
    assert stab_old["level_flight_feasible"] is False

    # Structural spar trade (includes transverse web shear + Bredt-Batho torsion + local flange buckling):
    # Buckling-optimized 75x72x4.5 mm T1100G box spar (1.996 kg/side) passes 6g limit & 9g ultimate with >3x margin!
    spar_al_6g = evaluate_wing_spar_structure(cfg_mk2.total_mass_kg, 1.30, 6.0, "al_6061_t6", 0.060, 0.030, 0.002, 0.002)
    spar_cf_6g = evaluate_wing_spar_structure(cfg_mk2.total_mass_kg, 1.30, 6.0, "toray_t1100g_3960", 0.075, 0.072, 0.0045, 0.0025)
    spar_cf_9g = evaluate_wing_spar_structure(cfg_mk2.total_mass_kg, 1.30, 9.0, "toray_t1100g_3960", 0.075, 0.072, 0.0045, 0.0025, torsion_nm=120.0)
    assert spar_al_6g["passes"] is False
    assert spar_cf_6g["passes"] is True and spar_cf_6g["safety_ratio"] > 4.0 and spar_cf_6g["web_shear_mpa"] > 10.0
    assert spar_cf_9g["passes"] is True and spar_cf_9g["safety_ratio"] > 3.0 and spar_cf_9g["buckling_safety_ratio"] > 3.0


def test_propulsion_spool_lag_altitude_lapse_and_fuel_depletion():
    cfg = harpie_mk2_ground_up_config(fuel_load_kg=2.0)
    prop = HarpiePropulsionSystem(cfg, flight_idle_staged=True, fuel_kg=2.0)
    atm_sl = isa_atmosphere(0.0)
    atm_hi = isa_atmosphere(3200.0)
    zeros = {k: 0.0 for k in ENGINE_ORDER}
    full = {k: 1.0 for k in ENGINE_ORDER}

    t_first = prop.step(0.01, full, zeros, atm_sl, 0.0)
    assert sum(t_first.values()) < 0.35 * cfg.max_sl_thrust_n

    for _ in range(1200):
        t_sl = prop.step(0.01, full, zeros, atm_sl, 0.0)
    assert sum(t_sl.values()) > 0.96 * cfg.max_sl_thrust_n
    assert prop.total_fuel_burned_kg > 0.4

    t_hi = prop.step(0.01, full, zeros, atm_hi, 0.15)
    assert sum(t_hi.values()) < 0.85 * sum(t_sl.values())

    prop.set_engine_health("aft_right", False)
    for _ in range(600):
        t_out = prop.step(0.01, full, zeros, atm_sl, 0.0)
    assert t_out["aft_right"] < 1.0 and t_out["aft_left"] > 380.0


def test_zipline_concept_asset_matches_user_geometry_and_mass_budget():
    cfg = harpie_zipline_concept_config()
    assert cfg.wing_span_m == 3.6
    assert cfg.wing_area_m2 == 1.9
    assert cfg.folded_width_target_m == 0.9
    assert cfg.suited_height_target_m == 1.85
    assert math.isclose(cfg.total_mass_kg - cfg.operator_mass_kg, 28.0)
    assert cfg.max_sl_thrust_n == 1600.0
    names = [pod["name"] for pod in pod_mount_layout(cfg)]
    assert names == ["dorsal_left", "dorsal_right"]
    assert cfg.variant_id != harpie_mk2_ground_up_config().variant_id

    model = build_harpie_asset_spec(cfg).compile()
    data = mujoco.MjData(model)
    mujoco.mj_forward(model, data)
    assert model.site("zipline_trolley_site").id >= 0
    for name in ("wrist_controller_vis", "chest_harness_vis", "recovery_chute_enclosure_vis", "recovery_beacon_vis"):
        assert model.geom(name).id >= 0
    assert math.isclose(float(np.sum(model.body_mass[1:])), cfg.total_mass_kg, abs_tol=1e-4)
    assert np.allclose(compute_assembly_cg_and_cb(cfg)["cg_body_m"], data.subtree_com[1], atol=1e-4)
    for name in names:
        assert float(data.site_xpos[model.site(f"nozzle_exit_{name}").id, 2]) > 0.1


def test_surveyed_cirque_heightfield_matches_stage():
    env = northwest_cirque_environment()
    sim = HarpieMuJoCoSimulator(env, harpie_zipline_concept_config(), flight_idle_staged=False)
    assert sim.model.opt.timestep == 0.0025
    assert env.env_id == STAGE_KEY
    assert env.ledge_center_xy_m == LEDGE_XY
    assert env.ledge_top_z_m == LEDGE_TOP_M
    assert env.vertical_relief_m == pytest.approx(2002.45)
    assert env.terrain_world is not None
    assert synthetic_cirque_environment().terrain_world is None
    assert clear_drop_3000m_environment().terrain_world is None

    vertical_down = np.array([0.0, 0.0, -1.0])
    terrain = sim.model.geom("terrain")
    assert terrain.type[0] == mujoco.mjtGeom.mjGEOM_HFIELD
    for east, north in (LEDGE_XY, AIRBORNE_ROUTE[1][:2], AIRBORNE_ROUTE[2][:2], ARRIVAL_XY):
        origin = np.array([east, north, 3000.0])
        distance = mujoco.mj_rayHfield(sim.model, sim.data, terrain.id, origin, vertical_down, None)
        assert distance >= 0.0
        assert origin[2] - distance == pytest.approx(env.terrain_world.terrain_z(east, north), abs=0.002)

    hit = np.full(1, -1, dtype=np.int32)
    groups = np.array([1, 0, 0, 0, 0, 0], dtype=np.uint8)
    origin = np.array([*LEDGE_XY, 3000.0])
    distance = mujoco.mj_ray(sim.model, sim.data, origin, vertical_down, groups, True, -1, hit, None)
    assert hit[0] == sim.model.geom("launch_ledge").id
    assert origin[2] - distance == pytest.approx(LEDGE_TOP_M, abs=1e-7)


def test_cirque_release_is_an_initial_condition_in_enu():
    env = northwest_cirque_environment()
    cfg = harpie_zipline_concept_config()
    sim = HarpieMuJoCoSimulator(env, cfg, flight_idle_staged=False, release_speed_m_s=4.0)
    assert sim.data.time == 0.0
    assert env.launch_downrange_m(*sim.com_world_m()[:2]) > env.launch_edge_downrange_m
    assert np.allclose(sim.com_velocity_world_m_s()[:2], 4.0 * np.asarray(env.launch_direction_enu)[:2])
    assert sim.contact_summary()["ncon"] == 0
    res = sim.run_base_jump_mission(duration_s=0.25)
    assert res.release_speed_m_s == 4.0
    assert res.simulated_duration_s == 0.25
    assert res.timestep_s == 0.0025
    assert res.clearance_coverage_complete is True
    assert res.min_agl_m > 0.0
    assert res.terrain_contact_time_s is None
    assert res.grounded_pushoff_steps == res.airborne_pushoff_steps == 0
    assert res.terrain_impact_after_jump is False


def test_cirque_headwind_uses_air_mass_flight_path_angle():
    calm = northwest_cirque_environment()
    forward = np.asarray(calm.launch_direction_enu)
    env = northwest_cirque_environment(steady_wind_enu_m_s=(*(-10.0 * forward), 0.0))
    sim = HarpieMuJoCoSimulator(env, harpie_zipline_concept_config(), release_speed_m_s=4.0)
    joint = sim.model.joint("harpie_free")
    sim.data.qvel[int(joint.dofadr[0]) + 2] = -12.0
    mujoco.mj_forward(sim.model, sim.data)

    obs = sim.read_onboard_sensors()
    assert obs["airspeed_m_s"] == pytest.approx(math.hypot(14.0, 12.0))
    assert obs["air_gamma_rad"] == pytest.approx(math.atan2(-12.0, 14.0))


def test_ledge_standing_archimedes_equilibrium_and_imu_1g():
    """Standing on Northwest Cirque ledge obeys exact N_ledge + F_buoyancy == m*g, v == 0, IMU Gz == +1.0 g."""
    env = northwest_cirque_environment()
    cfg = dataclasses.replace(harpie_mk2_ground_up_config(), powered_flight_enabled=False)
    sim = HarpieMuJoCoSimulator(env, cfg, flight_idle_staged=False)
    for _ in range(round(1.0 / sim.model.opt.timestep)):
        sim.step(None)
    con = sim.contact_summary()
    vel = sim.com_velocity_world_m_s()
    weight_n = sim.total_mass_kg() * GRAVITY_M_S2
    buoy_n = sim._last_buoyancy_n
    assert con["ncon"] >= 4
    assert float(np.linalg.norm(vel)) < 0.01
    assert math.isclose(con["ledge_normal_n"] + buoy_n, weight_n, abs_tol=2.0)
    assert math.isclose(sim._last_g_loads["gz"], 1.0, abs_tol=0.02)
    assert abs(sim._last_g_loads["gx"]) < 0.02


def test_negative_controls_prove_no_magic_forces():
    env = synthetic_cirque_environment()
    cfg = harpie_mk2_ground_up_config()

    # 1. Power-off freefall: strictly zero thrust, zero airborne push-off, cannot sustain level flight
    sim_off = HarpieMuJoCoSimulator(env, dataclasses.replace(cfg, powered_flight_enabled=False), flight_idle_staged=False, release_speed_m_s=4.0)
    res_off = sim_off.run_base_jump_mission(duration_s=12.0, sample_interval_s=0.2)
    assert res_off.reached_straight_and_level is False
    assert res_off.airborne_pushoff_steps == 0
    assert max(r["total_thrust_n"] for r in res_off.telemetry) == 0.0
    assert res_off.pullout_altitude_loss_m > 300.0

    # 2. Locked TVC + no elevons: cannot pull out into straight-and-level flight
    cfg_locked = dataclasses.replace(cfg, tvc_pitch_limit_deg=0.0, tvc_yaw_limit_deg=0.0, elevon_area_fraction=0.0, elevon_max_deg=0.0)
    sim_locked = HarpieMuJoCoSimulator(env, cfg_locked, release_speed_m_s=4.0)
    res_locked = sim_locked.run_base_jump_mission(duration_s=18.0, sample_interval_s=0.2)
    assert res_locked.reached_straight_and_level is False
    assert res_locked.airborne_pushoff_steps == 0

    # 3. Harpy-01 archive 0.636 m2 baseline: fails to level out
    sim_old = HarpieMuJoCoSimulator(env, harpy_01_archive_baseline_config(), release_speed_m_s=4.0)
    res_old = sim_old.run_base_jump_mission(duration_s=20.0, sample_interval_s=0.2)
    assert res_old.reached_straight_and_level is False
    assert res_old.airborne_pushoff_steps == 0


def test_full_base_jump_vectored_pitch_up_to_straight_and_level_nominal():
    """Historical controller regression: synthetic 2,177 m BASE jump -> straight & level."""
    sim = HarpieMuJoCoSimulator(synthetic_cirque_environment(), harpie_mk2_ground_up_config(), release_speed_m_s=4.0)
    res = sim.run_base_jump_mission(duration_s=32.0, sample_interval_s=0.10)

    assert res.phases_visited[-3:] == ["exit_and_dive", "vectored_pitch_up", "straight_and_level"]
    assert res.reached_straight_and_level is True
    assert res.airborne_pushoff_steps == 0
    assert res.grounded_pushoff_steps == 0
    assert res.level_hold_duration_s >= 14.0
    assert res.level_altitude_std_m < 3.0
    assert res.level_max_abs_vz_m_s < 1.0
    assert res.level_max_abs_gamma_deg < 1.2
    assert res.level_max_abs_roll_deg < 1.0
    assert 48.0 <= res.level_mean_airspeed_m_s <= 58.0
    assert res.min_agl_m > 1200.0
    assert res.stayed_within_simulation_load_limits is True
    assert res.stayed_within_6g_structural_limit is True
    assert res.terrain_impact_after_jump is False
    assert res.peak_munk_moment_nm > 60.0
    assert res.fuel_burned_kg > 0.3
    assert math.isclose(res.total_mass_initial_kg - res.total_mass_final_kg, res.fuel_burned_kg, abs_tol=1e-3)


def test_pure_tvc_only_zero_elevons_achieves_tight_straight_and_level():
    """Pure C/SiC vectored thrust with ZERO elevons achieves tight straight-and-level flight."""
    cfg_pure = dataclasses.replace(harpie_mk2_ground_up_config(), elevon_area_fraction=0.0, elevon_max_deg=0.0)
    sim = HarpieMuJoCoSimulator(synthetic_cirque_environment(), cfg_pure, release_speed_m_s=4.0)
    res = sim.run_base_jump_mission(duration_s=35.0, sample_interval_s=0.10)

    assert res.reached_straight_and_level is True
    assert res.airborne_pushoff_steps == 0
    assert res.level_hold_duration_s >= 15.0
    assert res.level_altitude_std_m < 2.0
    assert res.level_max_abs_vz_m_s < 1.5
    assert res.level_max_abs_gamma_deg < 1.5
    assert res.stayed_within_simulation_load_limits is True
    assert res.terrain_impact_after_jump is False


def test_heading_110_deg_360_azimuth_invariant_coordinated_turn():
    """Proves pitch/roll/yaw controller has zero 90-deg heading singularity during a 110-deg turn."""
    cfg = harpie_mk2_ground_up_config()
    fcs = HarpieFlightController(cfg, target_heading_rad=math.radians(110.0))
    sim = HarpieMuJoCoSimulator(synthetic_cirque_environment(), cfg, release_speed_m_s=4.0)
    res = sim.run_base_jump_mission(duration_s=45.0, controller=fcs, sample_interval_s=0.10)

    assert res.reached_straight_and_level is True
    assert res.airborne_pushoff_steps == 0
    assert res.level_altitude_std_m < 3.0
    assert res.level_max_abs_vz_m_s < 1.5
    assert res.telemetry[-1]["yaw_deg"] > 95.0
    assert res.stayed_within_simulation_load_limits is True
    assert res.terrain_impact_after_jump is False


@pytest.mark.parametrize(
    "case_name,env_fn,cfg_fn,idle,flameouts,jams,sensor_fn",
    [
        ("high_alt_3200m", clear_drop_3000m_environment, harpie_mk2_ground_up_config, True, None, None, None),
        (
            "crosswind_gust",
            lambda: synthetic_cirque_environment(
                steady_wind_enu_m_s=(0.0, 8.0, 0.0),
                gust_amplitude_enu_m_s=(0.0, 4.0, -5.0),
                gust_start_s=16.0,
                gust_duration_s=3.0,
            ),
            harpie_mk2_ground_up_config,
            True,
            None,
            None,
            None,
        ),
        ("low_fuel_cg_shift", synthetic_cirque_environment, lambda: harpie_mk2_ground_up_config(fuel_load_kg=1.5), True, None, None, None),
        ("cold_start_low_idle", synthetic_cirque_environment, harpie_mk2_ground_up_config, False, None, None, None),
        ("mid_pullout_aft_flameout", synthetic_cirque_environment, harpie_mk2_ground_up_config, True, [(6.0, "aft_right")], None, None),
        ("mid_pullout_arm_flameout", synthetic_cirque_environment, harpie_mk2_ground_up_config, True, [(6.0, "arm_right")], None, None),
        ("tvc_pitch_jam_8deg", synthetic_cirque_environment, harpie_mk2_ground_up_config, True, None, [(8.0, "aft_right", math.radians(8.0))], None),
        (
            "worst_case_flameout_wind_gust_imu_16ms",
            lambda: synthetic_cirque_environment(
                steady_wind_enu_m_s=(0.0, 10.0, 0.0),
                gust_amplitude_enu_m_s=(0.0, 5.0, -6.0),
                gust_start_s=14.0,
                gust_duration_s=3.0,
            ),
            harpie_mk2_ground_up_config,
            True,
            [(6.0, "aft_right")],
            None,
            lambda: hg4930_realistic_sensor_config(transport_delay_s=0.016, seed=42),
        ),
    ],
)
def test_edge_case_flight_missions(case_name, env_fn, cfg_fn, idle, flameouts, jams, sensor_fn):
    scfg = sensor_fn() if sensor_fn is not None else None
    sim = HarpieMuJoCoSimulator(env_fn(), cfg_fn(), flight_idle_staged=idle, sensor_config=scfg, release_speed_m_s=4.0)
    res = sim.run_base_jump_mission(duration_s=35.0, sample_interval_s=0.10, flameout_events=flameouts, tvc_jam_events=jams)
    assert res.reached_straight_and_level is True, f"{case_name} failed to achieve straight-and-level flight"
    assert res.airborne_pushoff_steps == 0, f"{case_name} applied mid-air launch force"
    assert res.level_hold_duration_s >= 12.0
    assert res.level_altitude_std_m < 4.0
    assert res.level_max_abs_roll_deg < 3.0
    assert res.stayed_within_simulation_load_limits is True
    assert res.terrain_impact_after_jump is False
