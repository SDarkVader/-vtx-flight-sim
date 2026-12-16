extends SceneTree
## Run against an imported, isolated native project with --headless --script.

class MockBridge extends "res://runtime/bridge.gd":
	var patches: Array[Dictionary] = []
	var pending := {}
	var starts: Array[String] = []
	var pauses: Array[bool] = []
	var ends := 0
	var allowed := false
	var fresh := true

	func _init() -> void:
		scenario = {"start_configuration": "vtol"}

	func inspection_only() -> bool:
		return false

	func can_manage_run() -> bool:
		return allowed

	func accepts_controls() -> bool:
		return allowed

	func has_fresh_snapshot() -> bool:
		return fresh

	func send_controls(patch: Dictionary) -> void:
		patches.append(patch.duplicate(true))

	func field_in_transit(field: String) -> bool:
		return pending.has(field)

	func start_flight(_route: Dictionary = {}, configuration := "") -> bool:
		starts.append(configuration)
		return true

	func pause(paused: bool) -> bool:
		pauses.append(paused)
		return true

	func end_flight() -> bool:
		ends += 1
		return true


class TestCockpit extends "res://main.gd":
	func _ready() -> void:
		# Only the native HUD and input code run; do not start scene rendering or a backend.
		bridge.free()
		bridge = MockBridge.new()
		add_child(bridge)
		world.free()
		add_child(aircraft)
		add_child(camera)
		create_hud()
		set_process(false)
		world_ready = true
		flight_ready = true


var checks: Array[String] = []
var failures: Array[String] = []


func check(passed: bool, name: String) -> void:
	checks.append(name)
	if not passed:
		failures.append(name)
		push_error(name)


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1920, 1080)
	root.add_child(viewport)
	var app := TestCockpit.new()
	viewport.add_child(app)
	for _layout_frame in 5:
		await process_frame
	var extended := [0.52, 0.52, 0.52, 0.52]
	var command := {"leg_extension_m": extended, "collective": 0.4, "booster_throttle": [0.6, 0.6], "stability_mode": "attitude"}
	var ecu := {"fitted": true, "airbrake": "off"}
	var live := {"run_id": "test-1", "active": true, "paused": false, "mode": "live", "authority": "manual",
		"observation": {"leg_extension_m": [0.31, 0.32, 0.33, 0.34], "wing_state": {"left": "locked", "right": "locked"}},
		"rendering_truth": {"command": command, "phantom": {"transition_ecu": ecu}}}
	app.on_view({"active": false, "mode": "inspection", "run_id": null})
	app.bridge.fresh = false
	app.refresh_flight_controls()
	app.handle_action("start_or_pause")
	check(app.start_button.disabled and app.bridge.starts.is_empty(), "A boot pose cannot arm Start after its transport timestamp expires")
	app.bridge.fresh = true
	app.pilot.sample_state(true, 5, {}, {}, {})
	app.departure_picker.select(1)
	app.handle_action("start_or_pause")
	check(app.bridge.starts == ["road"] and app.start_pad_id == 5, "Menu uses the Road setup with the centred controller")
	app.start_button.pressed.emit()
	check(app.bridge.starts.size() == 1, "A repeated start from another input waits for the same command")
	app.on_session_command_finished("/api/mission", "Start rejected")
	check(not app.start_button.disabled and app.flight_command_error == "Start rejected", "A rejected start releases the setup")
	app.departure_picker.select(0)
	app.pilot.sample_state(true, 5, {}, {}, {})
	app.handle_action("start_or_pause")
	check(app.bridge.starts == ["road", "vtol"], "The next attempt sends the changed VTOL setup")
	app.bridge.allowed = true
	app.on_view(live)
	check(app.pause_button.disabled and app.end_button.disabled, "A new pose alone does not unlock the pending start")
	app.on_session_command_finished("/api/mission", "")
	check(app.pilot.pad_armed == root.has_focus(), "The starting pad only arms if the native window has focus")
	app.pause_button.pressed.emit()
	app.handle_action("start_or_pause")
	app.end_button.pressed.emit()
	check(app.bridge.pauses == [true] and app.bridge.ends == 0, "Pause shares one pending command across the button and Xbox Menu")
	app.on_session_command_finished("/api/operator", "Pause rejected")
	check(not app.pause_button.disabled and app.latest.run_id == "test-1", "A rejected pause preserves the active run")
	app.end_button.pressed.emit()
	check(app.bridge.ends == 1 and app.end_button.disabled, "End is available in the normal cockpit")
	app.on_session_command_finished("/api/stop", "End rejected")
	check(not app.end_button.disabled and app.latest.run_id == "test-1", "A rejected End restores the controls")
	app.pilot.sample_state(true, 5, {}, {}, {})
	app.handle_action("arm_pad")
	app.update_hud()
	check(app.pilot.pad_armed and "Armed" in app.pad_status.text, "In-flight arm is reflected on the HUD")
	check("Legs target DOWN" in app.configuration.text and "FL 0.31  FR 0.32  RL 0.33  RR 0.34 m" in app.configuration.text,
			"HUD distinguishes the leg request and four measured extensions")
	app.handle_action("legs")
	check(app.bridge.patches.back() == {"leg_extension_m": [0.0, 0.0, 0.0, 0.0]}, "Leg action uses a four-slider request")
	app.bridge.pending["leg_extension_m"] = true
	var count: int = app.bridge.patches.size()
	app.handle_action("legs")
	check(app.bridge.patches.size() == count, "Pending gear change blocks duplicate toggles")
	app.bridge.pending.clear()

	app.pilot.sample_state(true, 5, {JOY_AXIS_LEFT_X: 0.7, JOY_AXIS_LEFT_Y: 0.6, JOY_AXIS_RIGHT_X: -0.5}, {}, {})
	app.update_controls(0.05)
	check(app.bridge.patches.back().roll > 0 and app.bridge.patches.back().pitch > 0 and app.bridge.patches.back().yaw < 0, "Cockpit sends joint stick inputs")
	app.on_pad_connection(5, false)
	app.update_controls(0.05)
	app.update_hud()
	check(app.bridge.patches.back() == {"roll": 0.0, "pitch": 0.0, "yaw": 0.0} and not app.pilot.pad_armed and "disconnected" in app.pad_status.text,
			"Disconnect neutralizes sticks while retaining both power targets")
	app.pilot.sample_state(true, 5, {JOY_AXIS_LEFT_X: 0.7}, {}, {})
	app.handle_action("arm_pad")
	check(not app.pilot.pad_armed, "A deflected reconnect cannot arm the pad")
	app.pilot.sample_state(true, 5, {}, {}, {})
	app.handle_action("arm_pad")
	app.pilot.sample_state(true, 5, {JOY_AXIS_LEFT_Y: -0.5, JOY_AXIS_TRIGGER_RIGHT: 0.8}, {JOY_BUTTON_RIGHT_SHOULDER: true}, {})
	app.update_controls(0.05)
	app.handle_action("airbrake")
	check(app.rebase_after_airbrake and app.bridge.patches.back() == {"airbrake": "on"}, "Airbrake engagement requests the ECU")
	app.bridge.pending["airbrake"] = true
	app.on_view(live)
	count = app.bridge.patches.size()
	app.update_controls(0.05)
	check(app.rebase_after_airbrake and app.bridge.patches.size() == count, "Held power inputs cannot resend pre-airbrake power while waiting")
	app.bridge.pending.clear()
	command.booster_throttle = [0.0, 0.0]
	command.collective = 0.2
	ecu.airbrake = "on"
	app.on_view(live)
	check(not app.rebase_after_airbrake and is_equal_approx(app.pilot.collective, 0.2) and is_zero_approx(app.pilot.booster), "Pilot demand rebases to the ECU while triggers and bumpers are held")
	app.update_controls(0.05)
	var resumed: Dictionary = app.bridge.patches.back()
	check(float(resumed.collective) < 0.24 and float(resumed.booster_throttle[0]) <= 0.021, "Subsequent held power adjustment starts from ECU demand")
	command.stability_mode = "attitude_vs"
	app.on_view(live)
	app.pilot.sample_state(true, 5, {JOY_AXIS_TRIGGER_LEFT: 0.4, JOY_AXIS_LEFT_Y: -0.5}, {}, {})
	app.update_controls(0.05)
	var descent: Dictionary = app.bridge.patches.back()
	check(descent.get("vertical_speed_m_s", 0.0) < 0.0 and not descent.has("collective"),
			"In V/S mode, the same lever requests descent without changing collective enable")
	app.pilot.sample_state(true, 5, {JOY_AXIS_LEFT_Y: -0.5}, {}, {})
	app.update_controls(0.05)
	check(app.bridge.patches.back() == {"vertical_speed_m_s": 0.0}, "Releasing the V/S lever requests zero vertical speed")
	count = app.bridge.patches.size()
	app.update_controls(0.05)
	check(app.bridge.patches.size() == count, "An untouched V/S lever does not overwrite the cockpit's setpoint")
	# The HUD-only fixture has no pose stream. Exercise both sides of the
	# cockpit camera's measured-pose interlock before checking the label.
	app.handle_action("camera")
	check(app.camera_mode != app.COCKPIT_CAMERA, "A missing pose blocks cockpit entry")
	app.aircraft.pose_ready = true
	app.handle_action("camera")
	app.update_hud()
	check(app.camera_mode == 1 and "Camera " + app.CAMERA_NAMES[1] in app.configuration.text, "Camera change is visible in the HUD")
	app.handle_action("help")
	check(app.options_pause_run_id == live.run_id and not app.developer_studio_open(),
			"The Controls shortcut waits for confirmation that the current flight is paused")
	app.on_session_command_finished("/api/operator", "")
	var paused := live.duplicate(true)
	paused.paused = true
	app.on_view(paused)
	await process_frame
	await process_frame
	var panel: Rect2 = app.help_panel.get_global_rect()
	var bounds := viewport.get_visible_rect()
	check(app.developer_studio_open() and app.help_panel.is_visible_in_tree() and bounds.encloses(panel),
			"The Controls page fits inside the full-screen Options view")
	var escape := InputEventKey.new()
	escape.pressed = true
	escape.physical_keycode = KEY_ESCAPE
	app._input(escape)
	check(not app.developer_studio_open() and app.latest.paused and app.flight_command == "/api/operator",
			"Escape closes Options and awaits confirmation of Resume")
	app.on_session_command_finished("/api/operator", "")
	app.on_view(live)
	app.pilot.sample_state(true, 5, {}, {}, {})
	app.handle_action("arm_pad")
	app.pilot.sample_state(true, 5, {JOY_AXIS_LEFT_Y: -0.6}, {}, {})
	app.update_controls(0.05)
	check(app.bridge.patches.back().get("pitch", 0.0) != 0.0, "The pilot commands pitch before focus is lost")
	app.on_focus_lost()
	check(not app.pilot.pad_armed and app.bridge.patches.back().get("pitch") == 0.0, "Focus loss neutralizes pitch and disarms the pad")
	app.live_vehicle_family = "harpie"
	app.pilot.set_vehicle_family("harpie")
	app.pilot.sample_state(true, 5, {}, {}, {})
	app.handle_action("arm_pad")
	app.pilot.sample_state(true, 5, {}, {JOY_BUTTON_B:true}, {})
	count = app.bridge.patches.size()
	for tick in 4:
		app.update_controls(0.1)
	check(app.bridge.patches.size() == count, "Short B press does not centre Harpie")
	app.update_controls(0.1)
	app.update_controls(0.1)
	check(app.bridge.patches.size() == count + 1 and app.bridge.patches.back() == {"pitch":0.0, "roll":0.0, "yaw":0.0},
		"The cockpit dispatches the Harpie hold once through the manual bridge")
	# This HUD fixture has no Road toolbar. Attach its camera button for the hint check.
	if not is_instance_valid(app.road_camera_button):
		app.road_camera_button = Button.new()
		app.add_child(app.road_camera_button)
	var bindings := app.pilot.DEFAULT_KEY_BINDINGS.duplicate()
	bindings.camera = KEY_U
	app.pilot._activate_key_settings("custom", bindings)
	app.refresh_key_labels()
	var camera_key := app.pilot.key_name("camera")
	check(app.road_camera_button.text == "Exit cockpit · " + camera_key, "Camera hint reflects a custom binding in cockpit")
	app.camera_mode = app.ORBIT_CAMERA
	app.update_road_camera_ui()
	check(app.road_camera_button.text == "Cockpit · " + camera_key, "Orbit retains the remapped cockpit hint")
	app.select_help_device(app.GUIDE_XBOX)
	# Simulate selecting a joystick without assigning any connected device.
	app.pad_setup._device_ids = [999999] as Array[int]
	app.pad_setup._select_device(1)
	check(app.shortcut_identity.text.begins_with("Joystick"), "A joystick is not labelled Xbox")
	app.pad_setup._map_channel(5, JOY_BUTTON_Y, false)
	check(app.help_button.text.ends_with("Button 4"), "The custom help shortcut shows its physical button")
	app.pad_setup._map_channel(3, JOY_AXIS_TRIGGER_RIGHT, true)
	app.pad_setup._map_channel(8, JOY_BUTTON_START, false)
	check(app._shortcut_hint("collective_up", "RT") == "Axis 2"
		and app._shortcut_hint("collective_down", "LT") == app.pilot.key_name("collective_down"),
		"Independent joystick lift channels use their own binding or keyboard fallback")
	check(app._shortcut_hint("start", "Menu") == "Button 7" and app._shortcut_hint("pause", "Menu") == "Button 7",
		"The assigned start and pause button is reflected in both hints")
	app.pad_setup._clear_joystick()
	check(app.help_button.text.ends_with(app.pilot.key_name("help")), "Unassigned joystick help uses the keyboard binding")
	app.pad_setup._select_device(0)
	check(app.shortcut_identity.text.begins_with("Xbox") and app.help_button.text.ends_with("Y"),
		"Automatic Xbox hints return when selected")
	for section: Control in [app.pad_setup._xbox, app.pad_setup._custom]:
		var brake := false
		for label: Label in section.find_children("*", "Label", true, false):
			if "R6" in label.text and "NV" in label.text and "brake" in label.text:
				brake = true
		check(brake, "Calibration explains both right-stick vertical functions")
	print(JSON.stringify({"passed": failures.is_empty(), "window_focused": root.has_focus(), "checks": checks,
		"failures": failures, "help_panel": str(panel), "viewport": str(bounds)}))
	quit(0 if failures.is_empty() else 1)
