# VTX Meridian for Windows x64

Open **Play Meridian.cmd** here. Keep the folder together on a writable drive. This unsigned local build starts its own Godot renderer and private Python simulator. Use one session at a time. Existing installations and their flight data stay separate.

## Start a run

Open **Mission**, select the vehicle, choose a preset or click the map to set departure A, then adjust the heading. B is an optional target. Wait for the placement to be confirmed before pressing **Go**. If clearance or support fails, choose a clear, surveyed point. **C** switches between cockpit and orbit. Use **End** to finish a run.

- **Phantom A10-D** uses the collective for powered descent and hover recovery. Release the airbrake before returning to direct lever control.
- **Argon R6** starts with heading hold on manual Meridian flights. Q and E steer. Release to hold the new heading. Direct fan tilt edits disengage the assist.
- **JS-Nevaldi R0.1 · NV-001** uses the land presets, map and heading controls. R and F adjust power, A and D or Q and E steer, S brakes, L toggles hover and K cuts power.
- **JS-Habilis R0.1** starts in deep water. R and F adjust signed power, Q and E turn, W and S pitch, A and D roll, L toggles skim mode and K cuts power. Use the external camera for the full vehicle.

Habilis and NV-001 are manual sessions only. Ending either returns to setup. Both lack persistent saves, replays, full telemetry, Colin and tours in this build.

## Choose what to record

For ordinary manual Phantom or R6 flights, leave **Record engineering telemetry** unchecked. The game saves a recovery checkpoint about every five simulated seconds, plus a short history of measured replay poses at roughly two per second. A crash can lose progress since the last committed save. **Flight records** opens history and shows saved flights eligible for resuming. Recovered flights open paused. Ending a run closes its checkpoint. Replay points are for viewing and cannot each restart the physics.

For one detailed run, check **Record engineering telemetry** before pressing **Go**. Look for **REC** in flight. The choice clears on start. Colin runs use full recording. A resumed save keeps the mode it started with. Full recordings can grow quickly.

This launcher keeps sessions in **Player Data** beside the **VTX Native Flight** folder. A recording space warning appears near the 4 GiB player budget or the free-space reserve. The simulator can pause recording flights to protect the last save. Close the game before archiving complete session directories elsewhere. No history is automatically removed. Starting the executable directly uses a different profile.

The same launcher accepts the optional argument **engineering** for a separate full-recording profile in **Engineering Data**. For a single recorded flight in player history, use the checkbox instead.
