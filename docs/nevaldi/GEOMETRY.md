# VTX JS–Nevaldi (R0.1) — Geometry, Hardpoints & Kinematic Hierarchy

All engineering coordinates are in the **VTX / MuJoCo / Blender body frame** (`+X` forward, `+Y` port/left, `+Z` up, metres; road plane `Z = 0`, datum origin `(0, 0, 0)` midway between front and rear axle projections). Exported `.glb` files use standard glTF 2.0 right-handed **Y-up** via $R_x(-90^\circ)$: $(x, y, z)_{\text{VTX}} \to (x, z, -y)_{\text{glTF}}$.

Every measured dimension below comes directly from `assets/derived/nevaldi/asset_build_manifest.json` (Blender 4.0.2 parametric build `tools/nevaldi/build_nevaldi_assets.py`) and the compiled 400 Hz MuJoCo models.

---

## 1. Visual gallery & orthographic views (`nv001`)

| | |
| --- | --- |
| ![Left profile view — readable VTX / JS - Nevaldi decal](images/render_profile_left.png) | ![Right profile view — readable VTX / JS - Nevaldi decal](images/render_profile_right.png) |
| **Port (+Y) left profile** — left-to-right readable `VTX / JS - Nevaldi` flank decal | **Starboard (−Y) right profile** — independently UV-mapped left-to-right decal (non-mirrored) |
| ![Top orthographic plan view](images/render_top_plan.png) | ![Front orthographic view](images/render_front_ortho.png) |
| **Top orthographic plan** — 3.400 × 0.859 m envelope, 4 lift nacelles, swept handlebars | **Front orthographic** — split-arch hubless fork shrouds, twin DRL blades, 0.220 m crowned front tyre |
| ![Rear three-quarter showcase](images/render_rear_34.png) | ![Underbody lift-fan ducts and V-belly pan](images/render_underbody_ducts.png) |
| **Rear three-quarter** — burnt-orange tail overhang, diagonal slate-teal swingarm, 0.300 m hubless rear wheel | **Underbody** — tapered V-belly pan (`0.179 m` clearance) & 4× recessed Ø0.300 m shrouded lift ducts |

---

## 2. R0.1 specification reconciliation & measured Blender/GLB hardpoint audit

The R0.1 concept defines two closely related engineering drafts: **`nv001`** (default NV-001 JSON/Python specification) and **`drawing_r01`** (GA dimensioned drawing `VTX_JS-Nevaldi_R01_Engineering_Spec.txt`). Both are built and verified within the **±5.0 mm** R0.1 authoring target across every primary hardpoint.

| Parameter | `nv001` Spec | `nv001` Measured (`.blend`/`.glb`) | `nv001` Error | `drawing_r01` Spec | `drawing_r01` Measured (`.blend`/`.glb`) | `drawing_r01` Error |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Overall length `X` (m) | `3.4000` | `3.40000` (`−1.670..+1.730`) | `0.000 mm` | `3.4000` | `3.40000` (`−1.700..+1.700`) | `0.000 mm` |
| Overall width `Y` (m) | `0.8600` | `0.85939` (`±0.42969`) | `−0.610 mm` | `0.9200` | `0.91977` (`±0.45988`) | `−0.230 mm` |
| Overall height `Z` (m) | `0.9000` | `0.89849` (`0.000..0.89849`) | `−1.510 mm` | `0.9200` | `0.91866` (`0.000..0.91866`) | `−1.340 mm` |
| Wheelbase (m) | `2.4200` | `2.42000` | `0.0001 mm` | `2.4800` | `2.48000` | `0.0000 mm` |
| Front axle `(X, Y, Z)` (m) | `(1.210, 0, 0.380)` | `(1.21000, 0.0, 0.38000)` | `0.0001 mm` | `(1.240, 0, 0.420)` | `(1.24000, 0.0, 0.42000)` | `0.0000 mm` |
| Rear axle `(X, Y, Z)` (m) | `(−1.210, 0, 0.410)` | `(−1.21000, 0.0, 0.41000)` | `0.0000 mm` | `(−1.240, 0, 0.420)` | `(−1.24000, 0.0, 0.42000)` | `0.0000 mm` |
| Front steer pivot `(X, Y, Z)` (m) | `(1.00486, 0, 0.780)` | `(1.00486, 0.0, 0.78000)` | `0.0000 mm` | `(1.03986, 0, 0.780)` | `(1.03986, 0.0, 0.78000)` | `0.0000 mm` |
| Front tyre bottom `Z_min` (m) | `0.0000` | `0.00000` | `0.000 mm` | `0.0000` | `0.00000` | `0.000 mm` |
| Rear tyre bottom `Z_min` (m) | `0.0000` | `0.00000` | `0.000 mm` | `0.0000` | `0.00000` | `0.000 mm` |
| Front / Rear tyre widths (m) | `0.220 / 0.300` | `0.22000 / 0.30000` | `0.000 mm` | `0.180 / 0.260` | `0.18000 / 0.26000` | `0.000 mm` |
| Belly ground clearance `Z` (m) | `0.1800` | `0.17919` | `0.815 mm` | `0.1400` | `0.13919` | `0.815 mm` |
| Seat reference height `Z` (m) | `0.6400` | `0.64322` | `3.222 mm` | `0.6300` | `0.63322` | `3.222 mm` |
| Steering rake / mechanical trail | `22.0°` / `0.110 m` | `22.0°` / `0.110 m` | Exact | `22.0°` / `0.115 m` | `22.0°` / `0.115 m` | Exact |
| Steering lock range | `±28.0°` | `±28.0°` | Exact | `±24.0°` | `±24.0°` | Exact |
| Hover lift stations `(X_f/X_r, ±Y, Z)` | `(+0.98/−1.00, ±0.25, 0.25)` | Nacelles at `Z=0.628/0.668` above wheel arches; sites at exact `Z=0.250` | Exact `(X, Y)` | `(+0.58/−0.62, ±0.28, 0.48)` | Nacelles & sites at exact `Z=0.480` | Exact `(X, Y, Z)` |

> **Engineering packaging note on `nv001` lift-duct nacelle Z height:** In `nv001`, the four physics lift-force application sites sit at the spec coordinates `X = +0.98/−1.00 m, Y = ±0.25 m, Z = 0.25 m` (strictly preserving the 400 Hz physics lever arms and thrust allocation), while the visual Ø0.300 m shrouded duct nacelles are positioned cleanly above the front/rear wheel-arch sweep at `Z = 0.628 m` (front) and `Z = 0.668 m` (rear) so the hubless tyres clear full ±28° steering lock and +95 mm bump compression without visual clipping. In `drawing_r01`, the inboard station coordinates `(+0.58/−0.62, ±0.28, 0.48)` place the ducts clear of the arches at the exact spec `Z = 0.480 m`.

---

## 3. Articulated GLB kinematic node hierarchy & glTF `extras` contract

Both `.blend` masters and all three `.glb` exports share the exact 6-body kinematic parent–child tree of the 400 Hz MuJoCo MJCF model, with machine-readable `extras` metadata preserved on every joint empty (`export_extras=True`).

```text
VTX_NEVALDI_ROOT                 [0, 0, 0]          (profile_id, units="m", sim_rate_hz=400, livery)
└── chassis                      [0, 0, 0]          (mujoco_body="chassis", mujoco_joint="root_free")
    ├── 69 visual bodywork/light/duct/saddle/decal meshes (nv001)
    ├── front_steer              [1.00486, 0, 0.78] (j_steer: hinge, axis=[-0.37461, 0, 0.92718], ±28° / ±24°)
    │   ├── 9 upper fork / yoke / handlebar / HUD meshes
    │   └── front_fork_lower     [+0.20514, 0, -0.40] rel -> world [1.21, 0, 0.38] (j_susp_front: slide, [-0.055, +0.095] m)
    │       ├── 8 split-arch lower fork shroud & caliper carrier meshes
    │       └── front_wheel      [0, 0, 0] rel -> world [1.21, 0, 0.38] (j_front_wheel: hinge, axis=[0, 1, 0])
    │           └── 7 hollow hubless wheel meshes (tyre, orbital rim, teal outer ring, burnt-orange inner ring, spin lugs)
    └── rear_swingarm            [-1.21, 0, 0.41]   (j_susp_rear: slide, axis=[0, 0, 1], [-0.055, +0.095] m)
        ├── 8 diagonal brushed slate-teal swingarm blade & stator carrier meshes
        └── rear_wheel           [0, 0, 0] rel -> world [-1.21, 0, 0.41] (j_rear_wheel: hinge, axis=[0, 1, 0])
            └── 7 hollow hubless Donut-motor wheel meshes (wide tyre, rim, dual teal/orange rings, lugs)
```

*(For `drawing_r01`, `front_steer` sits at `[1.03986, 0, 0.78]`, `front_fork_lower`/`front_wheel` at `[1.24, 0, 0.42]`, and `rear_swingarm`/`rear_wheel` at `[-1.24, 0, 0.42]`.)*

---

## 4. Blender `.blend` collection structure & GLB export inventory

Every `.blend` master packs all 12 PNG textures (`bpy.ops.file.pack_all()`) and organizes geometry into five clean inspection collections:

1. `01_Visual_Vehicle` — Sculpted hero bodywork, hubless wheels, 4 lift ducts, saddle, lights, and readable port/starboard decals under `VTX_NEVALDI_ROOT`.
2. `02_Reference_Rider` — Articulated 1.85 m / 85 kg tucked sport-bike rider reference (hidden in clean hero renders & clean visual GLB; visible in physics-overlay GLB and physics-overlay render).
3. `03_Physics_Colliders` — Exact MuJoCo crowned tyre ellipsoids (`col_front_tyre`, `col_rear_tyre`) and arch-cleared hull colliders (`col_hull_belly`, `col_hull_upper`, `col_hull_nose`, `col_hull_tail`).
4. `04_Mass_Packaging_And_Sites` — Exact MuJoCo mass-bearing internal blocks (`mass_monocoque`, `mass_battery_pack`, `mass_rear_drivetrain`, 4× `mass_lift_*`, `mass_front_steer`, `mass_front_fork_lower`, `mass_rear_swingarm`) plus datum markers for `imu_site`, `cg_ref_site`, 4× `lift_*`, and 4× `rf_*`.
5. `05_Studio_Lighting_And_Cameras` — Dark petrol-teal reflective floor, key/fill/rim/underbody lights, and 8 calibrated inspection cameras (`CAM_Hero_34_Front` through `CAM_Physics_Overlay`).

| Asset artifact | Size (bytes) | Nodes / Meshes / Tris / Mats / Images / Animations | glTF Extensions |
| --- | ---: | --- | --- |
| `assets/derived/nevaldi/nevaldi-nv001-master.blend` | 15,040,944 | 5 collections, 108 visual meshes (41,584 tris), 12 packed textures, **6 NLA animations** | Native Blender 4.0.2 |
| `public/assets/nevaldi-nv001-visual.glb` | 8,069,300 | 115 nodes / 108 meshes / 41,584 tris / 10 mats / 12 PNGs / **6 animations** | `emissive_strength`, `clearcoat`, `specular`, `ior`, `sheen` |
| `assets/derived/nevaldi/nevaldi-nv001-inspection-physics.glb` | 8,457,020 | 164 nodes / 154 meshes / 61,588 tris / 14 mats / 12 PNGs / **6 animations** | Same 5 PBR extensions |
| `assets/derived/nevaldi/nevaldi-drawing-r01-master.blend` | 14,815,580 | 5 collections, 106 visual meshes (40,848 tris), 12 packed textures, **6 NLA animations** | Native Blender 4.0.2 |
| `assets/derived/nevaldi/nevaldi-drawing-r01-visual.glb` | 8,025,760 | 113 nodes / 106 meshes / 40,848 tris / 10 mats / 12 PNGs / **6 animations** | Same 5 PBR extensions |

### 4.1 Embedded control & movement animations (`.blend` NLA tracks & `.glb` clips)

Generated by `tools/nevaldi/animate_nevaldi_assets.py` (with live 400 Hz MuJoCo trajectories from `tools/nevaldi/generate_mujoco_replay_and_video.py`). Frame `0` and the rest pose remain the exact `q = 0` road datum (`Z_min = 0.000 m`).

| Clip name | Duration (30 fps) | Channels | Animated degrees of freedom & physical maneuver |
| --- | ---: | ---: | --- |
| `01_Full_Controls_And_DualMode_Showcase` | `12.0 s` (default timeline) | `11` | Steering lock-to-lock (`j_steer` @ 22° rake) → suspension bump/droop (`j_susp_front/rear`) → road spin + `-26°` banked cornering lean → hover lift-off (`0.35 / 0.30 m`) with unloaded wheel droop, 4 counter-rotating lift rotors, pitch/roll trim → spin-matched touchdown & settle |
| `02_Steering_Sweep` | `4.0 s` | `1` | Isolated `0° → +lock → -lock → 0°` sweep on `front_steer` (`±28°` `nv001`, `±24°` `drawing_r01`) |
| `03_Suspension_Travel` | `4.0 s` | `3` | Full `+90 mm` bump / `-50 mm` droop cycle on `front_fork_lower` (22° rake slide) and `rear_swingarm` (vertical slide) |
| `04_Road_Drive_And_Lean` | `4.0 s` | `7` | Speed-matched front/rear hubless wheel spin + `±28°` banked lean with counter-steering |
| `05_Hover_Liftoff_And_Touchdown` | `6.0 s` | `10` | Continuous road → `0.35 / 0.30 m` hover → 4 counter-rotating duct rotors + pitch/roll trim → damped touchdown |
| `06_MuJoCo_400Hz_Physics_DualMode` | `12.0 s` | `11` | **Direct 30 fps sampling of live 400 Hz MuJoCo solver** (settle → `18 m/s` accel → `~30–33°` banked turn → rolling hover transition & cruise → touchdown & braking stop) |

---

## 5. Visual-to-collider registration & MuJoCo per-body `.obj` visual split

![Physics collider, mass packaging, reference rider, and thrust site overlay on NV-001](images/render_physics_overlay.png)

To load the sculpted Option 1 petrol-teal + burnt-orange visual shell directly inside the **400 Hz MuJoCo solver** with **zero physics drift**, `tools/nevaldi/build_nevaldi_assets.py` automatically exports **30 local-frame Z-up `.obj` meshes per profile** (split by kinematic body × material group, each strictly `< 4,036` triangles) into `assets/derived/nevaldi/mujoco_meshes/{nv001,drawing_r01}/`:

| Kinematic body | Exported local-frame `.obj` material groups | MuJoCo visual geom attributes |
| --- | --- | --- |
| `chassis` | `carbon`, `carbon_matte`, `gunmetal`, `dark`, `teal_led`, `orange`, `seat`, `badge` (8 meshes) | `contype="0" conaffinity="0" mass="0" density="0" group="0"` |
| `front_steer` | `carbon`, `gunmetal`, `dark`, `teal_led`, `orange` (5 meshes) | Same |
| `front_fork_lower` | `carbon`, `carbon_matte`, `gunmetal`, `dark`, `teal_led`, `orange` (6 meshes) | Same |
| `front_wheel` | `tyre`, `dark`, `teal_led`, `orange` (4 meshes) | Same |
| `rear_swingarm` | `gunmetal`, `dark`, `orange` (3 meshes) | Same |
| `rear_wheel` | `tyre`, `dark`, `teal_led`, `orange` (4 meshes) | Same |

Both `nevaldi_nv001_visual.xml` and `nevaldi_drawing_r01_visual.xml` attach all 30 meshes and have been verified to produce **0.000000000000 difference** in mass, CG, inertia, and 2,400-step 400 Hz dynamic trajectories versus the pure physics-only MJCFs (see [Verification Report](VERIFICATION_REPORT.md)).
