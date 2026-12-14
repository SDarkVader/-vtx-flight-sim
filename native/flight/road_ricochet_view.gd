extends Node3D
## The Road harbour model response contains the selected hull and measured body names.

const Wake := preload("res://flight/ricochet_wake.gd")
const WORLD_FROM_VTX := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
const PILOT_EYE := Vector3(1.18, 0.0, 1.28)
const PROFILES := ["rc01-planing-3pt-v1", "rc01-hydrofoil-ski-v1"]

var articulation_ready := false
var pose_ready := false
var asset_sha256 := ""
var _boat_id := ""
var _profile_id := ""
var _model_sha256 := ""
var _bodies: Dictionary[String, Node3D] = {}
var _canopies: Array[StandardMaterial3D] = []
var _outside_cockpit: Array[MeshInstance3D] = []
var _cockpit := false
var _wake: Wake


func setup(boat: Dictionary, geometry: Dictionary) -> bool:
	var configuration: Dictionary = boat.get("configuration", {})
	var hull_hash: String = configuration.get("geometry_sha256", "")
	var model_hash: String = configuration.get("model_xml_sha256", "")
	var profile: String = boat.get("profile_id", "")
	var meshes: Variant = geometry.get("meshes")
	var boxes: Variant = geometry.get("boxes", [])
	if articulation_ready or boat.get("id") not in ["ricochet-airport", "ricochet-marina"] or profile not in PROFILES \
			or hull_hash.length() != 64 or model_hash.length() != 64 or geometry.get("geometry_sha256") != hull_hash \
			or geometry.get("hull_variant") != configuration.get("hull_variant") \
			or not meshes is Array or meshes.is_empty() or not boxes is Array:
		return false
	for spec: Variant in meshes:
		if not spec is Dictionary or not _add_mesh(spec):
			return false
	for spec: Variant in boxes:
		if not spec is Dictionary or not _add_box(spec):
			return false
	if not _bodies.has("airframe"):
		return false
	_boat_id = boat.id
	_profile_id = profile
	_model_sha256 = model_hash
	asset_sha256 = hull_hash
	_wake = Wake.new()
	add_child(_wake)
	articulation_ready = true
	visible = false
	return true


func matches_boat(boat: Dictionary) -> bool:
	var configuration: Dictionary = boat.get("configuration", {})
	return articulation_ready and boat.get("id") == _boat_id and boat.get("profile_id") == _profile_id \
		and configuration.get("geometry_sha256") == asset_sha256 and configuration.get("model_xml_sha256") == _model_sha256


func update_from_view(view: Dictionary, _delta: float) -> void:
	var boat: Variant = view.get("boat")
	pose_ready = false
	visible = false
	if not boat is Dictionary or not matches_boat(boat):
		if _wake != null:
			_wake.clear()
		return
	var poses: Variant = boat.get("body_poses")
	if not poses is Dictionary:
		_wake.clear()
		return
	var measured: Dictionary[String, Transform3D] = {}
	for name: String in _bodies:
		var current: Variant = _body_pose(poses.get(name))
		if current == null:
			_wake.clear()
			return
		measured[name] = current
	var base: Transform3D = measured.airframe
	global_transform = Transform3D(WORLD_FROM_VTX, Vector3.ZERO) * base
	var inverse: Transform3D = base.affine_inverse()
	for name: String in _bodies:
		var node := _bodies[name]
		node.visible = true
		node.transform = inverse * measured[name]
	_wake.sample(view, boat, base)
	pose_ready = true
	visible = true


func aim_cockpit(camera: Camera3D, yaw: float, pitch: float) -> bool:
	if not pose_ready:
		return false
	var tilt := pitch - 0.08
	var direction := Vector3(cos(yaw) * cos(tilt), sin(yaw) * cos(tilt), sin(tilt))
	var eye := to_global(PILOT_EYE)
	camera.global_position = eye
	camera.global_basis = Basis.looking_at(global_basis * direction, global_basis.z)
	return true


func camera_tracking_point() -> Vector3:
	return global_position + global_basis.z


func set_cockpit_cutaway(in_cockpit: bool) -> void:
	if in_cockpit == _cockpit:
		return
	_cockpit = in_cockpit
	for detail: MeshInstance3D in _outside_cockpit:
		detail.visible = not in_cockpit
	for canopy: StandardMaterial3D in _canopies:
		var color := Color("#edf5f7") if in_cockpit else canopy.get_meta("exterior_color") as Color
		color.a = 0.055 if in_cockpit else 0.65
		canopy.albedo_color = color
		canopy.roughness = 0.055 if in_cockpit else 0.18
		canopy.metallic = 0.0 if in_cockpit else 0.15
		canopy.clearcoat_enabled = in_cockpit
		canopy.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED if in_cockpit else BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY


func _add_mesh(spec: Dictionary) -> bool:
	var coordinates: Variant = spec.get("vertices")
	var faces: Variant = spec.get("faces")
	if not coordinates is Array or coordinates.size() < 9 or coordinates.size() % 3 != 0 or not faces is Array \
			or faces.is_empty() or faces.size() % 3 != 0 or not _numbers(coordinates, coordinates.size()):
		return false
	var vertices := _triples(coordinates)
	var indices := PackedInt32Array()
	var surround := PackedInt32Array()
	var computed := PackedVector3Array()
	computed.resize(vertices.size())
	var role: String = spec.get("material_role", "")
	var split_dashboard: bool = spec.get("name") == "cockpit_interior" and role == "cockpit_detail"
	for i in range(0, faces.size(), 3):
		var triangle := PackedInt32Array()
		for j in range(i, i + 3):
			var raw: Variant = faces[j]
			if not (raw is float or raw is int) or not is_finite(float(raw)) or floorf(float(raw)) != float(raw) \
					or raw < 0 or raw >= vertices.size():
				return false
			triangle.append(int(raw))
		var a := triangle[0]
		var b := triangle[1]
		var c := triangle[2]
		var normal := (vertices[b] - vertices[a]).cross(vertices[c] - vertices[a])
		computed[a] += normal
		computed[b] += normal
		computed[c] += normal
		# Godot and Three.js use opposite front-face order.
		var godot_face := PackedInt32Array([a, c, b])
		if split_dashboard and vertices[a].x > 1.7 and vertices[b].x > 1.7 and vertices[c].x > 1.7:
			surround.append_array(godot_face)
		else:
			indices.append_array(godot_face)
	var raw_normals: Variant = spec.get("normals")
	var normals := _triples(raw_normals) if _numbers(raw_normals, coordinates.size()) else computed
	for i in normals.size():
		normals[i] = normals[i].normalized()
	var colors := PackedColorArray()
	var raw_colors: Variant = spec.get("vertex_colors")
	if _numbers(raw_colors, coordinates.size()):
		for i in range(0, raw_colors.size(), 3):
			colors.append(Color(raw_colors[i], raw_colors[i + 1], raw_colors[i + 2]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	if not colors.is_empty():
		arrays[Mesh.ARRAY_COLOR] = colors
	var label: String = spec.get("name", "Boat mesh")
	var body := _body(spec.get("body", "airframe"))
	var offset: Variant = spec.get("offset")
	var position := _vector(offset) if _numbers(offset, 3) else Vector3.ZERO
	var material := _material(role, str(spec.get("color", "#dfe7ee")), not colors.is_empty())
	if not indices.is_empty():
		var mesh := _surface(body, label, position, arrays, indices, material)
		if role == "avionics_glow":
			_outside_cockpit.append(mesh)
	if not surround.is_empty():
		_outside_cockpit.append(_surface(body, label + " dashboard surround", position, arrays, surround, material))
	return true


func _add_box(spec: Dictionary) -> bool:
	var half: Variant = spec.get("half")
	var position: Variant = spec.get("pos")
	if not _numbers(half, 3) or not _numbers(position, 3) \
			or minf(half[0], minf(half[1], half[2])) <= 0.0:
		return false
	var box := BoxMesh.new()
	box.size = _vector(half) * 2.0
	var node := MeshInstance3D.new()
	node.name = str(spec.get("name", "Boat box"))
	node.mesh = box
	node.material_override = _material("", str(spec.get("color", "#dfe7ee")), false)
	_body(spec.get("body", "airframe")).add_child(node)
	node.position = _vector(position)
	if _numbers(spec.get("euler_deg"), 3):
		node.basis = Basis.from_euler(_vector(spec.euler_deg) * PI / 180.0, EULER_ORDER_XYZ)
	return true


func _body(body: String) -> Node3D:
	if not _bodies.has(body):
		var node := Node3D.new()
		node.name = body
		node.visible = false
		add_child(node)
		_bodies[body] = node
	return _bodies[body]


func _surface(body: Node3D, label: String, position: Vector3, arrays: Array, indices: PackedInt32Array,
		material: StandardMaterial3D) -> MeshInstance3D:
	var mesh := ArrayMesh.new()
	arrays[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var node := MeshInstance3D.new()
	node.name = label
	node.mesh = mesh
	node.material_override = material
	node.position = position
	body.add_child(node)
	return node


func _material(role: String, color: String, colored_vertices: bool) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color.WHITE if colored_vertices else Color.from_string(color, Color("#dfe7ee"))
	material.vertex_color_use_as_albedo = colored_vertices
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.roughness = 0.48
	material.metallic = 0.15
	if role == "canopy_glass":
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.roughness = 0.18
		material.set_meta("exterior_color", material.albedo_color)
		var glass := material.albedo_color
		glass.a = 0.65
		material.albedo_color = glass
		_canopies.append(material)
	if role == "avionics_glow":
		material.emission_enabled = true
		material.emission = Color("#0b6378")
		material.emission_energy_multiplier = 0.8
	return material


static func _body_pose(packet: Variant) -> Variant:
	if not packet is Dictionary:
		return null
	var p: Variant = packet.get("position", packet.get("position_world_m"))
	var q: Variant = packet.get("quaternion_wxyz")
	if not _numbers(p, 3) or not _numbers(q, 4):
		return null
	var orientation := Quaternion(q[1], q[2], q[3], q[0])
	if absf(orientation.length() - 1.0) >= 0.01:
		return null
	return Transform3D(Basis(orientation.normalized()), _vector(p))


static func _numbers(value: Variant, count: int) -> bool:
	if not value is Array or value.size() != count:
		return false
	for entry: Variant in value:
		if not (entry is float or entry is int) or not is_finite(float(entry)):
			return false
	return true


static func _triples(values: Array) -> PackedVector3Array:
	var vectors := PackedVector3Array()
	vectors.resize(int(values.size() / 3.0))
	for i in vectors.size():
		var j := i * 3
		vectors[i] = Vector3(values[j], values[j + 1], values[j + 2])
	return vectors


static func _vector(values: Array) -> Vector3:
	return Vector3(values[0], values[1], values[2])
