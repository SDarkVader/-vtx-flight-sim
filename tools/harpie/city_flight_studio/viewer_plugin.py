"""Viewer-thread Aerospace Telemetry HUD, Smooth Heading Chase Cam, Exhaust Plumes & 3D Vectors."""

from __future__ import annotations

import math
import messages as user_messages
import mujoco
from mujoco.studio import messages
from mujoco.studio import plugin
from mujoco.studio import ux
from mujoco.studio.app import plugins as app_plugins
import numpy as np

imgui = app_plugins.imgui


def _connector_geom(p0, p1, radius: float, rgba, geom_type=mujoco.mjtGeom.mjGEOM_CAPSULE) -> mujoco.MjvGeom:
  g = mujoco.MjvGeom()
  mujoco.mjv_initGeom(
      g,
      geom_type,
      np.zeros(3, dtype=np.float64),
      np.zeros(3, dtype=np.float64),
      np.eye(3, dtype=np.float64).ravel(),
      np.array(rgba, dtype=np.float32),
  )
  mujoco.mjv_connector(
      g,
      geom_type,
      radius,
      np.array(p0, dtype=np.float64),
      np.array(p1, dtype=np.float64),
  )
  return g


def _sphere_geom(pos, radius: float, rgba) -> mujoco.MjvGeom:
  g = mujoco.MjvGeom()
  mujoco.mjv_initGeom(
      g,
      mujoco.mjtGeom.mjGEOM_SPHERE,
      np.array([radius, 0.0, 0.0], dtype=np.float64),
      np.array(pos, dtype=np.float64),
      np.eye(3, dtype=np.float64).ravel(),
      np.array(rgba, dtype=np.float32),
  )
  return g


def _wrap_deg(a: float) -> float:
  return (a + 180.0) % 360.0 - 180.0


class ViewerPlugin(plugin.ViewerPlugin):
  """Interactive Harpie Vaderland City Flight HUD + Dynamic Chase Camera."""

  cam_mode_idx: int = 0
  cam_modes: tuple[str, ...] = (
      'Dynamic Chase',
      'Hero 3/4 Nose',
      'Wingman Side',
      'Skyline Overview',
      'Free Orbit',
  )

  paused: bool = False
  auto_loop: bool = True
  cruise_speed_scale: float = 1.0
  show_plumes: bool = True
  show_trail: bool = True
  show_vectors: bool = True
  window_open: bool = True

  _camera_initialized: bool = False
  _smooth_az_deg: float = 148.0
  _smooth_el_deg: float = -16.0
  _smooth_dist: float = 6.2

  telemetry: user_messages.CityFlightTelemetry = user_messages.CityFlightTelemetry()

  def _send_command(self) -> None:
    self.viewer.send_to_sim(
        user_messages.FlightCommand(
            paused=self.paused,
            auto_loop=self.auto_loop,
            cruise_speed_scale=self.cruise_speed_scale,
        )
    )

  def _jump_phase(self, target_phase: str) -> None:
    self.viewer.send_to_sim(user_messages.MissionJumpEvent(target_phase=target_phase))

  def _bind_tracking_body(self) -> bool:
    try:
      root_id = self.viewer.model.body('harpie_harpie_vaderland').id
    except Exception:
      return False
    cam = self.viewer.camera
    cam.type = mujoco.mjtCamera.mjCAMERA_TRACKING
    cam.trackbodyid = root_id
    self.viewer.camera_index = ux.TRACKING_CAMERA_IDX
    return True

  def _update_camera(self) -> None:
    if not self._bind_tracking_body():
      return
    cam = self.viewer.camera
    mode = self.cam_modes[self.cam_mode_idx]
    if mode == 'Free Orbit':
      if not self._camera_initialized:
        cam.azimuth = 148.0
        cam.elevation = -16.0
        cam.distance = 6.5
        self._camera_initialized = True
      return

    t = self.telemetry
    hdg = t.heading_deg
    wb = t.wingborne_pct / 100.0

    # MuJoCo camera azimuth: 0 deg looks toward +X (camera sits at -X behind tail when heading=0)
    if mode == 'Dynamic Chase':
      if t.phase in ('PREFLIGHT', 'TAKEOFF'):
        # Hero launchpad 3/4 view pulling smoothly behind Harpie during climbout
        target_az = hdg - 36.0 * (1.0 - wb)
        target_el = -14.0
        target_dist = 6.2 + 2.2 * wb
      elif t.phase == 'TRANSITION':
        # Slightly offset 3/4 rear-side angle to showcase the dramatic pitch-over!
        target_az = hdg - 28.0
        target_el = -13.0
        target_dist = 7.6
      else:
        # Smooth tail-chase behind Harpie weaving through the city canyon
        target_az = hdg - 10.0 - 0.35 * t.roll_deg
        target_el = -13.5
        target_dist = 8.4
    elif mode == 'Hero 3/4 Nose':
      target_az = hdg + 152.0
      target_el = -10.0
      target_dist = 5.4
    elif mode == 'Wingman Side':
      target_az = hdg - 88.0
      target_el = -8.0
      target_dist = 7.4
    else:  # Skyline Overview
      target_az = hdg - 26.0
      target_el = -28.0
      target_dist = 24.0

    if not self._camera_initialized:
      self._smooth_az_deg = target_az
      self._smooth_el_deg = target_el
      self._smooth_dist = target_dist
      self._camera_initialized = True
    else:
      # Critically-damped smooth angular chase so camera glides effortlessly around turns
      d_az = _wrap_deg(target_az - self._smooth_az_deg)
      self._smooth_az_deg = (self._smooth_az_deg + 0.08 * d_az) % 360.0
      self._smooth_el_deg += 0.08 * (target_el - self._smooth_el_deg)
      self._smooth_dist += 0.06 * (target_dist - self._smooth_dist)

    cam.azimuth = self._smooth_az_deg
    cam.elevation = self._smooth_el_deg
    cam.distance = self._smooth_dist

  @messages.handler
  def on_hot_reload(self, event: messages.HotReloadEvent) -> None:
    if self in event.plugins:
      self.telemetry = user_messages.CityFlightTelemetry()
      self._camera_initialized = False

  @messages.handler
  def on_post_model(self, event: messages.PostModelEvent) -> None:
    del event
    self._camera_initialized = False
    self._update_camera()

  @messages.handler
  def on_telemetry(self, snapshot: user_messages.CityFlightTelemetry) -> None:
    self.telemetry = snapshot

  @messages.handler
  def on_update(self, event: messages.UpdateEvent) -> None:
    del event
    t = self.telemetry
    if not isinstance(t, user_messages.CityFlightTelemetry):
      return
    self._update_camera()

    extras: list[mujoco.MjvGeom] = []

    # 1. Twin dynamic glowing micro-turbojet exhaust plumes
    if self.show_plumes:
      for pl in t.plumes:
        orig = np.array(pl.origin, dtype=np.float64)
        d = np.array(pl.direction, dtype=np.float64)
        outer_len = 0.28 + 1.35 * pl.intensity
        inner_len = 0.14 + 0.62 * pl.intensity
        extras.append(
            _connector_geom(
                orig,
                orig + d * outer_len,
                0.042 + 0.025 * pl.intensity,
                [1.0, 0.42, 0.06, 0.62],
                mujoco.mjtGeom.mjGEOM_CAPSULE,
            )
        )
        extras.append(
            _connector_geom(
                orig,
                orig + d * inner_len,
                0.024 + 0.012 * pl.intensity,
                [1.0, 0.92, 0.68, 0.92],
                mujoco.mjtGeom.mjGEOM_CAPSULE,
            )
        )

    # 2. Glowing Vaderland turquoise flight path trail ribbon
    if self.show_trail and len(t.trail_points) >= 2:
      pts = t.trail_points
      n_seg = len(pts) - 1
      for i in range(n_seg):
        age = (i + 1) / float(n_seg)  # 0 = oldest, 1 = newest
        alpha = 0.10 + 0.65 * (age ** 1.4)
        rad = 0.04 + 0.06 * age
        extras.append(
            _connector_geom(
                pts[i],
                pts[i + 1],
                rad,
                [0.32, 0.94, 0.82, alpha],
                mujoco.mjtGeom.mjGEOM_CAPSULE,
            )
        )

    # 3. Real-time 3D aerodynamic lift, thrust, velocity & per-limb airflow vectors
    if self.show_vectors:
      for v in t.vectors:
        if v.kind == 'lift':
          extras.append(_connector_geom(v.origin, v.tip, 0.024, [0.12, 0.88, 1.0, 0.92], mujoco.mjtGeom.mjGEOM_ARROW))
        elif v.kind == 'thrust':
          extras.append(_connector_geom(v.origin, v.tip, 0.022, [1.0, 0.46, 0.08, 0.92], mujoco.mjtGeom.mjGEOM_ARROW))
        elif v.kind == 'velocity':
          extras.append(_connector_geom(v.origin, v.tip, 0.018, [0.35, 0.98, 0.45, 0.88], mujoco.mjtGeom.mjGEOM_ARROW))
        elif v.kind == 'limb_aero':
          extras.append(_connector_geom(v.origin, v.tip, 0.012, [0.98, 0.28, 0.85, 0.85], mujoco.mjtGeom.mjGEOM_ARROW))
      extras.append(_sphere_geom(t.com_pos, 0.055, [0.22, 0.96, 0.42, 0.88]))

    self.viewer.extra_geoms = extras

  @messages.handler
  def on_build_gui(self, event: messages.BuildGuiEvent) -> None:
    del event
    if not self.window_open:
      return
    expanded, self.window_open = imgui.Begin(
        'HARPIE VADERLAND — City Flight Telemetry###HarpieCityFlight', self.window_open
    )
    try:
      if not expanded:
        return
      t = self.telemetry
      if not isinstance(t, user_messages.CityFlightTelemetry):
        imgui.TextUnformatted('Connecting to 400 Hz Harpie City Flight Simulator...')
        return

      # --- MISSION PHASE HEADER ---
      imgui.TextUnformatted(f'PHASE: {t.phase}   |   T+{t.mission_time_s:5.1f} s')
      imgui.TextUnformatted(t.phase_detail)
      imgui.TextUnformatted(
          f'Next: {t.next_waypoint}   |   Dist: {t.distance_m:5.0f} m   |   Route: {t.route_progress_pct:4.1f}%'
      )
      imgui.ProgressBar(
          t.route_progress_pct / 100.0,
          imgui.Vec2(-1.0, 14.0),
          f'Route {t.route_progress_pct:4.1f}%',
      )
      imgui.Separator()

      # --- MISSION CONTROLS ---
      if imgui.Button('Restart Full Mission'):
        self._jump_phase('preflight')
      imgui.SameLine()
      if imgui.Button('Takeoff'):
        self._jump_phase('takeoff')
      imgui.SameLine()
      if imgui.Button('Transition'):
        self._jump_phase('transition')
      imgui.SameLine()
      if imgui.Button('City Flight'):
        self._jump_phase('city_flight')

      p_label = 'Resume' if self.paused else 'Pause'
      if imgui.Button(p_label):
        self.paused = not self.paused
        self._send_command()
      imgui.SameLine()
      changed_loop, self.auto_loop = imgui.Checkbox('Auto-Loop', self.auto_loop)
      if changed_loop:
        self._send_command()

      changed_spd, self.cruise_speed_scale = imgui.SliderFloat(
          'Cruise Speed Scale', self.cruise_speed_scale, 0.75, 1.25, '%.2fx'
      )
      if changed_spd:
        self._send_command()

      # Camera selector
      changed_cam, self.cam_mode_idx = imgui.Combo(
          'Camera', self.cam_mode_idx, list(self.cam_modes)
      )
      if changed_cam:
        self._camera_initialized = False

      _, self.show_plumes = imgui.Checkbox('Jet Plumes', self.show_plumes)
      imgui.SameLine()
      _, self.show_trail = imgui.Checkbox('Flight Trail', self.show_trail)
      imgui.SameLine()
      _, self.show_vectors = imgui.Checkbox('Aero Vectors', self.show_vectors)
      imgui.Separator()

      # --- PRIMARY FLIGHT DISPLAY (PFD) ---
      imgui.TextUnformatted('PRIMARY FLIGHT INSTRUMENTATION')
      imgui.TextUnformatted(f'Airspeed : {t.airspeed_m_s:5.1f} m/s  ({t.airspeed_kt:5.1f} kt)')
      imgui.TextUnformatted(f'Alt AGL  : {t.altitude_agl_m:5.1f} m    |  V/S : {t.climb_rate_m_s:+5.1f} m/s')
      imgui.TextUnformatted(
          f'Pitch    : {t.pitch_deg:5.1f} deg (0=Up, 90=Prone)  |  Roll: {t.roll_deg:+5.1f} deg'
      )
      imgui.TextUnformatted(
          f'Heading  : {t.heading_deg:5.1f} deg  |  AoA: {t.alpha_deg:+5.1f} deg  |  Beta: {t.beta_deg:+4.1f} deg'
      )
      imgui.TextUnformatted(
          f'Load     : {t.g_load:4.2f} G     |  q_dyn: {t.q_dyn_pa:6.0f} Pa  |  L/D: {t.lift_to_drag:4.2f}'
      )
      imgui.Separator()

      # --- PROPULSION & VTOL -> WINGBORNE TRANSITION ---
      imgui.TextUnformatted('PROPULSION & WINGBORNE TRANSITION')
      imgui.ProgressBar(
          t.wingborne_pct / 100.0,
          imgui.Vec2(-1.0, 16.0),
          f'Wingborne Lift Share: {t.wingborne_pct:5.1f}%',
      )
      imgui.TextUnformatted(
          f'Throttle : {t.throttle_pct:5.1f}%  |  Thrust L/R: {t.thrust_left_n:5.0f} / {t.thrust_right_n:5.0f} N'
      )
      imgui.TextUnformatted(
          f'Wing Lift: {t.wing_lift_n:6.0f} N  |  Jet Vert: {t.jet_vertical_n:6.0f} N  |  Drag: {t.wing_drag_n:5.0f} N'
      )
      imgui.TextUnformatted(f'Fuel Rem : {t.fuel_kg:4.2f} kg   |  Total Mass: {t.total_mass_kg:6.2f} kg')
      imgui.Separator()

      # --- CONTROLS & ARTICULATED PILOT POSTURE ---
      imgui.TextUnformatted(f'CONTROLS & ARTICULATION  ({t.posture_mode})')
      imgui.TextUnformatted(
          f'Elevons L/R : {t.elevon_left_deg:+5.1f} / {t.elevon_right_deg:+5.1f} deg   |  TVC P/Y: {t.tvc_pitch_deg:+5.1f} / {t.tvc_yaw_deg:+4.1f} deg'
      )
      imgui.TextUnformatted(
          f'Neck Gaze   : {t.neck_pitch_deg:+5.1f} deg  |  Shldr P/A: {t.shoulder_pitch_l_deg:+5.1f} / {t.shoulder_abduct_l_deg:+5.1f} deg'
      )
      imgui.TextUnformatted(
          f'Elbow / Hip / Knee: {t.elbow_l_deg:+5.1f} / {t.hip_l_deg:+5.1f} / {t.knee_l_deg:+5.1f} deg'
      )
      imgui.Separator()

      # --- 400 HZ COMPOSITE INERTIA & MUNK MOMENTS ---
      imgui.TextUnformatted(
          f'400 HZ DYNAMICS  |  Step: {t.step_time_us:5.0f} us  |  RTF: {t.realtime_factor:4.2f}x  |  ncon: {t.ncon}'
      )
      imgui.TextUnformatted(
          f'I_c (kg*m2) : Ixx={t.ixx_kg_m2:5.2f}  Iyy={t.iyy_kg_m2:5.2f}  Izz={t.izz_kg_m2:5.2f}  Ixz={t.ixz_kg_m2:+5.2f}'
      )
      imgui.TextUnformatted(
          f'Munk Moment : Pitch={t.munk_pitch_nm:+6.2f} N*m   |   Yaw={t.munk_yaw_nm:+6.2f} N*m'
      )
    finally:
      imgui.End()
