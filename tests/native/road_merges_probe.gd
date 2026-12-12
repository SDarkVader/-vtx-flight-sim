extends SceneTree
## Godot --headless --path native --script ../tests/native/road_merges_probe.gd -- <pinned-world.json> ...
## No simulator or cockpit. The meshes below come from the actual street builder.
const World = preload("res://world/meridian_world.gd")
const Merges = preload("res://world/vaderland_road_merges.gd")

var failures: Array[String] = []


func _initialize() -> void:
	_check_surveys.call_deferred()


func _check_surveys() -> void:
	var files := OS.get_cmdline_user_args()
	if files.is_empty():
		var directory := OS.get_environment("VTX_STUDIO_QA_ROOT")
		for filename in ["meridian.json","approaches.json","production.json"]:
			if not directory.is_empty() and FileAccess.file_exists(directory.path_join(filename)):
				files.append(directory.path_join(filename))
	if files.is_empty():
		push_error("Supply one or more pinned world JSON files")
		quit(1)
		return
	for file in files:
		var data = JSON.parse_string(FileAccess.get_file_as_string(file))
		if not data is Dictionary:
			failures.append("Unreadable world "+file)
			continue
		_run(data)
	for detail in failures:
		push_error(detail)
	quit(0 if failures.is_empty() else 1)


func _run(survey: Dictionary) -> void:
	var city := World.new()
	root.add_child(city)
	city.detailed_city = true
	var steps := city._world_build_steps(survey,false,&"dusk")
	if steps.is_empty():
		failures.append("Rejected survey")
		city.free()
		return
	var routes: Array = survey.vaderland.routes
	var before := hash(routes)
	for step: Callable in steps:
		if step.get_method() in [&"_build_falls_bridge",&"_build_proving_loop",&"_build_airfield"]:
			city._run_build_step(step)
	city._build_streets(routes,city,survey.obstacles)
	if hash(routes)!=before:
		failures.append("Input changed")
	var merge: Merges = city._merges
	if merge.transitions.size()<35:
		failures.append("Missing paired roads")
	var totals := {"world":survey.id,"pieces":0,"protected":0,"shared_seams":0,"merges":city.stats.road_merges}
	var checks := {"Airfield north access":70.0,"Crown ascent":23.0,"Scree pass":14.0,"Canyon climb":14.0}
	for spec in merge.transitions:
		if checks.has(spec.from) and spec.target==checks[spec.from]:
			checks.erase(spec.from)
		_check_profile(merge,spec,totals)
	if not checks.is_empty():
		failures.append("Expected width transitions missing "+str(checks))
	var painted := city.find_child("Meridian junction-clipped markings",true,false) as MeshInstance3D
	if painted==null:
		failures.append("Missing paint")
	else:
		_check_gallery(merge,painted,totals)
	print(JSON.stringify(totals))
	city.free()


func _check_profile(merge: Merges, spec: Dictionary, totals: Dictionary) -> void:
	var i := int(spec.id)
	var p := merge.points[i]
	var j := merge.joins[i]
	var end := int(spec.end)
	var direction := 1 if end==0 else -1
	var walked := 0.0
	var size := float(spec.original)
	var edge: PackedFloat32Array = merge._paint[i]
	if absf(edge[end]-spec.target)>0.001 or p[end].distance_to(spec.at)>0.001:
		failures.append("Width or centre misses joint "+str(spec.from))
	if str(spec.from) in Merges.BRIDGES:
		failures.append("Deck changed")
	if not spec.bridge and not spec.shoulder:
		var other := merge._names.find(spec.to)
		var index := 0 if merge.points[other][0].distance_to(p[end])<0.01 else -1
		var a := j[end]*size
		var b := merge.joins[other][index]*merge._base[other]
		if minf(a.distance_to(b),a.distance_to(-b))>0.01:
			failures.append("Unmatched miter "+str(spec.from))
		totals.shared_seams+=1
	for k in p.size()-1:
		if walked>=spec.metres:
			break
		var u := end+k*direction
		var v := u+direction
		var segment := k if end==0 else p.size()-k-2
		var span := p[u].distance_to(p[v])
		var nominal := merge.width(i,segment,0.5)
		if span<0.1 or nominal<size-0.0001:
			failures.append("Folded or narrowed centreline "+str(spec.from))
			break
		var rate := absf(edge[u]-edge[v])/(2.0*span)
		if rate>0.126 or (k==0 and rate>0.025):
			failures.append("Sharp change "+str(spec.from)+" "+str(rate))
		var l := (p[v]-p[u]).normalized()
		for side: float in [-1.0,1.0]:
			var forward := p[v]-p[u]+(j[v]-j[u])*(size*0.5*side)
			if forward.dot(l)<=0.0:
				failures.append("Reversed new edge "+str(spec.from)+" "+str(k))
		walked+=span
		var expected := lerpf(spec.target,size,smoothstep(0.0,spec.metres,walked))
		if absf(edge[v]-expected)>0.003:
			failures.append("Width interpolation deviated "+str(spec.from))
		if spec.bridge or spec.shoulder:
			totals.protected+=1
		totals.pieces+=1


func _check_gallery(merge: Merges, painted: MeshInstance3D, report: Dictionary) -> void:
	var arr := painted.mesh.surface_get_arrays(0)
	var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var colors: PackedColorArray = arr[Mesh.ARRAY_COLOR]
	var orange := INF
	var white := 0
	var median := 0
	var yellow_error := 0.0
	for label in Merges.APPROACHES:
		var p := merge.points[merge._names.find(label)]
		var west: bool = label=="Gallery west approach"
		for i in vs.size():
			var vertex := vs[i]
			if vertex.x<(2700.0 if west else 3500.0) or vertex.x>(2900.0 if west else 3710.0):
				continue
			if absf(vertex.z-4350.0)>45.0:
				continue
			var point := Vector2(vertex.x,-vertex.z)
			var distance := INF
			for k in range(p.size()-1):
				if absf(p[k].x-point.x)>60.0:
					continue
				var near := Geometry2D.get_closest_point_to_segment(point,p[k],p[k+1])
				distance = minf(distance,near.distance_to(point))
			var c := colors[i]
			if c.r>0.97 and c.g>0.58 and c.b<0.52:
				orange = minf(orange,distance)
			elif c.r>0.84 and c.g>0.61 and c.b<0.4 and distance<10.75:
				median+=1
				yellow_error = maxf(yellow_error,absf(distance-0.5))
			elif c.b>0.58 and distance<10.75:
				white+=1
	if orange<10.745 or not is_finite(orange) or yellow_error>0.101 or median<250 or white<250:
		failures.append("Gallery line alignment")
	report.merge({"nearest_branch_paint_m":orange,"median_vertices":median,"white_vertices":white,
		"maximum_median_edge_offset_m":yellow_error})
