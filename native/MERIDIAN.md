# VTX Meridian for Windows x64

For [R09 Apex](https://github.com/SDarkVader/-vtx-flight-sim/releases/tag/meridian-r09-apex-713540269b17), use the **VTX Meridian 713540269b17** shortcut or **Play Meridian.cmd**. Opening the executable directly bypasses the Meridian settings. Keep a portable copy together on a writable drive. Use one session at a time.

## Start a run

Open **Mission → Change vehicle** to compare the six vehicles and their specifications. The map shows VTX Playground, including Meridian, the airport, the freight stations and the coast. Drag to pan and scroll to zoom. Choose a named start or right-click to set A where the vehicle allows it. Adjust the heading manually or choose **Align to road** near a road. Load your selection to confirm. Back cancels the change.

With a parked vehicle, right-click an unobstructed surface in the 3D Playground to set A. Dragging and clicks over panels do not move the vehicle. A scene pick uses scenery collisions. Turn off **Right-click to place** in Developer tools to disable the 3D shortcut. The map stays available.

Harpie can start on exposed roofs or named ledges. Check boot and skid clearance and set the heading. You have control from zero throttle. Use posture and thrust to launch. There is no automatic dive or pullout in pilot mode. Passenger tours remain separate.

For another run in the same vehicle, edit the start in **Mission**. B is an optional target. Wait for the placement to be confirmed before pressing **Go**. If clearance or support fails, choose a clear, surveyed point. **C** switches between cockpit and orbit. Use **End** to finish a run.

- **Phantom A10-D** uses the collective for powered descent and hover recovery. Release the airbrake before returning to direct lever control.
- **Argon R6** starts with heading hold on manual Meridian flights. Q and E steer. Release to hold the new heading. Direct fan tilt edits disengage the assist.
- **JS-Nevaldi R0.1 · NV-001** uses the land presets, map and heading controls. On the road, hold W for full drive and release it to return to the lever setting. R and F adjust the lever. A and D or Q and E steer, and S brakes. Use 1 and 2 for fine steering. J is the separate brake. L switches between road and hover. T and Y adjust lift. In hover, W and S pitch, A and D roll, and Q and E yaw. K cuts drive. B cuts both drive and lift. Balance and height are manual. The bike has no kickstand. Apply drive as soon as LIVE appears. If a solver fault or survey boundary stops the run, choose End run to return to placement.
- **JS-Habilis R0.1** starts in deep water. R and F adjust signed power, Q and E turn, W and S pitch, A and D roll, L toggles skim mode and K cuts power. Use C to look forward from inside the vehicle.

Habilis and NV-001 are manual sessions only. Ending either returns to setup. Both lack persistent saves, replays, full telemetry, Colin and tours in this build.

## Drive into Meridian

Choose NV-001 and drive north from the Meridian Avenue start. Three illuminated arches mark the approach at northings 1,106 m, 1,258 m and 1,500 m. The arch piers and overhead sections are solid. Aircraft need clear sky above a departure point. The centre openings are 41 m, 35 m and 39 m high. Clearance decreases towards the sides.

In graphics settings, choose Detailed city for lit shopfronts, tower ribs, kerb lighting, reflections and drifting haze. Try dusk or night with High or Ultra for real-time street lighting. The 11.57 km perimeter uses eleven linked streets and has no mandatory race route. Original keeps all three physical gateways and removes the added street detail.

The elevated Exchange lanes cross Meridian Avenue from east to west. Both ramps return to city streets. Brake for the narrower streets off the avenue.

## Drive the F01 mountain circuit

Select **JS-Nevaldi R0.1 · NV-001** in **Mission** and choose **F01 Cargo Bay · brake for exit**. You start 35 m before the timing line. Take the right turn inside the original freight depot slowly. Its radius is only 12 m. Press **S** to brake. The road opens out to 16 m across and narrows to 8 m at the stations.

Follow the road clockwise through CP 01, 02, 03 and 04, then return through F01. The timer starts when you cross the F01 line going forward and shows the last lap on your return. It clears when you end the session. Practise individual approaches at **01 North Shelf**, **02 East Crest**, **03 East Return** and **04 West Return**. Phantom and Argon pilots can choose a road approach roughly 108 m upstream or a **VTOL deck** inside each station, including the original cargo bay. The deck requires scenery collisions and a vertical departure, even after a change of heading. To see the route before driving, choose **F01 · Mountain circuit overview** from the viewpoint list while parked.

The 15.115 km loop has five equal legs on the map. The round tunnels have cool lighting, the lower elliptical vaults have amber lighting, and two galleries open towards the valley. Two bridge crossings have five steel spans between them. The roofs, ribs, stations and bridge parapets are physical. The outer cliff sections have open edges.

## Race downhill

For NV-001, choose **Scree Pass · 4.712 km timed** to start at the summit building or **Twin Falls · 2.156 km timed** for the dry bank above the falls. Cross the line in the forward direction and follow the gates in sequence. Use the start menu to reach the separate F01 loop or Twin Falls road from the city.

## Watch Phantom power

The battery supplements the generator in powered hover. A full fuel tank alone cannot sustain hover indefinitely. Check BAT charge, battery temperature and generator boost time. The estimated time to reserve assumes the current demand and accounts for boost ending. It changes as the aircraft manoeuvres. A dash means there is no current discharge estimate.

Watch for battery and coolant cautions. Plan to land while the aircraft still has power in reserve. The display identifies active limits and shows the shortfall in kW when available.

## Adjust controls and the camera

Press **C** for the forward view in NV-001 or Habilis. In the Argon or Phantom, enable **Down view** to look straight down from outside the belly while keeping your main camera. It works during live flight in chase, cockpit and 360° orbit. If the aircraft stops sending fresh measurements, the panel waits for a new pose.

Under **Steering sensitivity**, select the vehicle and set its response from 25% to 200% in 1% steps. The default is 100%. Adjusting one family leaves the others alone.

In **Controls**, select the intended controller. For a joystick, assign the axes and buttons for your device. Set neutral, release the buttons and centre the controls before arming. Recheck the response and direction before takeoff. Pausing or disconnecting disarms the controller.

In graphics settings, **Motion blur** softens passing scenery in Chase, Cockpit and close orbit. Try **Low** at 25%, **Medium** at 50% or **High** at 100%. Zero turns it off. The centre and instruments stay sharp. Look for the change while moving after you resume the run.

**Light motion blur** adds trails to bright lights. **Depth of field** softens the distant background. All three sliders are independent. Motion blur and depth of field start off. Light motion blur starts at 25%.

## Use the radio and vehicle sounds

Use the radio controls in the vehicle view to change tracks, pause, mute or adjust volume while flying. The full **Radio** panel also lets you choose a music folder.

In **Options → Developer tools**, open **Producer Studio** or **Sound & radio**. Send a render to **Cockpit transfer** or use **Import file**. Choose a WAV, MP3 or Ogg Vorbis file. **Add to cockpit radio** keeps a copy in the current profile alongside the folder playlist. Keep your originals for use on other profiles.

For a vehicle sound, select the exact vehicle or Ricochet profile. Choose **Apply** for **Idle** or **Moving**. The moving loop starts at 1 m/s and returns to idle below 0.5 m/s. Use **Save level** after changing volume. **Replace** and **Remove** affect the selected assignment.

## Inspect a new model

In **Options → Developer tools → Engineering Inspection**, choose **Import revision** at the top of the page. Select the static GLB under **Model geometry** and the matching schema 1 JSON under **Revision / controls manifest**. Leave the identity fields blank to use the manifest. If you see another vehicle's details, reopen the form from the top of the page.

Check the vehicle ID, revision and file hash in **Model & identity**. Inspection stores the model in this build’s local profile. It leaves the flight roster and active vehicle unchanged.

## Choose what to record

For ordinary Phantom A10-D or Argon R6 flights, leave **Record engineering telemetry** unchecked. The player profile keeps one **Last safe position** per aircraft for this world. This applies to manual and Colin flights. Handing over control keeps the recording choice.

Come to rest on supported ground before using **End**, restarting, changing vehicles or closing normally. The game checks the position and heading. If airborne or on unsuitable ground, it looks for a previous safe point or the departure. Choose **Last safe position** in Mission to start there again. A sudden exit can lose the current run. This mode has no flight replay or in-flight recovery checkpoints.

For Harpie and Ricochet, the same checkbox controls recording for one run. Leave it off to use live instruments and switch pilots without writing a flight journal or pilot decisions. Ricochet still saves the fleet at End. For Harpie, press **Prepare another launch** after a run, then choose whether to record before launching. These vehicles do not use the aircraft position preset.

For a detailed Phantom or Argon run with replay, check **Record engineering telemetry** before pressing **Go**. Look for **REC** in flight. The choice clears on start. **Flight records** lists earlier recordings and eligible recoveries. A recovered flight keeps its recording mode. Full recordings can grow quickly.

Installed sessions live under `%LOCALAPPDATA%\VTX\Meridian\<build>\Player Data`. A portable copy uses **Player Data** beside the **VTX Native Flight** folder. Close the game before archiving complete sessions. The launcher also accepts **engineering** for a separate full-recording profile under **Engineering Data**.
