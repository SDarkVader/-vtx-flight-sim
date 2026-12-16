extends VBoxContainer
## Shared by Producer Studio and Sound & radio in Cockpit transfer.
signal notice(message: String)

const Sounds = preload("res://radio/vehicle_sounds.gd")
const StudioAudio = preload("res://radio/studio_audio.gd")
var _sounds: Sounds
var _target := OptionButton.new()
var _entry := {}
var _source := Label.new()
var _rows := {}


func setup(sounds: Sounds) -> void:
	_sounds = sounds
	name = "VehicleSoundEditor"
	_source.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_source)
	var heading := HFlowContainer.new()
	add_child(heading)
	_target.name = "SoundVehicle"
	_target.add_item("Choose a vehicle for sound effects")
	_target.set_item_disabled(0, true)
	var choices := Sounds.targets()
	for key: String in choices:
		_target.add_item(choices[key])
		_target.set_item_metadata(_target.item_count - 1, key)
	_target.select(0)
	_target.item_selected.connect(func(_index: int) -> void: _refresh())
	heading.add_child(_target)
	var hint := Label.new()
	hint.text = "Live loops switch to Moving at 1 m/s and back to Idle below 0.5 m/s."
	heading.add_child(hint)
	for slot: String in Sounds.SLOTS:
		var row := HBoxContainer.new()
		add_child(row)
		var title := Label.new()
		title.text = Sounds.SLOTS[slot]
		title.custom_minimum_size.x = 75
		row.add_child(title)
		var assigned := Label.new()
		assigned.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		assigned.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.add_child(assigned)
		var level := SpinBox.new()
		level.name = slot + "Volume"
		level.min_value = 0
		level.max_value = 100
		level.suffix = "%"
		level.tooltip_text = title.text + " volume"
		row.add_child(level)
		var actions := {"level": level, "assigned": assigned}
		for action: String in ["Apply", "Save level", "Remove"]:
			var button := Button.new()
			button.text = action
			button.pressed.connect(_edit.bind(slot, action))
			row.add_child(button)
			actions[action] = button
		_rows[slot] = actions


func review(entry: Dictionary) -> void:
	_entry = entry if entry.get("kind") == "audio" else {}
	_source.text = "Render for radio or vehicle sounds · " + _entry.name if not _entry.is_empty() \
		else "Import a render to add it to the radio or assign it to a vehicle. " + StudioAudio.FORMAT_HINT
	if not _sounds.load_error.is_empty():
		_source.text = _sounds.load_error
	_refresh()


func _key() -> String:
	return _target.get_selected_metadata() if _target.selected > 0 else ""


func _refresh() -> void:
	var key := _key()
	for slot: String in _rows:
		var controls: Dictionary = _rows[slot]
		var pin := _sounds.assignment(key, slot)
		var empty := pin.is_empty()
		controls.assigned.text = "Unassigned" if empty else pin.title
		if not empty and not _sounds.available(key, slot):
			controls.assigned.text += " · Unavailable"
		controls.assigned.tooltip_text = "" if empty else pin.title + "\nSHA-256 " + pin.sha256
		controls.level.value = pin.get("volume", Sounds.DEFAULT_VOLUME)
		controls.level.editable = not key.is_empty() and _sounds.load_error.is_empty()
		controls.Apply.text = "Apply" if empty else "Replace"
		controls.Apply.disabled = key.is_empty() or _entry.is_empty() or not _sounds.load_error.is_empty()
		controls["Save level"].disabled = empty
		controls.Remove.disabled = empty


func _edit(slot: String, action: String) -> void:
	var key := _key()
	var level := int(_rows[slot].level.value)
	var error := ""
	match action:
		"Apply": error = _sounds.apply(key, slot, _entry, level)
		"Save level": error = _sounds.set_level(key, slot, level)
		"Remove": error = _sounds.remove(key, slot)
	if not error.is_empty():
		notice.emit(error)
		return
	var pin := _sounds.assignment(key, slot)
	var result := "Removed" if pin.is_empty() else "%s · %d%%" % [pin.title, pin.volume]
	notice.emit("%s · %s · %s" % [Sounds.targets()[key], Sounds.SLOTS[slot], result])
	_refresh()
