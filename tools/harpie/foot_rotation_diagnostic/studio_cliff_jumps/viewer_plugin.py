"""Viewer-thread Dear ImGui + Auto-Tracking Camera + 3D Wing/Limb Aero Vector plugin."""

from __future__ import annotations

import messages as user_messages
import mujoco
from mujoco.studio import messages
from mujoco.studio import plugin
from mujoco.studio import ux
from mujoco.studio.app import plugins as app_plugins
import numpy as np

imgui = app_plugins.imgui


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


class ViewerPlugin(plugin.ViewerPlugin):
  """33-DOF articulated Harpie 5-jump viewer with interactive body/arm controls & force vectors."""

  jump_idx: int = 0
  jump_types: tuple[str, ...] = (
      'running_base_jump',
      'standing_step_off',
      'tuck_dive_extension',
      'backflip_recovery',
      'crosswind_banked_exit',
  )
  jump_labels: tuple[str, ...] = (
      '1. Running Cliff Launch -> Swan Dive -> Pullout',
      '2. Vertical Standing Step-Off (Zero Push)',
      '3. Head-First Tuck Dive -> Mid-Air Extension',
      '4. Back-Flip Somersault -> Spread-Eagle + TVC Recovery',
      '5. 10 m/s Crosswind Banked Turn Launch',
  )

  cam_preset_idx: int = 0
  cam_presets: tuple[tuple[str, float, float, float], ...] = (
      ('3/4 Chase', 128.0, -14.0, 4.6),
      ('Side Profile', 90.0, -4.0, 5.0),
      ('Rear / Wings & Nozzles', 0.0, -14.0, 4.2),
      ('Top-Down Planform', 90.0, -76.0, 5.8),
  )

  arm_extension: float = 0.55
  arm_asymmetry: float = 0.0
  leg_straddle: float = 0.35
  muscle_compliance: float = 0.55
  follow_jumper: bool = True
  use_cambered_aerofoils: bool = True
  show_wing_vectors: bool = True
  show_limb_vectors: bool = True
  show_pivot_markers: bool = True
  auto_loop_s: float = 16.0
  window_open: bool = True
  _camera_initialized: bool = False

  telemetry: user_messages.JumpTelemetry = user_messages.JumpTelemetry()

  def _apply_tracking_camera(self, snap_angles: bool = True) -> None:
    try:
      root_id = self.viewer.model.body('harpie_harpie_zipline_concept').id
    except Exception:
      return
    cam = self.viewer.camera
    cam.type = mujoco.mjtCamera.mjCAMERA_TRACKING
    cam.trackbodyid = root_id
    self.viewer.camera_index = ux.TRACKING_CAMERA_IDX
    if snap_angles:
      _, az, el, dist = self.cam_presets[self.cam_preset_idx]
      cam.azimuth = az
      cam.elevation = el
      cam.distance = dist
    self._camera_initialized = True

  @messages.handler
  def on_hot_reload(self, event: messages.HotReloadEvent) -> None:
    if self in event.plugins:
      self.telemetry = user_messages.JumpTelemetry()
      self._camera_initialized = False

  @messages.handler
  def on_post_model(self, event: messages.PostModelEvent) -> None:
    del event
    if self.follow_jumper:
      self._apply_tracking_camera(snap_angles=True)

  @messages.handler
  def on_telemetry(self, snapshot: user_messages.JumpTelemetry) -> None:
    self.telemetry = snapshot

  def _send_config(self) -> None:
    self.viewer.send_to_sim(
        user_messages.JumpConfig(
            jump_type=self.jump_types[self.jump_idx],
            arm_extension=self.arm_extension,
            arm_asymmetry=self.arm_asymmetry,
            leg_straddle=self.leg_straddle,
            muscle_compliance=self.muscle_compliance,
            use_cambered_aerofoils=self.use_cambered_aerofoils,
            auto_loop_s=self.auto_loop_s,
        )
    )

  @messages.handler
  def on_update(self, event: messages.UpdateEvent) -> None:
    del event
    if self.follow_jumper and not self._camera_initialized:
      self._apply_tracking_camera(snap_angles=True)

    t = self.telemetry
    if not isinstance(t, user_messages.JumpTelemetry):
      return

    extras = []
    for fv in t.force_vectors:
      if fv.kind == 'wing_aero' and self.show_wing_vectors:
        extras.append(_connector_geom(fv.origin, fv.tip, 0.020, [0.10, 0.85, 1.0, 0.92], mujoco.mjtGeom.mjGEOM_ARROW))
      elif fv.kind == 'winglet' and self.show_wing_vectors:
        extras.append(_connector_geom(fv.origin, fv.tip, 0.015, [0.28, 0.96, 0.68, 0.88], mujoco.mjtGeom.mjGEOM_ARROW))
      elif fv.kind == 'thrust' and self.show_wing_vectors:
        extras.append(_connector_geom(fv.origin, fv.tip, 0.026, [1.0, 0.36, 0.06, 0.95], mujoco.mjtGeom.mjGEOM_ARROW))
      elif fv.kind == 'limb_aero' and self.show_limb_vectors:
        # Magenta-gold arrows showing real airflow drag/lift acting directly ON the human arms & legs!
        extras.append(_connector_geom(fv.origin, fv.tip, 0.013, [0.98, 0.25, 0.85, 0.90], mujoco.mjtGeom.mjGEOM_ARROW))

    if self.show_pivot_markers and t.total_mass_kg > 0.0:
      extras.append(_sphere_geom(t.subtree_com, 0.065, [0.15, 0.95, 0.35, 0.90]))
      extras.append(_sphere_geom(t.xpos, 0.055, [0.95, 0.22, 0.22, 0.90]))
      extras.append(_connector_geom(t.xpos, t.subtree_com, 0.010, [0.98, 0.85, 0.15, 0.75]))

    self.viewer.extra_geoms = extras

  @messages.handler
  def on_build_gui(self, event: messages.BuildGuiEvent) -> None:
    del event
    if not self.window_open:
      return
    expanded, self.window_open = imgui.Begin(
        'Harpie 33-DOF Articulated Jump & Wingsuit Lab###HarpieFootDiag', self.window_open
    )
    try:
      if not expanded:
        return
      t = self.telemetry
      if not isinstance(t, user_messages.JumpTelemetry):
        imgui.TextUnformatted('Waiting for 33-DOF flight telemetry...')
        return

      imgui.TextUnformatted(f'MuJoCo {t.mujoco_version} | {t.internal_dofs} internal DOFs + 6-DOF free | t={t.sim_time:5.2f}s')
      imgui.TextUnformatted(f'Phase: {t.phase} | Alt: {t.altitude_m:5.1f}m (drop {t.drop_m:5.1f}m) | V={t.airspeed_m_s:4.1f}m/s | G={t.pilot_g_total:.2f}g')
      imgui.Separator()

      imgui.TextUnformatted('500 m Cliff Jump Type (Real Solver Physics):')
      changed = False
      for idx, label in enumerate(self.jump_labels):
        if imgui.RadioButton(f'{label}##jump', self.jump_idx == idx):
          if self.jump_idx != idx:
            self.jump_idx = idx
            changed = True

      if imgui.Button('Jump Again (500 m Cliff)'):
        self.viewer.send_to_sim(user_messages.RestartJumpEvent())
        if self.follow_jumper:
          self._apply_tracking_camera(snap_angles=True)

      imgui.Separator()
      imgui.TextUnformatted('Live Pilot Body & Wingsuit Control Interactions:')
      c1, self.arm_extension = imgui.SliderFloat('Arm Extension / Wingsuit Flare', self.arm_extension, 0.0, 1.0)
      c2, self.arm_asymmetry = imgui.SliderFloat('Asymmetric Arm Flare (L <-> R)', self.arm_asymmetry, -1.0, 1.0)
      c3, self.leg_straddle = imgui.SliderFloat('Leg Straddle / Track Width', self.leg_straddle, 0.0, 1.0)
      c4, self.muscle_compliance = imgui.SliderFloat('Body Muscle Compliance (Wind Yield)', self.muscle_compliance, 0.0, 1.0)
      changed = changed or c1 or c2 or c3 or c4

      imgui.Separator()
      imgui.TextUnformatted('Tracking Camera:')
      for idx, (cname, _, _, _) in enumerate(self.cam_presets):
        if idx > 0:
          imgui.SameLine()
        if imgui.Button(f'{cname}##cam'):
          self.cam_preset_idx = idx
          self.follow_jumper = True
          self._apply_tracking_camera(snap_angles=True)

      cf, self.follow_jumper = imgui.Checkbox('Auto-track jumper body', self.follow_jumper)
      if cf and self.follow_jumper:
        self._apply_tracking_camera(snap_angles=False)
      ca, self.use_cambered_aerofoils = imgui.Checkbox('Sculpted MH 60 Reflex Aerofoils', self.use_cambered_aerofoils)
      cl, self.auto_loop_s = imgui.SliderFloat('Auto-loop jump (s)', self.auto_loop_s, 6.0, 25.0)
      changed = changed or ca or cl
      if changed:
        self._send_config()

      _, self.show_wing_vectors = imgui.Checkbox('Wing Lift/Drag (cyan) & TVC Plumes (orange)', self.show_wing_vectors)
      _, self.show_limb_vectors = imgui.Checkbox('Per-Limb Body Airload Forces (magenta)', self.show_limb_vectors)
      _, self.show_pivot_markers = imgui.Checkbox('COM (green) vs Foot xpos (red) Markers', self.show_pivot_markers)

      imgui.Separator()
      imgui.TextUnformatted(f'Pitch: {t.pitch_deg:+6.1f} | Roll: {t.roll_deg:+5.1f} | Alpha: {t.alpha_deg:+5.1f} deg | |w|={t.omega_mag:.2f} r/s')
      imgui.TextUnformatted(f'Wing Aero: {t.total_aero_n:6.1f} N | Limb Airload: {t.limb_aero_n:5.1f} N | TVC Thrust: {t.total_thrust_n:5.1f} N')
      imgui.TextUnformatted(f'Wingsuit Flex: Dihedral L/R={t.wing_flex_l_deg:+.1f}/{t.wing_flex_r_deg:+.1f} deg | Sweep={t.wing_sweep_l_deg:+.1f} deg')
      imgui.TextUnformatted(f'Control Surfaces: Elevons L/R={t.elevon_left_deg:+.1f}/{t.elevon_right_deg:+.1f} deg | TVC Pitch={t.tvc_pitch_deg:+.1f} deg')
      imgui.TextUnformatted(f'Pilot Joints: Neck P/Y={t.neck_pitch_deg:+.0f}/{t.neck_yaw_deg:+.0f} ShldrAbd L/R={t.shldr_abd_l_deg:+.0f}/{t.shldr_abd_r_deg:+.0f} Elbow={t.elbow_l_deg:+.0f}')
      imgui.TextUnformatted(f'Legs: Hip P/Abd={t.hip_l_deg:+.0f}/{t.hip_abd_l_deg:+.0f} Knee={t.knee_l_deg:+.0f} deg | COM shift={t.com_shift_mm:4.1f} mm')
      imgui.Separator()
      imgui.TextUnformatted(f'400 Hz Inertia I_com (body): Ixx={t.ixx_kg_m2:5.2f} Iyy={t.iyy_kg_m2:5.2f} Izz={t.izz_kg_m2:5.2f} Ixz={t.ixz_kg_m2:+.2f} kg*m^2')
      imgui.TextUnformatted(f'400 Hz Dynamic Munk (L={t.eff_body_len_m:.2f}m, k2-k1={t.munk_k_diff:.3f}): Pitch={t.munk_pitch_nm:+6.1f} Yaw={t.munk_yaw_nm:+5.1f} Nm')
      imgui.TextUnformatted(f'400 Hz Solver Speed: {t.step_time_us:5.0f} us/step (budget 2500 us) | Real-Time Factor: {t.realtime_factor:4.1f}x')
      imgui.TextUnformatted(f'ICR dist -> COM: {t.icr_dist_com_m:.4f} m | -> Feet: {t.icr_dist_feet_m:.4f} m (Feet rel-COM={t.v_feet_rel_com_m_s:.2f} m/s)')
    finally:
      imgui.End()
