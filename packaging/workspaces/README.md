# VTX Windows developer workspaces

The Windows build takes --webview2-sdk pointing at the unmodified Microsoft.Web.WebView2 1.0.3179.45 NuGet package. build.py verifies its SHA-256 and includes the x64 loader, .NET bindings and notices. Build with the Windows .NET Framework 4 compiler. Running the game tools requires Microsoft Edge WebView2 Runtime.

WorkspaceHost renders child controllers inside the Godot window. The five local apps have distinct offline origins and a profile under the candidate user directory. The game opens no HTTP server for these tools. The online Blendstra tab uses the Harpie project URL supplied by Engineering Inspection, a separate profile, no injected scripts and no native messaging. Access depends on the service and the user's account. Native GLB exchange remains available via Engineering.

## Source snapshots

Rebuild workspaces.zip by running bundle.py with four directory arguments in order. Supply the built Console Studio dist directory including sound-radio, Producer src, Component Workbench dist, and the local Engineering Inspection dist with engineering.js and the tensile bench demo.

- Console Studio and Sound & radio from 7e682a34b5551f49c269a7243de9c0741ce1a49b
- Producer Studio from 2d347ef1c3c69b90b4b3f5d44ba928ffb623eab4
- Component Workbench from a72d3bafd44f9be3ca4ae2195789ad89a3fc9e1c
- Engineering Inspection from the owner's vtx-engineering-inspection-local-20261126 checkout

Projects and media in Producer use local IndexedDB. The hosted shared library does not sync to this profile. Console layout and audio transfers are staged for explicit application. Engineering can inspect the selected Workbench assembly and request a read-only mission snapshot. Only valid tensile-link assemblies run on the packaged Python bench. The native client checks the returned assembly digest. No tool can issue flight commands or promote a model.

## Editing the game interface

Use Options → Developer tools → VTX Studio. The current game, Controls and Advanced graphics pages come from a measured layout of the native interface. Load active design refreshes the native profile and keeps the draft in Studio undo history. Select a layer, edit its geometry or appearance, then choose Review in game and apply a named design. Design profiles keeps the original Road default available. Move HUD panels is the quick in-game drag mode.

Live input, recovery, session and exit actions remain protected. The native canvas is a layout view. Vehicle design workspaces retain the original interactive mockups and their CSS-only layout options. Imported profiles keep additional layer fields for round trips. The desktop styles and editor changes are applied during packaging. The source Sites remain untouched.

## Grand Loop approaches

The new Windows candidate starts unselected in the separately pinned Loop Approaches world. Choose Phantom and the West straight preset for the 90° run from the grey exit side. The original Run Vaderland Playgrounds.cmd keeps the original survey. The original installed build retains its own runtime and checkpoints.

## Offline checks

Use an empty temporary APPDATA, LOCALAPPDATA and VTX_DATA_ROOT. For an editor test, set VTX_STUDIO_QA_ROOT to a private test package containing runtime and game. Build devtools there with build.py OUTPUT SDK --qa. Run the editor with --path native --resolution 1600x900 --script ABSOLUTE_PATH_TO_tests/native/workspace_windows_probe.gd. The optional user argument --online separately loads Blendstra. Inspect the resulting captures and load state. Release builds omit WorkspaceCheck and ProducerCheck.js. The QA host injects a dropped audio block and a failed tab open, verifies a saved profile, reloads a cut video with an edited audio mix, decodes its WebM and WAV and verifies the latter by SHA-256 in Godot. The large-import failure fixture simulates file size. Use the dummy audio driver for silent playback.

With the pinned physics dependencies and PYTHONPATH=src run tests/native/road_samples.py OUTPUT to create isolated vehicle and terrain fixtures. Give wheel_surface_probe.gd the output directory and exhaust_probe.gd the generated phantom.json after the Godot -- separator. These tests do not start a mission or touch a live profile.
