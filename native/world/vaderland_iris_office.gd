class_name VaderlandIrisOffice
extends Node3D
## The surveyed GLBs use Godot's up-axis already. This node only presents the
## interior and resident Arthur; the authoritative solver owns all contact.

const OFFICE: PackedScene = preload("res://world/office_assets/vaderland-rotating-office-5f58eb7.glb")
const ARTHUR: PackedScene = preload("res://world/office_assets/arthur-finch.glb")
const IrisTumble = preload("res://world/vaderland_iris_tumble.gd")
const PERIOD := 12.0
const LINER_RADIUS := 14.84
const VISIBLE_RANGE := 245.0
const ARTHUR_RANGE := 85.0
const CLIPPED := {
	"office-foundation-1": true, "office-foundation--1": true,
	"office-saddle-0--1": true, "office-saddle-0-1": true,
	"office-saddle-1--1": true, "office-saddle-1-1": true,
	"records-office-roof": true, "office-north-wing": true,
	"records-glass--338.84": true, "records-end-wall": true,
	"annex-fold--1-1": true, "annex-fold--1-0": true,
}
const FLOOR_KNOTS := [
	Vector2(-0.485551, 0.007946), Vector2(0.242808, 0.001987),
	Vector2(0.970583, 0.031773), Vector2(1.696019, 0.097235), Vector2(2.417369, 0.198213),
]
const STOP_POINTS := [Vector2(-0.58, 1.19), Vector2(0.59, 1.19), Vector2(-1.79, 0.50)]
const STOP_YAW := [0.31, -0.17, 1.43]
const STOP_WORK := [&"type", &"analyse", &"inspect"]
const INITIAL_DWELL := 4.5
const VISIT_SECONDS := 8.678775079476917
const DESK_TOP := 0.50839
const JOINTS := [
	&"head", &"thigh.L", &"thigh.R", &"shin.L", &"shin.R", &"upper_arm.L", &"upper_arm.R",
	&"forearm.L", &"forearm.R",
]
const LINER_SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform vec4 formed_alloy : source_color = vec4(0.266667, 0.313725, 0.356863, 1.0);
varying vec3 liner_position;
void vertex() {
	liner_position = VERTEX;
}
void fragment() {
	float angle = atan(liner_position.z, liner_position.y);
	float panel = angle * 2.546479;
	float joint = abs(fract(panel + 0.5) - 0.5);
	float wall_joint = 1.0 - smoothstep(0.012, 0.022 + min(0.12, fwidth(panel)), joint);
	float end_joint = 1.0 - smoothstep(0.035, 0.07 + min(0.21, fwidth(liner_position.x)),
		abs(fract(liner_position.x / 9.6 + 0.5) - 0.5) * 9.6);
	float brush = 0.5 + 0.5 * sin(liner_position.x * 89.0 + 1.7 * sin(liner_position.x * 11.2)
		+ 0.8 * sin(angle * 57.0));
	brush = mix(0.5, brush, 1.0 - smoothstep(0.025, 0.15, fwidth(liner_position.x)));
	ALBEDO = formed_alloy.rgb * mix(0.81, 1.16, smoothstep(-0.4, 0.4, sin(angle * 2.0 + 0.8)))
		* (0.973 + 0.054 * brush) * (1.0 - 0.38 * max(wall_joint, end_joint));
	METALLIC = 0.68;
	ROUGHNESS = 0.47;
}
"""

var _rotor: Node3D
var view_camera: Camera3D
var _room: Node3D
var _arthur: Node3D
var _rig: Skeleton3D
var _clip_planes: Array[Plane] = []
var _joints: Array[int] = []
var _rest: Array[Quaternion] = []
var _attachments: Array[BoneAttachment3D] = []
var _soles: Array[Dictionary] = []
var _routes: Dictionary = {}
var _seed := 0x41525448
var _seconds := 0.0
var _last_actor_seconds := -1.0
var _lights: Array[OmniLight3D] = []
var _motion := IrisTumble.new(LINER_RADIUS, PERIOD)
var _tumbling := true


func build(world: Dictionary) -> bool:
	var annex: Dictionary = world.get("vaderland", {}).get("operations", {}).get("annex", {})
	var center: Array = annex.get("center", [])
	var inside: Array = annex.get("inside_m", [])
	if _rotor != null or center.size() != 3 or inside.size() != 2:
		return false
	if inside != [60.0, 29.84] or not is_equal_approx(float(annex.get("clear_bore_radius_m", 0.0)), 11.0):
		return false
	var furnished := OFFICE.instantiate() as Node3D
	var resident := ARTHUR.instantiate() as Node3D
	var liner := furnished.find_child("Cylinder_Canonical_Deck", true, false) as MeshInstance3D
	var skeletons := resident.find_children("*", "Skeleton3D", true, false)
	if liner == null or skeletons.size() != 1:
		furnished.free()
		resident.free()
		return false
	_rig = skeletons[0]
	for attachment: BoneAttachment3D in resident.find_children("*", "BoneAttachment3D", true, false):
		_attachments.append(attachment)
	for joint: StringName in JOINTS:
		var index := _rig.find_bone(joint)
		if index < 0:
			furnished.free()
			resident.free()
			return false
		_joints.append(index)
		_rest.append(_rig.get_bone_pose_rotation(index))
	for suffix: String in ["L", "R"]:
		var sole := resident.find_child("Arthur_%s_DarkRubberSole" % suffix, true, false) as MeshInstance3D
		if sole == null or sole.mesh == null:
			furnished.free()
			resident.free()
			return false
		_soles.append({
			"node": sole, "vertices": sole.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX],
		})
	name = "Arthur's rotating office"
	position = Vector3(float(center[0]), float(center[2]), -float(center[1]))
	_seed = int(world.get("seed", _seed))
	_rotor = Node3D.new()
	_rotor.name = "Furnished shell on the longitudinal axle"
	add_child(_rotor)
	_rotor.add_child(furnished)
	var alloy := Shader.new()
	alloy.code = LINER_SHADER
	var finish := ShaderMaterial.new()
	finish.shader = alloy
	liner.set_surface_override_material(0, finish)
	_room = Node3D.new()
	_room.name = "Arthur Finch Compliance and Records"
	var station_angle := deg_to_rad(105.0)
	_room.position = Vector3(17.0, -LINER_RADIUS * cos(station_angle), LINER_RADIUS * sin(station_angle))
	_room.rotation.x = -station_angle
	_rotor.add_child(_room)
	_arthur = Node3D.new()
	_arthur.name = "Arthur Finch rounds"
	_room.add_child(_arthur)
	resident.position.y = -0.006
	_arthur.add_child(resident)
	_build_routes()
	_build_workstations()
	_build_truss_lights()
	_build_clip_planes()
	# Match the original office's initial pose even before the first camera tick.
	if is_inside_tree():
		_update_actor()
	hide()
	return true


func _process(_delta: float) -> void:
	if _rotor == null:
		return
	var camera := view_camera if is_instance_valid(view_camera) else get_viewport().get_camera_3d()
	if camera != null:
		update_view(camera.global_position)


func update_view(eye: Vector3) -> void:
	if _rotor == null:
		return
	visible = eye.distance_squared_to(global_position) < VISIBLE_RANGE * VISIBLE_RANGE
	if not visible:
		return
	var subject := to_global(_motion.centre) if _tumbling else _room.global_position
	_arthur.visible = eye.distance_squared_to(subject) < ARTHUR_RANGE * ARTHUR_RANGE
	for lamp in _lights:
		lamp.visible = eye.distance_squared_to(lamp.global_position) < 10000.0
	_update_actor()


func set_simulation_time(seconds: float) -> void:
	if _rotor == null or not is_finite(seconds):
		return
	_seconds = seconds
	_rotor.rotation.x = office_angle(seconds)
	_motion.sample(seconds)
	if visible:
		_update_actor()


static func office_angle(seconds: float) -> float:
	return fposmod(seconds, PERIOD) * TAU / PERIOD


func set_tumbling(active: bool) -> void:
	if _tumbling == active or _arthur == null:
		return
	_tumbling = active
	_last_actor_seconds = -INF
	if active:
		for i in _joints.size():
			_rig.set_bone_pose_rotation(_joints[i], _rest[i])
		_rig.force_update_all_bone_transforms()
		for attachment in _attachments:
			attachment.on_skeleton_update()
	_update_actor()


func arthur_view() -> Dictionary:
	if _room == null:
		return {}
	if _tumbling:
		var centre := _motion.centre
		var eye := to_global(Vector3(centre.x + 3.9, centre.y * 0.95, centre.z * 0.95))
		update_view(eye)
		return {"eye": eye, "aim": to_global(centre), "up": Vector3.UP}
	# Follow the original compliance desk around the axle. The old records
	# camera is outside the liner and faces away from the moving department.
	var point: Vector2 = sample_arthur(_seconds).point
	var focus := Vector3(point.x, arthur_floor(point.y) + 0.84, -point.y)
	var desk_eye := _room.to_global(Vector3(1.25, 1.54, 1.20))
	update_view(desk_eye)
	return {
		"eye": desk_eye,
		"aim": _room.to_global(focus),
		"up": _room.global_basis.y,
	}


static func _ease(value: float) -> float:
	var t := clampf(value, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func arthur_floor(y: float) -> float:
	for i in range(1, FLOOR_KNOTS.size()):
		var a: Vector2 = FLOOR_KNOTS[i - 1]
		var b: Vector2 = FLOOR_KNOTS[i]
		if y <= b.x:
			return lerpf(a.y, b.y, clampf((y - a.x) / (b.x - a.x), 0.0, 1.0))
	return FLOOR_KNOTS[-1].y


func _build_routes() -> void:
	# Exact rounded safe-aisle paths from the canonical browser routine.
	_add_route(0, 1, PackedVector2Array([STOP_POINTS[0], STOP_POINTS[1]]))
	_add_route(0, 2, PackedVector2Array([
		STOP_POINTS[0], Vector2(-1.635022626194734, 1.164902545456161),
		Vector2(-1.670574753505537, 1.159101869583461), Vector2(-1.697253761632679, 1.143602387421522),
		Vector2(-1.715059650576160, 1.118404098970343), Vector2(-1.723992420335981, 1.083507004229926),
		STOP_POINTS[2],
	]))
	_add_route(1, 2, PackedVector2Array([
		STOP_POINTS[1], Vector2(-1.635005487834061, 1.163937028992833),
		Vector2(-1.670565113177658, 1.158558766572839), Vector2(-1.697249477042511, 1.143361008305690),
		Vector2(-1.715058579428618, 1.118343754191385), Vector2(-1.723992420335981, 1.083507004229926),
		STOP_POINTS[2],
	]))


func _add_route(from: int, to: int, path: PackedVector2Array) -> void:
	for ends: Vector2i in [Vector2i(from, to), Vector2i(to, from)]:
		var lengths := PackedFloat64Array([0.0])
		for i in range(1, path.size()):
			lengths.append(lengths[-1] + path[i - 1].distance_to(path[i]))
		_routes[ends] = {"path": path.duplicate(), "lengths": lengths}
		path.reverse()


func _shuffle(round_index: int) -> Array[int]:
	var state := (_seed ^ ((round_index + 1) * 0x9e3779b9)) & 0xffffffff
	if state == 0:
		state = 0x6d2b79f5
	var order: Array[int] = [0, 1, 2]
	for i: int in [2, 1]:
		state = (state ^ (state << 13)) & 0xffffffff
		state ^= state >> 17
		state = (state ^ (state << 5)) & 0xffffffff
		var j := state % (i + 1)
		var old := order[i]
		order[i] = order[j]
		order[j] = old
	return order


func _path_point(path: PackedVector2Array, lengths: PackedFloat64Array, distance: float) -> Vector2:
	var target := clampf(distance, 0.0, lengths[-1])
	for i in range(1, lengths.size()):
		if target <= lengths[i]:
			return path[i - 1].lerp(path[i], inverse_lerp(lengths[i - 1], lengths[i], target))
	return path[-1]


func _at_stop(current: int, activity_time: float, remaining: float) -> Dictionary:
	var point: Vector2 = STOP_POINTS[current]
	return {"point": point, "yaw": STOP_YAW[current], "activity": STOP_WORK[current],
		"distance": 0.0, "effort": 0.0, "activity_time": activity_time,
		"weight": _ease(activity_time / 0.42) * _ease(remaining / 0.42)}


func sample_arthur(seconds: float) -> Dictionary:
	var elapsed := maxf(seconds, 0.0)
	if elapsed < INITIAL_DWELL:
		return _at_stop(0, elapsed, INITIAL_DWELL - elapsed)
	var time := elapsed - INITIAL_DWELL
	var leg := floori(time / VISIT_SECONDS)
	var round_index := floori(leg / 3.0)
	var visit := leg % 3
	var previous := 0 if round_index == 0 else _shuffle(round_index - 1)[2]
	var order := _shuffle(round_index)
	if order[0] == previous:
		var old := order[0]
		order[0] = order[1]
		order[1] = old
	var from: int = order[visit - 1] if visit > 0 else previous
	var to := order[visit]
	var route: Dictionary = _routes[Vector2i(from, to)]
	var path: PackedVector2Array = route.path
	var lengths: PackedFloat64Array = route.lengths
	var walk_time := lengths[-1] / 0.79 + 0.55
	var local := time - leg * VISIT_SECONDS
	if local >= walk_time:
		return _at_stop(to, local - walk_time, VISIT_SECONDS - local)
	var t := local / walk_time
	var distance := lengths[-1] * _ease(t)
	var tangent := _path_point(path, lengths, distance + 0.065) - _path_point(path, lengths, distance - 0.065)
	var turn_to := tangent.angle() + PI * 0.5
	var depart := lerp_angle(STOP_YAW[from], turn_to, _ease(t / 0.28))
	return {"point": _path_point(path, lengths, distance),
		"yaw": lerp_angle(depart, STOP_YAW[to], _ease((t - 0.72) / 0.28)),
		"activity": &"walk", "distance": distance, "effort": _ease(t / 0.18) * _ease((1.0 - t) / 0.21),
		"activity_time": local, "weight": 0.0}


func _update_actor() -> void:
	if not _arthur.visible or _last_actor_seconds == _seconds:
		return
	if _tumbling:
		# Undo the rotating desk parent for the single shared character. His
		# centre and roll live in the fixed axle frame, with feet 0.63 m below.
		var facing := Basis(Vector3.RIGHT, _motion.roll) * Basis(Vector3.UP, PI * 0.5)
		var feet := _motion.centre - facing.y * (IrisTumble.CENTRE_HEIGHT - 0.006)
		var axle_pose := Transform3D(facing, feet)
		_arthur.transform = (_rotor.transform * _room.transform).affine_inverse() * axle_pose
		_last_actor_seconds = _seconds
		return
	var sample := sample_arthur(_seconds)
	var point: Vector2 = sample.point
	var t: float = sample.activity_time
	var swing := sin(float(sample.distance) * TAU / 0.68) * float(sample.effort)
	var work: float = sample.weight
	var typing: bool = sample.activity == &"type"
	var analysing: bool = sample.activity == &"analyse"
	_arthur.position = Vector3(point.x, arthur_floor(point.y), -point.y)
	_arthur.rotation = Vector3(0.0, sample.yaw, 0.0)
	var angles := [
		work * (0.15 if typing else (0.035 if analysing else 0.22)) + sin(maxf(0.0, _seconds) * 1.2) * 0.019,
		swing * 0.31, -swing * 0.31, maxf(0.0, -swing) * 0.19, maxf(0.0, swing) * 0.19,
		-swing * 0.27 + work * (-0.56 if typing else (-0.36 if analysing else -0.25)),
		swing * 0.27 + work * (-0.57 if typing else (-0.51 if analysing else -0.12)),
		work * (-0.35 - 0.08 * sin(t * 8.1) if typing else (-0.14 if analysing else -0.59)),
		work * (-0.32 + 0.08 * sin(t * 7.4) if typing else (-0.37 - 0.08 * sin(t * 2.8) if analysing else -0.10)),
	]
	for i in angles.size():
		_rig.set_bone_pose_rotation(_joints[i], _rest[i] * Quaternion(Vector3.RIGHT, angles[i]))
	_rig.force_update_all_bone_transforms()
	# The pinned rig has rigid pieces on attachments. Resolve those transforms
	# before measuring the boot vertices, including an arbitrary clock seek.
	for attachment in _attachments:
		attachment.on_skeleton_update()
	var inverse_room := _room.global_transform.affine_inverse()
	var correction := -INF
	for sole: Dictionary in _soles:
		var sole_in_room: Transform3D = inverse_room * sole.node.global_transform
		for vertex: Vector3 in sole.vertices:
			var tip := sole_in_room * vertex
			correction = maxf(correction, arthur_floor(-tip.z) - tip.y)
	_arthur.position.y += correction + 0.001
	_last_actor_seconds = _seconds


func _build_clip_planes() -> void:
	_clip_planes = [Plane(Vector3.RIGHT, 28.8), Plane(Vector3.LEFT, 28.8)]
	var apothem := 14.855 * cos(PI / 128.0)
	for i in 128:
		var angle := TAU * (float(i) + 0.5) / 128.0
		_clip_planes.append(Plane(Vector3(0.0, sin(angle), -cos(angle)), apothem))


func clips_structure(id: String) -> bool:
	return _rotor != null and CLIPPED.has(id)


func clip_triangle(a: Vector3, b: Vector3, c: Vector3) -> PackedVector3Array:
	var output := PackedVector3Array()
	var polygon := PackedVector3Array([a - position, b - position, c - position])
	# Partition the retained triangles along the original 128-facet bore. Geometry
	# outside the limited office length and radius stays in every render pass.
	for plane in _clip_planes:
		var distances := PackedFloat32Array()
		var outside := 0
		for vertex in polygon:
			var distance := plane.distance_to(vertex)
			distances.append(distance)
			outside += int(distance > 0.0)
		if outside == 0:
			continue
		if outside == polygon.size():
			_emit_polygon(output, polygon)
			break
		var inner := PackedVector3Array()
		var outer := PackedVector3Array()
		for i in polygon.size():
			var j := (i + 1) % polygon.size()
			var da := distances[i]
			var db := distances[j]
			var point := polygon[i]
			if da <= 0.0:
				inner.append(point)
			if da >= 0.0:
				outer.append(point)
			if da * db < 0.0:
				var crossing := point.lerp(polygon[j], da / (da - db))
				inner.append(crossing)
				outer.append(crossing)
		_emit_polygon(output, outer)
		polygon = inner
	return output


func _emit_polygon(output: PackedVector3Array, polygon: PackedVector3Array) -> void:
	for i in range(1, polygon.size() - 1):
		output.append(polygon[0] + position)
		output.append(polygon[i] + position)
		output.append(polygon[i + 1] + position)


static func _material(color: Color, metallic := 0.0, roughness := 0.66,
		emissive := Color.BLACK, energy := 0.0) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.metallic = metallic
	material.roughness = roughness
	if energy > 0.0:
		material.emission_enabled = true
		material.emission = emissive
		material.emission_energy_multiplier = energy
	return material


static func _desk_item(rows: Dictionary, finish: String, x: float, y: float, z: float,
		width: float, length: float, height: float) -> void:
	if not rows.has(finish):
		rows[finish] = []
	rows[finish].append(Transform3D(Basis.from_scale(Vector3(width, height, length)), Vector3(x, DESK_TOP + z, -y)))


static func _rounded_housing(bevel: float, taper := 0.0) -> ArrayMesh:
	var template := BoxMesh.new()
	template.subdivide_width = 6
	template.subdivide_height = 6
	template.subdivide_depth = 6
	var arrays := template.get_mesh_arrays()
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var limit := 0.5 - bevel
	for i in points.size():
		# The authored desk shape uses the original room's east/north/up axes.
		var original := Vector3(points[i].x, -points[i].z, points[i].y)
		var core := original.clamp(Vector3.ONE * -limit, Vector3.ONE * limit)
		var edge := (original - core).normalized()
		var fitted := core + edge * bevel
		var scale := 1.0 - taper * (fitted.y + 0.5)
		var slope := -taper * (fitted.z + 0.5)
		points[i] = Vector3(fitted.x, (fitted.z + 0.5) * scale - 0.5, -fitted.y)
		edge = Vector3(edge.x, edge.y - slope * edge.z / scale, edge.z / scale).normalized()
		normals[i] = Vector3(edge.x, edge.z, -edge.y)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = null
	var housing := ArrayMesh.new()
	housing.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return housing


func _build_workstations() -> void:
	var rows := {}
	# Same measured positions as the browser's two workstations and records desk.
	for prop in [
		["ivory", -.145, -.352, .134, .365, .224, .268],
		["keys", -.145, -.233, .146, .299, .023, .196],
		["glass", -.145, -.218, .145, .264, .012, .158],
		["keyboard", -.61, .423, .0385, .442, .168, .063],
		["keys", -.496, .508, .037, .138, .009, .009],
		["keys", -.407, .477, .046, .012, .045, .008],
		["frame", .324, -.292, .013, .170, .130, .026],
		["frame", .324, -.305, .116, .033, .036, .210],
		["frame", .324, -.282, .282, .438, .038, .215],
		["screen", .324, -.258, .282, .404, .015, .183],
		["frame", .59, .408, .012, .411, .156, .024],
		["frame", .947, -.225, .122, .141, .173, .244],
		["blue", .984, -.129, .205, .016, .006, .013],
		["paper", -.255, .424, .001, .158, .086, .002],
		["yellow", .952, .296, .025, .074, .080, .050],
		["yellow", .952, .317, .061, .048, .047, .048],
		["orange", .952, .344, .056, .040, .024, .015],
	]:
		_desk_item(rows, prop[0], prop[1], prop[2], prop[3], prop[4], prop[5], prop[6])
	for row in 4:
		_desk_item(rows, "pixels", -.17 + row * .008, -.209, .109 + row * .025, .154 - row * .014, .006, .005)
		_desk_item(rows, "blue", .266 + row * .018, -.246, .226 + row * .029, .147 - row * .012, .005, .0045)
		_desk_item(rows, "keys", .947, -.135, .041 + row * .034, .098, .009, .008)
		for column in 11:
			_desk_item(rows, "keys", -.81 + column * .031, .375 + row * .023, .0686 - row * .0034, .025, .017, .008)
	for row in 3:
		for column in 12:
			_desk_item(rows, "blue", .406 + column * .032, .364 + row * .025, .026, .019, .012, .004)
	for i in 5:
		_desk_item(rows, "keys", .035, -.411 + i * .022, .201, .008, .011, .058)
	for x in [-.77, -.45]:
		_desk_item(rows, "keys", x, .361, .007, .045, .022, .014)
		_desk_item(rows, "keys", x, .488, .0035, .045, .022, .007)
	for x in [.934, .970]:
		_desk_item(rows, "dark", x, .331, .067, .009, .008, .010)
	var glyphs := {"A":"010101111101101", "C":"011100100100011", "T":"111010010010010", "I":"111010010010111",
		"O":"010101101101010", "N":"101111111111101", "D":"110101101101110", "E":"111100110100111",
		"F":"111100110100100", "R":"110101110101101"}
	var words := ["ACTION", "DEFERRED"]
	for line in words.size():
		var word: String = words[line]
		for letter in word.length():
			var pattern: String = glyphs[word[letter]]
			for dot in 15:
				if pattern[dot] == "1":
					_desk_item(rows, "keys", -.255 + (letter * 4 + dot % 3 - word.length() * 2 + .7) * .0044,
						.399 + line * .026 + floorf(dot / 3.0) * .0044, .0023, .0037, .0037, .0006)
	var materials := {
		"ivory": _material(Color("#aea38b")), "keyboard": _material(Color("#aea38b")),
		"keys": _material(Color("#544e45")), "frame": _material(Color("#20292f"), .59, .47),
		"glass": _material(Color("#1a3740"), 0.0, .36, Color("#18513d"), .48),
		"pixels": _material(Color("#638d78"), 0.0, .66, Color("#50765e"), .44),
		"screen": _material(Color("#152b3b"), 0.0, .35, Color("#12374e"), .53),
		"blue": _material(Color("#618999"), 0.0, .66, Color("#376b87"), .68),
		"paper": _material(Color("#d4c5a6"), 0.0, .99), "yellow": _material(Color("#eebc2b"), 0.0, .51),
		"orange": _material(Color("#c66c27"), 0.0, .57), "dark": _material(Color("#242525"), 0.0, .56),
	}
	var props := Node3D.new()
	props.name = "Arthur's retro and current desktop stations"
	_room.add_child(props)
	var bead := SphereMesh.new()
	bead.radial_segments = 12
	bead.rings = 8
	var box := BoxMesh.new()
	var bezel := _rounded_housing(.095)
	var forms := {"ivory": _rounded_housing(.13), "keyboard": _rounded_housing(.09, .397),
		"frame": bezel, "glass": bezel, "screen": bezel, "yellow": bead, "orange": bead, "dark": bead}
	for finish: String in rows:
		var instances := MultiMesh.new()
		instances.transform_format = MultiMesh.TRANSFORM_3D
		instances.mesh = forms.get(finish, box)
		instances.instance_count = rows[finish].size()
		for i in instances.instance_count:
			instances.set_instance_transform(i, rows[finish][i])
		var node := MultiMeshInstance3D.new()
		node.name = "Arthur workstation " + finish
		node.multimesh = instances
		node.material_override = materials[finish]
		node.visibility_range_end = ARTHUR_RANGE
		props.add_child(node)


static func _ring_point(x: float, radius: float, angle: float) -> Vector3:
	return Vector3(x, radius * sin(angle), -radius * cos(angle))


static func _ribbon(surface: SurfaceTool, x: float, width: float, radius: float, start: float, finish: float) -> void:
	for step in 5:
		var a := lerpf(start, finish, step / 5.0)
		var b := lerpf(start, finish, (step + 1) / 5.0)
		var p := _ring_point(x - width / 2.0, radius, a)
		var q := _ring_point(x + width / 2.0, radius, a)
		var r := _ring_point(x - width / 2.0, radius, b)
		var s := _ring_point(x + width / 2.0, radius, b)
		for vertex: Vector3 in [p, r, q, q, r, s]:
			surface.add_vertex(vertex)


func _build_truss_lights() -> void:
	var surfaces: Array[SurfaceTool] = [SurfaceTool.new(), SurfaceTool.new(), SurfaceTool.new()]
	for surface in surfaces:
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rails := [-24.0, -12.0, 0.0, 12.0, 24.0]
	for index in rails.size():
		var offset := .165 if index == 0 else -.165
		var x: float = rails[index] + offset
		for i in 24:
			if (i + 2 * index) % 6 == 5:
				continue
			var channel := 2 if (i + index * 2) % 8 < 2 else 1
			var a := (i + .08) * TAU / 24.0
			var b := (i + .92) * TAU / 24.0
			_ribbon(surfaces[0], x, .144, 14.558, a, b)
			_ribbon(surfaces[channel], x, .061, 14.545, a + .018, b - .018)
	var materials := [
		_material(Color("#58636e"), .78, .33),
		_material(Color("#bc6834"), .48, .37, Color("#ffb468"), 2.35),
		_material(Color("#815337"), .63, .39, Color("#ffb667"), 1.85),
	]
	var layers := ["housing", "amber", "work"]
	for index in surfaces.size():
		materials[index].cull_mode = BaseMaterial3D.CULL_DISABLED
		surfaces[index].generate_normals()
		surfaces[index].set_material(materials[index])
		var mesh := MeshInstance3D.new()
		mesh.name = "Iris truss lighting " + layers[index]
		mesh.mesh = surfaces[index].commit()
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_rotor.add_child(mesh)
	for fixture in [
		[-23.0, .42, 13.1, "#ffb172", 1.32, 12.0], [-12.7, 1.94, 13.1, "#be87ff", 1.12, 13.0],
		[-.8, 3.8, 13.1, "#ffb974", 1.74, 16.0], [10.9, 5.5, 13.1, "#a593ff", 1.24, 14.0],
		[16.1, deg_to_rad(165.0) - .16, 12.3, "#ffc591", .39, 9.0],
		[21.9, deg_to_rad(165.0) + .48, 13.1, "#ffa15c", 1.04, 12.0],
	]:
		var lamp := OmniLight3D.new()
		lamp.name = "Iris practical light"
		lamp.position = _ring_point(fixture[0], fixture[2], fixture[1])
		lamp.light_color = Color(fixture[3])
		lamp.light_energy = fixture[4]
		lamp.omni_range = fixture[5]
		lamp.omni_attenuation = 2.0
		_rotor.add_child(lamp)
		_lights.append(lamp)
