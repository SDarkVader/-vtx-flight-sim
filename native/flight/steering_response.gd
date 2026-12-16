extends RefCounted
## Per-vehicle response applied to calibrated inputs, before physical command scaling.
## Keep it independent of keyboard bindings and device-specific calibration files.

const PATH := "user://vehicle_steering.cfg"
const FAMILIES := ["phantom", "r6", "harpie", "ricochet", "habilis", "nevaldi-nv001"]
const MINIMUM := 25
const DEFAULT := 100
const MAXIMUM := 200
var _values := {}
var _path: String


func _init(path := PATH) -> void:
	_path = path


func percent(family: String) -> int:
	return _values.get(family, DEFAULT)


static func gain(value: Variant) -> float:
	return value * 0.01 if value is int and value >= MINIMUM and value <= MAXIMUM else 1.0


static func shape(axis: float, sensitivity: float) -> float:
	# Odd, strictly increasing. The slope at centre is sensitivity. Full
	# travel, exact neutral and the default response pass through unchanged.
	if sensitivity == 1.0 or axis == 0.0 or absf(axis) == 1.0:
		return axis
	return axis * sensitivity / (1.0 + (sensitivity - 1.0) * absf(axis))


static func _supported(config: ConfigFile) -> bool:
	var version: Variant = config.get_value("steering", "version", 0)
	return version is int and version == 1


func load_profile() -> void:
	_values.clear()
	var config := ConfigFile.new()
	if config.load(_path) != OK or not _supported(config):
		return
	for family: String in FAMILIES:
		var value: Variant = config.get_value("percent", family, DEFAULT)
		if value is int and value >= MINIMUM and value <= MAXIMUM:
			_values[family] = value


func save_vehicle(family: String, value: int) -> Error:
	if family not in FAMILIES or value < MINIMUM or value > MAXIMUM:
		return ERR_INVALID_PARAMETER
	var config := ConfigFile.new()
	if FileAccess.file_exists(_path):
		var read := config.load(_path)
		if read != OK:
			return read
		if not _supported(config):
			return ERR_INVALID_DATA
	config.set_value("steering", "version", 1)
	config.set_value("percent", family, value)
	var temporary := "%s.%d.tmp" % [_path, OS.get_process_id()]
	var result := config.save(temporary)
	if result == OK:
		result = DirAccess.rename_absolute(temporary, _path)
	if result == OK:
		_values[family] = value
	elif FileAccess.file_exists(temporary):
		DirAccess.remove_absolute(temporary)
	return result
