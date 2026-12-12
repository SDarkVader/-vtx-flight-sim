"""Offline Grand Loop approach checks against the shipped Playgrounds survey."""

import unittest

import numpy as np

from native.runtime import proving_access as access
from vtx.mission_selection import MapPoint
from vtx.world import world_fingerprint


class GrandLoopApproaches(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.world = access.make_approaches_world()
        cls.profile = cls.world.vaderland["proving_loop"]
        cls.sections = cls.profile["sections"]

    def test_original_eastern_world_and_existing_loop_stay_intact(self):
        east = access.make_access_world()
        self.assertEqual(world_fingerprint(east), "cd77696c6b53276a1a63712acd3308ecc4e9f62c55c0b48d191f325465fa0fdf")
        np.testing.assert_array_equal(east.heights, self.world.heights)
        for key in ("east-link", "east-run-up", "approach", "arc", "runout"):
            self.assertEqual(self.sections[key], east.vaderland["proving_loop"]["sections"][key])
        self.assertEqual(self.profile["west_start"], access.WEST_START)
        self.assertEqual(self.profile["east_start"], access.START)

    def test_full_width_straight_and_departure_support(self):
        start = self.profile["west_start"]
        decision = self.world.validate(MapPoint(*start), "phantom-departure")
        self.assertTrue(decision.valid, decision.reason)
        self.assertAlmostEqual(decision.terrain_z_m, access.LEVEL_M)
        entry = self.sections["arc"]["centerline_enu"][-1]
        self.assertGreater(entry[0] - start[0], 9800)
        for section in ("west-run-up", "runout"):
            for key, offset in (("centerline_enu", 0), ("left_enu", -7), ("right_enu", 7)):
                points = np.asarray(self.sections[section][key])
                self.assertTrue(np.all(np.diff(points[:, 0]) < 0))
                np.testing.assert_allclose(points[:, 1], start[1] + offset, atol=1e-6, rtol=0)
                np.testing.assert_allclose(points[:, 2], access.LEVEL_M, atol=1e-6, rtol=0)
        for x in (start[0], -5000, 0, 3100, self.sections["runout"]["centerline_enu"][-1][0], 3700):
            for offset in (-6.9, 0, 6.9):
                self.assertAlmostEqual(self.world.surface_z(x, start[1] + offset), access.LEVEL_M, places=5)

    def test_feeder_rejoins_gallery_without_the_old_exit_ramp(self):
        chain = ("arc", "runout", "west-run-up", "west-link", "return")
        for first, second in zip(chain, chain[1:]):
            for row in ("centerline_enu", "left_enu", "right_enu"):
                self.assertEqual(self.sections[first][row][-1], self.sections[second][row][0])
        self.assertEqual(self.sections["return"]["centerline_enu"][-1][:2], self.profile["gallery_tie"])
        ramp = np.diff(self.sections["west-link"]["centerline_enu"], axis=0)
        self.assertLess(np.max(abs(ramp[:, 2]) / np.linalg.norm(ramp[:, :2], axis=1)), 0.03)
        ids = [o["id"] for o in self.world.obstacles]
        self.assertEqual(len(ids), len(set(ids)))
        self.assertFalse(any(name.startswith(("proving-loop-return-ramp-", "proving-loop-deck-return-")) for name in ids))

    def test_native_running_corners_are_collision_vertices(self):
        for key in ("west-run-up", "west-link"):
            section = self.sections[key]
            panels = [o for o in self.world.obstacles if o.get("section") == key]
            self.assertEqual(len(panels), len(section["centerline_enu"]) - 1)
            for i, panel in enumerate(panels):
                self.assertEqual(panel["station_index"], i)
                # Godot transforms centre and offsets as separate single-precision vectors.
                verts = np.float32(panel["center"]) + np.float32(panel["vertices"])
                corners = np.float32([section[side][j] for side in ("left_enu", "right_enu") for j in (i, i+1)])
                distance = np.linalg.norm(corners[:, None, :] - verts, axis=2)
                self.assertLess(distance.min(axis=1).max(), 0.002)
                top = np.isin(panel["faces"], distance.argmin(axis=1)).all(axis=1)
                self.assertEqual(top.sum(), 2)


if __name__ == "__main__":
    unittest.main()
