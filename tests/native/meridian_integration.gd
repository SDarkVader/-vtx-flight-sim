extends SceneTree
## Offline integration probe. Refuse interactive displays or unscoped data paths.
var app
var failed := false

func _initialize() -> void:
	if DisplayServer.get_name() != "headless" or not OS.get_environment("VTX_NATIVE_DATA_ROOT").is_absolute_path() or not OS.get_environment("VTX_NATIVE_BUNDLE_ROOT").is_absolute_path():
		quit(99)
		return
	run.call_deferred()

func expect(condition: Callable, label: String, timeout := 60.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000)
	while not condition.call():
		if Time.get_ticks_msec() > deadline or failed:
			print("FAIL ", label, " / ", app.flight_command, " / ", app.flight_command_error, " / ", app.status.text)
			app.request_close(1)
			return false
		await process_frame
	print("PASS ", label, " / ", app.status.text)
	return true

func run() -> void:
	Engine.max_fps = 60
	app = preload("res://main.gd").new()
	root.add_child(app)
	app.bridge.fault.connect(func(error): print("BRIDGE FAILURE ", error); failed = true)
	app.bridge.session_command_finished.connect(func(path, error):
		print("COMMAND ", path, " ", error)
		if not error.is_empty():
			failed = true)
	if not await expect(func(): return app._startup_scene_ready(), "world", 155.):
		return
	var selector = app.road_vehicle_selector._current
	for family in ["nevaldi-nv001","habilis","r6","phantom"]:
		if not await expect(func(): return not selector.disabled, "selector ready"):
			return
		for i in selector.item_count:
			if selector.get_item_metadata(i) == family:
				selector.item_selected.emit(i)
				break
		if not await expect(func(): return app.live_vehicle_family == family and app.can_start_flight(), family + " select"):
			return
		if family == "nevaldi-nv001":
			var panel = app.cockpit_workspace.mission_panel
			print("NV selected ", app.latest.departure, " presets=", panel._presets.item_count)
			panel.set_map_point(true, Vector2(-546.,-154.))
			panel._heading.value = 75.
			if not await expect(func(): return app.can_start_flight() and app.latest.departure == [-546.,-154.] and app.latest.departure_heading_deg == 75., "NV W1 map and heading"):
				return
		var panel_control = app.cockpit_workspace.mission_panel.record_engineering
		if family in ["r6","phantom"]:
			if not await expect(func(): return panel_control.visible and not panel_control.disabled and not panel_control.button_pressed, "Telemetry opt-in before " + family):
				return
			panel_control.button_pressed = family == "r6"
		app.start_button.pressed.emit()
		if not await expect(func(): return app.can_send_controls(), family + " Go", 90.):
			return
		if family in ["r6","phantom"]:
			var profile := "engineering" if family == "r6" else "compact"
			if not await expect(func(): return app.latest.get("recording_mode") == profile and not panel_control.button_pressed, "Per-flight profile " + profile):
				return
		if family in ["nevaldi-nv001", "habilis"]:
			app.submit_flight_controls({"power":.4})
			if not await expect(func(): return app.latest.meridian_vehicle.ticks >= 320 and app.latest.meridian_vehicle.speed > .05, family + " powered motion"):
				return
			print("SPEED ", app.latest.meridian_vehicle.speed, " ticks ", app.latest.meridian_vehicle.ticks)
		if not await expect(func(): return app.latest.observation.t_s > .3, family + " clock"):
			return
		if family == "r6":
			if not await expect(func(): return app.road_vehicle_panel.yaw_enabled(), "R6 yaw"):
				return
		app.pause_button.pressed.emit()
		if not await expect(func(): return app.latest.paused and app.can_manage_flight(), family + " pause"):
			return
		app.pause_button.pressed.emit()
		if not await expect(func(): return app.can_send_controls(), family + " resume"):
			return
		app.end_button.pressed.emit()
		if not await expect(func(): return not app.latest.active and app.flight_command.is_empty(), family + " End"):
			return
	print("PASS MERIDIAN INTEGRATION")
	app.request_close()
