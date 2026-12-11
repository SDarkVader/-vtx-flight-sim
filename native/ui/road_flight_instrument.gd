extends Control
## Compact observation-driven flight and helm display from Road's flight deck.

const NavigationMap = preload("road_navigation_map.gd")
const PANEL := Color("#101d28")
const READOUT := Color("#203749")
const STROKE := Color("#72a6b2")
const INK := Color("#eef3ef")
const MUTED := Color("#b4c8c9")
const AMBER := Color("#efd589")

var _speed: Variant = null
var _height: Variant = null
var _heading: Variant = null
var _pitch: Variant = null
var _bank: Variant = null
var _speed_title := "AIRSPEED"
var _height_title := "RADAR HEIGHT"
var _ground: Variant = null
var _vertical: Variant = null
var _fuel: Variant = null
var _power: Variant = null
var _rpm := "—"
var _figures := SystemFont.new()


func _ready() -> void:
	custom_minimum_size = Vector2(324.0, 113.0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_figures.font_names = PackedStringArray(["Consolas", "DejaVu Sans Mono", "monospace"])


func present(obs: Dictionary, view: Dictionary = {}) -> void:
	var family: String = view.get("vehicle_family", "")
	_speed_title = "AIRSPEED"
	_height_title = "RADAR HEIGHT"
	_speed = obs.get("airspeed_m_s", obs.get("airspeed_mps"))
	_height = obs.get("radar_clearance_m")
	var radar: Variant = obs.get("radar_altimeter_m")
	var parked: Variant = obs.get("radar_altimeter_ground_reference_m")
	if not NavigationMap._is_number(_height) and NavigationMap._is_number(radar) and NavigationMap._is_number(parked):
		_height = maxf(0.0, float(radar) - float(parked))
	if family == "ricochet":
		_speed_title = "BOAT SPEED"
		_height_title = "UNDER KEEL"
		_speed = view.get("boat", {}).get("speed_mps")
		_height = obs.get("water_clearance_m")
	elif family == "harpie" or obs.has("roll_pitch_heading_deg"):
		_height_title = "CLEARANCE"
		_height = view.get("harpie", {}).get("clearance_m")
	_heading = NavigationMap.heading_degrees(obs)
	var attitude: Variant = obs.get("attitude_deg")
	var axes: Variant = obs.get("roll_pitch_heading_deg", obs.get("attitude_xyz_deg"))
	_pitch = attitude.get("pitch") if attitude is Dictionary else (axes[1] if axes is Array and axes.size() > 1 else null)
	_bank = attitude.get("roll") if attitude is Dictionary else (axes[0] if axes is Array and axes.size() > 1 else null)
	var velocity: Variant = obs.get("velocity_world_m_s", obs.get("gnss_velocity_mps"))
	_ground = null
	_vertical = null
	if velocity is Array and velocity.size() >= 3:
		if NavigationMap._is_number(velocity[0]) and NavigationMap._is_number(velocity[1]):
			_ground = Vector2(float(velocity[0]), float(velocity[1])).length()
		_vertical = velocity[2]
	_fuel = obs.get("fuel_kg")
	if _fuel is Array and not _fuel.is_empty() and _fuel.all(NavigationMap._is_number):
		var total := 0.0
		for quantity: Variant in _fuel:
			total += float(quantity)
		_fuel = total
	_power = obs.get("generator_kw", obs.get("engine_shaft_kw"))
	var speeds: Variant = obs.get("fan_rpm", obs.get("rotor_rpm"))
	var labels := PackedStringArray()
	if speeds is Array and speeds.all(NavigationMap._is_number):
		for speed: Variant in speeds:
			labels.append(str(roundi(float(speed))))
	_rpm = " / ".join(labels) if not labels.is_empty() else "—"
	queue_redraw()


func _draw() -> void:
	var face := Rect2(Vector2.ZERO, size)
	draw_rect(face, PANEL)
	draw_line(Vector2.ZERO, Vector2(size.x, 0.0), STROKE)
	var side := minf(size.x * 0.29, 94.0)
	var tape_height := size.y - 22.0
	_readout(Rect2(3.0, 4.0, side - 4.0, tape_height), _speed_title, _speed, "m/s", 1, "Ground", _ground)
	_readout(Rect2(size.x - side + 1.0, 4.0, side - 4.0, tape_height), _height_title, _height, "m", 2, "Vertical", _vertical)
	var frame := Rect2(side + 3.0, 4.0, size.x - side * 2.0 - 6.0, tape_height - 38.0)
	var heading_band := Rect2(frame.position.x, frame.end.y + 2.0, frame.size.x, 17.0)
	var horizon := frame.get_center()
	draw_rect(heading_band, READOUT)
	var compass := "HDG  %03d°" % (roundi(float(_heading)) % 360) if NavigationMap._is_number(_heading) else "HDG  —"
	_text(heading_band, compass, 13, AMBER, _figures)
	draw_rect(frame, Color("#254858") if NavigationMap._is_number(_pitch) and NavigationMap._is_number(_bank) else READOUT)
	if NavigationMap._is_number(_pitch) and NavigationMap._is_number(_bank):
		var rotation := -deg_to_rad(float(_bank))
		var vertical := Vector2(0.0, clampf(float(_pitch) * 1.8, -150.0, 150.0))
		var ground := PackedVector2Array()
		for point in [Vector2(-400.0, 0.0), Vector2(400.0, 0.0), Vector2(400.0, 400.0), Vector2(-400.0, 400.0)]:
			ground.append(horizon + (point + vertical).rotated(rotation))
		var clip := PackedVector2Array([frame.position, Vector2(frame.end.x, frame.position.y), frame.end, Vector2(frame.position.x, frame.end.y)])
		for area in Geometry2D.intersect_polygons(ground, clip):
			draw_colored_polygon(area, Color("#5e5241"))
		for degree in range(-20, 21, 5):
			var width := 13.0 if degree % 10 == 0 else 8.0
			var start := horizon + (Vector2(-width, -degree * 1.8) + vertical).rotated(rotation)
			var end := horizon + (Vector2(width, -degree * 1.8) + vertical).rotated(rotation)
			if frame.grow(-2.0).has_point(start) and frame.grow(-2.0).has_point(end):
				draw_line(start, end, MUTED)
	else:
		_text(frame, "ATTITUDE —", 11, MUTED)
	if NavigationMap._is_number(_pitch) and NavigationMap._is_number(_bank):
		draw_multiline(PackedVector2Array([horizon + Vector2(-18.0, 0.0), horizon + Vector2(-6.0, 0.0), horizon + Vector2(6.0, 0.0), horizon + Vector2(18.0, 0.0)]), AMBER, 1.5)
	var angle_band := Rect2(frame.position.x, heading_band.end.y + 2.0, frame.size.x * 0.5, 16.0)
	_text(angle_band, "Pitch " + _angle(_pitch), 10, INK, _figures)
	angle_band.position.x += angle_band.size.x
	_text(angle_band, "Bank " + _angle(_bank), 10, INK, _figures)
	var footer := Rect2(4.0, size.y - 17.0, size.x - 8.0, 15.0)
	draw_line(footer.position, Vector2(footer.end.x, footer.position.y), STROKE)
	_text(footer, "Fuel %s kg    Power %s kW    Fan RPM %s" % [_format(_fuel, 2), _format(_power, 1), _rpm], 10, INK)


func _readout(rect: Rect2, title: String, value: Variant, unit: String, digits: int, secondary: String, rate: Variant) -> void:
	draw_rect(rect, READOUT)
	_text(Rect2(rect.position, Vector2(rect.size.x, 20.0)), title + " " + unit, 10, MUTED)
	_text(Rect2(rect.position + Vector2(2.0, 22.0), Vector2(rect.size.x - 4.0, 38.0)), _format(value, digits), 19, INK, _figures)
	_text(Rect2(rect.position + Vector2(2.0, rect.size.y - 24.0), Vector2(rect.size.x - 4.0, 20.0)), secondary + " " + _format(rate, 2) + " m/s", 9, MUTED)


static func _angle(value: Variant) -> String:
	return "%.1f°" % float(value) if NavigationMap._is_number(value) else "—"


static func _format(value: Variant, digits: int) -> String:
	return "%.*f" % [digits, float(value)] if NavigationMap._is_number(value) else "—"


func _text(rect: Rect2, contents: String, point_size: int, tint: Color, font: Font = null) -> void:
	if font == null:
		font = get_theme_default_font()
	var baseline := rect.position.y + (rect.size.y + font.get_ascent(point_size) - font.get_descent(point_size)) * 0.5
	draw_string(font, Vector2(rect.position.x, baseline), contents, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, point_size, tint)
