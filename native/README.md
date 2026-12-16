# VTX Native Flight for Windows

Open **VTX Native Flight.exe** from this build’s directory. Keep its companion folders together. Older Start menu shortcuts open different builds. The game starts its bundled Python/MuJoCo simulator on a private loopback port and stores flight sessions in its separate app data profile. The desktop renderer defaults to Forward+ with Vulkan. If Forward+ cannot start on your adapter, open **Run VTX Mobile.cmd** beside the executable.

## Meridian mission controls

- **Mission → Vehicle → Start location → Go**. Choose a preset or click the map to set A. B is an optional target. After a flight, use **Set up next departure** to change A.
- In Meridian, choose a Harpie ledge or right-click an exposed roof with room for both boots and skids. You command throttle, posture and surfaces from rest. For Ricochet choose the berth and ski profile, then **Load Ricochet** and **Go**.
- **Ride** joins the selected vehicle’s live tour as a passenger. **Take control** joins directly or takes over from the passenger seat. The R6 stays guided until your first command. **Leave** returns to your parked vehicle. A fresh tour may take several seconds to load.
- **C** toggles cockpit and 360° orbit. Drag to turn, scroll to zoom. **Top view** is a preset on the same orbit.
- **Meridian R02** loads F01 (−3340, 5760), Outer West (−6700, −1460) and Outer East (4600, −2940) in east/north metres. Use **Mission → Choose a viewpoint** before departure or fly there. All three stay in the world with static contact hulls. Each has C01–C06 in addition to the 27 existing loads. Magnetic pickup, carry and release require a manual Phantom flight. The crane and fortress structures are static.


## Drive the Proving Apron Grand Loop

Run **Run Proving Apron.cmd** and select **Start drive**. The stock Phantom A10-D starts parked in road configuration at the east end of the apron, facing west. Use the marked approach and aim for about **80 m/s (288 km/h)** at the entry gate. The deck is one-way. The exit opens onto a straight braking lane, with signs leading along the ground return to Gallery East. The separately selectable course uses its own flight files.

The verification used stock steering, wheel, booster and brake commands in the offline simulator. Its supported runs covered the complete inversion and standstill on the runout. The measured passes are near the target speed. Treat the first manual drive as a handling test.

**Run Proving Apron East.cmd** opens the revised apron test from the eastern run-up. The 1,095 m extension and its connector to Proving ground access share the apron elevation of 164.7 m. Use about 80 m/s at the loop entry. This scenario keeps its own world identity so runs in the original Playgrounds and Proving Apron remain usable there.

## Open Vaderland Playgrounds

**VTX Native Flight.exe** opens the Meridian survey by default. Use **Run Vaderland Playgrounds.cmd** for the original Playgrounds survey. It includes Proving Apron, Cathedral Speedway and Northwest Cirque at their surveyed locations. To open the standard Vaderland 33.1 scenario, run `"VTX Native Flight.exe" -- --scenario=standard`.

A fresh Playgrounds profile opens the surveyed world. Select **Vehicle** in **Mission** to choose Phantom A10-D, Argon R6, Harpie or Ricochet RC-01. Ricochet requires a berth and a nine-surface profile. The native cockpit displays measured vehicle state, with different controls for each vehicle.

In the Phantom, **Collective** commands lift directly. A signed **V/S target** asks the flight computer for climb, descent, or zero vertical speed. In V/S, collective above 5% enables the controller. The airbrake also commands the transition and the cockpit displays the applied flight mode. R/F and the Xbox triggers command vertical speed while in V/S. Release them to request zero vertical speed. Select **Down view** in an active Phantom cockpit for the terrain beneath the aircraft, live radar height and vertical speed.

**Flight records** opens recorded runs from the native profile. Restore a compatible saved flight paused, then resume explicitly. If a previous session retained an interrupted checkpoint, open **Saved flight recovery** to see the available actions. Road preserves the prior records when starting fresh or continuing from a fork.

### Connect an AI pilot

In **Mission**, choose **Manual operator** or **Colin · AI pilot** under **Pilot** before starting Phantom A10-D, Argon R6, Harpie or Ricochet. The selection is remembered separately for each vehicle during play. The guided **Ride** and **Take control** tours operate independently.

Register the bundled Python and connector in your assistant as a local stdio MCP server. Use the actual package directory in place of `C:\VTX`.

```powershell
& 'C:\VTX\runtime\python.exe' 'C:\VTX\game\tools\vtx_pilot_mcp.py' --native-build
```

The connector requires exactly one ready session for that build’s dedicated Windows profile. For a shared or custom profile, or if multiple sessions match, replace `--native-build` with `--native-session '<absolute session folder>'`. Keep `ready.json` private. Ask the assistant to check `vtx_status`, call `vtx_take_seat` and read `vtx_observe` before commanding. **Pilot assigned** confirms ownership only.

During a flight, **Hand to Colin** and **Take control** transfer the same run and pause the aircraft. Select **Resume** when ready. **Pause** and **Resume** alone keep the current pilot. Ricochet changes hands immediately while underway. **End run** cuts its throttle and saves the fleet.

R6 feathers collective after five simulated seconds without a fresh command. Harpie starts from a surveyed ledge or roof. Both pilots start at zero throttle without automatic launch, dive or pullout. Phantom, Harpie under Colin and Ricochet retain accepted settings between decisions. Check the [AI pilot connection guide](../docs/AI_PILOT_CONNECTION.md) for session selection, readback, timing and logs, including `pilot-decisions.jsonl` for Harpie and Ricochet.

### Other course launchers

**Run Cathedral Speedway.cmd** parks the Phantom A10-D at the banked oval. Choose a course on the **Speedway map**, then select **Start route**. Use **End run** to save a run and return to the route picker. The oval, dirt circuits, tabletop and recovery or bypass routes use the surveyed local surfaces. The high over-oval jump is experimental and exceeded the stock Phantom's landing contact limit at all five tested speeds. Use the bypass or tabletop for the qualified routes. For a dawn view run `VTX Native Flight.exe -- --scenario=cathedral-speedway --speedway-dawn`.

**Run Cirque Phantom.cmd** parks the stock Phantom A10-D on the 2,177 m ledge, facing the southeast departure. **Run Cirque Harpy Inspection.cmd** opens the experimental Harpy 01 on its own four skids. Harpy inspection has no flight controls. A flight-capable model requires measured wing aerodynamics, installed booster response and axes, and fitted mass properties. The sources and outstanding measurements are in the packaged Harpy reference register.

## Run the Meridian graphics test

In the Meridian Graphics package, open **Run Meridian Graphics Test.cmd**. It opens the standalone Windows renderer at 1920×1080 and 100% render scale with the Prototype High settings and no software frame cap. The same westbound route runs twice. The first pass warms up the populated city and the second collects draw intervals and viewport rendering timings. Both passes use the fixed chase camera and a recorded Phantom A10-D. No flight inputs are needed. The benchmark exits after writing the receipt to **%LOCALAPPDATA%\VTX Meridian Graphics**. Run with the window visible for a representative desktop comparison.

The benchmark uses recorded aircraft poses and no running solver. Its timing measures completion of the Godot frame and viewport rendering. A monitor presentation trace and live snapshot delivery and physics metrics require a separate capture.

## Adjust graphics

Press **Esc** and choose **Advanced** in Options. **Advanced graphics** shows the active GPU, graphics API, output and internal 3D resolution, MSAA, anisotropic filter limit, vertical sync and frame cap. Choose **Low**, **Medium**, **High**, or **Ultra** to set scene effects, render scale, antialiasing and texture filtering. High is the standard build default and starts at 100% native resolution with 2× MSAA. Ultra normally starts at 100% with 4× MSAA on Vulkan and adds screen-space indirect light and stronger contact shading on Forward+. You can tune the individual render settings and select **Apply**. Bilinear scales from 50% to 150%. Forward+ also offers FSR 1 and FSR 2 from 50% to 100%. FSR 2 at 100% renders at native resolution with temporal antialiasing. Mobile uses bilinear scaling and keeps your saved Forward+ preference. The cockpit display stays at output resolution. See the [Godot 4.7 resolution guide](https://docs.godotengine.org/en/4.7/tutorials/3d/resolution_scaling.html). Fresh profiles have no software frame cap. The game keeps saved frame caps and other graphics settings. Select **Defaults** to preview the initial profile, then **Keep** to save it.

For a per-game GPU choice, set **GPU on next launch** and select **Apply**. On the test PC, Vulkan listed the GeForce RTX 4070 Ti SUPER at index 0 and AMD Radeon Graphics at index 1. **Copy device-list launch** copies a verbose launch command to check indices on your PC. The selection applies the next time you open the executable directly. **Windows graphics settings** opens the system page where you can see Windows' app preferences.

**Display** offers native fullscreen, a resizable window and fixed 1920 × 1080, 2560 × 1440 and 3840 × 2160 sizes. An exact desktop-sized choice opens fullscreen. Larger window requests fit the usable area. The readout distinguishes the window, the flight target and the internal rendering size. Side panels and the instrument strip can reduce the available flight area. Apply previews a change for 15 seconds. Keep saves it. Closing the page, Revert or a timeout restores the previous window and graphics settings.

The isolated RTX test build starts a fresh profile in native fullscreen with Ultra effects, 16× anisotropy and DLAA when the Vulkan extension is available. Reflex reports its actual runtime status. The optional DLSS modes trade internal resolution for performance. Frame generation remains selectable and turns off if the driver fails to confirm the additional frames. Standard builds omit the local NVIDIA files. DirectX 12 uses FXAA in place of multisampling. Windows display settings stay unchanged.

VTX starts with the **Detailed** city on a fresh profile. The Ready message shows the city it loaded. Detailed includes the surveyed Meridian façade groups, with photographed storefronts and interiors, signs, masonry, reflected city lighting and coloured tower trim. It also includes lane markings, street lamps on roads and elevated decks, and the Cathedral's violet and amber vault lighting and illuminated track edges. **Original** is available under **City appearance**. Select **Expanded** under **Cockpit layout** to keep the heading, trim and pitch-hold instruments visible. **Apply** updates and saves both choices. Use the Meridian camera to compare the city views. The replay launcher uses the saved city selection.

The original Road sunset, terrain, wet street, terminal and Lantern Race assets drive the main scene. City lights are shaded from the surveyed district map. Along the Avenue, window rows follow surveyed façade bounds and some individual rooms change independently with scenery time. The Detailed city also restores the market’s surveyed doors and pedestrian paths, the red obstruction beacons and perimeter lighting at roof pads. High adds light bloom, contact shading and aircraft shadows in Forward+. The Godot-imported photographs and terminal GLB are copies of the original assets under `public/vtx-env/vaderland` and `surveyed-materials`. The sign atlas, terminal lettering, district map and Lantern Race flow texture can be rebuilt with the corresponding scripts in `tools/vaderland`.

East Ridge Ski Resort includes the surveyed Meadow Traverse, Ridge Run, Storm Face and East Gully courses, with their light positions, stations, lift lines and summit marker. The separate Twin Falls reach follows its original surveyed bed and uses animated water, foam and mist. The default simulation continues using the original 33.1 terrain and collision data.

## Use the cockpit radio

Select **Radio** at the bottom right. Choose **Folder** and point it to a local directory of MP3, OGG or WAV files. Select **Power** to start listening. Use **Prev**, **Next**, or turn the tuner to change tracks. The volume and mute affect the radio only. Closing the panel keeps playback running. The game remembers your folder, track and volume and starts with the radio off.

With the panel open, comma and full stop step tracks and slash toggles power. If you assign those keys to flight actions, your flight bindings take priority. The native folder picker takes window focus, so choose the folder before takeoff.

## Fly with an Xbox One Bluetooth controller

Press **Esc** and choose **Controls** to open the full legend. **F1** is the default keyboard shortcut and **Y** opens it on Xbox. Switch between **Keyboard** and **Xbox** to read that device's bindings. Both input methods stay available.

In the **Keyboard** legend, select **Default**, **Arrow keys**, or **Custom**. The arrow preset uses the arrow keys for pitch and roll. Click any listed key and press its replacement. **Escape** cancels a change and each key can be assigned to one action. Rebinding saves your Custom layout locally, so you can switch presets and return to it later.

Connect the controller to Windows and bring the game window into focus. At **Ready**, select the **Xbox** guide and look for the pad name in the footer. Centre both sticks, release the triggers and press **Menu**. This starts the Phantom A10-D in the selected **VTOL** or **Road** configuration and arms that pad. If you start with Enter or the mouse, click the left stick to arm. The guide stays available in flight. Select **End run** to finish the sortie and retain its recording.

For vertical takeoff, start with the legs down and pods vertical. Use **1** or **D-pad up** to return the pods to vertical. Hold **R** or the armed pad's **right trigger** to raise lift collective, and ease it back as the vertical speed rises. **T** or **right bumper** adds forward booster thrust. The HUD shows both settings separately, and the rear exhaust follows the measured booster thrust.

### Runway takeoff with the keyboard

1. At the runway, leave the brakes on and landing legs extended. Press **2** and wait for the pods to show **FORWARD** near **0°**. Then press **L** to tuck the legs onto the tyres and **G** to deploy the wings and canards. Wait for both wings to lock.
2. Press **K** to release the wheel brakes. Leave lift collective at zero. Hold **J** for wheel drive and **T** to bring up forward boost. Release **T** at full boost to leave it set. The two rear plumes brighten as actual thrust builds.
3. At about **55 m/s**, choose your nose-up demand with the **Pitch demand** slider or hold **Space** to select +0.70. Release **J** once airborne. Release **Space** after liftoff to capture the current nose angle. The **Pitch hold** readout shows the captured angle.

The Controls legend shows the active keys if you rebind them. Wheel drive is available with the pods forward, legs tucked, brakes released and tyres touching. Runway rotation requires the forward setup and both wings locked.

The **Pitch demand** slider at the bottom sets a manual value from −1.00 to +1.00 and keeps it when you let go. Move the slider, press **W/S**, or move the armed Xbox pitch stick to take over from runway pitch hold. The slider readout shows the pitch command and **Pitch hold** shows the angle captured by releasing Space.

In flight, **Q/E** nudges the compass heading you want the aircraft to hold. **Trim** shows the selected heading and **Release trim** clears it. In the expanded cockpit, **Heading** continuously shows the measured heading and **Set yaw trim** captures it. A bank input or deliberate Xbox yaw input releases heading trim. **Q/E** steers directly on the runway.

| Action | Xbox One | Keyboard |
| --- | --- | --- |
| Pitch nose up / down | Left stick back / forward | W / S |
| Roll left / right | Left stick left / right | A / D |
| Yaw left / right or trim heading | Right stick left / right | Q / E |
| Increase / decrease lift collective | RT / LT, proportional to squeeze | R / F |
| Increase / decrease forward boosters | Hold RB / LB | Hold T / Y |
| Wheel drive on the runway | Keyboard | Hold J |
| Runway rotation | Keyboard | Hold Space |
| Retract / extend all four landing legs | A | L |
| Deploy / stow wings and canards | X / D-pad left | G / H |
| Set pods vertical (90°) / forward (0°) | D-pad up / down | 1 / 2 |
| Apply / release all four wheel brakes | D-pad right | K |
| Engage / release ECU airbrake | Hold B for half a second | B |
| Return to attitude mode with direct collective | Right stick click | M |
| Cycle chase, forward, Meridian and close orbit cameras | View | C |
| Close orbit, then move and zoom | — | O, then right-drag / mouse wheel |
| Start / pause or resume | Menu | Enter to start, P to pause or resume |
| Arm a centred pad during a manual flight | Left stick click | F2 |
| Show / hide controls | Y | F1 |
| Close the app | Window close button | Esc |

Pitch, roll and yaw can be combined with collective and paired boosters. Each stick axis has a 15% centre dead zone and scales to full command beyond it. Triggers have a 5% dead zone. At full input the collective changes by 42 percentage points per second and the boosters by 40. Releasing the controls holds the last power demands.

The landing-leg readout shows the requested position and each measured extension in metres, front left through rear right. Fully extended is 0.52 m. A mixed leg setting goes to full extension on the next press. Wing and pod actions go through the aircraft’s existing control system. The airbrake engages vertical-speed mode, points the pods down and idles the boosters. Click the right stick or press M to return to direct collective.

After a disconnect, focus loss, pause or telemetry interruption, centre the pad and click the left stick to re-arm. The keyboard remains available. The game reads one mapped Xbox or XInput device and shows its name in the footer.

The close orbit starts 20 m from the Phantom and also works while paused. Use the wheel to adjust distance from 12 to 60 m.

## Build developer notes

Use Godot 4.7.2 with its matching verified Windows x64 export template and the verified CPython 3.14.3/MuJoCo 3.17.0 runtime from the VTX preview staging directory. Run build_windows.py with those paths and a new output directory. It exports and bundles an offline executable with the reviewed simulator files. For editor runs, set VTX_NATIVE_BUNDLE_ROOT to an unpacked bundle.

Use `--source-ref` with the exact checked-out commit. The exporter checks the committed runtime fingerprint, requires clean native source, and records the commit and tree identities in `BUILD_MANIFEST.json`. The command without `--source-ref` selects the archival G0 runtime.

### Road Recovery installer

Build from a clean, reviewed Road Recovery revision. Prepare the embeddable Windows x64 CPython 3.14.3 runtime using the archive SHA-256 and Windows lock in [the runtime recipe](../scripts/build_windows_installer.py). The runtime includes MuJoCo 3.17.0, and `python314._pth` has the three entries `python314.zip`, `.` and `Lib/site-packages`.

```powershell
python native/build_windows.py --source-ref HEAD --godot C:\tools\godot.exe --template C:\tools\windows_release_x86_64.exe --runtime-from C:\tools\vtx-runtime --installer-compiler C:\tools\NSIS\makensis.exe --output C:\builds\vaderland-road
```

Linux build hosts can use Godot 4.7.2, NSIS 3.13 and a Wine 11 launcher. Set up the Windows wheels with `uv pip install --require-hashes --only-binary :all: --python-platform x86_64-pc-windows-msvc --python-version 3.14.3 --target <runtime>/Lib/site-packages -r packaging/windows/runtime-win-x64.txt`. Add `--wine /path/to/wine` to the build command and pass host paths for the compiler and Godot editor. The world and runtime checks execute using the bundled Windows Python in both build environments. The build manifest records the host and Wine version when applicable.

The per-user installer creates a versioned Start menu shortcut that opens Vaderland Playgrounds directly in Godot. Each version installs into its own folder. Uninstall removes the recorded application payload and leaves flight data in its separate profile. The output includes the native executable and its manifest, the installer, and `installer.sha256`.

Use --benchmark-data with the verified directory containing world.json, route.json and provenance.json to include the Meridian workload and launcher. The executable also accepts --meridian-benchmark=/absolute/data/path and --graphics-receipt=/absolute/result.json as user arguments after --. Use --benchmark-fps=60 and --benchmark-disable-vsync after -- to select a benchmark-only cap and turn off VSync. Use --benchmark-use-profile to include your saved scaling, antialiasing and other graphics settings in the replay.

The executable has a readiness-only mode and a headless control smoke mode. Run with an absolute receipt path after the Godot argument separator. The readiness mode checks the native renderer, world and aircraft before an active flight starts. The control smoke starts and briefly exercises an isolated simulator session.
