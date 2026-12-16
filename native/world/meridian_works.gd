extends RefCounted
## R08 peripheral architecture. Local +Z faces the street, +Y is vertical.
## Use the same walls as the landable boxes. Keep equipment behind their faces.
const SERVICES = preload("res://world/meridian_service_kit.gd")
const COOLING = preload("res://world/meridian_turbine.gd")
const SHADER = preload("res://world/meridian_works.gdshader")
const TILE := 480.
var banks := {}
var parcels := {}
var fixtures: Array[Vector2] = []
var quantities := [0,0,0,0,0,0,0,0,0,0,0,0]
var _heights: Callable


func _init(terrain: Callable) -> void:
	_heights = terrain


static func peripheral(p: Vector3) -> bool:
	return Vector2(p.x/1530., (p.z+2430.)/1380.).length() > .94


func _put(kind: int, frame: Transform3D, seed: int) -> void:
	var key := Vector3i(floori(frame.origin.x/TILE),floori(frame.origin.z/TILE),kind)
	if not banks.has(key):
		banks[key] = []
	banks[key].append([frame,Color(float(seed%113)/113.,float(seed%7)/6.,float(seed%31)/31.,1.)])
	quantities[kind] += 1


# The caller folds the glass curtain behind this equipment by the returned
# distance. Bearing corners, roof extents and the other occupied bays stay put.
func bay(id: String, side: int, centre: Vector3, plane: Vector3, normal: Vector3, pane: Array) -> float:
	if not peripheral(centre) or not id.begins_with("ward-"):
		return 0.
	var podium := id.right(1).is_valid_int()
	if not podium and not id.ends_with("-body"):
		return 0.
	var parcel := id.trim_suffix("-body")
	var seed := parcel.hash()
	var first := (seed/13 + (1 if podium else 0)) % 4
	if side != first and side != (first + 1 + (seed%2))%4:
		return 0.
	if normal.z > .9 and podium and preload("res://world/meridian_hill_walks.gd").THRESHOLDS.has(parcel):
		return 0.
	var across := Vector3.UP.cross(normal)
	var tangent := Basis(across,Vector3.UP,normal)
	var limit := absf((plane-centre).dot(across))-2.12
	var left := maxf(-limit,maxf(across.dot(pane[0]-centre),across.dot(pane[3]-centre)))+.36
	var right := minf(limit,minf(across.dot(pane[1]-centre),across.dot(pane[2]-centre)))-.36
	var clear := right-left
	var bottom: float = pane[0].y+.14
	var top: float = pane[2].y-.16
	var datum := centre + normal * (plane-centre).dot(normal)
	if podium:
		var steps := maxi(1,ceili(clear/1.5))
		for j in steps+1:
			for inset in [.05,2.1]:
				var edge := datum+across*lerpf(left,right,float(j)/steps)-normal*float(inset)
				bottom = maxf(bottom,float(_heights.call(Vector2(edge.x,-edge.z)))+.19)
	var rise := top-bottom
	if rise<2.8 or clear<7.:
		return 0.
	var key := seed + 73*side + (0 if podium else 233)
	var industrial := centre.x < -1000. or -centre.z>3950.
	var lower := [0,1,2,3,0,2,3,1,8,9]
	var upper := [8,9,3,8,1,9,8,3,9,8]
	var pick := (key*71+key/19)%10
	var variant: int = lower[pick] if podium else upper[pick]
	if not podium and (pick < (4 if industrial else 1) or (parcel=="ward-00-01-1" and normal.z>.9)):
		variant = 4+key%2
	var rotor := variant==4 or variant==5
	var width := 10. if rotor else 12.
	var height := 10. if rotor else 8.
	var scale_y := minf(rise/height,1.34)
	var scale_x := minf(clear/width*.92,scale_y*(1. if rotor else 1.33))
	if rotor:
		scale_y=scale_x
	var depth := minf(.92,scale_y)
	var margin := (width+.78)*scale_x
	var count := mini(floori(clear/margin),2 if key%3 else 3)
	if count<1:
		return 0.
	var free := clear-count*margin
	var start := left+free*(.18+.16*(key%5))+.5*margin
	var level := bottom + (rise-height*scale_y)*(.38 if podium else .6) + height*scale_y*.5
	var base := datum+Vector3.UP*(level-centre.y)-normal*.16
	for i in count:
		var p := base+across*(start+i*margin)
		var unit := variant
		if i>0 and not rotor and key%3!=0:
			unit=lower[(pick+i*3)%10] if podium else upper[(pick+i*3)%10]
		_put(unit,Transform3D(tangent*Basis.from_scale(Vector3(scale_x,scale_y,depth)),p),key+i)
		# The black cassette connects the rear pads to the inset wall.
		_put(6,Transform3D(tangent*Basis.from_scale(Vector3(width*scale_x,height*scale_y,1.96-depth*1.485)),p-normal*(1.96+depth*1.485)*.5),key)
		if podium:
			fixtures.append(Vector2(p.x+normal.x*2.8,-p.z-normal.z*2.8))
	parcels[parcel]=true
	return 2.08


func collar(id: String, centre: Vector3, half: Array) -> void:
	if not peripheral(centre) or not id.begins_with("ward-") or not id.right(1).is_valid_int():
		return
	var seed := id.hash()
	var radius := float(half[0])
	var height := 2.*float(half[2])
	var level := centre+Vector3.UP*(height*.5-.94)
	var segments := 32
	for i in segments:
		var theta := TAU*(float(i)+.5)/segments
		var outward := Vector3(cos(theta),0.,sin(theta))
		var width := 2.*radius*sin(PI/segments)
		var frame := Basis(Vector3.UP.cross(outward),Vector3.UP,outward)
		_put(7,Transform3D(frame*Basis.from_scale(Vector3(width*.98,.8,1.)),level+outward*(radius*cos(PI/segments)-.17)),seed+i)
		var spacing := 4 if seed%3==0 else 8
		if height>5.5 and (i+seed)%spacing==0:
			var shoe := centre+outward*(radius*cos(PI/segments)-.17)
			var top := centre.y+height*.5-1.68
			var base := centre.y-height*.5+.47
			var scale_x := minf(1.,width/3.25)
			for s in [-1.55,0.,1.55]:
				for t in [0.,.83]:
					var p := shoe+frame.x*float(s)*scale_x-outward*float(t)
					base=maxf(base,float(_heights.call(Vector2(p.x,-p.z)))+.14)
			if top-base<1.:
				continue
			shoe.y = (top+base)*.5
			var size := Vector3(scale_x,(top-base)/8.,1.)
			_put(10+((seed+i/spacing)%2),Transform3D(frame*Basis.from_scale(size),shoe),seed+i)
			fixtures.append(Vector2(shoe.x+outward.x*2.8,-shoe.z-outward.z*2.8))
	parcels[id]=true


func build(layer: Node3D) -> Dictionary:
	var meshes := []
	var material := ShaderMaterial.new()
	material.shader=SHADER
	material.set_shader_parameter("alloy",preload("res://world/facade_textures/airfield-service-alloy-base.webp"))
	material.set_shader_parameter("rooms",preload("res://world/facade_textures/meridian-lounge.webp"))
	material.set_shader_parameter("reflectors",preload("res://world/facade_textures/avenue-reflection-night.webp"))
	for i in 4:
		meshes.append(SERVICES.new().mesh(i))
	for i in 2:
		meshes.append(COOLING.new().mesh(i))
	meshes.append(_frame(false))
	meshes.append(_frame(true))
	for i in 2:
		meshes.append(SERVICES.new().mesh(4+i))
	for i in 2:
		meshes.append(preload("res://world/meridian_drum_kit.gd").new().mesh(i))
	for mesh: ArrayMesh in meshes:
		mesh.surface_set_material(0,material)
	for key: Vector3i in banks:
		var values: Array = banks[key]
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.use_custom_data = true
		batch.mesh = meshes[key.z]
		batch.instance_count = values.size()
		for j in values.size():
			batch.set_instance_transform(j,values[j][0])
			batch.set_instance_custom_data(j,values[j][1])
		var node := MultiMeshInstance3D.new()
		node.name = "Ward equipment %s" % key
		node.multimesh = batch
		node.visibility_range_end = 805.
		node.visibility_range_end_margin = 45.
		node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		layer.add_child(node)
	return {"parcels":parcels.size(),"parts":quantities,"banks":banks.size(),"spill":fixtures.size()}


static func _frame(ring: bool) -> ArrayMesh:
	var parts := SurfaceTool.new()
	parts.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cube := BoxMesh.new().get_mesh_arrays()
	parts.set_uv(Vector2.ZERO)
	var pieces := [[Vector3.ZERO,Vector3.ONE,Color(.012,.028,.054,0.)]]
	for edge in [-.48,.48]:
		pieces.append([Vector3(edge,0,.46),Vector3(.037,1.,.48),Color(.135,.21,.29,0.)])
		pieces.append([Vector3(edge,.29,.72),Vector3(.011,.31,.04),Color(.12,.64,1.,.5)])
		for i in 4:
			pieces.append([Vector3(edge,i*.135-.42,.72),Vector3(.032,.03,.08),Color(.56,.59,.65,0.)])
	if ring:
		pieces = [
			[Vector3.ZERO,Vector3(1.,1.,.23),Color(.026,.055,.085,0.)],
			[Vector3(0,.32,.13),Vector3(1.,.16,.14),Color(.32,.39,.49,0.)],
			[Vector3(0,-.22,.12),Vector3(.91,.11,.035),Color(.14,.71,1.,.5)],
			[Vector3(.39,.07,.13),Vector3(.08,.12,.04),Color(1.,.46,.085,1.)]]
	for part in pieces:
		parts.set_color(part[2])
		for i in cube[Mesh.ARRAY_INDEX]:
			parts.set_normal(cube[Mesh.ARRAY_NORMAL][i])
			parts.add_vertex(part[0]+cube[Mesh.ARRAY_VERTEX][i]*part[1])
	parts.index()
	return parts.commit()

