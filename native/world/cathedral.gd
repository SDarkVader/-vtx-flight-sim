extends Node3D
## Native finish and marking meshes over the pinned Cathedral survey.

const VAULT_FINISH := preload("res://world/cathedral_finish.gdshader")
const VAULT_PAVEMENT := preload("res://world/cathedral_pavement.gdshader")
const FINISHES := {
	"cathedralStone": 0.12, "cathedralIron": 0.32, "cathedralSpeaker": 0.49,
	"cathedralAmber": 0.72, "cathedralViolet": 0.88,
}


class Batch:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()

	func triangle(a: Vector3, b: Vector3, c: Vector3, tint: Color) -> void:
		var normal := (b - a).cross(c - a).normalized()
		if normal.is_zero_approx():
			return
		vertices.append(a)
		vertices.append(c)
		vertices.append(b)
		for _corner in range(3):
			normals.append(normal)
			colors.append(tint)

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, tint: Color) -> void:
		triangle(a, b, c, tint)
		triangle(a, c, d, tint)

	func mesh(material: Material) -> ArrayMesh:
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		var result := ArrayMesh.new()
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		result.surface_set_material(0, material)
		return result


var stats: Dictionary = {}


static func owns_obstacle(obstacle: Dictionary) -> bool:
	return str(obstacle.get("id", "")).begins_with("cathedral-") and obstacle.get("kind") == "mesh" \
		and FINISHES.has(obstacle.get("skin"))


static func _to_scene(point: Array) -> Vector3:
	return Vector3(float(point[0]), float(point[2]), -float(point[1]))


func build(world: Dictionary) -> bool:
	if not stats.is_empty():
		return false
	var survey: Dictionary = world.get("vaderland", {})
	var data: Dictionary = survey.get("cathedral", {})
	var bore: Dictionary = data.get("bore", {})
	var portals: Array = bore.get("portal_x_m", [])
	var centre: Array = bore.get("center", [])
	if portals.size() != 2 or centre.size() != 2:
		return false
	var floor_z := float(bore.get("floor_z_m", 0.0))
	var clear_height := float(bore.get("ceiling_z_m", 0.0)) - floor_z
	var half_width := float(bore.get("clear_width_m", 0.0)) * 0.5
	if clear_height <= 0.0 or half_width <= 0.0 or float(portals[0]) >= float(portals[1]):
		return false
	name = "Cathedral of Velocity finishes"
	var extent := Vector4(float(portals[0]), float(portals[1]), -float(centre[1]), floor_z)
	var finish := ShaderMaterial.new()
	finish.shader = VAULT_FINISH
	finish.set_shader_parameter("bore", extent)
	finish.set_shader_parameter("clear_width", half_width * 2.0)
	finish.set_shader_parameter("clear_height", clear_height)
	var count := _build_vault(world.get("obstacles", []), finish, extent, half_width, clear_height)
	if count == 0:
		return false
	_build_pavement(extent, half_width, clear_height,
		float(bore.get("median_m", 1.0)) * 0.5, float(bore.get("lane_width_m", 4.5)))
	var trim := _build_loop_trim(survey.get("vertical_loops", []), finish)
	stats = {"vault_meshes": count, "loop_sections": trim, "bore_length_m": extent.y - extent.x,
		"bore_liner_surfaces": 3, "bore_light_interval_m": 16.0}
	return true


func _build_vault(obstacles: Array, material: ShaderMaterial, bore: Vector4, half_width: float,
		clear_height: float) -> int:
	var batch := Batch.new()
	var count := 0
	for obstacle: Dictionary in obstacles:
		if not owns_obstacle(obstacle):
			continue
		var centre := _to_scene(obstacle["center"])
		var profile := Color(0.0, 0.0, 0.0, FINISHES[obstacle["skin"]])
		var points := PackedVector3Array()
		for vertex: Array in obstacle["vertices"]:
			points.append(centre + _to_scene(vertex))
		for face: Array in obstacle["faces"]:
			batch.triangle(points[int(face[0])], points[int(face[1])], points[int(face[2])], profile)
		count += 1
	if count > 0:
		_add_bore_liner(batch, bore, half_width, clear_height)
		_attach(batch, "Surveyed vault and luminous fixtures", material)
	return count


func _add_bore_liner(batch: Batch, bore: Vector4, half_width: float, clear_height: float) -> void:
	# Keep these render faces just inside the surveyed collision boxes.
	var inset := 0.025
	var west := bore.x + inset
	var east := bore.y - inset
	var floor_y := bore.w
	var roof_y := floor_y + clear_height - inset
	var north := bore.z - half_width + inset
	var south := bore.z + half_width - inset
	var dark_alloy := Color(0.0, 0.0, 0.0, 0.56)
	batch.quad(Vector3(west, floor_y, north), Vector3(east, floor_y, north),
		Vector3(east, roof_y, north), Vector3(west, roof_y, north), dark_alloy)
	batch.quad(Vector3(east, floor_y, south), Vector3(west, floor_y, south),
		Vector3(west, roof_y, south), Vector3(east, roof_y, south), dark_alloy)
	batch.quad(Vector3(west, roof_y, north), Vector3(east, roof_y, north),
		Vector3(east, roof_y, south), Vector3(west, roof_y, south), dark_alloy)


func _build_pavement(bore: Vector4, half_width: float, clear_height: float, median: float, lane: float) -> void:
	var surface := ShaderMaterial.new()
	surface.shader = VAULT_PAVEMENT
	surface.set_shader_parameter("bore", bore)
	surface.set_shader_parameter("clear_height", clear_height)
	surface.set_shader_parameter("half_width", half_width)
	surface.set_shader_parameter("median_half", median)
	surface.set_shader_parameter("divider", median + lane)
	var y := bore.w + 0.035
	# The pinned terrain banks rise into the outer 0.76 m of the surveyed bore.
	var road_edge := half_width - 0.76
	var z0 := bore.z - road_edge
	var z1 := bore.z + road_edge
	var batch := Batch.new()
	batch.quad(Vector3(bore.x, y, z0), Vector3(bore.x, y, z1),
		Vector3(bore.y, y, z1), Vector3(bore.y, y, z0), Color.WHITE)
	for side: float in [-1.0, 1.0]:
		var inner := bore.z + side * road_edge
		var wall := bore.z + side * (half_width - 0.023)
		var rise := bore.w + 0.395
		batch.quad(Vector3(bore.x, y, inner), Vector3(bore.y, y, inner),
			Vector3(bore.y, rise, wall), Vector3(bore.x, rise, wall), Color.WHITE)
	_attach(batch, "Cathedral surveyed bore pavement", surface)


func _build_loop_trim(loops: Array, material: ShaderMaterial) -> int:
	var trim := Batch.new()
	var count := 0
	for track: Dictionary in loops:
		var sections: Array = track.get("cross_sections", [])
		var normals: Array = track.get("normals", [])
		if sections.size() < 20 or sections.size() != normals.size():
			continue
		var amber: bool = track.get("id") == "full"
		var trim_color := Color(0.0, 0.0, 0.0, 0.72 if amber else 0.88)
		var lane_color := Color(0.73, 0.74, 0.75, 0.99)
		var distance := 0.0
		for i in range(9, sections.size() - 8):
			var a: Array = sections[i - 1].map(_to_scene)
			var b: Array = sections[i].map(_to_scene)
			var na := _to_scene(normals[i - 1]).normalized()
			var nb := _to_scene(normals[i]).normalized()
			distance += a[1].distance_to(b[1])
			for index in [0, 3]:
				var edge: int = index
				var outset: Vector3 = (a[edge] - a[3 - edge]).normalized() * 0.15
				var out_b: Vector3 = (b[edge] - b[3 - edge]).normalized() * 0.15
				var left: Vector3 = a[edge] + outset
				var right: Vector3 = b[edge] + out_b
				trim.quad(left - na * 0.13, left - na * 0.40,
					right - nb * 0.40, right - nb * 0.13, trim_color)
				trim.quad(left + na * 0.036, left - outset * 2.0 + na * 0.036,
					right - out_b * 2.0 + nb * 0.036, right + nb * 0.036, trim_color)
			if fposmod(distance, 12.0) < 4.0:
				trim.quad(a[1].lerp(a[2], 0.49) + na * 0.036, a[1].lerp(a[2], 0.51) + na * 0.036,
					b[1].lerp(b[2], 0.51) + nb * 0.036, b[1].lerp(b[2], 0.49) + nb * 0.036, lane_color)
			count += 1
	_attach(trim, "Surveyed Grand Loop and Switchback light bands", material)
	return count


func _attach(batch: Batch, title: String, material: Material) -> void:
	if batch.vertices.is_empty():
		return
	var instance := MeshInstance3D.new()
	instance.name = title
	instance.mesh = batch.mesh(material)
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
