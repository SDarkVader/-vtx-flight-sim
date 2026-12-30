# LJ C-Craft — VTX Integration Pack (R2.1.0 — Watertight & Aligned Contract)

## What Changed in R2.1.0 (from R2.0.0)
1. **100% Watertight Sealed Hull & Amphibious Cockpit (Zero Holes, Zero Gaps, Zero Open Edges)**:
   - Sealed the 440 mm missing mid-fuselage section (`x = -0.320 .. +0.120 m`) seamlessly into `fuselage_aft_upper_left/right`.
   - Sealed the 180 mm open roof/shoulder gap behind the canopy (`x = -0.060 .. +0.120 m`) by extending `wing_dorsal_saddle` smoothly forward to `x = +0.152 m` matching the exact rear canopy arch contour.
   - Added full-section watertight rear cabin pressure bulkhead (`x = +0.065 .. +0.125 m`) and forward firewall bulkhead inside `cockpit_interior`, plus continuous waterproof left/right canopy sill gaskets, front nose-cowl windshield bow, and rear canopy arch collar on `canopy_frame`.
   - Relocated all 3 navigation lights (`nav_light_left`, `nav_light_right`, `tail_strobe`) from world origin `(0, 0, 0)` to their true wingtip and vertical-fin mounts.
   - Sealed `sponson_intake_bulkhead_left/right` solidly inside the sponson intake shrouds, extended `dorsal_fin_strake` cleanly into `v_fin_fixed` (removing the sawtooth notch), eliminated `keel_ski` bow z-fighting, and tucked `main_gear_bay_recess_left/right` flush inside the sponsons.
   - Repaired outward face normals across all 106 visual meshes (`0` open edges, `0` non-manifold edges, `0` flipped edges, `0` negative-volume shells — fixing vanishing propeller blades, canopy frame holes, inverted cockpit MFD, flap horns/fairings, elevator, and wheel hubs).
2. **Standalone `model.xml` True 400 Hz RK4**:
   - Injected explicit `<option timestep="0.0025" integrator="RK4" gravity="0 0 -9.81"/>` directly into `model.xml` (default `density=0` so `lj_c_craft_physics.py` strip-aero never double-counts).
3. **Universal Blender 4.0+ Packed Source (`lj_c_craft.blend`)**:
   - Rebuilt `lj_c_craft.blend` in Blender 4.0.2 with 6 organized Outliner collections and all 34 PBR textures packed with relative `//textures/` paths (opens cleanly in Blender 4.x, 5.x, and Blendstra, with zero local workstation paths).
4. **Unified VTX Components, Tolerances & POSIX Archive Contract**:
   - Added `ComponentInventory_And_Tolerances.csv`, `Tolerances_And_QA_Contract.json`, and top-level `SHA256SUMS.txt`.
   - Explicit physics disclosure: `mujoco_400hz_rk4_with_strip_aero_and_8station_buoyancy_module` (zero autopilot in VTX runtime).
   - Packaged with strictly POSIX `/` path separators for Linux, macOS, and Windows compatibility.

---

# VTX LJ C-Craft (R2.0.0) — Zero-Friction Integration Pack (Autopilot-Free)

This self-contained **R2.0.0** package contains everything required to drop **LJ C-Craft** directly into VTX under live manual / pilot control, with **1:1 node-to-body pinning** between MuJoCo and glTF/GLB and **zero scripted autopilot** (`fbw_controller.py` is strictly excluded).

## Strict 4-File VTX Import Contract
1. `lj_c_craft.glb` — Exact lowercase static bind-pose GLB (`0` animations, `106` visual meshes, `124` nodes, `32` embedded PBR images, authored `cockpit_eye` camera, 1:1 named pivot nodes).
2. `VTX_Revision_Manifest.json` — Numeric `"schema": 1`, `"revision": "R2.0.0"`, exact lowercase `"visual_glb": "lj_c_craft.glb"`, matching `visual_sha256`, and verified audit/flight status.
3. `IndependentControls.csv` — All `13` independent actuators (`ctrl_index 0..12`) + `3` passive rolling wheel axles (`-1`) with axes, pivots, travel ranges, torque limits, and physical airframe surface locations.
4. `EngineeringData.csv` — Complete `74`-parameter geometry, AABB, mass/CoM, aero, propulsion, buoyancy, structural, and solver specification.

## Complete R2.0.0 Companion Contents
- `model.xml` + `meshes/*.obj` + `textures/*.png` — Pure reusable MuJoCo MJCF vehicle asset (`bodies=18, joints=16, actuators=13, equalities=3, sensors=31, meshes=145 [106 visual inertia="shell" + 39 convex colliders maxhullvert="64"], materials=17, textures=41, sites=4, mass=565.0 kg`).
- `lj_c_craft_animated.glb`, `lj_c_craft_turntable_360.mp4`, `lj_c_craft_turntable_360_keyframes.png` & `lj_c_craft.blend` — Animated showcase GLB, 360° Filament PBR turntable MP4, and Blender 5.3+ source scene.
- `spec.json` — Declarative R2.0.0 engineering spec.
- `LJ_C_Craft_R2.0.0_Engineering_and_Flight_Report.pdf`, `ENGINEERING_REPORT_R2.0.0.md` & `ENGINEERING_SPEC_FULL.md` — 6-page VTX Cinema dark PDF dossier (Northlight A06 design system) and complete engineering specifications.
- `vtx_binding_manifest.json` — Exact 1:1 mapping from MuJoCo body/joint/actuator/sensor IDs to GLB node names, visual SHA-256, and coordinate transform (`[x, z, -y]`, `[x, z, -y, w]`).
- `lj_c_craft_physics.py` — Pure `400 Hz` 6-DOF strip aerodynamics (`-3.0°` tailplane decalage), `2 × 60 kW` twin-prop thermodynamics, and 8-station planing buoyancy (zero autopilot).
- `vtx_physics_bridge.py` — Drop-in autopilot-free manual VTX bridge supporting standalone or host-owned `(host_model, host_data)` injection.
- `control_surface_map.png` & `preview_sheet.png` — Annotated 1920×1280 4-panel VTX Cinema 13-actuator + 3-wheel control map and 4-view visual proof sheet.
- `lj_c_craft_manual_flight_test.mp4`, `manual_flight_keyframes.png`, `manual_flight_test_summary.json` & `manual_flight_telemetry/` (`commands.csv`, `telemetry.csv`, `events.csv`, `contacts.csv`, `SHA256SUMS.txt`) — Unbroken `95.87 s` (`1920×1080 @ 30 fps`) VTX Cinema pure-manual flight-test video and Northlight-style transparent manual audit bundle.
- `solver_telemetry_400hz.csv` + `solver_telemetry_400hz_summary.json` — `42,000`-row `400 Hz` MuJoCo solver diagnostics.
- `verification_report.json` + `flight_test_report.json` — `5/5` verification gates & `4/4` takeoff/landing reports.

## Zero-Friction VTX Pinning (All 13 Independent Actuators, Zero Autopilot)
```python
from pathlib import Path
from vtx_physics_bridge import LjcCraftVtxBridge

craft = LjcCraftVtxBridge(asset_dir=Path("assets/lj_c_craft"), mode="runway", enable_water=True)

# Inside your 400 Hz physics loop — command any subset of the 13 independent actuators (omitted retain state):
craft.set_independent_controls(
    prop_left_motor=0.85, prop_right_motor=0.85,
    aileron_left=0.05, aileron_right=-0.05,
    flap_left=0.314, flap_right=0.314,
    elevator=0.08, rudder=0.0,
)
# Or pass a raw 13-element vector matching IndependentControls.csv ctrl_index [0..12]:
# craft.set_ctrl_vector([0.85, 0.85, 0.05, -0.05, 0.314, 0.314, 0.08, 0.0, 1.80, 1.62, 1.62, 1.45, 1.45])
frame = craft.step()
# Pin every GLB node 1:1 from frame["gltf_local_nodes"][glb_node_name]: {"pos_gltf", "quat_xyzw_gltf"}
```
