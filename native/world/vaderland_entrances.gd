extends RefCounted
## Visible thresholds, frames and canopies at the original surveyed storefront doors.

const LOUNGE := preload("res://world/facade_textures/meridian-lounge.webp")
const FRAME_COLORS := [Color("594536"), Color("394858"), Color("55454a"), Color("595249"), Color("30474c")]


static func build(quarter: Dictionary) -> Dictionary:
	var entries := {}
	for lot: Dictionary in quarter.get("lots", []):
		var xy: Array = lot.get("door", [])
		if xy.size() == 2:
			entries[Vector2(xy[0], xy[1])] = lot
	var frames := SurfaceTool.new()
	var doors := SurfaceTool.new()
	frames.begin(Mesh.PRIMITIVE_TRIANGLES)
	doors.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 0
	for sign_data: Dictionary in quarter.get("signs", []):
		var xy: Array = sign_data["xy"]
		var key := Vector2(xy[0], xy[1])
		if not entries.has(key):
			continue
		var lot: Dictionary = entries[key]
		var front: Array = lot["front"]
		var outward := Vector3(float(front[0]), 0.0, -float(front[1])).normalized()
		var span := outward.cross(Vector3.UP)
		var origin := Vector3(key.x, float(lot["datum"]) + 0.045, -key.y)
		var tint: Color = FRAME_COLORS[count % FRAME_COLORS.size()]
		var half_width := clampf(float(sign_data["width_m"]) * 0.17, 1.05, 1.64)
		var height := 2.76 + float(count % 3) * 0.13
		_portal(frames, doors, origin, span, outward, half_width, height, tint, count)
		count += 1
	if count == 0:
		return {"mesh": null, "count": 0}
	var frame_material := StandardMaterial3D.new()
	frame_material.vertex_color_use_as_albedo = true
	frame_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	frame_material.metallic = 0.27
	frame_material.roughness = 0.52
	frames.set_material(frame_material)
	var door_material := StandardMaterial3D.new()
	door_material.vertex_color_use_as_albedo = true
	door_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	door_material.albedo_texture = LOUNGE
	door_material.roughness = 0.35
	door_material.metallic = 0.17
	doors.set_material(door_material)
	var mesh := frames.commit()
	doors.commit(mesh)
	mesh.resource_name = "Meridian surveyed storefront entrances"
	return {"mesh": mesh, "count": count}


static func _portal(
	frames: SurfaceTool, doors: SurfaceTool, origin: Vector3,
	axis: Vector3, front: Vector3, half: float, height: float, tint: Color, style: int
) -> void:
	var near := origin + front * 0.39
	var inner := origin + front * 0.075
	var up := Vector3.UP * height
	var left := axis * -half
	var right := axis * half
	var face_width := axis * 0.14
	var amber := tint.lerp(Color(0.64, 0.45, 0.29), 0.40)
	_quad(frames, near + left - face_width, near + left, near + left + up, near + left - face_width + up, amber)
	_quad(frames, near + right, near + right + face_width, near + right + face_width + up, near + right + up, amber)
	_quad(frames, near + left - face_width + up, near + right + face_width + up,
		near + right + face_width + up + Vector3.UP * 0.15, near + left - face_width + up + Vector3.UP * 0.15, amber)
	var reveal := tint * 0.52
	_quad(frames, inner + left, near + left, near + left + up, inner + left + up, reveal)
	_quad(frames, near + right, inner + right, inner + right + up, near + right + up, reveal)
	_quad(frames, near + left + up, near + right + up, inner + right + up, inner + left + up, reveal)
	_quad(frames, inner + left, inner + right, near + right, near + left, tint.lightened(0.14))
	var glass := Color(0.32, 0.33, 0.33) if style % 3 == 0 else Color(0.21, 0.29, 0.36)
	var tile := float((style * 13) % 19) / 20.0
	_quad(doors, inner + left, inner + right, inner + right + up, inner + left + up, glass,
		Rect2(tile, 0.16, 0.12, 0.62))
	_quad(frames, inner - axis * 0.035 + front * 0.012, inner + axis * 0.035 + front * 0.012,
		inner + axis * 0.035 + front * 0.012 + up, inner - axis * 0.035 + front * 0.012 + up, amber)
	# The small canopy follows the lot's front. Keep adjacent flush façades free.
	if style % 3 != 2:
		var awning := near + up + Vector3.UP * 0.32
		var rim := awning + front * (0.78 + float(style % 4) * 0.17) - Vector3.UP * 0.16
		var edge := axis * (half + 0.24)
		_quad(frames, awning - edge, awning + edge, rim + edge, rim - edge, tint)
		_quad(frames, rim - edge, rim + edge, rim + edge - Vector3.UP * 0.13, rim - edge - Vector3.UP * 0.13,
			tint.lightened(0.07))


static func _quad(
	surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, tint: Color,
	uv := Rect2(0.0, 0.0, 1.0, 1.0)
) -> void:
	var face := [a, b, c, d]
	var normal := (b - a).cross(c - a).normalized()
	if normal.is_zero_approx():
		return
	var coordinates := [
		Vector2(uv.position.x, uv.end.y), uv.end, Vector2(uv.end.x, uv.position.y), uv.position,
	]
	for index in [0, 2, 1, 0, 3, 2]:
		surface.set_normal(normal)
		surface.set_color(tint)
		surface.set_uv(coordinates[index])
		surface.add_vertex(face[index])
