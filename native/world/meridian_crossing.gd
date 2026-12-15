extends RefCounted
## The Exchange express deck is built from the same convex sections as MuJoCo.
## Local corner order is start-left, start-right, end-right, end-left,
## repeated at the top of each section. The outer carriageways stay at grade.
const SURFACES := preload("res://world/vaderland_surfaces.gd")
const SHADER := preload("res://world/meridian_crossing.gdshader")
const FACES := [[0,1,2,3],[4,5,6,7],[0,1,5,4],[1,2,6,5],[2,3,7,6],[3,0,4,7]]
# Rolled sections in height fraction and depth of return into the web.
const GIRDER := [Vector2(0.,0.), Vector2(.09,.018),Vector2(.145,.095),Vector2(.19,.24),
	Vector2(.24,.32),Vector2(.65,.32),Vector2(.71,.24),Vector2(.745,.11),
	Vector2(.79,.036),Vector2(.84,0.),Vector2(.94,0.), Vector2(1.,.074)]
const PARAPET := [Vector2(0.,0.),Vector2(.13,.007),Vector2(.22,.04),Vector2(.31,.09),
	Vector2(.56,.078),Vector2(.62,.021),Vector2(.68,.004),Vector2(.72,.016),
	Vector2(.74,.066),Vector2(.86,.066),Vector2(.89,.024),Vector2(.94,.006),Vector2(1.,.031)]


static func _point(p: Array) -> Vector3:
	return Vector3(p[0],p[2],-float(p[1]))


static func _quad(st: SurfaceTool, quad: Array, centre: Vector3, part: int, u: Array, v: Array, w: Array) -> void:
	var a: Vector3 = quad[0]
	var normal := Vector3(quad[1]-a).cross(quad[3]-a).normalized()
	var front := normal.dot(a-centre)>0.
	st.set_normal(normal if front else -normal)
	for k in ([0,2,1,0,3,2] if front else [0,1,2,0,2,3]):
		st.set_uv(Vector2(u[k],v[k]))
		st.set_uv2(Vector2(part,w[k]))
		st.add_vertex(quad[k])


static func _section(st: SurfaceTool, obstacle: Dictionary, stations: Array, widths: Array) -> void:
	var p := PackedVector3Array()
	var centre := _point(obstacle.center)
	for v: Array in obstacle.vertices:
		p.append(centre+_point(v))
	var section := int(obstacle.section)
	var start := float(stations[section])
	var end := float(stations[section+1])
	var l := .5*float(widths[section])
	var r := .5*float(widths[section+1])
	var deck: bool = obstacle.part=="deck"
	var rail: bool = obstacle.part=="rail"
	var support: bool = obstacle.part=="pier"
	for i in 6:
		var f: Array = FACES[i]
		var face := [p[f[0]],p[f[1]],p[f[2]],p[f[3]]]
		if i<2 and deck:
			_quad(st,face,centre,0 if i==1 else 1,[-l,l,r,-r],[start,start,end,end],[l,l,r,r])
			continue
		if i in [3,5] and (deck or rail):
			# Use the corresponding far edge of the same prism for every fold.
			# This keeps both profiles inside even on the tapered approach.
			var previous: Array = []
			var y0 := 0.
			var s := start if i==3 else end
			var t := end if i==3 else start
			for fold: Vector2 in (GIRDER if deck else PARAPET):
				var line := []
				for j in 2:
					var k := int(f[j])
					var other := k ^ 1
					var near := p[k].lerp(p[k+4],fold.x)
					var far := p[other].lerp(p[other+4],fold.x)
					line.append(near.move_toward(far,fold.y))
				if not previous.is_empty():
					_quad(st,[previous[0],previous[1],line[1],line[0]],centre,2 if deck else 3,
						[y0,y0,fold.x,fold.x],[s,t,t,s],[0.,0.,0.,0.])
				previous = line
				y0 = fold.x
			continue
		var mode := 4 if support else (5 if obstacle.part=="abutment" else 6)
		_quad(st,face,centre,mode,[0.,1.,1.,0.],[0.,0.,1.,1.],[0.,0.,0.,0.])


static func build(layer: Node3D, land: Dictionary, obstacles: Array) -> int:
	var survey: Dictionary = land.get("meridian_crossing",{})
	if survey.is_empty():
		return 0
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 0
	for item: Dictionary in obstacles:
		if item.get("role") != "meridian-crossing":
			continue
		_section(st,item,survey.stations_m,survey.widths_m)
		count += 1
	if count:
		st.index()
		var node := MeshInstance3D.new()
		node.name = "Exchange Boulevard • elevated lanes"
		node.mesh = st.commit()
		var mat := ShaderMaterial.new()
		mat.shader = SHADER
		for id in ["asphalt","asphalt_roughness","avenue_day","avenue_night"]:
			mat.set_shader_parameter(id,SURFACES.PAVING_MAPS[id])
		node.material_override = mat
		layer.add_child(node)
	return count
