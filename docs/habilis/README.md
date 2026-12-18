# VTX JS-Habilis (R0.1)

**VTX JS-Habilis (R0.1)** is a single-seat, metallic satin **teal-blue (`#0E7C8E`)** over-and-underwater electric racing torpedo with **360° axial rotation**, an active **dual-gimbal scissored CMG gyroscopic core**, a **roll-decoupled inner cockpit cradle**, **cam-coupled variable-sweep/retract hydro-wings**, cruciform **X-tail fins**, and a **shrouded coaxial `7+5` counter-rotating pump-jet**.

JS-Habilis R0.1 is the first end-to-end showcase vehicle built on the reusable **VTX Spec-First Asset Pipeline** ([`docs/VTX_ASSET_PIPELINE.md`](../VTX_ASSET_PIPELINE.md)). All files live inside this isolated worktree (`assets/vtx_habilis/`, `src/vtx_asset_pipeline/`, `src/habilis/`, `tools/habilis/`, `tests/habilis/`, `docs/habilis/`). Neither the primary VTX checkout nor `src/vtx/` is modified, and `manifest.json` ships with `"placements": []` (unplaced, unpromoted catalogue staging).

---

## 1. Signed 2D Reference Plates

| Hero Concept (Over-Water Breach) | 2D Orthographic General Arrangement | Internal Gyro & Propulsion Cutaway |
| :---: | :---: | :---: |
| ![VTX JS-Habilis R0.1 Hero Concept](images/js_habilis_hero_concept.png) | ![VTX JS-Habilis R0.1 2D Blueprint](images/js_habilis_2d_blueprint.png) | ![VTX JS-Habilis R0.1 Gyro Cutaway](images/js_habilis_gyro_cutaway.png) |

---

## 2. Locked R0.1 Engineering Summary

| Category | Locked R0.1 Specification |
| :--- | :--- |
| **Overall Envelope** | `4.800 m` length × `Ø0.800 m` max hull diameter (`L/D = 6.00`, 3-segment Myring profile: `a = 1.632 m`, `n = 1.45`, `b = 0.480 m`, `c = 2.688 m`, `θ = 10.0°`) |
| **Coordinate Basis** | VTX/MuJoCo Z-up (`+X` forward, `+Y` port/left, `+Z` up, SI metres); glTF 2.0 Y-up via `Rx(-90°)`: `(x, y, z)_VTX → (x, z, -y)_glTF`. Datum `(0,0,0)` at mid-length on hull axis (`s = 2.400 - X`). |
| **Mass & Trim** | `1,282.00 kg` occupied (`1,197.00 kg` unoccupied; `85.0 kg` pilot); `CG = (+0.3219, 0.0, -0.0742) m`; `CB = (+0.3219, 0.0, 0.0) m`; `BG = +74.19 mm` |
| **Dual-Fluid Buoyancy** | Sealed `V_disp = 1.2961 m³`: **`+3.63%`** reserve buoyancy in coastal seawater (`1,025.0 kg/m³`) and **`+1.01%`** in VTX default freshwater (`999.1 kg/m³`) — zero-power fail-safe surfacing in both media |
| **Kinematic Tree** | **18 rigid bodies**, **25 kinematic DOFs** / **23 independent DOFs** (cam-coupled wing sweep + inward retract via `<equality><joint>`) |
| **Main Hydro-Wings (`2×`)** | Symmetric NACA 0010 w/ Ti-6Al-4V leading edges: **`2.100 m`** deployed (`20°` sweep) ↔ **`1.260 m`** sprint (`58°` sweep + `0.255 m`/side inward retract), `±18°` pitch |
| **Aft X-Tail (`4×`)** | `±45° / ±135°` all-moving cruciform fins (`1.040 m` diagonal span, `0.735 × 0.735 m` box inside hull diameter, `±25°` deflection) |
| **Coaxial Pump-Jet** | `Ø0.480 m` shroud, `Ø0.410 m` coaxial rotors (`7`-blade fore CW + `5`-blade aft CCW), `320 kW` cont / `450 kW` 15 s boost, `±1,200 N·m` differential roll kick |
| **Scissored CMG Core** | Twin `Ø0.440 m` `29.0 kg` flywheels (`10,000 RPM`, `2H = 1,989.91 N·m·s`, `|γ| ≤ 60°`, `τ_peak = 5,969.7 N·m`, `τ_z ≡ 0`); cuts wave-slam roll `40° → 8.2°`, snap-arrests `270°/s` roll in `0.110 s` |
| **Inner Cockpit Cradle** | `150 kg` (`I_xx = 8.28 kg·m²`) on `360°` axial slewing ring (`HORIZON-LOCK`, `SPORT-BANK`, `HULL-LOCK`) |
| **Flank Typography** | Non-mirrored left-to-right **`VTX / JS - Habilis`** branding on **both** port (`+Y`) and starboard (`-Y`) forward flanks (`s = 0.70–1.35 m`) |

---

## 3. Repository & Asset Layout

| Path | Stage | Purpose |
| :--- | :---: | :--- |
| [`assets/vtx_habilis/js_habilis_specs_r01.json`](../../assets/vtx_habilis/js_habilis_specs_r01.json) | 1 | Single-source master JSON specification |
| [`assets/vtx_habilis/js_habilis_r01.glb`](../../assets/vtx_habilis/js_habilis_r01.glb) | 2 | Pure-Python base visual GLB (exact MuJoCo node hierarchy & origins) |
| [`assets/vtx_habilis/js_habilis_r01.xml`](../../assets/vtx_habilis/js_habilis_r01.xml) | 2 | Standalone 400 Hz `implicitfast` MuJoCo model (`density="0" viscosity="0"`) |
| [`assets/vtx_habilis/fragments/js_habilis_r01.xml`](../../assets/vtx_habilis/fragments/js_habilis_r01.xml) | 2 | Host-ready `<mujocoinclude>` fragment (`js_habilis_r01__` namespace) |
| [`assets/vtx_habilis/manifest.json`](../../assets/vtx_habilis/manifest.json) | 2 | SHA-256 pinned catalogue manifest (`placements: []`) |
| [`src/habilis/hydro_cmg_plant.py`](../../src/habilis/hydro_cmg_plant.py) | 3 | Standalone 400 Hz `mj_applyFT` dual-medium hydro/aero & scissored CMG plant |
| [`src/habilis/gates.py`](../../src/habilis/gates.py) | 3 | Automated `H01–H05` verification gate runner & Option A/B CMG benchmark |
| [`tools/habilis/build_habilis_finish.py`](../../tools/habilis/build_habilis_finish.py) | 4 | Decoupled procedural PBR texture & glTF 2.0 animation finish builder |
| [`assets/vtx_habilis/finish/js_habilis_r01_finish.glb`](../../assets/vtx_habilis/finish/js_habilis_r01_finish.glb) | 4 | Pivot-locked (`±0.1 mm`) hero finish GLB with embedded 1024² PBR maps & 4 animation clips |
| [`assets/vtx_habilis/finish/finish_manifest.json`](../../assets/vtx_habilis/finish/finish_manifest.json) | 4 | Finish GLB SHA-256 pin, material/texture inventory, animation metadata & parity report |

---

## 4. Stage 4 Hero Finish Skin & Embedded glTF 2.0 Animations

The finish GLB (`assets/vtx_habilis/finish/js_habilis_r01_finish.glb`) is strictly **render-skin-only** and self-contained (zero external texture URIs):

### 4.1 Embedded Procedural PBR Materials & Textures (13 Embedded PNGs)
- **`MAT_Habilis_TealBlue_Hero` (`#0E7C8E`):** 1024×1024 procedural sleek satin metallic teal-blue 2×2 twill carbon weave albedo (`tex_teal_carbon_albedo`), matching glTF metallic-roughness map (`tex_teal_carbon_mr`, metallic `~0.42`, satin roughness `~0.26`), tangent-space weave + recessed aerospace panel seam normal map (`tex_teal_carbon_normal`), and `KHR_materials_clearcoat` (`0.65 / 0.14`).
- **`MAT_Habilis_TealBlue_Deep` (`#094E5C`):** 1024×1024 deep oceanic satin ventral hull weave albedo, MR, and normal maps (`tex_teal_deep_{albedo,mr,normal}`) with `KHR_materials_clearcoat` (`0.25 / 0.28`).
- **`MAT_Habilis_Forged_Carbon` (`#16222A`):** 1024×1024 tileable ocean-slate chopped-tow forged-carbon flake albedo, MR, and normal maps (`tex_forged_carbon_{albedo,mr,normal}`) for the mid-hull CMG gyro collar and internal stator ring (`KHR_materials_clearcoat` `0.40 / 0.22`).
- **`MAT_Habilis_Brushed_Ti` (`#7D94A1`):** 1024×1024 anisotropic brushed Ti-6Al-4V Grade 5 streak albedo, MR, and normal maps (`tex_brushed_ti_{albedo,mr,normal}`) on wing/X-tail leading edges, nose tip, canopy bezel, and CMG gimbals (normal grain also shared on `MAT_Habilis_Dark_Anodized` and `MAT_Habilis_CMG_Rotor_Steel`).
- **`MAT_Habilis_Canopy_Glass` (`#0C1D26`):** Smoke-tinted Lexan MR10 (`alphaMode: BLEND`, `alpha: 0.38`, `doubleSided: true`, `KHR_materials_clearcoat: 1.0 / 0.02`).
- **`MAT_Habilis_Cyan_Telemetry` (`#00E5FF`, `emissiveStrength: 5.0`) & `MAT_Habilis_Amber_Status` (`#FF6B1A`, `emissiveStrength: 6.0`):** HDR glowing nose ring, gyro-collar rings, nozzle lip, and twin canted gyro-load flank slashes (`//`) via `KHR_materials_emissive_strength`.
- **`MAT_Habilis_Branding_Decal`:** Crisp `2048×512` transparent RGBA PNG decal (`tex_flank_signature_decal`, `VTX / JS - Habilis`, `CLAMP_TO_EDGE`, `alphaMode: BLEND`) applied to **both** port (`+Y`) and starboard (`-Y`) forward flank patches with independent non-mirrored left-to-right UVs.

### 4.2 Embedded Control & Dual-Mode Movement Clips
Every animation starts and finishes at the exact **rest pose (`t = 0`)** matching the base `.glb` node transforms to `0.0000 mm`, passing `verify_finish_skin(..., tolerance_m=0.0001)` with zero pivot drift:

| # | Clip Name | Duration | Channels | Motion Showcase |
| :-: | :--- | :---: | :---: | :--- |
| 1 | `01_Full_Controls_And_DualMode_Showcase` | `12.0 s` | `20` | Full dual-medium showcase: wing sweep (`20° ↔ 58°`) + cam-coupled inward retract (`0.255 m`), wing pitch (`±18°`), X-tail deflection (`±25°`), coaxial `7+5` counter-rotating pump-jet rotors (`±12` revs), twin scissored CMG gimbals (`±38°` X / `±48°` Y) + flywheels, and `360°` axial outer-hull barrel roll while `cockpit_cradle` counter-rotates to hold `0°` Horizon-Lock (`1.11e-15` max world rotation error) |
| 2 | `02_Wing_Sweep_And_Retract` | `4.0 s` | `6` | Smooth `20° ↔ 58°` sweep + cam-coupled `0.255 m`/side inward retract (`2.100 m ↔ 1.261 m` span) and `±18°` collective/differential hydro-wing pitch |
| 3 | `03_CMG_Scissor_And_Horizon_Lock` | `6.0 s` | `8` | Scissored twin CMG gimbal precession (`±55°` Y / `±45°` X symmetric scissor) + counter-spinning flywheels + `360°` hull axial barrel roll with counter-rotating `cockpit_cradle` Horizon-Lock (`8.88e-16` max error) |
| 4 | `04_Coaxial_PumpJet_And_XTail` | `4.0 s` | `6` | Continuous counter-rotating `7`-blade fore CW + `5`-blade aft CCW coaxial pump-jet rotors (`±6` revs) paired with pitch/yaw/roll X-tail fin deflections (`±25°`) |

---

## 5. Build & Verification Commands

```bash
# 1. Stage 2: Build base GLB, standalone MJCF, <mujocoinclude> fragment & manifest
PYTHONPATH=src /home/antigravity/.venvs/nevaldi/bin/python -m vtx_asset_pipeline \
    build assets/vtx_habilis/js_habilis_specs_r01.json --out assets/vtx_habilis

# 2. Stage 3a: Verify catalogue SHA-256s, bounds, GLB-to-MuJoCo origins & 400 Hz rest parity
PYTHONPATH=src /home/antigravity/.venvs/nevaldi/bin/python -m vtx_asset_pipeline \
    verify assets/vtx_habilis/manifest.json

# 3. Stage 4: Build pivot-locked finish GLB + embedded textures & animations
PYTHONPATH=src /home/antigravity/.venvs/nevaldi/bin/python \
    tools/habilis/build_habilis_finish.py

# 4. Run full Habilis + VTX regression suite
PYTHONPATH=src /home/antigravity/.venvs/nevaldi/bin/pytest -v \
    tests/habilis/ tests/test_ovb_catalogue.py tests/test_flown_revisions.py
```

---

## 6. Verification Receipts

### 6.1 Pinned Stage 1–2 & Stage 4 Artifacts (`assets/vtx_habilis/`)
| Artifact | Size | SHA-256 |
| :--- | :---: | :--- |
| `js_habilis_specs_r01.json` | `39,993 B` | `8b21c7e38876df266c14ecabdffb8344b7ef0ea3639cc75cd4c12328d7646bd8` |
| `js_habilis_r01.glb` | `870,112 B` | `323fb6833a596e138c4ce47fe21e000799a86eb0b8d4037b3c890c9cca4f8353` |
| `js_habilis_r01.xml` | `24,612 B` | `e857c4696e955ce3544649f61e4daf19dbe73d770b09e2ca63223218b8e93f73` |
| `fragments/js_habilis_r01.xml` | `23,604 B` | `731ff470ab7d44fe1a386a204baa5d96cf1d8460b412cbcf02dbeda5879beaed` |
| `manifest.json` | `1,872 B` | `92a03030a00a2d0fc6443610d1808445b23dbb04b7115909cd47da9d44ef503c` |
| `finish/js_habilis_r01_finish.glb` | `3,270,532 B` | `79cbc508a6991d559a1550399d7327c3cb07b8b901faaa78d9f40b76182948e0` |
| `finish/finish_manifest.json` | `5,205 B` | `efe4d48dc440755f4f38efdc712b72a26203b78c7e7cda2422b09ed7d56f2499` |

### 6.2 Stage 2–4 Checks & Runtime Isolation
- **Stage 2 Zero-Blender Build (`vtx_asset_pipeline build`):** `0.18–0.23 s`, 100% byte-identical deterministic rebuild; Blender 4.0.2 glTF import clean in `0.17 s`.
- **Stage 3a Catalogue & Parity (`verify_manifest`):** **PASS** — `0` self-collisions (rest + extreme sweep/pitch/X-tail), `0.00e+00 m` GLB-to-MuJoCo world & local origin error, `0.00e+00` qpos/qvel fragment-vs-standalone parity over `400` steps @ `400 Hz` on `Z = -1.0 m` floor, `placements == []`, `density == 0`, `viscosity == 0`.
- **Compiled Occupied Mass Properties:** `1,282.00 kg`, `CG = [+0.3219, 0.0, -0.0742] m`, `I_cg = {Ixx: 76.57, Iyy: 1775.46, Izz: 1776.01, Ixz: +43.21} kg·m²` (strictly SPD); visual bounds `[-2.4, -1.050001, -0.4]..[2.4, 1.050001, 0.4] m`; wing span `2.1000 m` deployed ↔ `1.2613 m` sprint.
- **Stage 4 Finish Skin (`build_habilis_finish.py` + `verify_finish_skin`):** **PASS** — `~2.6–2.9 s` deterministic rebuild, `18` nodes, `12` materials, `13` embedded PNG textures, `4` animation clips, `0.000000 m` world/local pivot & bounds error (`tolerance_m = 0.0001 m`), Blender 4.0.2 glTF import clean in `0.17 s`, non-mirrored left-to-right `VTX / JS - Habilis` decals verified on both port (`+Y`) and starboard (`-Y`) renders.
- **Untouched VTX Runtime Guard:** `src/vtx/` untouched (`vtx.live_server.RUNTIME_SOURCE_SHA256 == 00aaaef40a13f1480f765523d23a9443da3b60483162e0168fae8d007780c213`); primary checkout untouched.

