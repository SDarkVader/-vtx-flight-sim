"""Pinned Harpie Vaderland 3D/MuJoCo revision manifest, loader, and SHA-256 verifier."""

from __future__ import annotations

import hashlib
import json
import math
from pathlib import Path
import struct

import mujoco
import numpy as np

REPO_ROOT = Path(__file__).resolve().parents[2]
PINNED_MANIFEST_PATH = REPO_ROOT / "inputs" / "harpie_pinned_model.json"
PINNED_HARPIE_REVISION = "harpie-vaderland-r1-20261130"
PINNED_HARPIE_VARIANT = "harpie_vaderland"


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def pinned_harpie_manifest() -> dict:
    return json.loads(PINNED_MANIFEST_PATH.read_text(encoding="utf-8"))


def pinned_harpie_xml_path() -> Path:
    manifest = pinned_harpie_manifest()
    return REPO_ROOT / manifest["model_xml_path"]


def pinned_harpie_glb_path() -> Path:
    manifest = pinned_harpie_manifest()
    return REPO_ROOT / manifest["glb_path"]


def pinned_harpie_blend_path() -> Path:
    manifest = pinned_harpie_manifest()
    return REPO_ROOT / manifest["blend_path"]


def load_pinned_harpie_spec() -> mujoco.MjSpec:
    return mujoco.MjSpec.from_file(str(pinned_harpie_xml_path()))


def inspect_glb_header(path: Path) -> dict:
    raw = path.read_bytes()
    magic, version, length = struct.unpack_from("<4sII", raw, 0)
    if magic != b"glTF" or version != 2:
        raise ValueError(f"Invalid glTF 2.0 binary header in {path}")
    json_len, json_type = struct.unpack_from("<II", raw, 12)
    if json_type != 0x4E4F534A:
        raise ValueError(f"Missing JSON chunk in {path}")
    gltf = json.loads(raw[20 : 20 + json_len].decode("utf-8"))
    prim_count = sum(len(m.get("primitives", ())) for m in gltf.get("meshes", ()))
    return {
        "bytes": length,
        "nodes": len(gltf.get("nodes", ())),
        "meshes": len(gltf.get("meshes", ())),
        "primitives": prim_count,
        "materials": len(gltf.get("materials", ())),
        "textures": len(gltf.get("textures", ())),
    }


def verify_pinned_harpie_identity() -> dict:
    """Verify SHA-256 artifact pins, MuJoCo physics invariants, and GLB hierarchy."""
    manifest = pinned_harpie_manifest()
    mismatches = []

    for entry in manifest["artifacts"]:
        rel = entry["path"]
        expected = entry["sha256"].lower()
        candidate = REPO_ROOT / rel
        actual = _sha256_file(candidate) if candidate.is_file() else None
        if actual != expected:
            mismatches.append({"path": rel, "expected": expected, "actual": actual})

    xml_path = REPO_ROOT / manifest["model_xml_path"]
    spec = mujoco.MjSpec.from_file(str(xml_path))
    model = spec.compile()
    data = mujoco.MjData(model)
    mujoco.mj_forward(model, data)

    total_mass = float(np.sum(model.body_mass[1:]))
    n_bodies = int(model.nbody - 1)
    n_joints = int(model.njnt)
    n_actuators = int(model.nu)
    has_freejoint = any(model.jnt_type[j] == mujoco.mjtJoint.mjJNT_FREE for j in range(model.njnt))
    n_vis = sum(1 for g in range(model.ngeom) if int(model.geom_group[g]) == 2)
    n_col = sum(1 for g in range(model.ngeom) if int(model.geom_group[g]) == 3)
    n_sites_g4 = sum(1 for s in range(model.nsite) if int(model.site_group[s]) == 4)

    expected_spec = manifest["physics_invariants"]
    if not math.isclose(total_mass, float(expected_spec["total_mass_kg"]), abs_tol=1e-4):
        mismatches.append({"field": "total_mass_kg", "expected": expected_spec["total_mass_kg"], "actual": total_mass})
    if n_bodies != int(expected_spec["bodies"]):
        mismatches.append({"field": "bodies", "expected": expected_spec["bodies"], "actual": n_bodies})
    if n_joints != int(expected_spec["internal_joints"]):
        mismatches.append({"field": "internal_joints", "expected": expected_spec["internal_joints"], "actual": n_joints})
    if n_actuators != int(expected_spec["actuators"]):
        mismatches.append({"field": "actuators", "expected": expected_spec["actuators"], "actual": n_actuators})
    if has_freejoint:
        mismatches.append({"field": "has_freejoint", "expected": False, "actual": True})
    if n_vis != int(expected_spec["visual_geoms"]):
        mismatches.append({"field": "visual_geoms", "expected": expected_spec["visual_geoms"], "actual": n_vis})
    if n_col != int(expected_spec["collision_geoms"]):
        mismatches.append({"field": "collision_geoms", "expected": expected_spec["collision_geoms"], "actual": n_col})
    if n_sites_g4 != int(expected_spec["semantic_sites"]):
        mismatches.append({"field": "semantic_sites", "expected": expected_spec["semantic_sites"], "actual": n_sites_g4})

    glb_info = inspect_glb_header(REPO_ROOT / manifest["glb_path"])
    for key in ("nodes", "primitives", "materials", "textures"):
        if glb_info[key] != int(manifest["glb_invariants"][key]):
            mismatches.append({"field": f"glb_{key}", "expected": manifest["glb_invariants"][key], "actual": glb_info[key]})

    return {
        "verified": len(mismatches) == 0,
        "revision_id": manifest["revision_id"],
        "pinned_variant": manifest["pinned_variant"],
        "total_mass_kg": total_mass,
        "bodies": n_bodies,
        "internal_joints": n_joints,
        "actuators": n_actuators,
        "visual_geoms": n_vis,
        "collision_geoms": n_col,
        "semantic_sites": n_sites_g4,
        "glb": glb_info,
        "mismatches": mismatches,
    }
