extends RefCounted
## Port of the occupied façade groups in Vaderland's market.js, city-facades.js
## and district.js. The pinned world supplies the same collision survey to both renderers.

const SignAtlas = preload("res://world/facade_textures/meridian_sign_atlas.gd")
const SIGN_TEXTURE = preload("res://world/facade_textures/meridian_signs.png")

const MARKET_STYLES := {
	"shopfront": 0, "apartments": 1, "workrooms": 2, "masonry": 3, "galleryhouse": 4,
	"officeglass16": 5, "roof16": 6, "awning16": 7, "citybark16": 8, "canopy16": 9,
	"fixture16": 10,
}
const DISTRICT_STYLES := {
	"twist": [11, "3e606e"], "sail": [11, "6b7782"], "flute": [11, "647b77"],
	"lantern": [11, "4c5d77"], "exchange": [11, "3b505c"], "wingglass": [13, "426270"],
	"parallaxGlass": [12, "405564"], "store": [13, "956d4f"],
	"parallaxBronze": [14, "aa754b"], "city17brass": [14, "aa754b"],
	"bronze": [14, "ab7741"], "brightbronze": [14, "e2b274"], "darkbronze": [14, "47392f"],
	"crestgold": [14, "ffbb61"], "courtBronze": [14, "9f6337"], "gardenBronze": [14, "a8794a"],
	"parallaxAlloy": [15, "8b9aa2"], "city17titanium": [15, "8b9aa2"],
	"crestsilver": [15, "c8d2db"], "blacksteel": [15, "8091a4"],
	"city17soffit": [16, "3e4a58"], "courtShell": [16, "263749"], "gardenSteel": [16, "32404c"],
	"courtAmber": [17, "ffbf6e"], "gardenWarm": [17, "ffc565"], "lamplens": [17, "ffe4a4"],
	"beacon": [17, "f2ba70"], "courtTeal": [18, "76e5f6"], "city17signal": [18, "7ceee8"],
	"gardenPearl": [18, "c6ecfc"], "sandstone": [19, "a99a88"], "basalt": [19, "85888d"],
	"courtStone": [19, "5a6065"], "gardenStone": [19, "928371"], "planterstone": [19, "a39d92"],
	"courtBark": [8, "644529"], "gardenBark": [8, "795635"], "gardenWood": [8, "866048"],
	"gardenGlass": [20, "4d798a"], "officeglass": [20, "6c8c90"], "hallglass": [20, "385e75"],
	"cabglass": [20, "7197a3"], "barrelglass": [20, "526d84"], "city17atrium": [21, "41515a"],
	"gold": [22, "ffc566"],
}


class Batch:
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var uv := PackedVector2Array()
	var colors := PackedColorArray()
	var attributes := PackedFloat32Array()
	var envelopes := PackedFloat32Array()

	func vertex(point: Vector3, normal: Vector3, wall: Vector2, tint: Color, data: Vector4, envelope: Vector4) -> void:
		positions.append(point)
		normals.append(normal)
		uv.append(wall)
		colors.append(tint)
		attributes.append(data.x)
		attributes.append(data.y)
		attributes.append(data.z)
		attributes.append(data.w)
		envelopes.append(envelope.x)
		envelopes.append(envelope.y)
		envelopes.append(envelope.z)
		envelopes.append(envelope.w)

	func finish() -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = positions
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_CUSTOM0] = attributes
		arrays[Mesh.ARRAY_CUSTOM1] = envelopes
		var mesh := ArrayMesh.new()
		var flags := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		flags |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
		return mesh


static func build(world: Dictionary, tile_metres: float, terrain_height := Callable(), excluded := {}) -> Dictionary:
	var survey: Dictionary = world.get("vaderland", {})
	var quarter: Dictionary = survey.get("quarter", {})
	var city_lights: bool = not survey.get("city_lights", {}).is_empty()
	var obstacles: Array = world.get("obstacles", [])
	var meshes: Array[ArrayMesh] = []
	var result := {"meshes": meshes, "ids": {}, "stats": {}, "signs": null}
	if quarter.is_empty() or tile_metres <= 0.0:
		return result

	var retained := {}
	for id: String in quarter.get("retained", []):
		retained[id] = true
	var parcel_names := {}
	var parcels := {}
	if city_lights:
		var parcel_pattern := RegEx.create_from_string("^(market-block-\\d+|ward-\\d+-\\d+-\\d+|courtyard-\\d+-\\d+-\\d+)(?:-|$)")
		var crown_pattern := RegEx.create_from_string("-(?:body|crown)$")
		for obstacle: Dictionary in obstacles:
			var id: String = obstacle["id"]
			var match_result := parcel_pattern.search(id)
			var parcel_id := ""
			if match_result != null:
				parcel_id = match_result.get_string(1)
			elif id.begins_with("courtyard-"):
				parcel_id = crown_pattern.sub(id, "")
			if parcel_id.is_empty():
				continue
			parcel_names[id] = parcel_id
			if not parcels.has(parcel_id):
				parcels[parcel_id] = Vector3(_parcel_seed(parcel_id), INF, -INF)
			var parcel: Vector3 = parcels[parcel_id]
			var centre_height: float = obstacle["center"][2]
			var half_height: float = obstacle["half"][2]
			parcel.y = minf(parcel.y, float(obstacle.get("datum_m", centre_height - half_height)))
			parcel.z = maxf(parcel.z, centre_height + half_height)
			parcels[parcel_id] = parcel

	var batches := {}
	var authored_extents := {}
	for obstacle: Dictionary in obstacles:
		var id: String = obstacle["id"]
		var stack := _tower_stack(id)
		if stack.is_empty() or excluded.has(id):
			continue
		var height: float = obstacle["center"][2]
		var half_height: float = obstacle["half"][2]
		var span: Vector2 = authored_extents.get(stack, Vector2(INF, -INF))
		authored_extents[stack] = Vector2(minf(span.x, height - half_height), maxf(span.y, height + half_height))
	var ids: Dictionary = result["ids"]
	var kinds := {}
	var geometry_groups := {"avenue": 0, "market": 0, "authored": 0}
	for obstacle: Dictionary in obstacles:
		var id: String = obstacle["id"]
		if excluded.has(id) or obstacle.has("motion") or obstacle.has("source_visual"):
			continue
		var parcel_id: String = parcel_names.get(id, "")
		var market := bool(obstacle.get("city", false)) or retained.has(id)
		var avenue := not parcel_id.is_empty()
		var skin: String = obstacle.get("skin", "")
		var authored := not avenue and not market
		if authored and (not DISTRICT_STYLES.has(skin) or obstacle.get("kind") != "mesh"):
			continue

		var centre_world: Array = obstacle["center"]
		var half: Array = obstacle["half"]
		var centre := _to_scene(centre_world)
		var seed := _parcel_seed(id)
		var datum := float(obstacle.get("datum_m", float(centre_world[2]) - float(half[2])))
		var roof := float(centre_world[2]) + float(half[2])
		var tint := Color.from_string(obstacle.get("color", ""), Color("68767b")).srgb_to_linear()
		var kind: int
		var tile_width: float
		var group: String
		if authored:
			var finish: Array = DISTRICT_STYLES[skin]
			kind = finish[0]
			tint = Color(finish[1]).srgb_to_linear()
			tile_width = tile_metres
			group = "authored"
		else:
			if avenue:
				var parcel: Vector3 = parcels[parcel_id]
				seed = parcel.x
				datum = parcel.y
				roof = parcel.z
			else:
				seed = fposmod(absf(sin(centre_world[0] * 0.741 + centre_world[1] * 0.274) * 937.333), 1.0)
				if not obstacle.has("datum_m") and terrain_height.is_valid():
					datum = terrain_height.call(Vector2(centre.x, -centre.z))
			var is_podium := float(half[2]) < 12.0 and (not avenue or absf(centre.y - float(half[2]) - datum) < 1.0)
			kind = MARKET_STYLES.get(skin, 0 if is_podium else 5)
			tile_width = 230.0 if market else 920.0
			group = "avenue" if avenue else "market"

		var tile := Vector3i(floori(centre.x / tile_width), floori(-centre.z / tile_width), int(tile_width))
		if not batches.has(tile):
			batches[tile] = Batch.new()
		var batch: Batch = batches[tile]
		var before := batch.positions.size()
		var tenant := float(obstacle.get("tenancy", floorf(seed * 4.0)))
		var shader_style := kind + 32 if group == "market" else kind
		var style := Vector4(shader_style, tenant, seed, roof - datum)
		var stack := _tower_stack(id) if authored else ""
		var span: Vector2 = authored_extents.get(stack,
			Vector2(float(centre_world[2]) - float(half[2]), float(centre_world[2]) + float(half[2])))
		var envelope := Vector4(span.x, span.y, 2.0 * maxf(half[0], half[1]),
			_parcel_seed(stack) if not stack.is_empty() else seed)
		_append_shell(batch, obstacle, centre, datum, tint, style, envelope, avenue, authored)
		if batch.positions.size() > before:
			ids[id] = true
			kinds[kind] = int(kinds.get(kind, 0)) + 1
			geometry_groups[group] += 1

	var triangles := 0
	for tile: Vector3i in batches:
		var batch: Batch = batches[tile]
		if batch.positions.is_empty():
			continue
		var mesh := batch.finish()
		mesh.resource_name = "Meridian facade %sm %s,%s" % [tile.z, tile.x, tile.y]
		meshes.append(mesh)
		triangles += floori(batch.positions.size() / 3.0)
	var signs := _build_signs(quarter, survey.get("parallax_court", {}))
	result["signs"] = signs[0]
	result["stats"] = {"structures": ids.size(), "batches": meshes.size(), "triangles": triangles,
		"groups": geometry_groups, "styles": kinds, "signs": signs[1]}
	return result


static func _parcel_seed(id: String) -> float:
	var value := 2166136261
	for index in range(id.length()):
		value = ((value ^ id.unicode_at(index)) * 16777619) & 0xffffffff
	return float(value) / 4294967296.0


static func _tower_stack(id: String) -> String:
	if id.begins_with("meridian-"):
		var floor_marker := id.rfind("-floor-")
		if floor_marker > 0 and id.substr(floor_marker + 7).is_valid_int():
			return id.left(floor_marker)
	if id.begins_with("parallax-wing-") and id.get_slice_count("-") >= 4:
		return id.left(id.rfind("-"))
	return ""


static func _to_scene(point: Array) -> Vector3:
	return Vector3(point[0], point[2], -point[1])


static func _append_shell(
	batch: Batch, obstacle: Dictionary, centre: Vector3, datum: float,
	tint: Color, style: Vector4, envelope: Vector4, avenue: bool, authored: bool
) -> void:
	var shell_kind: String = obstacle.get("kind", "")
	var vertices: Array = obstacle.get("vertices", [])
	var faces: Array = obstacle.get("faces", [])
	var half: Array = obstacle["half"]
	if shell_kind == "box" or shell_kind == "cylinder":
		var shell := _prism(half, shell_kind == "box")
		vertices = shell[0]
		faces = shell[1]
	if vertices.is_empty() or faces.is_empty():
		return

	var corners := PackedVector3Array()
	for point: Array in vertices:
		corners.append(_to_scene(point))
	var wall: PackedFloat32Array
	var perimeter := TAU
	var use_round_uv := not authored and (shell_kind == "mesh" or shell_kind == "cylinder")
	if avenue:
		var projected := _wall_perimeter(vertices)
		perimeter = projected[0]
		wall = projected[1]
		envelope.z = perimeter
	elif use_round_uv:
		for point: Array in vertices:
			wall.append(atan2(float(point[1]) / maxf(0.001, half[1]), float(point[0]) / maxf(0.001, half[0])))

	var smooth := str(obstacle.get("skin")) == "parallaxGlass"
	var normals := PackedVector3Array()
	var average := PackedVector3Array()
	if smooth:
		average.resize(vertices.size())
		for face: Array in faces:
			var normal := _face_normal(corners, face)
			normals.append(normal)
			for index: int in face:
				average[index] += normal

	for face_number in range(faces.size()):
		var face: Array = faces[face_number]
		var normal := normals[face_number] if smooth else _face_normal(corners, face)
		if normal.is_zero_approx():
			continue
		var x := int(face[0])
		var y := int(face[1])
		var z := int(face[2])
		var split_seam := false
		if not wall.is_empty():
			split_seam = maxf(wall[x], maxf(wall[y], wall[z])) - minf(wall[x], minf(wall[y], wall[z])) > perimeter * 0.5
		# Godot uses clockwise front faces. The sampled normal still points outwards.
		for index: int in [x, z, y]:
			var point: Vector3 = corners[index] + centre
			var along := corners[index].x
			var height := point.y - datum
			if authored:
				along = -point.z if absf(normal.x) > absf(normal.z) else point.x
				if style.x == 12.0:
					along = -point.z * 0.76 + point.x * 0.65
				height = point.y
			elif absf(normal.y) < 0.99875:
				if avenue:
					along = wall[index]
					if split_seam and along < perimeter * 0.5:
						along += perimeter
				elif use_round_uv:
					var phase := wall[index]
					if split_seam and phase < 0.0:
						phase += TAU
					along = phase * (float(half[0]) + float(half[1])) * 0.5
				elif absf(normal.x) > absf(normal.z):
					along = -corners[index].z
			var shaded_normal := average[index].normalized() if smooth and absf(normal.y) < 0.92 else normal
			batch.vertex(point, shaded_normal, Vector2(along, height), tint, style, envelope)


static func _face_normal(corners: PackedVector3Array, face: Array) -> Vector3:
	var a := corners[int(face[0])]
	return (corners[int(face[1])] - a).cross(corners[int(face[2])] - a).normalized()


static func _prism(half: Array, box: bool) -> Array:
	var a: float = half[0]
	var b: float = half[1]
	var c: float = half[2]
	var vertices := []
	var faces := []
	var count := 4 if box else 32
	var rectangle := [[-a, -b], [a, -b], [a, b], [-a, b]]
	for h: float in [-c, c]:
		for i in range(count):
			if box:
				vertices.append([rectangle[i][0], rectangle[i][1], h])
			else:
				var angle := TAU * i / count
				vertices.append([a * cos(angle), a * sin(angle), h])
	for i in range(count):
		var j := (i + 1) % count
		faces.append([i, j, count + j])
		faces.append([i, count + j, count + i])
		if i > 0 and i < count - 1:
			faces.append([0, i + 1, i])
			faces.append([count, count + i, count + i + 1])
	return [vertices, faces]


static func _wall_perimeter(vertices: Array) -> Array:
	var points: Array[Vector2] = []
	for v: Array in vertices:
		points.append(Vector2(v[0], v[1]))
	points.sort_custom(func(a: Vector2, b: Vector2) -> bool:
		return a.x < b.x or (a.x == b.x and a.y < b.y))
	var unique: Array[Vector2] = []
	for point in points:
		if unique.is_empty() or point != unique.back():
			unique.append(point)
	var ring := _hull_chain(unique)
	unique.reverse()
	ring.append_array(_hull_chain(unique))
	var edges: Array[Vector2] = []
	var offsets := PackedFloat32Array()
	var length := 0.0
	for index in range(ring.size()):
		var edge := ring[(index + 1) % ring.size()] - ring[index]
		edges.append(edge)
		offsets.append(length)
		length += edge.length()
	var along := PackedFloat32Array()
	along.resize(vertices.size())
	for index in range(vertices.size()):
		var vertex: Array = vertices[index]
		var ray := Vector2(vertex[0], vertex[1])
		for k in range(edges.size()):
			var determinant := ray.cross(edges[k])
			if determinant <= 0.0000000001:
				continue
			var fraction := ring[k].cross(ray) / determinant
			if fraction >= -0.000001 and fraction <= 1.000001:
				along[index] = offsets[k] + clampf(fraction, 0.0, 1.0) * edges[k].length()
				break
	return [length, along]


static func _hull_chain(points: Array[Vector2]) -> Array[Vector2]:
	var chain: Array[Vector2] = []
	for point in points:
		while chain.size() >= 2:
			var a := chain[-2]
			var b := chain[-1]
			if (b - a).cross(point - a) > 0.00000001:
				break
			chain.pop_back()
		chain.append(point)
	if not chain.is_empty():
		chain.pop_back()
	return chain

static func _build_signs(quarter: Dictionary, court: Dictionary) -> Array:
	var positions := PackedVector3Array()
	var uv := PackedVector2Array()
	for sign: Dictionary in quarter.get("signs", []):
		var xy: Array = sign["xy"]
		var front: Array = sign["front"]
		var position := Vector3(float(xy[0]) + float(front[0]) * 0.055, float(sign["height_m"]),
			-(float(xy[1]) + float(front[1]) * 0.055))
		var axis := Vector3(-float(front[1]), 0.0, -float(front[0]))
		_append_sign(positions, uv, position, axis, Vector2(float(sign["width_m"]), 1.18), sign["name"])
	if court.has_all(["door", "front", "axis", "datum"]):
		var door: Array = court["door"]
		var front: Array = court["front"]
		var axis: Array = court["axis"]
		var position := Vector3(float(door[0]) + float(front[0]) * 0.19, float(court["datum"]) + 6.41,
			-(float(door[1]) + float(front[1]) * 0.19))
		_append_sign(positions, uv, position, Vector3(-float(axis[0]), 0.0, float(axis[1])),
			Vector2(10.8, 1.32), "PARALLAX EXCHANGE")
	if positions.is_empty():
		return [null, 0]
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_TEX_UV] = uv
	var mesh := ArrayMesh.new()
	mesh.resource_name = "Meridian surveyed storefront signs"
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material := StandardMaterial3D.new()
	material.albedo_texture = SIGN_TEXTURE
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mesh.surface_set_material(0, material)
	return [mesh, floori(positions.size() / 6.0)]


static func _append_sign(
	positions: PackedVector3Array, uv: PackedVector2Array, position: Vector3,
	axis: Vector3, size: Vector2, text: String
) -> void:
	var row := SignAtlas.NAMES.find(text)
	if row < 0:
		return
	var rows := float(SignAtlas.NAMES.size())
	for corner: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)]:
		positions.append(position + axis * (corner.x - 0.5) * size.x + Vector3.UP * (0.5 - corner.y) * size.y)
		# Half-texel padding keeps neighbouring rows out of the sign at the atlas edge.
		uv.append(Vector2(lerpf(0.5 / 1024.0, 1.0 - 0.5 / 1024.0, corner.x),
			(row + lerpf(0.5 / 128.0, 1.0 - 0.5 / 128.0, corner.y)) / rows))
