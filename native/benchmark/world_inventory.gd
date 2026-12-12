extends RefCounted
## Opt-in observations of instantiated content. No material or physics writes.
var _materials := {}
var _meshes := {}
var _nodes := []
var _scenes := []

func _material(material: Material) -> int:
	if material == null:
		return 0
	var id := material.get_instance_id()
	if _materials.has(id):
		return id
	var data := {"type":material.get_class(),"path":material.resource_path,"review":[]}
	if material is ShaderMaterial and material.shader:
		var s: Shader = material.shader
		data.shader = s.resource_path
		data.source_sha256 = s.code.sha256_text()
		data.parameters = {}
		for param: Dictionary in s.get_shader_uniform_list():
			var v: Variant = material.get_shader_parameter(param.name)
			data.parameters[param.name] = v.resource_path if v is Resource else str(v)
		if "unshaded" in s.code:
			data.review.append("custom illumination or unlit")
		if "EMISSION" in s.code:
			data.review.append("check emitter role")
		if "ROUGHNESS" not in s.code:
			data.review.append("inspect alternate specular response")
	elif material is BaseMaterial3D:
		data.metal = material.metallic
		data.roughness = material.roughness
		data.albedo_linear = material.albedo_color.srgb_to_linear()
		data.albedo_map = material.albedo_texture != null
		data.normal_map = material.normal_enabled and material.normal_texture != null
		data.emissive = material.emission if material.emission_enabled else Color.BLACK
		data.shading = material.shading_mode
		if not material.roughness_texture:
			data.review.append("constant roughness")
		if material.emission_enabled:
			data.review.append("emissive role")
	_materials[id] = data
	return id

func _visit(n: Node) -> void:
	if n.scene_file_path:
		_scenes.append([n.get_path(),n.scene_file_path])
	if n is VisualInstance3D:
		var row := {"path":str(n.get_path()), "type":n.get_class(),"active":n.is_visible_in_tree(),
			"basis":n.global_transform.basis,"position":n.global_position,"layers":n.layers,"review":[]}
		if n is GeometryInstance3D:
			row.lod = [n.visibility_range_begin,n.visibility_range_end,n.lod_bias]
			row.override_id = _material(n.material_override)
			row.overlay_id = _material(n.material_overlay)
		if n is Light3D:
			row.color = n.light_color
			row.temperature = n.light_temperature
			row.energy = n.light_energy
			row.shadow = n.shadow_enabled
		if n is Label3D:
			row.text = n.text
			row.font = n.font.resource_path if n.font else "fallback"
		if n is Decal:
			row.dimensions = n.size
			row.tint = n.modulate
		if n is GPUParticles3D or n is CPUParticles3D:
			row.particles = [n.amount,n.emitting,n.lifetime]
			if n is GPUParticles3D:
				row.process = _material(n.process_material)
				row.passes = []
				for p in n.draw_passes:
					var mesh: Mesh = n.get_draw_pass_mesh(p)
					if mesh:
						for s in mesh.get_surface_count():
							row.passes.append(_material(mesh.surface_get_material(s)))
		var asset: Mesh
		if n is MeshInstance3D:
			asset = n.mesh
		elif n is MultiMeshInstance3D and n.multimesh:
			asset = n.multimesh.mesh
			row.instances = [n.multimesh.instance_count,n.multimesh.visible_instance_count]
		if asset:
			var key := asset.get_instance_id()
			row.mesh = key
			if not _meshes.has(key):
				var meta := {"type":asset.get_class(),"path":asset.resource_path,
					"local_aabb":str(asset.get_aabb()),"surfaces":asset.get_surface_count()}
				if asset is ArrayMesh:
					meta.lods = []
					var surfaces: Variant = asset.get("_surfaces")
					if surfaces is Array:
						for desc: Dictionary in surfaces:
							meta.lods.append(desc.get("lods",[]).size())
				_meshes[key] = meta
			row.bindings = []
			for i in asset.get_surface_count():
				var mat: Material = n.get_active_material(i) if n is MeshInstance3D else asset.surface_get_material(i)
				row.bindings.append(_material(mat))
			if asset is PrimitiveMesh:
				row.review.append("primitive role")
			if n.visibility_range_end<=0.0 and not _meshes[key].get("lods",[]).any(func(x):return x>0):
				row.review.append("no observed per-mesh distance or LOD")
		var lower := str(n.name).to_lower()
		for token in ["gizmo","debug","origin marker","calibration","placeholder","dummy","test block"]:
			if token in lower:
				row.review.append("possible diagnostic")
		_nodes.append(row)
	for child: Node in n.get_children(true):
		_visit(child)

func snapshot(root: Node, path: String) -> bool:
	_visit(root)
	var dest := FileAccess.open(path,FileAccess.WRITE)
	if not dest:
		return false
	dest.store_string(JSON.stringify({"visuals":_nodes,"scenes":_scenes,"materials":_materials,
		"meshes":_meshes,"engine":Engine.get_version_info().string}))
	dest.close()
	return true
