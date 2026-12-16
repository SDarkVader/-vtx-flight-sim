extends SceneTree

const Controls = preload("res://flight/road_vehicle_controls.gd")
const FlightInput = preload("res://flight/flight_input.gd")
var failures := 0


func _initialize() -> void:
	run.call_deferred()


func check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		push_error(label)


func close_list(actual: Array, expected: Array) -> bool:
	if actual.size() != expected.size():
		return false
	for i in expected.size():
		if not is_equal_approx(float(actual[i]), float(expected[i])):
			return false
	return true


func run() -> void:
	var controls := Controls.new()
	var r6 := {"engine": 1.0, "collective_deg": [10.0, 10.0, 10.0, 10.0],
		"tilt_deg": [[0.0, 0.0], [0.0, 0.0], [0.0, 15.0], [0.0, 0.0]],
		"cabin_deg": [4.0, -7.0, 8.0], "cabin_level": true}
	var pilot := FlightInput.new()
	pilot.set_vehicle_family("r6")
	pilot.sample_state(true, -1, {}, {}, {})
	pilot.sample_state(true, -1, {}, {}, {KEY_R: true, KEY_W: true, KEY_D: true, KEY_E: true, KEY_UP: true, KEY_RIGHT: true})
	var mix := controls.step("r6", pilot.road_axes(), r6, 0.05)
	check(close_list(mix.collective_deg, [10.06, 10.18, 10.18, 10.06]),
		"R6 keyboard collective uses the Road per-fan E/N/W/S mix")
	check(close_list(mix.tilt_deg[0], [0.0, 0.15]) and close_list(mix.tilt_deg[1], [0.15, 0.0])
		and close_list(mix.tilt_deg[2], [0.3, 15.15]) and close_list(mix.tilt_deg[3], [0.15, 0.3]),
		"R6 arrows and yaw combine against the held tilt values")
	var cockpit := controls.step("r6", {"pitch": 1.0, "translate_x": 1.0}, r6, 0.05, 90.0)
	check(close_list(cockpit.collective_deg, [9.94, 10.0, 10.06, 10.0])
		and close_list(cockpit.tilt_deg[0], [0.0, 0.15]), "R6 rotates cockpit input by measured cabin heading")
	check(controls.step("r6", {"pitch": 1.0}, r6, 0.05, NAN).is_empty()
		and controls.step("r6", {}, r6, 0.1).is_empty(), "No new R6 command without input or a valid cockpit heading")
	var toggle := InputEventKey.new()
	toggle.physical_keycode = KEY_X
	toggle.pressed = true
	check(pilot.action_for_event(toggle) == "toggle_engine" and pilot.action_for_event(toggle).is_empty(),
		"The Road X engine toggle triggers only once per press")
	var feather := InputEventKey.new()
	feather.physical_keycode = KEY_SPACE
	feather.pressed = true
	check(pilot.action_for_event(feather) == "feather"
		and Controls.action_patch("r6", "feather", r6) == {"engine": 0.0, "collective_deg": [0.0, 0.0, 0.0, 0.0]},
		"Road Space cuts shaft power and collective while retaining tilt and cabin targets")
	pilot.sample_state(true, 3, {JOY_AXIS_RIGHT_Y: 0.8}, {}, {})
	check(not pilot.arm_pad(), "R6 controller arming also checks the otherwise unused right-stick vertical axis")
	pilot.sample_state(true, 3, {}, {}, {})
	check(pilot.arm_pad(), "The centred R6 controller arms")
	pilot.sample_state(true, 3, {JOY_AXIS_RIGHT_X: 0.8, JOY_AXIS_RIGHT_Y: -0.7}, {JOY_BUTTON_RIGHT_SHOULDER: true}, {})
	var pad_axes := pilot.road_axes()
	check(pad_axes.translate_x > 0.0 and pad_axes.translate_y > 0.0 and pad_axes.yaw == 1.0,
		"The right stick tilts the R6 and the bumper commands differential yaw")
	pilot.notify_disconnect(3, false)
	check(not pilot.pad_armed and pilot.road_axes().translate_x == 0.0, "Disconnect stops further controller increments")
	pilot._activate_key_settings("arrows", FlightInput.DEFAULT_KEY_BINDINGS)
	pilot.sample_state(true, -1, {}, {}, {KEY_UP: true})
	check(pilot.road_axes().pitch == 1.0 and pilot.road_axes().translate_x == 0.0,
		"Remapped arrows retain the assigned axis without applying duplicate tilt")

	var tilt := Controls.edit_patch("r6", "tilt_deg", 20.0, r6, {}, [2, 0])
	check(close_list(tilt.tilt_deg[2], [16.0, 12.0]) and tilt.tilt_deg[1] == r6.tilt_deg[1]
		and r6.tilt_deg[2] == [0.0, 15.0], "A single fan edit clamps its tilt cone and preserves siblings")
	check(Controls.edit_patch("r6", "collective_deg", 37.0, r6, {}, [1]).collective_deg == [10.0, 30.0, 10.0, 10.0],
		"A collective edit clamps one rotor without resetting the others")
	check(Controls.edit_patch("r6", "cabin_deg", 5.0, r6, {}, [0]).is_empty(),
		"Cabin levelling leaves roll and pitch to the installed mechanism")
	var cabin := Controls.action_patch("r6", "face_travel", r6,
		{"gnss_velocity_mps": [5.0, 0.0, 0.0], "attitude_xyz_deg": [0.0, 0.0, 170.0]})
	check(close_list(cabin.cabin_deg, [4.0, -7.0, -80.0]), "Cabin Face travel changes only yaw")
	var individual := Controls.edit_patch("r6", "tilt_deg", 20.0, r6, {}, [2, 0], true)
	check(close_list(individual.tilt_deg[2], [sqrt(175.0), 15.0]) and individual.tilt_deg[1] == r6.tilt_deg[1],
		"Individual X input preserves Y and every other fan inside the 20 degree cone")
	var direct := controls.direct_fan_step({"roll":1.0, "lift":1.0, "governor":-1.0, "yaw":-0.5}, r6, 0.05, 2)
	check(close_list(direct.collective_deg, [10.0,10.0,10.63,10.0]) and is_equal_approx(direct.engine, 0.98)
		and close_list(direct.tilt_deg[2], [sqrt(175.0), 15.0]) and close_list(direct.cabin_deg, [4.0,-7.0,-90.0]),
		"West-only lift and tilt combine with cabin yaw and governor")
	var released := controls.direct_fan_step({}, r6.merged(direct, true), 0.0, -1)
	check(released.tilt_deg == r6.tilt_deg and released.cabin_deg == [4.0,-7.0,0.0]
		and not released.has("engine") and not released.has("collective_deg"),
		"Switching layouts centres only owned axes and retains governor and collective")
	check(controls.direct_fan_step({}, r6, 0.0, -1).is_empty(), "No repeated neutral commands")
	var diagonal := controls.direct_fan_step({"roll":1.0, "pitch":-1.0}, r6, 0.05, -1)
	for i in 4:
		check(close_list(diagonal.tilt_deg[i], [sqrt(200.0), -sqrt(200.0)]),
			"Simultaneous full fan inputs remain on the physical cone")

	var harpie := {"pitch": 0.2, "roll": 0.1, "yaw": 0.0, "throttle": 0.18, "posture": "standing"}
	check(Controls.action_patch("harpie", "pods_vertical", harpie) == {"posture": "standing"}
		and Controls.action_patch("harpie", "pods_forward", harpie) == {"posture": "horizontal_prone"},
		"Harpie retains the two direct posture shortcuts alongside cycle posture")
	for family: String in ["r6", "harpie", "ricochet", "habilis", "nevaldi-nv001"]:
		pilot.set_vehicle_family(family)
		pilot.sample_state(true, 3, {}, {}, {})
		check(pilot.arm_pad(), "Arm a centred controller in " + family)
		pilot.sample_state(true, 3, {}, {JOY_BUTTON_B:true}, {})
		for frame in 4:
			check(pilot.drain_hold_action(0.1).is_empty(), "No action before 0.5 s in " + family)
		var expected: String = {"r6":"feather", "harpie":"center_axes", "ricochet":"cut_throttle"}.get(family, "airbrake")
		check(pilot.drain_hold_action(0.1) == expected and pilot.drain_hold_action(0.1).is_empty(),
			"One correct action per B hold in " + family)
	var steer := controls.step("harpie", {"pitch": -0.8, "lift": 1.0}, harpie, 0.05)
	check(is_equal_approx(steer.pitch, -0.8) and is_equal_approx(steer.throttle, 0.201)
		and not steer.has("roll") and not steer.has("posture"), "A Harpie stick targets only its occupied axis and throttle")
	harpie.merge(steer, true)
	var release := controls.step("harpie", {}, harpie, 0.0)
	check(release == {"pitch": 0.0} and controls.step("harpie", {}, harpie, 0.0).is_empty(),
		"Releasing an occupied Harpie axis sends one neutral and preserves slider-controlled siblings")
	check(Controls.action_patch("harpie", "center_axes", harpie) == {"pitch": 0.0, "roll": 0.0, "yaw": 0.0}
		and Controls.action_patch("harpie", "cycle_posture", harpie) == {"posture": "swan_dive"},
		"Harpie Centre axes preserves throttle and posture, which retains the exact three server values")

	harpie.merge(controls.step("harpie", {"pitch": -0.8, "roll": 0.7}, harpie, 0.05), true)
	harpie.pitch = 0.2
	var steady := controls.step("harpie", {"pitch": -0.8, "roll": 0.7, "lift": 1.0}, harpie, 0.05)
	check(steady.keys() == ["throttle"], "A steady Harpie stick preserves the newer exact pitch while throttle continues")
	check(controls.step("harpie", {}, harpie, 0.0) == {"roll": 0.0},
		"Harpie centres only the axis still controlled by the stick")
	harpie.merge(controls.step("harpie", {"pitch": 0.5}, harpie, 0.05), true)
	harpie.merge(Controls.action_patch("harpie", "center_axes", harpie), true)
	check(controls.step("harpie", {"pitch": 0.5}, harpie, 0.05).is_empty(),
		"Centre axes survives the same held stick position")
	check(controls.step("harpie", {"pitch": 0.51}, harpie, 0.05) == {"pitch": 0.51},
		"A new Harpie stick position takes over")

	var helm := {"throttle": 0.22, "rudder_deg": 0.0, "elevator_deg": 1.0, "aileron_deg": 2.0,
		"reverse_bucket": 0.0, "differential_thrust": 0.0}
	var limits := {"throttle": {"min": 0.0, "max": 1.0}, "rudder_deg": {"min": -12.0, "max": 20.0},
		"ecu_assist": {"min": 0.0, "max": 1.0}}
	var rudder := controls.step("ricochet", {"yaw": -0.5, "roll": 1.0}, helm, 0.05, null, limits)
	check(rudder == {"rudder_deg": -6.0}, "Ricochet uses the selected profile's signed range and omits unadvertised channels")
	check(Controls.edit_patch("ricochet", "ski_incidence_deg", 2.0, helm, limits).is_empty()
		and Controls.edit_patch("ricochet", "ecu_assist", 5.0, helm, limits) == {"ecu_assist": 1.0},
		"Hydrofoil and trim channels are available only when advertised by that boat")
	check(Controls.action_patch("ricochet", "cut_throttle", helm) == {"throttle": 0.0}
		and Controls.action_patch("ricochet", "toggle_reverse", helm) == {"reverse_bucket": 1.0},
		"Cut throttle and reverse remain independent helm commands")
	helm.merge(rudder, true)
	helm.rudder_deg = 2.125
	check(controls.step("ricochet", {"yaw": -0.5}, helm, 0.05, null, limits).is_empty()
		and controls.step("ricochet", {}, helm, 0.0, null, limits).is_empty(),
		"Steady then released rudder does not erase a newer Ricochet helm edit")
	var reverse := controls.step("ricochet", {"yaw": 0.5}, helm, 0.05, null, limits)
	check(reverse == {"rudder_deg": 10.0}, "Moving the stick again uses the asymmetric positive limit")
	helm.merge(reverse, true)
	check(controls.step("ricochet", {}, helm, 0.0, null, limits) == {"rudder_deg": 0.0}
		and controls.step("ricochet", {}, helm, 0.0, null, limits).is_empty(),
		"An owned helm command still centres once")
	if failures == 0:
		print("PASS Road vehicle controls: R6 keyboard and Xbox mix, Harpie pilot axes, Ricochet profile and held-target edits")
	quit(0 if failures == 0 else 1)
