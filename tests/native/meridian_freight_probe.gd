extends SceneTree
## Read the public checkpoint frames and original paired freight arrays.
const Freight := preload("res://benchmark/freight_review.gd")


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var args := OS.get_cmdline_user_args()
	var survey: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var stops: Array = survey if survey is Array else survey.vaderland.meridian_alpine.checkpoints
	var depot := Freight.new()
	root.add_child(depot)
	if not depot.read_model("res://world/freight01",true,false) or not depot.mount_copies(stops):
		quit(2)
		return
	var tiles := Node3D.new()
	tiles.add_child(Node3D.new())
	if not depot.seat(tiles,true):
		quit(3)
		return
	tiles.free()
	var count := 0
	var shared := 0
	var ribs := 0
	var invalid := 0
	var error := 0.
	var unique := {}
	depot.light(false)
	depot.light(true)
	for old in depot._old_ground:
		if old.visible:
			invalid += 1
	for i in depot._towers.size():
		var tower: Node3D = depot._towers[i]
		var p: Array = stops[i+1].center
		var target := Vector3(p[0],p[2],-float(p[1]))
		error = maxf(error,tower.to_global(Vector3(0,0,-7.5)).distance_to(target))
		for piece: MeshInstance3D in tower.get_children():
			if piece.name in ["Folded cooling fins","Recessed light pipes"]:
				for vertex: Vector3 in piece.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
					ribs += 1
					var drop := 19.73-.78*absf(vertex.x)/7.25-vertex.y
					if absf(vertex.x)>7.25 or -vertex.z<1.42 or -vertex.z>18.56 or drop<0. or drop>.33:
						invalid += 1
				if piece.name=="Recessed light pipes":
					unique[piece.material_override.emission] = true
			else:
				var original := depot.get_node(NodePath(str(piece.name))) as MeshInstance3D
				if original == null or piece.mesh.get_surface_count()!=original.mesh.get_surface_count():
					invalid += 1
					continue
				if piece.mesh == original.mesh:
					shared += 1
				elif piece.name!="Wing walls and expansion shoes" or piece.mesh!=depot._straight_shoe:
					invalid += 1
				count += 1
	print("F01 ", JSON.stringify({"tower_count":depot._towers.size(),"original_fittings":count,
		"shared_mesh_instances":shared,"placement_error_m":error,"rib_vertices":ribs,
		"colours":unique.size(),"invalid":invalid}))
	depot.free()
	quit(0 if count==176 and shared==172 and unique.size()==4 and ribs>0 and invalid==0 and error<.002 else 4)
