extends SceneTree
## Drive the real input mixer, cockpit and bridge queue through a pause before neutral dispatch.

class Wire extends "res://runtime/bridge.gd":
	var sent: Array[Dictionary] = []

	func _poll_views(_now: int) -> void:
		pass

	func _poll_view_fallback(_now: int, _resumed := false) -> void:
		pass

	func _send(path: String, body: Dictionary) -> bool:
		_command_path = path
		sent.append({"path": path, "body": body.duplicate(true)})
		return true

	func tick() -> void:
		_next_input_msec = 0
		_process(0.0)

	func acknowledge() -> void:
		var reply := {"accepted": true, "apply_t_s": float(last_view.rendering_truth.t_s) + 0.02}
		_on_command(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify(reply).to_utf8_buffer())

	func snapshot(view: Dictionary) -> void:
		_last_snapshot_msec = Time.get_ticks_msec()
		last_view = view.duplicate(true)
		view_received.emit(last_view)


class Cockpit extends "res://main.gd":
	func refresh_flight_controls() -> void:
		pass


var child_pid := -1
var count := 0
var failures: Array[String] = []


func check(ok: bool, label: String) -> void:
	count += 1
	if not ok:
		failures.append(label)
		push_error(label)


func _initialize() -> void:
	if "--fixture-child" in OS.get_cmdline_user_args():
		create_timer(15.0).timeout.connect(quit)
		return
	child_pid = OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", get_script().resource_path, "--", "--fixture-child"])
	for input: String in ["F", "LT"]:
		for action: String in ["pause", "normal", "collective", "brake release", "slider", "held slider", "mode", "authority", "new run", "pilot change"]:
			exercise(input, action)
	# A tour retry shares the same command precedence. Other axes survive.
	var link := preload("res://runtime/mission_tour_link.gd").new()
	link.mode = "control"
	link.family = "phantom"
	link.views.phantom = {}
	link._last_reply = Time.get_ticks_msec()
	link.submit({"pitch":0.22, "vertical_speed_m_s":0.})
	link.submit({"collective":0.})
	check(link._patch == {"pitch":0.22, "collective":0.}, "Tour panel supersedes rate")
	link._submitted = link._patch
	link._patch = {}
	link.submit({"airbrake":"off"})
	link._lost()
	check(link._patch == {"pitch":0.22, "airbrake":"off"}, "Retry keeps new mode and drops old lift")
	link.free()
	if child_pid >= 0 and OS.is_process_running(child_pid):
		OS.kill(child_pid)
	print(JSON.stringify({"checks":count,"failures":failures}))
	quit(0 if failures.is_empty() else 1)


func exercise(input: String, action: String) -> void:
	var label := input + " / " + action
	var app := Cockpit.new()
	var wire := Wire.new()
	app.bridge.free()
	app.bridge = wire
	app.flight_ready = true
	wire._pid = child_pid
	wire._world = {"test": true}
	wire._ready = true
	wire.select_scenario("standard")
	wire.view_received.connect(app.on_view)
	wire.session_command_finished.connect(app.on_session_command_finished)
	var axes := {JOY_AXIS_TRIGGER_LEFT:1.0} if input == "LT" else {}
	var keys := {KEY_F:true} if input == "F" else {}
	var command := {"collective":0.55, "stability_mode":"attitude_vs", "vertical_speed_m_s":0.0}
	var truth := {"t_s":1.0, "command":command}
	var view := {"active":true,"mode":"live","authority":"manual","paused":false,"run_id":"first",
		"observation":{},"rendering_truth":truth}
	wire.snapshot(view)
	app.pilot.sample_state(true, 3, {}, {}, {})
	check(app.pilot.arm_pad(), label + " arms")
	app.pilot.sample_state(true, 3, axes, {}, keys)
	app.update_controls(0.02)
	wire.tick()
	check(wire.sent.size() == 1 and wire.sent[0].body.get("vertical_speed_m_s") == -3.0, label + " sends descent")
	wire.acknowledge()
	command.vertical_speed_m_s = -3.0
	truth.t_s = 1.1
	wire.snapshot(view)
	app.pilot.sample_state(true, 3, {}, {}, {})
	app.update_controls(0.02)
	check(wire._pending_controls == {"vertical_speed_m_s":0.0}, label + " queues release")
	if action in ["collective", "brake release"]:
		# A keyboard/trigger release and a panel edit can share one 100 ms slot.
		app.edit_phantom_target({"collective":0.0})
		check(wire._pending_controls == {"collective":0.0}, label + " drops stale neutral")
		if action == "brake release":
			app.edit_phantom_target({"airbrake":"off"})
			check(wire._pending_controls == {"airbrake":"off"}, label + " drops old assisted lift before direct handover")
		else:
			command.vertical_speed_m_s = -1.0
			wire.snapshot(view)
			app.update_controls(0.02)
			check(wire._pending_controls == {"collective":0.0}, label + " stops retrying the superseded neutral")
	elif action != "normal":
		app.toggle_pause()
		check(wire._pending_controls.is_empty(), label + " pause supersedes unsent release")
		wire.tick()
		wire.acknowledge()
		view.paused = true
		wire.snapshot(view)
		wire.tick()
		app.update_controls(0.02)
		check(wire._pending_controls.is_empty(), label + " pause admits no axis input")
		app.toggle_pause()
		wire.tick()
		wire.acknowledge()
		view.paused = false
		wire.snapshot(view)
		wire.tick()
		if action == "new run": view.run_id = "second"
		if action == "mode": command.stability_mode = "attitude"
		if action == "authority": view.authority = "colin"
		if action == "pilot change": view.pilot_epoch = 2
		wire.snapshot(view)
		wire.tick()
		if action == "held slider":
			app.pilot.sample_state(true, 3, {}, {}, {})
			app.pilot.arm_pad()
			app.pilot.sample_state(true, 3, axes, {}, keys)
			app.update_controls(0.02)
		if action in ["slider", "held slider"]:
			app.edit_phantom_target({"vertical_speed_m_s":1.2})
		if action == "mode": command.stability_mode = "attitude_vs"
		if action == "authority": view.authority = "manual"
		wire.snapshot(view)
		app.update_controls(0.02)
	if action in ["normal", "pause"]:
		wire.tick()
		check(wire.sent.back().body.get("vertical_speed_m_s") == 0.0 and wire.sent.back().body.get("expected_run_id") == "first",
			label + " sends same-run neutral")
		wire.acknowledge()
		wire.snapshot(view)
		app.update_controls(0.02)
		check(wire._pending_controls.is_empty(), label + " waits through accepted apply time")
		truth.t_s = 1.2
		wire.snapshot(view)
		app.update_controls(0.02)
		check(wire._pending_controls.get("vertical_speed_m_s") == 0.0, label + " retries if measured setpoint is still descending")
		wire.tick()
		wire.acknowledge()
		truth.t_s = 1.3
		command.vertical_speed_m_s = 0.0
		wire.snapshot(view)
		command.vertical_speed_m_s = 1.1
		wire.snapshot(view)
		app.update_controls(0.02)
		check(wire._pending_controls.is_empty(), label + " relinquishes after confirmed zero")
	elif action in ["slider", "held slider"]:
		app.pilot.sample_state(true, 3, {}, {}, {})
		app.update_controls(0.02)
		check(wire._pending_controls == {"vertical_speed_m_s":1.2}, label + " preserves explicit panel setpoint")
	else:
		check(not wire._pending_controls.has("vertical_speed_m_s"), label + " clears old neutral")
	app.world.free()
	app.camera.free()
	app.aircraft.free()
	wire.free()
	app.free()
