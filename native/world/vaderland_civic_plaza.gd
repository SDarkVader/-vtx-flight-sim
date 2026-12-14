extends Node3D
## The original V Crest monument and Civic Plaza survey.

const FLOOR_SHADER := preload("res://world/vaderland_civic_plaza.gdshader")
const METAL := preload("res://world/facade_textures/meridian-metal.webp")
const SLATE := preload("res://world/facade_textures/slate-base.webp")
const SLATE_NORMAL := preload("res://world/surface_textures/slate-normal.webp")
const SLATE_ROUGHNESS := preload("res://world/surface_textures/slate-rough.webp")
const DAY_SKY := preload("res://world/facade_textures/sky-day.webp")
const NIGHT_SKY := preload("res://world/environment_textures/sky-night.webp")
const PAVING_SIZE := Vector2(207.0, 127.0) # Matches the original district floor reveal.
const FINISH := {
	"blacksteel": ["343d4b", 0.81, 0.31],
	"crestgold": ["d4914d", 0.74, 0.28],
	"crestsilver": ["758da5", 0.81, 0.26],
	"darkbronze": ["5c4137", 0.52, 0.34],
	"brightbronze": ["ab754d", 0.68, 0.37],
	"basalt": ["43474f", 0.04, 0.62],
	"sandstone": ["8b7975", 0.02, 0.77],
}

var owned_ids := {}
var stats := {}
var square := Rect2()
var paving: ShaderMaterial
var _turntable: Node3D
var _period := 0.0


func build(world: Dictionary, night: float) -> bool:
	var vista: Dictionary = world.get("vaderland", {})
	var district: Dictionary = vista.get("civic_district", {})
	var point: Array = district.get("plaza", [])
	var monument: Dictionary = district.get("monument", {})
	var origin: Array = monument.get("center", [])
	if point.size() != 3 or origin.size() != 3:
		return false
	var centre := Vector2(float(point[0]), float(point[1]))
	square = Rect2(centre - PAVING_SIZE * 0.5, PAVING_SIZE)
	_period = float(monument.get("period_s", 0.0))
	if _period <= 0.0:
		return false
	name = "Meridian Civic Plaza and V Crest"
	var pivot := _scene(origin)
	_turntable = Node3D.new()
	_turntable.name = "V Crest surveyed turntable"
	_turntable.position = pivot
	add_child(_turntable)

	var turning: Dictionary = {}
	var plinth: Dictionary = {}
	for item: Dictionary in world.get("obstacles", []):
		if item.get("kind") != "mesh":
			continue
		var skin: String = item.get("skin", "")
		if not FINISH.has(skin):
			continue
		var id: String = item["id"]
		var rotor: bool = item.get("motion", {}).get("name") == "vaderland-crest"
		if not rotor and not (id.begins_with("civic-dais-") or id in ["civic-monument", "civic-turntable"]):
			continue
		_add_mesh(turning if rotor else plinth, item, pivot if rotor else Vector3.ZERO)
		owned_ids[id] = true
	_attach(turning, _turntable)
	_attach(plinth, self)
	paving = _paving(vista, centre, night)
	stats = {"surveyed_shapes": owned_ids.size(), "rotation_period_s": _period,
		"material_batches": turning.size() + plinth.size(), "paving_size_m": PAVING_SIZE}
	return not turning.is_empty()


func set_simulation_time(seconds: float) -> void:
	_turntable.rotation.y = TAU * fposmod(seconds, _period) / _period


static func _scene(point: Array) -> Vector3:
	return Vector3(float(point[0]), float(point[2]), -float(point[1]))


static func _add_mesh(batches: Dictionary, item: Dictionary, origin: Vector3) -> void:
	var skin: String = item["skin"]
	if not batches.has(skin):
		var surface := SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		batches[skin] = surface
	var surface: SurfaceTool = batches[skin]
	var centre := _scene(item["center"]) - origin
	var vertices := PackedVector3Array()
	for coord: Array in item["vertices"]:
		vertices.append(centre + _scene(coord))
	for face: Array in item["faces"]:
		var a := vertices[face[0]]
		var b := vertices[face[1]]
		var c := vertices[face[2]]
		var normal := (b - a).cross(c - a).normalized()
		for vertex: Vector3 in [a, c, b]:
			surface.set_normal(normal)
			var uv := Vector2(vertex.x, vertex.y) if absf(normal.z) > absf(normal.x) else Vector2(vertex.z, vertex.y)
			if absf(normal.y) > 0.72:
				uv = Vector2(vertex.x, vertex.z)
			surface.set_uv(uv * 0.42)
			surface.add_vertex(vertex)


static func _attach(batches: Dictionary, parent: Node3D) -> void:
	for skin: String in batches:
		var parameters: Array = FINISH[skin]
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(parameters[0])
		material.albedo_texture = METAL if float(parameters[1]) > 0.10 else SLATE
		material.metallic = parameters[1]
		material.roughness = parameters[2]
		if skin == "crestgold":
			material.emission_enabled = true
			material.emission = Color("d2813f")
			material.emission_energy_multiplier = 0.24
		var surface: SurfaceTool = batches[skin]
		surface.set_material(material)
		var node := MeshInstance3D.new()
		node.name = skin + " surveyed finish"
		node.mesh = surface.commit()
		parent.add_child(node)


static func _paving(vista: Dictionary, centre: Vector2, night: float) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = FLOOR_SHADER
	material.set_shader_parameter("slate", SLATE)
	material.set_shader_parameter("slate_normal", SLATE_NORMAL)
	material.set_shader_parameter("slate_roughness", SLATE_ROUGHNESS)
	material.set_shader_parameter("sky_day", DAY_SKY)
	material.set_shader_parameter("sky_night", NIGHT_SKY)
	material.set_shader_parameter("centre", Vector2(centre.x, -centre.y))
	material.set_shader_parameter("night_amount", night)
	var lamps := PackedVector4Array()
	lamps.resize(16)
	var count := 0
	for lens: Dictionary in vista.get("frontage", {}).get("lights", []):
		if lens.get("site") == "plaza" and count < lamps.size():
			var xyz: Array = lens["xyz"]
			lamps[count] = Vector4(xyz[0], xyz[2], -float(xyz[1]), 0.80 if count % 2 == 0 else -0.65)
			count += 1
	for stall: Dictionary in vista.get("quarter", {}).get("stalls", []):
		if count >= lamps.size():
			break
		var xy: Array = stall["xy"]
		var front: Array = stall["front"]
		lamps[count] = Vector4(float(xy[0]) + float(front[0]) * 0.9, 34.32,
			-float(xy[1]) - float(front[1]) * 0.9, 0.98)
		count += 1
	material.set_shader_parameter("lamps", lamps)
	material.set_shader_parameter("lamp_count", count)
	return material
