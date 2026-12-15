extends RefCounted
## The R03 piers, opening and soffit use the original collision triangles.
## The rolled front and back panels are recessed into those same convex hulls.
const SKIN := preload("res://world/meridian_entrance.gdshader")
const CROSS := [Vector2(0,0), Vector2(1,0), Vector2(1,1), Vector2(0,1)]


static func build(layer: Node3D, obstacles: Array, detailed: bool) -> int:
	var pieces := SurfaceTool.new()
	pieces.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 0
	for shell: Dictionary in obstacles:
		if shell.get("role") != "avenue-arch":
			continue
		var origin := Vector3(shell.center[0], shell.center[2], -shell.center[1])
		var points := PackedVector3Array()
		for p: Array in shell.vertices:
			points.append(origin + Vector3(p[0], p[2], -float(p[1])))
		var length := (points[0].distance_to(points[3]) + points[1].distance_to(points[2])) * 0.5
		var section := 1 if shell.part == "pier" else (3 if shell.part == "lintel" else 2)
		if detailed:
			_skin(pieces, shell, section, points, length, 0, Vector3.BACK)
			_skin(pieces, shell, section, points, length, 4, Vector3.FORWARD)
		for face: Array in shell.faces:
			var a: Vector3 = points[int(face[0])]
			var b: Vector3 = points[int(face[1])]
			var c: Vector3 = points[int(face[2])]
			var n := (b-a).cross(c-a).normalized()
			var front := absf(n.z) > 0.999
			if front and detailed:
				continue
			var edge: bool = not front and CROSS[int(face[0]) % 4].x == CROSS[int(face[1]) % 4].x and CROSS[int(face[0]) % 4].x == CROSS[int(face[2]) % 4].x
			var panel := section if front else (4 if edge else 5)
			for k in [int(face[0]), int(face[2]), int(face[1])]:
				var uv: Vector2 = CROSS[k % 4]
				if not front:
					if not edge:
						uv.y = uv.x
					uv.x = float(k >= 4)
				pieces.set_normal(n)
				pieces.set_uv(uv)
				pieces.set_uv2(Vector2(panel + int(shell.gate)*10, length))
				pieces.add_vertex(points[k])
		count += 1
	if count:
		pieces.index()
		var rig := MeshInstance3D.new()
		rig.name = "Meridian approach arches"
		rig.mesh = pieces.commit()
		var paint := ShaderMaterial.new()
		paint.shader = SKIN
		paint.set_shader_parameter("detailed", detailed)
		rig.material_override = paint
		layer.add_child(rig)
	return count


# Radius fraction and return depth in metres. The overlapping lips, cooling
# slot and raised outer rail have independent steel and graphite bevels.
const PROFILE := [
	Vector2(0.,0.), Vector2(.027,.012), Vector2(.052,.048), Vector2(.074,.127),
	Vector2(.084,.21), Vector2(.087,.30), Vector2(.12,.30), Vector2(.127,.19),
	Vector2(.15,.09), Vector2(.19,.026), Vector2(.245,.004), Vector2(.29,.014),
	Vector2(.32,.054), Vector2(.34,.15), Vector2(.36,.38), Vector2(.39,.47),
	Vector2(.59,.47), Vector2(.62,.405), Vector2(.639,.154), Vector2(.655,.074),
	Vector2(.72,.011), Vector2(.77,.0), Vector2(.82,.016), Vector2(.855,.065),
	Vector2(.88,.14), Vector2(.89,.28), Vector2(.923,.28), Vector2(.935,.17),
	Vector2(.95,.074), Vector2(.972,.018), Vector2(1.,0.)
]


static func _rail(corners: PackedVector3Array, normal: Vector3, section: int, gate: int,
		p: Vector2, t: float, bend: float) -> Vector3:
	var lo := corners[0].lerp(corners[3],t)
	var hi := corners[1].lerp(corners[2],t)
	var radial := p.x
	var recess := p.y
	if section == 2:
		# Correct the chord on the inset rail, easing to the exact surveyed
		# edge at both lips. Keep every point inside the section.
		var mid := lo.distance_to(hi)
		var r := corners[0].distance_to(corners[3]) / (2.*sin(0.5*bend))
		var factor := sqrt(1. - 4.*t*(1.-t)*pow(sin(0.5*bend),2.))
		var shift := (r + p.x * mid) * (1.-factor) / mid
		radial += shift*smoothstep(0.,.12,p.x)*(1.-smoothstep(.76,1.,p.x))
	else:
		# Sweep the shoulder of each cassette into the central glass band.
		# The end sections are unchanged where adjoining panels meet.
		var arch := sin(PI*t)
		var bulge := pow(arch, 2.0) if gate == 1 else pow(sin(PI*t*2.),2.)
		if gate == 3:
			bulge = smoothstep(0.1,0.98,arch)
		radial += bulge * (0.095 if section == 1 else -0.105) * sin(PI*p.x)
		if p.x > .38 and p.x < .61:
			recess -= 0.26 * arch * arch
	return lo.lerp(hi,radial) - normal * recess


static func _skin(st: SurfaceTool, shell: Dictionary, section: int, points: PackedVector3Array,
		length: float, first: int, normal: Vector3, sector_angle := 0.) -> void:
	var corners := points.slice(first, first+4)
	var gate := int(shell.gate)
	var bend := sector_angle if sector_angle > 0. else PI * 0.5 / float([7,4,6][gate-1])
	var steps := 3 if sector_angle > 0. else (6 if section == 2 else (28 if section == 1 else 40))
	var previous := PackedVector3Array()
	for j in range(steps+1):
		var t := j / float(steps)
		var current := PackedVector3Array()
		for p: Vector2 in PROFILE:
			current.append(_rail(corners,normal,section,gate,p,t,bend))
		if j > 0:
			for i in range(1,PROFILE.size()):
				var quad := [previous[i-1],previous[i],current[i],current[i-1]]
				var across: Vector3 = quad[1]-quad[0]
				var ahead: Vector3 = quad[3]-quad[0]
				var n := across.cross(ahead).normalized()
				var outward := n.dot(normal) > 0.
				st.set_normal(n if outward else -n)
				st.set_uv2(Vector2(section+10*gate,length))
				for k: int in ([0,2,1, 0,3,2] if outward else [0,1,2, 0,2,3]):
					var u: float = PROFILE[i-1 if k == 0 or k == 3 else i].x
					st.set_uv(Vector2(u, t if k>=2 else (j-1)/float(steps)))
					st.add_vertex(quad[k])
		previous = current
