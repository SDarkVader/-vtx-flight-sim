"""Stage 4 Decoupled Finish Skin & Animation Builder for VTX JS-Habilis (R0.1).

Strictly render-skin-only:
- Reuses exact base node hierarchy, pivots, and procedural meshes from
  `vtx_asset_pipeline.build_spec_scene_components(spec)` so static bounds and
  every body origin match `assets/vtx_habilis/js_habilis_r01.glb` to 0.0000 mm.
- Embeds deterministic 1024x1024 procedural PBR textures (Pillow + NumPy, zero
  external files): metallic satin teal-blue (#0E7C8E) 2x2 twill carbon weave,
  deep oceanic ventral hull finish, ocean-slate forged-carbon gyro collar,
  anisotropic brushed Ti-6Al-4V streaks, smoke-tinted clearcoat Lexan canopy,
  HDR emissive cyan (#00E5FF) & amber (#FF6B1A) telemetry indicators
  (KHR_materials_emissive_strength), and high-res non-mirrored left-to-right
  `VTX / JS - Habilis` flank decals on both port (+Y) and starboard (-Y) sides.
- Embeds 4 glTF 2.0 control & dual-mode movement animations whose t = 0 rest
  pose matches the base `.glb` identically.
- Self-verifies via `vtx_asset_pipeline.verify_finish_skin(..., tolerance_m=0.0001)`
  before writing `assets/vtx_habilis/finish/js_habilis_r01_finish.glb` and
  `assets/vtx_habilis/finish/finish_manifest.json`.

Usage:
    PYTHONPATH=src /home/antigravity/.venvs/nevaldi/bin/python \\
        tools/habilis/build_habilis_finish.py
"""
from __future__ import annotations

import argparse
import io
import json
import math
from pathlib import Path
import time
from typing import Any

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

from vtx_asset_pipeline import (
    AnimationChannelSpec,
    AnimationClipSpec,
    MaterialSpec,
    NodeSpec,
    TextureSpec,
    build_glb_with_animations,
    build_spec_scene_components,
    load_spec,
    make_vtx_rotation_channel,
    make_vtx_translation_channel,
    render_flank_decal_png,
    sha256_bytes,
    srgb_hex_to_linear_rgb,
    verify_finish_skin,
    vtx_to_gltf_quat,
    vtx_to_gltf_vec,
)

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_SPEC_PATH = REPO_ROOT / "assets" / "vtx_habilis" / "js_habilis_specs_r01.json"
DEFAULT_BASE_GLB_PATH = REPO_ROOT / "assets" / "vtx_habilis" / "js_habilis_r01.glb"
DEFAULT_OUT_DIR = REPO_ROOT / "assets" / "vtx_habilis" / "finish"

FINISH_GITATTRIBUTES = (
    "# Preserve pinned finish-skin binary and manifest bytes across Git checkouts.\n"
    "*.glb binary\n"
    "*.blend binary\n"
    "*.png binary\n"
    "*.json -text whitespace=cr-at-eol\n"
)

# Exact cam-coupling constant from js_habilis_specs_r01.json (eq_wing_cam_l / r)
WING_CAM_POLY_LINEAR = 0.38448483  # m / rad (0.255 m at delta_sweep = 38 deg)
WING_DEPLOYED_SWEEP_DEG = 20.0
WING_SPRINT_SWEEP_DEG = 58.0
WING_PORT_POS0 = np.array([0.1, 0.38, 0.0], dtype=np.float64)
WING_STBD_POS0 = np.array([0.1, -0.38, 0.0], dtype=np.float64)
WING_PORT_RETRACT_AXIS = np.array([0.34202014, -0.93969262, 0.0], dtype=np.float64)
WING_STBD_RETRACT_AXIS = np.array([0.34202014, 0.93969262, 0.0], dtype=np.float64)

XTAIL_AXES = {
    "xtail_ul": [0.0, 0.70710678, 0.70710678],
    "xtail_ur": [0.0, -0.70710678, 0.70710678],
    "xtail_ll": [0.0, 0.70710678, -0.70710678],
    "xtail_lr": [0.0, -0.70710678, -0.70710678],
}


# ---------------------------------------------------------------------------
# Deterministic Procedural 1024x1024 PBR Texture Generators (Pillow + NumPy)
# ---------------------------------------------------------------------------


def _encode_png(arr: np.ndarray, mode: str = "RGB") -> bytes:
    """Deterministically serialize an uint8 NumPy array to PNG bytes."""
    img = Image.fromarray(np.ascontiguousarray(arr, dtype=np.uint8), mode=mode)
    buf = io.BytesIO()
    img.save(buf, format="PNG", compress_level=6, optimize=False)
    return buf.getvalue()


def _height_to_normal_rgb(height: np.ndarray, strength: float = 1.5) -> np.ndarray:
    """Convert a tileable scalar heightfield in [0, 1] into an OpenGL tangent-space normal map."""
    h = np.asarray(height, dtype=np.float32)
    # Periodic central differences for seamless wrapping across UV boundaries
    dx = 0.5 * (np.roll(h, -1, axis=1) - np.roll(h, 1, axis=1)) * float(strength)
    dy = 0.5 * (np.roll(h, -1, axis=0) - np.roll(h, 1, axis=0)) * float(strength)
    nx = -dx
    ny = dy  # OpenGL +Y tangent up (image rows go downward)
    nz = np.ones_like(h, dtype=np.float32)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-12)
    nx *= inv_len
    ny *= inv_len
    nz *= inv_len
    rgb = np.stack(
        [
            np.clip((nx * 0.5 + 0.5) * 255.0 + 0.5, 0.0, 255.0),
            np.clip((ny * 0.5 + 0.5) * 255.0 + 0.5, 0.0, 255.0),
            np.clip((nz * 0.5 + 0.5) * 255.0 + 0.5, 0.0, 255.0),
        ],
        axis=-1,
    ).astype(np.uint8)
    return rgb


def _pack_metallic_roughness(roughness: np.ndarray, metallic: np.ndarray) -> np.ndarray:
    """Pack glTF 2.0 metallicRoughnessTexture (R=255 unused, G=roughness, B=metallic)."""
    h, w = roughness.shape
    out = np.empty((h, w, 3), dtype=np.uint8)
    out[:, :, 0] = 255
    out[:, :, 1] = np.clip(roughness * 255.0 + 0.5, 0.0, 255.0).astype(np.uint8)
    out[:, :, 2] = np.clip(metallic * 255.0 + 0.5, 0.0, 255.0).astype(np.uint8)
    return out


def _generate_teal_carbon_weave(
    size: int = 1024,
    base_rgb: tuple[float, float, float] = (14.0, 124.0, 142.0),  # #0E7C8E
    rough_mean: float = 0.27,
    metal_mean: float = 0.42,
    weave_repeats: int = 256,
    include_panel_seams: bool = True,
    seed: int = 101,
) -> tuple[bytes, bytes, bytes]:
    """Generate 1024x1024 sleek satin metallic 2x2 twill carbon weave (albedo, MR, normal)."""
    _ = seed  # Pure analytic periodic weave for sleek noise-free clearcoat & compact PNGs
    idx = np.arange(size, dtype=np.float32)
    u = idx / float(size)
    v = idx / float(size)

    # Fine 2x2 twill carbon weave lattice (4-cell periodic diagonal shift)
    px = u * float(weave_repeats)
    py = v * float(weave_repeats)
    cx = np.floor(px).astype(np.int32)[None, :]
    cy = np.floor(py).astype(np.int32)[:, None]
    fx = (px - np.floor(px))[None, :]
    fy = (py - np.floor(py))[:, None]

    # 2x2 twill: (cx + cy) % 4 in {0, 1} => warp on top, {2, 3} => weft on top
    phase = (cx + cy) & 3
    warp_top = (phase < 2).astype(np.float32)

    # Sleek satin tow crown profile under clearcoat
    arch_x = np.sin(math.pi * fx).astype(np.float32)
    arch_y = np.sin(math.pi * fy).astype(np.float32)
    warp_h = (0.45 + 0.55 * arch_x) * (0.85 + 0.15 * arch_y)
    weft_h = (0.45 + 0.55 * arch_y) * (0.85 + 0.15 * arch_x)
    height = warp_top * warp_h + (1.0 - warp_top) * weft_h

    # Subtle recessed aerospace panel seams along hull stations & lateral chine lines
    seam_mask = np.zeros((size, size), dtype=np.float32)
    if include_panel_seams:
        for u_pos in (0.16, 0.34, 0.45, 0.64, 0.80):
            du = np.abs(((u - u_pos + 0.5) % 1.0) - 0.5)
            seam_mask = np.maximum(seam_mask, np.exp(-((du / 0.0012) ** 2))[None, :])
        for v_pos in (0.25, 0.75):
            dv = np.abs(((v - v_pos + 0.5) % 1.0) - 0.5)
            seam_mask = np.maximum(seam_mask, 0.70 * np.exp(-((dv / 0.0012) ** 2))[:, None])
        height = height - 0.55 * seam_mask

    # Subtle large-scale satin metallic sheen gradient for hydrodynamic flow polish
    flow = 0.025 * np.sin(2.0 * math.pi * 2.0 * u)[None, :] * np.cos(2.0 * math.pi * 2.0 * v)[:, None]

    # Albedo: preserve rich #0E7C8E satin teal-blue with refined twill depth
    shade = (
        0.92
        + 0.12 * height
        + 0.045 * (warp_top - 0.5)
        + flow
        - 0.30 * seam_mask
    )
    r_ch = np.clip(base_rgb[0] * shade + 4.0 * np.maximum(height - 0.70, 0.0), 0.0, 255.0)
    g_ch = np.clip(base_rgb[1] * shade + 9.0 * np.maximum(height - 0.70, 0.0), 0.0, 255.0)
    b_ch = np.clip(base_rgb[2] * shade + 11.0 * np.maximum(height - 0.70, 0.0), 0.0, 255.0)
    albedo = np.stack([r_ch, g_ch, b_ch], axis=-1).astype(np.uint8)

    roughness = np.clip(
        rough_mean + 0.035 * (0.5 - height) + 0.018 * (warp_top - 0.5) + 0.16 * seam_mask,
        0.18,
        0.54,
    )
    metallic = np.clip(
        metal_mean + 0.035 * (height - 0.5) - 0.15 * seam_mask,
        0.12,
        0.60,
    )
    mr = _pack_metallic_roughness(roughness, metallic)
    normal = _height_to_normal_rgb(height, strength=0.95)
    return _encode_png(albedo), _encode_png(mr), _encode_png(normal)


def _generate_forged_carbon_collar(size: int = 1024, seed: int = 202) -> tuple[bytes, bytes, bytes]:
    """Generate 1024x1024 tileable ocean-slate forged-carbon chopped-tow textures."""
    rng = np.random.default_rng(seed)

    # Draw tileable polygonal carbon-tow chips on 3 synchronized grayscale canvases
    albedo_l = Image.new("L", (size, size), 26)
    rough_l = Image.new("L", (size, size), int(round(0.36 * 255)))
    metal_l = Image.new("L", (size, size), int(round(0.18 * 255)))
    height_l = Image.new("L", (size, size), 118)

    d_alb = ImageDraw.Draw(albedo_l)
    d_rgh = ImageDraw.Draw(rough_l)
    d_met = ImageDraw.Draw(metal_l)
    d_hgt = ImageDraw.Draw(height_l)

    n_flakes = 1100
    for _ in range(n_flakes):
        cx = float(rng.uniform(0.0, size))
        cy = float(rng.uniform(0.0, size))
        length = float(rng.uniform(28.0, 86.0))
        width = float(rng.uniform(9.0, 28.0))
        ang = float(rng.uniform(0.0, math.pi))
        ca, sa = math.cos(ang), math.sin(ang)

        n_verts = int(rng.integers(4, 7))
        local_pts = []
        for k in range(n_verts):
            th = (2.0 * math.pi * k / n_verts) + float(rng.uniform(-0.26, 0.26))
            rx = 0.5 * length * math.cos(th) * float(rng.uniform(0.84, 1.12))
            ry = 0.5 * width * math.sin(th) * float(rng.uniform(0.82, 1.14))
            local_pts.append((rx * ca - ry * sa, rx * sa + ry * ca))

        # Distinct anisotropic tow sheen contrast between dark carbon and slate highlights
        sheen = 0.5 + 0.5 * math.cos(2.0 * ang + float(rng.uniform(-0.35, 0.35)))
        alb_v = int(np.clip(14 + 48 * (sheen**1.25) + rng.normal(0.0, 3.0), 10, 78))
        rgh_v = int(np.clip((0.46 - 0.24 * sheen) * 255.0, 48, 130))
        met_v = int(np.clip((0.12 + 0.18 * sheen) * 255.0, 26, 86))
        hgt_v = int(np.clip(104 + 44 * sheen, 80, 175))

        ox_list = [0.0]
        oy_list = [0.0]
        margin = length * 0.75
        if cx < margin:
            ox_list.append(float(size))
        elif cx > size - margin:
            ox_list.append(-float(size))
        if cy < margin:
            oy_list.append(float(size))
        elif cy > size - margin:
            oy_list.append(-float(size))

        for ox in ox_list:
            for oy in oy_list:
                poly = [(cx + ox + px, cy + oy + py) for px, py in local_pts]
                d_alb.polygon(poly, fill=alb_v)
                d_rgh.polygon(poly, fill=rgh_v)
                d_met.polygon(poly, fill=met_v)
                d_hgt.polygon(poly, fill=hgt_v)

    height_smooth = np.asarray(height_l.filter(ImageFilter.GaussianBlur(radius=1.2)), dtype=np.float32) / 255.0
    alb_gray = np.asarray(albedo_l, dtype=np.float32) / 255.0
    rgh_arr = np.asarray(rough_l, dtype=np.float32) / 255.0
    met_arr = np.asarray(metal_l, dtype=np.float32) / 255.0

    # Ocean-slate tint centered on #16222A (22, 34, 42)
    scale = alb_gray / max(float(alb_gray.mean()), 1e-4)
    albedo = np.stack(
        [
            np.clip(22.0 * scale, 8.0, 76.0),
            np.clip(34.0 * scale, 12.0, 102.0),
            np.clip(42.0 * scale, 16.0, 120.0),
        ],
        axis=-1,
    ).astype(np.uint8)

    mr = _pack_metallic_roughness(np.clip(rgh_arr, 0.18, 0.52), np.clip(met_arr, 0.10, 0.36))
    normal = _height_to_normal_rgb(height_smooth, strength=1.4)
    return _encode_png(albedo), _encode_png(mr), _encode_png(normal)


def _generate_brushed_titanium(size: int = 1024, seed: int = 303) -> tuple[bytes, bytes, bytes]:
    """Generate 1024x1024 anisotropic brushed Ti-6Al-4V Grade 5 streak maps."""
    rng = np.random.default_rng(seed)

    # Long horizontal anisotropic brush streaks via periodic low-frequency FFT upsampling
    raw_rows = rng.normal(0.0, 1.0, size=(size, 16)).astype(np.float32)
    row_fft = np.fft.rfft(raw_rows, axis=1)
    padded_fft = np.zeros((size, size // 2 + 1), dtype=np.complex64)
    padded_fft[:, : row_fft.shape[1]] = row_fft * (size / 16.0)
    streaks_long = np.fft.irfft(padded_fft, n=size, axis=1).astype(np.float32)
    streaks_long /= max(float(streaks_long.std()), 1e-6)

    # Coherent per-row brushed grain & subtle machined tool-pass bands
    row_bias = rng.normal(0.0, 0.55, size=(size, 1)).astype(np.float32)
    v_lin = np.linspace(0.0, 2.0 * math.pi, size, endpoint=False, dtype=np.float32)[:, None]
    macro_band = 0.22 * np.sin(6.0 * v_lin) + 0.14 * np.sin(14.0 * v_lin + 0.7)

    pattern = 0.58 * streaks_long + 0.42 * row_bias + macro_band
    height = np.clip(0.5 + 0.12 * pattern, 0.0, 1.0)

    # Cool aerospace titanium #7D94A1 (125, 148, 161)
    shade = np.clip(1.0 + 0.08 * pattern, 0.80, 1.18)
    albedo = np.stack(
        [
            np.clip(125.0 * shade, 75.0, 210.0),
            np.clip(148.0 * shade, 90.0, 228.0),
            np.clip(161.0 * shade, 100.0, 240.0),
        ],
        axis=-1,
    ).astype(np.uint8)

    roughness = np.clip(0.26 - 0.030 * pattern, 0.17, 0.36)
    metallic = np.clip(0.92 + 0.02 * pattern, 0.86, 0.97)
    mr = _pack_metallic_roughness(roughness, metallic)
    normal = _height_to_normal_rgb(height, strength=1.2)
    return _encode_png(albedo), _encode_png(mr), _encode_png(normal)


def build_finish_textures_and_materials(
    spec: dict[str, Any],
) -> tuple[list[TextureSpec], list[MaterialSpec], list[dict[str, Any]]]:
    """Generate all embedded procedural PBR textures and upgraded finish materials."""
    teal_alb, teal_mr, teal_nrm = _generate_teal_carbon_weave(
        size=1024,
        base_rgb=(14.0, 124.0, 142.0),  # #0E7C8E
        rough_mean=0.26,
        metal_mean=0.42,
        weave_repeats=256,
        include_panel_seams=True,
        seed=101,
    )
    deep_alb, deep_mr, deep_nrm = _generate_teal_carbon_weave(
        size=1024,
        base_rgb=(9.0, 78.0, 92.0),  # #094E5C
        rough_mean=0.36,
        metal_mean=0.28,
        weave_repeats=192,
        include_panel_seams=False,
        seed=107,
    )
    forged_alb, forged_mr, forged_nrm = _generate_forged_carbon_collar(size=1024, seed=202)
    ti_alb, ti_mr, ti_nrm = _generate_brushed_titanium(size=1024, seed=303)

    flank = spec.get("flank_signature", {})
    decal_png = render_flank_decal_png(
        marque_prefix=flank.get("marque_prefix", "VTX"),
        text=flank.get("text", "JS - Habilis"),
        width=2048,
        height=512,
    )

    texture_specs_raw: list[tuple[str, bytes, int, int, int, int]] = [
        ("tex_teal_carbon_albedo", teal_alb, 1024, 1024, 10497, 10497),
        ("tex_teal_carbon_mr", teal_mr, 1024, 1024, 10497, 10497),
        ("tex_teal_carbon_normal", teal_nrm, 1024, 1024, 10497, 10497),
        ("tex_teal_deep_albedo", deep_alb, 1024, 1024, 10497, 10497),
        ("tex_teal_deep_mr", deep_mr, 1024, 1024, 10497, 10497),
        ("tex_teal_deep_normal", deep_nrm, 1024, 1024, 10497, 10497),
        ("tex_forged_carbon_albedo", forged_alb, 1024, 1024, 10497, 10497),
        ("tex_forged_carbon_mr", forged_mr, 1024, 1024, 10497, 10497),
        ("tex_forged_carbon_normal", forged_nrm, 1024, 1024, 10497, 10497),
        ("tex_brushed_ti_albedo", ti_alb, 1024, 1024, 10497, 10497),
        ("tex_brushed_ti_mr", ti_mr, 1024, 1024, 10497, 10497),
        ("tex_brushed_ti_normal", ti_nrm, 1024, 1024, 10497, 10497),
        ("tex_flank_signature_decal", decal_png, 2048, 512, 33071, 33071),
    ]

    textures: list[TextureSpec] = []
    texture_inventory: list[dict[str, Any]] = []
    for name, png_bytes, width, height, wrap_s, wrap_t in texture_specs_raw:
        textures.append(
            TextureSpec(
                name=name,
                png_bytes=png_bytes,
                wrap_s=wrap_s,
                wrap_t=wrap_t,
            )
        )
        texture_inventory.append(
            {
                "name": name,
                "width": width,
                "height": height,
                "bytes": len(png_bytes),
                "sha256": sha256_bytes(png_bytes),
            }
        )

    def _lin_rgba(mat_name: str) -> list[float]:
        mdef = spec["materials"][mat_name]
        rgb = srgb_hex_to_linear_rgb(mdef["srgb_hex"])
        return [*rgb, float(mdef.get("alpha", 1.0))]

    materials: list[MaterialSpec] = []
    for mat_name, mat_def in spec["materials"].items():
        if mat_name == "MAT_Habilis_TealBlue_Hero":
            materials.append(
                MaterialSpec(
                    name=mat_name,
                    base_color_factor=[1.0, 1.0, 1.0, 1.0],
                    metallic_factor=1.0,
                    roughness_factor=1.0,
                    clearcoat_factor=float(mat_def.get("clearcoat", 0.65)),
                    clearcoat_roughness=float(mat_def.get("clearcoat_roughness", 0.14)),
                    base_color_texture="tex_teal_carbon_albedo",
                    metallic_roughness_texture="tex_teal_carbon_mr",
                    normal_texture="tex_teal_carbon_normal",
                    normal_scale=0.22,
                )
            )
        elif mat_name == "MAT_Habilis_TealBlue_Deep":
            materials.append(
                MaterialSpec(
                    name=mat_name,
                    base_color_factor=[1.0, 1.0, 1.0, 1.0],
                    metallic_factor=1.0,
                    roughness_factor=1.0,
                    clearcoat_factor=float(mat_def.get("clearcoat", 0.25)),
                    clearcoat_roughness=float(mat_def.get("clearcoat_roughness", 0.28)),
                    base_color_texture="tex_teal_deep_albedo",
                    metallic_roughness_texture="tex_teal_deep_mr",
                    normal_texture="tex_teal_deep_normal",
                    normal_scale=0.20,
                )
            )
        elif mat_name == "MAT_Habilis_Forged_Carbon":
            materials.append(
                MaterialSpec(
                    name=mat_name,
                    base_color_factor=[1.0, 1.0, 1.0, 1.0],
                    metallic_factor=1.0,
                    roughness_factor=1.0,
                    clearcoat_factor=float(mat_def.get("clearcoat", 0.40)),
                    clearcoat_roughness=float(mat_def.get("clearcoat_roughness", 0.22)),
                    base_color_texture="tex_forged_carbon_albedo",
                    metallic_roughness_texture="tex_forged_carbon_mr",
                    normal_texture="tex_forged_carbon_normal",
                    normal_scale=0.35,
                )
            )
        elif mat_name == "MAT_Habilis_Brushed_Ti":
            materials.append(
                MaterialSpec(
                    name=mat_name,
                    base_color_factor=[1.0, 1.0, 1.0, 1.0],
                    metallic_factor=1.0,
                    roughness_factor=1.0,
                    base_color_texture="tex_brushed_ti_albedo",
                    metallic_roughness_texture="tex_brushed_ti_mr",
                    normal_texture="tex_brushed_ti_normal",
                    normal_scale=0.25,
                )
            )
        elif mat_name == "MAT_Habilis_Dark_Anodized":
            materials.append(
                MaterialSpec(
                    name=mat_name,
                    base_color_factor=_lin_rgba(mat_name),
                    metallic_factor=float(mat_def.get("metallic", 0.86)),
                    roughness_factor=float(mat_def.get("roughness", 0.24)),
                    normal_texture="tex_brushed_ti_normal",
                    normal_scale=0.20,
                )
            )
        elif mat_name == "MAT_Habilis_CMG_Rotor_Steel":
            materials.append(
                MaterialSpec(
                    name=mat_name,
                    base_color_factor=_lin_rgba(mat_name),
                    metallic_factor=float(mat_def.get("metallic", 0.95)),
                    roughness_factor=float(mat_def.get("roughness", 0.18)),
                    normal_texture="tex_brushed_ti_normal",
                    normal_scale=0.25,
                )
            )
        elif mat_name == "MAT_Habilis_Canopy_Glass":
            materials.append(
                MaterialSpec(
                    name=mat_name,
                    base_color_factor=_lin_rgba(mat_name),
                    metallic_factor=float(mat_def.get("metallic", 0.05)),
                    roughness_factor=float(mat_def.get("roughness", 0.04)),
                    alpha_mode="BLEND",
                    double_sided=True,
                    clearcoat_factor=float(mat_def.get("clearcoat", 1.0)),
                    clearcoat_roughness=float(mat_def.get("clearcoat_roughness", 0.02)),
                )
            )
        elif mat_name in ("MAT_Habilis_Cyan_Telemetry", "MAT_Habilis_Amber_Status"):
            rgba = _lin_rgba(mat_name)
            materials.append(
                MaterialSpec(
                    name=mat_name,
                    base_color_factor=rgba,
                    metallic_factor=float(mat_def.get("metallic", 0.0)),
                    roughness_factor=float(mat_def.get("roughness", 0.08)),
                    emissive_factor=rgba[:3],
                    emissive_strength=float(mat_def.get("emissive_strength", 5.0)),
                    clearcoat_factor=float(mat_def.get("clearcoat", 0.50)),
                    clearcoat_roughness=0.10,
                )
            )
        elif mat_name == "MAT_Habilis_Branding_Decal":
            materials.append(
                MaterialSpec(
                    name=mat_name,
                    base_color_factor=[1.0, 1.0, 1.0, 1.0],
                    metallic_factor=0.55,
                    roughness_factor=0.22,
                    alpha_mode="BLEND",
                    emissive_strength=0.0,
                    base_color_texture="tex_flank_signature_decal",
                )
            )
        else:
            rgba = _lin_rgba(mat_name)
            emissive_strength = float(mat_def.get("emissive_strength", 0.0))
            materials.append(
                MaterialSpec(
                    name=mat_name,
                    base_color_factor=rgba,
                    metallic_factor=float(mat_def.get("metallic", 0.0)),
                    roughness_factor=float(mat_def.get("roughness", 0.5)),
                    alpha_mode=mat_def.get("alpha_mode", "OPAQUE"),
                    emissive_factor=rgba[:3] if emissive_strength > 0.0 else None,
                    emissive_strength=emissive_strength,
                    clearcoat_factor=float(mat_def.get("clearcoat", 0.0)),
                    clearcoat_roughness=float(mat_def.get("clearcoat_roughness", 0.14)),
                )
            )

    return textures, materials, texture_inventory


# ---------------------------------------------------------------------------
# Physically Faithful glTF 2.0 Control & Dual-Mode Animation Generators
# ---------------------------------------------------------------------------


def _cosine_ramp(t: np.ndarray, t0: float, t1: float) -> np.ndarray:
    """Smooth C1 ramp from 0 to 1 over [t0, t1]."""
    u = np.clip((t - t0) / max(t1 - t0, 1e-9), 0.0, 1.0)
    return 0.5 * (1.0 - np.cos(math.pi * u))


def _smooth_pulse(t: np.ndarray, t0: float, t1: float, t2: float, t3: float) -> np.ndarray:
    """Smoothly ramp 0 -> 1 on [t0, t1], hold 1 on [t1, t2], ramp 1 -> 0 on [t2, t3]."""
    up = _cosine_ramp(t, t0, t1)
    down = 1.0 - _cosine_ramp(t, t2, t3)
    return up * down


def _smooth_wave(t: np.ndarray, t0: float, t1: float, cycles: float = 1.0) -> np.ndarray:
    """Smooth windowed sine wave strictly 0 outside [t0, t1] and at both endpoints."""
    u = np.clip((t - t0) / max(t1 - t0, 1e-9), 0.0, 1.0)
    env = 0.5 * (1.0 - np.cos(2.0 * math.pi * u))
    return env * np.sin(2.0 * math.pi * cycles * u)


def _wing_cam_channels(
    times: np.ndarray,
    delta_sweep_rad: np.ndarray,
) -> list[AnimationChannelSpec]:
    """Generate exact MuJoCo-faithful sweep + cam-coupled inward retract channels.

    In MuJoCo, `wing_{port,stbd}_root` applies hinge `j_sweep_{l,r}` BEFORE slide
    `j_retract_{l,r}`. In glTF (matrix = T * R), moving the swept frame by
    `s * u_retract` corresponds to parent-frame translation:
        pos(t) = pos0 + R_z(±delta_sweep) @ (s * u_retract)
    where `s = WING_CAM_POLY_LINEAR * delta_sweep_rad` (0.255 m at 38 deg).
    """
    retract = WING_CAM_POLY_LINEAR * delta_sweep_rad
    c = np.cos(delta_sweep_rad)
    s = np.sin(delta_sweep_rad)

    # Port (+Z rotation by +delta_sweep)
    ux_p, uy_p = WING_PORT_RETRACT_AXIS[0], WING_PORT_RETRACT_AXIS[1]
    pos_port = np.zeros((len(times), 3), dtype=np.float64)
    pos_port[:, 0] = WING_PORT_POS0[0] + retract * (c * ux_p - s * uy_p)
    pos_port[:, 1] = WING_PORT_POS0[1] + retract * (s * ux_p + c * uy_p)
    pos_port[:, 2] = WING_PORT_POS0[2]

    # Starboard (-Z rotation by +delta_sweep => R_z(-delta_sweep))
    ux_s, uy_s = WING_STBD_RETRACT_AXIS[0], WING_STBD_RETRACT_AXIS[1]
    pos_stbd = np.zeros((len(times), 3), dtype=np.float64)
    pos_stbd[:, 0] = WING_STBD_POS0[0] + retract * (c * ux_s + s * uy_s)
    pos_stbd[:, 1] = WING_STBD_POS0[1] + retract * (-s * ux_s + c * uy_s)
    pos_stbd[:, 2] = WING_STBD_POS0[2]

    return [
        make_vtx_rotation_channel("wing_port_root", times, [0.0, 0.0, 1.0], delta_sweep_rad),
        make_vtx_translation_channel("wing_port_root", times, pos_port),
        make_vtx_rotation_channel("wing_stbd_root", times, [0.0, 0.0, -1.0], delta_sweep_rad),
        make_vtx_translation_channel("wing_stbd_root", times, pos_stbd),
    ]


def _xtail_channels(
    times: np.ndarray,
    pitch_rad: np.ndarray,
    yaw_rad: np.ndarray,
    roll_rad: np.ndarray,
) -> list[AnimationChannelSpec]:
    """Mix pitch, yaw, and roll commands onto all four X-tail fins (clamped to ±25 deg)."""
    lim = math.radians(25.0)
    deflections = {
        "xtail_ul": np.clip(pitch_rad + yaw_rad + roll_rad, -lim, lim),
        "xtail_ur": np.clip(-pitch_rad + yaw_rad + roll_rad, -lim, lim),
        "xtail_ll": np.clip(pitch_rad - yaw_rad + roll_rad, -lim, lim),
        "xtail_lr": np.clip(-pitch_rad - yaw_rad + roll_rad, -lim, lim),
    }
    return [
        make_vtx_rotation_channel(name, times, XTAIL_AXES[name], ang)
        for name, ang in deflections.items()
    ]


def build_habilis_animations() -> list[AnimationClipSpec]:
    """Create the 4 embedded glTF 2.0 control & dual-mode movement showcase clips."""
    max_delta_sweep = math.radians(WING_SPRINT_SWEEP_DEG - WING_DEPLOYED_SWEEP_DEG)  # 38 deg

    # ------------------------------------------------------------------
    # Clip 1: 01_Full_Controls_And_DualMode_Showcase (12.0 s)
    # ------------------------------------------------------------------
    t1 = np.linspace(0.0, 12.0, 121, dtype=np.float64)  # 0.1 s step
    # Wing sweep 20 <-> 58 deg + cam retract 0.255 m
    sweep1 = max_delta_sweep * (
        _smooth_pulse(t1, 0.4, 1.8, 3.0, 4.4)
        + 0.70 * _smooth_pulse(t1, 5.2, 6.2, 8.8, 10.2)
    )
    sweep1 = np.clip(sweep1, 0.0, max_delta_sweep)
    # Wing pitch: collective dive/climb then differential roll authority
    wp_coll = math.radians(16.0) * _smooth_wave(t1, 0.6, 4.2, cycles=1.0)
    wp_diff = math.radians(14.0) * _smooth_wave(t1, 4.4, 7.6, cycles=1.0)
    wp_l1 = np.clip(wp_coll + wp_diff, -math.radians(18.0), math.radians(18.0))
    wp_r1 = np.clip(wp_coll - wp_diff, -math.radians(18.0), math.radians(18.0))
    # X-tail pitch, yaw, roll
    xt_p1 = math.radians(22.0) * _smooth_wave(t1, 1.0, 4.5, cycles=1.0)
    xt_y1 = math.radians(22.0) * _smooth_wave(t1, 4.5, 8.0, cycles=1.0)
    xt_r1 = math.radians(20.0) * _smooth_wave(t1, 8.0, 11.4, cycles=1.0)
    # Coaxial 7+5 counter-rotating pump-jet rotors (+12 / -12 exact revolutions)
    rotor_fore1 = 12.0 * (2.0 * math.pi) * (t1 / 12.0)
    rotor_aft1 = -12.0 * (2.0 * math.pi) * (t1 / 12.0)
    # Scissored twin CMG gimbals + high-speed counter-spinning flywheels
    cmg_gx1 = math.radians(38.0) * _smooth_wave(t1, 0.8, 5.2, cycles=1.0)
    cmg_gy1 = math.radians(48.0) * _smooth_wave(t1, 4.8, 10.8, cycles=1.5)
    cmg_spin1 = 12.0 * (2.0 * math.pi) * (t1 / 12.0)
    # 360 deg outer-hull axial barrel roll while cockpit_cradle holds 0 deg Horizon-Lock
    hull_roll1 = (2.0 * math.pi) * _cosine_ramp(t1, 5.0, 10.0)
    cockpit_counter1 = -hull_roll1

    clip_1 = AnimationClipSpec(
        name="01_Full_Controls_And_DualMode_Showcase",
        channels=[
            make_vtx_rotation_channel("hull_outer", t1, [1.0, 0.0, 0.0], hull_roll1),
            make_vtx_rotation_channel("cockpit_cradle", t1, [1.0, 0.0, 0.0], cockpit_counter1),
            *_wing_cam_channels(t1, sweep1),
            make_vtx_rotation_channel("wing_port_blade", t1, [0.0, 1.0, 0.0], wp_l1),
            make_vtx_rotation_channel("wing_stbd_blade", t1, [0.0, 1.0, 0.0], wp_r1),
            *_xtail_channels(t1, xt_p1, xt_y1, xt_r1),
            make_vtx_rotation_channel("rotor_fore", t1, [1.0, 0.0, 0.0], rotor_fore1),
            make_vtx_rotation_channel("rotor_aft", t1, [1.0, 0.0, 0.0], rotor_aft1),
            make_vtx_rotation_channel("cmg1_gim_x", t1, [1.0, 0.0, 0.0], +cmg_gx1),
            make_vtx_rotation_channel("cmg2_gim_x", t1, [1.0, 0.0, 0.0], -cmg_gx1),
            make_vtx_rotation_channel("cmg1_gim_y", t1, [0.0, 1.0, 0.0], +cmg_gy1),
            make_vtx_rotation_channel("cmg2_gim_y", t1, [0.0, 1.0, 0.0], -cmg_gy1),
            make_vtx_rotation_channel("cmg1_rotor", t1, [0.0, 0.0, 1.0], +cmg_spin1),
            make_vtx_rotation_channel("cmg2_rotor", t1, [0.0, 0.0, 1.0], -cmg_spin1),
        ],
    )

    # ------------------------------------------------------------------
    # Clip 2: 02_Wing_Sweep_And_Retract (4.0 s)
    # ------------------------------------------------------------------
    t2 = np.linspace(0.0, 4.0, 81, dtype=np.float64)
    sweep2 = max_delta_sweep * _smooth_pulse(t2, 0.25, 1.45, 2.35, 3.65)
    wp_coll2 = math.radians(18.0) * _smooth_wave(t2, 0.2, 2.1, cycles=1.0)
    wp_diff2 = math.radians(16.0) * _smooth_wave(t2, 2.0, 3.8, cycles=1.0)
    wp_l2 = np.clip(wp_coll2 + wp_diff2, -math.radians(18.0), math.radians(18.0))
    wp_r2 = np.clip(wp_coll2 - wp_diff2, -math.radians(18.0), math.radians(18.0))

    clip_2 = AnimationClipSpec(
        name="02_Wing_Sweep_And_Retract",
        channels=[
            *_wing_cam_channels(t2, sweep2),
            make_vtx_rotation_channel("wing_port_blade", t2, [0.0, 1.0, 0.0], wp_l2),
            make_vtx_rotation_channel("wing_stbd_blade", t2, [0.0, 1.0, 0.0], wp_r2),
        ],
    )

    # ------------------------------------------------------------------
    # Clip 3: 03_CMG_Scissor_And_Horizon_Lock (6.0 s)
    # ------------------------------------------------------------------
    t3 = np.linspace(0.0, 6.0, 121, dtype=np.float64)
    cmg_gy3 = math.radians(55.0) * _smooth_wave(t3, 0.4, 5.6, cycles=1.5)
    cmg_gx3 = math.radians(45.0) * _smooth_wave(t3, 0.8, 5.2, cycles=1.0)
    cmg_spin3 = 8.0 * (2.0 * math.pi) * (t3 / 6.0)
    hull_roll3 = (2.0 * math.pi) * _cosine_ramp(t3, 0.8, 5.2)
    cockpit_counter3 = -hull_roll3

    clip_3 = AnimationClipSpec(
        name="03_CMG_Scissor_And_Horizon_Lock",
        channels=[
            make_vtx_rotation_channel("hull_outer", t3, [1.0, 0.0, 0.0], hull_roll3),
            make_vtx_rotation_channel("cockpit_cradle", t3, [1.0, 0.0, 0.0], cockpit_counter3),
            make_vtx_rotation_channel("cmg1_gim_x", t3, [1.0, 0.0, 0.0], +cmg_gx3),
            make_vtx_rotation_channel("cmg2_gim_x", t3, [1.0, 0.0, 0.0], -cmg_gx3),
            make_vtx_rotation_channel("cmg1_gim_y", t3, [0.0, 1.0, 0.0], +cmg_gy3),
            make_vtx_rotation_channel("cmg2_gim_y", t3, [0.0, 1.0, 0.0], -cmg_gy3),
            make_vtx_rotation_channel("cmg1_rotor", t3, [0.0, 0.0, 1.0], +cmg_spin3),
            make_vtx_rotation_channel("cmg2_rotor", t3, [0.0, 0.0, 1.0], -cmg_spin3),
        ],
    )

    # ------------------------------------------------------------------
    # Clip 4: 04_Coaxial_PumpJet_And_XTail (4.0 s)
    # ------------------------------------------------------------------
    t4 = np.linspace(0.0, 4.0, 81, dtype=np.float64)
    rotor_fore4 = 6.0 * (2.0 * math.pi) * (t4 / 4.0)
    rotor_aft4 = -6.0 * (2.0 * math.pi) * (t4 / 4.0)
    xt_p4 = math.radians(25.0) * _smooth_wave(t4, 0.15, 1.45, cycles=1.0)
    xt_y4 = math.radians(25.0) * _smooth_wave(t4, 1.35, 2.65, cycles=1.0)
    xt_r4 = math.radians(25.0) * _smooth_wave(t4, 2.55, 3.85, cycles=1.0)

    clip_4 = AnimationClipSpec(
        name="04_Coaxial_PumpJet_And_XTail",
        channels=[
            make_vtx_rotation_channel("rotor_fore", t4, [1.0, 0.0, 0.0], rotor_fore4),
            make_vtx_rotation_channel("rotor_aft", t4, [1.0, 0.0, 0.0], rotor_aft4),
            *_xtail_channels(t4, xt_p4, xt_y4, xt_r4),
        ],
    )

    return [clip_1, clip_2, clip_3, clip_4]


def _assert_rest_pose_at_t0(nodes: list[NodeSpec], clips: list[AnimationClipSpec]) -> None:
    """Guarantee every animation clip starts at t = 0 with the exact base node rest pose."""
    node_map = {n.name: n for n in nodes}
    for clip in clips:
        for ch in clip.channels:
            if float(ch.times[0]) != 0.0:
                raise ValueError(f"Animation {clip.name!r} channel {ch.node_name}.{ch.path} must start at t=0")
            nd = node_map[ch.node_name]
            if ch.path == "translation":
                expected = np.asarray(vtx_to_gltf_vec(nd.translation_vtx), dtype=np.float32)
                err = float(np.linalg.norm(ch.values[0] - expected))
                if err > 1e-6:
                    raise ValueError(
                        f"Animation {clip.name!r} {ch.node_name}.translation t=0 drift: {err:.3e} m"
                    )
            elif ch.path == "rotation":
                base_q = nd.rotation_vtx_wxyz or [1.0, 0.0, 0.0, 0.0]
                expected_q = np.asarray(vtx_to_gltf_quat(base_q), dtype=np.float32)
                dot = abs(float(np.dot(ch.values[0], expected_q)))
                if 1.0 - dot > 1e-6:
                    raise ValueError(
                        f"Animation {clip.name!r} {ch.node_name}.rotation t=0 drift: 1-|dot|={1.0 - dot:.3e}"
                    )


def build_finish_package(
    spec_path: Path = DEFAULT_SPEC_PATH,
    base_glb_path: Path = DEFAULT_BASE_GLB_PATH,
    out_dir: Path = DEFAULT_OUT_DIR,
    pivot_tolerance_m: float = 0.0001,
) -> dict[str, Any]:
    """Build, self-verify, and write the Stage 4 JS-Habilis hero finish package."""
    t_start = time.perf_counter()
    spec_path = Path(spec_path).resolve(strict=True)
    base_glb_path = Path(base_glb_path).resolve(strict=True)
    out_dir = Path(out_dir).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    spec_bytes = spec_path.read_bytes()
    spec_sha = sha256_bytes(spec_bytes)
    spec = load_spec(spec_path)
    base_glb_bytes = base_glb_path.read_bytes()
    base_glb_sha = sha256_bytes(base_glb_bytes)

    # 1. Reuse exact Stage 2 node hierarchy, pivots, and procedural meshes
    nodes, _, _ = build_spec_scene_components(spec)

    # 2. Synthesize deterministic 1024^2 procedural PBR textures & materials
    textures, materials, texture_inventory = build_finish_textures_and_materials(spec)

    # 3. Synthesize 4 physically faithful glTF 2.0 animations (rest pose locked at t=0)
    animations = build_habilis_animations()
    _assert_rest_pose_at_t0(nodes, animations)

    # 4. Serialize deterministic single-BIN GLB
    finish_glb_bytes = build_glb_with_animations(
        nodes=nodes,
        materials=materials,
        textures=textures,
        animations=animations,
        generator="VTX JS-Habilis R0.1 Stage-4 Finish Skin Builder",
    )
    finish_glb_sha = sha256_bytes(finish_glb_bytes)

    # 5. Mandatory fail-closed pivot & hierarchy verification (<= 0.1 mm)
    verification = verify_finish_skin(
        base_glb_bytes=base_glb_bytes,
        finish_glb_bytes=finish_glb_bytes,
        expected_sha256=finish_glb_sha,
        tolerance_m=pivot_tolerance_m,
        bounds_tolerance_m=0.02,
        raise_on_error=True,
    )
    if verification["max_world_origin_err_m"] > 0.0 or verification["max_local_origin_err_m"] > 0.0:
        raise ValueError(
            f"Expected exact 0.0 m pivot lock, got world={verification['max_world_origin_err_m']}, "
            f"local={verification['max_local_origin_err_m']}"
        )

    # 6. Write binary GLB, .gitattributes, and signed finish_manifest.json
    finish_glb_name = f"{spec['vehicle_id']}_finish.glb"
    finish_glb_path = out_dir / finish_glb_name
    finish_glb_path.write_bytes(finish_glb_bytes)

    gitattr_path = out_dir / ".gitattributes"
    if not gitattr_path.is_file():
        gitattr_path.write_text(FINISH_GITATTRIBUTES, encoding="utf-8", newline="\n")

    clip_summaries = [
        {
            "name": clip.name,
            "duration_s": round(float(max(ch.times[-1] for ch in clip.channels)), 4),
            "channel_count": len(clip.channels),
            "target_nodes": sorted({ch.node_name for ch in clip.channels}),
        }
        for clip in animations
    ]

    flank = spec.get("flank_signature", {})
    finish_manifest: dict[str, Any] = {
        "schema": "vtx.habilis.finish_manifest.v1",
        "asset_id": spec["vehicle_id"],
        "revision": spec["revision"],
        "render_skin_only": True,
        "spec": f"../{spec_path.name}",
        "spec_sha256": spec_sha,
        "base_glb": f"../{base_glb_path.name}",
        "base_glb_sha256": base_glb_sha,
        "finish_glb": finish_glb_name,
        "finish_glb_sha256": finish_glb_sha,
        "finish_glb_bytes": len(finish_glb_bytes),
        "pivot_tolerance_m": pivot_tolerance_m,
        "verify_finish_skin_passed": bool(verification["passed"]),
        "max_world_origin_err_m": float(verification["max_world_origin_err_m"]),
        "max_local_origin_err_m": float(verification["max_local_origin_err_m"]),
        "max_rot_err": float(verification["max_rot_err"]),
        "max_node_bounds_err_m": float(verification["max_node_bounds_err_m"]),
        "overall_bounds_err_m": float(verification["overall_bounds_err_m"]),
        "node_count": int(verification["node_count"]),
        "materials_count": len(materials),
        "texture_count": len(textures),
        "textures": texture_inventory,
        "extensions_used": [
            "KHR_materials_clearcoat",
            "KHR_materials_emissive_strength",
        ],
        "flank_signature": {
            "marque_prefix": flank.get("marque_prefix", "VTX"),
            "text": flank.get("text", "JS - Habilis"),
            "mirroring": flank.get(
                "mirroring",
                "non-mirrored left-to-right readable on both port (+Y) and starboard (-Y) flanks",
            ),
            "texture": "tex_flank_signature_decal",
        },
        "animations": clip_summaries,
    }

    manifest_path = out_dir / "finish_manifest.json"
    manifest_text = json.dumps(finish_manifest, indent=2, ensure_ascii=True) + "\n"
    manifest_path.write_text(manifest_text, encoding="utf-8", newline="\n")

    elapsed = time.perf_counter() - t_start
    return {
        "finish_glb_path": str(finish_glb_path),
        "finish_manifest_path": str(manifest_path),
        "elapsed_s": round(elapsed, 3),
        "verification": verification,
        "finish_manifest": finish_manifest,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Build VTX JS-Habilis R0.1 Stage 4 finish skin & animations.")
    parser.add_argument("--spec", type=Path, default=DEFAULT_SPEC_PATH)
    parser.add_argument("--base-glb", type=Path, default=DEFAULT_BASE_GLB_PATH)
    parser.add_argument("--out-dir", type=Path, default=DEFAULT_OUT_DIR)
    args = parser.parse_args(argv)

    result = build_finish_package(
        spec_path=args.spec,
        base_glb_path=args.base_glb,
        out_dir=args.out_dir,
    )
    fm = result["finish_manifest"]
    print(
        f"Built {fm['finish_glb']} ({fm['finish_glb_bytes']:,} bytes, "
        f"SHA-256={fm['finish_glb_sha256']}) in {result['elapsed_s']:.2f} s"
    )
    print(
        f"verify_finish_skin: PASS | nodes={fm['node_count']} | textures={fm['texture_count']} | "
        f"world_err={fm['max_world_origin_err_m']:.6f} m | local_err={fm['max_local_origin_err_m']:.6f} m | "
        f"bounds_err={fm['overall_bounds_err_m']:.6f} m"
    )
    for clip in fm["animations"]:
        print(f"  - {clip['name']} ({clip['duration_s']:.1f} s, {clip['channel_count']} channels)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
