extends Node3D
## The Road vertical-loops.js profiles include the banks, track normals, steelwork
## and gate stations. All trim stays outside the measured running surface.

const FINISH := preload("res://world/loop_structure.gdshader")
const ASPHALT := preload("res://world/surface_textures/asphalt-base.webp")
const ALLOY := preload("res://world/facade_textures/airfield-service-alloy-base.webp")
const GRANITE := preload("res://world/surface_textures/gneiss.jpg")
const CYAN := Color("#46ddff")
const TYPEFACE := preload("res://ui/fonts/space-grotesk.ttf")
const GOLD := Color("#ffb46b")
const VIOLET := Color("#d38bff")
enum Part { BED, BANK, STEEL, STONE, FASCIA, WEB, LIGHT, PAINT, WARNING, PANEL }
const SKINS := {"loopBed": Part.BED, "loopBank": Part.BANK, "loopMetal": Part.STEEL,
	"loopStone": Part.STONE, "loopGold": Part.LIGHT, "loopViolet": Part.LIGHT}

var owned_ids := {}
var stats := {}


class Batch:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var coordinates := PackedVector2Array()
	var girder_segments := 0
	var diagonals := 0

	func face(a: Vector3, b: Vector3, c: Vector3, ink: Color,
			at := Vector2.ZERO, bt := Vector2.ZERO, ct := Vector2.ZERO) -> void:
		var normal := (b - a).cross(c - a).normalized()
		vertices.append(a)
		vertices.append(c)
		vertices.append(b)
		for i in 3:
			normals.append(normal)
			colors.append(ink)
		coordinates.append(at)
		coordinates.append(ct)
		coordinates.append(bt)

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, ink: Color) -> void:
		face(a, b, c, ink, Vector2.ZERO, Vector2.DOWN, Vector2.RIGHT)
		face(c, b, d, ink, Vector2.RIGHT, Vector2.DOWN, Vector2.ONE)

	# Enclosed steel sections. Give the ribs depth even when seen end-on.
	func box(center: Vector3, x: Vector3, y: Vector3, z: Vector3, ink: Color) -> void:
		for side: float in [-1.0, 1.0]:
			var p := center + z * side
			quad(p - x - y, p + x - y, p - x + y, p + x + y, ink)
			p = center + y * side
			quad(p - x - z, p + x - z, p - x + z, p + x + z, ink)
			p = center + x * side
			quad(p - y - z, p + y - z, p - y + z, p + y + z, ink)

	func attach(parent: Node3D, title: String, material: Material, shadows := false) -> void:
		if vertices.is_empty():
			return
		var data := []
		data.resize(Mesh.ARRAY_MAX)
		data[Mesh.ARRAY_VERTEX] = vertices
		data[Mesh.ARRAY_NORMAL] = normals
		data[Mesh.ARRAY_COLOR] = colors
		data[Mesh.ARRAY_TEX_UV] = coordinates
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
		mesh.surface_set_material(0, material)
		var item := MeshInstance3D.new()
		item.name = title
		item.mesh = mesh
		if not shadows:
			item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(item)


static func material(night: float) -> ShaderMaterial:
	var finish := ShaderMaterial.new()
	finish.shader = FINISH
	finish.set_shader_parameter("asphalt", ASPHALT)
	finish.set_shader_parameter("asphalt_normal", preload("res://world/surface_textures/asphalt-normal.webp"))
	finish.set_shader_parameter("asphalt_roughness", preload("res://world/surface_textures/asphalt-rough.webp"))
	finish.set_shader_parameter("alloy", ALLOY)
	finish.set_shader_parameter("granite", GRANITE)
	finish.set_shader_parameter("night_amount", night)
	return finish


static func tint(kind: int, accent := GOLD) -> Color:
	return Color(accent.srgb_to_linear(), float(kind) / 16.0)


static func hull_tint(skin: String) -> Color:
	return tint(SKINS.get(skin, Part.STEEL), VIOLET if skin == "loopViolet" else GOLD)


static func _scene(point: Array) -> Vector3:
	return Vector3(point[0], point[2], -point[1])


func build(world: Dictionary, night: float) -> bool:
	if not stats.is_empty():
		return false
	name = "Cathedral vertical loops"
	var finish := material(night)
	var count := 0
	for track: Dictionary in world.get("vaderland", {}).get("vertical_loops", []):
		var id := str(track.get("id", ""))
		var prefix := "vertical-loop-" + id + "-"
		var hulls := Batch.new()
		var details := Batch.new()
		var rows: Array = track.get("cross_sections", [])
		var normals: Array = track.get("normals", [])
		if rows.size() < 18 or normals.size() != rows.size():
			return false
		var accent := Color.from_string(str(track.color), GOLD)
		var chain := PackedFloat32Array([0.0])
		for i in range(1, rows.size()):
			chain.append(chain[-1] + _scene(rows[i][1]).distance_to(_scene(rows[i - 1][1])))
		var decks := 0
		for solid: Dictionary in world.get("obstacles", []):
			var key := str(solid.get("id", ""))
			if not key.begins_with(prefix):
				continue
			if owned_ids.has(key) or not _hull(hulls, solid, rows, chain, accent):
				return false
			owned_ids[key] = true
			if solid.get("role") == "deck":
				decks += 1
		if decks != (rows.size() - 1) * 3:
			return false
		var title := str(track.name)
		_cathedral_trim(details, track, accent)
		_gate(details, track, accent)
		# UV.x is a signed fraction on both banks. Use the actual span
		# of this survey to keep asphalt grain in metres on either track.
		var deck_finish := finish.duplicate() as ShaderMaterial
		deck_finish.set_shader_parameter("deck_half_width", _scene(rows[0][0]).distance_to(_scene(rows[0][3])) * .5)
		hulls.attach(self, title + " surveyed deck and steelwork", deck_finish, true)
		details.attach(self, title + " edge lights and truss", finish)
		stats[id] = {"deck_hulls": decks, "edge_segments": details.girder_segments,
			"diagonals": details.diagonals, "detail_triangles": details.vertices.size() / 3}
		count += 1
	stats["collision_hulls"] = owned_ids.size()
	stats["tracks"] = count
	return count > 0


static func _hull(batch: Batch, solid: Dictionary, rows: Array, chain: PackedFloat32Array, accent: Color) -> bool:
	var skin := str(solid.get("skin", ""))
	if not SKINS.has(skin) or solid.get("kind") != "mesh":
		return false
	var origin := _scene(solid.center)
	var vertices := PackedVector3Array()
	var inside := Vector3.ZERO
	for point: Array in solid.vertices:
		var v := _scene(point)
		vertices.append(v)
		inside += v
	if vertices.size() < 4:
		return false
	inside /= float(vertices.size())
	var ink := hull_tint(skin)
	var uv := PackedVector2Array()
	uv.resize(vertices.size())
	if solid.get("role") == "deck":
		# Convex-hull vertex order changes at the crown. Associate each corner
		# with the closer transverse section, independent of hull tessellation.
		var station := int(str(solid.id).get_slice("-", 4))
		if vertices.size() != 8 or station < 0 or station + 1 >= rows.size():
			return false
		ink = tint(SKINS[skin], accent)
		var closest := PackedFloat32Array()
		closest.resize(vertices.size())
		closest.fill(INF)
		for j in range(station, station + 2):
			var row: Array = rows[j]
			var span := _scene(row[3]) - _scene(row[0])
			var mid := (_scene(row[2]) + _scene(row[1])) * 0.5
			var across := span.normalized()
			var half_width := span.length() * 0.5
			var bank := _scene(row[3]) - _scene(row[2])
			var flat := mid.distance_to(_scene(row[2]))
			for i in vertices.size():
				var local := origin + vertices[i] - mid
				var lateral := local.dot(across)
				var slope := clampf((absf(lateral) - flat) / (half_width - flat), 0.0, 1.0)
				var error := (local - slope * bank).slide(across).length_squared()
				if error < closest[i]:
					closest[i] = error
					uv[i] = Vector2(lateral / half_width, chain[j])
	for indices: Array in solid.faces:
		var a := vertices[int(indices[0])]
		var b := vertices[int(indices[1])]
		var c := vertices[int(indices[2])]
		if (b - a).cross(c - a).dot(a - inside) < 0.0:
			batch.face(origin + a, origin + c, origin + b, ink, uv[int(indices[0])], uv[int(indices[2])], uv[int(indices[1])])
		else:
			batch.face(origin + a, origin + b, origin + c, ink, uv[int(indices[0])], uv[int(indices[1])], uv[int(indices[2])])
	return true


static func _cathedral_trim(details: Batch, track: Dictionary, accent: Color) -> void:
	var left := PackedVector3Array()
	var right := PackedVector3Array()
	var up := PackedVector3Array()
	var lane_a := PackedVector3Array()
	var lane_b := PackedVector3Array()
	var rows: Array = track.cross_sections
	for i in rows.size():
		var row: Array = rows[i]
		var normal := _scene(track.normals[i]).normalized()
		up.append(normal)
		left.append(_scene(row[0]))
		right.append(_scene(row[3]))
		lane_a.append(_scene(row[1]) + normal * 0.032)
		lane_b.append(_scene(row[2]) + normal * 0.032)
	var first := 8
	var last := rows.size() - 9
	girders(details, left, right, up, first, last, int(track.loop_in), int(track.loop_out), accent)
	var length := 0.0
	var paint := tint(Part.PAINT)
	var warning := tint(Part.WARNING, accent)
	for i in range(1, rows.size()):
		length += lane_a[i].distance_to(lane_a[i - 1])
		if i <= first or i > last:
			continue
		var before := lane_b[i - 1] - lane_a[i - 1]
		var after := lane_b[i] - lane_a[i]
		for x: float in [0.025, 0.937]:
			details.quad(lane_a[i - 1] + before * x, lane_a[i - 1] + before * (x + 0.038),
				lane_a[i] + after * x, lane_a[i] + after * (x + 0.038), paint)
		if fmod(length, 12.0) < 4.0:
			details.quad(lane_a[i - 1] + before * 0.488, lane_a[i - 1] + before * 0.512,
				lane_a[i] + after * 0.488, lane_a[i] + after * 0.512, paint)
		if (i < track.loop_in or i > track.loop_out) and i % 4 == 0:
			for x: float in [0.10, 0.81]:
				details.quad(lane_a[i - 1] + before * x, lane_a[i - 1] + before * (x + 0.09),
					lane_a[i] + after * (x + 0.045), lane_a[i] + after * (x + 0.135), warning)


# The cross-section normal, including at the inverted crown, defines "below".
# Girders follow the actual edge, with paired diagonals measured along the track.
static func girders(batch: Batch, left: PackedVector3Array, right: PackedVector3Array,
		up: PackedVector3Array, first: int, last: int, entry: int, exit: int,
		accent: Color, large := false, fascia_only := false) -> void:
	var steel := tint(Part.STEEL)
	var web := tint(Part.WEB, accent)
	var step := 4.1 if large else 1.65
	for side: float in [-1.0, 1.0]:
		var color := CYAN if side > 0.0 else accent
		var edge := tint(Part.FASCIA, color)
		var cap := tint(Part.LIGHT, color)
		var start := Vector3.ZERO
		var lower := Vector3.ZERO
		var previous := Vector3.ZERO
		var previous_lower := Vector3.ZERO
		var previous_out := Vector3.ZERO
		var panel := first
		var length := 0.0
		var reverse := false
		for i in range(first, last + 1):
			var outward := (right[i] - left[i]).normalized() * side
			var top := (left[i] if side < 0.0 else right[i]) + outward * 0.050
			var arc := smoothstep(0.0, 9.0, float(mini(i - entry, exit - i)))
			var depth := lerpf(1.23, 3.55 if large else 2.28, arc)
			var chord := top + outward * 0.04 - up[i] * depth
			if i > first:
				# Capped light channel and separate inward lens, both outside the deck.
				var height := 0.62 if large else 0.36
				if not fascia_only:
					var a := previous + up[i - 1] * height
					var b := top + up[i] * height
					batch.quad(previous, a, top, b, steel)
					batch.quad(a, a + previous_out * 0.30, b, b + outward * 0.30, cap)
					batch.quad(a + previous_out * 0.30, previous + previous_out * 0.30,
						b + outward * 0.30, top + outward * 0.30, edge)
					batch.quad(a - previous_out * 0.02, a - previous_out * 0.02 - up[i - 1] * height * 0.52,
						b - outward * 0.02, b - outward * 0.02 - up[i] * height * 0.52, cap)
				batch.quad(previous - up[i - 1] * 0.04, previous - up[i - 1] * 0.82,
					top - up[i] * 0.04, top - up[i] * 0.82, edge)
				batch.girder_segments += 1
				if fascia_only:
					previous = top
					continue
				batch.quad(previous_lower, previous_lower - up[i - 1] * 0.32,
					chord, chord - up[i] * 0.32, steel)
				length += previous.distance_to(top)
			if i == first or length >= step or i == last:
				if i > first:
					var a := lower if reverse else start - up[panel] * 0.66
					var b := top - up[i] * 0.66 if reverse else chord
					batch.quad(a, a - up[panel] * 0.23, b, b - up[i] * 0.23, web)
					# A boxed cross-tie carries both edge trusses. Align to the
					# local deck instead of world Y so the crown stays continuous.
					if side > 0.0 and arc > 0.1:
						var along := outward.cross(up[i]).normalized()
						batch.box((left[i] + right[i]) * 0.5 - up[i] * (depth + 0.09),
							(right[i] - left[i]) * 0.51, up[i] * 0.115, along * 0.16, steel)
					batch.diagonals += 1
					reverse = not reverse
				panel = i
				start = top
				lower = chord
				length = 0.0
			previous = top
			previous_out = outward
			previous_lower = chord


func _gate(batch: Batch, track: Dictionary, accent: Color) -> void:
	var center := _scene(track.sign) + Vector3.LEFT * 0.105
	var across := Vector3.BACK * (float(track.width_m) + 1.85) * 0.5
	var vertical := Vector3.UP * 0.715
	batch.quad(center + vertical - across, center - vertical - across,
		center + vertical + across, center - vertical + across, tint(Part.PANEL, accent))
	lettering(self, center, -1.0, "CATHEDRAL", "GRAND LOOP" if track.id == "full" else "SWITCHBACK", accent, 1.43)


static func lettering(parent: Node3D, center: Vector3, facing: float, line: String, caption: String,
		accent: Color, height: float) -> void:
	for lead: bool in [true, false]:
		var label := Label3D.new()
		label.name = caption + (" header" if lead else " lettering")
		label.text = line if lead else caption
		label.modulate = accent if lead else Color("#fff4df")
		label.font = TYPEFACE
		label.font_size = 48 if lead else 108
		label.outline_size = 1 if lead else 3
		label.outline_modulate = Color("#131721")
		label.pixel_size = height * 0.0048
		label.double_sided = false
		label.position = center + Vector3.RIGHT * facing * 0.055 + Vector3.UP * height * (0.255 if lead else -0.10)
		label.rotation.y = facing * PI * 0.5
		parent.add_child(label)
