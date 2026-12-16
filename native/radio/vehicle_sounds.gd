extends Node
## One non-positional player for the selected vehicle only. No flight commands.
## Keep both decoded loops for that vehicle so crossing a threshold does no I/O.

const Selector = preload("res://ui/road_vehicle_selector.gd")
const StudioAudio = preload("res://radio/studio_audio.gd")
const Exchange = preload("res://tools/exchange_file.gd")
const SLOTS := {"idle": "Idle", "moving": "Moving"}
const DEFAULT_VOLUME := 50
var settings_path := "user://vehicle-sounds.json"
var player := AudioStreamPlayer.new()
var load_error := ""
var _revision := ""
var _pins := {}
var _streams := {}
var _vehicle := ""
var _run := ""
var _slot := ""


static func targets() -> Dictionary:
	var choices := Selector.VEHICLES.duplicate()
	choices.erase("ricochet")
	for profile: String in Selector.PROFILES:
		choices[profile] = "Ricochet · " + Selector.PROFILES[profile]
	return choices


func _ready() -> void:
	add_child(player)
	var path := StudioAudio.settings_source(settings_path)
	if not FileAccess.file_exists(path):
		return
	_revision = FileAccess.get_sha256(path)
	load_error = "Vehicle sound settings are unreadable. The original file has been preserved."
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > 128 * 1024:
		return
	var saved: Variant = JSON.parse_string(file.get_as_text())
	if not saved is Dictionary or saved.get("version") != 1 or not saved.get("pins") is Dictionary:
		return
	for key: String in saved.pins:
		var bank: Variant = saved.pins[key]
		if not targets().has(key) or not bank is Dictionary:
			return
		for slot: String in bank:
			if not SLOTS.has(slot) or not _valid_pin(bank[slot]):
				return
	_pins = saved.pins
	load_error = ""


static func _valid_pin(pin: Variant) -> bool:
	return pin is Dictionary and pin.get("title") is String and pin.title.length() <= 75 \
		and pin.get("extension") in StudioAudio.FORMATS and pin.get("sha256") is String \
		and pin.sha256.length() == 64 and pin.sha256.is_valid_hex_number(false) \
		and (pin.get("volume") is float or pin.get("volume") is int) \
		and pin.volume >= 0 and pin.volume <= 100


func _directory() -> String:
	return settings_path.get_base_dir().path_join("vehicle-sounds")


func _path(pin: Dictionary) -> String:
	return _directory().path_join(pin.sha256 + "." + pin.extension)


func assignment(key: String, slot: String) -> Dictionary:
	return _pins.get(key, {}).get(slot, {}).duplicate()


func available(key: String, slot: String) -> bool:
	var pin := assignment(key, slot)
	if pin.is_empty():
		return false
	return _streams.has(slot) if key == _vehicle else FileAccess.file_exists(_path(pin))


func apply(key: String, slot: String, entry: Dictionary, level: int) -> String:
	if not load_error.is_empty():
		return load_error
	if not targets().has(key) or not SLOTS.has(slot):
		return "Choose a vehicle and a sound slot."
	var pin := StudioAudio.store(_directory(), entry, false)
	if pin.has("error"):
		return pin.error
	pin.erase("path")
	pin.volume = clampi(level, 0, 100)
	return _commit(key, slot, pin)


func set_level(key: String, slot: String, level: int) -> String:
	var pin := assignment(key, slot)
	if pin.is_empty():
		return "This slot has no sound."
	pin.volume = clampi(level, 0, 100)
	return _commit(key, slot, pin)


func remove(key: String, slot: String) -> String:
	return _commit(key, slot, {})


func _commit(key: String, slot: String, pin: Dictionary) -> String:
	if not load_error.is_empty():
		return load_error
	if not targets().has(key) or not SLOTS.has(slot):
		return "Choose a vehicle and a sound slot."
	var next := _pins.duplicate(true)
	if not next.has(key):
		next[key] = {}
	if pin.is_empty():
		next[key].erase(slot)
	else:
		next[key][slot] = pin
	var contents := JSON.stringify({"version": 1, "pins": next})
	var error := StudioAudio.commit(settings_path, contents, _revision)
	if error != OK:
		return "Could not save vehicle sounds. The previous assignment is unchanged."
	_revision = contents.sha256_text()
	_pins = next
	if key == _vehicle:
		_select("")
	return ""


func _select(key: String) -> void:
	if key == _vehicle:
		return
	stop()
	_vehicle = key
	_streams.clear()
	for slot: String in _pins.get(key, {}):
		var pin: Dictionary = _pins[key][slot]
		var entry := Exchange.open(_path(pin), "Producer")
		if entry.get("sha256") != pin.sha256:
			continue
		var stream := StudioAudio.decode(entry.data, pin.extension)
		if stream is AudioStreamWAV:
			stream.loop_begin = 0
			stream.loop_end = roundi(stream.get_length() * stream.mix_rate)
			stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		elif stream is AudioStreamMP3:
			stream.loop = true
		elif stream is AudioStreamOggVorbis:
			stream.loop = true
		else:
			continue
		_streams[slot] = stream


static func _speed(view: Dictionary) -> float:
	if view.vehicle_family == "ricochet":
		var speed: Variant = view.boat.get("speed_mps")
		return float(speed) if speed is int or speed is float else NAN
	var obs: Variant = view.get("observation")
	if not obs is Dictionary:
		return NAN
	var vector: Variant = obs.get("velocity_world_m_s", obs.get("gnss_velocity_mps"))
	if not vector is Array or vector.size() != 3:
		return NAN
	for component: Variant in vector:
		if not (component is float or component is int):
			return NAN
	return Vector3(vector[0], vector[1], vector[2]).length()


func present(view: Dictionary, family: String) -> void:
	if family != view.get("vehicle_family") or family not in Selector.VEHICLES:
		_select("")
		return
	var key := family
	if family == "ricochet":
		var boat: Variant = view.get("boat")
		if not boat is Dictionary or not Selector.PROFILES.has(boat.get("profile_id")):
			_select("")
			return
		key = boat.profile_id
	_select(key)
	if _streams.is_empty() or view.get("mode") != "live" or view.get("active") != true \
			or view.get("paused") != false or not view.get("run_id") is String or view.run_id.is_empty():
		stop()
		return
	var speed := _speed(view)
	if not is_finite(speed) or speed < 0:
		stop()
		return
	if _run != view.run_id:
		stop()
		_run = view.run_id
	# Hysteresis prevents repeated restarts around walking speed.
	var slot := "moving" if speed >= (0.5 if _slot == "moving" else 1.0) else "idle"
	if slot == _slot:
		return
	player.stop()
	player.stream = _streams.get(slot)
	_slot = slot
	if player.stream != null:
		player.volume_linear = float(_pins[key][slot].volume) / 100.0
		if player.volume_linear > 0.0:
			player.play()


func stop() -> void:
	if not _slot.is_empty():
		player.stop()
		player.stream = null
	_slot = ""
	_run = ""


func _exit_tree() -> void:
	stop()
