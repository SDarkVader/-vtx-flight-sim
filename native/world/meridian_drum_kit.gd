extends "res://world/meridian_service_kit.gd"
## Vertical drum cladding. A continuous shoe at the centre follows the
## cylinder tangent. Local +Z is outward, Y is up. Repeat every eight metres.


func mesh(variant: int) -> ArrayMesh:
	_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tool.set_uv(Vector2.ZERO)
	var pipe := []
	for i in 6:
		pipe.append(Vector2.from_angle(i*TAU/6.))
	match variant:
		0: _paired_headers(pipe)
		1: _rising_return(pipe)
		_: return null
	_tool.index()
	return _tool.commit()


# Reuse the rail cuts to fit a narrow luminous strip on its front flange.
# The rail sits clear of the pipework and passes through the central spine.
func _rib(line: Array, finish: Color, lens: Color) -> void:
	_sweep(line,-.158,.238,.368,finish)
	_tool.set_color(lens)
	var a := Vector3.ZERO
	var b := Vector3.ZERO
	for i in line.size():
		var tangent: Vector2 = (line[mini(i+1,line.size()-1)] - line[maxi(i-1,0)]).normalized()
		var axis := Vector3(-tangent.y,tangent.x,0.)*.032
		var p := Vector3(line[i].x,line[i].y,.036)
		if i > 0:
			_triangle(a,b,p+axis)
			_triangle(a,p+axis,p-axis)
		a = p-axis
		b = p+axis


func _paired_headers(pipe: Array) -> void:
	# Twin copper risers return into a central steel column.
	_box(0.,0.,-.47,.87,7.98,.72,IRON)
	_box(0.,0.,-.104,.20,7.88,.052,ALLOY)
	for side: float in [-1.,1.]:
		_sweep([Vector2(.32*side,-3.57),Vector2(.82*side,-3.57),
			Vector2(1.09*side,-3.29),Vector2(1.09*side,3.29),
			Vector2(.82*side,3.57),Vector2(.32*side,3.57)],-.484,.286,.286,COPPER,pipe)
		for y in [.67,2.64]:
			_rib([Vector2(-1.45,(y+.48)*side),Vector2(-1.14,(y+.16)*side),
				Vector2(-.78,(y+.03)*side),Vector2(0.,y*side),
				Vector2(.78,(y+.03)*side),Vector2(1.14,(y+.16)*side),
				Vector2(1.45,(y+.48)*side)],ALLOY if y > 1. else PLATE,ICE if y > 1. else WORK)


func _rising_return(pipe: Array) -> void:
	# Offset twin feeds and a larger cold return on the opposite side.
	_box(0.,0.,-.50,1.18,7.98,.66,PLATE)
	for x in [-1.24,-.87]:
		_sweep([Vector2(x,-3.73),Vector2(x,3.73)],-.458,.228,.228,ALLOY,pipe)
	_sweep([Vector2(.41,-3.52),Vector2(.87,-3.52),
		Vector2(1.13,-3.15),Vector2(1.13,3.15),
		Vector2(.87,3.52),Vector2(.41,3.52)],-.493,.353,.353,GLASS,pipe)
	for side: float in [-1.,1.]:
		_box(-.72,side*3.70,-.453,1.44,.32,.49,IRON)
		_box(-.90,side*3.70,-.194,.76,.075,.052,WORK)
		var h := side*2.18
		_rib([Vector2(-1.45,h-.72),Vector2(-1.14,h-.41),Vector2(-.86,h-.22),
			Vector2(-.48,h-.08),Vector2(0.,h),Vector2(.45,h+.10),
			Vector2(.86,h+.28),Vector2(1.21,h+.57),Vector2(1.44,h+.91)],COPPER,WORK)
	_box(0.,0.,-.147,1.30,2.36,.23,IRON)
	for i in 4:
		_box(0.,i*.51-.765,-.005,1.06,.145,.086,ICE if i == 3 else ALLOY)
