extends SceneTree

class MeasuredBridge extends "res://runtime/bridge.gd":
	var fresh := true

	func has_fresh_snapshot() -> bool:
		return fresh

	func accepts_controls() -> bool:
		return last_view.get("active", false) and not last_view.get("paused", false)

	func can_manage_run() -> bool:
		return last_view.get("active", false)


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
	check(options.disabled, "Running flight disables the Options button")
	app.show_developer_studio()
	check(not app.developer_studio_open(), "Direct Options action cannot take control away mid-flight")
	check(app.can_send_controls() and app.can_manage_flight(), "Running flight still accepts operator and pause actions")
	app.developer_studio.close_tool()
	app.open_road_engineering()
	check(not app.developer_studio_open(), "Engineering also respects the Options gate")
	app.developer_studio.close_tool()
	app.report(true)
	check(not options.disabled, "Confirmed pause enables Options")
	app.show_developer_studio()
	check(app.developer_studio_open(), "Options opens after the simulator confirms pause")
	check(not app.can_send_controls() and not app.can_manage_flight(), "The paused simulator remains fenced during editing")
	check(not app.developer_studio._snapshot.call().is_empty(), "Engineering can read a fresh paused snapshot")
	app.bridge.fresh = false
	check(app.developer_studio._snapshot.call().is_empty(), "Engineering never labels a stale snapshot as current")
	app.bridge.fresh = true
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
	print(JSON.stringify({"checks": 12, "failures": failures}))
	quit(0 if failures.is_empty() else 1)
