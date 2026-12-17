extends Control
## Compact observation-driven flight and helm display from Road's flight deck.

const NavigationMap = preload("road_navigation_map.gd")
const InstrumentStyle = preload("road_instrument_style.gd")
const FACE := Vector2(324, 113)
const PANEL := Color("#09121b")
const READOUT := Color("#162938")
const STROKE := Color("#345061")
const INK := Color("#f8fbff")
const MUTED := Color("#c9d7e1")
const AMBER := Color("#ffd786")

var _aux_title := "FUEL REMAINING"
var _aux_unit := "kg"
var _aux_value: Variant
var _power_title := "SHAFT POWER"
var _stand_view: Dictionary = {}
var _speed: Variant = null
var _height: Variant = null
var _altitude: Variant = null
var values: Dictionary[String, Label] = {}
var _heading: Variant = null
var _pitch: Variant = null
var _bank: Variant = null
var _speed_title := "Airspeed"
var _height_title := "Radar height"
var _ground: Variant = null
var _vertical: Variant = null
var _fuel: Variant = null
var _power: Variant = null
var _generator := false
var _rpm := "—"
var _figures := SystemFont.new()
var _captions := InstrumentStyle._face("Segoe UI", 650)
var _case := StyleBoxFlat.new()
var _fitted: Dictionary[String, int] = {}
var _nominal: Dictionary[String, int] = {}


func _ready() -> void:
	custom_minimum_size = FACE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_case.bg_color = PANEL
	_case.border_color = Color("#344857")
	_case.set_border_width_all(1)
	_case.set_corner_radius_all(5)
	_figures.font_weight = 700
	_figures.font_names = PackedStringArray(["Consolas", "DejaVu Sans Mono", "monospace"])

	# The actual digits on the instrument are the editable Studio readouts.
	# Their original layer IDs survive removal of the second copy in Controls.
	_digit("Airspeed", 13, 28, 62, 29, 22)
	_digit("Clearance", 249, 28, 62, 29, 22)
	var window := StyleBoxFlat.new()
	window.bg_color = Color("#0b1822")
	window.border_color = Color("#cfebf9")
	window.set_border_width_all(1)
	window.set_corner_radius_all(2)
	for key in ["Airspeed", "Clearance"]:
		values[key].add_theme_stylebox_override("normal", window)
	_digit("Ground speed", 27, 65, 56, 24, 17)
	_digit("Vertical speed", 263, 65, 56, 24, 17)
	_digit("Heading", 116, 54, 42, 17, 15)
	_digit("Altitude", 158, 54, 77, 17, 12)
	_digit("Pitch", 89, 71, 72, 18, 11)
	_digit("Roll", 163, 71, 72, 18, 11)
	_digit("Fuel", 4, 93, 85, 17, 11)
	_digit("Power", 92, 93, 83, 17, 11)
	_digit("RPM", 178, 93, 142, 17, 12)
	_sync_values()


func _digit(key: String, x: float, y: float, w: float, h: float, points: int, ink := INK) -> void:
	var digit := Label.new()
	digit.accessibility_name = key
	digit.mouse_filter = MOUSE_FILTER_IGNORE
	digit.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	digit.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	digit.clip_text = true
	digit.add_theme_font_override("font", _figures)
	digit.add_theme_font_size_override("font_size", points)
	digit.add_theme_color_override("font_color", ink)
	add_child(digit)
	digit.set_anchors_preset(PRESET_CENTER)
	digit.position = (size - FACE) * 0.5 + Vector2(x,y)
	digit.size = Vector2(w,h)
	values[key] = digit
	_nominal[key] = points
	_fitted[key] = points


func _fit(key: String) -> void:
	# Adapt the stock face only. Studio's explicit type and size take precedence.
	var digit := values[key]
	var current := digit.get_theme_font_size("font_size")
	if digit.get_theme_font("font") != _figures or (current != _fitted[key] and current != _nominal[key]):
		return
	var points := _nominal[key]
	var room := digit.size.x - (5.0 if key in ["Airspeed", "Clearance"] else 1.0)
	while points > 8 and _figures.get_string_size(digit.text, HORIZONTAL_ALIGNMENT_LEFT, -1, points).x > room:
		points -= 1
	if current != points:
		digit.add_theme_font_size_override("font_size", points)
	_fitted[key] = points


func _sync_values() -> void:
	if values.is_empty():
		return
	values["Airspeed"].text = _format(_speed, 1)
	values["Clearance"].text = _format(_height, 2)
	values["Ground speed"].text = _format(_ground, 2)
	var climbing := NavigationMap._is_number(_vertical) and float(_vertical) >= 0.005
	values["Vertical speed"].text = ("+" if climbing else "") + _format(_vertical, 2)
	values["Heading"].text = "%03d°" % (roundi(float(_heading)) % 360) if NavigationMap._is_number(_heading) else "—"
	values["Altitude"].text = "ALT " + _format(_altitude, 0) + " m"
	values["Pitch"].text = "Pitch " + _angle(_pitch)
	values["Roll"].text = "Bank " + _angle(_bank)
	values["Fuel"].text = "Fuel " + _format(_fuel, 2) + " kg"
	values["Power"].text = "Power " + _format(_power, 1) + " kW"
	values["RPM"].text = "RPM " + (_rpm.replace(" / ", "/") if _rpm.length() > 17 else _rpm)
	# NV-001 has no fuel, engine shaft power or fan RPM channels.
	for key in ["Fuel", "Power", "RPM"]:
		values[key].accessibility_name = key
	if _aux_title == "BOOST LEFT":
		values["Fuel"].accessibility_name = "Boost remaining"
		values["Fuel"].text = "Boost " + _format(_aux_value, 1) + " s"
	if not _stand_view.is_empty():
		_stand_readout()
	for key: String in values:
		_fit(key)


func _stand_readout() -> void:
	var sensors: Dictionary = _stand_view.get("meridian_vehicle", {}).get("telemetry", {})
	var request: Variant = _stand_view.get("held", {}).get("stand_deployed")
	var angle: Variant = sensors.get("stand_rad")
	var rate: Variant = sensors.get("stand_rate_rad_s")
	var contact: Variant = sensors.get("stand_contact")
	var status := "NO DATA"
	values["Fuel"].accessibility_name = "Kickstand request"
	values["Power"].accessibility_name = "Kickstand fold angle"
	values["RPM"].accessibility_name = "Kickstand position and contact"
	values["Fuel"].text = ("SET DOWN" if request else "SET UP") if request is bool else "SET —"
	values["Power"].text = "STAND —"
	if NavigationMap._is_number(angle):
		values["Power"].text = "STAND %.1f°" % rad_to_deg(angle)
		if contact is bool and NavigationMap._is_number(rate):
			if absf(rate) > 0.1:
				status = "FOLDING" if rate > 0 else "EXTENDING"
			elif absf(angle) <= 0.05:
				status = "DOWN" if request == true else "DOWN · CHECK"
			elif absf(angle - 1.57) <= 0.05:
				status = "UP" if request == false and not contact else "UP · CHECK"
			else:
				status = "PARTIAL"
			status += " · CONTACT" if contact else " · CLEAR"
	values["RPM"].text = status


func present(obs: Dictionary, view: Dictionary = {}) -> void:
	var family: String = view.get("vehicle_family", "")
	_stand_view = view if family == "nevaldi-nv001" else {}
	var boat: Dictionary = view.get("boat", {}) if family == "ricochet" else {}
	var metrics: Dictionary = view.get("meridian_vehicle", {}).get("telemetry", {})
	_speed_title = "Airspeed"
	_height_title = "Radar height"
	_speed = obs.get("airspeed_m_s", obs.get("airspeed_mps"))
	_height = obs.get("radar_clearance_m")
	_altitude = obs.get("baro_m")
	var radar: Variant = obs.get("radar_altimeter_m")
	var parked: Variant = obs.get("radar_altimeter_ground_reference_m")
	if not NavigationMap._is_number(_height) and NavigationMap._is_number(radar) and NavigationMap._is_number(parked):
		_height = maxf(0.0, float(radar) - float(parked))
	if family in ["habilis", "nevaldi-nv001"]:
		var vehicle: Dictionary = view.get("meridian_vehicle", {})
		_speed_title = "Speed"
		_speed = vehicle.get("speed")
		if family == "habilis":
			_height_title = "Depth"
			_height = vehicle.get("telemetry", {}).get("depth_m")
		else:
			_height_title = "Clearance"
			_height = vehicle.get("telemetry", {}).get("tyre_clearance_m")
	elif family == "ricochet":
		_speed_title = "Boat speed"
		_height_title = "Under keel"
		_speed = view.get("boat", {}).get("speed_mps")
		_height = obs.get("water_clearance_m")
	elif family == "harpie" or obs.has("roll_pitch_heading_deg"):
		_height_title = "Clearance"
		_height = view.get("harpie", {}).get("clearance_m")
	_heading = NavigationMap.heading_degrees(obs)
	var attitude: Variant = obs.get("attitude_deg")
	var axes: Variant = obs.get("roll_pitch_heading_deg", obs.get("attitude_xyz_deg"))
	if NavigationMap._is_number(boat.get("heading_rad")):
		_heading = fposmod(90.0 - rad_to_deg(boat.heading_rad), 360.0)
	_pitch = attitude.get("pitch") if attitude is Dictionary else (axes[1] if axes is Array and axes.size() > 1 else null)
	_bank = attitude.get("roll") if attitude is Dictionary else (axes[0] if axes is Array and axes.size() > 1 else null)
	var velocity: Variant = obs.get("velocity_world_m_s", obs.get("gnss_velocity_mps", boat.get("velocity_world_m_s")))
	_ground = null
	_vertical = null
	if velocity is Array and velocity.size() >= 3:
		if NavigationMap._is_number(velocity[0]) and NavigationMap._is_number(velocity[1]):
			_ground = Vector2(float(velocity[0]), float(velocity[1])).length()
		_vertical = velocity[2]
	_fuel = obs.get("fuel_kg", boat.get("fuel_kg"))
	if _fuel is Array and not _fuel.is_empty() and _fuel.all(NavigationMap._is_number):
		var total := 0.0
		for quantity: Variant in _fuel:
			total += float(quantity)
		_fuel = total
	_generator = obs.has("generator_kw")
	_power = obs.get("generator_kw", obs.get("engine_shaft_kw"))
	var speeds: Variant = obs.get("fan_rpm", obs.get("rotor_rpm"))
	_aux_title = "FUEL REMAINING"
	_aux_unit = "kg"
	_aux_value = _fuel
	_power_title = "GENERATOR" if _generator else "SHAFT POWER"
	if family == "habilis":
		_power = metrics.get("shaft_power_kw")
		speeds = metrics.get("rotor_rpm")
		_aux_title = "BOOST LEFT"
		_aux_unit = "s"
		_aux_value = metrics.get("boost_remaining_s")
	elif family == "nevaldi-nv001":
		_power = metrics.get("road_wheel_power_kw")
		_power_title = "WHEEL POWER"
		_aux_title = "LIFT"
		_aux_unit = "N"
		_aux_value = metrics.get("lift_n")
	elif family == "ricochet":
		var fans: Dictionary = boat.get("control_surfaces", {}).get("fan_rotors", {})
		speeds = [fans.get("port_rpm"), fans.get("stbd_rpm")]
	var labels := PackedStringArray()
	if speeds is Array and speeds.all(NavigationMap._is_number):
		for speed: Variant in speeds:
			labels.append(str(roundi(float(speed))))
	_rpm = " / ".join(labels) if not labels.is_empty() else "—"
	_sync_values()
	queue_redraw()


func _draw() -> void:
	var offset := (size - FACE) * 0.5
	draw_set_transform(offset)
	draw_style_box(_case, Rect2(Vector2.ZERO, FACE))
	_tape(4.0, _speed_title, "m/s", "GS", _speed)
	_tape(240.0, _height_title, "m", "VS", _height)
	_attitude(Rect2(88, 4, 148, 50), offset)
	_cell(Rect2(88, 54, 148, 17))
	_text(Rect2(90, 54, 26, 17), "HDG", 11, MUTED, _captions)
	_cell(Rect2(88, 71, 148, 18))
	for key in ["Fuel", "Power", "RPM"]:
		var digit := values[key]
		var start := digit.position - offset
		draw_line(start, start + Vector2(digit.size.x, 0), STROKE)


func _cell(rect: Rect2) -> void:
	draw_rect(rect, READOUT)
	draw_rect(rect.grow(-0.5), STROKE, false, 1.0)


func _tape(x: float, title: String, unit: String, secondary: String, reading: Variant) -> void:
	_cell(Rect2(x, 4, 80, 85))
	var unit_width := 21.0 if unit == "m/s" else 11.0
	_text(Rect2(x + 1, 4, 78 - unit_width, 16), title, 11, INK, _captions)
	_text(Rect2(x + 78 - unit_width, 4, unit_width, 16), unit, 10, MUTED, _captions)
	draw_line(Vector2(x, 20), Vector2(x + 80, 20), STROKE)
	draw_line(Vector2(x, 65), Vector2(x + 80, 65), STROKE)
	_text(Rect2(x + 1, 65, 22, 13), secondary, 12, INK, _captions)
	_text(Rect2(x + 1, 77, 22, 11), "m/s", 10, MUTED, _captions)
	if not NavigationMap._is_number(reading):
		return
	# The original tapes move three tenths of their height per ten units.
	var value := float(reading)
	var base := floori(value / 10.0)
	for index in range(base - 1, base + 3):
		var mark := index * 10
		var fraction := 0.5 - 0.03 * (mark - value)
		if mark < 0 or fraction < 0.06 or fraction > 0.94:
			continue
		var y := roundf(20.0 + fraction * 45.0)
		draw_line(Vector2(x + 69, y), Vector2(x + 78, y), MUTED)
		# Digit windows occlude intermediate ticks. Only label the exposed ends.
		if y <= 28 or y >= 57:
			_text(Rect2(x + 30, 19 if y <= 28 else 56, 38, 10), str(mark), 10, MUTED, _figures)


func _attitude(frame: Rect2, offset: Vector2) -> void:
	if not NavigationMap._is_number(_pitch) or not NavigationMap._is_number(_bank):
		draw_rect(frame, READOUT)
		_text(frame, "ATTITUDE —", 11, MUTED, _captions)
		return
	# Road's attitude canvas has a 32 degree vertical field and a fixed cue at 53%.
	var cue := frame.position + Vector2(frame.size.x * 0.5, roundf(frame.size.y * 0.53))
	var pitch_scale := frame.size.y / 32.0
	var roll := -deg_to_rad(float(_bank))
	var pitch := float(_pitch)
	var horizon := cue + Vector2(0, pitch * pitch_scale).rotated(roll)
	var clip := PackedVector2Array([frame.position, Vector2(frame.end.x, frame.position.y), frame.end, Vector2(frame.position.x, frame.end.y)])
	var extent := frame.size.x + 90.0 * pitch_scale
	var ground := PackedVector2Array()
	for point: Vector2 in [Vector2(-extent, 0), Vector2(extent, 0), Vector2(extent, extent), Vector2(-extent, extent)]:
		ground.append(horizon + point.rotated(roll))
	draw_rect(frame, Color("#285c7e"))
	for area in Geometry2D.intersect_polygons(ground, clip):
		draw_colored_polygon(area, Color("#644833"))
	for angle in range(-85, 86, 5):
		if angle != 0 and absf(angle - pitch) > 31.0:
			continue
		var major := angle % 10 == 0
		var length := extent if angle == 0 else (24.0 if major else 14.0)
		var mid := horizon + Vector2(0, -angle * pitch_scale).rotated(roll)
		var half := Vector2(length, 0).rotated(roll)
		for line in Geometry2D.intersect_polyline_with_polygon(PackedVector2Array([mid - half, mid + half]), clip):
			draw_polyline(line, Color("#f1f8fc"), 1.0, true)
		if major and angle != 0:
			for x: float in [-33.0, 33.0]:
				var center := mid + Vector2(x, 0).rotated(roll)
				if frame.grow(-5).has_point(center):
					draw_set_transform(offset + center, roll)
					_text(Rect2(-8, -6, 16, 12), str(absi(angle)), 10, INK, _captions)
					draw_set_transform(offset)
	for side: float in [-1.0, 1.0]:
		draw_polyline(PackedVector2Array([cue + Vector2(35 * side, 0), cue + Vector2(13 * side, 0), cue + Vector2(8 * side, 5)]), AMBER, 2.0, true)
	draw_rect(Rect2(cue - Vector2.ONE, Vector2(2, 2)), AMBER)


static func _angle(value: Variant) -> String:
	return "%.1f°" % float(value) if NavigationMap._is_number(value) else "—"


static func _format(value: Variant, digits: int) -> String:
	return "%.*f" % [digits, float(value)] if NavigationMap._is_number(value) else "—"


func _text(rect: Rect2, contents: String, point_size: int, tint: Color, font: Font = null) -> void:
	if font == null:
		font = get_theme_default_font()
	while point_size > 8 and font.get_string_size(contents, HORIZONTAL_ALIGNMENT_LEFT, -1, point_size).x > rect.size.x:
		point_size -= 1
	var baseline := rect.position.y + (rect.size.y + font.get_ascent(point_size) - font.get_descent(point_size)) * 0.5
	draw_string(font, Vector2(rect.position.x, baseline), contents, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, point_size, tint)
