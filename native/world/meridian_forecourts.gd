extends RefCounted
## All shop fittings stay inside the shopfront cut, the flat inlays follow
## the same surveyed grade as the walking route, and poles reuse their posts.
const METAL := preload("res://world/meridian_fittings.gdshader")
const STONE := preload("res://world/meridian_forecourt.gdshader")
const PAVING := preload("res://world/surface_textures/meridian-paving.webp")
const LINDEN := preload("res://world/planting_assets/meridian-linden.webp")
const WARM := Color(1.0,0.48,0.17)
const COOL := Color(0.40,0.79,1.0)


static func _instances(parent: Node3D, label: String, mesh: Mesh, count: int) -> MultiMesh:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = true
	batch.mesh = mesh
	batch.instance_count = count
	var actor := MultiMeshInstance3D.new()
	actor.name = label
	actor.multimesh = batch
	actor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(actor)
	return batch


static func _fittings(parts: SurfaceTool) -> ArrayMesh:
	parts.index()
	var mesh := parts.commit()
	var finish := ShaderMaterial.new()
	finish.shader = METAL
	mesh.surface_set_material(0,finish)
	return mesh


# Profile measured from the original base. The old tube ended 0.20 m below
# the optical centre. Enclose that last gap with a lantern and keep the same
# 0.115 m maximum radius, including the collars and protective foot.
static func street_lantern() -> ArrayMesh:
	const PROFILE := [
		[0.000,0.114,0], [0.620,0.106,0], [0.675,0.073,1],
		[4.955,0.054,0], [5.016,0.109,1], [5.096,0.090,0],
		[5.320,0.090,2], [5.341,0.111,1], [5.4,0.111,0],
	]
	const FACETS := 6
	var parts := SurfaceTool.new()
	parts.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(1,PROFILE.size()):
		for j in FACETS:
			var a := Vector3.RIGHT.rotated(Vector3.UP,TAU*j/FACETS)
			var b := Vector3.RIGHT.rotated(Vector3.UP,TAU*(j+1)/FACETS)
			var slope := Vector3(PROFILE[i][1]-PROFILE[i-1][1],PROFILE[i][0]-PROFILE[i-1][0],0)
			var normal := ((a+b).normalized()*slope.y-Vector3.UP*slope.x).normalized()
			for index in [0,2,1, 1,2,3]:
				var band: Array = PROFILE[i-1+index/2]
				parts.set_normal(normal)
				parts.set_uv(Vector2(PROFILE[i][2],band[0]))
				parts.add_vertex((a if index%2==0 else b)*float(band[1])+Vector3.UP*(float(band[0])-2.6))
			if i==PROFILE.size()-1:
				for offset: Vector3 in [Vector3.ZERO,b,a]:
					parts.set_normal(Vector3.UP)
					parts.set_uv(Vector2.ZERO)
					parts.add_vertex(offset*0.111+Vector3.UP*2.8)
	return _fittings(parts)


static func _jamb_fixture() -> ArrayMesh:
	# A pair of shallow cast-metal sconces and split lenses. Zero on local Z
	# is the face of the opening. The original door leaves sit at -0.315 m.
	var parts := SurfaceTool.new()
	parts.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cube := BoxMesh.new().get_mesh_arrays()
	var points: PackedVector3Array = cube[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = cube[Mesh.ARRAY_NORMAL]
	for part in [
		[Vector3(0,0,-0.138),Vector3(0.066,1.92,0.190),0],
		[Vector3(0,0,-0.046),Vector3(0.079,1.80,0.039),1],
		[Vector3(0,0,-0.027),Vector3(0.042,1.68,0.031),2],
		[Vector3(0,0,-0.085),Vector3(0.085,0.040,0.156),0],
		[Vector3(0,-0.915,-0.125),Vector3(0.091,0.078,0.221),1],
		[Vector3(0,0.915,-0.125),Vector3(0.091,0.078,0.221),1]
	]:
		for i in cube[Mesh.ARRAY_INDEX]:
			parts.set_normal(normals[i])
			parts.set_uv(Vector2(part[2],0.0))
			parts.add_vertex(Vector3(part[0])+points[i]*Vector3(part[1]))
	return _fittings(parts)


static func fixture_transform(item: Dictionary, side: float) -> Transform3D:
	var anchor: Vector3 = item.origin + item.axis*side*(item.half-0.032) + Vector3.UP*item.height*0.51
	return Transform3D(Basis(item.axis,Vector3.UP,item.front),anchor)


static func build(layer: Node3D, frontages: Dictionary, trees: Array, sheet: RefCounted,
		street_lamps: Dictionary = {}) -> Dictionary:
	if frontages.is_empty():
		return {}
	var fixtures := _instances(layer,"Recessed shop lights",_jamb_fixture(),frontages.size()*2)
	var slot := 0
	for item: Dictionary in frontages.values():
		var axis: Vector3 = item.axis
		var front: Vector3 = item.front
		var base: Vector3 = item.origin
		var span: Vector2 = item.span
		var half := minf(24.0,minf(-span.x,span.y)-0.04)
		var cool := int(item.seed*149.0)%4 == 0
		for sign_value: float in [-1.0,1.0]:
			fixtures.set_instance_transform(slot,fixture_transform(item,sign_value))
			fixtures.set_instance_color(slot,COOL if cool else WARM)
			slot += 1
		var edge := axis*half
		var reach := front*4.4
		var ink := Color(half/32.0,item.half/2.0,0.95 if cool else 0.1,item.seed)
		var corners: Array[Vector3] = [base-edge,base-edge+reach,base+edge+reach,base+edge]
		sheet.add_section(corners,half,0.0,4.4,ink)
	# Poles were placed by road ownership after junction clipping. Locate
	# each flush inspection cover and drainage slot from that same foot.
	# Stay behind the surveyed kerb. Skip level bridges over the terrain.
	var shoes := 0
	for fixture: Dictionary in street_lamps.values():
		if not is_inf(float(fixture.level)):
			continue
		var width := float(fixture.width)
		var margin := minf(1.26,width*0.02-0.094)
		if margin < 0.32:
			continue
		var foot: Vector3 = fixture.base
		var toward: Vector3 = fixture.inward
		var along := Vector3.UP.cross(toward)*1.62
		var inside := foot-toward*0.78
		var outside := foot+toward*margin
		var corners: Array[Vector3] = [inside-along,outside-along,outside+along,inside+along]
		sheet.add_section(corners,1.62,-0.78,margin,Color(0,margin/1.28,0.95 if fixture.cool else 0.1,1))
		shoes += 1
	var grates := 0
	for tree: Dictionary in trees:
		if not tree.has("anchor"):
			continue
		var foot := Vector3(tree.xy[0],tree.z,-tree.xy[1])
		var x := Vector3.RIGHT*0.86
		var z := Vector3.BACK*0.86
		var corners: Array[Vector3] = [foot-x-z,foot-x+z,foot+x+z,foot+x-z]
		sheet.add_section(corners,0.86,-0.86,0.86,Color(0,0,0,1))
		grates += 1
	var finish := ShaderMaterial.new()
	finish.shader = STONE
	finish.set_shader_parameter("paving",PAVING)
	var surface := MeshInstance3D.new()
	surface.mesh = sheet.make_mesh(finish)
	surface.name = "Draped stall thresholds and tree grates"
	surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	layer.add_child(surface)
	return {"lamps":slot,"frontages":frontages.size(),"grates":grates,"pole_shoes":shoes}


# The trunks already exist in the citybark16 survey. Crossed photographic
# crowns keep a continuous profile above them without covering the footway.
static func planting(parent: Node3D, trees: Array) -> bool:
	if trees.is_empty() or not trees[0].has("anchor"):
		return false
	var foliage := StandardMaterial3D.new()
	foliage.albedo_texture = LINDEN
	foliage.vertex_color_use_as_albedo = true
	foliage.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	foliage.alpha_scissor_threshold = 0.47
	foliage.cull_mode = BaseMaterial3D.CULL_DISABLED
	foliage.roughness = 0.96
	var leaves := SurfaceTool.new()
	leaves.begin(Mesh.PRIMITIVE_TRIANGLES)
	leaves.set_material(foliage)
	for i in 3:
		var along := Vector3.RIGHT.rotated(Vector3.UP,PI*i/3.0)
		var normal := along.cross(Vector3.UP)
		for p: Vector2 in [Vector2.ZERO,Vector2.DOWN,Vector2.RIGHT,Vector2.RIGHT,Vector2.DOWN,Vector2.ONE]:
			leaves.set_uv(Vector2(p.x,(1.0-p.y)*0.84))
			leaves.set_normal((normal*0.43+Vector3.UP*0.86+along*(p.x-0.5)).normalized())
			leaves.add_vertex(along*(p.x-0.5)*0.64 + Vector3.UP*(0.43+p.y*(0.57-i*0.022)))
	var crowns := _instances(parent,"Surveyed market linden crowns",leaves.commit(),trees.size())
	for i in trees.size():
		var tree: Dictionary = trees[i]
		var foot := Vector3(tree.xy[0],tree.z,-tree.xy[1])
		var height := float(tree.h)
		var axes := Basis(Vector3.UP,i*2.39996)*Basis.from_scale(Vector3.ONE*height)
		crowns.set_instance_transform(i,Transform3D(axes,foot))
		crowns.set_instance_color(i,Color(0.54,0.72,0.67).lightened(float(i%7)*0.028))
	return true
