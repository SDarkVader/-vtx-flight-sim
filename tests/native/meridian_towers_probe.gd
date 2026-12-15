extends SceneTree
## Godot --headless --path native --script <this file> -- <pinned R02 world.json>
const Facades := preload("res://world/meridian_facade_geometry.gd")
const PIN := "f605eeb521285c9134e64483f38b579b5c84079bad05d8c9274cbb8ca07e8d8c"
var outside := 0.
var triangles := 0
var caps := 0
var invalid := 0
var illuminated := 0


# Match the survey's clockwise triangles exactly, including each irregular
# triangle of a sloped landing surface and the underside of each bearing.
func _contacts(item: Dictionary, centre: Vector3) -> Dictionary:
	var mesh: bool = item.kind == "mesh"
	var source := [item.vertices,item.faces] if mesh else Facades._prism(item.half,item.kind == "box")
	var points := PackedVector3Array()
	for point: Array in source[0]:
		points.append(Facades._to_scene(point))
	var expected := {}
	for face: Array in source[1]:
		var a := points[int(face[0])]
		var b := points[int(face[1])]
		var c := points[int(face[2])]
		if (a.y>0. and b.y>0. and c.y>0.) or (a.y<0. and b.y<0. and c.y<0.):
			expected[[a+centre,c+centre,b+centre]] = true
	return expected


func _hull(item: Dictionary, centre: Vector3, points: PackedVector3Array) -> void:
	if item.kind == "mesh":
		for plane: Array in item.planes:
			var normal := Facades._to_scene(plane)
			for point in points:
				outside = maxf(outside,(point-centre).dot(normal)+plane[3])
		return
	var half := Facades._to_scene(item.half).abs()
	for point in points:
		var offset := (point-centre).abs()
		if item.kind == "box":
			var excess := offset-half
			outside = maxf(outside,maxf(excess.x,maxf(excess.y,excess.z)))
		else:
			var radial := Vector2(offset.x/half.x,offset.z/half.z).length()
			outside = maxf(outside,maxf(offset.y-half.y,(radial-1.)*maxf(half.x,half.z)))


func _mount_planes(item: Dictionary) -> Array[Plane]:
	var front := Vector3(item.front[0],0.,-item.front[1]).normalized()
	var across := Vector3.UP.cross(front)
	var results: Array[Plane] = []
	for direction: Vector3 in [front,across,-front,-across]:
		var best := -INF
		var wall := Plane()
		for data: Array in item.planes:
			var normal := Facades._to_scene(data)
			var alignment := normal.dot(direction)
			if alignment > best:
				best = alignment
				wall = Plane(normal,-data[3])
		results.append(wall)
	return results


func _check(item: Dictionary, lots: Array) -> void:
	var district := {"quarter":{"lots":lots},"city_lights":{"enabled":true}}
	var building := {"obstacles":[item],"vaderland":district,"id":"vaderland-33-meridian","displayed_world_sha256":PIN}
	var out := Facades.build(building,920.)
	if out.meshes.size() != 1 or out.meshes[0].get_surface_count() != 1:
		invalid += 1
		return
	var centre := Facades._to_scene(item.center)
	var expected := _contacts(item,centre)
	caps += expected.size()
	var arrays: Array = out.meshes[0].surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var data: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	_hull(item,centre,points)
	var lamps := 0
	var frame := 0
	var panes := 0
	var jambs := Vector4i.ZERO
	var upper: bool = item.id.ends_with("-upper")
	var planes: Array[Plane] = []
	if upper:
		planes = _mount_planes(item)
	var glass_kind: int = Facades.MARKET_STYLES[item.skin] if upper else 5
	for i in range(0,points.size(),3):
		triangles += 1
		var a := points[i]
		var b := points[i+1]
		var c := points[i+2]
		expected.erase([a,b,c])
		var normal := (c-a).cross(b-a)
		if not normal.is_finite() or normal.length_squared()<1.e-12 or normal.dot(normals[i])<=0.:
			invalid += 1
		var kind := int(data[i*4])
		if kind in [17,18]:
			lamps += 1
		elif kind == 31 and int(data[i*4+1]) in [5,6,7]:
			frame += 1
			# A sign may span multiple openings. Require storey-height
			# steel on all four original planes, not recessed trim.
			if upper and maxf(a.y,maxf(b.y,c.y))-minf(a.y,minf(b.y,c.y)) > 3.:
				for side in 4:
					var wall := planes[side]
					if absf(wall.distance_to(a-centre))<.001 and absf(wall.distance_to(b-centre))<.001 and absf(wall.distance_to(c-centre))<.001:
						jambs[side] += 1
		elif kind == glass_kind:
			panes += 1
	if not expected.is_empty() or mini(lamps,mini(frame,panes)) == 0 or (upper and jambs[jambs.min_axis_index()] < 4):
		printerr(item.id, " missing contact triangles ", expected.size(), " lights ", lamps, " framing ", frame, " glass ", panes, " supports ", jambs)
		invalid += 1
	illuminated += lamps


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var world: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if world.get("displayed_world_sha256") != PIN:
		quit(2)
		return
	var lots := {}
	for lot: Dictionary in world.vaderland.quarter.lots:
		lots[lot.id] = lot
	var market := 0
	var ward := 0
	var midrise := 0
	for item: Dictionary in world.obstacles:
		if absf(item.center[0]) >= 335. or not (620. < item.center[1] and item.center[1] < 3050.):
			continue
		if item.id.begins_with("market-block-") and item.id.ends_with("-upper"):
			_check(item,[lots[item.id.trim_suffix("-upper")+"-shops"]])
			midrise += 1
		elif item.half[2] <= 15.:
			continue
		elif item.id.begins_with("market-block-") and item.get("skin") == "officeglass16":
			var lot_id := "-".join(item.id.split("-").slice(0,3)) + "-shops"
			_check(item,[lots[lot_id]])
			market += 1
		elif item.id.begins_with("ward-") and item.id.ends_with("-body"):
			_check(item,[])
			ward += 1
	print(JSON.stringify({"market":market,"ward":ward,"midrise":midrise,"triangles":triangles,"lights":illuminated,
		"contact_triangles":caps,"max_outside_m":outside,"invalid":invalid}))
	quit(0 if market == 40 and ward == 23 and midrise == 125 and outside < .001 and invalid == 0 else 1)
