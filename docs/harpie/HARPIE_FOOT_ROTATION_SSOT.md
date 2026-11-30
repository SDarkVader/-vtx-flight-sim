# Harpie Foot-Centred Rotation Diagnostic — Engineering Single Source of Truth (SSOT)

> [!IMPORTANT]
> **Authoritative Verdict:** Foot-centred rotation is **not physically present in the MuJoCo solver**. Direct inspection of compiled `MjModel` and runtime `MjData` on the project-compatible CPU solver (**MuJoCo 3.17.0**) proves that free-flight rotation occurs strictly about the composite Center of Mass (`subtree_com`, located **`0.994358 m` above the boot/skid soles**, median ICR error **`0.5 mm`** under `implicitfast` and **`1.99e-15 m`** under rigid `RK4`). The foot-centred pivot is introduced **downstream** because the reusable `harpie_study` asset and its exported Blender/GLB scene graph place the root node origin (`xpos = [0, 0, 0]`) at the **foot/skid sole datum**, whereas flight telemetry reports **`subtree_com`** and interactive 3D tools rotate around the root node's local origin.

---

## 1. Document Control, Scope & Provenance

| Field | Value |
| :--- | :--- |
| **Date (UTC)** | 2026-11-30 |
| **Investigation Workspace** | Isolated git worktree `mujoco_foot_rotation_diagnostic` (`HEAD = 8d04aa1`) |
| **Primary Checkout & Live Sim Status** | **Untouched / Preserved** (`C:/Users/steve/Documents/Github/-vtx-flight-sim` untouched; zero tracked files modified; no live simulator restarted or patched) |
| **Authoritative Physics Solver** | CPU MuJoCo **`3.17.0`** (`C:/Users/steve/Documents/Github/-vtx-flight-sim/.venv/Scripts/python.exe`, Python `3.14.3`) |
| **Interactive Studio Diagnostics** | Isolated MuJoCo Studio **`4.0.1`** (`C:/Users/steve/.venvs/mujoco-studio`, workspace [studio_workspace](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/scratch/foot_rotation_diagnostic/studio_workspace)) |
| **Diagnostic Scripts & Data** | [diagnose_mujoco_physics.py](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/scratch/foot_rotation_diagnostic/diagnose_mujoco_physics.py), [trace_glb_and_clients.py](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/scratch/foot_rotation_diagnostic/trace_glb_and_clients.py), [mujoco_physics_report.json](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/scratch/foot_rotation_diagnostic/mujoco_physics_report.json), [glb_and_clients_trace.json](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/scratch/foot_rotation_diagnostic/glb_and_clients_trace.json) |

### Audited Input & Evidence SHA-256 Fingerprints

| Artifact | Role | SHA-256 |
| :--- | :--- | :--- |
| [spec_builder.py](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/src/harpie_study/spec_builder.py) | `MjSpec` generator (`harpie_zipline_concept` & `mk2`) | `997c62b9aea4f8e2fec514a1286c6b36c7b2b8fc8317a52ef846441645713205` |
| [simulator.py](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/src/harpie_study/simulator.py) | 400 Hz flight solver, `mj_applyFT`, telemetry export | `6c89fca44550c54a374b93fec7d1edc8abe964a20076fe9e1dc0f0d9c448136c` |
| [plant.py](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/src/vtx/harpy/plant.py) | Legacy 1-body `harpy-01-cirque-experimental` plant | `dceb84a474e023617d9d5486ba40b72e147f0c37522936f78bdd53f022c3312c` |
| [harpy_view.gd](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/native/flight/harpy_view.gd) | Native Godot ENU-to-Y-up pose transform | `fc0e007caceb103073809a62c6d9f55bb5d585eabb3298756b286227a369f9bf` |
| [harpy_rig.gd](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/native/flight/harpy_rig.gd) | Native Godot procedural COM-origin Harpy 01 rig | `cbbce0f232a93a64b4985b88f76f3d228e20fab1c2a66dc9b23192c7282eed85` |
| [zipline_concept_model.xml](file:///C:/Users/steve/Documents/Github/vtx-harpie-cirque-results-20261126/final/zipline_concept_model.xml) | Archived compiled Harpie Zipline Concept MJCF | `7645f07a785e7130190a0af0abfd413a01753655299a31bc7be2ae5c89a508e4` |
| [harpie-zipline-physics.glb](file:///C:/Users/steve/Documents/Github/vtx-harpie-cirque-results-20261126/blendstra-physics/harpie-zipline-physics.glb) | Blendstra / glTF 2.0 exported Harpie model | `43760d2c3f1005493dfe916133f1a0fd86b065c35a0f90060487e0cee65bb5d0` |
| [harpie-physics-manifest.json](file:///C:/Users/steve/Documents/Github/vtx-harpie-cirque-results-20261126/blendstra-physics/harpie-physics-manifest.json) | Exact MuJoCo-to-Blender extraction manifest | `4a2230e6244afd53993fa8dca69aaf87772885e7c3110a6b96e1276205e97461` |
| [mujoco_physics_report.json](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/scratch/foot_rotation_diagnostic/mujoco_physics_report.json) | Raw CPU MuJoCo 3.17.0 diagnostic dataset | `51904c462cd939a6b924567403f404cbfc60c97baba1df3a498190e87d04973b` |
| [glb_and_clients_trace.json](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/scratch/foot_rotation_diagnostic/glb_and_clients_trace.json) | Raw GLB & display-client transform dataset | `fe4609c89fd3fb95f4d0fa91613a1b39a4f88db5ed2d74ad2c05119dbf4595fb` |

---

## 2. Root-Cause Architecture & Coordinate-Frame Chain

```mermaid
flowchart LR
    SPEC["MjSpec (spec_builder.py)<br/>Root origin xpos = (0,0,0) at boot soles<br/>body_ipos = (-0.014, 0, 1.215) m<br/>subtree_com = (-0.028, 0, 0.994) m"]
    SOLVER["MuJoCo 3.17.0 Solver<br/>Integrates dynamics in COM frame<br/>ICR = subtree_com (0.5 mm err)<br/>Feet (xpos) orbit COM at r = 0.995 m"]
    TEL["Flight Telemetry (simulator.py)<br/>Exports x_m, y_m, z_msl_m = subtree_com<br/>Exports attitude (pitch, roll, yaw)<br/>Does NOT export xpos"]
    GLB["Blender / Blendstra GLB<br/>Attachment | harpie_free = (0,0,0) feet<br/>Body | harpie_zipline_concept = (0,0,0) feet<br/>COM stored only in passive extras JSON"]
    BUG1["Failure Mode A: Direct GLB/Blender Rotation<br/>Rotating root node in place pivots at FEET<br/>90 deg pitch swings COM by 1.407 m"]
    BUG2["Failure Mode B: COM Telemetry on Foot-Rooted GLB<br/>Setting GLB root pos = telemetry COM + R_wb<br/>Shifts aircraft +0.995 m & pivots at FEET"]

    SPEC --> SOLVER
    SOLVER --> TEL
    SPEC --> GLB
    GLB --> BUG1
    TEL --> BUG2
    GLB --> BUG2
```

### Why MuJoCo Is Physically Correct While Downstream Viewers Pivot at the Feet

1. **Inside MuJoCo (`MjSpec` → `MjModel` → `MjData`)**: Following MuJoCo reusable-asset conventions (`z_min = 0.000 m` at resting surface, zero root transform), [spec_builder.py](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/src/harpie_study/spec_builder.py#L165-L178) defines the root body `harpie_zipline_concept` with its geometric origin `(0, 0, 0)` at the **boot/skid soles**, and specifies explicit inertial frames (`compiler.inertiafromgeom = FALSE`) with torso `body_ipos = [-0.013773, 0, 1.214894] m` and full-assembly `subtree_com = [-0.028263, 0, 0.994358] m`. MuJoCo's equations of motion solve rigid and articulated dynamics in the **inertial COM frame** (`xipos`, `ximat`, `subtree_com`), so the arbitrary choice of body origin `xpos` has zero effect on the physical pivot.
2. **In Blender / Blendstra / Display Clients**: [build_blender.py](file:///C:/Users/steve/Documents/Github/vtx-harpie-cirque-results-20261126/blendstra-physics/build_blender.py#L171-L219) and [finalize_glb.py](file:///C:/Users/steve/Documents/Github/vtx-harpie-cirque-results-20261126/blendstra-physics/finalize_glb.py) reconstruct the kinematic tree faithfully at MuJoCo's body frames (`xpos`), placing both `"Attachment | harpie_free"` and `"Body | harpie_zipline_concept"` at `(0, 0, 0)` (`y_glTF = 0.000 m`, bottom of boots/skids). Consequently:
   - Rotating the root node in place in Blender, Blendstra, or Three.js rotates the entire human+wing assembly around `(0, 0, 0)` = **the feet**.
   - Driving the GLB root node from `simulator.py`'s telemetry (`x_m, y_m, z_msl_m`, which equals **`subtree_com`**, not `xpos`) pins the feet to the COM trajectory and visually rotates the aircraft around its feet.

---

## 3. Authoritative CPU MuJoCo Solver Audit (`MuJoCo 3.17.0`)

### 3.1 Cross-Model Compiled `MjModel` Comparison

| Parameter | `harpie_zipline_concept` | `harpie_mk2_vectored_aerospace` | `harpy` (`src/vtx/harpy/plant.py`) |
| :--- | :--- | :--- | :--- |
| Bodies (`nbody` excl. world) | `23` | `28` | `1` |
| Asset internal joints (`njnt`) | `19` (`mjJNT_HINGE`) | `23` (`mjJNT_HINGE`) | `1` (`mjJNT_FREE`) |
| Scene root joint | `harpie_free` (`mjJNT_FREE`, `pos=[0,0,0]`) | `harpie_free` (`mjJNT_FREE`, `pos=[0,0,0]`) | `free` (`mjJNT_FREE`, `pos=[0,0,0]`) |
| Active equality constraints (`neq`) | **`0`** | **`0`** | **`0`** |
| Root `body_mass` / `body_subtreemass` | `44.341 kg` / `113.000 kg` | `57.041 kg` / `149.800 kg` | `110.000 kg` / `110.000 kg` |
| Root `body_ipos` (m) | `[-0.013773, 0.0, 1.214894]` | `[-0.042753, 0.0, 1.194380]` | `[0.0, 0.0, 0.0]` |
| Root `body_iquat` (`wxyz`) | `[0.999801, 0.0, 0.019966, 0.0]` | `[0.999582, 0.0, 0.028913, 0.0]` | `[0.999971, 0.0, -0.007679, 0.0]` |
| Root `body_inertia` (kg·m²) | `[1.895800, 1.833710, 0.677427]` | `[2.798787, 2.798215, 1.061292]` | `[24.351042, 21.069317, 4.742274]` |
| Neutral `xpos` (asset frame, m) | `[0.0, 0.0, 0.0]` (boot soles) | `[0.0, 0.0, 0.0]` (boot soles) | `[0.0, 0.0, 0.0]` (COM) |
| Neutral `subtree_com` (root frame, m) | **`[-0.028263, 0.0, 0.994358]`** | **`[-0.042396, 0.0, 0.990005]`** | **`[0.0, 0.0, 0.0]`** |
| Geom Z bounds in root frame (m) | `[0.000, 1.850]` | `[0.000, 1.814]` | `[-0.660, +0.780]` |
| Archived XML parity (`zipline_concept_model.xml`) | `max_mass_diff = 2.8e-17 kg`, `max_ipos_diff = 3.9e-6 m`, `max_I_diff = 4.8e-7 kg·m²` | N/A | N/A |

### 3.2 Complete 23-Body Compiled Inertial & Kinematic Table (`harpie_zipline_concept`, Neutral Pose)

| Body Name | Parent | `body_mass` (kg) | `body_ipos` (m) | `body_inertia` (kg·m²) | `xpos` (m) | `xipos` (m) |
| :--- | :--- | ---: | :--- | :--- | :--- | :--- |
| `harpie_zipline_concept` | `world` | `44.3410` | `[-0.013773, 0.0, 1.214894]` | `[1.895800, 1.833710, 0.677427]` | `[0.0, 0.0, 0.0]` | `[-0.013773, 0.0, 1.214894]` |
| `fuel_tank` | `harpie_zipline_concept` | `4.0000` | `[0.0, 0.0, 0.0]` | `[0.078733, 0.058200, 0.035533]` | `[-0.160000, 0.0, 1.040000]` | `[-0.160000, 0.0, 1.040000]` |
| `head_neck` | `harpie_zipline_concept` | `5.8990` | `[0.008545, 0.000001, 0.152274]` | `[0.038684, 0.035798, 0.026549]` | `[0.007140, -0.000001, 1.519152]` | `[0.015685, 0.0, 1.671426]` |
| `upper_arm_l` | `harpie_zipline_concept` | `2.3035` | `[-0.000856, 0.090686, -0.109669]` | `[0.011373, 0.010132, 0.003496]` | `[0.015685, 0.181298, 1.450043]` | `[0.014829, 0.271984, 1.340374]` |
| `forearm_l` | `upper_arm_l` | `1.3770` | `[0.080281, 0.058423, -0.051397]` | `[0.006267, 0.005777, 0.001205]` | `[0.014202, 0.338412, 1.260042]` | `[0.094483, 0.396835, 1.208645]` |
| `hand_l` | `forearm_l` | `0.5185` | `[0.049293, 0.018405, -0.045081]` | `[0.001572, 0.001047, 0.000641]` | `[0.189719, 0.466141, 1.147674]` | `[0.239012, 0.484546, 1.102593]` |
| `upper_arm_r` | `harpie_zipline_concept` | `2.3035` | `[-0.000856, -0.090686, -0.109669]` | `[0.011373, 0.010132, 0.003496]` | `[0.015685, -0.181298, 1.450043]` | `[0.014829, -0.271984, 1.340374]` |
| `forearm_r` | `upper_arm_r` | `1.3770` | `[0.080281, -0.058423, -0.051397]` | `[0.006267, 0.005777, 0.001205]` | `[0.014202, -0.338412, 1.260042]` | `[0.094483, -0.396835, 1.208645]` |
| `hand_r` | `forearm_r` | `0.5185` | `[0.049293, -0.018405, -0.045081]` | `[0.001572, 0.001047, 0.000641]` | `[0.189719, -0.466141, 1.147674]` | `[0.239012, -0.484546, 1.102593]` |
| `thigh_l` | `harpie_zipline_concept` | `12.0360` | `[0.008785, 0.020867, -0.184960]` | `[0.269763, 0.269762, 0.055330]` | `[0.013229, 0.120377, 0.935117]` | `[0.022014, 0.141244, 0.750157]` |
| `shank_l` | `thigh_l` | `3.6805` | `[-0.015675, 0.028992, -0.178294]` | `[0.039464, 0.037907, 0.006517]` | `[0.034682, 0.171334, 0.483444]` | `[0.019007, 0.200326, 0.305150]` |
| `foot_l` | `shank_l` | `1.1645` | `[0.115835, 0.0, -0.032638]` | `[0.005295, 0.004812, 0.001233]` | `[-0.000983, 0.237300, 0.077769]` | `[0.114852, 0.237300, 0.045131]` |
| `thigh_r` | `harpie_zipline_concept` | `12.0360` | `[0.008785, -0.020867, -0.184960]` | `[0.269763, 0.269762, 0.055330]` | `[0.013229, -0.120377, 0.935117]` | `[0.022014, -0.141244, 0.750157]` |
| `shank_r` | `thigh_r` | `3.6805` | `[-0.015675, -0.028992, -0.178294]` | `[0.039464, 0.037907, 0.006517]` | `[0.034682, -0.171334, 0.483444]` | `[0.019007, -0.200326, 0.305150]` |
| `foot_r` | `shank_r` | `1.1645` | `[0.115835, 0.0, -0.032638]` | `[0.005295, 0.004812, 0.001233]` | `[-0.000983, -0.237300, 0.077769]` | `[0.114852, -0.237300, 0.045131]` |
| `wing_left` | `harpie_zipline_concept` | `2.4180` | `[0.0, 0.0, 0.0]` | `[0.731556, 0.080328, 0.654492]` | `[-0.220000, 0.677053, 0.893570]` | `[-0.220000, 0.677053, 0.893570]` |
| `elevon_left` | `wing_left` | `0.1820` | `[0.0, 0.0, -0.036483]` | `[0.011529, 0.000096, 0.011463]` | `[-0.220000, 1.350000, 0.324002]` | `[-0.220000, 1.338952, 0.289232]` |
| `wing_right` | `harpie_zipline_concept` | `2.4180` | `[0.0, 0.0, 0.0]` | `[0.731556, 0.080328, 0.654492]` | `[-0.220000, -0.677053, 0.893570]` | `[-0.220000, -0.677053, 0.893570]` |
| `elevon_right` | `wing_right` | `0.1820` | `[0.0, 0.0, -0.036483]` | `[0.011529, 0.000096, 0.011463]` | `[-0.220000, -1.350000, 0.324002]` | `[-0.220000, -1.338952, 0.289232]` |
| `pod_dorsal_left` | `harpie_zipline_concept` | `5.3850` | `[0.0, 0.0, 0.0]` | `[0.061602, 0.061602, 0.019453]` | `[-0.210000, 0.240000, 0.800000]` | `[-0.210000, 0.240000, 0.800000]` |
| `nozzle_dorsal_left` | `pod_dorsal_left` | `0.3150` | `[0.0, 0.0, -0.040000]` | `[0.000664, 0.000664, 0.000803]` | `[-0.210000, 0.240000, 0.630000]` | `[-0.227848, 0.240000, 0.594203]` |
| `pod_dorsal_right` | `harpie_zipline_concept` | `5.3850` | `[0.0, 0.0, 0.0]` | `[0.061602, 0.061602, 0.019453]` | `[-0.210000, -0.240000, 0.800000]` | `[-0.210000, -0.240000, 0.800000]` |
| `nozzle_dorsal_right` | `pod_dorsal_right` | `0.3150` | `[0.0, 0.0, -0.040000]` | `[0.000664, 0.000664, 0.000803]` | `[-0.210000, -0.240000, 0.630000]` | `[-0.227848, -0.240000, 0.594203]` |

*Sum of `body_mass` = `113.0000 kg`. All 19 internal joints are standard `mjJNT_HINGE` at `jnt_pos = [0, 0, 0]` relative to their child body; `model.neq = 0` (no equality constraints).*

### 3.3 Controlled Solver Experiments (Proving COM-Centred Physics)

#### Experiment A — Zero-G Pure Pitch Couple ($F = 0$, $\tau = [0, +80, 0]\text{ N}\cdot\text{m}$, $0.5\text{ s}$, `ncon = 0`)

| Configuration | Integrator / `dt` | Pitch Rotated | `\|Δsubtree_com\|` | `\|Δxpos (feet)\|` | Median ICR Dist to `subtree_com` | Median ICR Dist to Feet (`xpos`) |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: |
| `mj_applyFT` at `xpos` (feet) | `implicitfast` / `2.5 ms` | `+34.0605°` | `0.001141 m` | **`0.583439 m`** | **`0.000516 m`** | **`0.995198 m`** |
| `mj_applyFT` at `subtree_com` | `implicitfast` / `2.5 ms` | `+34.0605°` | `0.001141 m` | **`0.583439 m`** | **`0.000516 m`** | **`0.995198 m`** |
| `data.xfrc_applied` on root | `implicitfast` / `2.5 ms` | `+34.0605°` | `0.001141 m` | **`0.583439 m`** | **`0.000516 m`** | **`0.995198 m`** |
| Welded rigid body (`xfrc_applied`) | `RK4` / `2.5 ms` | `+34.06°` | **`5.454e-12 m`** | **`0.573435 m`** | — | — |
| Welded rigid body (`xfrc_applied`) | `RK4` / `0.5 ms` | `+34.06°` | **`1.991e-15 m`** | **`0.573435 m`** | — | — |
| `harpie_mk2_vectored_aerospace` | `implicitfast` / `2.5 ms` | `+23.7365°` | `0.000557 m` | **`0.407995 m`** | **`0.000293 m`** | **`0.991208 m`** |
| `harpy-01` (`src/vtx/harpy/plant.py`) | `implicitfast` / `2.5 ms` | `+27.3299°` | **`0.000000 m`** | `0.000000 m` | `0.000000 m` | N/A (`xpos == COM`) |

> [!NOTE]
> The `1.14 mm` `subtree_com` shift over `34.1°` under `implicitfast` (`0.19%` of the `583.4 mm` foot swing) is purely the expected first-order $O(\Delta t)$ discrete chord integration residual when integrating a `freejoint` whose `xpos` is offset `0.995 m` from `subtree_com`; switching to `mjINT_RK4` drives `|Δsubtree_com|` to **`1.991 × 10⁻¹⁵ m`** (IEEE-754 float64 machine epsilon).

#### Experiment B — `freejoint` `qvel` Kinematics Semantics

Initializing `data.joint('diag_free').qvel = [0, 0, 0, 0, 1.0, 0]` (`v_xpos = 0`, `omega_y = +1.0 rad/s`) gives:
- `subtree_linvel` at `t = 0`: `[+0.994358, 0.0, +0.028263] m/s`
- Analytical $\omega \times (r_{\text{COM}} - r_{\text{xpos}})$: `[+0.994358, 0.0, +0.028263] m/s` (exact agreement)
- First-step finite-difference velocity: `v_xpos = [-0.0003, 0, +0.0025] m/s`, `v_com = [+0.9943, 0, +0.0295] m/s`.

**Meaning:** `freejoint` `qvel[0:3]` is the world linear velocity of the body origin (`xpos`, the feet). Zeroing `qvel[0:3]` while setting `omega != 0` imparts linear momentum $P = M (\omega \times r_{\text{COM}})$ — it is an initial condition, **not** a foot constraint.

#### Experiment C — Airborne Flight Rollout (`HarpieMuJoCoSimulator`, Surveyed Northwest Cirque)

Over a `7.0 s` airborne release (`release_speed = 4.0 m/s`, `max_ncon_airborne = 0`, `neq = 0`, `xfrc_applied = 0`):

| `t` (s) | Phase | Pitch (deg) | `\|ω\|` (rad/s) | `\|v_xpos − v_com\|` (m/s) | `\|ω × r_com\|` (m/s) | `com_local` in Root Frame (m) | `ncon` |
| ---: | :--- | ---: | ---: | ---: | ---: | :--- | ---: |
| `0.003` | `exit_and_dive` | `+90.00` | `0.0066` | `0.0210` | `0.0066` | `[-0.0283, 0.0, 0.9944]` | `0` |
| `0.503` | `exit_and_dive` | `+79.24` | `1.3282` | `1.3249` | `1.3280` | `[-0.0454, 0.0, 0.9988]` | `0` |
| `1.002` | `exit_and_dive` | `+23.56` | `2.1471` | **`2.1241`** | **`2.1481`** | `[-0.0467, 0.0, 0.9994]` | `0` |
| `1.502` | `exit_and_dive` | `-32.13` | `1.6927` | **`1.6690`** | **`1.6935`** | `[-0.0467, 0.0, 0.9993]` | `0` |
| `2.002` | `exit_and_dive` | `-57.34` | `0.2535` | `0.2512` | `0.2536` | `[-0.0471, 0.0, 0.9991]` | `0` |
| `4.503` | `vectored_pitch_up` | `-60.08` | `0.1247` | `0.1156` | `0.1244` | `[-0.0353, 0.0, 0.9964]` | `0` |
| `6.503` | `vectored_pitch_up` | `-39.52` | `0.2230` | `0.1841` | `0.2225` | `[-0.0274, 0.0, 0.9975]` | `0` |

*During rapid airborne pitchover (`t = 1.0–1.5 s`), the feet orbit the COM at `1.67–2.12 m/s`, matching rigid-body rotation about `subtree_com` (small `~0.02–0.04 m/s` difference is internal limb posture motion).*

#### Experiment D — Grounded Launch-Ledge Contact Audit

When settled on `launch_ledge` (`t = 0.6 s`, engines off):
- `ncon = 16` active contacts distributed exclusively across `harpie_exo_skid_rail_{left,right}_col` and `harpie_boot_{l,r}_col` at `z_local = -0.0005 m`.
- Total vertical support force: `1058.02 N` (vs `1108.15 N` weight during settling).
- Under a `120 N` horizontal chest push for `0.1 s`: `|Δxpos (feet)| = 0.00000 m`, `|ΔCOM| = 0.00002 m`. Foot-pinned kinematics occur **only** when ground contact impulses physically exist.

---

## 4. Independent Blender / GLB & Display-Client Transform Audit

### 4.1 Binary GLB Geometry & Hierarchy (`harpie-zipline-physics.glb`)

Direct parsing of the glTF 2.0 `JSON` and `BIN` chunks via [trace_glb_and_clients.py](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/scratch/foot_rotation_diagnostic/trace_glb_and_clients.py) confirms:

- **Coordinate transform applied at export**:
  $$T_{Z \to Y} = \begin{bmatrix} 1 & 0 & 0 \\ 0 & 0 & 1 \\ 0 & -1 & 0 \end{bmatrix}, \quad \det(T_{Z \to Y}) = +1$$
  mapping MuJoCo `(+X anterior, +Y left, +Z up)` to glTF `(+X anterior, +Y up, -Z left)` with `< 1.001 µm` kinematic pose error across all 39 verified hinge poses.
- **Root node placement**:
  - Scene root `"Attachment | harpie_free"` (node `181`, `parent = null`): world position **`[0.0, 0.0, 0.0] m`** (glTF Y-up) = **boot/skid soles**.
  - Root body `"Body | harpie_zipline_concept"` (node `180`): world position **`[0.0, 0.0, 0.0] m`** (glTF Y-up) = **boot/skid soles**.
- **Visual mesh AABB (glTF Y-up)**:
  - `min = [-0.320000, 0.000000, -1.844974] m` (`boot_skid_min_y = 0.000000 m`)
  - `max = [+0.287012, +1.850000, +1.844974] m` (`helmet_max_y = 1.850000 m`)
  - `AABB center = [-0.016494, +0.925000, 0.000000] m`
- **COM offset from GLB root origin**:
  - `r_com_local` (MuJoCo Z-up): `[-0.028263, 0.0, +0.994358] m` ($\|r_{\text{COM}}\| = 0.994760\text{ m}$)
  - `r_com_local` (glTF Y-up): `[-0.028263, +0.994358, 0.0] m`
  - **19-hinge inspection animation**: targets internal hinge nodes only (`root_node_animated = false`).

### 4.2 Display-Client Pipeline Matrix

| Client / Tool | Source File(s) | Root / Orbit Pivot Behavior | Foot-Centred Rotation Present? | Quantitative Error |
| :--- | :--- | :--- | :--- | :--- |
| **Blender / Blendstra (`harpie-zipline-physics.blend` / `.glb`)** | [build_blender.py](file:///C:/Users/steve/Documents/Github/vtx-harpie-cirque-results-20261126/blendstra-physics/build_blender.py), [finalize_glb.py](file:///C:/Users/steve/Documents/Github/vtx-harpie-cirque-results-20261126/blendstra-physics/finalize_glb.py) | Root nodes `"Attachment \| harpie_free"` & `"Body \| harpie_zipline_concept"` sit at `(0, 0, 0)` = boot soles. | **YES — when rotating root node in place** | `90°` pitch swings COM by **`1.4068 m`** |
| **Telemetry Replay driving `harpie-zipline-physics.glb`** | [simulator.py](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/src/harpie_study/simulator.py#L677-L695) | Telemetry exports `x_m, y_m, z_msl_m = subtree_com` (not `xpos`). Placing foot-rooted GLB at COM + rotating by `R_wb` pins feet to COM trajectory. | **YES — unless root position is compensated** | **`0.9948 m`** position bias (`+R_wb @ r_com_local`) + visual foot pivot |
| **Native Godot (`harpy-01-cirque-experimental`)** | [cirque_session.py](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/native/runtime/cirque_session.py), [harpy_view.gd](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/native/flight/harpy_view.gd), [harpy_rig.gd](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/native/flight/harpy_rig.gd) | `WORLD_FROM_VTX` = exact $T_{Z \to Y}$ (`det = +1`). Both `plant.py` and `harpy_rig.gd` use **COM origin** (`skids at z = -0.66 m`). | **NO** for legacy `harpy-01` rig; **YES** if swapped to foot-rooted `harpie-zipline-physics.glb` without offset | `0.000 m` for `harpy_rig.gd`; **`0.9948 m`** if swapped to `harpie-zipline-physics.glb` uncompensated |
| **Engineering Inspection Web Viewer** | [viewer.js](file:///C:/Users/steve/Documents/Github/vtx-engineering-inspection-local-20261126/.sites-checkout/dist/viewer.js#L68-L80) | Orbits `OrbitControls` camera around `Box3.getCenter(model)` (`y = 0.925 m`). Does not rotate model root node. | **NO** (camera-only AABB orbit) | `0.069 m` vertical difference between AABB center (`0.925 m`) and COM (`0.994 m`) |

---

## 5. Engineering Remediation Contract

> [!TIP]
> Do **not** alter MuJoCo's physical inertial properties (`body_mass`, `body_ipos`, `body_iquat`, `body_inertia`) — they are already physically exact. Fix the **pose-interface contract** between the physics solver and downstream rendering/display clients.

### Option 1 — Display-Client & Telemetry Pose Contract *(Recommended for Flight Simulators)*

Preserve MuJoCo's reusable foot-datum asset (`z_min = 0.000 m`), and enforce one of two equivalent runtime pose contracts:

1. **Direct solver-frame streaming (preferred for live 3D clients):**
   - Stream paired root-body frame pose `(data.body(root).xpos, data.body(root).xquat)` (plus `data.subtree_com[root]` for HUD/clearance/camera target).
   - Apply `(xpos, xquat)` to `"Attachment | harpie_free"` (converted via $T_{Z \to Y}$).
   - Point chase/orbit cameras at `subtree_com` (not `xpos`).
2. **COM-telemetry replay compensation (when driving a foot-rooted GLB from COM telemetry):**
   - Compute world root position from COM position $p_{\text{COM,world}}$, world rotation $R_{wb}$, and local COM offset $r_{\text{COM,local}}$ (`[-0.028263, 0.0, 0.994358] m` at neutral, or live `com_in_root_frame_m`):
     $$p_{\text{root,world}} = p_{\text{COM,world}} - R_{wb}\, r_{\text{COM,local}}$$
   - In glTF/Three.js/Godot Y-up space, equivalently wrap the GLB scene under a COM-pivot parent node with child local offset `child.position = -T_Z_to_Y @ r_com_local = (+0.028263, -0.994358, 0.0) m`, then apply `(p_COM_yup, q_yup)` to the parent pivot node.

### Option 2 — Standalone Inspection Asset Ergonomics *(For Blender / Blendstra Attitude Inspection)*

If engineering wants `"Attachment | harpie_free"` in Blender/Blendstra to rotate about the physical COM when manipulated directly with a viewport gizmo:
- Insert an explicit `"Pivot | subtree_com"` parent at `r_com_local` (or offset child nodes by `-r_com_local`) **and** record `"datum_convention": "subtree_com"` in glTF `asset.extras` so flight-scene consumers do not double-subtract $r_{\text{COM,local}}$.

### Option 3 — Recommended CI Regression Gates

Before merging any Harpie renderer, telemetry consumer, or GLB update, enforce:
1. **Solver zero-G COM invariance**: Under a pure `80 N·m` pitch couple for `0.5 s` (`F = 0, g = 0`), assert `icr_dist_to_subtree_com < 0.005 m` and `|Δxpos (feet)| > 0.50 m`.
2. **Renderer COM-pivot invariance**: Apply `0°` and `90°` pitch poses to the display-client transform pipeline with fixed COM; assert rendered COM world position moves `< 1e-4 m` and boot-sole world position moves `~1.407 m` relative to initial foot position (matching `xpos(t) = com - R(t) @ r_com_local`).
3. **Datum tagging**: Require every exported Harpie GLB and telemetry packet to declare its position datum (`"foot_sole_xpos"` vs `"subtree_com"`).

---

## 6. Verification & Reproducibility

### Re-run Authoritative CPU MuJoCo 3.17.0 Diagnostics (Offline, Isolated)

```powershell
$env:PYTHONPATH = "C:\Users\steve\.gemini\antigravity\worktrees\-vtx-flight-sim\mujoco_foot_rotation_diagnostic\src"
& "C:\Users\steve\Documents\Github\-vtx-flight-sim\.venv\Scripts\python.exe" -B scratch\foot_rotation_diagnostic\diagnose_mujoco_physics.py
& "C:\Users\steve\Documents\Github\-vtx-flight-sim\.venv\Scripts\python.exe" -B scratch\foot_rotation_diagnostic\trace_glb_and_clients.py
```

### Interactive 3D Physical Diagnostic in MuJoCo Studio

Launch/open the isolated MuJoCo Studio diagnostic workspace ([studio_workspace](file:///C:/Users/steve/.gemini/antigravity/worktrees/-vtx-flight-sim/mujoco_foot_rotation_diagnostic/scratch/foot_rotation_diagnostic/studio_workspace)) showing live 3D markers for **`subtree_com` (green, stationary physical pivot)**, **`xpos` feet/GLB origin (red, orbiting at `0.995 m`)**, **`xipos` (cyan)**, and the **naive foot-pivot COM ghost (orange)**:

[MuJoCo Studio](sidecar://robotics/mujoco_studio/)
