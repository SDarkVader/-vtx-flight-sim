"""Zero-autopilot, pure-native 400 Hz MuJoCo VTX runtime bridge for VTX JS - Luna (R1.0.0).

Features:
  - 100% native MuJoCo aerodynamics, Munk moment, blade-element propeller, oleo suspension,
    and physical wheel disc brakes (ZERO xfrc_applied / ZERO scripted forces / ZERO autopilot).
  - All 11 independently addressable actuators with retained commands (omitted channels retain state).
  - Supports host-owned (host_model, host_data) world injection OR standalone Runway 09 load.
  - Emits exact parent-relative glTF 2.0 (Y-up, [x, z, -y]) local poses for all 27 articulated
    GLB nodes so nested assemblies (ailerons/flaps under wings, wheels under oleos, yokes)
    never double-transform.
"""
from __future__ import annotations

import json
from pathlib import Path
import mujoco
import numpy as np


def _mj_to_gltf_pos(p_mj) -> list[float]:
    return [float(p_mj[0]), float(p_mj[2]), float(-p_mj[1])]


def _mj_quat_wxyz_to_gltf_xyzw(q_wxyz) -> list[float]:
    w, x, y, z = float(q_wxyz[0]), float(q_wxyz[1]), float(q_wxyz[2]), float(q_wxyz[3])
    return [x, z, -y, w]


def _quat_conj_wxyz(q: np.ndarray) -> np.ndarray:
    return np.array([q[0], -q[1], -q[2], -q[3]], dtype=float)


def _quat_mul_wxyz(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    return np.array([
        a[0]*b[0] - a[1]*b[1] - a[2]*b[2] - a[3]*b[3],
        a[0]*b[1] + a[1]*b[0] + a[2]*b[3] - a[3]*b[2],
        a[0]*b[2] - a[1]*b[3] + a[2]*b[0] + a[3]*b[1],
        a[0]*b[3] + a[1]*b[2] - a[2]*b[1] + a[3]*b[0],
    ], dtype=float)


class VtxJsLunaVtxBridge:
    """Manual-control-only pure 400 Hz MuJoCo -> glTF parent-relative bridge exposing all 11 actuators."""

    ACTUATOR_NAMES = (
        "aileron_l_act",
        "aileron_r_act",
        "flap_l_act",
        "flap_r_act",
        "elevator_act",
        "rudder_act",
        "nose_steer_act",
        "prop_act",
        "throttle_lever_act",
        "brake_l_act",
        "brake_r_act",
    )

    def __init__(
        self,
        asset_dir: Path,
        *,
        host_model: mujoco.MjModel | None = None,
        host_data: mujoco.MjData | None = None,
        settle_on_init: bool = True,
    ) -> None:
        self.asset_dir = Path(asset_dir)
        self.model_xml = self.asset_dir / "model.xml"
        self.binding = json.loads((self.asset_dir / "vtx_binding_manifest.json").read_text(encoding="utf-8"))

        if host_model is not None and host_data is not None:
            self.model = host_model
            self.data = host_data
        else:
            self.model = mujoco.MjModel.from_xml_path(str(self.model_xml))
            self.data = mujoco.MjData(self.model)
            mujoco.mj_resetData(self.model, self.data)
            if settle_on_init:
                for _ in range(int(0.6 / self.model.opt.timestep)):
                    mujoco.mj_step(self.model, self.data)
                self.data.time = 0.0

        self.root_bid = mujoco.mj_name2id(self.model, mujoco.mjtObj.mjOBJ_BODY, "luna_airframe")
        self._act = {a["actuator_name"]: (a["ctrl_index"], a["ctrlrange"]) for a in self.binding["actuators"]}
        assert len(self._act) == 11, f"Expected 11 actuators, found {len(self._act)}"

        self.retained_ctrl = {name: float(self.data.ctrl[idx]) for name, (idx, _) in self._act.items()}
        self._body_map = []
        for b in self.binding["bodies"]:
            bid = mujoco.mj_name2id(self.model, mujoco.mjtObj.mjOBJ_BODY, b["mujoco_body_name"])
            pid = int(self.model.body_parentid[bid])
            self._body_map.append((b["glb_node_name"], bid, pid))

        self._wheel_dofs = (
            int(self.model.jnt_dofadr[mujoco.mj_name2id(self.model, mujoco.mjtObj.mjOBJ_JOINT, "main_wheel_l")]),
            int(self.model.jnt_dofadr[mujoco.mj_name2id(self.model, mujoco.mjtObj.mjOBJ_JOINT, "main_wheel_r")]),
        )
        self._base_wheel_frictionloss = (
            float(self.model.dof_frictionloss[self._wheel_dofs[0]]),
            float(self.model.dof_frictionloss[self._wheel_dofs[1]]),
        )
        for wd in self._wheel_dofs:
            self.model.dof_solref[wd] = [0.0025, 1.0]
            self.model.dof_solimp[wd] = [0.995, 0.999, 0.0001, 0.5, 2.0]
        self._brake_cmd_nm = [0.0, 0.0]

    def set_independent_controls(self, controls: dict[str, float] | None = None, **kwargs: float) -> None:
        """Update any subset of the 11 independent actuators; omitted channels retain last command."""
        merged = dict(controls or {})
        for k, v in kwargs.items():
            if v is not None:
                merged[k] = v

        for name, val in merged.items():
            if name not in self._act:
                raise KeyError(f"Unknown actuator {name!r}. Valid 11 actuators: {self.ACTUATOR_NAMES}")
            idx, (cmin, cmax) = self._act[name]
            clamped = float(np.clip(val, cmin, cmax))
            self.retained_ctrl[name] = clamped
            if name == "brake_l_act":
                self._brake_cmd_nm[0] = clamped
            elif name == "brake_r_act":
                self._brake_cmd_nm[1] = clamped
            else:
                self.data.ctrl[idx] = clamped

    def set_ctrl_vector(self, ctrl_11: list[float] | np.ndarray) -> None:
        arr = np.asarray(ctrl_11, dtype=float)
        if arr.shape != (11,):
            raise ValueError(f"Expected 11-element actuator vector, got shape {arr.shape}")
        self.set_independent_controls({name: float(arr[i]) for i, name in enumerate(self.ACTUATOR_NAMES)})

    def step(self) -> dict:
        """Advance 1 pure native 400 Hz MuJoCo step and return parent-relative glTF poses + telemetry."""
        # Apply physical disc brake caliper clamping torque via MuJoCo native dry frictionloss (N*m):
        # resists forward and reverse motion down to true zero-velocity standstill (holds on slopes/run-up)
        # without ever driving or spinning wheels backward.
        wl_idx, _ = self._act["brake_l_act"]
        wr_idx, _ = self._act["brake_r_act"]
        self.data.ctrl[wl_idx] = 0.0
        self.data.ctrl[wr_idx] = 0.0
        self.model.dof_frictionloss[self._wheel_dofs[0]] = self._base_wheel_frictionloss[0] + abs(self._brake_cmd_nm[0])
        self.model.dof_frictionloss[self._wheel_dofs[1]] = self._base_wheel_frictionloss[1] + abs(self._brake_cmd_nm[1])

        mujoco.mj_step(self.model, self.data)

        gltf_local_nodes = {}
        for glb_node, bid, pid in self._body_map:
            if bid == self.root_bid or pid == 0:
                p_rel = self.data.xpos[bid]
                q_rel = self.data.xquat[bid]
            else:
                r_p = self.data.xmat[pid].reshape(3, 3)
                p_rel = r_p.T @ (self.data.xpos[bid] - self.data.xpos[pid])
                q_rel = _quat_mul_wxyz(_quat_conj_wxyz(self.data.xquat[pid]), self.data.xquat[bid])
            gltf_local_nodes[glb_node] = {
                "pos_gltf": _mj_to_gltf_pos(p_rel),
                "quat_xyzw_gltf": _mj_quat_wxyz_to_gltf_xyzw(q_rel),
            }

        return {
            "time_s": float(self.data.time),
            "solver_niter": int(self.data.solver_niter[0]),
            "ncon": int(self.data.ncon),
            "nefc": int(self.data.nefc),
            "ctrl_11": [self.retained_ctrl[n] for n in self.ACTUATOR_NAMES],
            "airframe_pos_m": self.data.xpos[self.root_bid].tolist(),
            "airframe_vel_ms": self.data.qvel[:3].tolist(),
            "gltf_local_nodes": gltf_local_nodes,
        }
