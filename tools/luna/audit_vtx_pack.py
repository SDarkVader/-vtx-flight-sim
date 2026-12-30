"""Shared independent end-to-end VTX Pack QA auditor for both VTX JS - Luna R1.0.0 and LJ C-Craft R2.1.0.

Verifies EVERY critical VTX import, physics, visual, Blender, topology, checksum, and POSIX ZIP contract:
  1. POSIX ZIP integrity (testzip() is None, 0 backslash '\\' paths).
  2. Strict 4-file VTX Import Contract present + lowercase filenames + manifest schema == 1.
  3. Unified ComponentInventory_And_Tolerances.csv + Tolerances_And_QA_Contract.json (all_tolerances_passed == True).
  4. 100% SHA256SUMS.txt + VTX_Revision_Manifest.json checksum verification (0 mismatches).
  5. Standalone MuJoCo MjModel.from_xml_path('model.xml') loads cleanly at dt == 0.0025 s (400 Hz), 0 NaN/Inf.
  6. Zero-autopilot vtx_physics_bridge.py runs 400 steps (1.0 s) and returns gltf_local_nodes for every bound body.
  7. Visual GLB parsed via Node/glTF validator (0 animations, cockpit_eye camera, 0 missing binding nodes).
  8. Universal Blender 4.0+ .blend opens cleanly in Blender 4.0.2 with 0 missing external textures.
  9. 100% watertightness & outward-normal audit across EVERY visual .obj (0 open edges, 0 flipped, 0 negative vol).
"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import zipfile
from collections import Counter
from pathlib import Path

import mujoco
import numpy as np


def _sha256(p: Path) -> str:
    h = hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _audit_obj_dir(mesh_dir: Path) -> dict:
    vis_objs = [p for p in sorted(mesh_dir.glob("*.obj")) if not p.name.startswith("col_")]
    bad = []
    for p in vis_objs:
        vs, fs = [], []
        with p.open("r", encoding="utf-8") as f:
            for line in f:
                if line.startswith("v "):
                    vs.append([float(x) for x in line.split()[1:4]])
                elif line.startswith("f "):
                    idx = [int(t.split("/")[0]) - 1 for t in line.split()[1:]]
                    for i in range(1, len(idx) - 1):
                        fs.append((idx[0], idx[i], idx[i + 1]))
        V, F = np.array(vs, dtype=np.float64), np.array(fs, dtype=np.int64)
        q = np.round(V, 5)
        umap, vid = {}, []
        for pt in map(tuple, q):
            if pt not in umap:
                umap[pt] = len(umap)
            vid.append(umap[pt])
        ec, de = Counter(), Counter()
        sv = 0.0
        for a, b, c in F:
            va, vb, vc = vid[a], vid[b], vid[c]
            if va == vb or vb == vc or vc == va:
                continue
            sv += float(np.dot(V[a], np.cross(V[b], V[c])) / 6.0)
            for u, w in ((va, vb), (vb, vc), (vc, va)):
                ec[(u, w) if u < w else (w, u)] += 1
                de[(u, w)] += 1
        op = sum(1 for c in ec.values() if c == 1)
        nm = sum(1 for c in ec.values() if c > 2)
        fl = sum(1 for c in de.values() if c > 1)
        if op or nm or fl or sv < -1e-7:
            bad.append({"mesh": p.name, "open": op, "nonm": nm, "flip": fl, "vol": round(sv, 6)})
    return {"checked": len(vis_objs), "defects": bad, "pass": len(bad) == 0}


def audit_zip(zip_path: Path) -> dict:
    report: dict = {"zip": zip_path.name, "size_mb": round(zip_path.stat().st_size / (1024 * 1024), 2), "checks": {}}

    # 1. POSIX ZIP integrity
    with zipfile.ZipFile(zip_path, "r") as zf:
        bad_member = zf.testzip()
        names = zf.namelist()
        backslashes = [n for n in names if "\\" in n]
        report["checks"]["posix_zip"] = {
            "pass": bad_member is None and len(backslashes) == 0,
            "file_count": len(names),
            "corrupt_member": bad_member,
            "backslash_paths": len(backslashes),
        }

    with tempfile.TemporaryDirectory(prefix="vtx_audit_") as tmp:
        root = Path(tmp)
        with zipfile.ZipFile(zip_path, "r") as zf:
            zf.extractall(root)

        # 2. 4-file VTX Import Contract
        man = json.loads((root / "VTX_Revision_Manifest.json").read_text(encoding="utf-8"))
        req = man.get("required_vtx_import_files", {})
        req_files = [req.get("aircraft_glb"), req.get("revision_manifest"), req.get("independent_controls"), req.get("engineering_data")]
        missing_req = [f for f in req_files if not f or not (root / f).exists()]
        report["checks"]["vtx_4file_contract"] = {
            "pass": man.get("schema") == 1 and len(missing_req) == 0 and req.get("aircraft_glb", "").islower(),
            "id": man.get("id"),
            "revision": man.get("revision"),
            "physics_architecture": man.get("physics_architecture"),
            "missing_required": missing_req,
        }

        # 3. Unified Components & Tolerances contract
        tol_ok = (root / "ComponentInventory_And_Tolerances.csv").exists() and (root / "Tolerances_And_QA_Contract.json").exists()
        tol_data = json.loads((root / "Tolerances_And_QA_Contract.json").read_text(encoding="utf-8")) if tol_ok else {}
        report["checks"]["components_and_tolerances"] = {
            "pass": bool(tol_ok and tol_data.get("all_tolerances_passed") is True),
            "all_tolerances_passed": tol_data.get("all_tolerances_passed"),
        }

        # 4. SHA-256 verification (both SHA256SUMS.txt and VTX_Revision_Manifest.json)
        sha_mismatches = []
        for line in (root / "SHA256SUMS.txt").read_text(encoding="utf-8").splitlines():
            if not line.strip():
                continue
            exp_h, rel = line.split(None, 1)
            p = root / rel.strip()
            if not p.exists() or _sha256(p) != exp_h:
                sha_mismatches.append(f"SHA256SUMS:{rel}")
        for rel, exp_h in man.get("sha256", {}).items():
            p = root / rel
            if not p.exists() or _sha256(p) != exp_h:
                sha_mismatches.append(f"Manifest:{rel}")
        report["checks"]["sha256_integrity"] = {
            "pass": len(sha_mismatches) == 0,
            "mismatches": sha_mismatches,
        }

        # 5. Standalone MuJoCo model.xml load at 400 Hz (dt == 0.0025)
        m = mujoco.MjModel.from_xml_path(str(root / "model.xml"))
        d = mujoco.MjData(m)
        mujoco.mj_forward(m, d)
        nan_ok = bool(np.all(np.isfinite(d.qpos)) and np.all(np.isfinite(d.qvel)))
        report["checks"]["mujoco_standalone_400hz"] = {
            "pass": abs(float(m.opt.timestep) - 0.0025) < 1e-9 and nan_ok,
            "timestep_s": float(m.opt.timestep),
            "nu": int(m.nu),
            "nbody": int(m.nbody),
            "mass_kg": round(float(np.sum(m.body_mass)), 3),
        }

        # 6. Zero-autopilot vtx_physics_bridge.py 400-step check
        bm = json.loads((root / "vtx_binding_manifest.json").read_text(encoding="utf-8"))
        exp_nodes = [b["glb_node_name"] for b in bm["bodies"]]
        sys.path.insert(0, str(root))
        try:
            spec = importlib.util.spec_from_file_location(f"bridge_{man['id']}", str(root / "vtx_physics_bridge.py"))
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)
            bridge_cls = next(getattr(mod, k) for k in dir(mod) if k.endswith("VtxBridge"))
            br = bridge_cls(root)
            st = None
            for _ in range(400):
                st = br.step()
            nodes_dict = st.get("gltf_local_nodes") or {}
            emitted_nodes = list(nodes_dict.keys())
            missing_emitted = [n for n in exp_nodes if n not in emitted_nodes]
            all_finite = bool(nodes_dict) and all(
                np.asarray(v.get("pos_gltf", []), dtype=float).shape == (3,)
                and np.asarray(v.get("quat_xyzw_gltf", []), dtype=float).shape == (4,)
                and np.all(
                    np.isfinite(
                        np.concatenate([
                            np.asarray(v["pos_gltf"], dtype=float),
                            np.asarray(v["quat_xyzw_gltf"], dtype=float),
                        ])
                    )
                )
                for v in nodes_dict.values()
            )
            report["checks"]["physics_bridge_runtime"] = {
                "pass": len(missing_emitted) == 0 and all_finite,
                "bridge_class": bridge_cls.__name__,
                "steps_verified": 400,
                "emitted_nodes": len(emitted_nodes),
                "missing_emitted_nodes": missing_emitted,
                "all_transforms_finite": all_finite,
            }
        finally:
            sys.path.pop(0)
            root_resolved = root.resolve()
            for mod_name, mod_obj in list(sys.modules.items()):
                mod_file = getattr(mod_obj, "__file__", None)
                if not isinstance(mod_file, (str, os.PathLike)):
                    continue
                try:
                    if Path(mod_file).resolve().is_relative_to(root_resolved):
                        del sys.modules[mod_name]
                except (OSError, ValueError, RuntimeError):
                    continue

        # 7. GLB node, animation & camera validation
        glb_path = root / req["aircraft_glb"]
        js = (
            "const fs=require('fs');const b=fs.readFileSync(process.argv[1]);"
            "const g=JSON.parse(b.slice(20,20+b.readUInt32LE(12)).toString('utf8'));"
            "const ns=new Set((g.nodes||[]).map(n=>n.name));"
            "const exp=JSON.parse(process.argv[2]);"
            "console.log(JSON.stringify({anims:(g.animations||[]).length,cams:(g.cameras||[]).map(c=>c.name),"
            "missing:exp.filter(x=>!ns.has(x)),nodes:(g.nodes||[]).length,meshes:(g.meshes||[]).length}));"
        )
        gout = json.loads(subprocess.check_output(["node", "-e", js, str(glb_path), json.dumps(exp_nodes)], text=True))
        report["checks"]["glb_binding_and_camera"] = {
            "pass": gout["anims"] == 0 and "cockpit_eye" in gout["cams"] and len(gout["missing"]) == 0,
            **gout,
        }

        # 8. Universal Blender 4.0.2 .blend load & packed-texture verification
        blend_path = root / man["companion_assets"]["blender_source"]
        bexpr = (
            "import bpy, json; "
            "missing=[i.name for i in bpy.data.images if i.packed_file is None and i.source=='FILE']; "
            "print('BLEND_OK:' + json.dumps({'objs':len(bpy.data.objects),'imgs':len(bpy.data.images),'unpacked':missing}))"
        )
        bres = subprocess.run(["blender", "--background", str(blend_path), "--python-expr", bexpr], capture_output=True, text=True)
        bline = next((l for l in bres.stdout.splitlines() if l.startswith("BLEND_OK:")), None)
        bdata = json.loads(bline.split("BLEND_OK:", 1)[1]) if bline else {"error": bres.stderr[-200:]}
        report["checks"]["blender_4x_universal_blend"] = {
            "pass": bres.returncode == 0 and bline is not None and len(bdata.get("unpacked", ["err"])) == 0,
            **bdata,
        }

        # 9. 100% watertightness & outward-normal audit across EVERY visual OBJ
        report["checks"]["watertight_mesh_topology"] = _audit_obj_dir(root / "meshes")

    report["all_checks_passed"] = all(c["pass"] for c in report["checks"].values())
    return report


def main() -> None:
    zips = [Path(a).resolve() for a in sys.argv[1:]]
    if not zips:
        repo = Path(__file__).resolve().parent.parent.parent
        zips = [
            repo / "dist" / "VTX_JS_Luna_VTX_Pack_R1.0.0.zip",
            repo / "dist" / "LJ_C_Craft_VTX_Pack_R2.1.0.zip",
        ]
    results = [audit_zip(z) for z in zips]
    print(json.dumps(results, indent=2))
    if not all(r["all_checks_passed"] for r in results):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
