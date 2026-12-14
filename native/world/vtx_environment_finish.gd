extends RefCounted
## One binding pass for the surveyed environment. The vehicle and HUD have
## different owners. Do not rewrite imported resources or any collision data.

const TYPEFACE := preload("res://ui/fonts/space-grotesk.ttf")
# One shared raster size and one outline width for the 3D glyph caches.
# This is the largest existing sign size, including the runway numbers.
const SIGN_STRIKE_PX := 160
const WORK := Color(1.0,0.45863,0.13540)
const SKY := Color(0.82799,0.84160,1.0)
const MARKS := ["VTX","FREIGHT // 01","F01","W1","W2","W3","CMD-01",
	"WH-01","WH-02","WH-03","WH-04","WH-05","WH-06","FUEL-01","FUEL-02","FUEL-03",
	"FUEL-04","FUEL-05","FUEL-06","C-01","C-02","C-03","BTH-01","SEN-01","HP-01"]

# These marks share a dynamic glyph atlas. Populate only labels belonging
# to a surveyed installation. Never invent an installation to use a decal.
var _type := FontVariation.new()
var _surfaces := {}
var _tooth: ImageTexture

func _finish(source: StandardMaterial3D) -> StandardMaterial3D:
	if _surfaces.has(source):
		return _surfaces[source]
	# Preserve optical channels on sign plates, foliage cards, character
	# skins, navigation lights, paintings and authored transmission.
	if source.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED or source.emission_enabled \
			or source.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or source.roughness_texture:
		return source
	var mat := source.duplicate() as StandardMaterial3D
	_surfaces[source] = mat
	# A continuous 2 m brushed / shot-peened response across mouldings.
	# Apply triplanar coordinates only when no existing texture uses UV1.
	if not mat.albedo_texture and not mat.normal_texture and not mat.metallic_texture \
			and not mat.ao_enabled and not mat.detail_enabled and not mat.heightmap_enabled:
		mat.uv1_triplanar = true
		mat.uv1_scale = Vector3.ONE * 0.5
		mat.uv1_triplanar_sharpness = 5.0
	mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	mat.roughness_texture = _tooth
	mat.roughness = clampf(source.roughness*1.13,0.26,1.0)
	if mat.metallic>=.67 and not mat.albedo_texture and not mat.vertex_color_use_as_albedo:
		var base := mat.albedo_color.srgb_to_linear()
		if base.r<.14 and base.g<.16 and base.b<.19:
			mat.albedo_color = Color(clampf(base.r,.04,.07),clampf(base.g,.045,.08),clampf(base.b,.05,.09)).linear_to_srgb()
			mat.metallic = clampf(mat.metallic,.75,.90)
	return mat

func _grain() -> ImageTexture:
	# Periodic fine tooth with a larger, directionally rolled grain.
	# One scalar map for all legacy opaque parts, mip-filtered in flight.
	var data := PackedByteArray()
	data.resize(256*256)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1371
	for y in 256:
		var row := 0.049*sin(y*TAU/16.0)+0.014*cos(y*TAU/64.0)
		for x in 256:
			var tooth := rng.randf_range(-.078,.078)
			data[y*256+x] = int(255.0*(.832+row+tooth+.025*sin(x*TAU/128.0+y*TAU/32.0)))
	var img := Image.create_from_data(256,256,false,Image.FORMAT_R8,data)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func apply(world: Node) -> Dictionary:
	# The UI font has no mip chain. Share only the original face bytes,
	# keeping the sign atlas and its minification settings private.
	var signage := FontFile.new()
	signage.generate_mipmaps = true
	signage.data = TYPEFACE.data
	_type.base_font = signage
	_type.variation_opentype = {0x77676874: 650.0}
	var count := {"work_lights":0,"legends":0,"finishes":0}
	_tooth = _grain()
	for lamp: Light3D in world.find_children("*","Light3D",true,false):
		if lamp is DirectionalLight3D:
			continue
		# Surveyed point and spot sources illuminate occupied surfaces.
		# Approach lenses and obstruction beacons live in separate batches.
		lamp.light_color = WORK.linear_to_srgb()
		count.work_lights += 1
	for legend: Label3D in world.find_children("*","Label3D",true,false):
		# Keep metres per em, including the authored anisotropic scales.
		legend.pixel_size *= float(legend.font_size) / float(SIGN_STRIKE_PX)
		legend.font_size = SIGN_STRIKE_PX
		legend.font = _type
		legend.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		legend.outline_size = maxi(2,roundi(legend.font_size*.047))
		legend.outline_modulate = Color("#111a23")
		legend.modulate = Color("#ffb744") if legend.text.strip_edges() in MARKS else Color("#f0e7d4")
		count.legends += 1
	for node: GeometryInstance3D in world.find_children("*","GeometryInstance3D",true,false):
		if node.material_override:
			if node.material_override is StandardMaterial3D:
				node.material_override = _finish(node.material_override)
		elif node is MeshInstance3D and node.mesh:
			for i in node.mesh.get_surface_count():
				var src: Material = node.get_active_material(i)
				if src is StandardMaterial3D:
					var finished := _finish(src)
					if finished!=src:
						node.set_surface_override_material(i,finished)
		elif node is MultiMeshInstance3D and node.multimesh and node.multimesh.mesh:
			var base: Mesh = node.multimesh.mesh
			if base.get_surface_count()==1 and base.surface_get_material(0) is StandardMaterial3D:
				var original := base.surface_get_material(0) as StandardMaterial3D
				var replacement := _finish(original)
				if replacement!=original:
					node.material_override = replacement
	count.finishes = _surfaces.size()
	return count
