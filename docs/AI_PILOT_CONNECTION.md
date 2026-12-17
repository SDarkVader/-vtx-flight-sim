# Connecting an AI pilot (Claude, ChatGPT/Codex, Gemini, others)

## Meridian R10 pilot access

These rules supersede older instructions for native R10. The external connector receives only a pilot credential. A separate cockpit credential controls mission setup, pause, manual input, takeover and resume. Only the developer credential can change gameplay permissions or enter paused diagnostics. Keep those credentials out of pilot sessions and tools.

Use a separate pilot context without filesystem, debug, screen or solver access. The pilot may use only the current allowed instruments, measured control feedback and the operator's objective. This applies to Steve, Colin, Codex and debugging agents. Never feed privileged observations, a recorded trajectory or automated manoeuvres into live decisions. Report a crash as a crash.

Select Colin and a start. Read status and take the unoccupied seat while paused. After operator resume, read fresh instruments and submit a single command against the same run, epoch, client and observation ID. The pilot cannot change the objective or take over a running aircraft. Readback distinguishes accepted inputs from measurements. The reported sample interval bounds the observation window. A measured change alone cannot establish its cause or its precise onset.

Pause before inspection. Entering diagnostics revokes the seat and invalidates samples. Leave diagnostics before reassignment. Use a fresh isolated context and explicit operator resume, then observe again. Treat any inspected continuation as engineering. Review stored evidence only after the run or in paused diagnostics. Recording off keeps live instruments and may save a separate safe stop. Never represent offline acceptance tests as live flight.


VTX runs the MuJoCo simulation. Your assistant supplies the pilot decisions through a local Model Context Protocol (MCP) connection. The connector uses standard input and output. It starts no simulator, chooses no aircraft and supplies no AI model. Your assistant handles conversation and speech.

## Native Windows game

Use the connector shipped with the same build you play. In these examples `C:\VTX` is the folder containing **VTX Native Flight.exe**. Replace it with your actual folder, keeping each path as one argument. Register the following command and arguments as a local stdio server in the assistant.

```text
command   C:\VTX\runtime\python.exe
argument  C:\VTX\game\tools\vtx_pilot_mcp.py
argument  --native-build
```

The equivalent PowerShell command is shown below. Normally the assistant launches it. Running it in a terminal leaves it waiting for MCP messages.

```powershell
& 'C:\VTX\runtime\python.exe' 'C:\VTX\game\tools\vtx_pilot_mcp.py' --native-build
```

The first tool call requires a single ready session for this build. Stopped sessions are ignored. An ambiguous choice or a custom `VTX_NATIVE_DATA_ROOT` prevents automatic selection. The connector never chooses by age. Start Meridian with **Play Meridian.cmd** or its installed shortcut. The connector checks both **Player Data** and **Engineering Data** in the launcher's data home.

| Package | Data home |
|---|---|
| Installed Meridian | `%LOCALAPPDATA%\VTX\Meridian\<12-character build ID>` |
| Portable Meridian | Parent of the folder containing **Play Meridian.cmd** |
| Legacy Road | `%APPDATA%\VTX Road Native <12-character build ID>`, with ` RTX Test` appended for that edition |

To select one specific installed player session use the full directory below. For an engineering launch replace **Player Data** with **Engineering Data**. For a custom root use its session directory directly.

```powershell
$session = Join-Path $env:LOCALAPPDATA 'VTX\Meridian\<12-character build ID>\Player Data\sessions\<32-character session ID>'
& 'C:\VTX\runtime\python.exe' 'C:\VTX\game\tools\vtx_pilot_mcp.py' --native-session $session
```

In the MCP configuration replace `--native-build` with two arguments, `--native-session` and the absolute folder containing `ready.json`. Meridian checks the package revision, survey and local backend executable even when you choose the folder yourself. Resolve any pending recovery in VTX first. The loopback token stays local. Keep the readiness file private. When no run is active, Meridian status returns no instrument sample. Restart the connector after closing VTX or changing sessions. Legacy Road stores the session ID directly under the data home's `sessions` folder.

## Start, transfer and interrupt

1. Open **Mission** and choose the vehicle and departure. Set **Pilot** to **Colin · AI pilot** before starting, or choose **Manual operator** and select **Hand to Colin** during the run. VTX remembers the choice separately for each vehicle during play. **Ride** and **Take control** in the guided tour list are separate from the AI pilot connection.
2. Ask the assistant to call `vtx_status`. Check the vehicle, run ID, authority, owner and `pilot_epoch`. **Awaiting pilot** means Colin has authority and the pilot seat is vacant. Call `vtx_take_seat` for the reviewed mission. A new assignment can displace the previous owner. Check `this_pilot_holds_seat` through `vtx_status`. In an R6 fallback transfer, `this_pilot_pending` indicates that the first valid command is needed before ownership changes. **Pilot assigned** reports ownership only. It does not prove a continuing connection or a recent decision.
3. In-flight transfers pause Phantom, R6 and Harpie. Select **Resume** when ready. **Pause** and **Resume** keep the current pilot. To interrupt the AI, select **Take control** on the toolbar, check the measured controls, then **Resume**. Use **Hand to Colin** to return the same run to the assistant and have it take the seat again. A native assistant cannot claim manual authority by requesting the seat.
4. Ricochet transfers immediately while underway. The boat has no pause state. Check throttle before and after transfer. **End run** cuts propulsion and saves the fleet.

The physics clock can advance while an assistant is thinking or reconnecting. You can pause an aircraft while arranging the connection. If pilot status is delayed, check the current run and assignment before resuming.

### How the connector checks a handover

Call `vtx_status` before `vtx_take_seat` or `vtx_set_objective`. The connector checks the seat before and after reading instruments. It refuses a mixed sample during a change of assignment. Pass the reviewed `run_id` and integer `pilot_epoch` on either tool to bind the decision explicitly. When omitted, the connector still rechecks the last reviewed identity. A seat request sends that epoch to VTX and verifies the resulting assignment and incremented epoch. An objective request records the text against the reviewed run.

After a change, refusal or missing reply, review `vtx_status` again. After a transfer, take a fresh observation with `vtx_status` or `vtx_observe` before commanding. A pending R6 pilot must also do this. An instrument reading alone never authorises a new seat claim.

## One pilot decision

| Tool | Simulator endpoint | Purpose |
|---|---|---|
| `vtx_status` | `/api/pilot/status`, `/api/observe` | Check the current mission, vehicle, seat and telemetry. |
| `vtx_take_seat` | `/api/pilot/handover` | Claim the current Colin seat for this run and pilot epoch. |
| `vtx_observe` | `/api/observe` | Read fresh permitted instruments after taking the seat. |
| `vtx_command` | `/api/action`, then `/api/observe` | Issue one control decision and read back telemetry. |
| `vtx_set_objective` | `/api/objective` | Record the operator's goal. It does not move the vehicle. |

Use the owner’s objective and current pilot instruments. The navigation chart and renderer poses belong to the cockpit display. For each `vtx_command`, supply the current `run_id`, integer `observation_id`, vehicle-specific `controls` and a `reason` based on what you measured. Observe again after taking the seat and before each new decision. The server rejects superseded observations and stale pilot identities.

The default readback delay is one second. `observe_after_s` accepts 0.1 to 10 seconds. `accepted` acknowledges the request. `input_observed` confirms the matching input sequence in a later sample. Compare actuator feedback and motion before reporting a physical result. If the reply was lost or readback is pending, superseded or unavailable, inspect status and fresh telemetry before deciding again. Never resend the previous command blindly.

## Vehicle limits

| Vehicle | Controls and timing |
|---|---|
| Phantom A10-D | Uses `phantom-fbw-1`. Accepted settings hold until changed. |
| Argon R6 | Each command needs `engine`, four `collective_deg` values and four X/Y `tilt_deg` pairs. After five simulated seconds without a new accepted command the collective feathers to zero. Engine and servos remain available. Watch `command_lease_remaining_s`. Readback and assistant response time both consume this interval while running. |
| Harpie | Choose a surveyed ridge or the Meridian East Crown for **Ground launch**. Colin starts grounded with 0.18 throttle and direct controls. Give an explicit command to launch. Launch assistance is available on a manual start and ends on explicit stick input or authority transfer. The external pilot’s controls hold between decisions. Monitor `fuel_kg` from the shared tank. A lost manual input link pauses Harpie after one second of wall time. |
| Ricochet RC-01 | Select the berth and profile. Place the entire hull on clear water. Use only the current `surface_limits`. The helm retains its command between decisions, including throttle. |

The [Harpie regression](harpy/NATIVE_HARPIE.md) uses in-process decisions at 12.5 and 25 Hz of simulator time. A conversational assistant with the minimum 0.1 s readback plus response latency cannot reproduce that cadence at full speed. Tool access and a confirmed seat alone cannot guarantee a safe departure.

### Phantom A10-D vertical arrival

For a transition from a road start, the vertical fans and the landing legs have separate controls.
The airbrake can rotate all four wheel pods without moving the legs. Before a vertical descent,
command `leg_extension_m` to `[0.52, 0.52, 0.52, 0.52]` and observe each measured length.
The connector reports `vtol_legs` as `extended` only when all four transducers read at least
0.519 m. Partial travel, retraction and missing readings remain distinct. No command is issued automatically.

The radar ground reference was calibrated at spawn. The change in gear configuration alters the contact height.
At touchdown check `weight_on_wheels`, `leg_compression_m`, attitude and drift over successive samples.
The aggregate support indication includes feet and tyres. Individual `tyre_contact` flags can all be false
while the feet carry weight. Keep observing after reducing lift. A settled landing requires the simulator's
own sustained support, level, load, speed and collision checks.

## Native evidence

Look inside the selected session folder. Phantom and R6 record flight events in `evidence\flights\<run_id>\events.jsonl`. Harpie records its launch and flight in `evidence\harpie-flights\<run_id>\events.jsonl`. Ricochet's fleet journal is under `pilot\harbour-journal`. For Harpie and Ricochet, `pilot-decisions.jsonl` at the session root records pilot observations, handovers, objectives, requests and readbacks. Use the run ID and pilot epoch to match entries.

## Separate simulator server

For the existing standalone simulator, start that server separately and point the assistant's stdio configuration at its actual URL. The example below uses port 18911.

```text
command   <checkout>\.venv\Scripts\python.exe
argument  <checkout>\tools\vtx_pilot_mcp.py
env       VTX_LAB_URL=http://127.0.0.1:18911
```

Claude Code can register it with `claude mcp add vtx-pilot --env VTX_LAB_URL=http://127.0.0.1:18911 -- <python> <checkout>\tools\vtx_pilot_mcp.py`. In Claude Desktop, Codex CLI and Gemini CLI, configure the same command, argument and environment in the client's MCP settings.

An assistant on the PC can reach loopback directly. A cloud or phone client needs a separately configured HTTPS endpoint and matching `VTX_CLOUD_ACCESS_TOKEN` on both sides. See [R6 mobile runtime](R6_MOBILE_RUNTIME.md). The packaged native session stays on loopback.
