extends Node3D
## Visual-only heads on the approach side of busy, at-grade R08 junctions.
## The centre hints identify the crossing. Geometry and clearances come from
## the same post-merge ribbons as the visible streets. The Exchange flyover
## does not meet Meridian Avenue at grade.
const SITES := [
	["Meridian Avenue", "Station Cross", Vector2(1,1040), 3.],
	["Meridian Avenue", "Market Cross", Vector2(10,1770), 41.],
	["Meridian Avenue", "Exchange South", Vector2(-4,2130), 17.],
	["Meridian Avenue", "Glass Cross", Vector2(-86,2900), 32.],
	["Meridian Avenue", "North Mews Link", Vector2(-112,3310), 9.],
	["Exchange Boulevard", "Orchard Cross", Vector2(-2183,2407), 46.],
	["Exchange Boulevard", "Garden Link", Vector2(-1176,2443), 22.],
	["Exchange Boulevard", "Bell Approach", Vector2(1227,2480), 52.],
	["Station Cross", "West Arcade", Vector2(-769,1039), 12.],
	["Station Cross", "Storehouse Way", Vector2(-389,1039), 36.],
	["Market Cross", "Storehouse Way", Vector2(-374,1759), 5.],
	["Exchange South", "Storehouse Way", Vector2(-378,2109), 49.],
]
const PERIOD := 60.
const CLEARANCE := 1.1
const FINISH := preload("res://world/meridian_signals.gdshader")
var _material := ShaderMaterial.new()
var heads: Array[Dictionary] = []


func build(roads: Array, lines: Array, height_at: Callable, obstacles: Array,
		lamps: Dictionary, ownership: RefCounted) -> Dictionary:
	var start := Time.get_ticks_usec()
	var index := {}
	for i in roads.size():
		var road: Dictionary = roads[i]
		if road.get("kind") in ["street","arterial","boulevard"] \
				and not road.has("deck_z_m") and float(road.get("width_m",0.)) >= 14.0:
			index[road.name] = i
	var feeder := -1
	for i in roads.size():
		if roads[i].name == "Kiln Curve":
			feeder = i
	var nearby := _obstacle_cells(obstacles, lamps)
	var active := 0
	for site: Array in SITES:
		if not index.has(site[0]) or not index.has(site[1]):
			continue
		var pair := [index[site[0]],index[site[1]]]
		var hint: Vector2 = site[2]
		var a := _segment(lines[pair[0]], hint)
		var b := _segment(lines[pair[1]], hint)
		if a.size() < 2 or b.size() < 2:
			continue
		var first := a[0].direction_to(a[1])
		var second := b[0].direction_to(b[1])
		if absf(first.cross(second)) < .85:
			continue
		var centre: Vector2 = Geometry2D.line_intersects_line(a[0], first, b[0], second)
		if centre.distance_to(hint) > 3.:
			continue
		var group: Array[Dictionary] = []
		var required := 0
		for axis in 2:
			var route: PackedVector2Array = lines[pair[axis]]
			var half := float(roads[pair[axis]].width_m) * .5
			var other := float(roads[pair[1-axis]].width_m) * .5
			for sign_dir: float in [-1., 1.]:
				# A T-junction gets a head only on its actual branch.
				var end := route[0] if sign_dir < 0. else route[-1]
				var arm := (first if axis == 0 else second) * sign_dir
				var approach_width := half
				if end.distance_to(centre) < other + 3.:
					# Kiln Curve continues Market Cross east across the Avenue.
					# Share the cross-street phase only if the endpoint still meets it.
					if site[axis] != "Market Cross" or feeder < 0:
						continue
					var leg: PackedVector2Array = lines[feeder]
					if leg.size() < 2 or leg[-1].distance_to(centre) > 1.:
						continue
					arm = leg[-1].direction_to(leg[-2])
					approach_width = float(roads[feeder].width_m)*.5
				required += 1
				var side := Vector2(-arm.y,arm.x)
				var base := _site(centre, arm, side, approach_width, other, ownership, nearby)
				if not base.is_finite():
					continue
				var face := (arm - side * minf(.38,half*.013)).normalized()
				var origin := Vector3(base.x, height_at.call(base), -base.y)
				group.append({"origin":origin, "half":approach_width, "arm":arm, "setback":(base-centre).dot(arm), "front":Vector3(face.x,0.,-face.y),
					"phase":fposmod(float(site[3])+axis*30.,PERIOD), "street":site[axis],
					"junction":site[0]+" / "+site[1], "centre":centre})
		if group.size() == required and required >= 3:
			active += 1
			heads.append_array(group)
	if not heads.is_empty():
		_install()
	return {"junctions":active, "heads":heads.size(), "build_ms":(Time.get_ticks_usec()-start)*.001}


static func _segment(line: PackedVector2Array, hint: Vector2) -> PackedVector2Array:
	var best := 9.
	var result := PackedVector2Array()
	for i in range(1,line.size()):
		var p := Geometry2D.get_closest_point_to_segment(hint,line[i-1],line[i])
		var sq := hint.distance_squared_to(p)
		if sq < best:
			best = sq
			result = PackedVector2Array([line[i-1],line[i]])
	return result


# Retain blockers only near the selected approaches, once at scene load.
static func _obstacle_cells(obstacles: Array, lamps: Dictionary) -> Dictionary:
	var cells := {}
	for site: Array in SITES:
		var cell := Vector2i((site[2] / 100.).floor())
		for y in range(-1,2):
			for x in range(-1,2):
				cells[cell + Vector2i(x,y)] = []
	for item: Dictionary in obstacles:
		var c: Array = item.get("center",[])
		if c.size() < 2:
			continue
		var h: Array = item.get("half",[])
		var radius := float(item.get("radius",.25))
		var span := Vector2(h[0],h[1]) if h.size() >= 2 else Vector2.ONE*radius
		var centre := Vector2(c[0],c[1])
		var area := Rect2(centre-span,2.*span).grow(CLEARANCE)
		var lo := Vector2i((area.position/100.).floor())
		var hi := Vector2i((area.end/100.).floor())
		for x in range(lo.x,hi.x+1):
			for y in range(lo.y,hi.y+1):
				var key := Vector2i(x,y)
				if cells.has(key):
					cells[key].append(area)
	for lamp: Dictionary in lamps.values():
		var point := Vector2(lamp.base.x,-lamp.base.z)
		for offset in [Vector2(-2,-2),Vector2(2,-2),Vector2(-2,2),Vector2(2,2)]:
			var key := Vector2i(((point+offset)/100.).floor())
			if cells.has(key):
				cells[key].append(Rect2(point,Vector2.ZERO).grow(2.))
	return cells


static func _site(centre: Vector2, arm: Vector2, side: Vector2, half: float, other: float,
		ownership: RefCounted, cells: Dictionary) -> Vector2:
	for back in [4.,7.,10.,14.,18.,22.,26.]:
		for setback in [1.6,2.5,3.5,4.5,5.5,6.5]:
			var pos := centre + arm*(other+float(back)) + side*(half+float(setback))
			if ownership.contains_pole(pos,CLEARANCE):
				continue
			var free := true
			for box: Rect2 in cells.get(Vector2i((pos/100.).floor()), []):
				if box.has_point(pos):
					free = false
					break
			if free:
				return pos
	return Vector2.INF


func set_simulation_time(seconds: float) -> void:
	if is_finite(seconds):
		_material.set_shader_parameter("clock_seconds",fposmod(seconds,PERIOD))


func _install() -> void:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_custom_data = true
	batch.mesh = _fixture()
	batch.instance_count = heads.size()
	for i in heads.size():
		var h := heads[i]
		var front: Vector3 = h.front
		batch.set_instance_transform(i,Transform3D(Basis(Vector3.UP.cross(front),Vector3.UP,front),h.origin))
		batch.set_instance_custom_data(i,Color(h.phase,0.,0.,1.))
	var node := MultiMeshInstance3D.new()
	node.name = "Meridian junctions"
	node.multimesh = batch
	_material.shader = FINISH
	node.material_override = _material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)


# A single reusable mesh. UV.x selects finish or lens. UV.y stores radial position.
static func _fixture() -> ArrayMesh:
	var out := SurfaceTool.new()
	out.begin(Mesh.PRIMITIVE_TRIANGLES)
	out.set_uv2(Vector2.ZERO)
	var tube := CylinderMesh.new()
	tube.radial_segments = 12
	tube.rings = 0
	tube.top_radius = 1.
	tube.bottom_radius = 1.
	tube.height = 1.
	var box := BoxMesh.new().get_mesh_arrays()
	var round_mesh := tube.get_mesh_arrays()
	# Flanged foot, anchor bolts and locking collars.
	_part(out,round_mesh,Vector3(0,.032,0),Vector3(.31,.14,.31),0.)
	for i in 6:
		var stud := Vector3(.25,.117,0).rotated(Vector3.UP, TAU*i/6.)
		_part(out,box,stud,Vector3(.043,.037,.043),1.)
	for part in [[.30,.50,.19,0.],[.57,.055,.193,1.],[.64,.09,.136,0.],
			[2.36,3.36,.083,0.],[.72,.033,.094,1.],[2.66,.13,.108,1.],[4.08,.14,.108,1.]]:
		_part(out,round_mesh,Vector3(0,part[0],0),Vector3(part[2],part[1],part[2]),part[3])
	_part(out,box,Vector3(0,3.43,.175),Vector3(.68,1.65,.08),1.)
	_part(out,box,Vector3(0,3.43,.24),Vector3(.615,1.58,.19),0.)
	for y in [2.77,4.09]:
		_part(out,box,Vector3(0,y,.106),Vector3(.15,.095,.19),0.)
	for i in 3:
		var centre := Vector3(0,3.91-i*.48,.34)
		_lens(out,centre,float(i+2))
	out.index()
	return out.commit()


static func _part(out: SurfaceTool, mesh: Array, at: Vector3, scale: Vector3, finish: float) -> void:
	var vertices: PackedVector3Array = mesh[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = mesh[Mesh.ARRAY_NORMAL]
	for i in mesh[Mesh.ARRAY_INDEX]:
		out.set_normal(normals[i])
		out.set_uv(Vector2(finish,0.))
		out.add_vertex(at+vertices[i]*scale)


static func _lens(out: SurfaceTool, at: Vector3, channel: float) -> void:
	for i in 24:
		var a := Vector3.RIGHT.rotated(Vector3.BACK, TAU*i/24.)
		var b := Vector3.RIGHT.rotated(Vector3.BACK, TAU*(i+1)/24.)
		for p: Vector3 in [Vector3.ZERO,b,a]:
			out.set_normal(Vector3.BACK)
			out.set_uv(Vector2(channel,p.length()))
			out.set_uv2(Vector2(p.x,p.y))
			out.add_vertex(at+p*.168)
		# The upper half of each rim projects over its recessed lens.
		var rim_a := a*.192
		var rim_b := b*.192
		var edge_a := rim_a+Vector3.BACK*(.026+.216*maxf(0.,a.y))
		var edge_b := rim_b+Vector3.BACK*(.026+.216*maxf(0.,b.y))
		for p: Vector3 in [rim_a,rim_b,edge_a,edge_a,rim_b,edge_b]:
			out.set_normal((a+b).normalized())
			out.set_uv(Vector2(0.,0.))
			out.add_vertex(at+p)
