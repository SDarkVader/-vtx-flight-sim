extends RefCounted
## Refine only the chart areas covered by solver samples. All other triangles
## retain their original mesh and elevation, including around islands.

const MAX_PATCHES := 16
var _flat: ArrayMesh
var _mesh: ArrayMesh
var _chart := PackedVector3Array()
var _chart_bounds := PackedVector4Array()
var _level := 0.0
var _samples := 0
var _spacing := 0.0
var _span := 0.0
var _origins: Array[Vector2] = []
var _fields: Array[PackedFloat32Array] = []
var _generation: Variant
var _time := -INF
var _vertices := PackedVector3Array()
var _indices := PackedInt32Array()
var _ids := {}
var _moving := PackedInt32Array()
var _bindings: Array[Vector4] = []


func setup(chart: ArrayMesh, level: float) -> void:
	_flat = chart
	_mesh = chart
	_chart = chart.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	_level = level
	for i in range(0, _chart.size(), 3):
		var a := _chart[i]
		var b := _chart[i + 1]
		var c := _chart[i + 2]
		_chart_bounds.append(Vector4(minf(a.x, minf(b.x, c.x)), -maxf(a.z, maxf(b.z, c.z)),
			maxf(a.x, maxf(b.x, c.x)), -minf(a.z, minf(b.z, c.z))))


func reset() -> ArrayMesh:
	_mesh = _flat
	_origins.clear()
	_fields.clear()
	_time = -INF
	return _mesh


static func _finite_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))


func update(harbour: Dictionary) -> ArrayMesh:
	var surface: Variant = harbour.get("water_surface")
	if not surface is Dictionary:
		return reset()
	var generation: Variant = harbour.get("generation")
	# JSON fields are Variants. A failed numeric conversion would return null
	# to both surface users instead of restoring the original surveyed mesh.
	if not _finite_number(harbour.get("t_s")) or not _finite_number(surface.get("samples")) \
			or not _finite_number(surface.get("spacing_m")):
		return reset()
	var seconds := float(harbour.t_s)
	var n := int(surface.samples)
	var step := float(surface.spacing_m)
	var patches: Variant = surface.get("patches")
	if n < 2 or n > 129 or n != surface.samples or step <= 0.0 or not patches is Array \
			or patches.is_empty() or patches.size() > MAX_PATCHES:
		return reset()
	if generation == _generation and seconds == _time:
		return _mesh
	var origins: Array[Vector2] = []
	var fields: Array[PackedFloat32Array] = []
	var raised := false
	for patch: Variant in patches:
		if not patch is Dictionary:
			return reset()
		var origin: Variant = patch.get("origin")
		var encoded: Variant = patch.get("offset_f32le")
		if not origin is Array or origin.size() != 2 or not encoded is String \
				or not _finite_number(origin[0]) or not _finite_number(origin[1]) \
				or encoded.length() != 4 * ceili(n * n * 4.0 / 3.0):
			return reset()
		var north_east := Vector2(float(origin[0]), float(origin[1]))
		var raw := Marshalls.base64_to_raw(encoded)
		if not north_east.is_finite() or raw.size() != n * n * 4:
			return reset()
		var data := raw.to_float32_array()
		for value: float in data:
			if not is_finite(value):
				return reset()
			raised = raised or value != 0.0
		origins.append(north_east)
		fields.append(data)
	if not raised:
		reset()
		_generation = generation
		_time = seconds
		return _mesh
	_fields = fields
	if n != _samples or step != _spacing or origins != _origins:
		_samples = n
		_spacing = step
		_span = step * (n - 1)
		_origins = origins
		_refine()
	_generation = generation
	_time = seconds
	for i in _moving.size():
		var index := _moving[i]
		var binding := _bindings[i]
		_vertices[index].y = _level + _offset(int(binding.x), Vector2(binding.y, binding.z), binding.w)
	if not _moving.is_empty():
		_mesh.surface_update_vertex_region(0, _chart.size() * 12,
			_vertices.slice(_chart.size()).to_byte_array())
	return _mesh


func surface_at(survey: Vector2) -> float:
	var binding := _bind(survey)
	return _level if binding.w <= 0.0 else _level + _offset(int(binding.x), Vector2(binding.y, binding.z), binding.w)


func _bind(survey: Vector2) -> Vector4:
	var result := Vector4.ZERO
	for i in _origins.size():
		var p := (survey - _origins[i]) / _spacing
		var edge := minf(1.0, minf(minf(p.x, p.y), _samples - 1.0 - maxf(p.x, p.y)))
		if edge > result.w:
			result = Vector4(i, p.x, p.y, edge)
	return result


func _offset(patch: int, p: Vector2, edge: float) -> float:
	var cell := Vector2i(p.floor()).min(Vector2i.ONE * (_samples - 2))
	var fraction := p - Vector2(cell)
	var k := cell.y * _samples + cell.x
	var values := _fields[patch]
	return edge * lerpf(lerpf(values[k], values[k + 1], fraction.x),
		lerpf(values[k + _samples], values[k + _samples + 1], fraction.x), fraction.y)


func _refine() -> void:
	_vertices = _chart.duplicate()
	_indices.clear()
	_ids.clear()
	_moving.clear()
	_bindings.clear()
	for i in range(0, _chart.size(), 3):
		var bounds := _chart_bounds[i / 3]
		var overlaps := false
		for origin in _origins:
			if bounds.z > origin.x and bounds.x < origin.x + _span \
					and bounds.w > origin.y and bounds.y < origin.y + _span:
				overlaps = true
				break
		if not overlaps:
			_indices.append(i)
			_indices.append(i + 1)
			_indices.append(i + 2)
			continue
		var tri := PackedVector2Array()
		for j in 3:
			var p := _chart[i + j]
			tri.append(Vector2(p.x, -p.z))
		_split_regions(tri, 0)
	# Leave the starting chart untouched. Dynamic meshes are owned by this
	# reader, and the water and wash surfaces share their vertex buffer.
	_mesh = ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _vertices
	arrays[Mesh.ARRAY_INDEX] = _indices
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
		Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE)
	_mesh.surface_set_material(0, _flat.surface_get_material(0))
	_mesh.custom_aabb = _mesh.get_aabb().grow(8.0)


static func _clip(poly: PackedVector2Array, axis: int, edge: float, direction: float) -> PackedVector2Array:
	var result := PackedVector2Array()
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var da := (a[axis] - edge) * direction
		var db := (b[axis] - edge) * direction
		if da >= 0.0:
			result.append(a)
		if da * db < 0.0:
			result.append(a.lerp(b, da / (da - db)))
	return result


func _emit(poly: PackedVector2Array) -> void:
	for i in range(1, poly.size() - 1):
		if absf((poly[i] - poly[0]).cross(poly[i + 1] - poly[0])) <= 1e-7:
			continue
		for corner: Vector2 in [poly[0], poly[i], poly[i + 1]]:
			var key := Vector2i((corner * 10000.0).round())
			if not _ids.has(key):
				_ids[key] = _vertices.size()
				var bind := _bind(corner)
				if bind.w > 0.0:
					_moving.append(_vertices.size())
					_bindings.append(bind)
				_vertices.append(Vector3(corner.x, _level, -corner.y))
			_indices.append(_ids[key])


func _split_regions(poly: PackedVector2Array, patch: int) -> void:
	if poly.size() < 3:
		return
	if patch == _origins.size():
		_emit(poly)
		return
	var origin := _origins[patch]
	var far := origin + Vector2.ONE * _span
	var bounds := Rect2(poly[0], Vector2.ZERO)
	for point in poly:
		bounds = bounds.expand(point)
	if not bounds.intersects(Rect2(origin, far - origin)):
		_split_regions(poly, patch + 1)
		return
	for plane: Vector3 in [Vector3(0, origin.x, 1), Vector3(0, far.x, -1),
			Vector3(1, origin.y, 1), Vector3(1, far.y, -1)]:
		_split_regions(_clip(poly, int(plane.x), plane.y, -plane.z), patch + 1)
		poly = _clip(poly, int(plane.x), plane.y, plane.z)
		if poly.size() < 3:
			return
	_grid(poly, origin)


func _grid(poly: PackedVector2Array, origin: Vector2) -> void:
	var bounds := Rect2(poly[0], Vector2.ZERO)
	for point in poly:
		bounds = bounds.expand(point)
	var low := Vector2i(((bounds.position - origin) / _spacing).floor()).max(Vector2i.ZERO)
	var high := Vector2i(((bounds.end - origin) / _spacing).ceil()).min(Vector2i.ONE * (_samples - 1))
	for j in range(low.y, high.y):
		var y := origin.y + j * _spacing
		var row := _clip(_clip(poly, 1, y, 1.0), 1, y + _spacing, -1.0)
		for i in range(low.x, high.x):
			var x := origin.x + i * _spacing
			_emit(_clip(_clip(row, 0, x, 1.0), 0, x + _spacing, -1.0))
