"""Direct driver inputs for the verified NV-001 plant in Meridian.

The lab's target-speed and gap controller stays in its original package for
reference. Here one call owns exactly one MuJoCo step. Only actuators and
the package's aerodynamic and rolling forces act on the free vehicle.
"""
import math

import mujoco as mj
import numpy as np


STOW_RAD = 1.57


def fit_stand(root):
    """Attach only to the composed Meridian chassis. Preserve stock joint indices."""
    import xml.etree.ElementTree as ET
    chassis = root.find("./worldbody/body[@name='chassis']")
    stand = ET.SubElement(chassis, "body", name="parking_stand", pos="-.14 0 .32")
    ET.SubElement(stand, "joint", name="parking_hinge", type="hinge", axis="0 1 0",
                  range=f"0 {STOW_RAD}", damping="3", armature=".03")
    for side in (-1, 1):
        ET.SubElement(stand, "geom", name=f"stand_foot_{side}", type="capsule",
                      fromto=f"0 {side*.15} 0 0 {side*.32} -.30", size=".018",
                      mass=".35", material="mat_dark_metal")
    ET.SubElement(root.find("actuator"), "position", name="fold_stand",
                  joint="parking_hinge", kp="500", kv="10", forcerange="-65 65",
                  ctrlrange=f"0 {STOW_RAD}")


class ManualNV001:
    def __init__(self, env, module, contact_step=mj.mj_step):
        self._contact_step = contact_step
        self.env, self.module = env, module
        p = env.profile
        # Fixed static trim about the compiled occupied CG. The station
        # order is front left/right, rear left/right. No attitude feedback.
        front_x, rear_x = (p.lift_stations_xyz_m[i][0] for i in (0, 2))
        front = (env.cg_chassis[0] - rear_x) / (front_x - rear_x)
        self.trim = 2. * np.array([front, front, 1. - front, 1. - front])
        self.reset()

    def reset(self, airborne=False):
        self.initial_stand_down = not airborne
        if airborne:
            self.env.data.joint("parking_hinge").qpos[0] = STOW_RAD
        self.cumulative_energy_j = 0.

    def _lift(self, cmd):
        p = self.env.profile
        # Positive pitch raises the nose and positive roll lowers the right
        # side. Scale the differential with collective so zero means off.
        x, y = cmd["pitch"], cmd["roll"]
        mean = cmd["lift"] * p.peak_vertical_lift_n / 4.
        requested = mean * (self.trim + [x + y, x - y, -x + y, -x - y])
        return np.clip(requested, 0., p.max_station_thrust_n)

    def step(self, cmd):
        e = self.env
        d, p = e.data, e.profile
        speed = float(d.xmat[e.chassis_id].reshape(3, 3)[:, 0] @ d.qvel[:3])
        wf, wr = float(d.qvel[e.dof_fw]), float(d.qvel[e.dof_rw])
        limits = e.model.actuator_ctrlrange
        u = d.ctrl
        u[:] = 0.  # Includes act_balance_roll. Never command a righting torque.
        # Independent position target. Never infer intent from motion or throttle.
        d.actuator("fold_stand").ctrl[0] = 0. if cmd["stand_deployed"] else STOW_RAD
        brake = cmd["brake"]
        # Friction brakes oppose each wheel's actual spin, including in reverse.
        u[e.act_front_brake] = -brake * p.front_brake_max_torque_nm * math.tanh(wf / .35)
        u[e.act_rear_drive] = -brake * p.rear_brake_max_torque_nm * math.tanh(wr / .35)
        if cmd["mode"]:
            u[e.act_lifts] = self._lift(cmd)
            lo, hi = limits[e.act_hover_surge]
            retarding = (lo if speed >= 0. else -hi) * brake * math.tanh(speed / .35)
            u[e.act_hover_surge] = min(hi, cmd["power"] * hi + retarding)
            u[e.act_hover_yaw] = cmd["yaw"] * limits[e.act_hover_yaw, 1]
        else:
            u[e.act_steer] = cmd["yaw"] * limits[e.act_steer, 1]
            # The limit is on motor torque and power, never vehicle speed.
            available = min(p.rear_motor_peak_torque_nm, p.rear_motor_peak_power_w / max(abs(wr), 1.))
            u[e.act_rear_drive] += cmd["power"] * available
            u[e.act_rear_drive] = min(u[e.act_rear_drive], limits[e.act_rear_drive, 1])

        e.apply_external_aero_and_rolling_resistance(e.read_contacts())
        self._contact_step(e.model, d)
        return self._report(speed, wf, wr, cmd["mode"])

    def _report(self, speed, wf, wr, hover):
        """Keep the package telemetry and energy convention, using the
        forces actually integrated this step (before the next filter update).
        """
        e = self.env
        d, p = e.data, e.profile
        forces = d.actuator_force
        lift = forces[e.act_lifts]
        surge = float(forces[e.act_hover_surge])
        drive = float(forces[e.act_rear_drive])
        contact = e.read_contacts()
        clearance, _, _ = e.measure_tyre_surface_clearance()
        radial = wr * p.rear_wheel_radius_m
        ideal = float(sum(lift ** 1.5)) / math.sqrt(2. * p.air_density_kgm3 * p.total_lift_disk_area_m2 / 4.)
        surge_w = abs(surge * speed) + .15 * abs(surge) * math.sqrt(abs(surge) / (2. * p.air_density_kgm3 * .08))
        hover_w = (ideal + surge_w) / p.hover_bus_efficiency_assumed
        wheel_w = max(0., drive * wr)
        self.cumulative_energy_j += (hover_w + wheel_w / .90) * p.dt
        x, y, z = d.qpos[:3]
        w, qx, qy, qz = d.qpos[3:7]
        vx, vy, vz = d.qvel[:3]
        roll, pitch, yaw = self.module.quat_to_euler_xyz(d.qpos[3:7])
        return self.module.TelemetryFrame(
            sim_time_s=d.time, dt_s=p.dt, mode="HOVER" if hover else "ROAD", mass_kg=e.total_mass_kg,
            pos_x=x, pos_y=y, pos_z=z, quat_w=w, quat_x=qx, quat_y=qy, quat_z=qz,
            vel_x=vx, vel_y=vy, vel_z=vz, roll_deg=math.degrees(roll),
            pitch_deg=math.degrees(pitch), yaw_deg=math.degrees(yaw),
            steer_deg=math.degrees(d.qpos[e.qpos_steer]),
            susp_f_m=d.qpos[e.qpos_susp_f], susp_r_m=d.qpos[e.qpos_susp_r],
            wheel_f_rpm=wf * 30. / math.pi, wheel_r_rpm=wr * 30. / math.pi,
            rear_slip_ratio=(radial - speed) / max(abs(speed), abs(radial), 1.5),
            front_normal_n=contact.front_normal_n, rear_normal_n=contact.rear_normal_n,
            hull_contacts=contact.hull_contact_count, tyre_clearance_m=clearance,
            balance_torque_nm=float(forces[e.act_balance]), rear_drive_torque_nm=drive,
            front_brake_torque_nm=float(forces[e.act_front_brake]),
            lift_cmd_fl_n=d.ctrl[e.act_lifts[0]], lift_cmd_fr_n=d.ctrl[e.act_lifts[1]],
            lift_cmd_rl_n=d.ctrl[e.act_lifts[2]], lift_cmd_rr_n=d.ctrl[e.act_lifts[3]],
            lift_act_fl_n=lift[0], lift_act_fr_n=lift[1], lift_act_rl_n=lift[2], lift_act_rr_n=lift[3],
            hover_surge_n=surge, road_wheel_power_kw=wheel_w / 1000.,
            hover_ideal_power_kw=ideal / 1000., hover_bus_power_kw=hover_w / 1000.,
            cumulative_energy_kj=self.cumulative_energy_j / 1000.,
            failure_reason="HULL_CONTACT" if contact.hull_contact_count else "",
        )

    def feedback(self):
        e = self.env
        actual = e.data.actuator_force
        lift = actual[e.act_lifts].tolist()
        return dict(lift_n=sum(lift), lift_stations_n=lift, hover_yaw_nm=float(actual[e.act_hover_yaw]))
