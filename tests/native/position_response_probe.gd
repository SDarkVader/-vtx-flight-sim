extends SceneTree
## Fake transport only. Verify the actual bridge on late and missing End receipts.
class Wire extends "res://runtime/bridge.gd":
	var posts := 0
	var results: Array[String] = []

	func _send(path: String, _body: Dictionary) -> bool:
		posts += 1
		_command_path = path
		return true

	func deliver(view: Dictionary) -> void:
		_accept_snapshot(JSON.stringify(view, "", true, true).to_utf8_buffer(), Time.get_ticks_msec(), true)

var errors: Array[String] = []
var checks := 0


func check(ok: bool, text: String) -> void:
	checks += 1
	if not ok:
		errors.append(text)


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	for variation in ["normal", "lost", "stale", "wrong_run", "disk", "heading", "invalid", "missing"]:
		var wire := Wire.new()
		wire.select_scenario("meridian")
		wire._ready = true
		wire._stock_variant = wire.scenario.aircraft
		wire._last_snapshot_msec = Time.get_ticks_msec()
		wire.session_command_finished.connect(func(_path, error): wire.results.append(error))
		wire.last_view = {"run_id":"live1","authority":"manual","active":true,"paused":false,
			"mode":"live","recording_mode":"position","pilot_epoch":2}
		var point := {"variant":wire._stock_variant, "schema":"meridian-position-v1", "world":wire.scenario.environment,
			"world_sha256":wire.scenario.world_hash,"seed":41031,"xy_m":[12.,39.],"heading_deg":123.4,"configuration":"road"}
		var end := {"run_id":"live1","recording_profile":"position","position":point.duplicate(true)}
		var final := {"run_id":"live1","mode":"inspection","active":false,"paused":true,"authority":"manual",
			"environment":{"key":point.world, "id":point.world,"version":wire.scenario.version,"seed":41031,
				"displayed_world_sha256":point.world_sha256},
			"rendering_truth":{"variant":wire._stock_variant},"inspection_selection_known":true,
			"runtime_hash_scheme":"vtx-python-tree-at-import-v1", "end_summary":end,
			"last_position":point.merged({"position_sha256":"a".repeat(64)})}
		check(wire.end_flight(), "Admit End")
		check(wire._command_timeout("/api/stop") > 120. and wire._command_timeout("/api/action") == 20., "Save deadline")
		wire._process_session_command(Time.get_ticks_msec())
		check(wire.posts == 1 and wire._check_snapshot_watchdog(Time.get_ticks_msec()+121000), "Server has time to publish")
		var lost: bool = variation != "normal"
		wire._on_command(HTTPRequest.RESULT_TIMEOUT if lost else HTTPRequest.RESULT_SUCCESS,
			0 if lost else 200, PackedStringArray(), PackedByteArray() if lost else JSON.stringify(end).to_utf8_buffer())
		wire._process_session_command(Time.get_ticks_msec())
		check(wire.results.is_empty() and not wire.end_flight() and not wire.accepts_controls(), "No blind retry")
		match variation:
			"lost":
				var pending := final.duplicate(true)
				pending.merge(wire.last_view,true)
				wire.deliver(pending)
				check(wire.results.is_empty(), "Old active run cannot confirm save")
			"stale":
				final.last_position.world_sha256 = "b".repeat(64)
				end.position.world_sha256 = final.last_position.world_sha256
			"wrong_run":
				end.run_id = "other"
			"disk":
				final.merge(wire.last_view, true)
				final.paused = true
				final.error = "Position save failed."
			"heading":
				end.position.heading_deg = 44.
			"invalid":
				final.last_position.xy_m = [null, 1.]
				end.position.xy_m = final.last_position.xy_m
			"missing":
				final.erase("active")
		wire.deliver(final)
		wire._process_session_command(Time.get_ticks_msec())
		if variation == "missing":
			check(wire.results.is_empty(), "Missing status cannot confirm End")
		else:
			check(wire.results.size() == 1 and wire.results[0].is_empty() == (variation in ["normal","lost"]), "Confirmation " + variation)
		check(not wire._failed and wire.posts == 1, "Exactly one POST " + variation)
		wire.free()
	var bridge := Wire.new()
	bridge._stock_variant = "phantom-a10d"
	bridge._session_command = {"body":{"authority":"manual"}, "expected_position":{"xy_m":[1,2],"heading_deg":0,"configuration":"vtol"}}
	bridge.last_view = {"authority":"manual","mission":{"departure":[1,2]},"departure_heading_deg":0,"start_configuration":"road"}
	check(not bridge._confirm_started_flight().is_empty(), "Reject wrong launch configuration")
	bridge.last_view.start_configuration = "vtol"
	check(bridge._confirm_started_flight().is_empty(), "Confirm matching launch configuration")
	bridge.free()
	print("Save boundary checks ",checks," failures ",errors)
	quit(0 if errors.is_empty() else 1)
