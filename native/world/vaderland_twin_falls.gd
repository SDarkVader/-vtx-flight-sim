extends Node3D
## Twin Falls and its headwaters, clipped to the canonical terrain.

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

const HEADWATER_ROCK := preload("res://world/vaderland_cuts.gdshader")
const GNEISS := preload("res://world/surface_textures/gneiss.jpg")
const SURFACES := preload("res://world/vaderland_surfaces.gd")
const FEEDER_PARTICLES := 192
const STAGING_M := 20.0
const BANK_OFFSET_M := 28.0
const BANK_FINISH := 134 # Leave the final 100 m before the first cliff as runout.
# East, north and full width in metres. The two smaller gullies terminate on
# the central meltwater path. The last section is the original surveyed sill.
const HEADWATERS := [
	[
		[-5497, 7042, 0.6], [-5495, 7022, 4], [-5507, 6982, 7], [-5529, 6953, 10],
		[-5539, 6928, 11], [-5528, 6898, 8], [-5505, 6865, 12], [-5487, 6830, 10],
		[-5479, 6792, 13], [-5492, 6750, 17], [-5512, 6711, 13], [-5540, 6678, 19],
		[-5563, 6646, 15], [-5574, 6605, 13], [-5580, 6565, 19], [-5577, 6531, 23],
		[-5583, 6502, 18], [-5590, 6478, 24], [-5590, 6451, 38], [-5589, 6430, 43],
		[-5580, 6410, 46],
	],
	[
		[-5620, 6942, 0.6], [-5620, 6928, 3], [-5616, 6884, 10], [-5629, 6825, 7],
		[-5620, 6777, 11], [-5626, 6740, 10], [-5623, 6690, 9], [-5615, 6642, 14],
		[-5595, 6592, 10], [-5580, 6565, 12],
	],
	[
		[-5332, 6954, 0.6], [-5346, 6921, 3], [-5343, 6896, 6], [-5365, 6854, 8],
		[-5360, 6814, 6], [-5388, 6769, 8], [-5402, 6710, 10], [-5441, 6677, 7],
		[-5462, 6636, 11], [-5474, 6595, 8], [-5500, 6564, 8], [-5537, 6539, 12],
		[-5583, 6502, 11],
	],
]

var _materials: Array[ShaderMaterial] = []
var _terrain_wet_segments := PackedVector4Array()
var terrain_wet_segments: PackedVector4Array:
	get:
		return _terrain_wet_segments


static func _surveyed_head(stream: Dictionary) -> bool:
	var points: Array = stream.get("points", [])
	return stream.get("name") == "Twin Falls" and float(stream.get("width_m", 0.0)) == 46.0 \
		and not points.is_empty() and _point(points[0]) == Vector2(-5580, 6410)


static func _point(row: Array) -> Vector2:
	return Vector2(row[0], row[1])


static func headwater_paths(stream: Dictionary) -> Array[Dictionary]:
	var paths: Array[Dictionary] = []
	if _surveyed_head(stream):
		for source: Array in HEADWATERS:
			var points := []
			var widths := PackedFloat32Array()
			for station: Array in source:
				points.append([station[0], station[1]])
				widths.append(station[2])
			paths.append({"points": points, "widths_m": widths, "width_m": 12.0 if paths.is_empty() else 8.0})
	return paths


static func bank_route(stream: Dictionary) -> Dictionary:
	if not _surveyed_head(stream):
		return {}
	var river: Array = stream.points
	if river.size() <= BANK_FINISH + 1 or _point(river[BANK_FINISH]).distance_to(Vector2(-4847.41, 4469.46)) > 1.0:
		return {}
	# Right bank looking downstream. 28 m from the axis leaves 3 m of
	# dry shoulder between the 4 m trail and the 46 m channel.
	var start := Vector2(-5614, 6408)
	var points := [[start.x, start.y]]
	for index in range(1, BANK_FINISH + 1):
		var bank := _point(river[index]) - BANK_OFFSET_M * _across(_point(river[index - 1]), _point(river[index + 1]))
		if index == 1:
			var gate := start.move_toward(bank, STAGING_M)
			points.append([gate.x, gate.y])
		points.append([bank.x, bank.y])
	return {"name": "Twin Falls descent", "kind": "track", "width_m": 4.0, "points": points, "start_gate_m": STAGING_M}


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
			return _build_reach(route, width, terrain_height, draper, night, _surveyed_head(stream))
	return {}


func set_simulation_time(seconds: float) -> void:
	if is_finite(seconds):
		for material in _materials:
			material.set_shader_parameter("scenery_time", seconds)


func _build_reach(route: PackedVector3Array, width: float, height: Callable, draper: Callable,
		night: float, with_feeders: bool) -> Dictionary:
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
	var feeders := _headwaters(wet, route, banks[0], height, draper, night) if with_feeders else {}
	var channel := _material(0, night)
	channel.set_shader_parameter("headwater_join", with_feeders)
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
	return feeders.merged({
		"twin_falls_route_points": route.size(), "twin_falls_route_m": progress,
		"twin_falls_width_m": width, "twin_falls_wet_bed_triangles": wet.points.size() / 3,
		"twin_falls_curtains": spans.size(), "twin_falls_curtain_triangles": indices.size() / 3,
		"twin_falls_drops_m": drop_metres, "twin_falls_plunge_triangles": pools.points.size() / 3,
		"twin_falls_mist_sites": spans.size() + int(with_feeders),
		"twin_falls_mist_quads": spans.size() * PARTICLES_PER_FALL + (FEEDER_PARTICLES if with_feeders else 0),
		"twin_falls_batches": get_child_count(),
	})


# Clip each feeder against the same heightfield triangles as the main reach.
# UV.y is negative *surface* distance to the outlet, so drops on the nearly
# vertical cirque wall get the same texture scale as the valley floor.
func _headwaters(wet: Object, route: PackedVector3Array, outlet: PackedVector4Array,
		height: Callable, draper: Callable, night: float) -> Dictionary:
	var rocks: Object = draper.call(0.0)
	rocks.surface_offset = func(sample: Vector4, _y: float) -> float: return sample.z
	var rng := RandomNumberGenerator.new()
	rng.seed = 30815
	var drops := PackedFloat32Array()
	var stone_count := 0
	var start: int = wet.points.size()
	var trunk := PackedVector3Array()
	for branch in HEADWATERS.size():
		var path: Array = HEADWATERS[branch]
		var channel := PackedVector3Array()
		var chainage := PackedFloat64Array([0.0])
		for station: Array in path:
			var point := _point(station)
			channel.append(_scene(point, float(height.call(point))))
			if channel.size() > 1:
				chainage.append(chainage[-1] + channel[-2].distance_to(channel[-1]))
		drops.append(channel[0].y - channel[-1].y)
		var previous := PackedVector4Array()
		for i in path.size():
			var en := _point(path[i])
			var across := _across(_point(path[maxi(0, i - 1)]), _point(path[mini(path.size() - 1, i + 1)]))
			var reach := across * (0.5 * float(path[i][2]))
			var station := chainage[i] - chainage[-1]
			var row := PackedVector4Array([Vector4(en.x - reach.x, en.y - reach.y, -1.0, station),
				Vector4(en.x + reach.x, en.y + reach.y, 1.0, station)])
			if branch == 0 and i == path.size() - 1:
				row = outlet # Identical bank positions and UVs at the old endpoint.
			if i > 0:
				var first: int = wet.points.size()
				var slope_a := _grade(channel, i - 1)
				var slope_b := _grade(channel, i)
				wet._drape(PackedVector4Array([previous[0], row[0], previous[1]]), Color.WHITE)
				wet._drape(PackedVector4Array([row[0], row[1], previous[1]]), Color.WHITE)
				# Fade in from snow and fade the tributaries into the shared bed.
				for vertex in range(first, wet.points.size()):
					var along: float = wet.alignment[vertex].y
					var coverage := smoothstep(0.0, 26.0, along + chainage[-1])
					if branch != 0:
						coverage *= smoothstep(0.0, 16.0, -along)
					var fraction := (along - previous[0].w) / (station - previous[0].w)
					wet.colors[vertex] = Color(coverage, 1.0 if branch == 0 else 0.0, lerpf(slope_a, slope_b, fraction))
				stone_count += _outcrops(rocks, rng, path[i - 1], path[i])
			previous = row
		# The terrain shader accepts at most 24 local segments. Treat the
		# wider, exposed trunk. Tributary spray is confined to the wet sheet.
		if branch == 0:
			trunk = channel
			for i in range(2, path.size(), 2):
				var a := _point(path[i - 2])
				var b := _point(path[i])
				_terrain_wet_segments.append(Vector4(a.x, a.y, b.x, b.y))
	# Continue the stone apron below the cascade. Keep the largest
	# fragments inside the existing shoreline and clear of the trail.
	for i in range(1, mini(11, route.size())):
		var a := _survey(route[i - 1])
		var b := _survey(route[i])
		stone_count += _outcrops(rocks, rng, [a.x, a.y, 46.0], [b.x, b.y, 46.0])
	var rock := ShaderMaterial.new()
	rock.shader = HEADWATER_ROCK
	rock.set_shader_parameter("night_amount", night)
	rock.set_shader_parameter("rock", GNEISS)
	rock.set_shader_parameter("relief", SURFACES.TERRAIN_MAPS.relief)
	_attach("Twin Falls channel stone", rocks.make_mesh(rock))
	# Mist issues from the foot of the final steep pitch, where the flow
	# loses most of its downhill velocity as the basin opens.
	var foot := trunk.size() - 4
	var pitches: Array[Vector2i] = [Vector2i(foot - 1, foot)]
	_attach_mist(trunk, pitches, float(HEADWATERS[0][foot][2]), height, night, true)
	return {"twin_falls_feeder_drops_m": drops, "twin_falls_feeder_rocks": stone_count,
		"twin_falls_feeder_triangles": (wet.points.size() - start) / 3,
		"twin_falls_feeder_rock_triangles": rocks.points.size() / 3}


# Smooth the grade across the joins in the survey's 20 m facets.
static func _grade(channel: PackedVector3Array, index: int) -> float:
	var top := channel[maxi(0, index - 1)]
	var bottom := channel[mini(channel.size() - 1, index + 1)]
	return 1.0 - _survey(top).distance_to(_survey(bottom)) / top.distance_to(bottom)


# Embedded ribs and scattered loose stone, all low relief. Clip both the
# projecting and buried parts to the carrier facets, even at grid creases.
static func _outcrops(rocks: Object, rng: RandomNumberGenerator, a: Array, b: Array) -> int:
	var tangent := _point(a).direction_to(_point(b))
	var across := Vector2(-tangent.y, tangent.x)
	var count := 0
	for side: float in [-1.0, 1.0]:
		var station := rng.randf_range(0.10, 0.92)
		var half_width := 0.5 * lerpf(a[2], b[2], station)
		var radius := minf(half_width * 0.33, rng.randf_range(1.2, 3.8))
		var offset := half_width * side * rng.randf_range(0.68, 1.0)
		var ledge := _point(a).lerp(_point(b), station)
		for i in rng.randi_range(4, 8):
			var size := radius * rng.randf_range(0.34, 1.0)
			var reach := half_width - 1.2 * size
			var lateral := clampf(offset + radius * rng.randf_range(-1.1, 1.1), -reach, reach)
			var centre := ledge + across * lateral + tangent * radius * rng.randf_range(-0.7, 0.7)
			var crown := minf(0.58, size * rng.randf_range(0.18, 0.48))
			var tip := Vector4(centre.x, centre.y, crown, 0.0)
			var ring := PackedVector4Array()
			for corner in 6:
				var angle := (corner + rng.randf_range(-0.25, 0.25)) * TAU / 6.0
				var rim := centre + (across * sin(angle) + tangent * (0.67 * cos(angle))) * size * rng.randf_range(0.7, 1.2)
				ring.append(Vector4(rim.x, rim.y, -0.16, 0.0))
			var first: int = rocks.points.size()
			var colour := Color(0.126, 0.142, 0.158) * rng.randf_range(0.64, 1.12)
			for corner in 6:
				rocks._drape(PackedVector4Array([tip, ring[corner - 1], ring[corner]]), colour)
			for vertex in range(first, rocks.points.size()):
				rocks.alignment[vertex] = Vector2(0.42, -0.12)
			count += 1
	return count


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
		height: Callable, night: float, feeder := false) -> void:
	if spans.is_empty():
		return
	var count := FEEDER_PARTICLES if feeder else PARTICLES_PER_FALL
	var spray := roundi(0.79 * count) if feeder else SPRAY_START
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	var material := _material(3, night)
	material.set_shader_parameter("particles_per_fall", count)
	material.set_shader_parameter("spray_start", spray)
	quad.material = material
	var instances := MultiMesh.new()
	instances.mesh = quad
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.use_custom_data = true
	instances.instance_count = spans.size() * count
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
		for particle in range(count):
			var seed := Color()
			for channel in range(4):
				state = (state * 1664525 + 1013904223) & 0xFFFFFFFF
				seed[channel] = float(state) / 4294967296.0
			var across := (seed.r - 0.5) * width * (0.34 if particle >= spray else 0.44)
			var run := seed.g * 17.0 - 6.0 if feeder else seed.g * 2.5
			var point := en + tangent * run + lateral * across
			var elevation := float(height.call(point))
			if not feeder:
				elevation = clampf(elevation, foot.y, foot.y + 2.2)
			var origin := _scene(point, elevation + 0.30)
			var index := emitter * count + particle
			bounds = bounds.expand(origin)
			instances.set_instance_transform(index, Transform3D(basis, origin))
			instances.set_instance_custom_data(index, seed)
	# The shader adds downstream drift, ballistic lift and the camera-facing profile.
	var padding := Vector3(40.0, 14.0, 40.0)
	instances.custom_aabb = AABB(bounds.position - padding, bounds.size + padding * 2.0)
	var mist := MultiMeshInstance3D.new()
	mist.name = "Twin Falls headwater mist" if feeder else "Twin Falls mist"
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
