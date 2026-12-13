# VTX JS–Nevaldi (R0.1) — Materials, PBR Visuals & Synthetic Component Register

**Purpose:** Documents (1) the visual PBR material suite authored in Blender 4.0.2 and exported to glTF 2.0 `.glb` / MuJoCo visual `.obj`, (2) the candidate structural engineering materials with verified datasheet benchmarks (`SOURCE_VERIFIED / NOT_SELECTED`), and (3) the complete Nevaldi subsystem component register structured to the VTX [Synthetic Component Implementation Contract](../phantom/SYNTHETIC_COMPONENTS.md).

> **Epistemic boundary:** Visual PBR shaders are strictly presentation-only (`contype="0" conaffinity="0" mass="0"` in MuJoCo) and exert **zero** physical effect. Structural material datasheets represent candidate engineering benchmarks, not FEA-validated laminates or procured hardware. All R0.1 vehicle subsystem ratings carry explicit `SYNTHETIC_UNVALIDATED`, `DERIVED`, or `MEASURED` provenance tags.

---

## 1. Visual PBR material register (Blender 4.0.2 / glTF 2.0)

Visual materials combine the Option 1 sculpted hover-bike silhouette (`vtx_hover_bike_option1_concept.png`) with the owner's visual palette directive: **deep metallic petrol-teal 2×2 twill carbon bodywork**, **brushed slate-teal titanium structural chevrons & swingarm**, **dark charcoal-teal Alcantara saddle with burnt-orange contrast piping**, and **dual-tone HDR electric-teal (`#00E5CC`) + burnt-orange (`#FF5A14`) emissive accents** exported via glTF `KHR_materials_emissive_strength`, `KHR_materials_clearcoat`, `KHR_materials_specular`, `KHR_materials_ior`, and `KHR_materials_sheen`.

All values below are verified directly against `assets/derived/nevaldi/asset_build_manifest.json` (Blender 4.0.2 export).

### 1.1 Exported Principled BSDF materials (14 total: 10 in clean visual GLB + 4 in inspection-physics GLB)

| Material ID | Blend | Metallic | Roughness | Alpha | Emissive Strength / Linear RGB | Bound texture maps | Visual role / applied parts |
| --- | --- | ---: | ---: | ---: | --- | --- | --- |
| `MAT_Nevaldi_Teal_Carbon_Satin` | `OPAQUE` | 0.300 | map (`0.500` base) | 1.00 | 0.0 | `teal_carbon_albedo.png`, `teal_carbon_roughness.png`, `teal_carbon_bump.png` | Sculpted nose cowl, upper spine/tank, flank aero shells, tail overhang (clearcoat satin petrol-teal 2×2 twill carbon) |
| `MAT_Nevaldi_Teal_Carbon_Matte` | `OPAQUE` | 0.160 | 0.420 | 1.00 | 0.0 | `teal_carbon_matte_albedo.png`, `teal_carbon_bump.png` | Tapered lower V-belly pan, wheel-arch liners, recessed hover lift-duct shrouds, fork lower cowls |
| `MAT_Nevaldi_Brushed_Gunmetal_Teal` | `OPAQUE` | 0.900 | map (`0.500` base) | 1.00 | 0.0 | `gunmetal_teal_albedo.png`, `gunmetal_teal_roughness.png`, `gunmetal_teal_bump.png` | Swept front cheek chevrons, rear diagonal swingarm blades, triple clamp, handlebar spine |
| `MAT_Nevaldi_Dark_Anodized` | `OPAQUE` | 0.840 | 0.260 | 1.00 | 0.0 | Procedural | Hubless orbital rims, inner bearing raceways, caliper carriers, lift-fan rotor hubs, footrests |
| `MAT_Nevaldi_Electric_Teal_LED` | `OPAQUE` | 0.000 | 0.100 | 1.00 | **4.8** `[0.000, 0.840, 0.720]` | Solid HDR | Razor nose DRL headlight blades, lower under-sill sweep, outer hubless wheel rim rings, tank-to-seat contour, outer lift-duct lip |
| `MAT_Nevaldi_Burnt_Orange_Glow` | `OPAQUE` | 0.000 | 0.100 | 1.00 | **6.2** `[1.000, 0.140, 0.015]` | Solid HDR | Twin angled front chin intake vent slashes, swept overhanging rear tail-light blade, inner hubless wheel rim-core rings, rear swingarm accent, saddle bolster accent, HUD highlight, 4× underbody lift-duct plasma cores |
| `MAT_Nevaldi_Alcantara_Seat` | `OPAQUE` | 0.000 | 0.860 | 1.00 | 0.0 | `alcantara_seat_albedo.png`, `alcantara_seat_bump.png` | Sculpted low saddle cushion & swept lumbar bolster (charcoal-teal micro-suede with baked burnt-orange contrast piping) |
| `MAT_Nevaldi_Tyre_Rubber` | `OPAQUE` | 0.000 | 0.580 | 1.00 | 0.0 | `tyre_rubber_albedo.png`, `tyre_rubber_bump.png` | Front & rear crowned pneumatic tyres matching MuJoCo `col_front_tyre` / `col_rear_tyre` dimensions |
| `MAT_Nevaldi_HUD_Glass` | `OPAQUE` | 0.150 | 0.050 | 1.00 | 0.0 | Procedural | Cockpit digital instrument binnacle optical visor |
| `MAT_Nevaldi_Branding_Decal` | `BLEND` | 0.650 | 0.220 | map | **0.42** `[1.000, 1.000, 1.000]` | `branding_decal_vtx_nevaldi.png` | Port (`+Y`) & starboard (`-Y`) fairing signature decals (`VTX` + burnt-orange bar + `JS - Nevaldi`), independently UV-mapped left-to-right on BOTH sides |
| `MAT_Nevaldi_Rider_Suit` | `OPAQUE` | 0.100 | 0.600 | 1.00 | 0.0 | Procedural | Articulated 1.85 m / 85 kg reference rider (`.blend` & physics-overlay GLB only) |
| `MAT_Nevaldi_Collider_Orange` | `BLEND` | 0.000 | 0.350 | 0.25 | **0.45** `[1.000, 0.380, 0.040]` | Diagnostic | Exact MuJoCo tyre & arch-cleared hull collider overlays (`03_Physics_Colliders`, inspection GLB only) |
| `MAT_Nevaldi_Mass_Green` | `BLEND` | 0.000 | 0.400 | 0.22 | **0.35** `[0.120, 0.880, 0.320]` | Diagnostic | Exact MuJoCo mass-bearing packaging blocks (`04_Mass_Packaging_And_Sites`, inspection GLB only) |
| `MAT_Nevaldi_Vector_Cyan` | `BLEND` | 0.000 | 0.200 | 0.72 | **2.20** `[0.020, 0.920, 0.840]` | Diagnostic | `imu_site`, `cg_ref_site`, 4× `lift_*` thrust arrows, 4× `rf_*` sensor cones (inspection GLB only) |

### 1.2 Packed 1024×1024 PBR texture manifest (`tools/nevaldi/generate_textures.py`)

All 12 PNG textures are packed directly inside both `.blend` masters (`bpy.ops.file.pack_all()`) and embedded into all three `.glb` exports.

| Texture file | Size (bytes) | SHA-256 |
| --- | ---: | --- |
| `assets/derived/nevaldi/textures/teal_carbon_albedo.png` | 1,164,358 | `deb4f830f314737b4edea38a63074c8631895e164c685f32d8ddae06af52e44d` |
| `assets/derived/nevaldi/textures/teal_carbon_matte_albedo.png` | 936,972 | `97b266f1513438e6fbfd325db4a7129a4d8de94e57801cb1ba044551bc086266` |
| `assets/derived/nevaldi/textures/teal_carbon_roughness.png` | 175,565 | `e307a65c0faac2b3b64ddfbf8e72c7146ea830b0a8347d8980406e865187bf41` |
| `assets/derived/nevaldi/textures/teal_carbon_bump.png` | 8,596 | `a559845d702d41964ded44a1aad1b3c38810d0966f3f797c859317e6b3079442` |
| `assets/derived/nevaldi/textures/gunmetal_teal_albedo.png` | 244,460 | `3280b8794c8fefe04034b4751e75806bef28aa49551bb6610a05c0c3f2fb2350` |
| `assets/derived/nevaldi/textures/gunmetal_teal_roughness.png` | 66,010 | `da61f5e8a4f81e2426322419e3310358ac013f8aee57404efc84e9d02aef8dc1` |
| `assets/derived/nevaldi/textures/gunmetal_teal_bump.png` | 95,460 | `ca1894d160185b302ba72dc21e4743de614e76a288d07240bef677961948a8f1` |
| `assets/derived/nevaldi/textures/alcantara_seat_albedo.png` | 956,099 | `63456f061e96ba5d5610e5778aadb1e847933ff7d4343ad49816edf904300062` |
| `assets/derived/nevaldi/textures/alcantara_seat_bump.png` | 965,532 | `23b8191c5e19e6d845db58bc03590bcb5491856799ccd0e8e5fec6d8ff69e52b` |
| `assets/derived/nevaldi/textures/tyre_rubber_albedo.png` | 826,490 | `d6e8bf2a89f6b58b2138d0756eba5c2f9c99636a2400f38995fec0311a37d828` |
| `assets/derived/nevaldi/textures/tyre_rubber_bump.png` | 608,369 | `38bc64c9caa8c50cc7168f1cfc0a9ff9d1b8501daf96380e9c4232269c49a666` |
| `assets/derived/nevaldi/textures/branding_decal_vtx_nevaldi.png` | 141,326 | `9d791a79fcc797d6b51cecf68f716b92e2e5efd2bdaa54810335794cf6df9fae` |

---

## 2. Candidate structural engineering materials (datasheet benchmarks)

These material benchmarks support structural mass plausibility and future R0.2 FEA sizing. In R0.1 MuJoCo physics, all airframe/fork/swingarm bodies are treated as **rigid bodies** with geometry-derived inertia; structural elasticity and failure fracture are not yet simulated.

| Candidate material | Intended Nevaldi subsystem | Key verified mechanical properties | Primary reference | Status |
| --- | --- | --- | --- | --- |
| **Torayca® T800H CFRP / Toughened Epoxy** (2×2 twill + UD spars) | Monocoque structural spine, aero nose/tail fairing, lift-duct shrouds, hubless rim carrier | **Fiber:** $\rho = 1,810\text{ kg/m}^3$, $E = 294\text{ GPa}$, $\sigma_{\text{UTS}} = 5,490\text{ MPa}$, $\varepsilon_u = 1.9\%$.<br>**UD composite:** $E_1 = 160\text{ GPa}$, $\sigma_{1,t} = 2,840\text{ MPa}$, $\sigma_{1,c} = 1,570\text{ MPa}$, ILSS $= 110\text{ MPa}$. *(Quasi-isotropic shell knockdown ~55–70 GPa.)* | [M01](RESEARCH_AND_SOURCES.md#5-structural-material-datasheets-not_selected) (Toray CFE T800H Datasheet) | `SOURCE_VERIFIED` / `NOT_SELECTED` |
| **Ti-6Al-4V Grade 5 (UNS R56400)** (annealed AMS 4911 / AMS 4928 / ASTM B348) | Brushed gunmetal cheek structural chevrons, rear swingarm blades, steering-head yoke inserts, lift-station load frames | $\rho = 4,430\text{ kg/m}^3$, $E \approx 113.8\text{ GPa}$ (107–122 GPa), $\sigma_y \ge 828\text{ MPa}$ (typ. 880 MPa), $\sigma_{\text{UTS}} \ge 895\text{ MPa}$ (typ. 940–950 MPa), Elong. $\ge 10\%$, $\nu \approx 0.34$. | [M02](RESEARCH_AND_SOURCES.md#5-structural-material-datasheets-not_selected) (ASTM B265/B348, AMS 4911/4928) | `SOURCE_VERIFIED` / `NOT_SELECTED` |
| **7075-T6 / T651 Aluminum (UNS A97075)** (AMS 4045 / ASTM B209) | CNC upper/lower triple clamps, telescopic fork lowers, hubless stator/bearing race housings, brake caliper carriers | $\rho = 2,810\text{ kg/m}^3$, $E \approx 71.7\text{ GPa}$, typ. $\sigma_y \approx 503\text{ MPa}$, typ. $\sigma_{\text{UTS}} \approx 572\text{ MPa}$. Type III hard anodize for wear/corrosion protection. | [M03](RESEARCH_AND_SOURCES.md#5-structural-material-datasheets-not_selected) (ASM / AMS 4045) | `SOURCE_VERIFIED` / `NOT_SELECTED` |
| **High-Grip Sport Motorcycle Tyre Compound** (radial steel/aramid belted) | Front & rear crowned tyres (`nv001`: 220/300 mm W; `drawing_r01`: 180/260 mm W) | Modelled contact friction $\mu_{\text{slide}} = 1.20$ (tyre) / $1.15$ (tarmac), torsional $\mu_{\text{spin}} = 0.018$, rolling $\mu_{\text{roll}} = 0.006$; rolling resistance $C_{rr} = 0.015$. | [R04](RESEARCH_AND_SOURCES.md#3-motorcycle-steering-kinematics-stability--tyre-camber-dynamics) | `SYNTHETIC_UNVALIDATED` (Pacejka curves `UNKNOWN`) |
| **Ultra-High-Power 21700 Li-Ion Cell Benchmark** (Molicel INR-21700-P50B reference) | Central chassis HV battery bay (`mass_battery_pack`: 44.0 kg `nv001` / 48.093 kg `drawing_r01`) | Cell: 257–265 Wh/kg, 60 A (12 C continuous), ~12.8 mΩ, ~3,086 W/kg. **Note:** Pack-level output (~102–111 kW continuous) is **insufficient** for continuous ~300–325 kW OGE hover; see [Feasibility Audit](RESEARCH_AND_SOURCES.md#honest-energy--c-rate-feasibility-gap-derived-from-b01--r05--n01n02). | [B01](RESEARCH_AND_SOURCES.md#6-high-c-rate-evtol-battery-benchmarks--honest-feasibility-audit) (Molicel P50B) | `SOURCE_VERIFIED` / `SOURCE_EXTERNAL` / `NOT_SELECTED` |
| **Alcantara® Micro-Suede + Closed-Cell Foam** | Sculpted low saddle & lumbar bolster | Non-structural ergonomic trim; friction grip for tucked sport riding posture. | Option 1 visual spec ([N03](RESEARCH_AND_SOURCES.md#1-repository--project-primary-sources-actual_repo_sources)) | `SYNTHETIC_UNVALIDATED` |

---

## 3. Component register (VTX `SYNTHETIC_COMPONENTS.md` schema)

Each modeled R0.1 vehicle subsystem is registered below with exact compiled SI masses, centroids, limits, response dynamics, power accounting, and unmodelled fault/gap disclosures verified directly against `inputs/nevaldi/nevaldi_physics_register.json` (`nevaldi-physics-register-1`).

### 3.1 Structural & mass-bearing assemblies

| Component ID | Kind | Status | Mass `nv001` / `drawing_r01` (kg) | Body & local centroid `r_body_m` (VTX Z-up) | Geometry used for derived inertia | Notes & unknowns |
| --- | --- | --- | ---: | --- | --- | --- |
| `nevaldi.monocoque` | Primary chassis structure | `SYNTHETIC_UNVALIDATED` | `37.000` / `40.443` | `chassis` @ `(0.08, 0.00, 0.62)` | Box half-extents `(0.98, 0.16, 0.16)` m | Exact remainder of vehicle mass budget after packaged subsystems; laminate FEA stiffness `UNKNOWN`. |
| `nevaldi.battery_pack` | Electrical energy storage | `SYNTHETIC_UNVALIDATED` | `44.000` / `48.093` | `chassis` @ `(0.06, 0.00, 0.36)` | Box half-extents `(0.58, 0.13, 0.11)` m | Low-CG central bay; voltage sag, thermal cutoff, and SoC depletion curve not yet coupled to thrust caps. |
| `nevaldi.rear_drivetrain` | Power electronics / inverter / wiring | `SYNTHETIC_UNVALIDATED` | `22.000` / `24.047` | `chassis` @ `(-0.56, 0.00, 0.44)` | Box half-extents `(0.26, 0.14, 0.12)` m | Represents HV inverter, DC-DC, wiring harness, and rear stator power feed. |
| `nevaldi.lift_pod_{fl,fr,rl,rr}` | 4× Ducted lift modules (hardware mass) | `SYNTHETIC_UNVALIDATED` | `11.000 × 4` (`44.000`) / `12.023 × 4` (`48.092`) | `chassis` @ `lift_stations_xyz_m` (`z = 0.38` `nv001` / `0.48` `drawing_r01`) | Cylinder `R = 0.150 m`, half-height `0.055 m` | 4× Ø0.300 m shrouds + motors + stators; rotor spin inertia & cooling fan mass not separated. |
| `nevaldi.front_steer_upper` | Steering head, triple clamp & handlebars | `SYNTHETIC_UNVALIDATED` | `12.000` / `13.116` | `front_steer` @ `(-0.08, 0.00, 0.04)` | Box `(0.14, 0.353/0.328, 0.08)` m | Mounted on `j_steer` rake hinge (`22.0°`); compiled $I = (0.524, 0.104, 0.577)$ / $(0.498, 0.114, 0.556)\text{ kg}\cdot\text{m}^2$. |
| `nevaldi.front_fork_lower` | Telescopic lower fork & front caliper carrier | `SYNTHETIC_UNVALIDATED` | `7.000` / `7.651` | `front_fork_lower` @ `(0.00, 0.00, 0.08)` | Box `(0.06, 0.14, 0.14)` m | Unsprung front steering/suspension mass sliding along `j_susp_front`; $I = (0.091, 0.054, 0.054)$ / $(0.100, 0.059, 0.059)\text{ kg}\cdot\text{m}^2$. |
| `nevaldi.front_wheel` | Hubless front orbital rim + pneumatic tyre | `PROPOSAL_R01` | `17.000` / `18.581` | `front_wheel` @ `(0.00, 0.00, 0.00)` | Ellipsoid `(0.38/0.42, 0.11/0.09, 0.38/0.42)` m | Mass-bearing **and** road-contacting (`col_front_tyre`); $I = (0.532, 0.982, 0.532)$ / $(0.686, 1.311, 0.686)\text{ kg}\cdot\text{m}^2$ + `armature="0.06"`. |
| `nevaldi.rear_swingarm` | Rear diagonal swingarm & stator carrier | `SYNTHETIC_UNVALIDATED` | `9.000` / `9.837` | `rear_swingarm` @ `(0.28, 0.00, 0.02)` | Box `(0.30, 0.18, 0.06)` m | Unsprung rear carrier sliding along vertical `j_susp_rear`; $I = (0.108, 0.281, 0.367)$ / $(0.118, 0.307, 0.401)\text{ kg}\cdot\text{m}^2$. |
| `nevaldi.rear_wheel` | Hubless rear Donut-motor rotor + tyre | `PROPOSAL_R01` | `23.000` / `25.140` | `rear_wheel` @ `(0.00, 0.00, 0.00)` | Ellipsoid `(0.41/0.42, 0.15/0.13, 0.41/0.42)` m | Mass-bearing **and** road-contacting (`col_rear_tyre`); $I = (0.877, 1.547, 0.877)$ / $(0.972, 1.774, 0.972)\text{ kg}\cdot\text{m}^2$ + `armature="0.08"`. |
| `nevaldi.reference_rider` | Articulated 1.85 m rider (7 segments) | `PROPOSAL_R01` | `85.000` / `85.000` (0 unoccupied) | `chassis` (pelvis 26, torso 34, helmet 7, legs 2×6, arms 2×3 kg) | 6 capsules + 1 sphere (`mass_rider_*`) | Rigidly coupled to chassis in R0.1; active rider body-shift dynamics `UNKNOWN`. |

### 3.2 Actuators, propulsion & suspension components

| Component ID | Category (`SYNTHETIC_COMPONENTS.md`) | MuJoCo entity | Status | Limits (SI) | Response / dynamics | Power & energy accounting | Known R0.1 limitations / unmodelled faults |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `nevaldi.act_steer` | Rotary actuator (steering servo) | `position` on `j_steer` | `SYNTHETIC_UNVALIDATED` | Lock: `±28.0°` (`nv001`) / `±24.0°` (`drawing_r01`); force: `±380 N·m`; speed-scheduled ceiling down to `±4°` | `kp = 1800 N·m/rad`, `kv = 110 N·m·s/rad`; joint `damping = 6.0`, `armature = 0.04 kg·m²` | Steering servo electrical draw omitted from energy ledger (minor vs propulsion) | No steering-column compliance or hydraulic steering damper nonlinear blow-off. |
| `nevaldi.susp_front` | Passive linear suspension | `slide` joint `j_susp_front` | `SYNTHETIC_UNVALIDATED` | Stroke: `−0.055 .. +0.095 m` along 22° rake axis (`[-0.3746, 0, +0.9272]`) | `k = 34,000 N/m`, `c = 2,400 N·s/m`; `springref` exact-trimmed (`-0.03237` / `-0.03338 m` occ) | Passive spring/damper dissipation | Linear symmetric rebound/compression damping (no progressive bottom-out bump-stop curve). |
| `nevaldi.susp_rear` | Passive linear suspension | `slide` joint `j_susp_rear` | `SYNTHETIC_UNVALIDATED` | Stroke: `−0.055 .. +0.095 m` vertical (`[0, 0, 1]`) | `k = 38,000 N/m`, `c = 2,600 N·s/m`; `springref` exact-trimmed (`-0.03173` / `-0.03460 m` occ) | Passive spring/damper dissipation | Vertical slide approximation rather than true pivoting swingarm arc. |
| `nevaldi.act_rear_drive` | Rotary traction & regen/brake motor | `motor` on `j_rear_wheel` | `SYNTHETIC_UNVALIDATED` | `nv001`: `+980 / −550 N·m`, `P_max = 260 kW`; `drawing_r01`: `+1,080 / −600 N·m`, `P_max = 280 kW` *(upgraded from 680/720 N·m draft in BUG-03 fix to match Verge TS class & Proving Apron 850 m feed)* | Power hyperbola `|τ| ≤ P_max / max(|ω|, 1)`; bearing damping `0.005 N·m·s/rad`; 12% TCS slip ceiling; inhibited off ground; spin-matched before touchdown | `P_wheel = max(0, τ·ω_r)`; bus draw `P_wheel / 0.90` when on ground | No stator thermal derating, no regenerative energy credit back to battery ledger, no back-EMF voltage sag. |
| `nevaldi.act_front_brake` | Rotary friction brake | `motor` on `j_front_wheel` | `SYNTHETIC_UNVALIDATED` | `±900 N·m` (`nv001`) / `±960 N·m` (`drawing_r01`); controller enforces brake-only sign opposing `ω_f` | 65/35 F/R brake split, ABS reduces torque to 25% if wheel speed drops >14% below ground speed; bearing damping `0.005 N·m·s/rad` | Friction heat dissipated (zero electrical energy) | No disc thermal fade or hydraulic pressure ramp lag. |
| `nevaldi.act_balance_roll` | Bounded low-speed balance assist | `general` on `cg_ref_site` (`gear="0 0 0 1 0 0"`) | `SYNTHETIC_UNVALIDATED` | `±450 N·m` roll torque; active `|v| < 6.0 m/s` (full `≤ 2.5 m/s`, linear fade to **strictly `0.0 N·m` at `≥ 6.0 m/s`**) | Roll PD: `−950·(φ − φ_ref) − 210·p` scaled by fade and `(1 − hover_blend)` | Reaction-wheel / gyroscopic stabilizer placeholder; electrical draw not tallied | Provisional stand-in for rider foot-down / CMG low-speed balancing; verified `0.0 N·m` at speed in G03. |
| `nevaldi.act_lift_{fl,fr,rl,rr}` | 4× Rotating propulsors (lift stations) | `general` on `lift_{fl,fr,rl,rr}` (`gear="0 0 1 0 0 0"`) | `SYNTHETIC_UNVALIDATED` | Per-station `0 .. 1,000 N` (`nv001`, 4,000 N sum) or `0 .. 1,050 N` (`drawing_r01`, 4,200 N sum) | `dyntype="filterexact"`, time constant `τ = 0.06 s`; allocated via CG-calibrated Moore–Penrose pseudoinverse `B⁺` | Open-disk momentum theory `P_ideal = Σ T_i^(3/2)/√(2ρA_i)` with `A_i = 0.07069 m²`, `P_bus = P_ideal / 0.65` | No fan RPM/blade-element map, no rotor gyroscopic coupling, no edgewise lip separation drag/pitching moment, no single-fan-out fault test yet. |
| `nevaldi.act_hover_surge` | Horizontal hover vector thruster | `general` on `hover_thrust_site` (`gear="1 0 0 0 0 0"`) | `SYNTHETIC_UNVALIDATED` | `−1,200 .. +1,800 N`; **strictly zero in ROAD mode**; hover speed cap `60 m/s` | `dyntype="filterexact"`, `τ = 0.08 s`; aero feedforward + `220·(v_ref − v_fwd)` | `P_surge = |F·v_fwd| + 0.15·|F|·√(|F|/(2ρ·0.08))` divided by `η = 0.65` | Provisional louver/vectored-nozzle abstraction; not yet coupled to vertical lift vector cosine loss. |
| `nevaldi.act_hover_yaw` | Hover yaw reaction/vane torque | `general` on `hover_thrust_site` (`gear="0 0 0 0 0 1"`) | `SYNTHETIC_UNVALIDATED` | `±350 N·m`; **strictly zero in ROAD mode** | `dyntype="filterexact"`, `τ = 0.06 s`; yaw-rate P gain `260 N·m/(rad/s)` | Included within bus margin (minor vs lift) | Placeholder for differential duct exit vanes or counter-rotating fan torque differential. |

### 3.3 Sensor suite

| Component ID | MuJoCo sensor(s) | Attachment site / joint | Characteristics | Status |
| --- | --- | --- | --- | --- |
| `nevaldi.imu` | `sens_pos`, `sens_quat`, `sens_linvel`, `sens_angvel`, `sens_accel`, `sens_gyro` | `imu_site` at `(0, 0, seat_height_m)` on `chassis` | Ideal noise-free 400 Hz readings in R0.1 baseline | `SYNTHETIC_UNVALIDATED` (sensor noise/latency `UNKNOWN`) |
| `nevaldi.rangefinders` | `sens_rf_fl`, `sens_rf_fr`, `sens_rf_rl`, `sens_rf_rr` | `rf_{fl,fr,rl,rr}` pointing `[0, 0, -1]`, outside wheel tracks | Optical/radar downward clearance sensors, `cutoff = 6.0 m`; triggers `SAFE_DESCENT` if all four lose surface return in hover | `SYNTHETIC_UNVALIDATED` |
| `nevaldi.joint_encoders` | `sens_steer_pos`, `sens_susp_f`, `sens_susp_r`, `sens_wheel_f_vel`, `sens_wheel_r_vel` | `j_steer`, `j_susp_front`, `j_susp_rear`, `j_front_wheel`, `j_rear_wheel` | Exact joint position (rad / m) and angular velocity (rad/s) at 400 Hz | `SYNTHETIC_UNVALIDATED` |

---

## 4. What evidence is required to upgrade R0.1 components

Per [SYNTHETIC_COMPONENTS.md](../phantom/SYNTHETIC_COMPONENTS.md), upgrading any `SYNTHETIC_UNVALIDATED` entry to `MANUFACTURER_DOCUMENTED` or `MEASURED` requires:

1. **Propulsion & Energy:** Selected fan/motor/ESC vendor curve (thrust vs RPM vs inflow speed vs shaft power vs thermal limit) and a battery pack architecture capable of sustaining hover discharge current and thermal rejection without exceeding cell voltage/temperature bounds.
2. **Tyres & Chassis:** Bench-measured Pacejka MF-MCTyre curves for the chosen wide-section hubless tyre sizes, plus CAD-verified structural FEA on the CFRP monocoque, Ti-6Al-4V swingarm/chevrons, and perimeter hubless wheel bearings.
3. **Aerodynamics:** Full-vehicle CFD (with articulated 1.85 m rider) quantifying road `CdA`, lift/pitch moment up to 100 m/s, and hover duct inlet/outlet recirculation and edgewise pitching moments.
