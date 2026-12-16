extends SceneTree
## Isolated HUD and manual input tests. No simulator, model swap or flight automation.
const Pilot = preload("res://flight/flight_input.gd")
const Controls = preload("res://flight/road_vehicle_controls.gd")
const Families = preload("res://flight/steering_response.gd").FAMILIES
const NV := "nevaldi-nv001"
const H := "habilis"

class PanelFixture extends "res://main.gd":
	func _ready() -> void:
		world.free()
		add_child(bridge)
		add_child(aircraft)
		add_child(camera)
		create_hud()
		set_process(false)
		world_ready = true
		flight_ready = true

var failures: Array[String] = []
var count := 0


func check(condition: bool, detail: String) -> void:
	count += 1
	if not condition:
		failures.append(detail)
		push_error(detail)


func _initialize() -> void:
	var qa := OS.get_environment("VTX_STUDIO_QA_ROOT").replace("\\", "/").simplify_path()
	var home := OS.get_user_data_dir().replace("\\", "/").simplify_path()
	if not qa.is_absolute_path() or not home.begins_with(qa + "/") or FileAccess.file_exists("user://keyboard_bindings_habilis.cfg"):
		printerr("Use a fresh, isolated test profile")
		quit(2)
		return
	run.call_deferred()


func settle() -> void:
	for i in 5:
		await process_frame


func exercise_controls() -> void:
	var pilot := Pilot.new()
	var mix := Controls.new()
	pilot.set_vehicle_family(NV)
	pilot.sample_state(true, 4, {}, {}, {})
	check(pilot.arm_pad(), "neutral arms")
	var bike := {"power": 0.5, "brake":0.0, "lift":0.22, "mode":false, "yaw":0.0}
	for alt in [false, true]:
		for sign_value in [-1.0, 1.0]:
			var key := KEY_1 if sign_value == 1.0 else KEY_2
			var button := JOY_BUTTON_DPAD_UP if sign_value == 1.0 else JOY_BUTTON_DPAD_DOWN
			var keys := {KEY_T:true, KEY_R:true, KEY_J:true}
			if not alt:
				keys[key] = true
			pilot.sample_state(true, 4, {}, {button:true} if alt else {}, keys)
			var patch := mix.step(NV, pilot.road_axes(), bike, .1)
			check(is_equal_approx(patch.get("yaw",0.0), sign_value * .10), "fine steering in both directions")
			check(patch.get("brake") == 1.0 and patch.get("lift",0.) > .22 and patch.get("power",0.) > .50, "simultaneous drive, lift and brake")
			pilot.sample_state(true, 4, {}, {}, {})
			check(mix.step(NV, pilot.road_axes(), bike.merged(patch, true), .1) == {"yaw":0.0, "brake":0.0}, "release only owned axes")
	pilot.sample_state(true, 4, {}, {}, {KEY_D:true})
	check(mix.step(NV, pilot.road_axes(), bike, .1).get("yaw") == -1., "full steering still reachable")
	pilot.set_vehicle_family(H)
	var hydro := {"power":0., "trim_ballast_l":40., "overboost":false, "cmg_mode":"LOCK", "wing_sweep_mode":"AUTO"}
	pilot.sample_state(true, 4, {}, {}, {KEY_T:true,KEY_F:true})
	var cmd := mix.step(H, pilot.road_axes(), hydro, .1)
	check(cmd.get("trim_ballast_l") == 40.5 and cmd.get("power",0.) < 0., "fill and reverse")
	check(mix.step(H, {"ballast":1.}, {"trim_ballast_l":89.99}, .1) == {"trim_ballast_l":90.}, "upper trim limit")
	check(mix.step(H, {"ballast":-1.}, {"trim_ballast_l":0.1}, .1) == {"trim_ballast_l":0.}, "lower trim limit")
	check(mix.step(H, {}, hydro, .1).is_empty(), "idle does not change ballast")
	for row in [[KEY_G, JOY_BUTTON_X, {"overboost":true}], [KEY_M, JOY_BUTTON_RIGHT_STICK, {"cmg_mode":"SPORT"}],
			[KEY_1, JOY_BUTTON_DPAD_UP, {"wing_sweep_mode":"DEPLOY"}], [KEY_2, JOY_BUTTON_DPAD_DOWN, {"wing_sweep_mode":"SWEEP"}],
			[KEY_H, JOY_BUTTON_DPAD_LEFT, {"wing_sweep_mode":"AUTO"}]]:
		var key := InputEventKey.new()
		key.physical_keycode = row[0]
		key.pressed = true
		var btn := InputEventJoypadButton.new()
		btn.device = 4
		btn.button_index = row[1]
		btn.pressed = true
		pilot.sample_state(true, 4, {}, {}, {})
		check(pilot.arm_pad(), "arm for hydro")
		for input in [key, btn]:
			var action := pilot.action_for_event(input)
			check(Controls.action_patch(H, action, hydro) == row[2], "mapped hydro input " + str(row[2]))
			check(pilot.action_for_event(input).is_empty(), "no held toggle repeat")
			input.pressed = false
			pilot.action_for_event(input)


func run() -> void:
	exercise_controls()
	var app := PanelFixture.new()
	root.add_child(app)
	await settle()
	var menu := app.find_child("OpenDeveloperTools", true, false) as Button
	menu.pressed.emit()
	await settle()
	check(app.help_panel.is_visible_in_tree(), "Options opens to controls")
	var picker := app._profile_picker._vehicles
	var expected := ["Landing legs","Cabin levelling","Cycle posture","Reverse bucket","Dive / skim","Road / hover"]
	for i in Families.size():
		var family: String = Families[i]
		picker.item_selected.emit(i)
		await settle()
		check(app.pilot.vehicle_family() == "phantom" and app.pilot.binding_family() == family, "separate profile " + family)
		check(app._binding_titles.legs == expected[i], "actual mode " + family)
		check(app.pad_setup.pilot == app.pilot.binding_profile(), "pad follows edit profile " + family)
		check(app.help_key_buttons.legs.is_visible_in_tree(), "keyboard row visible " + family)
		check(app.help_key_buttons.wheel_drive.is_visible_in_tree() == (family in ["phantom", NV]), "no unused drive action " + family)
		check(app.pad_setup._full.visible == (family == "phantom"), "Phantom travel toggle scope")
		if family == H:
			check(app._binding_titles.deploy_wings == "Overboost" and app._binding_titles.stow_wings == "Auto wing sweep", "separate overboost and sweep keys")
		if family == "r6":
			check(not app.help_key_buttons.stow_wings.is_visible_in_tree(), "R6 engine does not include stow")
		app.select_help_device(app.GUIDE_XBOX)
		check(app.pad_setup._button_names[0].text != "A · Legs" or family == "phantom", "controller labels " + family)
		if family == NV or family == "r6":
			for index in [3, 9]:
				var label: String = app.pad_setup._axis_names[index].text
				check(label == ("Brake · pull back" if family == NV else "Forward / back"), family + " right stick vertical")
		if family in [H,NV] and DisplayServer.get_name() != "headless":
			await settle()
			await RenderingServer.frame_post_draw
			var target := OS.get_environment("VTX_STUDIO_QA_ROOT").path_join(family+"-pad.png")
			check(root.get_texture().get_image().save_png(target) == OK, "pad capture " + family)
		app.select_help_device(app.GUIDE_KEYBOARD)
		if family in [H,NV] and DisplayServer.get_name() != "headless":
			await settle()
			await RenderingServer.frame_post_draw
			var file := OS.get_environment("VTX_STUDIO_QA_ROOT").path_join(family+".png")
			check(root.get_texture().get_image().save_png(file) == OK, "capture " + family)
	check(app._binding_titles.wheel_drive == "Brake" and app._binding_titles.brakes == "Cut drive", "brake independent from cut")
	app.guide_search.text = "fine steer"
	app.guide_search.text_changed.emit("fine steer")
	check(app.help_key_buttons.pods_forward.is_visible_in_tree() and not app.help_key_buttons.legs.is_visible_in_tree(), "search uses actual function")
	app.guide_search.clear()
	app.guide_search.text_changed.emit("")
	app.help_key_buttons.wheel_drive.pressed.emit()
	picker.item_selected.emit(Families.find(H))
	check(app.capture_action.is_empty(), "editing another family cancels pending capture")
	app.help_key_buttons.legs.pressed.emit()
	var key := InputEventKey.new()
	key.physical_keycode = KEY_U
	key.pressed = true
	app._input(key)
	check(app.pilot.binding_profile().bound_key("legs") == KEY_U and app.pilot.bound_key("legs") == KEY_L, "inactive profile captures without live remap")
	app.help_key_buttons.legs.pressed.emit()
	key.physical_keycode = KEY_ESCAPE
	app._input(key)
	check(app.pilot.binding_profile().bound_key("legs") == KEY_U and app.capture_action.is_empty(), "Escape cancels pending key capture")
	app._input(key)
	await settle()
	check(app.pilot.binding_profile() == app.pilot and app.pad_setup.pilot == app.pilot, "close restores active inputs")
	app._select_input_vehicle(H)
	check(app.pilot.bound_key("legs") == KEY_U, "saved binding activated on vehicle change")
	app._select_input_vehicle(NV)
	check(app.pilot.bound_key("legs") == KEY_L and app._binding_titles.legs == "Road / hover", "bike restores separate profile")
	app.live_vehicle_family = NV
	app.latest = {"active":false, "authority":"manual", "observation":{}}
	app.snapshot_usec = Time.get_ticks_usec()
	app.refresh_flight_controls()
	app.update_hud()
	check("No stand" in app.status.text and app.pilot.key_name("collective_up") in app.status.text and "LIVE" in app.status.tooltip_text, "Ready warns before Go with active drive binding")
	app.latest.active = true
	app.latest.paused = true
	app.latest.run_fault = "NV-001 solver lost stability"
	app.refresh_flight_controls()
	app.update_hud()
	check(app.pause_button.disabled and "End run" in app.status.text and "solver" in app.status.text, "Fault explains End and disables resume")
	app.latest.erase("run_fault")
	app.latest.paused = false
	for family in [NV,H,"phantom"]:
		app.live_vehicle_family = family
		app.refresh_flight_controls()
		app.update_hud()
		check("No stand" not in app.status.text and "LIVE" in app.status.text, "no stale warning " + family)
		check(("No flight record" in app.end_button.tooltip_text) == (family in [H,NV]), "End reflects actual recording " + family)
	print(JSON.stringify({"checks":count,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
