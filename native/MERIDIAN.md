# VTX Meridian for Windows x64

Open **Play Meridian.cmd** here. Keep the folder together on a writable drive. This unsigned local build starts its own Godot renderer and private Python simulator. Use one session at a time. Existing installations and their flight data stay separate.

## Start a run

Open **Mission**, select the vehicle, choose a preset or click the map to set departure A, then adjust the heading. B is an optional target. Wait for the placement to be confirmed before pressing **Go**. If clearance or support fails, choose a clear, surveyed point. **C** switches between cockpit and orbit. Use **End** to finish a run.

- **Phantom A10-D** uses the collective for powered descent and hover recovery. Release the airbrake before returning to direct lever control.
- **Argon R6** starts with heading hold on manual Meridian flights. Q and E steer. Release to hold the new heading. Direct fan tilt edits disengage the assist.
- **JS-Nevaldi R0.1 · NV-001** uses the land presets, map and heading controls. R and F adjust power, A and D or Q and E steer, S brakes, L toggles hover and K cuts power.
- **JS-Habilis R0.1** starts in deep water. R and F adjust signed power, Q and E turn, W and S pitch, A and D roll, L toggles skim mode and K cuts power. Use the external camera for the full vehicle.

Habilis and NV-001 are manual sessions only. Ending either returns to setup. Both lack persistent saves, replays, full telemetry, Colin and tours in this build.

## Drive into Meridian

Choose NV-001 and drive north from the Meridian Avenue start. Three illuminated arches mark the approach at northings 1,106 m, 1,258 m and 1,500 m. The arch piers and overhead sections are solid. Aircraft need clear sky above a departure point. The centre openings are 41 m, 35 m and 39 m high. Clearance decreases towards the sides.

In graphics settings, choose Detailed city for lit shopfronts, tower ribs, kerb lighting, reflections and drifting haze. Try dusk or night. Original keeps all three physical gateways and removes the added street detail.

The elevated Exchange lanes carry east–west traffic over Meridian Avenue. Both ramps return to city streets. Brake for the narrower streets off the avenue.

## Drive the F01 mountain circuit

Select **JS-Nevaldi R0.1 · NV-001** in **Mission** and choose **F01 · Circuit start · brake for exit**. You start 35 m before the timing line. Take the right turn inside the original freight depot slowly. Its radius is only 12 m. Press **S** to brake. The road opens out to 16 m across and narrows to 8 m at the stations.

Follow the road clockwise through CP 01, 02, 03 and 04, then return through F01. The timer starts when you cross the F01 line going forward and shows the last lap on your return. It clears when you end the session. The four CP presets let you practice individual approaches. To see the route before driving, choose **F01 · Mountain circuit overview** from the viewpoint list while parked.

The 15.115 km loop has five equal legs on the map. The round tunnels have cool lighting, the lower elliptical vaults have amber lighting, and two galleries open towards the valley. Two bridge crossings have five steel spans between them. The roofs, ribs, stations and bridge parapets are physical. The outer cliff sections have open edges.

## Watch Phantom power

The battery supplements the generator in powered hover. A full fuel tank alone cannot sustain hover indefinitely. Check BAT charge, battery temperature and generator boost time. The estimated time to reserve assumes the current demand and accounts for boost ending. It changes as the aircraft manoeuvres. A dash means there is no current discharge estimate.

Watch for battery and coolant cautions. Plan to land while the aircraft still has power in reserve. The display identifies active limits and shows the shortfall in kW when available. The compact summary retains final power readings even with engineering telemetry off.

## Choose what to record

For ordinary manual Phantom or R6 flights, leave **Record engineering telemetry** unchecked. The game saves a recovery checkpoint about every five simulated seconds, plus a short history of measured replay poses at roughly two per second. A crash can lose progress since the last committed save. **Flight records** opens history and shows saved flights eligible for resuming. Recovered flights open paused. Ending a run closes its checkpoint. Replay points are for viewing and cannot each restart the physics.

For one detailed run, check **Record engineering telemetry** before pressing **Go**. Look for **REC** in flight. The choice clears on start. Colin runs use full recording. A resumed save keeps the mode it started with. Full recordings can grow quickly.

This launcher keeps sessions in **Player Data** beside the **VTX Native Flight** folder. A recording space warning appears near the 4 GiB player budget or the free-space reserve. The simulator can pause recording flights to protect the last save. Close the game before archiving complete session directories elsewhere. No history is automatically removed. Starting the executable directly uses a different profile.

The same launcher accepts the optional argument **engineering** for a separate full-recording profile in **Engineering Data**. For a single recorded flight in player history, use the checkbox instead.
