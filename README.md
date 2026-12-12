# VTX · Vaderland

**Flying cars. Big loops. Questionable landing decisions.**

Take a Phantom off the runway, skim the towers of Meridian, or see if you can make it round the Cathedral without the replay becoming an incident report. Swap the flying car for a Ricochet and take the rapids instead. **Vaderland is a playground.** The machines, the terrain and the physics get a vote in what happens next.

[![Phantom A10-D flying over Meridian at dusk, captured in Vaderland 32](docs/readme-images/vaderland/meridian-v32.jpg)](docs/VADERLAND_MEDIA.md#phantom-a10-d--manual-flight)

[Open the browser cockpit](https://vtx-flight-sim.vercel.app/) · [Watch the Phantom flight](docs/VADERLAND_MEDIA.md#phantom-a10-d--manual-flight) · [See the world showcase](docs/VADERLAND_MEDIA.md#world-showcase) · [Follow the development timeline](docs/VADERLAND_DEVELOPMENT_LOG.md)

## Watch it move

| Phantom A10-D · 49 seconds | Vaderland showcase · 96 seconds |
| --- | --- |
| [![Play the recorded Phantom flight](docs/readme-images/vaderland/a10d-manual-flight-poster.jpg)](docs/readme-images/vaderland/a10d-manual-flight-v32.mp4?raw=true) | [![Play the Vaderland showcase](docs/readme-images/vaderland/showcase-poster.jpg)](docs/readme-images/vaderland/vaderland-showcase.mp4?raw=true) |
| A manual departure, approach and failed hover in Vaderland 32. | Argons on the apron, Phantoms over Meridian, Ricochets in the harbour, and the Grand Loop attempts that didn’t make it. |

The posters open the existing 720p videos without another encode. [Playback and replay provenance](docs/VADERLAND_MEDIA.md).

## Try a freight pickup in Meridian

[![Meridian freight loads on the F01 inspection deck](docs/media/meridian/freight-deck.jpg)](docs/VADERLAND_CITY_AND_FREIGHT.md)

Meridian has **27 loads at seven locations** in the current native Windows source. Fly a Phantom A10-D manually to the freight apron. Look for the long beam at **E −100, N 82**, hover over its pickup plate and press **V** when **Lift** appears. Press **V** again to drop it. The [freight guide](docs/VADERLAND_CITY_AND_FREIGHT.md) covers alignment, dock and rooftop locations, and how the separate city kit fits in.

| [Watch by day](docs/media/meridian/day.mp4?raw=true) | [Watch at dusk](docs/media/meridian/dusk.mp4?raw=true) |
| --- | --- |
| [![Meridian in daylight](docs/media/meridian/city-day.jpg)](docs/media/meridian/day.mp4?raw=true) | [![Meridian at dusk](docs/media/meridian/city-dusk.jpg)](docs/media/meridian/dusk.mp4?raw=true) |

## Pick your trouble

| | |
| --- | --- |
| **Fly a car.** Take the Phantom through Meridian’s High Line or squeeze through Parallax Thread. Bring the Argon in for a rooftop approach. | **Find a loop.** Head for the Cathedral of Velocity and try the quarry, tunnel and Grand Loop. Two recorded stock Phantom A10-C attempts ended in DNFs. |
| **Take the water route.** Leave Lantern Marina, run the marked channels or race the Islet Trial. The Vaderland 33 test world adds white water, eddies and floating ramps. | **Hand over the controls.** Fly manually or test an AI pilot working from live observations and control inputs. The flights are not scripted. AI-only competitions are still a development goal. |

## Out in Vaderland

| Meridian after dark | The Lantern Race | Falls Gorge |
| --- | --- | --- |
| ![Vaderland 33: approach over the lit Meridian skyline](https://raw.githubusercontent.com/SDarkVader/-vtx-flight-sim/3603f1927568ebcbc236c328a292f8fb3ce150e9/docs/readme-images/vaderland/meridian-night-v33.jpg) | ![Vaderland 33: white water, rocks and ramps between two islands](https://raw.githubusercontent.com/SDarkVader/-vtx-flight-sim/3603f1927568ebcbc236c328a292f8fb3ce150e9/docs/readme-images/vaderland/lantern-race-v33.jpg) | ![Vaderland 33: waterfall descending into the gorge at dusk](https://raw.githubusercontent.com/SDarkVader/-vtx-flight-sim/3603f1927568ebcbc236c328a292f8fb3ce150e9/docs/readme-images/vaderland/falls-gorge-v33.jpg) |

*The hero is a retained Vaderland 32 manual flight. The gallery was captured in the pinned Vaderland 33 test snapshot. Showcase cuts are edited; the vehicle motion and outcomes come from recorded runs.*

## Where things stand

| Build or workstream | What’s in it |
| --- | --- |
| **GitHub `main`** | The Vaderland Road baseline includes the native Windows cockpit and the browser cockpit source. The current Windows source opens [Meridian](docs/VADERLAND_CITY_AND_FREIGHT.md) by default and includes Phantom A10-D, Argon R6, Harpie and Ricochet. **Run Vaderland Playgrounds.cmd** opens the original Playgrounds survey. |
| **Browser cockpit** | The production alias is deployed from a [separate V33 production commit](https://github.com/SDarkVader/-vtx-flight-sim/commit/760698508c7f00865553ac4d81eb1da6900d39c5), not from `main` or the V33 review snapshot below. A ready deployment is not live flight acceptance. |
| **Vaderland 32** | [Reviewed environment snapshot](https://github.com/SDarkVader/-vtx-flight-sim/tree/codex/vaderland-v32) and [field report](docs/VADERLAND_32_VERIFICATION.md). Includes a manual A10-D sortie, Shore Link drive and Islet Trial evidence. |
| **Vaderland 33** | [Pinned test snapshot](https://github.com/SDarkVader/-vtx-flight-sim/tree/3603f1927568ebcbc236c328a292f8fb3ce150e9): Meridian rooftops, the Brake Line air course, Lantern Race, Falls Gorge and alpine routes. [PR #70](https://github.com/SDarkVader/-vtx-flight-sim/pull/70) closed without merging to `main`. |
| **Harpie** | The native Road cockpit includes Harpie. Its [experimental model](https://github.com/SDarkVader/-vtx-flight-sim/blob/Harpie/inputs/harpie_pinned_model.json) is pinned independently. |
| **Windows, cockpit audio and creator tools** | See the [native Windows build and cockpit guide](native/README.md), [browser radio](https://github.com/SDarkVader/-vtx-flight-sim/tree/claude/cockpit-radio-20261125) and [Sound Studio](https://github.com/SDarkVader/-vtx-flight-sim/tree/claude/sound-studio-dev-20261125/tools/sound-studio). Console Studio opens inside the native Options page. The tiered vehicle creator is still a development goal. |

MuJoCo runs the vehicle and contact physics. The native Windows and browser clients draw the state and provide cockpit, chase and map views. Flight Records keeps the good landings and the bad ones. [Frame-pacing PR #67](https://github.com/SDarkVader/-vtx-flight-sim/pull/67) reports roughly 60 FPS in three short offline replay views; that is not a sustained real-time flight result. The project started with flying-car concept art and grew into the Argon, Phantom and Ricochet. The [development timeline](docs/VADERLAND_DEVELOPMENT_LOG.md) ties together vehicle revisions, world builds, live control, Windows clients, sound and the evidence behind them.

## How the pieces fit

**Choose a vehicle → take the controls → run the simulation → review what happened.**

1. The launcher selects the vehicle and matching cockpit. Keep the exact model revision with the run so a Phantom result can’t be mistaken for an Argon or a different Phantom.
2. A person drives or flies through the controls. In agent trials the pilot gets permitted observations and sends control inputs, not a prerecorded path.
3. The simulation produces the movement and contact outcomes. The cockpit, chase camera and maps show that state; rendering speed isn’t the physics rate.
4. Flight Records keeps the attempt. The finished films can change cameras and cut between moments, but the recorded outcomes stay recorded outcomes.

The [vehicle test checklist](docs/MAIN_VEHICLE_TESTING.md) covers the Phantom, Argon and both Ricochet berths. The [pilot contract](docs/LIVE_FLY_BY_WIRE_PILOT_CONTRACT.md) sets out what counts as a live pilot run.

## Run VTX locally

### Native Windows

Use the [native Windows build and cockpit guide](native/README.md). The earlier approved Windows review build came from [`3e44a23`](https://github.com/SDarkVader/-vtx-flight-sim/commit/3e44a2376d721df2f6d015b746ad60df6d856325). The installer uses a versioned application directory and a separate flight-data profile.

### Browser cockpit

For an authorized Windows test, use Python 3.11 and a browser with WebGL 2. Run these commands from the repository root in PowerShell.

```powershell
py -3.11 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe scripts\launch_unified.py
```

The launcher opens the cockpit and reports its port and save directory. Pass `--check` to inspect configuration, or `--data-root` to choose a save directory. Use **Save flight & switch** before selecting another aircraft. Supported checkpoints open paused for review before resuming.

## Reference

- [Cockpit gallery](docs/COCKPIT_GALLERY.md) and [vehicle controls](docs/VEHICLE_CONTROLS_20261117.md)
- [Main vehicle test checklist](docs/MAIN_VEHICLE_TESTING.md) and [unified runtime](docs/UNIFIED_RUNTIME.md)
- [Phantom A10-D air-brake development](docs/phantom/A10C_AIRBRAKE_ECU_TEST_20261118.md#10-a10-d-test-aircraft) and [revision registry](inputs/flight_revisions.json)
- [Physics baseline](docs/PHYSICS_AND_RESEARCH_BASELINE.md), [AI pilot contract](docs/LIVE_FLY_BY_WIRE_PILOT_CONTRACT.md) and [voice controls](docs/VOICE_PILOT.md)

## License

VTX and Vaderland are proprietary works in development. Copyright © 2026 Steven Dark. All rights reserved. Third-party dependencies remain under their respective licenses. [Project license](LICENSE) · [SDarkVader on GitHub](https://github.com/SDarkVader)
