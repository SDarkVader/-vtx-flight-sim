# Harpie Vaderland Pinned Model (`HV-R1`) & 400 Hz City Flight Simulator

Revision **`harpie-vaderland-r1-20261130`** establishes the canonical **Vaderland-enhanced Harpie (`harpie_vaderland`)** articulated 3D asset, SHA-256 artifact pin manifest, 10-scenario physics audit, CPU MuJoCo foot-rotation diagnostic SSOT, and 400 Hz interactive **Takeoff → Transition → City Flight** simulator on the `Harpie` branch. Historical `assets/derived/harpie_mk2/model.xml` and the passive Northwest Cirque inspection case (`harpy-01-cirque-experimental`) remain preserved alongside this revision.

![Baseline vs. Vaderland Close-Up Comparison](media/render_details_grid.jpg)

---

## 1. Pinned Model Assets & SHA-256 Identity

All canonical model files are pinned in [`inputs/harpie_pinned_model.json`](../../inputs/harpie_pinned_model.json) and [`assets/derived/harpie-vaderland-SHA256.txt`](../../assets/derived/harpie-vaderland-SHA256.txt), and verified automatically via `scripts/verify_artifact_identity.py` and `tests/test_harpie_vaderland_pinned.py`:

| Deliverable | Repository Path | Description |
| --- | --- | --- |
| **Pure MJZ MuJoCo Bundle** | [`assets/derived/harpie_vaderland/model.xml`](../../assets/derived/harpie_vaderland/model.xml) | Pure `model.xml` + `86` `meshes/*.obj` (`55` sculpted visual + `31` `<=64`-vert convex hulls) + `34` `textures/*.png` |
| **Editable Blender 5.2 Master** | [`assets/derived/harpie_vaderland.blend`](../../assets/derived/harpie_vaderland.blend) | Full `21`-body articulated rig with all `34` PBR textures packed |
| **Vaderland / Godot 4 GLB** | [`assets/derived/harpie_vaderland.glb`](../../assets/derived/harpie_vaderland.glb) | `4.96 MB` glTF 2.0 (`Y`-up), `76` named `Node3D` pivots matching exact MuJoCo joint centers, `8` PBR materials (`26` embedded maps including emissive turquoise telemetry/nav strips & nozzle afterglow) |
| **360° Filament Showcase Video** | [`docs/harpie/media/harpie_vaderland_turntable.mp4`](media/harpie_vaderland_turntable.mp4) | `960×720`, 30 fps studio turntable with joint sweep, translucent collider overlay, and convex-hull inspection |
| **City Flight Showcase Video** | [`docs/harpie/media/harpie_city_flight_showcase.mp4`](media/harpie_city_flight_showcase.mp4) | `960×720`, 30 fps 400 Hz physics showcase (Launchpad Takeoff → Pitch-Over Transition → Skybridge Underpass → Downtown Canyon Slalom & Spire Orbit) with live aerospace HUD |

![6-View PBR, Clay, Collider Overlay & Convex Hull Inspection](media/six_view_inspection_sheet.jpg)

---

## 2. Physical & Vaderland Aesthetic Specification

- **Canonical Coordinate Frame & Dimensions:** SI meters/kilograms (`+Z` up, `+X` chest forward, `+Y` pilot left), root body `harpie_vaderland` at zero transform (`pos="0 0 0" quat="1 0 0 0"`) with no `<freejoint/>` inside the reusable asset XML. Overall envelope `0.703 × 3.729 × 1.850 m` (`3.60 m` MH 60 wingspan + canted tip winglets, flat boot landing skids flush at `z = 0.000 m`, helmet crown at `z = 1.850 m`).
- **Exact Mass Ledger (`113.000 kg`):** `85.0 kg` 14-segment de Leva reference pilot + `24.0 kg` dry exoskeleton/wing/propulsion hardware + `4.0 kg` dorsal `fuel_tank`; standing composite CoM `[-0.0257, 0.0001, 0.9820] m` centered directly over the flat boot skids.
- **Kinematics (`21` Bodies, `19` Hinge DOFs, `19` Actuators, `7` Semantic Sites):**
  - Neck pitch (`[-30°, +50°]` dorsal gaze extension for forward visibility in prone flight), L/R shoulder pitch & abduction, L/R elbow flexion, L/R hip/knee/ankle pitch with **articulated thigh- and shank-mounted T1100G carbon exoskeleton struts and Ti-6Al-4V clevises**, L/R swept 22%-chord elevons, and L/R 2-axis gimbaled C/SiC dorsal TVC nozzles.
  - Semantic `group="4"` sites: `imu`, `wing_aero_ref`, `zipline_hook`, `nozzle_left`, `nozzle_right`, `foot_sole_left`, `foot_sole_right`.
- **Vaderland Visual Materials (`8` Multi-Layer PBR Sets):**
  1. `mat_wing_composite` (`2048²`): Lofted cambered MH 60 reflex swept wing in IM7 silver-white (`#d1dad9`) with `VTX ≡` stencils, inspection hatches, panel seams, and aerospace amber (`#ff9c47`) chevrons.
  2. `mat_flight_suit` (`1024²`): Ribbed matte Nomex ripstop graphite flight suit (`#202b31`) with charcoal seam piping (`#111c25`).
  3. `mat_carbon_armor` (`1024²`): Woven `2×2` twill T1100G carbon chest carapace, dorsal spine pack, articulated leg exo struts, and boot skids (`#1a1f24`).
  4. `mat_aerospace_amber` (`1024²`): Contoured aero flight helmet shell, 4-point harness straps, and swept elevons (`#ff9c47`).
  5. `mat_titanium_metal` (`1024²`): Brushed Ti-6Al-4V clevis hardware, zipline trolley hook, and heat-tinted turbine shrouds (`#8f9ca6`).
  6. `mat_csic_nozzle` (`512²` + emissive): Louvered C/SiC ceramic TVC exhaust nozzles (`#38363d`) with warm internal turbine afterglow.
  7. `mat_visor_telemetry` (`512²`): Deep-sapphire reflective fighter visor (`#233c54`, low roughness / high metallic).
  8. `mat_vaderland_glow` (`512²` + emissive): Glowing Vaderland turquoise (`#62e9cd`) left-forearm wrist flight display, chest status strip, and canted wingtip nav beacons.

![360° Turntable Keyframes](media/harpie_vaderland_turntable_keyframes.png)

---

## 3. Verification & 10-Scenario Physics Audit

Evidence artifacts are archived under [`evidence/harpie/`](../../evidence/harpie/):
- **Static & Mesh Hygiene (`--static_only`):** **PASS** (`0` errors, `0` warnings, `0` N-gons, `0` inverted faces in [`blender_diag_sheet.jpg`](media/blender_diag_sheet.jpg)).
- **Bidirectional Collision Alignment:** **PASS** (`v2c_mean = 0.30 mm`, `v2c_p95 = 1.94 mm`, `0.0%` uncollided visual area, `0` needle gaps).
- **10-Scenario Dynamic Physics Audit ([`harpie_vaderland_scenarios.json`](../../evidence/harpie/harpie_vaderland_scenarios.json)):** **ALL PASS (`0` issues)** — upright hover error `-0.11 mm` (`Fn = 1103.80 N`), all `19` joints sweep cleanly across full mechanical limits with `0` internal contacts and hold against gravity (max mid-pose drift `0.19%`), stable twin self-stacking, and zero tunneling on a `2.5 m` drop onto a `35 mm` thin slab (`0.01 mm` resting penetration).

![10-Scenario Physics Audit](media/harpie_vaderland_scenarios.png)

---

## 4. 400 Hz Takeoff → Transition → City Flight Simulator

The interactive MuJoCo Studio workspace at [`tools/harpie/city_flight_studio/`](../../tools/harpie/city_flight_studio/) attaches the pinned `assets/derived/harpie_vaderland/model.xml` into a stylized simple-object urban corridor and runs full `400 Hz` (`dt = 0.0025 s`, `~2.9x` real-time factor) rigid + 19-DOF articulated flight dynamics:

1. **Preflight & Vertical Takeoff (`T+0.0–6.3 s`):** Turbine spool-up and TVC gimbal check on the VTX Launch Pad (`z = 0.40 m`), followed by steep twin-turbojet liftoff to `25 m` AGL (`wingborne = 0%`).
2. **Pitch-Over Transition (`T+6.3–11.1 s`):** Smooth nose-over from `22° → 83.6°` prone flight attitude while airspeed builds from `8.9 → 32.6 m/s`, shifting vertical support from dorsal jets onto the `3.60 m` MH 60 reflex wing (`wingborne: 5% → 100%`) and transitioning the pilot into streamlined prone posture (`neck_pitch = +44°`).
3. **City Flight (`T+11.1–60.0 s`):** L1 lookahead pursuit with critically damped `SO(3)` attitude & altitude control (`0` airborne contacts) through **Midtown Gateway**, beneath the `43 m` glass **Skybridge** (`15.45 m` top clearance at `39 m/s` / `76 kt`), coordinated `±33°` banked **Downtown Canyon** S-turns, **Vaderland Spire** climbing orbit, and **Waterfront Return** loop, streaming live PFD, propulsion/wingborne share, actuator/limb angles, and 400 Hz composite inertia tensor (`I_c`) + Max Munk moments.

![400 Hz City Flight Keyframes](media/harpie_city_flight_keyframes.png)

### Reproduce & Run

```powershell
# Verify pinned SHA-256 manifest, MuJoCo physics invariants, GLB structure & 400 Hz city flight
$env:PYTHONPATH = "src"
.\.venv\Scripts\python.exe scripts/verify_artifact_identity.py --root . --manifest inputs/harpie_pinned_model.json
.\.venv\Scripts\python.exe -m pytest -q tests/test_harpie_vaderland_pinned.py tests/test_harpie_system.py tests/test_harpie_mechanisms.py tests/test_harpie_component_assembly.py
```
