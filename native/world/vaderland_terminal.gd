extends Node3D
## The original Road terminal glTF, grouped by its nine authored finishes.

const TERMINAL_ASSET := preload("res://world/terminal_assets/meridian-open-terminal.glb")
const TERMINAL_SHADER := preload("res://world/vaderland_terminal.gdshader")
const SKY_DAY := preload("res://world/facade_textures/sky-day.webp")
const SKY_NIGHT := preload("res://world/environment_textures/sky-night.webp")
const LOUNGE := preload("res://world/facade_textures/meridian-lounge.webp")
const ROOF_MARK := preload("res://world/terminal_assets/terminal-roof-mark.png")
const BAND_MARK := preload("res://world/terminal_assets/terminal-band-mark.png")

const FINISHES := {
	"Glass": 0, "Nickel": 1, "Skylight": 2, "Bronze": 3, "Light": 4,
	"Stone": 5, "Planting": 6, "Soffit": 7, "Shaft": 8,
}


class Batch:
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()

	func append_surface(arrays: Array, matrix: Transform3D) -> void:
		var old_position: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var old_normal: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var old_index: PackedInt32Array = PackedInt32Array()
		if arrays[Mesh.ARRAY_INDEX] != null:
			old_index = arrays[Mesh.ARRAY_INDEX]
		var start := positions.size()
		var normal_transform := matrix.basis.inverse().transposed()
		for index in range(old_position.size()):
			positions.append(matrix * old_position[index])
			normals.append((normal_transform * old_normal[index]).normalized())
		if old_index.is_empty():
			for index in range(old_position.size()):
				indices.append(start + index)
		else:
			for index in old_index:
				indices.append(start + index)

	func to_array() -> Array:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = positions
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_INDEX] = indices
		return arrays


var owned_ids: Dictionary = {}
var stats: Dictionary = {}
var _materials: Array[ShaderMaterial] = []


func build(world: Dictionary, night_amount := 0.65) -> bool:
	var survey: Dictionary = world.get("vaderland", {})
	var arrivals: Dictionary = survey.get("arrivals", {})
	if not stats.is_empty() or arrivals.get("asset") != "meridian-open-terminal.glb":
		return false
	var obstacle_ids := {}
	for obstacle: Dictionary in world.get("obstacles", []):
		if obstacle.get("kind") == "mesh" and not obstacle.has("motion"):
			obstacle_ids[obstacle["id"]] = true

	# The source glTF is already in east/up/south. No Three.js Z-up rotation is required.
	var model := TERMINAL_ASSET.instantiate()
	var batches := {}
	var matching := {}
	_collect(model, Transform3D.IDENTITY, batches, matching, obstacle_ids)
	model.free()
	if batches.size() != FINISHES.size():
		return false

	var mesh := ArrayMesh.new()
	mesh.resource_name = "Meridian Arrivals, original surveyed terminal"
	var triangles := 0
	for finish: String in batches:
		var batch: Batch = batches[finish]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, batch.to_array())
		var material := ShaderMaterial.new()
		material.resource_name = finish
		material.shader = TERMINAL_SHADER
		material.set_shader_parameter("finish", FINISHES[finish])
		material.set_shader_parameter("survey_sky_day", SKY_DAY)
		material.set_shader_parameter("survey_sky_night", SKY_NIGHT)
		material.set_shader_parameter("lounge_photo", LOUNGE)
		material.set_shader_parameter("roof_mark", ROOF_MARK)
		material.set_shader_parameter("band_mark", BAND_MARK)
		_materials.append(material)
		mesh.surface_set_material(mesh.get_surface_count() - 1, material)
		triangles += floori(batch.indices.size() / 3.0)

	set_night_amount(night_amount)
	var terminal := MeshInstance3D.new()
	terminal.name = "Open terminal and Arrivals control tower"
	terminal.mesh = mesh
	terminal.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(terminal)
	owned_ids = matching
	stats = {"asset": arrivals["asset"], "materials": mesh.get_surface_count(),
		"triangles": triangles, "matched_obstacles": owned_ids.size()}
	return true


func set_night_amount(night: float) -> void:
	var amount := clampf(night, 0.0, 1.0)
	for material in _materials:
		material.set_shader_parameter("night_amount", amount)
		material.set_shader_parameter("blue_hour", is_equal_approx(amount, 0.65))


func _collect(node: Node, parent_matrix: Transform3D, batches: Dictionary, matching: Dictionary,
		obstacle_ids: Dictionary) -> void:
	var matrix := parent_matrix
	if node is Node3D:
		matrix *= node.transform
	if node is MeshInstance3D and node.mesh:
		var extras: Dictionary = node.get_meta("extras", {})
		var scenery_id: String = extras.get("sceneryId", node.name)
		var added := false
		for index in range(node.mesh.get_surface_count()):
			var original: Material = node.mesh.surface_get_material(index)
			if original == null or not FINISHES.has(original.resource_name):
				continue
			var finish := original.resource_name
			if not batches.has(finish):
				batches[finish] = Batch.new()
			var batch: Batch = batches[finish]
			batch.append_surface(node.mesh.surface_get_arrays(index), matrix)
			added = true
		if added and obstacle_ids.has(scenery_id):
			matching[scenery_id] = true
	for child in node.get_children():
		_collect(child, matrix, batches, matching, obstacle_ids)
