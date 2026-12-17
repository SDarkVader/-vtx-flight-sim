extends Node
## Owns one private VTX process and reads the authoritative cockpit snapshots.

signal ready_to_fly(world: Dictionary)
signal view_received(view: Dictionary)
signal fault(message: String)
signal session_command_finished(path: String, error: String)
signal vehicle_parking_confirmed(run_id: String)

const MERIDIAN_VEHICLES := ["habilis", "nevaldi-nv001"]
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
var _developer_token := ""
var _runtime_pin := ""
const FlightActions = preload("res://flight/flight_actions.gd")
const VehicleTransport = preload("res://runtime/vehicle_transport.gd")

var last_view: Dictionary = {}
var runtime_identity: Dictionary = {}
var session_path := ""
var scenario_key := "standard"
var scenario: Dictionary = {}
var diagnostic_preview := false
var requires_recovery := false
var startup_status := ""

var _pid := -1
var _port := 0
var _token := ""
var _started_msec := 0
var _snapshot_wait_started_msec := 0
var _last_snapshot_msec := 0
var _last_stream_snapshot_msec := 0
var _snapshot_epoch := 0
var _placement_epoch := -1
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
var _pilot_request: HTTPRequest
var _pilot_run := ""
var _pilot_started_msec := -1
var _pilot_requested_msec := -1
var _pilot_sampled_msec := -1
var _pilot_assigned := false
var _command_path := ""
var _pending_controls: Dictionary = {}
var _submitted_controls: Dictionary = {}
var _submitted_run: Variant = null
var _axis_client := HTTPClient.new()
var _axis_payload := ""
var _axis_reply := PackedByteArray()
var _axis_sent := false
var _axis_fence: Array = []
var _axis_started := 0
var _axis_last_use := 0
var _axis_attempt := 0
var _field_apply_times: Dictionary = {}
var _acknowledged_controls: Dictionary = {}
var _session_command: Dictionary = {}
var _vehicles: VehicleTransport
var _vehicle_operation: Callable
var _vehicle_operation_path := ""
var _vehicle_pilot_fence: Array = []
var _stock_variant := ""
var _stock_unselected := false
var _r6_held: Dictionary = {}
var _r6_last_command_msec := 0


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
	_runtime_pin = _read_json(bundle.path_join("BUILD_MANIFEST.json")).get("physics_source_sha256", "")
	if not _hex_identity(_runtime_pin,64):
		_fail("Missing verified runtime identity.")
		return
	var python := bundle.path_join("runtime/pythonw.exe")
	if not FileAccess.file_exists(python):
		python = bundle.path_join("runtime/python.exe")
	var launcher := bundle.path_join("game/launch_backend.py")
	if not FileAccess.file_exists(python) or not FileAccess.file_exists(launcher):
		_fail("The VTX simulator bundle is missing beside the game executable.")
		return
	if scenario_key == "meridian" and not diagnostic_preview:
		# The data directory may differ, but only the per-run choice enables recording.
		OS.set_environment("VTX_PLAYER_SAVE", "position")
		OS.set_environment("VTX_RECORDING_PROFILE", "compact")
	var data_root := OS.get_environment("VTX_NATIVE_DATA_ROOT")
	if data_root.is_empty():
		data_root = ProjectSettings.globalize_path("user://sessions")
		if OS.get_environment("VTX_RECORDING_PROFILE") in ["player", "compact"]:
			data_root = ProjectSettings.globalize_path("user://player-sessions")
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
	var arguments := PackedStringArray([
		"-B", launcher, "--session", session_path, "--parent-pid", str(OS.get_process_id()),
		"--scenario", scenario_key,
	])
	if diagnostic_preview:
		arguments.append("--diagnostic-preview")
	if scenario_key == "meridian" and not diagnostic_preview:
		_token = Crypto.new().generate_random_bytes(32).hex_encode()
		_developer_token = Crypto.new().generate_random_bytes(32).hex_encode()
		OS.set_environment("VTX_R10_COCKPIT", _token)
		OS.set_environment("VTX_R10_DEVELOPER", _developer_token)
	_pid = OS.create_process(python, arguments, false)
	OS.unset_environment("VTX_R10_COCKPIT")
	OS.unset_environment("VTX_R10_DEVELOPER")
	if _pid == -1:
		_fail("Windows could not start the bundled VTX simulator.")
	elif scenario_key == "meridian" and not diagnostic_preview:
		add_child(preload("res://runtime/ovb_operator.gd").new())


func select_scenario(key: String) -> void:
	scenario_key = key
	scenario = _read_json(SCENARIOS_PATH).get(key, {})


func accepts_world(world: Dictionary) -> bool:
	return not scenario.is_empty() and world.get("id") == scenario.environment \
		and world.get("version") == scenario.version \
		and world.get("displayed_world_sha256") == scenario.world_hash \
		and (not supports_vehicle_selection() or (world.get("key", world.get("environment")) == scenario.environment \
			and world.get("seed") == 41031))


func inspection_only() -> bool:
	return bool(scenario.get("inspection_only", false))


func supports_vehicle_selection() -> bool:
	return bool(scenario.get("multi_vehicle", false)) and not inspection_only()


func vehicle_family() -> String:
	if _vehicles != null and not _vehicles.family.is_empty():
		return _vehicles.family
	if _stock_unselected:
		return "unselected"
	return "harpy" if inspection_only() else ("r6" if _stock_variant == "r6" else "phantom")


func can_place_vehicle(family: String) -> bool:
	return has_fresh_snapshot() and _parked_selection_matches(family)


func placement_in_progress(family: String) -> bool:
	# A rebuild pauses streaming and may take longer than the control window.
	# Accept only its matching inspection result, never an intervening session.
	return _placement_epoch == _snapshot_epoch and _ready and not _closing and not _failed \
		and _parked_selection_matches(family)


func _ended_aircraft(family: String) -> bool:
	return family in ["phantom", "r6"] and last_view.get("run_id") is String and last_view.get("paused") == true and last_view.get("end_summary") is Dictionary and last_view.end_summary.get("run_id") == last_view.get("run_id")


func _parked_selection_matches(family: String) -> bool:
	if not supports_vehicle_selection() or vehicle_family() != family or last_view.get("vehicle_family") != family \
			or last_view.get("mode") != "inspection" or last_view.get("active") != false \
			or not last_view.has("run_id") or ((last_view.run_id != null or last_view.get("paused") != false) and not _ended_aircraft(family)) \
			or requires_recovery or startup_status == "busy":
		return false
	if family in ["harpie", "ricochet"] or family in MERIDIAN_VEHICLES:
		return _vehicles != null and _vehicles.can_place(family)
	return family in ["phantom", "r6"] and last_view.get("inspection_selection_known") == true


func _dispatch_placement(family: String, options: Dictionary) -> void:
	if not can_place_vehicle(family):
		_on_vehicle_finished("vehicle/place", "The vehicle changed before placement.")
		return
	_placement_epoch = _snapshot_epoch
	_vehicles.place(family, options, placement_in_progress.bind(family))


func select_vehicle(family: String, boat_id := "", profile := "", weather := "calm", preview := {}, placement_only := false) -> bool:
	if not supports_vehicle_selection() or _vehicles == null or not _session_available():
		return false
	if family in MERIDIAN_VEHICLES:
		if scenario_key != "meridian" or diagnostic_preview:
			return false
	elif family not in ["phantom", "r6", "ricochet", "harpie"]:
		return false
	if not placement_only and family == "ricochet" and (boat_id not in VehicleTransport.BOATS or profile not in VehicleTransport.PROFILES):
		return false
	if family == "harpie" and weather not in VehicleTransport.WEATHER:
		return false
	var options := {"airframe_variant": "r6" if family == "r6" else scenario.aircraft,
		"environment": scenario.environment, "start_configuration": preview.get("start_configuration", scenario.start_configuration)}
	if preview.has("start"):
		options.departure = preview.start
	if preview.has("heading_deg"):
		options.departure_heading_deg = preview.heading_deg
	if family in ["phantom", "r6"] and preview.get("ignore_scenery_collisions") is bool:
		options.ignore_scenery_collisions = preview.ignore_scenery_collisions
	if family in ["phantom", "r6"] and preview.get("position_sha256") is String:
		options.position_sha256 = preview.position_sha256
	var free_pick := scenario_key == "meridian" and not preview.has("position_sha256") and options.has("departure")
	if free_pick and not placement_only and family in ["phantom","r6","habilis","nevaldi-nv001"]:
		_tag_placement(options, preview)
	if placement_only:
		# A map edit must never become a switch, a save or a launch.
		if not can_place_vehicle(family) or not options.has("departure") or not options.has("departure_heading_deg"):
			return false
		if family in ["harpie", "ricochet"] or family in MERIDIAN_VEHICLES:
			options = {"departure": options.departure, "departure_heading_deg": options.departure_heading_deg}
			if family == "harpie":
				options.weather = weather
		if free_pick:
			_tag_placement(options, preview)
		_queue_vehicle(_dispatch_placement.bind(family, options), "vehicle/place")
		return true
	if last_view.get("active") and vehicle_family() in ["phantom", "r6"]:
		if not last_view.get("run_id") is String:
			return false
		if family == vehicle_family():
			return false
		options.save_run_id = last_view.run_id
	_queue_vehicle(_vehicles.select.bind(family, options, boat_id, profile, weather), "vehicle/select")
	return true


func _tag_placement(body: Dictionary, draft: Dictionary) -> void:
	body.placement_id = Crypto.new().generate_random_bytes(16).hex_encode()
	body.placement_world = scenario.environment
	for key in ["surface_z_m","height_offset_m"]:
		if draft.has(key):
			body[key] = draft[key]


func start_flight(route: Dictionary = {}, configuration := "") -> bool:
	return _launch_flight(route, configuration, false)


func retry_position(route: Dictionary) -> bool:
	return _launch_flight(route, "", true)


func _launch_flight(route: Dictionary, configuration: String, from_position: bool) -> bool:
	if not _session_available() or last_view.get("active", false) or vehicle_family() == "unselected":
		return false
	if from_position:
		var point: Variant = last_view.get("last_position")
		if vehicle_family() not in ["phantom", "r6"] or not point is Dictionary \
				or point.get("variant") != _stock_variant or not _hex_identity(point.get("position_sha256"), 64):
			return false
		route = route.duplicate()
		route.start = point.xy_m
		route.heading_deg = point.heading_deg
		route.position_sha256 = point.position_sha256
		route.name = "Retry from last safe position"
		configuration = point.configuration
		if not route.has("destination") and last_view.get("mission") is Dictionary:
			route.destination = last_view.mission.destination
	if vehicle_family() in ["harpie", "ricochet"] or vehicle_family() in MERIDIAN_VEHICLES:
		var weather: String = route.get("weather", last_view.get("harpie", {}).get("weather", "calm"))
		var authority: String = route.get("authority", "manual")
		if weather not in VehicleTransport.WEATHER or authority not in ["manual", "colin"]:
			return false
		_queue_vehicle(_vehicles.start.bind(weather, authority, route.get("engineering_recording", false)), "/api/mission")
		return true
	var departure: Array = route.get("start", scenario.get("departure", _world.get("default_departure", [])))
	var destination: Array = route.get("destination", scenario.get("destination", _world.get("default_destination", [])))
	if departure.size() != 2 or destination.size() != 2:
		fault.emit("The selected world did not provide a usable departure and destination.")
		return false
	if configuration.is_empty():
		configuration = scenario.start_configuration
	if configuration not in ["vtol", "road"]:
		return false
	var family := vehicle_family()
	var body := {
		"airframe_variant": _stock_variant if not _stock_variant.is_empty() else scenario.aircraft,
		"environment": scenario.environment,
		"departure": departure,
		"destination": destination,
		"authority": "manual",
		"label": route.get("name", "Native Phantom A10-D flight" if scenario_key == "standard" else scenario.title),
	}
	for field: String in ["authority", "time_scale", "ignore_scenery_collisions", "landing_precision_m", "engineering_recording"]:
		if route.has(field):
			body[field] = route[field]
	if body.authority not in ["manual", "colin"]:
		return false
	if family == "r6":
		if route.has("heading_deg"):
			body.departure_heading_deg = float(route.heading_deg)
		for field: String in ["stability_assist", "reference_rpm", "gear_variant", "fuel_kg", "engine_power_limit_kw",
				"atmosphere_model", "wind_world_mps"]:
			if route.has(field):
				body[field] = route[field]
	else:
		body.departure_heading_deg = float(route.get("heading_deg", scenario.start_heading_deg))
		body.phantom = {"start_configuration": configuration}
	if route.get("position_sha256") is String:
		body.position_sha256 = route.position_sha256
	if scenario_key == "meridian" and not from_position and not body.has("position_sha256"):
		_tag_placement(body, route)
	_queue_session_command("/api/retry" if from_position else "/api/mission", body)
	if last_view.get("position_enabled") == true:
		_session_command.expected_recording = "engineering" if body.get("engineering_recording") else "position"
	if body.has("position_sha256"):
		_session_command.expected_position = {"xy_m": departure, "heading_deg": body.departure_heading_deg}
		if family == "phantom":
			_session_command.expected_position.configuration = configuration
	return true


func send_controls(patch: Dictionary) -> void:
	if not accepts_controls():
		return
	if vehicle_family() in ["harpie", "ricochet"] or vehicle_family() in MERIDIAN_VEHICLES:
		_vehicles.send_controls(patch)
		return
	if vehicle_family() == "r6":
		for field in patch:
			if _r6_held.has(field):
				_r6_held[field] = patch[field]
				_pending_controls[field] = patch[field]
		return
	FlightActions.queue_phantom_controls(_pending_controls, patch)


func held_controls() -> Dictionary:
	match vehicle_family():
		"harpie", "ricochet", "habilis", "nevaldi-nv001":
			return _vehicles.held.duplicate(true)
		"r6":
			return _r6_held.duplicate(true)
	var held: Dictionary = last_view.get("rendering_truth", {}).get("command", {}).duplicate(true)
	var sim_time := float(last_view.get("rendering_truth", {}).get("t_s", -1.0))
	for field: String in _acknowledged_controls:
		if sim_time <= float(_field_apply_times[field]):
			held[field] = _acknowledged_controls[field]
	held.merge(_submitted_controls, true)
	held.merge(_pending_controls, true)
	return held


func accepts_controls() -> bool:
	if not _session_available():
		return false
	if vehicle_family() in ["r6", "harpie", "ricochet"] or vehicle_family() in MERIDIAN_VEHICLES:
		return can_manage_run() and last_view.get("authority") == "manual" and last_view.get("paused") == false
	return FlightActions.manual_flight(last_view)


func field_in_transit(field: String) -> bool:
	if _pending_controls.has(field) or _submitted_controls.has(field):
		return true
	# The HTTP reply acknowledges queuing. The held command changes on a later solver step.
	var sim_time := float(last_view.get("rendering_truth", {}).get("t_s", -1.0))
	return _field_apply_times.has(field) and sim_time <= float(_field_apply_times[field])


func pause(paused: bool) -> bool:
	if not can_manage_run() or paused == last_view.get("paused", false):
		return false
	if vehicle_family() in ["harpie","ricochet"] or vehicle_family() in MERIDIAN_VEHICLES:
		_queue_vehicle(_vehicles.pause.bind(paused, last_view.run_id, last_view.authority), "/api/operator")
		return true
	_queue_session_command("/api/operator", {"paused": paused, "run_id": last_view.run_id})
	return true


func end_flight() -> bool:
	if not can_manage_run():
		return false
	if vehicle_family() in ["harpie", "ricochet"] or vehicle_family() in MERIDIAN_VEHICLES:
		_queue_vehicle(_vehicles.end, "/api/stop")
		return true
	var reason := "Operator ended Cathedral Speedway run" if scenario.get("speedway_routes", false) else "Operator ended the live attempt"
	_queue_session_command("/api/stop", {"reason": reason, "run_id": last_view.run_id})
	if last_view.get("recording_mode") == "position":
		_session_command.position_stop = true
	return true


func restart_position() -> bool:
	if not can_manage_run() or vehicle_family() not in ["phantom", "r6"] or last_view.get("recording_mode") != "position":
		return false
	_queue_session_command("/api/restart-flight", {"run_id": last_view.run_id, "authority": last_view.authority,
		"pilot_epoch": int(last_view.pilot_epoch)})
	_session_command.expected_recording = "position"
	return true


func request_iris(door: String, open: bool) -> bool:
	if vehicle_family() in MERIDIAN_VEHICLES:
		return false
	if not _session_available() or door not in ["west", "east"]:
		return false
	var operations: Dictionary = _world.get("vaderland", {}).get("operations", {})
	var doors: Array = operations.get("annex", {}).get("doors", [])
	if not doors.any(func(entry: Dictionary) -> bool: return entry.get("id") == door):
		return false
	var body := {"environment": scenario.environment, "door": door, "open": open}
	if vehicle_family() in ["harpie", "ricochet"]:
		_queue_vehicle(_vehicles.request_iris.bind(body), "/api/scenery/iris")
	else:
		_queue_session_command("/api/scenery/iris", body)
	return true


func can_restore_saved_flight(record: Dictionary) -> bool:
	var allowed: Array = [scenario.get("aircraft", "")]
	if supports_vehicle_selection():
		allowed.append("r6")
	return _session_available() and not last_view.get("active", false) \
		and vehicle_family() in ["phantom", "r6", "unselected"] and record.get("available") == true \
		and record.get("run_id") is String and record.get("variant") in allowed \
		and record.get("environment") == scenario.get("environment") \
		and not saved_restore_path(record).is_empty()


func saved_restore_path(record: Dictionary) -> String:
	var source: Variant = record.get("source", "current")
	if source == "current":
		return "/api/restore-flight"
	if source is String and source.length() == 32 and source.is_valid_hex_number() and record.get("run_id") is String:
		return "/api/native/flight-records/%s/%s/restore" % [source, record.run_id.uri_encode()]
	return ""


func restore_saved_flight(record: Dictionary) -> bool:
	if not can_restore_saved_flight(record):
		return false
	var path := saved_restore_path(record)
	var local := path == "/api/restore-flight"
	_queue_session_command(path, {"run_id": record.run_id} if local else {})
	_session_command.restore_run_id = record.run_id
	_session_command.restore_variant = record.variant
	_session_command.restore_source = record.get("source", "current")
	_session_command.restore_time = record.get("t_s")
	_snapshot_epoch += 1
	_close_view_stream()
	return true


func can_change_pilot() -> bool:
	if not can_manage_run() or not last_view.get("run_id") is String or last_view.run_id.is_empty():
		return false
	if vehicle_family() in ["harpie", "ricochet"] or vehicle_family() in MERIDIAN_VEHICLES:
		return _vehicles.can_change_pilot(last_view.run_id, last_view.authority)
	return vehicle_family() in ["phantom", "r6"]


func change_pilot(authority: String) -> bool:
	if not can_change_pilot() or authority not in ["manual", "colin"] or authority == last_view.authority:
		return false
	if vehicle_family() in ["harpie", "ricochet"] or vehicle_family() in MERIDIAN_VEHICLES:
		_queue_vehicle(_vehicles.change_pilot.bind(last_view.run_id, authority), "/api/operator")
		return true
	_queue_session_command("/api/operator", {"run_id": last_view.run_id, "authority": authority, "paused": true})
	return true


func request_checkpoint_recovery(client: HTTPRequest) -> Error:
	if not _ready or _closing or _failed or not supports_vehicle_selection():
		return ERR_UNAVAILABLE
	return client.request(_url("/api/native/checkpoint-recovery"), _headers(), HTTPClient.METHOD_GET)


func resolve_checkpoint_recovery(action: String, offer: Dictionary) -> bool:
	if not _session_available(true) or last_view.get("active", false) or not supports_vehicle_selection():
		return false
	var endpoints := {"fresh": "checkpoint-start-fresh", "resume": "resume-checkpoint", "fork": "fork-checkpoint"}
	var flags := {"fresh": "fresh_start_available", "resume": "restore_available", "fork": "fork_available"}
	var source: Variant = offer.get("source")
	if not endpoints.has(action) or offer.get("available") != true or offer.get(flags[action]) != true \
			or not (source == "current" or _hex_identity(source, 32)) or not _hex_identity(offer.get("recovery_token"), 64):
		return false
	var payload := {"source": source, "recovery_token": offer.recovery_token}
	var variant := "r6"
	if action != "fresh":
		variant = str(offer.get("variant", ""))
		if not offer.get("run_id") is String or offer.run_id.is_empty() \
				or not _hex_identity(offer.get("checkpoint_sha256"), 64) or variant not in ["r6", scenario.aircraft]:
			return false
		payload.run_id = offer.run_id
		payload.checkpoint_sha256 = offer.checkpoint_sha256
	_queue_session_command("/api/native/" + endpoints[action], payload)
	_session_command.recovery_action = action
	_session_command.restore_source = source
	_session_command.restore_time = offer.get("checkpoint_time_s")
	_session_command.claim_id = offer.get("run_id", "recovery-" + str(offer.recovery_token))
	_session_command.restore_variant = variant
	_snapshot_epoch += 1
	_close_view_stream()
	return true


static func _hex_identity(value: Variant, length: int) -> bool:
	return value is String and value.length() == length and value.is_valid_hex_number()


func can_manage_run() -> bool:
	var authority: Variant = last_view.get("authority")
	return _session_available() and last_view.get("active", false) \
		and (last_view.get("run_id") is String or vehicle_family() == "ricochet") \
		and authority in ["manual", "colin"] and last_view.get("mode") == "live"


func _session_available(allow_recovery := false) -> bool:
	return not _closing and not _failed and not inspection_only() and _session_command.is_empty() \
		and not _vehicle_operation.is_valid() and (_vehicles == null or not _vehicles.operating) and has_fresh_snapshot() \
		and (allow_recovery or (not requires_recovery and startup_status != "busy"))


func _queue_vehicle(operation: Callable, path: String) -> void:
	_vehicle_operation = operation
	_vehicle_operation_path = path
	_vehicle_pilot_fence = _session_fence(last_view) if path in ["/api/operator", "/api/stop"] else []
	_pending_controls.clear()


func has_fresh_snapshot() -> bool:
	return _ready and not _failed and not _closing and Time.get_ticks_msec() - _last_snapshot_msec <= CONTROL_FRESHNESS_MSEC


func _queue_session_command(path: String, body: Dictionary) -> void:
	_session_command = {"path": path, "body": body, "fence": _session_fence(last_view),
		"queued_msec": Time.get_ticks_msec()}
	_pending_controls.clear()


func _session_fence(view: Dictionary) -> Array:
	return [view.get("run_id"), view.get("authority"), view.get("pilot_epoch"), view.get("mode"),
		view.get("active", false), view.get("paused", false), view.get("authority_revision")]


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
	if _session_command.has("reconcile_started"):
		if _session_command.has("position_stop"):
			if now - int(_session_command.reconcile_started) >= int(VehicleTransport.SAVE_TIMEOUT_SEC * 1000):
				_finish_session_command("The simulator did not confirm the saved position. Check the flight before closing.")
			return true
		if now - int(_session_command.reconcile_started) >= START_TIMEOUT_MSEC:
			_fail("The recovery response was lost and the simulator could not confirm the outcome. Reopen the game to inspect the retained records.")
			return false
		return true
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


func _confirm_started_flight() -> String:
	if not VehicleTransport._receipt_matches(last_view, _session_command.body):
		return "The simulator did not confirm the requested departure."
	if last_view.get("authority") != _session_command.body.authority:
		return "The active pilot differs from the one requested."
	if _session_command.has("expected_recording") and last_view.get("recording_mode") != _session_command.expected_recording:
		return "The simulator did not confirm the selected recording mode."
	if _session_command.has("expected_position"):
		var point: Dictionary = _session_command.expected_position
		var mission: Variant = last_view.get("mission")
		if not mission is Dictionary or mission.get("departure") != point.get("xy_m") \
				or last_view.get("departure_heading_deg") != point.get("heading_deg"):
			return "The simulator did not confirm the saved departure and heading."
		if _stock_variant != "r6" and point.has("configuration") and last_view.get("start_configuration") != point.configuration:
			return "The simulator did not confirm the saved start configuration."
	return ""


func _confirm_position_stop(view: Dictionary) -> String:
	var summary: Variant = view.get("end_summary")
	var saved: Variant = view.get("last_position")
	if summary is Dictionary and summary.get("position_skipped") == true and summary.get("position") == null \
			and view.get("active") == false and view.get("mode") == "inspection" and view.get("paused") == true \
			and summary.get("run_id") == _session_command.body.run_id and view.get("run_id") == summary.run_id:
		return ""
	if view.get("active") != false or view.get("paused") != true or view.get("mode") != "inspection" \
			or view.get("run_id") != _session_command.body.run_id or not summary is Dictionary \
			or summary.get("run_id") != view.run_id or summary.get("recording_profile") != "position" \
			or not summary.get("position") is Dictionary or not saved is Dictionary \
			or not _hex_identity(saved.get("position_sha256"), 64):
		return "The simulator did not confirm this flight’s saved position."
	var point: Dictionary = saved.duplicate()
	point.erase("position_sha256")
	if point != summary.position or point.get("variant") != _stock_variant or point.get("schema") != "meridian-position-v1" \
			or point.get("world") != scenario.environment or point.get("world_sha256") != scenario.world_hash \
			or not view.get("environment") is Dictionary or not view.environment.has("seed") \
			or point.get("seed") != view.environment.seed or point.get("configuration") not in ([""] if _stock_variant == "r6" else ["road", "vtol"]) \
			or not point.get("xy_m") is Array or point.xy_m.size() != 2 or not point.has("heading_deg"):
		return "The last saved position differs from the flight that just ended."
	for v in [point.xy_m[0], point.xy_m[1], point.heading_deg]:
		if typeof(v) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(v)):
			return "Invalid saved coordinates or bearing."
	if point.heading_deg < 0 or point.heading_deg >= 360:
		return "The last saved position differs from the flight that just ended."
	return ""


func _command_timeout(path: String) -> float:
	if (path == "/api/stop" and _session_command.has("position_stop")) or path == "/api/restart-flight":
		return VehicleTransport.SAVE_TIMEOUT_SEC
	if path in ["/api/mission", "/api/retry"] or _session_command.has("restore_variant"):
		return float(START_TIMEOUT_MSEC) / 1000.0
	return COMMAND_TIMEOUT_SEC


func _process_session_command(now: int) -> void:
	if _session_command.is_empty() or not _command_path.is_empty() or _session_command.has("reconcile_started"):
		return
	if _session_command.has("acknowledged_msec"):
		var run_id: Variant = last_view.get("run_id")
		var active: bool = last_view.get("active", false)
		if _session_command.has("restore_run_id") and active and run_id == _session_command.restore_run_id \
				and last_view.get("paused") == true:
			if _session_command.has("recovery_action"):
				requires_recovery = false
			_finish_session_command()
			return
		match _session_command.path:
			"/api/mission", "/api/retry", "/api/restart-flight":
				if active and run_id == _session_command.new_run_id:
					_finish_session_command(_confirm_started_flight())
					return
			"/api/operator":
				if active and run_id == _session_command.fence[0] \
						and last_view.get("paused") == _session_command.body.get("paused", _session_command.fence[5]) \
						and last_view.get("authority") == _session_command.body.get("authority", _session_command.fence[1]):
					_finish_session_command()
					return
			"/api/stop":
				if last_view.get("active") == false and run_id == _session_command.fence[0]:
					_finish_session_command(_confirm_position_stop(last_view) if _session_command.has("position_stop") else "")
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
	_axis_client.close()
	_close_view_stream()
	if _pilot_request != null:
		_pilot_request.cancel_request()
	if _vehicles != null:
		_vehicles.close()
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
	if _vehicles != null:
		_poll_pilot(now)
		if _vehicle_operation.is_valid():
			if not _vehicles.busy and _command_path.is_empty():
				var operation := _vehicle_operation
				_vehicle_operation = Callable()
				if has_fresh_snapshot() and (_vehicle_pilot_fence.is_empty() or _session_fence(last_view) == _vehicle_pilot_fence):
					_snapshot_epoch += 1
					_close_view_stream()
					operation.call()
				else:
					session_command_finished.emit(_vehicle_operation_path, "The cockpit view changed before the request was sent.")
			return
		if _vehicles.operating:
			return
		if not _vehicles.family.is_empty():
			_vehicles.poll(now, accepts_controls())
			return
	# A view queued during a render stall must not revive pre-stall pilot inputs.
	if now - _last_snapshot_msec > CONTROL_FRESHNESS_MSEC:
		_pending_controls.clear()
		_r6_held.clear()
		_r6_last_command_msec = 0
	var resumed := _resume_snapshot_polling(now)
	_poll_views(now)
	if _failed:
		return
	_poll_view_fallback(now, resumed)
	if not accepts_controls():
		_pending_controls.clear()
	if not _check_snapshot_watchdog(now):
		return
	if not _axis_payload.is_empty():
		_poll_axes(now)
		return
	if not _ready or not _command_path.is_empty():
		return
	if not _session_command.is_empty():
		_process_session_command(now)
		return
	var refresh_r6 := vehicle_family() == "r6" and _r6_last_command_msec > 0 and now - _r6_last_command_msec >= 250
	if now >= _next_input_msec and (not _pending_controls.is_empty() or refresh_r6):
		if accepts_controls():
			var patch := _pending_controls.duplicate()
			_submitted_controls = patch.duplicate()
			_submitted_run = last_view["run_id"]
			if vehicle_family() == "r6":
				patch = _r6_held.duplicate(true)
				patch["observation_id"] = last_view.get("observation", {}).get("observation_id")
				patch["reason"] = "Native Argon R6 manual controls"
				_r6_last_command_msec = now
			else:
				patch["schema"] = "phantom-fbw-1"
				patch["reason"] = "Native Phantom manual controls"
			patch["authority"] = "manual"
			patch["expected_run_id"] = last_view["run_id"]
			_next_input_msec = now + INPUT_INTERVAL_MSEC
			if not _send("/api/action", patch):
				_fail("The cockpit could not send a simulator command.")
		_pending_controls.clear()


func pilot_assignment() -> String:
	if not last_view.get("active", false) or last_view.get("authority") != "colin":
		return ""
	# The regular airframe snapshot already carries the current pilot owner.
	if last_view.has("pilot_owner"):
		if last_view.pilot_owner == "r6-deterministic-hold":
			var fallback: Variant = last_view.get("fallback")
			return "Fallback hold" if fallback is Dictionary and fallback.get("state") == "active" else "Hold unavailable"
		return "Pilot assigned" if last_view.pilot_owner else "Awaiting pilot"
	if _pilot_run != last_view.get("run_id") or (_pilot_sampled_msec == -1 \
			and Time.get_ticks_msec() - _pilot_started_msec <= CONTROL_FRESHNESS_MSEC):
		return "Checking pilot"
	if Time.get_ticks_msec() - _pilot_sampled_msec > CONTROL_FRESHNESS_MSEC:
		return "Pilot status delayed"
	return "Pilot assigned" if _pilot_assigned else "Awaiting pilot"


func _poll_pilot(now: int) -> void:
	# A slow status read must never hold up manual controls or takeover.
	var run := ""
	if last_view.get("active") == true and last_view.get("authority") == "colin" \
			and not last_view.has("pilot_owner") and last_view.get("run_id") is String:
		run = last_view.run_id
	if _pilot_run != run:
		_pilot_run = run
		_pilot_started_msec = now
		_pilot_sampled_msec = -1
		_pilot_requested_msec = -1
		if _pilot_request != null:
			_pilot_request.cancel_request()
	if run.is_empty() or not has_fresh_snapshot() or (_pilot_requested_msec >= 0 and now - _pilot_requested_msec < 500):
		return
	if _pilot_request == null:
		_pilot_request = _new_request()
		_pilot_request.timeout = 1.5
		_pilot_request.request_completed.connect(_on_pilot_status)
	if _pilot_request.get_http_client_status() == HTTPClient.STATUS_DISCONNECTED:
		_pilot_requested_msec = now
		_pilot_request.request(_url("/api/pilot/status"), _headers(), HTTPClient.METHOD_GET)


func _on_pilot_status(result: int, code: int, _headers_received: PackedStringArray, body: PackedByteArray) -> void:
	if _closing or _failed or result != HTTPRequest.RESULT_SUCCESS or code != 200 or _pilot_run.is_empty():
		return
	var info: Variant = JSON.parse_string(body.get_string_from_utf8())
	if info is Dictionary and info.get("run_id") == _pilot_run and _pilot_run == last_view.get("run_id") \
			and info.get("vehicle_family") == vehicle_family() and info.get("active") == true \
			and info.get("authority") == "colin" and last_view.get("authority") == "colin" and info.has("pilot_owner"):
		_pilot_sampled_msec = _pilot_requested_msec
		_pilot_assigned = info.pilot_owner is String and not info.pilot_owner.is_empty()


func _readiness_check() -> void:
	var state := _read_json(session_path.path_join("ready.json"))
	if state.is_empty():
		return
	_port = int(state.get("port", 0))
	if _developer_token.is_empty():
		_token = str(state.get("token", ""))
	elif state.get("pilot_scoped") != true or state.get("token") == _token:
		_fail("Expected independent pilot access.")
		return
	var identity: Dictionary = state.get("identity", {})
	var unselected: bool = state.get("unselected") == true
	var compatible: bool = identity.get("variant") == scenario.aircraft and identity.get("verified") == true
	if unselected or (supports_vehicle_selection() and identity.get("variant") == "r6"):
		compatible = supports_vehicle_selection() and not diagnostic_preview and identity.get("variant") == "r6" \
			and identity.get("runtime_source_sha256") == _runtime_pin and identity.get("pinned") == false \
			and identity.has("verified") and identity.verified == null and identity.get("active") == false \
			and identity.get("mismatches") == [] and identity.has("run_id") and identity.run_id == null
	if supports_vehicle_selection():
		compatible = compatible and identity.get("runtime_source_sha256") == _runtime_pin
	if (
		_port < 1 or _port > 65535 or _token.length() < 32 or int(state.get("pid", -2)) != _pid
		or not compatible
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
	_stock_unselected = unselected
	_stock_variant = str(identity.variant)
	startup_status = str(state.get("startup_status", "empty"))
	requires_recovery = startup_status == "recovery"
	if supports_vehicle_selection():
		_vehicles = VehicleTransport.new()
		add_child(_vehicles)
		_vehicles.configure(_port, _token, _world)
		_vehicles.stock_selected.connect(_on_stock_selected)
		_vehicles.snapshot.connect(_on_vehicle_snapshot)
		_vehicles.operation_finished.connect(_on_vehicle_finished)
		_vehicles.parked.connect(func(run_id: String) -> void: vehicle_parking_confirmed.emit(run_id))
	_snapshot_wait_started_msec = Time.get_ticks_msec()


func _poll_views(now: int) -> void:
	if _session_command.has("restore_variant") and not _session_command.has("acknowledged_msec") and not _session_command.has("reconcile_started"):
		return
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
	if _session_command.has("restore_variant") and not _session_command.has("acknowledged_msec") and not _session_command.has("reconcile_started"):
		return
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
	if _vehicles != null and (_vehicles.operating or not _vehicles.family.is_empty()):
		return
	if _view_request_epoch != _snapshot_epoch or Time.get_ticks_msec() - sampled_msec > CONTROL_FRESHNESS_MSEC:
		return
	_accept_snapshot(body, sampled_msec, false)


func _accept_snapshot(packet: PackedByteArray, sampled_msec: int, from_stream: bool) -> void:
	var value: Variant = JSON.parse_string(packet.get_string_from_utf8())
	if not value is Dictionary:
		_fail("The VTX simulator sent an invalid cockpit snapshot.")
		return
	if _session_command.has("reconcile_started"):
		if _session_command.has("position_stop"):
			# A new observation epoch excludes replies queued before the lost POST.
			# Never resend End or authorise exit on an unrelated inspection.
			_accept_stock_snapshot(value, sampled_msec, from_stream)
			if not _failed and _session_command.has("position_stop"):
				if value.get("active") == false:
					_finish_session_command(_confirm_position_stop(value))
				elif value.get("active") == true and value.get("run_id") == _session_command.body.run_id \
						and value.get("paused") == true and value.get("error") is String and not value.error.is_empty():
					_finish_session_command(value.error)
				elif value.get("active") == true and value.get("run_id") != _session_command.body.run_id:
					_finish_session_command("Flight changed while checking the saved position.")
		else:
			_reconcile_restore_view(value, sampled_msec, from_stream)
	else:
		_accept_stock_snapshot(value, sampled_msec, from_stream)


func _on_stock_selected(family: String, view: Dictionary) -> void:
	_stock_unselected = false
	_stock_variant = "r6" if family == "r6" else scenario.aircraft
	_close_view_stream()
	_accept_stock_snapshot(view, Time.get_ticks_msec(), false)


func _on_vehicle_snapshot(view: Dictionary) -> void:
	if _closing or _failed:
		return
	_snapshot_epoch += 1
	_last_snapshot_msec = Time.get_ticks_msec()
	last_view = view.duplicate()
	view_received.emit(last_view)


func _on_vehicle_finished(path: String, error: String) -> void:
	_placement_epoch = -1
	_snapshot_wait_started_msec = Time.get_ticks_msec()
	_last_snapshot_poll_msec = _snapshot_wait_started_msec
	_next_connect_msec = _snapshot_wait_started_msec
	_snapshot_reconnected = false
	session_command_finished.emit(path, error)


func _accept_stock_snapshot(value: Dictionary, sampled_msec: int, from_stream: bool) -> void:
	if not value.get("rendering_truth") is Dictionary or not value.get("environment") is Dictionary:
		_fail("The VTX simulator sent an invalid cockpit snapshot.")
		return
	var truth: Dictionary = value.rendering_truth
	var expected := _stock_variant if not _stock_variant.is_empty() else str(scenario.aircraft)
	var actual: Variant = truth.get("variant")
	if expected == "r6":
		actual = null
		var provenance: Dictionary = truth.get("provenance", {})
		if provenance.get("airframe_variant") == "r6" and provenance.get("render_asset") == "/assets/airframe-r6.glb" \
				and provenance.get("ledger_sha256") == "787b032b82c724984a88df596e81708687a5ae5f4d23396113e88fc1a162ab3e" \
				and truth.get("body_poses", {}).has("airframe"):
			actual = value.get("observation", {}).get("configuration", {}).get("airframe_variant")
	if actual != expected or not accepts_world(value.environment):
		_fail("The VTX simulator changed the selected aircraft or world.")
		return
	var expected_runtime: Variant = runtime_identity.get("runtime_source_sha256")
	if expected_runtime is String and value.get("runtime_source_sha256") != expected_runtime:
		_fail("The VTX simulator changed the verified runtime.")
		return
	if supports_vehicle_selection() and (value.get("inspection_selection_known") != (not _stock_unselected) \
			or value.get("runtime_hash_scheme") != "vtx-python-tree-at-import-v1"):
		_fail("The simulator did not confirm the Road vehicle selection.")
		return
	if _stock_unselected and (value.get("inspection_selection_known") != false or value.get("active") != false \
			or value.get("paused") != false or not value.has("run_id") or value.run_id != null \
			or value.get("mode") != "inspection" \
			or value.get("runtime_hash_scheme") != "vtx-python-tree-at-import-v1"):
		_fail("The Road simulator reported unexpected state before a vehicle was selected.")
		return
	if value.get("recovery_blocked") == true:
		requires_recovery = true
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
	if _session_fence(value) != _session_fence(last_view) or last_view.get("vehicle_family", vehicle_family()) != vehicle_family():
		_pending_controls.clear()
		_submitted_controls.clear()
		_submitted_run = null
		_field_apply_times.clear()
		_acknowledged_controls.clear()
		_r6_held.clear()
		_r6_last_command_msec = 0
	value.vehicle_family = vehicle_family()
	if expected == "r6":
		if _r6_held.is_empty() or value.get("authority") != "manual":
			_r6_held = truth.get("command", {}).duplicate(true)
		# Resume the accepted targets on a manual handover. Otherwise the
		# R6's five-second lease can expire before the first stick movement.
		if value.get("run_id") == last_view.get("run_id") and value.get("active") == true \
				and value.get("authority") == "manual" and value.get("paused") == false \
				and (last_view.get("paused") == true or last_view.get("authority") == "colin") \
				and _r6_held.has_all(["engine", "collective_deg", "tilt_deg"]):
			_r6_last_command_msec = maxi(1, sampled_msec - 250)
		value.held = _r6_held.duplicate(true)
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


# Continuous absolute pilot targets can share one loopback TCP connection.
# A lost reply does not establish whether the server committed a POST.
# Never repeat mode changes, configuration, trim deltas or lifecycle requests.
static func _absolute_axes(patch: Dictionary) -> bool:
	if patch.is_empty():
		return false
	for field in patch:
		if field not in ["pitch","roll","yaw","collective","vertical_speed_m_s","wheel_drive","booster_throttle"]:
			return false
	return true


func _axis_failure(now: int, why: String) -> void:
	var message := "Phantom input transport %s, client %d, attempt %d, age %d ms" % [
		why, _axis_client.get_status(), _axis_attempt, now-_axis_started]
	_axis_client.close()
	if _axis_attempt >= 3 or now-_axis_started >= CONTROL_FRESHNESS_MSEC:
		_fail(message)
		return
	push_warning(message)
	_axis_attempt += 1
	_axis_sent = false
	_axis_reply.clear()
	_axis_last_use = now + 60*_axis_attempt


func _poll_axes(now: int) -> void:
	if not accepts_controls() or _axis_fence != _session_fence(last_view) or vehicle_family() != "phantom":
		_axis_client.close()
		_axis_payload = ""
		_command_path = ""
		_submitted_controls.clear()
		return
	if now < _axis_last_use:
		return
	if now-_axis_started >= CONTROL_FRESHNESS_MSEC:
		_axis_failure(now,"deadline")
		return
	# Coalesce fresh stick changes on recovery. A newer lever, brake or
	# mode input must still supersede the corresponding prior lift request.
	if _axis_attempt > 1 and not _axis_sent and not _pending_controls.is_empty():
		if not _absolute_axes(_pending_controls):
			FlightActions.queue_phantom_controls(_submitted_controls,_pending_controls)
			_pending_controls = _submitted_controls.duplicate(true)
			_submitted_controls.clear()
			_axis_client.close()
			_axis_payload = ""
			_command_path = ""
			return
		FlightActions.queue_phantom_controls(_submitted_controls,_pending_controls)
		_pending_controls.clear()
		var next: Dictionary = JSON.parse_string(_axis_payload)
		next.erase("collective")
		next.erase("vertical_speed_m_s")
		next.merge(_submitted_controls,true)
		_axis_payload = JSON.stringify(next)
	if not _axis_sent and _axis_client.get_status() == HTTPClient.STATUS_DISCONNECTED:
		if _axis_client.connect_to_host("127.0.0.1",_port) != OK:
			_axis_failure(now,"connect")
			return
	var error := _axis_client.poll()
	var status := _axis_client.get_status()
	if error != OK or status in [HTTPClient.STATUS_DISCONNECTED, HTTPClient.STATUS_CANT_CONNECT, HTTPClient.STATUS_CONNECTION_ERROR]:
		_axis_failure(now,"poll %d" % error)
		return
	if not _axis_sent:
		if status == HTTPClient.STATUS_CONNECTED:
			if _axis_client.request(HTTPClient.METHOD_POST,"/api/action",_headers(),_axis_payload) != OK:
				_axis_failure(now,"send")
				return
			_axis_sent = true
		return
	if status == HTTPClient.STATUS_BODY:
		_axis_reply.append_array(_axis_client.read_response_body_chunk())
		if _axis_reply.size() > _command_request.body_size_limit:
			_fail("Oversized simulator input reply.")
			return
		status = _axis_client.get_status()
	if status == HTTPClient.STATUS_CONNECTION_ERROR or status == HTTPClient.STATUS_DISCONNECTED:
		_axis_failure(now,"read")
		return
	if status == HTTPClient.STATUS_CONNECTED:
		var code := _axis_client.get_response_code()
		if code == 0:
			_axis_failure(now,"missing HTTP status")
			return
		if code == 200:
			var receipt: Variant = JSON.parse_string(_axis_reply.get_string_from_utf8())
			if not receipt is Dictionary or receipt.get("accepted") != true or not receipt.has("apply_t_s"):
				_fail("Invalid Phantom manual input receipt.")
				return
		_axis_last_use = now
		_axis_payload = ""
		_command_request.request_completed.emit(HTTPRequest.RESULT_SUCCESS,code,_axis_client.get_response_headers(),_axis_reply)


func _send(path: String, value: Dictionary) -> bool:
	if not _command_path.is_empty():
		return false
	_command_path = path
	if path == "/api/action" and vehicle_family() == "phantom" and _absolute_axes(_submitted_controls):
		_axis_started = Time.get_ticks_msec()
		# A server may close a healthy connection between samples. Retire it
		# before sending, without spending a retry on an idle peer.
		if _axis_started - _axis_last_use > 2500 or (_axis_client.get_status() == HTTPClient.STATUS_CONNECTED and _axis_client.poll() != OK):
			_axis_client.close()
		_axis_last_use = _axis_started
		_axis_attempt = 1
		_axis_payload = JSON.stringify(value)
		_axis_reply = PackedByteArray()
		_axis_sent = false
		_axis_fence = _session_fence(last_view)
		_poll_axes(_axis_started)
		return true
	_command_request.timeout = _command_timeout(path)
	if _command_request.request(_url(path), _headers(), HTTPClient.METHOD_POST, JSON.stringify(value)) != OK:
		_command_path = ""
		return false
	return true


func _on_command(result: int, code: int, _headers_received: PackedStringArray, body: PackedByteArray) -> void:
	var path := _command_path
	_command_path = ""
	if _closing or _failed:
		return
	var value: Variant = null if body.is_empty() else JSON.parse_string(body.get_string_from_utf8())
	var succeeded := result == HTTPRequest.RESULT_SUCCESS and code >= 200 and code < 300
	if path == _session_command.get("path"):
		_snapshot_wait_started_msec = Time.get_ticks_msec()
		_snapshot_reconnected = false
		if not succeeded:
			if (_session_command.has("restore_variant") or _session_command.has("position_stop")) and result != HTTPRequest.RESULT_SUCCESS and code < 400:
				# The server can commit after HTTP disconnects. Fence this mutation
				# and start a new observation epoch; never send the POST again.
				_session_command.reconcile_started = _snapshot_wait_started_msec
				_snapshot_epoch += 1
				_close_view_stream()
				_next_connect_msec = _snapshot_wait_started_msec
				return
			if result == HTTPRequest.RESULT_TIMEOUT:
				_finish_session_command("Flight command timed out. Check the current flight state before retrying.")
				return
			var detail := str(value.get("detail", "")) if value is Dictionary else ""
			_finish_session_command("Flight command failed (HTTP %d). %s" % [code, detail])
			return
		if _session_command.has("recovery_action"):
			_confirm_recovery_command(value)
			return
		if path in ["/api/mission", "/api/retry", "/api/restart-flight"]:
			if not value is Dictionary or not value.get("run_id") is String or value.run_id.is_empty() or value.run_id == _session_command.fence[0]:
				_finish_session_command("The simulator returned no run ID for the new flight.")
				return
			if path == "/api/restart-flight":
				if not value.get("position") is Dictionary or value.position.get("variant") != _stock_variant:
					_finish_session_command("The simulator did not confirm the saved aircraft.")
					return
				_session_command.expected_position = value.position
			_session_command["new_run_id"] = value.run_id
		elif path == "/api/scenery/iris":
			if not value is Dictionary or not value.get("iris") is Dictionary \
					or value.get("door") != _session_command.body.door or value.get("open") != _session_command.body.open:
				_finish_session_command("The simulator did not confirm the requested iris state.")
				return
			last_view["iris"] = value.iris
			view_received.emit(last_view)
			_finish_session_command()
			return
		if _session_command.has("restore_run_id") and (not value is Dictionary or value.get("restored") != true \
				or value.get("run_id") != _session_command.restore_run_id or value.get("paused") != true):
			_finish_session_command("The simulator returned no matching paused checkpoint receipt.")
			return
		if _session_command.has("restore_variant"):
			_stock_unselected = false
			_stock_variant = _session_command.restore_variant
		_session_command["acknowledged_msec"] = _snapshot_wait_started_msec
		return
	if path == "/api/action":
		if result == HTTPRequest.RESULT_SUCCESS and code == 200 and value is Dictionary \
				and value.get("accepted") and value.has("apply_t_s") and _submitted_run == last_view.get("run_id"):
			for field in _submitted_controls:
				_field_apply_times[field] = value["apply_t_s"]
				_acknowledged_controls[field] = _submitted_controls[field]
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
	_fail("Simulator command %s failed (HTTP %d, transport %d). %s" % [path, code, result, detail])


func _reconcile_restore_view(view: Dictionary, sampled_msec: int, from_stream: bool) -> void:
	var command := _session_command
	var action: String = command.get("recovery_action", "saved")
	var fresh := action == "fresh"
	var run_id: Variant = view.get("run_id")
	if view.get("recovery_blocked") != false or view.get("active") != (not fresh) \
			or view.get("paused") != (not fresh) or view.get("inspection_selection_known") != (not fresh) \
			or view.get("mode") != ("inspection" if fresh else "live") or not view.has("run_id"):
		return
	if fresh:
		if run_id != null:
			return
	else:
		if not run_id is String or run_id.is_empty() or not view.get("rendering_truth") is Dictionary:
			return
		if action != "fork" and run_id != command.get("restore_run_id", command.body.get("run_id")):
			return
		var time: Variant = command.restore_time
		if (time is float or time is int) and view.rendering_truth.get("t_s") != time:
			return
	if not fresh and command.restore_variant == scenario.aircraft:
		if not run_id.is_valid_filename():
			return
		var record_path := session_path.path_join("evidence/flights").path_join(run_id).path_join("aircraft_identity.json")
		var identity := _read_json(record_path)
		if identity.get("verified") != true or identity.get("variant") != command.restore_variant \
				or not _hex_identity(identity.get("config_sha256"), 64) or view.rendering_truth.get("config_sha256") != identity.config_sha256:
			return
	if not _has_restore_receipt(command, run_id):
		return
	# The normal snapshot validator still requires the reviewed runtime,
	# terrain, recorded selection and the exact R6 or Phantom aircraft.
	_stock_unselected = fresh
	_stock_variant = command.restore_variant
	_accept_stock_snapshot(view, sampled_msec, from_stream)
	if not _failed:
		requires_recovery = false
		_finish_session_command()


func _has_restore_receipt(command: Dictionary, run_id: Variant) -> bool:
	var source: String = command.restore_source
	var action: String = command.get("recovery_action", "saved")
	var request: Dictionary = command.body
	if source != "current":
		var claim_id: Variant = command.get("claim_id", command.get("restore_run_id"))
		if not claim_id is String or not claim_id.is_valid_filename() or not _hex_identity(source, 32):
			return false
		var profiles := session_path.get_base_dir()
		var claim := _read_json(profiles.path_join(".native-flight-ownership").path_join(claim_id + ".json"))
		if claim.get("source") != source or claim.get("owner") != session_path.get_file() \
				or claim.get("run_id") != claim_id or claim.get("phase") != "restored":
			return false
		if action == "resume" or action == "fork":
			var original := profiles.path_join(source).path_join("pilot/live-flight-checkpoint.json")
			if FileAccess.get_sha256(original) != request.checkpoint_sha256 \
					or not _retained_token_matches(original.get_base_dir(), request.recovery_token):
				return false
	if action == "fork":
		var path := session_path.path_join("pilot/fork-transactions").path_join(request.checkpoint_sha256 + ".json")
		var txn := _read_json(path)
		return txn.get("state") == "committed" and txn.get("checkpoint_sha256") == request.checkpoint_sha256 \
			and txn.get("parent_run_id") == request.run_id and txn.get("child_run_id") == run_id and run_id != request.run_id
	if action == "fresh":
		# c3 archives the exact input set in a directory named for its token.
		var archive := session_path.path_join("pilot/checkpoint-history").path_join("start-fresh-" + str(request.recovery_token))
		return _retained_token_matches(archive, request.recovery_token)
	return true


func _retained_token_matches(directory: String, token: String) -> bool:
	# Road hashes the Python JSON representation with sorted filenames.
	var hashes := PackedStringArray()
	for name: String in ["inspection-selection.json", "live-flight-checkpoint.json"]:
		var path := directory.path_join(name)
		if FileAccess.file_exists(path):
			hashes.append('"%s": "%s"' % [name, FileAccess.get_sha256(path)])
	return not hashes.is_empty() and ("{" + ", ".join(hashes) + "}").sha256_text() == token


func _confirm_recovery_command(value: Variant) -> void:
	var action: String = _session_command.recovery_action
	var request: Dictionary = _session_command.body
	if not value is Dictionary:
		_finish_session_command("The simulator did not return a recovery receipt.")
		return
	if action == "fresh":
		if value.get("active") != false or value.get("inspection_selection_known") != false \
				or value.get("recovery_blocked") != false or value.get("recovery_notice") != "Previous records retained.":
			_finish_session_command("The simulator did not confirm the retained records and fresh state.")
			return
		_stock_unselected = true
		_stock_variant = "r6"
		_accept_stock_snapshot(value, Time.get_ticks_msec(), false)
		if not _failed:
			requires_recovery = false
			_finish_session_command()
		return
	var run_id: Variant = value.get("run_id")
	var verified := false
	if action == "resume":
		verified = value.get("restored") == true and run_id == request.run_id
	elif value.get("continuation") is Dictionary:
		verified = value.get("parent_run_id") == request.run_id and run_id != request.run_id \
			and value.continuation.get("checkpoint_sha256") == request.checkpoint_sha256
	if not verified or not run_id is String or run_id.is_empty() or value.get("paused") != true:
		_finish_session_command("The simulator did not verify the selected paused recovery.")
		return
	_stock_unselected = false
	_stock_variant = _session_command.restore_variant
	_session_command.restore_run_id = run_id
	_session_command.acknowledged_msec = _snapshot_wait_started_msec


func _new_request() -> HTTPRequest:
	var request := HTTPRequest.new()
	request.timeout = COMMAND_TIMEOUT_SEC
	request.use_threads = true
	request.max_redirects = 0
	request.body_size_limit = 2 * 1024 * 1024
	add_child(request)
	return request


func request_flight_record(client: HTTPRequest, path: String) -> Error:
	if not _ready or _closing or _failed or inspection_only():
		return ERR_UNAVAILABLE
	if path != "/api/native/flight-records" and not (path.begins_with("/api/native/flight-records/") and path.ends_with("/replay")):
		return ERR_INVALID_PARAMETER
	return client.request(_url(path), _headers(), HTTPClient.METHOD_GET)


func request_experiments(client: HTTPRequest, path: String) -> Error:
	if not _ready or _closing or _failed or inspection_only():
		return ERR_UNAVAILABLE
	var allowed := path in ["/api/experiments", "/api/experiment-parameters/phantom-a10b", "/api/experiment-parameters/phantom-fx"]
	var parts := path.split("/", false)
	if parts.size() >= 3 and parts[0] == "api" and parts[1] == "experiments" and _hex_identity(parts[2], 32):
		allowed = parts.size() == 3 or (parts.size() == 4 and parts[3] == "export") \
			or (parts.size() == 5 and parts[3] == "files" and parts[4] in ["request.json", "summary.json", "events.jsonl",
				"phantom_parameters.json", "phantom_ledger.json", "crash_ring.npz"])
	if not allowed:
		return ERR_INVALID_PARAMETER
	return client.request(_url(path), _headers(), HTTPClient.METHOD_GET)


func developer_request(kind: String, body: Dictionary) -> bool:
	if kind not in ["permissions", "diagnostics"] or _developer_token.is_empty() or not _ready:
		return false
	var client := HTTPRequest.new()
	client.timeout = 6.0
	add_child(client)
	var headers := PackedStringArray(["Authorization: Bearer " + _developer_token, "Content-Type: application/json"])
	if client.request(_url("/api/native/" + kind), headers, HTTPClient.METHOD_POST, JSON.stringify(body)) != OK:
		client.queue_free()
		return false
	var reply: Array = await client.request_completed
	client.queue_free()
	return reply[0] == HTTPRequest.RESULT_SUCCESS and reply[1] == 200


func request_dashboard(client: HTTPRequest, path: String, method: HTTPClient.Method, body: String) -> Error:
	if not _ready or _closing or _failed or inspection_only():
		return ERR_UNAVAILABLE
	if not ((method == HTTPClient.METHOD_GET and path in ["/api/observe", "/api/runs", "/api/data"]) \
			or (method == HTTPClient.METHOD_PUT and path == "/api/data")):
		return ERR_INVALID_PARAMETER
	return client.request(_url(path), _headers(), method, body)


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
