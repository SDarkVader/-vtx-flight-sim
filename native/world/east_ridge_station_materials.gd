extends RefCounted
## Godot imports the surveyed GLB's COLOR_0 arrays. Enable them on East Ridge station surfaces.

static func apply(mesh: Mesh) -> void:
	if mesh == null:
		return
	for surface in mesh.get_surface_count():
		var finish := mesh.surface_get_material(surface) as StandardMaterial3D
		if finish == null or not finish.resource_name.begins_with("East Ridge station "):
			continue
		finish.vertex_color_use_as_albedo = true
		finish.vertex_color_is_srgb = false
