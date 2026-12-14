extends SceneTree
# Standalone design QA only. No simulator or other scene is loaded.
var directory: String
var depot: Node3D
var space: PhysicsDirectSpaceState3D
var misses := {}
var counts := {}
var triangles := 0
var visible := 0

func _initialize():
	directory = OS.get_cmdline_user_args()[0]
	call_deferred("run")

func assemble():
	depot = Node3D.new()
	depot.name = "Freight transfer study"
	var stream := FileAccess.open(directory + "/surfaces.bin", FileAccess.READ)
	var groups: Array = JSON.parse_string(FileAccess.get_file_as_string(directory + "/surfaces.json"))
	for item in groups:
		var mesh := ArrayMesh.new()
		var surfaces := PackedVector3Array()
		var part := MeshInstance3D.new()
		part.name = item.label
		depot.add_child(part)
		part.owner = depot
		for m in item.parts:
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			var n := int(m.triangles)
			if not n:
				continue
			visible += n
			arrays[Mesh.ARRAY_VERTEX] = stream.get_buffer(36 * n).to_vector3_array()
			arrays[Mesh.ARRAY_NORMAL] = stream.get_buffer(36 * n).to_vector3_array()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			var mat := StandardMaterial3D.new()
			var color: Array = m.albedo
			mat.albedo_color = Color(color[0], color[1], color[2]).linear_to_srgb()
			mat.roughness = 0.62
			mat.resource_name = m.material
			mesh.surface_set_material(mesh.get_surface_count()-1, mat)
			if item.contact:
				surfaces.append_array(arrays[Mesh.ARRAY_VERTEX])
				triangles += n
		part.mesh = mesh
		if not surfaces.is_empty():
			var body := StaticBody3D.new()
			part.add_child(body)
			body.owner = depot
			var node := CollisionShape3D.new()
			body.add_child(node)
			node.owner = depot
			var shape := ConcavePolygonShape3D.new()
			shape.backface_collision = true
			shape.set_faces(surfaces)
			node.shape = shape
	assert(stream.get_position() == stream.get_length())
	var pack := PackedScene.new()
	assert(pack.pack(depot) == OK)
	assert(ResourceSaver.save(pack, directory + "/Freight-static.scn", ResourceSaver.FLAG_COMPRESS) == OK)
	depot.free()
	depot = ResourceLoader.load(directory + "/Freight-static.scn","",ResourceLoader.CACHE_MODE_IGNORE).instantiate()
	root.add_child(depot)

func sweep(id: String, x: float, y: float, z: float, dims: Vector3, yaw := 0.):
	var qp := PhysicsShapeQueryParameters3D.new()
	var shape := BoxShape3D.new()
	shape.size = dims
	qp.shape = shape
	qp.transform = Transform3D(Basis(Vector3.UP,yaw),Vector3(x,z,-y))
	qp.margin = 0.
	var hits := space.intersect_shape(qp,8)
	counts[id] = counts.get(id,0) + 1
	if hits and not misses.has(id):
		misses[id] = [x,y,z,str(hits[0].collider.get_parent().name)]

func run():
	assemble()
	await physics_frame
	await physics_frame
	space = root.world_3d.direct_space_state
	var verified := 0
	for node in depot.find_children("*","CollisionShape3D"):
		var shape := node.shape as ConcavePolygonShape3D
		var pos := shape.get_faces()
		var mesh := (node.get_parent().get_parent() as MeshInstance3D).mesh
		var visual := PackedVector3Array()
		for surface in mesh.get_surface_count():
			visual.append_array(mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX])
		if visual != pos:
			print("Mismatch ",mesh.get_surface_count(), " ",visual.size()," ",pos.size(), " ",node.get_parent().get_parent().name)
			for j in mini(visual.size(),pos.size()):
				if visual[j] != pos[j]:
					print(j,visual[j],pos[j])
					break
			quit(2)
			return
		verified += pos.size()/3
	assert(verified == triangles)
	# Same static model, 10 cm stations. Ground probes run 20 mm above pavement.
	for i in range(821):
		var s := -42.0+i*.1
		var a := clampf((s-20.)/12.,0.,PI/6.)
		var run := maxf(0.,s-20.-TAU)
		var x := s if s<=20. else 20.+12.*sin(a)+run*cos(a)
		var y := 7.5-12.*(1.-cos(a))-run*sin(a)
		sweep("service",x,y,1.48,Vector3(8.06,2.92,3.4),-a)
		sweep("service_buffer",x,y,1.73,Vector3(9.06,3.42,4.4),-a)
	for i in range(361):
		sweep("VTOL",-0.0,-48.0+i*.1-.07541,10.74075,Vector3(4.858,1.6815,5.08918))
	for i in range(97):
		sweep("deck",0,-12.07541,9.9-.02375*i+.84075,Vector3(4.858,1.6815,5.08918))
	for i in range(196):
		sweep("C06_traverse",0,-12.+.1*i,10.2566,Vector3(.8,.5132,.6))
	for i in range(91):
		sweep("C06_lower",0,7.5,10.2566-i*(8.85/90.),Vector3(.8,.5132,.6))
	for i in range(25):
		sweep("C06_hoist",0,-12.,7.88+i*.1,Vector3(.8,.5132,.6))
	for i in range(196):
		sweep("bridge_span",0,-12.+.1*i,15.98,Vector3(17.52,.92,1.97))
		for sx in [-8.5,8.5]:
			sweep("end_trucks",sx,-12.+.1*i,15.53,Vector3(.7,.4,2.43))
		sweep("bridge_head",0,-12.+.1*i,16.49,Vector3(2.5,2.01,2.45))
	# Require real contacts in addition to clearance.
	var levels := []
	for p in [Vector3(0,8.2,12),Vector3(0,.6,-7.5),Vector3(15.53,4.1,-7.5),Vector3(15.3,2,-7.5),Vector3(15.3,2,-7.5)]:
		var dir: Vector3 = [Vector3.DOWN,Vector3.DOWN,Vector3.UP,Vector3.BACK,Vector3.FORWARD][levels.size()]
		var r := PhysicsRayQueryParameters3D.create(p,p+dir*8)
		r.hit_back_faces=true
		var hit := space.intersect_ray(r)
		assert(not hit.is_empty())
		levels.append(hit.position.y if levels.size()<3 else -hit.position.z)
	var report := {"engine":Engine.get_version_info().string,"visible":visible,"matched":verified,"probes":counts,"interference":misses,"deck_road_header_south_north":levels}
	FileAccess.open(directory+"/verification.json",FileAccess.WRITE).store_string(JSON.stringify(report,"  "))
	print(JSON.stringify(report))
	quit(int(not misses.is_empty()))
