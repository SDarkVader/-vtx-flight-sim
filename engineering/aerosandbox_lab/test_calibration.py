import unittest
import numpy as np
from vtx_canard_calibration import reference, predict, V, A, FIELDS, AREA, SPAN, CHORD


class FixtureTests(unittest.TestCase):
    def setUp(self):
        v, a = np.meshgrid(V, A, indexing="ij")
        self.table, _ = reference("fixture", v, a)

    def test_rectangular_geometry(self):
        self.assertAlmostEqual(SPAN * CHORD, AREA)

    def test_exact_grid_nodes(self):
        for i, v in enumerate(V):
            for j, a in enumerate(A):
                p = predict(v, a, self.table)
                for k in FIELDS:
                    self.assertAlmostEqual(p[k], self.table[k][i, j], places=12)

    def test_outside_domain_rejected(self):
        for v, a in [(29, 0), (121, 0), (60, -9), (60, 9), (float("nan"), 0)]:
            with self.assertRaises(ValueError):
                predict(v, a, self.table)

    def test_symmetric_section_fixture(self):
        self.assertTrue(np.allclose(self.table["CL"], -self.table["CL"][:, ::-1]))
        self.assertTrue(np.all(self.table["CD"] >= 0))


if __name__ == "__main__":
    unittest.main()
