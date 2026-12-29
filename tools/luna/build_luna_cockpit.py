"""Procedural 3D deep-recessed glass-cockpit avionics, tactile hardware, and interior meshes for VTX JS - Luna.

True 3D aerospace cockpit architecture (lower, compact, multi-plane depth — NOT a flat screen):
  - Compact recessed single unified OLED glass avionics screen (PFD + EIS + Meridian Tactical Map)
    set 4.5 cm deep inside a beveled multi-wall carbon/titanium anti-glare shadow binnacle
  - Separate physical 3D machined rotary encoder knobs (dual-concentric HDG/ALT/BARO/CRS/RNG/COM)
  - Separate physical 3D angled lower tactile switch deck with 6 raised metallic toggle switches & guards
  - Separate physical 3D recessed cylindrical standby instrument bezels with 3D inner rings
  - Sculpted lower contoured carbon glare-shield coaming (drops sightline 9 cm for panoramic view)
  - Enclosed left/right VTX cockpit sidewalls & sills + slotted aluminum throttle quadrant pedestal
"""

from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from build_luna_meshes import loft_sections, superellipse_ring, verify_meshes_in_mujoco, write_obj_with_normals


# ---------------------------------------------------------------------------
# Crisp OLED Unified Avionics Display Texture (Clean Glass Only — Hardware is 3D!)
# ---------------------------------------------------------------------------

def _font(size: int) -> ImageFont.ImageFont:
    try:
        return ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf", size)
    except Exception:
        return ImageFont.load_default()


def generate_pfd_texture(out_path: Path) -> None:
    """Generate 1024x640 VTX OLED Primary Flight Display."""
    w, h = 1024, 640
    img = Image.new("RGB", (w, h), (9, 14, 22))
    d = ImageDraw.Draw(img)

    # Artificial Horizon (deep VTX night/dusk cobalt sky & bronze-slate terrain)
    d.rectangle([168, 60, 856, 326], fill=(24, 96, 178))
    d.rectangle([168, 326, 856, 514], fill=(104, 64, 30))
    d.line([168, 326, 856, 326], fill=(235, 246, 255), width=3)

    f_sm = _font(19)
    f_md = _font(25)
    for deg, dy in ((10, -58), (5, -29), (-5, 29), (-10, 58)):
        y = 326 + dy
        hw = 62 if abs(deg) == 10 else 34
        d.line([512 - hw, y, 512 + hw, y], fill=(235, 246, 255), width=2)
        d.text((512 + hw + 10, y - 10), f"{abs(deg)}", fill=(235, 246, 255), font=f_sm)

    # VTX Solar-Amber Flight Director chevron
    d.polygon([(512, 326), (464, 344), (478, 344), (512, 331), (546, 344), (560, 344)], fill=(255, 152, 28))

    # Top COM/NAV header
    d.rectangle([0, 0, w, 54], fill=(7, 12, 20))
    d.line([0, 54, w, 54], fill=(38, 185, 192), width=2)
    d.text((22, 14), "NAV1 113.50  VTX", fill=(54, 232, 228), font=f_md)
    d.text((346, 14), "HDG 090  ALT 03000  VS +000", fill=(212, 246, 106), font=f_md)
    d.text((796, 14), "COM1 118.40", fill=(54, 232, 228), font=f_md)

    # Airspeed Tape (left)
    d.rectangle([16, 70, 152, 514], fill=(12, 18, 28), outline=(56, 92, 124), width=2)
    for spd in range(40, 140, 10):
        y = 326 - (spd - 93) * 4
        if 80 <= y <= 500:
            d.line([132, y, 152, y], fill=(210, 226, 240), width=2)
            d.text((36, y - 10), f"{spd:3d}", fill=(210, 226, 240), font=f_sm)
    d.rectangle([16, 302, 156, 350], fill=(8, 13, 22), outline=(255, 152, 28), width=3)
    d.text((32, 310), " 93 kt", fill=(255, 255, 255), font=f_md)

    # Altitude Tape (right)
    d.rectangle([872, 70, 1008, 514], fill=(12, 18, 28), outline=(56, 92, 124), width=2)
    for alt in range(2600, 3500, 100):
        y = 326 - (alt - 3000) * 0.5
        if 80 <= y <= 500:
            d.line([872, y, 892, y], fill=(210, 226, 240), width=2)
            d.text((900, y - 10), f"{alt}", fill=(210, 226, 240), font=f_sm)
    d.rectangle([868, 302, 1008, 350], fill=(8, 13, 22), outline=(255, 152, 28), width=3)
    d.text((882, 310), "03000", fill=(255, 255, 255), font=f_md)

    # HSI Compass Rose (bottom center)
    d.rectangle([0, 520, w, h], fill=(7, 12, 20))
    d.ellipse([428, 412, 596, 580], fill=(10, 16, 26), outline=(54, 232, 228), width=3)
    d.text((488, 426), "090", fill=(255, 152, 28), font=f_md)
    d.text((434, 596), "VTX JS-LUNA · PFD", fill=(54, 232, 228), font=f_sm)

    img.save(out_path)


def generate_mfd_texture(out_path: Path) -> None:
    """Generate 1024x640 VTX OLED Engine EIS + Meridian Tactical Moving Map."""
    w, h = 1024, 640
    img = Image.new("RGB", (w, h), (9, 14, 22))
    d = ImageDraw.Draw(img)
    f_sm = _font(19)
    f_md = _font(24)

    # Left Engine EIS Column
    d.rectangle([14, 14, 284, 626], fill=(12, 18, 28), outline=(52, 86, 118), width=2)
    d.text((34, 28), "ENGINE EIS", fill=(255, 152, 28), font=f_md)
    d.arc([48, 72, 244, 242], start=150, end=30, fill=(54, 232, 228), width=7)
    d.text((98, 146), "2450", fill=(255, 255, 255), font=f_md)
    d.text((112, 176), "RPM", fill=(160, 185, 205), font=f_sm)

    bars = [
        ("FUEL L/R", "88%", (54, 232, 228)),
        ("OIL P", "74 PSI", (212, 246, 106)),
        ("OIL T", "185 F", (212, 246, 106)),
        ("EGT", "1340 F", (255, 152, 28)),
        ("BUS V", "28.2 V", (54, 232, 228)),
    ]
    y0 = 264
    for label, val, col in bars:
        d.text((30, y0), label, fill=(180, 198, 218), font=f_sm)
        d.text((160, y0), val, fill=col, font=f_sm)
        d.rectangle([30, y0 + 28, 260, y0 + 40], fill=(24, 34, 48))
        d.rectangle([30, y0 + 28, 212, y0 + 40], fill=col)
        y0 += 68

    # Right Meridian Tactical Moving Map
    d.rectangle([300, 14, 1010, 626], fill=(11, 18, 28), outline=(52, 86, 118), width=2)
    cx, cy = 655, 344
    for r in (95, 185, 265):
        d.ellipse([cx - r, cy - r, cx + r, cy + r], outline=(28, 66, 92), width=2)
    d.line([cx - 265, cy, cx + 265, cy], fill=(22, 52, 74), width=1)
    d.line([cx, cy - 265, cx, cy + 265], fill=(22, 52, 74), width=1)
    # Runway 09 strip
    d.rectangle([cx - 185, cy - 12, cx + 185, cy + 12], fill=(42, 50, 62), outline=(220, 232, 244), width=2)
    d.text((cx - 168, cy - 10), "09", fill=(255, 152, 28), font=f_sm)
    # Ownship chevron
    d.polygon([(cx, cy - 20), (cx - 16, cy + 16), (cx, cy + 7), (cx + 16, cy + 16)], fill=(212, 246, 106))
    d.text((322, 30), "VTX MERIDIAN TACTICAL · RWY 09 · 5 NM", fill=(54, 232, 228), font=f_md)

    img.save(out_path)


def generate_center_stack_texture(out_path: Path) -> None:
    """Keep legacy center_stack texture available for MJCF asset completeness."""
    w, h = 512, 320
    img = Image.new("RGB", (w, h), (10, 16, 24))
    d = ImageDraw.Draw(img)
    d.rectangle([8, 8, w - 8, h - 8], outline=(54, 232, 228), width=2)
    d.text((28, 28), "VTX AVIONICS BUS", fill=(54, 232, 228), font=_font(24))
    img.save(out_path)


# ---------------------------------------------------------------------------
# 3D Sculpted Multi-Plane Cockpit Architecture & Tactile Hardware Meshes
# ---------------------------------------------------------------------------

def _cylinder_x(x0: float, x1: float, y: float, z: float, r: float, n: int = 16) -> tuple[np.ndarray, np.ndarray]:
    s0 = superellipse_ring(x0, y, z, r, r, r, 2.0, 2.0, n)
    s1 = superellipse_ring(x1, y, z, r, r, r, 2.0, 2.0, n)
    return loft_sections([s0, s1], True, True)


def _hollow_ring_x(x0: float, x1: float, y: float, z: float, r_out: float, r_in: float, n: int = 20) -> tuple[np.ndarray, np.ndarray]:
    """3D machined cylindrical bezel ring protruding along X (real recessed gauge depth)."""
    angs = np.linspace(0.0, 2.0 * math.pi, n, endpoint=False)
    verts = []
    # 4 rings: front-outer, front-inner, back-inner, back-outer
    for x_val, rad in ((x0, r_out), (x0, r_in), (x1, r_in), (x1, r_out)):
        for a in angs:
            verts.append([x_val, y + rad * math.cos(a), z + rad * math.sin(a)])
    verts_arr = np.array(verts, dtype=np.float64)
    faces = []
    for k in range(4):
        r0 = k * n
        r1 = ((k + 1) % 4) * n
        for j in range(n):
            jn = (j + 1) % n
            faces.append([r0 + j, r0 + jn, r1 + jn])
            faces.append([r0 + j, r1 + jn, r1 + j])
    return verts_arr, np.array(faces, dtype=np.int64)


def _box_mesh(x0: float, x1: float, y0: float, y1: float, z0: float, z1: float) -> tuple[np.ndarray, np.ndarray]:
    yc, zc = 0.5 * (y0 + y1), 0.5 * (z0 + z1)
    hy, hz = 0.5 * abs(y1 - y0), 0.5 * abs(z1 - z0)
    s0 = superellipse_ring(x0, yc, zc, hy, hz, hz, 8.0, 8.0, 12)
    s1 = superellipse_ring(x1, yc, zc, hy, hz, hz, 8.0, 8.0, 12)
    return loft_sections([s0, s1], True, True)


def build_cockpit_meshes(mesh_dir: Path) -> list[dict]:
    """Generate lower, compact, deeply sculpted 3D VTX cockpit interior & hardware meshes."""
    entries: list[dict] = []

    # 1. cockpit_floor_tub.obj
    s0 = superellipse_ring(-0.30, 0.0, -0.34, 0.56, 0.05, 0.07, 3.0, 3.0, 18)
    s1 = superellipse_ring(1.25, 0.0, -0.34, 0.52, 0.05, 0.07, 3.0, 3.0, 18)
    v, f = loft_sections([s0, s1], True, True)
    entries.append(write_obj_with_normals(mesh_dir / "cockpit_floor_tub.obj", v, f, "cockpit_floor_tub"))

    # 2. cockpit_sidewalls.obj (enclosed carbon cabin sills & bolsters so runway asphalt never leaks around dashboard)
    sw_v, sw_f, off = [], [], 0
    for sgn in (1.0, -1.0):
        # Lower sill & sculpted door bolster running from seat back to firewall
        s0 = superellipse_ring(-0.10, sgn * 0.56, -0.06, 0.055, 0.25, 0.26, 2.8, 2.8, 14)
        s1 = superellipse_ring(0.75, sgn * 0.55, -0.06, 0.055, 0.25, 0.26, 2.8, 2.8, 14)
        s2 = superellipse_ring(1.26, sgn * 0.49, -0.06, 0.050, 0.23, 0.24, 2.8, 2.8, 14)
        vv, ff = loft_sections([s0, s1, s2], True, True)
        sw_v.append(vv); sw_f.append(ff + off); off += len(vv)
    entries.append(write_obj_with_normals(mesh_dir / "cockpit_sidewalls.obj", np.vstack(sw_v), np.vstack(sw_f), "cockpit_sidewalls"))

    # 3. instrument_panel.obj (LOWER sculpted main bulkhead + stepped knee bolster, recessed behind binnacle!)
    ip_v, ip_f, off = [], [], 0
    # Rear bulkhead backing plate (sits at x = 1.07..1.14, z = -0.18..+0.20)
    b0 = superellipse_ring(1.075, 0.0, 0.03, 0.51, 0.175, 0.19, 3.5, 3.5, 24)
    b1 = superellipse_ring(1.145, 0.0, 0.04, 0.50, 0.175, 0.19, 3.5, 3.5, 24)
    vv, ff = loft_sections([b0, b1], True, True)
    ip_v.append(vv); ip_f.append(ff + off); off += len(vv)
    # Angled lower tactile switch-deck ledge protruding aft toward pilot (x = 0.995..1.08, z = -0.02..+0.025)
    l0 = superellipse_ring(0.995, 0.0, -0.012, 0.48, 0.020, 0.022, 4.0, 4.0, 20)
    l1 = superellipse_ring(1.080, 0.0, 0.015, 0.49, 0.026, 0.026, 4.0, 4.0, 20)
    vv, ff = loft_sections([l0, l1], True, True)
    ip_v.append(vv); ip_f.append(ff + off); off += len(vv)
    entries.append(write_obj_with_normals(mesh_dir / "instrument_panel.obj", np.vstack(ip_v), np.vstack(ip_f), "instrument_panel"))

    # 4. avionics_binnacle.obj (DEEP 3D sculpted recessed shroud housing around the compact glass display + angled right standby pod!)
    # Glass screen sits deep at x = 1.068, y in [-0.20, +0.34] (pilot-biased panoramic), z in [0.042, 0.178]
    # Binnacle walls protrude 5.5 cm aft to x = 1.012 with tapered chamfered walls for unmistakable 3D depth!
    bn_v, bn_f, off = [], [], 0
    # Top overhang hood over glass display
    vv, ff = _box_mesh(1.008, 1.078, -0.215, 0.355, 0.178, 0.196)
    bn_v.append(vv); bn_f.append(ff + off); off += len(vv)
    # Bottom recessed chin shelf beneath glass display (holds 3D rotary encoders)
    vv, ff = _box_mesh(1.014, 1.078, -0.215, 0.355, 0.026, 0.044)
    bn_v.append(vv); bn_f.append(ff + off); off += len(vv)
    # Left deep cheek wall (pilot outboard)
    vv, ff = _box_mesh(1.012, 1.078, 0.338, 0.362, 0.026, 0.196)
    bn_v.append(vv); bn_f.append(ff + off); off += len(vv)
    # Right deep divider wall separating glass display from 3D analog standby cluster
    vv, ff = _box_mesh(1.012, 1.078, -0.220, -0.196, 0.026, 0.196)
    bn_v.append(vv); bn_f.append(ff + off); off += len(vv)
    # Right sculpted 3D standby instrument pod housing (y in [-0.43, -0.22], protruding forward to x = 1.028)
    vv, ff = _box_mesh(1.028, 1.078, -0.435, -0.220, 0.032, 0.188)
    bn_v.append(vv); bn_f.append(ff + off); off += len(vv)
    # Far-left auxiliary vertical annunciator cheek pod (y in [0.362, 0.455])
    vv, ff = _box_mesh(1.024, 1.078, 0.362, 0.455, 0.032, 0.184)
    bn_v.append(vv); bn_f.append(ff + off); off += len(vv)
    entries.append(write_obj_with_normals(mesh_dir / "avionics_binnacle.obj", np.vstack(bn_v), np.vstack(bn_f), "avionics_binnacle"))

    # 5. avionics_hardware_metal.obj (Physical 3D dual-concentric rotary knobs, 3D cylindrical standby bezels, 3D toggle switch guards)
    hm_v, hm_f, off = [], [], 0
    # 6 physical 3D dual-concentric rotary encoder knobs along the bottom chin shelf & far-left cheek (protruding 2.4 cm!)
    for ky, kz in (
        (0.28, 0.034), (0.19, 0.034), (0.09, 0.034), (-0.01, 0.034), (-0.11, 0.034),
        (0.408, 0.145), (0.408, 0.085),
    ):
        # Outer base collar
        vv, ff = _cylinder_x(1.000, 1.022, ky, kz, 0.012, 14)
        hm_v.append(vv); hm_f.append(ff + off); off += len(vv)
        # Inner stepped fine-tune knob protruding further aft
        vv, ff = _cylinder_x(0.988, 1.002, ky, kz, 0.0075, 14)
        hm_v.append(vv); hm_f.append(ff + off); off += len(vv)
    # 3 physical 3D machined cylindrical standby gauge bezels on right instrument pod (stacked/clustered with real recessed depth!)
    for gy, gz in ((-0.28, 0.142), (-0.37, 0.142), (-0.325, 0.072)):
        vv, ff = _hollow_ring_x(1.008, 1.032, gy, gz, 0.032, 0.025, 22)
        hm_v.append(vv); hm_f.append(ff + off); off += len(vv)
        # Center needle boss
        vv, ff = _cylinder_x(1.022, 1.030, gy, gz, 0.0045, 10)
        hm_v.append(vv); hm_f.append(ff + off); off += len(vv)
        # Physical 3D instrument needle bar inside bezel
        vv, ff = _box_mesh(1.022, 1.026, gy - 0.002, gy + 0.018, gz - 0.002, gz + 0.014)
        hm_v.append(vv); hm_f.append(ff + off); off += len(vv)
    # 6 physical 3D toggle switch levers + metallic guard brackets on the angled lower deck
    for i in range(6):
        sy = 0.24 - i * 0.075
        # Guard base collar
        vv, ff = _cylinder_x(0.988, 1.004, sy, -0.002, 0.007, 10)
        hm_v.append(vv); hm_f.append(ff + off); off += len(vv)
        # Angled metal toggle bat protruding upward/aft
        t0 = superellipse_ring(0.992, sy, -0.002, 0.0032, 0.0032, 0.0032, 2.0, 2.0, 8)
        t1 = superellipse_ring(0.972, sy, 0.010, 0.0042, 0.0042, 0.0042, 2.0, 2.0, 8)
        vv, ff = loft_sections([t0, t1], True, True)
        hm_v.append(vv); hm_f.append(ff + off); off += len(vv)
    entries.append(write_obj_with_normals(mesh_dir / "avionics_hardware_metal.obj", np.vstack(hm_v), np.vstack(hm_f), "avionics_hardware_metal"))

    # 6. avionics_hardware_glow.obj (Glowing 3D tactile LED switch status indicators & rotary knob accent rings)
    hg_v, hg_f, off = [], [], 0
    for i in range(6):
        sy = 0.24 - i * 0.075
        vv, ff = _box_mesh(0.994, 1.004, sy - 0.008, sy + 0.008, 0.014, 0.019)
        hg_v.append(vv); hg_f.append(ff + off); off += len(vv)
    # Illuminated warning / AP master bar on far-left cheek pod
    for az in (0.168, 0.118, 0.056):
        vv, ff = _box_mesh(1.018, 1.028, 0.376, 0.440, az - 0.007, az + 0.007)
        hg_v.append(vv); hg_f.append(ff + off); off += len(vv)
    entries.append(write_obj_with_normals(mesh_dir / "avionics_hardware_glow.obj", np.vstack(hg_v), np.vstack(hg_f), "avionics_hardware_glow"))

    # 7. glare_shield.obj (LOWER sculpted dual-arch carbon aerospace coaming at z = 0.215 m — 9.5 cm lower than before!)
    gs_sections = []
    for x_gs, hw_gs, z_base in ((0.965, 0.495, 0.210), (1.035, 0.515, 0.222), (1.165, 0.495, 0.218)):
        angs = np.linspace(0.0, 2.0 * math.pi, 48, endpoint=False)
        ring = []
        for a in angs:
            ca, sa = math.cos(a), math.sin(a)
            y = hw_gs * math.copysign(abs(ca) ** (2.0 / 3.2), ca)
            # Subtle sculpted twin eyebrow arch contour dipping slightly in the middle for center sightline!
            arch = 0.016 * math.exp(-((abs(y) - 0.24) / 0.16) ** 2) if sa > 0 else 0.0
            z = z_base + 0.018 * math.copysign(abs(sa) ** (2.0 / 2.8), sa) + arch
            ring.append([x_gs, y, z])
        gs_sections.append(np.array(ring))
    v, f = loft_sections(gs_sections, True, True)
    entries.append(write_obj_with_normals(mesh_dir / "glare_shield.obj", v, f, "glare_shield"))

    # 8 & 9. seat_pilot.obj, seat_copilot.obj
    for name, ys in (("seat_pilot", 0.25), ("seat_copilot", -0.25)):
        b0 = superellipse_ring(0.10, ys, -0.18, 0.19, 0.05, 0.05, 2.8, 2.8, 14)
        b1 = superellipse_ring(0.46, ys, -0.18, 0.19, 0.05, 0.05, 2.8, 2.8, 14)
        v1, f1 = loft_sections([b0, b1], True, True)
        k0 = superellipse_ring(0.08, ys, -0.14, 0.18, 0.04, 0.04, 2.8, 2.8, 14)
        k1 = superellipse_ring(0.04, ys, 0.36, 0.15, 0.04, 0.04, 2.8, 2.8, 14)
        v2, f2 = loft_sections([k0, k1], True, True)
        entries.append(write_obj_with_normals(mesh_dir / f"{name}.obj", np.vstack([v1, v2]), np.vstack([f1, f2 + len(v1)]), name))

    # 10. center_pedestal.obj (sculpted stepped VTX center throttle console)
    cp0 = superellipse_ring(0.66, 0.0, -0.22, 0.095, 0.11, 0.11, 3.2, 3.2, 16)
    cp1 = superellipse_ring(0.96, 0.0, -0.17, 0.105, 0.13, 0.13, 3.2, 3.2, 16)
    cp2 = superellipse_ring(1.08, 0.0, -0.15, 0.110, 0.13, 0.13, 3.2, 3.2, 16)
    v, f = loft_sections([cp0, cp1, cp2], True, True)
    entries.append(write_obj_with_normals(mesh_dir / "center_pedestal.obj", v, f, "center_pedestal"))

    # 11. yoke_wheel.obj (ergonomic compact VTX butterfly yoke)
    parts_v, parts_f, off = [], [], 0
    sh0 = superellipse_ring(0.0, 0.0, 0.0, 0.022, 0.022, 0.022, 2.0, 2.0, 12)
    sh1 = superellipse_ring(0.20, 0.0, 0.0, 0.020, 0.020, 0.020, 2.0, 2.0, 12)
    vv, ff = loft_sections([sh0, sh1], True, True)
    parts_v.append(vv); parts_f.append(ff + off); off += len(vv)
    for y_pos in (-0.115, 0.115):
        g0 = superellipse_ring(-0.018, y_pos, -0.032, 0.016, 0.068, 0.016, 2.2, 2.2, 12)
        g1 = superellipse_ring(0.018, y_pos, -0.032, 0.016, 0.068, 0.016, 2.2, 2.2, 12)
        vv, ff = loft_sections([g0, g1], True, True)
        parts_v.append(vv); parts_f.append(ff + off); off += len(vv)
    bar0 = superellipse_ring(-0.014, -0.115, -0.035, 0.014, 0.014, 0.014, 2.0, 2.0, 10)
    bar1 = superellipse_ring(-0.014, 0.115, -0.035, 0.014, 0.014, 0.014, 2.0, 2.0, 10)
    vv, ff = loft_sections([bar0, bar1], True, True)
    parts_v.append(vv); parts_f.append(ff + off); off += len(vv)
    entries.append(write_obj_with_normals(mesh_dir / "yoke_wheel.obj", np.vstack(parts_v), np.vstack(parts_f), "yoke_wheel"))

    # 12-17. Sculpted throttle/prop/mixture/flap levers with T-handles/knobs, trim wheel, rudder pedal
    for name, hx, hy, hz, knob_w in (
        ("throttle_lever", 0.008, 0.008, 0.075, 0.022),
        ("prop_lever", 0.007, 0.007, 0.072, 0.016),
        ("mixture_lever", 0.007, 0.007, 0.072, 0.016),
        ("flap_lever", 0.007, 0.010, 0.080, 0.018),
    ):
        s0 = superellipse_ring(-hx, 0.0, 0.0, hy, hz, 0.008, 2.4, 2.4, 10)
        s1 = superellipse_ring(hx, 0.0, 0.0, hy, hz, 0.008, 2.4, 2.4, 10)
        v1, f1 = loft_sections([s0, s1], True, True)
        k0 = superellipse_ring(-0.012, 0.0, hz, knob_w, 0.012, 0.012, 2.2, 2.2, 12)
        k1 = superellipse_ring(0.012, 0.0, hz, knob_w, 0.012, 0.012, 2.2, 2.2, 12)
        v2, f2 = loft_sections([k0, k1], True, True)
        entries.append(write_obj_with_normals(mesh_dir / f"{name}.obj", np.vstack([v1, v2]), np.vstack([f1, f2 + len(v1)]), name))

    for name, hx, hy, hz in (("trim_wheel", 0.042, 0.012, 0.042), ("rudder_pedal", 0.014, 0.044, 0.062)):
        s0 = superellipse_ring(-hx, 0.0, 0.0, hy, hz, 0.01, 2.5, 2.5, 12)
        s1 = superellipse_ring(hx, 0.0, 0.0, hy, hz, 0.01, 2.5, 2.5, 12)
        v, f = loft_sections([s0, s1], True, True)
        entries.append(write_obj_with_normals(mesh_dir / f"{name}.obj", v, f, name))

    return entries


def main() -> None:
    repo_root = Path(__file__).resolve().parent.parent.parent
    tex_dir = repo_root / "assets" / "luna" / "textures"
    mesh_dir = repo_root / "assets" / "luna" / "meshes"
    spec_dir = repo_root / "specs"
    tex_dir.mkdir(parents=True, exist_ok=True)
    mesh_dir.mkdir(parents=True, exist_ok=True)
    spec_dir.mkdir(parents=True, exist_ok=True)

    generate_pfd_texture(tex_dir / "vtx_pfd_display.png")
    generate_mfd_texture(tex_dir / "vtx_mfd_display.png")
    generate_center_stack_texture(tex_dir / "vtx_center_stack.png")

    # Composite ONE clean recessed OLED glass avionics screen (PFD + EIS/Map ONLY — standby dials & switches are real 3D!)
    pfd_i = Image.open(tex_dir / "vtx_pfd_display.png").resize((1008, 496), Image.Resampling.LANCZOS)
    mfd_i = Image.open(tex_dir / "vtx_mfd_display.png").resize((1008, 496), Image.Resampling.LANCZOS)
    uni = Image.new("RGB", (2048, 512), (8, 13, 20))
    uni.paste(pfd_i, (10, 8))
    uni.paste(mfd_i, (1030, 8))
    ud = ImageDraw.Draw(uni)
    ud.rectangle([2, 2, 2045, 509], outline=(46, 118, 152), width=4)
    ud.line([1024, 8, 1024, 504], fill=(38, 168, 178), width=3)
    uni.save(tex_dir / "vtx_unified_avionics.png")

    cockpit_entries = build_cockpit_meshes(mesh_dir)
    verify_meshes_in_mujoco(mesh_dir, cockpit_entries)

    manifest_path = mesh_dir / "manifest.json"
    if manifest_path.exists():
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        existing = {m["file"]: m for m in manifest.get("meshes", [])}
        for e in cockpit_entries:
            existing[e["file"]] = e
        merged = list(existing.values())
    else:
        merged = cockpit_entries
        manifest = {"aircraft": "VTX JS - Luna", "coordinate_system": "+X forward, +Y left, +Z up (meters)"}

    manifest["mesh_count"] = len(merged)
    manifest["meshes"] = merged
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")

    cockpit_map = {
        "aircraft": "VTX JS - Luna",
        "cabin_bounds_m": {"x": [-0.30, 1.35], "y": [-0.55, 0.55], "z": [-0.42, 0.58]},
        "avionics_screens": [
            {
                "name": "unified_vtx_glass_avionics",
                "layout": "recessed_3d_binnacle_single_oled",
                "zones": ["PFD (left)", "Engine EIS + Meridian Tactical Map (right)"],
                "physical_3d_hardware": [
                    "deep_carbon_binnacle_shroud (5.5 cm recess)",
                    "7_dual_concentric_rotary_encoders",
                    "3_machined_3d_cylindrical_standby_gauges",
                    "6_angled_3d_toggle_switches_with_led_indicators",
                ],
                "texture": "assets/luna/textures/vtx_unified_avionics.png",
                "pos": [1.066, 0.070, 0.110],
                "size": [0.262, 0.066, 0.004],
            }
        ],
        "animated_controls": {
            "yoke_pilot": {"mesh": "yoke_wheel.obj", "pos": [0.80, 0.25, -0.02], "pitch_joint": "elevator", "roll_joint": "aileron_l"},
            "yoke_copilot": {"mesh": "yoke_wheel.obj", "pos": [0.80, -0.25, -0.02], "pitch_joint": "elevator", "roll_joint": "aileron_l"},
            "rudder_pedal_l": {"mesh": "rudder_pedal.obj", "pos": [1.05, 0.30, -0.26], "joint": "rudder"},
            "rudder_pedal_r": {"mesh": "rudder_pedal.obj", "pos": [1.05, 0.18, -0.26], "joint": "rudder"},
            "throttle_lever": {"mesh": "throttle_lever.obj", "pos": [0.86, 0.035, -0.09], "actuator": "throttle_lever_act"},
            "flap_lever": {"mesh": "flap_lever.obj", "pos": [0.86, -0.055, -0.10], "joint": "flap_l"},
        },
    }
    (spec_dir / "vtx_js_luna_cockpit_map.json").write_text(json.dumps(cockpit_map, indent=2) + "\n", encoding="utf-8")
    print(f"Generated deep 3D VTX cockpit ({len(cockpit_entries)} meshes) and recessed single OLED display")


if __name__ == "__main__":
    main()
