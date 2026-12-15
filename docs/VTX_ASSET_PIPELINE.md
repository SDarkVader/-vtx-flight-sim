# VTX Spec-First Asset Pipeline

The **VTX Spec-First Asset Pipeline** (`src/vtx_asset_pipeline/`) is VTX's reusable, deterministic, four-stage workflow for authoring vehicles and environment assets directly from a single declarative JSON specification into pinned glTF 2.0 visuals, 400 Hz MuJoCo physics models, host-ready `<mujocoinclude>` fragments, and optional decoupled hero finish skins.

Modeled directly on VTX's **OVB staging architecture** (`assets/vtx_ovb/manifest.json`, `tools/build_ovb_finish.py`, `tests/test_ovb_catalogue.py`, and `native/world/ovb_finish.gd`), the pipeline enforces **zero visual-vs-physics drift** while keeping `src/vtx/` and its verified runtime fingerprint (`RUNTIME_SOURCE_SHA256`) completely untouched.

---

## 1. Four-Stage Architecture

| Stage | Inputs & Tooling | Target Time | Deliverables & Contracts |
| :--- | :--- | :---: | :--- |
| **1. Master JSON Spec & Signed 2D Lock** | Declarative `<asset>_specs_<rev>.json` (`vtx.asset.specs.*`) + signed 2D reference plates | Once per revision | Single source of truth for dimensions, coordinate datum, mass/CG/inertia, 18-body kinematic tree, joints, `<equality>` couplings, `<contact><exclude>` guards, PBR material chips, flank signature rules, and acceptance gates. |
| **2. Pure-Python / NumPy Core Build** *(Zero Blender)* | `python -m vtx_asset_pipeline build <spec.json> --out <dir>` | **`< 1 s`** | Deterministic binary **base `.glb`** (exact Y-up pivots matching MuJoCo bodies), **standalone 400 Hz `.xml`**, host-ready **`fragments/<id>.xml`** (`<mujocoinclude>`, namespaced `<id>__`, zero infinite planes/cameras/defaults), SHA-256 **`manifest.json`** (`placements: []`), and **`.gitattributes`**. |
| **3. Catalogue & 400 Hz Physics Gates** | `python -m vtx_asset_pipeline verify <manifest.json>` + standalone package (e.g. `src/habilis/`) + `pytest` | **`< 25 s`** | Verifies SHA-256 digests, binary GLB `POSITION` bounds (`atol = 1e-6 m`), **every GLB node origin vs compiled MuJoCo body world pos (`< 1e-5 m`)**, fragment XML purity, **fragment-vs-standalone rest parity (`< 1e-10` over 400 steps @ 400 Hz)**, and domain acceptance gates before investing artist effort. |
| **4. Decoupled Pivot-Locked Finish Skin & Animations** | Per-asset finish builder (e.g. `tools/habilis/build_habilis_finish.py`) guarded by `verify_finish_skin(..., tolerance_m=0.0001)` | **`< 5 s`** | Strictly **render-skin-only** (`finish/<id>_finish.glb` + `finish_manifest.json` + `.gitattributes`): procedural 1024² PBR textures, clearcoat glass, HDR emissives (`KHR_materials_emissive_strength`), non-mirrored L-to-R decals, and embedded glTF 2.0 showcase animations whose `t = 0` rest pose matches base pivots to **`±0.1 mm` (`0.0001 m`)**. Fails closed to base `.glb` on any mismatch; **never alters physics, colliders, or body origins**. |

---

## 2. Coordinate Basis & Hard Engineering Invariants

### 2.1 Right-Handed Coordinate Transform
- **Authoring / MuJoCo Frame (VTX Z-up):** `+X` forward (nose / east), `+Y` port / left (north), `+Z` up, SI metres (`1.0 = 1 m`).
- **glTF 2.0 Binary Frame (Y-up):** Derived deterministically via `Rx(-90°)`:
  - Forward export (VTX Z-up → glTF Y-up): `(x, y, z)_VTX → (x, z, -y)_glTF`
  - Inverse verification (glTF Y-up → VTX Z-up): `(X, Y, Z)_glTF → (X, -Z, Y)_VTX`
- **No double conversion:** Viewers and Godot/Three.js loaders import the root at unit scale (`1, 1, 1`) and identity transform.

### 2.2 Mandatory VTX MuJoCo Guards
1. **400 Hz Implicitfast Solver Contract:**
   `<option timestep="0.0025" gravity="0 0 -9.80665" integrator="implicitfast" cone="elliptic" impratio="5" iterations="60" tolerance="1e-8" density="0" viscosity="0"/>`
2. **`BUG-02` Zero Built-in Fluid Guard:** `density="0" viscosity="0"` is mandatory in MJCF so MuJoCo's built-in box-fluid approximation never leaks visual geometry or spinning internal flywheels into dynamics. All hydrodynamic and aerodynamic wrenches are injected explicitly via `mj_applyFT` from the standalone physics module.
3. **`BUG-01` Explicit Self-Collision Exclusion:** Declare `<contact><exclude>` pairs for all adjacent and multi-hop internal sub-assemblies while keeping exterior collision geoms active (`contype="1" conaffinity="1"`).
4. **Zero-Placement Catalogue Rule:** `manifest.json` always ships with `"placements": []`, `"identity_transform": true`, and `"static_preview_only": true`. Staging an asset in the catalogue never spawns it in a world, alters a live flight, or promotes an aircraft.
5. **Untouched Live Runtime Guard:** New vehicle/environment packages live outside `src/vtx/` (e.g. `src/vtx_asset_pipeline/`, `src/habilis/`), keeping `vtx.live_server.RUNTIME_SOURCE_SHA256` byte-identical to `inputs/flight_revisions.json`.

### 2.3 Stage 4 Render-Skin-Only Contract (`±0.1 mm`)
Modeled on [`native/world/ovb_finish.gd`](../native/world/ovb_finish.gd), `vtx_asset_pipeline.catalogue.verify_finish_skin` enforces:
- **Exact SHA-256 Pinning** (when `expected_sha256` is provided via `finish_manifest.json`).
- **Exact Node Name & Parent Hierarchy Parity:** Every named node in the base GLB must appear with the exact same name and parent relationship in the finish GLB (no renamed, missing, or reparented bodies).
- **Exact Rest-Pose Pivot Lock (`TOLERANCE_M = 0.0001 m`):** At `t = 0` rest pose, every node's world/local transform must match the base GLB within `0.1 mm`.
- **Bounded Surface Relief:** Visual mesh bounds stay strictly bounded relative to the base GLB so surface reliefs, panel seams, and `1.5 mm` proud decals never distort silhouette envelopes.
- **Fail-Closed Fallback:** If any check fails at runtime or build time, the finish build raises loudly and any runtime loader discards the finish skin and retains the authoritative base GLB intact.

---

## 3. Reusable Package Layout (`src/vtx_asset_pipeline/`)

```text
src/vtx_asset_pipeline/
├── __init__.py        # Public API exports
├── __main__.py        # Module entrypoint: python -m vtx_asset_pipeline
├── cli.py             # Subcommands: build, verify
├── schema.py          # Spec validation & sRGB-to-linear material helpers
├── geometry.py        # Pure-Python/NumPy parametric Z-up mesh generators
├── glb_builder.py     # Deterministic single-BIN glTF 2.0 writer (+ embedded textures & animations)
├── mjcf_compiler.py   # Standalone 400 Hz MJCF + host-ready <mujocoinclude> fragment compiler
└── catalogue.py       # SHA-256 manifest builder, binary GLB/MuJoCo parity & finish-skin verifier
```

---

## 4. Exact CLI Commands

Run from the worktree root using the configured Python environment:

```bash
# Stage 2: Deterministically build base GLB, standalone MJCF, <mujocoinclude> fragment,
#          manifest.json, and .gitattributes from a single spec JSON (< 1 s)
PYTHONPATH=src /home/antigravity/.venvs/nevaldi/bin/python -m vtx_asset_pipeline \
    build assets/vtx_habilis/js_habilis_specs_r01.json --out assets/vtx_habilis

# Stage 3a: Verify SHA-256 pins, binary GLB bounds (1e-6 m), GLB-to-MuJoCo body origins
#           (< 1e-5 m), fragment XML purity, and 400 Hz supported-rest parity (< 1e-10)
PYTHONPATH=src /home/antigravity/.venvs/nevaldi/bin/python -m vtx_asset_pipeline \
    verify assets/vtx_habilis/manifest.json

# Stage 4: Build decoupled pivot-locked hero finish GLB + embedded textures & animations
#          (runs verify_finish_skin(..., tolerance_m=0.0001) automatically before saving)
PYTHONPATH=src /home/antigravity/.venvs/nevaldi/bin/python \
    tools/habilis/build_habilis_finish.py

# Stage 3b + Full Regression Verification (catalogue, physics gates, OVB, flown revisions)
PYTHONPATH=src /home/antigravity/.venvs/nevaldi/bin/pytest -v \
    tests/habilis/ tests/test_ovb_catalogue.py tests/test_flown_revisions.py
```

---

## 5. Template: Adding Any New VTX Vehicle or Environment Asset

Follow this six-step recipe to bring a new asset (`<asset_id>`, e.g. `js_mycraft_r01` or `harbour_crane_r01`) from concept to pinned catalogue without touching `src/vtx/`:

### Step 1 — Create Isolated Asset, Code & Doc Directories
```text
assets/vtx_<family>/
├── <asset_id>_specs_r01.json     # Stage 1 master declarative spec
├── <asset_id>.glb                # Stage 2 base visual GLB (generated)
├── <asset_id>.xml                # Stage 2 standalone 400 Hz MJCF (generated)
├── fragments/<asset_id>.xml      # Stage 2 host-ready <mujocoinclude> (generated)
├── manifest.json                 # Stage 2 SHA-256 catalogue pin (generated, placements: [])
├── .gitattributes                # Stage 2 cross-OS byte pin (generated)
└── finish/                       # Stage 4 optional decoupled finish skin
    ├── <asset_id>_finish.glb     # Procedural PBR textures + embedded animations
    ├── finish_manifest.json      # Finish SHA-256, clip inventory & tolerance report
    └── .gitattributes
src/<family>/                     # Stage 3 standalone 400 Hz dynamics & acceptance gates
tools/<family>/build_<family>_finish.py  # Stage 4 finish-skin generator
tests/<family>/                   # Catalogue, physics & finish-skin pytest suite
docs/<family>/                    # Engineering docs + signed 2D reference plates
```

### Step 2 — Author the Single-Source Spec (`<asset_id>_specs_r01.json`)
Start from this minimal declarative template (see [`assets/vtx_habilis/js_habilis_specs_r01.json`](../assets/vtx_habilis/js_habilis_specs_r01.json) for a full 18-body vehicle example):

```json
{
  "schema": "vtx.asset.specs.v1",
  "revision": "R0.1",
  "status": "PROPOSAL_R01",
  "vehicle_id": "my_asset_r01",
  "display_name": "VTX My Asset (R0.1)",
  "coordinate_basis": "VTX/MuJoCo Z-up (+X forward, +Y port/left, +Z up, metres); GLB exported Y-up via Rx(-90 deg) -> (X, Z, -Y)",
  "origin_datum": {
    "ground_pivot_enu_m": [0.0, 0.0, 0.0]
  },
  "physics": {
    "sim_freq_hz": 400,
    "timestep_s": 0.0025,
    "gravity_z_mps2": -9.80665,
    "integrator": "implicitfast",
    "cone": "elliptic",
    "impratio": 5,
    "iterations": 60,
    "tolerance": 1e-8,
    "mjcf_option_density": 0.0,
    "mjcf_option_viscosity": 0.0
  },
  "pipeline_contract": {
    "catalogue_schema": "vtx.ovb.catalogue.v1",
    "fragment_prefix": "my_asset_r01__",
    "placements": [],
    "finish_skin_pivot_tolerance_m": 0.0001,
    "catalogue_origin_tolerance_m": 0.00001,
    "bounds_tolerance_m": 0.000001
  },
  "materials": {
    "MAT_Primary": {
      "srgb_hex": "#0E7C8E",
      "metallic": 0.42,
      "roughness": 0.28,
      "clearcoat": 0.65,
      "clearcoat_roughness": 0.14,
      "emissive_strength": 0.0
    }
  },
  "bodies": [
    {
      "id": "root_body",
      "parent": "world",
      "pos_m": [0.0, 0.0, 0.0],
      "inertial": {
        "mass_kg": 100.0,
        "pos_m": [0.0, 0.0, 0.0],
        "diaginertia": [10.0, 20.0, 20.0]
      },
      "joints": [
        {"name": "j_root_free", "type": "free"}
      ],
      "visual_parts": [
        {"type": "box", "params": {"size_m": [1.0, 0.5, 0.5], "material": "MAT_Primary"}}
      ],
      "collision_geoms": [
        {"name": "root_col", "type": "box", "pos_m": [0.0, 0.0, 0.0], "size": [0.5, 0.25, 0.25], "contype": 1, "conaffinity": 1, "material": "MAT_Primary"}
      ]
    }
  ]
}
```

### Step 3 — Run Stage 2 Core Build & Stage 3 Catalogue Verification
```bash
PYTHONPATH=src python -m vtx_asset_pipeline build assets/vtx_<family>/<asset_id>_specs_r01.json --out assets/vtx_<family>
PYTHONPATH=src python -m vtx_asset_pipeline verify assets/vtx_<family>/manifest.json
```
Confirm zero self-collisions, exact mass/CG/inertia, `< 1e-5 m` GLB-to-MuJoCo body origin agreement, and `< 1e-10` fragment-vs-standalone rest parity over 400 steps.

### Step 4 — Implement Standalone 400 Hz Physics & Acceptance Gates
Write external force/controller plugins (`mj_applyFT`) and quantitative acceptance tests in `src/<family>/` and `tests/<family>/`. Never modify `src/vtx/` while iterating on a new asset.

### Step 5 — Layer Stage 4 Finish Skin & Embedded Animations
Author `tools/<family>/build_<family>_finish.py` using `vtx_asset_pipeline` (`build_spec_scene_components`, `build_glb_with_animations`, `make_vtx_rotation_channel`, `make_vtx_translation_channel`, `render_flank_decal_png`, `verify_finish_skin`) to enrich materials with procedural Pillow/NumPy PBR textures (albedo, metallicRoughness, normal), HDR emissives (`KHR_materials_emissive_strength`), non-mirrored left-to-right decals, and glTF 2.0 keyframe animations (preserving exact rest pose at `t = 0`). Call `verify_finish_skin(base_glb, finish_glb, tolerance_m=0.0001, raise_on_error=True)` inside the build script itself so any pivot or hierarchy drift fails the build immediately.

### Step 6 — Pin Tests & Visually Inspect Multi-Angle Renders
Add a catalogue + negative finish-skin rejection test (proving a `0.5 mm` pivot shift or renamed node fails `verify_finish_skin`) and inspect rendered port + starboard views to verify decals, silhouette, and material contrast before requesting owner review.

---

## 6. Reference Benchmark: VTX JS-Habilis (R0.1)

First showcase vehicle compiled end-to-end through Stages 1–4 inside isolated worktree `work/asset-pipeline-habilis`:

| Stage | Artifact / Check | Verified Measurement |
| :---: | :--- | :--- |
| **2** | `vtx_asset_pipeline build` (`assets/vtx_habilis/`) | `0.18–0.23 s`, 100% byte-identical deterministic rebuild (`js_habilis_r01.glb`: `870,112 B`, Blender 4.0.2 import `0.17 s`) |
| **3a** | `vtx_asset_pipeline verify` (`manifest.json`) | **PASS** — `0` self-collisions, `0.00e+00 m` GLB-to-MuJoCo world & local origin error, `0.00e+00` 400-step fragment parity, `placements == []`, `density == 0`, `viscosity == 0` |
| **4** | `tools/habilis/build_habilis_finish.py` (`finish/js_habilis_r01_finish.glb`) | `~2.6–2.9 s`, 100% byte-identical deterministic rebuild (`3,270,532 B`, 13 embedded PNG textures, 4 glTF 2.0 animations, Blender 4.0.2 import `0.17 s`, `verify_finish_skin` **PASS** at `0.000000 m` pivot & bounds error) |
| **Guard** | `vtx.live_server.RUNTIME_SOURCE_SHA256` | Untouched: `00aaaef40a13f1480f765523d23a9443da3b60483162e0168fae8d007780c213` |

