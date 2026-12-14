# Meridian city and freight

In the native Windows version of Vaderland, the Phantom can pick up six kinds of cargo. The easiest place to try is **the freight apron north of Runway 08/26**. It has all six and gives you room to line up before trying the pier or the rooftops.

[Watch by day](media/meridian/day.mp4?raw=true) · [Watch at dusk](media/meridian/dusk.mp4?raw=true) · [Native Windows guide](../native/README.md)

![Meridian freight apron](media/meridian/approach.jpg)

Both films follow the same continuous camera route in the Windows renderer at different times of day. They were captured at 3840 × 2160, then resized to 1600 × 900 for the repository. Each runs for 25 seconds. The films predate the final freight and East Ridge finishes. The stills show the updated Windows build. [See the capture settings](VADERLAND_MEDIA.md). A manual pickup has yet to be tested in the live cockpit.

## Make a first pickup

1. Open **VTX Native Flight.exe** from a build with Meridian freight, or use **Run VTX Meridian.cmd**. Check that the scenario is **VTX Meridian · continuous avenue**.
2. In **Mission**, choose **Phantom A10-D** under **Vehicle** and **Manual operator** under **Pilot**. Choose a start location and press **Go**. Use your own flight for this exercise. Guided tours, replay and AI control leave the sling unavailable.
3. Fly to **E −100, N 82**. The long beam there is C04. Use **Down view** to see beneath the aircraft. As you get close, the alignment display gives the load code and the direction and distance to its pickup plate. For example, **E 0.6** means the plate is 0.6 m east of you.
4. Hover about **4 m above the plate**. The pilot display offers **V Lift** when the horizontal error is at most **1.35 m**, the plate is **1.6–8 m below the aircraft** and total speed is **3 m/s or less**. The vertical cue measures distance to the plate, so it can differ from radar height.
5. Tap **V** once and hold position as the sling takes up. Wait for **Sling attached** before moving off. Keep changes of direction gentle. Lower the load over a clear surface and tap **V** again to release. Wait for the load to settle before the next pickup.

If the prompt stays hidden, resume the flight, give the cockpit keyboard focus and finish any map selection. Close open settings, help and records panels. Use **V** without modifiers. If another control already uses that key, the existing binding takes priority.

## Find the loads

Coordinates are in metres, with east and north measured from the map origin. The last column gives the support surface elevation. It is separate from your hover height. Each full-set row gives one precise starting point in the group.

| Site | Loads | Example or single load | East | North | Surface elevation |
| --- | --- | --- | ---: | ---: | ---: |
| F01 freight deck | C01–C06 | C01 | −3327.21 | 5751.73 | 232.215 |
| Outer West apron | C01–C06 | C01 | −6726 | −1497 | 110.1 |
| Outer East apron | C01–C06 | C01 | 4574 | −2977 | 118.6 |
| Freight apron | C01–C06 | C04 | −100 | 82 | 0.021 |
| Raymond ATC, south side | C01–C06 | C01 | 116 | −250 | 0 |
| Lantern Quarry control, north side | C01–C06 | C02 | 4162 | −3878.5 | 137.1 |
| Lantern Marina, workboat pier | C01–C06 | C06 | 783.17 | −1241.5 | 8.2 |
| Airport service tower apron | C03 | C03 | 109 | 82 | 0.021 |
| Freight roof | C05 | C05 | −99 | 100 | 8 |
| Dispatch roof | C06 | C06 | 38 | 101 | 24 |

The pier loads run along the west side of the timber deck, leaving the east side clear. **West Reach Cargo Quay** is a separate chart marker over water. The surveyed workboat deck at Lantern Marina supports the cargo.

| Code | Cargo | Nominal mass | Copies |
| --- | --- | ---: | ---: |
| C01 | Compact crate | 25 kg | 4 |
| C02 | Steel ballast | 50 kg | 4 |
| C03 | Horizontal pump | 50 kg | 5 |
| C04 | Long beam | 100 kg | 4 |
| C05 | Offset step | 100 kg | 5 |
| C06 | Bulk crate | 200 kg | 5 |

C05’s plate sits **21 cm off centre**. Follow the indicator even when the load looks centred in the camera. The [placement manifest](../native/runtime/ovb_sites.json) gives all 45 origins and headings. Each placed copy has its own ID. The [asset catalogue](../assets/vtx_ovb/manifest.json) keeps the original model files and identifies their matching MuJoCo data.

![C01 through C06 shown together in the F01 inspection view](media/meridian/freight-deck.jpg)

The six [close-range GLBs](../assets/vtx_cargo_finish/) keep the 76 registered body origins. Each panel, skid or end cap follows its own part when one of the 77 welds fails. The [loader](../native/world/ovb_finish.gd) checks the asset hash, part names, orientation, pivots and overall bounds before accepting a finish. The original catalogue meshes take over at 110 m. The [generator](../tools/build_ovb_finish.py) reads the original R0.2 specifications. After editing it, regenerate the GLBs with Python and NumPy and verify the new digests before updating the loader.

![Workboat pier with the daylight pickup plates](media/meridian/workboat.jpg)

## What the simulation covers

The cargo model follows the Phantom’s flight clock in **400 Hz** steps. It handles one moving load at a time. A hard drop can break individual welds, and an overload or a long gap in telemetry can release the magnet. The system skips damaged loads during subsequent pickups in that run.

The load responds to aircraft motion. The aircraft receives no extra weight or sling forces. The cargo solver uses a local support plane from the terrain, apron or structure below the load. Side impacts, interactions between separate loads and floating cargo are outside this model. Cargo state belongs to the current session and is separate from aircraft checkpoints and replay.

The [offline freight tests](../tests/test_native_ovb_service.py) exercise plate alignment, support height, gentle set-down, fracture, stale commands and manual authority. The [operator](../native/runtime/ovb_operator.gd) handles the display and keyboard. The [service](../native/runtime/ovb_service.py) validates the flight and commands, and the [load model](../native/runtime/ovb_load.py) advances the individual parts.

## Meridian streets and the separate city kit

![Meridian seen from above the avenue](media/meridian/highstreet.jpg)

The playable Meridian survey includes the existing streets, shopfronts, airport and waterfront. The [city kit](../assets/vaderland_city/) is a separate design study. Its seven modules are the Oculus tower, central spire, valley arch, two canyon towers, a skybridge and a causeway segment. The [assembled scene](../assets/vaderland_city/vaderland_city_slice.glb) uses eleven instances plus an avenue floor.

The [kit manifest](../assets/vaderland_city/vaderland_city_manifest.json) records local transforms and the [MuJoCo scene](../assets/vaderland_city/vaderland_city_mujoco.xml) contains 87 collision boxes across those instances. The kit has no placement on player routes. Its openings and pads carry no flight or landing clearance in Meridian.

The [F01 freight structure](../design/freight-transfer-r01/README.md) also has a separate offline review. The airport and F01 are separate playable pickup sites. The [station tests](../tests/test_meridian_stations.py) cover the static contact shapes and load supports. The gantry and bases remain fixed while cargo can move and break.

[Back to Vaderland](../README.md)
