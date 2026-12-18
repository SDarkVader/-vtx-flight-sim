#!/usr/bin/env python3
"""
Generate seamless procedural PBR textures and high-resolution branding decals
for the VTX JS - Nevaldi (R0.1) in its bespoke Deep Petrol-Teal Carbon +
Brushed Slate-Teal Titanium + Electric-Teal & Burnt-Orange visual livery.

Outputs written to: assets/derived/nevaldi/textures/
"""

from __future__ import annotations

import json
import os
from pathlib import Path
from typing import Dict

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

WORKTREE_ROOT = Path(__file__).resolve().parents[2]
TEX_DIR = WORKTREE_ROOT / "assets" / "derived" / "nevaldi" / "textures"


def _save_rgb(arr: np.ndarray, path: Path) -> None:
    arr_u8 = np.clip(np.round(arr), 0, 255).astype(np.uint8)
    Image.fromarray(arr_u8, mode="RGB").save(path, format="PNG", optimize=True)


def _save_l(arr: np.ndarray, path: Path) -> None:
    arr_u8 = np.clip(np.round(arr), 0, 255).astype(np.uint8)
    Image.fromarray(arr_u8, mode="L").save(path, format="PNG", optimize=True)


def _tileable_noise(h: int, w: int, freq_y: int, freq_x: int, rng: np.random.Generator) -> np.ndarray:
    """Periodic smooth value noise on [0, 1] using bilinearly upsampled periodic grid."""
    grid = rng.random((freq_y, freq_x), dtype=np.float32)
    y = np.linspace(0.0, freq_y, h, endpoint=False, dtype=np.float32)
    x = np.linspace(0.0, freq_x, w, endpoint=False, dtype=np.float32)
    y0 = np.floor(y).astype(np.int32) % freq_y
    x0 = np.floor(x).astype(np.int32) % freq_x
    y1 = (y0 + 1) % freq_y
    x1 = (x0 + 1) % freq_x
    ty = y - np.floor(y)
    tx = x - np.floor(x)
    ty = ty * ty * (3.0 - 2.0 * ty)
    tx = tx * tx * (3.0 - 2.0 * tx)
    c00 = grid[y0[:, None], x0[None, :]]
    c10 = grid[y0[:, None], x1[None, :]]
    c01 = grid[y1[:, None], x0[None, :]]
    c11 = grid[y1[:, None], x1[None, :]]
    top = c00 * (1.0 - tx[None, :]) + c10 * tx[None, :]
    bot = c01 * (1.0 - tx[None, :]) + c11 * tx[None, :]
    return top * (1.0 - ty[:, None]) + bot * ty[:, None]


def generate_teal_carbon_twill(out_dir: Path, size: int = 1024) -> Dict[str, str]:
    """
    Generate seamless 1024x1024 2x2 twill deep metallic petrol-teal carbon weave:
      - teal_carbon_albedo.png (distinct metallic petrol-teal #0B4B58 - #1B7E90 weave with micro-flake)
      - teal_carbon_matte_albedo.png (darker structural stealth-teal #05222A - #0D3D4A)
      - teal_carbon_bump.png
      - teal_carbon_roughness.png
    """
    rng = np.random.default_rng(4201)
    cells = 32
    y_idx, x_idx = np.mgrid[0:size, 0:size].astype(np.float32)
    u = (x_idx / size) * cells
    v = (y_idx / size) * cells

    cell_x = np.floor(u).astype(np.int32)
    cell_y = np.floor(v).astype(np.int32)
    fx = u - cell_x
    fy = v - cell_y

    twill_phase = (cell_x + cell_y) % 4
    warp_on_top = twill_phase < 2

    warp_cross = np.sin(np.pi * fx) ** 0.55
    weft_cross = np.sin(np.pi * fy) ** 0.55

    warp_phase_along = np.where(twill_phase == 0, fy * 0.5, 0.5 + fy * 0.5)
    weft_phase_along = np.where(twill_phase == 2, fx * 0.5, 0.5 + fx * 0.5)
    warp_long = 0.72 + 0.28 * np.sin(np.pi * warp_phase_along)
    weft_long = 0.72 + 0.28 * np.sin(np.pi * weft_phase_along)

    warp_fibers = 0.5 + 0.5 * np.sin(2.0 * np.pi * fx * 7.0 + 0.4 * np.sin(2.0 * np.pi * fy))
    weft_fibers = 0.5 + 0.5 * np.sin(2.0 * np.pi * fy * 7.0 + 0.4 * np.sin(2.0 * np.pi * fx))

    h_warp = warp_cross * warp_long * (0.90 + 0.10 * warp_fibers)
    h_weft = weft_cross * weft_long * (0.90 + 0.10 * weft_fibers)
    height = np.where(warp_on_top, h_warp, h_weft)

    gap_mask = np.minimum(np.sin(np.pi * fx), np.sin(np.pi * fy))
    height = np.clip(height * (0.85 + 0.15 * np.clip(gap_mask * 3.0, 0.0, 1.0)), 0.0, 1.0)

    # Metallic petrol-teal micro-flake shimmer + organic tonal variation
    broad = _tileable_noise(size, size, 16, 16, rng)
    flake = rng.random((size, size), dtype=np.float32)
    sparkle = np.clip((flake - 0.82) * 5.5, 0.0, 1.0)

    # Distinct deep stealth petrol-teal hero carbon weave (#073640 - #146878)
    # Rich dark aerospace carbon tone with unmistakable metallic petrol-teal diagonal sheen!
    warp_r = 7.0 + 12.0 * h_warp + 4.0 * warp_fibers + 7.0 * sparkle
    warp_g = 38.0 + 44.0 * h_warp + 10.0 * warp_fibers + 18.0 * sparkle
    warp_b = 46.0 + 50.0 * h_warp + 11.0 * warp_fibers + 20.0 * sparkle

    weft_r = 4.0 + 6.0 * h_weft + 2.0 * weft_fibers + 4.0 * sparkle
    weft_g = 20.0 + 24.0 * h_weft + 6.0 * weft_fibers + 9.0 * sparkle
    weft_b = 26.0 + 28.0 * h_weft + 7.0 * weft_fibers + 11.0 * sparkle

    mod = 0.92 + 0.16 * broad
    albedo_satin = np.stack(
        [
            np.where(warp_on_top, warp_r, weft_r) * mod,
            np.where(warp_on_top, warp_g, weft_g) * mod,
            np.where(warp_on_top, warp_b, weft_b) * mod,
        ],
        axis=-1,
    )

    # Darker deep-teal matte carbon for belly pan, underbody lift shrouds & fork arches (#031820 - #0A313C)
    albedo_matte = albedo_satin * np.array([0.52, 0.54, 0.56], dtype=np.float32)

    # Clearcoated satin carbon roughness (glossier resin grooves ~0.16, woven crown ~0.31)
    rough_warp = 0.19 + 0.08 * (1.0 - warp_fibers * 0.5)
    rough_weft = 0.27 + 0.09 * (1.0 - weft_fibers * 0.5)
    roughness = np.where(warp_on_top, rough_warp, rough_weft) * (0.86 + 0.22 * height) + broad * 0.04
    roughness = np.clip(roughness, 0.14, 0.42)

    p_alb = out_dir / "teal_carbon_albedo.png"
    p_mat = out_dir / "teal_carbon_matte_albedo.png"
    p_bmp = out_dir / "teal_carbon_bump.png"
    p_rgh = out_dir / "teal_carbon_roughness.png"
    _save_rgb(albedo_satin, p_alb)
    _save_rgb(albedo_matte, p_mat)
    _save_l(height * 255.0, p_bmp)
    _save_l(roughness * 255.0, p_rgh)
    return {
        "albedo": str(p_alb.relative_to(WORKTREE_ROOT)),
        "matte_albedo": str(p_mat.relative_to(WORKTREE_ROOT)),
        "bump": str(p_bmp.relative_to(WORKTREE_ROOT)),
        "roughness": str(p_rgh.relative_to(WORKTREE_ROOT)),
    }


def generate_brushed_slate_teal_gunmetal(out_dir: Path, size: int = 1024) -> Dict[str, str]:
    """
    Generate seamless 1024x1024 anisotropic brushed slate-teal titanium gunmetal
    (Ti-6Al-4V finish tinted cohesive cool teal-slate #3D5C66 - #6D95A2).
    """
    rng = np.random.default_rng(4202)
    s_fine = _tileable_noise(size, size, 512, 8, rng)
    s_med = _tileable_noise(size, size, 256, 4, rng)
    s_broad = _tileable_noise(size, size, 64, 4, rng)
    row_grain = rng.normal(0.0, 1.0, (size, 1)).astype(np.float32)
    x_mod = 0.65 + 0.35 * _tileable_noise(size, size, 128, 16, rng)
    scratches = np.clip(0.5 + 0.14 * row_grain * x_mod, 0.0, 1.0)

    brush = 0.42 * s_fine + 0.28 * s_med + 0.16 * s_broad + 0.14 * scratches
    brush = (brush - brush.min()) / max(brush.max() - brush.min(), 1e-6)

    # Refined brushed slate-teal titanium (#3D5C66 base rising to crisp #78A6B2 highlights)
    albedo = np.stack(
        [
            54.0 + 58.0 * brush,
            88.0 + 76.0 * brush,
            98.0 + 82.0 * brush,
        ],
        axis=-1,
    )

    roughness = 0.17 + 0.16 * (1.0 - brush)
    bump = 0.25 + 0.65 * brush

    p_alb = out_dir / "gunmetal_teal_albedo.png"
    p_rgh = out_dir / "gunmetal_teal_roughness.png"
    p_bmp = out_dir / "gunmetal_teal_bump.png"
    _save_rgb(albedo, p_alb)
    _save_l(roughness * 255.0, p_rgh)
    _save_l(bump * 255.0, p_bmp)
    return {
        "albedo": str(p_alb.relative_to(WORKTREE_ROOT)),
        "roughness": str(p_rgh.relative_to(WORKTREE_ROOT)),
        "bump": str(p_bmp.relative_to(WORKTREE_ROOT)),
    }


def generate_alcantara_seat(out_dir: Path, size: int = 1024) -> Dict[str, str]:
    """
    Generate seamless 1024x1024 matte dark charcoal-teal Alcantara micro-suede
    with subtle burnt-orange contrast double-stitch seam lines.
    """
    rng = np.random.default_rng(4203)
    nap_broad = _tileable_noise(size, size, 16, 16, rng)
    nap_med = _tileable_noise(size, size, 64, 64, rng)
    nap_fine = _tileable_noise(size, size, 256, 256, rng)
    micro_grain = rng.random((size, size), dtype=np.float32)

    suede = 0.30 * nap_broad + 0.25 * nap_med + 0.25 * nap_fine + 0.20 * micro_grain
    suede = (suede - suede.min()) / max(suede.max() - suede.min(), 1e-6)

    # Dark charcoal-teal micro-suede base
    albedo = np.stack(
        [
            15.0 + 14.0 * suede,
            26.0 + 21.0 * suede,
            31.0 + 24.0 * suede,
        ],
        axis=-1,
    )
    bump = 0.20 + 0.72 * (0.4 * nap_fine + 0.6 * micro_grain)

    # Subtle burnt-orange stitched contrast seam bands (repeating cleanly on tile edges)
    y_idx, x_idx = np.mgrid[0:size, 0:size].astype(np.float32)
    u = x_idx / size
    v = y_idx / size
    # Dashed stitch pattern running along U at V = 0.12 and V = 0.88 (bolster rib lines)
    dash = ((u * 44.0) % 1.0) < 0.56
    stitch_mask = np.zeros((size, size), dtype=np.float32)
    for v_line in (0.12, 0.88):
        dv = np.abs(v - v_line)
        line_env = np.clip(1.0 - dv / 0.0045, 0.0, 1.0)
        stitch_mask = np.maximum(stitch_mask, line_env * dash.astype(np.float32))
        # Subtle recessed seam groove right beside the stitch
        groove = np.exp(-((v - (v_line + (0.009 if v_line < 0.5 else -0.009))) / 0.0035) ** 2)
        albedo *= (1.0 - 0.35 * groove[..., None])
        bump = np.clip(bump - 0.25 * groove, 0.0, 1.0)

    # Blend warm burnt-orange thread (#EA5514) onto stitch mask
    orange = np.array([236.0, 86.0, 20.0], dtype=np.float32)
    albedo = albedo * (1.0 - stitch_mask[..., None]) + orange[None, None, :] * stitch_mask[..., None]
    bump = np.clip(bump + 0.25 * stitch_mask, 0.0, 1.0)

    p_alb = out_dir / "alcantara_seat_albedo.png"
    p_bmp = out_dir / "alcantara_seat_bump.png"
    _save_rgb(albedo, p_alb)
    _save_l(bump * 255.0, p_bmp)
    return {
        "albedo": str(p_alb.relative_to(WORKTREE_ROOT)),
        "bump": str(p_bmp.relative_to(WORKTREE_ROOT)),
    }


def generate_tyre_rubber(out_dir: Path, size: int = 1024) -> Dict[str, str]:
    """
    Generate 1024x1024 sport semi-slick tyre texture.
    UV convention:
      U (X): circumferential around tyre [0, 1) (seamless periodic)
      V (Y): cross-section from left sidewall (0.0) -> crown center (0.5) -> right sidewall (1.0)
    """
    rng = np.random.default_rng(4204)
    y_idx, x_idx = np.mgrid[0:size, 0:size].astype(np.float32)
    u = x_idx / size
    v = y_idx / size

    grain_med = _tileable_noise(size, size, 64, 64, rng)
    grain_fine = rng.random((size, size), dtype=np.float32)
    rubber_tex = 0.55 * grain_med + 0.45 * grain_fine

    groove = np.ones((size, size), dtype=np.float32)
    for v_ch in (0.435, 0.565):
        dist = np.abs(v - v_ch)
        ch = np.clip((dist - 0.004) / 0.006, 0.0, 1.0)
        groove = np.minimum(groove, 0.25 + 0.75 * ch)

    n_rep = 24.0
    dv = np.abs(v - 0.5)
    in_shoulder = (dv > 0.09) & (dv < 0.29)
    sipe_phase = (u * n_rep + dv * 3.8) % 1.0
    sipe_dist = np.minimum(sipe_phase, 1.0 - sipe_phase)
    sipe_cut = np.clip((sipe_dist - 0.045) / 0.035, 0.0, 1.0)
    band_env = np.clip(np.minimum((dv - 0.09) / 0.03, (0.29 - dv) / 0.03), 0.0, 1.0)
    sipe_val = 1.0 - band_env * (1.0 - sipe_cut) * 0.72
    groove = np.where(in_shoulder, np.minimum(groove, sipe_val), groove)

    for v_rib in (0.14, 0.18, 0.82, 0.86):
        rib = np.exp(-((v - v_rib) / 0.006) ** 2)
        groove = np.clip(groove + 0.08 * rib, 0.0, 1.0)

    lum = (14.0 + 9.0 * rubber_tex) * (0.45 + 0.55 * groove)
    albedo = np.stack([lum * 0.92, lum * 0.99, lum * 1.04], axis=-1)
    bump = np.clip(0.15 + 0.72 * groove + 0.13 * rubber_tex, 0.0, 1.0)

    p_alb = out_dir / "tyre_rubber_albedo.png"
    p_bmp = out_dir / "tyre_rubber_bump.png"
    _save_rgb(albedo, p_alb)
    _save_l(bump * 255.0, p_bmp)
    return {
        "albedo": str(p_alb.relative_to(WORKTREE_ROOT)),
        "bump": str(p_bmp.relative_to(WORKTREE_ROOT)),
    }


def _find_font(candidates: list[str], size: int) -> ImageFont.FreeTypeFont:
    for path in candidates:
        if os.path.exists(path):
            return ImageFont.truetype(path, size=size)
    return ImageFont.load_default()


def generate_branding_decal(out_dir: Path) -> Dict[str, str]:
    """
    Generate crisp transparent 2048x512 fairing branding decal:
      - Brushed silver-teal 'VTX' wide geometric mark + burnt-orange slash '/'
      - Burnt-orange horizontal precision accent rule
      - Crisp left-to-right tracked 'JS - Nevaldi' in brushed silver-teal
    UV-mapped strictly left-to-right on BOTH port (+Y) and starboard (-Y) fairings.
    """
    w, h = 2048, 512
    mask_silver = Image.new("L", (w, h), 0)
    mask_orange = Image.new("L", (w, h), 0)
    mask_teal = Image.new("L", (w, h), 0)
    draw_s = ImageDraw.Draw(mask_silver)
    draw_o = ImageDraw.Draw(mask_orange)
    draw_t = ImageDraw.Draw(mask_teal)

    # Wide geometric vector glyphs for "VTX"
    y0, y1 = 52, 224
    t = 29
    slant = 26

    # 'V'
    vx, vw = 560, 210
    draw_s.polygon(
        [
            (vx + slant, y0),
            (vx + slant + t + 10, y0),
            (vx + vw * 0.50, y1 - 36),
            (vx + vw + slant - t - 10, y0),
            (vx + vw + slant, y0),
            (vx + vw * 0.50 + 14, y1),
            (vx + vw * 0.50 - 14, y1),
        ],
        fill=255,
    )

    # 'T'
    tx, tw = 815, 210
    draw_s.polygon(
        [
            (tx + slant, y0),
            (tx + tw + slant, y0),
            (tx + tw + slant - 6, y0 + t),
            (tx + slant - 6, y0 + t),
        ],
        fill=255,
    )
    cx_t = tx + tw * 0.50
    draw_s.polygon(
        [
            (cx_t + slant * 0.85 - t * 0.55, y0 + t - 2),
            (cx_t + slant * 0.85 + t * 0.55, y0 + t - 2),
            (cx_t + t * 0.55, y1),
            (cx_t - t * 0.55, y1),
        ],
        fill=255,
    )

    # 'X'
    xx, xw = 1070, 215
    draw_s.polygon(
        [
            (xx + slant, y0),
            (xx + slant + t + 12, y0),
            (xx + xw, y1),
            (xx + xw - t - 12, y1),
        ],
        fill=255,
    )
    draw_s.polygon(
        [
            (xx + xw + slant - t - 12, y0),
            (xx + xw + slant, y0),
            (xx + t + 12, y1),
            (xx, y1),
        ],
        fill=255,
    )

    # Signature burnt-orange diagonal slash '/' + fine parallel electric-teal accent line
    sx = 1335
    draw_o.polygon(
        [
            (sx + 70, y0 - 4),
            (sx + 94, y0 - 4),
            (sx + 20, y1 + 4),
            (sx - 4, y1 + 4),
        ],
        fill=255,
    )
    draw_t.polygon(
        [
            (sx + 108, y0 - 4),
            (sx + 118, y0 - 4),
            (sx + 44, y1 + 4),
            (sx + 34, y1 + 4),
        ],
        fill=235,
    )

    # Burnt-orange horizontal precision accent rule separating VTX and JS - Nevaldi
    draw_o.rectangle([380, 256, 1668, 267], fill=255)

    # Row 2: "JS - Nevaldi" bold tracked brushed silver-teal
    font_sub = _find_font(
        [
            "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
            "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
        ],
        size=136,
    )
    label = "JS - Nevaldi"
    tracking = 12
    advances = [draw_s.textlength(ch, font=font_sub) for ch in label]
    total_w = sum(advances) + tracking * (len(label) - 1)
    cur_x = (w - total_w) * 0.5
    text_y = 296
    for ch, adv in zip(label, advances):
        draw_s.text((cur_x, text_y), ch, fill=255, font=font_sub)
        cur_x += adv + tracking

    mask_silver = mask_silver.filter(ImageFilter.GaussianBlur(radius=0.6))
    mask_orange = mask_orange.filter(ImageFilter.GaussianBlur(radius=0.6))
    mask_teal = mask_teal.filter(ImageFilter.GaussianBlur(radius=0.6))

    y_grad = np.linspace(0.0, 1.0, h, dtype=np.float32)[:, None]
    x_grad = np.linspace(0.0, 1.0, w, dtype=np.float32)[None, :]
    sheen = np.clip(0.84 + 0.16 * np.cos(2.0 * np.pi * (y_grad * 1.5 - 0.25)) + 0.05 * np.sin(2.0 * np.pi * x_grad * 3.0), 0.72, 1.0)

    ms = np.asarray(mask_silver, dtype=np.float32) / 255.0
    mo = np.asarray(mask_orange, dtype=np.float32) / 255.0
    mt = np.asarray(mask_teal, dtype=np.float32) / 255.0

    # Subtle dark outline halo so lettering pops sharply over glossy teal carbon reflections
    halo = np.asarray(mask_silver.filter(ImageFilter.GaussianBlur(radius=4.5)), dtype=np.float32) / 255.0
    halo_only = np.clip(halo - ms, 0.0, 1.0) * 0.55

    out = np.zeros((h, w, 4), dtype=np.float32)
    out[..., 0] = 4.0 * halo_only
    out[..., 1] = 14.0 * halo_only
    out[..., 2] = 18.0 * halo_only
    out[..., 3] = halo_only

    # Brushed silver-teal glyphs (#CBEBF0 sheen)
    sr = 195.0 * sheen
    sg = 238.0 * sheen
    sb = 244.0 * sheen
    out[..., 0] = out[..., 0] * (1.0 - ms) + sr * ms
    out[..., 1] = out[..., 1] * (1.0 - ms) + sg * ms
    out[..., 2] = out[..., 2] * (1.0 - ms) + sb * ms
    out[..., 3] = np.clip(out[..., 3] + ms * (1.0 - out[..., 3]), 0.0, 1.0)

    # Vivid burnt-orange slash & divider (#FF5C16)
    out[..., 0] = out[..., 0] * (1.0 - mo) + 255.0 * mo
    out[..., 1] = out[..., 1] * (1.0 - mo) + 92.0 * mo
    out[..., 2] = out[..., 2] * (1.0 - mo) + 22.0 * mo
    out[..., 3] = np.clip(out[..., 3] + mo * (1.0 - out[..., 3]), 0.0, 1.0)

    # Electric teal secondary micro-slash (#00E5CC)
    out[..., 0] = out[..., 0] * (1.0 - mt) + 12.0 * mt
    out[..., 1] = out[..., 1] * (1.0 - mt) + 232.0 * mt
    out[..., 2] = out[..., 2] * (1.0 - mt) + 212.0 * mt
    out[..., 3] = np.clip(out[..., 3] + mt * (1.0 - out[..., 3]), 0.0, 1.0)

    rgba = np.zeros((h, w, 4), dtype=np.uint8)
    rgba[..., :3] = np.clip(np.round(out[..., :3]), 0, 255).astype(np.uint8)
    rgba[..., 3] = np.clip(np.round(out[..., 3] * 255.0), 0, 255).astype(np.uint8)

    p_decal = out_dir / "branding_decal_vtx_nevaldi.png"
    Image.fromarray(rgba, mode="RGBA").save(p_decal, format="PNG", optimize=True)
    return {"decal": str(p_decal.relative_to(WORKTREE_ROOT))}


def generate_all(out_dir: Path = TEX_DIR) -> Dict[str, Dict[str, str]]:
    out_dir.mkdir(parents=True, exist_ok=True)
    # Clean legacy monochrome carbon/gunmetal files so textures/ only contains active teal-livery textures
    for legacy in (
        "carbon_weave_albedo.png",
        "carbon_weave_bump.png",
        "carbon_weave_roughness.png",
        "gunmetal_brushed_albedo.png",
        "gunmetal_brushed_bump.png",
        "gunmetal_brushed_roughness.png",
    ):
        p_leg = out_dir / legacy
        if p_leg.exists():
            p_leg.unlink()

    return {
        "teal_carbon_twill": generate_teal_carbon_twill(out_dir),
        "gunmetal_slate_teal": generate_brushed_slate_teal_gunmetal(out_dir),
        "alcantara_seat": generate_alcantara_seat(out_dir),
        "tyre_rubber": generate_tyre_rubber(out_dir),
        "branding_decal": generate_branding_decal(out_dir),
    }


if __name__ == "__main__":
    result = generate_all()
    print(json.dumps(result, indent=2))
