extends Node3D
## V33 Lantern Race and Lantern Sound visual markers from the original survey.

const LAMP_SHADER := preload("res://world/vaderland_lantern_light.gdshader")
const POOL_SHADER := preload("res://world/vaderland_lantern_pool.gdshader")
const OVERLOOK_SHADER := preload("res://world/vaderland_lantern_overlook.gdshader")
const AMBER := Color("#ffb35c")

var owned_ids: Dictionary = {}
var stats: Dictionary = {}
var _night_materials: Array[ShaderMaterial] = []


func build(world: Dictionary, terrain_height: Callable, night_amount := 0.65) -> bool:
	var race: Dictionary = world.get("vaderland", {}).get("lantern_race", {})
	var harbour: Dictionary = world.get("harbour", {})
	if not stats.is_empty() or race.is_empty() or harbour.is_empty():
		return false
	name = "Lantern Race survey markers"
	var dark_metal := _hardware(Color("#17181b"), 0.45, 0.7)
	var lamps := ShaderMaterial.new()
	lamps.shader = LAMP_SHADER
	var lanterns: Array = race.get("lanterns", [])
	_build_bank_lanterns(lanterns, dark_metal, lamps)
	if terrain_height.is_valid():
		_build_light_pools(lanterns, terrain_height)
	var level: float = harbour.get("waterLevelM", 0.0)
	_build_ramp_lights(world.get("obstacles", []), level, lamps)
	_build_navigation_piles(harbour, world.get("obstacles", []), level, lamps)
	var beacon: Array = race.get("beacon", [])
	if beacon.size() == 3:
		_build_beacon(_scene_point(beacon), dark_metal, lamps)
	var overlook: Dictionary = race.get("overlook", {})
	if not overlook.is_empty():
		_build_overlook(overlook)
	stats["bank_lanterns"] = lanterns.size()
	stats["gate_piles"] = owned_ids.size()
	set_night_amount(night_amount)
	return true


func set_night_amount(amount: float) -> void:
	for material in _night_materials:
		material.set_shader_parameter("night_amount", clampf(amount, 0.0, 1.0))


func _build_bank_lanterns(lanterns: Array, hardware: Material, lamp: Material) -> void:
	var positions := PackedVector3Array()
	for point: Array in lanterns:
		positions.append(_scene_point(point))
	_place_unit("Bank lantern posts", _cylinder(0.06, 0.08, 1.6, 6), hardware, positions, 0.8)
	_place_unit("Bank lantern plates", _cylinder(0.15, 0.15, 0.035, 6), hardware, positions, 1.62)
	_place_unit("Bank lantern coloured glass", _cylinder(0.115, 0.135, 0.30, 6), lamp, positions, 1.79, AMBER, 1.7)
	_place_unit("Bank lantern caps", _cylinder(0.0, 0.19, 0.16, 6), hardware, positions, 2.02)


func _build_ramp_lights(obstacles: Array, level: float, lamp: Material) -> void:
	var buoys := PackedVector3Array()
	var lips := PackedVector3Array()
	for obstacle: Dictionary in obstacles:
		if not str(obstacle.get("id", "")).begins_with("lr-") or obstacle.get("role") != "ramp":
			continue
		var ramp: Dictionary = obstacle.get("ramp", {})
		if not ramp.get("floating", false):
			continue
		var heading: float = ramp["heading"]
		var length_m: float = ramp["length_m"]
		var width_m: float = ramp["width_m"]
		var centre := _scene_point(obstacle["center"])
		var along := Vector3(cos(heading), 0.0, -sin(heading))
		var across := Vector3(-sin(heading), 0.0, -cos(heading))
		for side: float in [-1.0, 1.0]:
			var buoy := centre + along * (-length_m * 0.5 - 3.5) + across * side * (width_m * 0.5 + 2.2)
			buoy.y = level + 0.12
			buoys.append(buoy)
		for index in range(7):
			var light := centre + along * (length_m * 0.5) + across * ((float(index) / 6.0 - 0.5) * width_m * 0.92)
			light.y = level + float(ramp["height_m"]) + 0.08
			lips.append(light)
	_place_unit("Floating ramp anchor buoys", _sphere(0.38, 12, 8), _hardware(Color("#c8662a"), 0.5, 0.1), buoys, 0.0)
	_place_unit("Floating ramp lip lamps", _sphere(0.09, 8, 6), lamp, lips, 0.0, AMBER, 2.2)
	stats["ramp_buoys"] = buoys.size()
	stats["ramp_lamps"] = lips.size()


func _build_navigation_piles(harbour: Dictionary, obstacles: Array, level: float, lamp: Material) -> void:
	var keys := {}
	var starts := {}
	var races: Array = harbour.get("races", []).duplicate()
	var legacy: Dictionary = harbour.get("timeTrial", {})
	if not legacy.is_empty():
		races.append(legacy)
	for course: Dictionary in races:
		var gates: Array = course.get("gates", [])
		for index in range(gates.size()):
			for id: String in gates[index].get("marks", []):
				keys[id] = true
				if index == 0:
					starts[id] = true
	if keys.is_empty():
		return
	var piles := []
	var bands := []
	var inners := []
	var crowns := []
	var colors := PackedColorArray()
	var crown_colors := PackedColorArray()
	for obstacle: Dictionary in obstacles:
		var id: String = obstacle.get("id", "")
		if obstacle.get("role") != "race-mark" or not keys.has(id):
			continue
		var centre := _scene_point(obstacle["center"])
		var half: Array = obstacle["half"]
		var radius: float = half[0]
		var half_height: float = half[2]
		var top := centre.y + half_height
		piles.append(_placement(centre, radius, 2.0 * half_height))
		for band_height: float in [level + 0.72, level + 1.87]:
			bands.append(_placement(Vector3(centre.x, band_height + 0.085, centre.z), radius + 0.005, 0.17))
		inners.append(_placement(Vector3(centre.x, top - 0.45, centre.z), radius + 0.008, 0.38))
		crowns.append(_placement(Vector3(centre.x, top - 0.08, centre.z), radius - 0.03, 0.16))
		var accent := Color.from_string(obstacle.get("color", ""), AMBER)
		colors.append(_light_color(accent, 2.6 if starts.has(id) else 1.15))
		crown_colors.append(_light_color(accent, 4.0 if starts.has(id) else 1.66))
		owned_ids[id] = true
	var cylinder := _cylinder(1.0, 1.0, 1.0, 18)
	_add_instances("Lantern course marker piles", cylinder, _hardware(Color("#263940"), 0.48, 0.48), piles)
	_add_instances("Lantern course marker bands", cylinder, _hardware(Color("#e9e0b8"), 0.52, 0.25), bands)
	_add_instances("Lantern course navigation lights", cylinder, lamp, inners, colors)
	_add_instances("Lantern course gate lights", cylinder, lamp, crowns, crown_colors)


func _build_beacon(position: Vector3, hardware: Material, lamp: Material) -> void:
	var centres := PackedVector3Array([position])
	_place_unit("Lantern Rock beacon housing", _cylinder(0.55, 0.7, 1.1, 8), hardware, centres, -0.4)
	_place_unit("Lantern Rock beacon", _sphere(0.42, 16, 12), lamp, centres, 0.35, AMBER, 3.0)
	stats["beacon"] = true


func _build_light_pools(lanterns: Array, terrain_height: Callable) -> void:
	var vertices := PackedVector3Array()
	var uv := PackedVector2Array()
	for point: Array in lanterns:
		var centre := Vector2(point[0], point[1])
		var inner := PackedVector2Array()
		var outer := PackedVector2Array()
		for index in range(10):
			var radius := Vector2.from_angle(float(index) * TAU / 10.0)
			inner.append(radius * 0.5)
			outer.append(radius)
		for index in range(10):
			var after := (index + 1) % 10
			for offset: Vector2 in [Vector2.ZERO, inner[after], inner[index], inner[index],
					inner[after], outer[after], inner[index], outer[after], outer[index]]:
				var xy := centre + offset * 7.0
				vertices.append(Vector3(xy.x, float(terrain_height.call(xy)) + 0.08, -xy.y))
				uv.append(offset)
	if vertices.is_empty():
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uv
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material := ShaderMaterial.new()
	material.shader = POOL_SHADER
	_night_materials.append(material)
	var pools := MeshInstance3D.new()
	pools.mesh = mesh
	pools.name = "Lantern bank light pools"
	pools.material_override = material
	pools.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(pools)


func _build_overlook(overlook: Dictionary) -> void:
	var half: Array = overlook["half"]
	var plane := PlaneMesh.new()
	plane.size = Vector2(float(half[0]) * 2.0 + 0.2, float(half[1]) * 2.0 + 0.2)
	var material := ShaderMaterial.new()
	material.shader = OVERLOOK_SHADER
	_night_materials.append(material)
	var ring := MeshInstance3D.new()
	ring.name = "Overlook landing ring and V"
	ring.mesh = plane
	ring.material_override = material
	ring.position = _scene_point(overlook["center"]) + Vector3.UP * 0.03
	ring.rotation.y = float(overlook["heading"])
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ring)
	stats["overlook"] = true


func _place_unit(label: String, mesh: Mesh, material: Material, positions: PackedVector3Array,
		height: float, color := Color.WHITE, intensity := 0.0) -> void:
	var transforms := []
	var colors := PackedColorArray()
	var tint := _light_color(color, intensity)
	for position in positions:
		transforms.append(Transform3D(Basis.IDENTITY, position + Vector3.UP * height))
		if intensity > 0.0:
			colors.append(tint)
	_add_instances(label, mesh, material, transforms, colors)


func _add_instances(label: String, mesh: Mesh, material: Material,
		transforms: Array, colors := PackedColorArray()) -> void:
	if transforms.is_empty():
		return
	var multi := MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.use_colors = not colors.is_empty()
	multi.mesh = mesh
	multi.instance_count = transforms.size()
	for index in range(transforms.size()):
		multi.set_instance_transform(index, transforms[index])
		if multi.use_colors:
			multi.set_instance_color(index, colors[index])
	var draw := MultiMeshInstance3D.new()
	draw.name = label
	draw.multimesh = multi
	draw.material_override = material
	draw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(draw)


static func _placement(centre: Vector3, radius: float, height: float) -> Transform3D:
	return Transform3D(Basis.from_scale(Vector3(radius, height, radius)), centre)


static func _scene_point(point: Array) -> Vector3:
	return Vector3(point[0], point[2], -point[1])


static func _light_color(color: Color, intensity: float) -> Color:
	var result := color.srgb_to_linear()
	result.a = intensity / 4.0
	return result


static func _cylinder(top: float, bottom: float, height: float, sides: int) -> CylinderMesh:
	var mesh := CylinderMesh.new()
	mesh.top_radius = top
	mesh.bottom_radius = bottom
	mesh.height = height
	mesh.radial_segments = sides
	mesh.rings = 0
	return mesh


static func _sphere(radius: float, sides: int, rings: int) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = sides
	mesh.rings = rings
	return mesh


static func _hardware(color: Color, roughness: float, metallic: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	material.metallic = metallic
	return material
