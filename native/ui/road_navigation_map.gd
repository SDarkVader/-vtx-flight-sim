extends Control
## North-up Road navigation display. Routes and the runway come from the world payload.

signal mission_point_selected(point: Vector2)

const BACKGROUND := Color("#14292d")
const GRID := Color("#304951")
const ROUTE := Color("#75868a")
const RUNWAY := Color("#d2c5a3")
const AIRCRAFT := Color("#64dfef")
const INK := Color("#c5d2d1")
const LOCAL_SPAN_M := 1600.0

var _routes: Array[PackedVector2Array] = []
var _runway := PackedVector2Array()
var _position: Variant = null
var _heading: Variant = null
var _departure := Vector2.ZERO
var _center := Vector2.ZERO
var _world_span := LOCAL_SPAN_M
var _span := LOCAL_SPAN_M
var _regional := false
var _dragging := false
var _follow := true
var pick_enabled := false
var _point_a: Variant = null
var _point_b: Variant = null


func _ready() -> void:
	clip_contents = true
	custom_minimum_size = Vector2(170.0, 174.0)
	tooltip_text = "Scroll to zoom, drag to pan, double-click for area or aircraft view."


func configure(world: Dictionary) -> void:
	_routes.clear()
	_runway.clear()
	_world_span = maxf(LOCAL_SPAN_M, float(world.get("half_m", 0.0)) * 2.0)
	var departure: Variant = _map_point(world.get("default_departure"))
	_departure = departure if departure != null else Vector2.ZERO
	_center = _departure
	_span = LOCAL_SPAN_M
	_regional = false
	_follow = true
	for route: Dictionary in world.get("vaderland", {}).get("routes", []):
		var points := PackedVector2Array()
		for raw_point in route.get("points", []):
			var map_point: Variant = _map_point(raw_point)
			if map_point != null:
				points.append(map_point)
		if points.size() > 1:
			_routes.append(points)
	var runway: Dictionary = world.get("runway", {})
	if _is_number(runway.get("x0")) and _is_number(runway.get("x1")) and _is_number(runway.get("yc")):
		_runway.append(Vector2(runway.x0, -runway.yc))
		_runway.append(Vector2(runway.x1, -runway.yc))
	queue_redraw()


func show_observation(observation: Dictionary) -> void:
	var position: Variant = _map_point(observation.get("gnss_xy_m"))
	var heading: Variant = heading_degrees(observation)
	if position == _position and heading == _heading:
		return
	_position = position
	_heading = heading
	if _position != null and _follow:
		_center = _position
	queue_redraw()


func show_mission_points(a: Array, b: Array) -> void:
	_point_a = _map_point(a)
	_point_b = _map_point(b)
	queue_redraw()


func toggle_region() -> void:
	_regional = not _regional
	_follow = not _regional
	_span = _world_span if _regional else LOCAL_SPAN_M
	_center = Vector2.ZERO if _regional else (_position if _position != null else _departure)
	queue_redraw()


func zoom_at(factor: float, display_point: Vector2) -> void:
	var focus := (display_point - size * 0.5) / _map_scale() + _center
	_span = clampf(_span * factor, 60.0, _world_span * 1.12)
	_center = focus - (display_point - size * 0.5) / _map_scale()
	_follow = false
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and _dragging:
		_follow = false
		_center -= event.relative / _map_scale()
		queue_redraw()
		accept_event()
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if pick_enabled and event.pressed and not event.double_click:
				var mapped: Vector2 = _center + (event.position - size * 0.5) / _map_scale()
				mission_point_selected.emit(Vector2(mapped.x, -mapped.y))
				accept_event()
				return
			_dragging = event.pressed and not event.double_click
			if event.pressed and event.double_click:
				toggle_region()
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			zoom_at(0.8 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.25, event.position)
		else:
			return
		queue_redraw()
		accept_event()


func _draw() -> void:
	if size.x < 1.0 or size.y < 1.0:
		return
	draw_rect(Rect2(Vector2.ZERO, size), BACKGROUND)
	var units := _map_scale()
	var origin := size * 0.5 - _center * units
	var interval := 200.0 if _span < 4000.0 else 1000.0
	var spacing := clampf(interval * units, 6.0, 250.0)
	var x := fposmod(origin.x, spacing)
	while x < size.x:
		draw_line(Vector2(x, 0.0), Vector2(x, size.y), GRID)
		x += spacing
	var y := fposmod(origin.y, spacing)
	while y < size.y:
		draw_line(Vector2(0.0, y), Vector2(size.x, y), GRID)
		y += spacing
	draw_set_transform(origin, 0.0, Vector2.ONE * units)
	for route in _routes:
		draw_polyline(route, ROUTE)
	if not _runway.is_empty():
		draw_polyline(_runway, RUNWAY, maxf(1.0, 2.0 / units))
	draw_set_transform(Vector2.ZERO)
	if _position != null:
		_draw_aircraft(origin + _position * units)
	for marker in [[_point_a, "A", Color("#d4f66a")], [_point_b, "B", Color("#e9be77")]]:
		if marker[0] != null:
			var at: Vector2 = origin + marker[0] * units
			draw_circle(at, 4.0, marker[2])
			draw_string(get_theme_default_font(), at + Vector2(7.0, 4.0), marker[1], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, marker[2])
	draw_string(get_theme_default_font(), Vector2(10.0, 19.0), "N ↑", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, INK)
	var grid_description := "%d m grid" % int(interval)
	draw_string(get_theme_default_font(), Vector2(10.0, size.y - 9.0), grid_description, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, INK)


func _draw_aircraft(at: Vector2) -> void:
	if _heading == null:
		draw_circle(at, 4.0, AIRCRAFT)
		return
	var bearing := deg_to_rad(float(_heading))
	var shape := PackedVector2Array()
	for vertex in [Vector2(0.0, -10.0), Vector2(-6.0, 7.0), Vector2(0.0, 4.0), Vector2(6.0, 7.0)]:
		shape.append(at + vertex.rotated(bearing))
	draw_colored_polygon(shape, AIRCRAFT)


func _map_scale() -> float:
	return maxf(1.0, minf(size.x, size.y)) / _span


static func _map_point(value: Variant) -> Variant:
	if value is Array and value.size() >= 2 and _is_number(value[0]) and _is_number(value[1]):
		return Vector2(float(value[0]), -float(value[1]))
	return null


static func heading_degrees(observation: Dictionary) -> Variant:
	# Road tactical-minimap distinguishes the Phantom's +X and the R6's -Y nose.
	var attitude: Variant = observation.get("attitude_deg")
	if attitude is Dictionary and _is_number(attitude.get("yaw")):
		return fposmod(90.0 - float(attitude.yaw), 360.0)
	var xyz: Variant = observation.get("attitude_xyz_deg")
	if xyz is Array and xyz.size() == 3 and xyz.all(_is_number):
		var roll := deg_to_rad(float(xyz[0]))
		var pitch := deg_to_rad(float(xyz[1]))
		var lateral := sin(pitch) * sin(roll)
		var forward := cos(roll)
		if Vector2(lateral, forward).length_squared() > 0.000001:
			return fposmod(180.0 - float(xyz[2]) + rad_to_deg(atan2(lateral, forward)), 360.0)
	return null


static func _is_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))
