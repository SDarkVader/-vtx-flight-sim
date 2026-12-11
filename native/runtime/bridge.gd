extends Node
## Owns one private VTX process and reads the authoritative cockpit snapshots.

signal ready_to_fly(world: Dictionary)
signal view_received(view: Dictionary)
signal fault(message: String)
signal session_command_finished(path: String, error: String)

const SCENARIOS_PATH := "res://runtime/scenarios.json"
const START_TIMEOUT_MSEC := 120_000
const SNAPSHOT_TIMEOUT_MSEC := 12_000
const SNAPSHOT_LIMIT_BYTES := 4 * 1024 * 1024
const STREAM_GRACE_MSEC := 750
const STREAM_RETRY_MSEC := 1500
const VIEW_READ_INTERVAL_MSEC := 250
const COMMAND_TIMEOUT_SEC := 20.0
const INPUT_INTERVAL_MSEC := 100
const CONTROL_FRESHNESS_MSEC := 2000
const FlightActions = preload("res://flight/flight_actions.gd")

var last_view: Dictionary = {}
var runtime_identity: Dictionary = {}
var session_path := ""
var scenario_key := "standard"
var scenario: Dictionary = {}

var _pid := -1
var _port := 0
var _token := ""
var _started_msec := 0
var _snapshot_wait_started_msec := 0
var _last_snapshot_msec := 0
var _last_stream_snapshot_msec := 0
var _snapshot_epoch := 0
var _last_snapshot_poll_msec := 0
var _snapshot_recovering_from_stall := false
var _next_connect_msec := 0
var _next_input_msec := 0
var _ready := false
var _closing := false
var _failed := false
var _world: Dictionary = {}
var _socket: WebSocketPeer
var _snapshot_reconnected := false
var _view_request: HTTPRequest
var _view_requested_msec := -1
var _view_request_epoch := 0
var _next_view_read_msec := 0
var _command_request: HTTPRequest
var _command_path := ""
var _pending_controls: Dictionary = {}
var _submitted_controls: Dictionary = {}
var _submitted_run: Variant = null
var _field_apply_times: Dictionary = {}
var _session_command: Dictionary = {}


func start() -> void:
	if _pid != -1:
		return
	if OS.get_name() != "Windows":
		_fail("The bundled VTX simulator currently supports Windows x64.")
		return
	if scenario.is_empty():
		_fail("The selected game scenario is unavailable in this build.")
		return
	var bundle := OS.get_environment("VTX_NATIVE_BUNDLE_ROOT")
	if bundle.is_empty():
		bundle = OS.get_executable_path().get_base_dir()
	var python := bundle.path_join("runtime/pythonw.exe")
	if not FileAccess.file_exists(python):
		python = bundle.path_join("runtime/python.exe")
	var launcher := bundle.path_join("game/launch_backend.py")
	if not FileAccess.file_exists(python) or not FileAccess.file_exists(launcher):
		_fail("The VTX simulator bundle is missing beside the game executable.")
		return
	var data_root := OS.get_environment("VTX_NATIVE_DATA_ROOT")
	if data_root.is_empty():
		data_root = ProjectSettings.globalize_path("user://sessions")
	if not data_root.is_absolute_path():
		_fail("Use an absolute data directory for the native simulator.")
		return
	var session_id := Crypto.new().generate_random_bytes(16).hex_encode()
	session_path = data_root.path_join(session_id)
	if DirAccess.make_dir_recursive_absolute(session_path) != OK:
		_fail("Cannot create a private flight data directory at " + session_path)
		return
	_command_request = _new_request()
	_command_request.request_completed.connect(_on_command)
	if not inspection_only():
		_view_request = _new_request()
		_view_request.timeout = float(SNAPSHOT_TIMEOUT_MSEC) / 1000.0
		_view_request.body_size_limit = SNAPSHOT_LIMIT_BYTES
		_view_request.request_completed.connect(_on_view_request)
	_started_msec = Time.get_ticks_msec()
	_pid = OS.create_process(python, PackedStringArray([
		"-B", launcher, "--session", session_path, "--parent-pid", str(OS.get_process_id()),
		"--scenario", scenario_key,
	]), false)
	if _pid == -1:
		_fail("Windows could not start the bundled VTX simulator.")


func select_scenario(key: String) -> void:
	scenario_key = key
	scenario = _read_json(SCENARIOS_PATH).get(key, {})


func accepts_world(world: Dictionary) -> bool:
	return not scenario.is_empty() and world.get("id") == scenario.environment \
		and world.get("version") == scenario.version \
		and world.get("displayed_world_sha256") == scenario.world_hash


func inspection_only() -> bool:
	return bool(scenario.get("inspection_only", false))


func start_flight(route: Dictionary = {}, configuration := "") -> bool:
	if not _session_available() or last_view.get("active", false):
		return false
	var departure: Array = route.get("start", scenario.get("departure", _world.get("default_departure", [])))
	var destination: Array = route.get("destination", scenario.get("destination", _world.get("default_destination", [])))
	if departure.size() != 2 or destination.size() != 2:
		fault.emit("The selected world did not provide a usable departure and destination.")
		return false
	if configuration.is_empty():
		configuration = scenario.start_configuration
	if configuration not in ["vtol", "road"]:
		return false
	_queue_session_command("/api/mission", {
		"airframe_variant": scenario.aircraft,
		"environment": scenario.environment,
		"departure": departure,
		"destination": destination,
		"departure_heading_deg": float(route.get("heading_deg", scenario.start_heading_deg)),
		"authority": "manual",
		"label": route.get("name", "Native Phantom A10-D flight" if scenario_key == "standard" else scenario.title),
		"phantom": {"start_configuration": configuration},
	})
	return true


func send_controls(patch: Dictionary) -> void:
	if not accepts_controls():
		return
	_pending_controls.merge(patch, true)


func accepts_controls() -> bool:
	return _session_available() and FlightActions.manual_flight(last_view)


func field_in_transit(field: String) -> bool:
	if _pending_controls.has(field) or _submitted_controls.has(field):
		return true
	# The HTTP reply acknowledges queuing. The held command changes on a later solver step.
	var sim_time := float(last_view.get("rendering_truth", {}).get("t_s", -1.0))
	return _field_apply_times.has(field) and sim_time <= float(_field_apply_times[field])


func pause(paused: bool) -> bool:
	if not can_manage_run() or paused == last_view.get("paused", false):
		return false
	_queue_session_command("/api/operator", {"paused": paused})
	return true


func end_flight() -> bool:
	if not can_manage_run():
		return false
	var reason := "Operator ended Cathedral Speedway run" if scenario.get("speedway_routes", false) else "Operator ended the live attempt"
	_queue_session_command("/api/stop", {"reason": reason})
	return true


func can_manage_run() -> bool:
	return _session_available() and last_view.get("active", false) and last_view.get("run_id") is String \
		and last_view.get("authority") == "manual" and last_view.get("mode") == "live"


func _session_available() -> bool:
	return not _closing and not _failed and not inspection_only() and _session_command.is_empty() \
		and has_fresh_snapshot()


func has_fresh_snapshot() -> bool:
	return _ready and Time.get_ticks_msec() - _last_snapshot_msec <= CONTROL_FRESHNESS_MSEC


func _queue_session_command(path: String, body: Dictionary) -> void:
	_session_command = {"path": path, "body": body, "fence": _session_fence(last_view),
		"queued_msec": Time.get_ticks_msec()}
	_pending_controls.clear()


func _session_fence(view: Dictionary) -> Array:
	return [view.get("run_id"), view.get("authority"), view.get("pilot_epoch"), view.get("mode"),
		view.get("active", false), view.get("paused", false)]


func _finish_session_command(error := "") -> void:
	var path: String = _session_command.path
	_session_command.clear()
	session_command_finished.emit(path, error)


func _session_request_in_flight() -> bool:
	return not _command_path.is_empty() and _command_path == _session_command.get("path")


func _check_snapshot_watchdog(now: int) -> bool:
	# Finishing a flight can write evidence, and starting one builds its
	# aircraft on the server's event loop. HTTP bounds the wait during those
	# operations. The snapshot clock still ages, keeping pilot input fenced.
	if _session_request_in_flight():
		return true
	var snapshot_age := now - maxi(_last_snapshot_msec, _snapshot_wait_started_msec)
	if snapshot_age >= SNAPSHOT_TIMEOUT_MSEC:
		_fail("The VTX simulator stopped sending cockpit snapshots.")
		return false
	if snapshot_age * 2 >= SNAPSHOT_TIMEOUT_MSEC and not _snapshot_reconnected:
		_snapshot_reconnected = true
		_close_view_stream()
		_next_connect_msec = now
	return true


func _resume_snapshot_polling(now: int) -> bool:
	var stalled := _last_snapshot_poll_msec > 0 and now - _last_snapshot_poll_msec >= SNAPSHOT_TIMEOUT_MSEC
	_last_snapshot_poll_msec = now
	if not stalled or _snapshot_recovering_from_stall or _session_request_in_flight():
		return false
	# A render stall can consume the whole deadline without a single network
	# service opportunity. Give one recovery window, leaving control data stale.
	_snapshot_recovering_from_stall = true
	_snapshot_wait_started_msec = now
	_snapshot_reconnected = false
	_snapshot_epoch += 1
	_close_view_stream()
	_next_connect_msec = now
	return true


func _process_session_command(now: int) -> void:
	if _session_command.is_empty() or not _command_path.is_empty():
		return
	if _session_command.has("acknowledged_msec"):
		var run_id: Variant = last_view.get("run_id")
		var active: bool = last_view.get("active", false)
		match _session_command.path:
			"/api/mission":
				if active and run_id == _session_command.new_run_id:
					_finish_session_command()
					return
			"/api/operator":
				if active and run_id == _session_command.fence[0] and last_view.get("paused") == _session_command.body.paused:
					_finish_session_command()
					return
			"/api/stop":
				if not active and run_id == _session_command.fence[0]:
					_finish_session_command()
					return
		if now - _session_command.acknowledged_msec >= SNAPSHOT_TIMEOUT_MSEC:
			_finish_session_command("The simulator did not confirm the command. Check the current flight state before retrying.")
		return
	if now - _session_command.queued_msec > CONTROL_FRESHNESS_MSEC \
			or now - _last_snapshot_msec > CONTROL_FRESHNESS_MSEC or _session_fence(last_view) != _session_command.fence:
		_finish_session_command("The flight state changed before the command was sent. Try again with the current flight state.")
	elif _send(_session_command.path, _session_command.body):
		_snapshot_epoch += 1
	else:
		_finish_session_command("The cockpit could not send the flight command.")


func quit() -> void:
	_closing = true
	_close_view_stream()
	_pending_controls.clear()
	if not session_path.is_empty():
		var stop := FileAccess.open(session_path.path_join("stop-server.flag"), FileAccess.WRITE)
		if stop != null:
			stop.close()


func _exit_tree() -> void:
	quit()


func _process(_delta: float) -> void:
	if _closing or _failed or _pid == -1:
		return
	var now := Time.get_ticks_msec()
	if _world.is_empty() and now - _started_msec >= START_TIMEOUT_MSEC:
		_fail("The VTX simulator did not finish starting.")
		return
	if not OS.is_process_running(_pid):
		var error_data := _read_json(session_path.path_join("error.json"))
		_fail(str(error_data.get("message", "The VTX simulator closed unexpectedly.")))
		return
	if _world.is_empty():
		if now >= _next_connect_msec:
			_readiness_check()
		return
	# A view queued during a render stall must not revive pre-stall pilot inputs.
	if now - _last_snapshot_msec > CONTROL_FRESHNESS_MSEC:
		_pending_controls.clear()
	var resumed := _resume_snapshot_polling(now)
	_poll_views(now)
	if _failed:
		return
	_poll_view_fallback(now, resumed)
	if not accepts_controls():
		_pending_controls.clear()
	if not _check_snapshot_watchdog(now):
		return
	if not _ready or not _command_path.is_empty():
		return
	if not _session_command.is_empty():
		_process_session_command(now)
		return
	if now >= _next_input_msec and not _pending_controls.is_empty():
		if accepts_controls():
			var patch := _pending_controls.duplicate()
			_submitted_controls = patch.duplicate()
			_submitted_run = last_view["run_id"]
			patch["schema"] = "phantom-fbw-1"
			patch["authority"] = "manual"
			patch["expected_run_id"] = last_view["run_id"]
			patch["reason"] = "Native Phantom manual controls"
			_next_input_msec = now + INPUT_INTERVAL_MSEC
			if not _send("/api/action", patch):
				_fail("The cockpit could not send a simulator command.")
		_pending_controls.clear()


func _readiness_check() -> void:
	var state := _read_json(session_path.path_join("ready.json"))
	if state.is_empty():
		return
	_port = int(state.get("port", 0))
	_token = str(state.get("token", ""))
	var identity: Dictionary = state.get("identity", {})
	if (
		_port < 1 or _port > 65535 or _token.length() < 32 or int(state.get("pid", -2)) != _pid
		or identity.get("variant") != scenario.aircraft or identity.get("verified") != true
		or state.get("scenario") != scenario_key or state.get("world_hash") != scenario.world_hash
	):
		_fail("The local simulator reported a mismatched identity.")
		return
	if inspection_only() and (
		identity.get("launch_available") != false or identity.get("experimental") != true
		or identity.get("simulation_only") != true or str(identity.get("config_sha256", "")).length() != 64
	):
		_fail("The supported Harpy inspection identity was not provided.")
		return
	var world := _read_json(session_path.path_join("initial-world.json"))
	if not accepts_world(world):
		_fail("The cockpit received an unexpected scenario world.")
		return
	runtime_identity = identity
	_world = world
	_snapshot_wait_started_msec = Time.get_ticks_msec()


func _poll_views(now: int) -> void:
	if _socket == null or _socket.get_ready_state() == WebSocketPeer.STATE_CLOSED:
		if _session_request_in_flight() or now < _next_connect_msec:
			return
		_next_connect_msec = now + 300
		_socket = WebSocketPeer.new()
		_socket.inbound_buffer_size = SNAPSHOT_LIMIT_BYTES
		_socket.handshake_headers = PackedStringArray(["Authorization: Bearer " + _token])
		if _socket.connect_to_url("ws://127.0.0.1:%d/ws" % _port) != OK:
			_socket = null
			return
	_socket.poll()
	if _socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	# Drop older queued frames rather than replaying stale poses after a client stall.
	var packet := PackedByteArray()
	while _socket.get_available_packet_count() > 0:
		packet = _socket.get_packet()
	if not packet.is_empty():
		_accept_snapshot(packet, now, true)


func _close_view_stream() -> void:
	if _socket != null:
		_socket.close()
		_socket = null


func _poll_view_fallback(now: int, resumed := false) -> void:
	if _view_request == null or _view_requested_msec >= 0 or now < _next_view_read_msec:
		return
	if _session_request_in_flight() or (not resumed and now - maxi(_last_stream_snapshot_msec, _snapshot_wait_started_msec) < STREAM_GRACE_MSEC):
		return
	_next_view_read_msec = now + VIEW_READ_INTERVAL_MSEC
	if _view_request.request(_url("/api/view"), _headers(), HTTPClient.METHOD_GET) == OK:
		_view_requested_msec = now
		_view_request_epoch = _snapshot_epoch


func _on_view_request(result: int, code: int, _received_headers: PackedStringArray, body: PackedByteArray) -> void:
	var sampled_msec := _view_requested_msec
	_view_requested_msec = -1
	if _closing or _failed or result != HTTPRequest.RESULT_SUCCESS or code != 200 or sampled_msec < 0:
		return
	if _view_request_epoch != _snapshot_epoch or Time.get_ticks_msec() - sampled_msec > CONTROL_FRESHNESS_MSEC:
		return
	_accept_snapshot(body, sampled_msec, false)


func _accept_snapshot(packet: PackedByteArray, sampled_msec: int, from_stream: bool) -> void:
	var value: Variant = JSON.parse_string(packet.get_string_from_utf8())
	if not value is Dictionary or not value.get("rendering_truth") is Dictionary or not value.get("environment") is Dictionary:
		_fail("The VTX simulator sent an invalid cockpit snapshot.")
		return
	var truth: Dictionary = value.rendering_truth
	if truth.get("variant") != scenario.aircraft or not accepts_world(value.environment):
		_fail("The VTX simulator changed the selected aircraft or world.")
		return
	var expected_runtime: Variant = runtime_identity.get("runtime_source_sha256")
	if expected_runtime is String and value.get("runtime_source_sha256") != expected_runtime:
		_fail("The VTX simulator changed the verified runtime.")
		return
	if inspection_only() and (
		value.get("mode") != "preview" or value.get("active") != false
		or truth.get("simulation_only") != true or truth.get("config_sha256") != runtime_identity.get("config_sha256")
	):
		_fail("The Harpy inspection received an unexpected aircraft state.")
		return
	_last_snapshot_msec = sampled_msec
	_snapshot_recovering_from_stall = false
	_snapshot_reconnected = false
	_snapshot_epoch += 1
	if from_stream:
		_last_stream_snapshot_msec = sampled_msec
	elif _socket != null:
		# A pre-existing stream can carry frames sampled before this HTTP reply.
		_close_view_stream()
		_next_connect_msec = Time.get_ticks_msec() + STREAM_RETRY_MSEC
	if value.get("run_id") != last_view.get("run_id") or value.get("authority") != last_view.get("authority"):
		_pending_controls.clear()
		_submitted_controls.clear()
		_submitted_run = null
		_field_apply_times.clear()
	last_view = value
	if not _ready:
		_ready = true
		# Acquire a measured pose before constructing the heavy scene. Start a
		# clean stream afterward, when the main thread can poll it again.
		_close_view_stream()
		ready_to_fly.emit(_world)
		_snapshot_wait_started_msec = Time.get_ticks_msec()
		_last_snapshot_poll_msec = _snapshot_wait_started_msec
		_next_connect_msec = _snapshot_wait_started_msec
	view_received.emit(last_view)


func _send(path: String, value: Dictionary) -> bool:
	if not _command_path.is_empty():
		return false
	_command_path = path
	_command_request.timeout = float(START_TIMEOUT_MSEC) / 1000.0 if path == "/api/mission" else COMMAND_TIMEOUT_SEC
	if _command_request.request(_url(path), _headers(), HTTPClient.METHOD_POST, JSON.stringify(value)) != OK:
		_command_path = ""
		return false
	return true


func _on_command(result: int, code: int, _headers_received: PackedStringArray, body: PackedByteArray) -> void:
	var path := _command_path
	_command_path = ""
	if _closing or _failed:
		return
	var value: Variant = JSON.parse_string(body.get_string_from_utf8())
	var succeeded := result == HTTPRequest.RESULT_SUCCESS and code >= 200 and code < 300
	if path == _session_command.get("path"):
		_snapshot_wait_started_msec = Time.get_ticks_msec()
		_snapshot_reconnected = false
		if not succeeded:
			if result == HTTPRequest.RESULT_TIMEOUT:
				_finish_session_command("Flight command timed out. Check the current flight state before retrying.")
				return
			var detail := str(value.get("detail", "")) if value is Dictionary else ""
			_finish_session_command("Flight command failed (HTTP %d). %s" % [code, detail])
			return
		if path == "/api/mission":
			if not value is Dictionary or not value.get("run_id") is String:
				_finish_session_command("The simulator returned no run ID for the new flight.")
				return
			_session_command["new_run_id"] = value.run_id
		_session_command["acknowledged_msec"] = _snapshot_wait_started_msec
		return
	if path == "/api/action":
		if result == HTTPRequest.RESULT_SUCCESS and code == 200 and value is Dictionary \
				and value.get("accepted") and value.has("apply_t_s") and _submitted_run == last_view.get("run_id"):
			for field in _submitted_controls:
				_field_apply_times[field] = value["apply_t_s"]
		_submitted_controls.clear()
	if succeeded:
		return
	# A sortie or authority change can reject an action already in flight.
	if path == "/api/action" and code == 409:
		_pending_controls.clear()
		return
	var detail := ""
	if value is Dictionary:
		detail = str(value.get("detail", ""))
	_fail("Simulator command %s failed (HTTP %d). %s" % [path, code, detail])


func _new_request() -> HTTPRequest:
	var request := HTTPRequest.new()
	request.timeout = COMMAND_TIMEOUT_SEC
	request.use_threads = true
	request.max_redirects = 0
	request.body_size_limit = 2 * 1024 * 1024
	add_child(request)
	return request


func _headers() -> PackedStringArray:
	return PackedStringArray(["Authorization: Bearer " + _token, "Content-Type: application/json"])


func _url(path: String) -> String:
	return "http://127.0.0.1:%d%s" % [_port, path]


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return value if value is Dictionary else {}


func _fail(message: String) -> void:
	if _failed:
		return
	_failed = true
	quit()
	if not session_path.is_empty():
		message += "\nSimulator log " + session_path.path_join("backend.log")
	fault.emit(message)
