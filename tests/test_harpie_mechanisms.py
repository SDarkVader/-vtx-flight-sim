"""Verify the link law on synthetic fixtures, independent of hardware data."""

import mujoco
import numpy as np
import pytest

from harpie_study.mechanisms import ReleasableTensileLink


@pytest.fixture
def bodies():
    model = mujoco.MjModel.from_xml_string("""
        <mujoco>
          <option gravity="0 0 0"/>
          <worldbody>
            <site name="world_anchor" pos="2 1 0"/>
            <body name="left">
              <freejoint/>
              <geom type="sphere" size=".1" mass="1"/>
              <site name="left_end" pos="0 1 0"/>
              <site name="left_center"/>
            </body>
            <body name="right" pos="2 0 0">
              <freejoint/>
              <geom type="sphere" size=".1" mass="1"/>
              <site name="right_end" pos="0 1 0"/>
            </body>
          </worldbody>
        </mujoco>
    """)
    data = mujoco.MjData(model)
    mujoco.mj_forward(model, data)
    return model, data


def make_link(model, site_a="left_end", site_b="right_end", **overrides):
    test_parameters = dict(slack_length_m=1.0, stiffness_n_m=100.0, damping_n_s_m=10.0, rated_load_n=90.0)
    return ReleasableTensileLink(model, site_a, site_b, **(test_parameters | overrides))


def test_link_applies_equal_and_opposite_site_forces_and_moments(bodies):
    model, data = bodies
    link = make_link(model)
    # An existing input force survives accumulation of the link contribution.
    data.qfrc_applied[1] = 7.0
    load = link.apply(data)

    assert load.length_m == pytest.approx(2.0)
    assert load.tension_n == pytest.approx(100.0)
    assert load.rated_load_exceeded
    assert not load.released
    # Each site is 1 m above its body origin along Y, so the forces have
    # opposite Z moment components of the same magnitude.
    np.testing.assert_allclose(data.qfrc_applied, [100, 7, 0, 0, 0, -100, -100, 0, 0, 0, 0, 100])


def test_extension_rate_includes_rotating_attachments_and_never_pushes(bodies):
    model, data = bodies
    link = make_link(model)
    # Opposite angular velocities give the two off-center sites opposite X
    # velocities, even with both body origins having no translation.
    data.qvel[5], data.qvel[11] = 1.0, -1.0
    mujoco.mj_step1(model, data)
    opening = link.apply(data)
    assert opening.extension_rate_m_s == pytest.approx(2.0)
    assert opening.tension_n == pytest.approx(120.0)

    data.qfrc_applied[:] = 0.0
    data.qvel[5], data.qvel[11] = -6.0, 6.0
    mujoco.mj_step1(model, data)
    closing = link.apply(data)
    assert closing.extension_rate_m_s == pytest.approx(-12.0)
    assert closing.tension_n == 0.0
    assert not closing.rated_load_exceeded
    np.testing.assert_array_equal(data.qfrc_applied, 0.0)


@pytest.mark.parametrize("slack_length_m", [2.0, 2.5])
def test_slack_link_has_no_force_even_if_the_sites_move_apart(bodies, slack_length_m):
    model, data = bodies
    link = make_link(model, slack_length_m=slack_length_m)
    data.qvel[6] = 3.0
    mujoco.mj_step1(model, data)
    load = link.apply(data)
    assert load.extension_rate_m_s == pytest.approx(3.0)
    assert load.tension_n == 0.0
    np.testing.assert_array_equal(data.qfrc_applied, 0.0)


def test_release_is_independent_and_world_anchor_is_supported(bodies):
    model, data = bodies
    link = make_link(model, site_b="world_anchor", rated_load_n=100.0)
    other_link = make_link(model, site_b="world_anchor", rated_load_n=100.0)
    initial = link.apply(data)
    assert initial.tension_n == pytest.approx(100.0)
    assert not initial.rated_load_exceeded
    np.testing.assert_allclose(data.qfrc_applied, [100, 0, 0, 0, 0, -100, 0, 0, 0, 0, 0, 0])

    data.qfrc_applied[:] = 0.0
    link.release()
    link.release()
    released = link.apply(data)
    assert released.released and released.tension_n == 0.0
    np.testing.assert_array_equal(data.qfrc_applied, 0.0)
    assert other_link.apply(data) == initial


def test_coincident_sites_are_well_defined(bodies):
    model, data = bodies
    link = make_link(model, site_b="world_anchor", slack_length_m=0.0)
    data.qpos[0] = 2.0
    mujoco.mj_forward(model, data)
    load = link.apply(data)
    assert load.length_m == load.extension_rate_m_s == load.tension_n == 0.0
    np.testing.assert_array_equal(data.qfrc_applied, 0.0)


def test_rejects_invalid_calibration_and_site_pair(bodies):
    model, _ = bodies
    with pytest.raises(ValueError, match="finite"):
        make_link(model, damping_n_s_m=float("nan"))
    with pytest.raises(ValueError, match="stiffness and rating"):
        make_link(model, rated_load_n=0.0)
    with pytest.raises(ValueError, match="different bodies"):
        make_link(model, site_b="left_center")
    with pytest.raises(ValueError, match="must exist"):
        make_link(model, site_b="missing")
    with pytest.raises(ValueError, match="different MuJoCo model"):
        make_link(model).apply(mujoco.MjData(mujoco.MjModel.from_xml_string("<mujoco/>")))
