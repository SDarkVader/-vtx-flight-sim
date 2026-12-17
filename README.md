# VTX Playground · Meridian

**R09 Apex** · Windows x64 · 17 December 2026 · [Download the Windows installer](https://github.com/SDarkVader/-vtx-flight-sim/releases/download/meridian-r09-apex-713540269b17/VTX-Meridian-713540269b17-win-x64-Setup.exe) · [Release notes and checksums](https://github.com/SDarkVader/-vtx-flight-sim/releases/tag/meridian-r09-apex-713540269b17) · [Pilot guide](native/MERIDIAN.md)

Start on the runway, ride through the steel arches into Meridian or take Habilis below Lantern Marina. Meridian is the city inside **VTX Playground**, the mountain and coastal region of Vaderland.

[![A 40-second tour of the six VTX vehicles, the city streets, F01, the high bridge and the harbour above and below water](docs/media/meridian/r09/playground.gif)](docs/media/meridian/r09/README.md)

[Watch the 66-second world film · 720p](https://github.com/SDarkVader/-vtx-flight-sim/releases/download/meridian-r09-apex-713540269b17/VTX-Playground.mp4) &nbsp; · &nbsp; [Browse the stills and vehicle profiles](docs/media/meridian/r09/README.md) &nbsp; · &nbsp; [Download the offline tour · 39 images and a 480p film](https://github.com/SDarkVader/-vtx-flight-sim/releases/download/meridian-r09-apex-713540269b17/VTX-Pocket.html)

The slideshow combines in-game vehicle portraits and native scene previews. The film uses an independent camera. Download the offline tour and open it in a browser to compare the same eleven streets by day and night.

## Your first run

1. Run the unsigned, per-user [Windows installer](https://github.com/SDarkVader/-vtx-flight-sim/releases/tag/meridian-r09-apex-713540269b17). Keep earlier installations and their saves. Start **VTX Meridian 713540269b17** from the Desktop or Start menu. The shortcut runs **Play Meridian.cmd** with the right profile.
2. Choose **Mission → Change vehicle** to see the fleet and select a starting point. On the map, right-click to place A. In the parked Playground view, right-click a clear surface to place the vehicle there. Turn off **Right-click to place** in Developer tools to disable the 3D shortcut.
3. Set the heading, check clearance and press **Go**. Use **C** to switch views. In **Options → Controls**, choose a vehicle to edit its bindings and steering sensitivity.

| Meridian streets | F01 cargo bay | Habilis below the surface |
| --- | --- | --- |
| [![Nevaldi looking down Meridian Avenue](docs/media/meridian/r09/nv-city.jpg)](docs/media/meridian/r09/nv-city.jpg) | [![Warm light across the F01 deck](docs/media/meridian/r09/cargo-bay.jpg)](docs/media/meridian/r09/cargo-bay.jpg) | [![The seabed through the forward viewport](docs/media/meridian/r09/habilis-deep.jpg)](docs/media/meridian/r09/habilis-deep.jpg) |
| Follow the arches into town or take the 11.57 km outer route. | Brake for the tight exit, then follow the four ridge stations around the 15.115 km loop. | Choose deep water. Press **L** for skim or dive and **R/F** for signed thrust. |

### Nevaldi NV-001 · Road and hover

The bike has no kickstand. Start straight at **W1** and apply drive as soon as **LIVE** appears. Hold **W** for full drive. Release it to return to the lever setting. **R/F** adjust the lever, **A/D** steer and **S** brakes. **1/2** give finer steering. **K** cuts drive and **B** cuts drive and lift.

**L** switches to hover. **W/S** now control pitch, **A/D** roll, **Q/E** yaw and **T/Y** lift. Apex updates how the solver handles spinning wheels during a crash and reduces jumps in LIVE time after a slow collision calculation. If the solver stops or the bike leaves the surveyed world, choose **End run** to return to placement.

### Recording and saves

For Phantom and Argon, leave **Record engineering telemetry** off for a **Last safe position** without a replay. Settle on a supported surface and end the run normally. Enable recording before **Go** for detailed logs and replay. Handing over to Colin preserves the recording choice.

**Nevaldi and Habilis are temporary manual sessions.** End returns to setup. These two vehicles have no saved runs, replays, full engineering logs, tours or pilot handover. [See the vehicle controls and recording rules](native/MERIDIAN.md).

<details>
<summary>R07 archive · Phantom, Nevaldi and Habilis films</summary>

[Earlier gallery and capture notes](docs/media/meridian/r07/README.md) · [Six-minute flight tests](docs/media/meridian/r07/README.md#six-minutes-airborne)

## Three runs in Meridian

| [▶ Phantom A10-D · 44.4 s](docs/media/meridian/r07/phantom.mp4?raw=true) | [▶ JS-Nevaldi NV-001 · 44.7 s](docs/media/meridian/r07/nevaldi.mp4?raw=true) | [▶ JS-Habilis · 19.6 s](docs/media/meridian/r07/habilis.mp4?raw=true) |
| --- | --- | --- |
| [![Phantom over the avenue](docs/media/meridian/r07/gateway.jpg)](docs/media/meridian/r07/phantom.mp4?raw=true) | [![NV-001 leaning into a bend](docs/media/meridian/r07/bank.jpg)](docs/media/meridian/r07/nevaldi.mp4?raw=true) | [![Habilis clear of the water](docs/media/meridian/r07/breach.jpg)](docs/media/meridian/r07/habilis.mp4?raw=true) |
| **City** · Climb through the three arches and duck beneath the elevated road. | **Mountain** · Run the freight circuit through rock vaults, open galleries and steel spans. | **Water** · Watch the hull settle, dive and break the surface before skimming away. |

The films use scripted controls in the VTX physics models. Godot renders the recorded poses at 50 frames per second with external cameras and the HUD hidden. The sound effects were made for these films. [Read the capture notes](docs/media/meridian/r07/README.md#how-the-films-were-made).

</details>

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

See the [build instructions](native/README.md) and the [Meridian Windows guide](native/MERIDIAN.md). Keep the packaged folder together on a writable drive. Use **Play Meridian.cmd** for the isolated player profile. Earlier releases and the browser cockpit may use other revisions.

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
