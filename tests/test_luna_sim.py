"""Iterative calibration and simulation tests for VTX JS - Luna MJCF model."""
from __future__ import annotations

from pathlib import Path
import math
import numpy as np
import mujoco
import pytest

MODEL_PATH = Path(__file__).resolve().parent.parent / "models" / "vtx_js_luna.xml"


def load_model() -> tuple[mujoco.MjModel, mujoco.MjData]:
    model = mujoco.MjModel.from_xml_path(str(MODEL_PATH))
    data = mujoco.MjData(model)
    return model, data


def test_model_loads_and_calibrated_mass() -> None:
    model, data = load_model()
    mujoco.mj_forward(model, data)

    total_mass = float(np.sum(model.body_mass))
    assert 850.0 <= total_mass <= 1000.0, f"Unexpected total mass: {total_mass:.2f} kg"

    # Verify required joints and actuators exist
    for jname in ("aileron_l", "aileron_r", "elevator", "rudder", "propeller",
                  "nose_wheel", "main_wheel_l", "main_wheel_r"):
        jid = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_JOINT, jname)
        assert jid >= 0, f"Missing joint: {jname}"

    for aname in ("aileron_l_act", "aileron_r_act", "elevator_act", "rudder_act", "prop_act"):
        aid = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_ACTUATOR, aname)
        assert aid >= 0, f"Missing actuator: {aname}"


def test_ground_settle_tricycle_gear() -> None:
    model, data = load_model()
    mujoco.mj_resetData(model, data)
    # Step 1.0 s on ground with zero control
    steps = int(1.0 / model.opt.timestep)
    for _ in range(steps):
        mujoco.mj_step(model, data)

    z_pos = float(data.qpos[2])
    vz = float(data.qvel[2])
    assert 0.9 <= z_pos <= 1.3, f"Aircraft did not settle cleanly on gear: z={z_pos:.3f}"
    assert abs(vz) < 0.2, f"Aircraft still bouncing/falling on gear: vz={vz:.3f}"


def test_flight_aerodynamics_and_control_surfaces() -> None:
    model, data = load_model()

    def run_flight_case(aileron_deg: float = 0.0, elevator_deg: float = 0.0,
                        rudder_deg: float = 0.0, prop_vel: float = 0.0,
                        duration_s: float = 0.5) -> dict:
        mujoco.mj_resetData(model, data)
        data.qpos[2] = 100.0  # 100 m altitude
        data.qvel[0] = 32.0   # 32 m/s forward airspeed (~62 kt)

        ail_l_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_ACTUATOR, "aileron_l_act")
        ail_r_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_ACTUATOR, "aileron_r_act")
        elev_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_ACTUATOR, "elevator_act")
        rud_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_ACTUATOR, "rudder_act")
        prop_id = mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_ACTUATOR, "prop_act")

        data.ctrl[ail_l_id] = aileron_deg
        data.ctrl[ail_r_id] = -aileron_deg
        data.ctrl[elev_id] = elevator_deg
        data.ctrl[rud_id] = rudder_deg
        data.ctrl[prop_id] = prop_vel

        steps = int(duration_s / model.opt.timestep)
        for _ in range(steps):
            mujoco.mj_step(model, data)

        return {
            "vx": float(data.qvel[0]),
            "vy": float(data.qvel[1]),
            "vz": float(data.qvel[2]),
            "p": float(data.qvel[3]),
            "q": float(data.qvel[4]),
            "r": float(data.qvel[5]),
            "z": float(data.qpos[2]),
        }

    # 1. Baseline glide: lift should significantly counter gravity (free-fall at 0.5s would be -4.905 m/s)
    base = run_flight_case(duration_s=0.5)
    assert base["vz"] > -3.5, f"Insufficient aerodynamic lift in glide: vz={base['vz']:.3f} m/s"

    # 2. Elevator response: positive vs negative deflection should produce opposite pitch rates (q)
    elev_pos = run_flight_case(elevator_deg=15.0, duration_s=0.4)
    elev_neg = run_flight_case(elevator_deg=-15.0, duration_s=0.4)
    assert abs(elev_pos["q"] - elev_neg["q"]) > 0.05, (
        f"Elevator pitch authority too weak: q+={elev_pos['q']:.4f}, q-={elev_neg['q']:.4f}"
    )

    # 3. Aileron response: differential deflection should produce roll rate (p)
    ail_pos = run_flight_case(aileron_deg=15.0, duration_s=0.4)
    ail_neg = run_flight_case(aileron_deg=-15.0, duration_s=0.4)
    assert abs(ail_pos["p"] - ail_neg["p"]) > 0.05, (
        f"Aileron roll authority too weak: p+={ail_pos['p']:.4f}, p-={ail_neg['p']:.4f}"
    )

    # 4. Rudder response: deflection should produce yaw rate (r)
    rud_pos = run_flight_case(rudder_deg=15.0, duration_s=0.4)
    rud_neg = run_flight_case(rudder_deg=-15.0, duration_s=0.4)
    assert abs(rud_pos["r"] - rud_neg["r"]) > 0.02, (
        f"Rudder yaw authority too weak: r+={rud_pos['r']:.4f}, r-={rud_neg['r']:.4f}"
    )

    # 5. Propeller thrust: spinning propeller should increase forward airspeed vs unpowered
    unpowered = run_flight_case(prop_vel=0.0, duration_s=0.8)
    powered = run_flight_case(prop_vel=220.0, duration_s=0.8)
    assert powered["vx"] > unpowered["vx"], (
        f"Propeller did not produce net forward thrust: powered={powered['vx']:.3f}, unpowered={unpowered['vx']:.3f}"
    )


if __name__ == "__main__":
    raise SystemExit(pytest.main([__file__, "-v", "-s"]))
