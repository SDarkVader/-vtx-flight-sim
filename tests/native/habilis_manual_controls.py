"""Offline manual Habilis adapter checks on the authenticated Meridian package.

Run with an isolated temporary directory. No simulator process, transport or profile.
"""
from dataclasses import asdict
import json
import math
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
RUNTIME = ROOT / "native/runtime"
sys.path[:0] = [str(RUNTIME), str(ROOT / "src")]

from meridian_grade import PIN, make_meridian_world
from meridian_vehicles import HABILIS_MODES, HABILIS_NEUTRAL, HZ, SPAWNS, Vehicle, _command
from vtx.world import world_fingerprint


class HabilisControls(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        world = make_meridian_world()
        if world_fingerprint(world) != PIN:
            raise RuntimeError("Unverified test survey")
        cls.v = Vehicle(RUNTIME, world, "habilis")

    def setUp(self):
        self.v.place(*SPAWNS["habilis"])

    def send(self, **edits):
        v = self.v
        v.held = _command(v, {"command": edits})
        with patch.object(v.owner, "step", wraps=v.owner.step) as advance:
            v.advance(1)
            advance.assert_called_once()
        self.assertAlmostEqual(v.data.time, v.ticks / HZ)
        snapshot = json.loads(json.dumps(v.snapshot(), allow_nan=False))
        self.assertEqual(snapshot["held"], v.held)
        self.assertEqual(snapshot["rendering_truth"]["command"], v.held)
        return advance.call_args.args[0]

    def test_default_command_and_original_stick_scale(self):
        self.assertEqual(self.v.held, HABILIS_NEUTRAL)
        self.assertEqual(self.send(), self.v.module.ControlCommand())
        cmd = self.send(power=-1., pitch=-1., roll=1., yaw=.75, mode=True)
        expected = self.v.module.ControlCommand(throttle=-1., pitch_cmd_rad=-.25,
                                                roll_cmd_rad=.5, yaw_cmd=.75, skim_hold=True)
        self.assertEqual(cmd, expected)

    def test_every_channel_in_one_step_and_null_release(self):
        cmd = self.send(power=.82, overboost=True, pitch=-math.tau, roll=math.tau, yaw=-1.,
                        roll_rate_deg_s=270., wing_sweep_mode="SWEEP", wing_collective_deg=18.,
                        wing_diff_deg=-18., xtail_pitch_deg=25., xtail_yaw_deg=-25.,
                        xtail_roll_deg=0., cmg_mode="FREE-ROLL", cradle_mode="SPORT-BANK",
                        trim_ballast_l=90., depth_hold_m=2.345, mode=True, desaturate_cmg=False,
                        zero_power=False)
        expected = self.v.module.ControlCommand(
            throttle=.82, overboost=True, pitch_cmd_rad=-math.pi / 2, roll_cmd_rad=math.pi,
            yaw_cmd=-1., roll_rate_cmd_rad_s=math.radians(270.), wing_sweep_mode="SWEEP",
            wing_collective_rad=math.radians(18.), wing_diff_rad=math.radians(-18.),
            xtail_pitch_rad=math.radians(25.), xtail_yaw_rad=math.radians(-25.),
            xtail_roll_rad=0., cmg_mode="FREE-ROLL", cradle_mode="SPORT-BANK",
            trim_ballast_l=90., depth_hold_m=2.345, skim_hold=True, desaturate_cmg=False)
        self.assertEqual(asdict(cmd), asdict(expected))
        for key, default in HABILIS_NEUTRAL.items():
            if default is None:
                expected_field = key.replace("_deg", "_rad")
                setattr(expected, expected_field, None)
                self.assertEqual(self.send(**{key: None}), expected)

    def test_feedback_cut_and_reset(self):
        self.send(power=1., overboost=True)
        snapshot = self.v.snapshot()["meridian_vehicle"]
        self.assertEqual(snapshot["max_depth_m"], self.v.chart.harbour["waterLevelM"] - self.v.chart.z_min)
        metrics = snapshot["telemetry"]
        self.assertGreater(metrics["thrust_n"], 0.)
        self.assertAlmostEqual(metrics["keel_clearance_m"], self.expected_keel())
        for key in ("thrust_n", "lift_total_n", "drag_total_n", "shaft_power_kw"):
            self.assertEqual(metrics[key], getattr(self.v.report, key))
        self.assertEqual(metrics["cmg_tau_body_nm"], self.v.report.cmg_tau_body_nm.tolist())
        self.send(zero_power=True)
        self.assertEqual(self.v.report.thrust_n, 0.)
        self.assertEqual(self.v.report.shaft_power_kw, 0.)
        self.assertEqual(self.v.report.cmg_tau_body_nm.tolist(), [0., 0., 0.])
        self.send(zero_power=False, power=-.7)
        self.assertLess(self.v.report.thrust_n, 0.)
        self.v.place(*SPAWNS["habilis"])
        self.assertEqual(self.send(), self.v.module.ControlCommand())

    def expected_keel(self):
        # Independently find the low point of each circular cross-section
        # by its local angle, then query the chart under that point.
        v = self.v
        rot = v.data.xmat[v.plant.hull_bid].reshape(3, 3)
        angle = math.atan2(-rot[2, 2], -rot[2, 1])
        gaps = []
        for (station, _, _), radius in zip(v.plant._slice_pos_body, v.plant._slice_r):
            local = (station, radius * math.cos(angle), radius * math.sin(angle))
            x, y, z = v.report.pos_world_m + rot @ local
            gaps.append(z - v.chart.terrain_z(x, y))
        return min(gaps)

    def test_signed_depth_through_breach_and_beaching(self):
        # The same controls cross the eastern bank from this deep-water start.
        # Use actual hull samples, with no edits to the vehicle state.
        v = self.v
        v.place([775., -1290.], 90.)
        level = v.chart.harbour["waterLevelM"]
        seen = set()
        for seconds, command in (
            (1., dict(power=.42)), (3., dict(mode=True)),
            (2.5, dict(mode=False, depth_hold_m=2.5)),
            (2., dict(depth_hold_m=None, power=1., pitch=1.)),
            (1., dict(power=.42, pitch=0., mode=True)),
        ):
            v.held = _command(v, {"command": command})
            for _ in range(round(seconds * 16)):
                v.advance(HZ // 16)
                metrics = v.snapshot()["meridian_vehicle"]["telemetry"]
                plant = v.plant
                rot = v.data.xmat[plant.hull_bid].reshape(3, 3)
                hull = v.report.pos_world_m
                samples = hull + plant._slice_pos_body @ rot.T
                wet = v.chart.mask(*samples[:, :2].T)
                x, y, z = hull + rot @ plant.compiled_cg_body
                if wet.any() and not wet.all():
                    seen.add("mixed")
                if v.chart.mask(x, y) and v.chart.terrain_z(x, y) < level:
                    self.assertAlmostEqual(metrics["depth_m"], level - z)
                    self.assertAlmostEqual(metrics["keel_clearance_m"], self.expected_keel())
                    if metrics["keel_clearance_m"] < v.report.keel_clearance_m - .1:
                        seen.add("slope")
                    if wet.all():
                        self.assertEqual(metrics["depth_m"], v.report.depth_m)
                        seen.add("above" if metrics["depth_m"] < 0 else "below")
                else:
                    self.assertNotIn("depth_m", metrics)
                    self.assertNotIn("keel_clearance_m", metrics)
                    if not wet.any():
                        seen.add("dry")
        self.assertEqual(seen, {"above", "below", "mixed", "dry", "slope"})

    def test_all_enums_and_input_validation(self):
        for key, options in HABILIS_MODES.items():
            for option in options:
                self.assertEqual(getattr(self.send(**{key: option}), key), option)
        invalid = dict(roll_rate_deg_s=360.1, wing_collective_deg=-18.01, wing_diff_deg=18.1,
                       xtail_pitch_deg=25.1, xtail_yaw_deg=-25.1, xtail_roll_deg=float("nan"),
                       trim_ballast_l=90.1, depth_hold_m=self.v.plant.env.water_depth_m + .001,
                       mode=1, cmg_mode="AUTO", power=True, yaw=-1.1, pitch=6.3, roll=-6.3,
                       wing_sweep_mode="BAD", cradle_mode=[], overboost=0, desaturate_cmg=None,
                       zero_power="false", lift=1., brake=.1)
        held = self.v.held.copy()
        for key, value in invalid.items():
            with self.subTest(key=key), self.assertRaises(ValueError):
                _command(self.v, {"command": {key: value}})
        self.assertEqual(self.v.held, held)


if __name__ == "__main__":
    unittest.main()
