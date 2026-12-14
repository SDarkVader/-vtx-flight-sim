extends Node3D
## Shared Runway 08/26 and terminal hardstanding survey.

const Data = preload("res://world/vaderland_airfield_data.gd")
const Pins = preload("res://world/meridian_footways.gd")
const Surfaces = preload("res://world/vaderland_surfaces.gd")
const SURFACE := preload("res://world/vaderland_airfield_surface.gdshader")
const LIGHT := preload("res://world/vaderland_airfield_lights.gdshader")
const SLATE := preload("res://world/facade_textures/slate-base.webp")
const SLATE_NORMAL := preload("res://world/surface_textures/slate-normal.webp")
const FORECOURT_LIGHT := preload("res://world/planting_assets/terminal-light.png")
const LAMP_TILE := 700.0

var stats := {}


func build(world: Dictionary, night: float) -> bool:
	var pin := str(world.get("displayed_world_sha256", ""))
	if pin.is_empty() or Pins.WORLD_PINS.get(world.get("id")) != pin or world.get("runway", {}).is_empty():
		return false
	name = "Meridian surveyed airfield"
	var deck := _pavement(world, night)
	var paint := _pavement(world, night, true)
	var materials := [
		["Runway 08-26", Data.PLAN.runway, deck, false],
		["Runway 08-26 surveyed markings", Data.PLAN.runway_paint, paint, true],
		["Meridian surveyed hardstanding", Data.PLAN.hardstanding, deck, false],
		["Four surveyed stand pads", Data.PLAN.pads, deck, false],
		["Taxiway, pad and arrivals markings", Data.PLAN.hardstanding_paint, paint, true],
	]
	var counts := {}
	for layer: Array in materials:
		counts[layer[0]] = _add_layer(layer[0], layer[1], layer[2], layer[3])
	_add_cues(night)
	_add_signs()
	stats = {"triangles": counts, "airfield_lamps": Data.PLAN.lamps.size(),
		"canopy_lamps": Data.PLAN.canopy.size(), "signs": Data.PLAN.signs.size()}
	return true


static func _read(encoded: String) -> PackedFloat32Array:
	return Marshalls.base64_to_raw(encoded).to_float32_array()


func _add_layer(label: String, recipe: Dictionary, material: Material, paint: bool) -> int:
	var xyz := _read(recipe.vertices)
	var finish := _read(recipe.surface)
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var attributes := PackedColorArray()
	var count := floori(xyz.size() / 3.0)
	points.resize(count)
	normals.resize(count)
	normals.fill(Vector3.UP)
	attributes.resize(count)
	for i in count:
		var j := i * 3
		points[i] = Vector3(xyz[j], xyz[j + 1], xyz[j + 2])
		attributes[i] = Color(finish[j], finish[j + 1], finish[j + 2]) if paint else Color(finish[i] / 3.0, 0, 0, 1)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = attributes
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	var instance := MeshInstance3D.new()
	instance.name = label
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
	return floori(count / 3.0)


static func bind_airside(world: Dictionary, material: ShaderMaterial) -> void:
	const Services = preload("res://world/vaderland_airfield_services.gd")
	var bounds := PackedVector4Array()
	var heights := PackedFloat32Array()
	bounds.resize(Services.IDS.size())
	heights.resize(Services.IDS.size())
	var count := 0
	for building: Dictionary in world.get("obstacles", []):
		var index := Services.IDS.find(building.get("id",""))
		if index < 0 or building.get("kind") != "box":
			continue
		var c: Array = building.center
		var h: Array = building.half
		bounds[index] = Vector4(c[0], c[1], h[0], h[1])
		heights[index] = c[2] + h[2]
		count += 1
		if count == Services.IDS.size():
			break
	if count:
		material.set_shader_parameter("service_bounds", bounds)
		material.set_shader_parameter("service_height", heights)
		material.set_shader_parameter("service_yard", true)


static func _pavement(world: Dictionary, night: float, paint := false) -> ShaderMaterial:
	var runway: Dictionary = world["runway"]
	var finish := ShaderMaterial.new()
	finish.shader = SURFACE
	bind_airside(world, finish)
	finish.set_shader_parameter("map_span", 2.0 * float(world["half_m"]))
	finish.set_shader_parameter("asphalt", Surfaces.PAVING_MAPS["asphalt"])
	finish.set_shader_parameter("asphalt_normal", Surfaces.PAVING_MAPS["asphalt_normal"])
	finish.set_shader_parameter("asphalt_roughness", Surfaces.PAVING_MAPS["asphalt_roughness"])
	finish.set_shader_parameter("slate", SLATE)
	finish.set_shader_parameter("slate_normal", SLATE_NORMAL)
	finish.set_shader_parameter("sky_day", Surfaces.PAVING_MAPS["sky_day"])
	finish.set_shader_parameter("sky_night", Surfaces.PAVING_MAPS["sky_night"])
	finish.set_shader_parameter("relief", Surfaces.TERRAIN_MAPS["relief"])
	finish.set_shader_parameter("forecourt_light", FORECOURT_LIGHT)
	finish.set_shader_parameter("runway_datum", Vector3(runway["x0"], runway["x1"], runway["yc"]))
	finish.set_shader_parameter("night_amount", night)
	finish.set_shader_parameter("paint", paint)
	var canopy := PackedVector3Array()
	for spot: Array in Data.PLAN.canopy:
		canopy.append(Vector3(spot[0], spot[1], spot[2]))
	finish.set_shader_parameter("canopy_lamps", canopy)
	return finish


func _add_cues(night: float) -> void:
	var card := QuadMesh.new()
	card.size = Vector2.ONE
	var material := ShaderMaterial.new()
	material.shader = LIGHT
	material.set_shader_parameter("night_amount", night)
	card.material = material
	var tiles := {}
	for cue: Array in Data.PLAN.lamps:
		var tile := floori(float(cue[0]) / LAMP_TILE)
		if not tiles.has(tile):
			tiles[tile] = []
		tiles[tile].append(cue)
	for tile: int in tiles:
		var batch: Array = tiles[tile]
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.use_custom_data = true
		multimesh.use_colors = true
		multimesh.mesh = card
		multimesh.instance_count = batch.size()
		var bounds := AABB()
		for i in batch.size():
			var cue: Array = batch[i]
			var point := Vector3(cue[0], cue[1], cue[2])
			bounds = AABB(point, Vector3.ZERO) if i == 0 else bounds.expand(point)
			multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, point))
			multimesh.set_instance_color(i, Color(cue[3]).srgb_to_linear())
			multimesh.set_instance_custom_data(i, Color(float(cue[4]), 0, 0, 0))
		multimesh.custom_aabb = bounds.grow(4.0)
		var section := MultiMeshInstance3D.new()
		section.name = "Runway, taxi and stand lights %d" % tile
		section.multimesh = multimesh
		section.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(section)


func _add_signs() -> void:
	for face: Array in Data.PLAN.signs:
		var label := Label3D.new()
		label.name = "Pavement designation " + str(face[0])
		label.text = face[0]
		label.modulate = Color(face[1])
		label.outline_size = 0
		label.font_size = 160
		label.font = ThemeDB.fallback_font
		label.pixel_size = float(face[3]) * 0.75 / float(label.font_size)
		label.position = Vector3(face[4][0], face[4][1], face[4][2])
		# Label3D's +Y is the top of the lettering. The runway designation
		# must read into the landing direction, east for 08 and west for 26.
		label.basis = Basis(Vector3.UP, -float(face[5])) * Basis(Vector3.RIGHT, -PI * 0.5)
		var advance := label.font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size).x
		label.scale.x = 0.80 * float(face[2]) / maxf(advance * label.pixel_size, 0.01)
		label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(label)
