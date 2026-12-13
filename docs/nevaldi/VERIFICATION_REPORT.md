# VTX JS–Nevaldi (R0.1) — Verification Report & Artifact Manifest

**Build branch:** `work/nevaldi-mujoco-assets` (isolated worktree `/home/antigravity/worktrees/vtx-nevaldi-mujoco`; primary checkout `/home/antigravity/SDarkVader/-vtx-flight-sim` untouched)  
**Solver & tooling:** MuJoCo `4.1.0` (`400 Hz`, `dt = 0.0025 s`, `implicitfast`, `elliptic`), NumPy `2.5.5`, Blender `4.0.2`, Three.js `r170` (offline `/public/vendor/`)  
**Authoritative machine receipts:** `inputs/nevaldi/nevaldi_physics_register.json` (`2026-12-13T16:54:45Z`) and `assets/derived/nevaldi/asset_build_manifest.json`

---

## 1. Baseline reference audit & root-cause remediation

Before authoring new code, the unmodified uploaded reference script (`assets/reference/nevaldi/VTX_JS_-_Nevaldi_Provisional_MuJoCo_Simulation_Model.py`, SHA-256 `8c2a8c232cda18124c8422a1de6b5432a9d9c88d5564852ad0714cbf979fceea`) was executed at 400 Hz under MuJoCo 4.1.0 on both `nv001` and `drawing_r01`. **G01 passed**, while **G02–G05 failed** on both profiles due to four concrete physics-model defects (all preserved under `baseline_audit` in `inputs/nevaldi/nevaldi_physics_register.json`):

| Defect ID | Severity | Observed unmodified baseline failure | Root cause diagnosed | Remediation in `src/vtx/nevaldi/` |
| --- | --- | --- | --- | --- |
| **BUG-01** | **CRITICAL** | Step-2 launch `3.45–4.46 m` airborne; suspension driven past `-55 mm` stop to `-186..-241 mm`; `nv001` rolled `92.2°` (`Fn` err `84.6%`); `drawing_r01` spun `180°` yaw causing G05 cruise `0.0 m/s` and `131.2 g` touchdown crash; `>50,000` hull contacts | MuJoCo auto-excludes collisions only between direct parent–child bodies. `front_wheel` (3 hops) and `rear_wheel` (2 hops) overlapped `col_hull_upper`, `col_hull_nose`, and `col_hull_tail` by `112–231 mm` at `t = 0`, injecting `200–465 kN` self-collision impulses | Reshaped `col_hull_upper`, `col_hull_nose`, and `col_hull_tail` cleanly outside wheel arches (**verified 0 self-contacts at static & full ±lock steer even WITHOUT excludes**), plus explicit internal `<contact><exclude>` pairs while keeping live hull-to-ground contact (`contype="1"`) |
| **BUG-02** | **HIGH** | Excessive phantom aerodynamic drag and physics dependence on zero-mass visual geometry | `<option density="1.225" viscosity="1.8e-5">` enabled MuJoCo's built-in box-fluid model on all ~70 geoms (including zero-mass visual geoms & 24 spinning wheel capsules), adding `-900.5 N` phantom drag at `40 m/s` (`3.63×` total drag) and breaking visual-vs-physics parity | Set `density="0" viscosity="0"` in `<option>` while retaining exact physical directional `CdA` drag + crosswind wrenches at compiled CG via `mj_applyFT` (`rho = 1.225 kg/m³`) |
| **BUG-03** | **MEDIUM** | Unphysical high-speed bearing drag (~11 kW at 80 m/s) and >1,320 m (>26 s) 0→80 m/s distance failing the 850 m Proving Apron feed | Wheel hinge damping `0.12/0.15 N·m·s/rad` imposed ~138 N extra drag on top of explicit `Crr = 0.015`; `680/720 N·m` peak torque placed the 260/280 kW corner speed at 157 m/s | Set realistic sealed bearing damping (`0.005 N·m·s/rad`) and traction-matched hubless rim-motor peak torque (`980 N·m` `nv001` / `1,080 N·m` `drawing_r01`, within Verge TS Ultra 1,200 N·m class) while keeping exact `260/280 kW` power limits & 12% slip ceiling |
| **BUG-04** | **LOW** | G03 logged world `vel_x` after a ~120° turn; approximate static suspension sag | Hardcoded unsprung masses (`24/32 kg`) and spec-assumed CG `X` used for `springref` preload | Logged true ground speed `hypot(vel_x, vel_y)` in G03/G05 and derived `springref` from exact scaled unsprung masses & compiled CG `X` (`0.0 mm` static sag error) |

---

## 2. Automated 400 Hz acceptance gates (G01–G05) & physics-honesty suite

![NV-001 400 Hz G04 road and G05 hover telemetry](images/telemetry_g04_g05_nv001.png)

![Profile reconciliation, hover C-rate audit, and baseline vs corrected G01-G05 gate matrix](images/telemetry_profile_comparison.png)

### 2.1 Acceptance gates G01–G05 (400 Hz exact, unlocked 6-DOF `freejoint`)

| Gate | Criterion | `nv001` (300 kg) | `drawing_r01` (320 kg) | Verdict |
| --- | --- | --- | --- | --- |
| **G01** | WB `≤5 mm`, Mass `≤0.5 kg`, Lean `≥38.66° / 35.0°`, SPD inertia | WB `2.4200 m` (`0.00 mm`), `300.00 kg`, CG `(-0.040, 0, 0.571) m`, lean `66.0° / 65.5°`, PD=True | WB `2.4800 m` (`0.00 mm`), `320.00 kg`, CG `(-0.070, 0, 0.581) m`, lean `57.3° / 52.0°`, PD=True | **PASS** |
| **G02** | Static settle (3.0 s): `Fn` err `≤2%`, roll `<2°`, drift `<0.15 m`, 0 hull hits | `Fn = 2942.0/2942.0 N` (`0.00%`), F/R `48.35/51.65%`, roll `0.00°`, sag `0.0/0.0 mm`, drift `0.00003 m`, 0 hits | `Fn = 3139.2/3139.2 N` (`0.00%`), F/R `47.19/52.81%`, roll `0.00°`, sag `0.0/0.0 mm`, drift `0.00002 m`, 0 hits | **PASS** |
| **G03** | Cornering (`R = 35 m @ 15 m/s`): `|lean − 33.2°| < 6°`, balance assist `= 0 N·m`, 0 hits | Steady lean `30.61°` (peak `30.71°`), speed `14.93 m/s`, steer `+2.94°`, balance `0.0 N·m`, 0 hits | Steady lean `30.28°` (peak `30.37°`), speed `14.97 m/s`, steer `+2.97°`, balance `0.0 N·m`, 0 hits | **PASS** |
| **G04** | Straight accel to 80 m/s gate (`<850 m`) + Proving Apron stop (`≤550 m`), 0 hits | Peak `79.50 m/s` (`1,852 rpm`), accel `639.9 m` (`14.13 s`), stop `324.6 m` (`0.926 g`), `188.36 kW`, slip `0.0078`, 0 hits | Peak `79.51 m/s` (`1,808 rpm`), accel `580.0 m` (`13.14 s`), stop `337.6 m` (`0.902 g`), `198.55 kW`, slip `0.0026`, 0 hits | **PASS** |
| **G05** | Hover hold (`20/30 s` + `6 m/s` crosswind): RMS `≤50 mm`, 0 contacts, sat `<5%`, cruise & rolling TD `<3.5 g` | RMS **`5.12 mm`**, 0 contacts, `0.0%` sat, ideal/bus `191.81 / 295.10 kW`, cruise `15.49 m/s`, TD `1.881 g`, `ROAD`, 0 hits | RMS **`3.11 mm`**, 0 contacts, `0.0%` sat, ideal/bus `211.86 / 325.95 kW`, cruise `14.90 m/s`, TD `2.591 g`, `ROAD`, 0 hits | **PASS** |

### 2.2 Mandatory physics-honesty checks & pytest verification

| Check | `nv001` Result | `drawing_r01` Result | Status |
| --- | --- | --- | --- |
| **Zero-power freefall** (drop from `z = 5.0 m`, `0.25 s`, all actuators 0) | Vacuum COM err `1.34 × 10⁻⁷ %`; with aero COM err `0.0255 %` (`a_z = -9.8041 m/s²`) | Vacuum COM err `2.25 × 10⁻⁷ %`; with aero COM err `0.0205 %` (`a_z = -9.8080 m/s²`) | **PASS** |
| **Unoccupied settling** (rider removed) | `215.00 kg` exact, CG `(-0.015, 0, 0.456) m`, `Fn` err `0.000%`, F/R `49.38/50.62%`, 0 hits | `235.00 kg` exact, CG `(-0.016, 0, 0.482) m`, `Fn` err `0.000%`, F/R `49.35/50.65%`, 0 hits | **PASS** |
| **Self-collision check WITHOUT `<contact><exclude>`** | 0 contacts at center, full left (`+28°`), full right (`-28°`) | 0 contacts at center, full left (`+24°`), full right (`-24°`) | **PASS** |
| **Automated pytest suite** (`tests/nevaldi/test_nevaldi_physics.py`) | **16 / 16 passed** in `45.76 s` (`0` failed, `0` skipped) | Covered in same parametrized suite | **PASS** |

---

## 3. Bit-for-bit visual-mesh-attached vs physics-only parity proof

Both `nevaldi_nv001_visual.xml` and `nevaldi_drawing_r01_visual.xml` attach all **30 sculpted petrol-teal / burnt-orange `.obj` meshes** exported from Blender with `contype="0" conaffinity="0" mass="0" density="0" group="0"`. Across a **2,400-step (6.0 s) 400 Hz** multi-mode trajectory (Road acceleration + Cornering + Hover lift-off + 6 m/s crosswind gust + Hover cruise + Touchdown):

| Parity metric (Visual XML vs Physics-Only XML) | `nv001` Max Abs Diff | `drawing_r01` Max Abs Diff | Tolerance | Status |
| --- | ---: | ---: | ---: | --- |
| Compiled total mass (kg) | `0.0` | `0.0` | `< 1e-12` | **BIT-EXACT PASS** |
| Compiled 3D CG `(X, Y, Z)` (m) | `0.0` | `0.0` | `< 1e-12` | **BIT-EXACT PASS** |
| Compiled full 3×3 inertia tensor (kg·m²) | `0.0` | `0.0` | `< 1e-12` | **BIT-EXACT PASS** |
| Trajectory `qpos` (2,400 steps @ 400 Hz) | `0.0` | `0.0` | `< 1e-12` | **BIT-EXACT PASS** |
| Trajectory `qvel` (2,400 steps @ 400 Hz) | `0.0` | `0.0` | `< 1e-12` | **BIT-EXACT PASS** |
| Actuator activations `act` | `0.0` | `0.0` | `< 1e-12` | **BIT-EXACT PASS** |
| Tyre contact normal force `Fn` (N) | `0.0` | `0.0` | `< 1e-12` | **BIT-EXACT PASS** |
| Rangefinder tyre clearance (m) | `0.0` | `0.0` | `< 1e-12` | **BIT-EXACT PASS** |

MuJoCo EGL offscreen renders (`1280 × 720`) were also captured and visually verified for both profiles (`assets/derived/nevaldi/mujoco/mujoco_render_{nv001,drawing_r01}_visual.png`).

---

## 4. Browser WebGL `.glb` inspection receipt

All three exported `.glb` assets were loaded and inspected live in the offline Three.js `r170` WebGL Inspection Studio (`tools/nevaldi/inspect_viewer/serve.py` at `http://localhost:8785/tools/nevaldi/inspect_viewer/index.html`) via the browser verification subagent with **zero console errors** and **zero HTTP 404/500 errors**:

![Live Three.js WebGL Inspection Studio rendering NV-001 Hero Visual GLB with populated 400 Hz MuJoCo telemetry](images/webgl_inspector_nv001.png)

| Inspected GLB model | Status | Nodes / Meshes / Tris / Mats | Measured Y-up BBox & VTX Envelope | Kinematic node bindings (`✓` = bound) | Visual inspection confirmation |
| --- | --- | --- | --- | --- | --- |
| `public/assets/nevaldi-nv001-visual.glb` | `READY` | `116` / `108` / `41,584` / `10` | `Y_min = -0.0 mm`; `L 3.400 × W 0.859 × H 0.898 m` | All 6 `✓` (`chassis`, `front_steer`, `front_fork_lower`, `front_wheel`, `rear_swingarm`, `rear_wheel`) | Petrol-teal carbon, dual teal/burnt-orange hubless wheels, burnt-orange chin vents & tail blade, flush road contact, readable non-mirrored `VTX / JS - Nevaldi` decals on both port & starboard profiles |
| `assets/derived/nevaldi/nevaldi-nv001-inspection-physics.glb` | `READY` | `165` / `154` / `61,588` / `14` | `Y_min = -0.0 mm`; `L 3.400 × W 0.859 × H 1.306 m` (with rider helmet) | All 6 `✓` | Semi-transparent orange tyre & arch-cleared hull colliders, green mass blocks, vertical lift/rangefinder arrows, and tucked 1.85 m rider aligned cleanly around the vehicle |
| `assets/derived/nevaldi/nevaldi-drawing-r01-visual.glb` | `READY` | `114` / `106` / `40,848` / `10` | `Y_min = -0.0 mm`; `L 3.400 × W 0.920 × H 0.919 m` | All 6 `✓` | Envelope matches GA R0.1 (`3.40 × 0.92 × 0.92 m`); physics panel updates live to `320.00 kg` / `WB 2.4800 m` / `G01–G05 PASS` |

Interactive steering (`j_steer = +20.0°`), front/rear suspension (`+46.0 mm`), hover lift preview (`+0.35 m`), camera presets (`Hero 3/4`, `Left Profile`, `Right Profile`, `Rear 3/4`, `Underbody Ducts`), and `Reset Pose` were all exercised cleanly. During inspection, a stale-stats UI bug on failed fetch and continuous idle software-WebGL rendering overhead were identified and fixed in `tools/nevaldi/inspect_viewer/viewer.js`.

---

## 5. Complete SHA-256 artifact manifest

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `assets/derived/nevaldi/nevaldi-nv001-master.blend` *(6 NLA anims)* | 15,040,944 | `fa9d41581200ff56d1e48dffb453576fa4171810da1f3c7ac6155cb71476cb6c` |
| `assets/derived/nevaldi/nevaldi-drawing-r01-master.blend` *(6 NLA anims)* | 14,815,580 | `6ae946ad40ae38eba8dd1904ee69d7906fd21babe01db291c416116ae558a7cf` |
| `public/assets/nevaldi-nv001-visual.glb` *(6 glTF anims)* | 8,069,300 | `c9de779c7b319071bb6561f7874cebe194fd6b09914a3f9eff5e06118a783821` |
| `assets/derived/nevaldi/nevaldi-nv001-inspection-physics.glb` *(6 glTF anims)* | 8,457,020 | `4cf80a4a0ebd3564ba9af97055c008d08245b12da0ed04eb6f6f166752c38478` |
| `assets/derived/nevaldi/nevaldi-drawing-r01-visual.glb` *(6 glTF anims)* | 8,025,760 | `43b11b3b204509865a1aad64970ac3657d2b16a131e1c9da591abe45bfb439d0` |
| `assets/derived/nevaldi/mujoco/nevaldi_nv001_physics.xml` | 40,719 | `b937dd2cbf8dff8ac37315628be6a75dceaf1ac18c9b4281f4c01990034c3012` |
| `assets/derived/nevaldi/mujoco/nevaldi_nv001_visual.xml` | 26,096 | `8992d0f4e0ed90f0b9e454f852eb554e4125449dbfb53f88449be2c7bd4b1ae9` |
| `assets/derived/nevaldi/mujoco/nevaldi_drawing_r01_physics.xml` | 40,729 | `81b2bae8ddd65a6dccfb8ab72b1e696c55c651df090a19b7c82685570cb62f68` |
| `assets/derived/nevaldi/mujoco/nevaldi_drawing_r01_visual.xml` | 26,112 | `abdc2a0dba6d740c35bfb54b47e3383a7a091d093f8d892c9fc11e23bff78ba1` |
| `docs/nevaldi/images/nevaldi_nv001_400hz_dualmode_sim.mp4` | 1,648,023 | `11bda95e63ac745a9c952a9988d4e22b12215fa5bd9abb28cf4ab9a2316aeaaf` |
| `docs/nevaldi/images/webgl_inspector_nv001.png` | verified | `1dfcb1fcc09c44da51e13d114fb8525261493c1c3e75ba53a173f4f6aede5718` |

*(Per-texture SHA-256 digests are listed in [Materials & Components](MATERIALS_AND_COMPONENTS.md#12-packed-10241024-pbr-texture-manifest-toolsnevaldigenerate_texturespy); all 60 per-body MuJoCo `.obj` mesh hashes and all 8 Cycles render hashes are recorded in `assets/derived/nevaldi/asset_build_manifest.json`.)*

---

## 6. Known limitations & open items for R0.2

1. **Continuous hover battery C-rate gap (`UNVALIDATED_HIGH_CRATE_REGIME`):** 4× Ø0.300 m lift disks yield 10.4–11.1 kPa disk loading and ~295–326 kW bus power (at 65% assumed efficiency), requiring `19–34 C` (`6.7–6.8 kW/kg`) from the 44–48 kg battery pack. Continuous hover in R0.1 is physically bounded to short bursts unless disk area, hybrid powerplant, or pack mass is revised.
2. **Provisional component models (`SYNTHETIC_UNVALIDATED`):** Lift actuators use first-order spooled thrust (`τ = 0.06 s`) rather than coupled blade-element / duct-inflow / edgewise pitching-moment maps; tyres use MuJoCo elliptic crowned-ellipsoid contact rather than bench-calibrated Pacejka MF-MCTyre curves; rider is rigidly coupled to chassis.
3. **Unverified native Vaderland integration:** All G01–G05 tests ran on flat/graded standalone proving planes; native Vaderland world/loop/Proving Apron/Cathedral/Lantern runs and live cockpit UI integration remain separate owner-approved milestones.
4. **No merge, push, or aircraft promotion performed:** All deliverables remain cleanly isolated on branch `work/nevaldi-mujoco-assets` awaiting owner review and explicit approval.
