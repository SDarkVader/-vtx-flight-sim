# VTX JS–Nevaldi (R0.1) — 400 Hz MuJoCo Physics Register

**Authoritative compiled source:** `inputs/nevaldi/nevaldi_physics_register.json` (schema `nevaldi-physics-register-1`, generated `2026-12-13T16:54:45Z`), compiled under **MuJoCo 4.1.0** and **NumPy 2.5.5** from `src/vtx/nevaldi/{profiles,mjcf_builder,plant,gates,physics_register}.py`.

Every numerical figure in this document is read directly from the compiled MuJoCo `MjModel`/`MjData` structures or verified 400 Hz simulation telemetry. Provisional assumptions are explicitly tagged (`SYNTHETIC_UNVALIDATED`, `PROPOSAL_R01`, `DERIVED`, or `MEASURED`).

---

## 1. Solver options & coordinate convention

| Parameter | `nv001` (Default) | `drawing_r01` (GA Spec) | Notes / provenance |
| --- | --- | --- | --- |
| Coordinate basis | Right-handed Z-up (`+X` forward, `+Y` left/port, `+Z` up) | Same | VTX standard body frame |
| Units | SI (`m`, `kg`, `rad`, `s`, `N`) | Same | `<compiler angle="radian" coordinate="local" inertiafromgeom="true" autolimits="true"/>` |
| Datum origin | Road plane midway between front & rear axle projections `(0, 0, 0)` | Same (`s = 1,700 mm` midpoint $\to X = 1.700 - s$) | Zero scale compensation |
| Timestep `dt` / rate | `0.002500 s` (**400 Hz exact**) | `0.002500 s` (**400 Hz exact**) | VTX 400 Hz physics convention |
| Integrator | `implicitfast` | `implicitfast` | Implicitly integrates stiff suspension & joint damping while keeping mass matrix SPD |
| Contact friction cone | `elliptic` (`impratio="5"`) | `elliptic` (`impratio="5"`) | True circular/elliptic Coulomb cone without pyramidal directional bias |
| Constraint solver | `iterations="60"`, `tolerance="1e-8"` | `iterations="60"`, `tolerance="1e-8"` | Exact Newton convex contact solver |
| Gravity vector | `(0, 0, -9.80665) m/s²` | `(0, 0, -9.81000) m/s²` | Preserves each R0.1 draft's stated `g` |
| MJCF `<option density/viscosity>` | `density="0"`, `viscosity="0"` | `density="0"`, `viscosity="0"` | Prevents MuJoCo's built-in box-fluid drag from double-counting explicit `CdA` drag or leaking zero-mass visual geoms into dynamics (see [Baseline Audit BUG-02](VERIFICATION_REPORT.md#1-baseline-reference-audit--root-cause-remediation)) |
| Explicit aerodynamic air properties | $\rho = 1.225\text{ kg/m}^3$, $\mu = 1.8 \times 10^{-5}\text{ Pa}\cdot\text{s}$ | Same | Applied explicitly at compiled composite CG via `mj_applyFT` |

---

## 2. Composite mass, derived 3D CG & full 3×3 inertia tensor (`MEASURED` from compiled MJCF)

All inertias are computed strictly by MuJoCo from mass-bearing physical geometry (`inertiafromgeom="true"`), then assembled about the composite centre of mass via the parallel-axis theorem in the chassis body frame. Zero-mass visual geoms and zero-mass hull colliders contribute **0.0 kg** and **0.0 kg·m²**. All four configurations are strictly symmetric positive definite (`inertia_positive_definite = True`).

### 2.1 Summary across both R0.1 profiles (occupied & unoccupied)

| Quantity (chassis body frame) | `nv001` Occupied | `nv001` Unoccupied | `drawing_r01` Occupied | `drawing_r01` Unoccupied |
| --- | ---: | ---: | ---: | ---: |
| Total mass `m` (kg) | **300.000** | **215.000** | **320.000** | **235.000** |
| Static weight `W = m·g` (N) | 2,941.995 | 2,108.430 | 3,139.200 | 2,305.350 |
| Derived CG `X` (m) | **−0.04002** | −0.01498 | **−0.06977** | −0.01620 |
| Derived CG `Y` (m) | **0.00000** | 0.00000 | **0.00000** | 0.00000 |
| Derived CG `Z` (m) | **0.57080** | 0.45581 | **0.58064** | 0.48223 |
| Spec assumed loaded CG `(X, Y, Z)` (m) | `(0.000, 0.000, 0.720)` | n/a | `(-0.070, 0.000, 0.580)` | n/a |
| CG delta vs spec `(ΔX, ΔY, ΔZ)` (m) | `(-0.04002, 0.000, -0.14920)` | n/a | `(+0.00023, 0.000, +0.00064)` | n/a |
| Roll inertia $I_{xx}$ (kg·m²) | **24.0837** | 9.8842 | **23.8074** | 11.1059 |
| Pitch inertia $I_{yy}$ (kg·m²) | **181.4236** | 161.7729 | **172.9056** | 152.0194 |
| Yaw inertia $I_{zz}$ (kg·m²) | **168.6680** | 160.8706 | **162.4678** | 152.0249 |
| Product of inertia $I_{xz}$ (kg·m²) | **−5.0528** | −4.4701 | **−4.1861** | −5.9899 |
| Products $I_{xy}, I_{yz}$ (kg·m²) | `0.0000` | `0.0000` | `0.0000` | `0.0000` |
| Inertia eigenvalues $(\lambda_1, \lambda_2, \lambda_3)$ (kg·m²) | `(23.9076, 168.8440, 181.4236)` | `(9.7520, 161.0028, 161.7729)` | `(23.6812, 162.5941, 172.9056)` | `(10.8518, 152.0194, 152.2791)` |
| Positive definite? | **Yes** | **Yes** | **Yes** | **Yes** |
| Analytic static lean clearance (deg) | **66.04°** (`col_hull_belly`) | 66.04° | **57.26°** (`col_hull_belly`) | 57.26° |
| Kinematic roll-contact clearance (deg) | **65.5°** (`col_hull_belly`) | 65.5° | **52.0°** (`col_hull_belly`) | 52.0° |

> **Honesty note on `nv001` CG height:** The NV-001 JSON draft assumed loaded CG at `(0.000, 0.000, 0.720) m`, whereas packaging the 44 kg battery low in the belly (`z = 0.36 m`), four lift pods at `z = 0.38 m`, and 85 kg tucked rider yields a compiled composite CG at **`(-0.040, 0.000, 0.571) m`** — `149.2 mm` lower and `40.0 mm` further aft. On `drawing_r01`, derived loaded CG `(-0.0698, 0.000, 0.5806) m` matches the GA target `(-0.070, 0.000, 0.580) m` to within **0.64 mm**! Both hover controllers mix thrust about the **actual compiled CG**, not the assumed spec value.

### 2.2 Full 3×3 composite inertia matrices (chassis body frame, kg·m²)

- **`nv001` Occupied (300.0 kg):**
  $$I_{\text{nv001,occ}} = \begin{bmatrix} 24.0837 & 0.0000 & -5.0528 \\ 0.0000 & 181.4236 & 0.0000 \\ -5.0528 & 0.0000 & 168.6680 \end{bmatrix}$$
- **`nv001` Unoccupied (215.0 kg):**
  $$I_{\text{nv001,unocc}} = \begin{bmatrix} 9.8842 & 0.0000 & -4.4701 \\ 0.0000 & 161.7729 & 0.0000 \\ -4.4701 & 0.0000 & 160.8706 \end{bmatrix}$$
- **`drawing_r01` Occupied (320.0 kg):**
  $$I_{\text{r01,occ}} = \begin{bmatrix} 23.8074 & 0.0000 & -4.1861 \\ 0.0000 & 172.9056 & 0.0000 \\ -4.1861 & 0.0000 & 162.4678 \end{bmatrix}$$
- **`drawing_r01` Unoccupied (235.0 kg):**
  $$I_{\text{r01,unocc}} = \begin{bmatrix} 11.1059 & 0.0000 & -5.9899 \\ 0.0000 & 152.0194 & 0.0000 \\ -5.9899 & 0.0000 & 152.0249 \end{bmatrix}$$

---

## 3. Complete MuJoCo body & mass-bearing geometry register

### 3.1 Rigid body tree (6 physical bodies beneath `world`)

| ID | Body | Parent | `nv001` parent offset / world pos (m) | `nv001` mass (kg) & principal $I$ (kg·m²) | `drawing_r01` parent offset / world pos (m) | `drawing_r01` mass (kg) & principal $I$ (kg·m²) |
| ---: | --- | --- | --- | --- | --- | --- |
| 1 | `chassis` | `world` | `(0, 0, 0)` / `(0, 0, 0)` | Occ **232.000** (`I = [88.601, 78.845, 19.512]`, `ipos = [-0.0687, 0, 0.5966]`)<br>Unocc **147.000** (`I = [71.303, 69.877, 5.983]`, `ipos = [-0.0487, 0, 0.4434]`) | `(0, 0, 0)` / `(0, 0, 0)` | Occ **245.675** (`I = [65.564, 58.281, 19.168]`, `ipos = [-0.1092, 0, 0.6046]`)<br>Unocc **160.675** (`I = [48.851, 46.248, 7.025]`, `ipos = [-0.0517, 0, 0.4733]`) |
| 2 | `front_steer` | `chassis` | `(1.0049, 0, 0.7800)` / `(1.0049, 0, 0.7800)` | **12.000** (`I = [0.5240, 0.1040, 0.5768]`, `ipos = [-0.08, 0, 0.04]`) | `(1.0399, 0, 0.7800)` / `(1.0399, 0, 0.7800)` | **13.116** (`I = [0.4983, 0.1137, 0.5561]`, `ipos = [-0.08, 0, 0.04]`) |
| 3 | `front_fork_lower` | `front_steer` | `(0.2051, 0, -0.4000)` / `(1.2100, 0, 0.3800)` | **7.000** (`I = [0.0915, 0.0541, 0.0541]`, `ipos = [0, 0, 0.08]`) | `(0.2001, 0, -0.3600)` / `(1.2400, 0, 0.4200)` | **7.651** (`I = [0.1000, 0.0592, 0.0592]`, `ipos = [0, 0, 0.08]`) |
| 4 | `front_wheel` | `front_fork_lower` | `(0, 0, 0)` / `(1.2100, 0, 0.3800)` | **17.000** (`I = [0.5321, 0.9819, 0.5321]`, `ipos = [0, 0, 0]`) | `(0, 0, 0)` / `(1.2400, 0, 0.4200)` | **18.581** (`I = [0.6856, 1.3111, 0.6856]`, `ipos = [0, 0, 0]`) |
| 5 | `rear_swingarm` | `chassis` | `(-1.2100, 0, 0.4100)` / `(-1.2100, 0, 0.4100)` | **9.000** (`I = [0.1080, 0.2808, 0.3672]`, `ipos = [0.28, 0, 0.02]`) | `(-1.2400, 0, 0.4200)` / `(-1.2400, 0, 0.4200)` | **9.837** (`I = [0.1180, 0.3069, 0.4014]`, `ipos = [0.28, 0, 0.02]`) |
| 6 | `rear_wheel` | `rear_swingarm` | `(0, 0, 0)` / `(-1.2100, 0, 0.4100)` | **23.000** (`I = [0.8768, 1.5465, 0.8768]`, `ipos = [0, 0, 0]`) | `(0, 0, 0)` / `(-1.2400, 0, 0.4200)` | **25.140** (`I = [0.9719, 1.7739, 0.9719]`, `ipos = [0, 0, 0]`) |

### 3.2 Mass-bearing geometry breakdown (19 geoms occupied / 12 unoccupied)

| Geom name | Body | Shape | `nv001` size (m) & pos (m) | `nv001` mass (kg) | `drawing_r01` size (m) & pos (m) | `drawing_r01` mass (kg) | Status |
| --- | --- | --- | --- | ---: | --- | ---: | --- |
| `mass_monocoque` | `chassis` | box | `[0.98, 0.16, 0.16]` @ `[0.08, 0, 0.62]` | 37.000 | `[0.98, 0.16, 0.16]` @ `[0.08, 0, 0.62]` | 40.443 | `SYNTHETIC_UNVALIDATED` |
| `mass_battery_pack` | `chassis` | box | `[0.58, 0.13, 0.11]` @ `[0.06, 0, 0.36]` | 44.000 | `[0.58, 0.13, 0.11]` @ `[0.06, 0, 0.36]` | 48.093 | `SYNTHETIC_UNVALIDATED` |
| `mass_rear_drivetrain` | `chassis` | box | `[0.26, 0.14, 0.12]` @ `[-0.56, 0, 0.44]` | 22.000 | `[0.26, 0.14, 0.12]` @ `[-0.56, 0, 0.44]` | 24.047 | `SYNTHETIC_UNVALIDATED` |
| `mass_lift_fl` | `chassis` | cylinder | `[0.15, 0.055]` @ `[0.98, +0.25, 0.38]` | 11.000 | `[0.15, 0.055]` @ `[0.58, +0.28, 0.48]` | 12.023 | `SYNTHETIC_UNVALIDATED` |
| `mass_lift_fr` | `chassis` | cylinder | `[0.15, 0.055]` @ `[0.98, -0.25, 0.38]` | 11.000 | `[0.15, 0.055]` @ `[0.58, -0.28, 0.48]` | 12.023 | `SYNTHETIC_UNVALIDATED` |
| `mass_lift_rl` | `chassis` | cylinder | `[0.15, 0.055]` @ `[-1.00, +0.25, 0.38]` | 11.000 | `[0.15, 0.055]` @ `[-0.62, +0.28, 0.48]` | 12.023 | `SYNTHETIC_UNVALIDATED` |
| `mass_lift_rr` | `chassis` | cylinder | `[0.15, 0.055]` @ `[-1.00, -0.25, 0.38]` | 11.000 | `[0.15, 0.055]` @ `[-0.62, -0.28, 0.48]` | 12.023 | `SYNTHETIC_UNVALIDATED` |
| `mass_front_steer` | `front_steer` | box | `[0.14, 0.353, 0.08]` @ `[-0.08, 0, 0.04]` | 12.000 | `[0.14, 0.328, 0.08]` @ `[-0.08, 0, 0.04]` | 13.116 | `SYNTHETIC_UNVALIDATED` |
| `mass_front_fork_lower` | `front_fork_lower` | box | `[0.06, 0.14, 0.14]` @ `[0, 0, 0.08]` | 7.000 | `[0.06, 0.14, 0.14]` @ `[0, 0, 0.08]` | 7.651 | `SYNTHETIC_UNVALIDATED` |
| `col_front_tyre` | `front_wheel` | ellipsoid | `[0.38, 0.11, 0.38]` @ `[0, 0, 0]` | 17.000 | `[0.42, 0.09, 0.42]` @ `[0, 0, 0]` | 18.581 | `PROPOSAL_R01` |
| `mass_rear_swingarm` | `rear_swingarm` | box | `[0.30, 0.18, 0.06]` @ `[0.28, 0, 0.02]` | 9.000 | `[0.30, 0.18, 0.06]` @ `[0.28, 0, 0.02]` | 9.837 | `SYNTHETIC_UNVALIDATED` |
| `col_rear_tyre` | `rear_wheel` | ellipsoid | `[0.41, 0.15, 0.41]` @ `[0, 0, 0]` | 23.000 | `[0.42, 0.13, 0.42]` @ `[0, 0, 0]` | 25.140 | `PROPOSAL_R01` |
| **Unoccupied subtotal** | | | | **215.000** | | **235.000** | Exact budget match |
| `mass_rider_pelvis` | `chassis` | capsule | `[0.135, 0.1044]` @ `[-0.34, 0, 0.77]` | 26.000 | `[0.135, 0.1044]` @ `[-0.46, 0, 0.76]` | 26.000 | `PROPOSAL_R01` |
| `mass_rider_torso` | `chassis` | capsule | `[0.145, 0.2470]` @ `[-0.05, 0, 0.95]` | 34.000 | `[0.145, 0.2470]` @ `[-0.17, 0, 0.94]` | 34.000 | `PROPOSAL_R01` |
| `mass_rider_helmet` | `chassis` | sphere | `[0.115]` @ `[0.30, 0, 1.18]` | 7.000 | `[0.115]` @ `[0.18, 0, 1.17]` | 7.000 | `PROPOSAL_R01` |
| `mass_rider_leg_{l,r}` | `chassis` | capsule ×2 | `[0.068, 0.1815]` @ `[-0.23, ±0.185, 0.58]` | 6.000 × 2 | `[0.068, 0.1815]` @ `[-0.35, ±0.185, 0.57]` | 6.000 × 2 | `PROPOSAL_R01` |
| `mass_rider_arm_{l,r}` | `chassis` | capsule ×2 | `[0.048, 0.3458]` @ `[0.4025, ±0.2665, 0.95]` | 3.000 × 2 | `[0.048, 0.4136]` @ `[0.360, ±0.254, 0.955]` | 3.000 × 2 | `PROPOSAL_R01` |
| **Occupied total** | | | | **300.000** | | **320.000** | Exact budget match |

---

## 4. Collision geometry & contact mechanics

### 4.1 Collider geoms (`contype="1" conaffinity="1"`)

| Geom | Body | Shape | `nv001` size / pos (m) | `drawing_r01` size / pos (m) | `condim` | `friction` `[slide, spin, roll]` | `solref` / `solimp` |
| --- | --- | --- | --- | --- | ---: | --- | --- |
| `ground` | `world` | plane | `[2500, 2500, 0.1]` @ `[0, 0, 0]` | Same | 4 | `[1.15, 0.015, 0.005]` | `[0.008, 0.90]` / `[0.92, 0.97, 0.001, 0.5, 2.0]` |
| `col_front_tyre` | `front_wheel` | ellipsoid | `[0.38, 0.11, 0.38]` @ `[0, 0, 0]` | `[0.42, 0.09, 0.42]` @ `[0, 0, 0]` | 4 | `[1.20, 0.018, 0.006]` | `[0.008, 0.85]` / `[0.92, 0.97, 0.001, 0.5, 2.0]` |
| `col_rear_tyre` | `rear_wheel` | ellipsoid | `[0.41, 0.15, 0.41]` @ `[0, 0, 0]` | `[0.42, 0.13, 0.42]` @ `[0, 0, 0]` | 4 | `[1.20, 0.018, 0.006]` | `[0.008, 0.85]` / `[0.92, 0.97, 0.001, 0.5, 2.0]` |
| `col_hull_belly` | `chassis` | box (`group=3`, `m=0`) | `[0.68, 0.135, 0.10]` @ `[0, 0, 0.28]` | `[0.68, 0.135, 0.10]` @ `[0, 0, 0.24]` | 3 | `[0.45, 0.010, 0.005]` | `[0.010, 1.00]` / `[0.90, 0.95, 0.001, 0.5, 2.0]` |
| `col_hull_upper` | `chassis` | box (`group=3`, `m=0`) | `[0.72, 0.24, 0.16]` @ `[0, 0, 0.68]` | `[0.72, 0.24, 0.16]` @ `[0, 0, 0.68]` | 3 | `[0.45, 0.010, 0.005]` | `[0.010, 1.00]` / `[0.90, 0.95, 0.001, 0.5, 2.0]` |
| `col_hull_nose` | `chassis` | capsule (`group=3`, `m=0`) | `[0.038, 0.4292]` @ `[1.265, 0, 0.800]` | `[0.028, 0.4101]` @ `[1.250, 0, 0.880]` | 3 | `[0.45, 0.010, 0.005]` | `[0.010, 1.00]` / `[0.90, 0.95, 0.001, 0.5, 2.0]` |
| `col_hull_tail` | `chassis` | capsule (`group=3`, `m=0`) | `[0.032, 0.4050]` @ `[-1.225, 0, 0.862]` | `[0.032, 0.4200]` @ `[-1.240, 0, 0.882]` | 3 | `[0.45, 0.010, 0.005]` | `[0.010, 1.00]` / `[0.90, 0.95, 0.001, 0.5, 2.0]` |

**Explicit internal `<contact><exclude>` pairs** (belt-and-suspenders on top of physically verified 0-self-collision wheel-arch clearance at static & full ±lock steer):
`(chassis, front_wheel)`, `(chassis, rear_wheel)`, `(chassis, front_fork_lower)`, `(chassis, rear_swingarm)`, `(front_steer, front_wheel)`. Hull-to-ground contact remains 100% live (`contype="1" conaffinity="1"`).

---

## 5. Joint, actuator, sensor & site registers

### 5.1 Kinematic joints (6 joints, 11 DOFs total: 6 free + 5 internal)

| Joint | Body | Type | Axis (body frame) | Range | Stiffness $k$ | Damping $c$ | `springref` (`nv001` / `drawing_r01`, occ) | Armature |
| --- | --- | --- | --- | --- | ---: | ---: | ---: | ---: |
| `root_free` | `chassis` | `free` | 6-DOF unlocked | Unlimited | 0 | 0 | n/a | 0 |
| `j_steer` | `front_steer` | `hinge` | `[-0.374607, 0, +0.927184]` (22° rake) | `±0.488692 rad` (`±28°`) / `±0.418879 rad` (`±24°`) | 0 | `6.0 N·m·s/rad` | `0.0` | `0.04 kg·m²` |
| `j_susp_front` | `front_fork_lower` | `slide` | `[-0.374607, 0, +0.927184]` (22° rake) | `[-0.055, +0.095] m` | `34,000 N/m` | `2,400 N·s/m` | `-0.03237 m` / `-0.03338 m` | 0 |
| `j_front_wheel` | `front_wheel` | `hinge` | `[0, 1, 0]` | Unlimited | 0 | `0.005 N·m·s/rad` | `0.0` | `0.06 kg·m²` |
| `j_susp_rear` | `rear_swingarm` | `slide` | `[0, 0, 1]` | `[-0.055, +0.095] m` | `38,000 N/m` | `2,600 N·s/m` | `-0.03173 m` / `-0.03460 m` | 0 |
| `j_rear_wheel` | `rear_wheel` | `hinge` | `[0, 1, 0]` | Unlimited | 0 | `0.005 N·m·s/rad` | `0.0` | `0.08 kg·m²` |

*(In unoccupied configurations, `springref` is automatically recalculated from the unoccupied static axle loads so static sag remains `0.0 mm`.)*

### 5.2 Actuators (10 native MuJoCo actuators)

| ID | Actuator | Target (`trntype`) | Gear | Dynamics (`dyntype`, $\tau$) | `ctrlrange` (`nv001` / `drawing_r01`) | `forcerange` / `actrange` | Gain / bias |
| ---: | --- | --- | --- | --- | --- | --- | --- |
| 0 | `act_steer` | `j_steer` (joint) | `[1,0,0,0,0,0]` | `none` | `±0.48869` / `±0.41888 rad` | `forcerange = ±380 N·m` | `kp = 1800`, `kv = 110` |
| 1 | `act_rear_drive` | `j_rear_wheel` (joint) | `[1,0,0,0,0,0]` | `none` | `[-550, +980]` / `[-600, +1080] N·m` | Power-capped at `260` / `280 kW` in controller | Direct torque (`gain=1`) |
| 2 | `act_front_brake` | `j_front_wheel` (joint) | `[1,0,0,0,0,0]` | `none` | `±900` / `±960 N·m` | Brake-only opposing $\omega_f$ | Direct torque (`gain=1`) |
| 3 | `act_balance_roll` | `cg_ref_site` (site) | `[0,0,0,1,0,0]` | `none` | `±450 N·m` | Zeroed strictly at $|v| \ge 6.0\text{ m/s}$ | Direct roll torque |
| 4–7 | `act_lift_{fl,fr,rl,rr}` | `lift_{fl,fr,rl,rr}` (site) | `[0,0,1,0,0,0]` | `filterexact`, $\tau = 0.06\text{ s}$ | `[0, 1000]` / `[0, 1050] N` | `actrange` matches `ctrlrange` | Direct +Z force |
| 8 | `act_hover_surge` | `hover_thrust_site` (site) | `[1,0,0,0,0,0]` | `filterexact`, $\tau = 0.08\text{ s}$ | `[-1200, +1800] N` | `actrange = [-1200, 1800] N` (0 in ROAD) | Direct +X force |
| 9 | `act_hover_yaw` | `hover_thrust_site` (site) | `[0,0,0,0,0,1]` | `filterexact`, $\tau = 0.06\text{ s}$ | `[-350, +350] N·m` | `actrange = [-350, 350] N·m` (0 in ROAD) | Direct +Z yaw torque |

### 5.3 Sites (11) & sensors (15)

| Site | `nv001` body pos (m) | `drawing_r01` body pos (m) | Direction / function | Attached MuJoCo sensors |
| --- | --- | --- | --- | --- |
| `imu_site` | `(0.00, 0.00, 0.64)` | `(0.00, 0.00, 0.63)` | `+Z` up; chassis IMU | `sens_pos` (3), `sens_quat` (4), `sens_linvel` (3), `sens_angvel` (3), `sens_accel` (3), `sens_gyro` (3) |
| `cg_ref_site` | `(0.00, 0.00, 0.72)` | `(-0.07, 0.00, 0.58)` | `+Z` up; low-speed balance torque site | — |
| `hover_thrust_site` | `(0.00, 0.00, 0.52)` | `(0.00, 0.00, 0.52)` | `+Z` up; hover surge & yaw site | — |
| `lift_{fl,fr}` | `(+0.98, ±0.25, 0.25)` | `(+0.58, ±0.28, 0.48)` | `+Z` up; front lift thrust sites | — |
| `lift_{rl,rr}` | `(-1.00, ±0.25, 0.25)` | `(-0.62, ±0.28, 0.48)` | `+Z` up; rear lift thrust sites | — |
| `rf_{fl,fr}` | `(+0.98, ±0.25, 0.26)` | `(+0.58, ±0.28, 0.34)` | `[0, 0, -1]` down; front rangefinders | `sens_rf_fl`, `sens_rf_fr` (`cutoff = 6.0 m`) |
| `rf_{rl,rr}` | `(-1.00, ±0.25, 0.26)` | `(-0.62, ±0.28, 0.34)` | `[0, 0, -1]` down; rear rangefinders | `sens_rf_rl`, `sens_rf_rr` (`cutoff = 6.0 m`) |
| Joint sensors | `j_steer`, `j_susp_front`, `j_susp_rear`, `j_front_wheel`, `j_rear_wheel` | Same | Exact 400 Hz encoders | `sens_steer_pos`, `sens_susp_f`, `sens_susp_r`, `sens_wheel_f_vel`, `sens_wheel_r_vel` |

---

## 6. External aerodynamic drag & rolling resistance equations

At every 400 Hz step, `NevaldiEnvironment.apply_external_aero_and_rolling_resistance()` zeroes `qfrc_applied` and injects two strictly physical external loads (zero pose resets or fictional forces):

1. **Directional aerodynamic drag + crosswind wrench** applied at the compiled composite CG $\mathbf{r}_{\text{CG}}$ via `mujoco.mj_applyFT`:
   $$\mathbf{v}_{\text{air,body}} = R_{\text{ch}}^{T}(\mathbf{v}_{\text{world}} - \mathbf{v}_{\text{wind,world}}), \qquad F_{\text{drag},k} = -\frac{1}{2}\rho\, (C_d A)_k \, |v_{\text{air},k}|\, v_{\text{air},k}$$
   with $\rho = 1.225\text{ kg/m}^3$, $(C_d A)_x = 0.35\text{ m}^2$ (`nv001`) / $0.30\text{ m}^2$ (`drawing_r01`), $(C_d A)_y = 2.4\,(C_d A)_x$, and $(C_d A)_z = 1.8\,(C_d A)_x$.
2. **Contact-gated rolling resistance** applied to wheel DOFs *only* while normal load $F_{n,i} > 1.0\text{ N}$:
   $$\tau_{rr,i} = -C_{rr}\, F_{n,i}\, R_i\, \tanh\!\left(\frac{\omega_i}{0.5}\right), \qquad C_{rr} = 0.015$$

---

## 7. Dual-mode 400 Hz controller state machine & gains

### 7.1 State machine transitions

```mermaid
stateDiagram-v2
    [*] --> ROAD
    ROAD --> TRANSITION_TO_HOVER : request_hover = true
    TRANSITION_TO_HOVER --> HOVER : hover_blend >= 1.0 (0.85 s ramp) and tyre_gap > 0.08 m
    HOVER --> TRANSITION_TO_ROAD : request_hover = false
    TRANSITION_TO_HOVER --> TRANSITION_TO_ROAD : request_hover = false
    TRANSITION_TO_ROAD --> ROAD : Fn_f > 150 N and Fn_r > 150 N and hover_blend -> 0 (0.65 s ramp)
    HOVER --> SAFE_DESCENT : all 4 rangefinders lose surface
    TRANSITION_TO_HOVER --> SAFE_DESCENT : all 4 rangefinders lose surface
```

### 7.2 Control laws & gain register

- **Road steering & counter-steer lean stabilization:**
  - Steady lean reference: $\phi_{\text{ref}} = \operatorname{clamp}(\arctan(-v_{\text{fwd}}\dot{\psi}_{\text{cmd}}/g), \pm\min(\phi_{\text{target}}-2^\circ, 36^\circ))$.
  - Speed-scheduled lock limit: $\delta_{\max}(v) = \max(4^\circ,\ \delta_{\text{lock}} / (1 + 0.045|v|))$.
  - Counter-steer regulator ($|v| \ge 1.8\text{ m/s}$): $\delta_{\text{cmd}} = \delta_{\text{ff}} - 1.45\,s_v\,(\phi - \phi_{\text{ref}}) - 0.38\,s_v\,p$, with $s_v = 1/\max(|v|/8, 0.65)$.
- **Bounded low-speed balance assist:** `kp = 950 N·m/rad`, `kd = 210 N·m·s/rad`, clamped to `±450 N·m`, full authority for $|v| \le 2.5\text{ m/s}$, linear fade to **strictly `0.0 N·m` at $|v| \ge 6.0\text{ m/s}$**.
- **Road traction & braking:**
  - Speed PI (`kp = 260 N/(m/s)`, `ki = 35 N/m`) + aero/`Crr` feedforward, torque hyperbola $|\tau| \le P_{\max}/\max(|\omega_r|, 1)$, traction-control slip ceiling `12%`, drivetrain bus efficiency `η = 0.90`.
  - Braking: 65/35 F/R distribution targeting `0.82 g` at full brake, ABS torque cut to `25%` if wheel rim speed drops `>14%` below ground speed.
  - Airborne / transition: drive propulsion inhibited off ground; `TRANSITION_TO_ROAD` actively spin-matches front & rear wheels to ground speed before touchdown (`zero slip spike`).
- **Hover altitude, attitude & CG-calibrated 4-station thrust allocation:**
  - Altitude PID: `kp_z = 2,600 N/m`, `ki_z = 950 N/(m·s)`, `kd_z = 1,350 N·s/m` + weight feedforward $mg / (\cos\phi\cos\theta)$.
  - Attitude PD: roll `kp = 780`, `kd = 260`; pitch `kp = 1,650`, `kd = 480`.
  - Hover surge/yaw: `kp_surge = 220 N/(m/s)` + aero feedforward (`60 m/s` cap); `kd_yaw = 260 N·m·s/rad`.
  - **Moore–Penrose allocation pseudoinverse $B^+$** mapping $[F_z, \tau_{\text{roll}}, \tau_{\text{pitch}}]^T \to [T_{\text{FL}}, T_{\text{FR}}, T_{\text{RL}}, T_{\text{RR}}]^T$ about compiled loaded CG:
    - `nv001` (`cg_x = -0.04002 m`): rows `[0.242419, ±1.000000, -0.252525]` (front), `[0.257581, ±1.000000, +0.252525]` (rear).
    - `drawing_r01` (`cg_x = -0.06977 m`): rows `[0.229262, ±0.892857, -0.416667]` (front), `[0.270738, ±0.892857, +0.416667]` (rear).

---

## 8. Analytic momentum-theory hover power, battery C-rate & road benchmarks (`DERIVED`)

### 8.1 Hover trim, momentum-theory power & Cheeseman–Bennett ground effect (occupied)

| Quantity | `nv001` (300 kg) | `drawing_r01` (320 kg) | Provenance |
| --- | ---: | ---: | --- |
| Static axle loads F / R (N) & split (%) | 1,422.3 / 1,519.7 N (48.35% / 51.65%) | 1,481.3 / 1,657.9 N (47.19% / 52.81%) | `DERIVED` (compiled CG) |
| Hover station trim `FL=FR` / `RL=RR` (N) | **713.20** / **757.80 N** | **719.70** / **849.90 N** | `DERIVED` (compiled CG) |
| Limiting rear station thrust margin (N) | +242.20 N (vs 1,000 N) | +200.10 N (vs 1,050 N) | `DERIVED` |
| Thrust-to-weight ratio `T/W` (spec / actuator sum) | 1.3500 / 1.3596 | 1.3379 / 1.3379 | `DERIVED` |
| Total lift disk area (4 × Ø0.300 m) | `0.282743 m²` | `0.282743 m²` | `DERIVED` |
| Disk loading `W / A_total` | **10,405.18 Pa** | **11,102.65 Pa** | `DERIVED` |
| Ideal OGE hover power (derived CG trim) | **191.793 kW** | **211.870 kW** | `DERIVED` ($\sum T_i^{3/2}/\sqrt{2\rho A_i}$) |
| **65%-efficiency hover bus power** | **295.067 kW** | **325.953 kW** | `SYNTHETIC_UNVALIDATED` ($\eta = 0.65$) |
| Ideal / 65%-bus peak lift power (actuator ceiling) | 303.956 / 467.625 kW | 327.035 / 503.131 kW | `DERIVED` / `SYNTHETIC_UNVALIDATED` |
| Unoccupied ideal / 65%-bus hover power (215 / 235 kg) | 116.322 / 178.958 kW | 132.994 / 204.606 kW | `DERIVED` |
| Cheeseman–Bennett IGE power reduction (disk / belly exit) | **0.391%** (`z/D=2.0`) / **0.501%** | **0.231%** (`z/D=2.6`) / **0.726%** | `DERIVED` (<1% relief; fountain flow `UNKNOWN`) |

### 8.2 Honest battery C-rate & continuous hover endurance audit (`UNVALIDATED_HIGH_CRATE_REGIME`)

| Assumed pack specific energy (Wh/kg) | `nv001` (44.0 kg pack): Energy / 85% DoD | `nv001` Hover / Peak C-rate & Endurance | `drawing_r01` (48.093 kg pack): Energy / 85% DoD | `drawing_r01` Hover / Peak C-rate & Endurance |
| ---: | ---: | --- | ---: | --- |
| 200 Wh/kg | 8.80 / 7.48 kWh | **33.53 C** / 52.58 C — **1.52 min** | 9.62 / 8.18 kWh | **33.89 C** / 52.31 C — **1.50 min** |
| 250 Wh/kg | 11.00 / 9.35 kWh | **26.82 C** / 42.06 C — **1.90 min** | 12.02 / 10.22 kWh | **27.11 C** / 41.85 C — **1.88 min** |
| 300 Wh/kg | 13.20 / 11.22 kWh | **22.35 C** / 35.05 C — **2.28 min** | 14.43 / 12.26 kWh | **22.59 C** / 34.87 C — **2.26 min** |
| 350 Wh/kg | 15.40 / 13.09 kWh | **19.16 C** / 30.04 C — **2.66 min** | 16.83 / 14.31 kWh | **19.36 C** / 29.89 C — **2.63 min** |

> **Flag (`UNVALIDATED_HIGH_CRATE_REGIME`):** Required continuous pack specific power is **6.706 kW/kg** (`nv001`) / **6.778 kW/kg** (`drawing_r01`) and **10.515 / 10.462 kW/kg** at peak lift — exceeding typical commercial high-energy Li-ion cells (3–5 C) and even ultra-high-power 21700 eVTOL cells (Molicel P50B: 12 C / 3.09 kW/kg at cell level). Continuous hover in R0.1 is therefore physically restricted to **short-burst transitions** unless disk area, thermal management, or hybrid powerplant architecture is revised.

### 8.3 Road speed, braking & kinematic turning benchmarks (occupied)

| Benchmark | `nv001` (300 kg, `CdA=0.35`, `R=0.38/0.41 m`) | `drawing_r01` (320 kg, `CdA=0.30`, `R=0.42/0.42 m`) |
| --- | --- | --- |
| Kinematic turning radius (planar / rake-projected) | `4.551 m` / `4.909 m` (at `±28°`, `22°` rake) | `5.570 m` / `6.008 m` (at `±24°`, `22°` rake) |
| **80 m/s gate:** F/R tyre RPM, KE, ideal 0.8g stop, steady wheel power | `2,010 / 1,863 rpm`, `0.960 MJ`, `407.89 m` (<550 m), **`113.29 kW`** (`109.76` aero + `3.53` RR) | `1,819 / 1,819 rpm`, `1.024 MJ`, `407.75 m` (<550 m), **`97.85 kW`** (`94.08` aero + `3.77` RR) |
| **100 m/s runway:** F/R tyre RPM, KE, ideal 0.8g stop, steady wheel power | `2,513 / 2,329 rpm`, `1.500 MJ`, `637.32 m` (>550 m Apron!), **`218.79 kW`** | `2,274 / 2,274 rpm`, `1.600 MJ`, `637.10 m` (>550 m Apron!), **`188.46 kW`** |

---

## 9. Verified 400 Hz acceptance gate results (G01–G05)

![NV-001 400 Hz MuJoCo telemetry for G04 road acceleration/braking and G05 hover/gust/cruise/touchdown](images/telemetry_g04_g05_nv001.png)

![NV-001 vs Drawing R0.1 profile comparison, C-rate audit, and baseline vs corrected gate matrix](images/telemetry_profile_comparison.png)

| Gate | Requirement | `nv001` Verified (`400 Hz`) | `drawing_r01` Verified (`400 Hz`) | Status |
| --- | --- | --- | --- | --- |
| **G01** | WB `≤5 mm`, Mass `≤0.5 kg`, Lean `≥38.66° / 35.0°`, PD inertia | WB `2.4200 m` (`0.00 mm`), `300.00 kg`, CG `(-0.040, 0, 0.571) m`, lean `66.0°` analytic / `65.5°` kin | WB `2.4800 m` (`0.00 mm`), `320.00 kg`, CG `(-0.070, 0, 0.581) m`, lean `57.3°` analytic / `52.0°` kin | **PASS** |
| **G02** | Static settle 3.0 s: `Fn` err `≤2%`, roll `<2°`, drift `<0.15 m`, 0 hull hits | `Fn = 2942.0/2942.0 N` (`0.00%`), F/R `48.35/51.65%`, roll `0.00°`, sag `0.0/0.0 mm`, drift `0.00003 m`, 0 hits | `Fn = 3139.2/3139.2 N` (`0.00%`), F/R `47.19/52.81%`, roll `0.00°`, sag `0.0/0.0 mm`, drift `0.00002 m`, 0 hits | **PASS** |
| **G03** | Cornering `R=35 m @ 15 m/s`: `|lean − 33.2°| < 6°`, balance assist `= 0 N·m`, 0 hits | Steady lean `30.61°` (peak `30.71°`), steer `+2.94°`, speed `14.93 m/s`, balance `0.0 N·m`, 0 hits | Steady lean `30.28°` (peak `30.37°`), steer `+2.97°`, speed `14.97 m/s`, balance `0.0 N·m`, 0 hits | **PASS** |
| **G04** | Straight accel to 80 m/s gate (`<850 m`) + stop (`≤550 m`), 0 hits | Peak `79.50 m/s` (`1,852 rpm`), accel `639.9 m` (`14.13 s`), stop `324.6 m` (`0.926 g`), peak `188.36 kW`, slip `0.0078`, 0 hits | Peak `79.51 m/s` (`1,808 rpm`), accel `580.0 m` (`13.14 s`), stop `337.6 m` (`0.902 g`), peak `198.55 kW`, slip `0.0026`, 0 hits | **PASS** |
| **G05** | Hover hold (`20/30 s` + `6 m/s` gust): RMS `≤50 mm`, 0 contacts, sat `<5%`, cruise & rolling TD `<3.5 g` | RMS **`5.12 mm`**, 0 contacts, `0.0%` sat, ideal/bus `191.81 / 295.10 kW`, cruise `15.49 m/s`, TD `1.881 g`, `ROAD`, 0 hits | RMS **`3.11 mm`**, 0 contacts, `0.0%` sat, ideal/bus `211.86 / 325.95 kW`, cruise `14.90 m/s`, TD `2.591 g`, `ROAD`, 0 hits | **PASS** |

See [Verification Report](VERIFICATION_REPORT.md) for the complete baseline-vs-corrected root-cause audit, zero-power freefall test, unoccupied verification, and bit-for-bit visual-mesh-attached vs physics-only parity proof.
