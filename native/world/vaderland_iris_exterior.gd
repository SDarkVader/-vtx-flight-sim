extends Node3D
## Visual finish and solver-driven poses for the surveyed Iris architecture.

const METAL_SHADER := preload("res://world/vaderland_iris_exterior.gdshader")
const GLASS_SHADER := preload("res://world/vaderland_iris_glazing.gdshader")
const CHANNEL_SHADER := preload("res://world/vaderland_iris_channels.gdshader")
const ALLOY := preload("res://world/facade_textures/meridian-metal.webp")
const SLATE := preload("res://world/facade_textures/slate-base.webp")
const DAY_SKY := preload("res://world/facade_textures/sky-day.webp")
const NIGHT_SKY := preload("res://world/environment_textures/sky-night.webp")

enum Finish { CASE, EDGE, SOFFIT, BRASS, BLADE, STONE, VAULT, GLASS }
const PORTAL_SKINS := {"blacksteel": Finish.CASE, "crestsilver": Finish.EDGE,
	"crestgold": Finish.BRASS, "blade": Finish.BLADE, "sandstone": Finish.STONE}
# These two folds can be cut by the separate opt-in office renderer.
const OFFICE_FOLDS := ["annex-fold--1-0", "annex-fold--1-1"]

class Geometry:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colours := PackedColorArray()
	var uv := PackedVector2Array()
	var finish_uv := PackedVector2Array()

	func triangle(a: Vector3, b: Vector3, c: Vector3, centre: Vector3, offset: Vector3,
			finish: int, tint := Color.WHITE) -> void:
		var normal := (b - a).cross(c - a).normalized()
		if normal.length_squared() < 0.01:
			return
		var ordered := [a, c, b] # clockwise winding, with the original outward normal
		var along := PackedFloat32Array()
		for p: Vector3 in ordered:
			var polar := p + offset - centre
			along.append(atan2(polar.y, -polar.z))
		var wrap := maxf(along[0], maxf(along[1], along[2])) - minf(along[0], minf(along[1], along[2])) > PI
		for i in range(ordered.size()):
			var p: Vector3 = ordered[i]
			var relative := p + offset - centre
			var angle := along[i] + (TAU if wrap and along[i] < 0.0 else 0.0)
			vertices.append(p)
			normals.append(normal)
			colours.append(tint)
			uv.append(Vector2(angle * 6.0 / PI,
				(relative.x + Vector2(relative.y, relative.z).length() * 0.38) * 0.88))
			finish_uv.append(Vector2(finish, 0.0))

	func mesh(material: Material) -> ArrayMesh:
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colours
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_TEX_UV2] = finish_uv
		var result := ArrayMesh.new()
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		result.surface_set_material(0, material)
		return result

class DoorFrame:
	var pivot: Node3D
	var door: String
	var travel_rad: float
	var geometry := Geometry.new()

var owned_ids: Dictionary = {}
var stats: Dictionary = {}
var _frames: Dictionary = {}


static func _to_scene(point: Array) -> Vector3:
	return Vector3(float(point[0]), float(point[2]), -float(point[1]))


static func _finish(obstacle: Dictionary) -> int:
	var id := str(obstacle.get("id", ""))
	var skin := str(obstacle.get("skin", ""))
	if obstacle.get("kind") != "mesh" or obstacle.get("source_visual", false):
		return -1
	if id.begins_with("iris-west-") or id.begins_with("iris-east-"):
		return int(PORTAL_SKINS.get(skin, -1))
	if obstacle.has("motion"):
		return -1
	if id.begins_with("entrance-ribbon-") and skin == "crestsilver":
		return Finish.EDGE
	if id.begins_with("entrance-soffit-") and skin == "vault":
		return Finish.SOFFIT
	if id.begins_with("entrance-spandrel-") and skin == "blacksteel":
		return Finish.CASE
	if id.begins_with("records-stair-") and skin == "sandstone":
		return Finish.STONE
	if id.begins_with("barrel-"):
		return Finish.GLASS if skin == "barrelglass" else Finish.VAULT
	if id.begins_with("annex-fold-") and skin == "vault" and id not in OFFICE_FOLDS:
		return Finish.VAULT
	return -1


func build(world: Dictionary, night: float) -> bool:
	if not owned_ids.is_empty():
		return false
	var scene_data: Dictionary = world.get("vaderland", {})
	var annex: Dictionary = scene_data.get("operations", {}).get("annex", {})
	var origin: Array = annex.get("center", [])
	var doors: Array = annex.get("doors", [])
	if origin.size() != 3 or doors.size() != 2:
		return false
	var centre := _to_scene(origin)
	var metal := _material(METAL_SHADER, centre, doors, night)
	metal.set_shader_parameter("alloy", ALLOY)
	metal.set_shader_parameter("slate", SLATE)
	var glazing := _material(GLASS_SHADER, centre, doors, night)
	var shell := Geometry.new()
	var glass := Geometry.new()
	for obstacle: Dictionary in world.get("obstacles", []):
		var finish := _finish(obstacle)
		if finish < 0:
			continue
		var motion: Dictionary = obstacle.get("motion", {})
		var frame: DoorFrame = _door_frame(motion) if not motion.is_empty() else null
		if not motion.is_empty() and frame == null:
			continue
		var offset := frame.pivot.position if frame != null else Vector3.ZERO
		var position := _to_scene(obstacle["center"]) - offset
		var vertices := PackedVector3Array()
		for p: Array in obstacle["vertices"]:
			vertices.append(position + _to_scene(p))
		var batch := glass if finish == Finish.GLASS else shell
		if frame != null:
			batch = frame.geometry
		for face: Array in obstacle["faces"]:
			batch.triangle(vertices[face[0]], vertices[face[1]], vertices[face[2]], centre, offset, finish)
		owned_ids[obstacle["id"]] = true
	if shell.vertices.is_empty():
		return false

	name = "Surveyed Iris exterior and door poses"
	_attach(shell, metal, "Iris graphite shell and formed ribs", self)
	_attach(glass, glazing, "Iris surveyed barrel glazing", self)
	var trim_faces := 0
	# The original trim strips are moving optical details, each on its own authored hinge.
	for trim: Dictionary in scene_data.get("frontage", {}).get("trims", []):
		var motion: Dictionary = trim.get("motion", {})
		var frame: DoorFrame = _frames.get(motion.get("name", ""))
		if frame == null:
			continue
		var offset := frame.pivot.position
		var edge: Array = trim.get("edge", [])
		for i in range(1, edge.size()):
			var a := _to_scene(edge[i - 1][0]) - offset
			var b := _to_scene(edge[i - 1][1]) - offset
			var c := _to_scene(edge[i][1]) - offset
			var d := _to_scene(edge[i][0]) - offset
			frame.geometry.triangle(a, b, c, centre, offset, Finish.BRASS)
			frame.geometry.triangle(a, c, d, centre, offset, Finish.BRASS)
			trim_faces += 2

	var moving_faces := 0
	for frame: DoorFrame in _frames.values():
		_attach(frame.geometry, metal, "Surveyed door alloy and trim", frame.pivot)
		moving_faces += frame.geometry.vertices.size() / 3
	var channels := _channels(doors, centre)
	var lenses := ShaderMaterial.new()
	lenses.shader = CHANNEL_SHADER
	lenses.set_shader_parameter("night_amount", night)
	_attach(channels, lenses, "Iris amber and cyan surveyed channels", self)
	stats = {
		"surveyed_ids": owned_ids.size(), "door_movers": _frames.size(),
		"shell_triangles": shell.vertices.size() / 3, "glazing_triangles": glass.vertices.size() / 3,
		"moving_triangles": moving_faces, "moving_trim_triangles": trim_faces,
		"channel_triangles": channels.vertices.size() / 3,
	}
	return true


func set_door_state(iris: Dictionary) -> void:
	for frame: DoorFrame in _frames.values():
		var amount = iris.get(frame.door, 0.0)
		var open := clampf(float(amount), 0.0, 1.0) if (amount is float or amount is int) and is_finite(float(amount)) else 0.0
		# ENU to Godot reorients about the same X axis, so it commutes with hinge travel.
		frame.pivot.rotation.x = frame.travel_rad * open


func _door_frame(motion: Dictionary) -> DoorFrame:
	var door := str(motion.get("door", ""))
	var key := str(motion.get("name", ""))
	var origin: Array = motion.get("origin", [])
	if (door != "west" and door != "east") or key.is_empty() or origin.size() != 3:
		return null
	if not _frames.has(key):
		var frame := DoorFrame.new()
		frame.pivot = Node3D.new()
		frame.pivot.name = key
		frame.pivot.position = _to_scene(origin)
		frame.door = door
		frame.travel_rad = float(motion["travel_rad"])
		add_child(frame.pivot)
		_frames[key] = frame
	return _frames[key]


static func _material(shader: Shader, centre: Vector3, doors: Array, night: float) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("annex_centre", centre)
	material.set_shader_parameter("portal_range", Vector2(_to_scene(doors[0]["center"]).x, _to_scene(doors[1]["center"]).x))
	material.set_shader_parameter("night_amount", night)
	material.set_shader_parameter("sky_day", DAY_SKY)
	material.set_shader_parameter("sky_night", NIGHT_SKY)
	return material


static func _channel_point(portal: Vector3, side: float, radius: float, angle: float) -> Vector3:
	return Vector3(portal.x + side * 1.064, portal.y + radius * sin(angle), portal.z - radius * cos(angle))


static func _channels(doors: Array, centre: Vector3) -> Geometry:
	var batch := Geometry.new()
	for door: Dictionary in doors:
		var portal := _to_scene(door["center"])
		var side := -1.0 if door["id"] == "west" else 1.0
		# Same channel radius, housing joints, segment count and face offset as browser optics.
		for ring: Array in [[12.38, .145, 40, 40, Color("#ffae51").srgb_to_linear()],
				[17.98, .104, 56, 56, Color("#b98343").srgb_to_linear()],
				[13.90, .19, 44, 10, Color("#74edec").srgb_to_linear()]]:
			var inner := float(ring[0]) - float(ring[1]) * 0.5
			var outer := float(ring[0]) + float(ring[1]) * 0.5
			var step_angle := TAU / float(ring[2])
			var guidance: bool = ring[3] < ring[2]
			for i in range(int(ring[3])):
				var start := float(i) * step_angle + (0.92 if guidance else 0.0)
				for subdivision in range(4):
					var a := start + step_angle * 0.975 * float(subdivision) / 4.0
					var b := a + step_angle * 0.975 / 4.0
					var p0 := _channel_point(portal, side, inner, a)
					var p1 := _channel_point(portal, side, outer, a)
					var p2 := _channel_point(portal, side, outer, b)
					var p3 := _channel_point(portal, side, inner, b)
					batch.triangle(p0, p1, p2, centre, Vector3.ZERO, 1 if guidance else 0, ring[4])
					batch.triangle(p0, p2, p3, centre, Vector3.ZERO, 1 if guidance else 0, ring[4])
	return batch


static func _attach(batch: Geometry, material: Material, label: String, parent: Node3D) -> void:
	if batch.vertices.is_empty():
		return
	var instance := MeshInstance3D.new()
	instance.name = label
	instance.mesh = batch.mesh(material)
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(instance)
