extends RefCounted
## Façade ventilation cassette, metres, +Z faces the street.
## Rotate only UV.x = 1 about the local shaft before the instance transform.
## Vertex RGB is linear. Alpha selects metal, accent strip or task lighting.
const INK := Color(.018,.029,.044,0.)
const STEEL := Color(.095,.14,.19,0.)
const ALLOY := Color(.37,.46,.53,0.)
const BRONZE := Color(.69,.225,.046,0.)
const GLACIER := Color(.043,.76,1.,.5)
const COPPER := Color(1.,.36,.052,.5)
const WORK := Color(1.,.69,.34,1.)
const SEGMENTS := 40
var _st := SurfaceTool.new()


static func _radial(angle: float) -> Vector3:
	return Vector3(cos(angle),sin(angle),0.)


# Lathe section from the outer shell towards the throat. Keep normals
# continuous around the ring and leave a crisp break at each machined step.
func _ring(profile: Array, count: int, origin := Vector3.ZERO) -> void:
	for k in range(1,profile.size()):
		var a: Vector2 = profile[k-1][0]
		var b: Vector2 = profile[k][0]
		var slope := Vector2(b.y-a.y,a.x-b.x).normalized()
		_st.set_color(profile[k][1])
		for i in count:
			var v := _radial(TAU*i/count)
			var w := _radial(TAU*((i+1)%count)/count)
			for j in [0,1,2,0,2,3]:
				var axis := v if j < 2 else w
				var cut := b if j == 1 or j == 2 else a
				_st.set_normal(axis*slope.x+Vector3.BACK*slope.y)
				_st.add_vertex(origin+axis*cut.x+Vector3.BACK*cut.y)


func _cap(origin: Vector3, radius: float, count: int, tint: Color) -> void:
	_st.set_color(tint)
	_st.set_normal(Vector3.BACK)
	for i in count:
		_st.add_vertex(origin)
		_st.add_vertex(origin + _radial(TAU*((i+1)%count)/count)*radius)
		_st.add_vertex(origin + _radial(TAU*i/count)*radius)


func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, tint: Color) -> void:
	_st.set_color(tint)
	_st.set_normal((d-a).cross(b-a).normalized())
	for p in [a,b,c,a,c,d]:
		_st.add_vertex(p)


# Four stations form an open-backed rolled airfoil. Make the pitch at
# the hub steeper than at the tip. Keep the painted tips clear of the liner.
func _blades(swept: bool) -> void:
	var count := 7 if swept else 11
	var hand := 1. if swept else -1.
	_st.set_uv(Vector2.RIGHT)
	for i in count:
		var prior: Array[Vector3] = []
		for j in 4:
			var radius: float = [.58,2.11,3.42,3.66][j]
			var span := (radius-.58)/3.08
			var skew := .66*span*span if swept else .34*span
			var centre := TAU*i/count+hand*skew
			var chord := (TAU/count)*lerpf(.37,.21,span)
			var section: Array[Vector3] = []
			for edge: float in [-1.,.24,1.]:
				var d := _radial(centre+edge*chord)
				var pitch := hand*edge*lerpf(.235,.119,span)
				var crown := .136 if edge == .24 else 0.
				section.append(d*radius + Vector3.BACK*(-.955+pitch+crown))
			if j > 0:
				var tip := BRONZE if swept else ALLOY
				_quad(prior[0],prior[1],section[1],section[0],tip if j == 3 else STEEL)
				_quad(prior[1],prior[2],section[2],section[1],tip if j == 3 else ALLOY)
			prior = section
	_st.set_uv(Vector2.ZERO)


# The fixed motor support has two folded edges and a narrow inlaid strip.
func _stator(angle: float, tint: Color) -> void:
	var r := _radial(angle)
	var t := _radial(angle+PI*.5)
	var start := r*.72 + Vector3.BACK*(-.29)
	var end := r*3.93 + Vector3.BACK*(-.29)
	var a := start-t*.135
	var b := start+t*.135
	var c := end+t*.215
	var d := end-t*.215
	var fold := Vector3.FORWARD*.175
	_quad(a,b,c,d,STEEL)
	_quad(b,b+fold,c+fold,c,ALLOY)
	_quad(a,d,d+fold,a+fold,INK)
	var p := start+r*.32+Vector3.BACK*.012
	var q := end-r*.52+Vector3.BACK*.012
	_quad(p-t*.032,p+t*.032,q+t*.032,q-t*.032,tint)


func mesh(variant: int) -> ArrayMesh:
	var swept := variant % 2 == 0
	var seam := GLACIER if swept else COPPER
	_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_st.set_uv(Vector2.ZERO)
	_cap(Vector3.BACK*(-1.54),4.94,SEGMENTS,INK)
	_ring([
		[Vector2(4.94,-1.54),INK],
		[Vector2(4.94,-.42),STEEL],
		[Vector2(4.81,-.14),ALLOY],
		[Vector2(4.76,-.096),seam],
		[Vector2(4.67,-.045),STEEL],
		[Vector2(4.27,-.045),INK],
		[Vector2(4.17,.038),ALLOY],
		[Vector2(4.06,.038),STEEL],
		[Vector2(3.89,-.086),seam if swept else ALLOY],
		[Vector2(3.76,-.37),STEEL],
		[Vector2(3.76,-.54),COPPER if swept else GLACIER],
		[Vector2(3.76,-1.54),INK]
	],SEGMENTS)
	for i in 10:
		var mount := _radial(TAU*(i+.5)/10.)*4.46
		_ring([[Vector2(.123,-.061),INK],[Vector2(.105,.077),STEEL]],6,mount)
		_cap(mount+Vector3.BACK*.077,.105,6,ALLOY)
	_blades(swept)
	var spokes := 3 if swept else 4
	for i in spokes:
		_stator(TAU*i/spokes+(.5*PI if swept else .25*PI),WORK if swept else GLACIER)
	_ring([
		[Vector2(.88,-1.46),INK],
		[Vector2(.88,-.24),STEEL],
		[Vector2(.77,-.106),ALLOY],
		[Vector2(.69,-.106),WORK],
		[Vector2(.54,-.106),INK],
		[Vector2(.44,.047),BRONZE if swept else STEEL],
		[Vector2(.32,.098),ALLOY]
	],20)
	_cap(Vector3.BACK*.098,.32,20,INK)
	_st.index()
	return _st.commit()
