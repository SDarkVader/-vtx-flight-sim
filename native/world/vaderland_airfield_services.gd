extends Node3D
## Airport service façades and the separate legacy service tower on their survey boxes.

const FINISH := preload("res://world/vaderland_airfield_services.gdshader")
const OFFICES := preload("res://world/facade_textures/meridian-offices.webp")
const ALLOY := preload("res://world/facade_textures/airfield-service-alloy-base.webp")
const SLATE := preload("res://world/facade_textures/slate-base.webp")
const SKY_DAY := preload("res://world/facade_textures/sky-day.webp")
const SKY_NIGHT := preload("res://world/environment_textures/sky-night.webp")
const IDS := ["workshop", "freight", "ridge-block", "dispatch", "arcade", "terminal", "tower"]
# Native scene axes are east/up/south. Increasing bay coordinates are east or north.
const OUTWARD := [Vector3.LEFT, Vector3.RIGHT, Vector3.BACK, Vector3.FORWARD]

enum Surface { CLADDING, REVEAL, SHUTTER, GLAZING, ROOF, TOWER }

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
		for i in order:
			vertices.append(points[i])
			normals.append(-normal if reversed else normal)
			uv.append(metres[i])
			finish_uv.append(Vector2(kind, face_id))

	func to_mesh(material: Material) -> ArrayMesh:
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_TEX_UV2] = finish_uv
		var mesh := ArrayMesh.new()
		mesh.resource_name = "Photographed airport service blocks"
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, material)
		return mesh

class Wall:
	var origin: Vector3
	var along: Vector3
	var normal: Vector3
	var face_id: int

	func point(metres: Vector2, inset: float) -> Vector3:
		return origin + along * metres.x + Vector3.UP * metres.y - normal * inset

	func panel(batch: Batch, rect: Rect2, kind: Surface, inset := 0.0) -> void:
		var metres: Array[Vector2] = corners(rect)
		var points: Array[Vector3] = []
		for corner in metres:
			points.append(point(corner, inset))
		batch.quad(points, metres, normal, kind, face_id)

	func reveal(batch: Batch, outer: Rect2, inner: Rect2, inset: float) -> void:
		var lips := corners(outer)
		var frames := corners(inner)
		for i in range(4):
			var j := (i + 1) % 4
			batch.quad([point(lips[i], 0.0), point(lips[j], 0.0),
				point(frames[j], inset), point(frames[i], inset)],
				[lips[i], lips[j], frames[j], frames[i]], normal, Surface.REVEAL, face_id)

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
	centers.resize(IDS.size())
	dimensions.resize(IDS.size())
	var openings := {"glazed": 0, "shuttered": 0, "loading": 0}
	for obstacle: Dictionary in world.get("obstacles", []):
		var id: String = obstacle.get("id", "")
		var index := IDS.find(id)
		if index < 0 or obstacle.get("kind") != "box" or obstacle.get("finish") != "service":
			continue
		var p: Array = obstacle["center"]
		var h: Array = obstacle["half"]
		var center := Vector3(p[0], p[2], -p[1])
		var half := Vector3(h[0], h[2], h[1])
		var anchor := Vector2(floorf(float(p[0]) + 0.5), floorf(float(p[1]) + 0.5))
		centers[index] = anchor
		dimensions[index] = Vector3(half.x * 2.0, half.z * 2.0, half.y * 2.0)
		_build_block(batch, center, half, anchor, index, openings)
		owned_ids[id] = true
	if owned_ids.is_empty():
		return false
	name = "Surveyed airport service façades"
	_material = ShaderMaterial.new()
	_material.shader = FINISH
	_material.set_shader_parameter("offices", OFFICES)
	_material.set_shader_parameter("alloy_scan", ALLOY)
	_material.set_shader_parameter("slate_scan", SLATE)
	_material.set_shader_parameter("sky_day", SKY_DAY)
	_material.set_shader_parameter("sky_night", SKY_NIGHT)
	_material.set_shader_parameter("block_anchors", centers)
	_material.set_shader_parameter("block_dimensions", dimensions)
	_material.set_shader_parameter("night_amount", clampf(night, 0.0, 1.0))
	var buildings := MeshInstance3D.new()
	buildings.name = "Airport service cladding, roofs and recessed bays"
	buildings.mesh = batch.to_mesh(_material)
	buildings.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(buildings)
	stats = {"buildings": owned_ids.size(), "service_towers": int(owned_ids.has("tower")),
		"draws": 1, "triangles": batch.vertices.size() / 3,
		"glazed_bays": openings.glazed, "shuttered_bays": openings.shuttered,
		"loading_bays": openings.loading}
	return true


func set_simulation_time(seconds: float) -> void:
	if _material != null:
		_material.set_shader_parameter("scenery_clock", maxf(seconds, 0.0))


static func _build_block(batch: Batch, center: Vector3, half: Vector3, anchor: Vector2,
		index: int, openings: Dictionary) -> void:
	var total_height := half.y * 2.0
	var first_level := minf(5.4, total_height * 0.52)
	var upper := total_height - first_level - 0.82
	var storeys := maxi(1, floori(upper / 4.25 + 0.5))
	for side in range(OUTWARD.size()):
		var wall := Wall.new()
		wall.face_id = index * 4 + side
		wall.normal = OUTWARD[side]
		wall.along = Vector3.FORWARD if side < 2 else Vector3.RIGHT
		var half_span := half.z if side < 2 else half.x
		var depth := half.x if side < 2 else half.z
		wall.origin = center + wall.normal * depth - wall.along * half_span - Vector3.UP * half.y
		var span := 2.0 * half_span
		# The browser's legacy tall service building has simple glazing bands on its actual faces.
		if IDS[index] == "tower":
			wall.panel(batch, Rect2(0.0, 0.0, span, total_height), Surface.TOWER)
			continue
		var columns := maxi(2, floori(span / 6.4 + 0.5))
		var pitch := span / columns
		var face := float([-3, 3, -7, 7][side])
		var spine := floori(columns * lerpf(0.24, 0.70, _hash(anchor + Vector2.ONE * face)))
		for level in range(-1, storeys):
			var ground := level == -1
			var row_height := first_level if ground else upper / storeys
			var y := 0.0 if ground else first_level + row_height * level
			for column in range(columns):
				var cell := Vector2(column, level)
				var room := _hash(cell + anchor + Vector2.ONE * face)
				var tenancy := _hash(((cell + Vector2.ONE) / 2.0).floor() + anchor + Vector2.ONE * face)
				var core := column == spine
				var closed := core or (level > 0 and room > 0.78 and tenancy > 0.58)
				var loading := ground and (core or (total_height < 15.0 and room > 0.32
					and column > 0 and column < columns - 1))
				var cell_bounds := Rect2(column * pitch, y, pitch, row_height)
				_bay(batch, wall, cell_bounds, ground, loading, closed)
				if loading:
					openings.loading += 1
				elif closed:
					openings.shuttered += 1
				else:
					openings.glazed += 1
		wall.panel(batch, Rect2(0.0, total_height - 0.82, span, 0.82), Surface.CLADDING)

	var roof := center + Vector3.UP * half.y
	var base := center - Vector3.UP * half.y
	var x := Vector3.RIGHT * half.x
	var z := Vector3.BACK * half.z
	var roof_uv: Array[Vector2] = [Vector2.ZERO, Vector2(half.x * 2.0, 0.0),
		Vector2(half.x * 2.0, half.z * 2.0), Vector2(0.0, half.z * 2.0)]
	batch.quad([roof - x - z, roof + x - z, roof + x + z, roof - x + z],
		roof_uv, Vector3.UP, Surface.ROOF, index * 4)
	batch.quad([base - x - z, base + x - z, base + x + z, base - x + z],
		roof_uv, -Vector3.UP, Surface.ROOF, index * 4)


static func _bay(batch: Batch, wall: Wall, cell: Rect2, ground: bool, loading: bool, closed: bool) -> void:
	var bottom := 0.035 if loading else (0.32 if ground else 0.43)
	var top := 0.81 if loading else (0.84 if ground else 0.88)
	var outer := Rect2(cell.position + cell.size * Vector2(0.12, bottom),
		cell.size * Vector2(0.76, top - bottom))
	var inner := Rect2(outer.position + cell.size * Vector2(0.029, 0.047),
		outer.size - cell.size * Vector2(0.058, 0.084))
	var a := cell.position
	var b := cell.end
	var p := outer.position
	var q := outer.end
	wall.panel(batch, Rect2(a.x, a.y, b.x - a.x, p.y - a.y), Surface.CLADDING)
	wall.panel(batch, Rect2(a.x, q.y, b.x - a.x, b.y - q.y), Surface.CLADDING)
	wall.panel(batch, Rect2(a.x, p.y, p.x - a.x, q.y - p.y), Surface.CLADDING)
	wall.panel(batch, Rect2(q.x, p.y, b.x - q.x, q.y - p.y), Surface.CLADDING)
	var inset := 0.27 if loading else 0.23
	wall.reveal(batch, outer, inner, inset)
	wall.panel(batch, inner, Surface.SHUTTER if closed or loading else Surface.GLAZING, inset)


static func _hash(anchor: Vector2) -> float:
	var p := Vector3(anchor.x, anchor.y, anchor.x) * 0.1031
	p -= p.floor()
	p += Vector3.ONE * p.dot(Vector3(p.y, p.z, p.x) + Vector3.ONE * 33.33)
	return fposmod((p.x + p.y) * p.z, 1.0)
