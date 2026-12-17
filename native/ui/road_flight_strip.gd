extends Control
## The five original Road readings share one sample and the flight viewport.
const Style = preload("road_instrument_style.gd")
const HEIGHT := 47.0
const PITCH := 126.0
const TITLES := ["CLEARANCE", "VERTICAL SPEED", "GROUND SPEED", "SHAFT POWER", "FUEL REMAINING"]
const UNITS := ["m", "m/s", "m/s", "kW", "kg"]
const DIGITS := [2, 2, 2, 1, 2]
var _face := Control.new()
var _numbers: Array[Label] = []
var _units: Array[Label] = []
var _titles: Array[Label] = []


func _ready() -> void:
	name = "FlightTelemetry"
	mouse_filter = MOUSE_FILTER_IGNORE
	_face.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_face)
	_face.size = Vector2(PITCH * TITLES.size(), HEIGHT)
	var spaced := FontVariation.new()
	spaced.base_font = Style.MEDIUM
	spaced.spacing_glyph = 1
	for i in TITLES.size():
		var field := Control.new()
		field.mouse_filter = MOUSE_FILTER_IGNORE
		field.position = Vector2(i * PITCH + 12, 0)
		field.size = Vector2(PITCH - 12, HEIGHT)
		_face.add_child(field)
		_titles.append(_label(field, TITLES[i], spaced, 9, Color("#a6bdca"), 4, 14))
		var line := HBoxContainer.new()
		line.mouse_filter = MOUSE_FILTER_IGNORE
		line.position = Vector2(0, 16)
		line.add_theme_constant_override("separation", 5)
		field.add_child(line)
		var reading := _label(line, "—", Style.READOUT, 20, Color("#f7fbff"), 0, 26)
		reading.accessibility_name = TITLES[i].capitalize()
		_numbers.append(reading)
		var unit := _label(line, UNITS[i], Style.MEDIUM, 10, Color("#b7cbd4"), 0, 26)
		_units.append(unit)
		unit.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		unit.add_theme_constant_override("line_spacing", 0)
	resized.connect(_place)
	_place()


func _label(parent: Control, caption: String, face: Font, points: int, ink: Color, y: int, h: int) -> Label:
	var label := Label.new()
	label.mouse_filter = MOUSE_FILTER_IGNORE
	label.text = caption
	label.add_theme_font_override("font", face)
	label.add_theme_font_size_override("font_size", points)
	label.add_theme_color_override("font_color", ink)
	label.position.y = y
	label.custom_minimum_size.y = h
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	parent.add_child(label)
	return label


func _place() -> void:
	var factor := clampf(size.x / _face.size.x, 0.01, 1.0)
	_face.scale = Vector2.ONE * factor
	_face.position = ((size - _face.size * factor) * 0.5).round()
	queue_redraw()


func present(instrument: Control) -> void:
	var readings := [instrument._height, instrument._vertical, instrument._ground, instrument._power, instrument._aux_value]
	for i in readings.size():
		var number: Variant = readings[i]
		var text: String = instrument._format(number, DIGITS[i])
		if i == 1 and text != "—" and float(number) >= 0.005:
			text = "+" + text
		_numbers[i].text = text
	_titles[3].text = instrument._power_title
	_titles[4].text = instrument._aux_title
	_units[4].text = instrument._aux_unit
	_titles[0].text = instrument._height_title.to_upper() if instrument._height_title in ["Under keel", "Depth"] else "CLEARANCE"
	for i in [0, 3, 4]:
		_numbers[i].accessibility_name = _titles[i].text.capitalize()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("#0b141bef"))
	draw_line(Vector2(0, 0.5), Vector2(size.x, 0.5), Color("#4b6672"))
