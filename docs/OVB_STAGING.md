# OVB asset staging

[The catalogue](../assets/vtx_ovb/manifest.json) holds the R0.2 OVB fortress, cargo range and six independent cargo models from the owner's `build_mujoco_assets/assets/vtx_ovb` worktree. It has **zero placements**. No entry selects a world, spawns an object, adds a collider or starts a controller.

## Which files to use

- `glb` and `mjcf` point to unchanged source bytes. The original specification is `vtx_asset_specs_r02.json`. Paths are relative to the catalogue. SHA-256 pins cover these files and each additional fragment. The test pins the catalogue itself. The local Git attributes preserve exact bytes across checkouts.
- `fragment_mjcf` names a separate, unplaced MuJoCo include. These files hold the local objects, referenced materials, contact exclusions and welds. The catalogue contains no build scripts, controllers, editor state or upstream test reports.
- `static_preview_only` and `identity_transform` describe catalogue display. The authored XMLs still have free bodies and welds. The two complete assemblies already contain all six cargo items. Use the individual files for separate previews to avoid showing two copies.

## Local coordinates

All dimensions are in metres. At identity the local axes are east, north and up. `ground_pivot_enu_m` is the source origin at the support surface. Retain it even for asymmetrical geometry. The Y-up GLBs already map (east, north, up) to (east, up, −north). Keep the imported root at unit scale and do not apply another axis conversion.

`bounds_enu_m` covers all visible mesh positions, including the fortress apron. `collision_bounds_enu_m` covers finite physical shapes at rest and excludes each global floor plane. Bounds are rounded to a micrometre. Visual and physical shapes differ.

| Entry | Free bodies | Welds | Visible top, m | Physical top, m |
| --- | ---: | ---: | ---: | ---: |
| Fortress | 176 | 244 | 27.975 | 25.080 |
| Cargo range | 76 | 77 | 3.200 | 3.200 |
| C01 | 12 | 12 | 0.2532 | 0.252 |
| C02 | 12 | 12 | 0.134445 | 0.133245 |
| C03 | 13 | 13 | 0.4232 | 0.422 |
| C04 | 14 | 14 | 0.2332 | 0.232 |
| C05 | 13 | 14 | 0.5132 | 0.512 |
| C06 | 12 | 12 | 0.5132 | 0.512 |

The fortress apron spans 120 × 100 m, from 0.2 m below the origin to the support surface. Three additional decorative meshes lack a physical counterpart. Across the paired fortress nodes, 88 of 181 bounding boxes differ by more than 10 mm on at least one face. Use visual bounds for preview framing. Shared pivots alone do not establish clearance.

## R01 outer-site previews

In Meridian or Playgrounds, open **Missions → Choose a viewpoint** before starting a flight. **Outer West** and **Outer East** load a single temporary, unscaled fortress and its original display apron. Use free roam to inspect it. Leaving this view, beginning a flight or opening a replay removes the preview. The vehicle does not move. Neither the apron nor the model has collision or a landing surface. The saved world and flight data are unchanged.

| Plot centre in metres | East | North | Terrain span | Display apron top |
| --- | ---: | ---: | ---: | ---: |
| Outer West | −6,700 | −1,460 | 108.9–109.9 | 110.10 |
| Outer East | 4,600 | −2,940 | 117.7–118.4 | 118.60 |

The 120 × 120 m plots are 11,396.5 m apart centre to centre. The R01 fort reserve measures 72 × 40 m. The unscaled assembly occupies 87.160 × 58.468 m without its 120 × 100 m display apron. The views show the complete model centred on each plot for scale. There is no permanent set-out, extra cargo, command pad geometry or portal. Before a permanent placement, resolve the competing footprints, ramp gradients, free access, and differences between visual and contact geometry.

The offline `outer_sites` route exercises both Missions choices, saves the resulting camera views plus a high and close view of each site, and checks that leaving the camera clears the preview.

## Scope of the includes

The source scene files define infinite planes, cameras, lights, rendering settings, defaults and model-wide solver options. They are standalone references. The files under `fragments/` omit all of these. Each fragment resolves its authored geometry and weld defaults into explicit attributes, keeps only referenced materials and qualifies names and references with its `fragment_prefix`. Removing that prefix from a body name recovers its GLB node name. No scene-relative body offset is baked into a new world.

Every fragment requires a suitable support surface from its host. The original cargo XMLs also have no floor. The isolated tests restore the original scene options and floor, or use a common Z = 0 floor fixture for individual cargo. The assemblies use 2.5 ms implicitfast steps with different iteration budgets. Individual cargo uses the engine defaults. Host-wide settings, inherited defaults and contact materials can change the outcome. Revalidate those choices before integration. Repeated instances of the same fragment would also need separate namespaces. No world placement, dynamic interaction or controller behavior is qualified by this check.

## Verification

Run `python -B tests/test_ovb_catalogue.py -v` with the project dependencies, including MuJoCo 3.17.0. The test reads the GLBs, compares node origins and measured extents, loads the original XMLs, compiles each include in an empty host and compares physical parameters against its source. Separate supported-rest runs require matching positions and velocities within 1e−10 after one simulated second. All eight pairs passed with the packaged 2af37cb8 runtime. The checks need no server, saved data or renderer.
