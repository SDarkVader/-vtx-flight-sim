import math
import unittest

import mujoco as mj
import numpy as np

from vtx_offline.office_pilot import (
    JET_FORCE_N, OFFICE_FLOOR_RADIUS_M, OFFICE_ORIGIN_M, OFFICE_RATE_RAD_S,
    OFFICE_STEP_S, VEHICLE_PARKED_X_M, VEHICLE_VARIANT, OfficePilot, PilotCommand,
)
from vtx.phantom.plant import PhantomAircraft
from vtx.world import TestWorld


def rotating_vehicle_release():
    """Explicit co-moving low approach, 4 cm above the surveyed hull surface."""
    offset = (8.4, .25, -12.9598)
    velocity = np.cross((OFFICE_RATE_RAD_S, 0., 0.), offset)
    return OfficePilot(position_local_m=offset, velocity_world_m_s=velocity)


class OfficePilotTest(unittest.TestCase):
    def test_free_fall_contacts_the_moving_liner_below_the_clear_corridor(self):
        pilot = OfficePilot()
        point = np.array([-10., 0., OFFICE_ORIGIN_M[2]], dtype=float)
        hit = np.array([-1], dtype=np.int32)
        distance = mj.mj_ray(pilot.model, pilot.data, point, np.array([0., 0., -1.]),
                             None, True, pilot.model.body('raymond').id, hit)
        self.assertAlmostEqual(distance, OFFICE_FLOOR_RADIUS_M, places=6)
        self.assertEqual(pilot.model.geom(hit[0]).name, 'office_panel_00')
        falling = pilot.advance(steps=100)
        self.assertEqual(falling['contacts'], [])
        self.assertEqual(falling['jet_force_world_n'], [0, 0, 0])
        self.assertAlmostEqual(falling['raymond_velocity_world_m_s'][2], -9.81 * .25, places=7)
        self.assertAlmostEqual(falling['room_angle_rad'], .25 * OFFICE_RATE_RAD_S, places=7)
        impact = contact = None
        for _ in range(460):
            frame = pilot.advance()
            active = [hit for hit in frame['contacts'] if hit['normal_force_n'] > 1]
            if active:
                impact = frame
                contact = active[0]
                break
        self.assertIsNotNone(impact)
        self.assertLess(impact['raymond_position_world_m'][2], OFFICE_ORIGIN_M[2] - 11)
        self.assertTrue(contact['surface_geom'].startswith('office_panel_'))
        self.assertNotEqual(contact['surface_geom'], 'office_panel_00')

    def test_jet_budget_changes_three_velocity_components_and_expires(self):
        pilot = OfficePilot(position_local_m=(-10, 0, 0), propellant_kg=.010)
        controls = PilotCommand((4, -2, 8), (0, 2, 0))
        powered = pilot.advance(controls, steps=8)
        vx, vy, vz = powered['raymond_velocity_world_m_s']
        self.assertGreater(vx, 0)
        self.assertLess(vy, 0)
        self.assertGreater(vz, -9.81 * 8 * OFFICE_STEP_S)
        self.assertGreater(powered['raymond_angular_velocity_body_rad_s'][1], 0)
        self.assertLess(math.hypot(*powered['jet_force_world_n']), JET_FORCE_N)
        exhausted = pilot.advance(controls, steps=40)
        self.assertEqual(exhausted['propellant_kg'], 0)
        self.assertEqual(exhausted['jet_force_world_n'], [0, 0, 0])
        self.assertLess(exhausted['raymond_velocity_world_m_s'][2], vz)
        with self.assertRaises(ValueError):
            pilot.advance(PilotCommand((float('nan'), 0, 0)))

    def test_manual_jet_release_lands_and_rides_the_parked_vehicle(self):
        pilot = rotating_vehicle_release()
        self.assertEqual(pilot.state()['contacts'], [])
        command = PilotCommand(thrust_world=(0, 0, .62))
        consecutive = longest = 0
        first = None
        for k in range(440):
            frame = pilot.advance(command if k < 80 else PilotCommand())
            contacts = [hit for hit in frame['contacts'] if hit['normal_force_n'] > 1]
            if not contacts:
                consecutive = 0
                continue
            self.assertTrue(all(hit['surface_geom'].startswith('parked_') for hit in contacts))
            if first is None:
                first = frame
                self.assertTrue(any(hit['pilot_geom'].startswith('raymond_boot_') for hit in contacts))
                point = np.asarray(contacts[0]['point_world_m']) - OFFICE_ORIGIN_M
                surface_velocity = np.cross((frame['room_rate_rad_s'], 0, 0), point)
                self.assertLess(np.linalg.norm(frame['raymond_velocity_world_m_s'] - surface_velocity), 1)
            consecutive += 1
            longest = max(longest, consecutive)
        self.assertIsNotNone(first)
        self.assertGreaterEqual(longest * OFFICE_STEP_S, .85)
        self.assertEqual(frame['jet_force_world_n'], [0, 0, 0])
        self.assertGreater(frame['contacts'][0]['normal_force_n'], 1)

    def test_parked_mount_retains_stock_contact_asset_shapes_and_road_pose(self):
        stock = PhantomAircraft(TestWorld(), VEHICLE_VARIANT, start_configuration='road', engines_running=False)
        stock.spawn(VEHICLE_PARKED_X_M, 0, -OFFICE_FLOOR_RADIUS_M)
        pilot = OfficePilot()
        self.assertEqual(pilot.parked_config_sha256, stock.P.config_sha256)
        count = 0
        for stock_id, group in enumerate(stock.model.geom_group):
            if group != 3:
                continue
            old = stock.model.geom(stock_id)
            new = pilot.model.geom('parked_' + old.name)
            np.testing.assert_allclose(pilot.data.geom_xpos[new.id], stock.data.geom_xpos[stock_id] + OFFICE_ORIGIN_M,
                                       atol=1e-12, rtol=0)
            np.testing.assert_allclose(pilot.data.geom_xmat[new.id], stock.data.geom_xmat[stock_id], atol=1e-12, rtol=0)
            np.testing.assert_array_equal(new.size, old.size)
            np.testing.assert_array_equal(new.type, old.type)
            np.testing.assert_array_equal(new.friction, old.friction)
            if old.type[0] == mj.mjtGeom.mjGEOM_MESH:
                vertex_sets = []
                for model, geom in [(stock.model, old), (pilot.model, new)]:
                    mesh = geom.dataid[0]
                    start = model.mesh_vertadr[mesh]
                    vertex_sets.append(model.mesh_vert[start:start + model.mesh_vertnum[mesh]])
                np.testing.assert_array_equal(*vertex_sets)
            count += 1
        self.assertEqual(count, 32)
