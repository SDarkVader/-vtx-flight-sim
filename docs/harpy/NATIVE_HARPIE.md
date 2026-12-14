# VTX Harpie · native flight and display

The flyable vehicle is `harpie-zipline-concept`. Its model is the approved Blendstra version `3d08e6f4-feed-439b-b607-e42eb45dc630` in project `5e7479f3-656b-4d9c-bfed-2db83aee5bec`. The Cirque archive is a separate inspection variant. A missing or mismatched model or incomplete joint sample suppresses the native pose.

| Identity | Pinned value |
| --- | --- |
| Study | `8d04aa11346af4c8400b67574584490e479e4146` |
| Model XML SHA-256 | `7645f07a785e7130190a0af0abfd413a01753655299a31bc7be2ae5c89a508e4` |
| Display GLB SHA-256 | `918dd1cd4749ad04f110c8f2a6bdc6b929a29ca4799881759eb28bf924166917` |

## Ground launch

In Missions, select Harpie, weather and a surveyed departure. Northwest Cirque, North Ridge, East Ridge and Eastern Rim face south. Meridian East Crown faces east. The starting point is 0.37 m back from the edge and the origin seats 0.1 mm into the top plane. A launch requires support, zero initial velocity and clearance from other geometry. The selected roof or ledge provides the contact surface once. The scene proof records the terrain, obstacle set and launch pose. A post-release terrain contact terminates this mission. There is no scored landing in the current contract.

A manual launch can guide the initial dive and pullout through 15 seconds after release. An explicit control input or pilot transfer ends that assistance. Transferring authority requires a pause. The previous actuator targets and a projected pilot trim provide continuity. The manual link times out after one wall second. Colin starts with direct control at 0.18 throttle on the skids and holds accepted inputs. See [the pilot protocol](../AI_PILOT_CONNECTION.md) for ownership and freshness requirements.

## Physics and instruments

The pinned study runs MuJoCo at 400 Hz with 0.0025 s implicitfast steps, an elliptic friction cone and impratio 10. The Z-up body uses X forward and Y left. The free-joint pose and velocity are in east, north and up. Barometric altitude follows the free origin. Clearance is relative to the ground beneath the centre of mass. The two measurements differ on the roof. Instrument heading is clockwise from north.

The 3.6 m wing has 1.90 m² area, root chord 0.92 m, tip chord 0.135556 m and 37° leading-edge sweep. The concept has two provisional virtual dorsal engines. Each is rated at 800 N maximum and 32 N idle at sea level, with 4.8 kg dry mass, specific fuel consumption 0.155 kg/(N·h) and spool times of 1.7 s from flight idle, 4.0 s from low idle and 1.1 s down. The direct test starts with 4 kg of fuel. These are simulation parameters. `observation.fuel_kg` mirrors the measured shared tank on the display, guided tour and pilot feed. The pilot never receives raw engine internals, scene geometry or renderer poses through that feed.

For side sign +1 left and −1 right, clamp each normalized differential demand to ±1. Nozzle pitch uses −0.98 pitch + sign × 0.34 roll, with 35° travel. Elevons use −0.85 pitch + sign × 0.65 roll, with 25° travel. Nozzle yaw uses 15° × yaw. Surface targets slew at 170°/s and posture at 1.8 rad/s. The study applies the aerodynamic and propulsion forces. The renderer cannot add impulse, fuel or lift.

## Visual registration

- The authored elevon cant remains intact. The hinge follows the trailing edge at atan(tan(37°) − (root − tip) / 1.8) = 17.627737°. Convert its parent-frame axis to each part’s local rest coordinates before rotation.
- The authored boots follow the ankles. The study also defines two static carbon rails and titanium booms in the visual group. Render these four parts on the torso using the approved model’s carbon and titanium materials. The rails are 480 × 52 × 48 mm at (−40, ±345, 24) mm. Each 18 mm radius support runs from (−160, ±220, 920) to (−160, ±345, 48) mm. No collision meshes are drawn.
- Interpolate the 19 measured joint channels in joint order on the same 135 ms presentation buffer as the torso. The visor follows the neck once. A pause, correction, gap or run change breaks history. The renderer never projects beyond the newest sample.
- The two plumes start 105 mm down each nozzle’s local −Y axis, at the visible lip. The measured thrust fraction uses actual newtons divided by 800. A missing measurement suppresses that plume. Transverse air velocity is the study wind minus centre-of-mass velocity transformed into the moving nozzle frame. Plume dimensions, bend and colour are display effects. The thrust application points and both physical nozzle joints remain unchanged.

## Repeat the offline check

Run from the matching repository on Windows with a fresh output directory and the exported folder as `$bundle`. This uses an isolated profile, the production environment and the local ASGI app without opening a cockpit.

```powershell
& "$bundle/runtime/python.exe" -B tests/coastal_authority_probe.py --game "$bundle/game" --runtime "$bundle/game" --output "$env:TEMP/vtx-harpie-$([guid]::NewGuid())" --only harpie-orbit
```

Use `--only idle` for all five departures in three weather conditions. The circuit check covers calm East Crown only. It holds on the roof for 20 s, exercises pilot replacement and stale observations, commands the departure at 12.5 Hz and flies the circuit at 25 Hz. It uses only the briefed departure, elapsed simulator time and permitted instruments. It integrates GNSS velocity, limits bank, targets 232 m and 54 m/s, and stops at the first reading at or below 0.40 kg after at least 360° of heading travel.

The test writes the pilot audit, event log and 250 recorded frames for the optional `harpie` and `harpie_motion` graphics passes. The two segments sample seconds 20–27 and 54–57. The presentation test draws intermediate frames at 50 Hz of simulator time. Offline replay does not measure presented frame pacing or how quickly an external model makes decisions.

Source locations in the repository include `src/harpie_study/{components,spec_builder,simulator}.py`, `src/vtx/harpie_live.py`, `native/runtime/harpie_{launch,mission,visual}.py`, `native/flight/{pose_playback,road_air_vehicle,harpie_exhaust}.gd` and the actor and motion probes in `tests/native`.
