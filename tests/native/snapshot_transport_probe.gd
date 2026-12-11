extends SceneTree
## Offline transport regressions for the visible Road cockpit startup.

class RecordingBridge extends "res://runtime/bridge.gd":
	func _send(path: String, _body: Dictionary) -> bool:
		_command_path = path
		return true

	func request_view() -> int:
		_view_requested_msec = Time.get_ticks_msec()
		_view_request_epoch = _snapshot_epoch
		return _view_requested_msec

	func respond_view(code: int, body: Dictionary) -> void:
		_on_view_request(HTTPRequest.RESULT_SUCCESS, code, PackedStringArray(), JSON.stringify(body).to_utf8_buffer())


var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		push_error(label)


func fixture() -> RecordingBridge:
	var bridge := RecordingBridge.new()
	bridge.select_scenario("playgrounds")
	bridge.runtime_identity = {"runtime_source_sha256": "test-only-runtime"}
	bridge._world = {"id": bridge.scenario.environment, "version": bridge.scenario.version,
		"displayed_world_sha256": bridge.scenario.world_hash}
	return bridge


func snapshot(bridge: RecordingBridge, run_id: Variant, paused := false) -> Dictionary:
	return {"environment": bridge._world.duplicate(true), "rendering_truth": {"variant": bridge.scenario.aircraft},
		"runtime_source_sha256": bridge.runtime_identity.runtime_source_sha256, "run_id": run_id,
		"active": run_id != null, "paused": paused, "mode": "live" if run_id != null else "inspection",
		"authority": "manual", "pilot_epoch": 0}


func stream(bridge: RecordingBridge, payload: Dictionary) -> void:
	bridge._accept_snapshot(JSON.stringify(payload).to_utf8_buffer(), Time.get_ticks_msec(), true)


func run() -> void:
	var bridge := fixture()
	var events: Array[String] = []
	bridge.ready_to_fly.connect(func(_world: Dictionary) -> void: events.append("world"))
	bridge.view_received.connect(func(_view: Dictionary) -> void: events.append("pose"))
	bridge._socket = WebSocketPeer.new()
	var parked := snapshot(bridge, null)
	bridge.request_view()
	bridge.respond_view(401, parked)
	check(not bridge._ready and events.is_empty(), "An unauthorized fallback response publishes no frame")
	var initial_sample := bridge.request_view()
	bridge.respond_view(200, parked)
	check(bridge._ready and events == ["world", "pose"] and bridge._socket == null,
		"A verified fallback can prepare the world, publish its pose, and retire the old stream")
	check(bridge._last_snapshot_msec == initial_sample, "HTTP freshness is bounded by the request time")

	var live := snapshot(bridge, "live-run")
	bridge.request_view()
	stream(bridge, live)
	bridge.respond_view(200, parked)
	check(bridge.last_view.run_id == "live-run" and events == ["world", "pose", "pose"],
		"An older fallback cannot replace a newer WebSocket observation or rebuild the world")
	bridge.request_view()
	check(bridge.pause(true), "Pause queues against the currently measured run")
	bridge._process_session_command(Time.get_ticks_msec())
	bridge.respond_view(200, parked)
	check(bridge.last_view.run_id == "live-run" and not bridge.accepts_controls(),
		"A fallback started before a lifecycle POST cannot replace the live run")
	bridge._on_command(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), "{}".to_utf8_buffer())
	bridge.request_view()
	bridge.respond_view(200, snapshot(bridge, "live-run", true))
	bridge._process_session_command(Time.get_ticks_msec())
	check(bridge.last_view.paused and bridge._session_command.is_empty(),
		"A verified fallback from after HTTP completion can confirm the paused run")

	var last_sample := bridge._last_snapshot_msec
	bridge.request_view()
	OS.delay_msec(bridge.CONTROL_FRESHNESS_MSEC + 10)
	bridge.respond_view(200, live)
	check(bridge.last_view.paused and bridge._last_snapshot_msec == last_sample and not bridge.has_fresh_snapshot(),
		"A response delayed beyond the control window cannot change or refresh a measured pose")
	var resumed := Time.get_ticks_msec() + bridge.SNAPSHOT_TIMEOUT_MSEC
	bridge._last_snapshot_poll_msec = resumed - bridge.SNAPSHOT_TIMEOUT_MSEC
	check(bridge._resume_snapshot_polling(resumed) and bridge._check_snapshot_watchdog(resumed)
		and bridge._last_snapshot_msec == last_sample, "One late render tick grants a new read without refreshing control data")
	check(not bridge._resume_snapshot_polling(resumed + bridge.SNAPSHOT_TIMEOUT_MSEC)
		and not bridge._check_snapshot_watchdog(resumed + bridge.SNAPSHOT_TIMEOUT_MSEC),
		"Repeated ticks do not extend recovery without a valid snapshot")
	bridge.free()

	var wrong_world := fixture()
	var mismatched := snapshot(wrong_world, null)
	mismatched.environment.version = "other-world-version"
	wrong_world.request_view()
	wrong_world.respond_view(200, mismatched)
	check(wrong_world._failed and not wrong_world._ready, "HTTP fallback enforces the reviewed world identity")
	wrong_world.free()

	var wrong_runtime := fixture()
	var wrong_runtime_view := snapshot(wrong_runtime, null)
	wrong_runtime_view.runtime_source_sha256 = "other-runtime"
	stream(wrong_runtime, wrong_runtime_view)
	check(wrong_runtime._failed and not wrong_runtime._ready, "WebSocket enforces the same reviewed runtime check")
	wrong_runtime.free()
	if failures == 0:
		print("PASS Road snapshot transport: bootstrap, fallback, freshness, ordering and bounded recovery")
	quit(0 if failures == 0 else 1)
