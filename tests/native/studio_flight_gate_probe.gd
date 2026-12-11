extends SceneTree

class MeasuredBridge extends "res://runtime/bridge.gd":
	var fresh := true
	var pause_requests: Array[bool] = []

	func has_fresh_snapshot() -> bool:
		return fresh

	func accepts_controls() -> bool:
		return last_view.get("active", false) and not last_view.get("paused", false)

	func can_manage_run() -> bool:
		return last_view.get("active", false)

	func pause(paused: bool) -> bool:
		pause_requests.append(paused)
		return true


class Cockpit extends "res://main.gd":
	func _ready() -> void:
		bridge.free()
		bridge = MeasuredBridge.new()
		add_child(bridge)
		world.free()
		add_child(aircraft)
		add_child(camera)
		create_hud()
		world_ready = true
		flight_ready = true
		set_process(false)

	func report(paused: bool, active := true) -> void:
		var view := {"active": active, "paused": paused, "run_id": "options-test" if active else null,
			"authority": "manual", "mode": "live" if active else "inspection", "observation": {"t_s": 12.5}}
		bridge.last_view = view
		on_view(view)


var failures: Array[String] = []


func _initialize() -> void:
	run.call_deferred()


func check(condition: bool, detail: String) -> void:
	if not condition:
		failures.append(detail)


func run() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1920, 1080)
	root.add_child(viewport)
	var app := Cockpit.new()
	viewport.add_child(app)
	var options := app.find_child("OpenDeveloperTools", true, false) as Button
	app.report(false)
	check(not options.disabled and options.tooltip_text == "Pause and open Options",
		"Options explains the pause action during a manageable flight")
	app.show_developer_studio()
	check(not app.developer_studio_open(), "Direct Options action cannot take control away mid-flight")
	check(app.can_send_controls() and app.can_manage_flight(), "Running flight still accepts operator and pause actions")
	app.developer_studio.close_tool()
	app.show_developer_studio("Engineering Inspection")
	check(not app.developer_studio_open(), "Engineering also respects the Options gate")
	app.developer_studio.close_tool()
	app.request_developer_options()
	app.request_developer_options()
	check(app.bridge.pause_requests == [true] and not app.developer_studio_open(),
		"Repeated Options request sends one pause and leaves the menu closed until acknowledgement")
	app.on_session_command_finished("/api/operator", "")
	check(not app.developer_studio_open(), "An acknowledgement alone does not open Options")
	app.report(true)
	check(not options.disabled, "Confirmed pause enables Options")
	check(app.developer_studio_open(), "Options opens after the same simulator run confirms pause")
	check(not app.can_send_controls() and not app.can_manage_flight(), "The paused simulator remains fenced during editing")
	check(not app.developer_studio._snapshot.call().is_empty(), "Engineering can read a fresh paused snapshot")
	app.bridge.fresh = false
	check(app.developer_studio._snapshot.call().is_empty(), "Engineering never labels a stale snapshot as current")
	app.bridge.fresh = true
	app.request_developer_options()
	check(not app.developer_studio_open() and app.latest.get("paused") and app.bridge.pause_requests == [true, false],
		"Closing Options requests Resume for the pause it owns")
	app.on_session_command_finished("/api/operator", "")
	app.report(false)
	check(app.can_send_controls(), "Controls return when the simulator reports that the flight resumed")
	app.report(true)
	app.show_developer_studio()
	app.developer_studio.return_requested.emit()
	check(not app.developer_studio_open() and app.latest.get("paused") and app.bridge.pause_requests == [true, false],
		"Back to game leaves a pre-paused flight paused")
	check(app.pause_button.visible and app.pause_button.text == "Resume",
		"The flight toolbar exposes Resume for a manually paused flight")
	app.show_developer_studio()
	app.report(false)
	check(not app.developer_studio_open() and app.can_send_controls(), "An unpaused simulator update dismisses Options and returns input")
	app.developer_studio.close_tool()
	app.report(false, false)
	app.begin_flight_command("/api/mission")
	app.show_developer_studio()
	check(not app.developer_studio_open(), "A pending mission cannot start behind Options")
	app.flight_command = ""
	app.developer_studio.close_tool()
	app.report(false, false)
	app.show_developer_studio()
	check(app.developer_studio_open(), "Options remains available in inspection")
	var right_click := InputEventMouseButton.new()
	right_click.button_index = MOUSE_BUTTON_RIGHT
	check(app.unwanted_pointer_input(right_click), "Right click never reaches game UI or the camera")
	var right_drag := InputEventMouseMotion.new()
	right_drag.button_mask = MOUSE_BUTTON_MASK_RIGHT
	check(app.unwanted_pointer_input(right_drag), "Right drag never reaches game UI or the camera")
	print(JSON.stringify({"checks": 20, "failures": failures}))
	quit(0 if failures.is_empty() else 1)
