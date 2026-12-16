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
	var selector = app.road_vehicle_selector
	var positions := OS.get_environment("VTX_PLAYER_SAVE") != "compact"
	var relaunch := OS.get_environment("VTX_POSITION_RELAUNCH") == "1"
	for family in ["nevaldi-nv001","habilis","r6","phantom"]:
		if not await expect(func(): return not selector._change.disabled, "selector ready"):
			return
		selector._change.pressed.emit()
		if not await expect(func(): return selector.page_open() and selector.page._rows.has(family), family + " available"):
			return
		selector.page._rows[family].pressed.emit()
		if not await expect(func(): return not selector.page._load.disabled, family + " load available"):
			return
		selector.page._load.pressed.emit()
		if not await expect(func(): return app.live_vehicle_family == family and selector.confirmed_family() == family \
				and not selector.page_open() and app.can_start_flight(), family + " select"):
			return
		if family == "nevaldi-nv001":
			var panel = app.cockpit_workspace.mission_panel
			if not await expect(func(): return not panel._presets.disabled and panel._heading.editable, "NV ready for map edits"):
				return
			print("NV selected ", app.latest.departure, " presets=", panel._presets.item_count)
			panel.set_map_point(true, Vector2(-546.,-154.))
			panel._heading.value = 75.
			if not await expect(func(): return app.can_start_flight() and app.latest.departure == [-546.,-154.] and app.latest.departure_heading_deg == 75., "NV W1 map and heading"):
				return
		var panel_control = app.cockpit_workspace.mission_panel.record_engineering
		if family in ["r6","phantom"]:
			if not await expect(func(): return panel_control.visible and not panel_control.disabled and not panel_control.button_pressed, "Telemetry opt-in before " + family):
				return
			if positions and relaunch:
				if not await verify_retry(family):
					return
				if not await end_attempt(family):
					return
				if not await expect(func(): return panel_control.visible and not panel_control.disabled, "Options restored"):
					return
			panel_control.button_pressed = family == "r6"
		app.start_button.pressed.emit()
		if not await expect(func(): return app.can_send_controls(), family + " Go", 90.):
			return
		if family in ["r6","phantom"]:
			var profile := "engineering" if family == "r6" else ("position" if positions else "compact")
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
		if not await end_attempt(family):
			return
		if positions and family in ["phantom", "r6"]:
			# After the explicit R6 engineering run, Go must revert to recording off.
			if family == "r6":
				if not await expect(func(): return app.can_start_flight() and not panel_control.button_pressed, "R6 one-run recording reset"):
					return
				app.start_button.pressed.emit()
			else:
				if not await verify_retry(family):
					return
			if not await expect(func(): return app.can_send_controls() and app.latest.recording_mode == "position", "Position flight " + family, 120.):
				return
			if not await verify_restart(family):
				return
			if not await end_attempt(family):
				return
			if not await verify_retry(family):
				return
			if not await end_attempt(family):
				return
	print("PASS MERIDIAN INTEGRATION")
	app.request_close()


func end_attempt(family: String) -> bool:
	app.end_button.pressed.emit()
	return await expect(func(): return not app.latest.active and app.flight_command.is_empty(), family + " End")


func verify_retry(family: String) -> bool:
	if not await expect(func(): return app.can_start_flight() and app.position_button.visible and not app.position_button.disabled \
			and app.position_button.text == "Retry" and app.latest.get("last_position") is Dictionary, "Retry visible " + family):
		return false
	var point: Dictionary = app.latest.last_position
	var previous: Variant = app.latest.run_id
	app.position_button.pressed.emit()
	return await expect(func(): return app.can_send_controls() and app.latest.run_id != previous \
			and app.latest.recording_mode == "position" and app.latest.mission.departure == point.xy_m \
			and app.latest.departure_heading_deg == point.heading_deg, "Retry exact position " + family, 120.)


func verify_restart(family: String) -> bool:
	if not await expect(func(): return app.can_manage_flight() and app.latest.observation.t_s > 1.0 \
			and app.position_button.visible and app.position_button.text == "Restart", "Restart visible " + family):
		return false
	var previous: String = app.latest.run_id
	app.position_button.pressed.emit()
	if not await expect(func(): return app.can_send_controls() and app.latest.run_id != previous \
			and app.latest.recording_mode == "position", "Restart acknowledged " + family, 120.):
		return false
	var variant := "r6" if family == "r6" else "phantom-a10d"
	var path := OS.get_environment("VTX_NATIVE_DATA_ROOT").path_join("positions").path_join(variant + ".json")
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return await expect(func(): return saved is Dictionary and saved.position.variant == variant \
			and app.latest.mission.departure == saved.position.xy_m and app.latest.departure_heading_deg == saved.position.heading_deg, "Restart exact position " + family)
