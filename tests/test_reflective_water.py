import numpy as np
import pytest

from vtx.harbour_session import _advance_water_in_strips
from vtx.water.datum import WaterEnvironmentConfig
from vtx.water.repeated_faces import RepeatedFaces
from vtx.water.shallow_water import (
    ShallowWaterSolver,
    _audusse_rusanov_flux_1d,
    _reflective_wall_momentum_flux,
)


class Basin:
    half_x = 72.0
    half_y = 96.0

    @staticmethod
    def terrain_z_array(x, y):
        return 0.35 * np.cos(x / 20) * np.sin(y / 15)


def test_wall_flux_is_the_reflected_rusanov_face():
    h = np.array([1.0, 2.0, 0.0, 3.0, 4.0])
    u = np.array([-0.8, 0.0, 0.0, 0.9, -0.2])
    v = np.array([2.0, -0.3, 0.0, -1.0, 0.4])
    bed = np.zeros((2, h.size))
    flux_h, flux_q, flux_t, _, _ = _audusse_rusanov_flux_1d(
        np.stack([h, h]), np.stack([u, -u]), np.stack([v, v]),
        bed, np.stack([h, h]), 9.81, 1e-4, axis=0,
    )
    np.testing.assert_array_equal(flux_h, 0.0)
    np.testing.assert_array_equal(flux_t, 0.0)
    np.testing.assert_allclose(
        flux_q[0], _reflective_wall_momentum_flux(h, h * u, 9.81, 1e-4),
        rtol=2e-16, atol=2e-15,
    )


@pytest.mark.parametrize("kernel", ["strip", "sparse", "block"])
def test_wet_walls_and_strip_halos_match_stock_with_moving_water(kernel):
    cfg = WaterEnvironmentConfig(water_level_m=5.0, wind_speed_mps=0., current_speed_mps=0.)
    stock = ShallowWaterSolver(Basin(), cfg, nx=97, ny=145)
    sample = ShallowWaterSolver(Basin(), cfg, nx=97, ny=145)
    if kernel == "strip":
        def advance(dt):
            _advance_water_in_strips(ShallowWaterSolver._advance_substep, sample, dt)
    else:
        advance = RepeatedFaces(sample)
        advance.cells_kernel = kernel == "sparse"
    dt = 0.015
    stock._advance_substep(dt)
    advance(dt)
    assert np.max(np.abs(stock.hu)) < 1e-14
    assert np.max(np.abs(stock.hv)) < 1e-14

    for field in (stock, sample):
        # Disturb both true boundary orientations and both sides of the row-64 strip seam.
        for row, col in ((0, 8), (63, 0), (64, 1), (144, 96), (97, 40)):
            field.h[row, col] += 0.20
            field.hu[row, col] = 0.40
            field.hv[row, col] = -0.28

    volume_before = stock.h.sum()
    for _ in range(14):
        stock._advance_substep(dt)
        advance(dt)
        for name in ("h", "hu", "hv"):
            np.testing.assert_array_equal(getattr(sample, name), getattr(stock, name))
    assert abs(stock.h.sum() - volume_before) / volume_before < 1e-14
