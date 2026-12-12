extends Node3D
## Road V33 photographic Arrivals stands and surveyed forests.

const FIR_SHADER := preload("res://world/vaderland_fir.gdshader")
const AIRPORT_SHADER := preload("res://world/vaderland_airfield_foliage.gdshader")
const FOLIAGE := [preload("res://world/planting_assets/meridian-spruce.webp"),
	preload("res://world/planting_assets/meridian-linden.webp"),
	preload("res://world/planting_assets/meridian-pine.webp")]
const CONTACT := preload("res://world/planting_assets/terminal-light.png")
const FALLS_TILE_M := 512.0

var owned_ids: Dictionary = {}
var stats: Dictionary = {}
var _fir_crown: ArrayMesh


func build(world: Dictionary, night_amount := 0.65) -> bool:
	var survey: Dictionary = world.get("vaderland", {})
	if not stats.is_empty() or survey.get("arrivals", {}).is_empty():
		return false
	name = "Arrivals and surveyed forest planting"
	var airport := {}
	var upland := {}
	var city := {}
	var town_count := 0
	var wild_count := 0
	var race := {}
	var falls := {}
	var airport_count := 0
	var operations_count := 0
	var race_count := 0
	var falls_count := 0
	for obstacle: Dictionary in world.get("obstacles", []):
		# Operations uses surveyed mesh trunks. The narrow cross section
		# describes bark, so size the linden crown from the measured height.
		var shade_tree: bool = str(obstacle.get("id", "")).begins_with("operations-shade-tree-") \
			and obstacle.get("skin") == "bark"
		if not shade_tree and (obstacle.get("kind") != "cylinder" or obstacle.get("role", "") not in ["", "conifer"]):
			continue
		var id: String = obstacle["id"]
		var p: Array = obstacle["center"]
		var half: Array = obstacle["half"]
		var centre := Vector3(p[0], p[2], -p[1])
		var size := Vector2(float(obstacle.get("crown_radius_m", half[0])), float(half[2]))
		if shade_tree:
			var root := Vector2.ZERO
			var count := 0
			for point: Array in obstacle.vertices:
				if is_zero_approx(float(point[2]) + size.y):
					root += Vector2(point[0], point[1])
					count += 1
			if count > 0:
				centre += Vector3(root.x, 0.0, -root.y) / count
			size.x = size.y * 0.69
			operations_count += 1
		if shade_tree or (absf(p[0]) < 940.0 and absf(p[1] + 220.0) < 780.0 and not id.begins_with("plaza-linden-")):
			var species := 1 if shade_tree else int(obstacle.get("species", absi(floori(p[0] * 0.7 + p[1] * 3.4 + 0.5)) % 3))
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
		elif id.begins_with("pine-") or id.begins_with("grove-") or id.begins_with("precinct-pine-"):
			var key := Vector2i(floori(centre.x / 670.), floori(centre.z / 670.))
			if not upland.has(key):
				upland[key] = []
			var tint := Color.from_string(obstacle.get("color", ""), Color("#354b42")).srgb_to_linear()
			# The legacy grove cylinder bounds the whole tree, unlike the
			# narrower trunk-only collision used by the Falls survey.
			upland[key].append([centre, size, minf(.36,size.x*.16), tint])
			wild_count += 1
		elif id.begins_with("marina-windbreak-") or id.begins_with("plaza-linden-"):
			var key := 1 if id.begins_with("plaza-") else 0
			if not city.has(key):
				city[key] = []
			city[key].append(Transform3D(Basis.from_scale(Vector3(size.x*2.15,size.y*2.,1.)),centre))
			town_count += 1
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
	for key: int in city:
		_instances("Plaza linden" if key == 1 else "Marina windbreak",card,materials[key],city[key],PackedColorArray())
	_add_surveyed_firs(race, "Lantern Race")
	_add_surveyed_firs(falls, "Twin Falls")
	_add_surveyed_firs(upland, "Highland and foothill")
	stats = {"operations_trees": operations_count, "upland_trees": wild_count, "waterside_plaza": town_count, "airport_trees": airport_count, "race_trees": race_count, "falls_trees": falls_count,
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


func _add_surveyed_firs(groups: Dictionary, label: String) -> void:
	if groups.is_empty():
		return
	if _fir_crown == null:
		_fir_crown = _crown_mesh()
	var crown_scale := 1.0 / _mesh_radius(_fir_crown)
	var crown_material := ShaderMaterial.new()
	crown_material.shader = FIR_SHADER
	crown_material.set_shader_parameter("spruce", FOLIAGE[0])
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.32
	trunk.bottom_radius = 1.0
	trunk.height = 1.0
	trunk.radial_segments = 6
	trunk.rings = 0
	var trunk_scale := 1.0 / _mesh_radius(trunk)
	var trunk_material := StandardMaterial3D.new()
	trunk_material.albedo_color = Color("#4b3c33")
	trunk_material.roughness = 0.98
	for key: Vector2i in groups:
		var crown_transforms := []
		var trunk_transforms := []
		var colors := PackedColorArray()
		for record: Array in groups[key]:
			var centre: Vector3 = record[0]
			var size: Vector2 = record[1]
			var radius := float(record[2]) * trunk_scale
			var crown_width := size.x * crown_scale
			# A stable azimuth per stem keeps the same profile across tile rebuilds.
			var turn := Basis(Vector3.UP, fposmod(centre.x * 0.731 + centre.z * 1.371, TAU))
			var shape := Basis.from_scale(Vector3(crown_width, size.y * 1.76, crown_width))
			crown_transforms.append(Transform3D(turn * shape, centre + Vector3.UP * size.y * 0.12))
			# Keep the exact surveyed foot. The woody stem ends inside the canopy.
			var stem := Basis.from_scale(Vector3(radius, size.y * 1.18, radius))
			trunk_transforms.append(Transform3D(stem, centre - Vector3.UP * size.y * 0.41))
			colors.append(record[3])
		_instances(label + " surveyed fir crowns", _fir_crown, crown_material, crown_transforms, colors)
		_instances(label + " surveyed fir trunks", trunk, trunk_material, trunk_transforms, PackedColorArray())


func _crown_mesh() -> ArrayMesh:
	# Six bowed sprays share the photographed spruce. Fold them around
	# the stem in world space so the skyline stays fixed as a pilot passes.
	var points := PackedVector3Array()
	var uvs := PackedVector2Array()
	var near_indices := PackedInt32Array()
	var far_indices := PackedInt32Array()
	for wing in 6:
		var first := points.size()
		var side := 0.0 if wing % 2 == 0 else 1.0
		for row in 7:
			var level := float(row) / 6.0
			var angle := float(wing) * TAU / 6.0 + 0.23 * sin(5.4 * level + wing * 2.7)
			var spread := 1.0 - 0.11 * (0.5 + 0.5 * cos(wing * 4.3 + row))
			var tip_y := level - 0.5 - sin(level * PI) * (0.037 + 0.032 * sin(wing))
			points.append(Vector3(0, level - 0.5, 0))
			points.append(Vector3(spread * cos(angle), tip_y, spread * sin(angle)))
			var v := lerpf(0.947, 0.006, level)
			uvs.append(Vector2(0.5282, v))
			uvs.append(Vector2(side, v))
			if row < 6:
				_spray_quad(near_indices, first + row * 2, 2)
			if row == 0 or row == 3:
				_spray_quad(far_indices, first + row * 2, 6)
	# Inclined boughs fill the top-down silhouette between the vertical
	# sprays. Retain the lower whorl in the distant mesh for flyovers.
	for layer in 2:
		for i in 9:
			var first := points.size()
			var angle := i * TAU / 9.0 + layer * 1.13
			var width := 0.94 - layer * 0.34
			var h := -0.41 + layer * 0.36
			points.append(Vector3(0, h + 0.30, 0))
			uvs.append(Vector2(0.53, 0.29))
			for j in 2:
				var bearing := angle + (j - 0.5) * 0.91
				var reach := width * (0.94 + 0.06 * sin(5.1 * i + j))
				points.append(Vector3(cos(bearing) * reach, h + 0.035 * cos(i + j), sin(bearing) * reach))
				uvs.append(Vector2(0.08 + 0.84 * j, 0.95))
			near_indices.append_array([first, first + 1, first + 2])
			if layer == 0:
				far_indices.append_array([first, first + 1, first + 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = near_indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {0.018: far_indices})
	return mesh


static func _spray_quad(indices: PackedInt32Array, i: int, step: int) -> void:
	indices.append_array([i, i + 1, i + step, i + 1, i + step + 1, i + step])


static func _mesh_radius(mesh: Mesh) -> float:
	# Match the authored envelope after Godot packs the reusable mesh vertices.
	var radius_squared := 0.0
	for point: Vector3 in mesh.get_faces():
		radius_squared = maxf(radius_squared, point.x * point.x + point.z * point.z)
	return sqrt(radius_squared)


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
