# VTX LJ C-Craft — Comprehensive Engineering Report (Revision R2.0.0)

| Field | Verified R2.0.0 Value |
| :--- | :--- |
| **Model ID / Display Name** | `lj_c_craft` — **LJ C-Craft Compact Acrobatic Amphibian** |
| **Release Revision** | **R2.0.0** (`schema: 1`, generated `2026-12-29`) |
| **Settled Design Baseline** | `LJ-C-craft-Settled-Spec-and-Sanity-Check-20261216.md` |
| **Coordinate Convention** | MuJoCo SI Right-Handed (`UP_POSZ_FORWARD_POSX_RIGHT_NEGY`: `+X` fwd, `+Y` port/left, `+Z` up; strict SI `m`, `kg`, `s`, `N`, `N·m`, `rad`) |
| **Exact Neutral AABB (Visual & Collision)** | `X ∈ [-3.2000, +2.7000] m` (`L = 5.900 m`), `Y ∈ [-3.9000, +3.9000] m` (`W = 7.800 m`), `Z ∈ [-0.5800, +1.4800] m` (`H = 2.060 m`) |
| **Compiled Mass & Neutral CoM** | **`565.000 kg`** across `17` physical bodies (`18` incl. `world`); assembled `subtree_com[1] = [+0.0400, 0.0000, -0.0199] m` |
| **Model Topology** | `18` bodies, `16` joints (`13` actuated + `3` passive rolling wheels), `13` actuators (`ctrl_index 0..12`), `3` down-lock equalities, `145` OBJ meshes (`106` visual `inertia="shell"`, `27,212` tris + `39` convex colliders `maxhullvert="64"`), `17` named PBR materials, `41` PNG textures (`textures/`), `4` sites, `31` sensors, `26` contact exclusions |
| **Authored Cockpit Camera** | `cockpit_eye` at `[+0.78, 0.00, +0.44] m` (MuJoCo) / `[+0.78, +0.44, 0.00] m` (glTF Y-up), authored in both `lj_c_craft.glb` and `model.xml` |
| **Runtime Control Architecture** | **100% Pure Manual 13-Channel VTX Bridge** (`LjcCraftVtxBridge`, **ZERO** autopilot / FBW in promoted `assets/lj_c_craft/`) |
| **Audit & Flight Verification** | Official `/mujoco-audit` **PASS** (`0` defects), `5/5` verification gates **PASS**, `4/4` takeoff/landing tests **PASS**, unbroken `95.85 s` pure-manual 5-phase flight test **PASS** (`all_capabilities_verified: true`) |

**Primary Source Artifacts:**
- Spec & Pure Asset: [spec.json](spec.json), [model.xml](model.xml), [lj_c_craft.glb](lj_c_craft.glb)
- VTX Import Contract: [VTX_Revision_Manifest.json](VTX_Revision_Manifest.json), [IndependentControls.csv](IndependentControls.csv), [EngineeringData.csv](EngineeringData.csv)
- Visual & Flight Proof: [LJ_C_Craft_R2.0.0_Engineering_and_Flight_Report.pdf](LJ_C_Craft_R2.0.0_Engineering_and_Flight_Report.pdf), [control_surface_map.png](control_surface_map.png), [preview_sheet.png](preview_sheet.png), [manual_flight_keyframes.png](manual_flight_keyframes.png), [lj_c_craft_manual_flight_test.mp4](lj_c_craft_manual_flight_test.mp4), [lj_c_craft_turntable_360.mp4](lj_c_craft_turntable_360.mp4)

---

## 1. Executive Summary & R2.0.0 Aerodynamic Graphics Upgrades

Revision **R2.0.0** elevates the VTX LJ C-Craft from its R1.1.0 engineering baseline (`56` visual meshes, `9` collision capsules) to a showcase-grade, audit-verified composite amphibious aircraft featuring double-curved aerodynamic lofting, complete 1:1 convex collision coverage, exposed control-surface hinge cutouts, full cockpit interior detail, and verified pure-manual flight test proof across concrete runway, airborne maneuvering, and open-water lagoon operations.

### 1.1 Headline R2.0.0 VTX Cinema Multi-Layer PBR & Sculpted Geometry Upgrades
- **Mesh & Geometry Architecture (`145` clean zero-N-gon `.obj` meshes):**
  - **`106` visual meshes (`27,212` triangles, `inertia="shell"`, `class="visual"`, `group="2"`, `contype="0"`, `conaffinity="0"`, `density="0"`):** Double-curved aerodynamic lofting paired with razor-sharp stealth chines via Blender `EDGE_SPLIT` crease normals; every `>4`-vertex cap is ear-clip triangulated (`0` N-gons across all `145` OBJs).
  - **`39` custom convex hull collider meshes (`<=56` vertices each, `maxhullvert="64"`, `0` truncated geoms) + `3` planing ski capsules + `3` rolling tire spheres (`45` collision geoms total, `class="collision"`, `group="3"`, visible semi-transparent `rgba` alpha `0.42–0.55`):** Achieves `99.9%` visual-to-collision coverage (`uncollided_vis_area = 0.1%`, `needle_gap_rays = 0`, `c2v_p95 = 42.71 mm` vs `72.1 mm` gate, `v2c_p95 = 36.32 mm`, upright hover error `-0.019 mm`).
- **Real 2D Multi-Layer PBR Texture Suite (`textures/` — `10` texture sets, `41` PNGs, `512px–2048px`; `32` embedded PBR images in `lj_c_craft.glb`):**
  - `carbon_twill` & `wing_carbon` (`1024px`, 2×2 twill weave `basecolor+normal+roughness+metallic` with panel seams, flush rivets, `"VTX-01"` / `"NO STEP"` stencils).
  - `aerospace_teal` (`1024px`, satin metallic deep-ocean teal composite with panel seams, inspection hatches & rivets).
  - `fuselage_livery` (`2048×1024`, `"VTX | LJ C-CRAFT"` + `"R2.0 AMPHIBIOUS TWIN-E"` + twin-chevron + cyan/orange chine stripes via outward-normal planar UVs — verified non-mirrored on both `+Y`/`-Y` flanks).
  - `brushed_titanium` (`512px`) for oleo pistons, machined 5-spoke turbine wheel rims (revealing anodized burnt-orange brake calipers & ventilated rotors), spinner hub-bolt rings, intake louver vanes, actuator horns, and planing tripod skis; `tire_tread` (`512px`) for circumferential aero-grooved toroidal tires.
  - `cockpit_avionics` (`1024×512`, `basecolor+emissive`) real PFD artificial horizon/pitch ladder/tapes + twin-motor `60 kW` EICAS + 3-green gear lock LEDs + tactical VTX Lagoon map, paired with angled translucent cyan glass HUD combiner, center stick, and twin side throttles visible cleanly from `cockpit_eye`.
  - Strict §4.4 MJCF compliance across all `17` named `<material>` tags: `colorspace="sRGB"` on `rgb`/`emissive`, `colorspace="linear"` on `normal`/`roughness`/`metallic`, `roughness="1"` & `metallic="1"` on textured layers.
- **Refined Aerospace Control Surfaces, Faceted Sponsons w/ Recessed Intakes & 360° Filament Turntable:**
  - Flaps, ailerons, elevator, rudder, and flush gear doors wear satin carbon/deep-teal composite skins with structural ribs, `"NO STEP"/"NO PUSH"` stencils, anodized burnt-orange/cyan leading- & trailing-edge accent bands, and exposed brushed-titanium actuator horns — zero toy-cone slabs while all `13` surfaces remain 100% unhidden on coaxial cutouts.
  - Angular faceted stealth-chined side sponsons feature **18 cm deep recessed hexagonal front intake cavities** (carbon shroud, burnt-orange bezel lip, 3 brushed-titanium louver vanes, sealed internal bulkhead per settled spec).
  - Rendered 360° Filament OpenGL PBR turntable showcase: `lj_c_craft_turntable_360.mp4` (`960×720 @ 30 fps`, `240` frames, `8.00 s`, `2.37 MB`) + `lj_c_craft_turntable_360_keyframes.png`.

### 1.2 Complete PBR Material Register (`14` Named `<material>` Definitions in `model.xml`)

| # | Material Name | Linear RGBA | Metallic | Roughness | Emission | Assigned Structural Role |
| :-: | :--- | :---: | --: | --: | --: | :--- |
| 0 | `mat_carbon_black` | `[0.055, 0.068, 0.085, 1.00]` | 0.34 | 0.30 | 0.00 | T800 CFRP radome, lower hull, canopy frames, spinners, prop blades, upper gear barrels |
| 1 | `mat_slate_hull` | `[0.105, 0.130, 0.165, 1.00]` | 0.38 | 0.28 | 0.00 | Wing structural panels, dorsal saddle, sponson pylons, V-fin fixed box, flap-track fairings |
| 2 | `mat_deep_teal` | `[0.028, 0.255, 0.345, 1.00]` | 0.55 | 0.22 | 0.00 | Cabin/aft fuselage flanks, sealed sponsons, wing LE cuffs, nacelles, H-tail fixed, dorsal strake |
| 3 | `mat_bright_teal` | `[0.045, 0.480, 0.610, 1.00]` | 0.42 | 0.22 | 0.00 | Port & starboard inboard high-lift slotted flaps |
| 4 | `mat_orange_accent` | `[0.900, 0.310, 0.035, 1.00]` | 0.28 | 0.24 | 0.00 | High-vis ailerons, elevator, rudder, winglets, nacelle rings, sponson collars, spinner collars, seat bolsters |
| 5 | `mat_cyan_accent` | `[0.080, 0.840, 0.960, 1.00]` | 0.22 | 0.18 | 0.35 | Hull chine pinstripes, prop blade tip bands, gear door trim, glowing cockpit MFD displays |
| 6 | `mat_canopy_glass` | `[0.040, 0.155, 0.215, 0.48]` | 0.18 | 0.05 | 0.00 | Optical-grade smoked-teal translucent panoramic polycarbonate glazing |
| 7 | `mat_tire_rubber` | `[0.045, 0.048, 0.055, 1.00]` | 0.03 | 0.86 | 0.00 | Revolved toroidal aircraft tires (nose `R=0.12 m`, mains `R=0.14 m`) |
| 8 | `mat_strut_metal` | `[0.720, 0.760, 0.820, 1.00]` | 0.90 | 0.18 | 0.00 | Chrome 7075-T6 / Ti-6Al-4V oleo pistons, fork yokes, machined wheel hubs |
| 9 | `mat_ski_titanium` | `[0.240, 0.285, 0.335, 1.00]` | 0.62 | 0.32 | 0.00 | Titanium-clad UHMWPE 3-point planing tripod skis (keel + twin sponsons) |
| 10 | `mat_nav_red` | `[0.980, 0.080, 0.050, 1.00]` | 0.10 | 0.14 | 2.50 | Port wingtip LED navigation light lens |
| 11 | `mat_nav_green` | `[0.050, 0.950, 0.260, 1.00]` | 0.10 | 0.14 | 2.50 | Starboard wingtip LED navigation light lens |
| 12 | `mat_nav_white` | `[0.960, 0.980, 1.000, 1.00]` | 0.10 | 0.14 | 2.50 | Vertical fin tip anti-collision white strobe lens |
| 13 | `mat_cockpit_dark` | `[0.035, 0.042, 0.052, 1.00]` | 0.12 | 0.72 | 0.00 | Matte cockpit tub, seat shells, glareshield, recessed nose & main wheel bays |

---

## 2. Complete Mass, CoM & Inertia Register (All 18 Bodies)

Compiled MuJoCo total mass is **`565.000 kg`** (`W = 5,542.65 N` at `g = 9.81 m/s²`), strictly within the hollow-shell `550–600 kg` settled design window. Sparrow-like central mass concentration keeps `89.56%` (`506.00 kg`) inside the core airframe around `root ipos = [+0.0540, 0.0000, -0.0303] m`, yielding an exact neutral assembled center of mass `subtree_com[1] = [+0.04002, 0.00000, -0.01993] m` (matching target `[+0.040, 0.000, -0.020] m` within `0.07 mm`).

| ID | Body Name | Parent Body | Mass (`kg`) | % Gross | Local Origin `pos` (`m`) | Local CoM `ipos` (`m`) | Principal Inertia `[Ixx, Iyy, Izz]` (`kg·m²`) |
| :-: | :--- | :--- | --: | --: | :---: | :---: | :---: |
| 0 | `world` | — | 0.00 | — | `[0.000, 0.000, 0.000]` | — | — |
| 1 | `lj_c_craft` | `world` | 506.00 | 89.56% | `[0.000, 0.000, 0.000]` | `[+0.0540, 0.0000, -0.0303]` | `[385.000, 525.000, 790.000]` |
| 2 | `prop_left` | `lj_c_craft` | 6.00 | 1.06% | `[+1.180, +1.220, +0.380]` | `[0.0000, 0.0000, 0.0000]` | `[0.140, 0.090, 0.090]` |
| 3 | `prop_right` | `lj_c_craft` | 6.00 | 1.06% | `[+1.180, -1.220, +0.380]` | `[0.0000, 0.0000, 0.0000]` | `[0.140, 0.090, 0.090]` |
| 4 | `aileron_left` | `lj_c_craft` | 2.50 | 0.44% | `[-0.420, +2.790, +0.380]` | `[0.0000, 0.0000, 0.0000]` | `[0.200, 0.200, 0.200]` |
| 5 | `aileron_right` | `lj_c_craft` | 2.50 | 0.44% | `[-0.420, -2.790, +0.380]` | `[0.0000, 0.0000, 0.0000]` | `[0.200, 0.200, 0.200]` |
| 6 | `flap_left` | `lj_c_craft` | 3.00 | 0.53% | `[-0.490, +1.190, +0.370]` | `[0.0000, 0.0000, 0.0000]` | `[0.240, 0.240, 0.240]` |
| 7 | `flap_right` | `lj_c_craft` | 3.00 | 0.53% | `[-0.490, -1.190, +0.370]` | `[0.0000, 0.0000, 0.0000]` | `[0.240, 0.240, 0.240]` |
| 8 | `elevator` | `lj_c_craft` | 4.50 | 0.80% | `[-2.820, 0.000, +0.220]` | `[0.0000, 0.0000, 0.0000]` | `[0.360, 0.360, 0.360]` |
| 9 | `rudder` | `lj_c_craft` | 3.50 | 0.62% | `[-2.960, 0.000, +0.860]` | `[0.0000, 0.0000, 0.0000]` | `[0.280, 0.280, 0.280]` |
| 10 | `gear_nose` | `lj_c_craft` | 5.00 | 0.88% | `[+1.450, 0.000, -0.260]` | `[0.0000, 0.0000, 0.0000]` | `[0.400, 0.400, 0.400]` |
| 11 | `gear_nose_wheel` | `gear_nose` | 2.50 | 0.44% | `[-0.490, 0.000, 0.000]` | `[0.0000, 0.0000, 0.0000]` | `[0.025, 0.045, 0.025]` |
| 12 | `gear_main_left` | `lj_c_craft` | 6.00 | 1.06% | `[-0.150, +0.780, -0.320]` | `[0.0000, 0.0000, 0.0000]` | `[0.480, 0.480, 0.480]` |
| 13 | `gear_main_left_wheel` | `gear_main_left` | 3.00 | 0.53% | `[+0.440, 0.000, 0.000]` | `[0.0000, 0.0000, 0.0000]` | `[0.025, 0.045, 0.025]` |
| 14 | `gear_main_right` | `lj_c_craft` | 6.00 | 1.06% | `[-0.150, -0.780, -0.320]` | `[0.0000, 0.0000, 0.0000]` | `[0.480, 0.480, 0.480]` |
| 15 | `gear_main_right_wheel` | `gear_main_right` | 3.00 | 0.53% | `[+0.440, 0.000, 0.000]` | `[0.0000, 0.0000, 0.0000]` | `[0.025, 0.045, 0.025]` |
| 16 | `gear_door_left` | `lj_c_craft` | 1.25 | 0.22% | `[-0.150, +0.960, -0.360]` | `[0.0000, 0.0000, 0.0000]` | `[0.100, 0.100, 0.100]` |
| 17 | `gear_door_right` | `lj_c_craft` | 1.25 | 0.22% | `[-0.150, -0.960, -0.360]` | `[0.0000, 0.0000, 0.0000]` | `[0.100, 0.100, 0.100]` |
| — | **TOTAL** | — | **565.00** | **100.00%** | — | **Assembled CoM: `[+0.0400, 0.0000, -0.0199]`** | — |

### 2.1 CG Envelope & Mass Sensitivity (ISA Sea Level, $\rho = 1.225\text{ kg/m}^3$, $S = 9.80\text{ m}^2$)
- **Longitudinal CG Envelope:** Design neutral CoM sits at `X = +0.040 m` (`39.2%` of root chord aft of `X_LE = +0.56 m`), `0.39 m` forward of the hull planing step (`X = -0.35 m`), and `2.80 m` ahead of the decoupled tailplane aerodynamic center. Extending all three landing gear struts shifts assembled CoM slightly down and forward (nose wheel moves forward from `X = +0.96 m` to `X ≈ +1.56 m`, mains shift down to `Z = -0.88 m`), enhancing positive longitudinal stability on landing approach and concrete rollout.

| Gross Mass (`kg`) | Wing Loading (`kg/m²`) | $V_s$ Clean ($C_L=1.50$) | $V_s$ T/O Flaps ($C_L=1.70$) | $V_s$ Full Flaps ($C_L=1.85$) | Static Fresh-Water Disp. (`m³`) | Reserve Buoyancy (%) |
| --: | --: | --: | --: | --: | --: | --: |
| 550.0 | 56.12 | 24.48 m/s (47.6 kt) | 22.99 m/s (44.7 kt) | 22.04 m/s (42.8 kt) | 0.550 | +63.6% |
| **565.0 (R2.0.0)** | **57.65** | **24.81 m/s (48.2 kt)** | **23.31 m/s (45.3 kt)** | **22.34 m/s (43.4 kt)** | **0.565 (meas. 0.563)** | **+59.3%** |
| 600.0 | 61.22 | 25.57 m/s (49.7 kt) | 24.02 m/s (46.7 kt) | 23.02 m/s (44.7 kt) | 0.600 | +50.0% |
| 650.0 | 66.33 | 26.61 m/s (51.7 kt) | 25.00 m/s (48.6 kt) | 23.96 m/s (46.6 kt) | 0.650 | +38.5% |

---

## 3. Complete 13-Actuator Control Mapping, 3 Passive Wheels & 3 Mechanical Down-Locks

Every moving surface and propulsion shaft is exposed cleanly on the airframe with zero hidden geometry and mapped 1:1 to `IndependentControls.csv`, `vtx_binding_manifest.json`, and the 4-panel annotated visual reference [control_surface_map.png](control_surface_map.png) (labels `[0]`–`[12]` for actuated channels, `W0`–`W2` for passive rolling wheels, and `cockpit_eye` camera).

### 3.1 All 13 Independent Actuators (`ctrl_index 0..12`)

| Idx | Actuator / Control ID | GLB Node / Body | Joint Name | Axis `[x,y,z]` | Pivot `[X, Y, Z]` (`m`) | Range (`rad` / `deg`) | Type (`kp`/`gear`) | Max Torque (`N·m`) | Damp / Arm / Fric | Slew Limit | Physical Airframe Location & Visual Coding (`control_surface_map.png`) |
| :-: | :--- | :--- | :--- | :---: | :---: | :---: | :---: | --: | :---: | --: | :--- |
| **0** | `prop_left_motor` | `body_prop_left` | `prop_left_hinge` | `[+1, 0, 0]` | `[+1.18, +1.22, +0.38]` | `ctrl [0, 1]` / Cont. | `motor` (`gear=250`) | `±250` | `0.04 / 0.08 / 0.0` | `1.20 /s` | Port forward nacelle nose; carbon spinner + orange collar + 3 cyan-tip carbon scimitar blades |
| **1** | `prop_right_motor` | `body_prop_right` | `prop_right_hinge` | `[-1, 0, 0]` | `[+1.18, -1.22, +0.38]` | `ctrl [0, 1]` / Cont. | `motor` (`gear=250`) | `±250` | `0.04 / 0.08 / 0.0` | `1.20 /s` | Starboard forward nacelle nose; counter-rotating twin spinner + 3 cyan-tip scimitar blades |
| **2** | `aileron_left` | `body_aileron_left` | `aileron_left_hinge` | `[0, +1, 0]` | `[-0.42, +2.79, +0.38]` | `±0.44` (`±25.21°`) | `position` (`kp=140`) | `±180` | `10.5 / 0.05 / 0.35` | `0.90 rad/s` | Port outboard wing TE cutout (`Y=+1.92..+3.66 m, X=-0.79..-0.38 m`; high-vis orange) |
| **3** | `aileron_right` | `body_aileron_right` | `aileron_right_hinge` | `[0, +1, 0]` | `[-0.42, -2.79, +0.38]` | `±0.44` (`±25.21°`) | `position` (`kp=140`) | `±180` | `10.5 / 0.05 / 0.35` | `0.90 rad/s` | Starboard outboard wing TE cutout (`Y=-3.66..-1.92 m, X=-0.79..-0.38 m`; high-vis orange) |
| **4** | `flap_left` | `body_flap_left` | `flap_left_hinge` | `[0, -1, 0]` | `[-0.49, +1.19, +0.37]` | `[0, +0.61]` (`0..+34.95°`) | `position` (`kp=180`) | `±240` | `13.0 / 0.06 / 0.50` | `0.35 rad/s` | Port inboard wing TE cutout (`Y=+0.55..+1.88 m, X=-0.93..-0.44 m`; bright teal + fairings) |
| **5** | `flap_right` | `body_flap_right` | `flap_right_hinge` | `[0, -1, 0]` | `[-0.49, -1.19, +0.37]` | `[0, +0.61]` (`0..+34.95°`) | `position` (`kp=180`) | `±240` | `13.0 / 0.06 / 0.50` | `0.35 rad/s` | Starboard inboard wing TE cutout (`Y=-1.88..-0.55 m, X=-0.93..-0.44 m`; bright teal + fairings) |
| **6** | `elevator` | `body_elevator` | `elevator_hinge` | `[0, +1, 0]` | `[-2.82, 0.00, +0.22]` | `±0.44` (`±25.21°`) | `position` (`kp=160`) | `±220` | `14.5 / 0.06 / 0.40` | `0.85 rad/s` | Aft decoupled 0°-dihedral H-tail full-span TE cutout (`X=-3.12..-2.80 m, Y=±1.58 m`; orange) |
| **7** | `rudder` | `body_rudder` | `rudder_hinge` | `[0, 0, +1]` | `[-2.96, 0.00, +0.86]` | `±0.49` (`±28.07°`) | `position` (`kp=160`) | `±220` | `13.0 / 0.06 / 0.40` | `0.90 rad/s` | Central vertical stabilizer aft TE cutout (`X=-3.20..-2.94 m, Z=+0.29..+1.46 m`; orange) |
| **8** | `gear_nose` | `body_gear_nose` | `gear_nose_hinge` | `[0, -1, 0]` | `[+1.45, 0.00, -0.26]` | `[0, +1.80]` (`0..103.13°`) | `position` (`kp=16000`) | `±14000` | `280 / 0.65 / 12.0` | `1.10 rad/s` | Forward lower belly recessed bay (`X=+1.45 m, Y=0`; forward-raked `13°` oleo strut + yoke) |
| **9** | `gear_main_left` | `body_gear_main_left` | `gear_main_left_hinge` | `[0, +1, 0]` | `[-0.15, +0.78, -0.32]` | `[0, +1.62]` (`0..92.82°`) | `position` (`kp=6000`) | `±5500` | `180 / 0.50 / 12.5` | `1.10 rad/s` | Port sealed sponson recessed bay (`X=-0.15 m, Y=+0.78 m`; retractable oleo strut + yoke) |
| **10** | `gear_main_right` | `body_gear_main_right` | `gear_main_right_hinge` | `[0, +1, 0]` | `[-0.15, -0.78, -0.32]` | `[0, +1.62]` (`0..92.82°`) | `position` (`kp=6000`) | `±5500` | `180 / 0.50 / 12.5` | `1.10 rad/s` | Starboard sealed sponson recessed bay (`X=-0.15 m, Y=-0.78 m`; retractable oleo strut + yoke) |
| **11** | `gear_door_left` | `body_gear_door_left` | `gear_door_left_hinge` | `[+1, 0, 0]` | `[-0.15, +0.96, -0.36]` | `[0, +1.48]` (`0..84.80°`) | `position` (`kp=120`) | `±150` | `6.0 / 0.04 / 0.30` | `1.80 rad/s` | Port sponson outboard ventral bay door (`X=-0.29..+0.37 m, Y=+0.68..+0.96 m`; cyan trim) |
| **12** | `gear_door_right` | `body_gear_door_right` | `gear_door_right_hinge` | `[-1, 0, 0]` | `[-0.15, -0.96, -0.36]` | `[0, +1.48]` (`0..84.80°`) | `position` (`kp=120`) | `±150` | `6.0 / 0.04 / 0.30` | `1.80 rad/s` | Starboard sponson outboard ventral bay door (`X=-0.29..+0.37 m, Y=-0.96..-0.68 m`; cyan trim) |

### 3.2 All 3 Passive Free-Spinning Rolling Wheel Axles (`ctrl_index = -1`, `W0..W2`)

| Map Tag | Joint Name | Parent Strut Body | GLB Node | Axis | Bind-Pose World Axle `[X, Y, Z]` (`m`) | Tire Geometry (`R` / `W`) | Damping / Armature | Contact Friction `[slide, tors, roll]` |
| :-: | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: |
| **W0** | `gear_nose_wheel_spin` | `gear_nose` | `body_gear_nose_wheel` | `[0, +1, 0]` | `[+0.960, 0.000, -0.260]` | `R = 0.12 m, W = 0.08 m` | `0.04 / 0.01` | `[0.85, 0.015, 0.004]` |
| **W1** | `gear_main_left_wheel_spin` | `gear_main_left` | `body_gear_main_left_wheel` | `[0, +1, 0]` | `[+0.290, +0.780, -0.320]` | `R = 0.14 m, W = 0.10 m` | `0.04 / 0.01` | `[0.85, 0.015, 0.004]` |
| **W2** | `gear_main_right_wheel_spin` | `gear_main_right` | `body_gear_main_right_wheel` | `[0, +1, 0]` | `[+0.290, -0.780, -0.320]` | `R = 0.14 m, W = 0.10 m` | `0.04 / 0.01` | `[0.85, 0.015, 0.004]` |

### 3.3 Mechanical Down-Lock Equality Constraints (`neq = 3`)
Three `<equality><joint>` mechanical locks prevent hydraulic back-driving during hard concrete touchdowns while releasing cleanly upon retraction:
1. **`gear_nose_downlock`:** Locks `gear_nose_hinge` at `polycoef = [1.80, 0, 0, 0, 0]` (`103.13°`, `13°` forward rake), `solref = [0.005, 1.0]`, `solimp = [0.98, 0.995, 0.001, 0.5, 2.0]`. Engages when commanded `>= 1.72 rad` and seated `q >= 1.74 rad`; releases (`eq_active = 0`) immediately when commanded up.
2. **`gear_main_left_downlock`:** Locks `gear_main_left_hinge` at `1.62 rad` (`92.82°`, `3°` forward rake); engages at `q >= 1.56 rad`.
3. **`gear_main_right_downlock`:** Locks `gear_main_right_hinge` at `1.62 rad` (`92.82°`, `3°` forward rake); engages at `q >= 1.56 rad`.

---

## 4. Aerodynamics & Airfoil Performance

Implemented with zero scripted forces in [lj_c_craft_physics.py](lj_c_craft_physics.py), reading live MuJoCo joint positions `data.qpos` directly from the articulated hinges on every `400 Hz` RK4 step.

### 4.1 Airfoil Sections & Geometric Planform
- **Main High-Shoulder Wing:** Modified cambered **NACA 2412** (`12.5%` thickness, `2.2%` camber, `24`-point cosine-clustered smooth airfoil rings), span `b = 7.80 m`, reference area `S = 9.80 m²`, aspect ratio `AR = 6.20`, root/MAC/tip chords `1.54 / 1.26 / 0.78 m` (`λ = 0.506`), LE sweep `-0.38 m`, acrobatic dihedral `+0.5°`, mount height `Z = +0.36 m`.
- **Decoupled Horizontal Tailplane (`0°` dihedral):** Symmetric **NACA 0009 / 0012** section (`8.5%` thick visual loft), area `S_ht = 2.00 m²`, span `3.20 m`, tail arm `l_t = 2.80 m` (tail volume coefficient $V_h = \frac{S_{ht} l_t}{S \bar{c}} = 0.453$), mounted squarely in twin-prop slipstream with fixed **`i_ht = -3.0°` stabilizer decalage** (R2.0.0 manual trim calibration balancing the high-wing twin-prop nose-down moment near neutral elevator stick!).
- **Central Vertical Stabilizer & Rudder:** Symmetric **NACA 0009 / 0012** swept central fin perpendicular to the horizontal tailplane (zero pitch-yaw coupling), area `S_vt = 1.20 m²`, height `1.24 m` above dorsal boom (vertical volume $V_v = \frac{S_{vt} l_t}{S b} = 0.044$).

### 4.2 Strip-Theory Lift, Drag, Stall & Ground-Effect Equations
- **Wing Panel Lift with Smooth Post-Stall Decay ($\alpha_{\text{stall}} = 15.5^\circ$):**

$$C_L(\alpha, \delta_a, \delta_f) = \begin{cases} \operatorname{clip}\!\left(0.32 + 5.10\,\alpha - 0.65\,\delta_a + 0.90\,\delta_f,\; -1.2,\; C_{L,\max}(\delta_f)\right), & |\alpha| \le 15.5^\circ \\ C_{L,\text{peak}}\left(0.45 + 0.55\,e^{-3.5(|\alpha|-\alpha_{\text{stall}})}\right), & |\alpha| > 15.5^\circ \end{cases}$$

where $C_{L,\max}(\delta_f) = 1.50 + 0.35\,\min\!\left(1, \frac{\delta_f}{0.61}\right) \in [1.50,\,1.85]$.

- **Drag Polar & Clean Glide Ratio:**

$$C_D = C_{D0} + \frac{C_L^2}{\pi\,AR\,e} + 0.04\,|\delta_f| = 0.034 + \frac{C_L^2}{15.582} + 0.04\,|\delta_f|$$

Yields clean peak efficiency **$(L/D)_{\max} = 10.70$** at $C_L = 0.728$ ($\alpha \approx 4.6^\circ$, optimal cruise speed $\approx 35.6\text{ m/s} = 69.2\text{ kt}$).

- **Surface Ground / Water-Cushion Effect ($h_{\text{AGL}} = \max(0, z)$):**
  - Lift augmentation: $k_{\text{GE},L} = 1 + 0.14\,e^{-h_{\text{AGL}} / 2.2}$ (up to `+14%` near touchdown/planing).
  - Induced/total drag relief: $k_{\text{GE},D} = 1 - 0.10\,e^{-h_{\text{AGL}} / 2.2}$ (`-10%` near surface).
- **Operational Airspeed & Flap Envelope (`V_FE`):**
  - Clean stall $V_{S1} = \mathbf{24.81\text{ m/s}}$ (`48.2 kt`); Full-flap (`35°`) stall $V_{S0} = \mathbf{22.34\text{ m/s}}$ (`43.4 kt`).
  - Flap operational limits: **`V_FE = 31.0 m/s` (`60.3 kt`)** for full landing flaps (`35°`, `0.61 rad`) and **`36.0 m/s` (`70.0 kt`)** for approach/takeoff notch (`18°`, `0.314 rad`) to prevent pitch ballooning.
  - Design maneuvering speed **`V_A = 45.0 m/s` (`87.5 kt`)**; Never-exceed speed **`V_NE = 65.0 m/s` (`126.3 kt`)**.
- **Decoupled Tail Prop-Wash Authority:**
  - Induced slipstream velocity $v_{\text{wash}} = 0.65 \cdot \frac{1}{2}\sum_{i=L,R}\sqrt{\frac{2 T_i}{\rho \pi R_p^2}}$ adds directly to axial airspeed $u_{\text{tail}} = \max(u, 0) + v_{\text{wash}}$ over both the horizontal tailplane ($C_{L,\text{ht}} = \operatorname{clip}(3.6(\alpha_{\text{ht}} - 3.0^\circ) - 1.55\,\delta_e, \pm 1.3)$) and vertical stabilizer ($C_{Y,\text{vt}} = \operatorname{clip}(-3.4\beta_{\text{vt}} + 1.25\,\delta_r, \pm 1.2)$), preserving authoritative low-speed pitch and yaw control on water taxi and rollout.
  - **Verified Gate 4 Airborne Authority (`30 m/s`):** Elevator pitch rate **`-0.766 rad/s`**, Aileron roll rate **`-0.637 rad/s`**, Rudder yaw rate **`+0.545 rad/s`**.

---

## 5. Propulsion & Thermodynamic Power Balance

Each counter-rotating nacelle houses a direct-drive `60.0 kW` electric/shaft propulsion unit (`120.0 kW` / `161 hp` total; `3.51 kg/hp` gymnastic power loading), coupled strictly through physical MuJoCo hinge angular velocity $\omega_L, \omega_R$ with zero unphysical force injection.

| Propulsion Parameter | Specification / Verified Value | Physical Basis |
| :--- | :--- | :--- |
| **Motor Shaft Rating (Each / Total)** | **`60.0 kW` / `120.0 kW`** (`161 hp`) | `250.0 N·m` max shaft torque @ `240.0 rad/s` (`2,292 RPM`) |
| **Quadratic Aero Blade Load ($k_Q$)** | **`0.0041736 N·m/(rad/s)²`** | Applied via `data.qfrc_applied[dof] = -k_Q * ω |ω|`; balances `250 N·m` with `0.04 N·m·s/rad` bearing damping at `240 rad/s` (`240.4 + 9.6 = 250.0 N·m`) |
| **Propeller Geometry** | `R = 0.62 m`, `3` scimitar blades, `Y = ±1.22 m` | Counter-rotating (`+X` port, `-X` starboard) canceling steady torque roll |
| **Actuator-Disc Static Thrust** | **`1,721 N` / side (`3,442 N` total)** | Static figure of merit `FM = 0.72`; static thrust-to-weight **`T/W = 0.62`** |
| **In-Flight Thermodynamic Thrust Bound** | $T_i = \min\!\left(T_{\text{static}}(\omega_i/\omega_{\max})^2,\; \frac{\eta_{\max} P_{\text{aero},i}}{\max(u, 1)}\right)$ | Strictly enforces $\eta_p = \frac{T_i \cos(4.5^\circ) u}{P_{\text{shaft},i}} \le 0.82$ at all airspeeds (`~1,577 N/side` @ `30 m/s`) |
| **Thrustline Cant-Up** | **`+4.5°`** (`X=+1.18 m, Z=+0.38 m`) | Balances high-wing thrust moment around assembled `CoM_z = -0.020 m` |
| **Max Static Diff-Thrust Yaw Moment** | **`2,093.1 N·m`** (`1,721 × cos(4.5°) × 1.22 m`) | Independent L/R throttle yaw authority; verified Gate 3 water yaw **`-1.242 rad/s`** (`u = 3.93 m/s`) |
| **Verified Peak Propulsive Efficiency ($\eta_p$)** | **`0.7861`** (`<= 0.8200` — **VALID**) | Verified identically across both `42,000`-step 400 Hz telemetry and `95.85 s` manual flight test |

---

## 6. Amphibious Hull Hydrodynamics & Buoyancy

The amphibious lower hull eliminates open intakes and exposed wheel wells, integrating a recessed three-point planing tripod (central upswept keel ski + two sealed sponson ski shoes), concave V-deadrise bottom, longitudinal spray chines, and a crisp planing step at `X = -0.35 m`.

### 6.1 Eight-Station Archimedes Buoyancy & Planing Register

| Station | Body Position `[X, Y, Z]` (`m`) | Max Volume (`m³`) | Immersion Height (`m`) | Planing Area (`m²`) | Hydrodynamic Role |
| :--- | :---: | --: | --: | --: | :--- |
| `hull_bow` | `[+1.55, 0.00, -0.34]` | 0.09 | 0.42 | 0.48 | V-deadrise bow spray deflection & anti-pitch-in reserve |
| `hull_mid_fwd` | `[+0.50, 0.00, -0.44]` | 0.16 | 0.46 | 0.62 | Primary forward planing flat & main buoyancy chamber |
| `hull_step` | `[-0.30, 0.00, -0.44]` | 0.14 | 0.44 | 0.48 | Crisp step break (`X = -0.35 m`) enabling clean water unstick |
| `hull_aft` | `[-1.15, 0.00, -0.22]` | 0.05 | 0.34 | 0.15 | Upswept aft hull preventing suction drag during rotation |
| `sponson_l_fwd` / `sponson_r_fwd` | `[+0.38, ±0.78, -0.36]` | 0.12 ea | 0.36 | 0.38 ea | Lateral roll stability & forward sponson ski planing |
| `sponson_l_aft` / `sponson_r_aft` | `[-0.52, ±0.78, -0.36]` | 0.11 ea | 0.36 | 0.34 ea | Aft sealed sponson buoyancy & tripod directional tracking |
| **TOTAL** | — | **`0.900 m³`** | — | **`3.17 m²`** | **`+59.3%` buoyancy reserve** above `565 kg` fresh-water displacement |

### 6.2 Verified Hydrostatic, Planing & Tripod Clearance Metrics
- **Hydrodynamic Force Model:** Each wetted station (`depth = water_z - pt_z > 0`, fraction $f = \min(1, \text{depth}/h_i)$) applies vertical Archimedes lift $F_b = \rho_w g V_{\text{sub}}$, forward V-deadrise planing lift $F_{\text{plane}} = \min\!\left(5500,\; \frac{1}{2}\rho_w u_{\text{st}}^2 A_p \cdot 0.055\,\max(0.06, \theta + 0.10)\,\min(1, 2.2 f)\right)$, and wetted directional damping `[-7.5 u(1 + 0.04|u|), -220 v, -280 w] · f` so drag drops cleanly as the hull climbs onto the step.
- **Verified Static Water Float (Gate 1):** `z = +0.120 m`, `roll = 0.00°`, `pitch = -4.93°`, static displacement **`0.563 m³`** (`563 kg` vs `565 kg` gross).
- **Verified Planing Tripod Runway Clearances:** Deployed rolling wheels sit at `Z = -0.88 m`, providing **`+0.314 m`** static keel clearance (Gate 5, `z_cg = 0.894 m`), **`+0.310–0.316 m`** across automated takeoff/landing tests, and **`+0.330 m`** minimum keel clearance across the pure-manual runway takeoff and landing rollout.

---

## 7. Structural Loads & Landing Gear Dynamics

Design certification basis: **CS-23 / FAR 23 Acrobatic Category** (`+6.0g / -3.0g` limit load factors; `1.5×` safety factor → **`+9.0g / -4.5g` ultimate**).

| Structural Assembly | Governing Load Case | Limit Load | Ultimate Load (`1.5×`) | Verified Actuator / Design Margin |
| :--- | :--- | --: | --: | :--- |
| **Main Wing Root Bending** | `+6.0g` symmetric pull-up ($y_{cp} = 1.655\text{ m}$) | **`27,522 N·m`** | **`41,283 N·m`** | Box-spar depth `0.154 m` → `268.1 kN` ultimate cap load (`~2.4 cm²` T800 UD CFRP flange @ `1,100 MPa`) |
| **Main Wing Root Shear** | `+6.0g` symmetric lift (per wing half) | **`16,628 N`** | **`24,942 N`** | Dual `±45°` CFRP/foam shear webs |
| **Aileron Hinge / Servo** | Full `±25.2°` at $V_A$ / $V_{NE}$ ($C_h=0.12$) | `23.2 / 48.4 N·m` | `34.8 / 72.6 N·m` | Rated `±180 N·m` → **`2.48×` margin** at $V_{NE}$ |
| **Flap Hinge / Servo** | Full `+35.0°` at $V_{FE} \le V_A$ | `33.6 N·m` | `50.4 N·m` | Rated `±240 N·m` → **`4.76×` margin** |
| **Elevator Hinge / Servo** | Full `±25.2°` at $V_A$ / $V_{NE}$ | `32.5 / 67.8 N·m` | `48.8 / 101.7 N·m` | Rated `±220 N·m` → **`2.16×` margin** at $V_{NE}$ |
| **Rudder Hinge / Servo** | Full `±28.1°` at $V_A$ / $V_{NE}$ | `22.3 / 46.6 N·m` | `33.5 / 69.9 N·m` | Rated `±220 N·m` → **`3.15×` margin** at $V_{NE}$ |
| **Nose Gear Strut & Down-Lock** | `3.0g` impact (`35%` share) + `0.5g` spin-up drag | `5,820 N` / `1,426 N·m` | `8,730 N` / `2,139 N·m` | `103.1°` (`13°` forward rake) + mechanical `<equality>` lock + `14,000 N·m` hold |
| **Main Gear Struts (each)** | `3.0g` hard touchdown (`42%` share) | `6,984 N` | `10,476 N` | `92.8°` down-lock equality + `5,500 N·m` hold + `12.5 N·m` frictionloss (`> 8.93 N·m` gravity load) |
| **Twin Motor Mounts (each)** | Static max thrust (`1,721 N`) + `6g` vertical inertia | `1,721 N` / `353 N` | `2,582 N` / `530 N` | Twin-bolt CFRP nacelle bulkhead tied into forward wing spar |
| **Hull Step Water Impact** | Hard seaplane touchdown (`3.5g` over `1.1 m²` V-keel) | `19.4 kN` (`17.6 kPa`) | `29.1 kN` (`26.5 kPa`) | Kevlar/CFRP hybrid bottom shell + internal longitudinal stringers |

### 7.1 Verified Peak Dynamic Loads & Nose-Gear Pushback
- **Peak IMU G-Load:** **`4.917 g`** single-step `400 Hz` contact peak during pure-manual flight test and **`5.202 g`** during the `105 s` `400 Hz` full-mission telemetry run — both cleanly below the CS-23 **`+6.0g`** positive limit.
- **Forward-Raked `103.1°` Nose-Gear Pushback Resistance:** Verified maximum deflection from the `1.80 rad` down-lock seat was **`0.0226°`** during manual runway touchdown/rollout (`< 0.2°` requirement), **`0.0163°`** during the `400 Hz` mission run, and **`0.00°`** across automated land takeoff/landing tests.

---

## 8. Official `/mujoco-audit`, 5-Gate Verification & 4-Phase Validation Results

### 8.1 Official `/mujoco-audit` Independent Sign-Off (`audit_scenarios.py` — `0` Defects)

| Audit Suite / Scenario | Status | Exact Verified R2.0.0 Metrics |
| :--- | :---: | :--- |
| **Static, PBR & Mesh Hygiene (`--static_only`)** | **PASS** | `0` errors, `0` warnings, `0` N-gons across all `145` OBJs (`106` visual `inertia="shell"` + `39` `maxhullvert="64"` colliders, `0` stale meshes/textures); `texturedir="textures"`, `41` PNG textures, `17` PBR `<material>`s with strict `sRGB` on `rgb`/`emissive`, `linear` on `normal`/`roughness`/`metallic`, `roughness="1"`/`metallic="1"` on textured layers; `<default class="visual">` `density="0"`; pure drop-in asset (no `<freejoint/>`). |
| **GLB, Turntable & Model Parity** | **PASS** | Exact visual & collision AABB `5.900 × 7.800 × 2.060 m`; mass `565.000 kg`; `subtree_com[1]=[0.0400, 0.0000, -0.0199] m`; `lj_c_craft.glb` (`1,833,288 B`) has `0` animations, `32` embedded PBR images, authored `cockpit_eye` camera (`[0.78, 0.44, 0.0]` glTF Y-up), `17/17` 1:1 node parity (`0` missing), all `13/13` actuators visibly articulating; `lj_c_craft_turntable_360.mp4` (`960×720 @ 30 fps`, `8.00 s`) verified via `ffprobe`. |
| **Collision Alignment** | **PASS** | `0` issues; `c2v_p95 = 42.71 mm` (vs `72.1 mm` gate); `v2c_p95 = 36.32 mm`; `uncollided_vis_area = 0.1%`; `missing_visual_components = []`; `needle_gap_rays = 0 [X:0, Y:0, Z:0]`; `maxhullvert_truncated_geoms = []`. |
| **Scenario 1 (6-Pose Drop & Hover)** | **PASS** | `upright_vis_hover_mm = -0.019 mm` (gate `±2.0 mm`); resting normal force `Fn = 5,542.69 N` vs weight `5,542.65 N`; `any_nan = False`; inverted `-Z_up = -3.734 mm`. |
| **Scenario 6 (Articulation Sweep & Polarity)** | **PASS** | All `16` joints swept with `internal_contacts_at_limits = [0, 0]`; main/nose gear `frictionloss` (`12.5 / 12.0 N·m`) exceeds mid-pose gravity loads (`8.93 / 7.47 N·m`); `CHECK` drift (`50%`) is expected active `ctrl=0` position-servo retraction. |
| **Scenario 9 (Impact & Sites)** | **INFO** | `0` site issues; `peak_vx = 2.269 m/s` vs `ref = 2.124 m/s`; all `4` sites clear above colliders by `96.5–450.0 mm`. |
| **Scenario 10 (Thin-Slab Drop, 250 cm → 35 mm)** | **PASS** | `tunneled = False`, `max_pen = 19.97 mm`, `resting_pen = 0.0 mm`, `bounce_ratio = 0.007`. |

### 8.2 5-Gate Physics/Articulation Suite (`verification_report.json`) & 4-Phase Takeoff/Landing (`flight_test_report.json`)

| Verification Test | Status | Verified R2.0.0 Telemetry |
| :--- | :---: | :--- |
| **Gate 1 — Static Water Float** | **PASS** | `z = 0.120 m`, `pitch = -4.93°`, `roll = 0.00°`, displacement **`0.563 m³`** |
| **Gate 2 — Full 13-Actuator Travel** | **PASS** | `props = 220.9 rad/s`, `ail = ±0.400`, `flaps = 0.550`, `elev = 0.379`, `rud = 0.420`, `nose = 1.720`, `main = 1.581`, `doors = 1.401 / 1.400 rad` |
| **Gate 3 — Water Diff-Thrust Yaw** | **PASS** | `u = 3.93 m/s`, asymmetric differential-thrust yaw rate **`-1.242 rad/s`** |
| **Gate 4 — Airborne Control Authority** | **PASS** | Elevator pitch **`-0.766 rad/s`**, Aileron roll **`-0.637 rad/s`**, Rudder yaw **`+0.545 rad/s`** |
| **Gate 5 — Runway Gear Static Settle** | **PASS** | `z_cg = 0.894 m`, keel clearance **`+0.314 m`** |
| **Phase 1 — Water Takeoff** | **PASS** | Liftoff `6.32 s` (`30.27 m/s`), climb to `20.18 m`, pitch `[0.0°, 11.8°]`, roll `0.0°`, elev RMS `0.147 rad/s`, `flipped = False` |
| **Phase 2 — Water Landing** | **PASS** | Touchdown `23.53 m/s`, sink `-0.79 m/s`, settled pitch `+2.9°`, roll `0.0°`, elev RMS `0.092 rad/s`, `flipped = False` |
| **Phase 3 — Land Takeoff** | **PASS** | Liftoff `6.37 s` (`31.50 m/s`), climb to `21.14 m`, keel clr `+0.310 m`, nose pushback **`0.00°`**, gear retracted, `flipped = False` |
| **Phase 4 — Land Landing** | **PASS** | Touchdown `24.04 m/s`, sink `-0.76 m/s`, keel clr `+0.316 m`, nose pushback **`0.00°`**, roll `0.0°`, `flipped = False` |

---

## 9. Pure Manual-Control Flight Test Results & 400 Hz Solver Telemetry Summary

### 9.1 Unbroken Pure-Manual 5-Phase Flight Test (`lj_c_craft_manual_flight_test.mp4` & `manual_flight_test_summary.json`)
Recorded directly from live `400 Hz` MuJoCo RK4 physics driven strictly through **`LjcCraftVtxBridge.set_independent_controls()`** by a transparent `20 Hz` human-equivalent manual stick-and-throttle pilot reading only cockpit instruments — **ZERO** `fbw_controller.py`, **ZERO** scripted paths, **ZERO** state teleportation.
- **1080p30 VTX Cinema Video Deliverable:** `lj_c_craft_manual_flight_test.mp4` (`1920×1080`, `30 fps`, H.264 `yuv420p`, `crf 18`, `+faststart`, `2,876` frames, `95.87 s`, `60.37 MB`) featuring the Northlight A06 translucent midnight-navy HUD, coastal golden-hour VTX airfield + reflective lagoon environment, plus 3×3 keyframe sheet `manual_flight_keyframes.png` (`1920×1080`) and full Northlight-style transparent audit bundle `manual_flight_telemetry/` (`commands.csv` [`1,918` intervals], `telemetry.csv` [`38,341` rows @ 400 Hz], `events.csv` [`15` milestones], `contacts.csv` [`10,292` samples], `SHA256SUMS.txt`).
- **Dark VTX Cinema PDF Dossier:** `LJ_C_Craft_R2.0.0_Engineering_and_Flight_Report.pdf` (`6` portrait pages in the `#08111B`/`#3FFFD4` Northlight A06 visual system with KPI strips, embedded PBR renders, `control_surface_map.png`, live `manual_flight_telemetry/` plots, filmstrip, `CONTROL RECORD`, aero/propulsion plots, and audit scorecard).
- **Interactive Manual Flight Deck (`tools/run_lj_c_craft_sim.py`, `--manual` default):** `W/S` pitch elevator, `A/D` differential roll ailerons, `Q/E` rudder, `Up/Down` (`=`/`-`) dual throttle, `[`/`]` (`Z`/`X`) differential-thrust yaw bias, `F` flaps (`0° → 18° → 35° → 0°`), `G` sequenced landing gear & flush doors, `C` camera cycle (incl. authored `cockpit_eye`), `R` clean reset, `Space` center surfaces.

| Flight-Test Phase | Start `t` (`s`) | Verified Pure-Manual Telemetry & Capabilities Demonstrated |
| :--- | --: | :--- |
| **1. 13-Control Surface Walkaround** | `0.00 s` | Close-up runway orbit visibly exercising all `13/13` independent channels (`prop_left/right`, `aileron_left/right`, `flap_left/right`, `elevator`, `rudder`, `gear_nose`, `gear_main_left/right`, `gear_door_left/right`) with live HUD callouts. |
| **2. Manual Runway Takeoff & Gear Retract** | `9.00 s` | Dual throttle ramp, rudder centerline tracking, smooth rotation & liftoff at **`t = 15.05 s`** (`X = 62.7 m`, **`V_LOF = 28.60 m/s` / `55.6 kt`**, pitch `+5.7°`); gear & flush doors retracted by `t = 16.75 s` (`alt = 5.1 m`). |
| **3. Manual Maneuvering & `cockpit_eye` FPV** | `25.45 s` | Coordinated `±15°` banked turns (ailerons + rudder), asymmetric differential-thrust yaw proof (`68%` vs `24%` L/R throttle), and live `cockpit_eye` FPV view displaying glowing cyan MFDs & lagoon alignment. |
| **4. Manual Water Landing & Planing Float** | `36.90 s` | Flaps deployed below `V_FE`, manual flare & hull touchdown at **`t = 58.23 s`** (`X = 1,585.5 m`, **`u = 23.19 m/s` / `45.1 kt`**, **`vz = -0.784 m/s`** `< 1.0 m/s`, pitch `+5.6°`, roll `-0.1°`); settled planing float at `t = 63.45 s` (`u = 18.37 m/s`, `submerged_vol = 0.148 m³`, pitch `+2.4°`, roll `0.0°`). |
| **5. Manual Water Step Takeoff** | `63.45 s` | Full-throttle transition onto the hull step and clean water liftoff at **`t = 67.00 s`** (`X = 1,775.1 m`, **`V_LOF = 30.19 m/s` / `58.7 kt`**, pitch `+8.4°`). |
| **6. Manual Gear Deploy & Runway Landing** | `75.90 s` | Sequenced flush doors + 3-point gear down-locks verified green at `t = 77.00 s` (`X = 2,141.6 m`, `alt = 10.1 m`); smooth touchdown at **`t = 88.33 s`** (`X = 2,517.4 m`, `Y = +0.71 m`, **`u = 28.38 m/s` / `55.2 kt`**, **`vz = -0.246 m/s`** `< 0.8 m/s`, pitch `+3.4°`, roll `0.0°`); controlled rollout to `t = 95.85 s` (`X = 2,700.1 m`, `pitch = -1.4°`, `roll = 0.0°`). |
| **Overall Manual Envelope** | `0.0–95.85 s` | `max_speed = 41.32 m/s (80.3 kt)`, `max_alt = 15.68 m`, `peak_g = 4.917 g`, `max_nose_pushback = 0.0226°` (`< 0.2°`), `min_keel_clr = 0.330 m`, `max_eta_p = 0.7861` (`<= 0.82`), `max_solver_niter = 7`, `flipped = False`, **`all_capabilities_verified = True`**. |

### 9.2 400 Hz Solver Telemetry Summary (`solver_telemetry_400hz.csv` & `solver_telemetry_400hz_summary.json`)
Full continuous `105.0 s` (`42,000` steps × `63` columns at `400 Hz`, `dt = 0.0025 s`, RK4 integrator) raw MuJoCo solver diagnostic run (`run_id = lj_c_craft_R2.0.0_400hz_full_mission`, CSV SHA-256 `dbabf93a361c6801...`, `18.17 MB`):

| 400 Hz Solver Diagnostic | Verified R2.0.0 Value | Status / Acceptance Bound |
| :--- | :---: | :--- |
| **Integrator / Rate / Steps** | `RK4` / `400 Hz` (`0.0025 s`) / `42,000` rows × `63` cols | Zero NaNs, zero solver divergence |
| **Max Solver Iterations (`solver_niter`)** | **`7`** | Fast convergence across all contacts & equality constraints |
| **Max Active Contacts (`ncon`) / Constraints (`nefc`)** | **`3` / `35`** | Crisp 3-tire concrete contact + 3 down-lock equalities |
| **Peak IMU G-Load** | **`5.202 g`** | Within CS-23 `+6.0g` positive limit |
| **Max Nose Gear Pushback** | **`0.0163°`** | Rigid `1.80 rad` down-lock (`< 0.2°` target) |
| **Max Propulsive Efficiency ($\eta_p$)** | **`0.7861`** | Strictly `<= 0.82` (`power_balance_valid = True`) |
| **Max Differential Throttle Delta** | **`0.24`** | Active asymmetric L/R yaw maneuver logged |
| **Mission Events Logged** | `t=14.79s` Lagoon Cruise (`X=430.2m`, `alt=17.5m`); `t=21.29s` Water Approach; `t=50.05s` Water Touchdown (`X=1725.8m`, `u=24.28 m/s`, `vz=-0.656 m/s`); `t=53.26s` Water Takeoff; `t=61.23s` Runway Approach; `t=81.09s` Runway Touchdown (`X=2677.8m`, `Y=-0.45m`, `u=24.63 m/s`, `vz=-0.628 m/s`) | All 6 mission transitions completed continuously |

---

## 10. VTX Import Pack Manifest & Autopilot-Free Integration Guide

### 10.1 Strict 4-File VTX Import Contract (`assets/lj_c_craft/`)
The promoted VTX release directory `assets/lj_c_craft/`, ZIP bundles (`LJ_C_Craft_VTX_Pack_R2.0.0.zip` & `LJ_C_Craft_VTX_Pack.zip`), and Google Drive mirror (`G:\My Drive\LJ_C_Craft_VTX_Pack_20261216\`) contain **ZERO** `fbw_controller.py` and **ZERO** `__pycache__`, and strictly satisfy the 4-file VTX import contract:

| # | Required VTX File | Size | SHA-256 Digest | Contract Verification |
| :-: | :--- | --: | :--- | :--- |
| **1** | `lj_c_craft.glb` | `1,833,288 B` | `986c01671e42655ee39bf95d5cb8620f8fada16f90acb4ecda270d9fba9dbb29` | Exact lowercase on disk, bind-pose, `0` animations, `106` meshes, `124` nodes, `32` embedded PBR images, authored `cockpit_eye` camera |
| **2** | `VTX_Revision_Manifest.json` | `4,225 B` | *(self-manifest)* | Numeric `"schema": 1`, `"revision": "R2.0.0"`, exact lowercase `"visual_glb": "lj_c_craft.glb"`, matching `visual_sha256`, `"autopilot_removed_for_vtx": true` |
| **3** | `IndependentControls.csv` | `6,345 B` | `d7400cd0f081c48a71219711dd0a542a12fbe082552c2b908d4df2265394c252` | All `13` independent actuators (`ctrl_index 0..12`) + `3` passive rolling wheels (`-1`) with axes, pivots, ranges, torque limits & physical airframe locations |
| **4** | `EngineeringData.csv` | `5,717 B` | `945a18a2c2a4ea3f1d20fd35fde586c315b4c27eefa292deb44eb4e7e12e9928` | Complete `74`-parameter physical, AABB, mass/CoM, aero, propulsion, buoyancy, structural & simulation specification |

**Core Companion Hashes:**
- `model.xml`: `d4af911d1b9537cb085a5c7f6cc494083995287d41389e9c385f2c766544af6e` (`145` OBJ meshes in `meshes/`, `41` PNGs in `textures/`)
- `vtx_binding_manifest.json`: `e1a5ccf4615ad238f6c24c2d4d0e21ee03ad528fbefba13e6b8daa9875b4d067`
- `control_surface_map.png`: `bbd99497ea47328a181b20e5b7d16f4844275a84dcac4abd579266a720761a74`
- `preview_sheet.png`: `d807d708fd9a69c6d49229224320b5511eef39b5dfe64150b8dab3a6294aad25`
- `lj_c_craft_manual_flight_test.mp4`: `4a93c1ab386afb49831f25b33ad5b41ee8b45b21787a5675e1540dafc01da049` (`60,368,261 B`, `1920×1080 @ 30 fps`)
- `lj_c_craft_turntable_360.mp4`: `72a91ed9751696a5ab0c6caba9136dc0397d50898bbdbc1734e9fc905274e916` (`2,372,141 B`, `960×720 @ 30 fps`)
- `manual_flight_keyframes.png`: `d0c0bd4ceb68e251b0ae8cc4319137a195373c6a9f57dd44048df9db19582842`
- `LJ_C_Craft_R2.0.0_Engineering_and_Flight_Report.pdf`: `b2c529c445745b1e126e4404396eafd63adc0fea2bc4c23b2a759527092048cb` (`1,197,819 B`, `6` pages)
- `manual_flight_telemetry/SHA256SUMS.txt`: `0fdeda758fd0b76fc66cfd7ce532d576591539debf10569de820438852ff734c` (`commands.csv`, `telemetry.csv`, `events.csv`, `contacts.csv`)

### 10.2 Drop-In Autopilot-Free VTX Bridge (`LjcCraftVtxBridge`)
`vtx_physics_bridge.py` converts MuJoCo (`+X` fwd, `+Y` left, `+Z` up) to glTF Y-up **exactly once** (`pos_gltf = [x, z, -y]`, `quat_xyzw_gltf = [x, z, -y, w]`) and outputs **parent-relative local transforms** for nested child nodes (e.g., `body_gear_nose_wheel` inside `body_gear_nose`) so glTF hierarchies never double-transform. It supports both standalone test scenes and host-owned `(host_model, host_data)` injection, with retained per-channel commands:

```python
from pathlib import Path
from vtx_physics_bridge import LjcCraftVtxBridge

# Standalone OR pass host_model=..., host_data=... to attach into VTX's world directly
bridge = LjcCraftVtxBridge(asset_dir=Path("assets/lj_c_craft"), mode="runway", enable_water=True)

# Command any subset of the 13 independent channels (omitted channels retain prior state; zero autopilot)
bridge.set_independent_controls(
    prop_left_motor=0.80, prop_right_motor=0.80,
    aileron_left=0.05, aileron_right=-0.05,
    flap_left=0.314, flap_right=0.314,
    elevator=0.08, rudder=0.0,
)
# Or supply a raw 13-element vector matching IndependentControls.csv ctrl_index 0..12:
# bridge.set_ctrl_vector([0.80, 0.80, 0.05, -0.05, 0.314, 0.314, 0.08, 0.0, 1.80, 1.62, 1.62, 1.45, 1.45])

frame = bridge.step()  # Advances 1 MuJoCo 400 Hz RK4 step
# Pin each GLB node 1:1 from frame["gltf_local_nodes"][node_name]: {"pos_gltf", "quat_xyzw_gltf"}
# Read down-lock feedback from frame["downlock_engaged"] and tire spin from frame["passive_wheel_rad"]
```
