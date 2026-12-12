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


# Recess only the infill. All landing surfaces, roof edges and passage
# widths stay at their original coordinates. The new structural flange
# follows the inner chord of the 96-sided survey, not its bounding box.
static func _recess(vertices: PackedVector3Array, shaft: bool) -> PackedVector3Array:
	var origin := Vector3(116,0,235) if shaft else Vector3(0,0,300)
	for i in vertices.size():
		var p := vertices[i]
		var radial := (p-origin) * Vector3(1,0,1)
		if radial.length() > 1.0:
			vertices[i] = p - radial.normalized() * (.285 if shaft else .54)
	return vertices


static func _frames(batches: Dictionary) -> void:
	var shaft: Batch = batches.Shaft
	shaft.positions = _recess(shaft.positions, true)
	# Use the concourse beam builder so all frames batch into the nine
	# authored surfaces without an extra material or a per-rib scene node.
	var metal := VaderlandTerminalConcourse.Batch.new()
	var bronze := VaderlandTerminalConcourse.Batch.new()
	var lamp := VaderlandTerminalConcourse.Batch.new()
	var centre := Vector3(0,0,300)
	for i in 96:
		var theta := TAU * i / 96.
		var radial := Vector3(sin(theta),0,cos(theta))
		var next := Vector3(sin(theta+TAU/96.),0,cos(theta+TAU/96.))
		var tangent := Vector3(radial.z,0,-radial.x)
		var base := centre + radial*83.38 + Vector3.UP*16.55
		var top := centre + radial*72.32 + Vector3.UP*29.48
		var depth := (top-base).normalized()
		var frame := Basis(tangent, depth, tangent.cross(depth))
		var support := i%4==0
		var width := .52 if support else .16
		var pivot := Transform3D(frame, (base+top)*.5)
		metal.box(Vector3.ZERO,Vector3(width,base.distance_to(top),.269),pivot)
		bronze.box(Vector3(0,0,.133),Vector3(width*.66,base.distance_to(top),.054),pivot)
		if support:
			for slide: float in [-6.8, -2.1, 2.1, 6.8]:
				metal.box(Vector3(0,slide,.151),Vector3(.62,.83,.084),pivot)
				for pin: float in [-.184,.184]:
					bronze.box(Vector3(pin,slide,.199),Vector3(.087,.12,.042),pivot)
		for row: float in [.04,.46,.94]:
			var ring := base.lerp(top,row)
			var adjacent := centre + next*lerpf(83.38,72.32,row) + Vector3.UP*ring.y
			metal.segment(ring,adjacent,.116,6)
			if row < .1 and i%4 != 3:
				var inset := frame.z*.126
				lamp.segment(ring.lerp(adjacent,.09)+inset,ring.lerp(adjacent,.91)+inset,.046,6)
	var core := Vector3(116,0,235)
	for i in 12:
		var theta := TAU*i/12.
		var radial := Vector3(sin(theta),0,cos(theta))
		var axis := Vector3(radial.z,0,-radial.x)
		var toe := core+radial*5.126+Vector3.UP*4.792
		var crown := core+radial*4.22+Vector3.UP*85.18
		var up := (crown-toe).normalized()
		var frame := Basis(axis,up,axis.cross(up))
		var pivot := Transform3D(frame,(toe+crown)*.5)
		metal.box(Vector3.ZERO,Vector3(.37,80.38,.25),pivot)
		for side: float in [-1.,1.]:
			bronze.box(Vector3(.164*side,0,.12),Vector3(.058,80.36,.045),pivot)
		for offset: float in [-39.2,-25.7,-12.85,0.,12.85,25.7,39.2]:
			metal.box(Vector3(0,offset,.11),Vector3(.56,.46,.062),pivot)
			if absf(offset)>39.:
				lamp.box(Vector3(0,offset*.927,.132),Vector3(.104,4.48,.036),pivot)
	for pair: Array in [["Nickel",metal],["Bronze",bronze],["Light",lamp]]:
		var dest: Batch = batches[pair[0]]
		var spans: VaderlandTerminalConcourse.Batch = pair[1]
		var start := dest.positions.size()
		dest.positions.append_array(spans.points)
		dest.normals.append_array(spans.normals)
		for i in spans.points.size():
			dest.indices.append(start+i)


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

	_frames(batches)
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
			var arrays: Array = node.mesh.surface_get_arrays(index)
			if scenery_id == "airport-rotunda-drum" and finish == "Glass":
				arrays[Mesh.ARRAY_VERTEX] = _recess(arrays[Mesh.ARRAY_VERTEX], false)
			batch.append_surface(arrays, matrix)
			added = true
		if added and obstacle_ids.has(scenery_id):
			matching[scenery_id] = true
	for child in node.get_children():
		_collect(child, matrix, batches, matching, obstacle_ids)
