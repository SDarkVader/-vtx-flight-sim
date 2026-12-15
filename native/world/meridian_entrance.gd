extends RefCounted
## Triangulate the public R03 contact sections verbatim. Both appearances
## must show the same clearance and end faces, even with city detail disabled.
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
		for face: Array in shell.faces:
			var a: Vector3 = points[int(face[0])]
			var b: Vector3 = points[int(face[1])]
			var c: Vector3 = points[int(face[2])]
			var n := (b-a).cross(c-a).normalized()
			var front := absf(n.z) > 0.999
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
