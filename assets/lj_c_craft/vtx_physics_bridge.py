"""Zero-autopilot manual VTX runtime bridge for LJ C-Craft (R2.1.0).

Resolves all VTX integration requirements:
  - 13 independently addressable actuators with retained commands (omitted channels keep state).
  - Supports host-owned (model, data) world injection OR standalone test scene fallback.
  - Converts MuJoCo (Z-up, +X fwd, +Y left) -> glTF (Y-up, [x, z, -y]) EXACTLY ONCE,
    emitting parent-relative local poses for nested GLB nodes (e.g. body_gear_nose_wheel
    inside body_gear_nose) plus root world pose!
  - Reports mechanical down-lock feedback, passive wheel spin, and 400 Hz solver/power balance.
"""

from pathlib import Path
import json
import math
import mujoco
import numpy as np

from lj_c_craft_physics import AircraftPhysics, build_test_scene


def _mj_to_gltf_pos(p_mj) -> list[float]:
    return [float(p_mj[0]), float(p_mj[2]), float(-p_mj[1])]


def _mj_quat_wxyz_to_gltf_xyzw(q_wxyz) -> list[float]:
    """Convert MuJoCo unit quaternion [w, x, y, z] in Z-up frame to glTF [x, y, z, w] in Y-up frame."""
    # Coordinate basis transform C = Rx(-90 deg): [x, y, z]_gltf = [x, z, -y]_mj
    # Applying similarity transform C * R_mj * C^T maps axis (vx, vy, vz) -> (vx, vz, -vy)!
    w, x, y, z = float(q_wxyz[0]), float(q_wxyz[1]), float(q_wxyz[2]), float(q_wxyz[3])
    return [x, z, -y, w]


def _quat_conj_wxyz(q):
    return np.array([q[0], -q[1], -q[2], -q[3]], dtype=float)


def _quat_mul_wxyz(a, b):
    return np.array([
        a[0]*b[0] - a[1]*b[1] - a[2]*b[2] - a[3]*b[3],
        a[0]*b[1] + a[1]*b[0] + a[2]*b[3] - a[3]*b[2],
        a[0]*b[2] - a[1]*b[3] + a[2]*b[0] + a[3]*b[1],
        a[0]*b[3] + a[1]*b[2] - a[2]*b[1] + a[3]*b[0],
    ], dtype=float)


class LjcCraftVtxBridge:
    """Manual-control-only MuJoCo -> glTF parent-relative bridge exposing all 13 actuators."""

    ACTUATOR_NAMES = (
        "prop_left_motor",
        "prop_right_motor",
        "aileron_left",
        "aileron_right",
        "flap_left",
        "flap_right",
        "elevator",
        "rudder",
        "gear_nose",
        "gear_main_left",
        "gear_main_right",
        "gear_door_left",
        "gear_door_right",
    )

    def __init__(
        self,
        asset_dir: Path,
        *,
        host_model: mujoco.MjModel | None = None,
        host_data: mujoco.MjData | None = None,
        mode: str = "water",
        enable_water: bool = False,
        water_x_bounds: tuple[float, float] | None = None,
    ):
        self.asset_dir = Path(asset_dir)
        self.model_xml = self.asset_dir / "model.xml"
        self.spec_path = self.asset_dir / "spec.json"
        self.binding = json.loads((self.asset_dir / "vtx_binding_manifest.json").read_text(encoding="utf-8"))

        if host_model is not None and host_data is not None:
            # Host-owned world integration (no internal test scene created!)
            self.model = host_model
            self.data = host_data
        else:
            self.model, self.data = build_test_scene(self.model_xml, mode=mode)

        self.physics = AircraftPhysics(
            self.model, self.spec_path, enable_water=enable_water, water_x_bounds=water_x_bounds
        )
        self.root_bid = self.physics.body_id

        self._act = {a["actuator_name"]: (a["ctrl_index"], a["ctrlrange"]) for a in self.binding["actuators"]}
        assert len(self._act) == 13, f"Expected 13 actuators, found {len(self._act)}"

        # Retained per-channel commands (omitted arguments keep their last commanded value!)
        self.retained_ctrl = {name: float(self.data.ctrl[idx]) for name, (idx, _) in self._act.items()}

        self._eq_locks = {
            gname: (
                mujoco.mj_name2id(self.model, mujoco.mjtObj.mjOBJ_EQUALITY, f"{gname}_downlock"),
                self.model.joint(f"{gname}_hinge").qposadr[0],
                lock_rad,
            )
            for gname, lock_rad in [("gear_nose", 1.80), ("gear_main_left", 1.62), ("gear_main_right", 1.62)]
        }

        self._body_map = []
        for b in self.binding["bodies"]:
            bid = mujoco.mj_name2id(self.model, mujoco.mjtObj.mjOBJ_BODY, b["mujoco_body_name"])
            pid = int(self.model.body_parentid[bid])
            self._body_map.append((b["glb_node_name"], bid, pid))

        self._wheel_qpos = {
            wn: self.model.joint(f"{wn}_spin").qposadr[0]
            for wn in ("gear_nose_wheel", "gear_main_left_wheel", "gear_main_right_wheel")
        }

    def set_independent_controls(self, controls: dict[str, float] | None = None, **kwargs: float):
        """Update any subset of the 13 independent actuators; omitted channels retain last command."""
        merged = dict(controls or {})
        for k, v in kwargs.items():
            if v is not None:
                merged[k] = v

        for name, val in merged.items():
            if name not in self._act:
                raise KeyError(f"Unknown actuator '{name}'. Valid 13 actuators: {self.ACTUATOR_NAMES}")
            idx, (cmin, cmax) = self._act[name]
            clamped = float(np.clip(val, cmin, cmax))
            self.retained_ctrl[name] = clamped
            self.data.ctrl[idx] = clamped

        # Engage/release each landing-gear down-lock independently based on its retained command
        for gname, (eq_id, qadr, lock_rad) in self._eq_locks.items():
            if eq_id >= 0:
                cmd_down = self.retained_ctrl[gname] >= (lock_rad - 0.08)
                if cmd_down and float(self.data.qpos[qadr]) >= (lock_rad - 0.06):
                    self.data.eq_active[eq_id] = 1
                elif not cmd_down:
                    self.data.eq_active[eq_id] = 0

    def set_ctrl_vector(self, ctrl_13: list[float] | np.ndarray):
        arr = np.asarray(ctrl_13, dtype=float)
        if arr.shape != (13,):
            raise ValueError(f"Expected 13-element actuator vector, got shape {arr.shape}")
        self.set_independent_controls({name: float(arr[i]) for i, name in enumerate(self.ACTUATOR_NAMES)})

    def step(self) -> dict:
        """Advance 1 MuJoCo step (400 Hz) and return parent-relative glTF poses + lock & solver telemetry."""
        aero_info = self.physics.step_forces(self.data)
        mujoco.mj_step(self.model, self.data)

        # Compute parent-relative glTF (Y-up) local transforms so nested GLB nodes never double-transform!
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

        downlocks = {
            gname: bool(self.data.eq_active[eq_id]) if eq_id >= 0 else False
            for gname, (eq_id, _, _) in self._eq_locks.items()
        }
        wheel_angles = {wn: float(self.data.qpos[adr]) for wn, adr in self._wheel_qpos.items()}

        return {
            "time_s": float(self.data.time),
            "solver_niter": int(self.data.solver_niter[0]),
            "ncon": int(self.data.ncon),
            "nefc": int(self.data.nefc),
            "ctrl_13": self.data.ctrl.tolist(),
            "downlock_engaged": downlocks,
            "passive_wheel_rad": wheel_angles,
            "aero": aero_info,
            "gltf_local_nodes": gltf_local_nodes,
        }
