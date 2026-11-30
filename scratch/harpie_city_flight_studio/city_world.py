"""Simple-object stylized city world & smooth city-flight route spline for Harpie."""

from __future__ import annotations

import math
import mujoco
import numpy as np

PAD_TOP_Z = 0.40


# Waypoints (x, y, z_com, speed_m_s, label) defining the takeoff -> transition -> city route.
# Launch pad sits at (0, 0, 0.40). Harpie lifts off vertically/steeply to (18, 0, 28),
# pitches over and accelerates through Midtown Gateway, dives under the Skybridge at x=320
# (bridge deck spans z=43..48 m, Harpie clears cleanly at z=26 m), weaves through the
# staggered Downtown Canyon towers, then banks around the 148 m Vaderland Spire at (855, 0)
# and sweeps out over the Harbor Loop before returning cleanly for continuous demo playback.
CITY_ROUTE_WAYPOINTS: tuple[tuple[float, float, float, float, str], ...] = (
    (12.0, 0.0, 26.0, 10.0, 'WP-1 Climb Gate'),
    (65.0, 0.0, 32.0, 28.0, 'WP-2 Transition Gate'),
    (155.0, 0.0, 32.0, 38.0, 'WP-3 Midtown Gateway'),
    (255.0, 0.0, 28.0, 40.0, 'WP-4 Skybridge Approach'),
    (320.0, 0.0, 25.0, 41.0, 'WP-5 Skybridge Underpass'),
    (395.0, -14.0, 31.0, 40.0, 'WP-6 Canyon Left Turn'),
    (465.0, -20.0, 34.0, 39.0, 'WP-7 Tower Alpha Pass'),
    (545.0, 16.0, 36.0, 39.0, 'WP-8 Canyon Right Bank'),
    (615.0, 20.0, 34.0, 40.0, 'WP-9 Tower Beta Pass'),
    (700.0, -16.0, 38.0, 40.0, 'WP-10 Spire Approach'),
    (790.0, -46.0, 46.0, 39.0, 'WP-11 Spire South Bank'),
    (905.0, -34.0, 52.0, 38.0, 'WP-12 Spire East Apex'),
    (948.0, 24.0, 52.0, 38.0, 'WP-13 Spire North Turn'),
    (875.0, 72.0, 46.0, 39.0, 'WP-14 Waterfront Return'),
    (710.0, 74.0, 42.0, 41.0, 'WP-15 Parkside Dash'),
    (520.0, 74.0, 40.0, 41.0, 'WP-16 North Boulevard'),
    (300.0, 68.0, 38.0, 39.0, 'WP-17 Uptown Overlook'),
    (120.0, 46.0, 34.0, 34.0, 'WP-18 Final Corridor'),
)


class CityFlightPath:
  """Dense arc-length parameterized Catmull-Rom flight path through the city."""

  def __init__(self, waypoints=CITY_ROUTE_WAYPOINTS, samples_per_seg: int = 32) -> None:
    self.waypoints = waypoints
    pts = np.array([[w[0], w[1], w[2]] for w in waypoints], dtype=np.float64)
    spds = np.array([w[3] for w in waypoints], dtype=np.float64)
    labels = [w[4] for w in waypoints]

    dense_pts = []
    dense_spd = []
    dense_lbl = []
    n = len(pts)
    for i in range(n - 1):
      p0 = pts[max(i - 1, 0)]
      p1 = pts[i]
      p2 = pts[i + 1]
      p3 = pts[min(i + 2, n - 1)]
      v1, v2 = spds[i], spds[i + 1]
      for k in range(samples_per_seg):
        u = k / float(samples_per_seg)
        u2 = u * u
        u3 = u2 * u
        p = 0.5 * (
            (2.0 * p1)
            + (-p0 + p2) * u
            + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * u2
            + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * u3
        )
        dense_pts.append(p)
        dense_spd.append((1.0 - u) * v1 + u * v2)
        dense_lbl.append(labels[min(i + 1, n - 1)])
    dense_pts.append(pts[-1])
    dense_spd.append(spds[-1])
    dense_lbl.append(labels[-1])

    self.pts = np.asarray(dense_pts, dtype=np.float64)
    self.spds = np.asarray(dense_spd, dtype=np.float64)
    self.labels = dense_lbl
    diffs = np.diff(self.pts, axis=0)
    seg_len = np.linalg.norm(diffs, axis=1)
    self.arc_s = np.concatenate([[0.0], np.cumsum(seg_len)])
    self.total_length_m = float(self.arc_s[-1])

  def sample_at_s(self, s: float) -> tuple[np.ndarray, np.ndarray, float, str]:
    s_clamped = float(np.clip(s, 0.0, self.total_length_m))
    idx = int(np.searchsorted(self.arc_s, s_clamped, side='right')) - 1
    idx = max(0, min(idx, len(self.pts) - 2))
    ds = max(self.arc_s[idx + 1] - self.arc_s[idx], 1e-6)
    alpha = (s_clamped - self.arc_s[idx]) / ds
    pos = (1.0 - alpha) * self.pts[idx] + alpha * self.pts[idx + 1]
    tang = self.pts[idx + 1] - self.pts[idx]
    tnorm = float(np.linalg.norm(tang))
    tang = tang / max(tnorm, 1e-6)
    spd = float((1.0 - alpha) * self.spds[idx] + alpha * self.spds[idx + 1])
    return pos, tang, spd, self.labels[idx]

  def closest_s(self, pos: np.ndarray, s_hint: float) -> float:
    """Search locally ahead/behind s_hint for monotonic progress along the route."""
    lo = max(0.0, s_hint - 25.0)
    hi = min(self.total_length_m, s_hint + 95.0)
    i0 = max(0, int(np.searchsorted(self.arc_s, lo)) - 1)
    i1 = min(len(self.pts), int(np.searchsorted(self.arc_s, hi)) + 2)
    window = self.pts[i0:i1]
    d2 = np.sum((window - pos[None, :]) ** 2, axis=1)
    best = i0 + int(np.argmin(d2))
    return float(self.arc_s[best])


def _add_building(
    spec: mujoco.MjSpec,
    name: str,
    x: float,
    y: float,
    w_x: float,
    w_y: float,
    height: float,
    mat: str,
    crown_mat: str = 'city_trim_amber',
    beacon_mat: str = 'vaderland_cyan_glow',
    stepped: bool = False,
) -> None:
  """Add a clean, simple architectural building block with optional setback & rooftop trim."""
  wb = spec.worldbody
  # Main tower mass
  wb.add_geom(
      name=f'{name}_base',
      type=mujoco.mjtGeom.mjGEOM_BOX,
      pos=[x, y, 0.5 * height],
      size=[0.5 * w_x, 0.5 * w_y, 0.5 * height],
      contype=1,
      conaffinity=1,
      material=mat,
  )
  # Crisp rooftop cornice / trim band
  wb.add_geom(
      name=f'{name}_trim',
      type=mujoco.mjtGeom.mjGEOM_BOX,
      pos=[x, y, height + 0.35],
      size=[0.5 * w_x + 0.25, 0.5 * w_y + 0.25, 0.35],
      contype=0,
      conaffinity=0,
      material=crown_mat,
  )
  if stepped and height >= 50.0:
    top_h = 0.24 * height
    wb.add_geom(
        name=f'{name}_crown',
        type=mujoco.mjtGeom.mjGEOM_BOX,
        pos=[x, y, height + 0.5 * top_h],
        size=[0.34 * w_x, 0.34 * w_y, 0.5 * top_h],
        contype=1,
        conaffinity=1,
        material=mat,
    )
    wb.add_geom(
        name=f'{name}_antenna',
        type=mujoco.mjtGeom.mjGEOM_CYLINDER,
        pos=[x, y, height + top_h + 4.5],
        size=[0.28, 4.5, 0.0],
        contype=0,
        conaffinity=0,
        material=beacon_mat,
    )


def _add_waypoint_gate(
    spec: mujoco.MjSpec,
    name: str,
    pos: tuple[float, float, float],
    yaw_rad: float,
    radius: float = 9.0,
    is_amber: bool = False,
) -> None:
  """Add a sleek four-bar glowing flight gate frame (non-colliding visual marker)."""
  wb = spec.worldbody
  mat = 'gate_amber' if is_amber else 'gate_cyan'
  cy, sy = math.cos(yaw_rad), math.sin(yaw_rad)
  # Normal along forward flight direction = (cy, sy, 0); right axis = (sy, -cy, 0)
  right = np.array([sy, -cy, 0.0])
  up = np.array([0.0, 0.0, 1.0])
  center = np.array(pos, dtype=np.float64)
  # Quaternion rotating local +X to (cy, sy, 0)
  quat = [math.cos(0.5 * yaw_rad), 0.0, 0.0, math.sin(0.5 * yaw_rad)]

  # Top & bottom horizontal bars
  for tag, sign in (('top', 1.0), ('bot', -1.0)):
    p = center + sign * radius * 0.72 * up
    wb.add_geom(
        name=f'{name}_{tag}',
        type=mujoco.mjtGeom.mjGEOM_BOX,
        pos=p.tolist(),
        quat=quat,
        size=[0.22, radius, 0.22],
        contype=0,
        conaffinity=0,
        material=mat,
    )
  # Left & right vertical bars
  for tag, sign in (('l', 1.0), ('r', -1.0)):
    p = center + sign * radius * right
    wb.add_geom(
        name=f'{name}_{tag}',
        type=mujoco.mjtGeom.mjGEOM_BOX,
        pos=p.tolist(),
        quat=quat,
        size=[0.22, 0.22, radius * 0.72],
        contype=0,
        conaffinity=0,
        material=mat,
    )


def populate_simple_city(spec: mujoco.MjSpec) -> None:
  """Populate an atmospheric, clean simple-object city environment in `spec`."""
  # Atmospheric Vaderland crisp daylight-dusk sky & lighting
  # NOTE: MuJoCo scales znear/zfar by model.stat.extent! Pin extent=100 m so
  # near clip = 0.20 m (Harpie at 6-9 m never clips!) and far clip = 3500 m.
  spec.stat.extent = 100.0
  spec.visual.headlight.diffuse = [0.68, 0.70, 0.74]
  spec.visual.headlight.ambient = [0.42, 0.44, 0.48]
  spec.visual.headlight.specular = [0.25, 0.26, 0.28]
  spec.visual.rgba.haze = [0.56, 0.68, 0.80, 1.0]
  spec.visual.map.znear = 0.002
  spec.visual.map.zfar = 35.0
  spec.visual.map.fogstart = 8.0
  spec.visual.map.fogend = 26.0
  spec.visual.global_.offwidth = 1280
  spec.visual.global_.offheight = 960

  spec.add_texture(
      type=mujoco.mjtTexture.mjTEXTURE_SKYBOX,
      builtin=mujoco.mjtBuiltin.mjBUILTIN_GRADIENT,
      rgb1=[0.42, 0.64, 0.86],
      rgb2=[0.11, 0.18, 0.30],
      width=512,
      height=3072,
  )
  spec.add_texture(
      name='city_ground_tex',
      type=mujoco.mjtTexture.mjTEXTURE_2D,
      builtin=mujoco.mjtBuiltin.mjBUILTIN_CHECKER,
      mark=mujoco.mjtMark.mjMARK_EDGE,
      rgb1=[0.20, 0.22, 0.25],
      rgb2=[0.17, 0.19, 0.22],
      markrgb=[0.29, 0.33, 0.37],
      width=300,
      height=300,
  )

  # Clean simple architectural materials
  ground_mat = spec.add_material(name='city_ground', texrepeat=[160, 160], texuniform=True, roughness=0.92, metallic=0.02)
  ground_mat.textures[mujoco.mjtTextureRole.mjTEXROLE_RGB] = 'city_ground_tex'

  spec.add_material(name='asphalt_road', rgba=[0.13, 0.14, 0.17, 1.0], roughness=0.90, metallic=0.02)
  spec.add_material(name='lane_white', rgba=[0.86, 0.88, 0.90, 1.0], roughness=0.65, metallic=0.05)
  spec.add_material(name='launchpad_slate', rgba=[0.16, 0.19, 0.23, 1.0], roughness=0.72, metallic=0.12)
  spec.add_material(name='city_glass_dark', rgba=[0.16, 0.24, 0.32, 1.0], roughness=0.22, metallic=0.45)
  spec.add_material(name='city_glass_teal', rgba=[0.20, 0.35, 0.42, 1.0], roughness=0.20, metallic=0.42)
  spec.add_material(name='city_concrete_light', rgba=[0.66, 0.69, 0.72, 1.0], roughness=0.84, metallic=0.04)
  spec.add_material(name='city_concrete_warm', rgba=[0.62, 0.56, 0.50, 1.0], roughness=0.86, metallic=0.03)
  spec.add_material(name='city_steel_mid', rgba=[0.34, 0.38, 0.44, 1.0], roughness=0.48, metallic=0.55)
  spec.add_material(name='city_trim_amber', rgba=[0.96, 0.56, 0.18, 1.0], roughness=0.38, metallic=0.20)
  spec.add_material(name='vaderland_cyan_glow', rgba=[0.38, 0.91, 0.80, 1.0], roughness=0.25, metallic=0.10, emission=0.65)
  spec.add_material(name='gate_cyan', rgba=[0.28, 0.92, 0.82, 0.55], roughness=0.25, metallic=0.10, emission=0.55)
  spec.add_material(name='gate_amber', rgba=[0.98, 0.58, 0.18, 0.62], roughness=0.30, metallic=0.10, emission=0.50)
  spec.add_material(name='park_grass', rgba=[0.20, 0.42, 0.26, 1.0], roughness=0.95, metallic=0.0)
  spec.add_material(name='tree_trunk', rgba=[0.34, 0.24, 0.16, 1.0], roughness=0.92, metallic=0.0)
  spec.add_material(name='tree_canopy', rgba=[0.18, 0.48, 0.27, 1.0], roughness=0.88, metallic=0.0)
  spec.add_material(name='harbor_water', rgba=[0.10, 0.26, 0.38, 1.0], roughness=0.14, metallic=0.35)

  wb = spec.worldbody
  # Warm sun + cool sky fill directional lights
  wb.add_light(
      pos=[250.0, -220.0, 420.0],
      dir=[-0.38, 0.32, -0.87],
      diffuse=[0.95, 0.92, 0.86],
      specular=[0.40, 0.40, 0.38],
      type=mujoco.mjtLightType.mjLIGHT_DIRECTIONAL,
  )
  wb.add_light(
      pos=[-180.0, 260.0, 280.0],
      dir=[0.35, -0.45, -0.82],
      diffuse=[0.32, 0.40, 0.52],
      specular=[0.12, 0.14, 0.18],
      type=mujoco.mjtLightType.mjLIGHT_DIRECTIONAL,
  )

  # Ground plane
  wb.add_geom(
      name='city_ground_plane',
      type=mujoco.mjtGeom.mjGEOM_PLANE,
      pos=[0.0, 0.0, 0.0],
      size=[0.0, 0.0, 20.0],
      contype=1,
      conaffinity=1,
      material='city_ground',
  )

  # Waterfront harbor basin to the north-east (beyond y = 115 m)
  wb.add_geom(
      name='harbor_basin',
      type=mujoco.mjtGeom.mjGEOM_BOX,
      pos=[520.0, 210.0, 0.02],
      size=[650.0, 95.0, 0.02],
      contype=0,
      conaffinity=0,
      material='harbor_water',
  )

  # Main Grand Boulevard along +X (x = -40 .. 1040 m) & Return Boulevard at y = +74 m
  wb.add_geom(
      name='main_boulevard',
      type=mujoco.mjtGeom.mjGEOM_BOX,
      pos=[480.0, 0.0, 0.03],
      size=[540.0, 16.0, 0.03],
      contype=0,
      conaffinity=0,
      material='asphalt_road',
  )
  wb.add_geom(
      name='north_boulevard',
      type=mujoco.mjtGeom.mjGEOM_BOX,
      pos=[480.0, 74.0, 0.03],
      size=[480.0, 11.0, 0.03],
      contype=0,
      conaffinity=0,
      material='asphalt_road',
  )
  # Cross avenues
  for x_cross in (100.0, 240.0, 380.0, 520.0, 660.0, 800.0):
    wb.add_geom(
        name=f'cross_ave_{int(x_cross)}',
        type=mujoco.mjtGeom.mjGEOM_BOX,
        pos=[x_cross, 15.0, 0.025],
        size=[8.0, 120.0, 0.025],
        contype=0,
        conaffinity=0,
        material='asphalt_road',
    )
  # Centerline dashes along main boulevard
  for x_dash in range(25, 960, 28):
    wb.add_geom(
        name=f'lane_dash_{x_dash}',
        type=mujoco.mjtGeom.mjGEOM_BOX,
        pos=[float(x_dash), 0.0, 0.065],
        size=[6.0, 0.22, 0.01],
        contype=0,
        conaffinity=0,
        material='lane_white',
    )

  # --- VTX LAUNCH PLAZA & HELIPAD (x = 0, y = 0, top z = PAD_TOP_Z = 0.40 m) ---
  wb.add_geom(
      name='launchpad_base',
      type=mujoco.mjtGeom.mjGEOM_BOX,
      pos=[0.0, 0.0, 0.5 * PAD_TOP_Z],
      size=[7.0, 7.0, 0.5 * PAD_TOP_Z],
      contype=1,
      conaffinity=1,
      material='launchpad_slate',
  )
  # Amber hazard border strips around the pad
  for tag, pos, sz in (
      ('n', [0.0, 6.65, PAD_TOP_Z + 0.015], [7.0, 0.35, 0.015]),
      ('s', [0.0, -6.65, PAD_TOP_Z + 0.015], [7.0, 0.35, 0.015]),
      ('e', [6.65, 0.0, PAD_TOP_Z + 0.015], [0.35, 6.3, 0.015]),
      ('w', [-6.65, 0.0, PAD_TOP_Z + 0.015], [0.35, 6.3, 0.015]),
  ):
    wb.add_geom(
        name=f'pad_border_{tag}',
        type=mujoco.mjtGeom.mjGEOM_BOX,
        pos=pos,
        size=sz,
        contype=0,
        conaffinity=0,
        material='city_trim_amber',
    )
  # Glowing turquoise 'H' landing mark + corner beacons
  for tag, pos, sz in (
      ('hl', [0.0, 1.55, PAD_TOP_Z + 0.012], [2.2, 0.22, 0.01]),
      ('hr', [0.0, -1.55, PAD_TOP_Z + 0.012], [2.2, 0.22, 0.01]),
      ('hc', [0.0, 0.0, PAD_TOP_Z + 0.012], [0.22, 1.55, 0.01]),
  ):
    wb.add_geom(
        name=f'pad_mark_{tag}',
        type=mujoco.mjtGeom.mjGEOM_BOX,
        pos=pos,
        size=sz,
        contype=0,
        conaffinity=0,
        material='vaderland_cyan_glow',
    )
  for bx in (-6.2, 6.2):
    for by in (-6.2, 6.2):
      wb.add_geom(
          name=f'pad_beacon_{int(bx)}_{int(by)}',
          type=mujoco.mjtGeom.mjGEOM_CYLINDER,
          pos=[bx, by, PAD_TOP_Z + 0.45],
          size=[0.18, 0.45, 0.0],
          contype=0,
          conaffinity=0,
          material='vaderland_cyan_glow',
      )

  # --- MIDTOWN PARK STRIPS & SIMPLE STYLIZED TREES ---
  for x_park, y_park, sx, sy in (
      (60.0, 34.0, 28.0, 12.0),
      (60.0, -34.0, 28.0, 12.0),
      (600.0, 102.0, 190.0, 12.0),
  ):
    wb.add_geom(
        name=f'park_{int(x_park)}_{int(y_park)}',
        type=mujoco.mjtGeom.mjGEOM_BOX,
        pos=[x_park, y_park, 0.05],
        size=[sx, sy, 0.05],
        contype=0,
        conaffinity=0,
        material='park_grass',
    )
  for idx, (tx, ty) in enumerate((
      (42.0, 26.0), (58.0, 26.0), (74.0, 26.0),
      (42.0, -26.0), (58.0, -26.0), (74.0, -26.0),
      (190.0, 22.0), (215.0, 22.0), (190.0, -22.0), (215.0, -22.0),
      (470.0, 96.0), (530.0, 96.0), (590.0, 96.0), (650.0, 96.0), (710.0, 96.0),
  )):
    wb.add_geom(
        name=f'tree_trunk_{idx}',
        type=mujoco.mjtGeom.mjGEOM_CYLINDER,
        pos=[tx, ty, 2.2],
        size=[0.35, 2.2, 0.0],
        contype=0,
        conaffinity=0,
        material='tree_trunk',
    )
    wb.add_geom(
        name=f'tree_top_{idx}',
        type=mujoco.mjtGeom.mjGEOM_SPHERE,
        pos=[tx, ty, 5.6],
        size=[2.4, 0.0, 0.0],
        contype=0,
        conaffinity=0,
        material='tree_canopy',
    )

  # --- SIMPLE ARCHITECTURAL CITY SKYLINE & HERO LANDMARKS ---
  # All blocks placed with >= 14 m horizontal clearance from Harpie's flight route!
  buildings = [
      # Launchpad rear skyline backdrop (behind launch pad)
      ('back_l', -36.0, 28.0, 22.0, 22.0, 34.0, 'city_concrete_light', False),
      ('back_r', -38.0, -28.0, 24.0, 20.0, 42.0, 'city_glass_dark', True),
      ('back_c', -52.0, 0.0, 20.0, 26.0, 52.0, 'city_steel_mid', True),

      # Midtown Gateway flanking towers (x = 135..245 m, wide open central corridor)
      ('gw_l1', 140.0, 42.0, 24.0, 22.0, 58.0, 'city_glass_teal', True),
      ('gw_r1', 142.0, -42.0, 24.0, 22.0, 66.0, 'city_concrete_light', True),
      ('gw_l2', 195.0, 46.0, 26.0, 24.0, 74.0, 'city_glass_dark', True),
      ('gw_r2', 198.0, -46.0, 26.0, 24.0, 54.0, 'city_concrete_warm', False),
      ('gw_l3', 260.0, 42.0, 22.0, 20.0, 62.0, 'city_steel_mid', True),
      ('gw_r3', 260.0, -42.0, 22.0, 20.0, 68.0, 'city_glass_teal', True),

      # Skybridge twin flanking towers (x = 320 m, y = +-36 m)
      ('skybridge_l', 320.0, 36.0, 20.0, 18.0, 86.0, 'city_glass_dark', True),
      ('skybridge_r', 320.0, -36.0, 20.0, 18.0, 86.0, 'city_glass_dark', True),

      # Downtown Canyon Hero Slalom Towers (staggered cleanly around the S-turn route!)
      # Route passes at y=-20 around x=465 -> Hero Tower Alpha stands at (465, +24)
      ('canyon_alpha', 465.0, 24.0, 24.0, 22.0, 96.0, 'city_glass_teal', True),
      ('canyon_alpha_opp', 460.0, -56.0, 26.0, 24.0, 72.0, 'city_concrete_warm', True),
      # Route swings to y=+20 around x=615 -> Hero Tower Beta stands at (605, -24)
      ('canyon_beta', 605.0, -24.0, 24.0, 22.0, 108.0, 'city_glass_dark', True),
      ('canyon_beta_opp', 605.0, 50.0, 22.0, 18.0, 68.0, 'city_concrete_light', False),
      # Route swings back to y=-16 around x=700 -> Hero Tower Gamma stands at (710, +24)
      ('canyon_gamma', 710.0, 24.0, 24.0, 22.0, 88.0, 'city_steel_mid', True),
      ('canyon_gamma_opp', 715.0, -58.0, 26.0, 24.0, 78.0, 'city_glass_teal', True),

      # Outer Skyline Depth Blocks (south side y = -85..-110 m & mid blocks)
      ('outer_s1', 125.0, -90.0, 30.0, 26.0, 48.0, 'city_concrete_warm', False),
      ('outer_s2', 235.0, -92.0, 32.0, 28.0, 82.0, 'city_glass_dark', True),
      ('outer_s3', 360.0, -88.0, 28.0, 28.0, 102.0, 'city_concrete_light', True),
      ('outer_s4', 525.0, -92.0, 34.0, 28.0, 118.0, 'city_glass_teal', True),
      ('outer_s5', 675.0, -96.0, 30.0, 26.0, 92.0, 'city_steel_mid', True),
      ('outer_s6', 830.0, -96.0, 32.0, 26.0, 84.0, 'city_concrete_warm', False),
      ('outer_s7', 965.0, -68.0, 28.0, 28.0, 74.0, 'city_glass_dark', True),

      # North-side Uptown blocks (keeping the y=74 m return boulevard wide open!)
      ('outer_n1', 175.0, 106.0, 28.0, 20.0, 56.0, 'city_concrete_light', False),
      ('outer_n2', 310.0, 106.0, 30.0, 22.0, 76.0, 'city_glass_teal', True),
      ('outer_n3', 440.0, 106.0, 28.0, 20.0, 64.0, 'city_concrete_warm', False),
      ('outer_n4', 840.0, 132.0, 28.0, 22.0, 70.0, 'city_steel_mid', True),
      ('outer_n5', 1035.0, 40.0, 28.0, 28.0, 96.0, 'city_glass_dark', True),
  ]
  for name, bx, by, wx, wy, bh, bmat, stepped in buildings:
    _add_building(spec, name, bx, by, wx, wy, bh, bmat, stepped=stepped)

  # --- SKYBRIDGE OVERPASS AT x = 320 m (deck at z = 43..48 m; Harpie flies cleanly underneath at z = 25 m!) ---
  wb.add_geom(
      name='skybridge_deck',
      type=mujoco.mjtGeom.mjGEOM_BOX,
      pos=[320.0, 0.0, 45.5],
      size=[5.2, 27.0, 2.4],
      contype=1,
      conaffinity=1,
      material='city_glass_teal',
  )
  wb.add_geom(
      name='skybridge_trim_top',
      type=mujoco.mjtGeom.mjGEOM_BOX,
      pos=[320.0, 0.0, 48.2],
      size=[5.6, 27.4, 0.35],
      contype=0,
      conaffinity=0,
      material='city_trim_amber',
  )
  wb.add_geom(
      name='skybridge_trim_bot',
      type=mujoco.mjtGeom.mjGEOM_BOX,
      pos=[320.0, 0.0, 42.8],
      size=[5.6, 27.4, 0.35],
      contype=0,
      conaffinity=0,
      material='vaderland_cyan_glow',
  )

  # --- LANDMARK VADERLAND SPIRE AT (x = 850 m, y = 4 m, total height 152 m) ---
  wb.add_geom(
      name='spire_podium',
      type=mujoco.mjtGeom.mjGEOM_BOX,
      pos=[850.0, 4.0, 18.0],
      size=[16.0, 16.0, 18.0],
      contype=1,
      conaffinity=1,
      material='city_steel_mid',
  )
  wb.add_geom(
      name='spire_mid',
      type=mujoco.mjtGeom.mjGEOM_BOX,
      pos=[850.0, 4.0, 62.0],
      size=[11.5, 11.5, 26.0],
      contype=1,
      conaffinity=1,
      material='city_glass_dark',
  )
  wb.add_geom(
      name='spire_upper',
      type=mujoco.mjtGeom.mjGEOM_BOX,
      pos=[850.0, 4.0, 108.0],
      size=[7.5, 7.5, 20.0],
      contype=1,
      conaffinity=1,
      material='city_glass_teal',
  )
  wb.add_geom(
      name='spire_ring_1',
      type=mujoco.mjtGeom.mjGEOM_BOX,
      pos=[850.0, 4.0, 88.5],
      size=[12.2, 12.2, 0.7],
      contype=0,
      conaffinity=0,
      material='city_trim_amber',
  )
  wb.add_geom(
      name='spire_ring_2',
      type=mujoco.mjtGeom.mjGEOM_BOX,
      pos=[850.0, 4.0, 128.5],
      size=[8.2, 8.2, 0.7],
      contype=0,
      conaffinity=0,
      material='vaderland_cyan_glow',
  )
  wb.add_geom(
      name='spire_needle',
      type=mujoco.mjtGeom.mjGEOM_CYLINDER,
      pos=[850.0, 4.0, 141.0],
      size=[0.65, 12.0, 0.0],
      contype=0,
      conaffinity=0,
      material='vaderland_cyan_glow',
  )

  # --- FLIGHT CORRIDOR VISUAL GATES ALONG THE KEY MILESTONES ---
  gate_specs = (
      ('gate_transition', (65.0, 0.0, 32.0), 0.0, 9.5, True),
      ('gate_midtown', (175.0, 0.0, 31.0), 0.0, 10.0, False),
      ('gate_skybridge', (320.0, 0.0, 25.0), 0.0, 9.5, True),
      ('gate_canyon_1', (465.0, -20.0, 34.0), 0.12, 10.0, False),
      ('gate_canyon_2', (615.0, 20.0, 34.0), -0.10, 10.0, False),
      ('gate_spire_turn', (895.0, -42.0, 56.0), 0.85, 11.5, True),
      ('gate_return', (520.0, 74.0, 40.0), math.pi, 10.5, False),
  )
  for gname, gpos, gyaw, grad, gamber in gate_specs:
    _add_waypoint_gate(spec, gname, gpos, gyaw, radius=grad, is_amber=gamber)
