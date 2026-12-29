"""Engineering calibration and MuJoCo solver verification for VTX JS - Luna.

Strictly engineering calibration & solver verification (no scripted multi-phase flights):
1. Static ground settle & oleo suspension check
2. Static wind-tunnel / trimmed force-moment sweeps (CL, CD, L/D, Cm_alpha, Cn_beta, Munk moment)
3. Pure step-input control authority tests (aileron, elevator, rudder, flaps, propeller thrust)
4. MuJoCo solver & integrator benchmarks (implicitfast vs implicit vs RK4, Newton vs PGS)
5. Saves telemetry JSON + calibration plots to reports/luna_calibration/
"""
from __future__ import annotations

import json
import math
import time
from pathlib import Path
import numpy as np
import mujoco
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

REPO_ROOT = Path(__file__).resolve().parents[2]
MODEL_PATH = REPO_ROOT / "models" / "vtx_js_luna.xml"
OUT_DIR = REPO_ROOT / "reports" / "luna_calibration"


def _load(xml_path: Path = MODEL_PATH) -> tuple[mujoco.MjModel, mujoco.MjData]:
    model = mujoco.MjModel.from_xml_path(str(xml_path))
    data = mujoco.MjData(model)
    return model, data


def test_ground_settle() -> dict:
    model, data = _load()
    mujoco.mj_resetData(model, data)
    steps = int(1.5 / model.opt.timestep)
    for _ in range(steps):
        mujoco.mj_step(model, data)
    return {
        "z_m": float(data.qpos[2]),
        "vz_mps": float(data.qvel[2]),
        "pitch_deg": float(math.degrees(2.0 * math.asin(max(-1.0, min(1.0, data.qpos[5]))))),
        "settled": bool(0.9 <= data.qpos[2] <= 1.35 and abs(data.qvel[2]) < 0.15),
    }


def sweep_aero_and_munk(v_air: float = 48.0) -> dict:
    model, data = _load()
    alphas_deg = np.linspace(-6.0, 14.0, 11)
    cl_list, cd_list, ld_list, cm_list, munk_list = [], [], [], [], []
    rho = float(model.opt.density)
    s_ref = 16.20
    mac = 1.49
    q_dyn = 0.5 * rho * v_air * v_air

    # Fuselage-only model for direct MuJoCo Munk moment measurement
    fuse_model, fuse_data = _load()
    fuse_gid = mujoco.mj_name2id(fuse_model, mujoco.mjtObj.mjOBJ_GEOM, "fuse_aero")
    for gid in range(fuse_model.ngeom):
        if gid != fuse_gid:
            fuse_model.geom_fluid[gid, 0] = 0.0

    cm_fuse_list = []
    for a_deg in alphas_deg:
        a_rad = math.radians(float(a_deg))
        mujoco.mj_resetData(model, data)
        data.qpos[2] = 500.0
        data.qvel[0] = v_air * math.cos(a_rad)
        data.qvel[2] = -v_air * math.sin(a_rad)
        mujoco.mj_forward(model, data)

        fx, _, fz = float(data.qfrc_fluid[0]), float(data.qfrc_fluid[1]), float(data.qfrc_fluid[2])
        my = float(data.qfrc_fluid[4])

        lift = fz * math.cos(a_rad) + fx * math.sin(a_rad)
        drag = -fx * math.cos(a_rad) + fz * math.sin(a_rad)
        cl = lift / (q_dyn * s_ref)
        cd = max(1e-4, drag / (q_dyn * s_ref))
        cm = -my / (q_dyn * s_ref * mac)
        m_munk_theory = q_dyn * 8.15 * 0.85 * math.sin(2.0 * a_rad)

        # Fuselage-only Munk moment from MuJoCo
        mujoco.mj_resetData(fuse_model, fuse_data)
        fuse_data.qpos[2] = 500.0
        fuse_data.qvel[0] = v_air * math.cos(a_rad)
        fuse_data.qvel[2] = -v_air * math.sin(a_rad)
        mujoco.mj_forward(fuse_model, fuse_data)
        cm_fuse_list.append(-float(fuse_data.qfrc_fluid[4]) / (q_dyn * s_ref * mac))

        cl_list.append(cl)
        cd_list.append(cd)
        ld_list.append(cl / cd)
        cm_list.append(cm)
        munk_list.append(m_munk_theory)

    # Longitudinal static stability slope dCm/dalpha (rad^-1, negative = stable)
    alphas_rad = np.radians(alphas_deg)
    cm_alpha = float(np.polyfit(alphas_rad, cm_list, 1)[0])

    # Directional stability Cn_beta (positive = stable)
    betas_deg = np.linspace(-10.0, 10.0, 5)
    cn_list = []
    for b_deg in betas_deg:
        b_rad = math.radians(float(b_deg))
        mujoco.mj_resetData(model, data)
        data.qpos[2] = 500.0
        data.qvel[0] = v_air * math.cos(b_rad)
        data.qvel[1] = -v_air * math.sin(b_rad)
        mujoco.mj_forward(model, data)
        mz = float(data.qfrc_fluid[5])
        cn_list.append(-mz / (q_dyn * s_ref * 11.0))
    cn_beta = float(np.polyfit(np.radians(betas_deg), cn_list, 1)[0])

    return {
        "alphas_deg": alphas_deg.tolist(),
        "CL": cl_list,
        "CD": cd_list,
        "L_D": ld_list,
        "Cm": cm_list,
        "Cm_fuselage_mujoco": cm_fuse_list,
        "M_munk_theory_Nm": munk_list,
        "Cm_alpha_per_rad": cm_alpha,
        "Cn_beta_per_rad": cn_beta,
        "max_LD": float(max(ld_list)),
    }


def test_control_authority() -> dict:
    model, data = _load()

    def step_ctrl(ail: float = 0.0, elev: float = 0.0, rud: float = 0.0,
                  flap: float = 0.0, prop: float = 0.0, dur: float = 0.4) -> dict:
        mujoco.mj_resetData(model, data)
        data.qpos[2] = 500.0
        data.qvel[0] = 48.0
        ids = {n: mujoco.mj_name2id(model, mujoco.mjtObj.mjOBJ_ACTUATOR, n)
               for n in ("aileron_l_act", "aileron_r_act", "elevator_act", "rudder_act", "flap_l_act", "flap_r_act", "prop_act")}
        data.ctrl[ids["aileron_l_act"]] = ail
        data.ctrl[ids["aileron_r_act"]] = -ail
        data.ctrl[ids["elevator_act"]] = elev
        data.ctrl[ids["rudder_act"]] = rud
        data.ctrl[ids["flap_l_act"]] = flap
        data.ctrl[ids["flap_r_act"]] = flap
        data.ctrl[ids["prop_act"]] = prop
        for _ in range(int(dur / model.opt.timestep)):
            mujoco.mj_step(model, data)
        return {
            "vx": float(data.qvel[0]),
            "vz": float(data.qvel[2]),
            "p": float(data.qvel[3]),
            "q": float(data.qvel[4]),
            "r": float(data.qvel[5]),
        }

    ail_p = step_ctrl(ail=0.25)["p"] - step_ctrl(ail=-0.25)["p"]
    elev_q = step_ctrl(elev=0.25)["q"] - step_ctrl(elev=-0.25)["q"]
    rud_r = step_ctrl(rud=0.25)["r"] - step_ctrl(rud=-0.25)["r"]
    flap_vz = step_ctrl(flap=-0.45)["vz"] - step_ctrl(flap=0.0)["vz"]
    prop_dvx = step_ctrl(prop=260.0, dur=0.8)["vx"] - step_ctrl(prop=0.0, dur=0.8)["vx"]

    return {
        "aileron_dp_radps": float(ail_p),
        "elevator_dq_radps": float(elev_q),
        "rudder_dr_radps": float(rud_r),
        "flap_dvz_mps": float(flap_vz),
        "prop_dvx_mps": float(prop_dvx),
    }


def benchmark_solvers() -> list[dict]:
    results = []
    for integ_name, integ_val in (("implicitfast", mujoco.mjtIntegrator.mjINT_IMPLICITFAST),
                                  ("implicit", mujoco.mjtIntegrator.mjINT_IMPLICIT),
                                  ("RK4", mujoco.mjtIntegrator.mjINT_RK4)):
        for solv_name, solv_val in (("Newton", mujoco.mjtSolver.mjSOL_NEWTON),
                                    ("PGS", mujoco.mjtSolver.mjSOL_PGS)):
            model, data = _load()
            model.opt.integrator = integ_val
            model.opt.solver = solv_val
            mujoco.mj_resetData(model, data)
            data.qpos[2] = 500.0
            data.qvel[0] = 48.0
            t0 = time.perf_counter()
            for _ in range(400):
                mujoco.mj_step(model, data)
            dt_wall = time.perf_counter() - t0
            results.append({
                "integrator": integ_name,
                "solver": solv_name,
                "wall_s_for_1s_sim": float(dt_wall),
                "realtime_factor": float(1.0 / max(1e-6, dt_wall)),
            })
    return results


def save_plots(aero: dict) -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    fig, axes = plt.subplots(1, 3, figsize=(15, 4.5))
    axes[0].plot(aero["alphas_deg"], aero["CL"], "b-o", label="CL")
    axes[0].set_title("Lift Curve (CL vs Alpha)")
    axes[0].set_xlabel("Alpha (deg)")
    axes[0].set_ylabel("CL")
    axes[0].grid(True, alpha=0.3)

    axes[1].plot(aero["alphas_deg"], aero["L_D"], "g-s", label="L/D")
    axes[1].set_title("Aerodynamic Efficiency (L/D)")
    axes[1].set_xlabel("Alpha (deg)")
    axes[1].set_ylabel("L/D")
    axes[1].grid(True, alpha=0.3)

    axes[2].plot(aero["alphas_deg"], aero["Cm"], "r-^", label="Cm (MuJoCo)")
    axes[2].set_title(f"Pitching Moment (Cm_alpha = {aero['Cm_alpha_per_rad']:.2f}/rad)")
    axes[2].set_xlabel("Alpha (deg)")
    axes[2].set_ylabel("Cm")
    axes[2].grid(True, alpha=0.3)

    plt.tight_layout()
    plt.savefig(OUT_DIR / "luna_aero_calibration.png", dpi=150)
    plt.close(fig)


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    report = {
        "ground_settle": test_ground_settle(),
        "aero_sweep": sweep_aero_and_munk(),
        "control_authority": test_control_authority(),
        "solver_benchmark": benchmark_solvers(),
    }
    save_plots(report["aero_sweep"])
    out_json = OUT_DIR / "calibration_report.json"
    out_json.write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
