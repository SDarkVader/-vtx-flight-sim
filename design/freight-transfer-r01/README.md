# VTX · Freight transfer depot F01

One unplaced architectural pilot for Steve. The game remains unchanged.

## Review the load path

Start with **01-Approach**, **02-Section** and **03-Ground**. The approach and exit also have dusk studies with VTX materials. All five images are Blender renders. The three plain sheets use the same model before the lighting pass. The cutaway keeps the Phantom in view as a scale reference after it has departed.

Open **VTX-Freight.blend** for the editable plain model, **VTX-Freight-Dusk.blend** for the lit version, or **VTX-Freight-Section.blend** for the cut through the loading vault. Blender 5.3.1. Each file stands alone. The Outliner separates the road, landing table, bearings, bridge, high bay, galleries and vehicle studies. Use the Approach, Ground or Plan camera to inspect the full sequence.

| Frame | Load path |
| --- | --- |
| −60 to 12 | The Phantom approaches over the projecting table and sets C06 down on its centre mark. |
| 13 to 40 | The aircraft backs out. The bridge waits uphill. |
| 40 to 100 | The empty carriage rolls out, picks up C06 and lifts it 2.40 m. |
| 100 to 140 | The bridge travels 19.50 m under the high roof. |
| 140 to 202 | The crate descends 8.85 m through a 4 m square opening onto the truck bed. The shoe withdraws. |
| 202 to 295 | The truck leaves the lower level along the contour and turns right outside the approach. |

## What works

- **In the current game** the Phantom and existing asset catalogue are source assets. There is no new depot placement, cargo action, vehicle substitution or simulator change.
- **In Godot 4.7.2** the standalone Freight-static.scn contains the plain structure, local terrain and static contacts. Open it as a separate scene. The test saved and reopened the scene and matched all 546,360 collision triangles to the corresponding visible vertex arrays. The other 18,208 triangles include marking and moving equipment geometry. The moving vehicles and single crate are Blender study objects. This high-detail verification scene has no runtime controller or production performance qualification.
- **In the design** the motions are keyframed clearance guides. No native crane, load pickup, tether dynamics, autonomous truck, structural load rating or live flight was tested. The transfer cradle is a flatbed gauge using the extents of the existing Road service bowser. It does not represent a new playable vehicle.

## Scale and checks

The loose terrain study samples the Meridian surface at 2.5 m intervals, aligned with the slope. It rises 26.91 m over 55 m. The road sits at the original centreline contour. The landing table projects 7.60 m above it and meets the bank uphill. The pilot sample has a local road cut, retaining seats and illustrative rock outcrops. The survey location in hill.json documents the sample only.

| Measurement | Result |
| --- | --- |
| Table across C06 centre | 21.20 m |
| Phantom in VTOL trim, length × width × height | 5.089 × 4.858 × 1.682 m |
| C06 bulk crate | 200 kg, 0.800 × 0.600 × 0.5132 m visible, 0.512 m collision height |
| Flatbed gauge | 8.06 × 3.40 × 2.92 m |
| Measured doorway | 8.00 m wide × 5.60 m high, 2.30 m each side and 2.68 m overhead on centre |
| Departure turn | 12 m centreline radius, 30° right. A 9.06 × 4.40 × 3.42 m expanded gauge also cleared. |

The 3,196 Godot shape samples include the deck, level approach, lift, bridge head, full span, end trucks, descent and truck route. The road probes begin 20 mm above the road to exclude the tyre contact plane. Samples check static interference, without interpreting the route as continuous vehicle dynamics. The timer in Blender illustrates sequence only. Verification also reopened and sampled all 356 frames of both full Blender files for cargo alignment.

## Provenance

Source checkout 67b6742f5272b5a0123b69519099bea29f804881 in codex/vaderland-native-thrusters-20261211. Native Phantom geometry from native/flight/phantom-a10b-visual.glb in deployed trim. Cargo from assets/vtx_ovb/cargo/C06_200kg_bulk_crate.glb and the r02 ledger. Service dimensions from public/vtx-env/service-roads.js. The dusk file packs the original Meridian offices, shopfront, metal and paving assets with VTX alloy, asphalt, slate and gneiss.

The source directory includes the local terrain sample, generator, isolated scene test and plate layout. Rebuilding requires the original checkout and the supplied posed Phantom.blend input. Opening the finished Blender models requires neither. The Godot test is a stand-alone command-line SceneTree and does not load the game.
