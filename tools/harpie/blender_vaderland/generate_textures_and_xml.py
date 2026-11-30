"""Synthesizes high-resolution Vaderland PBR texture sets and generates canonical model.xml.

Reads `harpie_build_manifest.json` from `scratch/harpie_vaderland_build/`, rasterizes 3D world
coordinates per UV island using `asset_build_utils.rasterize_uv_world_fields`, synthesizes
8 dedicated multi-layer PBR texture sets into `scratch/harpie_vaderland/textures/`, and writes
the pure MJZ-ready `scratch/harpie_vaderland/model.xml`.
"""

from __future__ import annotations

import json
import math
import os
import sys

sys.dont_write_bytecode = True

PLUGIN_SCRIPTS = r"C:\Users\steve\.gemini\config\plugins\robotics\skills\blender-creation\scripts"
if PLUGIN_SCRIPTS not in sys.path:
    sys.path.insert(0, PLUGIN_SCRIPTS)

import numpy as np
from PIL import Image, ImageDraw, ImageFont
import trimesh

import asset_build_utils as abu

WORKTREE = os.environ.get("HARPIE_WORKTREE", os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..")))
ASSET_DIR = os.environ.get("HARPIE_ASSET_DIR", os.path.join(WORKTREE, "scratch", "harpie_vaderland"))
BUILD_DIR = os.environ.get("HARPIE_BUILD_DIR", os.path.join(WORKTREE, "scratch", "harpie_vaderland_build"))
MESH_DIR = os.path.join(ASSET_DIR, "meshes")
TEX_DIR = os.path.join(ASSET_DIR, "textures")
os.makedirs(TEX_DIR, exist_ok=True)


def save_png(arr: np.ndarray, path: str, mode: str | None = None) -> None:
    u8 = np.clip(np.round(arr), 0, 255).astype(np.uint8)
    if mode is None:
        mode = "RGB" if u8.ndim == 3 else "L"
    Image.fromarray(u8, mode=mode).save(path, optimize=True)


def hex_rgb(h: str) -> np.ndarray:
    h = h.lstrip("#")
    return np.array([int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)], dtype=np.float32)


def dilate_all(valid: np.ndarray, *arrays: np.ndarray, dist: int = 14) -> list[np.ndarray]:
    return [abu.dilate_uv_gutters(a, valid, max_dist_px=dist) for a in arrays]


def synthesize_textures(meta: dict) -> dict[str, dict[str, str]]:
    """Synthesizes 8 dedicated Vaderland PBR texture packs in `TEX_DIR`."""
    P = meta["P"]
    body_frames = meta["body_frames"]
    vis_meta = meta["visual_meshes"]
    mat_groups = meta["material_groups"]

    half_span = P["wing_half_span_m"]
    c_root = P["wing_root_chord_m"]
    c_tip = P["wing_tip_chord_m"]
    tan_le = math.tan(math.radians(P["wing_le_sweep_deg"]))
    z_root_le = P["wing_root_le_z_m"]

    def get_fields(mat_name: str, res: int) -> dict:
        obj_names = mat_groups[mat_name]
        paths = [os.path.join(MESH_DIR, vis_meta[n]["file"]) for n in obj_names]
        offsets = {n: tuple(body_frames[vis_meta[n]["body"]]["pos"]) for n in obj_names}
        return abu.rasterize_uv_world_fields(paths, canvas_size=res, part_offsets=offsets)

    tex_manifest: dict[str, dict[str, str]] = {}

    # ------------------------------------------------------------------
    # 1. mat_flight_suit (1024x1024): Matte Nomex ripstop + charcoal liner + ribbed seams
    # ------------------------------------------------------------------
    print("[TEX] Synthesizing mat_flight_suit (1024)...")
    f = get_fields("mat_flight_suit", 1024)
    xyz, nrm, valid = f["xyz"], f["normal"], f["valid_mask"]
    x, y, z = xyz[..., 0], xyz[..., 1], xyz[..., 2]
    fbm = abu.fbm_noise_3d(xyz, base_freq=28.0, octaves=4, seed=11)

    c_nomex = hex_rgb("#222e35")
    c_liner = hex_rgb("#121d26")
    c_boot = hex_rgb("#2b363d")
    c_seam = hex_rgb("#3e4f59")

    # High-frequency Nomex ripstop micro-weave in 3D space
    w1 = np.sin(2.0 * math.pi * (x * 165.0 + y * 165.0)) * np.sin(2.0 * math.pi * (z * 165.0))
    ripstop = (np.abs(np.sin(math.pi * (x * 48.0 + y * 48.0))) > 0.94).astype(np.float32) + (
        np.abs(np.sin(math.pi * z * 48.0)) > 0.94
    ).astype(np.float32)
    ripstop = np.clip(ripstop, 0.0, 1.0)

    rgb = np.broadcast_to(c_nomex, xyz.shape).copy()
    # Dark charcoal liner panels on sides of torso, underarms, inner thighs, neck collar
    liner_mask = (
        ((z > 1.49) & (z < 1.57))  # neck gaiter
        | ((z > 0.85) & (z < 1.38) & (np.abs(y) > 0.125) & (np.abs(x) < 0.08))  # torso side stretch panels
        | ((z > 0.45) & (z < 0.92) & (np.abs(y) < 0.135))  # inner thigh gusset
    )
    boot_mask = z < 0.115
    rgb[liner_mask] = c_liner
    rgb[boot_mask] = c_boot

    # Anatomical suit seam lines & ribbed bellows at knees/elbows/waist
    seam_z = (
        (np.abs(z - 1.04) < 0.006)
        | (np.abs(z - 1.24) < 0.005)
        | (np.abs(z - 0.72) < 0.006)
        | (np.abs(z - 0.28) < 0.006)
    )
    rib_zone = ((np.abs(z - 0.48) < 0.045) | (np.abs(z - 1.26) < 0.035) | (np.abs(z - 1.52) < 0.030))
    rib_wave = np.where(rib_zone, 0.5 + 0.5 * np.sin(2.0 * math.pi * z * 110.0), 0.0)

    rgb = rgb * (0.94 + 0.10 * fbm[..., None] + 0.04 * ripstop[..., None] - 0.06 * rib_wave[..., None])
    rgb[seam_z] = c_seam

    rough = np.full((1024, 1024), 0.84, dtype=np.float32)
    rough[liner_mask] = 0.92
    rough[boot_mask] = 0.76
    rough = np.clip(rough + 0.06 * (fbm - 0.5) - 0.05 * ripstop, 0.65, 0.96) * 255.0

    metal = np.full((1024, 1024), 0.04 * 255.0, dtype=np.float32)
    metal[seam_z] = 0.18 * 255.0

    height = 0.35 * w1 + 0.45 * ripstop + 0.85 * rib_wave - 1.1 * seam_z.astype(np.float32) + 0.25 * fbm
    nrm_rgb = abu.height_to_normal_rgb(height, strength=2.6, smooth_sigma=0.5, valid_mask=valid)
    rgb, rough, metal, nrm_rgb = dilate_all(valid, rgb, rough, metal, nrm_rgb)
    save_png(rgb, os.path.join(TEX_DIR, "suit_basecolor.png"))
    save_png(rough, os.path.join(TEX_DIR, "suit_roughness.png"))
    save_png(metal, os.path.join(TEX_DIR, "suit_metallic.png"))
    save_png(nrm_rgb, os.path.join(TEX_DIR, "suit_normal.png"))
    tex_manifest["mat_flight_suit"] = {
        "rgb": "suit_basecolor.png",
        "roughness": "suit_roughness.png",
        "metallic": "suit_metallic.png",
        "normal": "suit_normal.png",
    }

    # ------------------------------------------------------------------
    # 2. mat_carbon_armor (1024x1024): Woven T1100G 2x2 twill carbon fiber + panel seams
    # ------------------------------------------------------------------
    print("[TEX] Synthesizing mat_carbon_armor (1024)...")
    f = get_fields("mat_carbon_armor", 1024)
    xyz, nrm, valid = f["xyz"], f["normal"], f["valid_mask"]
    x, y, z = xyz[..., 0], xyz[..., 1], xyz[..., 2]
    fbm = abu.fbm_noise_3d(xyz, base_freq=22.0, octaves=3, seed=23)

    # 3D Triplanar 2x2 Carbon Twill Pattern (zero UV distortion)
    freq = 175.0  # ~5.7 mm tow pitch (crisp readability at aircraft inspection scale)
    u_xy, v_xy = np.floor(x * freq), np.floor(y * freq)
    u_yz, v_yz = np.floor(y * freq), np.floor(z * freq)
    u_xz, v_xz = np.floor(x * freq), np.floor(z * freq)
    tw_xy = (((u_xy + v_xy).astype(np.int32) % 4) < 2).astype(np.float32)
    tw_yz = (((u_yz + v_yz).astype(np.int32) % 4) < 2).astype(np.float32)
    tw_xz = (((u_xz + v_xz).astype(np.int32) % 4) < 2).astype(np.float32)
    w_n = np.abs(nrm) ** 4
    w_n /= np.maximum(np.sum(w_n, axis=-1, keepdims=True), 1e-6)
    twill = w_n[..., 2] * tw_xy + w_n[..., 0] * tw_yz + w_n[..., 1] * tw_xz

    # Micro sheen inside each tow
    tow_mod = 0.5 + 0.5 * np.sin(math.tau * (x + y + z) * freq * 0.5)
    c_dark = hex_rgb("#151a1f")
    c_light = hex_rgb("#2b343c")
    rgb = c_dark * (1.0 - twill[..., None]) + c_light * twill[..., None]
    rgb = rgb * (0.92 + 0.14 * fbm[..., None] + 0.06 * tow_mod[..., None])

    # Crisp aerospace panel grooves on dorsal pack & chest carapace
    panel_groove = (
        ((np.abs(z - 1.12) < 0.004) | (np.abs(z - 1.38) < 0.004) | (np.abs(y) < 0.004))
        & (z > 0.82) & (z < 1.50) & (np.abs(y) < 0.25)
    )
    rgb[panel_groove] *= 0.45

    rough = (0.30 + 0.14 * (1.0 - twill) + 0.06 * (fbm - 0.5))
    rough[panel_groove] = 0.68
    rough = np.clip(rough, 0.22, 0.72) * 255.0

    metal = (0.20 + 0.12 * twill)
    metal[panel_groove] = 0.08
    metal = np.clip(metal, 0.05, 0.40) * 255.0

    height = 0.55 * twill + 0.20 * tow_mod - 1.4 * panel_groove.astype(np.float32)
    nrm_rgb = abu.height_to_normal_rgb(height, strength=3.0, smooth_sigma=0.4, valid_mask=valid)
    rgb, rough, metal, nrm_rgb = dilate_all(valid, rgb, rough, metal, nrm_rgb)
    save_png(rgb, os.path.join(TEX_DIR, "carbon_basecolor.png"))
    save_png(rough, os.path.join(TEX_DIR, "carbon_roughness.png"))
    save_png(metal, os.path.join(TEX_DIR, "carbon_metallic.png"))
    save_png(nrm_rgb, os.path.join(TEX_DIR, "carbon_normal.png"))
    tex_manifest["mat_carbon_armor"] = {
        "rgb": "carbon_basecolor.png",
        "roughness": "carbon_roughness.png",
        "metallic": "carbon_metallic.png",
        "normal": "carbon_normal.png",
    }

    # ------------------------------------------------------------------
    # 3. mat_wing_composite (2048x2048 HERO!): IM7 silver-white + Vaderland amber chevrons + panel seams + VTX stencil
    # ------------------------------------------------------------------
    print("[TEX] Synthesizing mat_wing_composite (2048)...")
    f = get_fields("mat_wing_composite", 2048)
    xyz, nrm, valid = f["xyz"], f["normal"], f["valid_mask"]
    x, y, z = xyz[..., 0], xyz[..., 1], xyz[..., 2]
    y_abs = np.abs(y)
    c_loc = np.maximum(c_root + (y_abs / half_span) * (c_tip - c_root), 0.05)
    z_le_loc = z_root_le - y_abs * tan_le
    # Local normalized chord coordinate s in [0, 1] along wing
    s_chord = np.clip((z_le_loc - z) / c_loc, 0.0, 1.0)
    span_frac = np.clip(y_abs / half_span, 0.0, 1.05)

    fbm = abu.fbm_noise_3d(xyz, base_freq=14.0, octaves=4, seed=37)
    streak = abu.fbm_noise_3d(
        np.stack([x * 2.0, y * 18.0, z * 2.5], axis=-1), base_freq=8.0, octaves=3, seed=41
    )

    c_shell = hex_rgb("#d4dddc")
    c_shell_alt = hex_rgb("#c1ccd0")
    c_slate = hex_rgb("#43535d")
    c_carbon_trim = hex_rgb("#1c242b")
    c_amber = hex_rgb("#fa9432")
    c_amber_deep = hex_rgb("#e27416")

    rgb = np.broadcast_to(c_shell, xyz.shape).copy()
    # Subtle aerospace composite panel tonal variation per bay
    bay_alt = ((y_abs > 0.52) & (y_abs < 0.936)) | ((y_abs > 1.38) & (y_abs < 1.78))
    rgb[bay_alt] = c_shell_alt

    # Subtle airflow weathering streaks & composite satin sheen
    rgb = rgb * (0.96 + 0.05 * fbm[..., None] - 0.03 * streak[..., None])

    # Signature Vaderland Livery Markings (bold swept aerospace bands & wingtip trim!)
    is_wing = y_abs > 0.14
    is_winglet = y_abs > 1.785

    # 1) Dark graphite main box-spar aero band along s in [0.22, 0.30]
    spar_band = is_wing & (~is_winglet) & (s_chord >= 0.21) & (s_chord <= 0.295)
    rgb[spar_band] = c_carbon_trim

    # 2) Signature Vaderland Aerospace Amber Stripe parallel to spar (s in [0.295, 0.355])
    amber_stripe = is_wing & (~is_winglet) & (s_chord > 0.295) & (s_chord <= 0.355) & (y_abs < 1.72)
    rgb[amber_stripe] = c_amber

    # 3) Swept Root Chevron & Mid-Span Tactical Identification Band
    root_chevron = is_wing & (y_abs >= 0.26) & (y_abs <= 0.38) & (s_chord > 0.36) & (s_chord < 0.88)
    rgb[root_chevron] = c_amber_deep
    mid_chevron = is_wing & (y_abs >= 0.86) & (y_abs <= 0.925) & (s_chord > 0.36) & (s_chord < 0.92)
    rgb[mid_chevron] = c_slate

    # 4) Winglet Vaderland dark carbon lower root + amber upper tip cap
    wl_amber = is_winglet & (x < -0.34)
    wl_dark = is_winglet & (x >= -0.34) & (x < -0.26)
    rgb[wl_dark] = c_carbon_trim
    rgb[wl_amber] = c_amber

    # 5) Crisp Rib & Inspection Hatch Panel Lines
    rib_stations = [0.24, 0.52, 0.74, 0.936, 1.18, 1.44, 1.68, 1.78]
    panel_line = np.zeros((2048, 2048), dtype=bool)
    for ys in rib_stations:
        panel_line |= is_wing & (~is_winglet) & (np.abs(y_abs - ys) < 0.0035)
    for sc in (0.21, 0.355, 0.58, 0.76):
        panel_line |= is_wing & (~is_winglet) & (np.abs(s_chord - sc) < 0.0055)
    # Rectangular inspection hatches on inboard wing bays
    hatch1 = is_wing & (np.abs(y_abs - 0.63) < 0.055) & (np.abs(s_chord - 0.47) < 0.065)
    hatch1_edge = hatch1 & (
        (np.abs(np.abs(y_abs - 0.63) - 0.055) < 0.004) | (np.abs(np.abs(s_chord - 0.47) - 0.065) < 0.007)
    )
    panel_line |= hatch1_edge

    # Dorsal spine cowl center stripe (on torso_cowl_vis where y_abs < 0.13)
    cowl_mask = ~is_wing
    cowl_stripe = cowl_mask & (y_abs < 0.022) & (z > 1.12) & (z < 1.48)
    rgb[cowl_stripe] = c_carbon_trim

    rgb[panel_line] = rgb[panel_line] * 0.42

    # Crisp "VTX" geometric vector stencil on upper dorsal (-X) mid-inboard wing (y in [0.46, 0.80], s in [0.48, 0.72])
    # Project cleanly in world (y, z) coordinates onto dorsal faces (nrm.x < -0.45)
    dorsal_wing = is_wing & (~is_winglet) & (nrm[..., 0] < -0.45)
    # Render a crisp 256x128 stencil bitmap and sample it onto both wings!
    stencil_im = Image.new("L", (320, 140), 0)
    sd = ImageDraw.Draw(stencil_im)
    # Draw bold angular aerospace "VTX // 03" geometric strokes
    # V
    sd.line([(20, 22), (48, 114), (76, 22)], fill=255, width=15)
    # T
    sd.line([(92, 26), (156, 26)], fill=255, width=15)
    sd.line([(124, 26), (124, 116)], fill=255, width=15)
    # X
    sd.line([(172, 24), (226, 114)], fill=255, width=15)
    sd.line([(226, 24), (172, 114)], fill=255, width=15)
    # Tactical bars
    sd.rectangle([(248, 32), (298, 46)], fill=255)
    sd.rectangle([(248, 60), (284, 72)], fill=255)
    sd.rectangle([(248, 86), (298, 100)], fill=255)
    stencil_arr = np.asarray(stencil_im, dtype=np.float32) / 255.0

    # Map dorsal wing region cleanly left-to-right on BOTH wings when viewing Back (-X -> +X, viewer-right is -Y):
    # - Left wing (y > 0): viewer-left is y=0.82, viewer-right is y=0.44 -> u = (0.82 - y) / 0.38
    # - Right wing (y < 0): viewer-left is y=-0.44, viewer-right is y=-0.82 -> u = (-y - 0.44) / 0.38
    u_st = np.where(y >= 0.0, (0.82 - y) / (0.82 - 0.44), (-y - 0.44) / (0.82 - 0.44))
    v_st = (s_chord - 0.46) / (0.72 - 0.46)
    in_st = dorsal_wing & (u_st >= 0.0) & (u_st <= 1.0) & (v_st >= 0.0) & (v_st <= 1.0)
    if np.any(in_st):
        px = np.clip((u_st[in_st] * (stencil_arr.shape[1] - 1)).astype(np.int32), 0, stencil_arr.shape[1] - 1)
        py = np.clip((v_st[in_st] * (stencil_arr.shape[0] - 1)).astype(np.int32), 0, stencil_arr.shape[0] - 1)
        alpha_st = stencil_arr[py, px]
        rgb[in_st] = rgb[in_st] * (1.0 - alpha_st[..., None]) + c_slate * alpha_st[..., None]

    rough = np.full((2048, 2048), 0.28, dtype=np.float32)
    rough[spar_band | wl_dark | cowl_stripe] = 0.36
    rough[amber_stripe | root_chevron | wl_amber] = 0.30
    rough[panel_line] = 0.68
    rough = np.clip(rough + 0.05 * (fbm - 0.5) + 0.04 * streak, 0.18, 0.78) * 255.0

    metal = np.full((2048, 2048), 0.28, dtype=np.float32)
    metal[spar_band | wl_dark] = 0.22
    metal[amber_stripe | root_chevron | wl_amber] = 0.18
    metal[panel_line] = 0.06
    metal = np.clip(metal, 0.04, 0.45) * 255.0

    height = 0.18 * fbm - 1.6 * panel_line.astype(np.float32) + 0.15 * (amber_stripe.astype(np.float32))
    nrm_rgb = abu.height_to_normal_rgb(height, strength=3.2, smooth_sigma=0.45, valid_mask=valid)
    rgb, rough, metal, nrm_rgb = dilate_all(valid, rgb, rough, metal, nrm_rgb, dist=18)
    save_png(rgb, os.path.join(TEX_DIR, "wing_basecolor.png"))
    save_png(rough, os.path.join(TEX_DIR, "wing_roughness.png"))
    save_png(metal, os.path.join(TEX_DIR, "wing_metallic.png"))
    save_png(nrm_rgb, os.path.join(TEX_DIR, "wing_normal.png"))
    tex_manifest["mat_wing_composite"] = {
        "rgb": "wing_basecolor.png",
        "roughness": "wing_roughness.png",
        "metallic": "wing_metallic.png",
        "normal": "wing_normal.png",
    }

    # ------------------------------------------------------------------
    # 4. mat_aerospace_amber (1024x1024): Helmet, swept elevons, harness & trim accents
    # ------------------------------------------------------------------
    print("[TEX] Synthesizing mat_aerospace_amber (1024)...")
    f = get_fields("mat_aerospace_amber", 1024)
    xyz, nrm, valid = f["xyz"], f["normal"], f["valid_mask"]
    x, y, z = xyz[..., 0], xyz[..., 1], xyz[..., 2]
    fbm = abu.fbm_noise_3d(xyz, base_freq=24.0, octaves=4, seed=53)

    c_amb = hex_rgb("#fc9632")
    c_amb_dark = hex_rgb("#d96d12")
    c_stripe = hex_rgb("#1c242b")
    c_white_pin = hex_rgb("#dce4e3")

    rgb = np.broadcast_to(c_amb, xyz.shape).copy()
    rgb = rgb * (0.95 + 0.08 * fbm[..., None])

    # Helmet racing stripe & silver pinstripe along crown (helmet_shell_vis)
    pm = f.get("part_masks", {})
    helm_m = pm.get("helmet_shell_vis", np.zeros((1024, 1024), dtype=bool))
    helm_center = helm_m & (np.abs(y) < 0.024) & (z > 1.72)
    helm_pin = helm_m & (np.abs(np.abs(y) - 0.028) < 0.005) & (z > 1.70)
    helm_chin_seam = helm_m & (np.abs(z - 1.625) < 0.004)
    rgb[helm_center] = c_stripe
    rgb[helm_pin] = c_white_pin
    rgb[helm_chin_seam] = c_amb_dark

    # Elevons: dark hinge trim + subtle aerodynamic caution chevrons
    el_m = pm.get("elevon_left_vis", np.zeros((1024, 1024), dtype=bool)) | pm.get("elevon_right_vis", np.zeros((1024, 1024), dtype=bool))
    el_rib = el_m & (np.abs(np.sin(math.pi * np.abs(y) * 5.0)) > 0.96)
    rgb[el_rib] = c_amb_dark

    # Harness webbing texture on torso_amber_vis
    harn_m = pm.get("torso_amber_vis", np.zeros((1024, 1024), dtype=bool))
    web_wave = np.where(harn_m, 0.5 + 0.5 * np.sin(math.tau * (z * 140.0 + y * 140.0)), 0.0)
    rgb[harn_m] *= (0.90 + 0.14 * web_wave[harn_m, None])

    rough = np.full((1024, 1024), 0.30, dtype=np.float32)
    rough[helm_m] = 0.22  # glossy aerospace helmet shell
    rough[harn_m] = 0.68  # woven nylon harness webbing
    rough = np.clip(rough + 0.05 * (fbm - 0.5), 0.16, 0.80) * 255.0

    metal = np.full((1024, 1024), 0.20, dtype=np.float32)
    metal[helm_m] = 0.28
    metal[harn_m] = 0.04
    metal = np.clip(metal, 0.02, 0.40) * 255.0

    height = 0.20 * fbm + 0.60 * web_wave - 1.2 * (helm_chin_seam | el_rib).astype(np.float32)
    nrm_rgb = abu.height_to_normal_rgb(height, strength=2.4, smooth_sigma=0.45, valid_mask=valid)
    rgb, rough, metal, nrm_rgb = dilate_all(valid, rgb, rough, metal, nrm_rgb)
    save_png(rgb, os.path.join(TEX_DIR, "amber_basecolor.png"))
    save_png(rough, os.path.join(TEX_DIR, "amber_roughness.png"))
    save_png(metal, os.path.join(TEX_DIR, "amber_metallic.png"))
    save_png(nrm_rgb, os.path.join(TEX_DIR, "amber_normal.png"))
    tex_manifest["mat_aerospace_amber"] = {
        "rgb": "amber_basecolor.png",
        "roughness": "amber_roughness.png",
        "metallic": "amber_metallic.png",
        "normal": "amber_normal.png",
    }

    # ------------------------------------------------------------------
    # 5. mat_titanium_metal (1024x1024): Brushed Ti-6Al-4V + heat-tinted aft turbojet shroud
    # ------------------------------------------------------------------
    print("[TEX] Synthesizing mat_titanium_metal (1024)...")
    f = get_fields("mat_titanium_metal", 1024)
    xyz, nrm, valid = f["xyz"], f["normal"], f["valid_mask"]
    x, y, z = xyz[..., 0], xyz[..., 1], xyz[..., 2]
    fbm = abu.fbm_noise_3d(xyz, base_freq=32.0, octaves=3, seed=67)
    brush = abu.fbm_noise_3d(np.stack([x * 6.0, y * 6.0, z * 45.0], axis=-1), base_freq=10.0, octaves=3, seed=71)

    c_ti = hex_rgb("#aebcc6")
    c_heat_straw = hex_rgb("#cca268")
    c_heat_blue = hex_rgb("#5a76a8")

    rgb = np.broadcast_to(c_ti, xyz.shape).copy()
    rgb = rgb * (0.90 + 0.14 * brush[..., None] + 0.05 * fbm[..., None])

    # Heat-tempering rainbow band on aft turbojet exhaust shrouds (z in [0.62, 0.72])
    pm = f.get("part_masks", {})
    pod_m = pm.get("pod_dorsal_left_metal_vis", np.zeros((1024, 1024), dtype=bool)) | pm.get(
        "pod_dorsal_right_metal_vis", np.zeros((1024, 1024), dtype=bool)
    )
    heat_t = np.clip((0.71 - z) / 0.08, 0.0, 1.0)
    heat_m = pod_m & (heat_t > 0.05)
    if np.any(heat_m):
        ht = heat_t[heat_m, None]
        tint = c_heat_straw * (1.0 - ht) + c_heat_blue * ht
        rgb[heat_m] = rgb[heat_m] * 0.45 + tint * 0.55

    rough = np.clip(0.28 + 0.10 * (brush - 0.5) + 0.06 * (fbm - 0.5), 0.18, 0.46) * 255.0
    metal = np.full((1024, 1024), 0.86 * 255.0, dtype=np.float32)
    height = 0.50 * brush + 0.25 * fbm
    nrm_rgb = abu.height_to_normal_rgb(height, strength=2.2, smooth_sigma=0.35, valid_mask=valid)
    rgb, rough, metal, nrm_rgb = dilate_all(valid, rgb, rough, metal, nrm_rgb)
    save_png(rgb, os.path.join(TEX_DIR, "metal_basecolor.png"))
    save_png(rough, os.path.join(TEX_DIR, "metal_roughness.png"))
    save_png(metal, os.path.join(TEX_DIR, "metal_metallic.png"))
    save_png(nrm_rgb, os.path.join(TEX_DIR, "metal_normal.png"))
    tex_manifest["mat_titanium_metal"] = {
        "rgb": "metal_basecolor.png",
        "roughness": "metal_roughness.png",
        "metallic": "metal_metallic.png",
        "normal": "metal_normal.png",
    }

    # ------------------------------------------------------------------
    # 6. mat_csic_nozzle (512x512): Louvered dark C/SiC ceramic + subtle inner afterglow emissive
    # ------------------------------------------------------------------
    print("[TEX] Synthesizing mat_csic_nozzle (512)...")
    # Rasterize in local nozzle coordinates (part_offsets=None) so inner core glow is exact!
    noz_paths = [os.path.join(MESH_DIR, vis_meta[n]["file"]) for n in mat_groups["mat_csic_nozzle"]]
    f = abu.rasterize_uv_world_fields(noz_paths, canvas_size=512)
    xyz, nrm, valid = f["xyz"], f["normal"], f["valid_mask"]
    x, y, z = xyz[..., 0], xyz[..., 1], xyz[..., 2]
    r_rad = np.sqrt(x * x + y * y)
    ang = np.arctan2(y, x)
    fbm = abu.fbm_noise_3d(xyz, base_freq=45.0, octaves=3, seed=83)

    c_csic = hex_rgb("#39373f")
    c_soot = hex_rgb("#1c1b20")
    petal_seam = np.abs(np.sin(6.0 * ang)) < 0.08
    soot_t = np.clip((-z - 0.065) / 0.045, 0.0, 1.0)
    rgb = c_csic * (1.0 - 0.45 * soot_t[..., None]) + c_soot * (0.45 * soot_t[..., None])
    rgb = rgb * (0.90 + 0.16 * fbm[..., None])
    rgb[petal_seam] *= 0.48

    # Subtle internal amber-orange turbine afterglow inside inner nozzle cavity (r < 0.050, z < -0.04)
    inner_glow = (r_rad < 0.050) & (z < -0.035)
    glow_strength = np.where(inner_glow, np.clip((0.050 - r_rad) / 0.015, 0.0, 1.0), 0.0)
    emissive = np.zeros((512, 512, 3), dtype=np.float32)
    emissive[..., 0] = 255.0 * glow_strength * 0.85
    emissive[..., 1] = 110.0 * glow_strength * 0.70
    emissive[..., 2] = 35.0 * glow_strength * 0.45
    rgb[inner_glow] = rgb[inner_glow] * 0.35 + hex_rgb("#ff8a34") * 0.65

    rough = np.clip(0.54 + 0.14 * soot_t + 0.08 * (fbm - 0.5), 0.36, 0.78) * 255.0
    metal = np.clip(0.42 - 0.18 * soot_t, 0.15, 0.55) * 255.0
    height = 0.40 * fbm - 1.3 * petal_seam.astype(np.float32)
    nrm_rgb = abu.height_to_normal_rgb(height, strength=3.0, smooth_sigma=0.4, valid_mask=valid)
    rgb, rough, metal, nrm_rgb, emissive = dilate_all(valid, rgb, rough, metal, nrm_rgb, emissive)
    save_png(rgb, os.path.join(TEX_DIR, "nozzle_basecolor.png"))
    save_png(rough, os.path.join(TEX_DIR, "nozzle_roughness.png"))
    save_png(metal, os.path.join(TEX_DIR, "nozzle_metallic.png"))
    save_png(nrm_rgb, os.path.join(TEX_DIR, "nozzle_normal.png"))
    save_png(emissive, os.path.join(TEX_DIR, "nozzle_emissive.png"))
    tex_manifest["mat_csic_nozzle"] = {
        "rgb": "nozzle_basecolor.png",
        "roughness": "nozzle_roughness.png",
        "metallic": "nozzle_metallic.png",
        "normal": "nozzle_normal.png",
        "emissive": "nozzle_emissive.png",
    }

    # ------------------------------------------------------------------
    # 7. mat_visor_telemetry (512x512): Deep sapphire reflective curved visor
    # ------------------------------------------------------------------
    print("[TEX] Synthesizing mat_visor_telemetry (512)...")
    f = get_fields("mat_visor_telemetry", 512)
    xyz, valid = f["xyz"], f["valid_mask"]
    z = xyz[..., 2]
    grad = np.clip((z - 1.64) / 0.11, 0.0, 1.0)
    c_bot = hex_rgb("#162c42")
    c_top = hex_rgb("#2e5578")
    rgb = c_bot * (1.0 - grad[..., None]) + c_top * grad[..., None]
    rough = np.full((512, 512), 0.10 * 255.0, dtype=np.float32)
    metal = np.full((512, 512), 0.80 * 255.0, dtype=np.float32)
    nrm_rgb = np.full((512, 512, 3), [128, 128, 255], dtype=np.float32)
    rgb, rough, metal, nrm_rgb = dilate_all(valid, rgb, rough, metal, nrm_rgb)
    save_png(rgb, os.path.join(TEX_DIR, "visor_basecolor.png"))
    save_png(rough, os.path.join(TEX_DIR, "visor_roughness.png"))
    save_png(metal, os.path.join(TEX_DIR, "visor_metallic.png"))
    save_png(nrm_rgb, os.path.join(TEX_DIR, "visor_normal.png"))
    tex_manifest["mat_visor_telemetry"] = {
        "rgb": "visor_basecolor.png",
        "roughness": "visor_roughness.png",
        "metallic": "visor_metallic.png",
        "normal": "visor_normal.png",
    }

    # ------------------------------------------------------------------
    # 8. mat_vaderland_glow (512x512): Luminous Vaderland turquoise telemetry & nav strips
    # ------------------------------------------------------------------
    print("[TEX] Synthesizing mat_vaderland_glow (512)...")
    f = get_fields("mat_vaderland_glow", 512)
    xyz, valid = f["xyz"], f["valid_mask"]
    c_glow = hex_rgb("#62f0d2")
    c_glow_hi = hex_rgb("#b8fff0")
    scan = 0.5 + 0.5 * np.sin(math.tau * xyz[..., 2] * 320.0)
    rgb = np.clip(c_glow * (0.88 + 0.12 * scan[..., None]) + c_glow_hi * 0.22, 0.0, 255.0)
    emissive = np.clip(rgb * 1.0, 0.0, 255.0)
    rough = np.full((512, 512), 0.22 * 255.0, dtype=np.float32)
    metal = np.full((512, 512), 0.12 * 255.0, dtype=np.float32)
    nrm_rgb = np.full((512, 512, 3), [128, 128, 255], dtype=np.float32)
    rgb, rough, metal, nrm_rgb, emissive = dilate_all(valid, rgb, rough, metal, nrm_rgb, emissive)
    save_png(rgb, os.path.join(TEX_DIR, "glow_basecolor.png"))
    save_png(rough, os.path.join(TEX_DIR, "glow_roughness.png"))
    save_png(metal, os.path.join(TEX_DIR, "glow_metallic.png"))
    save_png(nrm_rgb, os.path.join(TEX_DIR, "glow_normal.png"))
    save_png(emissive, os.path.join(TEX_DIR, "glow_emissive.png"))
    tex_manifest["mat_vaderland_glow"] = {
        "rgb": "glow_basecolor.png",
        "roughness": "glow_roughness.png",
        "metallic": "glow_metallic.png",
        "normal": "glow_normal.png",
        "emissive": "glow_emissive.png",
    }

    return tex_manifest


def compute_wing_bay_masses(total_wing_main_kg: float = 4.8360) -> dict[str, float]:
    """Volume-weighted masses across left/right wing bays & winglets summing to exact `4.8360 kg`."""
    names = [
        "wing_left_b0_col", "wing_left_b1_col", "wing_left_b2_col", "winglet_left_col",
        "wing_right_b0_col", "wing_right_b1_col", "wing_right_b2_col", "winglet_right_col",
    ]
    vols = {}
    for n in names:
        m = trimesh.load(os.path.join(MESH_DIR, f"{n}.obj"), force="mesh")
        vols[n] = max(abs(float(m.volume)), 1e-6)
    tot_v = sum(vols.values())
    masses = {n: round(total_wing_main_kg * vols[n] / tot_v, 6) for n in names}
    # Enforce exact sum to 6 decimal places (exact 113.000000 kg total!)
    diff = round(total_wing_main_kg - sum(masses.values()), 6)
    masses["wing_left_b0_col"] = round(masses["wing_left_b0_col"] + diff, 6)
    return masses


def fmt_vec(v) -> str:
    return " ".join(f"{float(x):.6f}" for x in v)


def write_model_xml(meta: dict, tex_manifest: dict) -> str:
    """Emits canonical, pure MJZ-ready `scratch/harpie_vaderland/model.xml`."""
    P = meta["P"]
    bf = meta["body_frames"]
    vis = meta["visual_meshes"]
    cols = meta["collision_meshes"]
    wing_masses = compute_wing_bay_masses(4.8360)

    # Exact wing MAC aerodynamic center (matches components.py)
    lam = P["wing_tip_chord_m"] / P["wing_root_chord_m"]
    mac = (2.0 / 3.0) * P["wing_root_chord_m"] * (1.0 + lam + lam * lam) / (1.0 + lam)
    y_mac = (P["wing_span_m"] / 6.0) * (1.0 + 2.0 * lam) / (1.0 + lam)
    tan_le = math.tan(math.radians(P["wing_le_sweep_deg"]))
    wing_ac_z = P["wing_root_le_z_m"] - y_mac * tan_le - 0.25 * mac

    # Group visual meshes by owning body
    body_vis: dict[str, list[tuple[str, str]]] = {}
    for v_name, v_info in vis.items():
        body_vis.setdefault(v_info["body"], []).append((v_name, v_info["material"]))

    lines: list[str] = []
    lines.append('<mujoco model="harpie_vaderland">')
    lines.append('  <compiler angle="radian" meshdir="meshes" texturedir="textures" autolimits="true" balanceinertia="true"/>')
    lines.append("")
    lines.append("  <default>")
    lines.append('    <default class="harpie_vaderland">')
    lines.append('      <joint damping="3.0" armature="0.03" frictionloss="2.0" solreflimit="0.005 1" solreffriction="0.004 1"/>')
    lines.append('      <default class="visual">')
    lines.append('        <geom group="2" type="mesh" contype="0" conaffinity="0" density="0" mass="0"/>')
    lines.append("      </default>")
    lines.append('      <default class="collision">')
    lines.append('        <geom group="3" type="mesh" contype="1" conaffinity="1" condim="4"')
    lines.append('              friction="0.85 0.02 0.005" solref="0.006 1" solimp="0.95 0.99 0.001"')
    lines.append('              margin="0" rgba="0.20 0.75 0.35 0.48"/>')
    lines.append("      </default>")
    lines.append("    </default>")
    lines.append("  </default>")
    lines.append("")
    lines.append("  <asset>")

    # Textures & Materials (scalar roughness="1.0" metallic="1.0" whenever texture layers are bound!)
    for m_name, layers in tex_manifest.items():
        for role, fname in layers.items():
            cs = "sRGB" if role in ("rgb", "emissive") else "linear"
            tex_id = f"{m_name}_{role}"
            lines.append(f'    <texture name="{tex_id}" type="2d" file="{fname}" colorspace="{cs}"/>')
        lines.append(f'    <material name="{m_name}" rgba="1 1 1 1" metallic="1.0" roughness="1.0">')
        for role in layers:
            lines.append(f'      <layer texture="{m_name}_{role}" role="{role}"/>')
        lines.append("    </material>")

    # Visual meshes (`inertia="shell"` so thin sculpted skins never trip volume checks)
    for v_name, v_info in vis.items():
        lines.append(f'    <mesh name="{v_name}" file="{v_info["file"]}" inertia="shell"/>')
    # Collision convex hulls (`maxhullvert="64"`)
    for c_name, c_info in cols.items():
        lines.append(f'    <mesh name="{c_name}" file="{c_info["file"]}" maxhullvert="64"/>')

    lines.append("  </asset>")
    lines.append("")

    def emit_vis_geoms(b_name: str, indent: str) -> None:
        for v_name, m_name in body_vis.get(b_name, []):
            lines.append(f'{indent}<geom name="{v_name}" class="visual" mesh="{v_name}" material="{m_name}"/>')

    def rel_pos(child: str, parent: str) -> tuple[float, float, float]:
        cp = bf[child]["pos"]
        pp = bf[parent]["pos"]
        return (cp[0] - pp[0], cp[1] - pp[1], cp[2] - pp[2])

    lines.append("  <worldbody>")
    lines.append('    <body name="harpie_vaderland" pos="0 0 0" quat="1 0 0 0" childclass="harpie_vaderland">')
    emit_vis_geoms("harpie_vaderland", "      ")

    # Root body collision hulls (exact total 49.1770 kg)
    root_cols = [
        ("torso_chest_col", 37.7410, "0.20 0.75 0.35 0.48"),
        ("dorsal_spine_col", 6.4000, "0.25 0.55 0.90 0.46"),
        ("zipline_hook_col", 0.2000, "0.90 0.80 0.15 0.52"),
        ("wing_left_b0_col", wing_masses["wing_left_b0_col"], "0.25 0.55 0.90 0.44"),
        ("wing_left_b1_col", wing_masses["wing_left_b1_col"], "0.25 0.65 0.95 0.44"),
        ("wing_left_b2_col", wing_masses["wing_left_b2_col"], "0.30 0.72 0.92 0.44"),
        ("winglet_left_col", wing_masses["winglet_left_col"], "0.95 0.55 0.15 0.48"),
        ("wing_right_b0_col", wing_masses["wing_right_b0_col"], "0.25 0.55 0.90 0.44"),
        ("wing_right_b1_col", wing_masses["wing_right_b1_col"], "0.25 0.65 0.95 0.44"),
        ("wing_right_b2_col", wing_masses["wing_right_b2_col"], "0.30 0.72 0.92 0.44"),
        ("winglet_right_col", wing_masses["winglet_right_col"], "0.95 0.55 0.15 0.48"),
    ]
    for cn, cm, crgba in root_cols:
        lines.append(f'      <geom name="{cn}" class="collision" mesh="{cn}" mass="{cm:.6f}" rgba="{crgba}"/>')

    # Semantic sites on root body (group="4", visible semi-transparent rgba)
    lines.append('      <site name="imu" group="4" type="box" pos="-0.160 0.000 1.300" size="0.032 0.025 0.018" rgba="0.95 0.25 0.25 0.45"/>')
    lines.append(f'      <site name="wing_aero_ref" group="4" type="sphere" pos="-0.220 0.000 {wing_ac_z:.6f}" size="0.042" rgba="0.15 0.80 0.85 0.42"/>')
    lines.append('      <site name="zipline_hook" group="4" type="sphere" pos="-0.190 0.000 1.615" size="0.026" rgba="0.95 0.55 0.15 0.45"/>')

    # Dynamic fuel tank (welded child body on dorsal spine, exact 4.000 kg)
    lines.append(f'      <body name="fuel_tank" pos="{fmt_vec(bf["fuel_tank"]["pos"])}">')
    emit_vis_geoms("fuel_tank", "        ")
    lines.append('        <geom name="fuel_tank_col" class="collision" mesh="fuel_tank_col" mass="4.000000" rgba="0.95 0.55 0.15 0.46"/>')
    lines.append("      </body>")

    # Head & Helmet (articulated neck_pitch)
    lines.append(f'      <body name="head_neck" pos="{fmt_vec(bf["head_neck"]["pos"])}">')
    lines.append('        <joint name="neck_pitch" type="hinge" axis="0 -1 0" range="-0.523599 0.872665" damping="4.0" armature="0.04" frictionloss="15.0"/>')
    emit_vis_geoms("head_neck", "        ")
    lines.append('        <geom name="head_neck_col" class="collision" mesh="head_neck_col" mass="5.899000" rgba="0.95 0.55 0.15 0.48"/>')
    lines.append("      </body>")

    # Articulated Arms (L & R): upper_arm -> forearm -> hand
    for side, sign in (("l", 1.0), ("r", -1.0)):
        ua = f"upper_arm_{side}"
        fa = f"forearm_{side}"
        ha = f"hand_{side}"
        lines.append(f'      <body name="{ua}" pos="{fmt_vec(bf[ua]["pos"])}">')
        lines.append(f'        <joint name="shoulder_pitch_{side}" type="hinge" axis="0 1 0" range="-2.617994 0.785398" damping="5.0" armature="0.05" frictionloss="16.0"/>')
        lines.append(f'        <joint name="shoulder_abduct_{side}" type="hinge" axis="{sign:.1f} 0 0" range="-0.349066 1.570796" damping="5.0" armature="0.05" frictionloss="16.0"/>')
        emit_vis_geoms(ua, "        ")
        lines.append(f'        <geom name="{ua}_col" class="collision" mesh="{ua}_col" mass="2.303500" rgba="0.25 0.55 0.90 0.46"/>')

        lines.append(f'        <body name="{fa}" pos="{fmt_vec(rel_pos(fa, ua))}">')
        lines.append(f'          <joint name="elbow_flex_{side}" type="hinge" axis="0 1 0" range="-2.356194 0.087266" damping="3.0" armature="0.03" frictionloss="6.0"/>')
        emit_vis_geoms(fa, "          ")
        lines.append(f'          <geom name="{fa}_col" class="collision" mesh="{fa}_col" mass="1.377000" rgba="0.30 0.65 0.92 0.46"/>')

        lines.append(f'          <body name="{ha}" pos="{fmt_vec(rel_pos(ha, fa))}">')
        emit_vis_geoms(ha, "            ")
        lines.append(f'            <geom name="{ha}_col" class="collision" mesh="{ha}_col" mass="0.518500" rgba="0.90 0.80 0.15 0.50"/>')
        lines.append("          </body>")
        lines.append("        </body>")
        lines.append("      </body>")

    # Articulated Legs with Leg-Mounted Carbon Exo Struts (L & R): thigh -> shank -> foot
    for side, side_full, sign in (("l", "left", 1.0), ("r", "right", -1.0)):
        th = f"thigh_{side}"
        sh = f"shank_{side}"
        ft = f"foot_{side}"
        p_an = bf[ft]["pos"]
        # Flat landing skid analytic box flush at exact z = 0.000000 m!
        x_lo, x_hi = P["skid_x_min_m"], P["skid_x_max_m"]
        y_in = p_an[1] - sign * P["skid_half_w_in_m"]
        y_out = p_an[1] + sign * P["skid_half_w_out_m"]
        y_lo, y_hi = min(y_in, y_out), max(y_in, y_out)
        skid_hx = 0.5 * (x_hi - x_lo)
        skid_hy = 0.5 * (y_hi - y_lo)
        skid_hz = 0.5 * P["skid_sole_h_m"]  # 0.016 m -> bottom at z_world = 0.000000 m
        skid_cx_local = 0.5 * (x_lo + x_hi) - p_an[0]
        skid_cy_local = 0.5 * (y_lo + y_hi) - p_an[1]
        skid_cz_local = skid_hz - p_an[2]   # exact -p_an.z + skid_hz -> world z_min = 0.000000!

        lines.append(f'      <body name="{th}" pos="{fmt_vec(bf[th]["pos"])}">')
        lines.append(f'        <joint name="hip_pitch_{side}" type="hinge" axis="0 1 0" range="-1.919862 0.436332" damping="22.0" armature="0.14" frictionloss="120.0"/>')
        emit_vis_geoms(th, "        ")
        lines.append(f'        <geom name="{th}_col" class="collision" mesh="{th}_col" mass="12.036000" rgba="0.20 0.75 0.35 0.46"/>')

        lines.append(f'        <body name="{sh}" pos="{fmt_vec(rel_pos(sh, th))}">')
        lines.append(f'          <joint name="knee_pitch_{side}" type="hinge" axis="0 1 0" range="-0.087266 2.094395" damping="14.0" armature="0.10" frictionloss="45.0"/>')
        emit_vis_geoms(sh, "          ")
        lines.append(f'          <geom name="{sh}_col" class="collision" mesh="{sh}_col" mass="3.680500" rgba="0.25 0.80 0.45 0.46"/>')

        lines.append(f'          <body name="{ft}" pos="{fmt_vec(rel_pos(ft, sh))}">')
        lines.append(f'            <joint name="ankle_pitch_{side}" type="hinge" axis="0 1 0" range="-0.436332 0.698132" damping="10.0" armature="0.08" frictionloss="35.0"/>')
        emit_vis_geoms(ft, "            ")
        lines.append(
            f'            <geom name="{ft}_skid_col" class="collision" type="box"'
            f' pos="{skid_cx_local:.6f} {skid_cy_local:.6f} {skid_cz_local:.6f}"'
            f' size="{skid_hx:.6f} {skid_hy:.6f} {skid_hz:.6f}" mass="0.650000" rgba="0.90 0.80 0.15 0.55"/>'
        )
        lines.append(f'            <geom name="{ft}_upper_col" class="collision" mesh="{ft}_upper_col" mass="0.514500" rgba="0.88 0.72 0.18 0.48"/>')
        lines.append(
            f'            <site name="foot_sole_{side_full}" group="4" type="box"'
            f' pos="{skid_cx_local:.6f} {skid_cy_local:.6f} {-p_an[2]:.6f}"'
            f' size="{skid_hx:.6f} {skid_hy:.6f} 0.004" rgba="0.15 0.80 0.85 0.38"/>'
        )
        lines.append("          </body>")
        lines.append("        </body>")
        lines.append("      </body>")

    # Flush Swept Articulated Elevons (L & R)
    elev_lim = math.radians(P["elevon_max_deg"])
    for side_name in ("left", "right"):
        el = f"elevon_{side_name}"
        lines.append(f'      <body name="{el}" pos="{fmt_vec(bf[el]["pos"])}" quat="{fmt_vec(bf[el]["quat_wxyz"])}">')
        lines.append(f'        <joint name="{el}_hinge" type="hinge" axis="0 -1 0" range="{-elev_lim:.6f} {elev_lim:.6f}" damping="0.4" armature="0.008" frictionloss="0.35"/>')
        emit_vis_geoms(el, "        ")
        lines.append(f'        <geom name="{el}_col" class="collision" mesh="{el}_col" mass="0.182000" rgba="0.95 0.55 0.15 0.50"/>')
        lines.append("      </body>")

    # Twin Dorsal Micro-Turbojet Pods & 2-Axis C/SiC TVC Nozzles
    tvc_p = math.radians(P["tvc_pitch_limit_deg"])
    tvc_y = math.radians(P["tvc_yaw_limit_deg"])
    for side_name in ("left", "right"):
        pod = f"pod_dorsal_{side_name}"
        noz = f"nozzle_dorsal_{side_name}"
        lines.append(f'      <body name="{pod}" pos="{fmt_vec(bf[pod]["pos"])}">')
        emit_vis_geoms(pod, "        ")
        lines.append(f'        <geom name="{pod}_col" class="collision" mesh="{pod}_col" mass="5.385000" rgba="0.90 0.48 0.18 0.48"/>')

        lines.append(f'        <body name="{noz}" pos="{fmt_vec(rel_pos(noz, pod))}" quat="{fmt_vec(bf[noz]["quat_wxyz"])}">')
        lines.append(f'          <joint name="tvc_pitch_dorsal_{side_name}" type="hinge" axis="0 -1 0" range="{-tvc_p:.6f} {tvc_p:.6f}" damping="0.35" armature="0.010" frictionloss="0.50"/>')
        lines.append(f'          <joint name="tvc_yaw_dorsal_{side_name}" type="hinge" axis="-1 0 0" range="{-tvc_y:.6f} {tvc_y:.6f}" damping="0.35" armature="0.010" frictionloss="0.50"/>')
        emit_vis_geoms(noz, "          ")
        lines.append(f'          <geom name="{noz}_col" class="collision" mesh="{noz}_col" mass="0.315000" rgba="0.85 0.35 0.25 0.52"/>')
        lines.append(f'          <site name="nozzle_{side_name}" group="4" type="cylinder" pos="0 0 -0.105" size="0.045 0.015" rgba="0.95 0.25 0.25 0.45"/>')
        lines.append("        </body>")
        lines.append("      </body>")

    lines.append("    </body>")
    lines.append("  </worldbody>")
    lines.append("")

    # Contact Exclusions (prevent self-collision lockup across full joint ranges)
    excludes = [
        ("harpie_vaderland", "fuel_tank"),
        ("harpie_vaderland", "head_neck"),
        ("harpie_vaderland", "upper_arm_l"),
        ("harpie_vaderland", "upper_arm_r"),
        ("harpie_vaderland", "forearm_l"),
        ("harpie_vaderland", "forearm_r"),
        ("harpie_vaderland", "thigh_l"),
        ("harpie_vaderland", "thigh_r"),
        ("harpie_vaderland", "elevon_left"),
        ("harpie_vaderland", "elevon_right"),
        ("harpie_vaderland", "pod_dorsal_left"),
        ("harpie_vaderland", "pod_dorsal_right"),
        ("harpie_vaderland", "nozzle_dorsal_left"),
        ("harpie_vaderland", "nozzle_dorsal_right"),
        ("fuel_tank", "pod_dorsal_left"),
        ("fuel_tank", "pod_dorsal_right"),
        ("fuel_tank", "thigh_l"),
        ("fuel_tank", "thigh_r"),
        ("upper_arm_l", "forearm_l"),
        ("forearm_l", "hand_l"),
        ("upper_arm_r", "forearm_r"),
        ("forearm_r", "hand_r"),
        ("thigh_l", "shank_l"),
        ("shank_l", "foot_l"),
        ("thigh_r", "shank_r"),
        ("shank_r", "foot_r"),
        ("thigh_l", "thigh_r"),
        ("thigh_l", "pod_dorsal_left"),
        ("thigh_r", "pod_dorsal_right"),
        ("thigh_l", "nozzle_dorsal_left"),
        ("thigh_r", "nozzle_dorsal_right"),
        ("shank_l", "harpie_vaderland"),
        ("shank_r", "harpie_vaderland"),
        ("shank_l", "pod_dorsal_left"),
        ("shank_r", "pod_dorsal_right"),
        ("shank_l", "nozzle_dorsal_left"),
        ("shank_r", "nozzle_dorsal_right"),
        ("foot_l", "harpie_vaderland"),
        ("foot_r", "harpie_vaderland"),
        ("foot_l", "thigh_l"),
        ("foot_r", "thigh_r"),
        ("foot_l", "pod_dorsal_left"),
        ("foot_r", "pod_dorsal_right"),
        ("foot_l", "nozzle_dorsal_left"),
        ("foot_r", "nozzle_dorsal_right"),
        ("pod_dorsal_left", "nozzle_dorsal_left"),
        ("pod_dorsal_right", "nozzle_dorsal_right"),
    ]
    lines.append("  <contact>")
    for b1, b2 in excludes:
        lines.append(f'    <exclude name="ex_{b1}_{b2}" body1="{b1}" body2="{b2}"/>')
    lines.append("  </contact>")
    lines.append("")

    # Torque-limited motor actuators matching spec_builder.py torque budgets
    # (allows clean Studio actuation AND zero-bias passive gravity hold across all 19 joints!)
    actuators = [
        ("act_neck_pitch", "neck_pitch", 45.0),
        ("act_shoulder_pitch_l", "shoulder_pitch_l", 75.0),
        ("act_shoulder_abduct_l", "shoulder_abduct_l", 65.0),
        ("act_elbow_flex_l", "elbow_flex_l", 50.0),
        ("act_shoulder_pitch_r", "shoulder_pitch_r", 75.0),
        ("act_shoulder_abduct_r", "shoulder_abduct_r", 65.0),
        ("act_elbow_flex_r", "elbow_flex_r", 50.0),
        ("act_hip_pitch_l", "hip_pitch_l", 320.0),
        ("act_knee_pitch_l", "knee_pitch_l", 320.0),
        ("act_ankle_pitch_l", "ankle_pitch_l", 260.0),
        ("act_hip_pitch_r", "hip_pitch_r", 320.0),
        ("act_knee_pitch_r", "knee_pitch_r", 320.0),
        ("act_ankle_pitch_r", "ankle_pitch_r", 260.0),
        ("act_elevon_left", "elevon_left_hinge", 12.0),
        ("act_elevon_right", "elevon_right_hinge", 12.0),
        ("act_tvc_pitch_dorsal_left", "tvc_pitch_dorsal_left", 12.0),
        ("act_tvc_yaw_dorsal_left", "tvc_yaw_dorsal_left", 12.0),
        ("act_tvc_pitch_dorsal_right", "tvc_pitch_dorsal_right", 12.0),
        ("act_tvc_yaw_dorsal_right", "tvc_yaw_dorsal_right", 12.0),
    ]
    lines.append("  <actuator>")
    for aname, jname, flim in actuators:
        lines.append(
            f'    <motor name="{aname}" joint="{jname}" gear="1.0"'
            f' ctrllimited="true" ctrlrange="{-flim:.1f} {flim:.1f}"/>'
        )
    lines.append("  </actuator>")
    lines.append("")

    # Sensors (IMU + subtree COM)
    lines.append("  <sensor>")
    lines.append('    <accelerometer name="imu_accel" site="imu"/>')
    lines.append('    <gyro name="imu_gyro" site="imu"/>')
    lines.append('    <framequat name="imu_quat" objtype="site" objname="imu"/>')
    lines.append('    <subtreecom name="harpie_vaderland_com" body="harpie_vaderland"/>')
    lines.append("  </sensor>")
    lines.append("</mujoco>")

    xml_path = os.path.join(ASSET_DIR, "model.xml")
    with open(xml_path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print(f"[XML OK] Wrote {xml_path}")
    return xml_path


def main() -> None:
    with open(os.path.join(BUILD_DIR, "harpie_build_manifest.json"), "r", encoding="utf-8") as f:
        meta = json.load(f)
    tex_manifest = synthesize_textures(meta)
    with open(os.path.join(BUILD_DIR, "harpie_tex_manifest.json"), "w", encoding="utf-8") as f:
        json.dump(tex_manifest, f, indent=2)
    xml_path = write_model_xml(meta, tex_manifest)
    # Quick compile check
    import mujoco
    m = mujoco.MjModel.from_xml_path(xml_path)
    d = mujoco.MjData(m)
    mujoco.mj_forward(m, d)
    total_mass = float(np.sum(m.body_mass[1:]))
    print(f"[MUJOCO COMPILE OK] Bodies={m.nbody - 1}, Joints={m.njnt}, Actuators={m.nu}, Sites={m.nsite}, TotalMass={total_mass:.6f} kg")
    print(f"[MUJOCO COM] Subtree CoM={d.subtree_com[1].tolist()}")


if __name__ == "__main__":
    main()
