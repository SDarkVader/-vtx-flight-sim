extends RefCounted
## Road-facing high optic above the existing low pedestrian lantern.
## All dimensions in metres from the surveyed pole foot. Local +X points into the street.
const LENS := Vector3(6.5, 10.65, 0.)
const FINISH := preload("res://world/meridian_spar.gdshader")
const STEEL := Color(.058,.093,.145,0.)
const EDGE := Color(.45,.58,.68,0.)
const STRIP := Color(.075,.60,1.,.5)
const GLASS := Color(.80,.92,1.)
const BRASS := Color(1.,.43,.075)
var _tool := SurfaceTool.new()


# Sweep a rectangular section through the bend, sharing the cuts at each station.
func _rail(points: Array, thickness: float, depth: float, z: float, colour: Color) -> void:
	var previous := PackedVector3Array()
	_tool.set_color(colour)
	for i in points.size():
		var tangent: Vector2 = (points[mini(i+1,points.size()-1)] - points[maxi(i-1,0)]).normalized()
		var side := Vector3(tangent.y,-tangent.x,0.) * thickness * .5
		var flange := Vector3.BACK * depth * .5
		var p := Vector3(points[i].x,points[i].y,z)
		var ring := PackedVector3Array([p-side-flange,p+side-flange,p+side+flange,p-side+flange])
		if i > 0:
			for k in 4:
				var n := (k+1)%4
				_tool.set_normal((ring[k]-previous[k]).cross(ring[n]-ring[k]).normalized())
				for pos in [previous[k],previous[n],ring[n],previous[k],ring[n],ring[k]]:
					_tool.add_vertex(pos)
		if i == 0 or i == points.size()-1:
			_tool.set_normal(Vector3(tangent.x,tangent.y,0.) * (-1. if i==0 else 1.))
			for j in ([0,2,1,0,3,2] if i==0 else [0,1,2,0,2,3]):
				_tool.add_vertex(ring[j])
		previous = ring


func mesh() -> ArrayMesh:
	_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var spine := [Vector2(0,5.26),Vector2(0,7.25)]
	for i in range(1,8):
		var angle := PI*i/14.
		spine.append(Vector2(3.8*(1.-cos(angle)),7.25+3.8*sin(angle)))
	spine.append(Vector2(7.82,11.05))
	_rail(spine,.32,.35,0.,STEEL)
	_rail([Vector2(0,5.28),Vector2(0,5.65)],.42,.42,0.,EDGE)
	for side in [-1.,1.]:
		_rail(spine.slice(1),.075,.036,side*.18,STRIP)
	# Separate compression strut, split diffuser and a short amber end marker.
	_rail([Vector2(0,6.15),Vector2(.68,8.21),Vector2(2.35,9.95),Vector2(4.72,11.05)],.14,.21,0.,EDGE)
	_rail([Vector2(4.68,11.05),Vector2(5.18,10.90),Vector2(7.94,10.90),Vector2(8.3,11.04)],.36,.83,0.,STEEL)
	for side in [-1.,1.]:
		_rail([Vector2(5.21,10.65),Vector2(7.79,10.65)],.17,.33,side*.215,GLASS)
		_rail([Vector2(5.4,10.88),Vector2(7.83,10.88)],.096,.04,side*.425,GLASS)
	_rail([Vector2(8.,10.91),Vector2(8.32,11.04)],.19,.86,0.,BRASS)
	_tool.index()
	var result := _tool.commit()
	var material := ShaderMaterial.new()
	material.shader = FINISH
	result.surface_set_material(0,material)
	return result


static func head(foot: Vector3, inward: Vector3) -> Vector3:
	return foot + inward*LENS.x + Vector3.UP*LENS.y


func build(layer: Node3D, posts: Dictionary) -> int:
	var frames: Array[Transform3D] = []
	for post: Dictionary in posts.values():
		if not post.has("upper"):
			continue
		var axis: Vector3 = post.inward
		frames.append(Transform3D(Basis(axis,Vector3.UP,axis.cross(Vector3.UP)),post.base))
	if frames.is_empty():
		return 0
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = mesh()
	batch.instance_count = frames.size()
	for i in frames.size():
		batch.set_instance_transform(i,frames[i])
	var node := MultiMeshInstance3D.new()
	node.name = "Avenue and Exchange split lanterns"
	node.multimesh = batch
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	layer.add_child(node)
	return frames.size()
