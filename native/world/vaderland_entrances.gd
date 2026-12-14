extends RefCounted
## Visible thresholds, frames and canopies at the original surveyed storefront doors.

const LOUNGE := preload("res://world/facade_textures/meridian-lounge.webp")
const BRUSHED := preload("res://world/facade_textures/meridian-metal.webp")
const FRAME_COLORS := [Color("594536"), Color("394858"), Color("55454a"), Color("595249"), Color("30474c")]


static func build(quarter: Dictionary, frontages := {}) -> Dictionary:
	var entries := {}
	for lot: Dictionary in quarter.get("lots", []):
		var xy: Array = lot.get("door", [])
		if xy.size() == 2:
			entries[Vector2(xy[0], xy[1])] = lot
	var frames := SurfaceTool.new()
	var doors := SurfaceTool.new()
	var lights := SurfaceTool.new()
	frames.begin(Mesh.PRIMITIVE_TRIANGLES)
	doors.begin(Mesh.PRIMITIVE_TRIANGLES)
	lights.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 0
	for entry: Dictionary in frontages.values():
		var tint: Color = FRAME_COLORS[entry.district].lightened(0.37)
		_portal(frames, doors, lights, entry.origin, entry.axis, entry.front, entry.half, entry.height,
			tint, int(entry.seed * 149.0), true)
		count += 1
	# Older surveys without cut bays retain their surveyed sign-centred entrances.
	for sign_data: Dictionary in quarter.get("signs", []):
		if not frontages.is_empty():
			break
		var xy: Array = sign_data["xy"]
		var key := Vector2(xy[0], xy[1])
		if not entries.has(key):
			continue
		var lot: Dictionary = entries[key]
		var front: Array = lot["front"]
		var outward := Vector3(float(front[0]), 0.0, -float(front[1])).normalized()
		var span := Vector3.UP.cross(outward)
		var origin := Vector3(key.x, float(lot["datum"]) + 0.045, -key.y)
		var tint: Color = FRAME_COLORS[count % FRAME_COLORS.size()].lightened(0.37)
		var half_width := clampf(float(sign_data["width_m"]) * 0.17, 1.05, 1.64)
		var height := 2.76 + float(count % 3) * 0.13
		_portal(frames, doors, lights, origin, span, outward, half_width, height, tint, count)
		# The extrusion stays inside the straight portion of the surveyed
		# shopfront. Stop before the curved returns at the ends of the lot.
		var extent := minf(float(lot.get("width", 0.0)) * 0.32, 10.0)
		if extent > half_width + 0.4:
			var eave := origin + Vector3.UP * 7.44
			var edge := span * extent
			var overhang := outward * 0.46
			var lip := Vector3.DOWN * 0.16
			_quad(frames, eave - edge, eave + edge, eave + edge + overhang, eave - edge + overhang, tint)
			_quad(frames, eave - edge + overhang + lip, eave + edge + overhang + lip,
				eave + edge + overhang, eave - edge + overhang, tint.lightened(0.22), Rect2(0, 0, extent, 0.14))
			_quad(frames, eave - edge + lip, eave + edge + lip, eave + edge + overhang + lip,
				eave - edge + overhang + lip, tint.darkened(0.35))
		count += 1
	if count == 0:
		return {"mesh": null, "count": 0}
	var frame_material := StandardMaterial3D.new()
	frame_material.vertex_color_use_as_albedo = true
	frame_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	frame_material.albedo_texture = BRUSHED
	frame_material.metallic = 0.26
	frame_material.metallic_specular = 0.16
	frame_material.roughness = 0.58
	frame_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	frames.set_material(frame_material)
	var door_material := StandardMaterial3D.new()
	door_material.vertex_color_use_as_albedo = true
	door_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	door_material.albedo_texture = LOUNGE
	# The lounge plate already contains its own lighting. Sampling it once
	# avoids adding an independent HDR sky lobe over the same highlights.
	door_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	door_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	doors.set_material(door_material)
	var diffuser := StandardMaterial3D.new()
	diffuser.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	diffuser.vertex_color_use_as_albedo = true
	diffuser.cull_mode = BaseMaterial3D.CULL_DISABLED
	lights.set_material(diffuser)
	var mesh := frames.commit()
	doors.commit(mesh)
	lights.commit(mesh)
	mesh.resource_name = "Meridian surveyed storefront entrances"
	return {"mesh": mesh, "count": count}


static func _portal(
	frames: SurfaceTool, doors: SurfaceTool, lights: SurfaceTool, origin: Vector3,
	axis: Vector3, front: Vector3, half: float, height: float, tint: Color, style: int, recessed := false
) -> void:
	var near := origin if recessed else origin + front * 0.39
	var inner := near - front * 0.315
	var up := Vector3.UP * height
	var left := axis * -half
	var right := axis * half
	var face_width := axis * 0.14
	var amber := tint.lerp(Color(0.64, 0.45, 0.29), 0.40)
	_quad(frames, near + left - face_width, near + left, near + left + up, near + left - face_width + up, amber)
	_quad(frames, near + right, near + right + face_width, near + right + face_width + up, near + right + up, amber)
	var lintel := near + up - front * 0.012
	_quad(frames, lintel + left - face_width, lintel + right + face_width,
		lintel + right + face_width + Vector3.UP * 0.15, lintel + left - face_width + Vector3.UP * 0.15, amber)
	var reveal := tint * 0.52
	_quad(frames, inner + left, near + left, near + left + up, inner + left + up, reveal)
	_quad(frames, near + right, inner + right, inner + right + up, near + right + up, reveal)
	_quad(frames, near + left + up, near + right + up, inner + right + up, inner + left + up, reveal)
	_quad(frames, inner + left, inner + right, near + right, near + left, tint.lightened(0.14))
	var glass := Color(0.69, 0.82, 0.88) if style % 3 == 0 else Color(0.61, 0.69, 0.78)
	var tile := 0.02 + float((style * 13) % 17) * 0.043
	_quad(doors, inner + left, inner + right, inner + right + up, inner + left + up, glass,
		Rect2(tile, 0.17, 0.235, 0.72))
	_quad(frames, inner - axis * 0.035 + front * 0.012, inner + axis * 0.035 + front * 0.012,
		inner + axis * 0.035 + front * 0.012 + up, inner - axis * 0.035 + front * 0.012 + up, amber)
	# Backlit transom, kick plates and projecting paired door pulls, all
	# relative to the existing recess. No collision or new location.
	var head := near + up + Vector3.UP * 0.044
	var lens := Color("f4bf80") if style % 4 else Color("c6deeb")
	_quad(lights, head + left, head + right, head + right + Vector3.UP * 0.046, head + left + Vector3.UP * 0.046, lens)
	if recessed:
		# Narrow closer housing at the head and paired brushed push bars.
		var bar := inner + Vector3.UP * (height - 0.48) + front * 0.026
		_quad(frames, bar + left, bar + right, bar + right + Vector3.UP * 0.082,
			bar + left + Vector3.UP * 0.082, amber.lightened(0.20), Rect2(0,0,2.0,0.15))
		for side: float in [-1.0,1.0]:
			var stile := inner + axis * side * (half - 0.094) + front * 0.024
			var plate := axis * side * 0.086
			_quad(frames, stile, stile + plate, stile + plate + up, stile + up, tint)
			var u := inner + Vector3.UP * 1.085 + front * 0.042 + axis * side * 0.038
			var v := u + axis * side * (half - 0.12)
			var edge := Vector3.UP * 0.092
			_quad(frames, u, v, v + edge, u + edge, amber.lightened(0.18), Rect2(0,0,1,0.13))
			_quad(frames, u + edge, v + edge, v + edge - front * 0.040, u + edge - front * 0.040, tint)
			_quad(lights, u, v, v + Vector3.UP * 0.013 + front * 0.003,
				u + Vector3.UP * 0.013 + front * 0.003, Color("a28e6b"))
	for side: float in [-1.0, 1.0]:
		var jamb := inner + front * 0.018
		var toe := jamb + axis * side * (half - 0.042)
		var mid := jamb + axis * side * 0.036
		_quad(frames, mid, toe, toe + Vector3.UP * 0.155, mid + Vector3.UP * 0.155, tint.lightened(0.31))
		var grip := jamb + axis * side * 0.155 + Vector3.UP * 0.81 + front * 0.088
		var strip := axis * 0.023
		var rise := Vector3.UP * 0.81
		_quad(frames, grip - strip, grip + strip, grip + strip + rise, grip - strip + rise, Color("ecc79c"))
		for end: Vector3 in [grip, grip + rise]:
			_quad(frames, end - strip, end + strip, end + strip - front * 0.10, end - strip - front * 0.10, amber)
	# The small canopy follows the lot's front. Keep adjacent flush façades free.
	if style % 3 != 2 and not recessed:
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
