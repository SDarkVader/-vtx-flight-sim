# Meridian R07 · From the avenue to the sea

[Back to VTX](../../../../README.md) · [Pilot guide](../../../../native/MERIDIAN.md) · [Six minutes airborne](#six-minutes-airborne)

Select a still to see it at its original resolution. In a local checkout, open `index.html` in this folder for the interactive player. Use the left and right arrow keys to step through the tour or choose a chapter and play its film. Open `city.html` and `circuit.html` to explore street connections, bridge heights and the mountain road profile. All three pages work offline.

## Meridian Avenue · Phantom A10-D

[▶ Watch Phantom · 44.36 seconds](phantom.mp4?raw=true)

[![Meridian Avenue](avenue.jpg)](avenue.jpg)

**01 · Meridian Avenue** &nbsp; The three steel gateways lead north from the lower avenue. They narrow towards the piers.

[![Phantom A10-D](lift.jpg)](lift.jpg)

**02 · Phantom A10-D** &nbsp; The Phantom climbs out along the lower avenue as the wings extend.

[![Through the arches](gateway.jpg)](gateway.jpg)

**03 · Through the arches** &nbsp; The A10-D follows the climb through three openings at about 31 m/s.

[![Exchange Boulevard](exchange.jpg)](exchange.jpg)

**04 · Exchange Boulevard** &nbsp; The pilot drops beneath the elevated road before climbing through the next block.

[![Crest Plaza](plaza.jpg)](plaza.jpg)

**05 · Crest Plaza** &nbsp; The gold crest and its raised plaque stand between the plaza circuit and the stepped glass towers.


## F01 mountain circuit · JS-Nevaldi R0.1

[▶ Watch NV-001 · 44.70 seconds](nevaldi.mp4?raw=true)

[![F01 mountain circuit](freight.jpg)](freight.jpg)

**06 · F01 mountain circuit** &nbsp; The original hillside depot has four counterparts around the 15.115 km loop. This is the approach to CP 02.

[![JS-Nevaldi NV-001](bank.jpg)](bank.jpg)

**07 · JS-Nevaldi NV-001** &nbsp; The bike leans through the first bend on the open shelf.

[![Valley gallery](gallery.jpg)](gallery.jpg)

**08 · Valley gallery** &nbsp; The first open gallery puts the rock face on the left and the valley on the right.

[![Inside the mountain](collar.jpg)](collar.jpg)

**09 · Inside the mountain** &nbsp; Steel collars break up the rock in the long third bore.

[![High above the ravine](ridge.jpg)](ridge.jpg)

**10 · High above the ravine** &nbsp; The return leg crosses three shorter spans before turning back towards F01.


## The channel · JS-Habilis R0.1

[▶ Watch Habilis · 19.60 seconds](habilis.mp4?raw=true)

[![JS-Habilis R0.1](waterline.jpg)](waterline.jpg)

**11 · JS-Habilis R0.1** &nbsp; Only the upper hull sits above the surface while Habilis floats at rest.

[![Into the dive](skim.jpg)](skim.jpg)

**12 · Into the dive** &nbsp; The hull picks up speed and the nose dips below the waterline.

[![Below the surface](channel.jpg)](channel.jpg)

**13 · Below the surface** &nbsp; Habilis sweeps the wings and travels under water at about 25 m/s.

[![Clear of the water](breach.jpg)](breach.jpg)

**14 · Clear of the water** &nbsp; The hull clears the surface, then drops back into a skim. The pump-jet cuts thrust while dry.

[![Back on the surface](return.jpg)](return.jpg)

**15 · Back on the surface** &nbsp; Habilis comes back up after the splash and settles into a skim at about 22 m/s.

## Along the route

| On the twin spans | Meridian after dark |
| --- | --- |
| [![Riding over the first valley on NV-001](crossing.jpg)](crossing.jpg) | [![The illuminated avenue at night](night.jpg)](night.jpg) |

## How the films were made

These films use [Meridian R07](https://github.com/SDarkVader/-vtx-flight-sim/commit/61da7262bdd1ecca161b052cfb13134fc44ff039). Scripted pilots sent controls to the 400 Hz vehicle models. We sampled the articulated poses every eighth simulation tick and played them through the native Godot 4.7.2 renderer. The cut follows those samples at real speed, with tracking cameras, edited shot changes and designed stereo effects. The Phantom and NV-001 films show highlights from longer runs. The Habilis sequence uses consecutive poses.

- **Phantom** flew through all three arches and under Exchange Boulevard. A second simulation matched all 4,093 recorded flight samples. Minimum separation from the bridge deck was 4.43 m.
- **NV-001** passed all four intermediate checkpoints in order. The timer showed 11:31.19 for the full lap. The solver recorded zero hull contacts. Both tyres occasionally unloaded, with the longest simultaneous interval lasting 32.5 ms.
- **Habilis** was fully submerged for 9.5 seconds. The lowest point on the hull rose 1.13 m clear of the water at the top of the jump. The pump-jet produced no thrust in the dry interval. This run used calm water.

## Six minutes airborne

The manual Phantom A10-D trial used the R07 exported project, the packaged simulator and a scripted pilot with **Record engineering telemetry** off. Each sortie included a climb to 64 m, a return leg and a landing. Air time counts consecutive saved poses more than 1.8 m above the runway. The renderer ran offscreen at 1920 × 1080 with Detailed city, Forward+ Vulkan and a 60 fps cap on a Windows RTX 4070 Ti SUPER.

A fresh start to the vehicle selector took **46.20 seconds**. Each retry used the same processes and player profile.

| Run | Airborne | Go to control | End to ready | Peak RAM | Idle RAM | Observed save writes | Additional space |
|---|---:|---:|---:|---:|---:|---:|---:|
| First | 370.18 s | 7.33 s | 0.09 s | 4.55 GiB | 4.37 GiB | 32.24 MB | 4.72 MB |
| Retry 1 | 370.18 s | 6.84 s | 0.19 s | 4.83 GiB | 4.53 GiB | 28.30 MB | 0.83 MB |
| Retry 2 | 370.18 s | 7.01 s | 0.09 s | 4.84 GiB | 4.52 GiB | 28.31 MB | 0.83 MB |
| Retry 3 | 370.18 s | 7.34 s | 0.12 s | 4.75 GiB | 4.64 GiB | 28.30 MB | 0.83 MB |

The first flight stored a shared compressed copy of the model. Each retry reused it. About 27.44 MB of each retry’s writes replaced the recovery checkpoint. The initial survey was temporary. The session held 48.04 MB at the last idle check and retained 7.24 MB after closing. The simulator keeps completed history until the player archives it.

RAM is the combined working set sampled once per second. It can count shared pages twice and excludes graphics memory. Idle is four seconds after returning to setup. Godot reported seven textures still allocated on exit. A separate watcher sampled save-file changes every 400 ms and counted shared files once. It can miss short-lived writes. These figures describe a single series of flights. They cannot establish long-term memory use or physical writes to the drive.
