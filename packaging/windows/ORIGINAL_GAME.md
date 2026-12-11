# VTX for Windows

Extract the entire ZIP and open **Launch VTX.cmd**. This opens the original cockpit and full Vaderland 33.1 scenery using a dedicated Microsoft Edge app window. Use the original vehicle chooser to select an aircraft on first launch. Use the cockpit's mission controls to start a sortie.

**Launch VTX Playgrounds.cmd** opens the same cockpit at the main airport on the optional world containing Cathedral Speedway, Proving Apron and Northwest Cirque. The two shortcuts give new saves distinct flight data folders. Existing selections and recoverable flights in each folder take precedence on later launches.

Flight records and the Edge profile are under the new **%LOCALAPPDATA%\VTX\original-game-road-v1** folder. The launcher uses loopback port 55944 and refuses to replace an occupied session. Keep the launcher console open during play.

Both launchers open on High without a software cap. Add **--quality ultra** in Command Prompt to use Ultra. The preset choices are **low**, **lite**, **medium**, **high** and **ultra**. Every preset is uncapped through these launchers unless you specify a cap, such as **--fps 144**. To request uncapped rendering explicitly, use **--fps 0**. Add **--check** to verify the launch setup without opening a cockpit.

BUILD_MANIFEST.json identifies the shipped frontend, physics runtime and both world fingerprints.
