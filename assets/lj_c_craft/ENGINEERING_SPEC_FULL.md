# VTX LJ C-Craft — Complete Engineering Specification, MuJoCo Physics, Mass Register & Structural Load Dossier (R2.0.0)

**Model ID:** `lj_c_craft` (**R2.0.0**)  
**Design Baseline:** `LJ-C-craft-Settled-Spec-and-Sanity-Check-20261216.md`  
**Comprehensive Release Report:** [ENGINEERING_REPORT_R2.0.0.md](ENGINEERING_REPORT_R2.0.0.md)  
**Coordinate Convention:** MuJoCo SI Right-Handed (`UP_POSZ_FORWARD_POSX_RIGHT_NEGY`: `+X` forward/nose, `+Y` port/left, `+Z` up; strictly SI `m`, `kg`, `s`, `N`, `N·m`, `rad`).  
**Exact Measured Neutral AABB (Visual & Collision):** Length `5.900 m` (`X ∈ [-3.2000, +2.7000] m`), Span `7.800 m` (`Y ∈ [-3.9000, +3.9000] m`), Height `2.060 m` (`Z ∈ [-0.5800, +1.4800] m`).  
**Exact Assembled CoM:** `[+0.0400, 0.0000, -0.0199] m` at `565.000 kg` gross mass (`root ipos = [+0.0540, 0.0000, -0.0303] m`).  
**Authored Cockpit Camera:** `cockpit_eye` at `[+0.78, 0.00, +0.44] m` (authored in both `lj_c_craft.glb` and `model.xml`, looking `+X` forward).  
**Thermodynamic Twin-Prop Drivetrain:** `2 × 60.0 kW` (`120 kW` / `161 hp` total), `250 N·m @ 240 rad/s` (`2,292 RPM`), quadratic aero blade load $k_Q = 0.0041736\text{ N·m/(rad/s)}^2$, bearing damping `0.04 N·m·s/rad`, static thrust `1,721 N`/side (`3,442 N` total, `T/W = 0.62`, `FM = 0.72`), in-flight propulsive efficiency strictly bounded $\eta_p \le 0.82$ (verified max $\eta_p = 0.7861$ across both `42,000`-step `400 Hz` telemetry and the unbroken `95.85 s` pure-manual flight test).  
**Source Manifest:** [spec.json](spec.json)  
**Compiled Drop-In Asset:** [model.xml](model.xml) (`lj_c_craft.blend`, `lj_c_craft.glb`, `lj_c_craft_animated.glb`, `145` pivot-local `.obj` meshes: `106` visual `inertia="shell"` + `39` convex colliders `maxhullvert="64"`, `17` named PBR materials, `41` PNG textures in `textures/`)

---

## 1. Executive Geometry & Performance Envelope

| Parameter | Value | Units / Notes |
| :--- | :---: | :--- |
| Overall Length | **5.900** | `m` (Nose `+2.700 m` to Tail `-3.200 m`, exact visual & collision AABB) |
| Wingspan ($b$) | **7.800** | `m` (`Y = ±3.900 m`, high shoulder-mounted at `Z = +0.36 m`) |
| Overall Height (Neutral) | **2.060** | `m` (`Z ∈ [-0.580, +1.480] m`) |
| Wing Reference Area ($S$) | **9.80** | `m²` |
| Aspect Ratio ($AR = b^2/S$) | **6.20** | — |
| Wing Root / Mean / Tip Chord | **1.54 / 1.26 / 0.78** | `m` (Modified NACA 2412, taper ratio $\lambda = 0.506$, LE sweep `-0.38 m`, dihedral `+0.5°`) |
| Gross Mass ($m$) | **565.000** | `kg` ($W = 5{,}542.65\text{ N}$; hollow-shell spec window `550–600 kg`) |
| Wing Loading ($W/S$) | **57.65** | `kg/m²` ($565.6\text{ N/m}^2$ — acrobatic / Pitts S-2B class) |
| Twin Prop Max Static Thrust | **3,442** | `N` (`2 × 1,721 N`, `+4.5°` thrustline cant-up, `T/W = 0.62`, `FM = 0.72`) |
| Twin Shaft Power / Torque / RPM | **120 kW / 250 N·m / 2,292 RPM** | `2 × 60.0 kW` (`161 hp` total), `240 rad/s` direct drive |
| Prop Lateral Offset / Radius / Blades | **±1.22 / 0.62 / 3** | `m` / `m` / counter-rotating curved twisted carbon scimitar blades (`X = +1.18 m, Z = +0.38 m`) |
| Tail Arm ($l_t$) | **2.80** | `m` from CG to decoupled tail aerodynamic center |
| Horizontal Tailplane Area / Span / Dihedral / Decalage | **2.00 / 3.20 / 0.0° / -3.0°** | `m²` / `m` / flat decoupled tailplane in twin prop wash ($V_h = 0.453$) |
| Vertical Stabilizer + Rudder Area / Height | **1.20 / 1.24** | `m²` / `m` / perpendicular central fin with dorsal strake ($V_v = 0.044$) |
| Buoyancy Reserve Volume | **0.900** | `m³` (`900 kg` fresh-water displacement; `+59.3%` reserve above `565 kg` gross) |
| Static Water Displacement | **0.563** | `m³` (Verified Gate 1 at `565 kg`, level `roll = 0.00°`, `z = 0.120 m`) |
| Flap / Maneuvering / Never-Exceed Speeds | **31.0 / 45.0 / 65.0** | `m/s` (`60.3 kt` $V_{FE}$ / `87.5 kt` $V_A$ / `126.3 kt` $V_{NE}$) |
| Stall Speed $V_s$ (Clean / Takeoff Flaps / Full Flaps) | **24.81 / 23.31 / 22.34** | `m/s` (`48.2 / 45.3 / 43.4 kt` at $C_{L,\max} = 1.50 / 1.70 / 1.85$) |

---

## 2. Complete Mass & Inertia Register (Exact Compiled `model.xml`)

Total compiled MuJoCo mass: **`565.000 kg`** across **17 physical bodies** (`nbody = 18` including `world`).  
Central sparrow-like mass distribution concentrates `89.56%` of mass in the core airframe around `root ipos = [+0.0540, 0.0000, -0.0303] m`, producing assembled neutral `subtree_com[1] = [+0.0400, 0.0000, -0.0199] m`.

| ID | Body Name | Parent Body | Mass (`kg`) | % Gross | Body Origin `pos` (`m`) | Local CoM `ipos` (`m`) | Principal Inertia `[Ixx, Iyy, Izz]` (`kg·m²`) |
| :-: | :--- | :--- | --: | --: | :---: | :---: | :---: |
| 1 | `lj_c_craft` | `world` | 506.00 | 89.56% | `[0.00, 0.00, 0.00]` | `[+0.0540, 0.0000, -0.0303]` | `[385.000, 525.000, 790.000]` |
| 2 | `prop_left` | `lj_c_craft` | 6.00 | 1.06% | `[+1.18, +1.22, +0.38]` | `[0.00, 0.00, 0.00]` | `[0.140, 0.090, 0.090]` |
| 3 | `prop_right` | `lj_c_craft` | 6.00 | 1.06% | `[+1.18, -1.22, +0.38]` | `[0.00, 0.00, 0.00]` | `[0.140, 0.090, 0.090]` |
| 4 | `aileron_left` | `lj_c_craft` | 2.50 | 0.44% | `[-0.42, +2.79, +0.38]` | `[0.00, 0.00, 0.00]` | `[0.200, 0.200, 0.200]` |
| 5 | `aileron_right` | `lj_c_craft` | 2.50 | 0.44% | `[-0.42, -2.79, +0.38]` | `[0.00, 0.00, 0.00]` | `[0.200, 0.200, 0.200]` |
| 6 | `flap_left` | `lj_c_craft` | 3.00 | 0.53% | `[-0.49, +1.19, +0.37]` | `[0.00, 0.00, 0.00]` | `[0.240, 0.240, 0.240]` |
| 7 | `flap_right` | `lj_c_craft` | 3.00 | 0.53% | `[-0.49, -1.19, +0.37]` | `[0.00, 0.00, 0.00]` | `[0.240, 0.240, 0.240]` |
| 8 | `elevator` | `lj_c_craft` | 4.50 | 0.80% | `[-2.82, 0.00, +0.22]` | `[0.00, 0.00, 0.00]` | `[0.360, 0.360, 0.360]` |
| 9 | `rudder` | `lj_c_craft` | 3.50 | 0.62% | `[-2.96, 0.00, +0.86]` | `[0.00, 0.00, 0.00]` | `[0.280, 0.280, 0.280]` |
| 10 | `gear_nose` | `lj_c_craft` | 5.00 | 0.88% | `[+1.45, 0.00, -0.26]` | `[0.00, 0.00, 0.00]` | `[0.400, 0.400, 0.400]` |
| 11 | `gear_nose_wheel` | `gear_nose` | 2.50 | 0.44% | `[-0.49, 0.00, 0.00]` | `[0.00, 0.00, 0.00]` | `[0.025, 0.045, 0.025]` |
| 12 | `gear_main_left` | `lj_c_craft` | 6.00 | 1.06% | `[-0.15, +0.78, -0.32]` | `[0.00, 0.00, 0.00]` | `[0.480, 0.480, 0.480]` |
| 13 | `gear_main_left_wheel` | `gear_main_left` | 3.00 | 0.53% | `[+0.44, 0.00, 0.00]` | `[0.00, 0.00, 0.00]` | `[0.025, 0.045, 0.025]` |
| 14 | `gear_main_right` | `lj_c_craft` | 6.00 | 1.06% | `[-0.15, -0.78, -0.32]` | `[0.00, 0.00, 0.00]` | `[0.480, 0.480, 0.480]` |
| 15 | `gear_main_right_wheel` | `gear_main_right` | 3.00 | 0.53% | `[+0.44, 0.00, 0.00]` | `[0.00, 0.00, 0.00]` | `[0.025, 0.045, 0.025]` |
| 16 | `gear_door_left` | `lj_c_craft` | 1.25 | 0.22% | `[-0.15, +0.96, -0.36]` | `[0.00, 0.00, 0.00]` | `[0.100, 0.100, 0.100]` |
| 17 | `gear_door_right` | `lj_c_craft` | 1.25 | 0.22% | `[-0.15, -0.96, -0.36]` | `[0.00, 0.00, 0.00]` | `[0.100, 0.100, 0.100]` |
| — | **TOTAL** | — | **565.00** | **100.00%** | — | — | — |

---

## 3. Complete MuJoCo Specification, Joints, Actuators, Constraints & Sensors

### 3.1 Compiled Model Topology (`model.xml` pure asset)
- **Bodies:** `18` (`world` + `1` root airframe + `16` articulated child links)
- **Joints (`njnt = 16`, `nq = 16`, `nv = 16`):** `13` actuated hinges + `3` free-spinning wheel axle hinges (plus `1` root `freejoint` attached at scene-composition time, giving `nq = 23, nv = 22` in live sim)
- **Meshes (`nmesh = 145`), Materials (`nmat = 17`), Textures (`ntex = 41`):** `106` visual `.obj` meshes (`class="visual"`, `group="2"`, `contype="0"`, `conaffinity="0"`, `density="0"`, `inertia="shell"`, `27,212` tris) + `45` physical collision geoms (`class="collision"`, `group="3"`, `contype="1"`, `conaffinity="1"`: `39` convex hull OBJs with `maxhullvert="64"`, `3` planing ski capsules, `3` rolling tire spheres) + `41` multi-layer PBR PNG textures in `textures/` (`texturedir="textures"`).
- **Sites (`nsite = 4`, `group="4"`):** `cockpit_eye_site` (`[+0.78, 0, +0.44]`), `imu_site` (`[+0.04, 0, -0.02]`), `prop_left_site` (`[+1.18, +1.22, +0.38]`), `prop_right_site` (`[+1.18, -1.22, +0.38]`)
- **Equality Constraints (`neq = 3`):** Mechanical landing gear down-locks (`gear_nose_downlock`, `gear_main_left_downlock`, `gear_main_right_downlock`)
- **Contact Exclusions (`nexclude = 26`):** Parent-child, wheel-to-airframe, and neighboring articulated-surface pairs (`internal_contacts_at_limits = [0, 0]`)
- **Sensors (`nsensor = 31`):** `13 × (jointpos + jointvel) = 26` articulation sensors + `5` IMU/state sensors (`imu_gyro`, `imu_accel`, `airframe_pos`, `airframe_quat`, `airframe_linvel`)
- **Solver & Integrator:** `RK4`, `timestep = 0.0025 s` (`400 Hz`), `gravity = [0, 0, -9.81] m/s²`

### 3.2 Complete Joint & Articulation Register (All 16 Joints)

| # | Joint Name | Body | Hinge Axis | Travel Range (`rad` / `deg`) | Damping (`N·m·s/rad`) | Armature (`kg·m²`) | Frictionloss (`N·m`) | Physical Function & Sign Convention |
| :-: | :--- | :--- | :---: | :---: | --: | --: | --: | :--- |
| 0 | `prop_left_hinge` | `prop_left` | `[+1, 0, 0]` | Continuous | 0.04 | 0.08 | 0.00 | Port twin rotor spin (`+ω` = forward thrust, quadratic aero drag $k_Q\omega^2$) |
| 1 | `prop_right_hinge` | `prop_right` | `[-1, 0, 0]` | Continuous | 0.04 | 0.08 | 0.00 | Starboard counter-rotating twin rotor (`+ω` = forward thrust, cancels torque roll) |
| 2 | `aileron_left_hinge` | `aileron_left` | `[0, +1, 0]` | `[-0.44, +0.44]` (`±25.21°`) | 10.50 | 0.05 | 0.35 | Port outboard TE (`+q` = TE UP → `-CL` → roll left `-p`) |
| 3 | `aileron_right_hinge` | `aileron_right` | `[0, +1, 0]` | `[-0.44, +0.44]` (`±25.21°`) | 10.50 | 0.05 | 0.35 | Starboard outboard TE (`+q` = TE UP → `-CL` → roll right `+p`) |
| 4 | `flap_left_hinge` | `flap_left` | `[0, -1, 0]` | `[0.00, +0.61]` (`0°..+34.95°`) | 13.00 | 0.06 | 0.50 | Port inboard high-lift slotted flap (`+q` = TE DOWN → `+CL`) |
| 5 | `flap_right_hinge` | `flap_right` | `[0, -1, 0]` | `[0.00, +0.61]` (`0°..+34.95°`) | 13.00 | 0.06 | 0.50 | Starboard inboard high-lift slotted flap (`+q` = TE DOWN → `+CL`) |
| 6 | `elevator_hinge` | `elevator` | `[0, +1, 0]` | `[-0.44, +0.44]` (`±25.21°`) | 14.50 | 0.06 | 0.40 | Full-span decoupled tailplane TE (`+q` = TE UP → nose UP `-q_pitch`) |
| 7 | `rudder_hinge` | `rudder` | `[0, 0, +1]` | `[-0.49, +0.49]` (`±28.07°`) | 13.00 | 0.06 | 0.40 | Central vertical stabilizer TE (`+q` = TE right → nose right `-r`) |
| 8 | `gear_nose_hinge` | `gear_nose` | `[0, -1, 0]` | `[0.00, +1.80]` (`0°..103.13°`) | 280.00 | 0.65 | 12.00 | Retracts aft (`0`) into belly; locks forward-raked `13°` (`1.80 rad`) |
| 9 | `gear_nose_wheel_spin` | `gear_nose_wheel` | `[0, +1, 0]` | Continuous | 0.04 | 0.01 | 0.00 | Free-spinning toroidal nose tire axle (`R = 0.12 m`) |
| 10 | `gear_main_left_hinge` | `gear_main_left` | `[0, +1, 0]` | `[0.00, +1.62]` (`0°..92.82°`) | 180.00 | 0.50 | 12.50 | Stows forward in port sponson (`0`); locks down (`1.62 rad`) |
| 11 | `gear_main_left_wheel_spin` | `gear_main_left_wheel` | `[0, +1, 0]` | Continuous | 0.04 | 0.01 | 0.00 | Free-spinning toroidal port main tire axle (`R = 0.14 m`) |
| 12 | `gear_main_right_hinge` | `gear_main_right` | `[0, +1, 0]` | `[0.00, +1.62]` (`0°..92.82°`) | 180.00 | 0.50 | 12.50 | Stows forward in starboard sponson (`0`); locks down (`1.62 rad`) |
| 13 | `gear_main_right_wheel_spin` | `gear_main_right_wheel` | `[0, +1, 0]` | Continuous | 0.04 | 0.01 | 0.00 | Free-spinning toroidal starboard main tire axle (`R = 0.14 m`) |
| 14 | `gear_door_left_hinge` | `gear_door_left` | `[+1, 0, 0]` | `[0.00, +1.48]` (`0°..84.80°`) | 6.00 | 0.04 | 0.30 | Conformal flush sealed port sponson gear door (`0` = sealed flush) |
| 15 | `gear_door_right_hinge` | `gear_door_right` | `[-1, 0, 0]` | `[0.00, +1.48]` (`0°..84.80°`) | 6.00 | 0.04 | 0.30 | Conformal flush sealed starboard sponson gear door (`0` = sealed flush) |

### 3.3 Actuators & Mechanical Down-Lock Constraints (13 Actuators + 3 Equalities)

| # | Actuator Name | Type | Target Joint | `ctrlrange` | `kp` / `gear` | `forcerange` (`N·m`) | Slew Limit |
| :-: | :--- | :---: | :--- | :---: | --: | :---: | --: |
| 0 | `prop_left_motor` | `motor` | `prop_left_hinge` | `[0.0, 1.0]` | `gear = 250.0` | `[-250, +250]` | `1.20 /s` |
| 1 | `prop_right_motor` | `motor` | `prop_right_hinge` | `[0.0, 1.0]` | `gear = 250.0` | `[-250, +250]` | `1.20 /s` |
| 2 | `aileron_left` | `position` | `aileron_left_hinge` | `[-0.44, +0.44]` | `kp = 140` | `[-180, +180]` | `0.90 rad/s` |
| 3 | `aileron_right` | `position` | `aileron_right_hinge` | `[-0.44, +0.44]` | `kp = 140` | `[-180, +180]` | `0.90 rad/s` |
| 4 | `flap_left` | `position` | `flap_left_hinge` | `[0.00, +0.61]` | `kp = 180` | `[-240, +240]` | `0.35 rad/s` |
| 5 | `flap_right` | `position` | `flap_right_hinge` | `[0.00, +0.61]` | `kp = 180` | `[-240, +240]` | `0.35 rad/s` |
| 6 | `elevator` | `position` | `elevator_hinge` | `[-0.44, +0.44]` | `kp = 160` | `[-220, +220]` | `0.85 rad/s` |
| 7 | `rudder` | `position` | `rudder_hinge` | `[-0.49, +0.49]` | `kp = 160` | `[-220, +220]` | `0.90 rad/s` |
| 8 | `gear_nose` | `position` | `gear_nose_hinge` | `[0.00, +1.80]` | `kp = 16,000` | `[-14,000, +14,000]` | `1.10 rad/s` |
| 9 | `gear_main_left` | `position` | `gear_main_left_hinge` | `[0.00, +1.62]` | `kp = 6,000` | `[-5,500, +5,500]` | `1.10 rad/s` |
| 10 | `gear_main_right` | `position` | `gear_main_right_hinge` | `[0.00, +1.62]` | `kp = 6,000` | `[-5,500, +5,500]` | `1.10 rad/s` |
| 11 | `gear_door_left` | `position` | `gear_door_left_hinge` | `[0.00, +1.48]` | `kp = 120` | `[-150, +150]` | `1.80 rad/s` |
| 12 | `gear_door_right` | `position` | `gear_door_right_hinge` | `[0.00, +1.48]` | `kp = 120` | `[-150, +150]` | `1.80 rad/s` |

---

## 4. Pure Manual VTX Runtime & Aerodynamics/Propulsion Summary

- **Autopilot-Free VTX Runtime:** The promoted runtime in `assets/lj_c_craft/` (`lj_c_craft_physics.py` + `vtx_physics_bridge.py`) contains **ZERO** autopilot or FBW controller (`fbw_controller.py` is strictly excluded). All 13 actuators are driven directly by pilot/host commands through `LjcCraftVtxBridge.set_independent_controls()` or `set_ctrl_vector()`.
- **Aerodynamic Trim:** Main wing uses modified NACA 2412 ($C_{L0}=0.32$, $C_{L\alpha}=5.10\text{ rad}^{-1}$, $C_{L,\max}=1.50..1.85$, $\alpha_{\text{stall}}=15.5^\circ$, $C_{D0}=0.034$, $e=0.80$, $(L/D)_{\max}=10.70$). Decoupled horizontal tailplane carries `-3.0°` fixed stabilizer decalage so cruise trims cleanly near neutral elevator stick.
- **Thermodynamic Propulsion:** `2 × 60.0 kW` (`250 N·m @ 240 rad/s`), quadratic blade drag $k_Q = 0.0041736\text{ N·m/(rad/s)}^2$, actuator-disc static thrust `1,721 N/side` (`3,442 N` total, `FM = 0.72`), efficiency strictly bounded $\eta_p \le 0.82$ (verified max `0.7861`), static differential yaw `2,093.1 N·m`.
- **8-Station Hydrodynamics:** Total reserve volume `0.900 m³` (`+59.3%` reserve above `565 kg`), planing area `3.17 m²`, verified static float `0.563 m³`, `z = 0.120 m`, `roll = 0.00°`.
- **CS-23 Acrobatic Structural Envelope:** `+6.0g / -3.0g` limit (`+9.0g / -4.5g` ultimate), wing root bending `27,522 N·m` limit / `41,283 N·m` ultimate. For full tables, `/mujoco-audit` breakdowns, pure-manual flight-test milestones, and SHA-256 manifest verification, see [ENGINEERING_REPORT_R2.0.0.md](ENGINEERING_REPORT_R2.0.0.md).
