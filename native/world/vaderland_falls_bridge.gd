extends Node3D
## Render-owned finish and lights for the existing Falls Bridge survey.

const Pins = preload("res://world/meridian_footways.gd")
const Surfaces = preload("res://world/vaderland_surfaces.gd")
const BRIDGE_FINISH = preload("res://world/vaderland_falls_bridge.gdshader")
const CUE_FINISH = preload("res://world/vaderland_airfield_lights.gdshader")
const ROAD := "Falls bridge"
const SHAFT_SIDES := 28
const GUIDE_SPACING := 19.0
const POLE_SPACING := 46.0
const POLE_RADIUS := 0.13
const POLE_HEAD_HEIGHT := 8.5

enum Finish { SHAFT, CAP, DECK_FACE, PARAPET, DRIVE_SURFACE }

class SurveyMesh:
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var parts := PackedVector2Array()

	func _triangle(corners: Array[Vector3], directions: Array[Vector3], tint: Color,
			kind: Finish, height: Vector2) -> void:
		var front := (corners[1] - corners[0]).cross(corners[2] - corners[0])
		var order := [0, 2, 1] if front.dot(directions[0] + directions[1] + directions[2]) > 0.0 else [0, 1, 2]
		for index: int in order:
			var p := corners[index]
			positions.append(p)
			normals.append(directions[index])
			colors.append(tint)
			parts.append(Vector2(kind, clampf((p.y - height.x) / height.y, 0.0, 1.0)))

	func _quad(corners: Array[Vector3], directions: Array[Vector3], tint: Color,
			kind: Finish, height: Vector2) -> void:
		_triangle([corners[0], corners[1], corners[2]],
			[directions[0], directions[1], directions[2]], tint, kind, height)
		_triangle([corners[0], corners[2], corners[3]],
			[directions[0], directions[2], directions[3]], tint, kind, height)

	func box(centre: Vector3, half: Vector3, tint: Color, kind: Finish) -> void:
		var points: Array[Vector3] = []
		for point: Vector3 in [Vector3(-1,-1,-1),Vector3(1,-1,-1),Vector3(1,1,-1),Vector3(-1,1,-1),
				Vector3(-1,-1,1),Vector3(1,-1,1),Vector3(1,1,1),Vector3(-1,1,1)]:
			points.append(centre + point * half)
		var height := Vector2(centre.y - half.y, half.y * 2.0)
		for face: Array in [[0,1,2,3,Vector3.FORWARD], [5,4,7,6,Vector3.BACK],
				[4,0,3,7,Vector3.LEFT], [1,5,6,2,Vector3.RIGHT], [3,2,6,7,Vector3.UP],
				[4,5,1,0,Vector3.DOWN]]:
			var n: Vector3 = face[4]
			var finish := Finish.DRIVE_SURFACE if kind == Finish.DECK_FACE and n == Vector3.UP else kind
			_quad([points[face[0]], points[face[1]], points[face[2]], points[face[3]]],
				[n,n,n,n], tint, finish, height)

	func shaft(centre: Vector3, half: Vector3, tint: Color) -> void:
		var top := centre + Vector3.UP * half.y
		var bottom := centre - Vector3.UP * half.y
		var height := Vector2(bottom.y, half.y * 2.0)
		for index in SHAFT_SIDES:
			var a := TAU * float(index) / SHAFT_SIDES
			var b := TAU * float(index + 1) / SHAFT_SIDES
			var u := Vector3(cos(a) * half.x, 0.0, sin(a) * half.z)
			var v := Vector3(cos(b) * half.x, 0.0, sin(b) * half.z)
			var nu := Vector3(cos(a) / half.x, 0.0, sin(a) / half.z).normalized()
			var nv := Vector3(cos(b) / half.x, 0.0, sin(b) / half.z).normalized()
			_quad([bottom + u, top + u, top + v, bottom + v], [nu,nu,nv,nv], tint, Finish.SHAFT, height)
			_triangle([top, top + u, top + v], [Vector3.UP,Vector3.UP,Vector3.UP], tint, Finish.SHAFT, height)
			_triangle([bottom, bottom + v, bottom + u],
				[Vector3.DOWN,Vector3.DOWN,Vector3.DOWN], tint, Finish.SHAFT, height)

	func mesh(material: Material) -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = positions
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_TEX_UV] = parts
		var result := ArrayMesh.new()
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		result.surface_set_material(0, material)
		return result

var owned_ids: Dictionary = {}
var owned_route_name := ROAD
var stats: Dictionary = {}


func build(world: Dictionary, night: float) -> bool:
	if not owned_ids.is_empty() or Pins.WORLD_PINS.get(world.get("id")) != world.get("displayed_world_sha256"):
		return false
	var route: Dictionary = {}
	for candidate: Dictionary in world.get("vaderland", {}).get("routes", []):
		if candidate.get("name") == ROAD:
			route = candidate
			break
	var alignment: Array = route.get("points", [])
	if alignment.size() < 2 or route.get("kind") != "viaduct":
		return false
	var deck_z := float(route["deck_z_m"])
	var first_x := float(alignment.front()[0])
	var last_x := float(alignment.back()[0])
	var north := float(alignment.front()[1])
	var width := float(route["width_m"])
	var length := last_x - first_x
	if length <= 0.0 or width <= 0.0:
		return false
	for point: Array in alignment:
		if not is_equal_approx(float(point[1]), north):
			return false
	var source := {}
	var rails: Array[Dictionary] = []
	var shafts := 0
	var caps := 0
	var deck: Dictionary = {}
	for obstacle: Dictionary in world.get("obstacles", []):
		var id: String = obstacle.get("id", "")
		if not id.begins_with("Falls bridge-"):
			continue
		if id == "Falls bridge-deck-main" and obstacle.get("kind") == "box":
			deck = obstacle
		elif id.begins_with("Falls bridge-edge-") and obstacle.get("kind") == "box":
			rails.append(obstacle)
		elif id.begins_with("Falls bridge-pier-") and obstacle.get("kind") == "cylinder":
			shafts += 1
		elif id.begins_with("Falls bridge-pier-") and id.ends_with("-cap") and obstacle.get("kind") == "box":
			caps += 1
		else:
			return false
		source[id] = obstacle
	if deck.is_empty() or rails.size() != 2 or shafts != 9 or caps != 9 or source.size() != 21:
		return false
	var deck_half: Array = deck["half"]
	if not is_equal_approx(float(deck["center"][2]) + float(deck_half[2]), deck_z):
		return false
	rails.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["center"][1] < b["center"][1])
	var guides := []
	for station in range(floori(length / GUIDE_SPACING) + 1):
		var x := first_x + float(station) * GUIDE_SPACING
		for side in [-1.0, 1.0]:
			var point := Vector3(x, deck_z + 0.12, -(north + float(side) * (width * 0.5 - 0.85)))
			guides.append([point, Color("#b498ff") if side < 0.0 else Color("#ffc16b"), 0.55])
	var heads := []
	var posts: Array[Transform3D] = []
	var pole_count := ceili(length / POLE_SPACING)
	var head_z := deck_z + POLE_HEAD_HEIGHT
	for station in pole_count:
		var authored_x := first_x + float(station) * POLE_SPACING
		for rail: Dictionary in rails:
			var c: Array = rail["center"]
			var h: Array = rail["half"]
			var inner_clearance := absf(float(c[1]) - north) - width * 0.5
			if inner_clearance <= POLE_RADIUS or float(h[1]) <= POLE_RADIUS:
				return false
			var support_clearance := POLE_RADIUS + 0.015
			var x := clampf(authored_x, float(c[0]) - float(h[0]) + support_clearance,
				float(c[0]) + float(h[0]) - support_clearance)
			var bottom := float(c[2]) + float(h[2])
			var rise := head_z - 0.25 - bottom
			if rise <= 0.0:
				return false
			var base := Vector3(x, bottom, -float(c[1]))
			posts.append(Transform3D(Basis.from_scale(Vector3(1.0, rise, 1.0)), base + Vector3.UP * (rise * 0.5)))
			heads.append([Vector3(x, head_z, base.z), Color("#ffc16b"), 0.88])
	var batch := SurveyMesh.new()
	for id: String in source:
		var obstacle: Dictionary = source[id]
		var p: Array = obstacle["center"]
		var h: Array = obstacle["half"]
		var centre := Vector3(p[0], p[2], -float(p[1]))
		var half := Vector3(h[0], h[2], h[1])
		var tint := Color.from_string(str(obstacle.get("color", "")), Color("#68716e")).srgb_to_linear()
		if obstacle["kind"] == "cylinder":
			batch.shaft(centre, half, tint)
		else:
			var part := Finish.DECK_FACE if id == "Falls bridge-deck-main" else (Finish.PARAPET if id.begins_with("Falls bridge-edge-") else Finish.CAP)
			batch.box(centre, half, tint, part)
		owned_ids[id] = true
	name = "Falls Bridge surveyed finish"
	var span := MeshInstance3D.new()
	span.name = "Surveyed deck, parapets, shafts and caps"
	span.mesh = batch.mesh(_finish(Vector3(first_x, last_x, -north), width, night, pole_count))
	add_child(span)
	_add_posts(posts)
	var lens := ShaderMaterial.new()
	lens.shader = CUE_FINISH
	lens.set_shader_parameter("night_amount", clampf(night, 0.0, 1.0))
	_add_lenses("Amber and violet bridge edge guides", guides, lens)
	_add_lenses("Warm Falls Bridge carriageway lamps", heads, lens)
	stats = {
		"collider_records": owned_ids.size(), "shafts": shafts, "caps": caps, "parapets": rails.size(),
		"triangles": batch.positions.size() / 3, "guide_cues": guides.size(), "pole_heads": heads.size(),
		"poles": posts.size(), "integrated_deck_light_pools": heads.size(), "route_m": length,
		"road_width_m": width, "deck_top_m": deck_z, "deck_underside_m": deck_z - 2.0 * float(deck_half[2]),
		"pole_road_clearance_m": absf(float(rails[0]["center"][1]) - north) - width * 0.5 - POLE_RADIUS,
	}
	return true


func _finish(route: Vector3, width: float, night: float, pole_count: int) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = BRIDGE_FINISH
	material.set_shader_parameter("asphalt", Surfaces.PAVING_MAPS["asphalt"])
	material.set_shader_parameter("asphalt_normal", Surfaces.PAVING_MAPS["asphalt_normal"])
	material.set_shader_parameter("asphalt_roughness", Surfaces.PAVING_MAPS["asphalt_roughness"])
	material.set_shader_parameter("route_datum", route)
	material.set_shader_parameter("road_width", width)
	material.set_shader_parameter("night_amount", clampf(night, 0.0, 1.0))
	material.set_shader_parameter("post_count_per_side", pole_count)
	return material


func _add_posts(posts: Array[Transform3D]) -> void:
	var pole := CylinderMesh.new()
	pole.top_radius = 0.08
	pole.bottom_radius = POLE_RADIUS
	pole.height = 1.0
	pole.radial_segments = 6
	pole.rings = 0
	var finish := StandardMaterial3D.new()
	finish.albedo_color = Color("#1d2128")
	finish.metallic = 0.60
	finish.roughness = 0.55
	pole.material = finish
	var mesh := MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_3D
	mesh.mesh = pole
	mesh.instance_count = posts.size()
	for index in posts.size():
		mesh.set_instance_transform(index, posts[index])
	_add_batch("Parapet-supported bridge lamp posts", mesh)


func _add_lenses(label: String, cues: Array, material: Material) -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	quad.material = material
	var mesh := MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_3D
	mesh.use_colors = true
	mesh.use_custom_data = true
	mesh.mesh = quad
	mesh.instance_count = cues.size()
	var bounds := AABB(cues[0][0], Vector3.ZERO)
	for index in cues.size():
		var cue: Array = cues[index]
		var point: Vector3 = cue[0]
		bounds = bounds.expand(point)
		mesh.set_instance_transform(index, Transform3D(Basis.IDENTITY, point))
		mesh.set_instance_color(index, cue[1].srgb_to_linear())
		mesh.set_instance_custom_data(index, Color(cue[2], 0.0, 0.0, 0.0))
	mesh.custom_aabb = bounds.grow(3.0)
	_add_batch(label, mesh)


func _add_batch(label: String, mesh: MultiMesh) -> void:
	var node := MultiMeshInstance3D.new()
	node.name = label
	node.multimesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)