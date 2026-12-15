extends RefCounted
## Northlight Relay above market block 24. Preserve the forty contact
## sectors, additional brass blades, lights, returns and clear aperture.
const Entrance := preload("res://world/meridian_entrance.gd")
const N := 40


static func _point(p: Array) -> Vector3:
	return Vector3(p[0], p[2], -float(p[1]))


static func _ordered(item: Dictionary, origin: Vector3, right: Vector3) -> PackedVector3Array:
	# Use the real corners, since neither the rim nor its spring is circular.
	var axis := Vector3.UP.cross(-right)
	var centre := _point(item.center)
	var t := (float(str(item.id).get_slice("-",2)) + .5)*TAU/N
	var tangent := Vector2(-sin(t),cos(t))
	var radial := Vector2(cos(t),sin(t))
	var points := PackedVector3Array()
	points.resize(8)
	for v: Array in item.vertices:
		var p := centre + _point(v)
		var d := p-origin
		var plane := Vector2(right.dot(d),d.y/1.10)
		var outer := plane.dot(radial) > 12.
		var after := plane.dot(tangent) > 0.
		var index := (2 if outer else 3) if after else (1 if outer else 0)
		points[index + (4 if axis.dot(d) < 0. else 0)] = p
	return points


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3,
		outward: Vector3, panel: int, width: float) -> void:
	var n := (b-a).cross(c-a).normalized()
	var front := n.dot(outward)>0.
	st.set_normal(n if front else -n)
	st.set_uv2(Vector2(panel, width))
	for k in ([0,2,1,0,3,2] if front else [0,1,2,0,2,3]):
		st.set_uv(Entrance.CROSS[k])
		st.add_vertex([a,b,c,d][k])


static func _sector(st: SurfaceTool, corners: PackedVector3Array, axis: Vector3, index: int) -> void:
	var length := corners[0].distance_to(corners[3])
	var inner := (corners[0]+corners[3])*.5
	var outer := (corners[1]+corners[2])*.5
	var radial := (outer-inner).normalized()
	var bearing := index in [0,1,18,19,20,21,38,39]
	for offset in [0,4]:
		var n := axis if offset == 0 else -axis
		Entrance._skin(st,{"gate":2 if bearing else 1},2,corners,length,offset,n,TAU/N)
		# Pair of inclined load webs seated inside the 470 mm central channel.
		var lo := corners[offset].lerp(corners[offset+1],.39)
		var hi := corners[offset].lerp(corners[offset+1],.59)
		var end_l := corners[offset+3].lerp(corners[offset+2],.39)
		var end_h := corners[offset+3].lerp(corners[offset+2],.59)
		for side in 2:
			var i := .045 if side == 0 else .92
			var j := .44 if side == 0 else .525
			var a := lo.lerp(end_l,i)-n*.096
			var b := lo.lerp(end_l,i+.034)-n*.096
			var c := hi.lerp(end_h,j+.034)-n*.096
			var d := hi.lerp(end_h,j)-n*.096
			var depth := n*.374
			_quad(st,a,b,c,d,n,15,.7)
			_quad(st,a,a-depth,d-depth,d,a-b,15,.7)
			_quad(st,b,c,c-depth,b-depth,b-a,15,.7)
	# A recessed double light down the barrel, visible to both approaches.
	_quad(st,corners[0],corners[4],corners[7],corners[3],-radial,14,length)
	_quad(st,corners[1],corners[5],corners[6],corners[2],radial,24,length)


static func _support(st: SurfaceTool, item: Dictionary, axis: Vector3) -> void:
	var centre := _point(item.center)
	var points := PackedVector3Array()
	for v: Array in item.vertices:
		points.append(centre+_point(v))
	for face: Array in item.faces:
		var a := points[int(face[0])]
		var b := points[int(face[1])]
		var c := points[int(face[2])]
		var n := (b-a).cross(c-a).normalized()
		# Project the same continuous light down both broad sides of the
		# splayed supports. Wrap over the folds at the bearing junction.
		var lit := absf(n.dot(axis)) > .65
		var hand := signf(centre.x-40.)
		var across := axis.cross(Vector3.UP)*hand
		var brace := str(item.id).contains("buttress")
		var bottom := centre.y-float(item.half[2])
		st.set_normal(n)
		st.set_uv2(Vector2(17 if lit else 15,2.*float(item.half[2])))
		for p: Vector3 in [a,c,b]:
			var y := (p.y-bottom)/(2.*float(item.half[2]))
			var width := 5.2 if brace else 7.4
			var slope := (-.14 if brace else .406)*(p.y-centre.y)
			st.set_uv(Vector2(.5+(across.dot(p-centre)-slope)/width,y))
			st.add_vertex(p)


static func build(parent: Node3D, obstacles: Array) -> Dictionary:
	var rims := {}
	var feet := {}
	for item: Dictionary in obstacles:
		var key := str(item.id)
		if key.begins_with("northlight-rim-"):
			rims[key] = item
		elif key.begins_with("northlight-abutment-") or key.begins_with("northlight-buttress-"):
			feet[key] = item
	if rims.size()!=N or feet.size()!=4:
		return {}
	var east := _point(rims["northlight-rim-0"].center)
	var west := _point(rims["northlight-rim-20"].center)
	var origin := (east+west)*.5
	var right := Vector3(east.x-west.x,0.,east.z-west.z).normalized()
	var axis := Vector3.UP.cross(-right)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var replaced := {}
	for i in N:
		var id := "northlight-rim-%d" % i
		_sector(st,_ordered(rims[id],origin,right),axis,i)
		replaced[id]=true
	for id: String in feet:
		_support(st,feet[id],axis)
		replaced[id]=true
	var finish := ShaderMaterial.new()
	finish.shader = Entrance.SKIN
	var node := MeshInstance3D.new()
	node.name = "Northlight Relay • sprung steel annulus"
	st.index()
	node.mesh = st.commit()
	node.material_override = finish
	parent.add_child(node)
	return replaced
