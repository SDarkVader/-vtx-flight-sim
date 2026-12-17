extends SceneTree
## Exercise the shipping cockpit deck through its buttons and sliders, with a recording bridge.

class Wire extends "res://runtime/bridge.gd":
	var patches: Array[Dictionary] = []
	var held := {}
	var pending := {}
	var fresh := true
	func has_fresh_snapshot() -> bool:
		return fresh
	func accepts_controls() -> bool:
		return fresh and FlightActions.manual_flight(last_view)
	func can_manage_run() -> bool:
		return last_view.get("active", false)
	func held_controls() -> Dictionary:
		return held.duplicate(true)
	func field_in_transit(field: String) -> bool:
		return pending.has(field)
	func send_controls(patch: Dictionary) -> void:
		patches.append(patch.duplicate(true))
		held.merge(patch, true)
		pending.merge(patch, true)

class Cockpit extends "res://main.gd":
	func _ready() -> void:
		bridge.free()
		bridge = Wire.new()
		add_child(bridge)
		world.free()
		add_child(aircraft)
		add_child(camera)
		create_hud()
		world_ready = true
		flight_ready = true
		set_process(false)

var failures: Array[String] = []
var checks := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var app := Cockpit.new()
	var surface := SubViewport.new()
	surface.size = Vector2i(1920,1080)
	root.add_child(surface)
	surface.add_child(app)
	var deck := app.road_cockpit_deck
	check(not is_instance_valid(app.road_phantom_panel), "No blank aircraft controls before a run")
	var cmd := {"stability_mode":"attitude", "collective":0.24, "vertical_speed_m_s":0.0, "pitch":0.2, "roll":-0.1, "yaw":0.3,
		"booster_throttle":[0.35,0.12], "wheel_drive":[0.1,0.2,0.3,0.4], "aileron_trim_deg":[1.0,-2.0], "brake":[0.5,0,0,0],
		"canard_pitch_deg":[0.0,-2.7], "flap_deg":[0.0,0.0],
		"pod_tilt_deg":[0,0,0,0], "leg_extension_m":[0.30,0.30,0.30,0.30], "wing":"hold", "canard_fold":"folded", "airbrake":"off", "engine":1.0}
	var obs := {"attitude_deg":{"pitch":3.0,"roll":-2.0}, "aileron_deg":[5.0,-4.0], "wing_state":{"left":"locked","right":"locked"},
		"canard_fold_deg":[90,90],"pod_tilt_deg":[0,0,0,0],"leg_extension_m":[0.12,0.12,0.12,0.12],"velocity_world_m_s":[1.,2.,-0.62]}
	var truth := {"command":cmd, "phantom":{"transition_ecu":{"fitted":true,"airbrake":"off"}, "rudder_deg":-9.0, "wheel_rad_s":[TAU,-TAU,2*TAU,0], "flap_interlock":null},
		"boosters":[{"side":"right","spool":0.27},{"side":"left","spool":0.39}], "fcc":{"mode":"attitude","collective_applied":0.18,
			"attitude_cmd_deg":[-2.3, 2.1], "yaw_rate_cmd_deg_s":7.5}}
	var view := {"active":true,"paused":false,"mode":"live","authority":"manual","run_id":"pilot-test","vehicle_family":"phantom","observation":obs,"rendering_truth":truth}
	app.bridge.last_view = view
	app.bridge.held = cmd.duplicate(true)
	app.on_view(view)
	var dock := app.road_phantom_panel
	var side := dock
	app.set_camera_mode(app.COCKPIT_CAMERA)
	for _i in range(4): await process_frame
	check(deck.is_visible_in_tree() and deck._section.button_pressed and deck._detail.is_visible_in_tree(), "Default cockpit shows Flight inputs and systems")
	check(side._ecu.get_parent() == deck.ecu_host and side._collective.is_visible_in_tree() and dock._rows.all(func(r: Dictionary) -> bool: return r.field != "vertical_speed_m_s"), "Collective is available without a VS slider")
	check(dock._banks.size() == 5 and dock._rows.size() == 32
		and dock._banks.all(func(bank: GridContainer) -> bool: return bank.is_visible_in_tree()),
		"The right dock retains each mechanical control group in cockpit")
	var shared_rows := dock._rows.filter(func(row: Dictionary) -> bool: return row.field in dock.COCKPIT_AXES)
	check(shared_rows.size() == 7 and shared_rows.all(func(row: Dictionary) -> bool: return row.container.is_visible_in_tree() and not row.slider.editable),
		"Side and deck inputs are both present and respect the same lock")
	shared_rows.front().slider.value = 0.6
	check(app.bridge.patches.is_empty(), "A locked side control cannot send a delayed command")
	var collective_control := dock._collective
	deck._section.button_pressed = false
	check(dock._collective == collective_control and dock._ecu.get_parent() == dock and dock._collective.editable
		and shared_rows.all(func(row: Dictionary) -> bool: return row.container.visible),
		"Collapsing the cockpit returns the same ECU and restores the shared side inputs")
	deck._section.button_pressed = true
	var layout := preload("res://ui/road_cockpit_layout.gd")
	var profile := app.developer_studio._profile
	profile.begin_arrange()
	profile.set_layer_adjustments(layout.LAYERS[&"quick"], {"hidden": true})
	for _i in range(3): await process_frame
	check(dock._ecu.get_parent() == dock and dock._collective.editable,
		"Hiding the cockpit panel through its layout leaves the side inputs available")
	profile.cancel_arrangement()
	for _i in range(3): await process_frame
	check(dock._ecu.get_parent() == deck.ecu_host and dock._collective == collective_control,
		"Showing the cockpit panel restores the same inputs without duplicating them")
	check(deck._measurements["Rudder"].text == "-9.0°" and not dock._flap_warning.visible,
		"An uninitialized flap interlock keeps the surface readout available")
	var restricted_truth := truth.duplicate(true)
	restricted_truth.phantom.flap_interlock = {"reasons":["airspeed_limit"], "max_speed_m_s":80.0}
	var restricted_view := view.duplicate(true)
	restricted_view.rendering_truth = restricted_truth
	dock.update_view(restricted_view, cmd, true)
	check(dock._flap_warning.visible and dock._flap_warning.text.ends_with("Flaps limited to zero by airspeed (80 m/s)"),
		"Live flap limiting appears after the interlock reports a reason")
	check(deck._switch_grid.get_parent() == deck._switch_deck and deck._switch_grid.get_child_count() == 6
		and deck._switch_grid.columns == 6 and deck._system_grid.columns == 6,
		"All six configuration switches remain together on the flight deck")
	check(deck._axis_grid.columns == 4 and deck._axis_grid.get_child_count() == 8 and side._collective_input.get_parent() == deck.ecu_host.collective_card, "Eight axes include the original ECU collective and its precision entry")
	check(is_equal_approx(side._collective_input.exact.value, 0.24) and deck._collective_output.text.ends_with("0.18"), "Collective demand and applied output are labelled fractions")
	check(deck._switch_faces.Wings.indicator.selected and deck._switch_faces.Wings.state.text == "locked" and deck._switch_faces.Wings.action.text == "Stow", "Each mechanical card shows lever, measured state and next action")
	check(deck._switch_faces.Wings.state.get_theme_color("font_color") == deck.GREEN and deck._switch_faces["Air brake"].state.get_theme_color("font_color") == deck.MUTED, "Measured active and inactive states use the source colours")
	check(not deck.engaged and deck._take.text == "Enable inputs" and not side._collective.editable
		and not side._collective_input.exact.editable and side._collective_input.zero.disabled, "Deck opens with all collective input paths locked")
	deck._take.pressed.emit()
	check(deck.engaged and deck._take.text == "Lock inputs" and app.bridge.patches.is_empty() and side._collective.editable, "Enabling cockpit inputs sends no solver or pilot handover action")
	var side_pitch: HSlider = dock._rows[1].slider
	side_pitch.value = 0.46
	check(app.bridge.patches.size() == 1 and is_equal_approx(app.bridge.patches[0].get("pitch",-1.0),0.46)
		and is_equal_approx(deck._axes[0].slider.value,0.46), "One side command updates the matching deck input silently")
	deck._axes[0].slider.value = 0.28
	check(app.bridge.patches.size() == 2 and is_equal_approx(side_pitch.value,0.28),
		"One deck command updates the matching side input silently")
	var rows := {}
	for row: Dictionary in deck._axes:
		rows[row.spec[0]] = row
	check(rows.size() == 7 and deck._switches.size() == 6, "Seven separate inputs, original ECU collective, and six group switches")
	check(rows["Boost both"].actual.text.begins_with("Mixed") and rows["Wheel drive all"].actual.text.begins_with("Mixed"), "Unequal grouped targets retain mixed indication")
	check(deck._measurements["Front RPM L/R"].text == "60 / 60" and deck._measurements["Rear RPM L/R"].text == "120 / 0", "Absolute wheel angular velocity converted to actual RPM by axle")
	check(deck._measurements["Boost spool L/R"].text == "0.39 / 0.27" and deck._measurements["Rudder"].text == "-9.0°", "Named engine sides and measured rudder")
	check(deck._measurements["Ailerons L/R"].text == "5.0° / -4.0°" and deck._measurements["Stick P/R/Y"].text == "0.20 / -0.10 / 0.30", "Physical angles and unitless stick positions stay distinct")
	check(rows.Pitch.actual.text.ends_with("3.0°") and rows.Pitch.actual.tooltip_text.ends_with("2.1°") and rows.Roll.actual.text.ends_with("-2.0°") and rows["Left aileron trim"].actual.text.ends_with("5.0°"), "Measured attitude is separate from the controller target")
	rows["Boost both"].slider.value = 0.64
	check(app.bridge.patches.back() == {"booster_throttle":[0.64,0.64]}, "Boost both goes through normal native command route")
	rows["Wheel drive all"].slider.value = -0.6
	check(app.bridge.patches.back().wheel_drive.all(func(v: float): return is_equal_approx(v,-0.6)), "All four wheel targets receive reverse drive")
	rows["Left aileron trim"].slider.value = 9
	var right_trim: HSlider = dock._rows.filter(func(row: Dictionary) -> bool: return row.field == "aileron_trim_deg" and row.index == 1)[0].slider
	right_trim.value = -6
	check(app.bridge.patches.back() == {"aileron_trim_deg":[9.,-6.]}, "The side bank preserves the pending left trim from the deck")
	var trim_input: Control = rows["Left aileron trim"].slider.get_parent()
	await process_frame
	var previous_count: int = app.bridge.patches.size()
	var zero_position: Vector2 = trim_input.zero.get_global_rect().get_center()
	for pressed: bool in [true, false]:
		var click := InputEventMouseButton.new()
		click.position = zero_position
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		surface.push_input(click, true)
	check(app.bridge.patches.size() == previous_count + 1 and app.bridge.patches.back() == {"aileron_trim_deg":[0.,-6.]}, "Clicking zero sends exactly one zero on the selected axis")
	trim_input.exact.get_line_edit().text = "12"
	trim_input.exact.get_line_edit().text_submitted.emit("12")
	await process_frame
	check(app.bridge.patches.back() == {"aileron_trim_deg":[12.,-6.]}, "Typed degrees use the same trim route")
	for row: Dictionary in dock._rows:
		var field_name: String = row.field
		var expected_step := 0.1 if field_name.ends_with("_deg") else 0.001
		check(is_equal_approx(row.slider.step, expected_step), "Exact fine step for " + field_name)
		if field_name == "canard_pitch_deg" and row.index == 0 and row.bank == 1:
			row.slider.value = 0.1
			var surfaces: Array = app.bridge.patches.back().get("canard_pitch_deg", [])
			check(surfaces.size() == 2 and is_equal_approx(surfaces[0], 0.1) and surfaces[1] == -2.7,
				"A tenth of a degree changes one canard")
		if field_name == "brake" and row.index == 2:
			row.slider.value = 0.001
			check(app.bridge.patches.back().get("brake") == [0.5,0,0.001,0], "One millistep at the rear left brake")
	for axis: String in ["Pitch","Roll","Yaw / steer"]:
		rows[axis].slider.value = -0.4
		var field: String = rows[axis].spec[1]
		check(is_equal_approx(app.bridge.patches.back().get(field,1.0),-0.4), axis + " demand goes through normal route")
	var waiting: int = app.bridge.patches.size()
	dock._buttons.Brakes.pressed.emit()
	check(app.bridge.patches.size() == waiting and app.bridge.pending.has("brake"), "Pending individual brake prevents double patch")
	app.bridge.pending.erase("brake")
	view.rendering_truth.command.brake = app.bridge.held.brake.duplicate()
	app.sync_phantom_deck()
	for caption: String in ["Brakes","Pods","Legs","Wings","Canards","Air brake"]:
		var choice: Variant = deck._choices[caption][1]
		if caption in ["Pods", "Wings", "Brakes"]:
			dock._buttons[caption].pressed.emit()
		else:
			deck._switches[caption].pressed.emit()
		check(app.bridge.patches.back() == {deck.SWITCHES[caption]:choice}, caption + " issues one group patch")
	check(app.rebase_after_airbrake, "HUD air brake enters existing power-rebase path")
	deck._switches.Wings.pressed.emit()
	check(app.bridge.patches.back() == {"airbrake":"on"}, "A pending wing action cannot flip on a second click")
	var count: int = app.bridge.patches.size()
	deck._take.pressed.emit()
	rows.Roll.slider.value = 0.8
	side._collective.value = 0.1
	check(not deck.engaged and app.bridge.patches.size() == count and not side._collective.editable, "Release stops deck input without changing held solver state")
	deck._take.pressed.emit()
	app.edit_phantom_target({"stability_mode":"attitude_vs"})
	side._collective.value = 0.32
	check(app.bridge.patches.back() == {"collective":0.32}, "Assisted lift sends only collective")
	check(side._direct_lift.visible and side._ecu_state.text.begins_with("Direct collective · changing"),
		"The cockpit reports the applied mode while waiting for the ECU to change")
	side._direct_lift.pressed.emit()
	check(app.bridge.patches.back() == {"stability_mode":"attitude", "airbrake":"off"},
		"Direct lift uses the existing manual lift action and releases air-braking")
	app.toggle_road_quick_controls()
	check(not deck.is_visible_in_tree() and dock._ecu.get_parent() == dock and dock._collective_input.get_parent() == dock._ecu_manual,
		"Closing the cockpit deck leaves the right-dock ECU and precision input in place")
	var pod_input: Control = dock._rows.filter(func(row: Dictionary) -> bool: return row.field == "pod_tilt_deg" and row.index == 0)[0].slider.get_parent()
	check(deck._switch_grid.get_parent() == dock.switch_host, "Controls retains the switches when the flight deck is hidden")
	for _i in range(3): await process_frame
	check(not pod_input.exact.visible and pod_input.rail.size.x >= pod_input.size.x - 1.0,
		"The slider occupies the entire command width at rest")
	var click_value := InputEventMouseButton.new()
	click_value.pressed = true
	click_value.button_index = MOUSE_BUTTON_LEFT
	click_value.position = pod_input._output.get_global_rect().get_center()
	surface.push_input(click_value, true)
	check(pod_input.exact.is_visible_in_tree() and pod_input.exact.get_line_edit().has_focus(), "Clicking the displayed value opens precise command entry")
	pod_input.zero.pressed.emit()
	pod_input.exact.get_line_edit().text = "90"
	pod_input.exact.get_line_edit().text_submitted.emit("90")
	await process_frame
	check(app.bridge.patches.back().get("pod_tilt_deg", [null])[0] == 90.0, "The existing pod command accepts exactly 90 degrees by numeric entry")
	app.toggle_road_quick_controls()
	app.set_camera_mode(app.ORBIT_CAMERA)
	for _frame in range(3): await process_frame
	check(deck.is_visible_in_tree() and app.road_quick_button.visible,
		"Orbit keeps the same flight deck and viewport controls")
	check(app.camera.far == app.WORLD_CAMERA_FAR, "Orbit uses the full scenery distance")
	app.open_road_page("Controls")
	await process_frame
	app.sync_phantom_deck()
	check(side._collective.is_visible_in_tree(),
		"Closing Controls keeps the cockpit ECU available on the deck")
	check(deck._switch_grid.get_parent() == deck._switch_deck and deck._switch_grid.get_child_count() == 6,
		"Closing the side dock leaves the six switches on the orbit deck")
	app.open_road_page("Controls")
	await process_frame
	app.sync_phantom_deck()
	check(deck._switch_grid.get_parent() == deck._switch_deck, "Reopening Controls never moves the six switches out of the flight deck")
	app.set_camera_mode(app.COCKPIT_CAMERA)
	check(app.camera.far == app.WORLD_CAMERA_FAR, "Cockpit retains the same horizon as Orbit")
	app.bridge.fresh = false
	app.sync_phantom_deck()
	check(deck._measurements["Rudder"].text == "—" and not rows["Boost both"].slider.get_parent().exact.visible and deck._take.disabled, "Stale measurements clear and controls lock")
	app.bridge.fresh = true
	view = view.duplicate(true)
	view.run_id = "second-run"
	app.bridge.last_view = view
	app.on_view(view)
	check(not deck.engaged, "A different sortie needs a new take")
	deck.present({"rendering_truth":{},"observation":{}},{},true,false,true,{})
	check(deck._status.text == "Flight replay" and deck._take.disabled and deck._measurements["Rudder"].text == "—", "Replay never borrows live measurements or enables commands")
	print(JSON.stringify({"checks":checks,"failures":failures}))
	surface.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)
