extends RefCounted
## Normalise one SDL-mapped Xbox pad. Endpoints, centre and dead band are applied
## before steering response. A response curve changes sensitivity, never authority.

const PATH := "user://xbox_controls.cfg"
const STICKS := [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y, JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y]
const LOGICAL := STICKS
const NAMES := ["LX", "LY", "RX", "RY"]
const LINEAR_MAP := STICKS
var profile_family := ""
var mapping: Array = LINEAR_MAP.duplicate()
var inverted := [false, false, false, false]
var center := [0.0, 0.0, 0.0, 0.0]
var low := [-1.0, -1.0, -1.0, -1.0]
var high := [1.0, 1.0, 1.0, 1.0]
var stick_zone := 0.15
var trigger_zone := 0.05
var yaw_curve := 1.0
var swap_triggers := false
var full_keys := false
var learning := false
var _low: Array = []
var _high: Array = []

func reset_defaults() -> void:
	mapping = LINEAR_MAP.duplicate()
	inverted = [false, false, false, false]
	center.fill(0.0)
	low.fill(-1.0)
	high.fill(1.0)
	stick_zone = 0.15
	trigger_zone = 0.05
	yaw_curve = 1.0
	swap_triggers = false
	full_keys = false
	learning = false

func stick(axis: int, axes: Dictionary) -> float:
	var slot := LOGICAL.find(axis)
	if slot < 0:
		return 0.0
	var channel: int = mapping[slot]
	var i := STICKS.find(channel)
	var c := float(center[i])
	var raw := clampf(float(axes.get(channel, c)), -1.0, 1.0) - c
	var span := float(high[i]) - c if raw >= 0.0 else c - float(low[i])
	var travel := clampf(absf(raw) / maxf(span, 0.01), 0.0, 1.0)
	var active := maxf(travel - stick_zone, 0.0) / (1.0 - stick_zone)
	if axis == JOY_AXIS_RIGHT_X:
		active = pow(active, yaw_curve)
	return signf(raw) * active * (-1.0 if inverted[slot] else 1.0)

func trigger(axis: int, axes: Dictionary) -> float:
	if swap_triggers:
		axis = JOY_AXIS_TRIGGER_RIGHT if axis == JOY_AXIS_TRIGGER_LEFT else JOY_AXIS_TRIGGER_LEFT
	return clampf((float(axes.get(axis, 0.0)) - trigger_zone) / (1.0 - trigger_zone), 0.0, 1.0)

func assign(slot: int, channel: int) -> void:
	if slot < 0 or slot >= LOGICAL.size() or not channel in STICKS:
		return
	var previous := mapping.find(channel)
	if previous >= 0:
		mapping[previous] = mapping[slot]
	mapping[slot] = channel

func capture_center(axes: Dictionary) -> bool:
	for a: int in STICKS:
		if not axes.has(a) or not is_finite(float(axes[a])) or absf(float(axes[a])) > 0.35:
			return false
	for i in STICKS.size():
		center[i] = float(axes[STICKS[i]])
	return true

func begin_range() -> void:
	_low = center.duplicate()
	_high = center.duplicate()
	learning = true

func sample_range(axes: Dictionary) -> void:
	if learning:
		for i in STICKS.size():
			var raw := clampf(float(axes.get(STICKS[i], center[i])), -1.0, 1.0)
			_low[i] = minf(float(_low[i]), raw)
			_high[i] = maxf(float(_high[i]), raw)

func finish_range() -> bool:
	if not learning:
		return false
	learning = false
	for i in STICKS.size():
		if not is_finite(_low[i]) or not is_finite(_high[i]) or _low[i] > -0.5 or _high[i] < 0.5:
			return false
	low = _low.duplicate()
	high = _high.duplicate()
	return true

func profile_path() -> String:
	return PATH if profile_family.is_empty() else "user://xbox_controls_%s.cfg" % profile_family

func load_profile(path := "") -> void:
	reset_defaults()
	if path.is_empty():
		path = profile_path()
		if not FileAccess.file_exists(path):
			path = PATH
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK or cfg.get_value("pad", "version", 0) != 1:
		return
	var seen := []
	for i in LOGICAL.size():
		# Older v1 profiles mapped three commands onto any of four axes.
		# Give the fourth command the remaining axis, never a duplicate.
		if i == 3 and not cfg.has_section_key("map", "3"):
			for axis: int in STICKS:
				if axis not in seen:
					seen.append(axis)
					break
			continue
		var a: Variant = cfg.get_value("map", str(i), LINEAR_MAP[i])
		if not a is int or not a in STICKS or a in seen:
			return
		seen.append(a)
	mapping = seen
	for i in LOGICAL.size():
		inverted[i] = cfg.get_value("invert", str(i), false) == true
	for i in STICKS.size():
		center[i] = _read_float(cfg, "center", str(i), 0.0, -0.35, 0.35)
		low[i] = _read_float(cfg, "low", str(i), -1.0, -1.0, -0.5)
		high[i] = _read_float(cfg, "high", str(i), 1.0, 0.5, 1.0)
	stick_zone = _read_float(cfg, "pad", "stick_zone", 0.15, 0.0, 0.49)
	trigger_zone = _read_float(cfg, "pad", "trigger_zone", 0.05, 0.0, 0.49)
	yaw_curve = _read_float(cfg, "pad", "yaw_curve", 1.7, 1.0, 3.0)
	swap_triggers = cfg.get_value("pad", "swap_triggers", false) == true
	full_keys = cfg.get_value("keyboard", "full_keys", false) == true

func _read_float(cfg: ConfigFile, section: String, key: String, fallback: float, minimum: float, maximum: float) -> float:
	var v: Variant = cfg.get_value(section, key, fallback)
	if not (v is float or v is int) or not is_finite(float(v)):
		return fallback
	return clampf(float(v), minimum, maximum)

func save_profile(path := "") -> Error:
	if path.is_empty():
		path = profile_path()
	var cfg := ConfigFile.new()
	cfg.set_value("pad", "version", 1)
	cfg.set_value("pad", "stick_zone", stick_zone)
	cfg.set_value("pad", "trigger_zone", trigger_zone)
	cfg.set_value("pad", "yaw_curve", yaw_curve)
	cfg.set_value("pad", "swap_triggers", swap_triggers)
	cfg.set_value("keyboard", "full_keys", full_keys)
	for i in LOGICAL.size():
		cfg.set_value("map", str(i), mapping[i])
		cfg.set_value("invert", str(i), inverted[i])
	for i in STICKS.size():
		cfg.set_value("center", str(i), center[i])
		cfg.set_value("low", str(i), low[i])
		cfg.set_value("high", str(i), high[i])
	var temp := "%s.%d.tmp" % [path, OS.get_process_id()]
	var result := cfg.save(temp)
	if result == OK:
		result = DirAccess.rename_absolute(temp, path)
	if result != OK and FileAccess.file_exists(temp):
		DirAccess.remove_absolute(temp)
	return result
