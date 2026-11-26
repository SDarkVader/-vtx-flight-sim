extends Node3D
## Restores the three original planted pedestrian sites, on the surveyed terrain.

const Survey = preload("res://world/meridian_public_realm_data.gd")
const PIN = preload("res://world/meridian_footways.gd")
const SHADER := preload("res://world/vaderland_public_realm.gdshader")
const PAVING := preload("res://world/surface_textures/meridian-paving.webp")
const SLATE := preload("res://world/facade_textures/slate-base.webp")

var stats := {}


func build(world: Dictionary, night: float) -> bool:
	if PIN.WORLD_PINS.get(world.get("id"), "") != world.get("displayed_world_sha256"):
		return false
	name = "Meridian surveyed planted walks"
	var plants := StandardMaterial3D.new()
	plants.vertex_color_use_as_albedo = true
	plants.cull_mode = BaseMaterial3D.CULL_DISABLED
	plants.roughness = 0.87
	plants.emission_enabled = true
	plants.emission = Color("23311a")
	plants.emission_energy_multiplier = 0.17
	var leaf := _surface(Survey.LEAF.position, Survey.LEAF.normal, "", Survey.LEAF.color, plants)
	for entry: Dictionary in Survey.SITES:
		var plot := Node3D.new()
		plot.name = entry.name
		add_child(plot)
		var finish := ShaderMaterial.new()
		finish.shader = SHADER
		finish.set_shader_parameter("paving", PAVING)
		finish.set_shader_parameter("meadow", entry.meadow)
		finish.set_shader_parameter("planter", entry.get("planter", false))
		finish.set_shader_parameter("slate", SLATE)
		finish.set_shader_parameter("night_amount", night)
		var surface := MeshInstance3D.new()
		surface.name = "Surveyed walk and garden beds"
		surface.mesh = _surface(entry.position, entry.normals, entry.uv, "", finish)
		surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		plot.add_child(surface)
		var buffer := Marshalls.base64_to_raw(entry.foliage).to_float32_array()
		var cluster := MultiMesh.new()
		cluster.transform_format = MultiMesh.TRANSFORM_3D
		cluster.use_colors = true
		cluster.mesh = leaf
		cluster.instance_count = floori(buffer.size() / 16.0)
		cluster.buffer = buffer
		var foliage := MultiMeshInstance3D.new()
		foliage.name = "Original low plant groups"
		foliage.multimesh = cluster
		foliage.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		plot.add_child(foliage)
		stats[entry.name] = {"triangles": surface.mesh.get_faces().size() / 3.0, "plants": cluster.instance_count}
	return true


static func _vectors(data: String) -> PackedVector3Array:
	var flat := Marshalls.base64_to_raw(data).to_float32_array()
	var vectors := PackedVector3Array()
	vectors.resize(floori(flat.size() / 3.0))
	for index in vectors.size():
		var i := index * 3
		vectors[index] = Vector3(flat[i], flat[i + 1], flat[i + 2])
	return vectors


static func _surface(position: String, normal: String, texcoord: String, color: String,
		material: Material) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	var vertices := _vectors(position)
	var face_indices := PackedInt32Array()
	face_indices.resize(vertices.size())
	for index in range(0, vertices.size(), 3):
		face_indices[index] = index
		face_indices[index + 1] = index + 2
		face_indices[index + 2] = index + 1
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = _vectors(normal)
	arrays[Mesh.ARRAY_INDEX] = face_indices
	if not texcoord.is_empty():
		var flat := Marshalls.base64_to_raw(texcoord).to_float32_array()
		var uv := PackedVector2Array()
		for index in range(0, flat.size(), 2):
			uv.append(Vector2(flat[index], flat[index + 1]))
		arrays[Mesh.ARRAY_TEX_UV] = uv
	if not color.is_empty():
		var tint := PackedColorArray()
		for entry in _vectors(color):
			tint.append(Color(entry.x, entry.y, entry.z))
		arrays[Mesh.ARRAY_COLOR] = tint
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	return mesh
