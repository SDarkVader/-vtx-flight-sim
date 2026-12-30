"""Stateful Live Manual Flight Session & VTX Native Flight HUD Video Recorder.

Pure MuJoCo 400 Hz physics (ZERO scripted flight, ZERO scripted external forces).
Layout matches VTX Native Flight:
- Top bar (y=0..38): VTX brand, aircraft/time/camera status, Manual Operator badge
- Left Control Sidebar (x=0..248, y=38..686): Manual flight control sliders,
  achieved MuJoCo joint degrees, live 2D Yoke Pitch/Roll crosshair, flight state
- Top-right PiP (x=996..1268, y=48..236): Luna belly view with clean 10px margin
- Single Avionics Screen (NEVER duplicated):
  * In cockpit/avionics views: unobstructed 3D unified glass-cockpit screen ONLY
  * In external views: ONE compact bottom-center VTX PFD (368x96)
- Bottom telemetry footer bar (y=686..720): Clearance, V/S, GS, RPM, AoA, G-Load
"""
from __future__ import annotations

import argparse
from concurrent.futures import ProcessPoolExecutor
import json
import math
import subprocess
from pathlib import Path
import numpy as np
import mujoco
from PIL import Image, ImageDraw, ImageFont

REPO_ROOT = Path(__file__).resolve().parents[2]
MODEL_PATH = REPO_ROOT / "models" / "vtx_js_luna.xml"
WIDTH, HEIGHT = 1280, 720
PIP_W, PIP_H = 264, 146
SIDEBAR_W = 248
FPS = 30


def _load_font(size: int, mono: bool = False, bold: bool = True) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    candidates = (
        [
            "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
            "/usr/share/fonts/truetype/liberation/LiberationMono-Bold.ttf",
        ]
        if mono
        else [
            "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
            "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
        ]
    )
    for fp in candidates:
        if Path(fp).exists():
            return ImageFont.truetype(fp, size=size)
    return ImageFont.load_default()


FONT_BRAND = _load_font(22, mono=False, bold=True)
FONT_SLATE_TITLE = _load_font(30, mono=False, bold=True)
FONT_SLATE_SUB = _load_font(16, mono=False, bold=False)
FONT_UI = _load_font(14, mono=False, bold=True)
FONT_SMALL = _load_font(11, mono=True, bold=True)
FONT_TINY = _load_font(10, mono=True, bold=True)
FONT_BIG = _load_font(30, mono=True, bold=True)
FONT_UNIT = _load_font(14, mono=False, bold=False)
FONT_MED = _load_font(13, mono=True, bold=True)
FONT_FOOTER_LBL = _load_font(11, mono=False, bold=False)


def _quat_to_rotmat(qw: float, qx: float, qy: float, qz: float) -> np.ndarray:
    return np.array(
        [
            [1 - 2 * (qy * qy + qz * qz), 2 * (qx * qy - qz * qw), 2 * (qx * qz + qy * qw)],
            [2 * (qx * qy + qz * qw), 1 - 2 * (qx * qx + qz * qz), 2 * (qy * qz - qx * qw)],
            [2 * (qx * qz - qy * qw), 2 * (qy * qz + qx * qw), 1 - 2 * (qx * qx + qy * qy)],
        ],
        dtype=float,
    )


def _quat_to_euler(qw: float, qx: float, qy: float, qz: float) -> tuple[float, float, float]:
    sinr_cosp = 2.0 * (qw * qx + qy * qz)
    cosr_cosp = 1.0 - 2.0 * (qx * qx + qy * qy)
    roll = math.atan2(sinr_cosp, cosr_cosp)

    sinp = 2.0 * (qw * qy - qz * qx)
    pitch_mj = math.copysign(math.pi / 2.0, sinp) if abs(sinp) >= 1.0 else math.asin(sinp)
    pitch_nose_up = -pitch_mj

    siny_cosp = 2.0 * (qw * qz + qx * qy)
    cosy_cosp = 1.0 - 2.0 * (qy * qy + qz * qz)
    yaw_ccw = math.atan2(siny_cosp, cosy_cosp)
    return roll, pitch_nose_up, yaw_ccw


def _draw_slider(
    draw: ImageDraw.ImageDraw,
    x: int,
    y: int,
    w: int,
    label: str,
    val_norm: float,
    right_text: str,
    bipolar: bool = True,
    accent: tuple[int, int, int, int] = (102, 232, 218, 245),
) -> None:
    draw.text((x, y), label, font=FONT_TINY, fill=(195, 212, 232, 255))
    tw = draw.textlength(right_text, font=FONT_TINY)
    draw.text((x + w - tw, y), right_text, font=FONT_TINY, fill=(245, 194, 66, 255))
    bar_y = y + 14
    draw.rounded_rectangle([x, bar_y, x + w, bar_y + 7], radius=2, fill=(16, 24, 38, 230), outline=(54, 74, 102, 195))
    if bipolar:
        mid = x + w // 2
        draw.line([mid, bar_y - 1, mid, bar_y + 8], fill=(120, 145, 175, 175), width=1)
        pos = int(mid + max(-1.0, min(1.0, val_norm)) * (w * 0.48))
        draw.rectangle([min(mid, pos), bar_y + 1, max(mid, pos) + 2, bar_y + 6], fill=accent)
        draw.ellipse([pos - 4, bar_y - 1, pos + 4, bar_y + 8], fill=(245, 250, 255, 255), outline=(10, 16, 28, 255))
    else:
        pos = int(x + max(0.0, min(1.0, val_norm)) * w)
        draw.rectangle([x + 1, bar_y + 1, max(x + 2, pos), bar_y + 6], fill=accent)
        draw.ellipse([pos - 4, bar_y - 1, pos + 4, bar_y + 8], fill=(255, 244, 220, 255), outline=(10, 16, 28, 255))


def _render_artificial_horizon(size: int, roll_rad: float, pitch_up_rad: float) -> Image.Image:
    big = size * 2
    canvas = Image.new("RGBA", (big, big), (30, 112, 198, 255))
    d = ImageDraw.Draw(canvas, "RGBA")
    cx, cy = big // 2, big // 2
    px_per_deg = 1.6
    pitch_px = int(math.degrees(pitch_up_rad) * px_per_deg)
    horizon_y = max(0, min(big, cy + pitch_px))
    d.rectangle([0, horizon_y, big, big], fill=(138, 84, 38, 255))
    d.line([0, horizon_y, big, horizon_y], fill=(245, 250, 255, 255), width=2)
    for deg in (-20, -10, 10, 20):
        ry = cy + pitch_px - int(deg * px_per_deg)
        d.line([cx - 14, ry, cx + 14, ry], fill=(235, 245, 255, 220), width=1)
    rotated = canvas.rotate(math.degrees(roll_rad), resample=Image.Resampling.BILINEAR)
    crop_off = (big - size) // 2
    out = rotated.crop((crop_off, crop_off, crop_off + size, crop_off + size))
    od = ImageDraw.Draw(out, "RGBA")
    m = size // 2
    od.line([m - 18, m, m - 5, m], fill=(212, 246, 106, 255), width=2)
    od.line([m + 5, m, m + 18, m], fill=(212, 246, 106, 255), width=2)
    od.polygon([(m, m - 2), (m - 4, m + 4), (m + 4, m + 4)], fill=(212, 246, 106, 255))
    od.rectangle([0, 0, size - 1, size - 1], outline=(90, 150, 210, 210), width=1)
    return out


def _flight_phase_badge(state_info: dict, ctrl_info: dict) -> tuple[str, tuple[int, int, int, int]]:
    t = state_info["time_s"]
    clr = state_info["clearance_m"]
    vs = state_info["vz_mps"]
    flaps_deg = max(0.0, -math.degrees(state_info["jnt_flap_l_rad"]))
    if abs(math.degrees(state_info["roll_rad"])) > 95.0:
        return "ROLLOVER", (145, 28, 26, 238)
    if clr < 0.35:
        if state_info["ias_mps"] < 1.0 and state_info["time_s"] > 5.0:
            return "FULL STOP · PASS", (24, 96, 62, 238)
        if (ctrl_info.get("brake_l", 0.0) > 0.05 or ctrl_info.get("brake_r", 0.0) > 0.05) and state_info["time_s"] > 5.0:
            return "ROLLOUT / BRAKING", (158, 92, 20, 238)
        if ctrl_info["throttle"] > 0.5:
            return "TAKEOFF ROLL", (28, 42, 62, 232)
        if state_info["time_s"] > 5.0 and state_info["ias_mps"] >= 1.0:
            return "TOUCHDOWN", (160, 88, 18, 238)
        return "PRE-FLIGHT", (28, 42, 62, 232)
    if flaps_deg > 18.0 and vs < -0.5:
        return "FINAL / FLARE", (160, 88, 18, 235)
    if flaps_deg > 12.0:
        return f"APPROACH FLAPS {flaps_deg:.0f}°", (38, 76, 98, 235)
    if vs > 1.8:
        return "CLIMB", (24, 68, 56, 235)
    return "CRUISE / MANEUVER", (28, 46, 68, 235)


def _draw_vtx_hud(
    img: Image.Image,
    belly_img: Image.Image,
    state_info: dict,
    ctrl_info: dict,
    cam_label: str,
) -> Image.Image:
    base = img.convert("RGBA")
    draw = ImageDraw.Draw(base, "RGBA")
    hdg_deg = (90.0 - math.degrees(state_info["yaw_rad"])) % 360.0
    t_s = state_info["time_s"]

    # 1. Signature VTX Cinema slanted top-left header pill (matching VTX Airbrake reference film)
    phase_lbl, phase_fill = _flight_phase_badge(state_info, ctrl_info)
    draw.polygon([(0, 0), (344, 0), (322, 42), (0, 42)], fill=(9, 14, 24, 238))
    draw.line([(0, 42), (322, 42), (344, 0)], fill=(120, 145, 175, 210), width=1)
    draw.text((18, 8), "VTX", font=FONT_BRAND, fill=(230, 238, 248, 255))
    draw.line([(18, 33), (64, 33)], fill=(245, 184, 54, 240), width=2)
    draw.text((80, 13), "MERIDIAN  /  MANUAL", font=FONT_UI, fill=(235, 242, 252, 255))

    pw = int(draw.textlength(phase_lbl, font=FONT_UI)) + 34
    x0, x1 = 344, 344 + pw
    draw.polygon([(x0, 0), (x1, 0), (x1 - 22, 42), (x0 - 22, 42)], fill=phase_fill)
    draw.line([(x0 - 22, 42), (x1 - 22, 42), (x1, 0)], fill=(220, 232, 245, 210), width=1)
    draw.text((x0 - 4, 13), phase_lbl, font=FONT_UI, fill=(248, 252, 255, 255))

    draw.text((x1 + 14, 14), f"T+{t_s:05.2f}s  ·  400 Hz MUJOCO", font=FONT_SMALL, fill=(195, 222, 245, 230))

    # 2. VTX Left Control Sidebar (x = 0..240, y = 48..624) — ALL 10 independent moving surfaces + live yoke/attitude
    sb_w = 240
    sb_top, sb_bot = 48, HEIGHT - 94
    draw.rectangle([0, sb_top, sb_w, sb_bot], fill=(9, 15, 26, 216))
    draw.line([(sb_w, sb_top), (sb_w, sb_bot)], fill=(60, 86, 118, 210), width=1)
    draw.line([(0, sb_top), (sb_w, sb_top)], fill=(245, 184, 54, 220), width=2)

    draw.text((10, sb_top + 7), "ALL SURFACES (10-CH)", font=FONT_TINY, fill=(245, 194, 66, 255))
    draw.text((sb_w - 58, sb_top + 7), f"{cam_label[:7].upper()}", font=FONT_TINY, fill=(102, 232, 218, 255))

    elev_deg = math.degrees(state_info["jnt_elev_rad"])
    ail_l_deg = -math.degrees(state_info["jnt_ail_l_rad"])
    ail_r_deg = -math.degrees(state_info.get("jnt_ail_r_rad", -state_info["jnt_ail_l_rad"]))
    rud_deg = math.degrees(state_info["jnt_rud_rad"])
    flap_l_deg = max(0.0, -math.degrees(state_info["jnt_flap_l_rad"]))
    flap_r_deg = max(0.0, -math.degrees(state_info.get("jnt_flap_r_rad", state_info["jnt_flap_l_rad"])))
    steer_deg = math.degrees(state_info.get("jnt_steer_rad", 0.0))
    brk_l = ctrl_info.get("brake_l", 0.0)
    brk_r = ctrl_info.get("brake_r", 0.0)
    ail_avg = 0.5 * (ctrl_info.get("aileron_l", ctrl_info["aileron"]) - ctrl_info.get("aileron_r", -ctrl_info["aileron"]))
    flap_avg = 0.5 * (ctrl_info.get("flap_l", ctrl_info["flaps"]) + ctrl_info.get("flap_r", ctrl_info["flaps"]))

    sw = sb_w - 20
    y_sl = sb_top + 24
    _draw_slider(draw, 10, y_sl, sw, "ELEV [W/S]", ctrl_info["elevator"] / 0.4363, f"{elev_deg:+5.1f}°", True)
    y_sl += 29
    _draw_slider(draw, 10, y_sl, sw, "AIL L/R [A/D·Q/E]", -ail_avg / 0.384, f"L{ail_l_deg:+4.1f}° R{ail_r_deg:+4.1f}°", True)
    y_sl += 29
    _draw_slider(draw, 10, y_sl, sw, "RUDDER [Z/C]", ctrl_info["rudder"] / 0.4363, f"{rud_deg:+5.1f}°", True)
    y_sl += 29
    _draw_slider(draw, 10, y_sl, sw, "FLAP L/R [F/V·3-6]", max(0.0, -flap_avg / 0.5236), f"L{flap_l_deg:3.0f}° R{flap_r_deg:3.0f}°", False, (212, 246, 106, 245))
    y_sl += 29
    _draw_slider(draw, 10, y_sl, sw, "NOSE STEER [J/L]", ctrl_info.get("nose_steer", 0.0) / 0.4363, f"{steer_deg:+5.1f}°", True, (96, 198, 255, 245))
    y_sl += 29
    _draw_slider(draw, 10, y_sl, sw, "THROTTLE [⇧/Ctl]", ctrl_info["throttle"], f"{int(round(ctrl_info['throttle']*100)):3d}%", False, (245, 184, 54, 245))
    y_sl += 29
    _draw_slider(draw, 10, y_sl, sw, "BRAKE L/R [B·,/.]", 0.5 * (brk_l + brk_r), f"L{int(round(brk_l*100)):2d}% R{int(round(brk_r*100)):2d}%", False, (248, 96, 78, 245))

    y_div = y_sl + 28
    draw.line([(10, y_div), (sb_w - 10, y_div)], fill=(44, 64, 90, 190), width=1)
    draw.text((10, y_div + 5), "YOKE STICK", font=FONT_TINY, fill=(102, 232, 218, 255))
    if cam_label not in ("cockpit", "avionics"):
        draw.text((126, y_div + 5), "ATTITUDE", font=FONT_TINY, fill=(102, 232, 218, 255))

    # Compact 2D Yoke Crosshair (92x92)
    yx, yy, ys = 10, y_div + 20, 92
    draw.rounded_rectangle([yx, yy, yx + ys, yy + ys], radius=3, fill=(14, 22, 36, 235), outline=(82, 130, 188, 210))
    draw.line([yx + ys // 2, yy + 4, yx + ys // 2, yy + ys - 4], fill=(60, 86, 120, 170), width=1)
    draw.line([yx + 4, yy + ys // 2, yx + ys - 4, yy + ys // 2], fill=(60, 86, 120, 170), width=1)
    dot_x = int(yx + ys / 2 + max(-1.0, min(1.0, -ail_avg / 0.384)) * (ys * 0.42))
    dot_y = int(yy + ys / 2 + max(-1.0, min(1.0, ctrl_info["elevator"] / 0.4363)) * (ys * 0.42))
    draw.line([yx + ys // 2, yy + ys // 2, dot_x, dot_y], fill=(245, 184, 54, 210), width=2)
    draw.ellipse([dot_x - 5, dot_y - 5, dot_x + 5, dot_y + 5], fill=(245, 184, 54, 255), outline=(255, 255, 255, 255), width=2)

    if cam_label not in ("cockpit", "avionics"):
        ah = _render_artificial_horizon(92, state_info["roll_rad"], state_info["pitch_rad"])
        base.paste(ah, (126, yy), ah)
    else:
        draw.text((126, yy + 10), "3D GLASS", font=FONT_TINY, fill=(102, 232, 218, 255))
        draw.text((126, yy + 26), "AVIONICS", font=FONT_TINY, fill=(102, 232, 218, 255))
        draw.text((126, yy + 46), "SINGLE", font=FONT_TINY, fill=(185, 205, 228, 255))
        draw.text((126, yy + 62), "DISPLAY", font=FONT_TINY, fill=(185, 205, 228, 255))

    # Crisp numeric flight-dynamics block in lower left bar
    draw.line([(10, yy + ys + 8), (sb_w - 10, yy + ys + 8)], fill=(44, 64, 90, 190), width=1)
    y_info = yy + ys + 15
    wow_lbl = "ON GEAR" if state_info["clearance_m"] < 0.35 else "AIRBORNE"
    for k, v in (
        ("HDG / BANK", f"{hdg_deg:05.1f}° · {math.degrees(state_info['roll_rad']):+4.1f}°"),
        ("AOA / SLIP", f"{state_info['aoa_deg']:+4.1f}° / {state_info['beta_deg']:+4.1f}°"),
        ("G-LOAD / KT", f"{state_info['g_load']:4.2f}G · {state_info['ias_mps']*1.94384:4.1f}kt"),
        ("RWY OFFSET", f"{state_info['y_m']:+5.1f} m"),
        ("WEIGHT/WHL", wow_lbl),
    ):
        draw.text((10, y_info), k, font=FONT_TINY, fill=(148, 176, 208, 255))
        vw = draw.textlength(v, font=FONT_TINY)
        col = (212, 246, 106, 255) if k == "WEIGHT/WHL" else (238, 246, 255, 255)
        draw.text((sb_w - 10 - vw, y_info), v, font=FONT_TINY, fill=col)
        y_info += 20

    # 3. Compact Top-Right Belly PiP (clean 12px margin from top & right edges, ZERO overlap)
    pip_w_s, pip_h_s = 224, 124
    px, py = WIDTH - pip_w_s - 14, 12
    belly_small = belly_img.resize((pip_w_s, pip_h_s), Image.Resampling.BILINEAR).convert("RGBA")
    draw.rectangle([px - 2, py, px + pip_w_s + 2, py + 18 + pip_h_s + 18], fill=(9, 15, 26, 224), outline=(72, 118, 172, 210))
    draw.text((px + 6, py + 3), "LUNA BELLY CAM", font=FONT_TINY, fill=(215, 232, 248, 255))
    base.paste(belly_small, (px, py + 18))
    bcx, bcy = px + pip_w_s // 2, py + 18 + pip_h_s // 2
    draw.line([bcx - 7, bcy, bcx + 7, bcy], fill=(212, 246, 106, 220), width=1)
    draw.line([bcx, bcy - 7, bcx, bcy + 7], fill=(212, 246, 106, 220), width=1)
    draw.text((px + 6, py + 18 + pip_h_s + 3), f"ALT {state_info['clearance_m']:5.1f}m · VS {state_info['vz_mps']:+4.1f}m/s", font=FONT_TINY, fill=(102, 232, 218, 255))

    # 4. Opening VTX Cinema Title Slate during the wide-open chase takeoff shot (never overlapping cockpit avionics!)
    if 1.55 <= t_s <= 4.20 and cam_label not in ("cockpit", "avionics"):
        tx0, ty0, tx1, ty1 = sb_w + 18, HEIGHT - 178, sb_w + 438, HEIGHT - 104
        draw.polygon([(tx0, ty0), (tx1, ty0), (tx1 - 24, ty1), (tx0, ty1)], fill=(9, 15, 26, 238))
        draw.line([(tx0, ty1), (tx1 - 24, ty1), (tx1, ty0)], fill=(245, 184, 54, 245), width=2)
        draw.text((tx0 + 18, ty0 + 8), "/ VTX JS - LUNA", font=FONT_SLATE_TITLE, fill=(245, 190, 56, 255))
        draw.text((tx0 + 22, ty0 + 46), "Meridian  /  Runway 09  ·  Live Manual Flight", font=FONT_SLATE_SUB, fill=(236, 242, 250, 255))

    # 5. Signature Broadcast VTX Bottom Telemetry Strip (y = HEIGHT-92 .. HEIGHT, matching ref_f2/f3.png!)
    bar_top = HEIGHT - 90
    draw.rectangle([0, bar_top, WIDTH, HEIGHT], fill=(8, 13, 24, 238))
    draw.line([(0, bar_top), (WIDTH, bar_top)], fill=(86, 118, 156, 210), width=1)

    flap_down_deg = 0.5 * (flap_l_deg + flap_r_deg)
    cols = [
        ("AIRSPEED", f"{state_info['ias_mps']:5.1f}", "m/s", (245, 248, 255, 255)),
        ("VERT SPEED", f"{state_info['vz_mps']:+5.2f}", "m/s", (245, 248, 255, 255)),
        ("RADAR ALT", f"{state_info['clearance_m']:5.2f}", "m", (245, 248, 255, 255)),
        ("PITCH", f"{math.degrees(state_info['pitch_rad']):+5.1f}°", "", (102, 232, 218, 255)),
        ("FLAPS", f"{flap_down_deg:4.1f}°", "", (245, 248, 255, 255)),
        ("PROP RPM", f"{int(state_info['prop_rpm']):4d}", "rpm", (245, 248, 255, 255)),
    ]
    col_w = WIDTH // len(cols)
    for i, (lbl, val, unit, vcol) in enumerate(cols):
        cx = i * col_w + 26
        if i > 0:
            draw.line([(i * col_w, bar_top + 18), (i * col_w, HEIGHT - 16)], fill=(52, 70, 96, 180), width=1)
        draw.text((cx, bar_top + 12), lbl, font=FONT_FOOTER_LBL, fill=(165, 185, 210, 255))
        draw.text((cx, bar_top + 34), val, font=FONT_BIG, fill=vcol)
        if unit:
            vw = draw.textlength(val, font=FONT_BIG)
            draw.text((cx + vw + 6, bar_top + 48), unit, font=FONT_UNIT, fill=(195, 210, 228, 255))

    return base.convert("RGB")


NOSE_FADE_GEOMS = (
    "vis_cowling_main",
    "vis_cowling_antiglare",
    "vis_vtx_nose_chevron",
    "vis_cowling_intake",
    "vis_cowling_amber_leds",
    "vis_wing_root_fairing",
)


def _render_single_frame_data(
    model: mujoco.MjModel,
    data: mujoco.MjData,
    renderer: mujoco.Renderer,
    belly_renderer: mujoco.Renderer,
    scene_opt: mujoco.MjvOption,
    airframe_bid: int,
    cam_label: str,
    state_info: dict,
    live_ctrl: dict,
    tower_pos: np.ndarray,
) -> Image.Image:
    saved_nose: list[tuple[int, int, np.ndarray]] = []
    if cam_label == "cockpit":
        for gname in NOSE_FADE_GEOMS:
            gid = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_GEOM, gname)
            if gid >= 0:
                saved_nose.append((gid, int(model.geom_matid[gid]), model.geom_rgba[gid].copy()))
                model.geom_matid[gid] = -1
                model.geom_rgba[gid] = [0.12, 0.16, 0.24, 0.22]
        renderer.update_scene(data, camera="cockpit_pilot", scene_option=scene_opt)
        img = Image.fromarray(renderer.render())
        for gid, matid, rgba in saved_nose:
            model.geom_matid[gid] = matid
            model.geom_rgba[gid] = rgba
    elif cam_label == "avionics":
        renderer.update_scene(data, camera="cockpit_avionics", scene_option=scene_opt)
        img = Image.fromarray(renderer.render())
    else:
        cam = mujoco.MjvCamera()
        yaw_deg = math.degrees(state_info["yaw_rad"])
        if cam_label == "chase":
            cam.type = mujoco.mjtCamera.mjCAMERA_TRACKING
            cam.trackbodyid = airframe_bid
            cam.distance = 12.8
            cam.azimuth = (yaw_deg + 18.0) % 360.0
            cam.elevation = -12.0
        elif cam_label == "chase_close":
            cam.type = mujoco.mjtCamera.mjCAMERA_TRACKING
            cam.trackbodyid = airframe_bid
            cam.distance = 9.5
            cam.azimuth = (yaw_deg + 34.0) % 360.0
            cam.elevation = -10.0
        elif cam_label == "front_hero":
            cam.type = mujoco.mjtCamera.mjCAMERA_TRACKING
            cam.trackbodyid = airframe_bid
            cam.distance = 10.5
            cam.azimuth = (yaw_deg + 150.0) % 360.0
            cam.elevation = -11.0
        elif cam_label == "wing":
            cam.type = mujoco.mjtCamera.mjCAMERA_TRACKING
            cam.trackbodyid = airframe_bid
            cam.distance = 8.2
            cam.azimuth = (yaw_deg - 62.0) % 360.0
            cam.elevation = -9.0
        else:
            cam.type = mujoco.mjtCamera.mjCAMERA_FREE
            rel = data.qpos[:3] - tower_pos
            cam.lookat[:] = data.qpos[:3]
            cam.distance = float(max(12.0, np.linalg.norm(rel)))
            cam.azimuth = float(math.degrees(math.atan2(-rel[1], -rel[0])))
            cam.elevation = float(math.degrees(math.atan2(rel[2], max(1.0, math.hypot(rel[0], rel[1])))))
        renderer.update_scene(data, camera=cam, scene_option=scene_opt)
        img = Image.fromarray(renderer.render())

    belly_renderer.update_scene(data, camera="belly_cam", scene_option=scene_opt)
    belly_img = Image.fromarray(belly_renderer.render())
    return _draw_vtx_hud(img, belly_img, state_info, live_ctrl, cam_label)


def _render_chunk_worker(args_tuple: tuple) -> int:
    frames_dir_str, records = args_tuple
    frames_dir = Path(frames_dir_str)
    model = mujoco.MjModel.from_xml_path(str(MODEL_PATH))
    model.vis.quality.offsamples = 2
    model.vis.quality.shadowsize = 1024
    data = mujoco.MjData(model)
    renderer = mujoco.Renderer(model, height=HEIGHT, width=WIDTH)
    belly_renderer = mujoco.Renderer(model, height=PIP_H, width=PIP_W)
    scene_opt = mujoco.MjvOption()
    scene_opt.geomgroup[3] = 0
    airframe_bid = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_BODY, "luna_airframe")

    count = 0
    for rec in records:
        data.qpos[:] = rec["qpos"]
        data.qvel[:] = rec["qvel"]
        data.ctrl[:] = rec["ctrl"]
        mujoco.mj_forward(model, data)
        img = _render_single_frame_data(
            model, data, renderer, belly_renderer, scene_opt, airframe_bid,
            rec["camera"], rec["state_info"], rec["live_ctrl"], np.array(rec["tower_pos"]),
        )
        img.save(frames_dir / f"frame_{rec['frame_idx']:06d}.png")
        count += 1
    return count


def cmd_init(out_dir: Path, start_x: float = -150.0) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "frames").mkdir(exist_ok=True)
    model = mujoco.MjModel.from_xml_path(str(MODEL_PATH))
    data = mujoco.MjData(model)
    mujoco.mj_resetData(model, data)
    data.qpos[0] = float(start_x)
    for _ in range(int(0.6 / model.opt.timestep)):
        mujoco.mj_step(model, data)

    np.savez(
        out_dir / "state.npz",
        qpos=data.qpos,
        qvel=data.qvel,
        act=data.act,
        ctrl=data.ctrl,
        time=np.array([0.0]),
        frame_idx=np.array([0]),
    )
    (out_dir / "telemetry.jsonl").write_text("", encoding="utf-8")
    (out_dir / "pilot_commands.jsonl").write_text("", encoding="utf-8")
    print(f"Initialized live manual session at {out_dir} | x={data.qpos[0]:.1f} m | z={data.qpos[2]:.3f} m | ready on RWY 09")


ACT_NAMES = (
    "aileron_l_act", "aileron_r_act", "flap_l_act", "flap_r_act",
    "elevator_act", "rudder_act", "nose_steer_act", "prop_act",
    "throttle_lever_act", "brake_l_act", "brake_r_act",
)
JNT_NAMES = (
    "aileron_l", "aileron_r", "elevator", "rudder",
    "flap_l", "flap_r", "nose_steer", "propeller", "main_wheel_l", "main_wheel_r",
)


def _apply_step_controls(
    data: mujoco.MjData,
    start_ctrl: np.ndarray,
    goal_vec: np.ndarray,
    alpha: float,
    act_ids: dict[str, int],
    wheel_dofs: tuple[int, int],
    brake_l: float,
    brake_r: float,
) -> None:
    """Apply smooth control ramp and physical wheel-omega-gated disc brake torque."""
    data.ctrl[:] = (1.0 - alpha) * start_ctrl + alpha * goal_vec
    wl_dof, wr_dof = wheel_dofs
    if act_ids["brake_l_act"] >= 0:
        wl_omega = float(data.qvel[wl_dof])
        data.ctrl[act_ids["brake_l_act"]] = -brake_l * 220.0 * min(1.0, max(0.0, wl_omega / 2.0)) if wl_omega > 0.1 else 0.0
    if act_ids["brake_r_act"] >= 0:
        wr_omega = float(data.qvel[wr_dof])
        data.ctrl[act_ids["brake_r_act"]] = -brake_r * 220.0 * min(1.0, max(0.0, wr_omega / 2.0)) if wr_omega > 0.1 else 0.0


def _extract_state_info(
    model: mujoco.MjModel,
    data: mujoco.MjData,
    act_ids: dict,
    jnt_ids: dict,
    prop_dof: int,
    prev_vz: float,
    dt_frame: float,
    brake_l: float = 0.0,
    brake_r: float = 0.0,
    z_ground: float = 1.041,
) -> tuple[dict, dict, float]:
    roll, pitch_up, yaw_ccw = _quat_to_euler(*data.qpos[3:7])
    R = _quat_to_rotmat(*data.qpos[3:7])
    v_world = data.qvel[:3].copy()
    v_body = R.T @ v_world
    ias = float(np.linalg.norm(v_body))
    gs = float(math.hypot(v_world[0], v_world[1]))
    aoa_deg = math.degrees(math.atan2(-float(v_body[2]), max(1.0, float(v_body[0])))) if ias > 4.0 else 0.0
    beta_deg = math.degrees(math.atan2(-float(v_body[1]), max(1.0, float(v_body[0])))) if ias > 4.0 else 0.0
    prop_rpm = abs(float(data.qvel[prop_dof])) * 60.0 / (2.0 * math.pi)
    az_est = (float(data.qvel[2]) - prev_vz) / max(1e-4, dt_frame)
    g_load = max(0.0, min(6.0, (az_est + 9.81) / 9.81))
    clearance = max(0.0, float(data.qpos[2]) - z_ground)

    live_ctrl = {
        "aileron": float(data.ctrl[act_ids["aileron_l_act"]]),
        "aileron_l": float(data.ctrl[act_ids["aileron_l_act"]]),
        "aileron_r": float(data.ctrl[act_ids["aileron_r_act"]]),
        "elevator": float(data.ctrl[act_ids["elevator_act"]]),
        "rudder": float(data.ctrl[act_ids["rudder_act"]]),
        "throttle": float(data.ctrl[act_ids["prop_act"]] / 290.0),
        "flaps": float(data.ctrl[act_ids["flap_l_act"]]),
        "flap_l": float(data.ctrl[act_ids["flap_l_act"]]),
        "flap_r": float(data.ctrl[act_ids["flap_r_act"]]),
        "nose_steer": float(data.ctrl[act_ids["nose_steer_act"]]),
        "brake_l": float(brake_l),
        "brake_r": float(brake_r),
    }
    state_info = {
        "time_s": float(data.time),
        "x_m": float(data.qpos[0]),
        "y_m": float(data.qpos[1]),
        "alt_m": float(data.qpos[2]),
        "clearance_m": clearance,
        "ias_mps": ias,
        "gs_mps": gs,
        "vz_mps": float(data.qvel[2]),
        "roll_rad": roll,
        "pitch_rad": pitch_up,
        "yaw_rad": yaw_ccw,
        "prop_rpm": prop_rpm,
        "aoa_deg": aoa_deg,
        "beta_deg": beta_deg,
        "g_load": g_load,
        "jnt_elev_rad": float(data.qpos[model.jnt_qposadr[jnt_ids["elevator"]]]),
        "jnt_ail_l_rad": float(data.qpos[model.jnt_qposadr[jnt_ids["aileron_l"]]]),
        "jnt_ail_r_rad": float(data.qpos[model.jnt_qposadr[jnt_ids["aileron_r"]]]),
        "jnt_rud_rad": float(data.qpos[model.jnt_qposadr[jnt_ids["rudder"]]]),
        "jnt_flap_l_rad": float(data.qpos[model.jnt_qposadr[jnt_ids["flap_l"]]]),
        "jnt_flap_r_rad": float(data.qpos[model.jnt_qposadr[jnt_ids["flap_r"]]]),
        "jnt_steer_rad": float(data.qpos[model.jnt_qposadr[jnt_ids["nose_steer"]]]),
    }
    return state_info, live_ctrl, float(data.qvel[2])


def cmd_command(args: argparse.Namespace) -> None:
    session_dir = Path(args.session)
    st = np.load(session_dir / "state.npz")
    model = mujoco.MjModel.from_xml_path(str(MODEL_PATH))
    data = mujoco.MjData(model)
    data.qpos[:] = st["qpos"]
    data.qvel[:] = st["qvel"]
    if st["act"].size > 0:
        data.act[:] = st["act"]
    if st["ctrl"].size == model.nu:
        data.ctrl[:] = st["ctrl"]
    data.time = float(st["time"][0])
    frame_idx = int(st["frame_idx"][0])

    act_ids = {n: mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_ACTUATOR, n) for n in ACT_NAMES}
    jnt_ids = {n: mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_JOINT, n) for n in JNT_NAMES}
    prop_dof = int(model.jnt_dofadr[jnt_ids["propeller"]])
    wheel_dofs = (int(model.jnt_dofadr[jnt_ids["main_wheel_l"]]), int(model.jnt_dofadr[jnt_ids["main_wheel_r"]]))
    airframe_bid = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_BODY, "luna_airframe")

    ail_l = float(args.aileron if args.aileron_l is None else args.aileron_l)
    ail_r = float(-args.aileron if args.aileron_r is None else args.aileron_r)
    flp_l = float(args.flaps if args.flap_l is None else args.flap_l)
    flp_r = float(args.flaps if args.flap_r is None else args.flap_r)
    brk_l = float(max(0.0, min(1.0, args.brake if args.brake_l is None else args.brake_l)))
    brk_r = float(max(0.0, min(1.0, args.brake if args.brake_r is None else args.brake_r)))

    target_ctrl = {
        "aileron": float(0.5 * (ail_l - ail_r)),
        "aileron_l": ail_l,
        "aileron_r": ail_r,
        "elevator": float(args.elevator),
        "rudder": float(args.rudder),
        "throttle": float(max(0.0, min(1.0, args.throttle))),
        "flaps": float(0.5 * (flp_l + flp_r)),
        "flap_l": flp_l,
        "flap_r": flp_r,
        "nose_steer": float(args.nose_steer),
        "brake_l": brk_l,
        "brake_r": brk_r,
    }

    with (session_dir / "pilot_commands.jsonl").open("a", encoding="utf-8") as cf:
        cf.write(json.dumps({"t_start": round(data.time, 3), "duration": args.duration, "camera": args.camera, **target_ctrl}) + "\n")

    renderer = None
    belly_renderer = None
    scene_opt = None
    if not args.no_render:
        model.vis.quality.offsamples = 2
        model.vis.quality.shadowsize = 1024
        renderer = mujoco.Renderer(model, height=HEIGHT, width=WIDTH)
        belly_renderer = mujoco.Renderer(model, height=PIP_H, width=PIP_W)
        scene_opt = mujoco.MjvOption()
        scene_opt.geomgroup[3] = 0

    tower_pos = np.array([data.qpos[0] + 65.0, data.qpos[1] - 32.0, max(6.0, data.qpos[2] + 6.0)])
    steps_total = max(1, int(round(args.duration / model.opt.timestep)))
    steps_per_frame = max(1, int(round((1.0 / FPS) / model.opt.timestep)))
    ramp_steps = min(steps_total, int(0.08 / model.opt.timestep))
    start_ctrl = data.ctrl.copy()

    goal_vec = start_ctrl.copy()
    goal_vec[act_ids["aileron_l_act"]] = ail_l
    goal_vec[act_ids["aileron_r_act"]] = ail_r
    goal_vec[act_ids["elevator_act"]] = target_ctrl["elevator"]
    goal_vec[act_ids["rudder_act"]] = target_ctrl["rudder"]
    goal_vec[act_ids["flap_l_act"]] = flp_l
    goal_vec[act_ids["flap_r_act"]] = flp_r
    goal_vec[act_ids["nose_steer_act"]] = target_ctrl["nose_steer"]
    goal_vec[act_ids["prop_act"]] = target_ctrl["throttle"] * 290.0
    if act_ids["throttle_lever_act"] >= 0:
        goal_vec[act_ids["throttle_lever_act"]] = -0.35 + target_ctrl["throttle"] * 0.70

    telem_lines = []
    prev_vz = float(data.qvel[2])
    for step in range(steps_total):
        alpha = min(1.0, (step + 1) / max(1, ramp_steps))
        _apply_step_controls(data, start_ctrl, goal_vec, alpha, act_ids, wheel_dofs, brk_l, brk_r)
        mujoco.mj_step(model, data)

        if step % steps_per_frame == 0 or step == steps_total - 1:
            state_info, live_ctrl, prev_vz = _extract_state_info(
                model, data, act_ids, jnt_ids, prop_dof, prev_vz, steps_per_frame * model.opt.timestep, brk_l, brk_r
            )
            telem_lines.append(json.dumps(state_info))
            if not args.no_render:
                img = _render_single_frame_data(
                    model, data, renderer, belly_renderer, scene_opt, airframe_bid,
                    args.camera, state_info, live_ctrl, tower_pos,
                )
                img.save(session_dir / "frames" / f"frame_{frame_idx:06d}.png")
                img.save(session_dir / "latest_frame.png")
            frame_idx += 1

    with (session_dir / "telemetry.jsonl").open("a", encoding="utf-8") as f:
        for ln in telem_lines:
            f.write(ln + "\n")

    np.savez(
        session_dir / "state.npz",
        qpos=data.qpos,
        qvel=data.qvel,
        act=data.act,
        ctrl=data.ctrl,
        time=np.array([data.time]),
        frame_idx=np.array([frame_idx]),
    )
    last = json.loads(telem_lines[-1])
    hdg = (90.0 - math.degrees(last["yaw_rad"])) % 360.0
    print(
        f"t={last['time_s']:5.2f}s | pos=({last['x_m']:6.1f},{last['y_m']:+5.1f}) | "
        f"CLR={last['clearance_m']:5.2f}m | IAS={last['ias_mps']:4.1f}m/s ({last['ias_mps']*1.94384:4.1f}kt) | "
        f"VS={last['vz_mps']:+5.2f} | PIT={math.degrees(last['pitch_rad']):+5.1f}° | "
        f"BNK={math.degrees(last['roll_rad']):+5.1f}° | HDG={hdg:05.1f}° | AoA={last['aoa_deg']:+4.1f}° | "
        f"SLIP={last['beta_deg']:+4.1f}° | RPM={int(last['prop_rpm']):4d} | f={frame_idx}"
    )


def cmd_replay_render(
    session_dir: Path,
    start_x: float = -150.0,
    workers: int = 4,
    only_missing: bool = False,
    force_cameras: set[str] | None = None,
) -> None:
    """Re-step the exact logged manual pilot_commands.jsonl through pure 400 Hz MuJoCo and render frames in parallel."""
    force_cameras = force_cameras or set()
    cmds = [json.loads(ln) for ln in (session_dir / "pilot_commands.jsonl").read_text(encoding="utf-8").splitlines() if ln.strip()]
    frames_dir = session_dir / "frames"
    frames_dir.mkdir(parents=True, exist_ok=True)
    if not only_missing:
        for old_f in frames_dir.glob("frame_*.png"):
            old_f.unlink()

    model = mujoco.MjModel.from_xml_path(str(MODEL_PATH))
    data = mujoco.MjData(model)
    mujoco.mj_resetData(model, data)
    data.qpos[0] = float(start_x)
    for _ in range(int(0.6 / model.opt.timestep)):
        mujoco.mj_step(model, data)
    z_ground = float(data.qpos[2])
    data.time = 0.0

    act_ids = {n: mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_ACTUATOR, n) for n in ACT_NAMES}
    jnt_ids = {n: mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_JOINT, n) for n in JNT_NAMES}
    prop_dof = int(model.jnt_dofadr[jnt_ids["propeller"]])
    wheel_dofs = (int(model.jnt_dofadr[jnt_ids["main_wheel_l"]]), int(model.jnt_dofadr[jnt_ids["main_wheel_r"]]))
    steps_per_frame = max(1, int(round((1.0 / FPS) / model.opt.timestep)))

    records = []
    telem_lines = []
    frame_idx = 0
    for c in cmds:
        tower_pos = [float(data.qpos[0] + 65.0), float(data.qpos[1] - 32.0), float(max(6.0, data.qpos[2] + 6.0))]
        steps_total = max(1, int(round(float(c["duration"]) / model.opt.timestep)))
        ramp_steps = min(steps_total, int(0.08 / model.opt.timestep))
        start_ctrl = data.ctrl.copy()
        ail_l = float(c.get("aileron_l", c["aileron"]))
        ail_r = float(c.get("aileron_r", -c["aileron"]))
        flp_l = float(c.get("flap_l", c["flaps"]))
        flp_r = float(c.get("flap_r", c["flaps"]))
        brk_l = float(c.get("brake_l", 0.0))
        brk_r = float(c.get("brake_r", 0.0))

        goal_vec = start_ctrl.copy()
        goal_vec[act_ids["aileron_l_act"]] = ail_l
        goal_vec[act_ids["aileron_r_act"]] = ail_r
        goal_vec[act_ids["elevator_act"]] = float(c["elevator"])
        goal_vec[act_ids["rudder_act"]] = float(c["rudder"])
        goal_vec[act_ids["flap_l_act"]] = flp_l
        goal_vec[act_ids["flap_r_act"]] = flp_r
        goal_vec[act_ids["nose_steer_act"]] = float(c["nose_steer"])
        goal_vec[act_ids["prop_act"]] = float(c["throttle"]) * 290.0
        if act_ids["throttle_lever_act"] >= 0:
            goal_vec[act_ids["throttle_lever_act"]] = -0.35 + float(c["throttle"]) * 0.70

        prev_vz = float(data.qvel[2])
        for step in range(steps_total):
            alpha = min(1.0, (step + 1) / max(1, ramp_steps))
            _apply_step_controls(data, start_ctrl, goal_vec, alpha, act_ids, wheel_dofs, brk_l, brk_r)
            mujoco.mj_step(model, data)
            if step % steps_per_frame == 0 or step == steps_total - 1:
                state_info, live_ctrl, prev_vz = _extract_state_info(
                    model, data, act_ids, jnt_ids, prop_dof, prev_vz, steps_per_frame * model.opt.timestep, brk_l, brk_r, z_ground
                )
                telem_lines.append(json.dumps(state_info))
                target_file = frames_dir / f"frame_{frame_idx:06d}.png"
                need_render = (not only_missing) or (not target_file.exists()) or (c["camera"] in force_cameras)
                if need_render:
                    records.append({
                        "frame_idx": frame_idx,
                        "qpos": data.qpos.copy(),
                        "qvel": data.qvel.copy(),
                        "ctrl": data.ctrl.copy(),
                        "camera": c["camera"],
                        "state_info": state_info,
                        "live_ctrl": live_ctrl,
                        "tower_pos": tower_pos,
                    })
                frame_idx += 1

    (session_dir / "telemetry.jsonl").write_text("\n".join(telem_lines) + "\n", encoding="utf-8")
    print(f"Physics re-verified ({frame_idx} total frames, {len(records)} to render, t={data.time:.2f}s). Rendering across {workers} workers...")
    if records:
        chunks = [records[i::workers] for i in range(workers)]
        chunks = [ch for ch in chunks if ch]
        with ProcessPoolExecutor(max_workers=len(chunks)) as ex:
            counts = list(ex.map(_render_chunk_worker, [(str(frames_dir), ch) for ch in chunks]))
        print(f"Parallel render complete: {sum(counts)} frames written to {frames_dir}")


def cmd_export_video(session_dir: Path, out_mp4: Path) -> None:
    out_mp4.parent.mkdir(parents=True, exist_ok=True)
    cmd = [
        "ffmpeg", "-y", "-framerate", str(FPS),
        "-i", str(session_dir / "frames" / "frame_%06d.png"),
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "17", "-movflags", "+faststart",
        str(out_mp4),
    ]
    subprocess.run(cmd, check=True)
    size_mb = out_mp4.stat().st_size / (1024 * 1024)
    print(f"Exported video: {out_mp4} ({size_mb:.2f} MB)")


def main() -> None:
    parser = argparse.ArgumentParser(description="VTX JS - Luna Stateful Manual Flight Session")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_init = sub.add_parser("init")
    p_init.add_argument("--out", type=Path, required=True)
    p_init.add_argument("--start-x", type=float, default=-150.0)

    p_cmd = sub.add_parser("command")
    p_cmd.add_argument("--session", type=Path, required=True)
    p_cmd.add_argument("--duration", type=float, default=1.0)
    p_cmd.add_argument("--aileron", type=float, default=0.0)
    p_cmd.add_argument("--aileron-l", type=float, default=None)
    p_cmd.add_argument("--aileron-r", type=float, default=None)
    p_cmd.add_argument("--elevator", type=float, default=0.0)
    p_cmd.add_argument("--rudder", type=float, default=0.0)
    p_cmd.add_argument("--throttle", type=float, default=0.0)
    p_cmd.add_argument("--flaps", type=float, default=0.0)
    p_cmd.add_argument("--flap-l", type=float, default=None)
    p_cmd.add_argument("--flap-r", type=float, default=None)
    p_cmd.add_argument("--nose-steer", type=float, default=0.0)
    p_cmd.add_argument("--brake", type=float, default=0.0)
    p_cmd.add_argument("--brake-l", type=float, default=None)
    p_cmd.add_argument("--brake-r", type=float, default=None)
    p_cmd.add_argument("--no-render", action="store_true")
    p_cmd.add_argument("--camera", choices=["chase", "chase_close", "front_hero", "cockpit", "avionics", "tower", "wing"], default="chase")

    p_rep = sub.add_parser("replay-render")
    p_rep.add_argument("--session", type=Path, required=True)
    p_rep.add_argument("--start-x", type=float, default=-150.0)
    p_rep.add_argument("--workers", type=int, default=4)
    p_rep.add_argument("--only-missing", action="store_true")
    p_rep.add_argument("--force-cameras", nargs="*", default=[])

    p_vid = sub.add_parser("export-video")
    p_vid.add_argument("--session", type=Path, required=True)
    p_vid.add_argument("--out", type=Path, required=True)

    args = parser.parse_args()
    if args.cmd == "init":
        cmd_init(args.out, start_x=args.start_x)
    elif args.cmd == "command":
        cmd_command(args)
    elif args.cmd == "replay-render":
        cmd_replay_render(
            args.session,
            start_x=args.start_x,
            workers=args.workers,
            only_missing=args.only_missing,
            force_cameras=set(args.force_cameras),
        )
    elif args.cmd == "export-video":
        cmd_export_video(args.session, args.out)


if __name__ == "__main__":
    main()
