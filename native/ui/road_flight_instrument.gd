extends Control
## Compact observation-driven flight and helm display from Road's flight deck.

const NavigationMap = preload("road_navigation_map.gd")
const InstrumentStyle = preload("road_instrument_style.gd")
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


func _ready() -> void:
	custom_minimum_size = Vector2(286.0, 108.0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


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
	queue_redraw()


func _draw() -> void:
	var face := Rect2(Vector2.ZERO, size)
	draw_rect(face, PANEL)
	draw_line(Vector2.ZERO, Vector2(size.x, 0.0), STROKE)
	var side := minf(size.x * 0.28, 86.0)
	_readout(Rect2(3.0, 4.0, side - 4.0, size.y - 8.0), _speed_title, _speed, "m/s", 1)
	_readout(Rect2(size.x - side + 1.0, 4.0, side - 4.0, size.y - 8.0), _height_title, _height, "m", 2)
	var heading_band := Rect2(side + 3.0, 4.0, size.x - side * 2.0 - 6.0, 21.0)
	var frame := Rect2(heading_band.position.x, heading_band.end.y + 2.0, heading_band.size.x, size.y - 51.0)
	var horizon := frame.get_center()
	draw_rect(heading_band, READOUT)
	var compass := "HDG  %03d°" % (roundi(float(_heading)) % 360) if NavigationMap._is_number(_heading) else "HDG  —"
	_text(heading_band, compass, 13, AMBER, InstrumentStyle.DISPLAY)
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
	var angle_band := Rect2(frame.position.x, frame.end.y + 2.0, frame.size.x * 0.5, 19.0)
	_text(angle_band, "P " + _angle(_pitch), 11, INK, InstrumentStyle.DISPLAY)
	angle_band.position.x += angle_band.size.x
	_text(angle_band, "B " + _angle(_bank), 11, INK, InstrumentStyle.DISPLAY)


func _readout(rect: Rect2, title: String, value: Variant, unit: String, digits: int) -> void:
	draw_rect(rect, READOUT)
	_text(Rect2(rect.position, Vector2(rect.size.x, 21.0)), title, 10, MUTED)
	var number := "%.*f" % [digits, float(value)] if NavigationMap._is_number(value) else "—"
	_text(Rect2(rect.position + Vector2(2.0, 28.0), Vector2(rect.size.x - 4.0, 28.0)), number, 20, INK, InstrumentStyle.DISPLAY)
	_text(Rect2(rect.position + Vector2(2.0, 59.0), Vector2(rect.size.x - 4.0, 20.0)), unit, 12, MUTED)


static func _angle(value: Variant) -> String:
	return "%.1f°" % float(value) if NavigationMap._is_number(value) else "—"


func _text(rect: Rect2, contents: String, point_size: int, tint: Color, font: Font = InstrumentStyle.BODY) -> void:
	var baseline := rect.position.y + (rect.size.y + font.get_ascent(point_size) - font.get_descent(point_size)) * 0.5
	draw_string(font, Vector2(rect.position.x, baseline), contents, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, point_size, tint)
