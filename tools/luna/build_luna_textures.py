"""Procedural PBR & UV-mapped VTX JS-Series livery texture generator for VTX JS - Luna.

Inspired by the VTX JS-Nevaldi, VTX-E, and VTX Meridian industrial design language:
- Glossy petrol-teal / obsidian 2x2 twill carbon weave with panel seams & micro-rivets
- Brushed pearl-titanium wing & stabilizer skins with exposed carbon LE cuffs,
  VTX≡ aerospace markings, Solar-Amber (#f58a14) chevrons, and Electric-Cyan (#22f3ee) pinstripes
- Custom UV-mapped fuselage, left/right wing, vertical/horizontal stabilizer, and control-surface skins
- VTX Meridian airfield dark asphalt, turf, and illuminated glass skyscraper facades
"""

from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont


def _save_rgb(path: Path, arr: np.ndarray) -> None:
    arr_u8 = np.clip(arr, 0, 255).astype(np.uint8)
    Image.fromarray(arr_u8, mode="RGB").save(path)


def _load_font(size: int, bold: bool = True) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    candidates = [
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
    ]
    for fp in candidates:
        if Path(fp).exists():
            return ImageFont.truetype(fp, size=size)
    return ImageFont.load_default()


def _twill_carbon_array(w: int, h: int, cell: int = 6, petrol: bool = True) -> np.ndarray:
    """Generate a high-definition 2x2 twill carbon fiber weave array (H, W, 3)."""
    y, x = np.mgrid[0:h, 0:w]
    u = (x // cell) % 4
    v = (y // cell) % 4
    twill = ((u + v) % 4 < 2).astype(np.float32)
    fx = 0.5 + 0.5 * np.sin(2.0 * np.pi * (x % cell) / cell)
    fy = 0.5 + 0.5 * np.sin(2.0 * np.pi * (y % cell) / cell)
    weave = np.where(twill > 0.5, fx, fy)

    # Diagonal micro-sheen characteristic of VTX JS-Nevaldi metallic petrol-teal carbon
    diag_sheen = 4.0 * np.sin(2.0 * np.pi * (x * 0.4 + y * 0.25) / max(w, h) * 3.0)
    if petrol:
        r = 19.0 + 14.0 * weave + diag_sheen * 0.4
        g = 43.0 + 24.0 * weave + diag_sheen * 0.9
        b = 54.0 + 28.0 * weave + diag_sheen * 1.1
    else:
        base = 20.0 + 13.0 * weave
        r, g, b = base * 0.90, base * 0.96, base * 1.12
    return np.stack([r, g, b], axis=-1).astype(np.float32)


def _brushed_titanium_array(w: int, h: int, seed: int = 42) -> np.ndarray:
    """Generate satin brushed pearl-titanium metallic skin (H, W, 3) — rich metallic, never blown-out white."""
    rng = np.random.default_rng(seed)
    streak = rng.normal(0.0, 3.2, (h, 1)).astype(np.float32)
    fine = rng.normal(0.0, 1.4, (h, w)).astype(np.float32)
    y, x = np.mgrid[0:h, 0:w]
    grad = 5.0 * np.sin(2.0 * np.pi * y / h)
    base = 188.0 + streak + fine + grad
    return np.stack([base * 0.95, base * 0.98, base * 1.03], axis=-1).astype(np.float32)


def make_carbon_weave(out_path: Path, size: int = 1024) -> None:
    """Glossy VTX JS Petrol-Teal 2x2 twill carbon composite with aerospace panel seams."""
    arr = _twill_carbon_array(size, size, cell=8, petrol=True)
    y, x = np.mgrid[0:size, 0:size]
    seam = ((x % 256 < 2) | (y % 256 < 2)).astype(np.float32)
    arr = arr * (1.0 - 0.42 * seam[:, :, None])
    _save_rgb(out_path, arr)


def make_titanium_skin(out_path: Path, size: int = 1024) -> None:
    """Brushed aerospace titanium-silver skin with recessed panel lines & rivet rows."""
    arr = _brushed_titanium_array(size, size, seed=42)
    y, x = np.mgrid[0:size, 0:size]
    seam = ((x % 256 < 2) | (y % 256 < 2)).astype(np.float32)
    arr = arr - 34.0 * seam[:, :, None]
    rivet_x = (x % 32 == 16) & ((y % 256 == 8) | (y % 256 == 248))
    rivet_y = (y % 32 == 16) & ((x % 256 == 8) | (x % 256 == 248))
    arr = np.where((rivet_x | rivet_y)[:, :, None], arr - 20.0, arr)
    _save_rgb(out_path, arr)


def make_fuselage_livery(out_path: Path, w: int = 2048, h: int = 1024) -> None:
    """UV-mapped VTX JS-Luna fuselage skin (MuJoCo maps PNG row y_px = v * H).

    UV mapping on fuselage_body.obj:
      u in [0, 1] -> x from -5.20 (tailpost) to +1.55 (firewall)
      v in [0, 1] -> angle from -pi/2 (belly keel, v=0, y=0)
                     -> 0 (PORT +Y mid-flank, v=0.25, y=0.25*H; viewer UP = +v = +y_px, viewer RIGHT = -u = -x_px)
                     -> +pi/2 (top spine, v=0.50, y=0.50*H)
                     -> pi (STARBOARD -Y mid-flank, v=0.75, y=0.75*H; viewer UP = -v = -y_px, viewer RIGHT = +u = +x_px)
                     -> 3pi/2 (belly keel, v=1.0, y=H)
    """
    arr = _twill_carbon_array(w, h, cell=6, petrol=True)

    y, x = np.mgrid[0:h, 0:w]
    v_norm = y / float(h)
    belly_mask = (v_norm < 0.13) | (v_norm > 0.87)
    arr[belly_mask] *= 0.56

    # Brushed dark-titanium upper shoulder crease bands along cabin roof
    shoulder_mask = ((v_norm > 0.40) & (v_norm < 0.44)) | ((v_norm > 0.56) & (v_norm < 0.60))
    arr[shoulder_mask] = arr[shoulder_mask] * 0.45 + np.array([98.0, 118.0, 134.0], dtype=np.float32) * 0.55

    # Aerospace bulkhead & longitudinal stringer seams
    station_seam = ((x % 160 < 2) | (y % 128 < 2)).astype(np.float32)
    arr *= 1.0 - 0.36 * station_seam[:, :, None]

    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), mode="RGB")
    draw = ImageDraw.Draw(img)

    # Dorsal racing center spine (v = 0.50 -> y = 512)
    draw.rectangle([0, 488, w, 536], fill=(15, 22, 29))
    draw.rectangle([0, 483, w, 487], fill=(238, 128, 18))
    draw.rectangle([0, 537, w, 541], fill=(238, 128, 18))

    # Both flanks: port (v=0.25, up=+y_px), starboard (v=0.75, up=-y_px)
    for side_name, y_mid, up_dir in (("port", int(0.25 * h), 1), ("stbd", int(0.75 * h), -1)):
        # Sweeping VTX Electric-Cyan contour accent line
        pts_cyan = []
        for u_px in range(110, w - 30, 24):
            t = (u_px - 110) / float(w - 140)
            y_off = int(up_dir * (-46 + 34 * np.sin(np.pi * min(1.0, t * 1.15))))
            pts_cyan.append((u_px, y_mid + y_off))
        draw.line(pts_cyan, fill=(38, 238, 234), width=5)

        pts_ti = [(px, py + up_dir * 14) for px, py in pts_cyan]
        draw.line(pts_ti, fill=(170, 194, 210), width=2)

        # Twin signature VTX JS-Nevaldi Solar-Amber diagonal slash louvers near lower forward cabin
        for sx in (1485, 1528):
            p0 = (sx, y_mid - up_dir * 64)
            p1 = (sx + 28, y_mid - up_dir * 24)
            draw.line([p0, p1], fill=(248, 130, 18), width=12)
            draw.line([p0, p1], fill=(255, 206, 108), width=4)

        # Geometric dark-carbon & amber accent parallelogram on tailcone
        t0, t1 = 420, 680
        poly = [
            (t0, y_mid - up_dir * 12),
            (t1, y_mid - up_dir * 12),
            (t1 - 45, y_mid + up_dir * 34),
            (t0 - 45, y_mid + up_dir * 34),
        ]
        draw.polygon(poly, fill=(18, 26, 34), outline=(238, 128, 18))

        # Crisp VTX / JS - LUNA wordmark badge (exact JS-Nevaldi typography & orange rule)
        badge = Image.new("RGBA", (420, 128), (0, 0, 0, 0))
        bd = ImageDraw.Draw(badge)
        f_big = _load_font(56, bold=True)
        f_sub = _load_font(28, bold=True)
        bd.text((14, 6), "VTX", font=f_big, fill=(230, 240, 248, 255))
        bd.polygon([(142, 14), (156, 14), (144, 60), (130, 60)], fill=(248, 130, 18, 255))
        bd.text((168, 18), "MERIDIAN", font=_load_font(22, bold=True), fill=(88, 232, 228, 245))
        bd.rectangle([14, 70, 340, 75], fill=(248, 130, 18, 255))
        bd.text((16, 82), "JS - LUNA", font=f_sub, fill=(218, 232, 242, 255))

        if side_name == "stbd":
            # Starboard: upright, flip horizontally to match MuJoCo u direction
            badge_s = badge.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
            img.paste(badge_s, (840, y_mid - 64), badge_s)
        else:
            # Port: flip vertically only (u already reads left-to-right from port exterior)
            badge_p = badge.transpose(Image.Transpose.FLIP_TOP_BOTTOM)
            img.paste(badge_p, (840, y_mid - 64), badge_p)

    img.save(out_path)


def make_wing_livery(out_path: Path, side: str, w: int = 2048, h: int = 1024) -> None:
    """UV-mapped VTX-E inspired brushed pearl-titanium wing skin (MuJoCo maps y_px = v * H).

    UV mapping on wing_left / wing_right:
      u in [0, 1]: right wing root->tip; left wing tip->root
      v in [0, 1]: trailing edge (v=0, y_px=0) -> leading edge (v=1, y_px=H)
    """
    arr = _brushed_titanium_array(w, h, seed=42 if side == "right" else 43)
    carbon = _twill_carbon_array(w, h, cell=6, petrol=True)

    y, x = np.mgrid[0:h, 0:w]
    # Carbon leading-edge cuff at v > 0.78 (y_px > 0.78*H)
    le_y = int(0.78 * h)
    te_y = int(0.06 * h)
    le_band = y > le_y
    arr[le_band] = carbon[le_band]

    # Subtle trailing-edge dark hinge cove liner (v < 0.06, y_px < 0.06*H)
    te_band = y < te_y
    arr[te_band] = carbon[te_band] * 0.85

    # Wing rib & spar panel grid lines
    rib_seam = ((x % 256 < 3) | (y == le_y) | (y == int(0.42 * h)) | (y == te_y)).astype(np.float32)
    arr = np.where(rib_seam[:, :, None] > 0.5, arr * 0.62, arr)

    # Micro rivets along ribs
    rivet = ((x % 256 == 10) | (x % 256 == 246)) & (y % 28 == 14) & (~le_band)
    arr = np.where(rivet[:, :, None], arr - 22.0, arr)

    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), mode="RGB")
    draw = ImageDraw.Draw(img)

    # Electric-Cyan razor pinstripe separating carbon LE cuff from pearl-titanium wing box
    draw.rectangle([0, le_y - 5, w, le_y + 4], fill=(34, 238, 234))

    def sx(s: float) -> int:
        return int((s if side == "right" else 1.0 - s) * w)

    # Bold VTX-E style diagonal Solar-Amber & dark carbon inboard band (s = 0.08..0.24)
    p_in = [
        (sx(0.08), le_y - 6),
        (sx(0.17), le_y - 6),
        (sx(0.24), te_y + 6),
        (sx(0.15), te_y + 6),
    ]
    draw.polygon(p_in, fill=(238, 126, 16))
    p_in_dark = [
        (sx(0.175), le_y - 6),
        (sx(0.205), le_y - 6),
        (sx(0.275), te_y + 6),
        (sx(0.245), te_y + 6),
    ]
    draw.polygon(p_in_dark, fill=(22, 36, 46))

    # Bold outboard structural carbon strip + Solar-Amber tip chevron (s = 0.72..0.95)
    p_out_dark = [
        (sx(0.73), le_y - 6),
        (sx(0.79), le_y - 6),
        (sx(0.74), te_y + 6),
        (sx(0.68), te_y + 6),
    ]
    draw.polygon(p_out_dark, fill=(20, 34, 44))

    p_out_amb = [
        (sx(0.84), le_y - 6),
        (sx(0.95), le_y - 6),
        (sx(0.90), te_y + 6),
        (sx(0.79), te_y + 6),
    ]
    draw.polygon(p_out_amb, fill=(238, 126, 16))

    # Walkway / no-step pad near root
    draw.rectangle(
        [min(sx(0.02), sx(0.07)), int(0.14 * h), max(sx(0.02), sx(0.07)), int(0.68 * h)],
        fill=(26, 36, 44),
        outline=(238, 126, 16),
        width=4,
    )

    # Crisp dark-graphite VTX≡ + JS-LUNA wing callsign stencil (upright when viewed from behind/above nose-up)
    stamp = Image.new("RGBA", (620, 260), (0, 0, 0, 0))
    sd = ImageDraw.Draw(stamp)
    f_call = _load_font(124, bold=True)
    f_sub = _load_font(42, bold=True)
    tw = int(sd.textlength("VTX", font=f_call))
    sd.text((28, 16), "VTX", font=f_call, fill=(24, 36, 46, 255))
    bx = 28 + tw + 16
    for bi in range(3):
        by = 38 + bi * 32
        sd.rectangle([bx, by, bx + 72, by + 16], fill=(238, 126, 16, 255) if bi == 1 else (24, 36, 46, 255))
    sub_txt = "JS - LUNA  //  09"
    sw = int(sd.textlength(sub_txt, font=f_sub))
    sd.text((310 - sw // 2, 162), sub_txt, font=f_sub, fill=(38, 56, 70, 255))

    # Rotate 180 deg so top of letters points to LE (+X) and text reads left-to-right from above!
    stamp_up = stamp.transpose(Image.Transpose.ROTATE_180)
    cx = sx(0.47)
    cy = int(0.44 * h)
    img.paste(stamp_up, (cx - 310, cy - 130), stamp_up)

    img.save(out_path)


def make_hstab_livery(out_path: Path, w: int = 1024, h: int = 512) -> None:
    """UV-mapped VTX horizontal stabilizer skin (LE cuff at y_px > 0.76*H)."""
    arr = _brushed_titanium_array(w, h, seed=55)
    carbon = _twill_carbon_array(w, h, cell=5, petrol=True)
    y, x = np.mgrid[0:h, 0:w]
    le_y = int(0.76 * h)
    le_band = y > le_y
    arr[le_band] = carbon[le_band]
    seam = ((x % 128 < 2) | (y == le_y) | (y == int(0.38 * h))).astype(np.float32)
    arr = np.where(seam[:, :, None] > 0.5, arr * 0.65, arr)

    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), mode="RGB")
    draw = ImageDraw.Draw(img)
    draw.rectangle([0, le_y - 4, w, le_y + 3], fill=(34, 238, 234))
    for x0, x1 in ((28, 128), (w - 128, w - 28)):
        draw.rectangle([x0, 10, x1, le_y - 5], fill=(238, 126, 16))
    for x0, x1 in ((138, 174), (w - 174, w - 138)):
        draw.rectangle([x0, 10, x1, le_y - 5], fill=(20, 34, 44))
    img.save(out_path)


def make_vstab_livery(out_path: Path, size: int = 1024) -> None:
    """UV-mapped VTX vertical stabilizer fin: petrol-teal carbon, brushed silver/amber V-chevron & cyan crown."""
    arr = _twill_carbon_array(size, size, cell=6, petrol=True)
    y, x = np.mgrid[0:size, 0:size]
    seam = ((x % 170 < 2) | (y % 170 < 2)).astype(np.float32)
    arr *= 1.0 - 0.35 * seam[:, :, None]
    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), mode="RGB")
    draw = ImageDraw.Draw(img)

    # Top crown Solar-Amber cap (u near 1 -> tip)
    draw.rectangle([int(0.86 * size), 0, size, size], fill=(238, 126, 16))
    draw.rectangle([int(0.83 * size), 0, int(0.855 * size), size], fill=(34, 238, 234))

    # Swept VTX metallic chevron across mid-fin
    draw.polygon([(260, 180), (420, 180), (620, 512), (420, 844), (260, 844), (460, 512)], fill=(202, 216, 228))
    draw.polygon([(350, 260), (420, 260), (570, 512), (420, 764), (350, 764), (500, 512)], fill=(238, 126, 16))
    img.save(out_path)


def make_control_surfaces(out_amber: Path, out_carbon: Path, size: int = 512) -> None:
    """Metallic VTX Solar-Amber control surface skin (LE at v=1 -> y=H) & carbon/amber flap skin (TE at v=0 -> y=0)."""
    rng = np.random.default_rng(77)
    y, x = np.mgrid[0:size, 0:size]
    streak = rng.normal(0.0, 2.5, (size, 1)).astype(np.float32) + rng.normal(0.0, 1.0, (size, size)).astype(np.float32)
    # Rich anodized VTX Solar-Amber metallic finish with dark carbon hinge edge at LE (y > size - 56)
    r = 235.0 + streak
    g = 122.0 + streak * 0.7
    b = 18.0 + streak * 0.3
    amb = np.stack([r, g, b], axis=-1)
    seam = ((x % 96 < 2) | (y % 128 < 2)).astype(np.float32)
    amb *= 1.0 - 0.25 * seam[:, :, None]
    amb[y > size - 52] = np.array([20.0, 36.0, 46.0], dtype=np.float32)
    amb[(y > size - 60) & (y <= size - 52)] = np.array([34.0, 238.0, 234.0], dtype=np.float32)
    _save_rgb(out_amber, amb)

    # Flaps: petrol-teal carbon weave with crisp Solar-Amber trailing edge bar at TE (y < 68)
    carb = _twill_carbon_array(size, size, cell=5, petrol=True)
    carb *= 1.0 - 0.30 * seam[:, :, None]
    carb[y < 68] = np.array([238.0, 124.0, 16.0], dtype=np.float32)
    carb[(y >= 68) & (y < 76)] = np.array([34.0, 238.0, 234.0], dtype=np.float32)
    _save_rgb(out_carbon, carb)


def make_asphalt_runway(out_path: Path, size: int = 1024) -> None:
    """Weathered dark runway asphalt with aggregate grain & subtle centerline tire streaks."""
    rng = np.random.default_rng(7)
    y, x = np.mgrid[0:size, 0:size]
    noise = rng.normal(0.0, 6.0, (size, size)).astype(np.float32)
    base = 38.0 + noise
    dist_c = np.abs(y - size * 0.5) / (size * 0.14)
    rubber = np.exp(-(dist_c**2)) * 9.0
    base = base - rubber
    rgb = np.stack([base * 0.96, base * 1.00, base * 1.08], axis=-1)
    _save_rgb(out_path, rgb)


def make_airfield_turf(out_path: Path, size: int = 1024) -> None:
    """Organic multi-octave airfield terrain with rich VTX Meridian twilight sage/olive variation."""
    rng = np.random.default_rng(19)
    y, x = np.mgrid[0:size, 0:size]
    low = (
        np.sin(2.0 * np.pi * x / size * 3.0) * np.cos(2.0 * np.pi * y / size * 3.0) * 7.0
        + np.sin(2.0 * np.pi * (x + y) / size * 5.0) * 4.5
    )
    fine = rng.normal(0.0, 4.8, (size, size)).astype(np.float32)
    r = 46.0 + low * 0.7 + fine * 0.6
    g = 72.0 + low * 1.0 + fine * 0.9
    b = 42.0 + low * 0.5 + fine * 0.5
    rgb = np.stack([r, g, b], axis=-1)
    _save_rgb(out_path, rgb)


def make_tower_facade(out_path: Path, size: int = 1024) -> None:
    """Dark reflective glass skyscraper curtain-wall grid with lit amber & cyan VTX Meridian windows."""
    rng = np.random.default_rng(101)
    y, x = np.mgrid[0:size, 0:size]
    cw, rh = size // 16, size // 32
    mullion = ((x % cw < 4) | (y % rh < 4)).astype(np.float32)

    col_id = x // cw
    row_id = y // rh
    lit_prob = rng.random((32, 16))
    is_amber = (lit_prob > 0.76) & (lit_prob <= 0.89)
    is_cyan = lit_prob > 0.89

    amb_mask = is_amber[row_id, col_id] & (mullion == 0)
    cyn_mask = is_cyan[row_id, col_id] & (mullion == 0)

    r = np.full((size, size), 16.0, dtype=np.float32)
    g = np.full((size, size), 23.0, dtype=np.float32)
    b = np.full((size, size), 34.0, dtype=np.float32)

    r = np.where(amb_mask, 240.0, r)
    g = np.where(amb_mask, 168.0, g)
    b = np.where(amb_mask, 62.0, b)

    r = np.where(cyn_mask, 78.0, r)
    g = np.where(cyn_mask, 224.0, g)
    b = np.where(cyn_mask, 220.0, b)

    r = np.where(mullion > 0.5, 9.0, r)
    g = np.where(mullion > 0.5, 13.0, g)
    b = np.where(mullion > 0.5, 20.0, b)

    _save_rgb(out_path, np.stack([r, g, b], axis=-1))


def main() -> None:
    repo_root = Path(__file__).resolve().parent.parent.parent
    tex_dir = repo_root / "assets" / "luna" / "textures"
    tex_dir.mkdir(parents=True, exist_ok=True)

    make_carbon_weave(tex_dir / "vtx_carbon_weave.png")
    make_titanium_skin(tex_dir / "vtx_titanium_skin.png")
    make_fuselage_livery(tex_dir / "vtx_luna_fuselage.png")
    make_wing_livery(tex_dir / "vtx_luna_wing_l.png", side="left")
    make_wing_livery(tex_dir / "vtx_luna_wing_r.png", side="right")
    make_hstab_livery(tex_dir / "vtx_luna_hstab.png")
    make_vstab_livery(tex_dir / "vtx_luna_vstab.png")
    make_control_surfaces(tex_dir / "vtx_control_amber.png", tex_dir / "vtx_control_carbon.png")
    make_asphalt_runway(tex_dir / "vtx_asphalt_runway.png")
    make_airfield_turf(tex_dir / "vtx_airfield_turf.png")
    make_tower_facade(tex_dir / "vtx_tower_facade.png")
    print(f"Generated 12 high-resolution VTX JS PBR & livery textures in {tex_dir}")


if __name__ == "__main__":
    main()
