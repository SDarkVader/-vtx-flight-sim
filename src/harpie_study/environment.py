"""MuJoCo runtime environment verification & physical BASE-jump test environments.

Ensures MuJoCo is running the exact pinned version (3.17.0) with MjSpec, SI units,
implicitfast solver, elliptic contact cones, ISA altitude-varying atmosphere (density,
temperature, speed of sound, Sutherland dynamic viscosity, pressure ratio), wind/gust
field, and the surveyed Northwest Cirque and synthetic proving cliffs.
"""
from __future__ import annotations

from dataclasses import dataclass
import math
import sys

import mujoco
import numpy as np

from vtx.aircraft import DT
from vtx.atmosphere import standard_air_density
from vtx.cirque_stage import (
    AIRBORNE_ROUTE, ARRIVAL_GROUND_M, LEDGE_BOTTOM_M, LEDGE_HALF_M, LEDGE_ID,
    LEDGE_TOP_M, LEDGE_XY, CirqueStage,
)


EXPECTED_MUJOCO_VERSION = "3.17.0"
GRAVITY_M_S2 = 9.80665
SIM_TIMESTEP_S = DT
RHO_SL_KG_M3 = 1.225000018124288


@dataclass(frozen=True)
class AtmosphereState:
    altitude_m: float
    density_kg_m3: float
    density_ratio_sigma: float
    temperature_k: float
    pressure_pa: float
    speed_of_sound_m_s: float
    dynamic_viscosity_pa_s: float


@dataclass(frozen=True)
class CliffEnvironmentConfig:
    """High-relief BASE-jump cliff & valley proving environment."""

    env_id: str
    label: str
    ledge_center_xy_m: tuple[float, float]
    ledge_top_z_m: float
    ledge_half_xy_m: tuple[float, float]
    ledge_thickness_m: float
    cliff_face_x_m: float | None   # East edge of the synthetic cliff
    valley_floor_z_m: float
    valley_extent_x_m: tuple[float, float]
    valley_extent_y_m: tuple[float, float]
    steady_wind_enu_m_s: tuple[float, float, float] = (0.0, 0.0, 0.0)
    gust_amplitude_enu_m_s: tuple[float, float, float] = (0.0, 0.0, 0.0)
    gust_start_s: float = 0.0
    gust_duration_s: float = 0.0
    launch_heading_rad: float = 0.0
    terrain_world: CirqueStage | None = None

    @property
    def vertical_relief_m(self) -> float:
        return self.ledge_top_z_m - self.valley_floor_z_m

    @property
    def launch_direction_enu(self) -> tuple[float, float]:
        return math.cos(self.launch_heading_rad), math.sin(self.launch_heading_rad)

    @property
    def launch_edge_downrange_m(self) -> float:
        return 1.0 / max(abs(unit) / half for unit, half in zip(self.launch_direction_enu, self.ledge_half_xy_m))

    @property
    def launch_spawn_xy_m(self) -> tuple[float, float]:
        east, north = self.ledge_center_xy_m
        u_east, u_north = self.launch_direction_enu
        distance = self.launch_edge_downrange_m - 1.35
        return east + distance * u_east, north + distance * u_north

    def launch_downrange_m(self, east: float, north: float) -> float:
        center_east, center_north = self.ledge_center_xy_m
        u_east, u_north = self.launch_direction_enu
        return (east - center_east) * u_east + (north - center_north) * u_north

    @property
    def survey_obstacle_bounds_m(self) -> tuple[float, float, float, float]:
        """East and north intervals retaining native obstacle collision in the Cirque."""
        points = (self.ledge_center_xy_m, *AIRBORNE_ROUTE)
        east = [point[0] for point in points]
        north = [point[1] for point in points]
        margin = 1000.0
        return min(east) - margin, max(east) + margin, min(north) - margin, max(north) + margin

    def survey_obstacles(self) -> tuple[dict, ...]:
        if self.terrain_world is None:
            return ()
        east_min, east_max, north_min, north_max = self.survey_obstacle_bounds_m
        obstacles = []
        for obstacle in self.terrain_world.obstacles:
            east, north, _ = obstacle["center"]
            half_east, half_north, _ = obstacle["half"]
            if (obstacle["id"] != LEDGE_ID
                    and east + half_east >= east_min and east - half_east <= east_max
                    and north + half_north >= north_min and north - half_north <= north_max):
                obstacles.append(obstacle)
        return tuple(obstacles)


def northwest_cirque_environment(
    steady_wind_enu_m_s: tuple[float, float, float] = (0.0, 0.0, 0.0),
    gust_amplitude_enu_m_s: tuple[float, float, float] = (0.0, 0.0, 0.0),
    gust_start_s: float = 0.0,
    gust_duration_s: float = 0.0,
) -> CliffEnvironmentConfig:
    """The surveyed Vaderland Northwest Cirque, in world east, north and MSL metres."""
    launch_east, launch_north = LEDGE_XY
    exit_east, exit_north, _ = AIRBORNE_ROUTE[0]
    world = CirqueStage()
    return CliffEnvironmentConfig(
        env_id=world.environment_key,
        label=world.label,
        ledge_center_xy_m=LEDGE_XY,
        ledge_top_z_m=LEDGE_TOP_M,
        ledge_half_xy_m=(LEDGE_HALF_M, LEDGE_HALF_M),
        ledge_thickness_m=LEDGE_TOP_M - LEDGE_BOTTOM_M,
        cliff_face_x_m=None,
        valley_floor_z_m=ARRIVAL_GROUND_M,
        valley_extent_x_m=(-world.half, world.half),
        valley_extent_y_m=(-world.half, world.half),
        steady_wind_enu_m_s=steady_wind_enu_m_s,
        gust_amplitude_enu_m_s=gust_amplitude_enu_m_s,
        gust_start_s=gust_start_s,
        gust_duration_s=gust_duration_s,
        launch_heading_rad=math.atan2(exit_north - launch_north, exit_east - launch_east),
        terrain_world=world,
    )


def synthetic_cirque_environment(
    steady_wind_enu_m_s: tuple[float, float, float] = (0.0, 0.0, 0.0),
    gust_amplitude_enu_m_s: tuple[float, float, float] = (0.0, 0.0, 0.0),
    gust_start_s: float = 0.0,
    gust_duration_s: float = 0.0,
) -> CliffEnvironmentConfig:
    """Keep the simplified east-facing 2,177 m regression fixture explicit."""
    return CliffEnvironmentConfig(
        env_id="synthetic-cliff-2177m",
        label="Synthetic 2,177 m cliff (2,002.45 m endpoint relief)",
        ledge_center_xy_m=(0.0, 0.0),
        ledge_top_z_m=2177.0,
        ledge_half_xy_m=(7.0, 7.0),
        ledge_thickness_m=29.0,
        cliff_face_x_m=7.0,
        valley_floor_z_m=174.55,
        valley_extent_x_m=(-500.0, 8000.0),
        valley_extent_y_m=(-2000.0, 2000.0),
        steady_wind_enu_m_s=steady_wind_enu_m_s,
        gust_amplitude_enu_m_s=gust_amplitude_enu_m_s,
        gust_start_s=gust_start_s,
        gust_duration_s=gust_duration_s,
    )


def clear_drop_3000m_environment(
    steady_wind_enu_m_s: tuple[float, float, float] = (0.0, 0.0, 0.0),
) -> CliffEnvironmentConfig:
    """Synthetic high-altitude proving cliff with 3,000 m endpoint relief."""
    return CliffEnvironmentConfig(
        env_id="proving-cliff-3000m-relief",
        label="Synthetic high-altitude cliff (3,000 m endpoint relief)",
        ledge_center_xy_m=(0.0, 0.0),
        ledge_top_z_m=3200.0,
        ledge_half_xy_m=(7.0, 7.0),
        ledge_thickness_m=30.0,
        cliff_face_x_m=7.0,
        valley_floor_z_m=200.0,
        valley_extent_x_m=(-500.0, 10000.0),
        valley_extent_y_m=(-2000.0, 2000.0),
        steady_wind_enu_m_s=steady_wind_enu_m_s,
    )


def isa_atmosphere(altitude_m: float) -> AtmosphereState:
    """Compute ISA atmosphere properties using VTX's standard_air_density + Sutherland viscosity."""
    h = float(np.clip(altitude_m, -1000.0, 20000.0))
    t0, p0, gas, g, lapse, gamma = 288.15, 101325.0, 287.05287, GRAVITY_M_S2, 0.0065, 1.4
    if h <= 11000.0:
        temp = t0 - lapse * h
        pres = p0 * (temp / t0) ** (g / (gas * lapse))
    else:
        t11 = t0 - lapse * 11000.0
        p11 = p0 * (t11 / t0) ** (g / (gas * lapse))
        temp = t11
        pres = p11 * math.exp(-g * (h - 11000.0) / (gas * t11))
    rho = standard_air_density(h)
    a = math.sqrt(gamma * gas * temp)
    # Sutherland's law for air dynamic viscosity (NASA/ISA standard)
    mu = 1.458e-6 * (temp ** 1.5) / (temp + 110.4)
    return AtmosphereState(
        altitude_m=h,
        density_kg_m3=rho,
        density_ratio_sigma=rho / RHO_SL_KG_M3,
        temperature_k=temp,
        pressure_pa=pres,
        speed_of_sound_m_s=a,
        dynamic_viscosity_pa_s=mu,
    )


def wind_velocity_enu(env: CliffEnvironmentConfig, t_s: float) -> np.ndarray:
    """Evaluate 3D wind vector (ENU m/s) including smooth 1-cosine discrete gust."""
    w = np.array(env.steady_wind_enu_m_s, dtype=float)
    if env.gust_duration_s > 0.0 and env.gust_start_s <= t_s <= env.gust_start_s + env.gust_duration_s:
        phase = (t_s - env.gust_start_s) / env.gust_duration_s
        factor = 0.5 * (1.0 - math.cos(2.0 * math.pi * phase))
        w = w + factor * np.array(env.gust_amplitude_enu_m_s, dtype=float)
    return w


def verify_mujoco_environment(require_exact_version: bool = True) -> dict:
    """Verify Python & MuJoCo runtime matches VTX's pinned testing environment."""
    version = mujoco.__version__
    has_mjspec = hasattr(mujoco, "MjSpec")
    version_ok = (version == EXPECTED_MUJOCO_VERSION) if require_exact_version else True
    py_ok = sys.version_info >= (3, 11)

    # Smoke-compile a minimal MjSpec with implicitfast + elliptic cone to prove live engine health
    spec = mujoco.MjSpec()
    spec.compiler.degree = False
    spec.option.timestep = SIM_TIMESTEP_S
    spec.option.gravity = [0.0, 0.0, -GRAVITY_M_S2]
    spec.option.integrator = mujoco.mjtIntegrator.mjINT_IMPLICITFAST
    spec.option.cone = mujoco.mjtCone.mjCONE_ELLIPTIC
    b = spec.worldbody.add_body(name="probe", pos=[0.0, 0.0, 10.0])
    b.add_freejoint(name="probe_free")
    b.add_geom(name="probe_geom", type=mujoco.mjtGeom.mjGEOM_SPHERE, size=[0.1, 0.0, 0.0], mass=1.0)
    model = spec.compile()
    data = mujoco.MjData(model)
    mujoco.mj_step(model, data)
    # Check freefall acceleration matches -g within 1e-4 after 1 step
    dv_z = float(data.qvel[2])
    expected_dv_z = -GRAVITY_M_S2 * SIM_TIMESTEP_S
    gravity_ok = abs(dv_z - expected_dv_z) < 1e-4

    cirque_atm = isa_atmosphere(2177.0)
    report = {
        "python_executable": sys.executable,
        "python_version": sys.version.split()[0],
        "mujoco_version": version,
        "expected_mujoco_version": EXPECTED_MUJOCO_VERSION,
        "version_exact_match": version == EXPECTED_MUJOCO_VERSION,
        "has_mjspec": has_mjspec,
        "mjspec_smoke_compile_ok": gravity_ok,
        "timestep_s": SIM_TIMESTEP_S,
        "gravity_m_s2": GRAVITY_M_S2,
        "integrator": "mjINT_IMPLICITFAST",
        "cone": "mjCONE_ELLIPTIC",
        "northwest_cirque_2177m_rho_kg_m3": round(cirque_atm.density_kg_m3, 6),
        "northwest_cirque_2177m_sigma": round(cirque_atm.density_ratio_sigma, 6),
        "environment_ready": bool(py_ok and version_ok and has_mjspec and gravity_ok),
    }
    if not report["environment_ready"]:
        raise RuntimeError(f"MuJoCo test environment check failed: {report}")
    return report
