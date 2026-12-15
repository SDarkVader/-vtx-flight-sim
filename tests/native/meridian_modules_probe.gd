extends SceneTree
## Offline test. Pass the actual pinned Meridian world JSON as user argument.
const Cathedral := preload("res://world/cathedral.gd")
const Facades := preload("res://world/meridian_facade_geometry.gd")
const PIN := "db61408c64bae9490d03fdd3521f6044fd862348321ddc933e2c3cac3f1d5be3"
var worst := 0.
var tested := 0


func _clearance(obstacle: Dictionary, points: PackedVector3Array) -> void:
	var centre := Cathedral._to_scene(obstacle.center)
	for plane: Array in obstacle.planes:
		var normal := Cathedral._to_scene(plane)
		for point in points:
			worst = maxf(worst, (point-centre).dot(normal)+plane[3])
	tested += points.size()


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var world: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if world.get("displayed_world_sha256") != PIN:
		quit(2)
		return
	var arches := 0
	var belts := 0
	var lots := {}
	for lot: Dictionary in world.vaderland.quarter.lots:
		lots[lot.id] = lot
	for item: Dictionary in world.obstacles:
		var centre := Cathedral._to_scene(item.center)
		if item.id.begins_with("cathedral-arch-"):
			var batch := Cathedral.Batch.new()
			var points := PackedVector3Array()
			for p: Array in item.vertices:
				points.append(centre + Cathedral._to_scene(p))
			if Cathedral._arch_cassettes(batch,points,centre,false):
				arches += 1
				_clearance(item,batch.vertices)
		if not item.id.begins_with("market-block-") or item.half[2] <= 15.0 or absf(centre.x) >= 335. or not (-centre.z > 620. and -centre.z < 3050.):
			continue
		var lot_id := "-".join(item.id.split("-").slice(0,3)) + "-shops"
		if not lots.has(lot_id):
			continue
		var district := {"quarter":{"lots":[lots[lot_id]]}, "city_lights":{"enabled":true}}
		var building := {"obstacles":[item],"vaderland":district,"id":world.id,"displayed_world_sha256":PIN}
		var out := Facades.build(building,920.)
		if out.stats.belt_styles == [0,0,0]:
			continue
		belts += 1
		for mesh: ArrayMesh in out.meshes:
			_clearance(item,mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX])
	print(JSON.stringify({"arches":arches,"belts":belts,"vertices":tested,"max_outside_m":worst}))
	# Scene coordinates reach 4300 m. One float32 ULP there is 0.488 mm.
	quit(0 if arches == 144 and belts == 34 and worst < .001 else 1)
