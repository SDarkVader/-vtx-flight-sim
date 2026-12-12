extends Node3D
## Native finish and marking meshes over the pinned Cathedral survey.

const Frames := preload("res://world/vertical_loops.gd")
const Surfaces = preload("res://world/vaderland_surfaces.gd")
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
	_add_portals(data, extent, half_width, clear_height)
	_build_pavement(extent, half_width, clear_height,
		float(bore.get("median_m", 1.0)) * 0.5, float(bore.get("lane_width_m", 4.5)))
	# The common loop renderer owns both detail modes. Count the same measured
	# sections here for the existing cathedral audit, without double drawing them.
	var trim := 0
	for track: Dictionary in survey.get("vertical_loops", []):
		trim += maxi(0, track.get("cross_sections", []).size() - 17)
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
	surface.set_shader_parameter("asphalt", Surfaces.PAVING_MAPS["asphalt"])
	surface.set_shader_parameter("asphalt_normal", Surfaces.PAVING_MAPS["asphalt_normal"])
	surface.set_shader_parameter("asphalt_roughness", Surfaces.PAVING_MAPS["asphalt_roughness"])
	surface.set_shader_parameter("bore", bore)
	surface.set_shader_parameter("clear_height", clear_height)
	surface.set_shader_parameter("half_width", half_width)
	surface.set_shader_parameter("median_half", median)
	surface.set_shader_parameter("divider", median + lane)
	var y := bore.w + 0.004 # Same visual offset as the exterior approaches.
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


func _attach(batch: Batch, title: String, material: Material) -> void:
	if batch.vertices.is_empty():
		return
	var instance := MeshInstance3D.new()
	instance.name = title
	instance.mesh = batch.mesh(material)
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)


func _add_portals(data: Dictionary, bore: Vector4, half_width: float, height: float) -> void:
	var batch := Frames.Batch.new()
	var metal := Frames.tint(Frames.Part.STEEL)
	var beam := Vector3.RIGHT * 0.095
	# The collars follow the authored 16 m lighting bays. Keep the physical
	# depth behind the existing 25 mm liner inset, clear of the running space.
	for i in range(1, ceili((bore.y - bore.x) / 16.0)):
		var center := Vector3(bore.x + i * 16.0, bore.w, bore.z)
		for side: float in [-1.0, 1.0]:
			var axis := center + Vector3.BACK * (half_width - 0.012) * side
			var light := Frames.tint(Frames.Part.LIGHT, Frames.VIOLET if side < 0.0 else Frames.GOLD)
			batch.box(axis + Vector3.UP * (height * 0.5), beam * 2.8, Vector3.UP * (height * 0.5), Vector3.BACK * 0.04, metal)
			batch.box(axis + Vector3.UP * (height - 0.90), beam, Vector3.UP * 0.78, Vector3.BACK * 0.062, light)
			batch.box(axis + Vector3.UP * 1.18, beam, Vector3.UP * 0.32, Vector3.BACK * 0.062, light)
			var roof := center + Vector3.UP * (height - 0.019) + Vector3.BACK * side * half_width * 0.50
			batch.box(roof + Vector3.RIGHT * 0.38, beam * 1.4, Vector3.UP * 0.046, Vector3.BACK * half_width * 0.5, metal)
	for face: float in [-1.0, 1.0]:
		var entrance := Vector3(bore.x if face < 0 else bore.y, bore.w, bore.z)
		var plaque := entrance + Vector3.UP * (height + 1.06) + Vector3.RIGHT * face * 0.32
		var width := Vector3.BACK * half_width
		var rise := Vector3.UP * 1.0
		var ink := Frames.GOLD if face < 0 else Frames.VIOLET
		batch.box(plaque, Vector3.RIGHT * 0.20, rise, width, metal)
		var sign := plaque + Vector3.RIGHT * face * 0.22
		batch.quad(sign + rise - width, sign - rise - width, sign + rise + width, sign - rise + width,
			Frames.tint(Frames.Part.PANEL, ink))
		Frames.lettering(self, sign, face, "CATHEDRAL OF VELOCITY", "WEST APPROACH" if face < 0 else "EAST APPROACH", ink, 1.96)
		for side: float in [-1.0, 1.0]:
			var post := entrance + Vector3.BACK * side * (half_width + 0.34) + Vector3.UP * (height * 0.5)
			batch.box(post, Vector3.RIGHT * 0.47, Vector3.UP * (height * 0.5 + 0.1), Vector3.BACK * 0.34, metal)
			batch.box(post + Vector3.RIGHT * face * 0.49, Vector3.RIGHT * 0.04,
				Vector3.UP * (height * 0.5 - 0.2), Vector3.BACK * 0.16,
				Frames.tint(Frames.Part.LIGHT, Frames.CYAN if side < 0.0 else Frames.GOLD))
	if data.get("sign", []).size() == 3:
		Frames.lettering(self, _to_scene(data.sign), -1.0, "CATHEDRAL", "OF VELOCITY", Frames.GOLD, 2.40)
	batch.attach(self, "Portal lintels and gallery light bays", Frames.material(0.8))
