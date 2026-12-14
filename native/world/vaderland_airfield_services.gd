extends Node3D
## Airport service façades, hangar and arrival fittings on the original survey.

const FINISH := preload("res://world/vaderland_airfield_services.gdshader")
const OFFICES := preload("res://world/facade_textures/meridian-offices.webp")
const ALLOY := preload("res://world/facade_textures/airfield-service-alloy-base.webp")
const SLATE := preload("res://world/facade_textures/slate-base.webp")
const SKY_DAY := preload("res://world/facade_textures/sky-day.webp")
const SKY_NIGHT := preload("res://world/environment_textures/sky-night.webp")
const IDS := ["workshop", "freight", "ridge-block", "dispatch", "arcade", "terminal", "tower", "operations"]
# Native scene axes are east/up/south. Increasing bay coordinates are east or north.
const OUTWARD := [Vector3.LEFT, Vector3.RIGHT, Vector3.BACK, Vector3.FORWARD]

enum Surface { CLADDING, REVEAL, SHUTTER, GLAZING, ROOF, COPING, HANGAR, CANOPY, COLUMN, PILE,
	LAMP, PLANT, SPINE, KEEL, TRACER, SIGHT, GUIDE, WARNING, LOCK, WORK }
const FITTINGS := {
	"hangar-wall": Surface.HANGAR, "hangar-roof": Surface.HANGAR,
	"quay-canopy": Surface.CANOPY, "quay-column": Surface.COLUMN,
	"pile": Surface.PILE, "lamp": Surface.LAMP,
}

class Batch:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uv := PackedVector2Array()
	var finish_uv := PackedVector2Array()

	func quad(points: Array[Vector3], metres: Array[Vector2], outward: Vector3,
			kind: Surface, face_id: int) -> void:
		var normal := (points[1] - points[0]).cross(points[3] - points[0]).normalized()
		var reversed := normal.dot(outward) < 0.0
		var order := [0, 1, 2, 0, 2, 3] if reversed else [0, 2, 1, 0, 3, 2]
		for k in 6:
			var i: int = order[k]
			if k == 3:
				normal = (points[2] - points[0]).cross(points[3] - points[0]).normalized()
			vertices.append(points[i])
			normals.append(-normal if reversed else normal)
			uv.append(metres[i])
			finish_uv.append(Vector2(kind, face_id))

	# Reuse the survey's primitives. The fittings carry distances from each
	# end in metres, in place of the office bays' horizontal and vertical UV.
	func fitting(shape: Array, center: Vector3, half: Vector3, kind: int) -> void:
		var positions: PackedVector3Array = shape[Mesh.ARRAY_VERTEX]
		var directions: PackedVector3Array = shape[Mesh.ARRAY_NORMAL]
		var indices: PackedInt32Array = shape[Mesh.ARRAY_INDEX]
		for i in indices:
			var point := positions[i] * half * 2.0
			vertices.append(center + point)
			normals.append((directions[i] / half).normalized())
			uv.append(Vector2(half.y - point.y, half.y + point.y))
			finish_uv.append(Vector2(kind, 0))

	func to_mesh(material: Material) -> ArrayMesh:
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_TEX_UV2] = finish_uv
		var mesh := ArrayMesh.new()
		mesh.resource_name = "VTX airfield | occupied service buildings"
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, material)
		return mesh

class Wall:
	var origin: Vector3
	var along: Vector3
	var normal: Vector3
	var face_id: int

	var vertical := Vector3.UP

	func point(metres: Vector2, inset: float) -> Vector3:
		return origin + along * metres.x + vertical * metres.y - normal * inset

	func panel(batch: Batch, rect: Rect2, kind: Surface, inset := 0.0) -> void:
		var metres: Array[Vector2] = corners(rect)
		var points: Array[Vector3] = []
		for corner in metres:
			points.append(point(corner, inset))
		batch.quad(points, metres, normal, kind, face_id)

	# Cut the opening out of the actual face before adding the reveal.
	func frame(batch: Batch, cell: Rect2, hole: Rect2, kind: Surface) -> void:
		var a := cell.position
		var b := cell.end
		var p := hole.position
		var q := hole.end
		panel(batch, Rect2(a.x, a.y, b.x - a.x, p.y - a.y), kind)
		panel(batch, Rect2(a.x, q.y, b.x - a.x, b.y - q.y), kind)
		panel(batch, Rect2(a.x, p.y, p.x - a.x, q.y - p.y), kind)
		panel(batch, Rect2(q.x, p.y, b.x - q.x, q.y - p.y), kind)

	func reveal(batch: Batch, outer: Rect2, inner: Rect2, inset: float,
			kind := Surface.REVEAL, start := 0.0) -> void:
		var lips := corners(outer)
		var frames := corners(inner)
		for i in range(4):
			var j := (i + 1) % 4
			batch.quad([point(lips[i], start), point(lips[j], start),
				point(frames[j], inset), point(frames[i], inset)],
				[lips[i], lips[j], frames[j], frames[i]], normal, kind, face_id)

	static func corners(rect: Rect2) -> Array[Vector2]:
		return [rect.position, Vector2(rect.end.x, rect.position.y),
			rect.end, Vector2(rect.position.x, rect.end.y)]

var owned_ids: Dictionary = {}
var stats: Dictionary = {}
var _material: ShaderMaterial


func build(world: Dictionary, night: float) -> bool:
	if not owned_ids.is_empty() or not world.get("vaderland", {}).has("airfield"):
		return false
	var batch := Batch.new()
	var centers := PackedVector2Array()
	var dimensions := PackedVector3Array()
	var pigments := PackedVector3Array()
	centers.resize(IDS.size())
	dimensions.resize(IDS.size())
	pigments.resize(IDS.size())
	var openings := {"glazed": 0, "shuttered": 0, "loading": 0, "roof_wells": 0}
	var hangar_soffit := INF
	for obstacle: Dictionary in world.get("obstacles", []):
		var id: String = obstacle.get("id", "")
		if id == "hangar" and obstacle.get("finish") == "hangar-roof":
			hangar_soffit = float(obstacle.center[2]) - float(obstacle.half[2])
		var index := IDS.find(id)
		# The original Operations office predates the service finish tag.
		var office := id == "operations" and not obstacle.has("finish")
		if index < 0 or obstacle.get("kind") != "box" or (not office and obstacle.get("finish") != "service"):
			continue
		var p: Array = obstacle["center"]
		var h: Array = obstacle["half"]
		var center := Vector3(p[0], p[2], -p[1])
		var half := Vector3(h[0], h[2], h[1])
		var anchor := Vector2(floorf(float(p[0]) + 0.5), floorf(float(p[1]) + 0.5))
		centers[index] = anchor
		var tint := Color.from_string(obstacle.get("color", ""), Color("#617079")).srgb_to_linear()
		pigments[index] = Vector3(tint.r, tint.g, tint.b)
		dimensions[index] = Vector3(half.x * 2.0, half.z * 2.0, half.y * 2.0)
		_build_block(batch, center, half, anchor, index, openings, obstacle.get("landable", true))
		owned_ids[id] = true
	if owned_ids.is_empty():
		return false
	var building_count := owned_ids.size()
	_add_fittings(batch, world, hangar_soffit)
	name = "Surveyed airport service façades"
	_material = ShaderMaterial.new()
	_material.shader = FINISH
	_material.set_shader_parameter("offices", OFFICES)
	_material.set_shader_parameter("alloy_scan", ALLOY)
	_material.set_shader_parameter("slate_scan", SLATE)
	_material.set_shader_parameter("asphalt", preload("res://world/surface_textures/asphalt-base.webp"))
	_material.set_shader_parameter("asphalt_normal", preload("res://world/surface_textures/asphalt-normal.webp"))
	_material.set_shader_parameter("asphalt_roughness", preload("res://world/surface_textures/asphalt-rough.webp"))
	_material.set_shader_parameter("survey_sky_day", SKY_DAY)
	_material.set_shader_parameter("survey_sky_night", SKY_NIGHT)
	_material.set_shader_parameter("block_anchors", centers)
	_material.set_shader_parameter("block_dimensions", dimensions)
	_material.set_shader_parameter("block_pigments", pigments)
	_material.set_shader_parameter("night_amount", clampf(night, 0.0, 1.0))
	var buildings := MeshInstance3D.new()
	buildings.name = "Airport service cladding, roofs and recessed bays"
	buildings.mesh = batch.to_mesh(_material)
	buildings.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(buildings)
	stats = {"buildings": building_count, "service_towers": int(owned_ids.has("tower")),
		"surveyed_fittings": owned_ids.size() - building_count,
		"draws": 1, "triangles": batch.vertices.size() / 3,
		"glazed_bays": openings.glazed, "shuttered_bays": openings.shuttered,
		"loading_bays": openings.loading, "roof_wells": openings.roof_wells}
	return true


func _add_fittings(batch: Batch, world: Dictionary, hangar_soffit: float) -> void:
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var cylinder := CylinderMesh.new()
	cylinder.radial_segments = 24
	cylinder.rings = 0
	cylinder.height = 1.0
	cylinder.top_radius = 0.5
	cylinder.bottom_radius = 0.5
	var shapes := {"box": box.get_mesh_arrays(), "cylinder": cylinder.get_mesh_arrays()}
	for obstacle: Dictionary in world.get("obstacles", []):
		var finish: String = obstacle.get("finish", "")
		var shape: String = obstacle.get("kind", "")
		if not FITTINGS.has(finish) or not shapes.has(shape):
			continue
		var id: String = obstacle["id"]
		# Other ports can share a finish. Only replace the airport's survey.
		if not (id == "hangar" or id.begins_with("hangar-wall-") or id.begins_with("terminal-lamp-")
				or id.begins_with("pickup-column-")
				or id.begins_with("airport-")):
			continue
		var p: Array = obstacle["center"]
		var h: Array = obstacle["half"]
		var center := Vector3(p[0], p[2], -p[1])
		var half := Vector3(h[0], h[2], h[1])
		if finish == "hangar-roof":
			_hangar(batch, center, half, true)
			_add_hangar_labels(center, half.x)
			# Aim down from the actual two centre luminaires on alternating
			# roof ribs. The light dies before it can reach the next portal.
			for i in [0,2,5,7]:
				for j in [1,4]:
					var spot := SpotLight3D.new()
					spot.position = center-half+Vector3(i*half.x*.25+.43,-.14,4.145+j*4.98)
					spot.rotation.x = -PI*.5
					spot.spot_range = 24.0
					spot.spot_angle = 29.
					spot.spot_attenuation = 2.
					spot.light_energy = 148.
					spot.light_volumetric_fog_energy = 2.1
					spot.light_color = preload("res://world/vtx_environment_finish.gd").WORK.linear_to_srgb()
					spot.shadow_enabled = true
					spot.distance_fade_enabled = true
					spot.distance_fade_shadow = 60.
					spot.distance_fade_begin = 115.
					spot.distance_fade_length = 32.
					add_child(spot)
		elif finish == "hangar-wall":
			# The wall survey extends 50 mm into the roof. Clip only the
			# visible skin at that joint instead of drawing overlapping faces.
			var overlap := maxf(0.0, center.y + half.y - hangar_soffit)
			center.y -= overlap * 0.5
			half.y -= overlap * 0.5
			_hangar(batch, center, half, false)
		else:
			batch.fitting(shapes[shape], center, half, FITTINGS[finish])
		owned_ids[id] = true


# Each eight-bay frame is entirely inside the surveyed lintel or jamb.
# The outer flanges and paired splices return into a recessed web. The
# work light sits in the remaining channel, clear of the through route.
static func _portal(batch: Batch, wall: Wall, width: float, height: float, roof: bool) -> void:
	var cell := Rect2(0, 0, width, height)
	var hole := cell.grow(-0.105)
	wall.frame(batch, cell, hole, Surface.HANGAR)
	var opening := hole.grow(-0.05)
	wall.reveal(batch, hole, opening, 0.46, Surface.HANGAR)
	wall.panel(batch, opening, Surface.HANGAR, 0.46)
	var u := wall.along if roof else wall.vertical
	var v := wall.vertical if roof else wall.along
	var run := width if roof else height
	var span := height if roof else width
	var n := wall.normal
	for k: float in [0.195, span-0.195]:
		var a := wall.origin + v*k - n*0.235 + u*0.16
		_member(batch,a,a+u*(run-0.32),n,0.08,0.43,Surface.HANGAR,1)
		var edge := a + n*0.16
		_member(batch,edge,edge+u*(run-0.32),n,0.18,0.12,Surface.HANGAR,2)
	var count := 14 if roof else 6
	var step := (run-0.60) / count
	var edge_start := wall.origin + u*.30 - n*.26
	for i in count:
		var start := edge_start + u*(i*step)
		var a := start + v*.28
		var b := start + u*step + v*(span-.28)
		if i%2 == 1:
			a += v*(span-.56)
			b -= v*(span-.56)
		if not roof or absf((i+.5)*step - (run-.6)*.5) > 6.4:
			_member(batch,a,b,n,.125,.18,Surface.HANGAR,1)
		if i > 0 and (not roof or absf(i*step - (run-.6)*.5) > 6.5):
			var splice := start+n*.105
			_member(batch,splice+v*.26,splice+v*(span-.26),n,.26,.25,Surface.HANGAR,2)
			for off: float in [.35,span-.35]:
				var pin := splice + v*off + n*.126
				_member(batch,pin-u*.057,pin+u*.057,n,.105,.045,Surface.HANGAR,3)
		# The joggle and seating blocks sit inside the sidewall pocket.
		if not roof and i in [0,2,4]:
			var collar := start + u*0.14 + n*0.08
			_member(batch,collar+v*0.21,collar+v*(span-0.21),n,0.206,0.205,Surface.HANGAR,1)
			for edge:float in [0.313,span-0.313]:
				var pin := collar+v*edge+n*0.12
				_member(batch,pin-u*0.038,pin+u*0.038,n,0.079,0.041,Surface.HANGAR,3)
		# The through-route retains its warm and cool approach cues.
		var lead := start+v*(.398 if roof else span*.5)+n*.194
		var tone := 4 if lead.z < -45.0 else 5
		_member(batch,lead+u*.025,lead+u*(step-.025),n,.19,.114,Surface.HANGAR,1)
		_member(batch,lead+u*.081+n*.058,lead+u*(step-.081)+n*.058,n,.096,.01,Surface.HANGAR,tone)
	if roof:
		var plate := wall.origin + u*(width*.5) + v*1.088 - n*.225
		_member(batch,plate-u*6.55,plate+u*6.55,n,1.04,.20,Surface.HANGAR,1)


static func _side_truss(batch: Batch, wall: Wall, bay: float, i: int, height: float) -> void:
	var a := wall.origin + wall.along*(i*bay+.42) + wall.vertical*2.21 - wall.normal*.178
	var b := a + wall.along*(bay-.84)
	var length := height-3.1
	var cap := wall.vertical*length
	for p: Vector3 in [a,b]:
		_member(batch,p,p+cap,wall.normal,.17,.245,Surface.HANGAR,2)
		for y: float in [.35, length*.52, length-.43]:
			var pad := p + wall.vertical*y + wall.normal*.096
			_member(batch,pad-wall.vertical*.262,pad+wall.vertical*.262,wall.normal,.295,.108,Surface.HANGAR,1)
			for dy: float in [-.158,.158]:
				var mid := pad + wall.normal*.055 + wall.vertical*dy
				_member(batch,mid-wall.along*.046,mid+wall.along*.046,wall.normal,.09,.031,Surface.HANGAR,3)
	var knee := a + cap*.642
	_member(batch,knee,b+cap*.642,wall.normal,.21,.203,Surface.HANGAR,2)
	var low := a if i%2==0 else b
	var high := b if i%2==0 else a
	_member(batch,low,high+cap*.642,wall.normal,.285,.171,Surface.HANGAR,2)
	var lamp := a+wall.along*.28+wall.normal*.048
	_member(batch,lamp,lamp+cap*.584,wall.normal,.14,.064,Surface.HANGAR,6)


# The portal remains fully open. Recess the eight structural bays into the two
# surveyed sidewalls and the soffit, leaving the lintel and columns at full size.
static func _hangar(batch: Batch, center: Vector3, half: Vector3, roof: bool) -> void:
	var size := half * 2.0
	var bay := size.x / 8.0
	for side in OUTWARD.size():
		var wall := _side_wall(center, half, side, 0)
		var span := size.z if side < 2 else size.x
		if side < 2:
			_portal(batch, wall, span, size.y, roof)
		elif roof:
			wall.panel(batch, Rect2(0, 0, span, size.y), Surface.HANGAR)
		else:
			for i in 8:
				var cell := Rect2(bay * i, 0, bay, size.y)
				var rim := cell.grow_individual(-0.18, -1.99, -0.18, -0.54)
				var skin := rim.grow(-0.084)
				wall.frame(batch, cell, rim, Surface.HANGAR)
				wall.reveal(batch, rim, skin, 0.285, Surface.HANGAR)
				wall.panel(batch, skin, Surface.HANGAR, 0.285)
				_side_truss(batch, wall, bay, i, size.y)
	if not roof:
		_flat(batch, center - Vector3.UP * half.y, half, Vector3.DOWN, Surface.HANGAR, 0)
		return
	_flat(batch, center + Vector3.UP * half.y, half, Vector3.UP, Surface.HANGAR, 0)
	var ceiling := Wall.new()
	ceiling.origin = center - half
	ceiling.normal = Vector3.DOWN
	ceiling.along = Vector3.RIGHT
	ceiling.vertical = Vector3.BACK
	for i in 8:
		var cell := Rect2(bay * i, 0, bay, size.z)
		var hole := cell.grow_individual(-0.20, -1.46, -0.20, -1.46)
		var recess := hole.grow(-0.10)
		ceiling.frame(batch, cell, hole, Surface.HANGAR)
		ceiling.reveal(batch, hole, recess, 0.34, Surface.HANGAR)
		ceiling.panel(batch, recess, Surface.HANGAR, 0.34)
		for side: float in [0.43, bay-0.43]:
			var start := ceiling.origin + Vector3.RIGHT*(i*bay+side) + Vector3.UP*.145 + Vector3.BACK*1.66
			_member(batch,start,start+Vector3.BACK*(size.z-3.32),Vector3.DOWN,.20,.268,Surface.HANGAR,2)
			for j in 6:
				var light := start + Vector3.BACK*(.55+j*4.98) - Vector3.UP*.134
				_member(batch,light,light+Vector3.BACK*3.87,Vector3.DOWN,.091,.013,Surface.HANGAR,6)


func _add_hangar_labels(center: Vector3, half_width: float) -> void:
	for side: float in [-1.0, 1.0]:
		var label := Label3D.new()
		label.text = "HANGAR   A"
		label.font_size = 128
		label.outline_size = 0
		label.modulate = Color("#f6d595")
		label.pixel_size = 0.94 / label.font_size
		label.scale.x = 1.72
		label.position = center + Vector3.RIGHT * side * (half_width - 0.111)
		label.rotation.y = side * PI * 0.5
		label.double_sided = false
		label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(label)


func set_simulation_time(seconds: float) -> void:
	if _material != null:
		_material.set_shader_parameter("scenery_clock", maxf(seconds, 0.0))


static func _side_wall(center: Vector3, half: Vector3, side: int, face_id: int) -> Wall:
	var wall := Wall.new()
	wall.face_id = face_id
	wall.normal = OUTWARD[side]
	wall.along = Vector3.FORWARD if side < 2 else Vector3.RIGHT
	var half_span := half.z if side < 2 else half.x
	var depth := half.x if side < 2 else half.z
	wall.origin = center + wall.normal * depth - wall.along * half_span - Vector3.UP * half.y
	return wall


static func _flat(batch: Batch, center: Vector3, half: Vector3, normal: Vector3,
		kind: Surface, face_id: int, rim := 0.0) -> void:
	var x := Vector3.RIGHT * half.x
	var z := Vector3.BACK * half.z
	var uv := Rect2(rim, rim, half.x * 2.0, half.z * 2.0)
	if kind == Surface.PLANT:
		uv.size = Vector2.ONE
	batch.quad([center - x - z, center + x - z, center + x + z, center - x + z],
		Wall.corners(uv), normal, kind, face_id)


# Inside the two non-landable roof wells, build shallow ventilation housings
# from open-bottom boxes. Nothing protrudes above the surveyed coping.
static func _roof_plant(batch: Batch, floor_center: Vector3, half: Vector3, face_id: int) -> void:
	var count := maxi(2, floori((half.z * 2.0 - 4.0) / 6.6))
	var pitch := (half.z * 2.0 - 4.0) / count
	for side: float in [-1.0, 1.0]:
		for i in count:
			var tall := 0.53 if i % 2 == 0 else 0.36
			var extent := Vector3(minf(2.1, half.x * 0.21), tall * 0.5, pitch * 0.32)
			var center := floor_center + Vector3(side * half.x * 0.49, extent.y,
				(i + 0.5 - 0.5 * count) * pitch)
			for edge in OUTWARD.size():
				var wall := _side_wall(center, extent, edge, face_id)
				var width := 2.0 * (extent.z if edge < 2 else extent.x)
				wall.panel(batch, Rect2(0, 0, width, tall), Surface.PLANT)
			_flat(batch, center + Vector3.UP * extent.y, extent, Vector3.UP, Surface.PLANT, face_id)


# A course is a section through a shell, with its height in metres, setback,
# section exponent (2 = ellipse, 0 = the full survey rectangle), and finish
# on the surface arriving at it. The last skin closes at the contact deck.
static func _courses(index: int, h: float) -> Array:
	var rows := [[0.0, 0.08, 7, Surface.KEEL], [0.27, 0.0, 7, Surface.KEEL],
		[0.51, 0.22, 6, Surface.SPINE], [0.60, 0.29, 6, Surface.TRACER]]
	match IDS[index]:
		"tower":
			# Flared observation gallery, paired swept legs and a canted crown.
			rows.append_array([[1.10, 0.65, 4, Surface.KEEL], [5.5, 0.90, 3, Surface.GLAZING],
				[6.6, 0.06, 3, Surface.SPINE], [6.74, 0.04, 3, Surface.TRACER],
				[7.1, 0.05, 3, Surface.KEEL], [11.5, 1.6, 2.6, Surface.SPINE],
				[19.0, 2.14, 2.45, Surface.GLAZING], [33.0, 2.36, 2.25, Surface.GLAZING],
				[41.5, 1.94, 2.28, Surface.GLAZING], [43.0, 1.48, 2.3, Surface.KEEL],
				[43.17, 1.42, 2.3, Surface.TRACER], [45.9, 0.08, 2.7, Surface.SPINE],
				[46.33, 0.0, 2.7, Surface.KEEL], [46.49, 0.06, 2.7, Surface.TRACER],
				[46.8, 1.18, 2.7, Surface.KEEL], [51.7, 0.25, 2.75, Surface.GLAZING],
				[52.0, 0.0, 2.75, Surface.SPINE], [52.16, 0.0, 2.75, Surface.TRACER],
				[52.5, 0.51, 2.7, Surface.KEEL], [55.9, 0.98, 2.6, Surface.GLAZING],
				[h - 0.45, 0.08, 2.7, Surface.SPINE], [h - 0.28, 0.02, 2.7, Surface.TRACER],
				[h, 0.09, 2.7, Surface.COPING], [h, 0.68, 2.7, Surface.COPING],
				[h - 2.95, 1.27, 2.7, Surface.KEEL]])
		"ridge-block":
			# The folded ridge rolls over the roof well at both ends.
			rows.append_array([[1.15, 0.38, 6, Surface.KEEL], [5.0, 1.5, 5, Surface.GLAZING],
				[6.25, 0.1, 6, Surface.SPINE], [6.4, 0.04, 6, Surface.TRACER], [6.8, 0.15, 6, Surface.KEEL],
				[7.35, 0.83, 4.5, Surface.KEEL], [13.0, 1.37, 4, Surface.GLAZING],
				[15.3, 0.83, 4, Surface.GLAZING], [16.0, 0.04, 5, Surface.SPINE],
				[16.18, 0.02, 5, Surface.TRACER], [16.73, 1.6, 4, Surface.KEEL],
				[h - 1.23, 0.48, 4.3, Surface.GLAZING], [h - 0.55, 0.04, 5, Surface.KEEL],
				[h - 0.35, 0.0, 5, Surface.TRACER], [h, 0.13, 5, Surface.COPING],
				[h, 1.2, 5, Surface.COPING], [h - 4.85, 2.5, 5, Surface.KEEL]])
		"workshop", "freight":
			rows.append_array([[h * 0.64, 0.58, 8, Surface.SHUTTER], [h * 0.69, 0.08, 8, Surface.KEEL],
				[h * 0.71, 0.08, 8, Surface.TRACER], [h * 0.74, 1.26, 8, Surface.SPINE],
				[h - 0.87, 0.68, 7, Surface.GLAZING]])
		"dispatch":
			rows.append_array([[4.3, 1.7, 4, Surface.GLAZING], [5.6, 0.18, 4, Surface.SPINE],
				[5.77, 0.06, 4, Surface.TRACER], [6.3, 1.15, 4, Surface.KEEL],
				[10.9, 1.69, 3, Surface.GLAZING], [14.9, 0.35, 3, Surface.GLAZING],
				[15.4, 0.05, 3.1, Surface.SPINE], [15.57, 0.09, 3.1, Surface.TRACER],
				[16.1, 1.55, 3, Surface.KEEL], [h - 0.87, 0.4, 4, Surface.GLAZING]])
		"operations":
			rows.append_array([[1.3, 0.68, 4, Surface.SPINE], [5.0, 1.32, 4, Surface.GLAZING],
				[6.4, 0.3, 4.5, Surface.KEEL], [6.57, 0.18, 4.5, Surface.TRACER],
				[7.1, 0.68, 3.5, Surface.SPINE], [10.9, 1.6, 3.1, Surface.GLAZING],
				[11.5, 1.45, 3.1, Surface.KEEL], [h - 0.87, 0.25, 3.8, Surface.GLAZING]])
		_:
			# A continuous curved concourse under the cantilevered flight deck.
			rows.append_array([[h * 0.43, 1.69, 3.5, Surface.GLAZING], [h * 0.52, 0.25, 4, Surface.SPINE],
				[h * 0.535, 0.07, 4, Surface.TRACER], [h * 0.56, 1.53, 3, Surface.KEEL],
				[h - 0.87, 0.67, 3, Surface.GLAZING]])
	if IDS[index] not in ["tower", "ridge-block"]:
		rows.append_array([[h - 0.64, 0.38, 4.8, Surface.KEEL], [h - 0.46, 0.26, 5, Surface.TRACER],
			[h - 0.16, 0.08, 8, Surface.SPINE], [h - 0.07, 0, 0, Surface.COPING], [h, 0, 0, Surface.COPING]])
	return rows


# Map a point on the unit square to a point on a superellipse. Height
# modulation is continuous across corners. Flight decks are never modulated.
static func _skin(foot: Vector3, half: Vector3, index: int, ray: Vector3, row: Array) -> Vector3:
	var e := float(row[2])
	var scale: float = 1.0 if e == 0.0 else pow(pow(absf(ray.x), e) + pow(absf(ray.z), e), -1.0 / e)
	var x := ray.x * scale
	var z := ray.z * scale
	var y := float(row[0])
	var inset := float(row[1])
	var h := half.y * 2.0
	var wing := x * 0.8 + z * 0.6
	if IDS[index] == "tower":
		y -= maxf(0.0, 1.0 + wing) * (0.44 * smoothstep(5, 26, y) + 0.49 * smoothstep(38, 52, y))
	elif IDS[index] == "ridge-block":
		var arch := 0.5 + 0.5 * cos(z * TAU * 1.5)
		y -= smoothstep(6.9, 21.7, y) * (3.0 * arch + 0.9 * (1.0 - absf(x)))
	elif y > 0.61 and y < h - 0.88:
		y += sin(PI * y / h) * (wing * h * 0.088 if index >= 3 else 0.39 * cos(2.0 * PI * z))
	return foot + Vector3(x * (half.x - inset), y, z * (half.z - inset))


# The two closed freight buildings have eight stations per loading door.
# Use their original rounded lower and upper contours as the outer edges.
# The roller strips, inspection lights and head seal turn into that shell.
static func _loading_leaf(batch: Batch, a: Vector3,b: Vector3,c: Vector3,d: Vector3,
		u: float,v: float,out: Vector3,face: int,station: int) -> void:
	var profile := [[0.0,0.0],[0.09,0.13,Surface.KEEL],[0.16,0.42,Surface.GUIDE],
		[0.32,0.43,Surface.KEEL],[1.80,0.43,Surface.SHUTTER],
		[1.88,0.46,Surface.GUIDE],[1.95,0.54,Surface.KEEL],
		[2.42,0.54,Surface.SIGHT],[2.49,0.46,Surface.KEEL],[2.56,0.43,Surface.GUIDE],
		[-0.35,0.43,Surface.SHUTTER],[-0.24,0.54,Surface.KEEL],
		[-0.12,0.54,Surface.KEEL],[0.0,0.0,Surface.GUIDE]]
	var left := a
	var right := b
	for j in range(1,profile.size()):
		var row: Array = profile[j]
		var h: float = row[0]
		var inset: float = row[1]
		var y0 := a.y+h if h>0.0 else d.y+h
		var y1 := b.y+h if h>0.0 else c.y+h
		var p := a.lerp(d,(y0-a.y)/(d.y-a.y))-out*inset
		var q := b.lerp(c,(y1-b.y)/(c.y-b.y))-out*inset
		var finish: Surface = row[2]
		if finish==Surface.SIGHT and station in [0,7]:
			finish = Surface.SHUTTER
		batch.quad([left,right,q,p],[Vector2(u,left.y),Vector2(v,right.y),
			Vector2(v,q.y),Vector2(u,p.y)],out,finish,face)
		if finish==Surface.SIGHT and station!=1:
			# A glazing bar receives the light against the back of the panel.
			_member(batch,left+out*0.036,p+out*0.036,out,0.079,0.091,Surface.GUIDE,face)
		left = p
		right = q

# Bolted shoe, pressure strips and a single protected interlock at hand
# height. The outer plate is inset from the original box by 15 mm.
static func _dock_jamb(batch: Batch, origin: Vector3, out: Vector3, along: Vector3,
		height: float, face: int, controller: bool) -> void:
	var up := Vector3.UP
	var knee := height*0.43
	_member(batch,origin+up*0.16,origin+up*0.89,out,0.855,0.558,Surface.KEEL,face)
	for direction: float in [-1.0,1.0]:
		var web := origin + along*direction*0.365
		_member(batch,web+up*0.75,web+up*knee,out,0.143,0.49,Surface.GUIDE,face)
		var toe := origin+out*0.272+along*direction*0.246
		_member(batch,toe+up*0.934,toe+up*1.76,out,0.100,0.024,Surface.WARNING,face)
		for level: float in [0.32,0.68,knee-0.12]:
			var bolt := toe+up*level+out*0.010
			_member(batch,bolt-along*0.042,bolt+along*0.042,out,0.084,0.029,Surface.GUIDE,face)
	if controller:
		var panel := origin+up*1.36+out*0.27
		_member(batch,panel-up*0.234,panel+up*0.234,out,0.24,0.033,Surface.KEEL,face)
		_member(batch,panel+up*0.105+out*0.020,panel+up*0.172+out*0.020,out,0.115,0.005,Surface.LOCK,face)
		_member(batch,panel-up*0.129+out*0.019,panel+up*0.025+out*0.019,out,0.13,0.005,Surface.GUIDE,face)


static func _build_block(batch: Batch, center: Vector3, half: Vector3, _anchor: Vector2,
		index: int, openings: Dictionary, landable: bool) -> void:
	var foot := center - Vector3.UP * half.y
	var rows := _courses(index, half.y * 2.0)
	var tower: bool = IDS[index] == "tower"
	var ridge: bool = IDS[index] == "ridge-block"
	var floor_y := half.y * 2.0 - (2.95 if tower else 4.85)
	for side in 4:
		var out: Vector3 = OUTWARD[side]
		var along := Vector3.FORWARD if side < 2 else Vector3.RIGHT
		var width := (half.z if side < 2 else half.x) * 2.0
		var spacing := 5.1 if IDS[index] == "arcade" else (10.2 if IDS[index] == "workshop" else 8.5)
		var bays := 4 if tower else maxi(3, roundi(width / (7.5 if ridge else spacing)))
		var segments := bays * 8
		var face := index * 4 + side
		var previous: Array[Vector3] = []
		for i in range(segments + 1):
			var t := float(i) / segments
			var ray := out + along * (2.0 * t - 1.0)
			var points: Array[Vector3] = []
			for row: Array in rows:
				points.append(_skin(foot, half, index, ray, row))
			if not landable:
				points[-1].y = foot.y + floor_y
			if i > 0:
				var u := width * (t - 1.0 / segments)
				var v := width * t
				for layer in range(1, rows.size()):
					var kind: Surface = rows[layer][3]
					var a := previous[layer - 1]
					var b := points[layer - 1]
					var c := points[layer]
					var d := previous[layer]
					if kind==Surface.SHUTTER:
						_loading_leaf(batch,a,b,c,d,u,v,out,face,(i-1)%8)
						if i%8==0:
							openings.loading += 1
							openings.shuttered += 1
						continue
					var normal := out
					if not landable and layer == rows.size() - 1:
						normal = -out
					elif not landable and layer == rows.size() - 2:
						normal = Vector3.UP
					batch.quad([a, b, c, d], [Vector2(u, a.y), Vector2(v, b.y),
						Vector2(v, c.y), Vector2(u, d.y)], normal, kind, face)
					if kind == Surface.GLAZING and i%8 == 0:
						openings.glazed += 1
				if not landable:
					# The floor of the mechanical well terminates inside its curved rim.
					var mid := foot + Vector3.UP * floor_y
					var d0 := previous[-1] - mid
					var d1 := points[-1] - mid
					var a0 := mid + Vector3(d0.x, 0, d0.z) * 0.05
					var a1 := mid + Vector3(d1.x, 0, d1.z) * 0.05
					batch.quad([previous[-1], points[-1], a1, a0], Wall.corners(Rect2(u, 0, v-u, 5)),
						Vector3.UP, Surface.KEEL, face)
			previous = points
		_frames(batch, foot, half, index, face, out, along, bays)
	if landable:
		_flat(batch, foot + Vector3.UP * half.y * 2.0, half, Vector3.UP, Surface.ROOF, index * 4)
	else:
		var floor_center := foot + Vector3.UP * floor_y
		_flat(batch, floor_center - Vector3.UP * 0.02, half * 0.08, Vector3.UP, Surface.KEEL, index * 4)
		_roof_plant(batch, floor_center, half * 0.71, index * 4)
		openings.roof_wells += 1


# Square-section structural members are oriented in each facade's vertical
# plane. The profiles are set back behind the surveyed limit at both ends.
static func _member(batch: Batch, a: Vector3, b: Vector3, normal: Vector3,
		width: float, depth: float, finish: Surface, face: int) -> void:
	var span := b - a
	var tangent := span.normalized().cross(normal).normalized()
	var web := tangent * width * 0.5
	var web_depth := normal * depth * 0.5
	var edge := [web + web_depth, -web + web_depth, -web - web_depth, web - web_depth]
	for i in 4:
		var p: Vector3 = edge[i]
		var q: Vector3 = edge[(i + 1) % 4]
		batch.quad([a+p, a+q, b+q, b+p], Wall.corners(Rect2(0, 0, p.distance_to(q), span.length())),
			p + q, finish, face)
	for point: Vector3 in [a,b]:
		batch.quad([point+edge[0], point+edge[1], point+edge[2], point+edge[3]],
			Wall.corners(Rect2(0, 0, width, depth)), span if point == b else -span, finish, face)


static func _frames(batch: Batch, foot: Vector3, half: Vector3, index: int,
		face: int, out: Vector3, along: Vector3, bays: int) -> void:
	var depth := half.x if absf(out.x) > 0.5 else half.z
	var extent := half.z if absf(out.x) > 0.5 else half.x
	var h := 2.0 * half.y
	var start := foot + out * (depth - 0.30)
	var lift := Vector3.UP
	var pitch := (2.0 * extent - 1.2) / bays
	var id: String = IDS[index]
	if id == "tower":
		# The slender shaft is carried between four splayed corner frames.
		# Keep the outside edge at the survey even at the narrowest level.
		for sign_x: float in [-1.0,1.0]:
			var toe := start + along * (extent - 0.7) * sign_x + lift * 0.26
			var knuckle := start + along * 3.38 * sign_x + lift * 15.5
			var fork := start + along * 2.63 * sign_x + lift * 31.8
			var ear := start + along * (extent - 1.0) * sign_x + lift * 45.86
			var points := [toe, knuckle, fork, ear]
			for i in 3:
				var a: Vector3 = points[i]
				var b: Vector3 = points[i+1]
				_member(batch, a, b, out, 0.94, 0.47, Surface.SPINE, face)
				_member(batch, a+out*0.25, b+out*0.25, out, 0.095, 0.04, Surface.TRACER, face)
			for p: Vector3 in [toe + lift*0.49, knuckle, fork, ear]:
				_member(batch, p, p-out*4.35, along, 0.46, 0.43, Surface.KEEL, face)
			_member(batch, ear-lift*0.20, ear-lift*0.20-out*5.25+lift*2.08, along,
				0.62, 0.62, Surface.SPINE, face)
		return
	if id in ["workshop", "freight"]:
		# Doors are closed, recessed loading shutters. Each jamb carries the
		# deck edge above it and a protected work light faces the apron.
		for i in range(bays+1):
			var a := start + along * (0.6-extent+pitch*i)
			var c := a + lift*(h-0.57)
			_member(batch, a, c, out, 0.66, 0.52, Surface.SPINE, face)
			_dock_jamb(batch,a,out,along,h,face,i<bays)
			if i == bays:
				break
			for s: int in [0,1]:
				var end := a + along * (s * pitch)
				var shoulder := end + along*(1.17 if s==0 else -1.17) + lift*h*.65
				_member(batch, end+lift*h*.43, shoulder, out,.38,.44,Surface.SPINE,face)
			_member(batch, a+lift*h*.65, a+along*pitch+lift*h*.65, out,.38,.48,Surface.KEEL,face)
			_member(batch, a+lift*(h*.65-.16)+along*1.15+out*.245,
				a+lift*(h*.65-.16)+along*(pitch-1.15)+out*.245,out,.087,.045,Surface.WORK,face)
		return
	if id == "ridge-block":
		# Each pair of ribs follows the folded crest of the roof behind it.
		for i in range(bays+1):
			var t := (0.6+pitch*i)/extent-1.0
			var a := start + along * t * extent
			var top := _skin(foot,half,index,out+along*t,[h-0.55,.34,5])
			var shoulder := a + lift * 15.73
			_member(batch, a, shoulder, out,.57,.46,Surface.SPINE,face)
			_member(batch, shoulder, top, out,.55,.38,Surface.SPINE,face)
			if i < bays:
				var diagonal := along*pitch
				_member(batch, a+lift*6.3, shoulder+diagonal, out,.40,.42,Surface.SPINE,face)
				_member(batch, a+lift*6.3+diagonal, shoulder, out,.30,.45,Surface.KEEL,face)
				_member(batch, a+out*.25+lift*.72, a+out*.25+lift*5.53,out,.115,.045,Surface.TRACER,face)
		return
	for i in range(bays):
		var a := start + along * (0.6-extent+pitch*i)
		if id == "operations" or id == "dispatch":
			# Paired inclined legs hold the cantilever. The open V preserves
			# visibility through the observation gallery.
			var mid := a+along*pitch*0.5
			var knee := mid + lift*h*.43
			for s: int in [-1,1]:
				var low := mid+along*s*pitch*.39+lift*.31
				var high := mid+along*s*pitch*.48+lift*(h-.54)
				_member(batch, low, knee, out,.54,.44,Surface.SPINE,face)
				_member(batch, knee, high, out,.47,.42,Surface.SPINE,face)
			_member(batch,knee,knee-out*3.65,along,.65,.77,Surface.KEEL,face)
			_member(batch,knee-along*.39+out*.24,knee+along*.39+out*.24,out,.21,.064,Surface.TRACER,face)
		else:
			# Tall portal arches around the arrivals concourse, close-spaced
			# shaded colonnade around the arcade.
			var top := h - 0.49
			var spring := h * (0.39 if id=="terminal" else 0.58)
			var last := a + lift * spring
			_member(batch,a,last,out,.54,.5,Surface.SPINE,face)
			for j in range(1,13):
				var theta := PI*j/12.0
				var next := a+along*pitch*0.5*(1.0-cos(theta))+lift*(spring+(top-spring)*sin(theta))
				_member(batch,last,next,out,.48,.42,Surface.SPINE,face)
				_member(batch,last+out*.227,next+out*.227,out,.085,.046,Surface.TRACER,face)
				last = next
			_member(batch, a+along*pitch, last,out,.54,.5,Surface.SPINE,face)
