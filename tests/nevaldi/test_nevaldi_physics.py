"""
VTX JS - Nevaldi (R0.1) — Comprehensive 400 Hz MuJoCo Physics Verification Test Suite.

Verifies:
  1. Solver invariants (400 Hz exact, implicitfast, elliptic cone, impratio=5, unlocked 6-DOF freejoint).
  2. Geometry-derived mass, 3D CG, and positive-definite full 3x3 inertia (occupied & unoccupied).
  3. Zero static and full-steer hull-to-tyre overlap (even without <contact><exclude>).
  4. Static analytic and direct MuJoCo kinematic roll-contact lean clearance >= target_lean_deg.
  5. Zero-power freefall test from z = 5.0 m matching -g within < 0.5% (aero) / < 0.01% (vacuum).
  6. Unoccupied static load settling (215 kg nv001 / 235 kg drawing_r01).
  7. Full automated acceptance gates G01-G05 PASS on both nv001 and drawing_r01.
  8. Machine-readable parameter & physics register JSON completeness and XML SHA-256 integrity.
  9. Bit-for-bit (< 1e-12) physics-only vs sculpted-OBJ visual-mesh-attached equivalence
     (always tested with a synthetic OBJ mesh, plus live-tested on exported visual XMLs once
     blender-artist's sculpted OBJ meshes are present).
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

import mujoco
import numpy as np
import pytest

REPO_ROOT = Path(__file__).resolve().parents[2]
SRC_DIR = REPO_ROOT / "src"
if str(SRC_DIR) not in sys.path:
    sys.path.insert(0, str(SRC_DIR))

from vtx.nevaldi import (
    PROFILES,
    NevaldiEnvironment,
    VisualMeshAttachment,
    build_nevaldi_mjcf,
    evaluate_kinematic_roll_contact_clearance,
    evaluate_static_lean_clearance,
    run_acceptance_gates,
    run_static_self_collision_check,
    run_unoccupied_check,
    run_visual_parity_check,
    run_zero_power_freefall_check,
    sha256_file,
)


@pytest.mark.parametrize("profile_id", ["nv001", "drawing_r01"])
def test_solver_and_kinematic_invariants(profile_id: str) -> None:
    profile = PROFILES[profile_id]
    env = NevaldiEnvironment(profile, occupied=True)
    m = env.model

    # Exact 400 Hz, implicitfast, elliptic cone, impratio=5, zero passive box-fluid drag
    assert abs(m.opt.timestep - 0.0025) < 1e-12
    assert int(m.opt.integrator) == int(mujoco.mjtIntegrator.mjINT_IMPLICITFAST)
    assert int(m.opt.cone) == int(mujoco.mjtCone.mjCONE_ELLIPTIC)
    assert abs(m.opt.impratio - 5.0) < 1e-9
    assert m.opt.density == 0.0
    assert m.opt.viscosity == 0.0

    # Unlocked 6-DOF freejoint on chassis + 5 articulated DOFs (steer, susp_f, fw, susp_r, rw)
    j_root = mujoco.mj_name2id(m, mujoco.mjtObj.mjOBJ_JOINT, "root_free")
    assert j_root >= 0
    assert int(m.jnt_type[j_root]) == int(mujoco.mjtJoint.mjJNT_FREE)
    assert m.nq == 12
    assert m.nv == 11

    # Exact occupied mass & positive-definite full 3x3 inertia tensor
    assert abs(env.total_mass_kg - profile.loaded_mass_kg) < 1e-3
    I_sym = 0.5 * (env.inertia_chassis + env.inertia_chassis.T)
    eigvals = np.linalg.eigvalsh(I_sym)
    assert np.all(eigvals > 0.0), f"Non-PD inertia eigenvalues: {eigvals}"


@pytest.mark.parametrize("profile_id", ["nv001", "drawing_r01"])
def test_zero_static_and_steer_self_collision_without_excludes(profile_id: str) -> None:
    profile = PROFILES[profile_id]
    res = run_static_self_collision_check(profile, occupied=True)
    assert res["passed"], f"Self-collision detected without excludes: {res}"


@pytest.mark.parametrize("profile_id", ["nv001", "drawing_r01"])
def test_static_and_kinematic_lean_clearance(profile_id: str) -> None:
    profile = PROFILES[profile_id]
    env = NevaldiEnvironment(profile, occupied=True)
    env.reset()
    analytic_deg, _ = evaluate_static_lean_clearance(profile, env.model, env.data)
    kin_deg, _ = evaluate_kinematic_roll_contact_clearance(profile, env.model, env.data)
    assert analytic_deg >= profile.target_lean_deg
    assert kin_deg >= profile.target_lean_deg


@pytest.mark.parametrize("profile_id", ["nv001", "drawing_r01"])
def test_zero_power_freefall(profile_id: str) -> None:
    profile = PROFILES[profile_id]
    res = run_zero_power_freefall_check(profile, occupied=True, drop_height_m=5.0, duration_s=0.25)
    assert res["passed"], f"Freefall failed: {res}"
    assert res["with_aero_err_pct"] < 0.5
    assert res["vacuum_err_pct"] < 0.01


@pytest.mark.parametrize("profile_id", ["nv001", "drawing_r01"])
def test_unoccupied_vehicle_mass_inertia_and_settling(profile_id: str) -> None:
    profile = PROFILES[profile_id]
    res = run_unoccupied_check(profile)
    assert res["passed"], f"Unoccupied check failed: {res}"
    assert abs(res["mass_kg"] - profile.vehicle_mass_kg) < 1e-3
    assert res["inertia_positive_definite"] is True
    assert res["hull_contacts"] == 0


@pytest.mark.parametrize("profile_id", ["nv001", "drawing_r01"])
def test_all_acceptance_gates_g01_through_g05_pass(profile_id: str) -> None:
    profile = PROFILES[profile_id]
    phys_xml = REPO_ROOT / "assets" / "derived" / "nevaldi" / "mujoco" / f"nevaldi_{profile_id}_physics.xml"
    xml_path = str(phys_xml) if phys_xml.is_file() else None
    results = run_acceptance_gates(profile, occupied=True, xml_path=xml_path)
    assert len(results) == 5
    for r in results:
        assert r.passed, f"{profile_id} {r.gate_id} FAILED: {r.summary}"
        if "hull_contacts" in r.metrics:
            assert r.metrics["hull_contacts"] == 0


def test_synthetic_obj_visual_mesh_bit_for_bit_parity(tmp_path: Path) -> None:
    """Always verify our visual-mesh attachment pipeline preserves exact 0.0 physics parity."""
    profile = PROFILES["nv001"]
    obj_file = tmp_path / "chassis_teal_carbon.obj"
    obj_file.write_text(
        "v -0.6 -0.2 0.4\nv 0.6 -0.2 0.4\nv 0.6 0.2 0.4\nv -0.6 0.2 0.4\n"
        "v -0.6 -0.2 0.8\nv 0.6 -0.2 0.8\nv 0.6 0.2 0.8\nv -0.6 0.2 0.8\n"
        "f 1 2 3 4\nf 5 8 7 6\nf 1 5 6 2\nf 2 6 7 3\nf 3 7 8 4\nf 4 8 5 1\n",
        encoding="utf-8",
    )
    phys_xml = tmp_path / "phys.xml"
    vis_xml = tmp_path / "vis.xml"
    phys_xml.write_text(build_nevaldi_mjcf(profile, occupied=True), encoding="utf-8")
    vis_xml.write_text(
        build_nevaldi_mjcf(
            profile,
            occupied=True,
            visual_meshes=[
                VisualMeshAttachment(
                    body_name="chassis",
                    mesh_name="chassis_teal_carbon",
                    file_rel="chassis_teal_carbon.obj",
                    geom_class="vis_teal_carbon",
                )
            ],
            meshdir=str(tmp_path),
        ),
        encoding="utf-8",
    )
    parity = run_visual_parity_check(profile, str(phys_xml), str(vis_xml), sim_duration_s=2.0)
    assert parity["passed"], f"Synthetic OBJ parity failed: {parity}"
    assert parity["mass_abs_diff_kg"] == 0.0
    assert parity["cg_max_abs_diff_m"] == 0.0
    assert parity["inertia_max_abs_diff_kgm2"] == 0.0
    assert parity["trajectory_max_qpos_diff"] < 1e-12
    assert parity["trajectory_max_qvel_diff"] < 1e-12


@pytest.mark.parametrize("profile_id", ["nv001", "drawing_r01"])
def test_exported_sculpted_visual_xml_bit_for_bit_parity(profile_id: str) -> None:
    """When blender-artist's sculpted OBJ visual XML exists, prove bit-for-bit parity."""
    mujoco_dir = REPO_ROOT / "assets" / "derived" / "nevaldi" / "mujoco"
    phys_xml = mujoco_dir / f"nevaldi_{profile_id}_physics.xml"
    vis_xml = mujoco_dir / f"nevaldi_{profile_id}_visual.xml"
    if not vis_xml.is_file():
        pytest.skip(f"{vis_xml.name} not generated yet (waiting on blender-artist OBJ meshes)")

    # Verify every attached mesh geom has zero collision, zero mass, group 0
    m_vis = mujoco.MjModel.from_xml_path(str(vis_xml))
    mesh_geoms = [
        g for g in range(m_vis.ngeom) if int(m_vis.geom_type[g]) == int(mujoco.mjtGeom.mjGEOM_MESH)
    ]
    assert len(mesh_geoms) > 0, "Visual XML contains zero attached OBJ mesh geoms!"
    for g in mesh_geoms:
        assert int(m_vis.geom_contype[g]) == 0
        assert int(m_vis.geom_conaffinity[g]) == 0
        assert int(m_vis.geom_group[g]) == 0

    parity = run_visual_parity_check(PROFILES[profile_id], str(phys_xml), str(vis_xml), sim_duration_s=6.0)
    assert parity["passed"], f"Visual-vs-physics parity failed for {profile_id}: {parity}"
    assert parity["mass_abs_diff_kg"] < 1e-12
    assert parity["cg_max_abs_diff_m"] < 1e-12
    assert parity["inertia_max_abs_diff_kgm2"] < 1e-12
    assert parity["trajectory_max_qpos_diff"] < 1e-12
    assert parity["trajectory_max_qvel_diff"] < 1e-12


def test_exported_parameters_and_physics_register_integrity() -> None:
    params_path = REPO_ROOT / "inputs" / "nevaldi" / "nevaldi_parameters_r01.json"
    reg_path = REPO_ROOT / "inputs" / "nevaldi" / "nevaldi_physics_register.json"
    assert params_path.is_file(), "Missing inputs/nevaldi/nevaldi_parameters_r01.json"
    assert reg_path.is_file(), "Missing inputs/nevaldi/nevaldi_physics_register.json"

    params = json.loads(params_path.read_text(encoding="utf-8"))
    reg = json.loads(reg_path.read_text(encoding="utf-8"))

    assert params["schema"] == "nevaldi-parameters-r01-1"
    assert set(params["profiles"].keys()) == {"nv001", "drawing_r01"}

    assert reg["schema"] == "nevaldi-physics-register-1"
    assert "baseline_audit" in reg and len(reg["baseline_audit"]["root_causes_identified"]) >= 3
    for pid in ("nv001", "drawing_r01"):
        for cfg in ("occupied", "unoccupied"):
            entry = reg["configurations"][pid][cfg]
            assert entry["solver"]["sim_rate_hz"] == 400.0
            assert entry["composite_mass_properties"]["inertia_positive_definite"] is True
            assert len(entry["bodies"]) == 6
            assert len(entry["joints"]) == 6
            assert len(entry["actuators"]) == 10
            assert len(entry["sensors"]) == 15
            assert len(entry["sites"]) == 11
            assert "battery_crate_and_specific_power_audit" in entry["analytic_calculations"]
            assert "cheeseman_bennett_ground_effect" in entry["analytic_calculations"]
        assert reg["corrected_verification"][pid]["all_gates_passed"] is True
        assert reg["corrected_verification"][pid]["zero_power_freefall"]["passed"] is True
        assert reg["corrected_verification"][pid]["unoccupied_static_check"]["passed"] is True

    # Verify SHA-256 of every exported MJCF XML matches disk
    for key, art in reg["exported_mjcf_artifacts"].items():
        p = REPO_ROOT / art["path"]
        assert p.is_file(), f"Missing exported XML for {key}: {p}"
        assert sha256_file(str(p)) == art["sha256"]
