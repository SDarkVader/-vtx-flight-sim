extends VBoxContainer
## Shared by both Controls tabs. Choosing a profile never selects a vehicle.
signal profile_selected(family: String)

const FlightInput = preload("res://flight/flight_input.gd")
const Steering = preload("res://flight/steering_response.gd")
const Selector = preload("res://ui/road_vehicle_selector.gd")
const Style = preload("res://ui/road_instrument_style.gd")
var _pilot: FlightInput
var _vehicles := OptionButton.new()
var _rail := HSlider.new()
var _percent := Label.new()
var _save: Button
var _hint := Label.new()


func setup(input: FlightInput) -> void:
	_pilot = input
	name = "VehicleSteering"
	var header := HBoxContainer.new()
	add_child(header)
	var title := Label.new()
	title.text = "Vehicle profile"
	title.add_theme_font_override("font", Style.MEDIUM)
	header.add_child(title)
	_vehicles.focus_mode = Control.FOCUS_NONE
	_vehicles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vehicles.tooltip_text = "Edit this vehicle’s controls without changing the current vehicle."
	for family: String in Steering.FAMILIES:
		_vehicles.add_item(Selector.VEHICLES[family])
	_vehicles.item_selected.connect(_read)
	header.add_child(_vehicles)
	var row := HBoxContainer.new()
	add_child(row)
	_button(row, "−", func() -> void: _rail.value -= 1)
	_rail.min_value = Steering.MINIMUM
	_rail.max_value = Steering.MAXIMUM
	_rail.step = 1
	_rail.focus_mode = Control.FOCUS_NONE
	_rail.scrollable = false
	_rail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rail.custom_minimum_size = Vector2(108, 26)
	_rail.accessibility_name = "Steering sensitivity"
	_rail.tooltip_text = "Adjust sensitivity in 1% steps. 100% keeps the calibrated response."
	Style.style_axis(_rail)
	_rail.value_changed.connect(_preview)
	row.add_child(_rail)
	_button(row, "+", func() -> void: _rail.value += 1)
	_percent.custom_minimum_size.x = 126
	_percent.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_percent.add_theme_color_override("font_color", Style.FEEDBACK)
	row.add_child(_percent)
	_button(row, "Default", func() -> void: _rail.value = Steering.DEFAULT)
	_save = _button(row, "Save sensitivity", _commit)
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_hint)
	visibility_changed.connect(_show_current)
	_show_current()


func _button(row: HBoxContainer, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size.x = 30
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(action)
	row.add_child(button)
	return button


func _show_current() -> void:
	if is_visible_in_tree():
		_read(maxi(0, Steering.FAMILIES.find(_pilot.vehicle_family())))


func _read(index: int) -> void:
	_vehicles.select(index)
	_rail.set_value_no_signal(_pilot.steering.percent(Steering.FAMILIES[index]))
	_preview(_rail.value)
	profile_selected.emit(Steering.FAMILIES[index])


func _preview(value: float) -> void:
	_percent.text = "Steering  %d%%" % int(value)
	var family: String = Steering.FAMILIES[_vehicles.selected]
	_save.disabled = int(value) == _pilot.steering.percent(family)
	match family:
		"r6":
			_hint.text = "Adjusts key and bumper turn rate, plus cabin yaw in direct fan mode. Translation stays unchanged."
		"phantom":
			_hint.text = "Adjusts stick yaw and heading key steps. Full-travel keys still reach both stops."
		"nevaldi-nv001":
			_hint.text = "Adjusts both sticks and fine steering. Full steering keys retain full travel."
		_:
			_hint.text = "Lower values soften stick steering near centre. Full stick and key travel stay available."
	if not _save.disabled:
		_hint.text += " Save before changing profiles."


func _commit() -> void:
	var family: String = Steering.FAMILIES[_vehicles.selected]
	if _pilot.save_steering(family, int(_rail.value)) != OK:
		_hint.text = "Could not save sensitivity. The previous setting is still active."
		return
	_save.disabled = true
	_hint.text = "Saved for " + _vehicles.get_item_text(_vehicles.selected) + "."
	if family == _pilot.vehicle_family():
		_hint.text += " Centre and re-arm your controller."
