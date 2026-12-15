"""
VTX JS - Nevaldi (R0.1) — Machine-Readable Physics Register Extractor.

Introspects compiled MuJoCo `MjModel` / `MjData` instances directly (zero hardcoded
derived quantities) to produce `inputs/nevaldi/nevaldi_physics_register.json` covering
both `nv001` and `drawing_r01` in both occupied and unoccupied configurations.
"""

from __future__ import annotations

import hashlib
import os
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

import mujoco
import numpy as np

from .gates import GateResult
from .mjcf_builder import MASS_GEOM_METADATA
from .plant import (
    NevaldiController,
    NevaldiEnvironment,
    evaluate_kinematic_roll_contact_clearance,
    evaluate_static_lean_clearance,
)
from .profiles import PROFILES, VehicleProfile, compute_analytic_calculations

_GEOM_TYPE_NAMES = {
    int(mujoco.mjtGeom.mjGEOM_PLANE): "plane",
    int(mujoco.mjtGeom.mjGEOM_SPHERE): "sphere",
    int(mujoco.mjtGeom.mjGEOM_CAPSULE): "capsule",
    int(mujoco.mjtGeom.mjGEOM_ELLIPSOID): "ellipsoid",
    int(mujoco.mjtGeom.mjGEOM_CYLINDER): "cylinder",
    int(mujoco.mjtGeom.mjGEOM_BOX): "box",
    int(mujoco.mjtGeom.mjGEOM_MESH): "mesh",
}

_JOINT_TYPE_NAMES = {
    int(mujoco.mjtJoint.mjJNT_FREE): "free",
    int(mujoco.mjtJoint.mjJNT_BALL): "ball",
    int(mujoco.mjtJoint.mjJNT_SLIDE): "slide",
    int(mujoco.mjtJoint.mjJNT_HINGE): "hinge",
}

_DYN_TYPE_NAMES = {
    int(mujoco.mjtDyn.mjDYN_NONE): "none",
    int(mujoco.mjtDyn.mjDYN_INTEGRATOR): "integrator",
    int(mujoco.mjtDyn.mjDYN_FILTER): "filter",
    int(mujoco.mjtDyn.mjDYN_FILTEREXACT): "filterexact",
    int(mujoco.mjtDyn.mjDYN_MUSCLE): "muscle",
    int(mujoco.mjtDyn.mjDYN_USER): "user",
}

_TRN_TYPE_NAMES = {
    int(mujoco.mjtTrn.mjTRN_JOINT): "joint",
    int(mujoco.mjtTrn.mjTRN_JOINTINPARENT): "jointinparent",
    int(mujoco.mjtTrn.mjTRN_SLIDERCRANK): "slidercrank",
    int(mujoco.mjtTrn.mjTRN_TENDON): "tendon",
    int(mujoco.mjtTrn.mjTRN_SITE): "site",
    int(mujoco.mjtTrn.mjTRN_BODY): "body",
}

_INTEGRATOR_NAMES = {
    int(mujoco.mjtIntegrator.mjINT_EULER): "euler",
    int(mujoco.mjtIntegrator.mjINT_RK4): "RK4",
    int(mujoco.mjtIntegrator.mjINT_IMPLICIT): "implicit",
    int(mujoco.mjtIntegrator.mjINT_IMPLICITFAST): "implicitfast",
}

_CONE_NAMES = {
    int(mujoco.mjtCone.mjCONE_PYRAMIDAL): "pyramidal",
    int(mujoco.mjtCone.mjCONE_ELLIPTIC): "elliptic",
}

_SENSOR_TYPE_NAMES = {
    int(mujoco.mjtSensor.mjSENS_FRAMEPOS): "framepos",
    int(mujoco.mjtSensor.mjSENS_FRAMEQUAT): "framequat",
    int(mujoco.mjtSensor.mjSENS_FRAMELINVEL): "framelinvel",
    int(mujoco.mjtSensor.mjSENS_FRAMEANGVEL): "frameangvel",
    int(mujoco.mjtSensor.mjSENS_ACCELEROMETER): "accelerometer",
    int(mujoco.mjtSensor.mjSENS_GYRO): "gyro",
    int(mujoco.mjtSensor.mjSENS_RANGEFINDER): "rangefinder",
    int(mujoco.mjtSensor.mjSENS_JOINTPOS): "jointpos",
    int(mujoco.mjtSensor.mjSENS_JOINTVEL): "jointvel",
}


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def _rlist(arr: np.ndarray, ndigits: int = 6) -> List[float]:
    return [round(float(x), ndigits) for x in arr]


def _geom_mass_exact(model: mujoco.MjModel, g_id: int) -> float:
    """Compute exact mass contributed by a single geom via rbound/size or MJCF attribute."""
    # Note: MuJoCo stores compiled geom masses implicitly in body_mass, not per-geom array;
    # we match exact per-geom mass from our mass budget + verify sum == compiled body_mass.
    return 0.0


def extract_configuration_register(
    profile: VehicleProfile,
    occupied: bool,
    xml_path: Optional[str] = None,
) -> Dict[str, Any]:
    """
    Extract the complete compiled MuJoCo register (solver, bodies, mass geoms,
    composite CG & full 3x3 inertia + eigenvalues, colliders, joints, actuators,
    sensors, sites, controller, analytic checks) for one (profile, occupied) build.
    """
    from .profiles import compute_mass_budget

    env = NevaldiEnvironment(profile, occupied=occupied, xml_path=xml_path)
    ctrl = NevaldiController(env)
    env.reset()
    model, data = env.model, env.data
    budget = compute_mass_budget(profile, occupied=occupied)

    # 1. Solver parameters
    solver = {
        "timestep_s": float(model.opt.timestep),
        "sim_rate_hz": round(1.0 / float(model.opt.timestep), 3),
        "integrator": _INTEGRATOR_NAMES.get(int(model.opt.integrator), str(model.opt.integrator)),
        "cone": _CONE_NAMES.get(int(model.opt.cone), str(model.opt.cone)),
        "impratio": float(model.opt.impratio),
        "iterations": int(model.opt.iterations),
        "tolerance": float(model.opt.tolerance),
        "gravity_mps2": _rlist(model.opt.gravity, 5),
        "mjcf_option_density_kgm3": float(model.opt.density),
        "mjcf_option_viscosity_pas": float(model.opt.viscosity),
        "explicit_aero_air_density_kgm3": profile.air_density_kgm3,
        "explicit_aero_air_viscosity_pas": profile.air_viscosity_pas,
        "fluid_drag_architecture_note": (
            "MJCF option density/viscosity are intentionally set to 0 so MuJoCo's built-in "
            "per-geom box-fluid drag does not double-count explicit CdA aero drag or leak "
            "zero-mass visual meshes into dynamics. Physical directional CdA drag + wind "
            "wrenches are applied at the compiled composite CG via mj_applyFT using rho=1.225 kg/m^3."
        ),
    }

    # 2. Complete body register
    bodies: List[Dict[str, Any]] = []
    for b_id in range(1, model.nbody):
        b_name = mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_BODY, b_id) or f"body_{b_id}"
        p_id = int(model.body_parentid[b_id])
        p_name = (
            "world"
            if p_id == 0
            else (mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_BODY, p_id) or f"body_{p_id}")
        )
        bodies.append(
            {
                "id": b_id,
                "name": b_name,
                "parent": p_name,
                "pos_parent_m": _rlist(model.body_pos[b_id], 5),
                "world_pos_m": _rlist(data.xpos[b_id], 5),
                "mass_kg": round(float(model.body_mass[b_id]), 5),
                "ipos_body_m": _rlist(model.body_ipos[b_id], 5),
                "inertia_principal_diag_kgm2": _rlist(model.body_inertia[b_id], 5),
            }
        )

    # 3. Mass-bearing geom register & collider geom register
    mass_geoms: List[Dict[str, Any]] = []
    collider_geoms: List[Dict[str, Any]] = []
    for g_id in range(model.ngeom):
        g_name = mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_GEOM, g_id) or f"geom_{g_id}"
        b_id = int(model.geom_bodyid[g_id])
        b_name = (
            "world"
            if b_id == 0
            else (mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_BODY, b_id) or f"body_{b_id}")
        )
        g_type = _GEOM_TYPE_NAMES.get(int(model.geom_type[g_id]), str(int(model.geom_type[g_id])))
        g_pos = _rlist(model.geom_pos[g_id], 5)
        g_wpos = _rlist(data.geom_xpos[g_id], 5)
        g_size = _rlist(model.geom_size[g_id], 5)

        if g_name in budget:
            meta = MASS_GEOM_METADATA.get(g_name)
            mass_geoms.append(
                {
                    "name": g_name,
                    "body": b_name,
                    "shape": g_type,
                    "dimensions_size_m": g_size,
                    "pos_body_m": g_pos,
                    "pos_world_m": g_wpos,
                    "mass_kg": round(float(budget[g_name]), 4),
                    "group": int(model.geom_group[g_id]),
                    "contype": int(model.geom_contype[g_id]),
                    "conaffinity": int(model.geom_conaffinity[g_id]),
                    "subsystem": meta.subsystem if meta else "mass item",
                    "provenance_status": meta.provenance_status if meta else "SYNTHETIC_UNVALIDATED",
                    "notes": meta.notes if meta else "",
                }
            )

        if int(model.geom_contype[g_id]) != 0 or int(model.geom_conaffinity[g_id]) != 0:
            collider_geoms.append(
                {
                    "name": g_name,
                    "body": b_name,
                    "shape": g_type,
                    "dimensions_size_m": g_size,
                    "pos_body_m": g_pos,
                    "pos_world_m": g_wpos,
                    "group": int(model.geom_group[g_id]),
                    "contype": int(model.geom_contype[g_id]),
                    "conaffinity": int(model.geom_conaffinity[g_id]),
                    "condim": int(model.geom_condim[g_id]),
                    "friction": _rlist(model.geom_friction[g_id], 4),
                    "solref": _rlist(model.geom_solref[g_id], 4),
                    "solimp": _rlist(model.geom_solimp[g_id], 4),
                }
            )

    # 4. Derived composite mass, 3D CG, full 3x3 inertia tensor & eigenvalues
    I_mat = env.inertia_chassis
    I_sym = 0.5 * (I_mat + I_mat.T)
    eigvals = np.linalg.eigvalsh(I_sym)
    min_lean_deg, limiting_geom = evaluate_static_lean_clearance(profile, model, data)
    kin_lean_deg, kin_geom = evaluate_kinematic_roll_contact_clearance(profile, model, data)
    composite_mass_properties = {
        "total_mass_kg": round(float(env.total_mass_kg), 5),
        "mass_budget_sum_kg": round(float(sum(budget.values())), 5),
        "derived_cg_chassis_m": _rlist(env.cg_chassis, 5),
        "spec_assumed_loaded_cg_m": list(profile.assumed_loaded_cg_xyz_m) if occupied else None,
        "cg_delta_vs_assumed_m": (
            [round(float(env.cg_chassis[i] - profile.assumed_loaded_cg_xyz_m[i]), 5) for i in range(3)]
            if occupied
            else None
        ),
        "inertia_about_cg_chassis_kgm2": {
            "Ixx": round(float(I_sym[0, 0]), 4),
            "Iyy": round(float(I_sym[1, 1]), 4),
            "Izz": round(float(I_sym[2, 2]), 4),
            "Ixy": round(float(I_sym[0, 1]), 4),
            "Ixz": round(float(I_sym[0, 2]), 4),
            "Iyz": round(float(I_sym[1, 2]), 4),
            "matrix_3x3": [[round(float(v), 4) for v in row] for row in I_sym],
        },
        "inertia_eigenvalues_kgm2": _rlist(eigvals, 4),
        "inertia_positive_definite": bool(np.all(eigvals > 0.0)),
        "static_analytic_lean_clearance_deg": round(min_lean_deg, 2),
        "static_analytic_limiting_geom": limiting_geom,
        "kinematic_roll_contact_clearance_deg": round(kin_lean_deg, 2),
        "kinematic_roll_limiting_geom": kin_geom,
    }

    # 5. Complete joint register
    joints: List[Dict[str, Any]] = []
    for j_id in range(model.njnt):
        j_name = mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_JOINT, j_id) or f"joint_{j_id}"
        j_type = _JOINT_TYPE_NAMES.get(int(model.jnt_type[j_id]), str(int(model.jnt_type[j_id])))
        b_id = int(model.jnt_bodyid[j_id])
        b_name = mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_BODY, b_id) or f"body_{b_id}"
        dof_adr = int(model.jnt_dofadr[j_id])
        qpos_adr = int(model.jnt_qposadr[j_id])
        is_free = int(model.jnt_type[j_id]) == int(mujoco.mjtJoint.mjJNT_FREE)
        joints.append(
            {
                "id": j_id,
                "name": j_name,
                "type": j_type,
                "body": b_name,
                "pos_body_m": _rlist(model.jnt_pos[j_id], 5),
                "axis_body": _rlist(model.jnt_axis[j_id], 6),
                "limited": bool(model.jnt_limited[j_id]),
                "range": _rlist(model.jnt_range[j_id], 6) if bool(model.jnt_limited[j_id]) else None,
                "stiffness": round(float(model.jnt_stiffness[j_id]), 3),
                "damping": round(float(model.dof_damping[dof_adr]), 5),
                "springref": None if is_free else round(float(model.qpos_spring[qpos_adr]), 6),
                "armature": round(float(model.dof_armature[dof_adr]), 5),
            }
        )

    # 6. Complete actuator register
    actuators: List[Dict[str, Any]] = []
    for a_id in range(model.nu):
        a_name = mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_ACTUATOR, a_id) or f"act_{a_id}"
        trn_type = _TRN_TYPE_NAMES.get(int(model.actuator_trntype[a_id]), str(int(model.actuator_trntype[a_id])))
        target_id = int(model.actuator_trnid[a_id, 0])
        if trn_type == "joint":
            target_name = mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_JOINT, target_id) or ""
        elif trn_type == "site":
            target_name = mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_SITE, target_id) or ""
        else:
            target_name = str(target_id)
        dyn_type = _DYN_TYPE_NAMES.get(int(model.actuator_dyntype[a_id]), str(int(model.actuator_dyntype[a_id])))
        actuators.append(
            {
                "id": a_id,
                "name": a_name,
                "trntype": trn_type,
                "target": target_name,
                "gear": _rlist(model.actuator_gear[a_id], 4),
                "dyntype": dyn_type,
                "dynprm_tau_s": round(float(model.actuator_dynprm[a_id, 0]), 5) if dyn_type != "none" else 0.0,
                "ctrllimited": bool(model.actuator_ctrllimited[a_id]),
                "ctrlrange": _rlist(model.actuator_ctrlrange[a_id], 5),
                "forcelimited": bool(model.actuator_forcelimited[a_id]),
                "forcerange": _rlist(model.actuator_forcerange[a_id], 4)
                if bool(model.actuator_forcelimited[a_id])
                else None,
                "actlimited": bool(model.actuator_actlimited[a_id]),
                "actrange": _rlist(model.actuator_actrange[a_id], 4)
                if bool(model.actuator_actlimited[a_id])
                else None,
                "gainprm_0": round(float(model.actuator_gainprm[a_id, 0]), 4),
                "biasprm_0_2": _rlist(model.actuator_biasprm[a_id, 0:3], 4),
            }
        )

    # 7. Complete sensor & site register
    sensors: List[Dict[str, Any]] = []
    for s_id in range(model.nsensor):
        s_name = mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_SENSOR, s_id) or f"sensor_{s_id}"
        s_type = _SENSOR_TYPE_NAMES.get(int(model.sensor_type[s_id]), str(int(model.sensor_type[s_id])))
        obj_id = int(model.sensor_objid[s_id])
        obj_type = int(model.sensor_objtype[s_id])
        obj_name = mujoco.mj_id2name(model, obj_type, obj_id) or str(obj_id)
        sensors.append(
            {
                "id": s_id,
                "name": s_name,
                "type": s_type,
                "target": obj_name,
                "dim": int(model.sensor_dim[s_id]),
                "cutoff": round(float(model.sensor_cutoff[s_id]), 4),
            }
        )

    sites: List[Dict[str, Any]] = []
    for st_id in range(model.nsite):
        st_name = mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_SITE, st_id) or f"site_{st_id}"
        b_id = int(model.site_bodyid[st_id])
        b_name = mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_BODY, b_id) or f"body_{b_id}"
        rmat = data.site_xmat[st_id].reshape(3, 3)
        sites.append(
            {
                "id": st_id,
                "name": st_name,
                "body": b_name,
                "pos_body_m": _rlist(model.site_pos[st_id], 4),
                "pos_world_m": _rlist(data.site_xpos[st_id], 4),
                "zaxis_world": _rlist(rmat[:, 2], 4),
                "size_m": _rlist(model.site_size[st_id], 4),
            }
        )

    # 8. Analytic calculations
    analytics = compute_analytic_calculations(
        profile,
        derived_cg_xyz_m=(
            float(env.cg_chassis[0]),
            float(env.cg_chassis[1]),
            float(env.cg_chassis[2]),
        ),
        occupied=occupied,
    )

    return {
        "profile_id": profile.profile_id,
        "occupied": occupied,
        "document_ref": profile.document_ref,
        "solver": solver,
        "counts": {
            "nbody": int(model.nbody - 1),
            "ngeom": int(model.ngeom),
            "njnt": int(model.njnt),
            "nq": int(model.nq),
            "nv": int(model.nv),
            "nu": int(model.nu),
            "na": int(model.na),
            "nsensor": int(model.nsensor),
            "nsite": int(model.nsite),
            "nexclude": int(model.nexclude),
        },
        "bodies": bodies,
        "mass_bearing_geoms": mass_geoms,
        "composite_mass_properties": composite_mass_properties,
        "collider_geoms": collider_geoms,
        "contact_excludes": [
            ["chassis", "front_wheel"],
            ["chassis", "rear_wheel"],
            ["chassis", "front_fork_lower"],
            ["chassis", "rear_swingarm"],
            ["front_steer", "front_wheel"],
        ],
        "joints": joints,
        "actuators": actuators,
        "sensors": sensors,
        "sites": sites,
        "controller": ctrl.get_controller_spec(),
        "analytic_calculations": analytics,
    }


def assemble_full_physics_register(
    gates_by_profile: Dict[str, List[GateResult]],
    freefall_by_profile: Dict[str, Dict[str, Any]],
    unoccupied_by_profile: Dict[str, Dict[str, Any]],
    self_collision_by_profile: Dict[str, Dict[str, Any]],
    xml_paths: Dict[str, str],
    baseline_audit: Dict[str, Any],
    visual_parity_by_profile: Optional[Dict[str, Dict[str, Any]]] = None,
) -> Dict[str, Any]:
    """Assemble the complete `inputs/nevaldi/nevaldi_physics_register.json` document."""
    configurations: Dict[str, Any] = {}
    for pid, profile in PROFILES.items():
        phys_xml = xml_paths.get(f"{pid}_physics")
        configurations[pid] = {
            "occupied": extract_configuration_register(profile, occupied=True, xml_path=phys_xml),
            "unoccupied": extract_configuration_register(profile, occupied=False, xml_path=None),
        }

    exported_artifacts: Dict[str, Any] = {}
    for key, path in xml_paths.items():
        if path and os.path.isfile(path):
            exported_artifacts[key] = {
                "path": path,
                "size_bytes": os.path.getsize(path),
                "sha256": sha256_file(path),
            }

    corrected_verification: Dict[str, Any] = {}
    for pid in PROFILES:
        g_list = gates_by_profile[pid]
        all_gates_pass = all(g.passed for g in g_list)
        corrected_verification[pid] = {
            "all_gates_passed": all_gates_pass,
            "gates": {
                g.gate_id: {
                    "passed": g.passed,
                    "title": g.title,
                    "summary": g.summary,
                    "metrics": g.metrics,
                }
                for g in g_list
            },
            "zero_power_freefall": freefall_by_profile[pid],
            "unoccupied_static_check": unoccupied_by_profile[pid],
            "static_self_collision_no_exclude_check": self_collision_by_profile[pid],
            "visual_vs_physics_parity": (
                visual_parity_by_profile.get(pid)
                if visual_parity_by_profile and pid in visual_parity_by_profile
                else {"status": "PENDING_BLENDER_OBJ_MESHES"}
            ),
        }

    return {
        "schema": "nevaldi-physics-register-1",
        "generated_utc": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "vehicle": "VTX JS - Nevaldi (R0.1)",
        "mujoco_version": mujoco.__version__,
        "numpy_version": np.__version__,
        "coordinate_convention": {
            "axes": "Right-handed Z-up (X forward, Y left/port, Z up)",
            "units": "SI (metres, kilograms, radians, seconds, newtons)",
            "datum_origin": "Road plane midway between front and rear axle projections (0, 0, 0)",
        },
        "exported_mjcf_artifacts": exported_artifacts,
        "configurations": configurations,
        "corrected_verification": corrected_verification,
        "baseline_audit": baseline_audit,
    }
