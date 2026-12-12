extends RefCounted
## Godot imports the surveyed GLB's COLOR_0 arrays. Enable them on East Ridge station surfaces.


# Four temporary cones baked by alpine-resort.js lack names in the survey.
# Match position, extents and paint together. Keep the source GLB intact.
const SURVEY_CONES := [
	Vector3(-7000, 2261.3, -6450), Vector3(-4760, 169.4, -3920),
	Vector3(6900, 1254.8, -4800), Vector3(7700, 532.3, -3400),
]


const HARDWARE := preload("res://world/east_ridge_hardware.gdshader")
const GRAIN := preload("res://world/surface_textures/alloy-rough.webp")


static func _hardware(source: StandardMaterial3D) -> ShaderMaterial:
	var paint := source.albedo_color
	var code := paint.to_html(false)
	var lamp := source.resource_name == "Surveyed piste lights"
	var guide := lamp and paint.b > paint.r
	var metal := 0.38
	if lamp:
		metal = 0.0
	elif code in ["768a95","ffe4b4","9ee8e6","8c8e89","737b80"]:
		paint = Color("#404953")
		metal = 0.83
	elif code in ["895333","ffd092"]:
		metal = 0.78
	elif code == "182b35":
		metal = 0.14
	var coat := ShaderMaterial.new()
	coat.shader = HARDWARE
	coat.set_shader_parameter("microfinish", GRAIN)
	var linear := paint.srgb_to_linear()
	coat.set_shader_parameter("reflectance", Vector3(linear.r,linear.g,linear.b))
	coat.set_shader_parameter("metal", metal)
	coat.set_shader_parameter("lamp", lamp)
	coat.set_shader_parameter("guide", guide)
	return coat


static func prepare(resort: Node3D) -> int:
	var kept := 0
	var hardware := {}
	for instance: MeshInstance3D in resort.find_children("*", "MeshInstance3D", true, false):
		var mesh := instance.mesh
		if mesh and mesh.get_surface_count() == 1:
			var source := mesh.surface_get_material(0) as StandardMaterial3D
			if source and _survey_cone(instance, source):
				instance.free()
				continue
			if source and source.resource_name.begins_with("East Ridge station "):
				var role := source.resource_name.trim_prefix("East Ridge station ")
				if role != "alloy" and role != "cladding":
					instance.mesh = _glazing(mesh, source)
			elif source and source.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
				var key := source.resource_name + source.albedo_color.to_html()
				if not hardware.has(key):
					hardware[key] = _hardware(source)
				instance.set_surface_override_material(0, hardware[key])
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		apply(instance.mesh)
		kept += 1
	return kept


static func _survey_cone(instance: MeshInstance3D, source: StandardMaterial3D) -> bool:
	if source.albedo_color.to_html(false) not in ["dfa668", "acb6dc"]:
		return false
	var box := instance.transform * instance.mesh.get_aabb()
	if box.size.distance_to(Vector3(6.8, 9, 6.8)) > 0.01:
		return false
	for center: Vector3 in SURVEY_CONES:
		if box.get_center().distance_to(center) < 0.01:
			return true
	return false


# Every station window and lintel strip consists of two vertical right
# triangles. Each triangle spans the whole pane, even after index reordering.
static func _glazing(mesh: Mesh, source: StandardMaterial3D) -> Mesh:
	var data := mesh.surface_get_arrays(0)
	var points: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = data[Mesh.ARRAY_INDEX]
	var uv := PackedVector2Array()
	var size_m := PackedVector2Array()
	uv.resize(points.size())
	size_m.resize(points.size())
	if indices.size() != points.size() or indices.size() % 3 != 0:
		return mesh
	for i in range(0, indices.size(), 3):
		var a := points[indices[i]]
		var b := points[indices[i+1]]
		var c := points[indices[i+2]]
		var right := Vector3.UP.cross((b-a).cross(c-a)).normalized()
		var coords := PackedVector2Array()
		for p: Vector3 in [a, b, c]:
			coords.append(Vector2((p-a).dot(right), p.y-a.y))
		var rect := Rect2(Vector2.ZERO, Vector2.ZERO).expand(coords[1]).expand(coords[2])
		if minf(rect.size.x, rect.size.y) < 0.01:
			return mesh
		for j in 3:
			uv[indices[i+j]] = (coords[j]-rect.position)/rect.size
			size_m[indices[i+j]] = rect.size
	data[Mesh.ARRAY_TEX_UV] = uv
	data[Mesh.ARRAY_TEX_UV2] = size_m
	var panes := ArrayMesh.new()
	panes.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	panes.surface_set_material(0, source)
	return panes


static func apply(mesh: Mesh) -> void:
	if mesh == null:
		return
	for surface in mesh.get_surface_count():
		var finish := mesh.surface_get_material(surface) as StandardMaterial3D
		if finish == null or not finish.resource_name.begins_with("East Ridge station "):
			continue
		finish.vertex_color_use_as_albedo = true
		finish.vertex_color_is_srgb = false
