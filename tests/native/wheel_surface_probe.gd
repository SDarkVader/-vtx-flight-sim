extends SceneTree
## Measure the lowest imported tread vertices against the actual draped road triangles.
const World = preload("res://world/meridian_world.gd")
const Phantom = preload("res://flight/phantom_view.gd")
func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var folder := OS.get_cmdline_user_args()[0]
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("terrain.json")))
	var samples: Array = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("positions.json")))
	data.displayed_world_sha256 = samples[0].world_sha256
	var city := World.new()
	root.add_child(city)
	city.detailed_city = true
	var air := Phantom.new()
	root.add_child(air)
	var camera := Camera3D.new()
	root.add_child(camera)
	if not city.build(data):
		push_error("Cannot build surveyed terrain")
		quit(1)
		return
	var roads := {}
	for label in ["Meridian Avenue surveyed pavement", "Meridian streets draped on surveyed terrain", "Surveyed streets and bridges", "Runway 08-26", "Meridian Avenue surveyed markings","Meridian junction-clipped markings"]:
		var road := city.find_child(label,true,false) as MeshInstance3D
		if road != null:
			roads[label] = road.mesh.get_faces()
	print("Measured surfaces ",roads.keys())
	var failures := 0
	var measured := 0
	for sample: Dictionary in samples:
		air.update_from_view(sample,0.0)
		var tyres := air.find_children("*CLOSED_TYRE","MeshInstance3D",true,false)
		if not air.pose_ready or tyres.size()!=4:
			push_error("Missing measured wheel poses")
			quit(1)
			return
		var gaps := []
		for tyre: MeshInstance3D in tyres:
			var bottom := Vector3.INF
			for v in tyre.mesh.get_faces():
				var p: Vector3 = tyre.global_transform * v
				if p.y < bottom.y:
					bottom = p
			var top: float = city._height_at(Vector2(bottom.x,-bottom.z))
			var layer := "terrain"
			for label in roads:
				var faces: PackedVector3Array = roads[label]
				for j in range(0,faces.size(),3):
					if absf(faces[j].z-bottom.z)>100.0:
						continue
					var hit: Variant = Geometry3D.ray_intersects_triangle(bottom+Vector3.UP,Vector3.DOWN,faces[j],faces[j+1],faces[j+2])
					if hit != null and hit.y>top:
						top = hit.y
						layer = label
			var gap := bottom.y-top
			gaps.append([snappedf(gap,0.0001),layer])
			if gap < -0.01 or gap > 0.04:
				failures += 1
			measured += 1
		print(sample.xy," ",gaps)
		if sample.xy[1] == 1680:
			camera.position = air.global_position + Vector3(7,1,4)
			camera.look_at(air.global_position)
			if DisplayServer.get_name() != "headless":
				for i in 6:
					await RenderingServer.frame_post_draw
				root.get_texture().get_image().save_png(folder.path_join("road-contact.png"))
	print("Treads ",measured," outside tolerance ",failures)
	quit(1 if failures or measured < 36 or roads.size()<4 else 0)
