extends Node3D
## The original V Crest monument and Civic Plaza survey.

const FLOOR_SHADER := preload("res://world/vaderland_civic_plaza.gdshader")
const METAL := preload("res://world/facade_textures/meridian-metal.webp")
const CREST := preload("res://world/meridian_crest.gdshader")
const CHANNELS := {"blacksteel":0, "crestgold":1, "crestsilver":2, "brightbronze":3,
	"basalt":4, "sandstone":5, "darkbronze":6}
const SLATE := preload("res://world/facade_textures/slate-base.webp")
const SLATE_NORMAL := preload("res://world/surface_textures/slate-normal.webp")
const SLATE_ROUGHNESS := preload("res://world/surface_textures/slate-rough.webp")
const DAY_SKY := preload("res://world/facade_textures/sky-day.webp")
const NIGHT_SKY := preload("res://world/environment_textures/sky-night.webp")
const PAVING_SIZE := Vector2(207.0, 127.0) # Matches the original district floor reveal.
const FINISH := {
	"blacksteel": ["343d4b", 0.81, 0.31],
	"crestgold": ["d4914d", 0.74, 0.28],
	"crestsilver": ["758da5", 0.81, 0.26],
	"darkbronze": ["5c4137", 0.52, 0.34],
	"brightbronze": ["ab754d", 0.68, 0.37],
	"basalt": ["43474f", 0.04, 0.62],
	"sandstone": ["8b7975", 0.02, 0.77],
}

var owned_ids := {}
var stats := {}
var square := Rect2()
var paving: ShaderMaterial
var _turntable: Node3D
var _period := 0.0


func build(world: Dictionary, night: float) -> bool:
	var vista: Dictionary = world.get("vaderland", {})
	var district: Dictionary = vista.get("civic_district", {})
	var point: Array = district.get("plaza", [])
	var monument: Dictionary = district.get("monument", {})
	var origin: Array = monument.get("center", [])
	if point.size() != 3 or origin.size() != 3:
		return false
	var centre := Vector2(float(point[0]), float(point[1]))
	square = Rect2(centre - PAVING_SIZE * 0.5, PAVING_SIZE)
	_period = float(monument.get("period_s", 0.0))
	if _period <= 0.0:
		return false
	name = "Meridian Civic Plaza and V Crest"
	var pivot := _scene(origin)
	_turntable = Node3D.new()
	_turntable.name = "V Crest surveyed turntable"
	_turntable.position = pivot
	add_child(_turntable)

	var turning: Dictionary = {}
	var plinth: Dictionary = {}
	var lights := PackedVector3Array()
	var pedestal := {}
	for item: Dictionary in world.get("obstacles", []):
		if item.get("kind") != "mesh":
			continue
		if str(item.id).begins_with("crest-lens-"):
			lights.append(_scene(item.center))
		if item.id == "civic-monument":
			pedestal = item
		var skin: String = item.get("skin", "")
		if not FINISH.has(skin):
			continue
		var id: String = item["id"]
		var rotor: bool = item.get("motion", {}).get("name") == "vaderland-crest"
		if not rotor and not (id.begins_with("civic-dais-") or id in ["civic-monument", "civic-turntable"]):
			continue
		_add_mesh(turning if rotor else plinth, item, pivot if rotor else Vector3.ZERO)
		owned_ids[id] = true
	_attach(turning, _turntable, lights, night)
	_attach(plinth, self, lights, night)
	var plaque := _mount(pedestal, str(district.get("course", {}).get("name","")))
	paving = _paving(vista, centre, night)
	stats = {"surveyed_shapes": owned_ids.size(), "rotation_period_s": _period, "plaque":plaque, "uplights":lights.size(),
		"material_batches": turning.size() + plinth.size(), "paving_size_m": PAVING_SIZE}
	return not turning.is_empty()


func set_simulation_time(seconds: float) -> void:
	_turntable.rotation.y = TAU * fposmod(seconds, _period) / _period
	if paving != null:
		paving.set_shader_parameter("crest_axis",Vector2(cos(_turntable.rotation.y),sin(_turntable.rotation.y)))


static func _scene(point: Array) -> Vector3:
	return Vector3(float(point[0]), float(point[2]), -float(point[1]))


static func _add_mesh(batches: Dictionary, item: Dictionary, origin: Vector3) -> void:
	var skin: String = item["skin"]
	if not batches.has(skin):
		var surface := SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		batches[skin] = surface
	var surface: SurfaceTool = batches[skin]
	var centre := _scene(item["center"]) - origin
	var vertices := PackedVector3Array()
	var sections := {}
	var blade := str(item.id).begins_with("crest-wing-") or str(item.id).begins_with("crest-inner-quill-")
	for coord: Array in item["vertices"]:
		var p := centre + _scene(coord)
		vertices.append(p)
		# Each surveyed blade has two stations. Carry the lower and upper
		# folds continuously across the seven segments of either wing.
		var key := roundi(p.x*100.) if blade else 0
		var span: Vector2 = sections.get(key,Vector2(INF,-INF))
		sections[key] = Vector2(minf(span.x,p.y), maxf(span.y,p.y))
	for face: Array in item["faces"]:
		var a := vertices[face[0]]
		var b := vertices[face[1]]
		var c := vertices[face[2]]
		var normal := (b - a).cross(c - a).normalized()
		for vertex: Vector3 in [a, c, b]:
			surface.set_normal(normal)
			var uv := Vector2(vertex.x, vertex.y) if absf(normal.z) > absf(normal.x) else Vector2(vertex.z, vertex.y)
			if absf(normal.y) > 0.72:
				uv = Vector2(vertex.x, vertex.z)
			surface.set_uv(uv * 0.42)
			var band: Vector2 = sections[roundi(vertex.x*100.) if blade else 0]
			var across := 0.5
			# Map the corners of each individual panel, including the taper
			# of the surveyed pedestal. No additional shell or collision.
			if skin == "basalt" and absf(normal.y) < .8:
				across = 1. if (vertex-centre).dot(Vector3.UP.cross(normal))>0. else 0.
			elif blade:
				across = 1. if vertex.x > centre.x else 0.
			surface.set_uv2(Vector2((vertex.y-band.x)/maxf(.0001,band.y-band.x),across))
			surface.add_vertex(vertex)


static func _attach(batches: Dictionary, parent: Node3D, lights: PackedVector3Array, night: float) -> void:
	for skin: String in batches:
		var parameters: Array = FINISH[skin]
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(parameters[0])
		material.albedo_texture = METAL if float(parameters[1]) > 0.10 else SLATE
		material.metallic = parameters[1]
		material.roughness = parameters[2]
		var surface: SurfaceTool = batches[skin]
		if CHANNELS.has(skin):
			var bright := ShaderMaterial.new()
			bright.shader = CREST
			bright.set_shader_parameter("brushed",material.albedo_texture)
			bright.set_shader_parameter("night_amount",night)
			bright.set_shader_parameter("finish",CHANNELS[skin])
			bright.set_shader_parameter("count",mini(4,lights.size()))
			if lights.size() == 4:
				bright.set_shader_parameter("lights",lights)
			surface.set_material(bright)
		else:
			surface.set_material(material)
		var node := MeshInstance3D.new()
		node.name = skin + " surveyed finish"
		node.mesh = surface.commit()
		parent.add_child(node)


func _mount(base: Dictionary, title: String) -> bool:
	if base.is_empty() or title.is_empty():
		return false
	# The basalt is a sloping, seventeen-sided hull. Fit the plaque to its
	# actual avenue-facing plane, independent of the moving bearing above.
	var east := Vector3.ZERO
	var centre := _scene(base.center)
	var vertices := PackedVector3Array()
	for v: Array in base.vertices:
		vertices.append(_scene(v))
	var plane := Plane()
	for face: Array in base.faces:
		var a := vertices[int(face[0])]
		var b := vertices[int(face[1])]
		var c := vertices[int(face[2])]
		var normal := (b-a).cross(c-a).normalized()
		if normal.x > east.x:
			east = normal
			plane = Plane(normal,a)
	var mid := Vector3.ZERO
	var matches := 0
	for p in vertices:
		if absf(plane.distance_to(p)) < .001:
			mid += p
			matches += 1
	if matches != 4:
		return false
	var frame := Basis.looking_at(-east,Vector3.UP)
	var plaque := Node3D.new()
	plaque.name = "Avenue face • V Crest Plaza"
	plaque.transform = Transform3D(frame,centre+mid/4.-frame.y*1.05)
	add_child(plaque)
	var brass := StandardMaterial3D.new()
	brass.albedo_color = Color("cf9661")
	brass.metallic = .75
	brass.roughness = .29
	brass.emission_enabled = true
	brass.emission = Color("ffaf54")
	brass.emission_energy_multiplier = .68
	var enamel := StandardMaterial3D.new()
	enamel.albedo_color = Color("0c1a27")
	enamel.roughness = .44
	enamel.emission_enabled = true
	enamel.emission = Color("172938")
	for i in 3:
		var board := MeshInstance3D.new()
		var plate := BoxMesh.new()
		plate.size = [Vector3(3.01,1.49,.034),Vector3(2.91,1.39,.020),Vector3(1.44,.024,.006)][i]
		board.mesh = plate
		board.material_override = enamel if i==1 else brass
		board.position = [Vector3(0,0,.016),Vector3(0,0,.042),Vector3(0,-.142,.055)][i]
		plaque.add_child(board)
	for i in 2:
		var text := Label3D.new()
		text.text = title.to_upper() if i == 0 else "M E R I D I A N"
		text.font_size = 160
		text.pixel_size = (.352 if i==0 else .21)/160.
		text.position = Vector3(0,.196 if i==0 else -.378,.068)
		text.outline_size = 0
		text.double_sided = false
		text.visibility_range_end = 150.
		text.shaded = false
		plaque.add_child(text)
	return true


static func _paving(vista: Dictionary, centre: Vector2, night: float) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = FLOOR_SHADER
	material.set_shader_parameter("slate", SLATE)
	material.set_shader_parameter("slate_normal", SLATE_NORMAL)
	material.set_shader_parameter("slate_roughness", SLATE_ROUGHNESS)
	material.set_shader_parameter("sky_day", DAY_SKY)
	material.set_shader_parameter("sky_night", NIGHT_SKY)
	material.set_shader_parameter("centre", Vector2(centre.x, -centre.y))
	material.set_shader_parameter("night_amount", night)
	var lamps := PackedVector4Array()
	lamps.resize(16)
	var classic := PackedVector4Array()
	classic.resize(16)
	var count := 0
	for lens: Dictionary in vista.get("frontage", {}).get("lights", []):
		if lens.get("site") == "plaza" and count < lamps.size():
			var xyz: Array = lens["xyz"]
			lamps[count] = Vector4(xyz[0], xyz[2], -float(xyz[1]), 0.80 if count % 2 == 0 else -0.65)
			classic[count] = lamps[count]
			count += 1
	for stall: Dictionary in vista.get("quarter", {}).get("stalls", []):
		if count >= lamps.size():
			break
		var xy: Array = stall["xy"]
		var front: Array = stall["front"]
		lamps[count] = Vector4(float(xy[0]) + float(front[0]) * 1.39, float(stall.z) + 3.035,
			-float(xy[1]) - float(front[1]) * 1.39, 1.5)
		classic[count] = Vector4(float(xy[0]) + float(front[0]) * .9, 34.32,
			-float(xy[1]) - float(front[1]) * .9, .98)
		count += 1
	material.set_shader_parameter("classic_lamps",classic)
	material.set_shader_parameter("lamps", lamps)
	material.set_shader_parameter("lamp_count", count)
	return material
