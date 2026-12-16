extends SceneTree
## Requires a fresh, isolated APPDATA inside VTX_STUDIO_QA_ROOT.
## Synthetic inputs only. The one test device bypasses hardware enumeration.
const Pilot = preload("res://flight/flight_input.gd")
const Controls = preload("res://flight/road_vehicle_controls.gd")
const FAMILIES := ["phantom", "r6", "harpie", "ricochet", "habilis", "nevaldi-nv001"]
const KEYS := [KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8]
const DEVICE := "9cf79b1da4cebd58b8488be6041e20cb9b92d71efe5db0608cb781be4ac0c780"

class Stick extends "res://flight/joystick_profile.gd":
	func unique_device() -> bool:
		return device == 7 and not identity.is_empty()

var failures: Array[String] = []
var checks := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		printerr("FAILED ", label)


func _initialize() -> void:
	var qa := OS.get_environment("VTX_STUDIO_QA_ROOT").replace("\\", "/").simplify_path()
	var home := OS.get_user_data_dir().replace("\\", "/").simplify_path()
	if not qa.is_absolute_path() or not home.begins_with(qa + "/"):
		printerr("Use a fresh isolated profile under VTX_STUDIO_QA_ROOT")
		quit(2)
		return
	for existing in DirAccess.get_files_at("user://"):
		if existing.ends_with(".cfg"):
			printerr("Requires a new user directory")
			quit(2)
			return
	exercise()
	print(JSON.stringify({"test":"vehicle binding profiles", "checks":checks, "failures":failures}))
	quit(0 if failures.is_empty() else 1)


func stick_for(family := "") -> Stick:
	var stick := Stick.new()
	stick.identity = DEVICE
	stick.device = 7
	stick.profile_family = family
	return stick


func exercise() -> void:
	var legacy := ConfigFile.new()
	legacy.set_value("keyboard", "version", 1)
	legacy.set_value("keyboard", "preset", "custom")
	legacy.set_value("custom", "camera", KEY_U)
	legacy.set_value("custom", "help", KEY_J)
	check(legacy.save(Pilot.KEY_BINDINGS_PATH) == OK, "legacy keyboard")
	var pad := Pilot.PadCalibration.new()
	pad.assign(2, JOY_AXIS_RIGHT_Y)
	pad.swap_triggers = true
	check(pad.save_profile() == OK, "legacy Xbox")
	var stick := stick_for()
	check(stick.bind_axis(JOY_AXIS_LEFT_X, 0) and stick.bind_button(JOY_BUTTON_A, 9), "legacy joystick assignments")
	stick.raw = {0:0.}
	check(stick.capture_center() and stick.save() == OK, "legacy joystick neutral")
	var original := {}
	for path: String in [Pilot.KEY_BINDINGS_PATH, pad.PATH, stick.path()]:
		original[path] = FileAccess.get_sha256(path)
	var live := Pilot.new()
	live.load_key_bindings()
	live.calibration.load_profile()
	for i in FAMILIES.size():
		var family: String = FAMILIES[i]
		live.set_vehicle_family(family)
		check(live.vehicle_family() == family and live.binding_profile() == live, family+" active")
		check(live.bound_key("camera") == KEY_U and live.bound_key("help") == KEY_J and live.bound_key("wheel_drive") == KEY_NONE, family+" legacy remap wins over later J")
		check(live.calibration.mapping == [0,1,3,2] and live.calibration.swap_triggers, family+" legacy gamepad")
		check(live.bind_key("legs", KEYS[i]) == OK and live.bind_key("brakes", KEYS[i]) == ERR_ALREADY_IN_USE, family+" unique keys")
		live.calibration.stick_zone = .1 + i*.02
		live.calibration.inverted[1] = i % 2 == 1
		check(live.calibration.save_profile() == OK, family+" Xbox save")
		var mapped := stick_for(family)
		check(mapped.load_profile() and mapped.buttons[JOY_BUTTON_A] == 9, family+" legacy joystick")
		check(mapped.bind_button(JOY_BUTTON_A, 11+i) and mapped.save() == OK, family+" joystick save")

	var cold := Pilot.new()
	cold.load_key_bindings()
	cold.calibration.load_profile()
	for i in FAMILIES.size():
		var family: String = FAMILIES[i]
		cold.set_vehicle_family(family)
		check(cold.bound_key("legs") == KEYS[i] and cold.bound_key("camera") == KEY_U, family+" keyboard reload")
		check(is_equal_approx(cold.calibration.stick_zone, .1 + i*.02) and cold.calibration.inverted[1] == (i%2 == 1), family+" Xbox reload")
		var mapped := stick_for(family)
		check(mapped.load_profile() and mapped.buttons.get(JOY_BUTTON_A) == 11+i and mapped.axes[JOY_AXIS_LEFT_X] == 0, family+" joystick reload")
		mapped.identity = "f".repeat(64)
		check(not mapped.load_profile() and mapped.axes.is_empty(), family+" unrelated device receives no mapping")
		cold.sample_state(true, -1, {}, {}, {})
		var ev := InputEventKey.new()
		ev.physical_keycode = KEYS[i]
		ev.pressed = true
		var action := cold.action_for_event(ev)
		check(action == ["legs","toggle_cabin_level","cycle_posture","toggle_reverse","legs","legs"][i], family+" action")
		ev.pressed = false
		cold.action_for_event(ev)
		if i >= 4:
			check(Controls.action_patch(family, action, {"mode":false}) == {"mode":true}, family+" actual mode target")

	cold.set_vehicle_family("habilis")
	cold.sample_state(true, 7, {}, {}, {})
	check(cold.arm_pad(), "active can arm after neutral")
	cold.sample_state(true, 7, {}, {}, {KEY_R:true, KEY_T:true})
	check(cold.road_axes().lift == 1. and cold.road_axes().ballast == 1., "Habilis independent signed thrust and ballast")
	cold.sample_state(true, 7, {}, {JOY_BUTTON_LEFT_SHOULDER:true}, {KEY_R:true})
	check(cold.road_axes().lift == 1. and cold.road_axes().ballast == -1., "Habilis shoulder ballast does not cut thrust")
	cold.sample_state(true, 7, {}, {}, {KEY_R:true})
	var before := cold.road_axes()
	cold.set_edit_family("nevaldi-nv001")
	var edit = cold.binding_profile()
	check(edit != cold and cold.vehicle_family() == "habilis" and cold.binding_family() == "nevaldi-nv001", "separate settings object")
	check(edit.bind_key("wheel_drive", KEY_9) == OK and cold.bound_key("wheel_drive") == KEY_NONE, "independent brake rebind")
	edit.calibration.swap_triggers = false
	check(edit.calibration.save_profile() == OK and cold.calibration.swap_triggers, "independent gamepad")
	edit.sample_state(true, 7, {}, {}, {})
	var key := InputEventKey.new()
	key.physical_keycode = KEY_8
	key.pressed = true
	check(not edit.arm_pad() and edit.action_for_event(key) == "", "settings cannot listen or arm")
	cold.set_edit_family()
	check(cold.binding_profile() == cold and cold.pad_armed and cold.road_axes() == before, "closing settings preserves input")
	cold.set_edit_family("ricochet")
	cold.set_vehicle_family("nevaldi-nv001")
	check(cold.binding_profile() == cold and not cold.pad_armed and not cold.calibration.swap_triggers, "vehicle change closes editor and disarms")
	check(cold.bound_key("wheel_drive") == KEY_9 and cold.road_axes().lift == 0., "held power suppressed")
	cold.sample_state(true, -1, {}, {}, {KEY_9:true,KEY_T:true})
	var targets := Controls.new().step("nevaldi-nv001", cold.road_axes(), {"brake":0., "mode":true, "lift":.15, "power":.3}, .05)
	check(targets.get("brake") == 1. and targets.get("lift",0.) > .15 and not targets.has("power"), "brake and lift remain independent")
	check(cold.apply_key_preset("arrows") == OK and cold.bound_key("pitch_up") == KEY_UP, "preset applies")
	cold.set_vehicle_family("r6")
	check(cold.bound_key("pitch_up") == KEY_W and cold.key_binding_preset() == "custom", "other preset unchanged")
	cold.set_vehicle_family("nevaldi-nv001")
	check(cold.key_binding_preset() == "arrows" and cold.apply_key_preset("custom") == OK and cold.bound_key("wheel_drive") == KEY_9, "custom survives preset change")
	var controller := stick_for("nevaldi-nv001")
	check(controller.load_profile(), "initial assigned stick")
	cold.joystick = controller
	controller.raw[0] = .5
	cold.set_edit_family("harpie")
	var inactive = cold.binding_profile()
	check(inactive.joystick != controller and inactive.joystick.profile_family == "harpie", "inactive stick channel independence")
	# Re-selecting a device in Options replaces the profile object.
	inactive.joystick = stick_for("harpie")
	check(inactive.joystick.load_profile() and inactive.joystick.bind_button(JOY_BUTTON_A, 23) and inactive.joystick.save() == OK, "save reselected device")
	check(controller.buttons.get(JOY_BUTTON_A) == 16 and cold.joystick == controller, "independent joystick editor")
	cold.set_edit_family()
	cold.set_vehicle_family("harpie")
	check(cold.joystick.device == 7 and cold.joystick.buttons.get(JOY_BUTTON_A) == 23 and cold.joystick.raw.is_empty(), "staged mapping survives seat change without stale sample")
	cold.notify_disconnect(7, false)
	cold.set_vehicle_family("nevaldi-nv001")
	check(cold.joystick == controller and controller.device == -1 and not cold.arm_pad(), "disconnected stick cannot revive on family switch")
	var bad := ConfigFile.new()
	bad.set_value("keyboard", "version", 999)
	check(bad.save(cold.key_bindings_path()) == OK, "malformed isolated profile")
	cold.set_vehicle_family("r6")
	cold.set_vehicle_family("nevaldi-nv001")
	check(cold.bound_key("legs") == KEY_L and cold.bound_key("camera") == KEY_C, "bad profile cannot inherit preceding vehicle")
	for path: String in original:
		check(FileAccess.get_sha256(path) == original[path], "legacy file untouched "+path)
