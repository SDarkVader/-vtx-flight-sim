class_name VaderlandCityMaterials
extends RefCounted
## Surface overrides for the city kit only. Mesh data, source materials,
## physics, placement and independently authored signage remain with the owner.

const FINISH := preload("res://world/vaderland_city_materials.gdshader")
const ROOMS := preload("res://shaders/vtx_parallax_interior.gdshader")
const PAD := preload("res://shaders/vtx_wet_asphalt_deck.gdshader")
const OFFICES := preload("res://world/facade_textures/meridian-offices.webp")
const ALLOY := [
	preload("res://world/facade_textures/airfield-service-alloy-base.webp"),
	preload("res://world/surface_textures/alloy-normal.webp"),
	preload("res://world/surface_textures/alloy-rough.webp")]
const STONE := [
	preload("res://world/facade_textures/slate-base.webp"),
	preload("res://world/surface_textures/slate-normal.webp"),
	preload("res://world/surface_textures/slate-rough.webp")]
const PAVEMENT := [
	preload("res://world/surface_textures/asphalt-base.webp"),
	preload("res://world/surface_textures/asphalt-normal.webp"),
	preload("res://world/surface_textures/asphalt-rough.webp")]

# Linear base reflectances from the kit's Blender material ledger.
# Slot -> finish family, tint, metal fraction and dry roughness.
const STOCK := {
	"MAT_STEEL_GUNMETAL": [1, Vector3(.050,.058,.070),.85,.38],
	"MAT_STEEL_FRAME": [1, Vector3(.145,.160,.180),.78,.34],
	"MAT_CONCRETE_CAST": [2, Vector3(.150,.162,.180),0.,.82],
	"MAT_CONCRETE_DARK": [2, Vector3(.072,.080,.095),0.,.86],
	"MAT_STONE_PLINTH": [3, Vector3(.240,.250,.270),.04,.72],
	"MAT_BRONZE_TRIM": [4, Vector3(.540,.410,.250),.84,.30],
	"MAT_PAINT_WHITE": [5, Vector3(.86,.88,.91),0.,.52],
	"MAT_DECK_ASPHALT": [6, Vector3(.065,.072,.085),0.,.82],
}
const LENSES := ["MAT_EMISSIVE_AMBER","MAT_EMISSIVE_CYAN","MAT_EMISSIVE_VIOLET","MAT_EMISSIVE_RED"]
static var _cache: Dictionary = {}


static func upgrade(root: Node, dusk: bool = true) -> int:
	if root == null:
		return 0
	var pending: Array[Node] = [root]
	var bound := 0
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		var label := String(node.name).to_lower()
		if label.contains("ovb") or label.contains("cargo"):
			continue
		for child in node.get_children():
			pending.append(child)
		var part := node as MeshInstance3D
		if not part or not part.mesh or part.material_override:
			continue
		var asset := label + "/" + part.mesh.resource_name.to_lower()
		for index in part.mesh.get_surface_count():
			var original := part.get_active_material(index)
			if original == null:
				continue
			var material := material_for(original.resource_name, dusk, asset)
			if material == null:
				continue
			if material != original:
				part.set_surface_override_material(index,material)
			bound += 1
	return bound


static func material_for(slot: String, dusk: bool, asset_name: String = "") -> Material:
	# Accept only Blender's numeric .001 suffix on a known MAT_ slot.
	var dot := slot.rfind(".")
	if dot > 0 and slot.substr(dot+1).is_valid_int():
		slot = slot.left(dot)
	var lens := LENSES.find(slot)
	if lens < 0 and slot != "MAT_GLASS_PARALLAX" and not STOCK.has(slot):
		return null
	var asset := asset_name.to_lower()
	if asset.contains("ovb") or asset.contains("cargo"):
		return null
	var family := "building"
	if asset.contains("causeway"):
		family = "causeway"
	elif asset.contains("valley_arch"):
		family = "arch"
	elif asset.contains("avenue"):
		family = "avenue"
	elif asset.contains("skybridge"):
		family = "skybridge"
	var glazing := slot == "MAT_GLASS_PARALLAX"
	var key := slot + "/" + (asset if glazing else family)
	if (glazing or lens >= 0) and dusk:
		key += "/evening"
	if _cache.has(key):
		return _cache[key]
	var mat := ShaderMaterial.new()
	mat.resource_name = slot
	if glazing:
		# The kit supplies exactly one UV cell per structural bay. Preserve
		# its UVs, including on rotated towers. Seed occupancy per instance.
		mat.shader = ROOMS
		mat.set_shader_parameter("fabricated",false)
		mat.set_shader_parameter("room_grid",Vector2.ONE)
		mat.set_shader_parameter("room_depth",1.35)
		mat.set_shader_parameter("seed_offset",float(asset.hash()%1021)*.03125)
		mat.set_shader_parameter("offices",OFFICES)
		mat.set_shader_parameter("lit_probability",.52 if dusk else .31)
		mat.set_shader_parameter("silhouette_probability",.14)
		mat.set_shader_parameter("flip_y",-1.)
		mat.set_shader_parameter("mullion_thickness",.018)
		mat.set_shader_parameter("emission_energy",3.32 if dusk else .90)
	elif slot == "MAT_DECK_ASPHALT" and family == "building":
		# The towers use the same slot as the road for their VTOL aprons.
		# Keep wheel streaks off the landing rings and chevrons.
		mat.shader = PAD
		mat.set_shader_parameter("albedo_tex",PAVEMENT[0])
		mat.set_shader_parameter("fabricated",false)
		mat.set_shader_parameter("base_tint",Color(.76,.82,.91))
		mat.set_shader_parameter("wetness_amount",.58)
		mat.set_shader_parameter("puddle_scale",.16)
		mat.set_shader_parameter("wheel_track_strength",0.)
		mat.set_shader_parameter("rain_ripple_strength",0.)
	else:
		mat.shader = FINISH
		if lens >= 0:
			mat.set_shader_parameter("lens",lens+1)
			mat.set_shader_parameter("night_amount",.65 if dusk else 0.)
		else:
			var stock: Array = STOCK[slot]
			var kind: int = stock[0]
			mat.set_shader_parameter("stock",kind)
			mat.set_shader_parameter("reflectance",stock[1])
			mat.set_shader_parameter("metal",stock[2])
			mat.set_shader_parameter("rough",stock[3])
			var maps := STONE if kind in [2,3] else (PAVEMENT if kind in [5,6] else ALLOY)
			mat.set_shader_parameter("colour_map",maps[0])
			mat.set_shader_parameter("normal_map",maps[1])
			mat.set_shader_parameter("finish_map",maps[2])
			if family == "causeway":
				mat.set_shader_parameter("foot_y",-24.)
			if kind == 6:
				# Centre to divider pitch measured on each exported section.
				var pitch := float({"causeway":4.4,"arch":4.8,"avenue":9.6}.get(family,0.))
				mat.set_shader_parameter("lane_pitch",pitch)
				mat.set_shader_parameter("along_z",family == "avenue")
				mat.set_shader_parameter("wetness_amount",.72)
				mat.set_shader_parameter("wheel_track_strength",.45)
				mat.set_shader_parameter("wet_roughness",.06)
				mat.set_shader_parameter("dry_roughness",.82)
	_cache[key] = mat
	return mat
