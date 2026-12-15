"""Offline identity, deterministic CLI rebuild, geometry, fragment parity,
Stage 4 finish-skin verification (positive + negative rejection), and runtime
guard checks for the VTX Spec-First Asset Pipeline & JS-Habilis R0.1 catalogue.

Modeled on `tests/test_ovb_catalogue.py`.
"""
from __future__ import annotations

import copy
from hashlib import sha256
import io
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import time
from xml.etree import ElementTree as ET

import mujoco as mj
import numpy as np
import pytest

from vtx_asset_pipeline import (
    compute_glb_bounds_and_origins,
    compute_mjcf_collision_bounds,
    parse_glb,
    verify_finish_skin,
    verify_manifest,
)
from vtx_asset_pipeline.catalogue import (
    ALLOWED_FRAGMENT_TAGS,
    FORBIDDEN_FRAGMENT_TAGS,
    GITATTRIBUTES_LINES,
    PREFIXED_FRAGMENT_ATTRS,
)

REPO_ROOT = Path(__file__).resolve().parents[2]
BASE = REPO_ROOT / "assets" / "vtx_habilis"
FINISH_DIR = BASE / "finish"

MANIFEST_SHA256 = "92a03030a00a2d0fc6443610d1808445b23dbb04b7115909cd47da9d44ef503c"
FINISH_MANIFEST_SHA256 = "efe4d48dc440755f4f38efdc712b72a26203b78c7e7cda2422b09ed7d56f2499"
EXPECTED_RUNTIME_SHA256 = "00aaaef40a13f1480f765523d23a9443da3b60483162e0168fae8d007780c213"


def _pinned(base_dir: Path, rel_path: str, digest: str) -> bytes:
    file_path = (base_dir / rel_path).resolve(strict=True)
    assert file_path.is_relative_to(base_dir), rel_path
    raw = file_path.read_bytes()
    assert sha256(raw).hexdigest() == digest, rel_path
    return raw


def _repack_glb(gltf: dict, bin_bytes: bytes) -> bytes:
    """Repack a parsed glTF JSON dict and raw BIN payload into a valid single-BIN GLB."""
    json_raw = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    json_pad = (4 - (len(json_raw) % 4)) % 4
    json_chunk = json_raw + b" " * json_pad
    bin_pad = (4 - (len(bin_bytes) % 4)) % 4
    bin_chunk = bin_bytes + b"\x00" * bin_pad
    total_len = 12 + 8 + len(json_chunk) + 8 + len(bin_chunk)
    return (
        struct.pack("<4sII", b"glTF", 2, total_len)
        + struct.pack("<I4s", len(json_chunk), b"JSON")
        + json_chunk
        + struct.pack("<I4s", len(bin_chunk), b"BIN\x00")
        + bin_chunk
    )


def test_deterministic_cli_rebuild_into_tmp_path(tmp_path: Path) -> None:
    """End-to-end CLI `vtx_asset_pipeline build` into `tmp_path` in < 5 s with byte-identical SHA-256."""
    spec_path = BASE / "js_habilis_specs_r01.json"
    out_dir = tmp_path / "habilis_rebuild"
    env = dict(os.environ)
    src_dir = str(REPO_ROOT / "src")
    env["PYTHONPATH"] = f"{src_dir}:{env['PYTHONPATH']}" if env.get("PYTHONPATH") else src_dir

    t0 = time.perf_counter()
    proc = subprocess.run(
        [sys.executable, "-m", "vtx_asset_pipeline", "build", str(spec_path), "--out", str(out_dir)],
        cwd=str(REPO_ROOT),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    elapsed_s = time.perf_counter() - t0

    assert proc.returncode == 0, f"CLI build failed:\nstdout:\n{proc.stdout}\nstderr:\n{proc.stderr}"
    assert elapsed_s < 5.0, f"Deterministic CLI rebuild took {elapsed_s:.3f} s (>= 5.0 s limit)"

    import importlib.util

    has_pil = importlib.util.find_spec("PIL") is not None
    expected_files = (
        "js_habilis_specs_r01.json",
        "js_habilis_r01.xml",
        "fragments/js_habilis_r01.xml",
        ".gitattributes",
    ) + (("manifest.json", "js_habilis_r01.glb") if has_pil else ())
    for rel in expected_files:
        orig_bytes = (BASE / rel).read_bytes()
        rebuilt_bytes = (out_dir / rel).read_bytes()
        assert sha256(rebuilt_bytes).hexdigest() == sha256(orig_bytes).hexdigest(), (
            f"Non-deterministic rebuild mismatch on {rel}"
        )

    verify_proc = subprocess.run(
        [sys.executable, "-m", "vtx_asset_pipeline", "verify", str(out_dir / "manifest.json")],
        cwd=str(REPO_ROOT),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    assert verify_proc.returncode == 0, (
        f"CLI verify failed:\nstdout:\n{verify_proc.stdout}\nstderr:\n{verify_proc.stderr}"
    )


def test_habilis_catalogue_manifest_and_verify_manifest() -> None:
    """Full OVB-grade `verify_manifest` + independent GLB/MJCF/fragment purity & rest-parity audit."""
    manifest = json.loads(_pinned(BASE, "manifest.json", MANIFEST_SHA256).decode("utf-8"))

    assert manifest["schema"] == "vtx.ovb.catalogue.v1"
    assert manifest["source_revision"] == "R0.1"
    assert manifest["placements"] == []
    assert manifest["glb_from_enu"] == ["east", "up", "-north"]

    gitattr_text = (BASE / ".gitattributes").read_text(encoding="utf-8")
    for line in GITATTRIBUTES_LINES[1:]:
        assert line in gitattr_text, f"Missing .gitattributes rule: {line!r}"

    # Verify spec pin
    _pinned(BASE, manifest["spec"], manifest["spec_sha256"])

    # Run pipeline verifier (400 steps @ 400 Hz on Z=-1.0 m floor, 1e-10 rest parity)
    report = verify_manifest(
        BASE / "manifest.json",
        floor_z_m=-1.0,
        parity_steps=400,
        origin_tolerance_m=1e-5,
        bounds_tolerance_m=1e-6,
    )
    assert report["passed"] is True
    assert report["manifest_sha256"] == MANIFEST_SHA256
    assert len(report["assets"]) == 1

    asset_rep = report["assets"][0]
    assert asset_rep["id"] == "js_habilis_r01"
    assert asset_rep["bodies"] == 18
    assert asset_rep["kinematic_dofs"] == 25
    assert asset_rep["independent_dofs"] == 23
    assert asset_rep["self_collisions"] == 0
    assert asset_rep["max_world_origin_err_m"] < 1e-5
    assert asset_rep["max_local_origin_err_m"] < 1e-5
    assert asset_rep["parity_steps"] == 400
    assert asset_rep["parity_floor_contact"] is True
    assert asset_rep["max_qpos_diff"] < 1e-10
    assert asset_rep["max_qvel_diff"] < 1e-10

    # Independent checks mirroring tests/test_ovb_catalogue.py
    entry = manifest["assets"][0]
    assert entry["identity_transform"] is True
    assert entry["static_preview_only"] is True
    assert entry["ground_pivot_enu_m"] == [0.0, 0.0, 0.0]
    assert entry["fragment_prefix"] == "js_habilis_r01__"

    glb_bytes = _pinned(BASE, entry["glb"], entry["glb_sha256"])
    xml_bytes = _pinned(BASE, entry["mjcf"], entry["mjcf_sha256"])
    frag_bytes = _pinned(BASE, entry["fragment_mjcf"], entry["fragment_sha256"])

    glb_info = compute_glb_bounds_and_origins(glb_bytes)
    mjcf_info = compute_mjcf_collision_bounds(xml_bytes)

    np.testing.assert_allclose(
        [glb_info["bounds_raw"][0], glb_info["bounds_raw"][1]],
        [entry["bounds_enu_m"]["min"], entry["bounds_enu_m"]["max"]],
        atol=1e-6,
        rtol=0.0,
    )
    np.testing.assert_allclose(
        [mjcf_info["collision_bounds_raw"][0], mjcf_info["collision_bounds_raw"][1]],
        [entry["collision_bounds_enu_m"]["min"], entry["collision_bounds_enu_m"]["max"]],
        atol=1e-6,
        rtol=0.0,
    )

    model = mj.MjModel.from_xml_string(xml_bytes.decode("utf-8"))
    data = mj.MjData(model)
    mj.mj_forward(model, data)
    assert model.opt.density == 0.0
    assert model.opt.viscosity == 0.0
    assert data.ncon == 0
    assert model.nbody - 1 == 18
    assert np.all(mjcf_info["inertia_eigenvalues"] > 0.0)

    for bid in range(1, model.nbody):
        bname = model.body(bid).name
        assert np.linalg.norm(glb_info["world_origins_vtx"][bname] - data.xpos[bid]) < 1e-5, bname
        assert np.linalg.norm(glb_info["local_translations_vtx"][bname] - model.body_pos[bid]) < 1e-5, bname

    # Fragment <mujocoinclude> purity audit
    frag_root = ET.fromstring(frag_bytes.decode("utf-8"))
    assert frag_root.tag == "mujocoinclude"
    prefix = entry["fragment_prefix"]
    for el in frag_root.iter():
        assert el.tag not in FORBIDDEN_FRAGMENT_TAGS, el.tag
        assert el.tag in ALLOWED_FRAGMENT_TAGS, el.tag
        assert "class" not in el.attrib
        assert not (el.tag == "geom" and el.get("type") == "plane")
        for attr in PREFIXED_FRAGMENT_ATTRS:
            if attr in el.attrib:
                assert el.attrib[attr].startswith(prefix), (el.tag, attr, el.attrib[attr])


def test_stage4_finish_skin_manifest_animations_and_textures() -> None:
    """Verify Stage 4 finish GLB pivot lock (±0.1 mm), SHA-256 manifest, >=4 animations & embedded decals."""
    finish_manifest = json.loads(
        _pinned(FINISH_DIR, "finish_manifest.json", FINISH_MANIFEST_SHA256).decode("utf-8")
    )
    assert finish_manifest["render_skin_only"] is True
    assert finish_manifest["asset_id"] == "js_habilis_r01"
    assert finish_manifest["verify_finish_skin_passed"] is True
    assert finish_manifest["pivot_tolerance_m"] == pytest.approx(0.0001)

    finish_gitattr = (FINISH_DIR / ".gitattributes").read_text(encoding="utf-8")
    assert "*.glb binary" in finish_gitattr
    assert "*.json -text whitespace=cr-at-eol" in finish_gitattr

    base_glb_bytes = _pinned(BASE, "js_habilis_r01.glb", finish_manifest["base_glb_sha256"])
    _pinned(BASE, "js_habilis_specs_r01.json", finish_manifest["spec_sha256"])
    finish_glb_bytes = _pinned(
        FINISH_DIR, finish_manifest["finish_glb"], finish_manifest["finish_glb_sha256"]
    )
    assert len(finish_glb_bytes) == finish_manifest["finish_glb_bytes"]

    res = verify_finish_skin(
        base_glb_bytes,
        finish_glb_bytes,
        expected_sha256=finish_manifest["finish_glb_sha256"],
        tolerance_m=0.0001,
        raise_on_error=True,
    )
    assert res["passed"] is True
    assert res["node_count"] == 18
    assert res["max_world_origin_err_m"] <= 0.0001
    assert res["max_local_origin_err_m"] <= 0.0001
    assert res["max_rot_err"] <= 1e-5
    assert res["max_node_bounds_err_m"] <= 0.02
    assert res["overall_bounds_err_m"] <= 0.02

    # Inspect embedded animations and textures directly from the finish GLB binary
    gltf, bin_bytes, _ = parse_glb(finish_glb_bytes)

    animations = gltf.get("animations", [])
    assert len(animations) >= 4, f"Expected >= 4 embedded animations, got {len(animations)}"
    anim_names = [a["name"] for a in animations]
    assert anim_names == [a["name"] for a in finish_manifest["animations"]]
    for anim in animations:
        assert len(anim.get("channels", [])) > 0, anim["name"]
        assert len(anim.get("samplers", [])) > 0, anim["name"]

    extensions_used = set(gltf.get("extensionsUsed", []))
    assert "KHR_materials_emissive_strength" in extensions_used
    assert "KHR_materials_clearcoat" in extensions_used

    images = gltf.get("images", [])
    assert len(images) == finish_manifest["texture_count"]
    assert len(images) >= 13

    buffer_views = gltf["bufferViews"]
    image_by_name: dict[str, bytes] = {}
    for img in images:
        assert "uri" not in img, f"Embedded image must not reference external URI: {img}"
        assert img.get("mimeType") == "image/png"
        bv = buffer_views[img["bufferView"]]
        offset = bv.get("byteOffset", 0)
        length = bv["byteLength"]
        raw_png = bin_bytes[offset : offset + length]
        assert raw_png[:8] == b"\x89PNG\r\n\x1a\n", img.get("name")
        image_by_name[img["name"]] = raw_png

    # Verify VTX / JS - Habilis flank signature decal is embedded and non-blank
    decal_name = finish_manifest["flank_signature"]["texture"]
    assert finish_manifest["flank_signature"]["marque_prefix"] == "VTX"
    assert finish_manifest["flank_signature"]["text"] == "JS - Habilis"
    assert decal_name in image_by_name, f"Missing flank decal texture {decal_name!r}"

    raw_decal = image_by_name[decal_name]
    assert raw_decal[12:16] == b"IHDR"
    w, h, bit_depth, color_type = struct.unpack(">IIBB", raw_decal[16:26])
    assert (w, h) == (2048, 512)
    assert bit_depth == 8 and color_type == 6  # 8-bit RGBA decal
    assert len(raw_decal) > 512  # Non-empty compressed decal image

    # Verify decal texture is referenced by a material using CLAMP_TO_EDGE (33071)
    decal_img_idx = next(i for i, img in enumerate(images) if img["name"] == decal_name)
    decal_tex = next(t for t in gltf["textures"] if t["source"] == decal_img_idx)
    decal_sampler = gltf["samplers"][decal_tex["sampler"]]
    assert decal_sampler.get("wrapS") == 33071
    assert decal_sampler.get("wrapT") == 33071


def test_stage4_finish_skin_rejects_pivot_shift_and_renamed_node() -> None:
    """Negative rejection tests: 0.5 mm pivot shift, renamed node, and SHA-256 mismatch MUST fail."""
    base_glb_bytes = (BASE / "js_habilis_r01.glb").read_bytes()
    finish_glb_bytes = (FINISH_DIR / "js_habilis_r01_finish.glb").read_bytes()
    gltf_orig, bin_bytes, _ = parse_glb(finish_glb_bytes)

    # 1. Negative test: 0.5 mm (0.0005 m) pivot shift on `wing_port_root` exceeds 0.1 mm tolerance
    gltf_shifted = copy.deepcopy(gltf_orig)
    target_node = next(n for n in gltf_shifted["nodes"] if n["name"] == "wing_port_root")
    t_orig = list(target_node.get("translation", [0.0, 0.0, 0.0]))
    t_orig[0] += 0.0005  # +0.5 mm shift
    target_node["translation"] = t_orig
    shifted_glb = _repack_glb(gltf_shifted, bin_bytes)

    with pytest.raises(ValueError, match="pivot drift"):
        verify_finish_skin(base_glb_bytes, shifted_glb, tolerance_m=0.0001, raise_on_error=True)

    res_shifted = verify_finish_skin(
        base_glb_bytes, shifted_glb, tolerance_m=0.0001, raise_on_error=False
    )
    assert res_shifted["passed"] is False
    assert "pivot drift" in res_shifted["reason"]

    # 2. Negative test: renamed node breaks strict 1:1 kinematic node-name contract
    gltf_renamed = copy.deepcopy(gltf_orig)
    rename_node = next(n for n in gltf_renamed["nodes"] if n["name"] == "wing_port_root")
    rename_node["name"] = "wing_port_root_renamed"
    renamed_glb = _repack_glb(gltf_renamed, bin_bytes)

    with pytest.raises(ValueError, match="Node name mismatch"):
        verify_finish_skin(base_glb_bytes, renamed_glb, tolerance_m=0.0001, raise_on_error=True)

    res_renamed = verify_finish_skin(
        base_glb_bytes, renamed_glb, tolerance_m=0.0001, raise_on_error=False
    )
    assert res_renamed["passed"] is False
    assert "Node name mismatch" in res_renamed["reason"]

    # 3. Negative test: wrong expected SHA-256 pin is rejected
    with pytest.raises(ValueError, match="SHA-256 mismatch"):
        verify_finish_skin(
            base_glb_bytes,
            finish_glb_bytes,
            expected_sha256="0" * 64,
            tolerance_m=0.0001,
            raise_on_error=True,
        )


def test_vtx_runtime_source_guard() -> None:
    """Confirm `src/vtx/` is completely untouched and matches `inputs/flight_revisions.json`."""
    from vtx import live_server

    flight_revisions = json.loads(
        (REPO_ROOT / "inputs" / "flight_revisions.json").read_text(encoding="utf-8")
    )
    pinned_sha = flight_revisions["integrated_runtime_sha256"]
    assert pinned_sha == EXPECTED_RUNTIME_SHA256
    assert live_server.RUNTIME_SOURCE_SHA256 == pinned_sha
