# VTX · Vaderland

**Meridian R07** &nbsp; / &nbsp; Windows x64 &nbsp; / &nbsp; 15 December 2026 &nbsp; &nbsp; [Pilot guide](native/MERIDIAN.md) · [Gallery](docs/media/meridian/r07/README.md) · [Flight tests](docs/media/meridian/r07/README.md#six-minutes-airborne)

Follow the Phantom beneath Exchange Boulevard, ride the northern ridge on the NV-001 and dive below the harbour with Habilis.

[![A 15-frame tour of Meridian, from the Phantom flying between steel gateways to the Nevaldi mountain circuit and Habilis surfacing off the coast](docs/media/meridian/r07/meridian.gif)](docs/media/meridian/r07/README.md)

The slideshow loops every 45 seconds. [Browse the stills at your own pace](docs/media/meridian/r07/README.md) or open `docs/media/meridian/r07/index.html` in a local checkout to pause, skip between chapters, watch the films and explore both route maps.

## Three runs in Meridian

| [▶ Phantom A10-D · 44.4 s](docs/media/meridian/r07/phantom.mp4?raw=true) | [▶ JS-Nevaldi NV-001 · 44.7 s](docs/media/meridian/r07/nevaldi.mp4?raw=true) | [▶ JS-Habilis · 19.6 s](docs/media/meridian/r07/habilis.mp4?raw=true) |
| --- | --- | --- |
| [![Phantom over the avenue](docs/media/meridian/r07/gateway.jpg)](docs/media/meridian/r07/phantom.mp4?raw=true) | [![NV-001 leaning into a bend](docs/media/meridian/r07/bank.jpg)](docs/media/meridian/r07/nevaldi.mp4?raw=true) | [![Habilis clear of the water](docs/media/meridian/r07/breach.jpg)](docs/media/meridian/r07/habilis.mp4?raw=true) |
| **City** · Climb through the three arches and duck beneath the elevated road. | **Mountain** · Run the freight circuit through rock vaults, open galleries and steel spans. | **Water** · Watch the hull settle, dive and break the surface before skimming away. |

The films use scripted controls in the VTX physics models. Godot renders the recorded poses at 50 frames per second with external cameras and the HUD hidden. The sound effects were made for these films. [Read the capture notes](docs/media/meridian/r07/README.md#how-the-films-were-made).

## Start in Meridian

Open **Play Meridian.cmd** in the Windows build. In **Mission**, choose a vehicle, select a preset or click the map for departure A, set the heading and wait for confirmation. Press **Go**. **C** switches cameras. **End** returns to setup.

- **Phantom A10-D** · Follow Meridian Avenue north at dusk. Detailed city adds curved steel frontages, lit shop windows and drifting haze. The airbrake keeps lift powered during descent. Release it before returning to the collective. Monitor battery reserve, coolant and generator boost when hovering.
- **JS-Nevaldi R0.1 · NV-001** · Start at a supported land point or choose **F01 · Circuit start · brake for exit**. Press **R** for power, **A/D** to steer and **S** to brake. Slow down for the 12 m radius turn inside F01. Pass CP 01 through CP 04 in order and cross F01 again to finish the 15.115 km lap.
- **JS-Habilis R0.1** · Choose deep water. **R/F** adjust power, **Q/E** turn, **W/S** pitch and **L** toggles skim mode. Use the external view to see the dive.
- **Argon R6** · Manual heading hold starts enabled. Steer with **Q/E** and release to hold the new heading. Editing individual fan tilt disengages the assist.

### Saves and retries

Manual Phantom and R6 flights save a recovery point about every five simulated seconds and keep a compact replay. **Flight records** opens eligible saves paused. **End** closes that run’s recovery point. Replay frames are for viewing. To keep a full engineering log for one flight, check **Record engineering telemetry** before **Go**. Colin uses full recording.

In the [six-minute Phantom test](docs/media/meridian/r07/README.md#six-minutes-airborne), the first flight added 4.72 MB. Three retries each added 0.83 MB and took 6.84–7.34 seconds from **Go** to control. The simulator still writes checkpoints while you fly.

**NV-001 and Habilis are manual sessions only.** They have no persistent saves, replay history, tours or Colin support in R07. [Controls, power warnings and recording limits](native/MERIDIAN.md)

<details>
<summary>Earlier films, freight locations and the original F01 design</summary>

| F01 freight deck | Argon R6 at W1 |
| --- | --- |
| ![F01 in the Meridian R02 world](docs/media/meridian/r02-f01.png) | ![Argon R6 parked on the airport west stand](docs/media/meridian/r02-argon.png) |

## Through Meridian

| [▶ Daylight · 25 seconds](docs/media/meridian/day.mp4?raw=true) | [▶ Dusk · 25 seconds](docs/media/meridian/dusk.mp4?raw=true) |
| --- | --- |
| [![Street level in Meridian by day](docs/media/meridian/boulevard-day.jpg)](docs/media/meridian/day.mp4?raw=true) | [![The same avenue at dusk, with warm storefronts reflected on the road](docs/media/meridian/boulevard-dusk.jpg)](docs/media/meridian/dusk.mp4?raw=true) |

Both films follow the same route in the native renderer. Watch the shop windows, road reflections and ridge beyond the last towers as the light changes. [Capture details and earlier flight films](docs/VADERLAND_MEDIA.md)

## From the runway to the waterfront

| Airport approach | The Iris | East Ridge |
| --- | --- | --- |
| ![The runway and control tower seen from above](docs/media/meridian/airport.jpg) | ![The circular mechanical entrance at the Iris](docs/media/meridian/iris.jpg) | ![Timber frames and recessed windows at the East Ridge lodge](docs/media/meridian/ridge.jpg) |

## Freight operations

[![The six loads, including the offset step, pump, beam and bulk crate, arranged for inspection](docs/media/meridian/freight-deck.jpg)](docs/VADERLAND_CITY_AND_FREIGHT.md)

The freight apron, Raymond ATC, Lantern Quarry control and Lantern Marina pier each have a complete set of six loads. F01, Outer West and Outer East each add another six. Three individual loads sit on the airport service apron and two roofs. Each design has its own mass, pickup plate and breakable joints.

**First pickup** · Fly the Phantom manually to **E −100, N 82** and hover about **4 m** above the long beam. Press **V** when **Lift** appears, then **V** again to release. The [freight guide](docs/VADERLAND_CITY_AND_FREIGHT.md) covers alignment, precise locations, offline tests and the current limits of the load model.

## F01 · Hillside freight depot

| Transfer deck by day | Pilot’s approach at dusk |
| --- | --- |
| ![Cantilevered freight deck and gantry set into the hillside](docs/media/meridian/f01-deck.jpg) | ![Phantom cockpit aligned with the illuminated transfer deck](docs/media/meridian/f01-cockpit.jpg) |

The [F01 design study](design/freight-transfer-r01/README.md) puts the crane above the transfer deck and the truck route underneath it. These two inspection views show the original design. In R02, fly to **E −3340, N 5760** for the installed depot. The Phantom can lift freight from its deck. The crane remains static.

</details>

## Run VTX locally

### Native Windows

See the [build instructions](native/README.md) and the [R07 Windows guide](native/MERIDIAN.md). Keep the packaged folder together on a writable drive. Use **Play Meridian.cmd** for the isolated player profile. Earlier releases and the browser cockpit may use other revisions.

[Development history](docs/VADERLAND_DEVELOPMENT_LOG.md) · [Vehicle testing](docs/MAIN_VEHICLE_TESTING.md) · [Flight model revisions](inputs/flight_revisions.json)

### Browser cockpit

The [hosted browser cockpit](https://vtx-flight-sim.vercel.app/) runs a separate version. The images and videos above come from the Windows renderer.

For an authorized Windows test, use Python 3.11 and a browser with WebGL 2. Run these commands from the repository root in PowerShell.

```powershell
py -3.11 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe scripts\launch_unified.py
```

The launcher opens the cockpit and reports its port and save directory. Pass `--check` to inspect configuration, or `--data-root` to choose a save directory. Use **Save flight & switch** before selecting another aircraft. Supported checkpoints open paused for review before resuming.

## Engineering references

- [Archived cockpit fixtures](docs/COCKPIT_GALLERY.md) and [vehicle controls](docs/VEHICLE_CONTROLS_20261117.md)
- [Main vehicle test checklist](docs/MAIN_VEHICLE_TESTING.md) and [unified runtime](docs/UNIFIED_RUNTIME.md)
- [Phantom A10-D air-brake development](docs/phantom/A10C_AIRBRAKE_ECU_TEST_20261118.md#10-a10-d-test-aircraft) and [revision registry](inputs/flight_revisions.json)
- [Physics baseline](docs/PHYSICS_AND_RESEARCH_BASELINE.md), [AI pilot contract](docs/LIVE_FLY_BY_WIRE_PILOT_CONTRACT.md) and [voice controls](docs/VOICE_PILOT.md)

## License

VTX and Vaderland are proprietary works in development. Copyright © 2026 Steven Dark. All rights reserved. Third-party dependencies remain under their respective licenses. [Project license](LICENSE) · [SDarkVader on GitHub](https://github.com/SDarkVader)
