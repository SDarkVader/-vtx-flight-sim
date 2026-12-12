extends Node3D
## The surveyed case supports two pairs of bogies per end. All working
## dimensions below are in metres, in the local axial/radial/tangent frame.
## The rollers follow the room axle. No contact or door state is authored here.

const Exterior = preload("res://world/vaderland_iris_exterior.gd")
const M = Exterior.Finish
const TRACK := 14.23
const RATIO := 19.0
const ROLLER := TRACK / RATIO
const OFFSET := TRACK + ROLLER
const SPREAD := 0.066
const HEADINGS := [76.0, 104.0, 243.0, 297.0]

var _rests: Array[Transform3D] = []
var _drums: MultiMesh

class Casting:
	var shell := Exterior.Geometry.new()
	var frame := Transform3D.IDENTITY

	func vertex(r: float, d: float, theta: float) -> Vector3:
		return frame * Vector3(d, r*cos(theta), r*sin(theta))

	func tri(a: Vector3, b: Vector3, c: Vector3, finish: int) -> void:
		shell.triangle(a, b, c, Vector3.ZERO, Vector3.ZERO, finish)

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, finish: int) -> void:
		tri(a, b, c, finish)
		tri(c, d, a, finish)

	# Turn an axial section. Sectors also close at each end for open spokes.
	func turn(profile: Array, n: int, start := 0.0, arc := TAU, rake := 0.0) -> void:
		var last := PackedVector3Array()
		for i in n+1:
			var pts := PackedVector3Array()
			for line: Array in profile:
				pts.append(vertex(line[0],line[1],start+arc*i/n+rake*line[0]))
			if i > 0:
				for j in range(1,pts.size()):
					quad(last[j-1],pts[j-1],pts[j],last[j],profile[j][2])
			if arc < TAU and (i == 0 or i == n):
				for j in range(2,pts.size()-1):
					tri(pts[0],pts[j-1],pts[j],M.RETURN)
			last = pts

	# Forged bracket with a sloping front, inset sides and a wider rear foot.
	func bracket(rows: Array, finish: int) -> void:
		var last := PackedVector3Array()
		for row: Array in rows:
			var pts := PackedVector3Array()
			for yz in [Vector2(-1,-1),Vector2(1,-1),Vector2(1,1),Vector2(-1,1)]:
				pts.append(frame * Vector3(row[0],row[1]+yz.x*row[2],yz.y*row[3]))
			if last.is_empty():
				quad(pts[3],pts[2],pts[1],pts[0],M.RETURN)
			else:
				for k in 4:
					quad(last[k-1],pts[k-1],pts[k],last[k],finish if k%2 == 0 else M.RETURN)
			last = pts
		quad(last[0],last[1],last[2],last[3],finish)

	func drum() -> void:
		# Hardened tread, recessed web and inner hub, one visible counterweight.
		turn([[0.566,0.185],[0.695,0.185,M.RETURN],[ROLLER,0.228,M.SATIN],
			[ROLLER,0.361,M.SATIN],[0.712,0.41,M.SATIN],[0.704,0.49,M.RETURN],
			[0.673,0.517,M.SATIN],[0.6,0.517,M.SATIN],[0.557,0.474,M.RETURN],
			[0.557,0.26,M.GASKET],[0.566,0.185,M.RETURN]],48)
		turn([[0.131,0.21],[0.268,0.21,M.RETURN],[0.281,0.4,M.RETURN],
			[0.236,0.548,M.SATIN],[0.131,0.548,M.GASKET],[0.131,0.21,M.RETURN]],28)
		for i in 5:
			turn([[0.229,0.252],[0.59,0.252,M.RETURN],[0.59,0.442,M.RETURN],
				[0.24,0.458,M.COPPER if i==0 else M.SATIN],[0.229,0.252,M.RETURN]],
				3,i*TAU/5.0,0.34,0.62)

	func saddle() -> void:
		# The pin runs through the wheel into the load side of the case.
		turn([[0.0,-0.064],[0.12,-0.064,M.RETURN],[0.12,0.615,M.RETURN],
			[0.207,0.615,M.GASKET],[0.23,0.71,M.SATIN],[0.178,0.806,M.SATIN],
			[0.103,0.806,M.COPPER],[0.103,0.752,M.RETURN],[0.0,0.752,M.GASKET]],20)
		bracket([[-0.068,1.148,0.458,0.521],[0.208,1.148,0.458,0.521],
			[0.535,1.084,0.284,0.381],[0.854,1.031,0.21,0.244]],M.RETURN)
		bracket([[0.571,0.522,0.642,0.198],[0.76,0.522,0.642,0.198],
			[0.831,0.63,0.463,0.115]],M.COPPER)
		turn([[0.0,0.773],[0.143,0.773,M.RETURN],[0.143,0.866,M.SATIN],
			[0.099,0.907,M.SATIN],[0.055,0.907,M.RETURN],[0.055,0.866,M.RETURN],
			[0.0,0.866,M.GASKET]],6)

func build(annex: Dictionary, metal: ShaderMaterial) -> bool:
	if _drums != null or not is_equal_approx(annex.get("outside_diameter_m",0.0),30.8):
		return false
	name = "Iris traction assemblies"
	position = Exterior._to_scene(annex.center)
	var casting := Casting.new()
	var roller := Casting.new()
	roller.drum()
	for door: Dictionary in annex.doors:
		var hub := Exterior._to_scene(door.center) - position
		var face := signf(hub.x)
		var flip := Basis(Vector3.UP,PI) if face < 0.0 else Basis.IDENTITY
		for degrees: float in HEADINGS:
			var angle := deg_to_rad(degrees) - PI/2.0
			var datum := hub + Vector3.RIGHT * (face*0.96)
			var plane := Basis(Vector3.RIGHT,angle)
			casting.frame = Transform3D(plane*flip,datum+plane.y*OFFSET)
			casting.bracket([[0.08,1.13,0.213,1.234],[0.493,1.13,0.213,1.234],
				[0.617,1.13,0.139,1.169]],M.SATIN)
			for delta: float in [-SPREAD,SPREAD]:
				var wheel := Basis(Vector3.RIGHT,angle+delta)
				casting.frame = Transform3D(wheel*flip,datum+wheel.y*OFFSET)
				_rests.append(casting.frame)
				casting.saddle()
	Exterior._attach(casting.shell,metal,"Cast rockers and axle pins",self)
	_drums = MultiMesh.new()
	_drums.transform_format = MultiMesh.TRANSFORM_3D
	_drums.mesh = roller.shell.mesh(metal)
	_drums.instance_count = _rests.size()
	set_axle(0.0)
	var wheels := MultiMeshInstance3D.new()
	wheels.name = "Counter-rotating traction rollers"
	wheels.multimesh = _drums
	wheels.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(wheels)
	return true

func set_axle(angle: float) -> void:
	if not is_finite(angle):
		return
	# External contact reverses angular velocity. An integral ratio keeps
	# the bogies continuous at the office's 12 s clock wrap and on seeks.
	var spin := Basis(Vector3.RIGHT, -RATIO * angle)
	for i in _rests.size():
		var rest := _rests[i]
		_drums.set_instance_transform(i, Transform3D(spin * rest.basis,rest.origin))
