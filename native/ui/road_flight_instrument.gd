extends Control
## Compact observation-driven Phantom flight display from Road's flight deck.

const NavigationMap = preload("road_navigation_map.gd")
const PANEL := Color("#101d28")
const READOUT := Color("#203749")
const STROKE := Color("#72a6b2")
const INK := Color("#eef3ef")
const MUTED := Color("#b4c8c9")
const AMBER := Color("#efd589")

var _airspeed: Variant = null
var _radar: Variant = null
var _heading: Variant = null
var _pitch: Variant = null
var _bank: Variant = null


func _ready() -> void:
	custom_minimum_size = Vector2(246.0, 84.0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func present(obs: Dictionary) -> void:
	_airspeed = obs.get("airspeed_m_s", obs.get("airspeed_mps"))
	_radar = obs.get("radar_clearance_m")
	var radar: Variant = obs.get("radar_altimeter_m")
	var parked: Variant = obs.get("radar_altimeter_ground_reference_m")
	if not NavigationMap._is_number(_radar) and NavigationMap._is_number(radar) and NavigationMap._is_number(parked):
		_radar = maxf(0.0, float(radar) - float(parked))
	_heading = NavigationMap.heading_degrees(obs)
	var attitude: Variant = obs.get("attitude_deg")
	var axes: Variant = obs.get("attitude_xyz_deg")
	_pitch = attitude.get("pitch") if attitude is Dictionary else (axes[1] if axes is Array and axes.size() > 1 else null)
	_bank = attitude.get("roll") if attitude is Dictionary else (axes[0] if axes is Array and axes.size() > 1 else null)
	queue_redraw()


func _draw() -> void:
	var face := Rect2(Vector2.ZERO, size)
	draw_rect(face, PANEL)
	draw_rect(face.grow(-0.5), STROKE, false)
	_readout(Rect2(3.0, 3.0, 64.0, 77.0), "AIRSPEED", _airspeed, "m/s", 1)
	_readout(Rect2(size.x - 67.0, 3.0, 64.0, 77.0), "RADAR HEIGHT", _radar, "m", 2)
	var frame := Rect2(70.0, 23.0, size.x - 140.0, size.y - 26.0)
	var horizon := frame.get_center()
	draw_rect(Rect2(70.0, 3.0, frame.size.x, 18.0), READOUT)
	var compass := "%03d°" % (roundi(float(_heading)) % 360) if NavigationMap._is_number(_heading) else "—"
	_text(Rect2(70.0, 3.0, frame.size.x, 18.0), compass, 12, AMBER)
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
		_text(frame, "ATTITUDE —", 10, MUTED)
	draw_multiline(PackedVector2Array([horizon + Vector2(-18.0, 0.0), horizon + Vector2(-6.0, 0.0), horizon + Vector2(6.0, 0.0), horizon + Vector2(18.0, 0.0)]), AMBER, 1.5)


func _readout(rect: Rect2, title: String, value: Variant, unit: String, digits: int) -> void:
	draw_rect(rect, READOUT)
	_text(Rect2(rect.position, Vector2(rect.size.x, 19.0)), title, 9, MUTED)
	var number := "%.*f" % [digits, float(value)] if NavigationMap._is_number(value) else "—"
	_text(Rect2(rect.position + Vector2(2.0, 24.0), Vector2(rect.size.x - 4.0, 25.0)), number, 18, INK)
	_text(Rect2(rect.position + Vector2(2.0, 49.0), Vector2(rect.size.x - 4.0, 20.0)), unit, 11, MUTED)


func _text(rect: Rect2, contents: String, point_size: int, tint: Color) -> void:
	var font := get_theme_default_font()
	var baseline := rect.position.y + (rect.size.y + font.get_ascent(point_size) - font.get_descent(point_size)) * 0.5
	draw_string(font, Vector2(rect.position.x, baseline), contents, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, point_size, tint)
