"""Zero-Blender binary glTF 2.0 (.glb) serializer for VTX Spec-First Asset Pipeline.

Builds deterministic single-BIN glTF 2.0 binaries with:
- Hierarchical articulated node trees transforming 1:1 from VTX Z-up to glTF Y-up
  via Rx(-90 deg): (X, Y, Z)_VTX -> (X, Z, -Y)_glTF
- Physically-based materials (sRGB -> linear RGB, alphaMode, KHR_materials_emissive_strength,
  KHR_materials_clearcoat)
- Embedded PNG textures inside the single BIN chunk (zero external URIs)
- Crisp Pillow-rendered flank decal textures (e.g. `VTX / JS - Habilis`)
- Reusable `build_glb_with_animations(...)` helper for Stage 4 finish skins & glTF animations.
"""
from __future__ import annotations

from dataclasses import dataclass, field
import io
import json
import math
from pathlib import Path
import struct
from typing import Any

import zlib

import numpy as np

try:
    from PIL import Image, ImageDraw, ImageFont
except ImportError:  # pragma: no cover - CI minimal environment without Pillow
    Image = None  # type: ignore[assignment]
    ImageDraw = None  # type: ignore[assignment]
    ImageFont = None  # type: ignore[assignment]

from .geometry import MeshData, generate_body_meshes
from .schema import (
    axis_angle_to_vtx_quat,
    srgb_hex_to_linear_rgb,
    vtx_to_gltf_quat,
    vtx_to_gltf_vec,
)

# glTF 2.0 constants
_ARRAY_BUFFER = 34962
_ELEMENT_ARRAY_BUFFER = 34963
_COMP_UNSIGNED_SHORT = 5123
_COMP_UNSIGNED_INT = 5125
_COMP_FLOAT = 5126

_FONT_CANDIDATES = (
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
    "/usr/share/fonts/truetype/freefont/FreeSansBold.ttf",
)
_FONT_ITALIC_CANDIDATES = (
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-BoldOblique.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSans-BoldItalic.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
)


@dataclass
class TextureSpec:
    """Embedded image texture packed directly into the GLB BIN buffer."""

    name: str
    png_bytes: bytes
    mime_type: str = "image/png"
    wrap_s: int = 10497  # REPEAT (use 33071 CLAMP_TO_EDGE for decals)
    wrap_t: int = 10497


@dataclass
class MaterialSpec:
    """glTF 2.0 PBR Metallic-Roughness material definition (linear RGB factors)."""

    name: str
    base_color_factor: list[float]  # linear [r, g, b, a]
    metallic_factor: float = 0.0
    roughness_factor: float = 0.5
    alpha_mode: str = "OPAQUE"  # "OPAQUE" | "BLEND" | "MASK"
    double_sided: bool = False
    emissive_factor: list[float] | None = None  # linear [r, g, b] in [0, 1]
    emissive_strength: float = 0.0
    clearcoat_factor: float = 0.0
    clearcoat_roughness: float = 0.14
    base_color_texture: str | None = None
    metallic_roughness_texture: str | None = None
    normal_texture: str | None = None
    normal_scale: float = 1.0


@dataclass
class NodeSpec:
    """Articulated rigid-body visual node authored in VTX Z-up coordinates."""

    name: str
    parent: str | None  # None or "world" for scene roots
    translation_vtx: list[float]  # [x, y, z] in parent frame (VTX Z-up metres)
    rotation_vtx_wxyz: list[float] | None = None  # optional [w, x, y, z] in VTX Z-up
    meshes_vtx: dict[str, MeshData] = field(default_factory=dict)  # material_name -> MeshData (Z-up)
    extras: dict[str, Any] | None = None


@dataclass
class AnimationChannelSpec:
    """Single glTF 2.0 animation channel targeting a named node in glTF Y-up space."""

    node_name: str
    path: str  # "translation" | "rotation" | "scale"
    times: np.ndarray  # (K,) float32 strictly increasing seconds
    values: np.ndarray  # (K, 3) for translation/scale or (K, 4) XYZW for rotation
    interpolation: str = "LINEAR"


@dataclass
class AnimationClipSpec:
    """Named glTF 2.0 animation clip."""

    name: str
    channels: list[AnimationChannelSpec]


def make_vtx_rotation_channel(
    node_name: str,
    times: list[float] | np.ndarray,
    axis_vtx: list[float] | np.ndarray,
    angles_rad: list[float] | np.ndarray,
    base_quat_vtx_wxyz: list[float] | None = None,
) -> AnimationChannelSpec:
    """Helper converting VTX Z-up axis-angle keyframes into a glTF Y-up rotation channel."""
    t_arr = np.asarray(times, dtype=np.float32)
    ang_arr = np.asarray(angles_rad, dtype=np.float64)
    quats = np.zeros((len(t_arr), 4), dtype=np.float32)
    bw, bx, by, bz = (1.0, 0.0, 0.0, 0.0) if base_quat_vtx_wxyz is None else [float(c) for c in base_quat_vtx_wxyz]
    for i, ang in enumerate(ang_arr):
        rw, rx, ry, rz = axis_angle_to_vtx_quat(axis_vtx, float(ang))
        # Compose q = base * delta
        cw = bw * rw - bx * rx - by * ry - bz * rz
        cx = bw * rx + bx * rw + by * rz - bz * ry
        cy = bw * ry - bx * rz + by * rw + bz * rx
        cz = bw * rz + bx * ry - by * rx + bz * rw
        quats[i] = np.asarray(vtx_to_gltf_quat([cw, cx, cy, cz]), dtype=np.float32)
    return AnimationChannelSpec(node_name=node_name, path="rotation", times=t_arr, values=quats)


def make_vtx_translation_channel(
    node_name: str,
    times: list[float] | np.ndarray,
    positions_vtx: list[list[float]] | np.ndarray,
) -> AnimationChannelSpec:
    """Helper converting VTX Z-up local translation keyframes into a glTF Y-up translation channel."""
    t_arr = np.asarray(times, dtype=np.float32)
    pts = np.asarray(positions_vtx, dtype=np.float64)
    out = np.zeros((len(t_arr), 3), dtype=np.float32)
    for i, p in enumerate(pts):
        out[i] = np.asarray(vtx_to_gltf_vec(p), dtype=np.float32)
    return AnimationChannelSpec(node_name=node_name, path="translation", times=t_arr, values=out)


def _load_font(size: int, italic: bool = False) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    candidates = _FONT_ITALIC_CANDIDATES if italic else _FONT_CANDIDATES
    for fp in candidates:
        if Path(fp).is_file():
            return ImageFont.truetype(fp, size=size)
    return ImageFont.load_default()


def render_flank_decal_png(
    marque_prefix: str = "VTX",
    text: str = "JS - Habilis",
    width: int = 1024,
    height: int = 256,
) -> bytes:
    """Deterministically render a crisp transparent-background RGBA PNG flank signature decal.

    Reads strictly left-to-right: `VTX  /  JS - Habilis` with brushed-silver typography,
    canted burnt-orange divider slash (#FF6B1A), and subtle glacial-cyan accent line (#00E5FF).
    """
    if Image is None:
        raw_rows = b"\x00" + (b"\x00\x00\x00\x00" * width)
        idat = zlib.compress(raw_rows * height, level=6)

        def _chunk(tag: bytes, data: bytes) -> bytes:
            return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

        ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
        return b"\x89PNG\r\n\x1a\n" + _chunk(b"IHDR", ihdr) + _chunk(b"IDAT", idat) + _chunk(b"IEND", b"")

    img = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    # Subtle dark translucent motorsport pill backplate shadow behind text for high legibility
    font_marque = _load_font(int(height * 0.48), italic=True)
    font_model = _load_font(int(height * 0.36), italic=False)

    marque = marque_prefix.strip()
    model = text.strip()

    # Measure layout to center horizontally & vertically
    bb_m = draw.textbbox((0, 0), marque, font=font_marque)
    w_m = bb_m[2] - bb_m[0]
    h_m = bb_m[3] - bb_m[1]

    bb_t = draw.textbbox((0, 0), model, font=font_model)
    w_t = bb_t[2] - bb_t[0]
    h_t = bb_t[3] - bb_t[1]

    slash_gap = int(width * 0.075)
    total_w = w_m + slash_gap + w_t
    start_x = max(24, (width - total_w) // 2)
    cy = height // 2

    # Subtle drop-shadow + crisp brushed silver VTX marque
    mx = start_x
    my = cy - h_m // 2 - bb_m[1]
    for ox, oy in ((3, 3), (-1, 1), (1, -1)):
        draw.text((mx + ox, my + oy), marque, font=font_marque, fill=(8, 22, 30, 210))
    draw.text((mx, my), marque, font=font_marque, fill=(232, 244, 250, 255))

    # Crisp glacial-cyan micro-bar beneath marque
    bar_y = cy + h_m // 2 + 12
    draw.rectangle([mx, bar_y, mx + w_m, bar_y + 5], fill=(0, 229, 255, 240))

    # Canted burnt-orange motorsport slash `/` divider
    sx = mx + w_m + slash_gap // 2
    sh = int(height * 0.34)
    tilt = int(height * 0.12)
    thick = max(8, int(width * 0.011))
    poly = [
        (sx - tilt - thick // 2, cy + sh),
        (sx - tilt + thick // 2, cy + sh),
        (sx + tilt + thick // 2, cy - sh),
        (sx + tilt - thick // 2, cy - sh),
    ]
    shadow_poly = [(px + 3, py + 3) for px, py in poly]
    draw.polygon(shadow_poly, fill=(10, 18, 24, 200))
    draw.polygon(poly, fill=(255, 107, 26, 255))

    # Model designation `JS - Habilis`
    tx = mx + w_m + slash_gap
    ty = cy - h_t // 2 - bb_t[1]
    for ox, oy in ((3, 3), (-1, 1), (1, -1)):
        draw.text((tx + ox, ty + oy), model, font=font_model, fill=(8, 22, 30, 210))
    draw.text((tx, ty), model, font=font_model, fill=(220, 234, 242, 255))

    buf = io.BytesIO()
    img.save(buf, format="PNG", compress_level=6, optimize=False)
    return buf.getvalue()


def _mesh_vtx_to_gltf_arrays(mesh: MeshData) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """Transform body-local MeshData from VTX Z-up (X, Y, Z) to glTF Y-up (X, Z, -Y)."""
    pos = np.empty_like(mesh.positions, dtype="<f4")
    pos[:, 0] = mesh.positions[:, 0]
    pos[:, 1] = mesh.positions[:, 2]
    pos[:, 2] = -mesh.positions[:, 1]

    nrm = np.empty_like(mesh.normals, dtype="<f4")
    nrm[:, 0] = mesh.normals[:, 0]
    nrm[:, 1] = mesh.normals[:, 2]
    nrm[:, 2] = -mesh.normals[:, 1]
    # Re-normalize defensively to float32 unit length
    lens = np.linalg.norm(nrm, axis=1, keepdims=True)
    safe = np.where(lens > 1e-8, lens, 1.0)
    nrm = np.where(lens > 1e-8, nrm / safe, np.array([0.0, 1.0, 0.0], dtype="<f4")).astype("<f4")

    uvs = np.ascontiguousarray(mesh.uvs, dtype="<f4")
    if len(pos) < 65535:
        idx = np.ascontiguousarray(mesh.indices, dtype="<u2")
    else:
        idx = np.ascontiguousarray(mesh.indices, dtype="<u4")
    return pos, nrm, uvs, idx


def build_glb_with_animations(
    nodes: list[NodeSpec],
    materials: list[MaterialSpec],
    textures: list[TextureSpec] | None = None,
    animations: list[AnimationClipSpec] | None = None,
    generator: str = "VTX Spec-First Asset Pipeline",
) -> bytes:
    """Serialize hierarchical nodes, PBR materials, embedded PNG textures, and glTF animations to GLB.

    This is the shared deterministic zero-Blender serializer for BOTH Stage 2 core builds
    and Stage 4 pivot-locked finish skins.
    """
    binary = bytearray()
    gltf: dict[str, Any] = {
        "asset": {"version": "2.0", "generator": generator},
        "scene": 0,
        "scenes": [{"nodes": []}],
        "nodes": [],
        "meshes": [],
        "materials": [],
        "accessors": [],
        "bufferViews": [],
    }
    extensions_used: list[str] = []

    def _pad4() -> None:
        while len(binary) % 4:
            binary.append(0)

    def _add_buffer_view(raw: bytes, target: int | None = None) -> int:
        _pad4()
        view: dict[str, Any] = {
            "buffer": 0,
            "byteOffset": len(binary),
            "byteLength": len(raw),
        }
        if target is not None:
            view["target"] = target
        binary.extend(raw)
        gltf["bufferViews"].append(view)
        return len(gltf["bufferViews"]) - 1

    def _add_accessor(
        arr: np.ndarray,
        acc_type: str,
        comp_type: int,
        target: int | None = None,
        include_bounds: bool = False,
    ) -> int:
        raw = np.ascontiguousarray(arr).tobytes()
        bv_idx = _add_buffer_view(raw, target=target)
        acc: dict[str, Any] = {
            "bufferView": bv_idx,
            "componentType": comp_type,
            "count": int(len(arr)),
            "type": acc_type,
        }
        if include_bounds and len(arr) > 0:
            if arr.ndim == 1:
                acc["min"] = [float(arr.min())]
                acc["max"] = [float(arr.max())]
            else:
                acc["min"] = [float(v) for v in arr.min(axis=0)]
                acc["max"] = [float(v) for v in arr.max(axis=0)]
        gltf["accessors"].append(acc)
        return len(gltf["accessors"]) - 1

    # 1. Pack embedded PNG textures + samplers
    tex_index: dict[str, int] = {}
    if textures:
        gltf["images"] = []
        gltf["samplers"] = []
        gltf["textures"] = []
        for tex in textures:
            bv = _add_buffer_view(tex.png_bytes, target=None)
            img_idx = len(gltf["images"])
            gltf["images"].append(
                {"name": tex.name, "bufferView": bv, "mimeType": tex.mime_type}
            )
            samp_idx = len(gltf["samplers"])
            gltf["samplers"].append(
                {
                    "magFilter": 9729,  # LINEAR
                    "minFilter": 9987,  # LINEAR_MIPMAP_LINEAR
                    "wrapS": int(tex.wrap_s),
                    "wrapT": int(tex.wrap_t),
                }
            )
            t_idx = len(gltf["textures"])
            gltf["textures"].append(
                {"name": tex.name, "sampler": samp_idx, "source": img_idx}
            )
            tex_index[tex.name] = t_idx

    # 2. Pack PBR materials
    mat_index: dict[str, int] = {}
    for m in materials:
        pbr: dict[str, Any] = {
            "baseColorFactor": [float(c) for c in m.base_color_factor],
            "metallicFactor": float(m.metallic_factor),
            "roughnessFactor": float(m.roughness_factor),
        }
        if m.base_color_texture:
            if m.base_color_texture not in tex_index:
                raise ValueError(f"Material {m.name!r} references missing texture {m.base_color_texture!r}")
            pbr["baseColorTexture"] = {"index": tex_index[m.base_color_texture]}
        if m.metallic_roughness_texture:
            if m.metallic_roughness_texture not in tex_index:
                raise ValueError(
                    f"Material {m.name!r} references missing texture {m.metallic_roughness_texture!r}"
                )
            pbr["metallicRoughnessTexture"] = {"index": tex_index[m.metallic_roughness_texture]}

        mat_obj: dict[str, Any] = {
            "name": m.name,
            "pbrMetallicRoughness": pbr,
        }
        if m.alpha_mode != "OPAQUE":
            mat_obj["alphaMode"] = m.alpha_mode
        if m.double_sided:
            mat_obj["doubleSided"] = True
        if m.normal_texture:
            if m.normal_texture not in tex_index:
                raise ValueError(f"Material {m.name!r} references missing normal texture {m.normal_texture!r}")
            mat_obj["normalTexture"] = {
                "index": tex_index[m.normal_texture],
                "scale": float(m.normal_scale),
            }

        mat_exts: dict[str, Any] = {}
        if m.emissive_strength > 0.0:
            ef = m.emissive_factor if m.emissive_factor is not None else m.base_color_factor[:3]
            mat_obj["emissiveFactor"] = [max(0.0, min(1.0, float(c))) for c in ef]
            if abs(m.emissive_strength - 1.0) > 1e-6:
                mat_exts["KHR_materials_emissive_strength"] = {
                    "emissiveStrength": float(m.emissive_strength)
                }
                if "KHR_materials_emissive_strength" not in extensions_used:
                    extensions_used.append("KHR_materials_emissive_strength")
        if m.clearcoat_factor > 0.0:
            mat_exts["KHR_materials_clearcoat"] = {
                "clearcoatFactor": float(m.clearcoat_factor),
                "clearcoatRoughnessFactor": float(m.clearcoat_roughness),
            }
            if "KHR_materials_clearcoat" not in extensions_used:
                extensions_used.append("KHR_materials_clearcoat")
        if mat_exts:
            mat_obj["extensions"] = mat_exts

        mat_index[m.name] = len(gltf["materials"])
        gltf["materials"].append(mat_obj)

    # 3. Pack hierarchical nodes & meshes
    node_index: dict[str, int] = {}
    for idx, nd in enumerate(nodes):
        if nd.name in node_index:
            raise ValueError(f"Duplicate GLB node name: {nd.name!r}")
        node_index[nd.name] = idx

    children_by_idx: dict[int, list[int]] = {}
    root_indices: list[int] = []
    for idx, nd in enumerate(nodes):
        if nd.parent is None or nd.parent == "world":
            root_indices.append(idx)
        else:
            if nd.parent not in node_index:
                raise ValueError(f"Node {nd.name!r} references unknown parent {nd.parent!r}")
            children_by_idx.setdefault(node_index[nd.parent], []).append(idx)

    gltf["scenes"][0]["nodes"] = root_indices

    for idx, nd in enumerate(nodes):
        node_obj: dict[str, Any] = {
            "name": nd.name,
            "translation": vtx_to_gltf_vec(nd.translation_vtx),
        }
        if nd.rotation_vtx_wxyz is not None:
            q_gltf = vtx_to_gltf_quat(nd.rotation_vtx_wxyz)
            # Only emit rotation if non-identity
            if abs(q_gltf[0]) > 1e-8 or abs(q_gltf[1]) > 1e-8 or abs(q_gltf[2]) > 1e-8:
                node_obj["rotation"] = q_gltf
        if idx in children_by_idx:
            node_obj["children"] = children_by_idx[idx]
        if nd.extras:
            node_obj["extras"] = nd.extras

        primitives: list[dict[str, Any]] = []
        for mat_name, mesh in nd.meshes_vtx.items():
            if len(mesh.indices) == 0 or len(mesh.positions) == 0:
                continue
            if mat_name not in mat_index:
                raise ValueError(f"Node {nd.name!r} mesh references unknown material {mat_name!r}")
            pos, nrm, uvs, tri_idx = _mesh_vtx_to_gltf_arrays(mesh)
            idx_comp = _COMP_UNSIGNED_SHORT if tri_idx.dtype == np.dtype("<u2") else _COMP_UNSIGNED_INT
            prim = {
                "attributes": {
                    "POSITION": _add_accessor(pos, "VEC3", _COMP_FLOAT, _ARRAY_BUFFER, include_bounds=True),
                    "NORMAL": _add_accessor(nrm, "VEC3", _COMP_FLOAT, _ARRAY_BUFFER, include_bounds=False),
                    "TEXCOORD_0": _add_accessor(uvs, "VEC2", _COMP_FLOAT, _ARRAY_BUFFER, include_bounds=False),
                },
                "indices": _add_accessor(tri_idx, "SCALAR", idx_comp, _ELEMENT_ARRAY_BUFFER, include_bounds=False),
                "material": mat_index[mat_name],
                "mode": 4,  # TRIANGLES
            }
            primitives.append(prim)

        if primitives:
            mesh_idx = len(gltf["meshes"])
            gltf["meshes"].append({"name": nd.name, "primitives": primitives})
            node_obj["mesh"] = mesh_idx

        gltf["nodes"].append(node_obj)

    # 4. Pack glTF 2.0 animations (optional, used by Stage 4 finish skin)
    if animations:
        gltf["animations"] = []
        for clip in animations:
            samplers_json = []
            channels_json = []
            for ch in clip.channels:
                if ch.node_name not in node_index:
                    raise ValueError(f"Animation {clip.name!r} targets unknown node {ch.node_name!r}")
                t_arr = np.ascontiguousarray(ch.times, dtype="<f4")
                v_arr = np.ascontiguousarray(ch.values, dtype="<f4")
                val_type = "VEC4" if ch.path == "rotation" else "VEC3"
                in_acc = _add_accessor(t_arr, "SCALAR", _COMP_FLOAT, target=None, include_bounds=True)
                out_acc = _add_accessor(v_arr, val_type, _COMP_FLOAT, target=None, include_bounds=False)
                samp_i = len(samplers_json)
                samplers_json.append(
                    {
                        "input": in_acc,
                        "output": out_acc,
                        "interpolation": ch.interpolation,
                    }
                )
                channels_json.append(
                    {
                        "sampler": samp_i,
                        "target": {"node": node_index[ch.node_name], "path": ch.path},
                    }
                )
            gltf["animations"].append(
                {"name": clip.name, "channels": channels_json, "samplers": samplers_json}
            )

    if extensions_used:
        gltf["extensionsUsed"] = extensions_used

    _pad4()
    gltf["buffers"] = [{"byteLength": len(binary)}]
    meta = json.dumps(gltf, separators=(",", ":"), ensure_ascii=True).encode("utf-8")
    meta += b" " * (-len(meta) % 4)
    total_len = 12 + 8 + len(meta) + 8 + len(binary)
    header = struct.pack("<4sIII4s", b"glTF", 2, total_len, len(meta), b"JSON")
    bin_header = struct.pack("<I4s", len(binary), b"BIN\x00")
    return header + meta + bin_header + bytes(binary)


def build_glb(
    nodes: list[NodeSpec],
    materials: list[MaterialSpec],
    textures: list[TextureSpec] | None = None,
    generator: str = "VTX Spec-First Asset Pipeline",
) -> bytes:
    """Serialize static hierarchical GLB (convenience wrapper over build_glb_with_animations)."""
    return build_glb_with_animations(
        nodes=nodes,
        materials=materials,
        textures=textures,
        animations=None,
        generator=generator,
    )


def build_spec_scene_components(
    spec: dict[str, Any],
) -> tuple[list[NodeSpec], list[MaterialSpec], list[TextureSpec]]:
    """Build NodeSpec, MaterialSpec, and TextureSpec lists from a validated VTX asset spec.

    Exposed cleanly so Stage 4 (`habilis-finish`) can reuse the exact base node hierarchy,
    pivots, and procedural meshes while swapping in hero textures and glTF animations.
    """
    textures: list[TextureSpec] = []
    decal_mat_name: str | None = None
    decal_tex_name = "tex_flank_signature_decal"

    flank = spec.get("flank_signature")
    if isinstance(flank, dict) and flank.get("text"):
        decal_mat_name = flank.get("material", "MAT_Habilis_Branding_Decal")
        decal_png = render_flank_decal_png(
            marque_prefix=flank.get("marque_prefix", "VTX"),
            text=flank["text"],
        )
        textures.append(
            TextureSpec(
                name=decal_tex_name,
                png_bytes=decal_png,
                wrap_s=33071,  # CLAMP_TO_EDGE
                wrap_t=33071,
            )
        )

    materials: list[MaterialSpec] = []
    for mat_name, mat_def in spec["materials"].items():
        if "srgb_hex" in mat_def:
            lin_rgb = srgb_hex_to_linear_rgb(mat_def["srgb_hex"])
            alpha = float(mat_def.get("alpha", 1.0))
            base_color = [*lin_rgb, alpha]
        else:
            rgba = [float(c) for c in mat_def["rgba"]]
            base_color = rgba
            alpha = rgba[3]

        is_decal = mat_name == decal_mat_name
        alpha_mode = mat_def.get("alpha_mode")
        if alpha_mode is None:
            alpha_mode = "BLEND" if (alpha < 0.999 or is_decal) else "OPAQUE"

        emissive_strength = float(mat_def.get("emissive_strength", 0.0))
        emissive_factor = mat_def.get("emissive_factor")
        if emissive_factor is None and emissive_strength > 0.0:
            emissive_factor = base_color[:3]

        materials.append(
            MaterialSpec(
                name=mat_name,
                # For textured decals, keep baseColorFactor white so PNG RGBA colors pass unmodified!
                base_color_factor=[1.0, 1.0, 1.0, 1.0] if is_decal else base_color,
                metallic_factor=float(mat_def.get("metallic", 0.0)),
                roughness_factor=float(mat_def.get("roughness", 0.5)),
                alpha_mode=alpha_mode,
                double_sided=bool(mat_def.get("double_sided", False)),
                emissive_factor=emissive_factor,
                emissive_strength=emissive_strength,
                clearcoat_factor=float(mat_def.get("clearcoat", 0.0)),
                clearcoat_roughness=float(mat_def.get("clearcoat_roughness", 0.14)),
                base_color_texture=decal_tex_name if is_decal else None,
            )
        )

    nodes: list[NodeSpec] = []
    for body in spec["bodies"]:
        meshes = generate_body_meshes(body, root_spec=spec)
        extras = {
            "body_id": body["id"],
            "parent": body["parent"],
            "mass_kg": float(body["inertial"]["mass_kg"]),
            "joints": [j["name"] for j in body.get("joints", [])],
        }
        nodes.append(
            NodeSpec(
                name=body["id"],
                parent=None if body["parent"] == "world" else body["parent"],
                translation_vtx=[float(c) for c in body["pos_m"]],
                rotation_vtx_wxyz=body.get("quat"),
                meshes_vtx=meshes,
                extras=extras,
            )
        )

    return nodes, materials, textures


def build_glb_from_spec(
    spec: dict[str, Any],
    generator: str = "VTX Spec-First Asset Pipeline",
) -> bytes:
    """Compile a validated declarative VTX asset spec directly into deterministic binary GLB."""
    nodes, materials, textures = build_spec_scene_components(spec)
    return build_glb(nodes=nodes, materials=materials, textures=textures, generator=generator)
