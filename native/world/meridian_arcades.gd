extends RefCounted
## Light galleries on the two outer kerbs. Match consecutive surveyed posts only.
## All fittings are outside the running surface. No member crosses the avenue.
const SHADER := preload("res://world/meridian_arcades.gdshader")
# Northing ranges omit the cross streets. Alternate vaulted, trussed and open bays.
const BLOCKS := [
	[1420., 1630., 0, 12.5], [1732., 1915., 2, 11.],
	[2022., 2210., 1, 16.5], [2360., 2516., 0, 10.],
	[2650., 2820., 2, 16.], [2960., 3165., 1, 11.5], [3320., 3460., 0, 14.]
]
const COOL := Color(0.27, 0.61, 0.77)
const ICE := Color(0.61, 0.81, 1.)
const GOLD := Color(1., 0.52, 0.15)
const FRAME := Color(0.032, 0.047, 0.073, 0.)
const PLATE := Color(0.19, 0.223, 0.275, 0.)

var _parts := SurfaceTool.new()
var _toward := Vector3.ZERO
var _count := 0


func _member(start: Vector3, end: Vector3, width: float, depth: float, color: Color) -> void:
	var along := (end - start).normalized()
	var axis := along.cross(_toward).normalized()
	var front := axis.cross(along)
	var w := axis * (width * 0.5)
	var z := front * (depth * 0.5)
	var sides := [w + z, -w + z, -w - z, w - z]
	_parts.set_color(color)
	for i in 4:
		var a: Vector3 = sides[i]
		var b: Vector3 = sides[(i + 1) % 4]
		_parts.set_normal((a + b).normalized())
		for v: Vector3 in [start+a, start+b, end+a, end+a, start+b, end+b]:
			_parts.add_vertex(v)
	for tip in 2:
		_parts.set_normal(along if tip else -along)
		for k in ([0, 1, 2, 2, 3, 0] if tip else [0, 3, 2, 2, 1, 0]):
			_parts.add_vertex((end if tip else start) + sides[k])


func _bay(a: Vector3, b: Vector3, style: int, height: float, tone: Color) -> void:
	var head := Vector3.UP * height
	var span := b - a
	var face := _toward * 0.38
	for p: Vector3 in [a, b]:
		# Enclose the existing post, retaining its location and the entire road width.
		var ankle := p + Vector3.UP * 5.27
		var foot := p - Vector3.UP*0.075
		_member(foot, ankle, 0.72, 0.61, FRAME)
		_member(foot, p + Vector3.UP * 0.79, 1.01, 0.92, PLATE)
		_member(p + Vector3.UP * 0.85 + face, ankle + face, 0.11, 0.16, tone)
		_member(ankle, p+head, 0.53, 0.66, FRAME)
		_member(ankle + face, p+head+face, 0.17, 0.13, tone)
		_member(p+head-Vector3.UP*0.6, p+head+Vector3.UP*0.6, 1.8, 0.79, PLATE)
		_member(ankle - Vector3.UP*0.14, ankle + Vector3.UP*0.21, 0.8, 0.8, PLATE)
	if style == 0:
		# Tangent change at the haunch followed by a long flat centre span.
		var path := [Vector2(0.,0.47),Vector2(0.022,0.71),Vector2(0.062,0.87),
			Vector2(0.126,0.971),Vector2(0.21,1.),Vector2(0.79,1.),
			Vector2(0.874,0.971),Vector2(0.938,0.87),Vector2(0.978,0.71),Vector2(1.,0.47)]
		for i in range(1, path.size()):
			var lo := a + span * float(path[i-1].x) + head * float(path[i-1].y)
			var hi := a + span * float(path[i].x) + head * float(path[i].y)
			var extra := (hi-lo).normalized()*0.09
			_member(lo-extra, hi+extra, 0.83, 0.65, FRAME)
			_member(lo+face, hi+face, 0.21, 0.15, tone)
			var lip := face - Vector3.UP*0.29
			_member(lo+lip, hi+lip, 0.073, 0.12, ICE)
		_member(a+head,b+head,0.37,0.5,PLATE)
	elif style == 1:
		var girder := head - Vector3.UP*2.35
		_member(a+head,b+head,0.86,0.66,FRAME)
		_member(a+girder,b+girder,0.43,0.64,FRAME)
		for i in 12:
			var v := head if i % 2 == 0 else girder
			var u := girder if i % 2 == 0 else head
			_member(a+v+span*i/12.,a+u+span*(i+1)/12.,0.23,0.32,PLATE)
			_member(a+girder+face+span*(i+0.06)/12.,a+girder+face+span*(i+0.94)/12.,0.15,0.13,tone)
		_member(a+head+face,b+head+face,0.16,0.13,ICE)
	else:
		# Leave the view between the two swept, cantilevered ends open to the sky.
		for i in 2:
			var p := b if i else a
			var arm := span * (-0.27 if i else 0.27)
			var toe := p+head*0.58
			var end := p+head+arm
			_member(toe,end,0.52,0.53,FRAME)
			_member(p+head,end,0.42,0.68,PLATE)
			_member(p+head+face,end+face,0.19,0.12,tone)
			_member(toe+face,end+face,0.11,0.12,ICE)
	_count += 1


func build(layer: Node3D, posts: Dictionary) -> int:
	_parts.begin(Mesh.PRIMITIVE_TRIANGLES)
	for zone: Array in BLOCKS:
		for side in [-1, 1]:
			var last := Vector3.INF
			for lamp: Dictionary in posts.values():
				if not lamp.get("avenue",false) or signf(lamp.inward.x) != side or lamp.width < 70.:
					continue
				var p: Vector3 = lamp.base
				if -p.z < zone[0] or -p.z > zone[1]:
					continue
				if last.is_finite() and p.distance_to(last) < 44.:
					_toward = Vector3.UP.cross(p-last).normalized() * -float(side)
					var tone := GOLD if zone[2] == 0 else (COOL if side < 0 else ICE)
					_bay(last, p, zone[2], zone[3], tone)
					last = Vector3.INF
				else:
					last = p
	if _count:
		_parts.index()
		var actor := MeshInstance3D.new()
		actor.name = "Avenue kerb light galleries"
		actor.mesh = _parts.commit()
		actor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var finish := ShaderMaterial.new()
		finish.shader = SHADER
		actor.material_override = finish
		layer.add_child(actor)
	return _count
