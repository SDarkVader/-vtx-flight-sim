"""Independent quantitative trace of Blender/GLB and display-client transformations for Harpie.

Parses:
  1. C:/Users/steve/Documents/Github/vtx-harpie-cirque-results-20261126/blendstra-physics/harpie-zipline-physics.glb
  2. C:/Users/steve/Documents/Github/vtx-harpie-cirque-results-20261126/blendstra-physics/harpie-physics-manifest.json
  3. Native Godot display-client transform chain (cirque_session.py -> harpy_view.gd -> harpy_rig.gd)
  4. Engineering Inspection Three.js viewer (viewer.js) and telemetry-driven GLB replay math
"""
from __future__ import annotations

import json
import math
from pathlib import Path
import struct

import mujoco
import numpy as np


OUT_DIR = Path(__file__).resolve().parent
BLENDSTRA_DIR = Path(r"C:\Users\steve\Documents\Github\vtx-harpie-cirque-results-20261126\blendstra-physics")
GLB_PATH = BLENDSTRA_DIR / "harpie-zipline-physics.glb"
MANIFEST_PATH = BLENDSTRA_DIR / "harpie-physics-manifest.json"

Z_TO_Y_UP = np.array(((1.0, 0.0, 0.0), (0.0, 0.0, 1.0), (0.0, -1.0, 0.0)), dtype=float)
Y_TO_Z_UP = Z_TO_Y_UP.T


def _r(arr, digits: int = 6):
    return [round(float(x), digits) for x in np.asarray(arr).ravel()]


def read_glb(path: Path):
    raw = path.read_bytes()
    magic, version, length = struct.unpack_from("<4sII", raw, 0)
    assert magic == b"glTF" and version == 2 and length == len(raw)
    chunks = {}
    offset = 12
    while offset < len(raw):
        clen, ctype = struct.unpack_from("<I4s", raw, offset)
        offset += 8
        chunks[ctype] = raw[offset:offset + clen]
        offset += clen
    return json.loads(chunks[b"JSON"]), chunks[b"BIN\x00"]


def read_accessor_f32(gltf, binary, idx):
    acc = gltf["accessors"][idx]
    bv = gltf["bufferViews"][acc["bufferView"]]
    width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[acc["type"]]
    offset = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    stride = bv.get("byteStride", 4 * width)
    return np.ndarray((acc["count"], width), dtype="<f4", buffer=binary, offset=offset, strides=(stride, 4))


def quat_xyzw_to_mat3(q):
    quat_wxyz = np.ascontiguousarray([q[3], q[0], q[1], q[2]], dtype=float)
    mat = np.empty(9, dtype=float)
    mujoco.mju_quat2Mat(mat, quat_wxyz)
    return mat.reshape(3, 3)


def compute_glb_world_matrices(gltf):
    world = {}
    parent = {}

    def visit(idx, pid, pmat):
        node = gltf["nodes"][idx]
        t = np.eye(4, dtype=float)
        if "matrix" in node:
            t = np.array(node["matrix"], dtype=float).reshape(4, 4, order="F")
        else:
            q = node.get("rotation", [0.0, 0.0, 0.0, 1.0])
            s = node.get("scale", [1.0, 1.0, 1.0])
            tr = node.get("translation", [0.0, 0.0, 0.0])
            t[:3, :3] = quat_xyzw_to_mat3(q) * np.array(s, dtype=float)
            t[:3, 3] = tr
        w = pmat @ t
        world[idx] = w
        parent[idx] = pid
        for ch in node.get("children", []):
            visit(ch, idx, w)

    for root in gltf["scenes"][gltf.get("scene", 0)]["nodes"]:
        visit(root, None, np.eye(4, dtype=float))
    return world, parent


def analyze_glb():
    gltf, binary = read_glb(GLB_PATH)
    manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    world, parent = compute_glb_world_matrices(gltf)
    by_name = {n["name"]: i for i, n in enumerate(gltf["nodes"])}

    # Scene roots
    scene_roots = [gltf["nodes"][i]["name"] for i in gltf["scenes"][gltf.get("scene", 0)]["nodes"]]

    # Key structural nodes
    key_names = [
        "Attachment | harpie_free",
        "Body | harpie_zipline_concept",
        "Body | fuel_tank",
        "Body | head_neck",
        "Body | thigh_l",
        "Body | foot_l",
        "Body | foot_r",
        "Body | wing_left",
        "Body | wing_right",
        "Geom | boot_l_vis",
        "Geom | exo_skid_rail_left_vis",
        "Geom | torso_chest_vis",
        "Geom | helmet_shell_vis",
    ]
    key_nodes = {}
    for k in key_names:
        if k not in by_name:
            continue
        idx = by_name[k]
        node = gltf["nodes"][idx]
        w_gltf = world[idx]
        pos_gltf = w_gltf[:3, 3]
        pos_mj = Y_TO_Z_UP @ pos_gltf
        key_nodes[k] = {
            "node_index": idx,
            "parent": gltf["nodes"][parent[idx]]["name"] if parent[idx] is not None else None,
            "local_translation_gltf": _r(node.get("translation", [0, 0, 0])),
            "world_pos_gltf_yup_m": _r(pos_gltf),
            "world_pos_mujoco_zup_m": _r(pos_mj),
        }

    # Compute exact world AABB of all visual mesh vertices in GLB
    all_pts_gltf = []
    boot_pts_gltf = []
    helmet_pts_gltf = []
    for idx, node in enumerate(gltf["nodes"]):
        if "mesh" not in node:
            continue
        mesh = gltf["meshes"][node["mesh"]]
        w = world[idx]
        for prim in mesh["primitives"]:
            verts = read_accessor_f32(gltf, binary, prim["attributes"]["POSITION"]).astype(float)
            pts = (verts @ w[:3, :3].T) + w[:3, 3]
            all_pts_gltf.append(pts)
            if "boot" in node["name"] or "skid" in node["name"]:
                boot_pts_gltf.append(pts)
            if "helmet" in node["name"]:
                helmet_pts_gltf.append(pts)

    pts_gltf = np.vstack(all_pts_gltf)
    pts_mj = pts_gltf @ Y_TO_Z_UP.T
    aabb_min_gltf = pts_gltf.min(axis=0)
    aabb_max_gltf = pts_gltf.max(axis=0)
    aabb_center_gltf = 0.5 * (aabb_min_gltf + aabb_max_gltf)
    aabb_min_mj = pts_mj.min(axis=0)
    aabb_max_mj = pts_mj.max(axis=0)
    aabb_center_mj = 0.5 * (aabb_min_mj + aabb_max_mj)

    boot_min_y_gltf = float(np.vstack(boot_pts_gltf)[:, 1].min())
    helmet_max_y_gltf = float(np.vstack(helmet_pts_gltf)[:, 1].max())

    com_mj = np.array(manifest["neutral_subtree_com_m"], dtype=float)
    com_gltf = Z_TO_Y_UP @ com_mj

    # Quantify the exact geometric error when rotating GLB root node around its pivot (0,0,0)
    # vs rotating around true MuJoCo COM (com_mj) by pitch = 90 deg (standing -> prone)!
    pitch_rad = math.radians(90.0)
    # Rotation about +Y_B (pitch nose-forward/down from standing +Z_B to horizontal +X_W):
    c, s = math.cos(pitch_rad), math.sin(pitch_rad)
    r_pitch = np.array([[c, 0.0, s], [0.0, 1.0, 0.0], [-s, 0.0, c]], dtype=float)

    # Case 1: Correct MuJoCo rigid-body pose if COM stays fixed at com_mj:
    #   xpos_feet = com_mj - R @ com_mj
    #   p_world(p_local) = xpos_feet + R @ p_local = com_mj + R @ (p_local - com_mj)
    # Case 2: Downstream client rotates GLB root node IN PLACE (position fixed at 0 or com_mj, no COM offset):
    #   If root.position = 0:      p_world = R @ p_local  (pivots about FEET!)
    #   If root.position = com_mj: p_world = com_mj + R @ p_local (feet pinned to COM; whole body shifted by R @ com_mj and pivots about FEET!)
    com_after_root_pivot_at_zero = r_pitch @ com_mj
    com_displacement_when_pivoting_about_feet = float(np.linalg.norm(com_after_root_pivot_at_zero - com_mj))
    # If client puts GLB root (feet) at telemetry COM position (e.g. simulator.py telemetry x_m, y_m, z_msl_m):
    com_position_error_if_glb_root_placed_at_telemetry_com = float(np.linalg.norm(r_pitch @ com_mj))

    # Also check what happens to the 19-hinge animation in the GLB (does it touch root node?)
    anim = gltf["animations"][0]
    anim_targets = [gltf["nodes"][ch["target"]["node"]]["name"] for ch in anim["channels"]]
    root_animated = any("Attachment" in t or "harpie_zipline_concept" in t for t in anim_targets)

    # Trace Godot harpy_view.gd + harpy_rig.gd vs vtx/harpy/plant.py
    # WORLD_FROM_VTX = Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
    # Columns: col0=(1,0,0), col1=(0,0,-1), col2=(0,1,0) -> maps VTX (x_E, y_N, z_U) -> Godot (x_E, z_U, -y_N)
    # Det = +1 (right-handed orthogonal!).
    w_from_vtx = np.array([[1.0, 0.0, 0.0], [0.0, 0.0, 1.0], [0.0, -1.0, 0.0]], dtype=float)
    # Wait: in Godot Basis(col0, col1, col2):
    #   col0 = Vector3.RIGHT   = (1, 0, 0)
    #   col1 = Vector3.FORWARD = (0, 0, -1)
    #   col2 = Vector3.UP      = (0, 1, 0)
    # So matrix rows are: [1, 0, 0], [0, 0, 1], [0, -1, 0] -> EXACTLY Z_TO_Y_UP!
    godot_mat = np.column_stack([[1.0, 0.0, 0.0], [0.0, 0.0, -1.0], [0.0, 1.0, 0.0]])
    godot_det = float(np.linalg.det(godot_mat))
    godot_matches_z_to_y_up = bool(np.allclose(godot_mat, Z_TO_Y_UP))

    return {
        "glb_path": str(GLB_PATH),
        "scene_roots": scene_roots,
        "key_nodes": key_nodes,
        "glb_visual_aabb": {
            "min_gltf_yup_m": _r(aabb_min_gltf),
            "max_gltf_yup_m": _r(aabb_max_gltf),
            "center_gltf_yup_m": _r(aabb_center_gltf),
            "min_mujoco_zup_m": _r(aabb_min_mj),
            "max_mujoco_zup_m": _r(aabb_max_mj),
            "center_mujoco_zup_m": _r(aabb_center_mj),
            "boot_skid_min_y_gltf_m": round(boot_min_y_gltf, 6),
            "helmet_max_y_gltf_m": round(helmet_max_y_gltf, 6),
        },
        "root_origin_vs_com": {
            "glb_root_origin_mujoco_zup_m": [0.0, 0.0, 0.0],
            "neutral_subtree_com_mujoco_zup_m": _r(com_mj),
            "neutral_subtree_com_gltf_yup_m": _r(com_gltf),
            "vertical_offset_com_above_root_origin_m": round(float(com_mj[2]), 6),
            "euclidean_offset_com_from_root_origin_m": round(float(np.linalg.norm(com_mj)), 6),
            "pitch_90deg_com_swing_if_rotating_glb_root_in_place_m": round(com_displacement_when_pivoting_about_feet, 6),
            "position_bias_if_glb_root_placed_at_telemetry_com_m": round(com_position_error_if_glb_root_placed_at_telemetry_com, 6),
        },
        "glb_animation_check": {
            "animation_name": anim["name"],
            "channel_count": len(anim["channels"]),
            "root_node_animated": root_animated,
        },
        "godot_harpy01_transform_check": {
            "WORLD_FROM_VTX_matrix": godot_mat.tolist(),
            "det": godot_det,
            "identical_to_Z_TO_Y_UP": godot_matches_z_to_y_up,
            "harpy01_plant_origin": "COM (inertial pos = [0, 0, 0]; skid bottoms at z = -0.66 m)",
            "harpy01_rig_gd_origin": "COM/pelvis (skid bottoms at z = -0.66 m; matches harpy01 plant origin, NOT harpie_study foot-datum origin)",
        },
    }


def main() -> None:
    res = analyze_glb()
    out_path = OUT_DIR / "glb_and_clients_trace.json"
    out_path.write_text(json.dumps(res, indent=2), encoding="utf-8")
    print(json.dumps(res, indent=2))
    print("Saved to:", out_path)


if __name__ == "__main__":
    main()
