"""Shared message contracts for the Harpie Vaderland City Flight Simulator."""

from __future__ import annotations

import dataclasses
try:
  from mujoco.studio import messages
except ImportError:  # Allows headless pytest/CI execution without mujoco-studio
  class _FallbackMessages:
    class Snapshot:
      pass

    class Event:
      pass

    @staticmethod
    def handler(fn):
      return fn

  messages = _FallbackMessages()


@dataclasses.dataclass(frozen=True)
class FlightCommand(messages.Snapshot):
  """UI -> sim configuration and playback controls."""

  paused: bool = False
  auto_loop: bool = True
  cruise_speed_scale: float = 1.0  # 0.75 .. 1.25


@dataclasses.dataclass(frozen=True)
class MissionJumpEvent(messages.Event):
  """UI -> sim event to restart or jump directly into a mission phase."""

  target_phase: str = 'preflight'  # 'preflight' | 'takeoff' | 'transition' | 'city_flight'


@dataclasses.dataclass(frozen=True)
class Vector3D:
  origin: tuple[float, float, float]
  tip: tuple[float, float, float]
  kind: str  # 'lift' | 'drag' | 'thrust' | 'velocity' | 'limb_aero'


@dataclasses.dataclass(frozen=True)
class NozzlePlume:
  origin: tuple[float, float, float]
  direction: tuple[float, float, float]  # unit exhaust direction (opposite thrust)
  intensity: float  # 0..1


@dataclasses.dataclass(frozen=True)
class CityFlightTelemetry(messages.Snapshot):
  """sim -> UI live 400 Hz flight, propulsion, articulation, and dynamics telemetry."""

  # Mission state
  phase: str = 'PREFLIGHT'
  phase_detail: str = 'Standing on VTX Launch Pad — turbine spool-up'
  mission_time_s: float = 0.0
  distance_m: float = 0.0
  route_progress_pct: float = 0.0
  next_waypoint: str = 'WP-1 Climb Gate'
  paused: bool = False

  # Primary Flight Display (PFD)
  airspeed_m_s: float = 0.0
  airspeed_kt: float = 0.0
  altitude_agl_m: float = 0.0
  climb_rate_m_s: float = 0.0
  pitch_deg: float = 0.0       # 0 deg = upright standing, ~82 deg = prone level flight
  flight_pitch_deg: float = 0.0  # flight-path / nose pitch above horizon in prone convention
  roll_deg: float = 0.0
  heading_deg: float = 0.0
  alpha_deg: float = 0.0
  beta_deg: float = 0.0
  g_load: float = 1.0
  q_dyn_pa: float = 0.0
  lift_to_drag: float = 0.0

  # Propulsion & VTOL -> Wingborne Transition
  throttle_pct: float = 0.0
  thrust_left_n: float = 0.0
  thrust_right_n: float = 0.0
  thrust_total_n: float = 0.0
  wing_lift_n: float = 0.0
  wing_drag_n: float = 0.0
  jet_vertical_n: float = 0.0
  wingborne_pct: float = 0.0   # 0% = pure VTOL jet-borne, 100% = full wingborne flight
  fuel_kg: float = 4.0

  # Control surfaces & pilot articulation
  elevon_left_deg: float = 0.0
  elevon_right_deg: float = 0.0
  tvc_pitch_deg: float = 0.0
  tvc_yaw_deg: float = 0.0
  neck_pitch_deg: float = 0.0
  shoulder_pitch_l_deg: float = 0.0
  shoulder_abduct_l_deg: float = 0.0
  elbow_l_deg: float = 0.0
  hip_l_deg: float = 0.0
  knee_l_deg: float = 0.0
  posture_mode: str = 'Takeoff Stance'

  # 400 Hz Articulated Dynamics (Composite Inertia Tensor & Max Munk Moments)
  total_mass_kg: float = 113.0
  ixx_kg_m2: float = 0.0
  iyy_kg_m2: float = 0.0
  izz_kg_m2: float = 0.0
  ixz_kg_m2: float = 0.0
  munk_pitch_nm: float = 0.0
  munk_yaw_nm: float = 0.0
  step_time_us: float = 0.0
  realtime_factor: float = 0.0
  solver_hz: float = 400.0
  ncon: int = 0

  # 3D world-space markers & overlays for viewer
  com_pos: tuple[float, float, float] = (0.0, 0.0, 1.4)
  root_pos: tuple[float, float, float] = (0.0, 0.0, 0.4)
  vel_world: tuple[float, float, float] = (0.0, 0.0, 0.0)
  trail_points: tuple[tuple[float, float, float], ...] = ()
  plumes: tuple[NozzlePlume, ...] = ()
  vectors: tuple[Vector3D, ...] = ()
