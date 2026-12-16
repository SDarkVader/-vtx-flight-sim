extends RefCounted
## Owns the at-grade Meridian ribbons by their projected convex faces.

const MERIDIAN_BOUNDS := Rect2(-3600.0, 500.0, 6900.0, 5700.0)
const CELL_SIZE := 64.0
const MAX_SECTION_METRES := 12.0
const EDGE_EPSILON := 0.001
const MIN_AREA_TWICE := 0.00001
const PRIORITY := {
	"cycleway": 0,
	"lane": 1,
	"local": 2,
	"street": 3,
	"arterial": 4,
	"boulevard": 5,
}

var _rank := {}
var _faces: Array[Dictionary] = []
var _cells := {}
var _area: Rect2


func _init(area := MERIDIAN_BOUNDS) -> void:
	_area = area



func add(
	index: int, road: Dictionary, points: PackedVector2Array, joins: PackedVector2Array,
	max_section := MAX_SECTION_METRES
) -> void:
	var kind := str(road.get("kind", ""))
	var width := float(road.get("width_m", 0.0))
	if road.has("deck_z_m") or not PRIORITY.has(kind) or not is_finite(width) or width <= 0.0:
		return
	if _rank.has(index) or points.size() < 2 or joins.size() != points.size():
		return
	_rank[index] = { "kind": int(PRIORITY[kind]), "width": width }
	var half := width * 0.5
	for segment in range(points.size() - 1):
		var start := points[segment]
		var end := points[segment + 1]
		var length := start.distance_to(end)
		if length < 0.10:
			continue
		var sections := maxi(1, ceili(length / maxf(max_section, 0.1)))
		for section in range(sections):
			var first := float(section) / float(sections)
			var last := float(section + 1) / float(sections)
			var near := start.lerp(end, first)
			var far := start.lerp(end, last)
			var before := joins[segment].lerp(joins[segment + 1], first) * half
			var after := joins[segment].lerp(joins[segment + 1], last) * half
			var a := near - before
			var b := far - after
			var c := far + after
			var d := near + before
			# Match the subdivisions and diagonal of the native ribbon.
			_add_face(index, PackedVector2Array([a, b, c]))
			_add_face(index, PackedVector2Array([a, c, d]))


func has(index: int) -> bool:
	return _rank.has(index)


func covers_footprint(face: PackedVector2Array) -> bool:
	if face.size() < 3:
		return false
	for point in face:
		if not point.is_finite():
			return false
		if point.x < _area.position.x or point.y < _area.position.y:
			return false
		if point.x > _area.end.x or point.y > _area.end.y:
			return false
	return true


func clip(index: int, face: PackedVector2Array, paving: bool) -> Array[PackedVector2Array]:
	return _clip(index, face, paving, false)


func clip_footway(face: PackedVector2Array) -> Array[PackedVector2Array]:
	return _clip(-1, face, false, true)


func _clip(index: int, face: PackedVector2Array, paving: bool, footway: bool) -> Array[PackedVector2Array]:
	var pieces: Array[PackedVector2Array] = []
	if not _has_area(face):
		return pieces
	pieces.append(face)
	if (not footway and not has(index)) or not covers_footprint(face):
		return pieces
	var footprint_bounds := _bounds(face)
	for face_id: int in _nearby(footprint_bounds):
		var tile := _faces[face_id]
		var route := int(tile["route"])
		if route == index or (paving and not _outranks(route, index)):
			continue
		var tile_bounds: Rect2 = tile["bounds"]
		if not tile_bounds.intersects(footprint_bounds):
			continue
		var tile_points: PackedVector2Array = tile["points"]
		var normals: PackedVector2Array = tile["normals"]
		var kept: Array[PackedVector2Array] = []
		for piece in pieces:
			if tile_bounds.intersects(_bounds(piece)):
				kept.append_array(_subtract(piece, tile_points, normals))
			else:
				kept.append(piece)
		pieces = kept
		if pieces.is_empty():
			break
	return pieces


# A separate exclusion index for street furniture only. These footways
# do not own any drivable road faces or influence paint priority.
func add_walks(triangles: Array) -> void:
	for face: Array in triangles:
		var polygon := PackedVector2Array()
		for point: Array in face:
			polygon.append(Vector2(point[0],point[1]))
		_add_face(-1,polygon)


func contains_pole(point: Vector2, radius: float) -> bool:
	if not point.is_finite() or not is_finite(radius) or radius < 0.0:
		return false
	var half := Vector2.ONE * radius
	var probe := Rect2(point - half, half * 2.0)
	if not _area.intersects(probe, true):
		return false
	var reach_squared := (radius + EDGE_EPSILON) * (radius + EDGE_EPSILON)
	for face_id: int in _nearby(probe.grow(EDGE_EPSILON)):
		var tile := _faces[face_id]
		var tile_bounds: Rect2 = tile["bounds"]
		if not tile_bounds.intersects(probe.grow(EDGE_EPSILON), true):
			continue
		var points: PackedVector2Array = tile["points"]
		var normals: PackedVector2Array = tile["normals"]
		var inside := true
		for edge in range(points.size()):
			if (point - points[edge]).dot(normals[edge]) < -EDGE_EPSILON:
				inside = false
			var end := points[(edge + 1) % points.size()]
			var closest := Geometry2D.get_closest_point_to_segment(point, points[edge], end)
			if closest.distance_squared_to(point) <= reach_squared:
				return true
		if inside:
			return true
	return false


func _add_face(route: int, points: PackedVector2Array) -> void:
	var area := _signed_area_twice(points)
	if absf(area) <= MIN_AREA_TWICE:
		return
	var rect := _bounds(points)
	if not rect.intersects(_area, true):
		return
	var normals := PackedVector2Array()
	for edge in range(points.size()):
		var delta := points[(edge + 1) % points.size()] - points[edge]
		normals.append(Vector2(-delta.y, delta.x).normalized() * signf(area))
	var index := _faces.size()
	_faces.append({ "route": route, "points": points, "normals": normals, "bounds": rect })
	var first := _cell_at(rect.position)
	var last := _cell_at(rect.end)
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var cell := Vector2i(x, y)
			if not _cells.has(cell):
				_cells[cell] = []
			_cells[cell].append(index)


func _nearby(rect: Rect2) -> Array[int]:
	var unique := {}
	var first := _cell_at(rect.position)
	var last := _cell_at(rect.end)
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			for index: int in _cells.get(Vector2i(x, y), []):
				unique[index] = true
	var candidates: Array[int] = []
	candidates.assign(unique.keys())
	candidates.sort()
	return candidates


func _outranks(challenger: int, current: int) -> bool:
	var a: Dictionary = _rank[challenger]
	var b: Dictionary = _rank[current]
	if a["kind"] != b["kind"]:
		return a["kind"] > b["kind"]
	if a["width"] != b["width"]:
		return a["width"] > b["width"]
	return challenger < current


static func _subtract(
	polygon: PackedVector2Array, tile: PackedVector2Array, normals: PackedVector2Array
) -> Array[PackedVector2Array]:
	var pieces: Array[PackedVector2Array] = []
	var inside := polygon
	for edge in range(tile.size()):
		var inward := PackedVector2Array()
		var outward := PackedVector2Array()
		var start := tile[edge]
		var normal := normals[edge]
		var previous := inside[-1]
		var distance_before := (previous - start).dot(normal)
		for point in inside:
			var distance := (point - start).dot(normal)
			if ((distance_before > EDGE_EPSILON and distance < -EDGE_EPSILON)
				or (distance_before < -EDGE_EPSILON and distance > EDGE_EPSILON)):
				var intersection := previous.lerp(point, distance_before / (distance_before - distance))
				inward.append(intersection)
				outward.append(intersection)
			if distance >= -EDGE_EPSILON:
				inward.append(point)
			if distance <= EDGE_EPSILON:
				outward.append(point)
			previous = point
			distance_before = distance
		if not _has_area(inward):
			return [polygon]
		if _has_area(outward):
			pieces.append(outward)
		inside = inward
	return pieces


static func _cell_at(point: Vector2) -> Vector2i:
	return Vector2i(floori(point.x / CELL_SIZE), floori(point.y / CELL_SIZE))


static func _bounds(points: PackedVector2Array) -> Rect2:
	var low := points[0]
	var high := low
	for point in points:
		low = low.min(point)
		high = high.max(point)
	return Rect2(low, high - low)


static func _has_area(polygon: PackedVector2Array) -> bool:
	return polygon.size() >= 3 and absf(_signed_area_twice(polygon)) > MIN_AREA_TWICE


static func _signed_area_twice(polygon: PackedVector2Array) -> float:
	var area := 0.0
	var root := polygon[0]
	for index in range(2, polygon.size()):
		area += (polygon[index - 1] - root).cross(polygon[index] - root)
	return area
