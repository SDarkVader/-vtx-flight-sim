extends Node3D
## Renders the opt-in Proving apron course from the solver's ENU hulls.

const DECK_FINISH := preload("res://world/proving_loop_pavement.gdshader")
const ASPHALT := preload("res://world/surface_textures/asphalt-base.webp")
const ASPHALT_ROUGHNESS := preload("res://world/surface_textures/asphalt-rough.webp")
const COLLISION_ID_PREFIX := "proving-loop-"
# Iterate in driving order so distance-based paint stays aligned through every seam.
const SECTION_FINISH := {"east-link": 0.15, "east-run-up": 0.15,
	"approach": 0.05, "arc": 0.35, "runout": 0.65,
	"west-run-up": 0.15, "west-link": 0.95, "return": 0.95}
const ROAD_LIFT_M := 0.013
# On the extended survey the road tyres spawn 5 mm above collision.
const APPROACH_LIFT_M := 0.0025
const JOIN_LIFT_M := 0.0006
const Frames := preload("res://world/vertical_loops.gd")

var stats: Dictionary = {}
var owned_ids: Dictionary = {}
var _extended := false


class Surface:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uv := PackedVector2Array()

	func add_face(points: PackedVector3Array, alignment: PackedVector2Array,
			normal: Vector3, tint: Color) -> void:
		for corner in [0, 2, 1]:
			vertices.append(points[corner])
			normals.append(normal)
			colors.append(tint)
			uv.append(alignment[corner])

	func mesh(material: Material) -> ArrayMesh:
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_TEX_UV] = uv
		var surface := ArrayMesh.new()
		surface.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		surface.surface_set_material(0, material)
		return surface


class Stations:
	var centres := PackedVector3Array()
	var left := PackedVector3Array()
	var right := PackedVector3Array()
	var distance := PackedFloat32Array()
	var half_width := 0.0

	func read(source: Dictionary, chainage: float) -> bool:
		half_width = float(source.get("width_m", 0.0)) * 0.5
		centres = _read_points(source.get("centerline_enu", []))
		left = _read_points(source.get("left_enu", []))
		right = _read_points(source.get("right_enu", []))
		if not is_finite(half_width) or half_width < 0.25 or centres.size() < 2 \
				or centres.size() != left.size() or centres.size() != right.size():
			return false
		distance.append(chainage)
		for i in range(centres.size()):
			if left[i].distance_squared_to(right[i]) < 0.25:
				return false
			if i > 0:
				var step := centres[i].distance_to(centres[i - 1])
				if step < 0.0001:
					return false
				distance.append(distance[i - 1] + step)
		return true

	func up(i: int) -> Vector3:
		var tangent := centres[mini(i + 1, centres.size() - 1)] - centres[maxi(i - 1, 0)]
		return (right[i] - left[i]).cross(tangent).normalized()

	static func _read_points(values: Variant) -> PackedVector3Array:
		var result := PackedVector3Array()
		if not values is Array:
			return result
		for value: Variant in values:
			if not value is Array or value.size() != 3:
				return PackedVector3Array()
			for coordinate: Variant in value:
				if not (coordinate is float or coordinate is int) or not is_finite(float(coordinate)):
					return PackedVector3Array()
			result.append(_scene(value))
		return result

	static func _scene(point: Array) -> Vector3:
		return Vector3(float(point[0]), float(point[2]), -float(point[1]))


func build(profile: Dictionary, solids: Array, draper: Callable, night: float) -> bool:
	if not stats.is_empty():
		return false
	var source_sections: Dictionary = profile.get("sections", {})
	var sections: Dictionary[String, Stations] = {}
	var chainage := 0.0
	for key: String in SECTION_FINISH:
		if not source_sections.has(key):
			continue
		var section := Stations.new()
		if not section.read(source_sections[key], chainage):
			return false
		sections[key] = section
		chainage = section.distance[-1]
	if not sections.has("arc") or not sections.has("runout"):
		return false

	var pavement := Surface.new()
	var structure := Surface.new()
	var marker := Surface.new()
	var raised_sections: Dictionary = {}
	var role_counts: Dictionary = {}
	var full_face_count := 0
	var west_faces := 0
	for solid: Dictionary in solids:
		var id := str(solid.get("id", ""))
		if not id.begins_with(COLLISION_ID_PREFIX) or owned_ids.has(id):
			return false
		var role := str(solid.get("role", ""))
		var section_key := str(solid.get("section", ""))
		var course: Stations = sections.get(section_key) if role == "deck" else null
		if role == "deck" and course == null:
			return false
		var body := marker if solid.get("skin") == "loopGold" else structure
		if not _build_hull(solid, course, float(SECTION_FINISH.get(section_key, 0.0)), pavement, body):
			return false
		full_face_count += solid["faces"].size()
		role_counts[role] = int(role_counts.get(role, 0)) + 1
		owned_ids[id] = true
		if role == "deck":
			raised_sections[section_key] = true
			if section_key == "west-run-up" or section_key == "west-link":
				west_faces += 2
	if pavement.vertices.is_empty() or not raised_sections.has("arc") or not raised_sections.has("runout"):
		return false
	_extended = raised_sections.has("west-link")

	name = "Surveyed Proving Apron Loop"
	var finish := ShaderMaterial.new()
	finish.shader = DECK_FINISH
	finish.set_shader_parameter("asphalt", ASPHALT)
	finish.set_shader_parameter("asphalt_normal", preload("res://world/surface_textures/asphalt-normal.webp"))
	finish.set_shader_parameter("asphalt_roughness", ASPHALT_ROUGHNESS)
	finish.set_shader_parameter("night_amount", night)
	_attach_mesh("Collision deck running surface", pavement.mesh(finish))
	var metal := Frames.material(night)
	if not structure.vertices.is_empty():
		_attach_mesh("Deck edges, foundations and supports", structure.mesh(metal))
	if not marker.vertices.is_empty():
		_attach_mesh("Surveyed amber crown marker", marker.mesh(metal))
	var trim := _build_girders(sections, solids, metal, int(source_sections.get("return", {}).get("terrain_from_index", 0)))
	var terrain_faces := 0
	if sections.has("return"):
		var return_source: Dictionary = source_sections["return"]
		var course: Stations = sections["return"]
		var first := int(return_source.get("terrain_from_index", course.centres.size() if raised_sections.has("return") else 0))
		var last := int(return_source.get("terrain_through_index", course.centres.size() - 1))
		var joins_deck := first > 0 or (first == 0 and raised_sections.has("west-link"))
		var transition := _join_lift(course, first, 16.0) if joins_deck and first < last else Callable()
		terrain_faces = _build_terrain_ribbon(course, first, last, draper, finish, "return", transition)
	var arc_source: Dictionary = source_sections["arc"]
	var deck_begin := int(arc_source.get("first_collision_station_index", 0))
	var apron_join_faces := 0
	if deck_begin > 0:
		var course: Stations = sections["arc"]
		if deck_begin >= course.centres.size():
			return false
		var transition := _join_lift(course, deck_begin, course.distance[0] - course.distance[deck_begin])
		apron_join_faces = _build_terrain_ribbon(course, 0, deck_begin, draper, finish, "arc", transition)
	var approach_faces := 0
	if sections.has("approach"):
		var approach_source: Dictionary = source_sections["approach"]
		var course: Stations = sections["approach"]
		var first := int(approach_source.get("terrain_from_index", course.centres.size() if raised_sections.has("approach") else 0))
		var last := int(approach_source.get("terrain_through_index", course.centres.size() - 1))
		var guide := finish.duplicate() as ShaderMaterial
		guide.set_shader_parameter("paint_only", true)
		approach_faces = _build_terrain_ribbon(course, first, last, draper, guide, "approach")
	var east_faces := 0
	for key: String in ["east-link", "east-run-up"]:
		if sections.has(key):
			var course := sections[key]
			east_faces += _build_terrain_ribbon(course, 0, course.centres.size() - 1, draper, finish, key)
	var pavement_faces := floori(pavement.vertices.size() / 3.0)
	var structure_faces := floori((structure.vertices.size() + marker.vertices.size()) / 3.0)
	stats = {
		"id": "proving-apron-grand-loop",
		"collision_hulls": owned_ids.size(),
		"collision_roles": role_counts,
		"pavement_triangles": pavement_faces,
		"structure_triangles": structure_faces,
		"edge_segments": trim.girder_segments,
		"diagonals": trim.diagonals,
		"detail_triangles": trim.vertices.size() / 3,
		"covered_seam_triangles": full_face_count - pavement_faces - structure_faces,
		"terrain_return_triangles": terrain_faces,
		"approach_guide_triangles": approach_faces,
		"apron_join_triangles": apron_join_faces,
		"east_approach_triangles": east_faces,
		"west_approach_triangles": west_faces,
		"sections": sections.keys(),
	}
	return true


# Keep the two long acceleration viaducts lean. Their supports already extend to
# the measured deck, so only the built loop and braking section need undertrusses.
func _build_girders(sections: Dictionary, solids: Array, steel: Material, raised_return: int) -> Frames.Batch:
	var trim := Frames.Batch.new()
	for key: String in ["arc", "runout", "west-run-up", "west-link", "return"]:
		if not sections.has(key):
			continue
		var track: Stations = sections[key]
		var up := PackedVector3Array()
		var last := raised_return if key == "return" else track.centres.size() - 1
		if last < 1 or last >= track.centres.size():
			continue
		for i in range(last + 1):
			up.append(Vector3.UP if i == 0 or i == last else track.up(i))
		Frames.girders(trim, track.left, track.right, up, 0, last, 0,
			last if key == "arc" else 0, Frames.GOLD, true, key != "arc" and key != "runout")
	# Face the arriving driver on each straight. All trim is outside the
	# seven-metre half-deck. The opening over the track remains unobstructed.
	for key: String in ["arc", "runout"]:
		var course: Stations = sections[key]
		var east := key == "arc"
		var station := course.centres[0] if east else course.centres[-1]
		_approach_markers(trim, station, course.half_width, 1.0 if east else -1.0)
	for solid: Dictionary in solids:
		var id := str(solid.id)
		if not id.begins_with("proving-loop-arc-crown-"):
			continue
		var center := Stations._scene(solid.center)
		if id.ends_with("-post"):
			_mast_trim(trim, center, Stations._scene(solid.half).abs())
		elif "-strut-" in id:
			_wind_bracing(trim, center, Stations._read_points(solid.vertices))
	trim.attach(self, "Grand Loop light rails and truss", steel)
	return trim


# Carry Cathedral's paired illuminated steel uprights up the existing crown
# posts. Position both faces from their surveyed bounds so either approach reads.
func _approach_markers(batch: Frames.Batch, origin: Vector3, half_width: float, face: float) -> void:
	var steel := Frames.tint(Frames.Part.STEEL)
	for side: float in [-1.0, 1.0]:
		var outward := Vector3.BACK * side
		var forward := Vector3.RIGHT * face
		var color := Frames.GOLD if side > 0.0 else Frames.CYAN
		var post := origin + outward * (half_width + 0.32)
		batch.box(post + Vector3.UP * 2.81, Vector3.RIGHT * 0.44, Vector3.UP * 3.25, Vector3.BACK * 0.31, steel)
		batch.box(post + Vector3.UP * 2.98 + forward * 0.46, Vector3.RIGHT * 0.03, Vector3.UP * 2.77,
			Vector3.BACK * 0.16, Frames.tint(Frames.Part.LIGHT, color))
		var plate := post + outward * 3.74 + Vector3.UP * 4.98
		var sign := plate + forward * 0.21
		var high := Vector3.UP * 1.05
		var wide := Vector3.BACK * 3.46
		batch.box(plate, Vector3.RIGHT * 0.18, high, wide, steel)
		batch.quad(sign + high - wide, sign - high - wide, sign + high + wide, sign - high + wide,
			Frames.tint(Frames.Part.PANEL, color))
		Frames.lettering(self, sign, face, "PROVING APRON", "GRAND LOOP", color, 2.00)


static func _mast_trim(batch: Frames.Batch, center: Vector3, half: Vector3) -> void:
	var gold := Frames.tint(Frames.Part.LIGHT)
	# The tall masts originally had only side trim. Recess a luminous
	# segmented bank in each of the two faces visible on the long straights.
	for sign_x: float in [-1.0, 1.0]:
		var outer := center + Vector3.RIGHT * (half.x + 0.04) * sign_x
		var bays := maxi(1, roundi(half.y * 2.0 / 16.0))
		var step := half.y * 2.0 / bays
		for i in bays:
			var axis := outer + Vector3.UP * ((i + 0.5) * step - half.y)
			var lamp := Frames.tint(Frames.Part.LIGHT, Frames.VIOLET if i % 5 == 0 else Frames.GOLD)
			var rail := Vector3.BACK * (half.z - 0.34)
			var segment := Vector3.UP * (step * 0.438)
			for side: float in [-1.0, 1.0]:
				var base := axis + rail * side
				var edge := Vector3.BACK * 0.21
				batch.quad(base - segment - edge, base + segment - edge,
					base - segment + edge, base + segment + edge, lamp)
			var joint := axis - Vector3.UP * (step * 0.5)
			batch.box(joint, Vector3.RIGHT * 0.11, Vector3.UP * 0.22, Vector3.BACK * half.z, Frames.tint(Frames.Part.STEEL))
	for sign_z: float in [-1.0, 1.0]:
		var face := center + Vector3.BACK * (half.z + 0.045) * sign_z
		for sign_x: float in [-1.0, 1.0]:
			var rib := face + Vector3.RIGHT * (half.x - 0.36) * sign_x
			var low := rib - Vector3.UP * (half.y - 0.15)
			var high := rib + Vector3.UP * half.y
			var span := Vector3.RIGHT * 0.18
			batch.quad(low - span, low + span, high - span, high + span, gold)


static func _wind_bracing(batch: Frames.Batch, center: Vector3, offsets: PackedVector3Array) -> void:
	# The original sloping strut's two end centroids bound every tie. The
	# upper end lands on the central post, the lower end is over its shoe.
	var foot := Vector3.ZERO
	var head := Vector3.ZERO
	for offset in offsets:
		if offset.y < 0.0:
			foot += offset
		else:
			head += offset
	foot = center + foot * 0.25
	head = center + head * 0.25
	var steel := Frames.tint(Frames.Part.STEEL)
	var thickness := Vector3.UP * 0.28
	var count := maxi(1, roundi((head.y - foot.y) / 15.0))
	for i in range(count):
		var base := foot.lerp(head, float(i) / count)
		var top := foot.lerp(head, float(i + 1) / count)
		if absf(top.x - head.x) <= 1.70:
			break
		var post := Vector3(head.x, base.y, head.z)
		var knee := Vector3(head.x, top.y, head.z)
		batch.quad(knee - thickness, knee + thickness, top - thickness, top + thickness, steel)
		var a := post if i % 2 == 0 else base
		var b := top if i % 2 == 0 else knee
		batch.quad(a - thickness, a + thickness, b - thickness, b + thickness, steel)


func _build_hull(solid: Dictionary, section: Stations, finish: float,
		pavement: Surface, structure: Surface) -> bool:
	var vertices := Stations._read_points(solid.get("vertices", []))
	var centre_values := Stations._read_points([solid.get("center", [])])
	var faces: Array = solid.get("faces", [])
	if vertices.size() < 4 or centre_values.size() != 1 or faces.is_empty():
		return false
	var origin := centre_values[0]
	var inner := Vector3.ZERO
	for offset in vertices:
		inner += offset
	inner /= float(vertices.size())
	var tint := Frames.hull_tint(str(solid.get("skin", "")))
	var pavement_tint := Color(0.0, 1.0, 1.0, finish)
	var coordinates := PackedVector2Array()
	coordinates.resize(vertices.size())
	var track_up := Vector3.ZERO
	var core := {}
	if section != null:
		var station := int(solid.get("station_index", -1))
		if station < 0 or station >= section.centres.size() - 1:
			return false
		track_up = section.up(station)
		pavement_tint.r = section.half_width / 16.0
		core = _running_corners(vertices, origin, section, station)
		if core.size() != 4:
			return false
		for corner: int in core:
			coordinates[corner] = core[corner]
	var running_faces := 0
	for face: Variant in faces:
		if not face is Array or face.size() != 3:
			return false
		var a := int(face[0])
		var b := int(face[1])
		var c := int(face[2])
		if mini(a, mini(b, c)) < 0 or maxi(a, maxi(b, c)) >= vertices.size():
			return false
		var normal := (vertices[b] - vertices[a]).cross(vertices[c] - vertices[a]).normalized()
		if normal.is_zero_approx():
			return false
		if normal.dot((vertices[a] + vertices[b] + vertices[c]) / 3.0 - inner) < 0.0:
			var swap := b
			b = c
			c = swap
			normal = -normal
		var on_running_plane := normal.dot(track_up) > 0.60
		var top := core.has(a) and core.has(b) and core.has(c)
		# Collision caps feather into the adjacent cells below the four running corners.
		# The top already closes continuously over them, so keep the contact faces only.
		if on_running_plane and not top:
			continue
		if top:
			running_faces += 1
		var target := pavement if top else structure
		target.add_face(
			PackedVector3Array([origin + vertices[a], origin + vertices[b], origin + vertices[c]]),
			PackedVector2Array([coordinates[a], coordinates[b], coordinates[c]]),
			normal, pavement_tint if top else tint)
	return section == null or running_faces == 2


func _running_corners(vertices: PackedVector3Array, origin: Vector3, section: Stations, first: int) -> Dictionary:
	var result := {}
	for station in [first, first + 1]:
		for side in [-1.0, 1.0]:
			var corner: Vector3 = section.left[station] if side < 0.0 else section.right[station]
			var best := 0.002 * 0.002
			var found := -1
			for i in range(vertices.size()):
				var difference := corner.distance_squared_to(origin + vertices[i])
				if difference < best:
					best = difference
					found = i
			if found >= 0:
				result[found] = Vector2(side * section.half_width, section.distance[station])
	return result


func _join_lift(course: Stations, join: int, blend_distance: float) -> Callable:
	var join_station := course.distance[join]
	var left_y := course.left[join].y
	var right_y := course.right[join].y
	var half_width := course.half_width
	return func(section_point: Vector4, ground_height: float) -> float:
		var offset := clampf((section_point.w - join_station) / blend_distance, 0.0, 1.0)
		var lateral := clampf(section_point.z / (2.0 * half_width) + 0.5, 0.0, 1.0)
		var join_height := lerpf(right_y, left_y, lateral)
		if _extended:
			var edge := clampf(join_height - ground_height, JOIN_LIFT_M, APPROACH_LIFT_M)
			return lerpf(edge, APPROACH_LIFT_M, smoothstep(0.0, 1.0, offset))
		return lerpf(maxf(join_height - ground_height, 0.006), ROAD_LIFT_M, smoothstep(0.0, 1.0, offset))


func _build_terrain_ribbon(course: Stations, first: int, last: int, draper: Callable,
		material: Material, key: String, transition := Callable()) -> int:
	if not draper.is_valid() or first < 0 or last >= course.centres.size() or first >= last:
		return 0
	var approach := key == "approach"
	var lift := ROAD_LIFT_M
	if _extended:
		lift = JOIN_LIFT_M if key in ["east-link", "east-run-up"] else APPROACH_LIFT_M
	var ribbon: Variant = draper.call(lift)
	ribbon.surface_offset = transition
	var tint := Color(course.half_width / 16.0, 1.0, 1.0, SECTION_FINISH[key])
	for i in range(first, last):
		var corners: Array[Vector3] = [course.right[i], course.right[i + 1], course.left[i + 1], course.left[i]]
		ribbon.add_section(corners, course.half_width, course.distance[i], course.distance[i + 1], tint)
	if ribbon.points.is_empty():
		return 0
	var label := "Terrain-draped pavement at %s" % key
	_attach_mesh("Surveyed apron guide paint" if approach else label, ribbon.make_mesh(material))
	return floori(ribbon.points.size() / 3.0)


func _attach_mesh(title: String, mesh: ArrayMesh) -> void:
	var instance := MeshInstance3D.new()
	instance.name = title
	instance.mesh = mesh
	add_child(instance)
