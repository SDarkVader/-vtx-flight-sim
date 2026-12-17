# VTX Meridian R10

Windows x64 test candidate

## Launch and update

Start `Play Meridian.cmd` from the complete bundle or use its R10 shortcut. Do not launch the raw EXE. Run one session at a time.

Meridian is independent of Apex. Do not remove or overwrite Apex. Keep Meridian and Apex saves separate.

For updates, run `Update Meridian.cmd` with a signed `.vtxpatch` matching your bundle.

## Choose a vehicle and departure

**Mission → Change vehicle** lists Phantom A10-D, Argon R6, Harpie, Ricochet, Nevaldi NV-001 and Habilis.

VTX Playground contains Meridian, four freight stations, the coast and the airport.

Developer Gameplay permissions determine access to preset, free and locked placement, height, the 3D pointer, AI and recording.

- Right-click the map to set A.
- When parked in free placement, you can also right-click a visible, unobstructed 3D surface.
- Set the height offset and heading. After a 3D pick, turn the wheel to adjust heading by 5° or hold Shift and turn it for 0.1° steps. **Keep heading** restores wheel zoom.

An unsuitable starting position can cause an immediate fall or crash. You can draft your next departure during a run. Select **End** before relocating.

**Last safe stop** is optional when available. It does not serve as an engineering log.

## Start a run

Choose Manual or Colin pilot before the run. Explicitly choose whether to enable engineering recording for each run. Live instruments remain available with recording off.

AI starts paused for the external pilot. The pilot uses the same controls and faces the same physical limits. There is no scripted control.

The Controls dock is active only during a run. Use it to monitor AI.

## Live pilot and diagnostics

During live play, the pilot may use only instruments and the objective. Debug information, source, truth data and private inputs are off limits.

Pause before selecting **Inspect paused run**. Inspection invalidates the pilot. To continue as an engineering run, select **Leave diagnostics**, re-seat the pilot, explicitly resume and obtain a fresh observation.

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
