"""
VTX JS - Nevaldi (R0.1) — 400 Hz MuJoCo Physics Plant, Dual-Mode Controller & Telemetry.

Implements:
  - Composite 3D CG and full 3x3 inertia tensor derivation from compiled MuJoCo geometry
    via the parallel-axis theorem.
  - Analytical and MuJoCo-contact static/dynamic lean clearance evaluators.
  - `NevaldiEnvironment`: 400 Hz MuJoCo plant wrapper supporting both generated XML and
    on-disk MJCF XML paths (physics-only or visual-mesh-attached), contact force extraction,
    downward rangefinder tyre clearance measurement, and physical directional aerodynamic
    drag + wind + rolling resistance wrenches via `mj_applyFT` / `qfrc_applied`.
  - `NevaldiController`: 400 Hz dual-mode controller (ROAD <-> TRANSITION <-> HOVER <->
    SAFE_DESCENT) with finite motor torque/power hyperbola, traction/ABS slip modulation,
    bounded low-speed balance assist strictly zeroed >= 6.0 m/s, CG-calibrated 4-station
    hover allocation, wheel spin-matching before touchdown, and momentum-theory energy ledger.
"""

from __future__ import annotations

import csv
import dataclasses
import enum
import math
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional, Sequence, Tuple

import mujoco
import numpy as np

from .mjcf_builder import VisualMeshAttachment, build_nevaldi_mjcf
from .profiles import VehicleProfile


def quat_to_euler_xyz(quat: np.ndarray) -> Tuple[float, float, float]:
    """Convert MuJoCo quaternion (w, x, y, z) to intrinsic roll, pitch, yaw (rad)."""
    w, x, y, z = float(quat[0]), float(quat[1]), float(quat[2]), float(quat[3])
    sinr_cosp = 2.0 * (w * x + y * z)
    cosr_cosp = 1.0 - 2.0 * (x * x + y * y)
    roll = math.atan2(sinr_cosp, cosr_cosp)

    sinp = 2.0 * (w * y - z * x)
    pitch = math.asin(max(-1.0, min(1.0, sinp)))

    siny_cosp = 2.0 * (w * z + x * y)
    cosy_cosp = 1.0 - 2.0 * (y * y + z * z)
    yaw = math.atan2(siny_cosp, cosy_cosp)
    return roll, pitch, yaw


def compute_composite_mass_properties(
    model: mujoco.MjModel, data: mujoco.MjData
) -> Tuple[float, np.ndarray, np.ndarray]:
    """
    Compute exact total vehicle mass, composite 3D CG (in chassis body frame),
    and full 3x3 composite inertia tensor about the composite CG via the
    parallel-axis theorem from MuJoCo's geometry-derived body inertias.
    """
    mujoco.mj_forward(model, data)
    chassis_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_BODY, "chassis")
    r_ch = data.xmat[chassis_id].reshape(3, 3)
    p_ch = data.xpos[chassis_id]

    total_mass = 0.0
    com_world = np.zeros(3, dtype=np.float64)
    for b_id in range(1, model.nbody):
        m = float(model.body_mass[b_id])
        total_mass += m
        com_world += m * data.xipos[b_id]
    com_world /= max(total_mass, 1e-9)

    inertia_world = np.zeros((3, 3), dtype=np.float64)
    for b_id in range(1, model.nbody):
        m = float(model.body_mass[b_id])
        if m <= 0.0:
            continue
        r_i = data.ximat[b_id].reshape(3, 3)
        i_local = np.diag(model.body_inertia[b_id])
        i_rot = r_i @ i_local @ r_i.T
        d = data.xipos[b_id] - com_world
        i_shift = m * (np.dot(d, d) * np.eye(3) - np.outer(d, d))
        inertia_world += i_rot + i_shift

    cg_chassis = r_ch.T @ (com_world - p_ch)
    inertia_chassis = r_ch.T @ inertia_world @ r_ch
    return total_mass, cg_chassis, inertia_chassis


def evaluate_static_lean_clearance(
    profile: VehicleProfile, model: mujoco.MjModel, data: mujoco.MjData
) -> Tuple[float, str]:
    """
    Analytically verify the maximum steady lean angle before any hull collision
    geom contacts a flat level road at static ride height.
    """
    mujoco.mj_forward(model, data)
    min_lean_deg = 90.0
    limiting_geom = "none"
    crown_shift = 0.25 * min(profile.front_tyre_width_m, profile.rear_tyre_width_m)

    for g_id in range(model.ngeom):
        name = mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_GEOM, g_id) or ""
        if not name.startswith("col_hull_"):
            continue
        pos = data.geom_xpos[g_id]
        gtype = model.geom_type[g_id]
        size = model.geom_size[g_id]
        if gtype == mujoco.mjtGeom.mjGEOM_BOX:
            y_ext = abs(float(pos[1])) + float(size[1])
            z_low = float(pos[2]) - float(size[2])
        elif gtype == mujoco.mjtGeom.mjGEOM_CAPSULE:
            y_ext = abs(float(pos[1])) + float(size[0])
            z_low = float(pos[2]) - float(size[0])
        else:
            continue
        eff_y = max(0.01, y_ext - crown_shift)
        angle_deg = math.degrees(math.atan2(max(0.0, z_low), eff_y))
        if angle_deg < min_lean_deg:
            min_lean_deg = angle_deg
            limiting_geom = name
    return min_lean_deg, limiting_geom


def evaluate_kinematic_roll_contact_clearance(
    profile: VehicleProfile,
    model: mujoco.MjModel,
    data: mujoco.MjData,
    max_test_deg: float = 70.0,
    step_deg: float = 0.5,
) -> Tuple[float, str]:
    """
    Directly roll the compiled MuJoCo vehicle about the road contact line (X axis)
    in `step_deg` increments (accounting for ellipsoid tyre crown shift) and detect
    the exact angle at which any `col_hull_*` geom first touches `ground`.
    """
    ground_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_GEOM, "ground")
    fw_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_GEOM, "col_front_tyre")
    rw_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_GEOM, "col_rear_tyre")
    hull_ids = {
        g_id: (mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_GEOM, g_id) or "")
        for g_id in range(model.ngeom)
        if (mujoco.mj_id2name(model, mujoco.mjtObj.mjOBJ_GEOM, g_id) or "").startswith("col_hull_")
    }

    first_contact_deg = max_test_deg
    first_contact_geom = "none"

    n_steps = int(round(max_test_deg / step_deg))
    for i in range(1, n_steps + 1):
        ang_deg = i * step_deg
        ang_rad = math.radians(ang_deg)
        mujoco.mj_resetData(model, data)
        # Rotate chassis about X by +ang_rad and shift Z so the lowest tyre point sits on Z=0
        data.qpos[3] = math.cos(0.5 * ang_rad)
        data.qpos[4] = math.sin(0.5 * ang_rad)
        data.qpos[5] = 0.0
        data.qpos[6] = 0.0
        # For an ellipsoid of semi-axes (R, b, R) rolled by phi about X, distance from wheel
        # center to ground tangent plane is sqrt(R^2 cos^2(phi) + b^2 sin^2(phi)), and wheel
        # center initially at z=R moves to z_center = R cos(phi) if rotated about (0,0,0).
        # Adjust chassis Z so the lowest tyre sits cleanly tangent to Z=0.
        r_f, b_f = profile.front_wheel_radius_m, 0.5 * profile.front_tyre_width_m
        r_r, b_r = profile.rear_wheel_radius_m, 0.5 * profile.rear_tyre_width_m
        support_f = math.hypot(r_f * math.cos(ang_rad), b_f * math.sin(ang_rad))
        support_r = math.hypot(r_r * math.cos(ang_rad), b_r * math.sin(ang_rad))
        dz_f = support_f - r_f * math.cos(ang_rad)
        dz_r = support_r - r_r * math.cos(ang_rad)
        data.qpos[2] = max(dz_f, dz_r)
        mujoco.mj_forward(model, data)

        hit_geom = ""
        for c_idx in range(data.ncon):
            con = data.contact[c_idx]
            g1, g2 = int(con.geom1), int(con.geom2)
            if g1 == ground_id and g2 in hull_ids and con.dist <= 0.0:
                hit_geom = hull_ids[g2]
                break
            if g2 == ground_id and g1 in hull_ids and con.dist <= 0.0:
                hit_geom = hull_ids[g1]
                break
        if hit_geom:
            first_contact_deg = ang_deg
            first_contact_geom = hit_geom
            break

    # Reset data cleanly after probing
    mujoco.mj_resetData(model, data)
    mujoco.mj_forward(model, data)
    return first_contact_deg, first_contact_geom


@dataclass
class ContactSummary:
    """Aggregated physical tyre and hull contact forces for the current step."""

    front_normal_n: float = 0.0
    rear_normal_n: float = 0.0
    front_world_force: np.ndarray = field(default_factory=lambda: np.zeros(3))
    rear_world_force: np.ndarray = field(default_factory=lambda: np.zeros(3))
    hull_contact_count: int = 0
    hull_max_force_n: float = 0.0


class NevaldiEnvironment:
    """
    Wraps MuJoCo model/data, index caching, contact-force extraction,
    external aerodynamic drag + wind wrenches, and rolling resistance.
    """

    def __init__(
        self,
        profile: VehicleProfile,
        occupied: bool = True,
        ground_grade_deg: float = 0.0,
        xml_path: Optional[str] = None,
        visual_meshes: Optional[Sequence[VisualMeshAttachment]] = None,
        meshdir: Optional[str] = None,
        include_contact_excludes: bool = True,
    ) -> None:
        self.profile = profile
        self.occupied = occupied
        self.ground_grade_deg = ground_grade_deg
        self.xml_path = xml_path

        if xml_path is not None:
            with open(xml_path, "r", encoding="utf-8") as fh:
                self.xml = fh.read()
            self.model = mujoco.MjModel.from_xml_path(xml_path)
        else:
            self.xml = build_nevaldi_mjcf(
                profile,
                occupied=occupied,
                ground_grade_deg=ground_grade_deg,
                visual_meshes=visual_meshes,
                meshdir=meshdir,
                include_contact_excludes=include_contact_excludes,
            )
            self.model = mujoco.MjModel.from_xml_string(self.xml)
        self.data = mujoco.MjData(self.model)

        # Cache entity IDs for fast 400 Hz stepping
        self.chassis_id = self._id(mujoco.mjtObj.mjOBJ_BODY, "chassis")
        self.front_wheel_body_id = self._id(mujoco.mjtObj.mjOBJ_BODY, "front_wheel")
        self.rear_wheel_body_id = self._id(mujoco.mjtObj.mjOBJ_BODY, "rear_wheel")

        self.ground_geom_id = self._id(mujoco.mjtObj.mjOBJ_GEOM, "ground")
        self.front_tyre_geom_id = self._id(mujoco.mjtObj.mjOBJ_GEOM, "col_front_tyre")
        self.rear_tyre_geom_id = self._id(mujoco.mjtObj.mjOBJ_GEOM, "col_rear_tyre")

        self.hull_geom_ids = {
            g_id
            for g_id in range(self.model.ngeom)
            if (mujoco.mj_id2name(self.model, mujoco.mjtObj.mjOBJ_GEOM, g_id) or "").startswith(
                "col_hull_"
            )
        }

        # Joint DOF addresses
        self.j_steer_id = self._id(mujoco.mjtObj.mjOBJ_JOINT, "j_steer")
        self.j_susp_f_id = self._id(mujoco.mjtObj.mjOBJ_JOINT, "j_susp_front")
        self.j_susp_r_id = self._id(mujoco.mjtObj.mjOBJ_JOINT, "j_susp_rear")
        self.j_fw_id = self._id(mujoco.mjtObj.mjOBJ_JOINT, "j_front_wheel")
        self.j_rw_id = self._id(mujoco.mjtObj.mjOBJ_JOINT, "j_rear_wheel")

        self.qpos_steer = int(self.model.jnt_qposadr[self.j_steer_id])
        self.qpos_susp_f = int(self.model.jnt_qposadr[self.j_susp_f_id])
        self.qpos_susp_r = int(self.model.jnt_qposadr[self.j_susp_r_id])
        self.dof_fw = int(self.model.jnt_dofadr[self.j_fw_id])
        self.dof_rw = int(self.model.jnt_dofadr[self.j_rw_id])

        # Actuator IDs & activation addresses
        self.act_steer = self._id(mujoco.mjtObj.mjOBJ_ACTUATOR, "act_steer")
        self.act_rear_drive = self._id(mujoco.mjtObj.mjOBJ_ACTUATOR, "act_rear_drive")
        self.act_front_brake = self._id(mujoco.mjtObj.mjOBJ_ACTUATOR, "act_front_brake")
        self.act_balance = self._id(mujoco.mjtObj.mjOBJ_ACTUATOR, "act_balance_roll")
        self.act_lifts = [
            self._id(mujoco.mjtObj.mjOBJ_ACTUATOR, name)
            for name in ("act_lift_fl", "act_lift_fr", "act_lift_rl", "act_lift_rr")
        ]
        self.act_lift_adrs = [int(self.model.actuator_actadr[a]) for a in self.act_lifts]
        self.act_hover_surge = self._id(mujoco.mjtObj.mjOBJ_ACTUATOR, "act_hover_surge")
        self.act_hover_yaw = self._id(mujoco.mjtObj.mjOBJ_ACTUATOR, "act_hover_yaw")

        # Rangefinder sensor addresses & site offsets
        self.rf_sensor_adrs = [
            int(self.model.sensor_adr[self._id(mujoco.mjtObj.mjOBJ_SENSOR, name)])
            for name in ("sens_rf_fl", "sens_rf_fr", "sens_rf_rl", "sens_rf_rr")
        ]
        self.rf_site_ids = [
            self._id(mujoco.mjtObj.mjOBJ_SITE, name)
            for name in ("rf_fl", "rf_fr", "rf_rl", "rf_rr")
        ]

        # Derived mass properties from compiled MJCF geometry
        self.total_mass_kg, self.cg_chassis, self.inertia_chassis = (
            compute_composite_mass_properties(self.model, self.data)
        )

        # Wind vector in world frame (m/s), configurable for disturbance gates
        self.wind_world_mps = np.zeros(3, dtype=np.float64)

    def _id(self, obj_type: mujoco.mjtObj, name: str) -> int:
        idx = mujoco.mj_name2id(self.model, obj_type, name)
        if idx < 0:
            raise KeyError(f"MuJoCo object '{name}' not found in compiled model.")
        return int(idx)

    def reset(self, init_speed_mps: float = 0.0, init_z_offset_m: float = 0.0) -> None:
        """Reset simulation state cleanly on the road datum (or elevated freefall height)."""
        mujoco.mj_resetData(self.model, self.data)
        self.data.qpos[2] = init_z_offset_m
        if init_speed_mps > 0.0:
            self.data.qvel[0] = init_speed_mps
            self.data.qvel[self.dof_fw] = init_speed_mps / self.profile.front_wheel_radius_m
            self.data.qvel[self.dof_rw] = init_speed_mps / self.profile.rear_wheel_radius_m
        mujoco.mj_forward(self.model, self.data)

    def read_contacts(self) -> ContactSummary:
        """Extract signed world-frame tyre normal loads and detect any hull contacts."""
        summary = ContactSummary()
        cf = np.zeros(6, dtype=np.float64)
        for idx in range(self.data.ncon):
            con = self.data.contact[idx]
            g1, g2 = int(con.geom1), int(con.geom2)
            mujoco.mj_contactForce(self.model, self.data, idx, cf)
            n_vec = con.frame[0:3]
            t1_vec = con.frame[3:6]
            t2_vec = con.frame[6:9]
            f_on_g2 = cf[0] * n_vec + cf[1] * t1_vec + cf[2] * t2_vec

            if g1 == self.ground_geom_id and g2 == self.front_tyre_geom_id:
                summary.front_world_force += f_on_g2
                summary.front_normal_n += max(0.0, float(f_on_g2[2]))
            elif g2 == self.ground_geom_id and g1 == self.front_tyre_geom_id:
                summary.front_world_force -= f_on_g2
                summary.front_normal_n += max(0.0, float(-f_on_g2[2]))
            elif g1 == self.ground_geom_id and g2 == self.rear_tyre_geom_id:
                summary.rear_world_force += f_on_g2
                summary.rear_normal_n += max(0.0, float(f_on_g2[2]))
            elif g2 == self.ground_geom_id and g1 == self.rear_tyre_geom_id:
                summary.rear_world_force -= f_on_g2
                summary.rear_normal_n += max(0.0, float(-f_on_g2[2]))
            elif g1 in self.hull_geom_ids or g2 in self.hull_geom_ids:
                summary.hull_contact_count += 1
                summary.hull_max_force_n = max(
                    summary.hull_max_force_n, float(np.linalg.norm(f_on_g2))
                )
        return summary

    def measure_tyre_surface_clearance(self) -> Tuple[float, float, bool]:
        """
        Compute tyre-to-surface clearance (m) using the 4 downward rangefinders and
        live wheel positions. Returns (min_tyre_gap_m, avg_rf_m, surface_valid).
        """
        rf_vals = [float(self.data.sensordata[adr]) for adr in self.rf_sensor_adrs]
        valid_rfs = [v for v in rf_vals if v >= 0.0]
        if not valid_rfs:
            return -1.0, -1.0, False

        r_ch = self.data.xmat[self.chassis_id].reshape(3, 3)
        down_world = -r_ch[:, 2]
        cos_tilt = max(0.25, float(-down_world[2]))

        ground_z_estimates = []
        for s_id, rf in zip(self.rf_site_ids, rf_vals):
            if rf >= 0.0:
                p_site = self.data.site_xpos[s_id]
                hit_pt = p_site + rf * down_world
                ground_z_estimates.append(float(hit_pt[2]))
        ground_z = float(np.mean(ground_z_estimates))

        fw_bottom_z = (
            float(self.data.xpos[self.front_wheel_body_id][2]) - self.profile.front_wheel_radius_m
        )
        rw_bottom_z = (
            float(self.data.xpos[self.rear_wheel_body_id][2]) - self.profile.rear_wheel_radius_m
        )
        gap_f = (fw_bottom_z - ground_z) * cos_tilt
        gap_r = (rw_bottom_z - ground_z) * cos_tilt
        return min(gap_f, gap_r), float(np.mean(valid_rfs)), True

    def apply_external_aero_and_rolling_resistance(
        self, contacts: ContactSummary
    ) -> Tuple[float, float]:
        """
        Apply physical aerodynamic drag (including ambient wind) to chassis via
        mj_applyFT at the true composite CG, and speed-dependent rolling resistance
        torque to wheels ONLY when in ground contact.
        Returns (aero_drag_power_w, rr_power_w).
        """
        self.data.qfrc_applied[:] = 0.0

        v_world = self.data.qvel[0:3]
        v_air = v_world - self.wind_world_mps
        speed_air = float(np.linalg.norm(v_air))
        aero_power_w = 0.0
        if speed_air > 1e-4:
            r_ch = self.data.xmat[self.chassis_id].reshape(3, 3)
            v_air_body = r_ch.T @ v_air
            q_dyn = 0.5 * self.profile.air_density_kgm3
            cda_x = self.profile.cda_m2
            cda_y = self.profile.cda_m2 * 2.4
            cda_z = self.profile.cda_m2 * 1.8
            f_drag_body = np.array(
                [
                    -q_dyn * cda_x * abs(v_air_body[0]) * v_air_body[0],
                    -q_dyn * cda_y * abs(v_air_body[1]) * v_air_body[1],
                    -q_dyn * cda_z * abs(v_air_body[2]) * v_air_body[2],
                ],
                dtype=np.float64,
            )
            f_drag_world = r_ch @ f_drag_body
            com_world = self.data.xpos[self.chassis_id] + r_ch @ self.cg_chassis
            zero_trq = np.zeros(3, dtype=np.float64)
            mujoco.mj_applyFT(
                self.model,
                self.data,
                f_drag_world,
                zero_trq,
                com_world,
                self.chassis_id,
                self.data.qfrc_applied,
            )
            aero_power_w = float(-np.dot(f_drag_world, v_world))

        omega_f = float(self.data.qvel[self.dof_fw])
        omega_r = float(self.data.qvel[self.dof_rw])
        rr_power_w = 0.0
        if contacts.front_normal_n > 1.0:
            tau_rr_f = (
                -self.profile.crr
                * contacts.front_normal_n
                * self.profile.front_wheel_radius_m
                * math.tanh(omega_f / 0.5)
            )
            self.data.qfrc_applied[self.dof_fw] += tau_rr_f
            rr_power_w += abs(tau_rr_f * omega_f)
        if contacts.rear_normal_n > 1.0:
            tau_rr_r = (
                -self.profile.crr
                * contacts.rear_normal_n
                * self.profile.rear_wheel_radius_m
                * math.tanh(omega_r / 0.5)
            )
            self.data.qfrc_applied[self.dof_rw] += tau_rr_r
            rr_power_w += abs(tau_rr_r * omega_r)

        return max(0.0, aero_power_w), rr_power_w


class VehicleMode(enum.Enum):
    ROAD = "ROAD"
    TRANSITION_TO_HOVER = "TRANSITION_TO_HOVER"
    HOVER = "HOVER"
    TRANSITION_TO_ROAD = "TRANSITION_TO_ROAD"
    SAFE_DESCENT = "SAFE_DESCENT"


@dataclass
class ControlCommand:
    """High-level operator commands (ordinary driver/pilot inputs)."""

    target_speed_mps: float = 0.0
    target_yaw_rate_radps: float = 0.0
    brake_fraction: float = 0.0
    request_hover: bool = False
    target_hover_gap_m: Optional[float] = None


@dataclass
class TelemetryFrame:
    """Section 6 compliant telemetry snapshot recorded at monotonic 400 Hz sim time."""

    sim_time_s: float
    dt_s: float
    mode: str
    mass_kg: float
    pos_x: float
    pos_y: float
    pos_z: float
    quat_w: float
    quat_x: float
    quat_y: float
    quat_z: float
    vel_x: float
    vel_y: float
    vel_z: float
    roll_deg: float
    pitch_deg: float
    yaw_deg: float
    steer_deg: float
    susp_f_m: float
    susp_r_m: float
    wheel_f_rpm: float
    wheel_r_rpm: float
    rear_slip_ratio: float
    front_normal_n: float
    rear_normal_n: float
    hull_contacts: int
    tyre_clearance_m: float
    balance_torque_nm: float
    rear_drive_torque_nm: float
    front_brake_torque_nm: float
    lift_cmd_fl_n: float
    lift_cmd_fr_n: float
    lift_cmd_rl_n: float
    lift_cmd_rr_n: float
    lift_act_fl_n: float
    lift_act_fr_n: float
    lift_act_rl_n: float
    lift_act_rr_n: float
    hover_surge_n: float
    road_wheel_power_kw: float
    hover_ideal_power_kw: float
    hover_bus_power_kw: float
    cumulative_energy_kj: float
    failure_reason: str = ""


class NevaldiController:
    """
    400 Hz dual-mode controller managing road traction/braking/steering,
    bounded low-speed balance assist, CG-calibrated 4-station hover allocation,
    continuous Road <-> Hover transitions, wheel spin-matching, and energy ledger.
    """

    def __init__(self, env: NevaldiEnvironment) -> None:
        self.env = env
        self.p = env.profile
        self.mode = VehicleMode.ROAD
        self.mode_enter_time = 0.0
        self.hover_blend = 0.0

        self.alt_int = 0.0
        self.speed_int = 0.0
        self.cumulative_energy_j = 0.0
        self.last_transition_time_s = 0.0
        self.transition_count = 0

        self.alloc_pinv = self._compute_lift_allocation_pinv()

    def _compute_lift_allocation_pinv(self) -> np.ndarray:
        """Build Moore-Penrose pseudoinverse about actual compiled composite CG."""
        cg_x, cg_y, _ = self.env.cg_chassis
        b_mat = np.zeros((3, 4), dtype=np.float64)
        for idx, (lx, ly, _lz) in enumerate(self.p.lift_stations_xyz_m):
            dx = lx - float(cg_x)
            dy = ly - float(cg_y)
            b_mat[0, idx] = 1.0
            b_mat[1, idx] = dy
            b_mat[2, idx] = -dx
        return np.linalg.pinv(b_mat)

    def get_controller_spec(self) -> Dict[str, Any]:
        """Return machine-readable controller architecture and gain specification."""
        return {
            "rate_hz": self.p.sim_rate_hz,
            "modes": [m.value for m in VehicleMode],
            "transition_ramps_s": {"to_hover": 0.85, "to_road_post_contact": 0.65},
            "low_speed_balance_assist": {
                "torque_limit_nm": [-450.0, 450.0],
                "full_authority_below_mps": 2.5,
                "strictly_zero_at_and_above_mps": 6.0,
                "kp_nm_per_rad": 950.0,
                "kd_nm_s_per_rad": 210.0,
            },
            "road_traction_and_braking": {
                "speed_kp_n_per_mps": 260.0,
                "speed_ki_n_per_m": 35.0,
                "traction_control_slip_ceiling": 0.12,
                "brake_distribution_front_rear": [0.65, 0.35],
                "target_max_brake_decel_g": 0.82,
                "abs_slip_threshold": 0.14,
                "drivetrain_efficiency_assumed": 0.90,
            },
            "hover_altitude_and_attitude_pid": {
                "altitude_kp_n_per_m": 2600.0,
                "altitude_ki_n_per_ms": 950.0,
                "altitude_kd_n_s_per_m": 1350.0,
                "roll_kp_nm_per_rad": 780.0,
                "roll_kd_nm_s_per_rad": 260.0,
                "pitch_kp_nm_per_rad": 1650.0,
                "pitch_kd_nm_s_per_rad": 480.0,
                "hover_surge_kp_n_per_mps": 220.0,
                "hover_yaw_kd_nm_s_per_rad": 260.0,
                "allocation_pinv_4x3": np.round(self.alloc_pinv, 6).tolist(),
            },
        }

    def reset(self) -> None:
        self.mode = VehicleMode.ROAD
        self.mode_enter_time = 0.0
        self.hover_blend = 0.0
        self.alt_int = 0.0
        self.speed_int = 0.0
        self.cumulative_energy_j = 0.0
        self.last_transition_time_s = 0.0
        self.transition_count = 0

    def step(self, cmd: ControlCommand) -> TelemetryFrame:
        """Execute one 400 Hz control + MuJoCo physics step and return telemetry."""
        env = self.env
        data = env.data
        p = self.p
        t = float(data.time)
        dt = p.dt

        # 1. Read physical state & contacts
        contacts = env.read_contacts()
        tyre_gap_m, _avg_rf, surface_valid = env.measure_tyre_surface_clearance()

        r_ch = data.xmat[env.chassis_id].reshape(3, 3)
        pos = data.xpos[env.chassis_id].copy()
        quat = data.qpos[3:7].copy()
        roll, pitch, yaw = quat_to_euler_xyz(quat)

        vel_world = data.qvel[0:3].copy()
        vel_body = r_ch.T @ vel_world
        angvel_body = data.qvel[3:6].copy()
        roll_rate, pitch_rate, yaw_rate = (
            float(angvel_body[0]),
            float(angvel_body[1]),
            float(angvel_body[2]),
        )

        v_fwd = float(vel_body[0])
        v_z_world = float(vel_world[2])
        omega_f = float(data.qvel[env.dof_fw])
        omega_r = float(data.qvel[env.dof_rw])
        steer_rad = float(data.qpos[env.qpos_steer])

        v_wheel_r = omega_r * p.rear_wheel_radius_m
        denom_slip = max(abs(v_fwd), abs(v_wheel_r), 1.5)
        rear_slip = (v_wheel_r - v_fwd) / denom_slip

        # 2. Mode State Machine (continuous physical transitions, zero snapping)
        target_gap = (
            cmd.target_hover_gap_m if cmd.target_hover_gap_m is not None else p.hover_tyre_gap_m
        )
        target_gap = max(p.hover_gap_min_m, min(p.hover_gap_max_m, target_gap))

        if cmd.request_hover and self.mode in (VehicleMode.ROAD, VehicleMode.TRANSITION_TO_ROAD):
            self.mode = VehicleMode.TRANSITION_TO_HOVER
            self.mode_enter_time = t
            self.last_transition_time_s = t
            self.transition_count += 1
        elif (not cmd.request_hover) and self.mode in (
            VehicleMode.HOVER,
            VehicleMode.TRANSITION_TO_HOVER,
        ):
            self.mode = VehicleMode.TRANSITION_TO_ROAD
            self.mode_enter_time = t
            self.last_transition_time_s = t
            self.transition_count += 1

        if not surface_valid and self.mode in (VehicleMode.HOVER, VehicleMode.TRANSITION_TO_HOVER):
            self.mode = VehicleMode.SAFE_DESCENT

        if self.mode == VehicleMode.TRANSITION_TO_HOVER:
            self.hover_blend = min(1.0, self.hover_blend + dt / 0.85)
            if self.hover_blend >= 1.0 and tyre_gap_m > 0.08:
                self.mode = VehicleMode.HOVER
        elif self.mode == VehicleMode.HOVER:
            self.hover_blend = 1.0
        elif self.mode == VehicleMode.TRANSITION_TO_ROAD:
            if contacts.front_normal_n > 150.0 and contacts.rear_normal_n > 150.0:
                self.hover_blend = max(0.0, self.hover_blend - dt / 0.65)
                if self.hover_blend <= 0.001:
                    self.hover_blend = 0.0
                    self.mode = VehicleMode.ROAD
                    self.alt_int = 0.0
        elif self.mode == VehicleMode.ROAD:
            self.hover_blend = 0.0

        # 3. Road Controls (steering, traction, braking, bounded low-speed balance assist)
        steer_cmd_rad = 0.0
        rear_torque_cmd = 0.0
        front_brake_cmd = 0.0
        balance_torque_cmd = 0.0

        wheels_on_ground = (contacts.front_normal_n + contacts.rear_normal_n) > 80.0
        on_road_authority = max(0.0, 1.0 - self.hover_blend)

        if self.mode == VehicleMode.ROAD or (
            self.mode == VehicleMode.TRANSITION_TO_ROAD and wheels_on_ground
        ):
            max_lean_rad = math.radians(min(p.target_lean_deg - 2.0, 36.0))
            if abs(v_fwd) > 2.0:
                desired_roll = math.atan2(-v_fwd * cmd.target_yaw_rate_radps, p.gravity_mps2)
                desired_roll = max(-max_lean_rad, min(max_lean_rad, desired_roll))
            else:
                desired_roll = 0.0

            steer_limit_now = math.radians(p.steering_limit_deg) * (
                1.0 / (1.0 + 0.045 * abs(v_fwd))
            )
            steer_limit_now = max(math.radians(4.0), steer_limit_now)

            if abs(v_fwd) < 1.8:
                steer_cmd_rad = max(
                    -steer_limit_now, min(steer_limit_now, 0.8 * cmd.target_yaw_rate_radps)
                )
            else:
                ff_steer = math.atan2(
                    p.wheelbase_m * cmd.target_yaw_rate_radps,
                    max(abs(v_fwd), 3.0) * math.cos(math.radians(p.rake_deg)),
                )
                v_sched = 1.0 / max(abs(v_fwd) / 8.0, 0.65)
                kp_roll = 1.45 * v_sched
                kd_roll = 0.38 * v_sched
                steer_cmd_rad = ff_steer - kp_roll * (roll - desired_roll) - kd_roll * roll_rate
                steer_cmd_rad = max(-steer_limit_now, min(steer_limit_now, steer_cmd_rad))

            # Explicit bounded low-speed balance assist (strictly zeroed >= 6.0 m/s)
            if abs(v_fwd) < 6.0:
                fade = 1.0 if abs(v_fwd) <= 2.5 else (6.0 - abs(v_fwd)) / 3.5
                balance_torque_cmd = (
                    fade
                    * on_road_authority
                    * (-950.0 * (roll - desired_roll) - 210.0 * roll_rate)
                )
                balance_torque_cmd = max(-450.0, min(450.0, balance_torque_cmd))

            if wheels_on_ground:
                if cmd.brake_fraction > 0.01:
                    bf = max(0.0, min(1.0, cmd.brake_fraction))
                    target_decel = bf * 0.82 * p.gravity_mps2
                    total_brake_force = env.total_mass_kg * target_decel
                    abs_f = 1.0 if (omega_f * p.front_wheel_radius_m) > 0.86 * v_fwd else 0.25
                    abs_r = 1.0 if (omega_r * p.rear_wheel_radius_m) > 0.86 * v_fwd else 0.25
                    sign_f = math.tanh(omega_f / 0.35)
                    sign_r = math.tanh(omega_r / 0.35)
                    front_brake_cmd = -sign_f * abs_f * min(
                        p.front_brake_max_torque_nm,
                        0.65 * total_brake_force * p.front_wheel_radius_m,
                    )
                    rear_torque_cmd = -sign_r * abs_r * min(
                        p.rear_brake_max_torque_nm,
                        0.35 * total_brake_force * p.rear_wheel_radius_m,
                    )
                    self.speed_int = 0.0
                else:
                    speed_err = cmd.target_speed_mps - v_fwd
                    self.speed_int = max(-20.0, min(20.0, self.speed_int + speed_err * dt))
                    f_ff = (
                        0.5 * p.air_density_kgm3 * p.cda_m2 * max(0.0, v_fwd) ** 2
                        + p.crr * env.total_mass_kg * p.gravity_mps2
                    )
                    f_cmd = f_ff + 260.0 * speed_err + 35.0 * self.speed_int
                    if cmd.target_speed_mps <= 0.05 and abs(v_fwd) < 0.5:
                        f_cmd = -120.0 * v_fwd
                    raw_torque = f_cmd * p.rear_wheel_radius_m * on_road_authority
                    power_limited_torque = p.rear_motor_peak_power_w / max(abs(omega_r), 1.0)
                    max_drive_now = min(p.rear_motor_peak_torque_nm, power_limited_torque)
                    if rear_slip > 0.12 and raw_torque > 0.0:
                        raw_torque *= max(0.15, 1.0 - 4.0 * (rear_slip - 0.12))
                    rear_torque_cmd = max(
                        -p.rear_brake_max_torque_nm, min(max_drive_now, raw_torque)
                    )
        else:
            steer_cmd_rad = 0.0
            balance_torque_cmd = 0.0
            if self.mode == VehicleMode.TRANSITION_TO_ROAD and not wheels_on_ground:
                omega_f_target = v_fwd / p.front_wheel_radius_m
                omega_r_target = v_fwd / p.rear_wheel_radius_m
                front_brake_cmd = max(-35.0, min(35.0, 2.5 * (omega_f_target - omega_f)))
                rear_torque_cmd = max(-45.0, min(45.0, 3.0 * (omega_r_target - omega_r)))
            else:
                front_brake_cmd = max(-15.0, min(15.0, -0.8 * omega_f))
                rear_torque_cmd = max(-15.0, min(15.0, -0.8 * omega_r))

        # 4. Hover Lift & Horizontal Vector Drive Controls
        lift_cmd = np.zeros(4, dtype=np.float64)
        hover_surge_cmd = 0.0
        hover_yaw_cmd = 0.0

        if self.mode in (
            VehicleMode.TRANSITION_TO_HOVER,
            VehicleMode.HOVER,
            VehicleMode.TRANSITION_TO_ROAD,
            VehicleMode.SAFE_DESCENT,
        ):
            weight_n = env.total_mass_kg * p.gravity_mps2
            cos_att = max(0.65, math.cos(roll) * math.cos(pitch))

            if self.mode == VehicleMode.SAFE_DESCENT:
                fz_cmd = weight_n * 0.92 + 600.0 * (-0.5 - v_z_world)
                roll_ref, pitch_ref = 0.0, 0.0
            elif self.mode == VehicleMode.TRANSITION_TO_ROAD:
                if wheels_on_ground:
                    fz_cmd = weight_n * self.hover_blend * 0.85
                else:
                    v_z_target = -0.35 if tyre_gap_m > 0.08 else -0.18
                    fz_cmd = (weight_n / cos_att) + 1400.0 * (v_z_target - v_z_world)
                roll_ref, pitch_ref = 0.0, 0.0
            else:
                gap_ref = target_gap * self.hover_blend
                gap_err = gap_ref - max(0.0, tyre_gap_m)
                if self.mode == VehicleMode.HOVER:
                    self.alt_int = max(-0.25, min(0.25, self.alt_int + gap_err * dt))
                else:
                    self.alt_int = 0.0

                kp_z = 2600.0
                ki_z = 950.0
                kd_z = 1350.0
                fz_hover = (
                    (weight_n / cos_att) + kp_z * gap_err + ki_z * self.alt_int - kd_z * v_z_world
                )
                fz_cmd = self.hover_blend * fz_hover

                roll_ref = max(-0.18, min(0.18, -0.25 * cmd.target_yaw_rate_radps))
                pitch_ref = 0.0

            tau_roll = self.hover_blend * (-780.0 * (roll - roll_ref) - 260.0 * roll_rate)
            tau_pitch = self.hover_blend * (-1650.0 * (pitch - pitch_ref) - 480.0 * pitch_rate)

            wrench = np.array([fz_cmd, tau_roll, tau_pitch], dtype=np.float64)
            lift_cmd = self.alloc_pinv @ wrench
            lift_cmd = np.clip(lift_cmd, 0.0, p.max_station_thrust_n)

            if self.mode in (VehicleMode.HOVER, VehicleMode.TRANSITION_TO_HOVER):
                v_target_hover = min(cmd.target_speed_mps, p.hover_stage1_mps)
                if cmd.brake_fraction > 0.01:
                    v_target_hover = 0.0
                f_aero_ff = 0.5 * p.air_density_kgm3 * p.cda_m2 * abs(v_fwd) * v_fwd
                hover_surge_cmd = self.hover_blend * (f_aero_ff + 220.0 * (v_target_hover - v_fwd))
                hover_surge_cmd = max(-1200.0, min(1800.0, hover_surge_cmd))
                hover_yaw_cmd = self.hover_blend * (260.0 * (cmd.target_yaw_rate_radps - yaw_rate))
                hover_yaw_cmd = max(-350.0, min(350.0, hover_yaw_cmd))

        # 5. Write Actuator Controls & External Physical Forces, Step 400 Hz
        data.ctrl[env.act_steer] = steer_cmd_rad
        data.ctrl[env.act_rear_drive] = rear_torque_cmd
        data.ctrl[env.act_front_brake] = front_brake_cmd
        data.ctrl[env.act_balance] = balance_torque_cmd
        for i, act_id in enumerate(env.act_lifts):
            data.ctrl[act_id] = float(lift_cmd[i])
        data.ctrl[env.act_hover_surge] = hover_surge_cmd
        data.ctrl[env.act_hover_yaw] = hover_yaw_cmd

        env.apply_external_aero_and_rolling_resistance(contacts)
        mujoco.mj_step(env.model, data)

        # 6. Power & Energy Accounting (Momentum Theory for Lift + Wheel Mechanical Power)
        lift_act = np.array([float(data.act[adr]) for adr in env.act_lift_adrs], dtype=np.float64)
        disk_area_each = 0.25 * p.total_lift_disk_area_m2
        denom_mt = math.sqrt(2.0 * p.air_density_kgm3 * disk_area_each)
        hover_ideal_w = float(np.sum(np.maximum(lift_act, 0.0) ** 1.5) / denom_mt)
        hover_surge_act = float(data.act[env.model.actuator_actadr[env.act_hover_surge]])
        hover_surge_w = abs(hover_surge_act * v_fwd) + 0.15 * abs(hover_surge_act) * math.sqrt(
            abs(hover_surge_act) / (2.0 * p.air_density_kgm3 * 0.08)
        )
        hover_bus_w = (hover_ideal_w + hover_surge_w) / p.hover_bus_efficiency_assumed

        road_wheel_w = max(0.0, rear_torque_cmd * omega_r) if wheels_on_ground else 0.0
        total_bus_w = hover_bus_w + (road_wheel_w / 0.90)
        self.cumulative_energy_j += total_bus_w * dt

        return TelemetryFrame(
            sim_time_s=float(data.time),
            dt_s=dt,
            mode=self.mode.value,
            mass_kg=env.total_mass_kg,
            pos_x=float(pos[0]),
            pos_y=float(pos[1]),
            pos_z=float(pos[2]),
            quat_w=float(quat[0]),
            quat_x=float(quat[1]),
            quat_y=float(quat[2]),
            quat_z=float(quat[3]),
            vel_x=float(vel_world[0]),
            vel_y=float(vel_world[1]),
            vel_z=float(vel_world[2]),
            roll_deg=math.degrees(roll),
            pitch_deg=math.degrees(pitch),
            yaw_deg=math.degrees(yaw),
            steer_deg=math.degrees(steer_rad),
            susp_f_m=float(data.qpos[env.qpos_susp_f]),
            susp_r_m=float(data.qpos[env.qpos_susp_r]),
            wheel_f_rpm=omega_f * 60.0 / (2.0 * math.pi),
            wheel_r_rpm=omega_r * 60.0 / (2.0 * math.pi),
            rear_slip_ratio=rear_slip,
            front_normal_n=contacts.front_normal_n,
            rear_normal_n=contacts.rear_normal_n,
            hull_contacts=contacts.hull_contact_count,
            tyre_clearance_m=tyre_gap_m,
            balance_torque_nm=balance_torque_cmd,
            rear_drive_torque_nm=rear_torque_cmd,
            front_brake_torque_nm=front_brake_cmd,
            lift_cmd_fl_n=float(lift_cmd[0]),
            lift_cmd_fr_n=float(lift_cmd[1]),
            lift_cmd_rl_n=float(lift_cmd[2]),
            lift_cmd_rr_n=float(lift_cmd[3]),
            lift_act_fl_n=float(lift_act[0]),
            lift_act_fr_n=float(lift_act[1]),
            lift_act_rl_n=float(lift_act[2]),
            lift_act_rr_n=float(lift_act[3]),
            hover_surge_n=hover_surge_act,
            road_wheel_power_kw=road_wheel_w / 1000.0,
            hover_ideal_power_kw=hover_ideal_w / 1000.0,
            hover_bus_power_kw=hover_bus_w / 1000.0,
            cumulative_energy_kj=self.cumulative_energy_j / 1000.0,
            failure_reason="" if contacts.hull_contact_count == 0 else "HULL_CONTACT",
        )


def save_telemetry_csv(filepath: str, frames: Sequence[TelemetryFrame]) -> None:
    """Persist recorded simulation frames to CSV matching Section 6 telemetry fields."""
    if not frames:
        return
    fieldnames = [f.name for f in dataclasses.fields(TelemetryFrame)]
    with open(filepath, "w", newline="", encoding="utf-8") as fh:
        writer = csv.DictWriter(fh, fieldnames=fieldnames)
        writer.writeheader()
        for fr in frames:
            writer.writerow(dataclasses.asdict(fr))
