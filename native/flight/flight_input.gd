extends RefCounted
## Samples keyboard and Xbox input, including the pinned Phantom's pilot commands.

const YawTrim = preload("res://flight/yaw_trim.gd")
const Steering = preload("res://flight/steering_response.gd")
const PitchHold = preload("res://flight/pitch_hold.gd")
const PadCalibration = preload("res://ui/pad_calibration.gd")
const JoystickProfile = preload("res://flight/joystick_profile.gd")
const COLLECTIVE_RATE := 0.42
const BOOSTER_RATE := 0.40
const AIRBRAKE_HOLD_S := 0.50
const RATE_STEP_LIMIT_S := 0.10

const BUTTON_ACTIONS := {
	JOY_BUTTON_A: "legs", JOY_BUTTON_X: "deploy_wings", JOY_BUTTON_Y: "help",
	JOY_BUTTON_BACK: "camera", JOY_BUTTON_START: "start_or_pause",
	JOY_BUTTON_LEFT_STICK: "arm_pad", JOY_BUTTON_RIGHT_STICK: "manual_collective",
	JOY_BUTTON_DPAD_LEFT: "stow_wings",
	JOY_BUTTON_DPAD_UP: "pods_vertical", JOY_BUTTON_DPAD_DOWN: "pods_forward",
	JOY_BUTTON_DPAD_RIGHT: "brakes",
}
const DEFAULT_KEY_BINDINGS := {
	"pitch_up": KEY_W, "pitch_down": KEY_S, "roll_right": KEY_D, "roll_left": KEY_A,
	"yaw_right": KEY_E, "yaw_left": KEY_Q, "collective_up": KEY_R, "collective_down": KEY_F,
	"boost_up": KEY_T, "boost_down": KEY_Y,
	"start": KEY_ENTER, "pause": KEY_P, "close": KEY_ESCAPE, "camera": KEY_C,
	"help": KEY_F1, "arm_pad": KEY_F2, "legs": KEY_L, "airbrake": KEY_B, "orbit_camera": KEY_O,
	"deploy_wings": KEY_G, "stow_wings": KEY_H, "pods_vertical": KEY_1,
	"pods_forward": KEY_2, "brakes": KEY_K, "manual_collective": KEY_M,
	"wheel_drive": KEY_J, "runway_rotate": KEY_SPACE,
}
const ARROW_KEY_OVERRIDES := {
	"pitch_up": KEY_UP, "pitch_down": KEY_DOWN, "roll_left": KEY_LEFT, "roll_right": KEY_RIGHT,
}
const AXIS_ACTIONS := [
	"pitch_up", "pitch_down", "roll_right", "roll_left", "yaw_right", "yaw_left",
	"collective_up", "collective_down", "boost_up", "boost_down", "wheel_drive", "runway_rotate",
]
# Additional manual trim inputs on NV-001. Full steering remains available.
const NV_FINE_KEYS := ["pods_vertical", "pods_forward"]
const NV_SAMPLE_ACTIONS := AXIS_ACTIONS + NV_FINE_KEYS
const NV_FINE_STEER := 0.10
const RUNWAY_ACTIONS := ["wheel_drive", "runway_rotate"]
const RUNWAY_ROTATION_PITCH := 0.70
const PITCH_UP_HELD := 1
const PITCH_DOWN_HELD := 2
const PITCH_STICK_TAKEOVER := 0.01
const KEY_BINDINGS_PATH := "user://keyboard_bindings.cfg"
const KEY_BINDINGS_VERSION := 1
const PAD_AXES := [
	JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y, JOY_AXIS_RIGHT_X,
	JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT,
]
const R6_TRANSLATION_KEYS := [KEY_UP, KEY_DOWN, KEY_RIGHT, KEY_LEFT]
const PHANTOM_MAX_VERTICAL_SPEED_M_S := 3.0

var calibration := PadCalibration.new()
var steering := Steering.new()
var joystick: JoystickProfile
var pad_id := -1
var pad_name := ""
var pad_ready := false
var pad_armed := false
var collective := 0.0
var booster := 0.0
var pitch_target := 0.0
var pitch_hold_angle_deg: Variant:
	get:
		return _pitch_attitude_hold.target_angle_deg
var measured_pitch_deg: Variant:
	get:
		return _pitch_attitude_hold.measured_angle_deg()
var yaw_trim_heading_deg: Variant:
	get:
		return _yaw_trim.target_heading_deg
var measured_yaw_heading_deg: Variant:
	get:
		return _yaw_trim.measured_heading_deg()

var _focused := false
var _axes: Dictionary = {}
var _buttons: Dictionary = {}
var _keys: Dictionary = {}
var _button_down: Dictionary = {}
var _key_down: Dictionary = {}
var _last_axes: Dictionary = {}
var _vs_wait_for_center := false
var _hold_time := 0.0
var _hold_fired := false
var _key_bindings := DEFAULT_KEY_BINDINGS.duplicate()
var _custom_key_bindings := DEFAULT_KEY_BINDINGS.duplicate()
var _key_preset := "default"
var _keyboard_capture := false
var _suppressed_keys: Dictionary = {}
var _held_pitch: Variant = null
var _held_pitch_keys := 0
var _held_pitch_stick := 0.0
var _rotation_key_eligible := false
var _space_release_armed := false
var _pitch_attitude_hold := PitchHold.new()
var _yaw_trim := YawTrim.new()
var _vehicle_family := "phantom"
var _editor
var _settings_only := false
var _calibrations := {}
var _joysticks := {}


func _init() -> void:
	calibration.profile_family = _profile_family()


func bound_key(action: String) -> int:
	return _key_bindings.get(action, KEY_NONE)


func key_name(action: String) -> String:
	var key := bound_key(action)
	if key == KEY_NONE:
		return "Unbound" if _key_bindings.has(action) else ""
	if DisplayServer.get_name() != "headless":
		var localized := DisplayServer.keyboard_get_keycode_from_physical(key)
		if localized != KEY_NONE:
			key = localized
	return OS.get_keycode_string(key)


func action_bound_to(key: int) -> String:
	if key == KEY_NONE:
		return ""
	for action: String in _key_bindings:
		if _key_bindings[action] == key:
			return action
	return ""


func bind_key(action: String, key: int) -> Error:
	if _keyboard_capture:
		suppress_key(key)
	if not DEFAULT_KEY_BINDINGS.has(action) or not _key_is_assignable(action, key):
		return ERR_INVALID_PARAMETER
	if bound_key(action) == key:
		return OK
	if not action_bound_to(key).is_empty():
		return ERR_ALREADY_IN_USE
	var custom := _key_bindings.duplicate()
	custom[action] = key
	return _save_key_settings("custom", custom)


func key_binding_preset() -> String:
	return _key_preset


func apply_key_preset(preset_id: String) -> Error:
	if not preset_id in ["default", "arrows", "custom"]:
		return ERR_INVALID_PARAMETER
	if preset_id == _key_preset:
		return OK
	return _save_key_settings(preset_id, _custom_key_bindings)


func reset_key_bindings() -> Error:
	return apply_key_preset("default")


func key_bindings_path() -> String:
	return "user://keyboard_bindings_%s.cfg" % _profile_family()


func load_key_bindings() -> void:
	# Read an existing global profile until this family gets its own file.
	# Invalid files must never carry a previous vehicle's active bindings over.
	_activate_key_settings("default", DEFAULT_KEY_BINDINGS.duplicate())
	var path := key_bindings_path()
	if not FileAccess.file_exists(path):
		path = KEY_BINDINGS_PATH
	var config := ConfigFile.new()
	if config.load(path) != OK or config.get_value("keyboard", "version", 0) != KEY_BINDINGS_VERSION:
		return
	var preset: Variant = config.get_value("keyboard", "preset", "default")
	if not preset is String or not preset in ["default", "arrows", "custom"]:
		return
	var custom := DEFAULT_KEY_BINDINGS.duplicate()
	var used: Dictionary = {}
	for action: String in DEFAULT_KEY_BINDINGS:
		if action in RUNWAY_ACTIONS and not config.has_section_key("custom", action):
			continue
		var key: Variant = config.get_value("custom", action, DEFAULT_KEY_BINDINGS[action])
		if action in RUNWAY_ACTIONS and key is int and key == KEY_NONE:
			custom[action] = KEY_NONE
			continue
		if not key is int or not _key_is_assignable(action, key) or used.has(key):
			return
		custom[action] = key
		used[key] = true
	# A version-1 profile may already use J or Space. Keep that binding in Custom.
	for action: String in RUNWAY_ACTIONS:
		if not config.has_section_key("custom", action) and used.has(custom[action]):
			custom[action] = KEY_NONE
	_activate_key_settings(preset, custom)


func _save_key_settings(preset: String, custom: Dictionary) -> Error:
	var config := ConfigFile.new()
	config.set_value("keyboard", "version", KEY_BINDINGS_VERSION)
	config.set_value("keyboard", "preset", preset)
	for action: String in custom:
		config.set_value("custom", action, custom[action])
	var path := key_bindings_path()
	var temp_path := "%s.%d.tmp" % [path, OS.get_process_id()]
	var result := config.save(temp_path)
	if result == OK:
		result = DirAccess.rename_absolute(temp_path, path)
	if result == OK:
		_activate_key_settings(preset, custom)
	elif FileAccess.file_exists(temp_path):
		DirAccess.remove_absolute(temp_path)
	return result


func _activate_key_settings(preset: String, custom: Dictionary) -> void:
	_suppress_held_keys()
	_key_preset = preset
	_custom_key_bindings = custom
	_key_bindings = custom.duplicate() if preset == "custom" else DEFAULT_KEY_BINDINGS.duplicate()
	if preset == "arrows":
		_key_bindings.merge(ARROW_KEY_OVERRIDES, true)
	if _focused:
		for key: int in _key_bindings.values():
			if key != KEY_NONE and Input.is_physical_key_pressed(key):
				suppress_key(key)


func _key_is_assignable(action: String, key: int) -> bool:
	if key <= KEY_NONE or key >= KEY_UNKNOWN or (key < KEY_SPECIAL and key > 0x10ffff) \
			or (key == KEY_ESCAPE and action != "close"):
		return false
	return OS.find_keycode_from_string(OS.get_keycode_string(key)) == key


func set_keyboard_capture(active: bool) -> void:
	if _keyboard_capture == active:
		return
	_suppress_held_keys()
	_keyboard_capture = active


func vehicle_family() -> String:
	return _vehicle_family


func save_steering(family: String, percent: int) -> Error:
	var result := steering.save_vehicle(family, percent)
	if result == OK and family == _vehicle_family:
		_suppress_held_keys()
		disarm_pad()
	return result


func _profile_family() -> String:
	return _vehicle_family if _vehicle_family in Steering.FAMILIES else "phantom"


func binding_family() -> String:
	return _editor.vehicle_family() if _editor != null else _profile_family()


func binding_profile():
	# Only Options follows this choice. Gameplay always reads the active object.
	return _editor if _editor != null else self


func set_edit_family(family := "") -> void:
	if _settings_only or (not family.is_empty() and family not in Steering.FAMILIES):
		return
	if _editor != null:
		if _editor.vehicle_family() == family:
			return
		_editor.calibration.learning = false
		# Reselecting the same device in Options creates a fresh profile object.
		# Retain those edits without adopting a different input device.
		if joystick != null and _editor.joystick != null and _editor.joystick.identity == joystick.identity:
			_joysticks[_editor.vehicle_family()] = _editor.joystick
		_editor = null
	if family.is_empty() or family == _profile_family():
		return
	_editor = get_script().new()
	_editor._settings_only = true
	_editor._vehicle_family = family
	_editor.load_key_bindings()
	_editor.calibration = _pad_for(family)
	if joystick != null:
		_editor.joystick = _stick_for(family, joystick)


func set_vehicle_family(family: String) -> void:
	if family == _vehicle_family:
		return
	set_edit_family()
	var previous := _profile_family()
	_vehicle_family = family
	if previous != _profile_family():
		_switch_bindings(previous)
	else:
		_suppress_held_keys()
		disarm_pad()
	if _focused and family == "r6":
		for key: int in R6_TRANSLATION_KEYS:
			if Input.is_physical_key_pressed(key):
				suppress_key(key)


func _pad_for(family: String) -> PadCalibration:
	if not _calibrations.has(family):
		var profile := PadCalibration.new()
		profile.profile_family = family
		profile.load_profile()
		_calibrations[family] = profile
	return _calibrations[family]


func _stick_for(family: String, current: JoystickProfile) -> JoystickProfile:
	var next: JoystickProfile = _joysticks.get(family)
	if next == null or current.identity != next.identity:
		next = JoystickProfile.new()
		next.profile_family = family
		next.device = current.device
		next.identity = current.identity
		next.load_profile()
		_joysticks[family] = next
	next.device = current.device
	next.monitoring = current.monitoring
	next.raw.clear()
	next.pressed.clear()
	return next


func _switch_bindings(previous: String) -> void:
	disarm_pad()
	_buttons.clear()
	_axes.clear()
	load_key_bindings()
	# Preserve unsaved calibration edits for this session, but never transfer
	# a range capture, held button, stale axis sample or arm state.
	calibration.learning = false
	_calibrations[previous] = calibration
	calibration = _pad_for(_profile_family())
	if joystick != null:
		_joysticks[previous] = joystick
		joystick = _stick_for(_profile_family(), joystick)


func suppress_key(key: int) -> void:
	if key > KEY_NONE:
		_suppressed_keys[key] = true
		_key_down.erase(key)


func _suppress_held_keys() -> void:
	for key: int in _key_down.keys():
		suppress_key(key)
	for key: int in _keys:
		if _keys[key]:
			suppress_key(key)


func _suppress_held_key(action: String) -> void:
	var key := bound_key(action)
	if _keys.get(key, false):
		suppress_key(key)


func select_device(device: int) -> void:
	disarm_pad()
	calibration.learning = false
	_buttons.clear()
	_axes.clear()
	pad_id = -1
	pad_name = ""
	joystick = null
	_joysticks.clear()
	if device >= 0:
		joystick = JoystickProfile.new()
		joystick.profile_family = _profile_family()
		if device in Input.get_connected_joypads():
			joystick.device = device
			joystick.identity = JoystickProfile.fingerprint(device)
			joystick.load_profile()


func poll(focused: bool) -> void:
	if _settings_only:
		return
	var devices := Input.get_connected_joypads()
	# Options may monitor calibration for another vehicle. It receives raw
	# controller readings only, never keyboard events or a live pilot seat.
	if _editor != null:
		_editor._sample_controller(devices, focused)
	_sample_controller(devices, focused)


func _sample_controller(devices: Array[int], focused: bool) -> void:
	var selected := pad_id
	if joystick != null:
		selected = joystick.device
		if selected >= 0 and (not devices.has(selected) or joystick.identity != JoystickProfile.fingerprint(selected)):
			joystick.device = -1
			selected = -1
			disarm_pad()
	elif not devices.has(selected):
		selected = -1
		for id in devices:
			var raw_name: String = Input.get_joy_info(id).get("raw_name", "")
			if is_xbox_mapping(Input.is_joy_known(id), Input.get_joy_name(id), raw_name):
				selected = id
				break
	var axes := {}
	var buttons := {}
	var keys := {}
	if selected >= 0 and focused and joystick != null:
		joystick.poll(buttons)
		for axis: int in JoystickProfile.AXES:
			axes[axis] = joystick.value(axis)
	elif selected >= 0 and focused:
		for axis in PAD_AXES:
			axes[axis] = Input.get_joy_axis(selected, axis)
		# Any logical channel can be assigned to the fourth physical axis.
		axes[JOY_AXIS_RIGHT_Y] = Input.get_joy_axis(selected, JOY_AXIS_RIGHT_Y)
		for button in BUTTON_ACTIONS:
			if Input.is_joy_button_pressed(selected, button):
				buttons[button] = true
		for button in [JOY_BUTTON_B, JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER]:
			if Input.is_joy_button_pressed(selected, button):
				buttons[button] = true
	pad_name = Input.get_joy_name(selected) if selected >= 0 else ""
	if _settings_only:
		_focused = focused
		pad_id = selected
		_axes = axes
		_buttons = buttons
		if focused and selected >= 0:
			calibration.sample_range(axes)
		else:
			calibration.learning = false
		return
	if focused:
		for key: int in _suppressed_keys.keys():
			if not Input.is_physical_key_pressed(key):
				_suppressed_keys.erase(key)
		var sampled := NV_SAMPLE_ACTIONS if _vehicle_family == "nevaldi-nv001" else AXIS_ACTIONS
		for action: String in sampled:
			var key := bound_key(action)
			if key != KEY_NONE and Input.is_physical_key_pressed(key):
				keys[key] = true
		if _vehicle_family == "r6":
			for key: int in R6_TRANSLATION_KEYS:
				if Input.is_physical_key_pressed(key):
					keys[key] = true
	sample_state(focused, selected, axes, buttons, keys)


static func is_xbox_mapping(known: bool, mapped_name: String, raw_name: String) -> bool:
	var names := (mapped_name + " " + raw_name).to_lower().replace("x-box", "xbox")
	return known and ("xbox" in names or "xinput" in names)


func sample_state(focused: bool, device_id: int, axes: Dictionary, buttons: Dictionary, keys: Dictionary) -> void:
	var rotation_key := bound_key("runway_rotate")
	if focused and _focused and not _keyboard_capture and _keys.get(rotation_key, false) and not keys.get(rotation_key, false):
		_capture_released_rotation_pitch()
	if focused != _focused:
		_suppress_held_keys()
		for key: int in keys:
			if keys[key]:
				suppress_key(key)
	if device_id != pad_id or focused != _focused:
		disarm_pad()
		_key_down.clear()
		calibration.learning = false
	elif focused and device_id >= 0:
		calibration.sample_range(axes)
	pad_id = device_id
	_focused = focused
	_axes = axes
	_buttons = buttons
	_keys = keys
	if not pad_ready and focused and device_id >= 0 and buttons.is_empty() and _axes_centered():
		pad_ready = true
	if not buttons.get(JOY_BUTTON_B, false):
		_reset_hold()


func notify_disconnect(device: int, connected: bool) -> void:
	if _editor != null:
		_editor.notify_disconnect(device, connected)
	if not connected and joystick != null and joystick.device == device:
		joystick.device = -1
		disarm_pad()
	if device == pad_id and not connected:
		sample_state(_focused, -1, {}, {}, _keys)
		pad_name = ""


func arm_pad() -> bool:
	if _settings_only or not pad_ready or calibration.learning or not _axes_centered():
		return false
	# Either button can be the pilot's intentional arming gesture.
	for button in _buttons:
		if button != JOY_BUTTON_LEFT_STICK and button != JOY_BUTTON_START:
			return false
	pad_armed = true
	return true


func disarm_pad() -> void:
	pad_armed = false
	pad_ready = false
	# Pausing can suppress the release event. Readiness still requires a neutral sample.
	_button_down.clear()
	_reset_hold()


func _axes_centered() -> bool:
	if joystick != null:
		if not joystick.ready():
			return false
		for target: int in joystick.axes:
			var raw: float = joystick.raw.get(joystick.axes[target], NAN)
			if not is_finite(raw) or joystick.value(target) != 0.0:
				return false
			if target in [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT] and absf(raw - joystick.centers[target]) > joystick.trigger_zone:
				return false
	for axis in PAD_AXES:
		if axis == JOY_AXIS_TRIGGER_LEFT or axis == JOY_AXIS_TRIGGER_RIGHT:
			if _trigger(axis) > 0.0:
				return false
		elif _stick(axis) != 0.0:
			return false
	return _vehicle_family not in ["r6", "nevaldi-nv001"] or is_zero_approx(_stick(JOY_AXIS_RIGHT_Y))


func _stick(axis: int) -> float:
	if joystick != null:
		return _axes.get(axis, 0.0)
	return calibration.stick(axis, _axes)


func _trigger(axis: int) -> float:
	if joystick != null:
		return _axes.get(axis, 0.0)
	return calibration.trigger(axis, _axes)


func axis_monitor() -> Dictionary:
	return {"pitch": _stick(JOY_AXIS_LEFT_Y), "roll": _stick(JOY_AXIS_LEFT_X),
		"yaw": _stick(JOY_AXIS_RIGHT_X), "ry": _stick(JOY_AXIS_RIGHT_Y),
		"increase": _trigger(JOY_AXIS_TRIGGER_RIGHT), "decrease": _trigger(JOY_AXIS_TRIGGER_LEFT)}


func calibrate_center() -> bool:
	disarm_pad()
	return _focused and pad_id >= 0 and _buttons.is_empty() and is_zero_approx(_trigger(JOY_AXIS_TRIGGER_LEFT)) \
		and is_zero_approx(_trigger(JOY_AXIS_TRIGGER_RIGHT)) and calibration.capture_center(_axes)


func _key_pressed(action: String) -> bool:
	if not _focused or _keyboard_capture:
		return false
	var key := bound_key(action)
	return key != KEY_NONE and _keys.get(key, false) and not _suppressed_keys.has(key)


func _key_axis(positive: String, negative: String) -> float:
	return float(_key_pressed(positive)) - float(_key_pressed(negative))


func _collective_rate() -> float:
	var pad := _trigger(JOY_AXIS_TRIGGER_RIGHT) - _trigger(JOY_AXIS_TRIGGER_LEFT) if pad_armed else 0.0
	return clampf(pad + _key_axis("collective_up", "collective_down"), -1.0, 1.0)


func _booster_rate() -> float:
	return clampf(_shoulder_axis() + _key_axis("boost_up", "boost_down"), -1.0, 1.0)


func reset_demands(collective_value := 0.0, booster_value := 0.0) -> void:
	set_power_targets(collective_value, booster_value)
	_suppress_held_keys()
	clear_manual_pitch()
	_pitch_attitude_hold.reset()
	_yaw_trim.reset()
	var owned_pitch := _last_axes.has("pitch")
	var owned_yaw := _last_axes.has("yaw")
	var owned_wheel_drive := _last_axes.has("wheel_drive")
	release_vertical_speed_lever()
	_last_axes.clear()
	if owned_pitch:
		_last_axes["pitch"] = null
	if owned_yaw:
		_last_axes["yaw"] = null
	if owned_wheel_drive:
		_last_axes["wheel_drive"] = null


func resample_owned_axes() -> void:
	# A pending centre command can be discarded when telemetry stops or the sortie pauses.
	for field in _last_axes:
		_last_axes[field] = null
	_suppress_held_keys()


func release_vertical_speed_lever(panel_override := false) -> void:
	if not panel_override and not _last_axes.has("vertical_speed_m_s") and not _vs_wait_for_center:
		return
	_last_axes.erase("vertical_speed_m_s")
	_vs_wait_for_center = not is_zero_approx(_collective_rate())


func observe_vertical_speed(command: Dictionary, waiting: bool) -> void:
	if not command.has("stability_mode"):
		return
	if command.stability_mode != "attitude_vs":
		release_vertical_speed_lever()
		return
	# Keep ownership of a released lever until the solver reports the zero target.
	# A pause can discard the queued release before the bridge sends it.
	if waiting or _last_axes.get("vertical_speed_m_s") != 0.0:
		return
	var measured: Variant = command.get("vertical_speed_m_s")
	if (measured is float or measured is int) and is_finite(float(measured)):
		if float(measured) == 0.0:
			_last_axes.erase("vertical_speed_m_s")
		else:
			_last_axes["vertical_speed_m_s"] = null


func set_power_targets(collective_value: float, booster_value: float) -> void:
	collective = clampf(collective_value, 0.0, 1.0)
	booster = clampf(booster_value, 0.0, 1.0)


func set_manual_pitch(value: float) -> void:
	if not is_finite(value):
		return
	_suppress_held_key("runway_rotate")
	_set_pitch_hold(value, _pressed_pitch_keys(), _pad_pitch())


func clear_manual_pitch() -> void:
	_suppress_held_key("runway_rotate")
	_held_pitch = null
	_rotation_key_eligible = false
	_clear_pitch_capture()
	pitch_target = 0.0


func set_pitch_feedback(view: Dictionary) -> void:
	_pitch_attitude_hold.set_feedback(view)
	if _pitch_attitude_hold.incompatible_mode and (_space_release_armed or _pitch_attitude_hold.target_angle_deg != null):
		clear_manual_pitch()


func set_yaw_feedback(view: Dictionary) -> void:
	_yaw_trim.set_feedback(view)


func capture_yaw_trim() -> bool:
	_suppress_held_key("yaw_right")
	_suppress_held_key("yaw_left")
	return _yaw_trim.capture_heading()


func clear_yaw_trim() -> void:
	_suppress_held_key("yaw_right")
	_suppress_held_key("yaw_left")
	_yaw_trim.clear_heading()


func sync_demands(command: Dictionary) -> void:
	if command.has("collective") and is_zero_approx(_collective_rate()):
		collective = clampf(float(command.collective), 0.0, 1.0)
	var pair: Array = command.get("booster_throttle", [])
	if pair.size() == 2 and is_zero_approx(_booster_rate()):
		booster = clampf((float(pair[0]) + float(pair[1])) * 0.5, 0.0, 1.0)


func get_axis_patch(delta: float, wheel_drive_allowed := false, runway_pitch_allowed := false,
		vertical_speed_mode := false, lift_locked := false) -> Dictionary:
	var patch := {}
	_update_pitch(runway_pitch_allowed)
	if _axis_changed("pitch", pitch_target):
		patch.pitch = pitch_target
	var roll_keys := _key_axis("roll_right", "roll_left") * (1.0 if calibration.full_keys else 0.46)
	_add_axis(patch, "roll", JOY_AXIS_LEFT_X, roll_keys)
	var roll_stick := _stick(JOY_AXIS_LEFT_X) if pad_armed else 0.0
	var yaw_stick := _stick(JOY_AXIS_RIGHT_X) if pad_armed else 0.0
	var pilot_rolling := not is_zero_approx(roll_keys) or absf(roll_stick) > 0.01
	var yaw_keys := _key_axis("yaw_right", "yaw_left")
	# Let trim see the original stick for takeover. Tune only manual
	# input and heading key increments, never the heading correction.
	var gain := Steering.gain(steering.percent("phantom"))
	var demand := _yaw_trim.command(yaw_keys * gain, yaw_stick, pilot_rolling, delta)
	if not is_zero_approx(yaw_stick):
		demand = Steering.shape(demand, gain)
	var yaw := snappedf(demand, 0.001)
	if calibration.full_keys and not is_zero_approx(yaw_keys):
		_yaw_trim.clear_heading()
		yaw = Steering.shape(clampf(yaw_keys + yaw_stick, -1.0, 1.0), gain)
	if _axis_changed("yaw", yaw):
		patch.yaw = yaw
	var wheel_drive := 1.0 if wheel_drive_allowed and _key_pressed("wheel_drive") else 0.0
	if _axis_changed("wheel_drive", wheel_drive):
		patch.wheel_drive = [wheel_drive, wheel_drive, wheel_drive, wheel_drive]
	# A delayed frame must not turn a short press into seconds of extra thrust.
	var step := clampf(delta, 0.0, RATE_STEP_LIMIT_S)
	var previous_booster := snappedf(booster, 0.001)
	var lift := _collective_rate()
	if _vs_wait_for_center:
		_vs_wait_for_center = not is_zero_approx(lift)
		if vertical_speed_mode:
			lift = 0.0
	if vertical_speed_mode:
		if not lift_locked and (not is_zero_approx(lift) or _last_axes.has("vertical_speed_m_s")):
			var target := snappedf(lift * PHANTOM_MAX_VERTICAL_SPEED_M_S, 0.001)
			if _axis_changed("vertical_speed_m_s", target):
				patch.vertical_speed_m_s = target
	else:
		_last_axes.erase("vertical_speed_m_s")
		if not lift_locked:
			var previous_collective := snappedf(collective, 0.001)
			collective = clampf(collective + lift * COLLECTIVE_RATE * step, 0.0, 1.0)
			if not is_equal_approx(previous_collective, snappedf(collective, 0.001)):
				patch.collective = snappedf(collective, 0.001)
	booster = clampf(booster + _booster_rate() * BOOSTER_RATE * step, 0.0, 1.0)
	if not is_equal_approx(previous_booster, snappedf(booster, 0.001)):
		var target := snappedf(booster, 0.001)
		patch.booster_throttle = [target, target]
	return patch


func road_axes(direct_fans := false) -> Dictionary:
	var roll_stick := _stick(JOY_AXIS_LEFT_X) if pad_armed else 0.0
	var yaw_stick := _stick(JOY_AXIS_RIGHT_X) if pad_armed else 0.0
	var yaw_keys := _key_axis("yaw_right", "yaw_left")
	var axes := {
		"pitch": clampf(_key_axis("pitch_up", "pitch_down") + _pad_pitch(), -1.0, 1.0),
		"roll": clampf(_key_axis("roll_right", "roll_left") + roll_stick, -1.0, 1.0),
		"yaw": clampf(yaw_keys + yaw_stick, -1.0, 1.0),
		"lift": _collective_rate(),
	}
	if _vehicle_family == "r6" and direct_fans:
		# The legacy fan bank uses the right stick for cabin yaw, and the
		# boost controls for the shaft governor. Road mixing stays the default.
		axes["governor"] = _booster_rate()
	elif _vehicle_family == "r6":
		# Road's arrow keys drive common tilt. The Xbox right stick mirrors that
		# input, leaving the bumpers to command differential yaw.
		var translation_stick := _stick(JOY_AXIS_RIGHT_Y) if pad_armed else 0.0
		axes["translate_x"] = clampf(_unbound_axis(KEY_UP, KEY_DOWN) - translation_stick, -1.0, 1.0)
		axes["translate_y"] = clampf(_unbound_axis(KEY_RIGHT, KEY_LEFT) + yaw_stick, -1.0, 1.0)
		axes["yaw"] = clampf(yaw_keys + _shoulder_axis(), -1.0, 1.0)
	elif _vehicle_family == "ricochet":
		axes["differential"] = _booster_rate()
	elif _vehicle_family == "habilis":
		axes["ballast"] = _booster_rate()
	elif _vehicle_family == "nevaldi-nv001":
		# The power lever keeps the same two triggers on both vehicles.
		# J and the calibrated right stick brake without occupying pitch.
		var brake_stick := _stick(JOY_AXIS_RIGHT_Y) if pad_armed else 0.0
		axes["brake"] = maxf(float(_key_pressed("wheel_drive")), brake_stick)
		axes["nv_lift"] = _booster_rate()
		# Keep the two road pedals independent even with both keys down.
		axes["nv_drive_key"] = _key_pressed("pitch_up")
		axes["nv_brake_key"] = _key_pressed("pitch_down")
		var fine := _key_axis("pods_forward", "pods_vertical")
		if pad_armed:
			fine += float(_buttons.get(JOY_BUTTON_DPAD_DOWN, false)) - float(_buttons.get(JOY_BUTTON_DPAD_UP, false))
		axes.yaw = clampf(axes.yaw + NV_FINE_STEER * clampf(fine, -1.0, 1.0), -1.0, 1.0)
	# Pass sensitivity only to the local mixer. NV steering combines both
	# sticks on road, while R6 uses bumpers for turn rate in the mixed layout.
	var percent := steering.percent(_vehicle_family)
	if percent != Steering.DEFAULT:
		axes["steering_percent"] = percent
	return axes


func _unbound_axis(positive: int, negative: int) -> float:
	if not _focused or _keyboard_capture:
		return 0.0
	var up: bool = action_bound_to(positive).is_empty() and _keys.get(positive, false) == true and not _suppressed_keys.has(positive)
	var down: bool = action_bound_to(negative).is_empty() and _keys.get(negative, false) == true and not _suppressed_keys.has(negative)
	return float(up) - float(down)


func _shoulder_axis() -> float:
	if not pad_armed:
		return 0.0
	return float(_buttons.get(JOY_BUTTON_RIGHT_SHOULDER, false)) - float(_buttons.get(JOY_BUTTON_LEFT_SHOULDER, false))


func _pressed_pitch_keys() -> int:
	return (PITCH_UP_HELD if _key_pressed("pitch_up") else 0) \
		| (PITCH_DOWN_HELD if _key_pressed("pitch_down") else 0)


func _pad_pitch() -> float:
	# Godot reports stick back/down as positive Y. The aircraft accepts +pitch nose-up.
	return _stick(JOY_AXIS_LEFT_Y) if pad_armed else 0.0


func _set_pitch_hold(value: float, keys: int, stick: float) -> void:
	_clear_pitch_capture()
	pitch_target = snappedf(clampf(value, -1.0, 1.0), 0.001)
	_held_pitch = pitch_target
	_held_pitch_keys = keys
	_held_pitch_stick = stick


func _clear_pitch_capture() -> void:
	_space_release_armed = false
	_pitch_attitude_hold.clear()


func _capture_released_rotation_pitch() -> void:
	_rotation_key_eligible = false
	if _space_release_armed:
		_space_release_armed = false
		_pitch_attitude_hold.capture(pitch_target)


func _update_pitch(runway_pitch_allowed: bool) -> void:
	var keys := _pressed_pitch_keys()
	var stick := _pad_pitch()
	if _rotation_key_eligible and not runway_pitch_allowed:
		_suppress_held_key("runway_rotate")
	var rotate := runway_pitch_allowed and _key_pressed("runway_rotate")
	if rotate and not _rotation_key_eligible:
		_set_pitch_hold(RUNWAY_ROTATION_PITCH, keys, stick)
		_space_release_armed = true
	elif _held_pitch != null:
		var new_key := (keys & ~_held_pitch_keys) != 0
		var moved_stick := not is_zero_approx(stick) and absf(stick - _held_pitch_stick) >= PITCH_STICK_TAKEOVER
		if new_key or moved_stick:
			_held_pitch = null
			_clear_pitch_capture()
			_suppress_held_key("runway_rotate")
		else:
			_held_pitch_keys &= keys
			if is_zero_approx(stick):
				_held_pitch_stick = 0.0
	_rotation_key_eligible = rotate
	if _held_pitch == null:
		var keyboard_pitch := (1.0 if calibration.full_keys else 0.34) * (float((keys & PITCH_UP_HELD) != 0) - float((keys & PITCH_DOWN_HELD) != 0))
		pitch_target = snappedf(clampf(keyboard_pitch + stick, -1.0, 1.0), 0.001)
	else:
		var corrected: Variant = _pitch_attitude_hold.trim_demand()
		if corrected != null:
			pitch_target = snappedf(float(corrected), 0.001)


func _add_axis(patch: Dictionary, field: String, axis: int, keyboard: float) -> void:
	var value := snappedf(clampf(keyboard + (_stick(axis) if pad_armed else 0.0), -1.0, 1.0), 0.001)
	if _axis_changed(field, value):
		patch[field] = value


func _axis_changed(field: String, value: float) -> bool:
	var previous: Variant = _last_axes.get(field, 0.0)
	if previous != null and is_equal_approx(value, float(previous)):
		return false
	_last_axes[field] = value
	return true


func action_for_event(event: InputEvent) -> String:
	if _settings_only:
		return ""
	if event is InputEventKey:
		var key: Key = event.physical_keycode
		if not event.pressed:
			if _focused and not _keyboard_capture and key == bound_key("runway_rotate"):
				_capture_released_rotation_pitch()
			_key_down.erase(key)
			_suppressed_keys.erase(key)
		elif _keyboard_capture:
			suppress_key(key)
		elif _focused and not event.echo and not _key_down.has(key) and not _suppressed_keys.has(key):
			var action := action_bound_to(key)
			if _vehicle_family == "r6":
				if key == KEY_X and action.is_empty():
					action = "toggle_engine"
				elif key == KEY_SPACE and action in ["", "runway_rotate"]:
					action = "feather"
			if _vehicle_family == "nevaldi-nv001" and action in NV_FINE_KEYS:
				return ""
			if not action.is_empty() and not action in AXIS_ACTIONS:
				_key_down[key] = true
				return _vehicle_action(action)
		return ""
	if not _focused:
		return ""
	if event is InputEventJoypadButton and pad_ready and event.device == pad_id:
		var button: int = event.button_index
		if joystick != null:
			var logical: Variant = joystick.buttons.find_key(button)
			if logical == null:
				return ""
			button = logical
		if not event.pressed:
			_button_down.erase(button)
			if button == JOY_BUTTON_B:
				_reset_hold()
		elif not _button_down.has(button) and BUTTON_ACTIONS.has(button):
			_button_down[button] = true
			var action: String = BUTTON_ACTIONS[button]
			if _vehicle_family == "nevaldi-nv001" and action in NV_FINE_KEYS:
				return ""
			if pad_armed or action in ["help", "camera", "arm_pad", "start_or_pause"]:
				return _vehicle_action(action)
	return ""


func drain_hold_action(delta: float) -> String:
	if pad_armed and _buttons.get(JOY_BUTTON_B, false) and not _hold_fired:
		_hold_time += clampf(delta, 0.0, RATE_STEP_LIMIT_S)
		if _hold_time >= AIRBRAKE_HOLD_S - 0.000001:
			_hold_fired = true
			return _vehicle_action("airbrake")
	return ""


func _vehicle_action(action: String) -> String:
	match _vehicle_family:
		"r6":
			match action:
				"deploy_wings": return "toggle_engine"
				"legs": return "toggle_cabin_level"
				"airbrake": return "feather"
		"harpie":
			match action:
				"legs": return "cycle_posture"
				"manual_collective", "airbrake": return "center_axes"
		"ricochet":
			match action:
				"legs": return "toggle_reverse"
				"brakes", "airbrake": return "cut_throttle"
	return action


func _reset_hold() -> void:
	_hold_time = 0.0
	_hold_fired = false
