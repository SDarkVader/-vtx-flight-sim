extends Control
## Local north-up plan of the surveyed driving routes.

const MARGIN := 16.0
const BACKGROUND := Color("#102625")
const GRID := Color("#2a4542")
const CAR := Color("#f5f0da")

var _routes: Array[Dictionary] = []
var _sunset := PackedVector2Array()
var _bounds := Rect2()
var _player := Vector2(INF, INF)
var _forward := Vector2.UP
var _selected := ""


func _init() -> void:
	custom_minimum_size = Vector2(300.0, 195.0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func configure(routes: Array[Dictionary], network: Array) -> void:
	_routes.clear()
	_sunset.clear()
	var first := true
	for route in routes:
		var points := PackedVector2Array()
		for point: Array in route.get("points", []):
			if point.size() < 2:
				continue
			var xy := Vector2(float(point[0]), -float(point[1]))
			points.append(xy)
			if first:
				_bounds = Rect2(xy, Vector2.ZERO)
				first = false
			else:
				_bounds = _bounds.expand(xy)
		if points.size() < 2:
			continue
		if route.get("closed", false) and not points[0].is_equal_approx(points[-1]):
			points.append(points[0])
		_routes.append({
			"id": str(route.get("id", "")), "points": points,
			"color": Color.from_string(str(route.get("color", "#9eb7a3")), Color("#9eb7a3")),
			"start": route.get("start", []), "destination": route.get("destination", []),
		})
	if not first:
		_bounds = _bounds.grow(18.0)
		for road: Dictionary in network:
			if str(road.get("name", "")).to_lower() != "sunset circuit":
				continue
			for point: Array in road["points"]:
				var xy := Vector2(float(point[0]), -float(point[1]))
				if _bounds.has_point(xy):
					_sunset.append(xy)
			break
	queue_redraw()


func select(route_id: String) -> void:
	_selected = route_id
	queue_redraw()


func track_player(position: Vector3, direction: Vector3) -> void:
	var player := Vector2(position.x, position.z)
	var forward := Vector2(direction.x, direction.z).normalized()
	if player.distance_squared_to(_player) > 0.25 or forward.distance_squared_to(_forward) > 0.001:
		_player = player
		_forward = forward
		queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BACKGROUND)
	if not _bounds.has_area():
		return
	var scale_m := minf((size.x - 2.0 * MARGIN) / _bounds.size.x, (size.y - 2.0 * MARGIN) / _bounds.size.y)
	var inset := (size - _bounds.size * scale_m) * 0.5
	var offset := inset - _bounds.position * scale_m
	for x in range(ceili(_bounds.position.x / 100.0) * 100, floori(_bounds.end.x), 100):
		var guide := x * scale_m + offset.x
		draw_line(Vector2(guide, 0.0), Vector2(guide, size.y), GRID, 1.0)
	for y in range(ceili(_bounds.position.y / 100.0) * 100, floori(_bounds.end.y), 100):
		var guide := y * scale_m + offset.y
		draw_line(Vector2(0.0, guide), Vector2(size.x, guide), GRID, 1.0)
	if _sunset.size() > 1:
		var context := PackedVector2Array()
		for xy in _sunset:
			context.append(xy * scale_m + offset)
		var tint := Color("#92ada3")
		draw_polyline(context, tint, 1.5, true)
		draw_string(ThemeDB.fallback_font, context[0] + Vector2(3.0, -5.0), "Sunset Circuit",
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, tint)
	for route in _routes:
		if route["id"] != _selected:
			_draw_route(route, offset, scale_m, false)
	for route in _routes:
		if route["id"] == _selected:
			_draw_route(route, offset, scale_m, true)
			break
	if _bounds.has_point(_player):
		var at := _player * scale_m + offset
		var side := _forward.orthogonal()
		var marker := PackedVector2Array([at + _forward * 6.0,
			at - _forward * 4.0 + side * 3.5, at - _forward * 4.0 - side * 3.5])
		draw_colored_polygon(marker, CAR)
	var north := Vector2(size.x - 15.0, 18.0)
	draw_colored_polygon(PackedVector2Array([north + Vector2(0.0, -5.0),
		north + Vector2(-3.0, 2.0), north + Vector2(3.0, 2.0)]), CAR)
	draw_string(ThemeDB.fallback_font, north + Vector2(-4.0, 15.0), "N",
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, CAR)


func _draw_route(route: Dictionary, offset: Vector2, scale_m: float, selected: bool) -> void:
	var path := PackedVector2Array()
	for point: Vector2 in route["points"]:
		path.append(point * scale_m + offset)
	var tint: Color = route["color"]
	if not selected:
		tint.a = 0.52 if _selected.is_empty() else 0.34
	draw_polyline(path, tint, 3.0 if selected else 1.65, true)
	if not selected:
		return
	var start: Array = route["start"]
	if start.size() >= 2:
		var at := Vector2(float(start[0]), -float(start[1])) * scale_m + offset
		draw_circle(at, 5.4, BACKGROUND, true, -1.0, true)
		draw_circle(at, 3.7, tint, true, -1.0, true)
	var finish: Array = route["destination"]
	if finish.size() >= 2 and start != finish:
		var at := Vector2(float(finish[0]), -float(finish[1])) * scale_m + offset
		draw_rect(Rect2(at - Vector2(3.0, 3.0), Vector2(6.0, 6.0)), tint, false, 1.2)
