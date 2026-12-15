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
	# A rolled shoulder on each side carries the same two optical channels
	# as the entrance. Span and rise adapt to each pair of surveyed posts.
	var reach := [.21,.16,.32][style] as float
	var drop := [.52,.32,.41][style] as float
	for side in 2:
		var p := a if side == 0 else b
		var arm := (b-a if side==0 else a-b)*reach
		var previous := p+head*(1.-drop)
		for i in range(1,11):
			var angle := PI*.05*i
			var end := p+arm*(1.-cos(angle))+head*(1.-drop+drop*sin(angle))
			var up := (arm.normalized() * -cos(angle-.025*PI) + Vector3.UP*sin(angle-.025*PI)).normalized()
			_channel(previous,end,up,tone)
			previous = end
		if style == 2:
			# The upper chord bears a free end, leaving a clear patch of sky.
			_member(p+head,previous,.39,.59,PLATE)
			_member(previous,previous+arm*.19,.46,.6,FRAME)
			_member(previous+face,previous+face+arm*.19,.1,.10,GOLD)
	if style != 2:
		var l := a+span*reach+head
		var r := b-span*reach+head
		_channel(l,r,Vector3.UP,tone)
		var sill := head-Vector3.UP*1.85
		if style == 1:
			_member(a+sill,b+sill,.41,.57,FRAME)
			for i in range(2,10):
				var v := head if i%2 == 0 else sill
				var u := sill if i%2 == 0 else head
				_member(a+v+span*i/12.,a+u+span*(i+1)/12.,.20,.3,PLATE)
			_member(a+sill+face,b+sill+face,.12,.11,GOLD)
	_count += 1


func _channel(a: Vector3, b: Vector3, up: Vector3, tone: Color) -> void:
	var seam := (b-a).normalized()*.047
	var nose := _toward*.363
	_member(a-seam,b+seam,.90,.64,FRAME)
	_member(a+up*.375,b+up*.375,.136,.711,PLATE)
	for k in [0,1]:
		var lip := nose + up*(.148 if k==0 else -.174)
		_member(a+lip-seam,b+lip+seam,.117 if k==0 else .067,.094,tone if k==0 else ICE)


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
