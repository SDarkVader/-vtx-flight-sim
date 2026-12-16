extends SceneTree
## Offline sampler, mixer and Controls panel. No hardware, bridge or cockpit.
const Pilot = preload("res://flight/flight_input.gd")
const Controls = preload("res://flight/road_vehicle_controls.gd")
const Steering = preload("res://flight/steering_response.gd")
const R6Yaw = preload("res://flight/r6_manual_yaw.gd")
const SteeringPanel = preload("res://ui/vehicle_steering.gd")
const NV := "nevaldi-nv001"
const R6 := {"tilt_deg": [[0.,0.],[0.,0.],[0.,0.],[0.,0.]],
	"cabin_deg": [1.,2.,3.], "collective_deg": [5.,5.,5.,5.], "engine": 0.6}
var checks := 0
var failures := 0
var path := "user://steering-probe-%d-%d.cfg" % [OS.get_process_id(), Time.get_ticks_usec()]


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func near(actual: Variant, expected: float, label: String) -> void:
	check(actual != null and absf(float(actual) - expected) < 1e-8, label)


func curves() -> void:
	for percent: int in range(Steering.MINIMUM, Steering.MAXIMUM + 1):
		var gain := Steering.gain(percent)
		var valid := Steering.shape(-1., gain) == -1. and Steering.shape(0., gain) == 0. and Steering.shape(1., gain) == 1.
		var previous := 0.
		for i in range(1, 1001):
			var axis := i / 1000.
			var shaped := Steering.shape(axis, gain)
			valid = valid and shaped > previous and Steering.shape(-axis, gain) == -shaped
			if i < 1000:
				valid = valid and signf(shaped - axis) == signi(percent - 100)
			previous = shaped
		check(valid, "Symmetric response, exact endpoints and strictly increasing travel at %d%%" % percent)
	for bad: Variant in [null, false, NAN, INF, -1, 24, 201, "80"]:
		check(Steering.gain(bad) == 1., "Invalid sensitivity has no effect")


func profiles() -> void:
	var settings := Steering.new(path)
	settings.load_profile()
	var expected := {}
	for family: String in Steering.FAMILIES:
		check(settings.percent(family) == 100, "Default " + family)
		var value := 32 + 27 * expected.size()
		check(settings.save_vehicle(family, value) == OK, "Save " + family)
		expected[family] = value
	check(settings.save_vehicle("unknown", 75) == ERR_INVALID_PARAMETER, "Reject unsupported family")
	check(settings.save_vehicle("r6", 24) == ERR_INVALID_PARAMETER and settings.save_vehicle("r6", 201) == ERR_INVALID_PARAMETER,
		"Reject out-of-bounds writes")
	var restored := Steering.new(path)
	restored.load_profile()
	for family: String in expected:
		check(restored.percent(family) == expected[family], "Independent restored setting " + family)
	var config := ConfigFile.new()
	config.load(path)
	config.set_value("percent", "r6", "high")
	config.set_value("percent", NV, 1000)
	config.set_value("percent", "harpie", -10)
	config.save(path)
	restored.load_profile()
	for family: String in expected:
		check(restored.percent(family) == (100 if family in ["r6", NV, "harpie"] else expected[family]), "Isolate bad " + family)
	config.set_value("steering", "version", 2)
	config.save(path)
	var before := FileAccess.get_sha256(path)
	check(restored.save_vehicle("phantom", 80) == ERR_INVALID_DATA and restored.percent("phantom") == expected.phantom
		and FileAccess.get_sha256(path) == before, "Failed write retains active setting and unsupported profile")
	restored.load_profile()
	check(restored.percent("phantom") == 100, "Unsupported profile ignored")
	config.set_value("steering", "version", "1")
	config.save(path)
	restored.load_profile()
	check(restored.percent("phantom") == 100, "Malformed version ignored")
	DirAccess.remove_absolute(path)


func configured(family: String, percent: int) -> Pilot:
	var pilot := Pilot.new()
	pilot.set_vehicle_family(family)
	pilot.steering = Steering.new(path)
	check(pilot.save_steering(family, percent) == OK, "Configure " + family)
	pilot.sample_state(true, 8, {}, {}, {})
	check(pilot.arm_pad(), "Arm " + family)
	return pilot


func calibrated() -> void:
	var legacy := path + ".legacy"
	var cfg := ConfigFile.new()
	cfg.set_value("pad", "version", 1)
	cfg.set_value("map", "2", JOY_AXIS_RIGHT_Y)
	cfg.set_value("invert", "2", true)
	cfg.set_value("high", "3", 0.8)
	cfg.save(legacy)
	var before := FileAccess.get_sha256(legacy)
	var pilot := configured("harpie", 100)
	pilot.calibration.load_profile(legacy)
	pilot.sample_state(true, 8, {JOY_AXIS_RIGHT_Y: 0.46}, {}, {})
	var raw := -pow(0.5, 1.7)
	near(pilot.axis_monitor().yaw, raw, "Older v1 remap, inversion, travel and steering exponent")
	var mix := Controls.new()
	near(mix.step("harpie", pilot.road_axes(), {}, .05).get("yaw"), raw, "Unchanged default response")
	check(pilot.save_steering("harpie", 50) == OK and not pilot.pad_armed and not pilot.arm_pad(),
		"Changing the active vehicle disarms a held controller")
	pilot.sample_state(true, 8, {}, {}, {})
	check(pilot.arm_pad(), "Re-arm at centre")
	pilot.sample_state(true, 8, {JOY_AXIS_RIGHT_Y: 0.46}, {}, {})
	near(mix.step("harpie", pilot.road_axes(), {}, .05).get("yaw"), raw / (2. - absf(raw)), "Curve follows calibration once")
	check(FileAccess.get_sha256(legacy) == before and pilot.calibration.mapping == [0,1,3,2], "Legacy file and map preserved")
	DirAccess.remove_absolute(legacy)
	var joystick := Pilot.JoystickProfile.new()
	joystick.device = 7
	joystick.bind_axis(JOY_AXIS_RIGHT_X, 1)
	joystick.bind_button(JOY_BUTTON_A, 4)
	joystick.raw[1] = 0.
	joystick.reversed[JOY_AXIS_RIGHT_X] = true
	joystick.curve = 2.
	pilot.joystick = joystick
	check(joystick.capture_center(), "Joystick neutral")
	pilot.sample_state(true, 7, {}, {}, {})
	check(pilot.arm_pad(), "Arm mapped joystick")
	joystick.raw[1] = .575
	pilot.sample_state(true, 7, {JOY_AXIS_RIGHT_X: joystick.value(JOY_AXIS_RIGHT_X)}, {}, {KEY_W: true})
	var patch := mix.step("harpie", pilot.road_axes(), {}, .05)
	near(patch.get("yaw"), -1./7., "Mapped joystick inversion and device curve applied exactly once")
	near(patch.get("pitch"), 1., "Simultaneous keyboard pitch")
	var press := InputEventJoypadButton.new()
	press.device = 7
	press.button_index = JOY_BUTTON_BACK
	press.pressed = true
	check(pilot.action_for_event(press) == "cycle_posture", "Mapped button still works")
	pilot.notify_disconnect(7, false)
	check(mix.step("harpie", pilot.road_axes(), patch, .05).get("yaw") == 0., "Disconnect returns neutral")


func phantom() -> void:
	var pilot := configured("phantom", 50)
	pilot.sample_state(true, 8, {JOY_AXIS_RIGHT_X: .575, JOY_AXIS_LEFT_X: .575}, {}, {KEY_R:true})
	var patch := pilot.get_axis_patch(.1)
	near(patch.get("yaw"), .333, "Phantom calibrated response at existing wire precision")
	check(patch.roll == .5 and patch.collective == .042, "Phantom power and roll unchanged")
	pilot.sample_state(true, 8, {JOY_AXIS_RIGHT_X: -1.}, {}, {})
	near(pilot.get_axis_patch(.1).get("yaw"), -1., "Phantom full reversal")
	pilot.sample_state(true, 8, {}, {}, {})
	check(pilot.get_axis_patch(.1) == {"yaw": 0.} and pilot.get_axis_patch(.1).is_empty(), "One neutral on release")
	var observation := {"t_s": 1., "weight_on_wheels": false, "radar_altimeter_m": 10.,
		"attitude_deg": {"yaw": 0.}, "body_rates_deg_s": {"r": 0.}, "stability_mode": "attitude"}
	pilot.set_yaw_feedback({"active":true, "run_id":"probe", "mode":"live", "authority":"manual", "observation":observation})
	pilot.sample_state(true, 8, {}, {}, {KEY_E:true})
	pilot.get_axis_patch(.1)
	near(pilot.yaw_trim_heading_deg, 91., "Phantom heading increment")
	pilot.get_axis_patch(.1)
	near(pilot.yaw_trim_heading_deg, 91.375, "Phantom heading slew")
	pilot.sample_state(true, 8, {}, {}, {})
	check(pilot.get_axis_patch(.1).is_empty(), "Heading correction unchanged when the key releases")
	# Just above the existing takeover threshold but below that threshold
	# after the response curve. The original deflection still takes priority.
	pilot.sample_state(true, 8, {JOY_AXIS_RIGHT_X: .15 + .85 * .000015}, {}, {})
	pilot.get_axis_patch(.1)
	check(pilot.yaw_trim_heading_deg == null, "Small manual stick deflection still releases trim")
	pilot.calibration.full_keys = true
	pilot.sample_state(true, 8, {}, {}, {KEY_Q:true})
	check(pilot.get_axis_patch(.1).yaw == -1. and pilot.yaw_trim_heading_deg == null, "Full-travel Phantom keys")


func argon() -> void:
	var pilot := configured("r6", 50)
	pilot.sample_state(true, 8, {JOY_AXIS_RIGHT_X:.575}, {JOY_BUTTON_RIGHT_SHOULDER:true}, {KEY_R:true})
	var mix := Controls.new()
	var patch := mix.step("r6", pilot.road_axes(), R6, .1)
	near(patch.tilt_deg[0][0], -.15, "R6 bumper yaw rate")
	near(patch.tilt_deg[0][1], .15, "R6 translation remains linear")
	near(patch.collective_deg[0], 5.24, "R6 collective unchanged")
	var heading := R6Yaw.new()
	var obs := {"attitude_xyz_deg":[0.,0.,0.], "gyro_world_deg_s":[0.,0.,0.], "t_s":0.}
	heading.mix(obs, {}, R6, .1, null)
	obs.t_s = .1
	heading.mix(obs, pilot.road_axes(), R6, .1, null)
	near(heading.target, -.4, "R6 heading input scales only the turn rate")
	var direct := mix.direct_fan_step(pilot.road_axes(true), R6, .1, 1)
	near(direct.cabin_deg[2], 60., "R6 direct fan cabin yaw")
	near(direct.engine, .64, "R6 governor remains independent")
	pilot.sample_state(true, 8, {JOY_AXIS_RIGHT_X:-1.}, {}, {})
	near(mix.direct_fan_step(pilot.road_axes(true), R6, .1, 1).cabin_deg[2], -180., "R6 cabin endpoint")


func road_and_water() -> void:
	var mix := Controls.new()
	var pilot := configured(NV, 50)
	var axes := {JOY_AXIS_RIGHT_X:.3625, JOY_AXIS_LEFT_X:.3625, JOY_AXIS_LEFT_Y:-.575, JOY_AXIS_TRIGGER_RIGHT:.525}
	var held := {"power":.4, "brake":0., "lift":.5, "yaw":0., "pitch":0., "roll":0., "mode":false}
	pilot.sample_state(true, 8, axes, {JOY_BUTTON_RIGHT_SHOULDER:true}, {})
	var patch := mix.step(NV, pilot.road_axes(), held, .1)
	near(patch.get("yaw"), -1./3., "NV road yaw shaped after combining sticks")
	near(patch.get("power"), .421, "NV simultaneous drive")
	near(patch.get("lift"), .542, "NV independent lift")
	near(patch.get("brake"), .5, "NV proportional braking")
	held.merge(patch, true)
	pilot.sample_state(true, 8, {JOY_AXIS_LEFT_X:-.3625, JOY_AXIS_RIGHT_X:.3625}, {}, {})
	patch = mix.step(NV, pilot.road_axes(), held, .1)
	check(patch == {"yaw":0., "brake":0.}, "NV opposing inputs cancel")
	held.merge(patch, true)
	held.mode = true
	pilot.sample_state(true, 8, axes, {}, {})
	patch = mix.step(NV, pilot.road_axes(), held, .1)
	near(patch.get("yaw"), -1./7., "NV hover yaw")
	near(patch.get("roll"), .25, "NV hover roll excluded from steering")
	held.merge(patch, true)
	held.yaw = 0.174
	pilot.sample_state(true, 8, {}, {}, {})
	check(not mix.step(NV, pilot.road_axes(), held, .1).has("yaw"), "Release preserves newer exact yaw edit")
	pilot = configured("habilis", 200)
	pilot.sample_state(true, 8, {JOY_AXIS_RIGHT_X:-.575, JOY_AXIS_LEFT_X:.575}, {}, {})
	patch = mix.step("habilis", pilot.road_axes(), {}, .1)
	near(patch.get("yaw"), 2./3., "Habilis sign and increased sensitivity")
	near(patch.get("roll"), .5, "Habilis roll preserved")
	check(Controls.edit_patch("habilis", "xtail_yaw_deg", -12.31, {}) == {"xtail_yaw_deg":-12.31}, "Exact Habilis X-tail target")
	pilot = configured("ricochet", 25)
	var limits := {"rudder_deg":{"min":-12., "max":20.}}
	for raw: float in [-1., -.575, .575, 1.]:
		pilot.sample_state(true, 8, {JOY_AXIS_RIGHT_X:raw}, {}, {})
		var rudder := mix.step("ricochet", pilot.road_axes(), {}, .05, null, limits)
		near(rudder.get("rudder_deg"), {-1.:-12., -.575:-2.4, .575:4., 1.:20.}[raw], "Asymmetric Ricochet rudder")


func panel() -> void:
	var pilot := configured(NV, 100)
	var ui := SteeringPanel.new()
	ui.theme = SteeringPanel.Style.workspace_theme()
	root.add_child(ui)
	ui.setup(pilot)
	await process_frame
	check(ui._vehicles.item_count == 6 and ui._vehicles.selected == Steering.FAMILIES.find(NV), "Panel follows active family")
	check(ui.get_combined_minimum_size().x <= 520, "Panel fits a narrow Controls page")
	ui._vehicles.item_selected.emit(Steering.FAMILIES.find("harpie"))
	ui._rail.value = 42
	var row := ui._rail.get_parent()
	row.get_child(2).pressed.emit()
	check(ui._rail.value == 43 and not ui._save.disabled, "Single-percent step")
	ui._save.pressed.emit()
	check(pilot.steering.percent("harpie") == 43 and pilot.steering.percent(NV) == 100 and pilot.pad_armed
		and pilot.vehicle_family() == NV, "Saving an inactive profile does not switch or disarm the current vehicle")
	ui.hide()
	ui.show()
	check(ui._rail.value == 100 and ui._save.disabled, "Panel restores the current vehicle on reopen")
	ui._rail.value = -1
	check(ui._rail.value == 25, "Minimum")
	ui._rail.value = 999
	check(ui._rail.value == 200, "Maximum")
	ui._save.pressed.emit()
	check(not pilot.pad_armed and pilot.steering.percent(NV) == 200, "Active save disarms")
	row.get_child(4).pressed.emit()
	ui._save.pressed.emit()
	var fresh := Steering.new(path)
	fresh.load_profile()
	check(fresh.percent(NV) == 100 and fresh.percent("harpie") == 43, "Reset one vehicle and reload")
	pilot.steering = fresh
	pilot.set_vehicle_family("harpie")
	check(pilot.road_axes().get("steering_percent") == 43, "Family change activates the saved profile")
	pilot.set_vehicle_family(NV)
	check(not pilot.road_axes().has("steering_percent"), "Default family retains original input shape")
	ui.queue_free()
	await process_frame


func direct_override() -> void:
	var mix := Controls.new()
	var state := R6.duplicate(true)
	var diagonal := {"roll":1., "pitch":1., "yaw":.5}
	state.merge(mix.direct_fan_step(diagonal, state, .1, 2), true)
	near(state.tilt_deg[2][0], sqrt(200.), "F3 at diagonal limit")
	state.tilt_deg[2][0] = 7.
	state.cabin_deg[2] = 16.
	var released := mix.direct_fan_step({}, state, .1, -1)
	check(not released.has("cabin_deg") and released.get("tilt_deg", state.tilt_deg)[2] == [7., 0.], "Release respects newer F3 and cabin adjustments")
	state.merge(released, true)
	check(mix.direct_fan_step({}, state, .1, -1).is_empty(), "Release does not repeat")
	state.merge(mix.direct_fan_step(diagonal, state, .1, 2), true)
	state.tilt_deg[2][0] = -5.
	state.merge(mix.direct_fan_step({"roll":1.}, state, .1, 2), true)
	check(state.tilt_deg[2] == [-5., 0.], "Pitch release leaves the trimmed roll axis alone")
	state.merge(mix.direct_fan_step(diagonal, state, .1, 0), true)
	state.merge(mix.direct_fan_step({}, state, .1, 1), true)
	check(state.tilt_deg[0] == [0., 0.] and state.tilt_deg[2] == [-5., 0.] and state.cabin_deg[2] == 0., "Fan change recentres only owned axes")


func run() -> void:
	direct_override()
	curves()
	profiles()
	calibrated()
	phantom()
	argon()
	road_and_water()
	await panel()
	DirAccess.remove_absolute(path)
	print("Vehicle steering checks %d, failures %d" % [checks, failures])
	quit(0 if failures == 0 else 1)
