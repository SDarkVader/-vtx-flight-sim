extends RefCounted
## Follow the measured tread and the actual per-solid diagonal, including
## non-planar overburden. Split long draws to keep distant bores off screen.
const SURFACES := preload("res://world/vaderland_surfaces.gd")
const FINISH := preload("res://world/meridian_alpine.gdshader")
const METAL := {"arch": 7, "sill": 8, "crown": 9, "hanger": 10, "vault": 11, "post": 11,
	"retaining": 12, "hood": 13, "foot": 14, "bearing": 14, "abutment": 14}


static func _enu(p: Array) -> Vector3:
	return Vector3(p[0],p[2],-float(p[1]))


static func _fracture(st: SurfaceTool, face: Array, coords: Array, tag: Vector2, normal: Vector3) -> void:
	# Recess the centre of each cut slab into the rock. Every perimeter
	# vertex and supporting steel ring stays at its surveyed position.
	var center: Vector3 = (face[0]+face[1]+face[2])/3.
	var grain := fposmod(sin(center.dot(Vector3(.057,.72,.611)))*57.39,1.)
	center -= normal*(.012+.034*grain)
	var seam: Vector2 = (coords[0]+coords[1]+coords[2])/3.
	st.set_uv2(tag)
	for j in 3:
		var n := (j+1)%3
		st.set_normal((center-face[j]).cross(face[n]-face[j]).normalized())
		st.set_uv(coords[j])
		st.add_vertex(face[j])
		st.set_uv(coords[n])
		st.add_vertex(face[n])
		st.set_uv(seam)
		st.add_vertex(center)


static func _piece(tools: Array, item: Dictionary, survey: Dictionary, centre: Vector3, shade: Dictionary) -> void:
	var vertices := PackedVector3Array()
	for v: Array in item.vertices:
		vertices.append(centre + _enu(v))
	var part: String = item.part
	var i := int(item.section)
	var rib := METAL.has(part)
	var treatment := 0 if rib else int(shade.get(i,0))
	var start := 0.
	var end := 0.
	var base := Vector3.ZERO
	var along := Vector3.ZERO
	if not rib:
		start = survey.stations_m[i]
		end = survey.stations_m[i+1]
		base = _enu(survey.points[i])
		along = _enu(survey.points[i+1])-base
	var skin: int = METAL.get(part, {"wall":3, "liner":4, "roof":5, "rock":6, "collar":17}.get(part, 2))
	for face: Array in item.faces:
		var a: Vector3 = vertices[int(face[0])]
		var ab: Vector3 = vertices[int(face[1])] - a
		var ac: Vector3 = vertices[int(face[2])] - a
		var normal := ab.cross(ac).normalized()
		var mode := skin
		if part == "deck":
			mode = (15 if shade.has(i) else 0) if normal.y > .9 else (1 if normal.y < -.9 else 2)
		if part == "roof" and normal.y > .3:
			mode = 6
		if part in ["roof","wall","liner"] and absf(normal.dot(along.normalized())) > .98:
			mode = 16
		var st: SurfaceTool = tools[int(mode==6)]
		if mode==6:
			tools[2] = true
		st.set_normal(normal)
		var exposed := treatment>=2 and mode in [3,4,5]
		var corners := []
		var coordinates := []
		for order in [0,2,1]:
			var j := int(face[order])
			var pos: Vector3 = vertices[j]
			var uv := Vector2.ZERO
			var extra := 0.
			if part == "collar":
				uv = Vector2(1. if j%4 in [1,2] else 0.,1. if j>=4 else 0.)
				extra = pos.y - base.y
			elif rib:
				# Dimensionless profile coordinates on opposite sides of an
				# extrusion preserve the rolled edges across adjoining spans.
				var width := 1. if j%4 in [1,2] else 0.
				var height := 1. if j>=4 else 0.
				var length := 1. if j%4 in [2,3] else 0.
				uv = Vector2(height,length) if part in ["arch","sill","retaining","hood"] else Vector2(width,height)
				extra = length
			else:
				var far := j>=3 if part=="liner" else j%4>=2
				var joint := i+int(far)
				var origin := base + (along if far else Vector3.ZERO)
				var lateral := (pos-origin).dot(Vector3(along.z,0.,-along.x).normalized())
				extra = .5*float(survey.widths_m[joint])
				uv.y = end if far else start
				uv.x = lateral if mode in [0,1,5,15,16] else pos.y-origin.y
				if mode == 16:
					uv.y = pos.y-origin.y
			var tag := Vector2(mode+32*treatment,extra)
			if exposed:
				corners.append(pos)
				coordinates.append(uv)
				if corners.size()==3:
					_fracture(st,corners,coordinates,tag,normal)
			else:
				st.set_uv(uv)
				st.set_uv2(tag)
				st.add_vertex(pos)


static func build(root: Node3D, survey: Dictionary, obstacles: Array, rock: ShaderMaterial) -> int:
	var shade := {}
	for index in survey.tunnels.size():
		var bore: Dictionary = survey.tunnels[index]
		for j in range(int(bore.first),int(bore.last)):
			# The second bore exposes the quarry throughout. Across the
			# long third bore, steel-lined bays interrupt the raw rock.
			var bay := floori((j-int(bore.first))/3.)
			var cut: bool = index==1 or (index==2 and bay%9 in [1,2,3,4,5,6])
			shade[j] = int(float(bore.rise_m) < float(bore.radius_m))+2*int(cut)
	var material := ShaderMaterial.new()
	material.shader = FINISH
	material.set_shader_parameter("gneiss", SURFACES.TERRAIN_MAPS.gneiss)
	for id in ["asphalt","asphalt_roughness","sky_day","sky_night"]:
		material.set_shader_parameter(id,SURFACES.PAVING_MAPS[id])
	var batches := {}
	var count := 0
	for item: Dictionary in obstacles:
		if item.get("role") not in ["meridian-alpine","meridian-rib"]:
			continue
		var centre := _enu(item.center)
		var region := Vector2i(floori(centre.x / 600.),floori(-centre.z / 460.))
		if not batches.has(region):
			batches[region] = [SurfaceTool.new(),SurfaceTool.new()]
			for builder: SurfaceTool in batches[region]:
				builder.begin(Mesh.PRIMITIVE_TRIANGLES)
			batches[region].append(false)
		_piece(batches[region],item,survey,centre,shade)
		count += 1
	for region: Vector2i in batches:
		var patch := MeshInstance3D.new()
		patch.name = "F01 • %d %d" % [region.x, region.y]
		var mesh := ArrayMesh.new()
		for j in 2:
			var st: SurfaceTool = batches[region][j]
			if j==0 or batches[region][2]:
				st.set_material(rock if j else material)
				st.index()
				st.commit(mesh)
		patch.mesh = mesh
		root.add_child(patch)
	return count
