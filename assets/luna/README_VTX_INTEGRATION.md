# VTX JS - Luna (R1.0.0) — Complete VTX Integration Pack (Pure 400 Hz MuJoCo, Autopilot-Free)

This self-contained **R1.0.0** package contains everything required to drop **VTX JS - Luna** directly into VTX under live manual / pilot control, with **1:1 node-to-body pinning** between MuJoCo and glTF/GLB, **zero scripted physics**, and **zero scripted autopilot**.

## Strict 4-File VTX Import Contract
1. `vtx_js_luna.glb` — Exact lowercase static bind-pose GLB exported via official **Khronos glTF Blender I/O** (`0` animations, `78` clean visual meshes, `106` nodes, `10` embedded PNG PBR textures, authored `cockpit_eye` camera, 1:1 named articulated nodes, zero leaked physics geoms).
2. `VTX_Revision_Manifest.json` — Numeric `"schema": 1`, `"revision": "R1.0.0"`, exact lowercase `"visual_glb": "vtx_js_luna.glb"`, matching `visual_sha256`, measured AABB, compiled mass/CoM, and `6/6` verified audit status.
3. `IndependentControls.csv` — All `11` independent actuators (`ctrl_index 0..10`) + `11` passive oleo/wheel & native `<equality>` cockpit joints (`-1`) with exact axes, pivots, travel ranges, torque limits, damping, and airframe locations.
4. `EngineeringData.csv` — Complete `71`-parameter geometry, AABB, mass/CoM/inertia, wide-aft tricycle gear, blade-element propulsion, aerodynamics, Munk moment, structural materials, tolerances, and 400 Hz solver ledger.

## Components, Tolerances & Companion Assets
- `ComponentInventory_And_Tolerances.csv` & `Tolerances_And_QA_Contract.json` — Full itemized component BOM and machine-readable QA tolerances (zero-gap hinge coves `0.0–2.0 mm`, GLB↔MuJoCo pose parity `≤ 0.1 mm`, actuator tracking `≤ 1.5°`, lateral CoM symmetry `≤ 1.0 mm`, 400 Hz convergence, and disc-brake deceleration).
- `model.xml` + `meshes/*.obj` (`64` files) + `textures/*.png` — 100% self-contained pure-native 400 Hz MuJoCo MJCF (`implicitfast` + `Newton`, `28` bodies, `23` joints, `11` actuators, `7` equalities, `36` sensors).
- `vtx_js_luna.blend` — Self-contained editable Blender 4.0+ master (`10` packed textures, `7` organized Outliner collections, `25` Principled BSDF materials, authored `cockpit_eye`).
- `vtx_binding_manifest.json` & `vtx_physics_bridge.py` — Drop-in autopilot-free manual VTX bridge supporting standalone or host-owned `(host_model, host_data)` injection and parent-relative `gltf_local_nodes`.
- `control_surface_map.png` & `preview_sheet.png` — 1920×1280 annotated 4-panel control-surface/gear map and 4-view visual proof sheet.
- `vtx_js_luna_manual_flight_test.mp4`, `manual_flight_keyframes.png`, `manual_flight_test_summary.json`, & `manual_flight_telemetry/` — Complete `50.20 s` (`31` manual decisions) pure-MuJoCo live manual sortie achieving **`FULL STOP · PASS`** (`0.0 kt` upright on Runway 09).
- `verification_report.json`, `solver_telemetry_400hz_summary.json`, `ENGINEERING_SPEC_FULL.md`, & `SHA256SUMS.txt`.

## Zero-Friction VTX Pinning (All 11 Independent Actuators, Zero Autopilot)
```python
from pathlib import Path
from vtx_physics_bridge import VtxJsLunaVtxBridge

craft = VtxJsLunaVtxBridge(asset_dir=Path("assets/vtx_js_luna"), settle_on_init=True)
craft.set_independent_controls(
    aileron_l_act=0.05, aileron_r_act=-0.05,
    flap_l_act=-0.175, flap_r_act=-0.175,
    elevator_act=0.12, rudder_act=0.02,
    nose_steer_act=0.0, prop_act=290.0,
    brake_l_act=0.0, brake_r_act=0.0,
)
frame = craft.step()
# Pin every GLB node 1:1 from frame["gltf_local_nodes"][glb_node_name]: ('pos_gltf', 'quat_xyzw_gltf')
```
