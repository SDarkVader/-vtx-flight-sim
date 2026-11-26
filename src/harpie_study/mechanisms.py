"""Opt-in offline mechanisms for MuJoCo studies."""

from dataclasses import dataclass
import math

import mujoco
import numpy as np


@dataclass(frozen=True)
class TensileLinkLoad:
    length_m: float
    extension_rate_m_s: float
    tension_n: float
    rated_load_exceeded: bool
    released: bool


class ReleasableTensileLink:
    """A unilateral axial spring and damper between two existing MuJoCo sites.

    Use one instance per simulated connection. Supply the slack length, calibrated
    axial coefficients and rated tensile load in SI units. The rating is reported
    as an exceedance threshold and does not modify the force. The link remains
    released once ``release()`` is called.
    """

    def __init__(
        self,
        model: mujoco.MjModel,
        site_a: str,
        site_b: str,
        *,
        slack_length_m: float,
        stiffness_n_m: float,
        damping_n_s_m: float,
        rated_load_n: float,
    ) -> None:
        values = (slack_length_m, stiffness_n_m, damping_n_s_m, rated_load_n)
        if not all(math.isfinite(value) for value in values):
            raise ValueError("Tensile link parameters must be finite")
        if slack_length_m < 0 or stiffness_n_m <= 0 or damping_n_s_m < 0 or rated_load_n <= 0:
            raise ValueError("Slack and damping must be nonnegative, and stiffness and rating must be positive")

        self._model = model
        self._site_a = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_SITE, site_a)
        self._site_b = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_SITE, site_b)
        if self._site_a < 0 or self._site_b < 0:
            raise ValueError(f"Both tensile link sites must exist: {site_a!r}, {site_b!r}")
        self._body_a = int(model.site_bodyid[self._site_a])
        self._body_b = int(model.site_bodyid[self._site_b])
        if self._body_a == self._body_b:
            raise ValueError("Tensile link sites must belong to different bodies")

        self._slack_length_m = slack_length_m
        self._stiffness_n_m = stiffness_n_m
        self._damping_n_s_m = damping_n_s_m
        self._rated_load_n = rated_load_n
        self._released = False
        self._velocity_a = np.empty(6)
        self._velocity_b = np.empty(6)
        self._zero_torque = np.zeros(3)

    def release(self) -> None:
        """Disconnect before calculating forces on the next solver step."""
        self._released = True

    def apply(self, data: mujoco.MjData) -> TensileLinkLoad:
        """Add this step's force to qfrc_applied using current solver kinematics.

        Call once after mj_step1 (or mj_forward) and before advancing the solver.
        The caller clears the force buffer between steps, then accumulates each
        force contribution for the current step.
        """
        if data.model is not self._model:
            raise ValueError("Tensile link data belongs to a different MuJoCo model")

        point_a = data.site_xpos[self._site_a]
        point_b = data.site_xpos[self._site_b]
        displacement = point_b - point_a
        length_m = math.hypot(*displacement)
        extension_rate_m_s = 0.0
        tension_n = 0.0
        if length_m > 0.0:
            direction = displacement / length_m
            mujoco.mj_objectVelocity(self._model, data, mujoco.mjtObj.mjOBJ_SITE, self._site_a, self._velocity_a, 0)
            mujoco.mj_objectVelocity(self._model, data, mujoco.mjtObj.mjOBJ_SITE, self._site_b, self._velocity_b, 0)
            extension_rate_m_s = float(direction @ (self._velocity_b[3:] - self._velocity_a[3:]))

            extension_m = length_m - self._slack_length_m
            if extension_m > 0.0 and not self._released:
                tension_n = max(0.0, self._stiffness_n_m * extension_m + self._damping_n_s_m * extension_rate_m_s)
                if tension_n > 0.0:
                    force = direction * tension_n
                    mujoco.mj_applyFT(self._model, data, force, self._zero_torque, point_a, self._body_a, data.qfrc_applied)
                    mujoco.mj_applyFT(self._model, data, -force, self._zero_torque, point_b, self._body_b, data.qfrc_applied)

        return TensileLinkLoad(length_m, extension_rate_m_s, tension_n, tension_n > self._rated_load_n, self._released)
