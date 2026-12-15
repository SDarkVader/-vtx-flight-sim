extends SceneTree
const Entrance := preload("res://world/meridian_entrance.gd")
const PIN := "a175f69744ca22eb0301b3a6644c1f1ee941447559ab49ffd508ca20d7962cb5"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var world: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if world.get("displayed_world_sha256") != PIN or world.obstacles.size() != 26155:
		quit(1)
		return
	var count := 0
	var samples := 0
	var invalid := 0
	var excess := 0.
	for shell: Dictionary in world.obstacles:
		if shell.get("role") != "avenue-arch":
			continue
		count += 1
		var origin := Vector3(shell.center[0], shell.center[2], -float(shell.center[1]))
		for detailed in [true, false]:
			var layer := Node3D.new()
			if Entrance.build(layer,[shell],detailed) != 1:
				quit(2)
				return
			var arrays: Array = layer.get_child(0).mesh.surface_get_arrays(0)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			var seen := {}
			for i in range(0,indices.size(),3):
				var a := verts[indices[i]]
				var b := verts[indices[i+1]]
				var c := verts[indices[i+2]]
				if (b-a).cross(c-a).length_squared() < 1e-12:
					invalid += 1
			for point in verts:
				samples += 1
				var p: Vector3 = point - origin
				for plane: Array in shell.planes:
					var n := Vector3(plane[0],plane[2],-float(plane[1]))
					excess = maxf(excess,p.dot(n)+float(plane[3]))
				for j in shell.vertices.size():
					var v: Array = shell.vertices[j]
					if p.distance_to(Vector3(v[0],v[2],-float(v[1]))) < 0.0005:
						seen[j] = true
			if seen.size() != 8:
				invalid += 1
			layer.free()
	print("ENTRY ",JSON.stringify({"solids":count, "samples":samples, "outside_m":excess, "invalid":invalid}))
	quit(0 if count == 43 and invalid == 0 and excess < 0.0005 and samples > 10000 else 3)
