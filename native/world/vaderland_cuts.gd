extends Node3D
## Low relief laid into the surveyed sides of the pass. Nothing here owns
## ground, a collision shape, a road edge or a new route.
const FACE := preload("res://world/vaderland_cuts.gdshader")
const GNEISS := preload("res://world/surface_textures/gneiss.jpg")
const SITES := {
	"Scree pass": 0, "Canyon climb": 0, "Crown ascent": 1, "Eastern descent": 1,
	"Gallery west approach": 2, "Gallery east approach": 2,
	"West perimeter": 3, "East perimeter": 3, "South shore road": 3,
}
# Cool, jointed gneiss. Ochre lenses in East Ridge schist. Rust beds by
# the quarry. Darker, low tide-weathered ledges on the perimeter roads.
const STONE := [Color(0.215,0.224,0.248),Color(0.264,0.241,0.214),
	Color(0.304,0.217,0.155),Color(0.182,0.196,0.196)]
const CELL := 96.0
const TILE := 300.0

var _bounds := {}
var _groups := {}
var _height: Callable
var _rng := RandomNumberGenerator.new()


class Group:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var tint := PackedColorArray()
	var beds := PackedVector2Array()
	var outcrop_indices := PackedInt32Array()

	# One tile and one material. Omit loose fragments once the projected
	# error falls below the renderer's current pixel budget.
	func keep_rock(first: int) -> void:
		for k in range(first,points.size()):
			outcrop_indices.append(k)

	func triangle(a: Vector3, b: Vector3, c: Vector3, color: Color, bed: Vector2) -> void:
		var n := (c-a).cross(b-a)
		if n.y < 0.0:
			var swap := b
			b = c
			c = swap
			n = -n
		n = n.normalized()
		points.append(a)
		points.append(b)
		points.append(c)
		for i in 3:
			normals.append(n)
			tint.append(color)
			beds.append(bed)


func build(world: Dictionary, terrain_height_at: Callable) -> Dictionary:
	var start := Time.get_ticks_usec()
	var data: Dictionary = world.get("vaderland",{})
	var routes: Array = data.get("routes",[])
	_height = terrain_height_at
	_protect(world,data,routes)
	var totals := {}
	for road: Dictionary in routes:
		var label := str(road.get("name"))
		if not SITES.has(label) or road.has("deck_z_m"):
			continue
		_rng.seed = label.hash()
		var count := 0
		var points: Array = road.points
		# Density follows the surveyed cadence (approximately eight metres).
		for i in range(1,points.size()-2,3):
			var a := _xy(points[i])
			var b := _xy(points[i+1])
			if a.distance_squared_to(b) < 1.0:
				continue
			var tangent := (b-a).normalized()
			var mid := (a+b)*0.5
			for side: float in [-1.0,1.0]:
				var up := Vector2(-tangent.y,tangent.x)*side
				var edge := mid+up*(float(road.width_m)*0.5)
				if _outcrop(edge,tangent,up,SITES[label]):
					count += 1
		totals[label] = count
	var material := ShaderMaterial.new()
	material.shader = FACE
	material.set_shader_parameter("rock",GNEISS)
	material.set_shader_parameter("relief",preload("res://world/vaderland_surfaces.gd").TERRAIN_MAPS["relief"])
	material.set_shader_parameter("map_span",float(world.half_m)*2.0)
	var faces := 0
	var distant_faces := 0
	for key: Vector2i in _groups:
		var batch: Group = _groups[key]
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = batch.points
		arrays[Mesh.ARRAY_NORMAL] = batch.normals
		arrays[Mesh.ARRAY_COLOR] = batch.tint
		arrays[Mesh.ARRAY_TEX_UV] = batch.beds
		var instance := MeshInstance3D.new()
		instance.name = "Road outcrops %s %s" % [key.x,key.y]
		instance.mesh = ArrayMesh.new()
		var indices := PackedInt32Array()
		indices.resize(batch.points.size())
		for i in indices.size():
			indices[i] = i
		arrays[Mesh.ARRAY_INDEX] = indices
		instance.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays,[],{0.27:batch.outcrop_indices})
		distant_faces += batch.outcrop_indices.size()/3
		instance.material_override = material
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		instance.visibility_range_end = 1250.0
		add_child(instance)
		faces += batch.points.size()/3
	_bounds.clear()
	_groups.clear()
	_height = Callable()
	return {"exposures":totals,"tiles":get_child_count(),"triangles":faces,"distant_triangles":distant_faces,
		"build_ms":(Time.get_ticks_usec()-start)*0.001}


static func _xy(pair: Array) -> Vector2:
	return Vector2(pair[0],pair[1])


func _z(p: Vector2) -> float:
	return _height.call(Vector3(p.x,0,-p.y))


# Conservative 2-D keep-outs cover even elevated paths and underpasses.
# Include the renderer's full 1.45 road miter limit at every join.
func _protect(world: Dictionary, data: Dictionary, routes: Array) -> void:
	for o: Dictionary in world.get("obstacles",[]):
		var half := _xy(o.half)
		_reserve(Rect2(_xy(o.center)-half,half*2.0).grow(4.0))
	for path: Dictionary in routes + data.get("streams",[]):
		var pts: Array = path.points
		var margin := 4.0 + 0.725*float(path.width_m)
		for i in pts.size()-1:
			var a := _xy(pts[i])
			_reserve(Rect2(a,Vector2.ZERO).expand(_xy(pts[i+1])).grow(margin))
	for spawn: Dictionary in data.get("departure_presets",[]):
		_reserve(Rect2(_xy(spawn.point),Vector2.ZERO).grow(36.0))
	for trial: Dictionary in data.get("air_trials",[]):
		if trial.has("clear_bounds"):
			var a := _xy(trial.clear_bounds[0])
			_reserve(Rect2(a,_xy(trial.clear_bounds[1])-a).abs().grow(24.0))
	var cirque: Dictionary = data.get("cirque_stage",{})
	var path: Array = cirque.get("airborne_profile",[])
	for i in path.size()-1:
		var a := _xy(path[i])
		_reserve(Rect2(a,Vector2.ZERO).expand(_xy(path[i+1])).grow(45.0))
	var grid: Dictionary = data.get("cathedral_speedway",{}).get("terrain_grid",{})
	if not grid.is_empty():
		_reserve(Rect2(_xy(grid.origin),Vector2(grid.columns,grid.rows)*float(grid.step_m)).grow(15.0))
	var band := float(world.get("approach_corridor",{}).get("terrain_blend_end_m",900.0))
	_reserve(Rect2(-8000,-band,16000,band*2.0))


func _reserve(box: Rect2) -> void:
	var lo := Vector2i((box.position/CELL).floor())
	var hi := Vector2i((box.end/CELL).floor())
	for x in range(lo.x,hi.x+1):
		for y in range(lo.y,hi.y+1):
			var key := Vector2i(x,y)
			if not _bounds.has(key):
				_bounds[key] = []
			_bounds[key].append(box)


func _clear(box: Rect2) -> bool:
	var lo := Vector2i((box.position/CELL).floor())
	var hi := Vector2i((box.end/CELL).floor())
	for x in range(lo.x,hi.x+1):
		for y in range(lo.y,hi.y+1):
			for shape: Rect2 in _bounds.get(Vector2i(x,y),[]):
				if box.intersects(shape,true):
					return false
	return true


func _outcrop(edge: Vector2, along: Vector2, up: Vector2, stone: int) -> bool:
	# Follow the outer break in grade, not the level verge. Find the first
	# steep interval or choose the strongest shallow one if it qualifies.
	var best := 0.0
	var dist := 0.0
	var previous := _z(edge+up*16.0)
	for d: float in [30.0,44.0,58.0,72.0]:
		var ground := _z(edge+up*d)
		var rise := ground-previous
		if rise > best and previous > 9.0:
			best = rise
			dist = d-7.0
		if best >= 3.0:
			break
		previous = ground
	if best < (0.46 if stone == 2 else 0.72):
		return false
	var p := edge+up*dist
	var w := _rng.randf_range(8.5,16.5)
	var depth := _rng.randf_range(6.0,9.0)
	var radius := along.abs()*w+up.abs()*(depth+4.0)
	# All vertices, including the small toe fragments, lie inside this
	# envelope. Reject the complete cluster before emitting any triangles.
	if not _clear(Rect2(p-radius,radius*2.0)):
		return false
	var slope0 := _z(p+up*depth)-_z(p-up*depth)
	var slope1 := _z(p+up*depth+along*w*0.6)-_z(p-up*depth+along*w*0.6)
	var slope2 := _z(p+up*depth-along*w*0.6)-_z(p-up*depth-along*w*0.6)
	if minf(slope0,minf(slope1,slope2)) < 0.16:
		return false
	var cell := Vector2i((p/TILE).floor())
	if not _groups.has(cell):
		_groups[cell] = Group.new()
	var batch: Group = _groups[cell]
	var first := batch.points.size()
	var relief := clampf(slope0*0.42,0.25,2.25)
	var tint: Color = STONE[stone]*_rng.randf_range(0.84,1.09)
	tint.a = 1.0
	# World-space bedding frequencies and dip run through successive blocks.
	var bed := Vector2([0.83,1.48,1.03,1.76][stone],[-0.061,0.094,-0.044,0.055][stone])
	var rows := _rng.randi_range(5,8)
	var prev := PackedVector3Array()
	var fracture := _rng.randf_range(-0.12,0.12)
	for i in rows+1:
		var f := float(i)/rows
		var x := lerpf(-w,w,f)
		if i > 0 and i < rows:
			x += _rng.randf_range(-0.42,0.42)*w/rows
		var lip := _rng.randf_range(0.76,1.08)
		var taper := minf(1.0,sin(f*PI)*1.5)*lip
		var shift := clampf(fracture*x+_rng.randf_range(-0.55,0.55),-depth*0.25,depth*0.29)
		var ramp := _rng.randf_range(0.66,1.0)
		# Recessed seam, projecting toe, first joint, bench, upper face,
		# weathered shoulder. Edges return below the sampled terrain.
		var levels := [-0.32,0.10,0.63,0.36,0.29,1.0,0.70,0.32,-0.30]
		var across := [-depth,-depth*0.75,-depth*0.69,-depth*0.43+shift*0.3,
			-depth*0.20+shift,-depth*0.17+shift,depth*0.29+shift,depth*0.72,depth]
		var next := PackedVector3Array()
		for j in levels.size():
			var q := p+along*x+up*float(across[j])
			var height := relief*taper*float(levels[j])
			if j == 2:
				height *= ramp
			if i == 0 or i == rows or j == 0 or j == levels.size()-1:
				height = -0.81
			next.append(Vector3(q.x,_z(q)+height,-q.y))
		if i > 0:
			var hue := _rng.randf_range(0.88,1.06)
			for j in next.size()-1:
				var gain := hue*float([0.73,0.92,1.02,0.72,0.95,1.11,1.0,0.87][j])
				var color := Color(tint.r*gain,tint.g*gain,tint.b*gain)
				batch.triangle(prev[j],prev[j+1],next[j],color,bed)
				batch.triangle(next[j],prev[j+1],next[j+1],color,bed)
		prev = next
	batch.keep_rock(first)
	for j in _rng.randi_range(4,9):
		var q := p+along*_rng.randf_range(-w+2,w-2)-up*(depth+_rng.randf_range(0.45,3.0))
		var size := minf(1.4,relief)*_rng.randf_range(0.28,0.93)
		var axis := along.rotated(_rng.randf_range(-0.54,0.54))*size
		var peak := Vector3(q.x,_z(q)+size*0.49,-q.y)
		var foot := PackedVector3Array()
		for k in 5:
			var dir := axis.rotated(k*TAU/5.0)
			dir -= up*dir.dot(up)*0.43
			var a := q+dir
			foot.append(Vector3(a.x,_z(a)-size*0.16,-a.y))
		for k in 5:
			batch.triangle(foot[k-1],foot[k],peak,tint,bed)
	return true
