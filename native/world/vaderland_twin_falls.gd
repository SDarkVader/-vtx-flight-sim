extends Node3D
## The original visual Twin Falls reach, clipped to the canonical terrain.

const WATER := preload("res://world/vaderland_twin_falls.gdshader")
const SKY_DAY := preload("res://world/facade_textures/sky-day.webp")
const SKY_NIGHT := preload("res://world/environment_textures/sky-night.webp")
const CURTAIN_STEP_M := 1.5
const MIST_QUADS_PER_SITE := 84
const WET_BED_OFFSET_M := 0.024
const PLUNGE_OFFSET_M := 0.070

var _materials: Array[ShaderMaterial] = []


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
	for index in range(route.size()):
		if index > 0:
			progress += _survey(route[index]).distance_to(_survey(route[index - 1]))
		var point := _survey(route[index])
		var across := _across(_survey(route[maxi(0, index - 1)]), _survey(route[mini(route.size() - 1, index + 1)]))
		var left := point - across * width * 0.5
		var right := point + across * width * 0.5
		var row := PackedVector4Array([Vector4(left.x, left.y, -1.0, progress), Vector4(right.x, right.y, 1.0, progress)])
		if not previous.is_empty():
			wet._drape(PackedVector4Array([previous[0], row[0], previous[1]]), Color.WHITE)
			wet._drape(PackedVector4Array([row[0], row[1], previous[1]]), Color.WHITE)
		previous = row
	_attach("Twin Falls wet bed", wet.make_mesh(_material(0, night)))

	var spans := _fall_spans(route)
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var aeration := PackedColorArray()
	var indices := PackedInt32Array()
	var pools: Object = draper.call(PLUNGE_OFFSET_M)
	var drop_metres := PackedFloat32Array()
	for span in spans:
		_append_curtain(route, span, width, height, positions, normals, uvs, aeration, indices)
		_add_plunge_pool(pools, _survey(route[span.y]), width * 0.75)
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
		_attach("Twin Falls plunge pools", pools.make_mesh(_material(1, night)))
	var mist_sites := _mist_sites(route)
	_attach_mist(mist_sites, night)
	return {
		"twin_falls_route_points": route.size(), "twin_falls_route_m": progress,
		"twin_falls_width_m": width, "twin_falls_wet_bed_triangles": wet.points.size() / 3,
		"twin_falls_curtains": spans.size(), "twin_falls_curtain_triangles": indices.size() / 3,
		"twin_falls_drops_m": drop_metres, "twin_falls_plunge_triangles": pools.points.size() / 3,
		"twin_falls_mist_sites": mist_sites.size(), "twin_falls_mist_quads": mist_sites.size() * MIST_QUADS_PER_SITE,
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
		var fraction := clampf(fallen / drop, 0.0, 1.0)
		var stand := 0.25 + 3.4 * pow(maxf(0.0, sin(PI * minf(1.0, fraction * 1.08))), 0.8)
		var across := _across(a, b) * width * 0.5 * (0.9 + 0.14 * fraction)
		for side in [-1.0, 1.0]:
			var edge := en + across * float(side)
			var normal := _terrain_normal(edge, height)
			positions.append(_scene(edge, float(height.call(edge)) + 0.20) + normal * stand)
			normals.append(normal)
			uvs.append(Vector2(side, fallen))
			aeration.append(Color(fraction, 0.0, 0.0))
	for index in range(first, positions.size() - 2, 2):
		indices.append_array(PackedInt32Array([index, index + 1, index + 2, index + 1, index + 3, index + 2]))


static func _add_plunge_pool(pool: Object, center: Vector2, radius: float) -> void:
	var origin := Vector4(center.x, center.y, 0.0, 0.0)
	for index in range(28):
		var a := Vector2.from_angle(TAU * float(index) / 28.0)
		var b := Vector2.from_angle(TAU * float(index + 1) / 28.0)
		pool._drape(PackedVector4Array([origin, Vector4(center.x + radius * a.x, center.y + radius * a.y, a.x, a.y),
			Vector4(center.x + radius * b.x, center.y + radius * b.y, b.x, b.y)]), Color.WHITE)


static func _mist_sites(route: PackedVector3Array) -> Array[Vector4]:
	var sites: Array[Vector4] = []
	for index in range(4, route.size() - 4):
		var point := route[index]
		var above := _slope(route[index - 4], point)
		var below := _slope(point, route[index + 4])
		if above > 0.45 and below < 0.18:
			var occupied := false
			for site in sites:
				var en := Vector2(site.x, -site.z)
				if en.distance_squared_to(_survey(point)) < 3600.0:
					occupied = true
					break
			if not occupied:
				sites.append(Vector4(point.x, point.y, point.z, minf(1.5, above)))
	return sites


func _attach_mist(sites: Array[Vector4], night: float) -> void:
	if sites.is_empty():
		return
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	quad.material = _material(3, night)
	var instances := MultiMesh.new()
	instances.mesh = quad
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.use_custom_data = true
	instances.instance_count = sites.size() * MIST_QUADS_PER_SITE
	var bounds := AABB(Vector3(sites[0].x, sites[0].y, sites[0].z), Vector3.ZERO)
	var state := 6151
	for index in range(instances.instance_count):
		var site := sites[index % sites.size()]
		var point := Vector3(site.x, site.y, site.z)
		bounds = bounds.expand(point)
		var seed := Color()
		for channel in range(4):
			state = (state * 1664525 + 1013904223) & 0xFFFFFFFF
			seed[channel] = float(state) / 4294967296.0
		instances.set_instance_transform(index, Transform3D(Basis.from_scale(Vector3.ONE * site.w), point))
		instances.set_instance_custom_data(index, seed)
	instances.custom_aabb = bounds.grow(110.0)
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
