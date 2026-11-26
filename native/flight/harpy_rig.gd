extends Node3D
## Original game render geometry derived from the archived wearable frame concept.
## Local coordinates are +X forward, +Y left and +Z up, like the solver body.

var _operator := Node3D.new()
var _canopy := StandardMaterial3D.new()
var _graphite := _material("#202b31", 0.84)
var _liner := _material("#111c25", 0.94)
var _boots := _material("#303d44", 0.88)
var _shell := _material("#d1dad9", 0.36, 0.48)
var _orange := _material("#ff9c47", 0.43, 0.23)
var _panel := _material("#51626b", 0.49, 0.43)
var _turquoise := _material("#75eedb", 0.42)


func _ready() -> void:
	_canopy.albedo_color = Color("#233c54")
	_canopy.roughness = 0.2
	_canopy.metallic = 0.65
	_turquoise.emission_enabled = true
	_turquoise.emission = Color("#62e9cd")
	_turquoise.emission_energy_multiplier = 0.65

	_operator.name = "WearableOperator"
	add_child(_operator)
	_ellipsoid(_operator, Vector3(0.01, 0, 0.20), Vector3(0.31, 0.49, 0.56), _graphite)
	_ellipsoid(_operator, Vector3(0.03, 0, -0.08), Vector3(0.28, 0.39, 0.26), _liner)
	_limb(_operator, Vector3(0.02, 0, 0.41), Vector3(0.06, 0, 0.56), 0.083, _liner)
	_ellipsoid(_operator, Vector3(0.06, 0, 0.63), Vector3(0.32, 0.277, 0.32), _orange)
	_ellipsoid(_operator, Vector3(0.152, 0, 0.644), Vector3(0.188, 0.254, 0.145), _canopy)
	_ellipsoid(_operator, Vector3(0.035, 0, 0.765), Vector3(0.17, 0.13, 0.073), _shell)
	_box(_operator, Vector3(0.174, 0, 0.27), Vector3(0.06, 0.26, 0.16), _panel)
	_box(_operator, Vector3(0.205, 0, 0.274), Vector3(0.009, 0.11, 0.022), _turquoise)

	_box(self, Vector3(-0.22, 0, 0.26), Vector3(0.29, 0.53, 0.36), _graphite)
	_box(self, Vector3(-0.379, 0, 0.28), Vector3(0.044, 0.33, 0.25), _shell)
	_box(self, Vector3(-0.404, 0, 0.29), Vector3(0.016, 0.19, 0.035), _orange)
	_box(self, Vector3(-0.415, 0, 0.27), Vector3(0.016, 0.035, 0.112), _turquoise)
	for side: float in [-1.0, 1.0]:
		_build_side(side)


func _build_side(side: float) -> void:
	var shoulder := Vector3(0.015, side * 0.223, 0.388)
	var elbow := Vector3(0.13, side * 0.328, 0.128)
	var wrist := Vector3(0.35, side * 0.383, 0.212)
	var hip := Vector3(0.014, side * 0.122, -0.055)
	var knee := Vector3(0.103, side * 0.139, -0.337)
	var ankle := Vector3(-0.02, side * 0.167, -0.563)
	_limb(_operator, shoulder, elbow, 0.082, _graphite)
	_limb(_operator, elbow, wrist, 0.061, _graphite)
	_ellipsoid(_operator, wrist, Vector3(0.14, 0.11, 0.10), _liner)
	_booster_housing(wrist, Vector3(1, 0, 0))
	_ellipsoid(_operator, shoulder, Vector3(0.197, 0.157, 0.167), _orange)
	_limb(_operator, hip, knee, 0.106, _graphite)
	_limb(_operator, knee, ankle, 0.067, _graphite)
	_ellipsoid(_operator, knee + Vector3(0.06, 0, 0), Vector3(0.095, 0.143, 0.124), _panel)
	_box(_operator, ankle + Vector3(0.042, 0, -0.039), Vector3(0.225, 0.127, 0.112), _boots)
	_ellipsoid(_operator, ankle + Vector3(0.106, 0, -0.031), Vector3(0.124, 0.13, 0.111), _boots)
	_booster_housing(Vector3(0.022, side * 0.167, -0.602), Vector3(0, 0, 1))
	_limb(self, Vector3(-0.27, side * 0.24, 0.39), Vector3(-0.32, side * 0.19, -0.33), 0.025, _shell)
	_limb(self, Vector3(-0.32, side * 0.19, -0.33), Vector3(-0.21, side * 0.32, -0.59), 0.022, _panel)
	_limb(self, Vector3(0.106, side * 0.18, -0.39), Vector3(0.21, side * 0.32, -0.59), 0.022, _panel)
	_box(self, Vector3(0, side * 0.32, -0.629), Vector3(0.76, 0.079, 0.062), _liner)
	for fore_aft: float in [-0.31, 0.31]:
		_box(self, Vector3(fore_aft, side * 0.32, -0.611), Vector3(0.178, 0.13, 0.093), _panel)

	var wing := Node3D.new()
	wing.name = "LeftWing" if side > 0.0 else "RightWing"
	wing.position = Vector3(-0.015, side * 0.249, 0.235)
	add_child(wing)
	# Closed, tapered mesh and trim panels form the distinctive swept silhouette.
	var outline := [
		Vector3(0.15, 0.0, 0.0), Vector3(0.115, side * 0.42, 0.009),
		Vector3(-0.10, side * 0.92, 0.031), Vector3(-0.253, side * 1.005, 0.035),
		Vector3(-0.301, side * 0.82, 0.025), Vector3(-0.253, side * 0.24, 0.009),
		Vector3(-0.26, 0.0, 0.0),
	]
	if side > 0.0:
		outline.reverse()
	_wing_shell(wing, outline)
	_limb(wing, Vector3(-0.018, 0.0, -0.08), Vector3(-0.15, side * 0.67, -0.037), 0.025, _panel)
	_limb(wing, Vector3(0.01, side * 0.03, 0.028), Vector3(-0.169, side * 0.88, 0.057), 0.012, _orange)
	_box(wing, Vector3(-0.215, side * 0.925, 0.061), Vector3(0.103, 0.061, 0.023), _turquoise)


func _booster_housing(center: Vector3, axis: Vector3) -> void:
	var outer := CylinderMesh.new()
	outer.top_radius = 0.069
	outer.bottom_radius = 0.061
	outer.height = 0.12
	outer.radial_segments = 12
	_place(self, outer, center, _panel).quaternion = Quaternion(Vector3.UP, axis)
	var collar := CylinderMesh.new()
	collar.top_radius = 0.060
	collar.bottom_radius = 0.061
	collar.height = 0.016
	collar.radial_segments = 12
	_place(self, collar, center - axis * 0.059, _orange).quaternion = Quaternion(Vector3.UP, axis)
	var recess := CylinderMesh.new()
	recess.top_radius = 0.039
	recess.bottom_radius = 0.039
	recess.height = 0.004
	recess.radial_segments = 12
	_place(self, recess, center - axis * 0.067, _liner).quaternion = Quaternion(Vector3.UP, axis)


func _wing_shell(parent: Node3D, outline: Array) -> void:
	var mesh := SurfaceTool.new()
	mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(1, outline.size() - 1):
		_triangle(mesh, outline[0] + Vector3(0, 0, 0.023), outline[i] + Vector3(0, 0, 0.023), outline[i + 1] + Vector3(0, 0, 0.023))
		_triangle(mesh, outline[0] - Vector3(0, 0, 0.023), outline[i + 1] - Vector3(0, 0, 0.023), outline[i] - Vector3(0, 0, 0.023))
	for i in range(outline.size()):
		var a: Vector3 = outline[i]
		var b: Vector3 = outline[(i + 1) % outline.size()]
		var dz := Vector3(0, 0, 0.023)
		_triangle(mesh, a - dz, b - dz, b + dz)
		_triangle(mesh, b + dz, a + dz, a - dz)
	mesh.generate_normals()
	var body := mesh.commit()
	_place(parent, body, Vector3.ZERO, _shell)


func _triangle(mesh: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	mesh.set_smooth_group(-1)
	mesh.add_vertex(a)
	mesh.add_vertex(b)
	mesh.add_vertex(c)


func _material(tint: String, roughness: float, metallic := 0.0) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(tint)
	material.roughness = roughness
	material.metallic = metallic
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material


func _place(parent: Node3D, mesh: Mesh, center: Vector3, material: Material) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = material
	instance.position = center
	parent.add_child(instance)
	return instance


func _box(parent: Node3D, center: Vector3, dimensions: Vector3, material: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = dimensions
	_place(parent, mesh, center, material)


func _ellipsoid(parent: Node3D, center: Vector3, dimensions: Vector3, material: Material) -> void:
	var mesh := SphereMesh.new()
	mesh.radial_segments = 16
	mesh.rings = 8
	_place(parent, mesh, center, material).scale = dimensions


func _limb(parent: Node3D, begin: Vector3, end: Vector3, radius: float, material: Material) -> void:
	var mesh := CapsuleMesh.new()
	mesh.radius = radius
	mesh.height = begin.distance_to(end) + 2.0 * radius
	mesh.radial_segments = 12
	mesh.rings = 6
	var part := _place(parent, mesh, (begin + end) * 0.5, material)
	part.quaternion = Quaternion(Vector3.UP, (end - begin).normalized())
