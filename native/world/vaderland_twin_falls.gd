extends Node3D
## The original visual Twin Falls reach, clipped to the canonical terrain.

const WATER := preload("res://world/vaderland_twin_falls.gdshader")
const SKY_DAY := preload("res://world/facade_textures/sky-day.webp")
const SKY_NIGHT := preload("res://world/environment_textures/sky-night.webp")
const CURTAIN_STEP_M := 1.5
const CURTAIN_STRIPS := 32 # Across-bank spacing below 1.5 m on the 46 m survey.
const PARTICLES_PER_FALL := 576
const SPRAY_START := 408
const WET_BED_OFFSET_M := 0.024
const PLUNGE_OFFSET_M := 0.070
const WAKE_WIDTHS := 1.35

var _materials: Array[ShaderMaterial] = []
var _terrain_wet_segments := PackedVector4Array()
var terrain_wet_segments: PackedVector4Array:
	get:
		return _terrain_wet_segments


func build(world: Dictionary, terrain_height: Callable, draper: Callable, night := 0.65) -> Dictionary:
	for stream: Dictionary in world.get("vaderland", {}).get("streams", []):
		if stream.get("name") != "Twin Falls":
			continue
		var route := PackedVector3Array()
		for point: Array in stream.get("points", []):
			var en := Vector2(float(point[0]), float(point[1]))
			route.append(_scene(en, float(terrain_height.call(en))))
		var width := float(stream.get("width_m", 0.0))
		if route.size() >= 2 and width > 0.0:
			return _build_reach(route, width, terrain_height, draper, night)
	return {}


func set_simulation_time(seconds: float) -> void:
	if is_finite(seconds):
		for material in _materials:
			material.set_shader_parameter("scenery_time", seconds)


func _build_reach(route: PackedVector3Array, width: float, height: Callable, draper: Callable, night: float) -> Dictionary:
	var wet: Object = draper.call(WET_BED_OFFSET_M)
	var progress := 0.0
	var previous := PackedVector4Array()
	var banks: Array[PackedVector4Array] = []
	var chainage := PackedFloat64Array()
	for index in range(route.size()):
		if index > 0:
			progress += _survey(route[index]).distance_to(_survey(route[index - 1]))
		var point := _survey(route[index])
		var across := _across(_survey(route[maxi(0, index - 1)]), _survey(route[mini(route.size() - 1, index + 1)]))
		var left := point - across * width * 0.5
		var right := point + across * width * 0.5
		var row := PackedVector4Array([Vector4(left.x, left.y, -1.0, progress), Vector4(right.x, right.y, 1.0, progress)])
		banks.append(row)
		chainage.append(progress)
		if not previous.is_empty():
			wet._drape(PackedVector4Array([previous[0], row[0], previous[1]]), Color.WHITE)
			wet._drape(PackedVector4Array([row[0], row[1], previous[1]]), Color.WHITE)
		previous = row
	var channel := _material(0, night)
	channel.set_shader_parameter("channel_half_width_m", width * 0.5)
	_attach("Twin Falls wet bed", wet.make_mesh(channel))

	var spans := _fall_spans(route)
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var aeration := PackedColorArray()
	var indices := PackedInt32Array()
	var pools: Object = draper.call(PLUNGE_OFFSET_M)
	var wake_length := width * WAKE_WIDTHS
	var drop_metres := PackedFloat32Array()
	for span in spans:
		_append_curtain(route, span, width, height, positions, normals, uvs, aeration, indices)
		var stop := chainage[span.y] + wake_length
		var last := span.y
		while last < chainage.size() - 1 and chainage[last] < stop:
			last += 1
		_add_plunge_wake(pools, banks, chainage, span.y, last, wake_length)
		_append_terrain_wet_segments(route, chainage, span.x, last, stop)
		drop_metres.append(route[span.x].y - route[span.y].y)
	if not indices.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = positions
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_COLOR] = aeration
		arrays[Mesh.ARRAY_INDEX] = indices
		var curtains := ArrayMesh.new()
		curtains.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		curtains.surface_set_material(0, _material(2, night))
		_attach("Twin Falls curtains", curtains)
	if not pools.points.is_empty():
		var wake_material := _material(1, night)
		wake_material.set_shader_parameter("wake_length_m", wake_length)
		_attach("Twin Falls plunge pools", pools.make_mesh(wake_material))
	_attach_mist(route, spans, width, height, night)
	return {
		"twin_falls_route_points": route.size(), "twin_falls_route_m": progress,
		"twin_falls_width_m": width, "twin_falls_wet_bed_triangles": wet.points.size() / 3,
		"twin_falls_curtains": spans.size(), "twin_falls_curtain_triangles": indices.size() / 3,
		"twin_falls_drops_m": drop_metres, "twin_falls_plunge_triangles": pools.points.size() / 3,
		"twin_falls_mist_sites": spans.size(), "twin_falls_mist_quads": spans.size() * PARTICLES_PER_FALL,
		"twin_falls_batches": get_child_count(),
	}


static func _fall_spans(route: PackedVector3Array) -> Array[Vector2i]:
	var spans: Array[Vector2i] = []
	var start := -1
	for index in range(route.size()):
		var steep := index + 1 < route.size() and _slope(route[index], route[index + 1]) > 0.6
		if steep and start == -1:
			start = index
		elif not steep and start >= 0:
			if route[start].y - route[index].y > 6.0:
				spans.append(Vector2i(start, index))
			start = -1
	return spans


static func _append_curtain(route: PackedVector3Array, span: Vector2i, width: float, height: Callable,
		positions: PackedVector3Array, normals: PackedVector3Array, uvs: PackedVector2Array,
		aeration: PackedColorArray, indices: PackedInt32Array) -> void:
	var path := PackedVector2Array()
	var metres := PackedFloat64Array([0.0])
	for index in range(maxi(0, span.x - 1), mini(route.size() - 1, span.y + 1) + 1):
		var point := _survey(route[index])
		if not path.is_empty():
			metres.append(metres[-1] + point.distance_to(path[-1]))
		path.append(point)
	var lip := route[span.x].y
	var drop := lip - route[span.y].y
	var first := positions.size()
	var first_distance := -1.0
	var path_index := 1
	for row in range(floori(metres[-1] / CURTAIN_STEP_M) + 1):
		var distance := float(row) * CURTAIN_STEP_M
		while path_index < path.size() - 1 and metres[path_index] < distance:
			path_index += 1
		var a := path[path_index - 1]
		var b := path[path_index]
		var segment := maxf(metres[path_index] - metres[path_index - 1], 0.000001)
		var en := a.lerp(b, (distance - metres[path_index - 1]) / segment)
		var fallen := lip - float(height.call(en))
		if fallen < 0.4:
			continue
		if first_distance < 0.0:
			first_distance = distance
		# The local drop at either bank may already be several metres on the
		# first visible row. Start the sheet at the bed and blend into free fall.
		# Spread the standoff across three intervals so the shorter fall
		# still descends as the sheet separates from the wet bed.
		var entry := clampf((distance - first_distance) / (3.0 * CURTAIN_STEP_M), 0.0, 1.0)
		var lift := lerpf(WET_BED_OFFSET_M, 0.20, entry)
		# Keep the bed visible through the first, partly rock-bound interval.
		var coverage := maxf(0.0, (entry * 3.0 - 1.0) * 0.5)
		var fraction := clampf(fallen / drop, 0.0, 1.0)
		var stand := 0.25 + 3.4 * pow(maxf(0.0, sin(PI * minf(1.0, fraction * 1.08))), 0.8)
		var across := _across(a, b) * width * 0.5 * (0.9 + 0.14 * fraction)
		# Follow the surveyed cross-section instead of stretching a flat quad
		# between the banks. A rock ridge can rise several metres across a row.
		for strip in range(CURTAIN_STRIPS + 1):
			var side := -1.0 + 2.0 * float(strip) / float(CURTAIN_STRIPS)
			var sample := en + across * side
			var surface_height := float(height.call(sample))
			var normal := _terrain_normal(sample, height)
			var local_fall := maxf(0.0, lip - surface_height)
			positions.append(_scene(sample, surface_height + lift) + normal * stand * entry)
			normals.append(normal)
			uvs.append(Vector2(side, local_fall))
			aeration.append(Color(clampf(local_fall / drop, 0.0, 1.0), coverage, 0.0))
	const ROW_VERTICES := CURTAIN_STRIPS + 1
	for row in range(first, positions.size() - ROW_VERTICES, ROW_VERTICES):
		for strip in range(CURTAIN_STRIPS):
			var index := row + strip
			var downstream := index + ROW_VERTICES
			indices.append_array(PackedInt32Array([index, index + 1, downstream, index + 1, downstream + 1, downstream]))


static func _add_plunge_wake(pool: Object, banks: Array[PackedVector4Array],
		chainage: PackedFloat64Array, foot: int, last: int, length: float) -> void:
	# Select the same triangles as the wet bed, bracketing the visible wake at both ends.
	var impact := chainage[foot]
	var first := foot
	while first > 0 and chainage[first] > impact - 0.16 * length:
		first -= 1
	var previous := _wake_row(banks[first], (chainage[first] - impact) / length)
	for index in range(first + 1, last + 1):
		var row := _wake_row(banks[index], (chainage[index] - impact) / length)
		pool._drape(PackedVector4Array([previous[0], row[0], previous[1]]), Color.WHITE)
		pool._drape(PackedVector4Array([row[0], row[1], previous[1]]), Color.WHITE)
		previous = row


static func _wake_row(bank: PackedVector4Array, station: float) -> PackedVector4Array:
	return PackedVector4Array([Vector4(bank[0].x, bank[0].y, bank[0].z, station),
		Vector4(bank[1].x, bank[1].y, bank[1].z, station)])


func _append_terrain_wet_segments(route: PackedVector3Array, chainage: PackedFloat64Array,
		lip: int, last: int, stop: float) -> void:
	for index in range(lip, last):
		var a := _survey(route[index])
		var b := _survey(route[index + 1])
		if chainage[index + 1] > stop:
			b = a.lerp(b, (stop - chainage[index]) / (chainage[index + 1] - chainage[index]))
		_terrain_wet_segments.append(Vector4(a.x, a.y, b.x, b.y))


func _attach_mist(route: PackedVector3Array, spans: Array[Vector2i], width: float,
		height: Callable, night: float) -> void:
	if spans.is_empty():
		return
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	quad.material = _material(3, night)
	var instances := MultiMesh.new()
	instances.mesh = quad
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.use_custom_data = true
	instances.instance_count = spans.size() * PARTICLES_PER_FALL
	var bounds := AABB(route[spans[0].y], Vector3.ZERO)
	var state := 6151
	for emitter in range(spans.size()):
		var span := spans[emitter]
		var foot := route[span.y]
		var en := _survey(foot)
		var tangent := (_survey(route[span.y + 1]) - en).normalized() if span.y + 1 < route.size() \
			else (en - _survey(route[span.y - 1])).normalized()
		var lateral := Vector2(-tangent.y, tangent.x)
		var downstream := _scene(tangent, 0.0)
		var strength := clampf(sqrt((route[span.x].y - foot.y) / 42.0), 0.65, 1.45)
		var basis := Basis(downstream, Vector3.UP, downstream.cross(Vector3.UP)).scaled(Vector3.ONE * strength)
		for particle in range(PARTICLES_PER_FALL):
			var seed := Color()
			for channel in range(4):
				state = (state * 1664525 + 1013904223) & 0xFFFFFFFF
				seed[channel] = float(state) / 4294967296.0
			var across := (seed.r - 0.5) * width * (0.34 if particle >= SPRAY_START else 0.44)
			var point := en + tangent * (seed.g * 2.5) + lateral * across
			var elevation := clampf(float(height.call(point)), foot.y, foot.y + 2.2)
			var origin := _scene(point, elevation + 0.30)
			var index := emitter * PARTICLES_PER_FALL + particle
			bounds = bounds.expand(origin)
			instances.set_instance_transform(index, Transform3D(basis, origin))
			instances.set_instance_custom_data(index, seed)
	# The shader adds downstream drift, ballistic lift and the camera-facing profile.
	var padding := Vector3(40.0, 14.0, 40.0)
	instances.custom_aabb = AABB(bounds.position - padding, bounds.size + padding * 2.0)
	var mist := MultiMeshInstance3D.new()
	mist.name = "Twin Falls mist"
	mist.multimesh = instances
	mist.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mist)


func _material(layer: int, night: float) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = WATER
	material.render_priority = layer
	material.set_shader_parameter("layer", layer)
	material.set_shader_parameter("night_amount", night)
	material.set_shader_parameter("blue_hour", night > 0.05 and night < 0.95)
	material.set_shader_parameter("survey_sky_day", SKY_DAY)
	material.set_shader_parameter("survey_sky_night", SKY_NIGHT)
	if layer == 3:
		material.set_shader_parameter("particles_per_fall", PARTICLES_PER_FALL)
		material.set_shader_parameter("spray_start", SPRAY_START)
	_materials.append(material)
	return material


func _attach(label: String, mesh: Mesh) -> void:
	var view := MeshInstance3D.new()
	view.name = label
	view.mesh = mesh
	view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(view)


static func _terrain_normal(en: Vector2, height: Callable) -> Vector3:
	var east := Vector2(1.5, 0.0)
	var north := Vector2(0.0, 1.5)
	var dx := (float(height.call(en + east)) - float(height.call(en - east))) / 3.0
	var dy := (float(height.call(en + north)) - float(height.call(en - north))) / 3.0
	return Vector3(-dx, 1.0, dy).normalized()


static func _slope(top: Vector3, base: Vector3) -> float:
	return (top.y - base.y) / maxf(1.0, _survey(top).distance_to(_survey(base)))


static func _across(a: Vector2, b: Vector2) -> Vector2:
	var tangent := (b - a).normalized()
	return Vector2(-tangent.y, tangent.x)


static func _survey(point: Vector3) -> Vector2:
	return Vector2(point.x, -point.z)


static func _scene(east_north: Vector2, elevation: float) -> Vector3:
	return Vector3(east_north.x, elevation, -east_north.y)
