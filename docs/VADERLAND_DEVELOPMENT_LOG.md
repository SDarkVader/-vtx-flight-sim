# VTX development log: from flying car to playable world

**Updated 13 December 2026.** This timeline distinguishes source checkpoints, local test builds and deployments.

VTX began with flying-car concept art that Steven Dark developed into a simulated Argon R6. Phantom, Ricochet and Harpie expanded the range of machines. Vaderland gave them somewhere worth taking them: an airfield, city, loops, roads, marina and rapids.

[Play or watch](../README.md) · [Film and replay evidence](VADERLAND_MEDIA.md) · [Vehicle test checklist](MAIN_VEHICLE_TESTING.md)

## The development story

| When | What changed | What the record proves |
| --- | --- | --- |
| **31 Oct · The flight laboratory** | The first day in Git went from a [README](https://github.com/SDarkVader/-vtx-flight-sim/commit/248bec972ae30605c96553466392d68fcafa0275) to a live lab that kept flight attempts and added cockpit view controls. | [#1](https://github.com/SDarkVader/-vtx-flight-sim/pull/1) records 11 retained sorties, including a landing after manual takeover, not an autonomous finish. |
| **3–4 Nov · Argon and the pilot audit** | The verified desktop R6 became the canonical cockpit. The passive pilot recorder and opt-in mock established an audit trail for model exchanges. | [#15](https://github.com/SDarkVader/-vtx-flight-sim/pull/15) pins the R6. [#19](https://github.com/SDarkVader/-vtx-flight-sim/pull/19) and [#20](https://github.com/SDarkVader/-vtx-flight-sim/pull/20) concern recording and mock checks, not live API piloting. |
| **9–11 Nov · One cockpit, more than one machine** | Phantom A10 variants and Argon came together in a unified cockpit and experiment runtime. A10-B received a pinned identity and a provider-neutral pilot connection. | [#37](https://github.com/SDarkVader/-vtx-flight-sim/pull/37) and [#39](https://github.com/SDarkVader/-vtx-flight-sim/pull/39) landed on `main`. The [pilot contract](LIVE_FLY_BY_WIRE_PILOT_CONTRACT.md) separates pilot observations and controls from simulator authority. |
| **16–18 Nov · Airfield, harbour and A10-D** | Runway, harbour, vehicle-specific cockpits, maps and Windows launch work came together. A10-D became a separately selectable Phantom test revision. | [#58](https://github.com/SDarkVader/-vtx-flight-sim/pull/58), [#59](https://github.com/SDarkVader/-vtx-flight-sim/pull/59), [#61](https://github.com/SDarkVader/-vtx-flight-sim/pull/61), [#62](https://github.com/SDarkVader/-vtx-flight-sim/pull/62) and [#63](https://github.com/SDarkVader/-vtx-flight-sim/pull/63) merged. A Windows launcher for the browser cockpit is not a verified native renderer. |
| **19–21 Nov · Vaderland 32** | The world supplied a route for the Phantom’s recorded Meridian approach, the Shore Link drive and the Islet Trial. The reel retains the failed hover and terrain strike. | [#68](https://github.com/SDarkVader/-vtx-flight-sim/pull/68) merged the media and field notes. The [V32 environment](https://github.com/SDarkVader/-vtx-flight-sim/tree/codex/vaderland-v32) is a separate snapshot; [#69](https://github.com/SDarkVader/-vtx-flight-sim/pull/69) did not merge it into `main`. |
| **21–26 Nov · Vaderland 33 and Ricochet** | Meridian rooftops, the Brake Line, Lantern Race and Falls Gorge expanded the playground. Harbour runtime and water work fed the V33 candidate; Ricochet RC-01 continued separately. | [#71](https://github.com/SDarkVader/-vtx-flight-sim/pull/71) merged into the V33 candidate. [#70](https://github.com/SDarkVader/-vtx-flight-sim/pull/70) closed unmerged; [its test snapshot](https://github.com/SDarkVader/-vtx-flight-sim/tree/3603f1927568ebcbc236c328a292f8fb3ce150e9) is distinct from the browser production branch. [RC-01 PR #66](https://github.com/SDarkVader/-vtx-flight-sim/pull/66) is not the baseline selector build. |
| **25 Nov onward · Sound, radio and native work** | The cockpit radio and Sound Studio split into experiments. Sound Studio auditions samples against a recorded run; the mobile Producer is a separate multitrack project. | [#72](https://github.com/SDarkVader/-vtx-flight-sim/pull/72) merged documentation, not those apps. [Native cockpit](https://github.com/SDarkVader/-vtx-flight-sim/tree/claude/native-cockpit-radio-20261125) · [Sound Studio](https://github.com/SDarkVader/-vtx-flight-sim/tree/claude/sound-studio-dev-20261125/tools/sound-studio) · [Producer PR #73](https://github.com/SDarkVader/-vtx-flight-sim/pull/73). |
| **26 Nov · Phase II integration candidate** | The integrated test line brought together native Godot and browser radio, Argon presentation, Phantom contact and Ricochet harbour work. | The [qualification receipt](https://github.com/SDarkVader/-vtx-flight-sim/blob/0e99ce3fc8f716ca51fe076e6f55f05a33af8702/docs/VTX_CONTINUITY.md#26-november-2026--phase-ii-integration-receipt) records 637 Python and 123 JavaScript checks, with desktop/operator acceptance open. The [standalone Godot prototype](https://github.com/SDarkVader/-vtx-flight-sim/blob/0e99ce3fc8f716ca51fe076e6f55f05a33af8702/native/README.md) and the [Windows installer that opens Edge](https://github.com/SDarkVader/-vtx-flight-sim/blob/0e99ce3fc8f716ca51fe076e6f55f05a33af8702/packaging/windows/README.md) are not the same client. |
| **30 Nov onward · Harpie** | Harpie broadened the simulation beyond conventional vehicle cockpits, with separately versioned models, editable assets and isolated diagnostics. | The [Harpie manifest](https://github.com/SDarkVader/-vtx-flight-sim/blob/00ef9ac449d486d386418a24a4890864e7dd0d01/inputs/harpie_pinned_model.json) pins the model. It’s not a change to the default selector, a native integration or physical validation. |
| **12 Dec · Native Meridian and East Ridge** | The [Windows checkpoint](https://github.com/SDarkVader/-vtx-flight-sim/commit/68bade2b29f0f1cc29cbb099c7109c2677bc85d3) includes updated streets, waterfront, alpine lighting and [27 freight loads](VADERLAND_CITY_AND_FREIGHT.md). | [Native captures](VADERLAND_MEDIA.md) cover daylight and dusk. North3, Gallery and Iris matched the earlier physics baseline over 52,400 offline replay steps. Live pickup and presentation timing still need verification. |

## How the full system works

1. **Identify the run.** Keep the world, selected vehicle, model revision and run ID together. A preview mesh is not proof of the loaded physics revision.
2. **Take the controls.** A person flies or drives. In agent trials, the pilot gets permitted observations and issues control inputs. Replay playback is not a new pilot trial.
3. **Let simulation decide.** The simulator owns the outcome. The cockpit and renderer show state. Display FPS, simulation throughput and native packaging are separate checks.
4. **Keep the result.** Flight Records retains failures as well as successes. Films can switch camera angles or cut between moments; those edits do not change the recorded outcome.

[Runtime notes](UNIFIED_RUNTIME.md) · [Cockpit gallery: frozen UI fixtures](COCKPIT_GALLERY.md) · [V32 field evidence](VADERLAND_32_VERIFICATION.md)

## Where to run it

- [Native Windows on main](../native/README.md) includes Phantom, Argon, Harpie, Ricochet and the Meridian freight controls.
- The [browser cockpit](https://vtx-flight-sim.vercel.app/) is deployed separately. See the [project README](../README.md) for local setup.

[Archived 25 November log: detailed radio and sound development notes](https://github.com/SDarkVader/-vtx-flight-sim/blob/b6e08adb857526febd8306fe54939aa9719d8fd4/docs/VADERLAND_DEVELOPMENT_LOG.md)
