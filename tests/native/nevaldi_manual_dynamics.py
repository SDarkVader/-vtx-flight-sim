"""Offline NV-001 actuator and rigid-body checks on the real Meridian survey.

Run this file with the native Python dependencies and a private temporary
directory. No launcher, loopback service, pilot, renderer or saved flight.
"""
import json
import math
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

import mujoco as mj
import numpy as np

ROOT = Path(__file__).resolve().parents[2]
RUNTIME = ROOT / "native/runtime"
sys.path[:0] = [str(RUNTIME), str(ROOT / "src")]

from meridian_grade import PIN, make_meridian_world
from meridian_vehicles import HZ, SPAWNS, Session, Vehicle, _command
from vtx.world import world_fingerprint

FAMILY = "nevaldi-nv001"


class ManualDynamics(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        world = make_meridian_world()
        if world_fingerprint(world) != PIN:
            raise RuntimeError("Unverified Meridian test world")
        cls.world = world
        cls.v = Vehicle(RUNTIME, world, FAMILY)
        print("World", PIN, "NV-001", cls.v.rig["commit"], cls.v.rig["model_xml_sha256"])

    def setUp(self):
        self.v.place(*SPAWNS[FAMILY])
        self.e, self.d = self.v.plant, self.v.data
        self.assertEqual(self.e.profile.profile_id, "nv001")
        self.assertEqual(self.v.model.opt.timestep, .0025)
        self.assertEqual(self.v.snapshot()["held"]["lift"], 0.)
        self.assertAlmostEqual(self.e.total_mass_kg, 300.)

    def drive(self, ticks, **cmd):
        self.v.held = _command(self.v, {"command": cmd})
        self.v.advance(ticks)
        snap = self.v.snapshot()
        json.dumps(snap, allow_nan=False)
        self.assertEqual(snap["rendering_truth"]["command"], self.v.held)
        self.assertAlmostEqual(self.d.time, self.v.ticks / HZ)
        return snap["meridian_vehicle"]["telemetry"]

    def test_power_above_both_old_targets_and_no_state_writes(self):
        # Capture both sides of EVERY integration, including the mode switch.
        # No command, report or renderer may set the pose, velocity or spool.
        def state():
            return tuple(a.tobytes() for a in (self.d.qpos, self.d.qvel, self.d.act))

        expected, original = state(), mj.mj_step
        calls = 0

        def checked(model, data):
            nonlocal expected, calls
            self.assertEqual(expected, state())
            self.assertEqual(data.ctrl[self.e.act_balance], 0.)
            self.assertTrue((data.ctrl >= model.actuator_ctrlrange[:, 0]).all())
            self.assertTrue((data.ctrl <= model.actuator_ctrlrange[:, 1]).all())
            original(model, data)
            expected = state()
            calls += 1

        with patch.object(mj, "mj_step", checked):
            self.drive(10 * HZ, power=1.)
            road = np.linalg.norm(self.d.qvel[:3])
            self.assertGreater(road, 60.)
            self.assertEqual(self.v.report.rear_drive_torque_nm, self.e.profile.rear_motor_peak_torque_nm)
            self.assertEqual(self.v.report.hull_contacts, 0)
            hover = self.drive(300, mode=True, lift=.87)
            speed = np.linalg.norm(self.d.qvel[:3])
            self.assertGreater(speed, road)
            self.assertGreater(hover["hover_surge_n"], 1790.)
            self.assertGreater(hover["tyre_clearance_m"], .1)
            self.assertEqual(hover["front_normal_n"] + hover["rear_normal_n"], 0.)
            self.assertEqual(hover["rear_drive_torque_nm"], 0.)
            self.drive(1, mode=False, lift=0., power=0.)
            self.assertEqual(expected, state())
        self.assertEqual(calls, self.v.ticks)
        print(f"Road {road:.3f} m/s at 10 s, in hover {speed:.3f} m/s at 10.75 s, "
              f"{hover['hover_surge_n']:.2f} N surge, {calls} continuous steps")

    def test_manual_lift_transient(self):
        p = self.e.profile
        weight = self.e.total_mass_kg * p.gravity_mps2
        self.drive(100, mode=True)
        self.assertEqual(self.v.owner.feedback()["lift_n"], 0.)
        self.assertGreater(self.v.report.front_normal_n + self.v.report.rear_normal_n, 0.)
        self.v.place(*SPAWNS[FAMILY])
        launch = self.drive(HZ, mode=True, lift=.8)
        self.assertGreater(launch["tyre_clearance_m"], .2)
        self.assertGreater(self.d.qvel[2], .6)
        self.drive(183, lift=.6)
        trim = self.drive(HZ, lift=weight / p.peak_vertical_lift_n)
        self.assertAlmostEqual(trim["lift_n"], weight, delta=.001)
        self.assertLess(abs(self.d.qvel[2]), .1)
        self.assertEqual(trim["front_normal_n"] + trim["rear_normal_n"], 0.)
        self.assertGreater(trim["tyre_clearance_m"], .4)
        print(f"Lift {trim['lift_n']:.3f} N, tyre clearance {trim['tyre_clearance_m']:.3f} m, "
              f"vertical speed {self.d.qvel[2]:.4f} m/s")

    def test_cut_spools_down_then_falls_under_gravity(self):
        high = self.drive(2 * HZ, mode=True, lift=.94)
        self.assertGreater(high["tyre_clearance_m"], 3.)
        self.assertGreater(self.d.qvel[2], 4.)
        # The 60 ms XML filter decays after de-energizing in air. Check
        # the actual force on step 25, after 24 completed filter updates.
        cut = self.drive(25, mode=False)
        self.assertEqual(sum(self.d.ctrl[self.e.act_lifts]), 0.)
        self.assertAlmostEqual(cut["lift_n"], high["lift_n"] / math.e, delta=1.e-6)
        idle = self.drive(HZ - 25)
        self.assertLess(idle["lift_n"], .001)
        self.assertLess(self.d.qvel[2], -3.)
        self.assertEqual(self.d.ncon, 0)
        # Check the composite centre of mass, independent of suspension motion.
        mj.mj_subtreeVel(self.v.model, self.d)
        vz = self.d.subtree_linvel[self.e.chassis_id, 2]
        self.drive(40)
        mj.mj_subtreeVel(self.v.model, self.d)
        az = (self.d.subtree_linvel[self.e.chassis_id, 2] - vz) / .1
        self.assertAlmostEqual(az, self.v.model.opt.gravity[2], delta=.1)
        print(f"Cut from {high['lift_n']:.2f} N to {cut['lift_n']:.2f} N in 60 ms, "
              f"free acceleration {az:.4f} m/s² with drag")

    def test_analogue_controls_and_limits(self):
        for bad in (-1.e-6, 1.000001, True, float("nan"), float("inf")):
            with self.assertRaises(ValueError):
                _command(self.v, {"command": {"lift": bad}})
        with self.assertRaises(ValueError):
            _command(self.v, {"command": {"target_speed_mps": 5.}})
        e, d = self.e, self.d
        self.drive(1, power=.234567, yaw=-.012345)
        self.assertAlmostEqual(d.ctrl[e.act_steer], -.012345 * e.model.actuator_ctrlrange[e.act_steer, 1])
        self.assertAlmostEqual(d.ctrl[e.act_rear_drive], .234567 * e.profile.rear_motor_peak_torque_nm)
        self.drive(250, power=1., yaw=0.)
        coast = self.drive(1, power=0.)
        self.assertEqual(coast["rear_drive_torque_nm"], 0.)
        self.assertEqual(coast["front_brake_torque_nm"], 0.)
        brake = self.drive(1, brake=.45)
        self.assertLess(brake["front_brake_torque_nm"], 0.)
        self.assertLess(brake["rear_drive_torque_nm"], 0.)
        self.drive(1, brake=0., mode=True, lift=.5, power=.22123, yaw=.00127)
        self.assertAlmostEqual(d.ctrl[e.act_hover_surge], 1800. * .22123)
        self.assertAlmostEqual(d.ctrl[e.act_hover_yaw], 350. * .00127)
        neutral = d.ctrl[e.act_lifts]
        gain = .5 * e.profile.peak_vertical_lift_n / 4.
        self.drive(1, pitch=.000123)
        np.testing.assert_allclose(d.ctrl[e.act_lifts] - neutral, .000123 * gain * np.array([1, 1, -1, -1]))
        self.drive(1, pitch=0., roll=-.000235)
        np.testing.assert_allclose(d.ctrl[e.act_lifts] - neutral, -.000235 * gain * np.array([1, -1, 1, -1]))
        self.drive(1, pitch=1., roll=1., lift=1.)
        self.assertEqual(d.ctrl[e.act_lifts].max(), e.profile.max_station_thrust_n)
        self.drive(1, lift=0., power=0.)
        self.assertEqual(sum(d.ctrl[e.act_lifts]), 0.)
        self.assertEqual(d.ctrl[e.act_hover_surge], 0.)

    def test_motor_power_envelope_with_unloaded_rear_wheel(self):
        self.drive(2 * HZ, mode=True, lift=.94)
        wheel = self.drive(HZ // 2, mode=False, power=1.)
        self.assertEqual(self.d.ncon, 0)
        self.assertGreater(wheel["rear_drive_torque_nm"], 0.)
        self.assertLess(wheel["rear_drive_torque_nm"], self.e.profile.rear_motor_peak_torque_nm)
        self.assertAlmostEqual(wheel["road_wheel_power_kw"], self.e.profile.rear_motor_peak_power_w / 1000.)
        print(f"Motor {wheel['rear_drive_torque_nm']:.2f} Nm, {wheel['road_wheel_power_kw']:.2f} kW")

    def test_grade_clearance_tracks_both_axles_without_mutating_the_plant(self):
        for heading in (0., 180.):
            with self.subTest(heading=heading):
                self.v.place([0., 800.], heading)
                first = self.drive(1)
                self.assertEqual(first["front_normal_n"] + first["rear_normal_n"], 0.)
                self.assertAlmostEqual(first["tyre_clearance_m"], .012, delta=.0003)
                self.assertLess(self.v.report.tyre_clearance_m, -.01)
                loaded = self.drive(150)
                self.assertGreater(min(loaded["front_normal_n"], loaded["rear_normal_n"]), 500.)
                self.assertLess(abs(loaded["tyre_clearance_m"]), .001)
                state = (self.d.qpos, self.d.qvel, self.d.act, self.d.ctrl, self.d.qacc_warmstart)
                before = [a.tobytes() for a in state]
                self.assertEqual(self.v.snapshot()["meridian_vehicle"]["telemetry"], loaded)
                # A missing surface must not silently substitute a zero reading.
                with patch.object(mj, "mj_ray", return_value=-1.):
                    fallback = self.v.snapshot()["meridian_vehicle"]["telemetry"]
                self.assertEqual(fallback["tyre_clearance_m"], self.v.report.tyre_clearance_m)
                self.assertEqual([a.tobytes() for a in state], before)

    def test_flat_runway_and_elevated_cargo_deck_keep_original_clearance(self):
        for xy, bearing in (([-3885., 0.], 90.), ([-3353.292, 5726.765], 9.703)):
            with self.subTest(xy=xy):
                self.v.place(xy, bearing)
                for ticks in (1, 150):
                    shown = self.drive(ticks)["tyre_clearance_m"]
                    self.assertEqual(shown, self.v.report.tyre_clearance_m)
                    self.assertAlmostEqual(shown, .012 if ticks == 1 else 0., delta=.001)

    def test_w1_airborne_spin_after_steering(self):
        # Same 20 ms manual input samples that caused the original W1
        # runaway at 11.9 s. No pose, velocity or wheel writes.
        self.v.place([-546., -154.], 0.)
        peak = spin = 0.
        hit = False
        for i in range(16 * 50):
            t = i / 50
            self.v.held.update(power=min(1., .42*t), yaw=float(8 <= t < 8.22))
            self.v.advance(8)
            hit |= bool(self.v.report.hull_contacts)
            peak = max(peak, np.linalg.norm(self.d.qvel[:3]))
            spin = max(spin, np.linalg.norm(self.d.qvel[3:6]))
            self.assertEqual(self.v.report.balance_torque_nm, 0.)
            self.assertAlmostEqual(self.d.time, (i+1) / 50)
        self.assertTrue(hit)
        self.assertGreater(peak, 45.)
        self.assertLess(peak, 65.)  # Regression bands for this impact only.
        self.assertLess(spin, 80.)
        self.assertFalse(self.d.warning.number.any())
        print(f"W1 peak {peak:.2f} m/s, {spin:.2f} rad/s")

    def session_request(self):
        seat = Session(RUNTIME)
        seat.vehicle, seat.world = self.v, self.world

        def request(action, **kwargs):
            return seat.exchange(self.world, dict(action=action, family=FAMILY,
                                 generation=self.v.generation, run_id=self.v.run_id, **kwargs))
        return request

    def test_live_clock_collision_cost_pause_and_retry(self):
        request = self.session_request()
        with patch("meridian_vehicles.time.monotonic") as clock:
            clock.return_value = 30.
            request("start")
            clock.side_effect = [30.041, 30.341]  # impact solve cost 300 ms
            first = request("poll")
            clock.side_effect = None
            clock.return_value = 30.341
            second = request("poll")
            self.assertAlmostEqual(first["observation"]["t_s"], .04)
            self.assertAlmostEqual(second["observation"]["t_s"], .08)
            self.assertEqual(request("poll")["t"], second["t"])
            request("pause", paused=True)
            clock.return_value = 60.
            request("pause", paused=False)
            self.assertEqual(request("poll")["t"], second["t"])
            clock.return_value = 60.041
            live = request("poll")
            self.assertAlmostEqual(live["t"], .12)
            self.assertAlmostEqual(live["t"], live["meridian_vehicle"]["ticks"] / HZ)
            request("end")

    def test_fault_keeps_last_good_pose_and_end_available(self):
        for kind in ("time", "velocity", "boundary"):
            with self.subTest(kind=kind), patch("meridian_vehicles.time.monotonic") as clock:
                clock.return_value = 100.
                request = self.session_request()
                request("start")
                clock.return_value += .04
                good = request("poll")
                clock.return_value += .04
                step = self.v.owner.step

                def fault(cmd):
                    report = step(cmd)
                    if kind == "time":
                        self.d.time = 0.
                    elif kind == "velocity":
                        self.d.qvel[0] = float("nan")
                    else:
                        self.d.qpos[0] = self.world.half + 1.
                    return report

                with patch.object(self.v.owner, "step", side_effect=fault) as solver:
                    stopped = request("poll")
                    self.assertTrue(stopped["active"] and stopped["paused"] and stopped["run_fault"])
                    self.assertEqual(stopped["observation"], good["observation"])
                    self.assertEqual(stopped["meridian_vehicle"]["body"], good["meridian_vehicle"]["body"])
                    json.dumps(stopped, allow_nan=False)
                    clock.return_value += 2.
                    self.assertEqual(request("poll"), stopped)
                    self.assertEqual(request("pause", paused=False), stopped)
                    self.assertEqual(solver.call_count, 1)
                ended = request("end")
                self.assertFalse(ended["active"] or ended["paused"])
                self.assertNotIn("run_fault", ended)
                self.assertEqual(ended["t"], 0.)

    def test_unassisted_at_rest(self):
        for _ in range(10 * HZ):
            self.v.advance(1)
            self.assertEqual(self.v.report.balance_torque_nm, 0.)
            if self.v.report.hull_contacts:
                break
        self.assertGreater(self.v.report.hull_contacts, 0)
        self.assertGreater(abs(self.v.report.roll_deg), 50.)
        print(f"Unpowered hull contact at {self.d.time:.4f} s, roll {self.v.report.roll_deg:.1f}°")


if __name__ == "__main__":
    unittest.main(verbosity=2)
