extends Node3D
## Road V33 photographic Arrivals stands and surveyed forests.

const AIRPORT_SHADER := preload("res://world/vaderland_airfield_foliage.gdshader")
const FOLIAGE := [preload("res://world/planting_assets/meridian-spruce.webp"),
	preload("res://world/planting_assets/meridian-linden.webp"),
	preload("res://world/planting_assets/meridian-pine.webp")]
const CONTACT := preload("res://world/planting_assets/terminal-light.png")
const FALLS_TILE_M := 512.0

var owned_ids: Dictionary = {}
var stats: Dictionary = {}
var _seed := 7
var _fir_crown: ArrayMesh


func build(world: Dictionary, night_amount := 0.65) -> bool:
	var survey: Dictionary = world.get("vaderland", {})
	if not stats.is_empty() or survey.get("arrivals", {}).is_empty():
		return false
	name = "Arrivals and surveyed forest planting"
	var airport := {}
	var race := {}
	var falls := {}
	var airport_count := 0
	var race_count := 0
	var falls_count := 0
	for obstacle: Dictionary in world.get("obstacles", []):
		if obstacle.get("kind") != "cylinder" or obstacle.get("role", "") not in ["", "conifer"]:
			continue
		var id: String = obstacle["id"]
		var p: Array = obstacle["center"]
		var half: Array = obstacle["half"]
		var centre := Vector3(p[0], p[2], -p[1])
		var size := Vector2(float(obstacle.get("crown_radius_m", half[0])), float(half[2]))
		if absf(p[0]) < 940.0 and absf(p[1] + 220.0) < 780.0 and not id.begins_with("plaza-linden-"):
			var species := int(obstacle.get("species", absi(floori(p[0] * 0.7 + p[1] * 3.4 + 0.5)) % 3))
			var key := Vector3i(floori(centre.x / 440.0), floori(centre.z / 440.0), species)
			if not airport.has(key):
				airport[key] = []
			airport[key].append(Transform3D(Basis.from_scale(Vector3(size.x * 2.15, size.y * 2.0, 1.0)), centre))
			airport_count += 1
		elif id.begins_with("lr-fir-"):
			var key := Vector2i(floori(centre.x / 180.0), floori(centre.z / 180.0))
			if not race.has(key):
				race[key] = []
			var tint := Color.from_string(obstacle.get("color", ""), Color("#354b42")).srgb_to_linear()
			race[key].append([centre, size, float(half[0]), tint])
			race_count += 1
		elif id.begins_with("falls-fir-"):
			var key := Vector2i(floori(centre.x / FALLS_TILE_M), floori(centre.z / FALLS_TILE_M))
			if not falls.has(key):
				falls[key] = []
			var tint := Color.from_string(obstacle.get("color", ""), Color("#354b42")).srgb_to_linear()
			falls[key].append([centre, size, float(half[0]), tint])
			falls_count += 1
		else:
			continue
		owned_ids[id] = true

	var materials: Array[ShaderMaterial] = []
	for index in range(FOLIAGE.size()):
		var material := ShaderMaterial.new()
		material.shader = AIRPORT_SHADER
		material.set_shader_parameter("foliage", FOLIAGE[index])
		material.set_shader_parameter("forecourt_shade", CONTACT)
		material.set_shader_parameter("night_amount", night_amount)
		material.set_shader_parameter("pivot", [0.5282, 0.5425, 0.4297][index])
		materials.append(material)
	var card := QuadMesh.new()
	for key: Vector3i in airport:
		var bounds := AABB(Vector3(key.x * 440.0 - 35.0, -100.0, key.y * 440.0 - 35.0), Vector3(510.0, 400.0, 510.0))
		_instances("Photographed Arrivals stand", card, materials[key.z], airport[key], PackedColorArray(), bounds)
	_add_surveyed_firs(race, "Lantern Race")
	_add_surveyed_firs(falls, "Twin Falls", true)
	stats = {"airport_trees": airport_count, "race_trees": race_count, "falls_trees": falls_count,
		"airport_batches": airport.size(), "race_batches": race.size() * 2, "falls_batches": falls.size() * 2}
	return true


func build_cirque_bench(obstacles: Array, centreline: Array) -> int:
	name = "Surveyed Cirque dry bench trees"
	var east := float(centreline[0][0])
	var start := float(centreline[0][1])
	var finish := float(centreline[1][1])
	var grove := {}
	for obstacle: Dictionary in obstacles:
		if obstacle.get("kind") != "cylinder" or obstacle.get("role", "") != "conifer":
			continue
		var p: Array = obstacle.center
		if absf(float(p[0]) - east) > 130.0 or float(p[1]) < start - 130.0 or float(p[1]) > finish + 130.0:
			continue
		var id: String = obstacle.id
		owned_ids[id] = true
		# The shared Twin Falls grove renders these surveyed trees for both world variants.
		if id.begins_with("falls-fir-"):
			continue
		var half: Array = obstacle.half
		var centre := Vector3(p[0], p[2], -p[1])
		var key := Vector2i(floori(centre.x / 180.0), floori(centre.z / 180.0))
		var size := Vector2(float(obstacle.get("crown_radius_m", half[0])), float(half[2]))
		var tint := Color.from_string(obstacle.get("color", ""), Color("#354b42")).srgb_to_linear()
		if not grove.has(key):
			grove[key] = []
		grove[key].append([centre, size, float(half[0]), tint])
	_add_surveyed_firs(grove, "Cirque dry bench")
	return owned_ids.size()


func _add_surveyed_firs(groups: Dictionary, label: String, fit_crown_radius := false) -> void:
	if groups.is_empty():
		return
	if _fir_crown == null:
		_fir_crown = _crown_mesh()
	var crown_scale := 1.0 / _mesh_radius(_fir_crown) if fit_crown_radius else 2.0
	var crown_material := StandardMaterial3D.new()
	crown_material.roughness = 1.0
	crown_material.vertex_color_use_as_albedo = true
	var trunk := CylinderMesh.new()
	trunk.top_radius = 1.0
	trunk.bottom_radius = 1.0
	trunk.height = 1.0
	trunk.radial_segments = 5
	trunk.rings = 0
	var trunk_scale := 1.0 / _mesh_radius(trunk) if fit_crown_radius else 1.0
	var trunk_material := StandardMaterial3D.new()
	trunk_material.albedo_color = Color("#593f31")
	for key: Vector2i in groups:
		var crown_transforms := []
		var trunk_transforms := []
		var colors := PackedColorArray()
		for record: Array in groups[key]:
			var centre: Vector3 = record[0]
			var size: Vector2 = record[1]
			var radius := float(record[2]) * trunk_scale
			var crown_width := size.x * crown_scale
			crown_transforms.append(Transform3D(Basis.from_scale(Vector3(crown_width, size.y * 1.76, crown_width)),
				centre + Vector3.UP * size.y * 0.12))
			trunk_transforms.append(Transform3D(Basis.from_scale(Vector3(radius, size.y * 2.0, radius)), centre))
			colors.append(record[3])
		_instances(label + " surveyed fir crowns", _fir_crown, crown_material, crown_transforms, colors)
		_instances(label + " surveyed fir trunks", trunk, trunk_material, trunk_transforms, PackedColorArray())


func _crown_mesh() -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for tier in range(8):
		var fraction := float(tier) / 7.0
		var top := -0.30 + fraction * 0.80
		var droop := 0.16 * (1.0 - 0.45 * fraction)
		var extent := 0.56 * pow(1.0 - fraction * 0.92, 0.85)
		var hub := Vector3(0.0, minf(0.5, top + 0.05), 0.0)
		var underside := Vector3(0.0, top - droop * 1.25, 0.0)
		var ring := PackedVector3Array()
		var brightness := PackedFloat32Array()
		for index in range(14):
			var angle := (float(index) + _random() * 0.35) * TAU / 14.0 + float(tier) * 0.61
			var tip := index % 2 == 0
			var radius := extent * (1.0 if tip else 0.62) * (0.85 + 0.3 * _random())
			ring.append(Vector3(radius * cos(angle), top - droop * (1.0 if tip else 0.55) - 0.03 * _random(),
				-radius * sin(angle)))
			brightness.append(0.55 + 0.42 * radius / extent + 0.08 * fraction)
		for index in range(14):
			var next := (index + 1) % 14
			_colored_vertex(surface, ring[index], brightness[index])
			_colored_vertex(surface, hub, 0.34 + 0.10 * fraction)
			_colored_vertex(surface, ring[next], brightness[next])
			_colored_vertex(surface, ring[next], brightness[next] * 0.62)
			_colored_vertex(surface, underside, 0.22)
			_colored_vertex(surface, ring[index], brightness[index] * 0.62)
	surface.generate_normals()
	return surface.commit()


static func _mesh_radius(mesh: Mesh) -> float:
	# Match the authored envelope after Godot packs the reusable mesh vertices.
	var radius_squared := 0.0
	for point: Vector3 in mesh.get_faces():
		radius_squared = maxf(radius_squared, point.x * point.x + point.z * point.z)
	return sqrt(radius_squared)


func _random() -> float:
	_seed = (_seed * 16807) % 2147483647
	return float(_seed) / 2147483647.0


static func _colored_vertex(surface: SurfaceTool, point: Vector3, shade: float) -> void:
	surface.set_color(Color(shade * 0.86, shade, shade * 0.80))
	surface.add_vertex(point)


func _instances(label: String, mesh: Mesh, material: Material, transforms: Array,
		colors: PackedColorArray, bounds := AABB()) -> void:
	var multi := MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.use_colors = not colors.is_empty()
	multi.mesh = mesh
	multi.instance_count = transforms.size()
	for index in range(transforms.size()):
		multi.set_instance_transform(index, transforms[index])
		if multi.use_colors:
			multi.set_instance_color(index, colors[index])
	if bounds.has_volume():
		multi.custom_aabb = bounds
	var instance := MultiMeshInstance3D.new()
	instance.name = label
	instance.multimesh = multi
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
