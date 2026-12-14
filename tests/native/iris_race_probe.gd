extends SceneTree
## Offline mechanical check. Pass the exported world JSON after --.
const Exterior := preload("res://world/vaderland_iris_exterior.gd")
const Office := preload("res://world/vaderland_iris_office.gd")
var failures := 0


func check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		push_error(label)


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		push_error("Pass the Meridian production.json path after --")
		quit(2)
		return
	var world: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var portal := Exterior.new()
	if not portal.build(world, 0.65):
		portal.free()
		quit(2)
		return
	var annex: Dictionary = world.vaderland.operations.annex
	var centre := Exterior._to_scene(annex.center)
	var axle: Node3D = portal._channel_rotor
	var rim := axle.get_node("Iris turned bearings and swept shoes") as MeshInstance3D
	var glass := axle.get_node("Iris amber and cyan surveyed channels") as MeshInstance3D
	var shell := portal.get_node("Iris graphite shell and formed ribs") as MeshInstance3D
	var arrays := rim.mesh.surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var finishes: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var radius_low := INF
	var radius_high := 0.0
	var start_x := INF
	var end_x := 0.0
	var west := 0
	var east := 0
	var index := Vector3.ZERO
	var first_moment := Vector2.ZERO
	check(axle.position.is_equal_approx(centre), "Bearing is concentric with office")
	check(glass.get_parent() == axle and shell.get_parent() == portal, "Original moving and fixed groups")
	check(not rim.mesh.surface_get_material(0).get_shader().get_shader_uniform_list().is_empty(), "Finish shader compiled")
	# Radius and axial station are invariant under the entire continuous
	# rotation. Include triangle chords, not just the outer vertices.
	for i in range(0, points.size(), 3):
		var p := points[i]
		var q := points[i+1]
		var r := points[i+2]
		if p.x < 0:
			west += 1
		else:
			east += 1
		if finishes[i].x == Exterior.Finish.COPPER and p.x > 0:
			index = p
			first_moment += Vector2(p.y, p.z) * (q-p).cross(r-p).length()
		var a := Vector2(p.y,p.z)
		var b := Vector2(q.y,q.z)
		var c := Vector2(r.y,r.z)
		if a.dot(b) <= 0.0 or a.dot(c) <= 0.0:
			radius_low = 0.0
		for k in 3:
			var v := points[i+k]
			var u := points[i+(k+1)%3]
			var closest := Geometry2D.get_closest_point_to_segment(Vector2.ZERO,Vector2(v.y,v.z),Vector2(u.y,u.z))
			radius_low = minf(radius_low, closest.length())
			radius_high = maxf(radius_high, Vector2(v.y,v.z).length())
			start_x = minf(start_x, absf(v.x))
			end_x = maxf(end_x, absf(v.x))
	check(west > 0 and west == east, "Both doors have matching metalwork")
	check(first_moment.length() > 1.0, "Distinct copper shoe breaks axial symmetry")
	check(radius_low > 12.52 and radius_low > float(annex.clear_bore_radius_m), "Clear brass annulus and flight opening")
	check(radius_high < 14.38, "Clear folded end roof")
	check(start_x > 32.66 and end_x < 33.87, "Between the bolt heads and glazed end returns")
	check(portal.metal_finish == rim.mesh.surface_get_material(0), "Hardware uses the formed alloy")
	check(portal.stats.curved_returns==4 and portal.stats.ribbon_sections==60 and portal.stats.case_sections==112,
		"Both ends have curved reveals, arch profiles and case sections")
	var shell_mesh := shell.mesh.surface_get_arrays(0)
	var shell_points: PackedVector3Array = shell_mesh[Mesh.ARRAY_VERTEX]
	var sheet := portal.get_node("Iris surveyed barrel glazing") as MeshInstance3D
	var glazing := sheet.mesh.surface_get_arrays(0)
	var panes: PackedVector3Array = glazing[Mesh.ARRAY_VERTEX]
	var glass_finish: PackedVector2Array = glazing[Mesh.ARRAY_TEX_UV2]
	var survey := {}
	for o: Dictionary in world.obstacles:
		if o.id=="records-glass--349.2" or (o.id.begins_with("records-stair-") and o.skin=="sandstone"):
			var extents := Exterior._to_scene(o.half).abs()
			survey[o.id] = AABB(Exterior._to_scene(o.center)-extents,extents*2.0)
	check(portal.owned_ids.has("records-glass--349.2") and not portal.owned_ids.has("records-glass--338.84"),
		"Only the outer Records glazing belongs to this surface")
	check(not sheet.mesh.surface_get_material(0).get_shader().get_shader_uniform_list().is_empty(),
		"Stationary Records and barrel glazing compiled")
	var pane_area := 0.0
	var glass_bounds: AABB = survey["records-glass--349.2"]
	for i in range(0,panes.size(),3):
		if glass_finish[i].x==Exterior.Finish.RECORDS:
			for j in 3:
				check(glass_bounds.grow(0.0002).has_point(panes[i+j]), "Records pane within the surveyed wall")
			pane_area += (panes[i+1]-panes[i]).cross(panes[i+2]-panes[i]).length()*0.5
	check(portal.stats.records_panes==22 and pane_area>165.0 and pane_area<180.0,"Upper gallery admits the actual room")
	check(portal.stats.records_steps==59 and portal.owned_ids.has("office-podium"),"All stair and podium surfaces")
	var stair_count := 0
	for i in range(0,shell_points.size(),3):
		# Test one vertical sample per horizontal stone tread, including the
		# top landing, against the actual sampled obstacle height.
		var a := shell_points[i]
		var b := shell_points[i+1]
		var c := shell_points[i+2]
		if a.y!=b.y or a.y!=c.y or maxf(a.x,maxf(b.x,c.x))>973.85 or a.z<342.39 or a.z>345.61:
			continue
		for j in portal.stats.records_steps:
			var step: AABB = survey["records-stair-%d"%j]
			if not step.grow(0.0002).has_point(a) or absf(step.end.y-a.y)>0.0002:
				continue
			var test := Vector2(step.get_center().x,step.get_center().z-0.312)
			if Geometry2D.point_is_inside_triangle(test,Vector2(a.x,a.z),Vector2(b.x,b.z),Vector2(c.x,c.z)):
				stair_count += 1
	check(stair_count==portal.stats.records_steps,"Each landing height has exactly one stair skin")
	print("Records panes ",pane_area," m². Confirmed tread elevations ",stair_count)
	var sides := {}
	var return_min := INF
	var seen := {}
	var duplicates := 0
	for i in range(0,shell_points.size(),3):
		var key := [shell_points[i],shell_points[i+1],shell_points[i+2]]
		key.sort()
		if seen.has(key):
			duplicates += 1
		seen[key] = true
		for k in 3:
			var v := shell_points[i+k]-centre
			var u := shell_points[i+(k+1)%3]-centre
			if minf(absf(v.x),absf(u.x))<33.865 or minf(absf(v.z),absf(u.z))<8.0:
				continue
			var gap := Geometry2D.get_closest_point_to_segment(
				Vector2.ZERO,Vector2(v.y,v.z),Vector2(u.y,u.z)).length()
			return_min = minf(gap,return_min)
			if gap<14.43:
				sides[Vector2(signf(v.x),signf(v.z))] = true
	check(duplicates==0, "No coincident triangles in fixed envelope")
	check(sides.size()==4 and return_min>radius_high+0.13, "Four wing walls turn clear of the bearing")
	print("Returned jamb radius ",return_min," m. Four-side clearance ",return_min-radius_high," m")
	var fixed := shell.transform
	portal.set_door_state({"west":0.34,"east":0.77})
	var travel := {}
	for key in portal._frames:
		travel[key] = portal._frames[key].pivot.transform
	for seconds: float in [0.0, 3.0, 6.0, 9.0, 12.0, 111.0, 3.0, 3.0]:
		portal.set_office_angle(Office.office_angle(seconds))
		var expected := index.rotated(Vector3.RIGHT, TAU * fposmod(seconds, 12.0) / 12.0)
		check((axle.basis * index).distance_to(expected) < 0.0001, "Real clock phase, including seeks and pause")
		check(shell.transform == fixed, "Outer casing is stationary")
		for key in portal._frames:
			check(travel[key] == portal._frames[key].pivot.transform, "Door remains on independent hinge")
	var bearing := axle.transform
	portal.set_door_state({"west":1.0,"east":0.0})
	check(axle.transform == bearing, "Door action never drives office axle")
	check(travel.size()==16, "Both sets of eight blade pivots")
	for key in portal._frames:
		check(travel[key] != portal._frames[key].pivot.transform, "Pivot responds to door state")
	print(portal.stats, " radial range m ", [radius_low,radius_high], " axial range m ", [start_x,end_x],
		" copper first moment ", first_moment.length(), " failures ", failures)
	portal.free()
	quit(1 if failures else 0)
