extends SceneTree
## Headless Meridian controls and dock fixture. No cockpit, network or physical device.

const Controls = preload("res://flight/road_vehicle_controls.gd")
const Pilot = preload("res://flight/flight_input.gd")
const PanelScript = preload("res://ui/road_vehicle_controls_panel.gd")
const NV := "nevaldi-nv001"
const H := "habilis"
const NV_HELD := {"power": 0.6, "brake": 0.12, "lift": 0.38, "yaw": 0.02, "pitch": 0.3, "roll": -0.42, "mode": false}
const WATER_HELD := {"power": -0.25, "yaw": 0.4, "pitch": -0.2, "roll": 0.1, "mode": false,
	"zero_power": false, "overboost": false, "desaturate_cmg": true, "cmg_mode": "LOCK",
	"wing_sweep_mode": "AUTO", "cradle_mode": "HORIZON-LOCK", "trim_ballast_l": 40.0, "roll_rate_deg_s": 0.0,
	"wing_collective_deg": null, "wing_diff_deg": null, "xtail_pitch_deg": null, "xtail_yaw_deg": null,
	"xtail_roll_deg": null, "depth_hold_m": null}
var checks := 0
var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func near(actual: Variant, target: float, label: String) -> void:
	check(actual != null and is_equal_approx(float(actual), target), label)


func check_road_keys() -> void:
	var mixer := Controls.new()
	var pilot := Pilot.new()
	pilot.set_vehicle_family(NV)
	var held := NV_HELD.duplicate()
	var sample := func(keys: Dictionary) -> void:
		pilot.sample_state(true, -1, {}, {}, keys)
		held.merge(mixer.step(NV, pilot.road_axes(), held, 0.1), true)
	sample.call({})
	sample.call({KEY_W:true, KEY_D:true})
	check(held.power == 1.0 and held.yaw == -1.0 and held.pitch == 0.3, "W drives while D steers")
	sample.call({KEY_W:true, KEY_S:true, KEY_A:true})
	check(held.power == 1.0 and held.brake == 1.0 and held.yaw == 1.0, "Independent drive, brake and steering")
	sample.call({})
	check(held.power == 0.6 and held.brake == 0.0 and held.yaw == 0.0, "Release restores precise drive")
	sample.call({KEY_W:true})
	held.merge(Controls.action_patch(NV, "brakes", held), true)
	sample.call({KEY_W:true})
	check(held.power == 0.0, "Held W cannot undo cut")
	sample.call({})
	check(held.power == 0.0, "W release cannot undo cut")
	sample.call({KEY_W:true})
	held.power = 0.371
	sample.call({})
	near(held.power, 0.371, "Later numeric power wins")
	sample.call({KEY_W:true})
	held.mode = true
	sample.call({KEY_W:true})
	check(held.power == 0.371 and held.pitch == 1.0, "Hover W pitches, road pedal released")
	held.mode = false
	sample.call({KEY_W:true})
	check(held.power == 0.371, "No launch on hover to road")
	sample.call({})
	pilot._activate_key_settings("custom", Pilot.DEFAULT_KEY_BINDINGS.merged({"pitch_up":KEY_I}, true))
	sample.call({KEY_W:true})
	check(held.power == 0.371, "W can be unbound")
	sample.call({KEY_I:true})
	check(held.power == 1.0, "Drive follows keyboard binding")
	pilot.set_keyboard_capture(true)
	sample.call({KEY_I:true})
	check(held.power == 0.371, "Keyboard capture releases drive")


func check_keyboard() -> void:
	var mixer := Controls.new()
	var pilot := Pilot.new()
	pilot.set_vehicle_family(NV)
	var held := NV_HELD.duplicate()
	pilot.sample_state(true, -1, {}, {}, {})
	check(mixer.step(NV, pilot.road_axes(), held, 0.1).is_empty(), "Idle axes preserve slider targets")
	pilot.sample_state(true, -1, {}, {}, {KEY_S:true, KEY_A:true, KEY_R:true, KEY_T:true})
	var patch := mixer.step(NV, pilot.road_axes(), held, 0.1)
	check(patch.get("yaw") == 1.0 and patch.get("brake") == 1.0, "Road A steers left and S brakes")
	near(patch.get("power"), 0.642, "Brake does not cut drive")
	near(patch.get("lift"), 0.422, "Independent lift trim on road")
	check(not patch.has("roll") and not patch.has("pitch"), "Road controls preserve hover trim")
	held.merge(patch, true)
	held.yaw = -0.175
	patch = mixer.step(NV, {}, held, 0.1)
	check(patch == {"brake":0.0}, "Release preserves a newer yaw edit")
	held.merge(patch, true)
	check(mixer.step(NV, {}, held, 0.1).is_empty(), "Release sends one neutral only")
	held.mode = true
	pilot.sample_state(true, -1, {}, {}, {KEY_S:true, KEY_D:true, KEY_Q:true, KEY_J:true, KEY_F:true, KEY_Y:true})
	patch = mixer.step(NV, pilot.road_axes(), held, 0.1)
	check(patch.get("pitch") == -1.0 and patch.get("roll") == 1.0 and patch.get("yaw") == 1.0,
		"Hover pitch down, roll right and yaw left coexist")
	check(patch.get("brake") == 1.0, "Hover J brake is independent")
	near(patch.get("power"), 0.6, "Drive decrease")
	near(patch.get("lift"), 0.38, "Lift decrease")
	held.merge(patch, true)
	pilot.set_keyboard_capture(true)
	patch = mixer.step(NV, pilot.road_axes(), held, 0.1)
	check(patch == {"brake":0.0, "pitch":0.0, "roll":0.0, "yaw":0.0}, "Numeric focus releases occupied axes")
	held.merge(patch, true)
	pilot.set_keyboard_capture(false)
	check(mixer.step(NV, pilot.road_axes(), held, 0.1).is_empty(), "Held keys cannot cross numeric focus")
	check(Controls.action_patch(NV, "legs", held) == {"mode": false}, "Mode changes alone")
	check(Controls.action_patch(NV, "brakes", held) == {"power":0.0}, "Drive cut retains lift")
	check(Controls.action_patch(NV, "airbrake", held) == {"power":0.0, "lift":0.0}, "Emergency cut")
	check(Controls.action_patch(H, "airbrake", WATER_HELD) == {"power":0.0}, "Habilis B cuts throttle")
	pilot.set_vehicle_family(H)
	pilot.sample_state(true, -1, {}, {}, {KEY_W:true, KEY_A:true, KEY_E:true, KEY_R:true})
	patch = mixer.step(H, pilot.road_axes(), WATER_HELD, 0.05)
	check(patch.get("pitch") == 1.0 and patch.get("roll") == -1.0 and patch.get("yaw") == -1.0,
		"Habilis preserves keyboard signs")
	near(patch.get("power"), -0.229, "Habilis reverse to forward")
	check(Controls.edit_patch(H, "power", -2.0, {}) == {"power": -1.0}, "Reverse demand")
	check(Controls.edit_patch(NV, "power", -1.0, {}) == {"power": 0.0}, "Nonnegative drive")
	check(Controls.edit_patch(NV, "lift", 2., {}) == {"lift": 1.0}, "Full lift")
	check(Controls.edit_patch(NV, "lift", NAN, {}).is_empty(), "No invalid lift")
	check(Controls.edit_patch(H, "wing_sweep_mode", "OFF", {}).is_empty(), "No invalid sweep")
	check(Controls.edit_patch(H, "depth_hold_m", 12., {}, {"max_depth_m": 6.4}) == {"depth_hold_m":6.4},
		"Survey bounds depth targets")


func check_devices() -> void:
	# With a -1 endpoint centre and 5% dead zone, raw 0.05 is exactly
	# halfway through the usable travel. Raw 0.0 is slightly below half.
	var profile := Pilot.JoystickProfile.new()
	profile.device = 7
	profile.bind_axis(JOY_AXIS_TRIGGER_RIGHT, 1)
	profile.raw = {1:-1.0}
	check(profile.capture_center(), "Endpoint trigger released")
	var endpoint := Pilot.new()
	endpoint.joystick = profile
	endpoint.sample_state(true, 7, {}, {}, {})
	check(endpoint.arm_pad(), "Arm mapped endpoint at rest")
	profile.raw[1] = 0.0
	near(profile.value(JOY_AXIS_TRIGGER_RIGHT), 0.45 / 0.95, "Raw midpoint after dead zone")
	endpoint.sample_state(true, 7, {JOY_AXIS_TRIGGER_RIGHT:profile.value(JOY_AXIS_TRIGGER_RIGHT)}, {}, {})
	near(endpoint.get_axis_patch(0.1).get("collective"), 0.020, "Raw midpoint mapped and rounded")
	endpoint.set_power_targets(0.0, 0.0)
	profile.raw[1] = 0.05
	near(profile.value(JOY_AXIS_TRIGGER_RIGHT), 0.5, "Half usable endpoint trigger travel")
	endpoint.sample_state(true, 7, {JOY_AXIS_TRIGGER_RIGHT:profile.value(JOY_AXIS_TRIGGER_RIGHT)}, {}, {})
	near(endpoint.get_axis_patch(0.1).get("collective"), 0.021, "Half active travel maps to half rate")
	for mapped in [false, true]:
		var pilot := Pilot.new()
		pilot.set_vehicle_family(NV)
		var mixer := Controls.new()
		var held := NV_HELD.merged({"mode": true}, true)
		if mapped:
			pilot.joystick = Pilot.JoystickProfile.new()
			pilot.joystick.device = 9
			for axis: int in Pilot.JoystickProfile.AXES:
				check(pilot.joystick.bind_axis(axis, axis), "Assign joystick axis")
				pilot.joystick.raw[axis] = 0.0
			check(pilot.joystick.capture_center(), "Capture mapped axis centres")
		pilot.sample_state(true, 9, {JOY_AXIS_RIGHT_Y:0.65}, {}, {})
		check(not pilot.arm_pad(), "Brake must centre before arming")
		pilot.sample_state(true, 9, {}, {}, {})
		check(pilot.arm_pad(), "Neutral controller arms")
		var axes := {JOY_AXIS_LEFT_X:0.575, JOY_AXIS_LEFT_Y:0.3625,
			JOY_AXIS_RIGHT_X:0.7875, JOY_AXIS_RIGHT_Y:0.32, JOY_AXIS_TRIGGER_RIGHT:0.525}
		if mapped:
			pilot.joystick.raw.merge(axes, true)
			for axis: int in axes:
				axes[axis] = pilot.joystick.value(axis)
		pilot.sample_state(true, 9, axes, {JOY_BUTTON_RIGHT_SHOULDER:true}, {})
		var patch := mixer.step(NV, pilot.road_axes(), held, 0.1)
		for key: String in ["roll", "pitch", "yaw", "brake", "power", "lift"]:
			var expected := {"roll": 0.5, "pitch": 0.25, "yaw": -0.75, "brake": 0.2, "power": 0.621, "lift": 0.422}
			near(patch.get(key), expected[key], "Simultaneous proportional " + key)
		held.merge(patch, true)
		pilot.notify_disconnect(9, false)
		patch = mixer.step(NV, pilot.road_axes(), held, 0.1)
		check(not pilot.pad_armed and patch == {"pitch":0., "yaw":0., "roll":0., "brake":0.},
			"Disconnect centres direct inputs and releases increment levers")


func check_panel() -> void:
	var panel := PanelScript.new()
	panel.theme = PanelScript.InstrumentStyle.workspace_theme()
	panel.size.x = 190.0
	root.add_child(panel)
	var pilot := Pilot.new()
	pilot._activate_key_settings("custom", Pilot.DEFAULT_KEY_BINDINGS.merged({"wheel_drive": KEY_I}, true))
	panel.set_key_names(pilot)
	var held := NV_HELD.duplicate()
	var rig := {"max_depth_m":7.0, "speed":4.7, "telemetry":{"rear_drive_torque_nm":55.3,
		"lift_stations_n":[1., 2., 3., 4.], "depth_m":3.123, "thrust_n":401.5}}
	var view := {"meridian_vehicle":rig}
	panel.target_changed.connect(func(field: String, value: Variant, _index: Array) -> void:
		held.merge(Controls.edit_patch(panel._family, field, value, held, rig), true))
	panel.update_view(NV, view, held, true)
	await process_frame
	check(panel._sliders.size() == 6 and "I   Brake" in panel._drive_keys.text, "Six rails and remapped brake")
	check("55.3 Nm" in panel._feedback.text and "4.0 N" in panel._feedback.text, "Actual torque and lifts")
	for key: String in panel._sliders:
		var row: Dictionary = panel._sliders[key]
		row.precision.exact.value = 0.123
		near(held.get(key), 0.123, "Precision editor " + key)
		row.control.value = 0.881
		near(held.get(key), 0.881, "Rail " + key)
	var exact: SpinBox = panel._sliders.lift.precision.exact
	var entry := exact.get_line_edit()
	entry.grab_focus()
	entry.text = "0.314"
	panel.update_view(NV, view, held, true)
	check(entry.text == "0.314", "Active numeric edit survives telemetry")
	entry.text_submitted.emit(entry.text)
	await process_frame
	await process_frame
	near(held.lift, 0.314, "Numeric edit commits on Enter")
	check(not entry.has_focus(), "Enter returns keyboard control to the pilot")
	check(panel.get_combined_minimum_size().x <= 190., "NV dock fits minimum width")
	held.clear()
	held.merge(WATER_HELD)
	panel.update_view(H, view, held, true)
	await process_frame
	check(panel._sliders.size() == 12 and panel._overrides.size() == 6, "Hydro controls and optional targets")
	check("401.5 N" in panel._feedback.text, "Measured Habilis thrust")
	for key: String in panel._overrides:
		var toggle: CheckBox = panel._overrides[key]
		var rail: HSlider = panel._sliders[key].control
		check(not toggle.button_pressed and not rail.editable, key + " starts in auto")
		toggle.button_pressed = true
		panel.update_view(H, view, held, true)
		near(held.get(key), 3.123 if key == "depth_hold_m" else 0., key + " captures initial target")
		rail.value = rail.min_value
		near(held.get(key), rail.min_value, key + " lower limit")
		rail.value = rail.max_value
		near(held.get(key), rail.max_value, key + " upper limit")
		toggle.button_pressed = false
		panel.update_view(H, view, held, true)
		check(held.get(key) == null and not rail.editable, key + " returns to auto")
	for key: String in panel._selectors:
		var options: Array = Controls.HYDRO_MODES[key]
		for i in options.size():
			panel._selectors[key].item_selected.emit(i)
			check(held.get(key) == options[i], "Select " + options[i])
	panel._sliders.pitch.precision.exact.value = -28.5
	panel._sliders.roll.precision.exact.value = 96.
	panel._sliders.roll_rate_deg_s.precision.exact.value = 270.
	near(held.pitch * .25, deg_to_rad(-28.5), "Extended pitch target")
	near(held.roll * .5, deg_to_rad(96.), "Extended bank target")
	near(held.roll_rate_deg_s, 270., "Full spin target")
	panel._switches.zero_power.button_pressed = true
	panel.update_view(H, view, held, true)
	check(held.zero_power and held.power == 0. and not panel._sliders.power.control.editable
		and "ALL POWER OFF" in panel._drive_status.text, "Power fail-safe annunciated")
	panel._switches.zero_power.button_pressed = false
	panel.update_view(H, view, held, true)
	check(not held.zero_power and held.power == 0. and panel._sliders.power.control.editable, "Restore at idle")
	check(panel.get_combined_minimum_size().x <= 190., "Habilis dock fits minimum width")
	var before := held.duplicate()
	panel.update_view(H, view, held, false)
	panel._sliders.power.control.value = 0.5
	panel._switches.overboost.button_pressed = true
	panel._selectors.cmg_mode.item_selected.emit(0)
	panel._overrides.wing_collective_deg.button_pressed = true
	check(held == before, "Paused or unavailable controls cannot submit edits")
	panel.queue_free()
	await process_frame


func run() -> void:
	check_keyboard()
	check_road_keys()
	check_devices()
	await check_panel()
	print("Meridian control checks %d, failures %d" % [checks, failures])
	quit(0 if failures == 0 else 1)
