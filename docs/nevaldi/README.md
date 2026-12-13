# VTX JS–Nevaldi (R0.1) — Dual-Mode Hover / Road Vehicle Build & Physics Package

The **VTX JS–Nevaldi (R0.1)** is a low-slung, dual-mode electric road/hover bike designed for VTX's **400 Hz MuJoCo** rigid-body physics plant. Its sculpted visual design pairs the **Option 1** hubless hover-bike silhouette with a bespoke **deep metallic petrol-teal 2×2 twill carbon** finish, **brushed slate-teal Ti-6Al-4V** structural chevrons and rear swingarm, **charcoal-teal Alcantara** saddle with burnt-orange contrast piping, and **dual-tone electric-teal (`#00E5CC`) + burnt-orange (`#FF5A14`)** HDR emissive lighting.

![VTX JS–Nevaldi NV-001 Hero 3/4 Front Studio Render](images/render_hero_34_front.png)

| | |
| --- | --- |
| ![Left profile — petrol-teal carbon, dual teal/orange hubless wheels, VTX / JS - Nevaldi decal](images/render_profile_left.png) | ![Rear three-quarter — burnt-orange tail blade and wide hubless Donut-motor rear wheel](images/render_rear_34.png) |
| **Port (+Y) left profile** (`nv001`, 3.400 × 0.859 × 0.898 m) | **Rear three-quarter** (burnt-orange overhang, 0.300 m hubless rear tyre) |
| ![Underbody view — V-belly pan and 4x Ø0.300 m shrouded lift ducts](images/render_underbody_ducts.png) | ![Physics overlay — crowned tyre colliders, arch-cleared hull colliders, internal mass blocks, sites & rider](images/render_physics_overlay.png) |
| **Underbody** (tapered V-belly & 4× recessed Ø0.300 m lift ducts) | **Physics overlay** (visual shell registered to MuJoCo colliders, mass & sites) |

> **Scope & epistemic honesty:** R0.1 is a verified **400 Hz MuJoCo simulation build and Blender/glTF 2.0 inspection asset** on isolated branch `work/nevaldi-mujoco-assets`. Primary checkout `/home/antigravity/SDarkVader/-vtx-flight-sim` and all existing VTX vehicles (Argon R6, Phantom A10-B/C/D, Ricochet RC-01, Harpie) are completely untouched. Provisional R0.1 hardware parameters carry explicit `SYNTHETIC_UNVALIDATED` / `PROPOSAL_R01` status tags; notably, the momentum-theory hover power (~295–326 kW bus at 65% assumed efficiency) exceeds commercial continuous battery C-rate capability for the 44–48 kg pack (`UNVALIDATED_HIGH_CRATE_REGIME`).

---

## Documentation Index

| Document | Contents |
| --- | --- |
| [Geometry, Hardpoints & Kinematic Hierarchy](GEOMETRY.md) | Overall envelopes (`nv001` vs `drawing_r01`), ±5 mm hardpoint audit, exact 6-body glTF node hierarchy & `extras`, Blender collections, orthographic gallery, and 30-mesh MuJoCo `.obj` visual split |
| [400 Hz MuJoCo Physics Register](PHYSICS_REGISTER.md) | Complete compiled physics register: solver options, occupied/unoccupied mass, derived 3D CG & full 3×3 SPD inertia tensors, all 6 bodies, 19 mass geoms, 7 colliders, 6 joints, 10 actuators, 15 sensors, dual-mode controller, momentum-theory power & C-rate audit, and G01–G05 gates |
| [Materials, PBR Visuals & Component Register](MATERIALS_AND_COMPONENTS.md) | All 14 exported Principled BSDF materials, 12 packed 1024² texture SHA-256 hashes, structural datasheet benchmarks (`T800H`, `Ti-6Al-4V`, `7075-T6`), and VTX `SYNTHETIC_COMPONENTS.md`-compliant subsystem register |
| [Engineering Research & Evidence Register](RESEARCH_AND_SOURCES.md) | Source-backed citations (`SOURCE_VERIFIED` / `SOURCE_EXTERNAL`): hubless rim-drive motorcycles (Verge TS / Donut Motor), Cossalter/Sharp/Gadola motorcycle dynamics, Akturk & Camci / Hine et al. / Cheeseman–Bennett ducted fan & ground-effect theory, composite/titanium datasheets, eVTOL high-C-rate battery audit, and MuJoCo elliptic contact mechanics |
| [Verification Report & Artifact Manifest](VERIFICATION_REPORT.md) | Unmodified reference baseline audit (BUG-01..BUG-04), corrected 400 Hz G01–G05 gate results, zero-power freefall test, unoccupied settling, bit-for-bit (`0.0` diff) physics-vs-visual parity proof, Three.js WebGL browser inspection receipt, and complete SHA-256 manifest |

---

## Key Figures (`nv001` Default vs `drawing_r01` GA Spec)

| Quantity | `nv001` (Default) | `drawing_r01` (GA Spec) | Status |
| --- | ---: | ---: | --- |
| Measured GLB envelope `L × W × H` (m) | `3.400 × 0.859 × 0.898` | `3.400 × 0.920 × 0.919` | `MEASURED` (`.blend`/`.glb`) |
| Wheelbase (measured / error) | `2.4200 m` (`0.0001 mm`) | `2.4800 m` (`0.0000 mm`) | `MEASURED` |
| Front / Rear tyre radius & width (m) | `0.380 / 0.410` R; `0.220 / 0.300` W | `0.420 / 0.420` R; `0.180 / 0.260` W | `PROPOSAL_R01` / `MEASURED` |
| Belly ground clearance (measured) | `0.1792 m` (`0.82 mm` err) | `0.1392 m` (`0.82 mm` err) | `MEASURED` |
| Loaded / Unoccupied mass (kg) | `300.00` / `215.00` | `320.00` / `235.00` | `MEASURED` (compiled MJCF) |
| Compiled loaded CG `(X, Y, Z)` (m) | `(-0.0400, 0.0000, 0.5708)` | `(-0.0698, 0.0000, 0.5806)` | `DERIVED` (`inertiafromgeom`) |
| Compiled loaded inertia `Ixx, Iyy, Izz` (kg·m²) | `24.08, 181.42, 168.67` (`Ixz = -5.05`) | `23.81, 172.91, 162.47` (`Ixz = -4.19`) | `DERIVED` (SPD verified) |
| Solver rate / integrator / cone | `400 Hz` (`0.0025 s`), `implicitfast`, `elliptic` | `400 Hz` (`0.0025 s`), `implicitfast`, `elliptic` | `MEASURED` |
| Static lean clearance (analytic / kin) | `66.0° / 65.5°` (limit `≥38.66°`) | `57.3° / 52.0°` (limit `≥35.0°`) | `MEASURED` |
| Hover clearance / peak lift (4× Ø0.30 m) | `0.350 m` / `4 × 1,000 N` (`T/W = 1.36`) | `0.300 m` / `4 × 1,050 N` (`T/W = 1.34`) | `PROPOSAL_R01` / `DERIVED` |
| Hover steady OGE ideal / 65%-bus power | `191.8 / 295.1 kW` (`RMS = 5.12 mm`) | `211.9 / 326.0 kW` (`RMS = 3.11 mm`) | `DERIVED` / `UNVALIDATED_HIGH_CRATE` |
| Automated gates G01–G05 & Pytest | **5/5 PASS** (`16/16` pytest) | **5/5 PASS** (`16/16` pytest) | `VERIFIED` |
| Visual-mesh vs physics-only parity | **`0.0` diff** across 2,400 steps (6.0 s) | **`0.0` diff** across 2,400 steps (6.0 s) | `VERIFIED` |

---

## Primary Deliverable Files

- **Blender 4.0.2 Editable Masters (self-contained with 12 packed textures, 5 inspection collections & 6 synchronized NLA control/movement animations):**
  - `assets/derived/nevaldi/nevaldi-nv001-master.blend` (15.0 MB — press `Spacebar` to play `01_Full_Controls_And_DualMode_Showcase`)
  - `assets/derived/nevaldi/nevaldi-drawing-r01-master.blend` (14.8 MB)
- **glTF 2.0 `.glb` Inspection Assets (Y-up, articulated 6-body hierarchy, PBR + `KHR_materials_emissive_strength` + 6 embedded control/movement animations):**
  - `public/assets/nevaldi-nv001-visual.glb` (8.1 MB — clean hero visual + 6 animations)
  - `assets/derived/nevaldi/nevaldi-nv001-inspection-physics.glb` (8.5 MB — visual + rider + MuJoCo colliders + mass blocks + sites + 6 animations)
  - `assets/derived/nevaldi/nevaldi-drawing-r01-visual.glb` (8.0 MB — GA R0.1 visual + 6 animations)
- **400 Hz MuJoCo MJCF Models, Visual Meshes & Dual-Mode Preview Video:**
  - `assets/derived/nevaldi/mujoco/nevaldi_nv001_visual.xml` & `nevaldi_nv001_physics.xml`
  - `assets/derived/nevaldi/mujoco/nevaldi_drawing_r01_visual.xml` & `nevaldi_drawing_r01_physics.xml`
  - `assets/derived/nevaldi/mujoco_meshes/{nv001,drawing_r01}/*.obj` (30 local-frame meshes per profile)
  - `docs/nevaldi/images/nevaldi_nv001_400hz_dualmode_sim.mp4` (1280×720, 30 fps, 12.0 s H.264 live 400 Hz MuJoCo dual-mode Road → Lean → Hover → Touchdown video)
- **Machine-Readable Registers & Source Code:**
  - `inputs/nevaldi/nevaldi_physics_register.json` & `inputs/nevaldi/nevaldi_parameters_r01.json`
  - `assets/derived/nevaldi/asset_build_manifest.json`
  - `src/vtx/nevaldi/{profiles,mjcf_builder,plant,gates,physics_register}.py`
  - `tests/nevaldi/test_nevaldi_physics.py`
- **Reproducible Build & Inspection Tools:**
  - `tools/nevaldi/generate_textures.py` — generates all 12 1024² PBR textures and non-mirrored flank branding decal
  - `tools/nevaldi/build_nevaldi_assets.py` — headless Blender 4.0.2 builder for `.blend`, `.glb`, `.obj`, manifest & Cycles renders
  - `tools/nevaldi/generate_mujoco_replay_and_video.py` — records 400 Hz MuJoCo dual-mode 30 fps replays & encodes 1280×720 H.264 MP4
  - `tools/nevaldi/animate_nevaldi_assets.py` — embeds all 6 NLA/glTF control & dual-mode movement clips into `.blend` & `.glb`
  - `tools/nevaldi/run_nevaldi_physics_suite.py` — exports MJCFs, runs G01–G05 + honesty/parity suites, writes register & plots
  - `tools/nevaldi/inspect_viewer/` — offline Three.js WebGL `.glb` & MuJoCo inspection studio with embedded glTF animation playback

---

## Reproducible Quickstart Commands

```bash
# 1. Regenerate all 12 PBR textures & flank decal
python tools/nevaldi/generate_textures.py

# 2. Rebuild both .blend masters, all 3 .glb files, 60 MuJoCo .obj meshes & studio renders
blender --background --python tools/nevaldi/build_nevaldi_assets.py -- --profile all

# 3. Export 400 Hz MJCFs (physics & visual), run G01-G05 + parity, generate JSON register & plots
python tools/nevaldi/run_nevaldi_physics_suite.py

# 4. Record 400 Hz MuJoCo dual-mode replays + MP4 and embed all 6 animations into .blend & .glb
python tools/nevaldi/generate_mujoco_replay_and_video.py
blender --background --python tools/nevaldi/animate_nevaldi_assets.py

# 5. Run full automated physics & parity test suite (16 tests)
pytest tests/nevaldi/test_nevaldi_physics.py -v

# 6. Launch the offline Three.js WebGL GLB Inspection Studio
python tools/nevaldi/inspect_viewer/serve.py --port 8785
```
