extends SceneTree
## Headless input fixture. No cockpit scene, network, saved flight or virtual device.

const FlightInput = preload("res://flight/flight_input.gd")
var controls = FlightInput.new()
var failures: Array[String] = []
var checks := 0


func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures.append(label)
		push_error(label)


func near(actual: Variant, expected: float, label: String) -> void:
	check(actual != null and absf(float(actual) - expected) < 0.00001, label)


func button(index: JoyButton, pressed := true, device_id := 3) -> String:
	var event := InputEventJoypadButton.new()
	event.button_index = index
	event.device = device_id
	event.pressed = pressed
	return controls.action_for_event(event)


func key(code: Key, pressed := true, echo := false) -> String:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = pressed
	event.echo = echo
	return controls.action_for_event(event)


func feedback(time_s: float, supported: bool, pitch: float, yaw: float) -> Dictionary:
	return {"run_id": "input-fixture", "active": true, "mode": "live", "authority": "manual",
		"observation": {"t_s": time_s, "weight_on_wheels": supported, "radar_altimeter_m": 4.0,
			"attitude_deg": {"pitch": pitch, "yaw": yaw}, "body_rates_deg_s": {"q": 0.0, "r": 0.0}},
		"rendering_truth": {"command": {"stability_mode": "attitude"}, "phantom": {"transition_ecu": {"airbrake": "off"}}}}


func _initialize() -> void:
	check(FlightInput.is_xbox_mapping(true, "Xbox Wireless Controller", ""), "Standard Bluetooth mapping name is eligible")
	check(FlightInput.is_xbox_mapping(true, "XInput Controller", ""), "Windows XInput mapping name is eligible")
	check(FlightInput.is_xbox_mapping(true, "Gamepad", "Microsoft X-Box One pad"), "SDL raw Xbox name is eligible")
	check(not FlightInput.is_xbox_mapping(true, "vJoy Device", "Virtual Joystick"), "Mapped unrelated joystick is excluded")
	check(not FlightInput.is_xbox_mapping(false, "Xbox Wireless Controller", ""), "Device without a standard mapping is excluded")
	var axes := {
		JOY_AXIS_LEFT_X: 0.575, JOY_AXIS_LEFT_Y: 0.3625, JOY_AXIS_RIGHT_X: -0.7875,
		JOY_AXIS_TRIGGER_RIGHT: 0.525, JOY_AXIS_TRIGGER_LEFT: 0.2875,
	}
	controls.sample_state(true, 3, axes, {JOY_BUTTON_RIGHT_SHOULDER: true}, {})
	check(not controls.arm_pad(), "Held controls at connection must not arm the pad")
	check(controls.get_axis_patch(0.1).is_empty(), "Connected pad must be inert before arming")
	controls.sample_state(true, 3, {}, {}, {})
	check(key(KEY_ENTER) == "start", "Keyboard Enter can start with a disarmed pad")
	key(KEY_ENTER, false)
	check(button(JOY_BUTTON_A).is_empty(), "Disarmed pad cannot issue legs action")
	button(JOY_BUTTON_A, false)
	check(button(JOY_BUTTON_START) == "start_or_pause", "Parked Menu works before arming")
	controls.disarm_pad()
	controls.sample_state(true, 3, {}, {JOY_BUTTON_START: true}, {})
	check(not controls.pad_ready and button(JOY_BUTTON_START).is_empty(), "Holding Menu across pause cannot resume")
	button(JOY_BUTTON_START, false)
	controls.sample_state(true, 3, {}, {}, {})
	check(button(JOY_BUTTON_START) == "start_or_pause", "A fresh Menu press works after release during pause")
	button(JOY_BUTTON_START, false)
	check(controls.arm_pad(), "Centered pad can be explicitly armed")
	controls.sample_state(true, 3, axes, {JOY_BUTTON_RIGHT_SHOULDER: true}, {})
	var patch: Dictionary = controls.get_axis_patch(0.1)
	check(patch.size() == 5, "Joint sample includes all five control channels")
	near(patch.get("pitch"), 0.25, "Pull back for proportional nose-up pitch")
	near(patch.get("roll"), 0.5, "Moving the left stick to the right banks right")
	near(patch.get("yaw"), -0.75, "Left deflection on right thumb yaws left")
	near(patch.get("collective"), 0.011, "Analog triggers independently subtract as held rates")
	near(patch.booster_throttle[0], 0.04, "Right bumper raises both boosters")
	check(patch.booster_throttle[0] == patch.booster_throttle[1], "Common booster pair matches")
	controls.sample_state(true, 3, {JOY_AXIS_LEFT_X: -1, JOY_AXIS_LEFT_Y: -1, JOY_AXIS_RIGHT_X: 1}, {}, {})
	patch = controls.get_axis_patch(0.016)
	check(patch == {"pitch": -1.0, "roll": -1.0, "yaw": 1.0}, "Forward, left bank and nose right reach full demand together")
	controls.sample_state(true, 3, {JOY_AXIS_LEFT_X: 0.149, JOY_AXIS_TRIGGER_RIGHT: 0.049}, {}, {})
	patch = controls.get_axis_patch(0.016)
	check(patch == {"pitch": 0.0, "roll": 0.0, "yaw": 0.0}, "Deadzone drift neutralizes former axes without a thrust command")
	check(controls.get_axis_patch(0.1).is_empty(), "Idle centered pad sends nothing")
	near(controls.collective, 0.0105, "Collective retained on release")
	near(controls.booster, 0.04, "Boosters retained on release")
	controls.sync_demands({"collective": 0.55, "booster_throttle": [0.0, 0.0]})
	controls.sample_state(true, 3, {JOY_AXIS_TRIGGER_LEFT: 1}, {JOY_BUTTON_LEFT_SHOULDER: true}, {})
	patch = controls.get_axis_patch(0.1)
	near(patch.get("collective"), 0.508, "LT decreases from the latest authoritative collective")
	check(not patch.has("booster_throttle"), "LB respects zero boost after ECU change")
	controls.sample_state(true, 3, {JOY_AXIS_TRIGGER_LEFT: 1, JOY_AXIS_TRIGGER_RIGHT: 1},
			{JOY_BUTTON_LEFT_SHOULDER: true, JOY_BUTTON_RIGHT_SHOULDER: true}, {})
	check(controls.get_axis_patch(0.1).is_empty(), "Opposite triggers and bumpers cancel")
	controls.sample_state(true, 3, {}, {}, {})
	controls.sync_demands({"collective": 0.99, "booster_throttle": [0.99, 0.99]})
	controls.sample_state(true, 3, {JOY_AXIS_TRIGGER_RIGHT: 1}, {JOY_BUTTON_RIGHT_SHOULDER: true}, {})
	patch = controls.get_axis_patch(0.1)
	check(patch == {"collective": 1.0, "booster_throttle": [1.0, 1.0]}, "Power is limited to full demand")
	check(controls.get_axis_patch(0.1).is_empty(), "Held at limit does not repeat commands")
	for index in FlightInput.BUTTON_ACTIONS:
		var expected: String = FlightInput.BUTTON_ACTIONS[index]
		check(button(index) == expected, "Mapped button press: " + expected)
		check(button(index).is_empty(), "Holding does not repeat: " + expected)
		check(button(index, false).is_empty(), "Release is silent: " + expected)
	check(button(JOY_BUTTON_A, true, 1).is_empty(), "Unselected device cannot command the aircraft")
	controls.sample_state(true, 3, {}, {JOY_BUTTON_B: true}, {})
	check(button(JOY_BUTTON_B).is_empty(), "A tap does not engage the airbrake")
	for frame in 4:
		check(controls.drain_hold_action(0.1).is_empty(), "Airbrake hold is below threshold")
	check(controls.drain_hold_action(0.1) == "airbrake", "Half-second hold triggers airbrake")
	check(controls.drain_hold_action(0.1).is_empty(), "Airbrake action fires once per hold")
	button(JOY_BUTTON_B, false)
	check(controls.drain_hold_action(0.01).is_empty(), "A quick re-press starts a new airbrake hold")
	controls.sample_state(true, 3, {JOY_AXIS_RIGHT_X: 0.575}, {}, {KEY_W: true})
	patch = controls.get_axis_patch(0.016)
	near(patch.get("yaw"), 0.5, "Pad yaw works alongside keyboard")
	near(patch.get("pitch"), 0.34, "W retains the native keyboard pitch demand")
	controls.notify_disconnect(3, false)
	patch = controls.get_axis_patch(0.016)
	check(patch == {"yaw": 0.0}, "Disconnect immediately releases pad yaw and keeps keyboard pitch")
	near(controls.booster, 1.0, "Disconnect preserves booster setting")
	controls.sample_state(true, 3, {JOY_AXIS_RIGHT_X: 1}, {}, {})
	check(not controls.arm_pad(), "Axis held over disconnect cannot re-arm")
	patch = controls.get_axis_patch(0.016)
	check(patch == {"pitch": 0.0}, "Keyboard release still neutralizes pitch")
	controls.sample_state(true, 3, {}, {}, {})
	check(not controls.pad_armed and controls.get_axis_patch(0.016).is_empty(), "Reconnected pad remains unarmed until instructed")
	check(controls.arm_pad(), "Explicit centered re-arm succeeds")
	controls.set_yaw_feedback(feedback(0.0, true, 0.0, 0.0))
	controls.sample_state(true, 3, {JOY_AXIS_LEFT_Y: -1}, {}, {KEY_E: true})
	controls.get_axis_patch(0.016)
	controls.sample_state(false, 3, {JOY_AXIS_LEFT_Y: -1}, {}, {KEY_E: true})
	patch = controls.get_axis_patch(0.016)
	check(patch == {"pitch": 0.0, "yaw": 0.0}, "Focus loss neutralizes both input sources")
	check(button(JOY_BUTTON_Y).is_empty() and key(KEY_C).is_empty(), "Background input cannot invoke actions")
	controls.sample_state(true, -1, {}, {}, {})
	controls.sample_state(true, -1, {}, {}, {KEY_S: true, KEY_A: true, KEY_Q: true, KEY_F: true, KEY_Y: true})
	patch = controls.get_axis_patch(0.1)
	check(patch.size() == 5, "Keyboard-only sample preserves all five channels")
	near(patch.get("roll"), -0.46, "Keyboard roll limit")
	near(patch.get("pitch"), -0.34, "Keyboard pitch limit")
	near(patch.get("yaw"), -0.40, "Keyboard yaw limit")
	near(patch.get("collective"), 0.958, "F reduces collective at its existing rate")
	near(patch.booster_throttle[1], 0.96, "Y reduces boosters at their existing rate")
	for action: String in FlightInput.DEFAULT_KEY_BINDINGS:
		var code: Key = FlightInput.DEFAULT_KEY_BINDINGS[action]
		if action in FlightInput.AXIS_ACTIONS:
			check(key(code).is_empty(), "Held axis is sampled separately: " + action)
		else:
			check(key(code) == action, "Keyboard equivalent: " + action)
		check(key(code, true, true).is_empty(), "OS repeat is silent: " + action)
		check(key(code, false).is_empty(), "Key release is silent: " + action)
	controls.sample_state(true, -1, {}, {}, {})
	controls.get_axis_patch(0.016)
	controls.sample_state(true, -1, {}, {}, {KEY_SPACE: true, KEY_J: true})
	patch = controls.get_axis_patch(0.016, true, true)
	near(patch.get("pitch"), 0.70, "Runway rotation requests the verified pitch demand")
	check(patch.get("wheel_drive") == [1.0, 1.0, 1.0, 1.0], "Held wheel drive commands four tyres")
	controls.set_pitch_feedback(feedback(1.0, false, 8.0, 0.0))
	controls.sample_state(true, -1, {}, {}, {})
	patch = controls.get_axis_patch(0.016, false, true)
	near(controls.pitch_hold_angle_deg, 8.0, "Space release captures the measured airborne pitch")
	check(not patch.has("pitch") and patch.get("wheel_drive") == [0.0, 0.0, 0.0, 0.0], "Leaving ground releases drive without a pitch step")
	controls.set_pitch_feedback(feedback(1.1, false, 7.8, 0.0))
	patch = controls.get_axis_patch(0.1, false, true)
	check(patch.get("pitch", 0.0) > 0.70 and patch.pitch <= 0.718, "Measured pitch error slews through the existing attitude channel")
	controls.set_manual_pitch(0.60)
	near(controls.get_axis_patch(0.016).get("pitch"), 0.60, "Manual pitch takes ownership of the command")
	check(controls.pitch_hold_angle_deg == null and not controls.get_axis_patch(0.016).has("pitch"), "Slider demand remains set after takeover")
	controls.set_yaw_feedback(feedback(1.1, false, 7.8, 0.0))
	controls.sample_state(true, -1, {}, {}, {KEY_E: true})
	patch = controls.get_axis_patch(0.016)
	near(controls.yaw_trim_heading_deg, 92.0, "One airborne E press selects the next heading")
	check(patch.get("yaw", 0.0) > 0.0, "Airborne heading correction requests nose-right yaw")
	controls.sample_state(true, -1, {}, {}, {})
	controls.get_axis_patch(0.016)
	near(controls.yaw_trim_heading_deg, 92.0, "Airborne heading holds after key release")
	check_calibration()
	check_opt_in_joystick()
	print(JSON.stringify({"test": "injected_godot_input", "checks": checks, "failures": failures}))
	quit(0 if failures.is_empty() else 1)


func check_calibration() -> void:
	var pad := FlightInput.new()
	var cal := pad.calibration
	near(cal.stick(JOY_AXIS_RIGHT_X, {JOY_AXIS_RIGHT_X: 0.575}), 0.5, "Fresh profiles keep Meridian linear steering")
	cal.yaw_curve = 1.7
	cal.assign(2, JOY_AXIS_RIGHT_Y)
	cal.inverted[2] = true
	check(cal.mapping == [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y, JOY_AXIS_RIGHT_Y, JOY_AXIS_RIGHT_X],
		"All four logical axes stay independent after an assignment")
	near(cal.stick(JOY_AXIS_RIGHT_X, {JOY_AXIS_RIGHT_Y: 0.575}), -pow(0.5, 1.7), "Mapped inverted nonlinear steering")
	near(cal.stick(JOY_AXIS_RIGHT_X, {JOY_AXIS_RIGHT_Y: -1.0}), 1.0, "Curves preserve the end stop")
	cal.swap_triggers = true
	near(cal.trigger(JOY_AXIS_TRIGGER_RIGHT, {JOY_AXIS_TRIGGER_LEFT: 0.525}), 0.5, "Swapped triggers retain their range")
	pad.sample_state(true, 1, {0:0.01, 1:0.01, 2:-0.01, 3:-0.02}, {}, {})
	check(pad.calibrate_center(), "Capture a small physical centre offset")
	cal.begin_range()
	pad.sample_state(true, 1, {0:1.0, 1:1.0, 2:1.0, 3:1.0}, {}, {})
	check(not cal.finish_range() and cal.low[0] == -1.0, "A partial sweep cannot replace previous travel")
	cal.begin_range()
	pad.sample_state(true, 1, {0:-0.85, 1:-0.8, 2:-0.9, 3:-0.95}, {}, {})
	pad.sample_state(true, 1, {0:0.75, 1:0.8, 2:0.9, 3:0.95}, {}, {})
	check(cal.finish_range(), "Capture both endpoints of each physical axis")
	near(cal.stick(JOY_AXIS_LEFT_X, {JOY_AXIS_LEFT_X:0.75}), 1.0, "Short physical travel reaches full command")
	cal.reset_defaults()
	cal.full_keys = true
	pad.sample_state(true, -1, {}, {}, {KEY_W:true, KEY_A:true, KEY_E:true})
	check(pad.get_axis_patch(0.05) == {"pitch":1.0, "roll":-1.0, "yaw":1.0}, "Optional full-travel keyboard combination")


func check_opt_in_joystick() -> void:
	var pilot := FlightInput.new()
	var profile := FlightInput.JoystickProfile.new()
	profile.device = 7
	pilot.joystick = profile
	pilot.sample_state(true, 7, {}, {}, {})
	check(not pilot.arm_pad() and profile.buttons.is_empty() and profile.axes.is_empty(), "No implicit joystick mapping")
	check(profile.bind_axis(JOY_AXIS_LEFT_X, 2) and not profile.bind_axis(JOY_AXIS_LEFT_Y, 2),
		"Duplicate physical axes cannot silently share a command")
	check(profile.bind_axis(JOY_AXIS_TRIGGER_RIGHT, 1) and profile.bind_button(JOY_BUTTON_A, 4)
		and not profile.bind_button(JOY_BUTTON_X, 4), "Assign lift and a separate button")
	profile.raw = {1:-1.0, 2:0.5}
	check(not profile.capture_center(), "Do not learn a deflected centre")
	profile.raw[2] = 0.0
	check(profile.capture_center(), "Capture a centred stick and released endpoint trigger")
	pilot.sample_state(true, 7, {}, {}, {})
	check(pilot.arm_pad(), "Explicit arm from neutral")
	profile.raw = {1:0.0, 2:0.575}
	profile.reversed[JOY_AXIS_LEFT_X] = true
	var axes := {JOY_AXIS_LEFT_X:profile.value(JOY_AXIS_LEFT_X), JOY_AXIS_TRIGGER_RIGHT:profile.value(JOY_AXIS_TRIGGER_RIGHT)}
	pilot.sample_state(true, 7, axes, {}, {KEY_W:true})
	var command := pilot.get_axis_patch(0.1)
	near(command.get("pitch"), 0.34, "Keyboard and joystick remain simultaneous")
	near(command.get("roll"), -0.5, "Joystick inversion retains analogue magnitude")
	# A released trigger at -1 with a 5% dead zone reaches half useful travel at +0.05.
	near(axes[JOY_AXIS_TRIGGER_RIGHT], 0.45 / 0.95, "Trigger centre accounts for its dead zone")
	near(command.get("collective"), 0.020, "Physical midpoint uses calibrated travel, rounded to 0.001")
	profile.raw[1] = 0.05
	axes[JOY_AXIS_TRIGGER_RIGHT] = profile.value(JOY_AXIS_TRIGGER_RIGHT)
	near(axes[JOY_AXIS_TRIGGER_RIGHT], 0.5, "Half of usable trigger travel")
	pilot.collective = 0.0
	pilot.sample_state(true, 7, axes, {}, {KEY_W:true})
	command = pilot.get_axis_patch(0.1)
	near(command.get("collective"), 0.021, "Endpoint trigger maps to a proportional rate")
	profile.raw[1] = 1.0
	near(profile.value(JOY_AXIS_TRIGGER_RIGHT), 1.0, "Full trigger range remains available")
	profile.raw[1] = 0.0
	var press := InputEventJoypadButton.new()
	press.device = 7
	press.button_index = JOY_BUTTON_A
	press.pressed = true
	check(pilot.action_for_event(press).is_empty(), "Unassigned physical A is silent")
	press.button_index = JOY_BUTTON_BACK
	check(pilot.action_for_event(press) == "legs", "Physical button 4 reaches its configured logical function")
	pilot.sample_state(false, 7, {}, {}, {})
	pilot.sample_state(true, 7, axes, {}, {})
	check(not pilot.pad_armed and not pilot.arm_pad(), "Held axes across focus loss cannot re-arm")
	pilot.notify_disconnect(7, false)
	pilot.notify_disconnect(7, true)
	check(pilot.pad_id == -1 and profile.device == -1 and not pilot.arm_pad(), "Reconnect requires selection")
	check(profile.bind_axis(JOY_AXIS_LEFT_X, -1) and profile.value(JOY_AXIS_LEFT_X) == 0.0, "Unassign an axis")
	check(pilot.calibration.mapping == [0,1,2,3] and pilot.calibration.yaw_curve == 1.0, "Xbox settings remain separate")
