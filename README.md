# VTX · Vaderland

[![Meridian at dusk, looking down the avenue towards the towers and the mountain pass](docs/media/meridian/skyline.jpg)](docs/VADERLAND_MEDIA.md)

**Native Windows · Meridian R02 · 13 December 2026** &nbsp; / &nbsp; [Build the cockpit](native/README.md) · [Explore Vaderland](docs/VADERLAND_MEDIA.md) · [Find all 45 loads](docs/VADERLAND_CITY_AND_FREIGHT.md)

Take the Phantom A10-D off the runway, follow the avenue through Meridian and pick out a rooftop from the cockpit. For a different view of the same mountains, take the Ricochet out of Lantern Marina. The Argon R6 and Harpie are also in the Windows build.

## Start in Meridian

Choose **Mission → Vehicle → Start location → Go**. The Argon R6 starts at **Airport · West bay W1** and keeps its departure separate from the Phantom. To explore before launching, open **Mission → Choose a viewpoint** and select F01, Outer West or Outer East.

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

## Run VTX locally

### Native Windows

Start with the [Windows build and cockpit guide](native/README.md). **Run VTX Meridian.cmd** opens the continuous avenue. **Run Vaderland Playgrounds.cmd** opens the original Playgrounds survey. The local installer and browser can be on different revisions from this source tree.

Godot Forward+ renders the world. MuJoCo advances the aircraft simulation at 400 Hz. Flight Records keeps the run for review. The [12 December source checkpoint](https://github.com/SDarkVader/-vtx-flight-sim/commit/68bade2b29f0f1cc29cbb099c7109c2677bc85d3) matched the earlier physics baseline byte for byte over 52,400 offline replay steps across North3, Gallery and Iris.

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
