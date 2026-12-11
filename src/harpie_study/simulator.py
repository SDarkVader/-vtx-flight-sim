"""Offline MuJoCo flight study for Harpie vectored-thrust flight.

Couples:
- Articulated 28-body MuJoCo MjSpec multibody plant (`spec_builder.py`)
- Real ISA atmosphere + wind/gust field (`environment.py`)
- First-principles swept reflex wing panels (exact 4-strip trapezoidal integration), winglets,
  body drag, exact Munk pitch & yaw moments, and CB buoyancy (`aerodynamics.py`)
- 4-pod micro-turbojet spool lag, altitude thrust lapse, C/SiC nozzle loss & live Jet-A1 fuel burn (`propulsion.py`)
- Real MuJoCo `data.sensordata` Honeywell HG4930 IMU pipeline (`imu_accel`, `imu_gyro`, `imu_quat`,
  `imu_vel`, `harpie_com`) with optional realistic sensor noise & FCC transport delay (`SensorConfig`)
- Specified airborne release state, surveyed terrain collisions, and flight telemetry
- Straight-and-level flight, modeled pilot load limits and propulsion fault injection
"""
from __future__ import annotations

from collections import deque
from dataclasses import dataclass
import math
import mujoco
import numpy as np

from .aerodynamics import (
    compute_aero_panel_force,
    compute_fuselage_body_forces_and_munk,
    compute_winglet_force,
    finite_swept_wing_cl_alpha,
    flight_triad_from_body_xmat,
)
from .anthropometry import compute_assembly_cg_and_cb, evaluate_pilot_g_loads
from .components import HarpieAirframeConfig, harpie_mk2_ground_up_config, wing_trapezoid_strips
from .environment import (
    CliffEnvironmentConfig,
    GRAVITY_M_S2,
    isa_atmosphere,
    northwest_cirque_environment,
    wind_velocity_enu,
)
from .flight_controller import FlightControlCommand, HarpieFlightController
from .propulsion import HarpiePropulsionSystem
from .spec_builder import build_harpie_scene_spec, harpie_root_body_name


@dataclass(frozen=True)
class SensorConfig:
    """Onboard Honeywell HG4930 IMU + air-data sensor noise & FCC transport-delay configuration."""

    use_realistic_noise: bool = False
    accel_noise_std_m_s2: float = 0.08
    gyro_noise_std_rad_s: float = 0.004
    attitude_noise_std_rad: float = 0.003
    airspeed_noise_std_m_s: float = 0.35
    altitude_noise_std_m: float = 0.40
    transport_delay_s: float = 0.0
    seed: int = 42


def hg4930_realistic_sensor_config(transport_delay_s: float = 0.016, seed: int = 42) -> SensorConfig:
    """Realistic tactical Honeywell HG4930 + air-data noise + 16 ms triplex FCC latency preset."""
    return SensorConfig(
        use_realistic_noise=True,
        accel_noise_std_m_s2=0.08,
        gyro_noise_std_rad_s=0.004,
        attitude_noise_std_rad=0.003,
        airspeed_noise_std_m_s=0.35,
        altitude_noise_std_m=0.40,
        transport_delay_s=transport_delay_s,
        seed=seed,
    )


def _quat_wxyz_to_mat3(q: np.ndarray) -> np.ndarray:
    w, x, y, z = float(q[0]), float(q[1]), float(q[2]), float(q[3])
    n = math.sqrt(w * w + x * x + y * y + z * z)
    if n < 1e-12:
        return np.eye(3, dtype=float)
    w, x, y, z = w / n, x / n, y / n, z / n
    return np.array(
        [
            [1.0 - 2.0 * (y * y + z * z), 2.0 * (x * y - w * z), 2.0 * (x * z + w * y)],
            [2.0 * (x * y + w * z), 1.0 - 2.0 * (x * x + z * z), 2.0 * (y * z - w * x)],
            [2.0 * (x * z - w * y), 2.0 * (y * z + w * x), 1.0 - 2.0 * (x * x + y * y)],
        ],
        dtype=float,
    )


def _small_rot_matrix(dtheta: np.ndarray) -> np.ndarray:
    """First-order orthogonal perturbation matrix exp([dtheta]_x) for IMU attitude noise."""
    angle = float(np.linalg.norm(dtheta))
    if angle < 1e-12:
        return np.eye(3, dtype=float)
    ax = dtheta / angle
    k = np.array([[0.0, -ax[2], ax[1]], [ax[2], 0.0, -ax[0]], [-ax[1], ax[0], 0.0]], dtype=float)
    return np.eye(3, dtype=float) + math.sin(angle) * k + (1.0 - math.cos(angle)) * (k @ k)


@dataclass
class SimulationResult:
    variant_id: str
    env_id: str
    duration_s: float
    simulated_duration_s: float
    timestep_s: float
    mujoco_version: str
    release_speed_m_s: float | None
    release_position_enu_m: tuple[float, float, float] | None
    launch_heading_enu_deg: float
    total_mass_initial_kg: float
    total_mass_final_kg: float
    fuel_burned_kg: float
    phases_visited: list[str]
    entered_level_phase: bool
    reached_straight_and_level: bool
    level_hold_duration_s: float
    level_mean_altitude_m: float | None
    level_altitude_std_m: float | None
    level_mean_airspeed_m_s: float | None
    level_max_abs_vz_m_s: float | None
    level_max_abs_gamma_deg: float | None
    level_max_abs_roll_deg: float | None
    min_altitude_msl_m: float
    min_agl_m: float | None
    clearance_coverage_complete: bool
    terrain_contact_time_s: float | None
    pullout_altitude_loss_m: float
    peak_airspeed_m_s: float
    peak_munk_moment_nm: float
    peak_pilot_gx: float
    peak_pilot_gz: float
    peak_pilot_g_total: float
    stayed_within_simulation_load_limits: bool
    stayed_within_6g_structural_limit: bool
    terrain_impact_after_jump: bool
    grounded_pushoff_steps: int
    airborne_pushoff_steps: int
    cg_shift_z_body_m: float
    telemetry: list[dict]


class HarpieMuJoCoSimulator:
    """Run an isolated Harpie simulation with aerodynamic, propulsion and sensor models."""

    def __init__(
        self,
        env: CliffEnvironmentConfig | None = None,
        config: HarpieAirframeConfig | None = None,
        flight_idle_staged: bool = True,
        fuel_kg: float | None = None,
        spawn_pos_enu: tuple[float, float, float] | None = None,
        spawn_quat_wxyz: tuple[float, float, float, float] | None = None,
        sensor_config: SensorConfig | None = None,
        release_speed_m_s: float | None = None,
    ) -> None:
        self.env = northwest_cirque_environment() if env is None else env
        self.config = harpie_mk2_ground_up_config() if config is None else config
        self.sensor_config = SensorConfig() if sensor_config is None else sensor_config
        self._rng = np.random.default_rng(self.sensor_config.seed)
        self.release_speed_m_s = release_speed_m_s
        self.release_position_enu_m = None
        self._launch_direction = np.asarray(self.env.launch_direction_enu, dtype=float)
        if release_speed_m_s is not None:
            if not math.isfinite(release_speed_m_s) or release_speed_m_s <= 0.0:
                raise ValueError("release_speed_m_s must be finite and positive")
            if spawn_pos_enu is None:
                distance_m = self.env.launch_edge_downrange_m + 1.75
                xy = np.asarray(self.env.ledge_center_xy_m) + distance_m * self._launch_direction
                spawn_pos_enu = (float(xy[0]), float(xy[1]), self.env.ledge_top_z_m)
            if self.env.launch_downrange_m(*spawn_pos_enu[:2]) <= self.env.launch_edge_downrange_m + 0.8:
                raise ValueError("release position must be at least 0.8 m past the launch edge")
            self.release_position_enu_m = spawn_pos_enu

        self.scene_spec = build_harpie_scene_spec(
            env=self.env,
            config=self.config,
            spawn_pos_enu=spawn_pos_enu,
            spawn_quat_wxyz=spawn_quat_wxyz,
        )
        self.model = self.scene_spec.compile()
        self.data = mujoco.MjData(self.model)
        self._const_data = mujoco.MjData(self.model)

        self.propulsion = HarpiePropulsionSystem(
            self.config,
            flight_idle_staged=flight_idle_staged,
            fuel_kg=fuel_kg,
        )
        self._engine_names = tuple(self.propulsion.engines)
        self.cl_alpha = finite_swept_wing_cl_alpha(self.config)
        self.cb_audit = compute_assembly_cg_and_cb(self.config, fuel_kg=self.propulsion.fuel_kg)
        self.total_displaced_volume_m3 = float(self.cb_audit["total_displaced_volume_m3"])

        # Resolve named MuJoCo IDs cleanly (root body matches modelname per asset standards)
        root_name = harpie_root_body_name(self.config)
        self.torso_body_id = self.model.body(f"harpie_{root_name}").id
        self.fuel_body_id = self.model.body("harpie_fuel_tank").id
        self.imu_site_id = self.model.site("harpie_imu_hg4930_site").id
        self.cp_site_id = self.model.site("harpie_fuselage_aero_cp").id
        self.cb_site_id = self.model.site("harpie_buoyancy_cb_site").id
        self.ledge_geom_id = self.model.geom("launch_ledge").id
        self.valley_geom_id = self._geom_id_or_missing("valley_floor")
        self.cliff_geom_id = self._geom_id_or_missing("cliff_massif")
        self._terrain_geom_ids = {
            geom_id
            for geom_id in range(self.model.ngeom)
            if self.model.geom_bodyid[geom_id] == 0 and self.model.geom_contype[geom_id] != 0
        }
        self._terrain_ray_origin = np.array([0.0, 0.0, max(4600.0, self.env.ledge_top_z_m + 1000.0)])
        self._terrain_ray_down = np.array([0.0, 0.0, -1.0])
        self._terrain_ray_groups = np.array([1, 0, 0, 0, 0, 0], dtype=np.uint8)
        self._obstacle_bounds = self.env.survey_obstacle_bounds_m if self.env.terrain_world is not None else None

        # Resolve real MuJoCo HG4930 IMU sensor slices inside `data.sensordata`
        self._sensor_slices: dict[str, slice] = {}
        for s_name in ("harpie_imu_accel", "harpie_imu_gyro", "harpie_imu_quat", "harpie_imu_vel", "harpie_harpie_com"):
            sid = self.model.sensor(s_name).id
            adr = int(self.model.sensor_adr[sid])
            dim = int(self.model.sensor_dim[sid])
            self._sensor_slices[s_name] = slice(adr, adr + dim)

        # Exact 4-strip trapezoidal wing areas & local MACs synchronized with spec_builder.py
        strips = wing_trapezoid_strips(self.config)
        s_in, c_in = float(strips["inner"]["area_m2"]), float(strips["inner"]["mac_m"])
        s_out, c_out = float(strips["outer"]["area_m2"]), float(strips["outer"]["mac_m"])
        self.wing_panel_sites = [
            ("left", "in", self.model.site("harpie_wing_ac_left_in").id, s_in, c_in, False),
            ("left", "out", self.model.site("harpie_wing_ac_left_out").id, s_out, c_out, True),
            ("right", "in", self.model.site("harpie_wing_ac_right_in").id, s_in, c_in, False),
            ("right", "out", self.model.site("harpie_wing_ac_right_out").id, s_out, c_out, True),
        ]
        self.winglet_sites = [
            self.model.site("harpie_winglet_left_site").id,
            self.model.site("harpie_winglet_right_site").id,
        ]
        self.nozzle_sites = {
            name: self.model.site(f"harpie_nozzle_exit_{name}").id
            for name in self._engine_names
        }
        self.nozzle_bodies = {
            name: self.model.body(f"harpie_nozzle_{name}").id
            for name in self._engine_names
        }
        self.tvc_pitch_jids = {
            name: self.model.joint(f"harpie_tvc_pitch_{name}").id
            for name in self._engine_names
        }
        self.tvc_yaw_jids = {
            name: self.model.joint(f"harpie_tvc_yaw_{name}").id
            for name in self._engine_names
        }
        self.has_elevons = self.config.elevon_area_fraction > 0.0 and self.config.elevon_max_deg > 0.0
        self.elevon_jids = (
            {
                "left": self.model.joint("harpie_elevon_left_hinge").id,
                "right": self.model.joint("harpie_elevon_right_hinge").id,
            }
            if self.has_elevons
            else {}
        )
        self.actuator_ids = {
            self.model.actuator(i).name: i for i in range(self.model.nu)
        }
        self._vel_buf = np.zeros(6, dtype=float)
        self._last_aero_force_w = np.zeros(3, dtype=float)
        self._last_thrust_force_w = np.zeros(3, dtype=float)
        self._last_munk_pitch_nm = 0.0
        self._last_munk_yaw_nm = 0.0
        self._last_buoyancy_n = 0.0
        self._last_alpha_rad = 0.0
        self._last_beta_rad = 0.0
        self._last_airspeed_m_s = 0.0
        self._tvc_pitch_jams: dict[str, float] = {}

        # Sync initial fuel mass and initialize kinematics + sensors
        self._sync_fuel_body_mass(force=True)
        if release_speed_m_s is not None:
            free_joint = self.model.joint("harpie_free").id
            dof_start = int(self.model.jnt_dofadr[free_joint])
            self.data.qvel[dof_start:dof_start + 2] = release_speed_m_s * self._launch_direction
        mujoco.mj_forward(self.model, self.data)
        if release_speed_m_s is not None and self.contact_summary()["terrain_contact"]:
            raise ValueError("release position intersects the terrain")
        self._last_g_loads = self._read_true_pilot_g_loads()

    def _geom_id_or_missing(self, name: str) -> int:
        try:
            return self.model.geom(name).id
        except KeyError:
            return -1

    def set_tvc_pitch_jam(self, engine_name: str, jammed_angle_rad: float | None) -> None:
        """Inject or clear a TVC pitch actuator jam fault on a single nozzle."""
        if jammed_angle_rad is None:
            self._tvc_pitch_jams.pop(engine_name, None)
        else:
            self._tvc_pitch_jams[engine_name] = float(jammed_angle_rad)

    def _sync_fuel_body_mass(self, force: bool = False) -> None:
        """Update MuJoCo fuel_tank body mass & inertia as Jet-A1 burns so CG shifts in real time.

        Uses a dedicated scratch MjData for `mj_setConst` because `mj_setConst` overwrites
        `data.qpos` with `model.qpos0` while recomputing model constants.
        """
        m_fuel = max(self.propulsion.fuel_kg, 1e-4)
        threshold = 1e-7 if force else 0.015
        if abs(float(self.model.body_mass[self.fuel_body_id]) - m_fuel) > threshold:
            ratio = m_fuel / max(float(self.model.body_mass[self.fuel_body_id]), 1e-6)
            self.model.body_mass[self.fuel_body_id] = m_fuel
            self.model.body_inertia[self.fuel_body_id] *= ratio
            mujoco.mj_setConst(self.model, self._const_data)

    def total_mass_kg(self) -> float:
        return float(np.sum(self.model.body_mass[1:]))

    def com_world_m(self) -> np.ndarray:
        return self.data.sensordata[self._sensor_slices["harpie_harpie_com"]].copy()

    def com_body_m(self) -> np.ndarray:
        """Current dynamic 3D Center of Gravity expressed in torso body frame B."""
        r_wb = self.data.xmat[self.torso_body_id].reshape(3, 3)
        p_b = self.data.xpos[self.torso_body_id]
        return r_wb.T @ (self.com_world_m() - p_b)

    def com_velocity_world_m_s(self) -> np.ndarray:
        mujoco.mj_subtreeVel(self.model, self.data)
        return self.data.subtree_linvel[self.torso_body_id].copy()

    def torso_omega_world_rad_s(self) -> np.ndarray:
        q = self.data.sensordata[self._sensor_slices["harpie_imu_quat"]]
        gyro_local = self.data.sensordata[self._sensor_slices["harpie_imu_gyro"]]
        return _quat_wxyz_to_mat3(q) @ gyro_local

    def _read_true_pilot_g_loads(self) -> dict:
        """Read exact body-frame specific force from MuJoCo's post-constraint HG4930 accelerometer."""
        imu_accel_body = self.data.sensordata[self._sensor_slices["harpie_imu_accel"]].copy()
        return evaluate_pilot_g_loads(imu_accel_body)

    def read_onboard_sensors(self) -> dict:
        """Read real MuJoCo HG4930 IMU + air-data sensors (with optional realistic noise)."""
        sc = self.sensor_config
        accel_b = self.data.sensordata[self._sensor_slices["harpie_imu_accel"]].copy()
        gyro_b = self.data.sensordata[self._sensor_slices["harpie_imu_gyro"]].copy()
        quat_wxyz = self.data.sensordata[self._sensor_slices["harpie_imu_quat"]].copy()
        vel_imu_b = self.data.sensordata[self._sensor_slices["harpie_imu_vel"]].copy()
        pos_com_w = self.data.sensordata[self._sensor_slices["harpie_harpie_com"]].copy()

        r_wb = _quat_wxyz_to_mat3(quat_wxyz)
        # Convert IMU site velocimeter reading to world frame with exact INS lever-arm compensation
        r_arm_w = self.data.site_xpos[self.imu_site_id] - pos_com_w
        omega_w = r_wb @ gyro_b
        vel_com_w = (r_wb @ vel_imu_b) - np.cross(omega_w, r_arm_w)

        air_velocity_w = vel_com_w - wind_velocity_enu(self.env, float(self.data.time))
        airspeed = float(np.linalg.norm(air_velocity_w))
        air_gamma = math.atan2(float(air_velocity_w[2]), math.hypot(*air_velocity_w[:2])) if airspeed > 1.0 else 0.0
        total_thrust = float(np.linalg.norm(self._last_thrust_force_w))

        if sc.use_realistic_noise:
            accel_b = accel_b + self._rng.normal(0.0, sc.accel_noise_std_m_s2, size=3)
            gyro_b = gyro_b + self._rng.normal(0.0, sc.gyro_noise_std_rad_s, size=3)
            dtheta = self._rng.normal(0.0, sc.attitude_noise_std_rad, size=3)
            r_wb = _small_rot_matrix(dtheta) @ r_wb
            omega_w = r_wb @ gyro_b
            pos_com_w = pos_com_w + np.array([0.0, 0.0, self._rng.normal(0.0, sc.altitude_noise_std_m)])
            airspeed = max(0.0, airspeed + float(self._rng.normal(0.0, sc.airspeed_noise_std_m_s)))
            air_gamma += float(self._rng.normal(0.0, 0.004))

        g_obs = evaluate_pilot_g_loads(accel_b)
        return {
            "pos_com_world": pos_com_w,
            "vel_com_world": vel_com_w,
            "r_wb": r_wb,
            "omega_world": omega_w,
            "airspeed_m_s": airspeed,
            "air_gamma_rad": air_gamma,
            "g_normal_dorsal": -float(g_obs["gx"]),
            "actual_total_thrust_n": total_thrust,
        }

    def contact_summary(self) -> dict:
        ledge_n = 0.0
        valley_n = 0.0
        cliff_n = 0.0
        terrain_n = 0.0
        terrain_contact = False
        c_force = np.zeros(6, dtype=float)
        for i in range(self.data.ncon):
            con = self.data.contact[i]
            g1, g2 = int(con.geom1), int(con.geom2)
            mujoco.mj_contactForce(self.model, self.data, i, c_force)
            fn = float(c_force[0])
            if g1 in self._terrain_geom_ids or g2 in self._terrain_geom_ids:
                terrain_n += fn
                terrain_contact |= bool(con.dist <= 0.0 or fn > 1.0)
            if self.ledge_geom_id in (g1, g2):
                ledge_n += fn
            if self.valley_geom_id in (g1, g2):
                valley_n += fn
            if self.cliff_geom_id >= 0 and self.cliff_geom_id in (g1, g2):
                cliff_n += fn
        return {
            "ncon": int(self.data.ncon),
            "ledge_normal_n": ledge_n,
            "valley_normal_n": valley_n,
            "cliff_normal_n": cliff_n,
            "terrain_normal_n": terrain_n,
            "terrain_contact": terrain_contact,
            "grounded": terrain_n > 1.0,
        }

    def terrain_clearance_m(self, position_enu_m: np.ndarray) -> float | None:
        """Signed vertical clearance of a point over the scene's highest collision surface."""
        if self._obstacle_bounds is not None:
            east, north = position_enu_m[:2]
            east_min, east_max, north_min, north_max = self._obstacle_bounds
            if not (east_min <= east <= east_max and north_min <= north <= north_max):
                return None
        self._terrain_ray_origin[:2] = position_enu_m[:2]
        distance_m = mujoco.mj_ray(
            self.model, self.data, self._terrain_ray_origin, self._terrain_ray_down,
            self._terrain_ray_groups, True, -1, None,
        )
        if distance_m < 0.0:
            return None
        return float(position_enu_m[2] - self._terrain_ray_origin[2] + distance_m)

    def _apply_actuator_controls(self, cmd: FlightControlCommand) -> None:
        # Posture servos
        p = cmd.posture_rad
        self.data.ctrl[self.actuator_ids["harpie_act_neck_pitch"]] = p["neck_pitch"]
        for side in ("l", "r"):
            self.data.ctrl[self.actuator_ids[f"harpie_act_shoulder_pitch_{side}"]] = p["shoulder_pitch"]
            self.data.ctrl[self.actuator_ids[f"harpie_act_shoulder_abduct_{side}"]] = p["shoulder_abduct"]
            self.data.ctrl[self.actuator_ids[f"harpie_act_elbow_flex_{side}"]] = p["elbow_flex"]
            self.data.ctrl[self.actuator_ids[f"harpie_act_hip_pitch_{side}"]] = p["hip_pitch"]
            self.data.ctrl[self.actuator_ids[f"harpie_act_knee_pitch_{side}"]] = p["knee_pitch"]
            self.data.ctrl[self.actuator_ids[f"harpie_act_ankle_pitch_{side}"]] = p["ankle_pitch"]

        for name in self._engine_names:
            p_cmd = self._tvc_pitch_jams[name] if name in self._tvc_pitch_jams else cmd.tvc_pitch_rad[name]
            self.data.ctrl[self.actuator_ids[f"harpie_act_tvc_pitch_{name}"]] = p_cmd
            self.data.ctrl[self.actuator_ids[f"harpie_act_tvc_yaw_{name}"]] = cmd.tvc_yaw_rad[name]

        # 2x Elevon servos
        if self.has_elevons:
            self.data.ctrl[self.actuator_ids["harpie_act_elevon_left"]] = cmd.elevon_rad["left"]
            self.data.ctrl[self.actuator_ids["harpie_act_elevon_right"]] = cmd.elevon_rad["right"]

    def _apply_external_forces(self, cmd: FlightControlCommand | None) -> None:
        """Compute and apply aerodynamic, Munk, buoyancy, and vectored-thrust forces via mj_applyFT."""
        m, d = self.model, self.data
        d.qfrc_applied[:] = 0.0

        com_w = d.subtree_com[self.torso_body_id].copy()
        atm = isa_atmosphere(float(com_w[2]))
        wind_w = wind_velocity_enu(self.env, float(d.time))

        r_wb = d.xmat[self.torso_body_id].reshape(3, 3)
        e_f, e_l, e_u = flight_triad_from_body_xmat(r_wb)

        # ---- 1. HYDROSTATIC AIR BUOYANCY AT CENTER OF BUOYANCY (CB) ----
        f_buoy_n = atm.density_kg_m3 * self.total_displaced_volume_m3 * GRAVITY_M_S2
        f_buoy_w = np.array([0.0, 0.0, f_buoy_n], dtype=float)
        mujoco.mj_applyFT(m, d, f_buoy_w, np.zeros(3), d.site_xpos[self.cb_site_id], self.torso_body_id, d.qfrc_applied)
        self._last_buoyancy_n = f_buoy_n

        # ---- 2. FUSELAGE / HUMAN BODY DRAG + EXACT MUNK DESTABILIZING PITCH & YAW MOMENTS ----
        mujoco.mj_objectVelocity(m, d, mujoco.mjtObj.mjOBJ_SITE, self.cp_site_id, self._vel_buf, 0)
        omega_w = self._vel_buf[:3].copy()
        v_cp_rel = self._vel_buf[3:] - wind_w
        f_body_w, tau_body_w, munk_p, munk_y, alpha_b, beta_b = compute_fuselage_body_forces_and_munk(
            v_rel_world=v_cp_rel,
            omega_world=omega_w,
            e_f=e_f,
            e_l=e_l,
            e_u=e_u,
            atm=atm,
            config=self.config,
        )
        mujoco.mj_applyFT(m, d, f_body_w, tau_body_w, d.site_xpos[self.cp_site_id], self.torso_body_id, d.qfrc_applied)

        # ---- 3. SWEPT REFLEX FLYING WING PANELS (4 exact trapezoidal strips + live elevon joint angles) ----
        aero_force_total = f_buoy_w + f_body_w
        for side_name, _strip, site_id, area, chord, has_elevon_here in self.wing_panel_sites:
            mujoco.mj_objectVelocity(m, d, mujoco.mjtObj.mjOBJ_SITE, site_id, self._vel_buf, 0)
            v_panel_rel = self._vel_buf[3:] - wind_w
            elev_angle = 0.0
            if has_elevon_here and self.has_elevons:
                jid = self.elevon_jids[side_name]
                elev_angle = float(d.qpos[m.jnt_qposadr[jid]])
            f_panel, tau_panel = compute_aero_panel_force(
                v_rel_world=v_panel_rel,
                e_f=e_f,
                e_l=e_l,
                e_u=e_u,
                rho=atm.density_kg_m3,
                area_m2=area,
                chord_m=chord,
                elevon_rad=elev_angle,
                config=self.config,
                cl_alpha=self.cl_alpha,
            )
            wing_body_id = int(m.site_bodyid[site_id])
            mujoco.mj_applyFT(m, d, f_panel, tau_panel, d.site_xpos[site_id], wing_body_id, d.qfrc_applied)
            aero_force_total = aero_force_total + f_panel

        # ---- 4. TIP WINGLETS (Directional stability Cn_beta) ----
        for w_site_id in self.winglet_sites:
            mujoco.mj_objectVelocity(m, d, mujoco.mjtObj.mjOBJ_SITE, w_site_id, self._vel_buf, 0)
            v_wl_rel = self._vel_buf[3:] - wind_w
            f_wl = compute_winglet_force(v_wl_rel, e_f, e_l, e_u, atm.density_kg_m3, self.config.winglet_area_each_m2)
            wl_body_id = int(m.site_bodyid[w_site_id])
            mujoco.mj_applyFT(m, d, f_wl, np.zeros(3), d.site_xpos[w_site_id], wl_body_id, d.qfrc_applied)
            aero_force_total = aero_force_total + f_wl

        # ---- 5. 4x VECTORED-THRUST MICRO-TURBOJETS ALONG LIVE MUJOCO NOZZLE GIMBAL AXES ----
        airspeed = float(np.linalg.norm(v_cp_rel))
        mach = airspeed / max(atm.speed_of_sound_m_s, 100.0)
        tvc_defl = {}
        for name in self._engine_names:
            qp = float(d.qpos[m.jnt_qposadr[self.tvc_pitch_jids[name]]])
            qy = float(d.qpos[m.jnt_qposadr[self.tvc_yaw_jids[name]]])
            tvc_defl[name] = math.hypot(qp, qy)

        throttles = cmd.throttles if cmd is not None else {}
        thrusts = self.propulsion.step(m.opt.timestep, throttles, tvc_defl, atm, mach)

        thrust_force_total = np.zeros(3, dtype=float)
        for name in self._engine_names:
            t_mag = thrusts[name]
            if t_mag <= 0.0:
                continue
            sid = self.nozzle_sites[name]
            bid = self.nozzle_bodies[name]
            # Exact instantaneous 3D thrust axis = local +Z of the actuated MuJoCo TVC nozzle exit site!
            thrust_dir_w = d.site_xmat[sid].reshape(3, 3)[:, 2]
            f_t = t_mag * thrust_dir_w
            mujoco.mj_applyFT(m, d, f_t, np.zeros(3), d.site_xpos[sid], bid, d.qfrc_applied)
            thrust_force_total += f_t

        # Sync depleting fuel tank mass periodically
        self._sync_fuel_body_mass()

        self._last_aero_force_w = aero_force_total
        self._last_thrust_force_w = thrust_force_total
        self._last_munk_pitch_nm = munk_p
        self._last_munk_yaw_nm = munk_y
        self._last_alpha_rad = alpha_b
        self._last_beta_rad = beta_b
        self._last_airspeed_m_s = airspeed

    def step(self, cmd: FlightControlCommand | None = None) -> None:
        """Advance one MuJoCo physics step and update post-constraint IMU readings."""
        if cmd is not None:
            self._apply_actuator_controls(cmd)
        mujoco.mj_step1(self.model, self.data)
        self._apply_external_forces(cmd)
        mujoco.mj_step2(self.model, self.data)
        # Recompute post-constraint acceleration sensors (`imu_accel`) for exact true pilot G-loads!
        mujoco.mj_sensorAcc(self.model, self.data)
        self._last_g_loads = self._read_true_pilot_g_loads()

    def run_base_jump_mission(
        self,
        duration_s: float = 30.0,
        controller: HarpieFlightController | None = None,
        sample_interval_s: float = 0.05,
        flameout_events: list[tuple[float, str]] | None = None,
        tvc_jam_events: list[tuple[float, str, float]] | None = None,
    ) -> SimulationResult:
        """Run full BASE jump -> vectored-thrust pitch-up -> straight-and-level simulation."""
        fcs = HarpieFlightController(self.config) if controller is None else controller
        fcs.launch_heading_rad = -self.env.launch_heading_rad
        if self.release_speed_m_s is not None:
            fcs.phase = "exit_and_dive"
        dt = float(self.model.opt.timestep)
        n_steps = int(round(duration_s / dt))
        sample_every = max(1, int(round(sample_interval_s / dt)))

        # Optional FCC transport-delay FIFO buffer
        delay_steps = max(0, int(round(self.sensor_config.transport_delay_s / dt)))
        cmd_queue: deque[FlightControlCommand] = deque()

        m_init = self.total_mass_kg()
        cg_init_z = float(self.com_body_m()[2])
        phases_visited = [fcs.phase]
        telemetry: list[dict] = []
        flameouts = sorted(flameout_events or [], key=lambda x: x[0])
        flameout_idx = 0
        jams = sorted(tvc_jam_events or [], key=lambda x: x[0])
        jam_idx = 0

        min_alt_msl = float("inf")
        min_agl = float("inf")
        peak_speed = 0.0
        peak_munk = 0.0
        peak_gx = 0.0
        peak_gz = 0.0
        peak_g_tot = 0.0
        within_simulation_load_limits = True
        within_6g = True
        terrain_contact_time = None
        clearance_coverage_complete = True
        airborne = self.release_speed_m_s is not None
        level_samples: list[dict] = []

        for step_idx in range(n_steps):
            t_s = float(self.data.time)
            while flameout_idx < len(flameouts) and t_s >= flameouts[flameout_idx][0]:
                self.propulsion.set_engine_health(flameouts[flameout_idx][1], False)
                flameout_idx += 1
            while jam_idx < len(jams) and t_s >= jams[jam_idx][0]:
                self.set_tvc_pitch_jam(jams[jam_idx][1], jams[jam_idx][2])
                jam_idx += 1

            obs = self.read_onboard_sensors()
            con = self.contact_summary()

            cmd_now = fcs.step(
                t_s=t_s,
                dt=dt,
                pos_com_world=obs["pos_com_world"],
                vel_com_world=obs["vel_com_world"],
                r_wb=obs["r_wb"],
                omega_world=obs["omega_world"],
                airspeed_m_s=obs["airspeed_m_s"],
                air_gamma_rad=obs["air_gamma_rad"],
                g_normal_dorsal=obs["g_normal_dorsal"],
                grounded=con["grounded"],
                distance_past_ledge_m=(
                    self.env.launch_downrange_m(*obs["pos_com_world"][:2]) - self.env.launch_edge_downrange_m
                ),
                actual_total_thrust_n=obs["actual_total_thrust_n"],
            )
            if cmd_now.phase != phases_visited[-1]:
                phases_visited.append(cmd_now.phase)

            if delay_steps > 0:
                cmd_queue.append(cmd_now)
                cmd_exec = cmd_queue.popleft() if len(cmd_queue) > delay_steps else cmd_queue[0]
            else:
                cmd_exec = cmd_now

            self.step(cmd_exec)

            # Metrics update (true physical state from MuJoCo)
            com_after = self.com_world_m()
            vel_after = self.com_velocity_world_m_s()
            r_after = self.data.xmat[self.torso_body_id].reshape(3, 3)
            att = fcs.compute_attitude_and_rates(r_after, self.torso_omega_world_rad_s(), vel_after)
            agl = self.terrain_clearance_m(com_after)
            min_alt_msl = min(min_alt_msl, float(com_after[2]))
            if agl is None:
                clearance_coverage_complete = False
            else:
                min_agl = min(min_agl, agl)
            peak_speed = max(peak_speed, self._last_airspeed_m_s)
            peak_munk = max(peak_munk, abs(self._last_munk_pitch_nm))

            gl = self._last_g_loads
            peak_gx = max(peak_gx, abs(gl["gx"]))
            peak_gz = max(peak_gz, abs(gl["gz"]))
            peak_g_tot = max(peak_g_tot, gl["g_total"])
            if not gl["within_simulation_load_limits"]:
                within_simulation_load_limits = False
            if not gl["within_6g_structural_limit"]:
                within_6g = False

            con_after = self.contact_summary()
            if airborne and con_after["terrain_contact"]:
                terrain_contact_time = float(self.data.time)
            if cmd_now.phase != "staged_on_ledge" and not con_after["terrain_contact"]:
                past_edge = self.env.launch_downrange_m(*com_after[:2]) > self.env.launch_edge_downrange_m
                airborne = airborne or past_edge

            if step_idx % sample_every == 0 or step_idx == n_steps - 1 or terrain_contact_time is not None:
                air_after = vel_after - wind_velocity_enu(self.env, float(self.data.time))
                rec = {
                    "t_s": round(float(self.data.time), 3),
                    "phase": cmd_now.phase,
                    "x_m": round(float(com_after[0]), 2),
                    "y_m": round(float(com_after[1]), 2),
                    "z_msl_m": round(float(com_after[2]), 2),
                    "agl_m": round(agl, 3) if agl is not None else None,
                    "vx_m_s": round(float(vel_after[0]), 2),
                    "vy_m_s": round(float(vel_after[1]), 2),
                    "vz_m_s": round(float(vel_after[2]), 2),
                    "airspeed_m_s": round(self._last_airspeed_m_s, 2),
                    "alpha_deg": round(math.degrees(self._last_alpha_rad), 2),
                    "beta_deg": round(math.degrees(self._last_beta_rad), 2),
                    "pitch_deg": round(math.degrees(att["pitch_rad"]), 2),
                    "gamma_deg": round(math.degrees(att["gamma_rad"]), 2),
                    "air_gamma_deg": round(math.degrees(math.atan2(float(air_after[2]), math.hypot(*air_after[:2]))), 2),
                    "roll_deg": round(math.degrees(att["roll_rad"]), 2),
                    "yaw_deg": round(math.degrees(att["yaw_rad"]), 2),
                    "munk_pitch_nm": round(self._last_munk_pitch_nm, 2),
                    "buoyancy_n": round(self._last_buoyancy_n, 3),
                    "total_thrust_n": round(float(np.linalg.norm(self._last_thrust_force_w)), 2),
                    "fuel_remaining_kg": round(self.propulsion.fuel_kg, 4),
                    "pilot_gx": round(gl["gx"], 3),
                    "pilot_gz": round(gl["gz"], 3),
                    "pilot_g_total": round(gl["g_total"], 3),
                    "terrain_contact": con_after["terrain_contact"],
                    "tvc_pitch_deg": {
                        name: round(math.degrees(float(self.data.qpos[self.model.jnt_qposadr[jid]])), 2)
                        for name, jid in self.tvc_pitch_jids.items()
                    },
                }
                telemetry.append(rec)
                # Track settled straight-and-level performance (after 3 s settling into Phase 3)
                if cmd_now.phase == "straight_and_level" and (float(self.data.time) - fcs._phase_entry_t) >= 3.0:
                    level_samples.append(rec)
            if terrain_contact_time is not None:
                break

        # Final exact fuel mass sync so mass delta matches total_fuel_burned_kg to 0.1 g
        self._sync_fuel_body_mass(force=True)
        mujoco.mj_forward(self.model, self.data)

        entered_level_phase = "straight_and_level" in phases_visited
        level_hold_s = (
            (level_samples[-1]["t_s"] - level_samples[0]["t_s"]) if len(level_samples) >= 2 else 0.0
        )
        alt_mean = round(float(np.mean([r["z_msl_m"] for r in level_samples])), 2) if level_samples else None
        alt_std = round(float(np.std([r["z_msl_m"] for r in level_samples])), 3) if level_samples else None
        v_mean = round(float(np.mean([r["airspeed_m_s"] for r in level_samples])), 2) if level_samples else None
        max_vz = round(max(abs(r["vz_m_s"]) for r in level_samples), 3) if level_samples else None
        max_gamma = round(max(abs(r["gamma_deg"]) for r in level_samples), 3) if level_samples else None
        max_roll = round(max(abs(r["roll_deg"]) for r in level_samples), 3) if level_samples else None

        roll_gate_deg = 28.0 if fcs.target_heading_rad is not None else 5.0
        reached_level = bool(
            entered_level_phase
            and level_hold_s >= 5.0
            and alt_std is not None
            and alt_std <= 8.0
            and max_vz is not None
            and max_vz <= 3.0
            and max_gamma is not None
            and max_gamma <= 4.0
            and max_roll is not None
            and max_roll <= roll_gate_deg
            and clearance_coverage_complete
            and min_agl > 0.0
            and terrain_contact_time is None
        )
        cg_final_z = float(self.com_body_m()[2])

        return SimulationResult(
            variant_id=self.config.variant_id,
            env_id=self.env.env_id,
            duration_s=duration_s,
            simulated_duration_s=round(float(self.data.time), 6),
            timestep_s=dt,
            mujoco_version=mujoco.__version__,
            release_speed_m_s=self.release_speed_m_s,
            release_position_enu_m=self.release_position_enu_m,
            launch_heading_enu_deg=round(math.degrees(self.env.launch_heading_rad), 6),
            total_mass_initial_kg=round(m_init, 4),
            total_mass_final_kg=round(self.total_mass_kg(), 4),
            fuel_burned_kg=round(self.propulsion.total_fuel_burned_kg, 4),
            phases_visited=phases_visited,
            entered_level_phase=entered_level_phase,
            reached_straight_and_level=reached_level,
            level_hold_duration_s=round(level_hold_s, 2),
            level_mean_altitude_m=alt_mean,
            level_altitude_std_m=alt_std,
            level_mean_airspeed_m_s=v_mean,
            level_max_abs_vz_m_s=max_vz,
            level_max_abs_gamma_deg=max_gamma,
            level_max_abs_roll_deg=max_roll,
            min_altitude_msl_m=round(min_alt_msl, 2),
            min_agl_m=round(min_agl, 3) if math.isfinite(min_agl) else None,
            clearance_coverage_complete=clearance_coverage_complete,
            terrain_contact_time_s=round(terrain_contact_time, 6) if terrain_contact_time is not None else None,
            pullout_altitude_loss_m=round(self.env.ledge_top_z_m - min_alt_msl, 2),
            peak_airspeed_m_s=round(peak_speed, 2),
            peak_munk_moment_nm=round(peak_munk, 2),
            peak_pilot_gx=round(peak_gx, 3),
            peak_pilot_gz=round(peak_gz, 3),
            peak_pilot_g_total=round(peak_g_tot, 3),
            stayed_within_simulation_load_limits=within_simulation_load_limits,
            stayed_within_6g_structural_limit=within_6g,
            terrain_impact_after_jump=terrain_contact_time is not None,
            grounded_pushoff_steps=0,
            airborne_pushoff_steps=0,
            cg_shift_z_body_m=round(cg_final_z - cg_init_z, 5),
            telemetry=telemetry,
        )
