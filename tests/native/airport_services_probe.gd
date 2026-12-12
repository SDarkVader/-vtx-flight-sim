extends SceneTree
## Run with --headless --script tests/native/airport_services_probe.gd [-- production.json].
## A standalone subset of the survey runs without a saved game.

const Services = preload("res://world/vaderland_airfield_services.gd")
const S = Services.Surface
const EPS := 0.002


func _initialize() -> void:
	call_deferred("_check")


func _fixture() -> Dictionary:
	var obstacles := []
	for row: Array in [
		["operations", 50, -145, 15, 12, 8], ["workshop", 150, -95, 23, 21, 5],
		["freight", -100, 105, 18, 11, 4], ["tower", 115, 115, 9, 9, 29],
		["ridge-block", -175, -110, 14, 30, 12], ["dispatch", 45, 110, 14, 12, 12],
		["arcade", 185, 45, 15, 11, 6], ["terminal", -145, 100, 15, 12, 7]]:
		var block := {"id": row[0], "kind": "box", "center": [row[1], row[2], row[5]],
			"half": [row[3], row[4], row[5]], "landable": row[0] not in ["ridge-block", "tower"]}
		if row[0] != "operations":
			block["finish"] = "service"
		obstacles.append(block)
	obstacles.append_array([
		{"id":"hangar", "kind":"box", "finish":"hangar-roof", "center":[85,45,16.9], "half":[23,17,1.1]},
		{"id":"hangar-wall-north", "kind":"box", "finish":"hangar-wall", "center":[85,61.4,7.675], "half":[23,0.6,8.175]},
		{"id":"hangar-wall-south", "kind":"box", "finish":"hangar-wall", "center":[85,28.6,7.675], "half":[23,0.6,8.175]},
		{"id":"terminal-lamp-2", "kind":"cylinder", "finish":"lamp", "center":[343,-313,3.4], "half":[0.19,0.19,3.6]},
	])
	return {"vaderland":{"airfield":{}}, "obstacles":obstacles}


func _fail(message: String) -> void:
	push_error(message)
	quit(1)


func _check() -> void:
	var args := OS.get_cmdline_user_args()
	var world: Dictionary = _fixture() if args.is_empty() else JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var blocks := {}
	for item: Dictionary in world.obstacles:
		if item.id in Services.IDS:
			blocks[item.id] = item
	var airport := Services.new()
	root.add_child(airport)
	var expected_fittings := 4 if args.is_empty() else 45
	if not airport.build(world, 0.0) or airport.stats.buildings != 8 or airport.stats.roof_wells != 2 \
			or airport.stats.surveyed_fittings != expected_fittings or airport.build(world, 1.0):
		_fail("Incorrect airport survey registration")
		return
	var visuals := airport.find_children("*", "MeshInstance3D", true, false)
	if visuals.size() != 1 or airport.find_children("*", "Label3D", true, false).size() != 2 \
			or not airport.find_children("*", "CollisionObject3D", true, false).is_empty():
		_fail("Unexpected render batches, signage or collision geometry")
		return
	var part := visuals[0] as MeshInstance3D
	if part.mesh.get_surface_count() != 1 or part.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
		_fail("The single service surface should cast shadows")
		return
	var material := part.get_active_material(0) as ShaderMaterial
	if material == null or material.shader.get_shader_uniform_list().is_empty():
		_fail("Missing airport shader")
		return
	var arrays := part.mesh.surface_get_arrays(0)
	var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var labels: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var windows := {}
	var copings := {}
	var decks := {}
	var wells := {}
	var aperture_depth := 0.0
	for i in range(0, pos.size(), 3):
		var p := pos[i]
		var cross := (pos[i+1] - p).cross(pos[i+2] - p)
		if not cross.is_finite() or cross.dot(norms[i]) >= -0.000001:
			_fail("Degenerate or back-facing triangle at %s" % p)
			return
		var kind := roundi(labels[i].x)
		var face := roundi(labels[i].y)
		if kind == S.HANGAR:
			for k in range(i, i+3):
				var point := pos[k]
				if point.y < 15.8 - EPS and absf(point.z + 45.0) < 15.8 - EPS:
					_fail("The hangar portal was narrowed")
					return
				if point.y > 18.0 + EPS or absf(point.x - 85.0) > 23.0 + EPS or absf(point.z + 45.0) > 17.0 + EPS:
					_fail("Hangar skin outside its survey")
					return
				if absf(point.z + 45.0) < 15.8 - EPS and norms[k].y < -0.95:
					aperture_depth = maxf(aperture_depth, point.y - 15.8)
			continue
		if kind in [S.LAMP, S.COLUMN, S.PILE, S.CANOPY]:
			continue
		var id: String = Services.IDS[face >> 2]
		var b: Dictionary = blocks[id]
		var center := Vector3(b.center[0], b.center[2], -b.center[1])
		var half := Vector3(b.half[0], b.half[2], b.half[1])
		for k in range(i, i+3):
			var excess := (pos[k] - center).abs() - half
			if maxf(excess.x, maxf(excess.y, excess.z)) > EPS:
				_fail("Vertex outside %s" % id)
				return
		var below := center.y + half.y - p.y
		var offset := half.x - absf(p.x - center.x) if (face % 4) < 2 else half.z - absf(p.z - center.z)
		if kind == S.GLAZING and offset > 0.4:
			windows[id] = true
		elif kind == S.COPING and offset > 0.15:
			copings[id] = true
		elif kind == S.PLANT:
			if b.landable or below < 0.14:
				_fail("Plant must stay below non-landable roof rims")
				return
			wells[id] = true
		elif kind == S.ROOF and b.landable and norms[i].y > 0.99:
			if absf(below) > EPS:
				_fail("Flight deck height changed")
				return
			decks[id] = decks.get(id, 0.0) + absf(cross.y) * 0.5
	for id: String in blocks:
		var b: Dictionary = blocks[id]
		if not windows.has(id) or not copings.has(id):
			_fail("Missing real window or cap recess on " + id)
			return
		if b.landable and absf(decks.get(id, 0.0) - 4.0 * b.half[0] * b.half[1]) > 0.01:
			_fail("Incomplete flight deck on " + id)
			return
	if wells.size() != 2 or aperture_depth < 0.3:
		_fail("Missing roof plant or hangar soffit")
		return
	print("PASS airport services ", airport.stats, " decks ", decks.size(), " soffit ", aperture_depth)
	quit(0)
