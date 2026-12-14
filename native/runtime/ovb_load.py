"""One-way, isolated R0.2 cargo dynamics for the native bridge.

The caller supplies ENU support height and the moving pickup target each
2.5 ms. Only the local cargo has contacts. No vehicle state, simulation
callback, global option or other load is read or written here.
"""
from __future__ import annotations

from hashlib import sha256
import json
import math
from pathlib import Path

import mujoco as mj
import numpy as np


def _checked(path: Path, expected: str) -> bytes:
    raw = path.read_bytes()
    if sha256(raw).hexdigest() != expected:
        raise ValueError(f"OVB source mismatch: {path.name}")
    return raw


class Load:
    """One breakable payload. A non-None target is the plate centre, in metres.

    Start a pickup at plate_enu, then move the target continuously. A compliant
    weld holds the captured face. None releases without changing
    velocity. An overloaded coupling must be released before another pickup.
    """

    def __init__(self, game_root: Path, code: str, enu: list[float], yaw_rad: float,
                 tilt_wxyz: list[float] | None = None):
        root = Path(game_root) / "assets" / "vtx_ovb"
        catalogue = json.loads((root / "manifest.json").read_bytes())
        specs = json.loads(_checked(root / catalogue["spec"], catalogue["spec_sha256"]))
        assets = {item["code"]: item for item in specs["cargo_assets"]}
        if code not in assets:
            raise ValueError(f"Unknown R0.2 cargo code {code!r}")
        cargo = assets[code]
        entry = next(item for item in catalogue["assets"] if item["id"] == code)
        fragment = _checked(root / entry["fragment_mjcf"], entry["fragment_sha256"])
        prefix = entry["fragment_prefix"]
        physics = specs["physics"]
        if physics["timestep_s"] != 0.0025 or physics["integrator"] != "implicitfast":
            raise ValueError("Incompatible R0.2 cargo clock")
        self.code = code
        self._origin = np.array(enu, dtype=float)
        if self._origin.shape != (3,) or not np.isfinite(self._origin).all() or not math.isfinite(yaw_rad):
            raise ValueError("Invalid cargo placement")
        plate = next(part for part in cargo["parts"] if part["role"] == "plate")
        plate_name = prefix + plate["id"]
        plate_pos = " ".join(map(str, plate["pos"]))
        gravity = float(physics["gravity_z_mps2"])
        # Host settings and contact parameters from ovb_cargo_range.xml.
        # The moving floor represents a single local tangent plane, including
        # a roof if selected by the caller. It never enters the flight scene.
        xml = f"""
        <mujoco>
          <option timestep="0.0025" integrator="implicitfast" gravity="0 0 {gravity}" iterations="60"/>
          <include file="cargo.xml"/>
          <worldbody>
            <body name="surface" mocap="true">
              <geom type="plane" size="0 0 .1" condim="4" friction=".85 .01 .002"
                    solref=".006 1" solimp=".92 .97 .001"/>
            </body>
            <body name="target" mocap="true" pos="{plate_pos}"/>
          </worldbody>
          <equality>
            <weld name="coupling" body1="{plate_name}" body2="target"
                  active="false" solref=".006 1" solimp=".95 .99 .001"/>
          </equality>
        </mujoco>"""
        m = self._model = mj.MjModel.from_xml_string(xml, assets={"cargo.xml": fragment})
        d = self._data = mj.MjData(m)
        self._target = int(m.body("target").mocapid[0])
        self._surface = int(m.body("surface").mocapid[0])
        self._hook = m.eq("coupling").id
        self._checkpoint = np.empty(mj.mj_stateSize(m, mj.mjtState.mjSTATE_INTEGRATION))
        self._plate = int(m.body(plate_name).jntadr[0])
        # Fragments contain one independent freejoint per GLB node, with
        # identity bind rotations. Read qpos directly so poses follow this
        # tick's integrator output, not the previous mj_step kinematics.
        self._names = [m.body(i).name.removeprefix(prefix) for i in m.jnt_bodyid]
        if (set(self._names) != {p["id"] for p in cargo["parts"]}
                or not np.all(m.jnt_type == mj.mjtJoint.mjJNT_FREE)
                or not np.all(m.eq_type[:self._hook] == mj.mjtEq.mjEQ_WELD)
                or self._hook != m.neq - 1):
            raise ValueError("Unexpected R0.2 fragment layout")
        self._poses = d.qpos.reshape(-1, 7)
        self._speeds = d.qvel.reshape(-1, 6)
        self._weights = m.body_mass[m.jnt_bodyid] / m.body_mass.sum()
        half_yaw = 0.5 * yaw_rad
        orientation = np.array([math.cos(half_yaw), 0., 0., math.sin(half_yaw)])
        if tilt_wxyz is not None:
            tilt = np.array(tilt_wxyz, dtype=float)
            if tilt.shape != (4,) or not np.isfinite(tilt).all() or np.linalg.norm(tilt) < 1e-8:
                raise ValueError("Invalid cargo tilt")
            mj.mju_mulQuat(orientation, tilt / np.linalg.norm(tilt), orientation.copy())
        rotation = np.empty(9)
        mj.mju_quat2Mat(rotation, orientation)
        self._poses[:, :3] = self._poses[:, :3] @ rotation.reshape(3, 3).T
        self._poses[:, 3:] = orientation

        # R0.2 ovb_blueprint.get_cargo_weld_limits scales every class by
        # the nominal weight of the complete load, not the individual panel.
        classes = {w["id"]: w["joint_class"] for w in cargo["welds"]}
        self._welds = [m.eq(i).name.removeprefix(prefix) for i in range(self._hook)]
        limits = specs["weld_class_multipliers"]
        weight = cargo["nominal_mass_kg"] * abs(gravity)
        self._limits = weight * np.array([
            [limits[classes[name]][k] for k in ("force_W", "torque_Wm", "shock_W")]
            for name in self._welds
        ])
        self._previous = np.zeros(self._hook)
        self._epm = specs["gen2_halbach_epm"]
        self._overload = False
        self._ticks = 0
        self.events: list[dict] = []
        mj.mj_forward(m, d)

    @property
    def broken(self) -> int:
        return len(self.events)

    @property
    def held(self) -> bool:
        return bool(self._data.eq_active[self._hook])

    @property
    def plate_enu(self) -> list[float]:
        return (self._origin + self._poses[self._plate, :3]).tolist()

    @property
    def center_enu(self) -> list[float]:
        return (self._origin + self._weights @ self._poses[:, :3]).tolist()

    @property
    def velocity_enu(self) -> list[float]:
        return (self._weights @ self._speeds[:, :3]).tolist()

    @property
    def speed_mps(self) -> float:
        return math.hypot(*self.velocity_enu)

    def poses(self) -> dict[str, list[float]]:
        state = self._poses.copy()
        state[:, :3] += self._origin
        return dict(zip(self._names, state.tolist()))

    def step(self, anchor: list[float] | None, ground_z: float) -> None:
        """Advance exactly one 400 Hz tick at the caller's scenery support height."""
        if not math.isfinite(ground_z):
            raise ValueError("Non-finite cargo support")
        d = self._data
        if anchor is None:
            self._overload = False
        elif not self._overload:
            target = np.asarray(anchor, dtype=float)
            if target.shape != (3,) or not np.isfinite(target).all():
                raise ValueError("Invalid cargo anchor")
            if not self.held:
                # Preserve the orientation at contact. A single-point constraint
                # would tip C05 onto an edge because its plate is off centre.
                d.mocap_quat[self._target] = self._poses[self._plate, 3:]
            d.mocap_pos[self._target] = target - self._origin
        d.mocap_pos[self._surface, 2] = ground_z - self._origin[2]
        d.eq_active[self._hook] = anchor is not None and not self._overload
        if self.held:
            mj.mj_getState(self._model, d, self._checkpoint, mj.mjtState.mjSTATE_INTEGRATION)
        mj.mj_step(self._model, d)
        self._ticks += 1

        # MuJoCo places equality rows before contacts. All active welds supply
        # six rows, ending with the optional EPM weld.
        end = d.ne
        if self.held:
            end -= 6
            force = d.efc_force[end:end+3]
            axis = d.xmat[self._model.jnt_bodyid[self._plate], 2::3]
            axial = float(force @ axis)
            shear2 = max(0., float(force @ force) - axial*axial)
            if (abs(axial) > self._epm["flush_hold_force_N"]
                    or shear2 > self._epm["passive_shear_collar_N"] ** 2):
                # Discard the impossible reaction before it can fling the
                # payload, e.g. after an abrupt camera/vehicle relocation.
                mj.mj_setState(self._model, d, self._checkpoint, mj.mjtState.mjSTATE_INTEGRATION)
                d.eq_active[self._hook] = False
                self._overload = True
                mj.mj_step(self._model, d)
                end = d.ne
        if not end:
            return
        # CollapseController.evaluate_welds uses the solved reactions, not
        # fall height. Re-read row IDs as each yielded weld leaves the system.
        ids = d.efc_id[:end:6]
        forces = d.efc_force[:end].reshape(-1, 2, 3)
        linear, torque = np.sqrt(np.einsum("ijk,ijk->ij", forces, forces)).T
        shock = np.abs(linear - self._previous[ids]) if self._ticks > 8 else np.zeros_like(linear)
        self._previous[ids] = linear
        f_lim, t_lim, s_lim = self._limits[ids].T
        for row in np.flatnonzero((linear > f_lim) | (torque > t_lim) | (shock > s_lim)):
            eid = ids[row]
            d.eq_active[eid] = False
            cause = "force" if linear[row] > f_lim[row] else "torque" if torque[row] > t_lim[row] else "shock"
            self.events.append({"tick": self._ticks, "weld": self._welds[eid], "cause": cause,
                                "force_N": float(linear[row]), "torque_Nm": float(torque[row]),
                                "shock_N": float(shock[row])})
