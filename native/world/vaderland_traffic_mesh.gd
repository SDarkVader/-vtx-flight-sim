extends RefCounted
## One inexpensive visual mesh for the surveyed traffic, facing Godot's -Z.

const TYRE_RADIUS := 0.31
const VEHICLE_ORIGIN_ABOVE_PAVEMENT := 0.60


static func build() -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var paint := Color(0.82, 0.86, 0.91)
	var dark := Color(0.09, 0.12, 0.16)
	var glass := Color(0.16, 0.22, 0.28)
	# Bumper, hood, beltline and rear deck share the same lower sill.
	var sections: Array[Vector4] = [
		Vector4(-2.15, 0.70, -0.36, 0.10),
		Vector4(-1.84, 0.87, -0.39, 0.27),
		Vector4(-1.08, 0.92, -0.39, 0.35),
		Vector4(1.07, 0.92, -0.39, 0.35),
		Vector4(1.87, 0.85, -0.38, 0.27),
		Vector4(2.14, 0.70, -0.36, 0.13),
	]
	_loft(surface, sections, [dark, paint, paint, paint], dark)
	var cabin: Array[Vector4] = [
		Vector4(-1.13, 0.78, 0.32, 0.33),
		Vector4(-0.52, 0.67, 0.33, 0.85),
		Vector4(0.64, 0.66, 0.33, 0.84),
		Vector4(1.36, 0.75, 0.32, 0.33),
	]
	_loft(surface, cabin, [dark, glass, glass, glass], glass, paint)
	for side in [-1.0, 1.0]:
		for station in [-1.30, 1.30]:
			_wheel(surface, Vector3(float(side) * 0.79, TYRE_RADIUS - VEHICLE_ORIGIN_ABOVE_PAVEMENT, float(station)))
	for side in [-1.0, 1.0]:
		var x := float(side) * 0.52
		_quad(surface, Vector3(x - 0.17, -0.02, -2.153), Vector3(x - 0.17, 0.07, -2.153),
			Vector3(x + 0.17, 0.07, -2.153), Vector3(x + 0.17, -0.02, -2.153), Color(1.0, 0.91, 0.73))
		_quad(surface, Vector3(x + 0.17, -0.02, 2.143), Vector3(x + 0.17, 0.06, 2.143),
			Vector3(x - 0.17, 0.06, 2.143), Vector3(x - 0.17, -0.02, 2.143), Color(0.91, 0.07, 0.03))
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.44
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	surface.set_material(material)
	var mesh := surface.commit()
	mesh.resource_name = "Meridian road car"
	return mesh


static func _loft(surface: SurfaceTool, sections: Array[Vector4], colors: Array[Color], end: Color, roof := Color()) -> void:
	var rings: Array[PackedVector3Array] = []
	for station in sections:
		rings.append(PackedVector3Array([
			Vector3(-station.y, station.z, station.x), Vector3(station.y, station.z, station.x),
			Vector3(station.y, station.w, station.x), Vector3(-station.y, station.w, station.x),
		]))
	for i in range(rings.size() - 1):
		var a := rings[i]
		var b := rings[i + 1]
		for side in range(4):
			var next := (side + 1) % 4
			var tint: Color = roof if side == 2 and i == 1 and roof != Color() else colors[side]
			_quad(surface, a[side], a[next], b[next], b[side], tint)
	var first := rings.front() as PackedVector3Array
	var last := rings.back() as PackedVector3Array
	_quad(surface, first[3], first[2], first[1], first[0], end)
	_quad(surface, last[0], last[1], last[2], last[3], end)


static func _wheel(surface: SurfaceTool, centre: Vector3) -> void:
	var tyre := Color(0.055, 0.060, 0.064)
	var hub := Color(0.23, 0.26, 0.28)
	var across := Vector3.RIGHT * 0.105
	for i in range(12):
		var a := float(i) * TAU / 12.0
		var b := float(i + 1) * TAU / 12.0
		var left := Vector3(0.0, cos(a), sin(a)) * TYRE_RADIUS
		var right := Vector3(0.0, cos(b), sin(b)) * TYRE_RADIUS
		_quad(surface, centre - across + left, centre + across + left,
			centre + across + right, centre - across + right, tyre)
		var face := centre + across * signf(centre.x)
		_triangle(surface, face, face + left, face + right, hub)


static func _quad(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, tint: Color) -> void:
	_triangle(surface, a, b, c, tint)
	_triangle(surface, a, c, d, tint)


static func _triangle(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, tint: Color) -> void:
	var normal := (b - a).cross(c - a).normalized()
	if normal.is_zero_approx():
		return
	for point in [a, c, b]:
		surface.set_normal(normal)
		surface.set_color(tint)
		surface.add_vertex(point)
