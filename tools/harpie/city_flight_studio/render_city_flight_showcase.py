# /// script
# requires-python = ">=3.11"
# dependencies = [
#   "mujoco>=4.0.0",
#   "mujoco-studio>=4.0.0",
#   "av>=12.0.0",
#   "numpy>=1.26.0",
#   "Pillow>=10.0.0",
# ]
# ///
"""Render a showcase video (.mp4) & 2x2 keyframe sheet of Harpie City Flight.

Runs the exact 400 Hz SimPlugin physics (Takeoff -> Transition -> Skybridge -> Canyon Slalom
-> Spire Bank) with live exhaust plumes, turquoise flight trail, and aerospace telemetry HUD.
"""

from __future__ import annotations

import math
from pathlib import Path
import sys

import av
import mujoco
import numpy as np
from PIL import Image, ImageDraw, ImageFont

WORKSPACE_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(WORKSPACE_DIR))

from sim_plugin import SimPlugin  # noqa: E402

OUT_DIR = Path(__file__).resolve().parents[3] / 'docs' / 'harpie' / 'media'
OUT_MP4 = OUT_DIR / 'harpie_city_flight_showcase.mp4'
OUT_KEYFRAMES = OUT_DIR / 'harpie_city_flight_keyframes.png'


def _load_font(size: int, bold: bool = False):
  candidates = (
      ['C:/Windows/Fonts/segoeuib.ttf', 'C:/Windows/Fonts/arialbd.ttf']
      if bold
      else ['C:/Windows/Fonts/segoeui.ttf', 'C:/Windows/Fonts/arial.ttf']
  )
  for c in candidates:
    if Path(c).exists():
      try:
        return ImageFont.truetype(c, size)
      except Exception:
        pass
  return ImageFont.load_default()


def _wrap_deg(a: float) -> float:
  return (a + 180.0) % 360.0 - 180.0


def _append_connector(scn: mujoco.MjvScene, p0, p1, radius: float, rgba, gtype=mujoco.mjtGeom.mjGEOM_CAPSULE) -> None:
  if scn.ngeom >= scn.maxgeom:
    return
  g = scn.geoms[scn.ngeom]
  mujoco.mjv_initGeom(
      g,
      gtype,
      np.zeros(3, dtype=np.float64),
      np.zeros(3, dtype=np.float64),
      np.eye(3, dtype=np.float64).ravel(),
      np.array(rgba, dtype=np.float32),
  )
  mujoco.mjv_connector(
      g,
      gtype,
      radius,
      np.array(p0, dtype=np.float64),
      np.array(p1, dtype=np.float64),
  )
  scn.ngeom += 1


def _draw_hud(img: Image.Image, sp: SimPlugin, frame_idx: int, total_frames: int) -> Image.Image:
  overlay = Image.new('RGBA', img.size, (0, 0, 0, 0))
  d = ImageDraw.Draw(overlay)
  w, h = img.size
  f_title = _load_font(17, bold=True)
  f_badge = _load_font(14, bold=True)
  f_body = _load_font(13, bold=False)
  f_small = _load_font(12, bold=False)

  m = sp._last_step_metrics
  phase = sp._phase

  # Top-left telemetry card
  card_w, card_h = 304, 246
  d.rounded_rectangle([14, 14, 14 + card_w, 14 + card_h], radius=10, fill=(12, 17, 24, 195), outline=(98, 233, 205, 140), width=1)
  d.text((26, 22), 'HARPIE VADERLAND · CITY FLIGHT', font=f_title, fill=(238, 244, 248, 255))
  d.text((26, 44), f'400 Hz Solver · 113.0 kg · 19 DOF Articulated', font=f_small, fill=(148, 170, 186, 255))
  d.line([(24, 64), (14 + card_w - 12, 64)], fill=(70, 92, 110, 140), width=1)

  y = 72
  rows = [
      (f"Airspeed : {m['airspeed_m_s']:5.1f} m/s ({m['airspeed_m_s']*1.9438:4.1f} kt)", (240, 248, 255, 255)),
      (f"Alt AGL  : {m['altitude_agl_m']:5.1f} m   |  V/S: {m['climb_rate_m_s']:+5.1f} m/s", (240, 248, 255, 255)),
      (f"Pitch    : {m['pitch_deg']:5.1f}°  |  Roll: {m['roll_deg']:+5.1f}°  |  AoA: {m['alpha_deg']:+4.1f}°", (220, 235, 245, 255)),
      (f"Thrust   : {m['thrust_total_n']:5.0f} N ({m['throttle_pct']:4.0f}%)  |  Lift: {m['wing_lift_n']:5.0f} N", (255, 196, 120, 255)),
      (f"Load     : {m['g_load']:4.2f} G  |  q_dyn: {m['q_dyn_pa']:5.0f} Pa  |  L/D: {m['lift_to_drag']:4.1f}", (185, 238, 226, 255)),
      (f"I_c diag : {m['ixx']:4.1f}, {m['iyy']:4.1f}, {m['izz']:4.1f} kg·m²", (175, 198, 215, 255)),
      (f"Munk P/Y : {m['munk_pitch']:+5.1f} / {m['munk_yaw']:+5.1f} N·m", (175, 198, 215, 255)),
  ]
  for txt, col in rows:
    d.text((26, y), txt, font=f_body, fill=col)
    y += 20

  # Wingborne transition gauge inside card
  wb = float(np.clip(m['wingborne_pct'] / 100.0, 0.0, 1.0))
  gx0, gy0, gx1, gy1 = 26, y + 6, 14 + card_w - 16, y + 24
  d.rounded_rectangle([gx0, gy0, gx1, gy1], radius=5, fill=(28, 36, 48, 230), outline=(80, 100, 120, 160))
  fill_w = max(8, int((gx1 - gx0) * wb))
  bar_col = (98, 233, 205, 235) if wb >= 0.6 else (255, 156, 71, 235)
  if wb > 0.01:
    d.rounded_rectangle([gx0, gy0, gx0 + fill_w, gy1], radius=5, fill=bar_col)
  d.text((gx0 + 8, gy0 + 2), f"Wingborne Lift Share: {m['wingborne_pct']:5.1f}%", font=f_small, fill=(10, 14, 20, 255) if wb > 0.45 else (238, 244, 248, 255))

  # Top-right Phase Badge
  badge_col = (255, 156, 71, 235) if phase in ('PREFLIGHT', 'TAKEOFF', 'TRANSITION') else (98, 233, 205, 235)
  bx0, by0, bx1, by1 = w - 266, 14, w - 14, 72
  d.rounded_rectangle([bx0, by0, bx1, by1], radius=10, fill=(12, 17, 24, 195), outline=badge_col, width=2)
  d.ellipse([bx0 + 12, by0 + 14, bx0 + 22, by0 + 24], fill=badge_col)
  d.text((bx0 + 30, by0 + 11), f'{phase}', font=f_badge, fill=(244, 248, 252, 255))
  d.text((bx0 + 14, by0 + 34), f"T+{sp._mission_time:4.1f} s  |  Dist {sp._distance_m:4.0f} m  |  {sp._posture_mode}", font=f_small, fill=(176, 196, 212, 255))

  # Bottom mission progress timeline bar (crisp text above a clean 6px progress rail)
  bar_y = h - 38
  d.rounded_rectangle([18, bar_y, w - 18, h - 10], radius=7, fill=(12, 17, 24, 210), outline=(80, 100, 120, 150))
  d.text((28, bar_y + 3), '1. Launchpad Liftoff   ->   2. Pitch-Over Transition   ->   3. Skybridge Underpass   ->   4. Canyon Slalom & Spire Orbit', font=f_small, fill=(235, 244, 250, 255))
  prog = (frame_idx + 1) / float(total_frames)
  rail_y = h - 18
  d.rounded_rectangle([26, rail_y, w - 26, rail_y + 5], radius=3, fill=(32, 44, 58, 220))
  d.rounded_rectangle([26, rail_y, 26 + max(8, int((w - 52) * prog)), rail_y + 5], radius=3, fill=(98, 233, 205, 240))

  return Image.alpha_composite(img.convert('RGBA'), overlay).convert('RGB')


def main() -> None:
  OUT_DIR.mkdir(parents=True, exist_ok=True)
  sp = SimPlugin()
  model = sp._build_scene_spec().compile()
  data = mujoco.MjData(model)
  sp._cache_model_ids(model)
  sp._apply_initial_phase(model, data, 'preflight')

  width, height, fps = 960, 720, 30
  sim_duration_s = 36.0  # Covers Preflight -> Takeoff -> Transition -> Skybridge -> Canyon Slalom -> Spire Bank
  # Playback at 2.0x time-lapse in the showcase clip -> crisp 18.0 s video (540 frames)
  sim_per_frame_s = 2.0 / fps
  substeps_per_frame = max(1, int(round(sim_per_frame_s / model.opt.timestep)))
  total_frames = int(round(sim_duration_s / sim_per_frame_s))

  renderer = mujoco.Renderer(model, height=height, width=width, max_geom=1500)

  cam = mujoco.MjvCamera()
  cam.type = mujoco.mjtCamera.mjCAMERA_TRACKING
  cam.trackbodyid = sp._root_id
  opt = mujoco.MjvOption()
  opt.geomgroup[:] = [1, 1, 1, 0, 0, 0]  # Show world (0,1) + PBR visual Harpie (2), hide collision hulls (3)

  smooth_az = -32.0
  smooth_el = -14.0
  smooth_dist = 6.2

  keyframe_targets = {
      '1_takeoff': 4.4,
      '2_transition': 8.6,
      '3_skybridge': 16.8,
      '4_canyon': 25.5,
  }
  saved_keyframes: dict[str, Image.Image] = {}

  container = av.open(str(OUT_MP4), mode='w')
  stream = container.add_stream('libx264', rate=fps)
  stream.width = width
  stream.height = height
  stream.pix_fmt = 'yuv420p'
  stream.options = {'crf': '20', 'preset': 'fast'}

  for fidx in range(total_frames):
    for _ in range(substeps_per_frame):
      data.qfrc_applied[:] = 0.0
      sp._step_flight_physics(model, data)
      mujoco.mj_step(model, data)

    m = sp._last_step_metrics
    hdg = m['heading_deg']
    wb = m['wingborne_pct'] / 100.0
    if sp._phase in ('PREFLIGHT', 'TAKEOFF'):
      target_az = hdg - 34.0
      target_el = -14.0
      target_dist = 6.2 + 1.8 * wb
    elif sp._phase == 'TRANSITION':
      target_az = hdg - 36.0
      target_el = -13.0
      target_dist = 7.6
    else:
      target_az = hdg - 12.0 - 0.30 * m['roll_deg']
      target_el = -13.5
      target_dist = 8.6

    d_az = _wrap_deg(target_az - smooth_az)
    smooth_az = (smooth_az + 0.12 * d_az) % 360.0
    smooth_el += 0.12 * (target_el - smooth_el)
    smooth_dist += 0.10 * (target_dist - smooth_dist)

    cam.azimuth = smooth_az
    cam.elevation = smooth_el
    cam.distance = smooth_dist

    renderer.update_scene(data, camera=cam, scene_option=opt)
    scn = renderer.scene

    # Inject exhaust plumes & turquoise flight trail into render scene
    for pl in sp._last_plumes:
      orig = np.array(pl.origin, dtype=np.float64)
      dvec = np.array(pl.direction, dtype=np.float64)
      _append_connector(scn, orig, orig + dvec * (0.28 + 1.35 * pl.intensity), 0.045, [1.0, 0.42, 0.06, 0.65])
      _append_connector(scn, orig, orig + dvec * (0.14 + 0.62 * pl.intensity), 0.025, [1.0, 0.92, 0.68, 0.92])
    pts = list(sp._trail)
    for i in range(max(0, len(pts) - 70), len(pts) - 1):
      age = (i - max(0, len(pts) - 70) + 1) / float(min(len(pts), 70))
      _append_connector(scn, pts[i], pts[i + 1], 0.04 + 0.05 * age, [0.32, 0.94, 0.82, 0.15 + 0.60 * age])

    rgb = renderer.render()
    pil_img = _draw_hud(Image.fromarray(rgb), sp, fidx, total_frames)

    for kname, kt in keyframe_targets.items():
      if kname not in saved_keyframes and sp._mission_time >= kt:
        saved_keyframes[kname] = pil_img.copy()

    frame = av.VideoFrame.from_image(pil_img)
    for pkt in stream.encode(frame):
      container.mux(pkt)

  for pkt in stream.encode():
    container.mux(pkt)
  container.close()
  renderer.close()

  # Compose 2x2 keyframe sheet
  ordered = [saved_keyframes[k] for k in ('1_takeoff', '2_transition', '3_skybridge', '4_canyon') if k in saved_keyframes]
  if len(ordered) == 4:
    sheet = Image.new('RGB', (width, height))
    hw, hh = width // 2, height // 2
    for idx, im in enumerate(ordered):
      sheet.paste(im.resize((hw, hh), Image.Resampling.LANCZOS), ((idx % 2) * hw, (idx // 2) * hh))
    sheet.save(OUT_KEYFRAMES)
  print(f'Saved city flight video: {OUT_MP4} ({OUT_MP4.stat().st_size/1e6:.2f} MB) and keyframes: {OUT_KEYFRAMES}')


if __name__ == '__main__':
  main()
