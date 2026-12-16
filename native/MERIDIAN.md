# VTX Meridian for Windows x64

Use the **Meridian** shortcut or **Play Meridian.cmd**. Opening the executable directly bypasses the Meridian settings. Keep a portable copy together on a writable drive. Use one session at a time.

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

Watch for battery and coolant cautions. Plan to land while the aircraft still has power in reserve. The display identifies active limits and shows the shortfall in kW when available.

## Adjust controls and the camera

In **Controls**, select the intended controller. For a joystick, assign the axes and buttons for your device. Set neutral, release the buttons and centre the controls before arming. Recheck the response and direction before takeoff. Pausing or disconnecting disarms the controller.

In graphics settings, **Motion blur** softens outer scenery at speed and **Depth of field** softens the distant background in Chase, Cockpit and close orbit views. Both start at zero. Adjust each independently from 0 to 100. **Light motion blur** has its own setting.

## Use the radio and vehicle sounds

Use the radio controls in the vehicle view to change tracks, pause, mute or adjust volume while flying. The full **Radio** panel also lets you choose a music folder.

In **Options → Developer tools**, open **Producer Studio** or **Sound & radio**. Send a render to **Cockpit transfer** or use **Import file**. Choose a WAV, MP3 or Ogg Vorbis file. **Add to cockpit radio** keeps a copy in the current profile alongside the folder playlist. Keep your originals for use on other profiles.

For a vehicle sound, select the exact vehicle or Ricochet profile. Choose **Apply** for **Idle** or **Moving**. The moving loop starts at 1 m/s and returns to idle below 0.5 m/s. Use **Save level** after changing volume. **Replace** and **Remove** affect the selected assignment.

## Choose what to record

For ordinary Phantom A10-D or Argon R6 flights, leave **Record engineering telemetry** unchecked. The player profile keeps one **Last safe position** per aircraft for this world. This applies to manual and Colin flights. Handing over control keeps the recording choice.

Come to rest on supported ground before using **End**, restarting, changing vehicles or closing normally. The game checks the position and heading. If airborne or on unsuitable ground, it looks for a previous safe point or the departure. Choose **Last safe position** in Mission to start there again. A sudden exit can lose the current run. This mode has no flight replay or in-flight recovery checkpoints.

For a detailed run with replay, check **Record engineering telemetry** before pressing **Go**. Look for **REC** in flight. The choice clears on start. **Flight records** lists earlier recordings and eligible recoveries. A recovered flight keeps its recording mode. Full recordings can grow quickly.

Installed sessions live under `%LOCALAPPDATA%\VTX\Meridian\<build>\Player Data`. A portable copy uses **Player Data** beside the **VTX Native Flight** folder. Close the game before archiving complete sessions. The launcher also accepts **engineering** for a separate full-recording profile under **Engineering Data**.
