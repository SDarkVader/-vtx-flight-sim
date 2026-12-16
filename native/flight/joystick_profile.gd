extends RefCounted
## Opt-in, session-selected device. Never infer which physical channel moves an aircraft.

const AXES := [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y, JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y,
	JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT]
const BUTTONS := [JOY_BUTTON_A, JOY_BUTTON_X, JOY_BUTTON_Y, JOY_BUTTON_BACK, JOY_BUTTON_START,
	JOY_BUTTON_LEFT_STICK, JOY_BUTTON_RIGHT_STICK, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_UP,
	JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_B, JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER]

var device := -1
var identity := ""
var profile_family := ""
var axes := {}
var buttons := {}
var reversed := {}
var centers := {}
var zone := 0.15
var trigger_zone := 0.05
var curve := 1.0
var raw := {}
var pressed: Array[int] = []
var monitoring := false


static func fingerprint(id: int) -> String:
	var info := Input.get_joy_info(id)
	return JSON.stringify([Input.get_joy_guid(id), Input.get_joy_name(id), info.get("raw_name", ""),
		info.get("vendor_id", -1), info.get("product_id", -1)]).sha256_text()


func unique_device() -> bool:
	if device < 0 or identity.is_empty() or device not in Input.get_connected_joypads() or fingerprint(device) != identity:
		return false
	for id: int in Input.get_connected_joypads():
		if id != device and fingerprint(id) == identity:
			return false
	return true


func clear() -> void:
	axes.clear()
	buttons.clear()
	reversed.clear()
	centers.clear()
	zone = 0.15
	trigger_zone = 0.05
	curve = 1.0


func bind_axis(target: int, physical: int) -> bool:
	if target not in AXES or physical < -1 or physical >= JOY_AXIS_MAX:
		return false
	if physical >= 0 and physical in axes.values() and axes.get(target) != physical:
		return false
	centers.erase(target)
	reversed.erase(target)
	if physical < 0:
		axes.erase(target)
	else:
		axes[target] = physical
	return true


func bind_button(target: int, physical: int) -> bool:
	if target not in BUTTONS or physical < -1 or physical >= JOY_BUTTON_MAX:
		return false
	if physical >= 0 and physical in buttons.values() and buttons.get(target) != physical:
		return false
	if physical < 0:
		buttons.erase(target)
	else:
		buttons[target] = physical
	return true


func capture_center() -> bool:
	if device < 0 or not pressed.is_empty() or axes.is_empty():
		return false
	var next := {}
	for target: int in axes:
		var value: float = raw.get(axes[target], NAN)
		if not is_finite(value) or absf(value) > 1.0:
			return false
		if target in [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT]:
			if absf(value) > 0.35 and absf(value) < 0.65:
				return false
		elif absf(value) > 0.35:
			return false
		next[target] = value
	centers = next
	return true


func ready() -> bool:
	return device >= 0 and (not axes.is_empty() or not buttons.is_empty()) and centers.size() == axes.size()


func value(target: int) -> float:
	if not axes.has(target) or not centers.has(target):
		return 0.0
	var c: float = centers[target]
	var sample: float = raw.get(axes[target], c)
	if not is_finite(sample):
		return 0.0
	var delta := sample - c
	var travel := clampf(delta / maxf(0.01, 1.0 - c if delta > 0.0 else 1.0 + c), -1.0, 1.0)
	if reversed.get(target, false):
		travel = -travel
	if target in [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT]:
		return clampf((travel - trigger_zone) / (1.0 - trigger_zone), 0.0, 1.0)
	var active := maxf(absf(travel) - zone, 0.0) / (1.0 - zone)
	return signf(travel) * (pow(active, curve) if target == JOY_AXIS_RIGHT_X else active)


func poll(output: Dictionary) -> void:
	raw.clear()
	pressed.clear()
	if monitoring:
		for i in JOY_AXIS_MAX:
			raw[i] = Input.get_joy_axis(device, i)
		for i in JOY_BUTTON_MAX:
			if Input.is_joy_button_pressed(device, i):
				pressed.append(i)
	else:
		for i: int in axes.values():
			raw[i] = Input.get_joy_axis(device, i)
		for i: int in buttons.values():
			if Input.is_joy_button_pressed(device, i):
				pressed.append(i)
	for target: int in buttons:
		if buttons[target] in pressed:
			output[target] = true


func _legacy_path() -> String:
	return "user://joystick_%s.cfg" % identity


func path() -> String:
	return _legacy_path() if profile_family.is_empty() else "user://joystick_%s_%s.cfg" % [identity, profile_family]


func save() -> Error:
	if not unique_device() or not ready():
		return ERR_UNCONFIGURED
	var cfg := ConfigFile.new()
	cfg.set_value("device", "identity", identity)
	cfg.set_value("device", "version", 1)
	for field: String in ["axes", "buttons", "reversed", "centers", "zone", "trigger_zone", "curve"]:
		cfg.set_value("input", field, get(field))
	var temp := "%s.%d.tmp" % [path(), OS.get_process_id()]
	var result := cfg.save(temp)
	if result == OK:
		result = DirAccess.rename_absolute(temp, path())
	return result


func load_profile() -> bool:
	clear()
	var cfg := ConfigFile.new()
	var source := path()
	if not FileAccess.file_exists(source):
		source = _legacy_path()
	if not unique_device() or cfg.load(source) != OK or cfg.get_value("device", "identity", "") != identity \
			or cfg.get_value("device", "version", 0) != 1:
		return false
	var clean := {}
	for field: String in ["axes", "buttons", "reversed", "centers"]:
		var table: Variant = cfg.get_value("input", field, null)
		if not table is Dictionary:
			return false
		clean[field] = table
	for field: String in ["axes", "buttons"]:
		var seen := {}
		for key: Variant in clean[field]:
			var channel: Variant = clean[field][key]
			if not key is int or not channel is int or channel < 0 or seen.has(channel):
				return false
			if field == "axes":
				if key not in AXES or channel >= JOY_AXIS_MAX:
					return false
			elif key not in BUTTONS or channel >= JOY_BUTTON_MAX:
				return false
			seen[channel] = true
	for key: Variant in clean.axes:
		var c: Variant = clean.centers.get(key)
		if not (c is float or c is int) or not is_finite(c) or absf(c) > 1.0 \
				or not clean.reversed.get(key, false) is bool:
			return false
		if key in [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT]:
			if absf(c) > 0.35 and absf(c) < 0.65:
				return false
		elif absf(c) > 0.35:
			return false
	if clean.centers.size() != clean.axes.size():
		return false
	for field: String in ["zone", "trigger_zone", "curve"]:
		var number: Variant = cfg.get_value("input", field, null)
		if not (number is int or number is float) or not is_finite(number):
			return false
		if number < (1.0 if field == "curve" else 0.0) or number > (3.0 if field == "curve" else 0.49):
			return false
		clean[field] = number
	for field: String in clean:
		set(field, clean[field])
	return true
