"""Verification tests for the pinned Harpie Vaderland model, media, SSOT & 400 Hz city flight."""

from __future__ import annotations

import importlib.util
import json
import math
from pathlib import Path
import sys

import mujoco
import numpy as np

from harpie_study import (
    PINNED_HARPIE_REVISION,
    PINNED_HARPIE_VARIANT,
    load_pinned_harpie_spec,
    pinned_harpie_glb_path,
    pinned_harpie_manifest,
    pinned_harpie_xml_path,
    verify_pinned_harpie_identity,
)

REPO_ROOT = Path(__file__).resolve().parents[1]


def _load_verify_artifact_module():
    spec = importlib.util.spec_from_file_location(
        "verify_artifact_identity",
        REPO_ROOT / "scripts" / "verify_artifact_identity.py",
    )
    mod = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(mod)
    return mod


def test_pinned_harpie_manifest_and_all_139_artifact_sha256_hashes():
    manifest = pinned_harpie_manifest()
    assert manifest["revision_id"] == PINNED_HARPIE_REVISION
    assert manifest["pinned_variant"] == PINNED_HARPIE_VARIANT
    assert len(manifest["artifacts"]) >= 139

    verifier = _load_verify_artifact_module()
    report = verifier.verify(REPO_ROOT, manifest)
    assert report["match"] is True, [a for a in report["artifacts"] if not a["match"]]

    identity_report = verify_pinned_harpie_identity()
    assert identity_report["verified"] is True, identity_report["mismatches"]
    assert math.isclose(identity_report["total_mass_kg"], 113.0, abs_tol=1e-4)
    assert identity_report["bodies"] == 21
    assert identity_report["internal_joints"] == 19
    assert identity_report["actuators"] == 19
    assert identity_report["visual_geoms"] == 55
    assert identity_report["collision_geoms"] == 33
    assert identity_report["semantic_sites"] == 7
    assert identity_report["glb"]["nodes"] == 76
    assert pinned_harpie_glb_path().is_file()
    assert pinned_harpie_xml_path().is_file()


def test_pinned_harpie_audit_evidence_and_com_rotation_contract():
    audit_json = json.loads(
        (REPO_ROOT / "evidence" / "harpie" / "harpie_vaderland_scenarios.json").read_text(encoding="utf-8")
    )
    for scen_name, scen in audit_json["scenarios"].items():
        assert scen["status"] in ("PASS", "INFO"), f"{scen_name} failed: {scen}"
        assert scen.get("issues", []) == [], f"{scen_name} reported issues: {scen.get('issues')}"

    # Verify free-flight torque impulse rotates strictly about subtree_com (NOT foot-sole root xpos)
    spec = load_pinned_harpie_spec()
    root_body = spec.worldbody.first_body()
    root_body.add_freejoint(name="free")
    spec.option.gravity = [0.0, 0.0, 0.0]
    spec.option.timestep = 0.0025
    spec.option.integrator = mujoco.mjtIntegrator.mjINT_RK4
    model = spec.compile()
    data = mujoco.MjData(model)
    data.qpos[0:3] = [0.0, 0.0, 10.0]
    data.qpos[3:7] = [1.0, 0.0, 0.0, 0.0]
    # Pure pitch angular velocity about +Y through subtree_com: v_origin = -omega x r_com
    mujoco.mj_forward(model, data)
    rid = model.body("harpie_vaderland").id
    com0 = data.subtree_com[rid].copy()
    xpos0 = data.xpos[rid].copy()
    omega_w = np.array([0.0, 2.5, 0.0])
    v_orig = -np.cross(omega_w, com0 - xpos0)
    data.qvel[0:3] = v_orig
    data.qvel[3:6] = omega_w
    mujoco.mj_forward(model, data)
    mujoco.mj_subtreeVel(model, data)
    # Subtract residual articulated-limb linear momentum so initial subtree_linvel == 0
    data.qvel[0:3] -= data.subtree_linvel[rid]

    for _ in range(120):
        mujoco.mj_step(model, data)
    mujoco.mj_forward(model, data)

    com1 = data.subtree_com[rid].copy()
    xpos1 = data.xpos[rid].copy()
    # Center of mass stays stationary (< 0.01 mm) while foot-sole root datum sweeps a large arc (> 0.55 m)!
    assert float(np.linalg.norm(com1 - com0)) < 1e-5
    assert float(np.linalg.norm(xpos1 - xpos0)) > 0.55


def test_city_flight_takeoff_transition_and_wingborne_cruise():
    studio_dir = REPO_ROOT / "tools" / "harpie" / "city_flight_studio"
    added = False
    if str(studio_dir) not in sys.path:
        sys.path.insert(0, str(studio_dir))
        added = True
    try:
        city_world = importlib.import_module("city_world")
        sim_mod = importlib.import_module("sim_plugin")
        # Build scene specification and run 400 Hz physics across Takeoff -> Transition -> City Flight
        spec = mujoco.MjSpec()
        spec.modelname = "harpie_city_flight_test"
        spec.option.timestep = 0.0025
        spec.option.integrator = mujoco.mjtIntegrator.mjINT_IMPLICITFAST
        spec.option.cone = mujoco.mjtCone.mjCONE_ELLIPTIC
        spec.option.impratio = 10.0
        spec.option.gravity = [0.0, 0.0, -9.81]
        city_world.populate_simple_city(spec)

        asset_spec = load_pinned_harpie_spec()
        asset_spec.worldbody.first_body().add_freejoint(name="free")
        frame = spec.worldbody.add_frame(pos=[0.0, 0.0, city_world.PAD_TOP_Z + 0.002], quat=[1.0, 0.0, 0.0, 0.0])
        spec.attach(asset_spec, frame=frame, prefix="harpie_")

        sp = sim_mod.SimPlugin()
        model = spec.compile()
        data = mujoco.MjData(model)
        sp._cache_model_ids(model)
        sp._apply_initial_phase(model, data, "takeoff")

        seen_phases = set()
        airborne_contacts = 0
        max_wingborne = 0.0
        for _ in range(int(14.0 / model.opt.timestep)):
            data.qfrc_applied[:] = 0.0
            sp._step_flight_physics(model, data)
            mujoco.mj_step(model, data)
            seen_phases.add(sp._phase)
            if sp._mission_time > 2.8 and data.ncon > 0:
                airborne_contacts += 1
            max_wingborne = max(max_wingborne, sp._last_step_metrics["wingborne_pct"])

        assert "TAKEOFF" in seen_phases
        assert "TRANSITION" in seen_phases
        assert any(p in seen_phases for p in ("CITY_FLIGHT", "MIDTOWN GATEWAY", "SKYBRIDGE PASS"))
        assert airborne_contacts == 0
        assert max_wingborne >= 95.0
        assert sp._last_step_metrics["ixx"] > 5.0 and sp._last_step_metrics["iyy"] > 5.0
        assert not bool(np.isnan(data.qpos).any() or np.isnan(data.qvel).any())
    finally:
        if added and str(studio_dir) in sys.path:
            sys.path.remove(str(studio_dir))
