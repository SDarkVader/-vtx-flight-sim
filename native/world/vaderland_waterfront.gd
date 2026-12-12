extends Node3D
## Visual fittings for the surveyed Airport Landing and Lantern Marina.
## Input is the published deck transforms and convex architecture pieces.
## No collision objects, route edits, generated berths or access above deck.

const FINISH := preload("res://world/vaderland_waterfront.gdshader")
const GLASS := preload("res://world/vaderland_marina_glass.gdshader")
const POOL := preload("res://world/vaderland_quay_light.gdshader")
const GNEISS := preload("res://world/surface_textures/gneiss.jpg")
const ALLOY := preload("res://world/facade_textures/airfield-service-alloy-base.webp")
const SKY_DAY := preload("res://world/facade_textures/sky-day.webp")
const SKY_NIGHT := preload("res://world/environment_textures/sky-night.webp")
const WARM := Color("#ffbd79")

# Scene east and south in metres. One apron reaches the surveyed lay-by
# from all three canopies. Follow the crest to the head of the gangway.
# The second approach meets the existing marina turnaround at the doors.
const LANDING_WALKS := [
	Rect2(108.0, 528.0, 42.0, 15.6), Rect2(150.0, 536.0, 57.0, 4.0),
	Rect2(113.0, 527.7, 6.0, 0.3), Rect2(126.0, 527.3, 6.0, 0.7),
	Rect2(139.0, 526.9, 6.0, 1.1),
]
const MARINA_WALK := Rect2(996.76, 1165.5, 5.24, 12.0)

enum Finish { STEEL, DECK, TIMBER, BASALT, WARM_LENS, TEAL, ALLOY, RUBBER, BRONZE, ROOF, PANEL, TREAD, STRIP, WALK, DISPLAY }
const SKINS := {
	"marinaMetal": Finish.STEEL, "marinaDeck": Finish.DECK, "marinaTimber": Finish.TIMBER,
	"marinaBasalt": Finish.BASALT, "marinaWarm": Finish.WARM_LENS, "marinaTeal": Finish.TEAL,
}

class Batch:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var uv := PackedVector2Array()
	var data := PackedVector2Array()
	var indices := PackedInt32Array()
	var cube: Array
	var pile: Array

	func _init() -> void:
		cube = BoxMesh.new().get_mesh_arrays()
		var cylinder := CylinderMesh.new()
		cylinder.radial_segments = 18
		cylinder.rings = 0
		cylinder.height = 1.0
		cylinder.top_radius = 0.5
		cylinder.bottom_radius = 0.5
		pile = cylinder.get_mesh_arrays()

	func shape(arrays: Array, center: Vector3, size: Vector3, skin: Finish, axes := Basis.IDENTITY) -> void:
		var first := points.size()
		var position: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var direction: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		for i in position.size():
			points.append(center + axes * (position[i] * size))
			normals.append(axes * direction[i])
			data.append(Vector2(skin, 0.0))
			uv.append(Vector2.ZERO)
		for i in arrays[Mesh.ARRAY_INDEX]:
			indices.append(first + i)

	func box(center: Vector3, size: Vector3, skin: Finish, axes := Basis.IDENTITY) -> void:
		shape(cube, center, size, skin, axes)

	func bar(a: Vector3, b: Vector3, thickness: float, width: float, skin: Finish) -> void:
		var axis := (b - a).normalized()
		var side := axis.cross(Vector3.UP).normalized()
		box((a + b) * 0.5, Vector3(a.distance_to(b), thickness, width), skin,
			Basis(axis, side.cross(axis), side))

	func triangle(a: Vector3, b: Vector3, c: Vector3, outward: Vector3, skin: Finish) -> void:
		var first := points.size()
		var normal := (c - a).cross(b - a).normalized()
		var flip := normal.dot(outward) < 0.0
		for p: Vector3 in [a, b, c]:
			points.append(p)
			normals.append(-normal if flip else normal)
			uv.append(Vector2.ZERO)
			data.append(Vector2(skin, 0.0))
		indices.append(first)
		indices.append(first + (2 if flip else 1))
		indices.append(first + (1 if flip else 2))

	func mesh() -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = points
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_TEX_UV2] = data
		arrays[Mesh.ARRAY_INDEX] = indices
		var result := ArrayMesh.new()
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return result


var stats := {"decks": 0, "piles": 0, "shelters": 0, "marina": 0, "signs": 0, "work_lights": 0}
var _panes := Batch.new()
var _spill := Batch.new()
var _lamps: Array[Dictionary] = []


static func _scene(p: Array) -> Vector3:
	return Vector3(p[0], p[2], -p[1])


func _attach(title: String, batch: Batch, material: ShaderMaterial, casts := true) -> void:
	if batch.points.is_empty():
		return
	var actor := MeshInstance3D.new()
	actor.name = title
	actor.mesh = batch.mesh()
	actor.material_override = material
	if not casts:
		actor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(actor)


func build(survey: Node3D, spans: Dictionary, obstacles: Array, marina: Dictionary,
		boards: ShaderMaterial, night: float, tide_level := -1000.0) -> Dictionary:
	name = "Airport Landing and Lantern Marina"
	var owned := {}
	var landing := Batch.new()
	var quay := Batch.new()
	var road := Batch.new()
	var steel := ShaderMaterial.new()
	steel.shader = FINISH
	steel.set_shader_parameter("granite", GNEISS)
	steel.set_shader_parameter("alloy", ALLOY)
	steel.set_shader_parameter("night_amount", night)
	steel.set_shader_parameter("tide_level", tide_level)
	var decks := [Batch.new(), Batch.new()]
	var footprints: Array[PackedVector2Array] = []
	for id: String in spans:
		var airport := id.begins_with("deck-airport-")
		_deck(spans[id], decks[0 if airport else 1], landing if airport else quay, footprints)
		owned[id] = true
		stats.decks += 1
	for item: Dictionary in obstacles:
		var id: String = item.get("id", "")
		if id.begins_with("marina-") and item.get("kind") == "mesh":
			var roadside := id.begins_with("marina-lamp-") or id.begins_with("marina-sign-") or id.begins_with("marina-junction-")
			if not _marina(road if roadside else quay, item, marina.get("signs", [])):
				continue
			stats.marina += 1
		elif id.begins_with("landing-") and item.get("kind") == "box":
			var center := _scene(item.center)
			var size := _scene(item.half).abs() * 2.0
			if item.get("finish") == "quay-canopy":
				_canopy(landing, center, size, id == "landing-shelter-2")
				stats.shelters += 1
			elif item.get("finish") == "quay-column":
				_column(landing, center, size)
			else:
				continue
		elif item.get("role") == "pier" and item.get("kind") == "cylinder" and id.contains("-pile-"):
			var deck_id := "deck-" + id.get_slice("-pile-", 0)
			if not spans.has(deck_id):
				continue
			var batch := landing if deck_id.begins_with("deck-airport-") else quay
			_pile(batch, _scene(item.center), _scene(item.half).abs() * 2.0)
			stats.piles += 1
		else:
			continue
		owned[id] = true
	if survey.has_method("terrain_height_at") and survey.get("_step") != null:
		var walk := Batch.new()
		if stats.shelters == 3:
			for area: Rect2 in LANDING_WALKS:
				_walk(survey,walk,area)
		if owned.has("marina-pavilion-slab"):
			_walk(survey,walk,MARINA_WALK)
		_attach("Landing and marina approaches",walk,steel,false)
	_attach("Airport Landing timber walks", decks[0], boards)
	_attach("Lantern Marina timber walks", decks[1], boards)
	_attach("Airport Landing shelter and pier frames", landing, steel)
	_attach("Lantern pavilion and pier frames", quay, steel)
	_attach("Quay road fittings", road, steel)
	if not _panes.points.is_empty():
		var glass := ShaderMaterial.new()
		glass.shader = GLASS
		glass.set_shader_parameter("survey_sky_day", SKY_DAY)
		glass.set_shader_parameter("survey_sky_night", SKY_NIGHT)
		glass.set_shader_parameter("night_amount", night)
		_attach("Pavilion recessed glazing", _panes, glass, false)
		_panes = null
	for spec: Dictionary in marina.get("lamps", []):
		_lamps.append({"origin": _scene(spec.position), "reach": float(spec.reach),
			"color": Color.from_string(spec.color, WARM)})
	_lighting(survey, night)
	return owned


# The shelter stands across a ridge. Split the paving at the exact
# terrain triangles, including the change in fall at the crest. There is
# no flat bridge, alteration to the heightfield or collision replacement.
func _walk(survey: Node3D, surface: Batch, area: Rect2) -> void:
	var step := float(survey.get("_step"))
	if step <= 0.0:
		return
	var a := area.position
	var c := area.end
	var border := PackedVector2Array([a, Vector2(a.x, c.y), c, Vector2(c.x, a.y)])
	for x in range(floori(a.x/step), ceili(c.x/step)):
		for z in range(floori(a.y/step), ceili(c.y/step)):
			var corner := Vector2(x,z)*step
			var east := corner + Vector2.RIGHT*step
			var south := corner + Vector2.DOWN*step
			for apex: Vector2 in [corner, corner + Vector2.ONE*step]:
				var cell := PackedVector2Array([apex,east,south])
				for clipped in Geometry2D.intersect_polygons(border,cell):
					var points := PackedVector3Array()
					for v: Vector2 in clipped:
						var p := Vector3(v.x, 0.0, v.y)
						p.y = survey.terrain_height_at(p) + 0.026
						points.append(p)
					for i in range(2, points.size()):
						surface.triangle(points[0],points[i-1],points[i],Vector3.UP,Finish.WALK)


# There is one uninterrupted walking plane at chart height. Trim only the
# overlapping top polygons at gangway bends and pier/return junctions. Preserve
# the original local timber coordinates, including the angled Lantern reach.
func _deck(span: Transform3D, boards: Batch, steel: Batch, previous: Array[PackedVector2Array]) -> void:
	var size := span.basis.get_scale()
	var along := span.basis.x.normalized()
	var across := span.basis.z.normalized()
	var basis := Basis(along, Vector3.UP, across)
	var center := span.origin
	var top := center.y + 0.5 * size.y
	var polygon := PackedVector2Array()
	for corner: Vector2 in [Vector2(-1,-1), Vector2(1,-1), Vector2(1,1), Vector2(-1,1)]:
		var p := center + (along * size.x * corner.x + across * size.z * corner.y) * 0.5
		polygon.append(Vector2(p.x, p.z))
	# Butt the exposed steel fascia against the timber at the exact crest.
	# Keep the solid core below the top plane to avoid coincident faces.
	for i in polygon.size():
		var a := Vector3(polygon[i].x, top, polygon[i].y)
		var next := polygon[(i+1)%polygon.size()]
		var b := Vector3(next.x, top, next.y)
		var lip := Vector3.DOWN*0.19
		var outward := (a+b)*0.5 - center
		steel.triangle(a,b,b+lip,outward,Finish.STEEL)
		steel.triangle(a,b+lip,a+lip,outward,Finish.STEEL)
	var strips: Array[PackedVector2Array] = [polygon]
	for other in previous:
		var cut: Array[PackedVector2Array] = []
		for strip in strips:
			cut.append_array(Geometry2D.clip_polygons(strip, other))
		strips = cut
	previous.append(polygon)
	for strip in strips:
		var first := boards.points.size()
		for corner in strip:
			var point := Vector3(corner.x, top, corner.y)
			boards.points.append(point)
			boards.normals.append(Vector3.UP)
			boards.uv.append(Vector2((point-center).dot(along), -(point-center).dot(across)))
			boards.data.append(Vector2(0.5*size.z, 0.0))
		for i in Geometry2D.triangulate_polygon(strip):
			boards.indices.append(first + i)
	# Inset float chambers meet the water plane. Leave open spaces around
	# the piles. Upper chords carry the surveyed line of amber reflectors.
	var bays := maxi(1, roundi(size.x / 2.15))
	var step := size.x / bays
	steel.box(center + Vector3.UP*0.500, Vector3(size.x-0.01, 0.18, size.z-0.02), Finish.STEEL, basis)
	steel.box(center - Vector3.UP*0.477, Vector3(size.x-0.14, 0.246, 0.45), Finish.STEEL, basis)
	for j in range(0, bays, 2):
		var seat := center + along * ((j+0.5)*step - 0.5*size.x)
		steel.box(seat - Vector3.UP*0.327, Vector3(0.18, 0.14, size.z-0.28), Finish.ALLOY, basis)
		for side: float in [-1.0, 1.0]:
			steel.bar(seat - Vector3.UP*0.31, seat+across*side*(0.5*size.z-0.21)+Vector3.UP*0.41,
				0.14, 0.16, Finish.STEEL)
	for side: float in [-1.0, 1.0]:
		var edge := center + across * side * (0.5*size.z - 0.19)
		steel.box(edge - across*side*0.35 - Vector3.UP*0.465,
			Vector3(size.x-0.14, 0.27, 0.76), Finish.RUBBER, basis)
		steel.box(edge - Vector3.UP*0.326, Vector3(size.x-0.04, 0.095, 0.25), Finish.STEEL, basis)
		steel.box(edge + Vector3.UP*0.348, Vector3(size.x-0.03, 0.15, 0.25), Finish.STEEL, basis)
		steel.box(edge + Vector3.UP*0.34 + across*side*0.137, Vector3(size.x-0.08, 0.061, 0.03), Finish.STRIP, basis)
		for j in bays:
			var station := edge + along * ((j+0.5)*step - 0.5*size.x)
			var arm := along * (0.5*step-0.035)
			var rise := Vector3.UP * (0.29 if j%2 == 0 else -0.29)
			steel.bar(station-arm-rise, station+arm+rise, 0.073, 0.116, Finish.ALLOY)
			if j%2 == 0:
				var pad := station + across*side*0.105
				steel.box(pad, Vector3(0.32, 0.90, 0.158), Finish.RUBBER, basis)
				steel.box(pad + Vector3.UP*0.229, Vector3(0.33, 0.048, 0.166), Finish.BRONZE, basis)
	for side: float in [-1.0, 1.0]:
		var nose := center + along*side*(size.x*0.5-0.08)
		steel.box(nose, Vector3(0.16, 0.864, size.z-0.07), Finish.RUBBER, basis)
		steel.box(nose + along*side*0.05 + Vector3.UP*0.336,
			Vector3(0.054, 0.072, size.z-0.10), Finish.STRIP, basis)


func _pile(batch: Batch, center: Vector3, size: Vector3) -> void:
	batch.shape(batch.pile, center, size*Vector3(0.84,1.0,0.84), Finish.BASALT)
	for drop: float in [0.10, 0.43]:
		batch.shape(batch.pile, center + Vector3.UP*(size.y*0.5-drop),
			Vector3(size.x, 0.148, size.z), Finish.STEEL)


func _column(batch: Batch, c: Vector3, size: Vector3) -> void:
	# Exposed flanges, a darker recessed web and contrasting bolted end plates.
	batch.box(c, size*Vector3(0.24,0.995,0.81), Finish.STEEL)
	for sign: float in [-1.0, 1.0]:
		batch.box(c + Vector3.BACK*sign*size.z*0.414,
			size*Vector3(0.88,0.99,0.102), Finish.ALLOY)
		for height in [0.088, 0.35]:
			batch.box(c + Vector3.UP*sign*(size.y*0.5-height),
				Vector3(size.x, 0.112 if height < 0.1 else 0.042, size.z),
				Finish.STEEL if height < 0.1 else Finish.BRONZE)
		for z: float in [-0.29,0.29]:
			batch.box(c + Vector3(sign*size.x*0.217, 0, z*size.z),
				Vector3(size.x*0.41, size.y-0.39, 0.032), Finish.STEEL)


# A pair of continuous chords carries a triangular web. Recess the junctions
# slightly from the ends to keep sloping members within the survey.
func _truss(batch: Batch, a: Vector3, b: Vector3, depth: float, width: float, bays: int) -> void:
	var axis := (b-a).normalized()
	var inset := axis*0.022
	var rise := Vector3.UP*(depth*0.5-0.047)
	for sign: float in [-1.0,1.0]:
		batch.bar(a + inset + rise*sign, b - inset + rise*sign, 0.078, width, Finish.STEEL)
	for j in bays:
		var start := a.lerp(b,float(j)/bays)
		var end := a.lerp(b,float(j+1)/bays)
		var r := rise if j%2 == 0 else -rise
		batch.bar(start+inset-r, end-inset+r, 0.058, width*0.52, Finish.ALLOY)


func _canopy(batch: Batch, c: Vector3, size: Vector3, titled: bool) -> void:
	var top := c + Vector3.UP*(size.y*0.5)
	batch.box(top-Vector3.UP*0.112, Vector3(size.x, 0.092, size.z), Finish.ROOF)
	# Raised seams and perimeter lips stay below the published support plane.
	for i in 17:
		batch.box(top+Vector3((i-8)*size.x/16.2,-0.039,0.0), Vector3(0.058,0.078,size.z-0.018), Finish.ALLOY)
	for z: float in [-1.0,1.0]:
		var edge := c + Vector3.BACK*z*(size.z*0.5-0.10)
		if z > 0.0 and titled:
			_sign(batch, edge, Vector3.BACK, size.x-0.1, size.y-0.014, 0.19, "AIRPORT   LANDING")
		else:
			_truss(batch, edge-Vector3.RIGHT*size.x*0.5, edge+Vector3.RIGHT*size.x*0.5,
				size.y,0.18,16)
		batch.box(edge + Vector3(0.0,-0.095,-z*0.18), Vector3(size.x-0.03,0.064,0.18), Finish.STRIP)
	for x: float in [-0.435,-0.20,0.0,0.20,0.435]:
		var chord := c + Vector3(x*size.x,-0.066,0.0)
		var span := Vector3.BACK*(size.z*0.5-0.17)
		_truss(batch, chord-span, chord+span, 0.409,0.24,12)
		if absf(x) == 0.20:
			batch.box(chord + Vector3(0.0,-0.178,0.18), Vector3(0.148,0.064,6.25), Finish.WARM_LENS)
	_lamps.append({"origin": c - Vector3.UP*0.34, "reach": 11.5, "color": WARM})


# The chart's thin teal front previously lit the full face. Keep its
# footprint as a cabinet frame with a narrow, hooded locator at the lip.
func _cabinet(batch: Batch, c: Vector3, size: Vector3) -> void:
	batch.box(c+Vector3.RIGHT*0.016,Vector3(0.016,size.y,size.z),Finish.PANEL)
	var width := size.z/8.0
	for i in 8:
		var door := c + Vector3.BACK*((i-3.5)*width)
		batch.box(door,Vector3(0.018,size.y-0.123,width-0.018),Finish.TIMBER)
		var hinge := 1.0 if i%2 == 0 else -1.0
		batch.box(door + Vector3(-0.016,0.116,hinge*(width*0.5-0.083)),
			Vector3(0.016,0.169,0.029),Finish.BRONZE)
		if i%2 == 0:
			batch.box(door-Vector3.BACK*(width*0.5-0.021),Vector3(0.028,0.601,0.024),Finish.ALLOY)
	for side: float in [-1.0,1.0]:
		batch.box(c+Vector3(-0.006,side*0.317,0.0),Vector3(0.032,0.043,size.z),Finish.BRONZE)
		batch.box(c+Vector3(-0.012,0.277,side*1.566),Vector3(0.019,0.022,2.92),Finish.TEAL)


func _desk(batch: Batch, c: Vector3, size: Vector3) -> void:
	# A lowered work surface with stone ends leaves room for displays
	# and ticket trays below the original one-metre counter top.
	batch.box(c-Vector3.UP*0.143,Vector3(size.x-0.092,0.682,size.z-0.086),Finish.TIMBER)
	batch.box(c+Vector3.UP*0.207,Vector3(size.x,0.060,size.z),Finish.BASALT)
	batch.box(c+Vector3(-0.970,-0.046,0.0),Vector3(0.096,0.859,size.z-0.075),Finish.STEEL)
	batch.box(c+Vector3(-0.905,0.404,0.0),Vector3(0.221,0.058,size.z),Finish.BRONZE)
	for s: float in [-1.0,1.0]:
		var end := c+Vector3.BACK*s*(size.z*0.5-0.39)
		batch.box(end+Vector3.UP*0.344,Vector3(size.x-0.035,0.235,0.738),Finish.TIMBER)
		batch.box(end+Vector3.UP*0.472,Vector3(size.x,0.056,0.78),Finish.BASALT)
		var unit := c+Vector3(-0.612,0.0,s*1.468)
		batch.box(unit+Vector3.UP*0.255,Vector3(0.26,0.047,0.38),Finish.STEEL)
		batch.box(unit+Vector3.UP*0.308,Vector3(0.065,0.153,0.087),Finish.ALLOY)
		batch.box(unit+Vector3.UP*0.389,Vector3(0.084,0.218,0.506),Finish.PANEL)
		batch.box(unit+Vector3(-0.045,0.389,0.0),Vector3(0.010,0.174,0.457),Finish.DISPLAY)
		for i in 3:
			batch.box(unit+Vector3(0.181,0.255+i*0.043,s*0.464),Vector3(0.342,0.038,0.353),
				Finish.BRONZE if i == 0 else Finish.ALLOY)


func _bench(batch: Batch, c: Vector3, size: Vector3) -> void:
	for x: float in [-0.42,0.0,0.42]:
		var foot := c+Vector3.RIGHT*x*size.x
		batch.box(foot-Vector3.UP*0.038,Vector3(0.117,size.y-0.08,size.z-0.154),Finish.STEEL)
		batch.box(foot+Vector3.UP*0.122,Vector3(0.184,0.092,size.z-0.063),Finish.BRONZE)
	for i in 8:
		batch.box(c+Vector3(0.0,size.y*0.5-0.033,(i-3.5)*size.z/8),
			Vector3(size.x,0.066,size.z/8-0.021),Finish.TIMBER)


func _worklights(batch: Batch, c: Vector3, size: Vector3) -> void:
	batch.box(c+Vector3.UP*0.038,Vector3(size.x,0.054,size.z),Finish.ALLOY)
	var step := size.x/12
	for i in 12:
		var bulb := c + Vector3.RIGHT*((i-5.5)*step)
		batch.box(bulb,Vector3(step-0.05,0.087,size.z-0.008),Finish.PANEL)
		batch.box(bulb-Vector3.UP*0.048,Vector3(step-0.149,0.03,0.087),Finish.WARM_LENS)
		for side: float in [-1.0,1.0]:
			batch.box(bulb+Vector3(side*(step*0.5-0.037),-0.024,0.0),
				Vector3(0.066,0.076,size.z),Finish.BRONZE)


func _marina(batch: Batch, item: Dictionary, signs: Array) -> bool:
	var id: String = item.id
	var skin: String = item.get("skin","")
	var c := _scene(item.center)
	var size := _scene(item.half).abs()*2.0
	if skin == "marinaGlass":
		_glazing(batch, c, size, id)
	elif not SKINS.has(skin):
		return false
	elif id.begins_with("marina-pavilion-post-"):
		_column(batch,c,size)
	elif id.begins_with("marina-roof-rib-"):
		var left := _scene(item.vertices[0]).lerp(_scene(item.vertices[1]),0.5)
		var right := _scene(item.vertices[4]).lerp(_scene(item.vertices[5]),0.5)
		_truss(batch,c+Vector3(left.x,left.y,0.0),c+Vector3(right.x,right.y,0.0),
			0.37,size.z,maxi(4,roundi(size.x/0.76)))
	elif id.begins_with("marina-roof-beam-"):
		# The strip light in the chart sits inside this beam. Leave a real
		# open slot between the webs so it lights the floor below.
		for side: float in [-1.0,1.0]:
			var center := c + Vector3.BACK*side*0.14
			var reach := Vector3.RIGHT*size.x*0.5
			_truss(batch,center-reach,center+reach,size.y,0.099,24)
	elif id.begins_with("marina-roof-") and id.trim_prefix("marina-roof-").is_valid_int():
		_roof(batch,item,c,size)
	elif id.begins_with("marina-stairs-") and not id.contains("landing"):
		batch.box(c,Vector3(size.x,size.y-0.041,size.z),Finish.DECK)
		var tread := c + Vector3.UP*(size.y*0.5-0.023)
		batch.box(tread+Vector3.RIGHT*0.042,Vector3(size.x-0.084,0.046,size.z-0.004),Finish.TREAD)
		batch.box(tread-Vector3.RIGHT*(size.x*0.5-0.042),Vector3(0.084,0.046,size.z-0.004),Finish.BRONZE)
	elif id.begins_with("marina-sign-panel-") or id.begins_with("marina-junction-board-") or id.ends_with("-fascia"):
		var spec := _sign_spec(signs, c)
		if not spec.is_empty():
			var n := Vector3(spec.normal[0],0.0,-spec.normal[1]).normalized()
			# The sign artwork in the Road scene sits a little in front of
			# its backing. Derive depth from the metalwork, not that offset.
			var thickness := 0.0
			for vertex: Array in item.vertices:
				thickness = maxf(thickness, absf(_scene(vertex).dot(n))*2.0)
			_sign(batch,c,n,float(spec.width),float(spec.height),thickness-0.004,spec.label)
		else:
			_original(batch,item,c,SKINS[skin])
	elif id.begins_with("marina-counter-front-"):
		_cabinet(batch,c,size)
	elif id.begins_with("marina-counter-"):
		_desk(batch,c,size)
	elif id.begins_with("marina-interior-light-"):
		_worklights(batch,c,size)
	elif id.begins_with("marina-side-bench-"):
		_bench(batch,c,size)
	elif id == "marina-glass-header-1":
		# Preserve the open rear passage. Fascia and lettering only occupy
		# the existing overhead lintel, well above the original clearance.
		for s: float in [-1.0,1.0]:
			batch.box(c+Vector3.BACK*9.0*s,Vector3(size.x,size.y,10.0),Finish.TIMBER)
			batch.box(c+Vector3(-0.130,-0.144,9.0*s),Vector3(0.026,0.054,9.96),Finish.BRONZE)
		_sign(batch,c,Vector3.LEFT,8.0,0.374,0.282,"ISLET TRIAL    /    BOAT BERTHS")
	else:
		_original(batch,item,c,SKINS[skin])
	return true


func _original(batch: Batch, item: Dictionary, center: Vector3, kind: Finish) -> void:
	var points := PackedVector3Array()
	for point: Array in item.vertices:
		points.append(center + _scene(point))
	for face: Array in item.faces:
		var a := points[face[0]]
		var b := points[face[1]]
		var c := points[face[2]]
		batch.triangle(a,b,c,(a+b+c)/3.0-center,kind)


func _roof(batch: Batch, item: Dictionary, center: Vector3, size: Vector3) -> void:
	# Keep the curved outline and the exact upper bearing plane of every
	# wing segment. Recess the infill, then roll the standing seams up to it.
	var points := PackedVector3Array()
	for point: Array in item.vertices:
		points.append(center + _scene(point))
	var start := batch.points.size()
	_original(batch,item,center,Finish.ROOF)
	for i in range(start,batch.points.size()):
		var p := batch.points[i]
		var edge := points[1] if p.x < center.x else points[5]
		if is_equal_approx(p.y,edge.y):
			batch.points[i].y -= 0.085
		else:
			batch.points[i].y += 0.145
	var count := maxi(4,roundi(size.x/0.72))
	for i in count:
		var left := points[1].lerp(points[5],(i+0.5)/count)
		var right := points[3].lerp(points[7],(i+0.5)/count)
		batch.box((left+right)*0.5-Vector3.UP*0.049,
			Vector3(0.049,0.081,absf(left.z-right.z)-0.044),Finish.ALLOY)
	# Fit slatted acoustic linings and a pair of narrow ceiling runners
	# into each sloped wing. Hold the edge back as the wing tapers in plan.
	var slats := maxi(5,roundi(size.x/0.377))
	for i in slats:
		var f := (i+0.5)/slats
		var a := points[0].lerp(points[4],f)
		var b := points[2].lerp(points[6],f)
		var middle := (a+b)*0.5
		var width := size.x/slats
		var length := absf(a.z-b.z)-0.105
		var rail := i==1 or i==slats-2
		batch.box(middle+Vector3.UP*0.117,Vector3(width-0.047,0.118,length),
			Finish.STEEL if rail else Finish.TIMBER)
		if rail:
			batch.box(middle+Vector3.UP*0.055,Vector3(0.129,0.058,length-0.046),Finish.BRONZE)
			for side: float in [-1.0,1.0]:
				batch.box(middle+Vector3(0.0,0.022,side*length*0.283),
					Vector3(0.057,0.021,4.6),Finish.STRIP)


func _glazing(batch: Batch, c: Vector3, size: Vector3, id: String) -> void:
	var along := Vector3.RIGHT if size.x > size.z else Vector3.BACK
	var width := maxf(size.x,size.z)
	var depth := minf(size.x,size.z)
	var bays := maxi(2,roundi(width/1.74))
	var step := width/bays
	var up := Vector3.UP*size.y*0.5
	var rail := along*width*0.5
	for i in bays+1:
		var center := c + along*(i*step-width*0.5)
		if i==0 or i==bays:
			center += along*(0.055 if i==0 else -0.055)
		var frame := Vector3(0.102,size.y,depth) if size.x>size.z else Vector3(depth,size.y,0.102)
		var core := Vector3(1.0, 0.998, 0.80) if size.x>size.z else Vector3(0.80, 0.998, 1.0)
		var trim := Vector3(0.42, 1.0, 1.0) if size.x>size.z else Vector3(1.0, 1.0, 0.42)
		batch.box(center,frame*core,Finish.STEEL)
		batch.box(center,frame*trim,Finish.BRONZE)
	for lift: float in [-size.y*0.5+0.05,0.12,size.y*0.5-0.05]:
		batch.bar(c-rail+Vector3.UP*lift,c+rail+Vector3.UP*lift,0.098,depth*0.94,Finish.ALLOY)
	if id == "marina-glass-0" or id == "marina-glass-1":
		# Inside each rear window bay, a ventilated timber screen over
		# glazed transoms and a low locker wall. Leave the central view.
		for i in bays:
			var panel := c + along*((i+0.5)*step-width*0.5)
			for side: float in [-1.0,1.0]:
				var base := panel+Vector3(-0.052,-1.784,step*side*0.25)
				batch.box(base,Vector3(0.075,0.851,step*0.5-0.137),Finish.TIMBER)
				batch.box(base+Vector3(-0.054,0.206,-side*0.199),Vector3(0.026,0.047,0.220),Finish.BRONZE)
			for j in 7:
				batch.box(panel+Vector3(-0.058,1.009+j*0.191,0.0),Vector3(0.112,0.085,step-0.070),Finish.TIMBER)
			batch.box(panel+Vector3(-0.061,0.887,0.0),Vector3(0.112,0.072,step-0.067),Finish.BRONZE)
			if i == (1 if id == "marina-glass-0" else bays-2):
				# A framed wayfinding panel fits in the inner glazing reveal.
				_sign(batch,panel+Vector3(-0.063,-0.541,0.0),Vector3.LEFT,step-0.198,
					1.201,0.102,"ISLET TRIAL" if id == "marina-glass-0" else "BERTHS")
	_panes.triangle(c-rail-up,c+rail-up,c+rail+up,along.cross(up),Finish.STEEL)
	_panes.triangle(c-rail-up,c+rail+up,c-rail+up,along.cross(up),Finish.STEEL)


func _sign_spec(signs: Array, center: Vector3) -> Dictionary:
	for spec: Dictionary in signs:
		if _scene(spec.point).distance_to(center) < 0.34:
			return spec
	return {}


func _sign(batch: Batch, center: Vector3, normal: Vector3, width: float,
		height: float, depth: float, text: String) -> void:
	var axes := Basis(Vector3.UP.cross(normal),Vector3.UP,normal)
	batch.box(center-normal*0.012,Vector3(width,height,depth-0.024),Finish.PANEL,axes)
	for dir: float in [-1.0,1.0]:
		var trim := center + normal*(depth*0.5-0.017) + Vector3.UP*dir*(height*0.5-0.037)
		batch.box(trim,Vector3(width-0.04,0.045,0.033),Finish.STRIP,axes)
	var label := Label3D.new()
	label.name = "Quay sign %02d" % stats.signs
	label.text = text
	label.font_size = 128
	label.outline_size = 0
	label.modulate = Color("#ffe0ad")
	label.pixel_size = minf(height*0.76,width*1.22/text.length())/label.font_size
	label.position = center+normal*(depth*0.5-0.004)
	label.basis = axes
	label.double_sided = false
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(label)
	stats.signs += 1


func _lighting(survey: Node3D, night: float) -> void:
	for lamp: Dictionary in _lamps:
		var emitter := OmniLight3D.new()
		emitter.name = "Quay task lamp %02d" % stats.work_lights
		emitter.position = lamp.origin
		emitter.light_color = lamp.color
		emitter.light_energy = 1.18
		emitter.light_specular = 0.54
		emitter.omni_range = lamp.reach
		emitter.omni_attenuation = 1.42
		emitter.shadow_enabled = false
		emitter.distance_fade_enabled = true
		emitter.distance_fade_begin = 84.0
		emitter.distance_fade_length = 48.0
		add_child(emitter)
		stats.work_lights += 1
		if survey.has_method("terrain_height_at"):
			_light_pool(survey,lamp.origin,lamp.reach,lamp.color)
	if not _spill.points.is_empty():
		var material := ShaderMaterial.new()
		material.shader = POOL
		material.set_shader_parameter("night_amount",night)
		_attach("Quay road and approach light spill",_spill,material,false)
		_spill = null


# The terrain and road are unshaded, so echo each physical fitting's footprint
# on the ground as in lantern-marina.js. Drape the mesh, never a flat halo.
func _light_pool(survey: Node3D, origin: Vector3, reach: float, color: Color) -> void:
	const CELLS := 12
	var first := _spill.points.size()
	for row in CELLS+1:
		for col in CELLS+1:
			var d := (Vector2(col,row) * (2.0/CELLS) - Vector2.ONE) * reach
			var p := origin + Vector3(d.x,0,d.y)
			p.y = survey.terrain_height_at(p) + 0.052
			_spill.points.append(p)
			_spill.normals.append(Vector3.UP)
			_spill.uv.append(d)
			_spill.data.append(Vector2(origin.y-p.y, reach if color.r>color.b else -reach))
			if row<CELLS and col<CELLS:
				var a := first + row*(CELLS+1) + col
				var b := a + CELLS+1
				_spill.indices.append_array(PackedInt32Array([a,a+1,b+1, a,b+1,b]))
