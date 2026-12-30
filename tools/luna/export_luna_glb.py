"""Export VTX JS - Luna from compiled MuJoCo MJCF into a full-hierarchy PBR glTF 2.0 (.glb).

Features:
- Parses models/vtx_js_luna.xml directly (single source of truth; zero duplicated coordinates).
- Exports all 64 visual .obj meshes (47 exterior + 17 3D cockpit) AND all group="0" procedural
  visual primitives (tires, wheel hubs, nose strut, recessed OLED display, standby dials, LED
  strips, nav strobes, yoke columns, prop safety tips).
- Preserves the full articulated MuJoCo body hierarchy under a single standard glTF 2.0 Y-up
  root node (Rx(-90 deg)), so the aircraft opens upright on its 3 wheels in Blender, Godot,
  Windows 3D Viewer, Three.js, and VTX (public/app.js applies Rx(+90 deg) automatically when
  no raw Z-up 'airframe' node is present).
- Embeds all 12 PBR/UV livery & avionics PNG textures directly into the binary .glb buffer
  with metallic-roughness, emissive, and glass alpha-blend materials.
- Records MuJoCo body/joint metadata in glTF node extras for direct animation binding.
"""
from __future__ import annotations

import argparse
import io
import json
import math
import struct
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_XML = REPO_ROOT / "models" / "vtx_js_luna.xml"
DEFAULT_OUT = REPO_ROOT / "assets" / "luna" / "vtx_js_luna.glb"


# ---------------------------------------------------------------------------
# Math helpers (exact MuJoCo rotation conventions -> glTF XYZW quaternions)
# ---------------------------------------------------------------------------

def _parse_floats(text: str | None, default: list[float]) -> np.ndarray:
    if not text:
        return np.array(default, dtype=np.float64)
    return np.array([float(x) for x in text.split()], dtype=np.float64)


def _euler_xyz_to_mat(euler: np.ndarray) -> np.ndarray:
    """MuJoCo default eulerseq='xyz': R = Rx(a) @ Ry(b) @ Rz(c)."""
    ax, ay, az = float(euler[0]), float(euler[1]), float(euler[2])
    cx, sx = math.cos(ax), math.sin(ax)
    cy, sy = math.cos(ay), math.sin(ay)
    cz, sz = math.cos(az), math.sin(az)
    rx = np.array([[1, 0, 0], [0, cx, -sx], [0, sx, cx]], dtype=np.float64)
    ry = np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]], dtype=np.float64)
    rz = np.array([[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]], dtype=np.float64)
    return rx @ ry @ rz


def _xyaxes_to_mat(xyaxes: np.ndarray) -> np.ndarray:
    x = xyaxes[:3]
    x = x / max(1e-12, float(np.linalg.norm(x)))
    y = xyaxes[3:6]
    y = y - float(np.dot(y, x)) * x
    y = y / max(1e-12, float(np.linalg.norm(y)))
    z = np.cross(x, y)
    return np.column_stack([x, y, z])


def _quat_wxyz_to_mat(q: np.ndarray) -> np.ndarray:
    w, x, y, z = float(q[0]), float(q[1]), float(q[2]), float(q[3])
    n = math.sqrt(w * w + x * x + y * y + z * z)
    if n < 1e-12:
        return np.eye(3, dtype=np.float64)
    w, x, y, z = w / n, x / n, y / n, z / n
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ], dtype=np.float64)


def _mat_to_gltf_quat_xyzw(R: np.ndarray) -> list[float]:
    """Convert 3x3 proper rotation matrix to glTF quaternion [x, y, z, w]."""
    tr = float(R[0, 0] + R[1, 1] + R[2, 2])
    if tr > 0.0:
        s = math.sqrt(tr + 1.0) * 2.0
        w = 0.25 * s
        x = (R[2, 1] - R[1, 2]) / s
        y = (R[0, 2] - R[2, 0]) / s
        z = (R[1, 0] - R[0, 1]) / s
    elif R[0, 0] > R[1, 1] and R[0, 0] > R[2, 2]:
        s = math.sqrt(1.0 + R[0, 0] - R[1, 1] - R[2, 2]) * 2.0
        w = (R[2, 1] - R[1, 2]) / s
        x = 0.25 * s
        y = (R[0, 1] + R[1, 0]) / s
        z = (R[0, 2] + R[2, 0]) / s
    elif R[1, 1] > R[2, 2]:
        s = math.sqrt(1.0 + R[1, 1] - R[0, 0] - R[2, 2]) * 2.0
        w = (R[0, 2] - R[2, 0]) / s
        x = (R[0, 1] + R[1, 0]) / s
        y = 0.25 * s
        z = (R[1, 2] + R[2, 1]) / s
    else:
        s = math.sqrt(1.0 + R[2, 2] - R[0, 0] - R[1, 1]) * 2.0
        w = (R[1, 0] - R[0, 1]) / s
        x = (R[0, 2] + R[2, 0]) / s
        y = (R[1, 2] + R[2, 1]) / s
        z = 0.25 * s
    q = np.array([x, y, z, w], dtype=np.float64)
    q = q / max(1e-12, float(np.linalg.norm(q)))
    return [float(q[0]), float(q[1]), float(q[2]), float(q[3])]


def _elem_rotation_mat(el: ET.Element) -> np.ndarray:
    if "quat" in el.attrib:
        return _quat_wxyz_to_mat(_parse_floats(el.attrib["quat"], [1, 0, 0, 0]))
    if "xyaxes" in el.attrib:
        return _xyaxes_to_mat(_parse_floats(el.attrib["xyaxes"], [1, 0, 0, 0, 1, 0]))
    if "euler" in el.attrib:
        return _euler_xyz_to_mat(_parse_floats(el.attrib["euler"], [0, 0, 0]))
    return np.eye(3, dtype=np.float64)


def _fromto_transform(p0: np.ndarray, p1: np.ndarray) -> tuple[np.ndarray, np.ndarray, float]:
    """Return (center, R_z_aligned, half_length) mapping local +Z onto (p1 - p0)."""
    mid = 0.5 * (p0 + p1)
    d = p1 - p0
    length = float(np.linalg.norm(d))
    if length < 1e-10:
        return mid, np.eye(3, dtype=np.float64), 0.0
    z_ax = d / length
    ref = np.array([1.0, 0.0, 0.0]) if abs(z_ax[0]) < 0.9 else np.array([0.0, 1.0, 0.0])
    x_ax = np.cross(ref, z_ax)
    x_ax /= max(1e-12, float(np.linalg.norm(x_ax)))
    y_ax = np.cross(z_ax, x_ax)
    return mid, np.column_stack([x_ax, y_ax, z_ax]), 0.5 * length


# ---------------------------------------------------------------------------
# Geometry loaders & procedural primitive builders
# ---------------------------------------------------------------------------

def _compute_vertex_normals(pos: np.ndarray, idx: np.ndarray) -> np.ndarray:
    nrm = np.zeros_like(pos, dtype=np.float64)
    tris = idx.reshape(-1, 3)
    v0 = pos[tris[:, 0]]
    v1 = pos[tris[:, 1]]
    v2 = pos[tris[:, 2]]
    fn = np.cross(v1 - v0, v2 - v0)
    np.add.at(nrm, tris[:, 0], fn)
    np.add.at(nrm, tris[:, 1], fn)
    np.add.at(nrm, tris[:, 2], fn)
    lens = np.linalg.norm(nrm, axis=1, keepdims=True)
    nrm = np.where(lens > 1e-12, nrm / np.maximum(lens, 1e-12), np.array([0.0, 0.0, 1.0]))
    return nrm.astype(np.float32)


def load_obj(path: Path) -> tuple[np.ndarray, np.ndarray, np.ndarray | None, np.ndarray]:
    """Load Wavefront .obj preserving vertex positions, normals, and UVs."""
    vs: list[list[float]] = []
    vts: list[list[float]] = []
    vns: list[list[float]] = []

    out_pos: list[list[float]] = []
    out_uv: list[list[float]] = []
    out_nrm: list[list[float]] = []
    vert_map: dict[tuple[int, int, int], int] = {}
    indices: list[int] = []
    has_vt = False
    has_vn = False

    for raw in path.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        tag = parts[0]
        if tag == "v" and len(parts) >= 4:
            vs.append([float(parts[1]), float(parts[2]), float(parts[3])])
        elif tag == "vt" and len(parts) >= 3:
            # Convert OpenGL/MuJoCo bottom-up .obj UV to Khronos glTF 2.0 top-down TEXCOORD_0
            vts.append([float(parts[1]), 1.0 - float(parts[2])])
            has_vt = True
        elif tag == "vn" and len(parts) >= 4:
            vns.append([float(parts[1]), float(parts[2]), float(parts[3])])
            has_vn = True
        elif tag == "f" and len(parts) >= 4:
            face_v: list[int] = []
            for tok in parts[1:]:
                comps = tok.split("/")
                vi = int(comps[0])
                vi = vi - 1 if vi > 0 else len(vs) + vi
                ti = -1
                if len(comps) >= 2 and comps[1]:
                    ti = int(comps[1])
                    ti = ti - 1 if ti > 0 else len(vts) + ti
                ni = -1
                if len(comps) >= 3 and comps[2]:
                    ni = int(comps[2])
                    ni = ni - 1 if ni > 0 else len(vns) + ni
                key = (vi, ti, ni)
                idx = vert_map.get(key)
                if idx is None:
                    idx = len(out_pos)
                    vert_map[key] = idx
                    out_pos.append(vs[vi])
                    out_uv.append(vts[ti] if 0 <= ti < len(vts) else [0.0, 0.0])
                    out_nrm.append(vns[ni] if 0 <= ni < len(vns) else [0.0, 0.0, 0.0])
                face_v.append(idx)
            for k in range(1, len(face_v) - 1):
                indices.extend([face_v[0], face_v[k], face_v[k + 1]])

    pos = np.asarray(out_pos, dtype=np.float32)
    idx_arr = np.asarray(indices, dtype=np.uint32)
    uv_arr = np.asarray(out_uv, dtype=np.float32) if has_vt else None
    if has_vn:
        nrm_arr = np.asarray(out_nrm, dtype=np.float32)
        lens = np.linalg.norm(nrm_arr, axis=1, keepdims=True)
        bad = lens[:, 0] < 1e-6
        if np.any(bad):
            fallback = _compute_vertex_normals(pos, idx_arr)
            nrm_arr[bad] = fallback[bad]
            lens = np.linalg.norm(nrm_arr, axis=1, keepdims=True)
        nrm_arr = nrm_arr / np.maximum(lens, 1e-12)
    else:
        nrm_arr = _compute_vertex_normals(pos, idx_arr)
    return pos, nrm_arr.astype(np.float32), uv_arr, idx_arr


def make_box(hx: float, hy: float, hz: float) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """Box with upright pilot-facing +Z UVs (v=0 at +Y top, u=0 at -X left)."""
    faces = [
        # +Z face (faces pilot on vis_unified_avionics!)
        ([(-hx, -hy, hz), (hx, -hy, hz), (hx, hy, hz), (-hx, hy, hz)], (0, 0, 1), [(0, 1), (1, 1), (1, 0), (0, 0)]),
        # -Z face
        ([(hx, -hy, -hz), (-hx, -hy, -hz), (-hx, hy, -hz), (hx, hy, -hz)], (0, 0, -1), [(0, 1), (1, 1), (1, 0), (0, 0)]),
        # +X face
        ([(hx, -hy, hz), (hx, -hy, -hz), (hx, hy, -hz), (hx, hy, hz)], (1, 0, 0), [(0, 1), (1, 1), (1, 0), (0, 0)]),
        # -X face
        ([(-hx, -hy, -hz), (-hx, -hy, hz), (-hx, hy, hz), (-hx, hy, -hz)], (-1, 0, 0), [(0, 1), (1, 1), (1, 0), (0, 0)]),
        # +Y face
        ([(-hx, hy, hz), (hx, hy, hz), (hx, hy, -hz), (-hx, hy, -hz)], (0, 1, 0), [(0, 1), (1, 1), (1, 0), (0, 0)]),
        # -Y face
        ([(-hx, -hy, -hz), (hx, -hy, -hz), (hx, -hy, hz), (-hx, -hy, hz)], (0, -1, 0), [(0, 1), (1, 1), (1, 0), (0, 0)]),
    ]
    pos, nrm, uv, idx = [], [], [], []
    for verts, n, uvs in faces:
        base = len(pos)
        pos.extend(verts)
        nrm.extend([n] * 4)
        uv.extend(uvs)
        idx.extend([base, base + 1, base + 2, base, base + 2, base + 3])
    return (
        np.asarray(pos, dtype=np.float32),
        np.asarray(nrm, dtype=np.float32),
        np.asarray(uv, dtype=np.float32),
        np.asarray(idx, dtype=np.uint32),
    )


def make_cylinder(radius: float, half_len: float, segs: int = 28) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """Z-aligned cylinder centered at origin with flat top/bottom caps."""
    pos, nrm, uv, idx = [], [], [], []
    # Side wall
    for i in range(segs + 1):
        u = i / segs
        a = 2.0 * math.pi * u
        ca, sa = math.cos(a), math.sin(a)
        pos.append([radius * ca, radius * sa, -half_len])
        nrm.append([ca, sa, 0.0])
        uv.append([u, 1.0])
        pos.append([radius * ca, radius * sa, half_len])
        nrm.append([ca, sa, 0.0])
        uv.append([u, 0.0])
    for i in range(segs):
        b = 2 * i
        idx.extend([b, b + 2, b + 3, b, b + 3, b + 1])
    # Top (+Z) and Bottom (-Z) caps
    for sgn in (1.0, -1.0):
        c_idx = len(pos)
        pos.append([0.0, 0.0, sgn * half_len])
        nrm.append([0.0, 0.0, sgn])
        uv.append([0.5, 0.5])
        ring_start = len(pos)
        for i in range(segs + 1):
            a = 2.0 * math.pi * (i / segs)
            ca, sa = math.cos(a), math.sin(a)
            pos.append([radius * ca, radius * sa, sgn * half_len])
            nrm.append([0.0, 0.0, sgn])
            uv.append([0.5 + 0.5 * ca, 0.5 + 0.5 * sa])
        for i in range(segs):
            if sgn > 0:
                idx.extend([c_idx, ring_start + i, ring_start + i + 1])
            else:
                idx.extend([c_idx, ring_start + i + 1, ring_start + i])
    return (
        np.asarray(pos, dtype=np.float32),
        np.asarray(nrm, dtype=np.float32),
        np.asarray(uv, dtype=np.float32),
        np.asarray(idx, dtype=np.uint32),
    )


def make_sphere(radius: float, slices: int = 20, stacks: int = 12) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    pos, nrm, uv, idx = [], [], [], []
    for st in range(stacks + 1):
        v = st / stacks
        phi = math.pi * v  # 0 (+Z) .. pi (-Z)
        sp, cp = math.sin(phi), math.cos(phi)
        for sl in range(slices + 1):
            u = sl / slices
            th = 2.0 * math.pi * u
            ct, st_ = math.cos(th), math.sin(th)
            nx, ny, nz = sp * ct, sp * st_, cp
            pos.append([radius * nx, radius * ny, radius * nz])
            nrm.append([nx, ny, nz])
            uv.append([u, v])
    stride = slices + 1
    for st in range(stacks):
        for sl in range(slices):
            a = st * stride + sl
            b = a + stride
            idx.extend([a, b, b + 1, a, b + 1, a + 1])
    return (
        np.asarray(pos, dtype=np.float32),
        np.asarray(nrm, dtype=np.float32),
        np.asarray(uv, dtype=np.float32),
        np.asarray(idx, dtype=np.uint32),
    )


def make_capsule(radius: float, half_len: float, slices: int = 20, hemi_stacks: int = 6) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """Z-aligned capsule centered at origin (cylinder +/-half_len + hemispheres)."""
    rings: list[tuple[float, float, float, float]] = []
    # Top hemisphere (+Z pole down to +half_len)
    for k in range(hemi_stacks + 1):
        phi = 0.5 * math.pi * (k / hemi_stacks)
        rings.append((radius * math.sin(phi), half_len + radius * math.cos(phi), math.sin(phi), math.cos(phi)))
    # Bottom hemisphere (-half_len down to -Z pole)
    for k in range(hemi_stacks + 1):
        phi = 0.5 * math.pi * (1.0 + k / hemi_stacks)
        rings.append((radius * math.sin(phi), -half_len + radius * math.cos(phi), math.sin(phi), math.cos(phi)))

    pos, nrm, uv, idx = [], [], [], []
    n_rings = len(rings)
    for r_i, (r_xy, z_c, nr_xy, nz) in enumerate(rings):
        v = r_i / max(1, n_rings - 1)
        for sl in range(slices + 1):
            u = sl / slices
            th = 2.0 * math.pi * u
            ct, st_ = math.cos(th), math.sin(th)
            pos.append([r_xy * ct, r_xy * st_, z_c])
            nrm.append([nr_xy * ct, nr_xy * st_, nz])
            uv.append([u, v])
    stride = slices + 1
    for r_i in range(n_rings - 1):
        for sl in range(slices):
            a = r_i * stride + sl
            b = a + stride
            idx.extend([a, b, b + 1, a, b + 1, a + 1])
    return (
        np.asarray(pos, dtype=np.float32),
        np.asarray(nrm, dtype=np.float32),
        np.asarray(uv, dtype=np.float32),
        np.asarray(idx, dtype=np.uint32),
    )


# ---------------------------------------------------------------------------
# glTF 2.0 Binary (.glb) Builder
# ---------------------------------------------------------------------------

class GlbBuilder:
    def __init__(self, xml_path: Path) -> None:
        self.xml_path = xml_path
        self.xml_dir = xml_path.parent
        self.bin_buf = bytearray()
        self.buffer_views: list[dict[str, Any]] = []
        self.accessors: list[dict[str, Any]] = []
        self.images: list[dict[str, Any]] = []
        self.textures: list[dict[str, Any]] = []
        self.samplers: list[dict[str, Any]] = [
            {"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497}
        ]
        self.materials: list[dict[str, Any]] = []
        self.meshes: list[dict[str, Any]] = []
        self.nodes: list[dict[str, Any]] = []

        self._tex_idx_by_path: dict[Path, int] = {}
        self._mat_idx_by_key: dict[tuple[Any, ...], int] = {}
        self._mat_repeat_by_name: dict[str, tuple[float, float]] = {}

    def _append_bytes(self, raw: bytes, target: int | None = None) -> int:
        pad = (4 - (len(self.bin_buf) % 4)) % 4
        if pad:
            self.bin_buf.extend(b"\x00" * pad)
        offset = len(self.bin_buf)
        self.bin_buf.extend(raw)
        bv: dict[str, Any] = {"buffer": 0, "byteOffset": offset, "byteLength": len(raw)}
        if target is not None:
            bv["target"] = target
        self.buffer_views.append(bv)
        return len(self.buffer_views) - 1

    def _add_accessor(self, arr: np.ndarray, comp_type: int, acc_type: str, target: int, compute_minmax: bool = False) -> int:
        arr_c = np.ascontiguousarray(arr)
        bv_idx = self._append_bytes(arr_c.tobytes(), target=target)
        acc: dict[str, Any] = {
            "bufferView": bv_idx,
            "componentType": comp_type,
            "count": int(arr_c.shape[0]),
            "type": acc_type,
        }
        if compute_minmax and arr_c.size > 0:
            acc["min"] = [float(x) for x in np.min(arr_c, axis=0)]
            acc["max"] = [float(x) for x in np.max(arr_c, axis=0)]
        self.accessors.append(acc)
        return len(self.accessors) - 1

    def _add_image_texture(self, img_path: Path) -> int:
        resolved = img_path.resolve()
        if resolved in self._tex_idx_by_path:
            return self._tex_idx_by_path[resolved]
        # Re-encode cleanly as optimized PNG to ensure spec compliance & compact GLB size
        with Image.open(resolved) as im:
            im_rgba = im.convert("RGBA") if im.mode in ("RGBA", "LA", "P") else im.convert("RGB")
            buf = io.BytesIO()
            im_rgba.save(buf, format="PNG", optimize=True)
            png_bytes = buf.getvalue()
        bv_idx = self._append_bytes(png_bytes, target=None)
        img_idx = len(self.images)
        self.images.append({"bufferView": bv_idx, "mimeType": "image/png", "name": resolved.stem})
        tex_idx = len(self.textures)
        self.textures.append({"sampler": 0, "source": img_idx, "name": resolved.stem})
        self._tex_idx_by_path[resolved] = tex_idx
        return tex_idx

    def _pbr_for_material(
        self,
        mat_name: str,
        mat_def: dict[str, Any] | None,
        tex_files: dict[str, Path],
        rgba_override: list[float] | None = None,
    ) -> tuple[int, tuple[float, float]]:
        key = (mat_name, tuple(round(x, 4) for x in rgba_override) if rgba_override else None)
        if key in self._mat_idx_by_key:
            return self._mat_idx_by_key[key], self._mat_repeat_by_name.get(mat_name, (1.0, 1.0))

        rgba = list(rgba_override) if rgba_override else list((mat_def or {}).get("rgba", [0.75, 0.78, 0.82, 1.0]))
        emission = float((mat_def or {}).get("emission", 0.0))
        specular = float((mat_def or {}).get("specular", 0.5))
        shininess = float((mat_def or {}).get("shininess", 0.5))
        tex_name = (mat_def or {}).get("texture")
        texrepeat = tuple((mat_def or {}).get("texrepeat", (1.0, 1.0)))
        self._mat_repeat_by_name[mat_name] = texrepeat

        # Aerospace-tuned PBR metallic/roughness mapping for VTX materials
        metallic = 0.25
        roughness = max(0.12, min(0.88, 1.0 - 0.72 * shininess))
        if mat_name in ("vtx_titanium", "dark_metal", "silver_white"):
            metallic = 0.82 if mat_name == "dark_metal" else 0.65
            roughness = 0.26
        elif mat_name in ("vtx_petrol_carbon", "vtx_obsidian", "vtx_luna_fuselage", "vtx_luna_vstab", "vtx_ctrl_carbon", "prop_blade_mat"):
            metallic = 0.22
            roughness = 0.24
        elif mat_name in ("vtx_luna_wing_l", "vtx_luna_wing_r", "vtx_luna_hstab"):
            metallic = 0.35
            roughness = 0.28
        elif mat_name in ("vtx_ctrl_amber", "vtx_gold", "vtx_gold_glow"):
            metallic = 0.45
            roughness = 0.24
        elif mat_name in ("vtx_amber_led", "vtx_cyan_led", "vtx_cyan"):
            metallic = 0.10
            roughness = 0.16
        elif mat_name == "canopy_glass":
            metallic = 0.08
            roughness = 0.06
        elif mat_name == "matte_black":
            metallic = 0.06
            roughness = 0.74
        elif mat_name == "vtx_slate":
            metallic = 0.18
            roughness = 0.44
        elif mat_name == "unified_avionics_mat":
            metallic = 0.05
            roughness = 0.14
        elif rgba_override and rgba[0] < 0.15 and rgba[1] < 0.15 and rgba[2] < 0.18:
            # Rubber tires
            metallic = 0.04
            roughness = 0.82

        pbr: dict[str, Any] = {
            "baseColorFactor": [float(c) for c in rgba],
            "metallicFactor": round(metallic, 3),
            "roughnessFactor": round(roughness, 3),
        }
        mat_json: dict[str, Any] = {
            "name": mat_name if rgba_override is None else f"{mat_name}_rgba",
            "pbrMetallicRoughness": pbr,
            "doubleSided": True,
        }

        if tex_name and tex_name in tex_files and tex_files[tex_name].exists():
            tex_idx = self._add_image_texture(tex_files[tex_name])
            pbr["baseColorTexture"] = {"index": tex_idx}
            if mat_name == "unified_avionics_mat":
                mat_json["emissiveTexture"] = {"index": tex_idx}
                mat_json["emissiveFactor"] = [0.95, 0.95, 0.95]

        if emission > 0.01 and "emissiveTexture" not in mat_json:
            # Emissive glow on LEDs, chevrons, nav lights, wheel halos
            scale = min(1.0, emission * 1.15)
            mat_json["emissiveFactor"] = [round(rgba[0] * scale, 4), round(rgba[1] * scale, 4), round(rgba[2] * scale, 4)]
        elif mat_name.startswith("nav_light_"):
            mat_json["emissiveFactor"] = [round(rgba[0], 4), round(rgba[1], 4), round(rgba[2], 4)]

        if rgba[3] < 0.99:
            mat_json["alphaMode"] = "BLEND"

        mat_idx = len(self.materials)
        self.materials.append(mat_json)
        self._mat_idx_by_key[key] = mat_idx
        return mat_idx, texrepeat

    def add_mesh(
        self,
        name: str,
        pos: np.ndarray,
        nrm: np.ndarray,
        uv: np.ndarray | None,
        idx: np.ndarray,
        mat_idx: int,
        texrepeat: tuple[float, float] = (1.0, 1.0),
    ) -> int:
        attrs: dict[str, int] = {
            "POSITION": self._add_accessor(pos.astype(np.float32), 5126, "VEC3", 34962, compute_minmax=True),
            "NORMAL": self._add_accessor(nrm.astype(np.float32), 5126, "VEC3", 34962, compute_minmax=False),
        }
        if uv is not None:
            uv_scaled = uv.astype(np.float32).copy()
            if texrepeat != (1.0, 1.0):
                uv_scaled[:, 0] *= float(texrepeat[0])
                uv_scaled[:, 1] *= float(texrepeat[1])
            attrs["TEXCOORD_0"] = self._add_accessor(uv_scaled, 5126, "VEC2", 34962, compute_minmax=False)

        idx_acc = self._add_accessor(idx.astype(np.uint32), 5125, "SCALAR", 34963, compute_minmax=False)
        mesh_idx = len(self.meshes)
        self.meshes.append({
            "name": name,
            "primitives": [{"attributes": attrs, "indices": idx_acc, "material": mat_idx, "mode": 4}],
        })
        return mesh_idx

    def add_node(
        self,
        name: str,
        translation: np.ndarray | list[float] | None = None,
        rotation_xyzw: list[float] | None = None,
        mesh_idx: int | None = None,
        children: list[int] | None = None,
        extras: dict[str, Any] | None = None,
    ) -> int:
        node: dict[str, Any] = {"name": name}
        if translation is not None:
            t = [float(x) for x in translation]
            if any(abs(v) > 1e-9 for v in t):
                node["translation"] = t
        if rotation_xyzw is not None:
            q = [float(x) for x in rotation_xyzw]
            if abs(q[0]) > 1e-9 or abs(q[1]) > 1e-9 or abs(q[2]) > 1e-9 or abs(abs(q[3]) - 1.0) > 1e-9:
                node["rotation"] = q
        if mesh_idx is not None:
            node["mesh"] = mesh_idx
        if children:
            node["children"] = children
        if extras:
            node["extras"] = extras
        self.nodes.append(node)
        return len(self.nodes) - 1

    def export(self, out_path: Path, z_up_raw: bool = False) -> dict[str, Any]:
        tree = ET.parse(self.xml_path)
        root = tree.getroot()

        compiler = root.find("compiler")
        meshdir = (self.xml_dir / (compiler.attrib.get("meshdir", ".") if compiler is not None else ".")).resolve()

        # Parse asset table: meshes, textures, materials
        mesh_files: dict[str, Path] = {}
        tex_files: dict[str, Path] = {}
        mat_defs: dict[str, dict[str, Any]] = {}

        asset_el = root.find("asset")
        if asset_el is not None:
            for m_el in asset_el.findall("mesh"):
                name = m_el.attrib["name"]
                mesh_files[name] = (meshdir / m_el.attrib["file"]).resolve()
            for t_el in asset_el.findall("texture"):
                if "file" in t_el.attrib:
                    tex_files[t_el.attrib["name"]] = (self.xml_dir / t_el.attrib["file"]).resolve()
            for mat_el in asset_el.findall("material"):
                mname = mat_el.attrib["name"]
                mdef: dict[str, Any] = {}
                if "texture" in mat_el.attrib:
                    mdef["texture"] = mat_el.attrib["texture"]
                if "rgba" in mat_el.attrib:
                    mdef["rgba"] = [float(x) for x in mat_el.attrib["rgba"].split()]
                else:
                    mdef["rgba"] = [1.0, 1.0, 1.0, 1.0]
                if "texrepeat" in mat_el.attrib:
                    tr = [float(x) for x in mat_el.attrib["texrepeat"].split()]
                    mdef["texrepeat"] = (tr[0], tr[1]) if len(tr) >= 2 else (1.0, 1.0)
                for attr in ("emission", "specular", "shininess", "reflectance"):
                    if attr in mat_el.attrib:
                        mdef[attr] = float(mat_el.attrib[attr])
                mat_defs[mname] = mdef

        class_groups: dict[str, str] = {}
        default_el = root.find("default")
        if default_el is not None:
            for sub_def in default_el.findall("default"):
                cname = sub_def.attrib.get("class")
                g_def = sub_def.find("geom")
                if cname and g_def is not None and "group" in g_def.attrib:
                    class_groups[cname] = g_def.attrib["group"]

        worldbody = root.find("worldbody")
        assert worldbody is not None, "Missing <worldbody> in MJCF"
        airframe_el = None
        for b in worldbody.findall("body"):
            if b.attrib.get("name") == "luna_airframe":
                airframe_el = b
                break
        assert airframe_el is not None, "Missing luna_airframe body in MJCF"

        stats = {"obj_meshes": 0, "primitive_geoms": 0, "bodies": 0}

        def build_body(body_el: ET.Element, is_root_body: bool = False) -> int:
            stats["bodies"] += 1
            bname = body_el.attrib.get("name", f"body_{stats['bodies']}")
            pos = np.zeros(3) if is_root_body else _parse_floats(body_el.attrib.get("pos"), [0, 0, 0])
            R = np.eye(3) if is_root_body else _elem_rotation_mat(body_el)

            extras: dict[str, Any] = {"physical_body": bname}
            jnt_el = body_el.find("joint")
            if jnt_el is not None:
                extras["mujoco_joint"] = jnt_el.attrib.get("name", "")
                extras["mujoco_joint_type"] = jnt_el.attrib.get("type", "hinge")
                if "axis" in jnt_el.attrib:
                    extras["mujoco_joint_axis"] = [float(x) for x in jnt_el.attrib["axis"].split()]
                if "range" in jnt_el.attrib:
                    extras["mujoco_joint_range"] = [float(x) for x in jnt_el.attrib["range"].split()]

            child_indices: list[int] = []

            # Visual geoms only (group == "0", respecting inherited <default class="..."/> group="3")
            for g_el in body_el.findall("geom"):
                cls = g_el.attrib.get("class")
                eff_group = g_el.attrib.get("group", class_groups.get(cls, "0"))
                if eff_group != "0":
                    continue
                gname = g_el.attrib.get("name", f"{bname}_geom")
                gtype = g_el.attrib.get("type", "sphere")
                mat_name = g_el.attrib.get("material", gname)
                rgba_ov = [float(x) for x in g_el.attrib["rgba"].split()] if "rgba" in g_el.attrib else None
                mat_idx, texrepeat = self._pbr_for_material(mat_name, mat_defs.get(mat_name), tex_files, rgba_ov)

                g_pos = _parse_floats(g_el.attrib.get("pos"), [0, 0, 0])
                g_R = _elem_rotation_mat(g_el)

                if gtype == "mesh":
                    m_ref = g_el.attrib["mesh"]
                    obj_path = mesh_files[m_ref]
                    v_pos, v_nrm, v_uv, v_idx = load_obj(obj_path)
                    stats["obj_meshes"] += 1
                elif gtype == "box":
                    sz = _parse_floats(g_el.attrib.get("size"), [0.1, 0.1, 0.1])
                    v_pos, v_nrm, v_uv, v_idx = make_box(float(sz[0]), float(sz[1]), float(sz[2]))
                    stats["primitive_geoms"] += 1
                elif gtype == "sphere":
                    sz = _parse_floats(g_el.attrib.get("size"), [0.05])
                    v_pos, v_nrm, v_uv, v_idx = make_sphere(float(sz[0]))
                    stats["primitive_geoms"] += 1
                elif gtype in ("cylinder", "capsule"):
                    sz = _parse_floats(g_el.attrib.get("size"), [0.05, 0.1])
                    rad = float(sz[0])
                    if "fromto" in g_el.attrib:
                        ft = _parse_floats(g_el.attrib["fromto"], [0, 0, 0, 0, 0, 0.1])
                        g_pos, g_R, half_len = _fromto_transform(ft[:3], ft[3:6])
                    else:
                        half_len = float(sz[1]) if len(sz) >= 2 else rad
                    if gtype == "cylinder":
                        v_pos, v_nrm, v_uv, v_idx = make_cylinder(rad, half_len)
                    else:
                        v_pos, v_nrm, v_uv, v_idx = make_capsule(rad, half_len)
                    stats["primitive_geoms"] += 1
                else:
                    continue

                m_idx = self.add_mesh(gname, v_pos, v_nrm, v_uv, v_idx, mat_idx, texrepeat=texrepeat)
                g_node = self.add_node(
                    name=gname,
                    translation=g_pos,
                    rotation_xyzw=_mat_to_gltf_quat_xyzw(g_R),
                    mesh_idx=m_idx,
                    extras={"physical_body": bname, "geom_type": gtype},
                )
                child_indices.append(g_node)

            # Recurse into child bodies
            for sub_b in body_el.findall("body"):
                child_indices.append(build_body(sub_b, is_root_body=False))

            return self.add_node(
                name=bname,
                translation=pos,
                rotation_xyzw=_mat_to_gltf_quat_xyzw(R),
                children=child_indices,
                extras=extras,
            )

        airframe_node = build_body(airframe_el, is_root_body=True)

        if z_up_raw:
            scene_nodes = [airframe_node]
            coord_note = "MuJoCo raw Z-up (+X forward, +Y left, +Z up)"
        else:
            # Standard Khronos glTF 2.0 Y-up root adapter: Rx(-90 deg) maps (+X, +Y_left, +Z_up) -> (+X, +Y_up, -Z_left)
            # Ground-aligned so lowest main tire bottom (z = -1.13 m) rests cleanly on y = 0.0 in Y-up viewers,
            # while luna_airframe retains its exact MuJoCo body datum locally.
            s45 = math.sqrt(0.5)
            yup_root = self.add_node(
                name="vtx_js_luna_yup",
                translation=[0.0, 1.19, 0.0],
                rotation_xyzw=[-s45, 0.0, 0.0, s45],
                children=[airframe_node],
                extras={
                    "aircraft": "VTX JS - Luna",
                    "source_mjcf": "models/vtx_js_luna.xml",
                    "coordinate_adapter": "Rx(-90 deg) MuJoCo Z-up -> glTF 2.0 Y-up; lowest tire bottom aligned to y = 0.0 m",
                },
            )
            scene_nodes = [yup_root]
            coord_note = "Standard glTF 2.0 Y-up (Rx(-90 deg) wrapper over exact MuJoCo Z-up articulated hierarchy)"

        # Pad BIN chunk to 4-byte boundary
        pad = (4 - (len(self.bin_buf) % 4)) % 4
        if pad:
            self.bin_buf.extend(b"\x00" * pad)

        gltf: dict[str, Any] = {
            "asset": {
                "version": "2.0",
                "generator": "VTX JS - Luna Pure-Python glTF 2.0 Exporter",
                "extras": {
                    "aircraft": "VTX JS - Luna",
                    "coordinate_convention": coord_note,
                    "wingspan_m": 11.0,
                    "length_m": 8.28,
                    "gear_stance": "3.04m track x 2.16m wheelbase aft tricycle",
                    "actuators": 11,
                },
            },
            "scene": 0,
            "scenes": [{"name": "VTX_JS_Luna", "nodes": scene_nodes}],
            "nodes": self.nodes,
            "meshes": self.meshes,
            "materials": self.materials,
            "textures": self.textures,
            "images": self.images,
            "samplers": self.samplers,
            "accessors": self.accessors,
            "bufferViews": self.buffer_views,
            "buffers": [{"byteLength": len(self.bin_buf)}],
        }

        json_bytes = json.dumps(gltf, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
        json_pad = (4 - (len(json_bytes) % 4)) % 4
        if json_pad:
            json_bytes += b" " * json_pad

        total_len = 12 + 8 + len(json_bytes) + 8 + len(self.bin_buf)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        with out_path.open("wb") as f:
            # GLB header: magic 'glTF', version 2, total length
            f.write(struct.pack("<4sII", b"glTF", 2, total_len))
            # Chunk 0: JSON
            f.write(struct.pack("<II", len(json_bytes), 0x4E4F534A))
            f.write(json_bytes)
            # Chunk 1: BIN
            f.write(struct.pack("<II", len(self.bin_buf), 0x004E4942))
            f.write(self.bin_buf)

        return {
            "out_path": str(out_path),
            "size_mb": round(out_path.stat().st_size / (1024 * 1024), 2),
            "nodes": len(self.nodes),
            "meshes": len(self.meshes),
            "materials": len(self.materials),
            "textures": len(self.textures),
            **stats,
        }


def main() -> None:
    parser = argparse.ArgumentParser(description="Export VTX JS - Luna MuJoCo MJCF to PBR glTF 2.0 (.glb)")
    parser.add_argument("--xml", type=Path, default=DEFAULT_XML)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    parser.add_argument("--z-up-raw", action="store_true", help="Export in raw MuJoCo Z-up without glTF Y-up adapter")
    args = parser.parse_args()

    builder = GlbBuilder(args.xml)
    summary = builder.export(args.out, z_up_raw=args.z_up_raw)
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
