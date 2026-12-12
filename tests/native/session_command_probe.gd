extends SceneTree
## Exercises the shipping Road bridge's session commands without starting a simulator.

class RecordingBridge extends "res://runtime/bridge.gd":
	var sent: Array[Dictionary] = []

	func _send(path: String, body: Dictionary) -> bool:
		_command_path = path
		sent.append({"path": path, "body": body.duplicate(true)})
		return true

	func observe(view: Dictionary) -> void:
		_last_snapshot_msec = Time.get_ticks_msec()
		last_view = view

	func respond(code: int, body: Dictionary) -> void:
		_on_command(HTTPRequest.RESULT_SUCCESS, code, PackedStringArray(), JSON.stringify(body).to_utf8_buffer())


var failures := 0
var results: Array[Dictionary] = []


func _initialize() -> void:
	run.call_deferred()


func check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		push_error(label)


func test_pilot_handover(family: String) -> void:
	var bridge := RecordingBridge.new()
	bridge.select_scenario("meridian")
	bridge._ready = true
	bridge._stock_variant = "r6" if family == "r6" else bridge.scenario.aircraft
	bridge.observe({"mode":"inspection", "active":false, "run_id":null})
	var route := {"authority":"colin","start":[2,3],"destination":[4,5],"heading_deg":90.0}
	check(bridge.start_flight(route, "road"), family + " accepts an external pilot at launch")
	bridge._process_session_command(Time.get_ticks_msec())
	check(bridge.sent.back().body.authority == "colin" and bridge.sent.back().path == "/api/mission",
		family + " preserves pilot choice in the launch request")
	var run_id := family + "-flight"
	bridge.respond(200, {"run_id":run_id})
	var live := {"run_id":run_id, "mode":"live", "active":true, "paused":false, "authority":"colin", "pilot_owner":null}
	bridge.observe(live)
	bridge._process_session_command(Time.get_ticks_msec())
	check(not bridge.accepts_controls() and bridge.pilot_assignment() == "Awaiting pilot",
		family + " cannot claim an external pilot has taken the seat before assignment")
	live.pilot_owner = "ai-1"
	check(bridge.pilot_assignment() == "Pilot assigned" and bridge.change_pilot("manual"), family + " can be interrupted")
	bridge._process_session_command(Time.get_ticks_msec())
	check(bridge.sent.back().body == {"run_id":run_id, "paused":true, "authority":"manual"},
		family + " sends one named pause and takeover")
	bridge.respond(200, {"paused":true, "authority":"manual"})
	bridge._process_session_command(Time.get_ticks_msec())
	check(not bridge.accepts_controls() and not bridge._session_command.is_empty(),
		family + " requires a snapshot before changing pilots")
	live.paused = true
	live.authority = "manual"
	bridge._process_session_command(Time.get_ticks_msec())
	check(not bridge.accepts_controls() and bridge.pause(false), family + " manual takeover waits for Resume")
	bridge._process_session_command(Time.get_ticks_msec())
	check(bridge.sent.back().body == {"run_id":run_id, "paused":false}, family + " Resume does not change pilots")
	bridge.respond(200, {"paused":false})
	live.paused = false
	bridge._process_session_command(Time.get_ticks_msec())
	check(bridge.accepts_controls(), family + " accepts manual inputs after Resume")
	bridge._pending_controls = {"throttle":0.9}
	check(bridge.change_pilot("colin") and bridge._pending_controls.is_empty() and not bridge.accepts_controls(),
		family + " handing back to Colin drops pending manual controls")
	bridge._process_session_command(Time.get_ticks_msec())
	check(bridge.sent.back().body == {"run_id":run_id, "paused":true, "authority":"colin"},
		family + " reassigns the same run")
	bridge.respond(200, {"paused":true, "authority":"colin"})
	live.paused = true
	live.authority = "colin"
	bridge._process_session_command(Time.get_ticks_msec())
	bridge._last_snapshot_msec -= bridge.CONTROL_FRESHNESS_MSEC + 1
	check(not bridge.change_pilot("manual"), family + " rejects stale requests")
	bridge.free()


func run() -> void:
	test_pilot_handover("phantom")
	test_pilot_handover("r6")
	var bridge := RecordingBridge.new()
	bridge.select_scenario("standard")
	bridge._ready = true
	bridge.observe({"mode": "inspection", "active": false, "run_id": "retained"})
	bridge.session_command_finished.connect(func(path: String, error: String) -> void:
		results.append({"path": path, "error": error}))
	var route := {"start": [1, 2], "destination": [3, 4], "heading_deg": 180, "name": "Route"}

	bridge._command_path = "/api/action"
	check(bridge.start_flight(route, "road"), "Start queues while a controller request is in flight")
	check(not bridge.start_flight(route, "vtol"), "A second Start waits for the first command")
	bridge._process_session_command(Time.get_ticks_msec())
	check(bridge.sent.is_empty(), "Start does not race the single HTTP request")
	bridge.respond(409, {"detail": "Idle cockpit"})
	bridge._process_session_command(Time.get_ticks_msec())
	var mission: Dictionary = bridge.sent.back().get("body", {}) if not bridge.sent.is_empty() else {}
	check(mission.get("phantom", {}).get("start_configuration") == "road" and mission.get("departure") == [1, 2]
		and mission.get("destination") == [3, 4] and mission.get("departure_heading_deg") == 180.0,
		"Road setup reaches the mission with its route and heading intact")
	bridge.respond(422, {"detail": "Departure rejected"})
	check(results.size() == 1 and results[0].error.contains("Departure rejected") and not bridge._failed
		and bridge.last_view.run_id == "retained", "Rejected Start releases the queue without closing the simulator")

	check(bridge.start_flight(route, "vtol"), "A changed launch can be retried")
	bridge._process_session_command(Time.get_ticks_msec())
	bridge._last_snapshot_msec -= bridge.SNAPSHOT_TIMEOUT_MSEC + 1
	var last_verified_snapshot := bridge._last_snapshot_msec
	check(bridge._check_snapshot_watchdog(Time.get_ticks_msec()) and not bridge._snapshot_reconnected,
		"An admitted Start can outlast the snapshot watchdog while HTTP still bounds the wait")
	bridge._poll_views(Time.get_ticks_msec())
	check(bridge._socket == null and not bridge.accepts_controls(),
		"While Start is in flight the bridge leaves a closed stream alone and fences pilot input")
	bridge.respond(200, {"run_id": "new-flight"})
	check(bridge._check_snapshot_watchdog(Time.get_ticks_msec()) and bridge._last_snapshot_msec == last_verified_snapshot,
		"The HTTP reply grants snapshot recovery time without marking an old pose fresh")
	bridge._process_session_command(Time.get_ticks_msec())
	check(results.size() == 1, "A successful HTTP reply waits for the producing run's snapshot")
	bridge.observe({"mode": "live", "active": true, "paused": false, "authority": "manual", "pilot_epoch": 3,
		"run_id": "new-flight"})
	bridge._process_session_command(Time.get_ticks_msec())
	check(results.size() == 2 and results[1] == {"path": "/api/mission", "error": ""},
		"The matching live snapshot completes Start")

	check(bridge.pause(true), "Pause queues on the live run")
	check(not bridge.pause(true) and not bridge.end_flight(), "Pause shares the session lane with End")
	var post_count := bridge.sent.size()
	bridge.last_view.pilot_epoch += 1
	bridge._process_session_command(Time.get_ticks_msec())
	check(bridge.sent.size() == post_count and results.size() == 3 and not results[2].error.is_empty(),
		"A stale pause is rejected before HTTP")
	check(bridge.pause(true), "Pause can be retried against the current run")
	bridge._process_session_command(Time.get_ticks_msec())
	bridge.respond(200, {"paused": true})
	bridge._process_session_command(Time.get_ticks_msec())
	check(results.size() == 3 and not bridge.accepts_controls(), "Pause waits for the authoritative paused state")
	bridge.last_view.paused = true
	bridge._process_session_command(Time.get_ticks_msec())
	check(results.size() == 4 and results[3] == {"path": "/api/operator", "error": ""},
		"Paused snapshot completes Pause")

	check(bridge.end_flight(), "A parked-in-place sortie can be ended from the regular cockpit")
	bridge._process_session_command(Time.get_ticks_msec())
	bridge.respond(200, {"run_id": "new-flight"})
	bridge.last_view.active = false
	bridge.last_view.mode = "inspection"
	bridge._process_session_command(Time.get_ticks_msec())
	check(results.size() == 5 and results[4] == {"path": "/api/stop", "error": ""}
		and bridge.last_view.run_id == "new-flight", "Ending the sortie retains its producing run ID")
	var now := Time.get_ticks_msec()
	bridge._snapshot_wait_started_msec = now
	bridge._last_snapshot_msec = now - bridge.SNAPSHOT_TIMEOUT_MSEC - 1
	bridge._command_path = "/api/action"
	check(bridge._check_snapshot_watchdog(now + bridge.SNAPSHOT_TIMEOUT_MSEC / 2) and bridge._snapshot_reconnected,
		"The read lane can reconnect during the bounded recovery period")
	check(not bridge._check_snapshot_watchdog(now + bridge.SNAPSHOT_TIMEOUT_MSEC) and bridge._failed,
		"An ordinary control POST cannot suspend the snapshot deadline")
	bridge.free()
	if failures == 0:
		print("PASS Road session commands: setup, duplicate input, run fence, rejection and snapshot confirmation")
	quit(0 if failures == 0 else 1)
