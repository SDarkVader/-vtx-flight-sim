extends RefCounted
## Interchangeable ward service bays, 12 m wide by 8 m high. Wall pads
## at -1.5 m, street towards +Z. Steel, accent and work lenses share a batch.
const IRON := Color(.025,.046,.079,0.)
const PLATE := Color(.086,.143,.196,0.)
const ALLOY := Color(.34,.44,.51,0.)
const COPPER := Color(.52,.173,.046,0.)
const GLASS := Color(.024,.149,.205,.125)
const ICE := Color(.06,.72,1.,.5)
const WORK := Color(1.,.505,.172,1.)
const FLAT := [Vector2(-1,-1),Vector2(1,-1),Vector2(1,1),Vector2(-1,1)]

var _tool := SurfaceTool.new()


func mesh(variant: int) -> ArrayMesh:
	_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tool.set_uv(Vector2.ZERO)
	match variant:
		0: _exchanger()
		1: _gallery()
		2: _hoist()
		3: _canopy()
		4: _wintergarden()
		5: _bridge()
		_: return null
	_tool.index()
	return _tool.commit()


func _triangle(a: Vector3, b: Vector3, c: Vector3) -> void:
	_tool.set_normal((c-a).cross(b-a).normalized())
	_tool.add_vertex(a)
	_tool.add_vertex(b)
	_tool.add_vertex(c)


# The same section sweeps both the curved lintel and the return pipes.
func _sweep(line: Array, z: float, width: float, depth: float, tint: Color, section: Array = FLAT) -> void:
	_tool.set_color(tint)
	var last := PackedVector3Array()
	for i in line.size():
		var direction: Vector2 = (line[mini(i+1,line.size()-1)] - line[maxi(0,i-1)]).normalized()
		var axis := Vector3(-direction.y,direction.x,0.) * (.5*width)
		var p := Vector3(line[i].x,line[i].y,z)
		var ring := PackedVector3Array()
		for corner: Vector2 in section:
			ring.append(p + axis*corner.x + Vector3.BACK*(.5*depth*corner.y))
		if i > 0:
			for j in ring.size():
				var k := (j+1)%ring.size()
				_triangle(last[j],ring[j],ring[k])
				_triangle(last[j],ring[k],last[k])
		if i == 0:
			for j in range(2,ring.size()):
				_triangle(ring[0],ring[j-1],ring[j])
		last = ring
	for j in range(2,last.size()):
		_triangle(last[0],last[j],last[j-1])


func _beam(a: Vector2, b: Vector2, z: float, width: float, depth: float, tint: Color) -> void:
	_sweep([a,b],z,width,depth,tint)


func _box(x: float, y: float, z: float, w: float, h: float, d: float, tint: Color) -> void:
	_beam(Vector2(x-w*.5,y),Vector2(x+w*.5,y),z,h,d,tint)


func _exchanger() -> void:
	# Recessed iron core, two banks of deep horizontal fins and clamped headers.
	_box(-.85,0.,-1.15,7.45,5.05,.70,IRON)
	_box(-.85,0.,-.785,7.07,4.67,.055,GLASS)
	for i in 10:
		_box(-.85,-2.09+i*.46,-.61,6.92,.15,.44,PLATE if i%3 else ALLOY)
	for x in [-4.41,-.85,2.71]:
		_box(x,0.,-.69,.25,5.17,.86,ALLOY)
		_box(x,0.,-.25,.09,4.48,.04,IRON)
	_box(4.61,.25,-1.,1.54,4.54,1.,PLATE)
	_box(4.61,.25,-.43,1.27,3.43,.17,IRON)
	for i in 5:
		_box(4.61,1.39-.41*i,-.32,.91,.13,.07,WORK if i==0 else COPPER)
	_box(-2.55,2.45,-.46,2.31,.088,.16,ICE)
	var tube := []
	for i in 6:
		tube.append(Vector2.from_angle(i*TAU/6.))
	# The outer hot loop wraps three edges. The smaller feed bends into the valve chest.
	var loop := [Vector2(-4.24,-1.72),Vector2(-4.94,-1.72),Vector2(-5.43,-1.43),
		Vector2(-5.64,-.92),Vector2(-5.64,2.24),Vector2(-5.35,2.91),
		Vector2(-4.63,3.22),Vector2(3.71,3.22),Vector2(4.36,2.99),Vector2(4.61,2.43)]
	_sweep(loop,-.92,.55,.55,COPPER,tube)
	_sweep([Vector2(-3.55,-2.39),Vector2(-3.25,-3.02),Vector2(-2.46,-3.23),
		Vector2(3.86,-3.23),Vector2(4.46,-2.92),Vector2(4.61,-2.39),Vector2(4.61,-1.9)],-.92,.45,.45,ALLOY,tube)
	for x in [-1.85,1.81]:
		for y in [-3.23,3.22]:
			_box(x,y,-1.,.24,.73,1.,PLATE)
			_box(x,y,-.488,.095,.45,.051,ICE)


func _gallery() -> void:
	# Twenty open risers, return landings, front handrail and two stringers.
	for i in 20:
		_box(-2.945+i*.31,-2.50+i*.20,-.73,.324,.078,1.20,ALLOY)
	for z in [-1.31,-.15]:
		_beam(Vector2(-3.17,-2.75),Vector2(3.24,1.385),z,.236,.13,PLATE)
	for side in [-1.,1.]:
		var x: float = side*4.48
		var y: float = side*2.-.5
		_box(x,y-.135,-.74,2.79,.27,1.46,PLATE)
		_box(x,y-.12,.004,2.51,.066,.041,WORK)
		_box(x,y-.34,-1.21,2.33,.154,.56,IRON)
		_box(side*5.57,y-.66,-1.15,.26,1.48,.68,PLATE)
		_beam(Vector2(side*5.57,y-1.23),Vector2(side*3.63,y-.29),-.99,.17,.32,ALLOY)
		for post in [3.10,4.46,5.77]:
			_box(side*post,y+.51,-.107,.079,1.16,.079,ALLOY)
		_box(x,y+1.05,-.107,2.79,.084,.097,COPPER)
		_box(x,y+.54,-.107,2.79,.05,.068,PLATE)
	for i in range(1,5):
		_box(-3.1+1.24*i,-2.+.8*i,-.107,.067,1.17,.076,ALLOY)
	for y in [.54,1.05]:
		_beam(Vector2(-3.1,-2.5+y),Vector2(3.1,1.5+y),-.107,.08,.08,COPPER if y>1. else PLATE)
	_beam(Vector2(-2.89,-2.56),Vector2(2.97,1.22),-.064,.057,.05,ICE)
	_box(4.49,3.46,-.96,2.8,.21,1.08,IRON)
	_box(4.49,3.32,-.51,2.17,.1,.12,WORK)


func _hoist() -> void:
	# Glazed car suspended between paired outriggers. The outer diagonals
	# carry the top beam down to the wall brackets, leaving open sky between.
	for side in [-1.,1.]:
		var x: float = side*2.46
		_box(x,0.,-.95,.44,7.9,1.10,PLATE)
		_box(x,0.,-.35,.17,7.82,.12,ALLOY)
		_box(x,0.,-.277,.055,6.70,.043,ICE)
		_box(side*5.30,-.38,-1.17,.29,6.73,.66,ALLOY)
		for i in 4:
			var a := Vector2(side*(2.46 if i%2==0 else 5.30),-3.58+i*1.62)
			var b := Vector2(side*(5.30 if i%2==0 else 2.46),a.y+1.62)
			_beam(a,b,-.9,.22,.26,PLATE)
		for y in [-3.58,2.90]:
			_box(side*4.02,y,-1.01,3.43,.32,.98,PLATE)
			_box(side*5.3,y,-.54,.49,.58,.39,COPPER)
			_box(side*5.3,y,-.319,.21,.23,.06,WORK)
		for wire in [.83,1.14]:
			_box(side*wire,2.25,-.69,.059,2.34,.059,ALLOY)
		_box(side*1.04,3.44,-.68,.83,.91,.95,IRON)
		_box(side*1.04,3.47,-.175,.55,.23,.08,COPPER)
	_box(0.,3.47,-.99,5.56,.58,1.02,PLATE)
	_box(0.,-1.25,-.83,4.52,4.55,1.33,GLASS)
	_box(0.,-1.25,-.065,.15,4.55,.21,IRON)
	for x in [-2.06,2.06]:
		_box(x,-1.25,-.075,.28,4.62,.31,ALLOY)
		_box(x,-1.25,.081,.068,3.64,.036,WORK)
	for y in [-3.41,.91]:
		_box(0.,y,-.655,4.57,.39,1.49,PLATE)
		_box(0.,y,.096,3.62,.073,.03,WORK)
	_box(0.,-2.37,-.04,4.32,.16,.17,ALLOY)
	_box(0.,-2.17,-.052,3.92,.062,.146,ICE)


func _canopy() -> void:
	# A swept, illuminated brow around a shuttered service entrance.
	# The two stepped louvre banks are set back from the apron edge.
	var arc := [Vector2(-5.74,-3.75),Vector2(-5.74,1.48),Vector2(-5.54,2.26),
		Vector2(-4.88,2.85),Vector2(-3.78,3.14),Vector2(0.,3.49),
		Vector2(3.78,3.14),Vector2(4.88,2.85),Vector2(5.54,2.26),
		Vector2(5.74,1.48),Vector2(5.74,-3.75)]
	_sweep(arc,-.83,.39,1.34,PLATE)
	_sweep(arc,-.147,.23,.085,ALLOY)
	_sweep(arc,-.084,.085,.054,ICE)
	_box(0.,-.42,-1.34,11.23,6.57,.32,IRON)
	_box(0.,-.91,-1.12,4.61,5.53,.21,GLASS)
	_box(0.,-.93,-.95,.135,5.54,.18,PLATE)
	for side in [-1.,1.]:
		_box(side*2.40,-.74,-.99,.32,6.02,.99,ALLOY)
		_box(side*2.40,-.93,-.48,.098,5.17,.069,WORK)
		for i in 7:
			_box(side*4.02,-3.19+i*.77,-.94+.051*i,2.77,.25,.79,PLATE if i%2 else IRON)
		_box(side*4.02,1.44,-.21,2.21,.081,.093,WORK)
		_box(side*1.14,-2.54,-.97,2.16,.15,.14,ALLOY)
	_box(0.,2.22,-.759,10.47,.54,1.476,PLATE)
	_box(0.,2.24,-.009,7.43,.123,.062,WORK)
	_box(0.,1.87,-.68,4.66,.137,.81,ALLOY)


func _wintergarden() -> void:
	# Two recessed terraces. The upper deck sits behind the lip of the lower
	# deck. Return the bent perimeter tubes into the service wall at each end.
	var tube := []
	for i in 6:
		tube.append(Vector2.from_angle(i*TAU/6.))
	for tier in 2:
		var y := -3.60+3.63*tier
		var span := 5.62-.63*tier
		var front := -.11-.30*tier
		var bow := [Vector2(-span,y),Vector2(-span,y+2.66),Vector2(-span+.27,y+3.21),
			Vector2(-span+.93,y+3.49),Vector2(span-.93,y+3.49),Vector2(span-.27,y+3.21),
			Vector2(span,y+2.66),Vector2(span,y)]
		_sweep(bow,front-.12,.32,.32,ALLOY,tube)
		_box(0.,y,(-1.5+front)*.5,span*2.+.42,.31,1.5+front,PLATE)
		_box(0.,y,front,.099+span*2.,.072,.05,WORK)
		_box(0.,y+1.78,-1.42,2.*span-.28,3.34,.16,GLASS)
		for x in [-span+.19,-span*.35,span*.35,span-.19]:
			_box(x,y+1.77,-1.20,.105,3.32,.4,ALLOY)
		_box(0.,y+3.23,-.98,span*1.56,.07,.11,WORK)
		_box(0.,y+.75,front-.05,2.*span,1.13,.084,Color(.024,.149,.205,.20))
		_box(0.,y+1.36,front-.05,2.*span,.091,.14,ALLOY)
		for x in [-span*.37,span*.37]:
			_box(x,y+.75,front+.012,.07,1.25,.074,PLATE)
		var planter := (1. if tier else -1.)*(span-2.08)
		_box(planter,y+1.19,front,3.34,.47,.40,COPPER)
		_box(planter,y+1.41,front+.01,3.48,.078,.405,IRON)
		for i in 5:
			var stem := Vector3(planter-1.28+.64*i,y+1.43,front)
			for j in [-1.,1.]:
				var lean := Vector3(j*(.30+.07*(i%3)),.53+.21*((i+tier)%3),-.095)
				_leaf(stem,lean,Color(.029,.205+.054*(i%3),.114,0.))


# Fold a broad leaf around a raised centre vein. Both sides are visible.
func _leaf(stem: Vector3, shoot: Vector3, tint: Color) -> void:
	_tool.set_color(tint)
	var edge := Vector3(-shoot.y,shoot.x,0.).normalized()*.16
	var mid := stem+shoot*.58
	var vein := mid+Vector3.BACK*.09
	var tip := stem+shoot
	var back := mid-Vector3.BACK*.04
	_triangle(stem,mid+edge,vein)
	_triangle(vein,mid+edge,tip)
	_triangle(stem,vein,mid-edge)
	_triangle(vein,tip,mid-edge)
	_triangle(stem,back,mid+edge)
	_triangle(back,tip,mid+edge)
	_triangle(stem,mid-edge,back)
	_triangle(back,mid-edge,tip)


func _bridge() -> void:
	# A suspended glazed passage and overhead cable trolley inside a truss.
	_box(0.,-2.14,-.735,11.85,.43,1.53,PLATE)
	_box(0.,-2.09,.048,10.49,.092,.044,ICE)
	_box(0.,1.49,-.83,11.85,.39,1.34,PLATE)
	_box(0.,-.29,-1.37,11.70,3.29,.26,GLASS)
	_box(0.,1.2,-1.08,11.39,.118,.14,WORK)
	_box(0.,-.94,-.35,11.48,.083,.086,ALLOY)
	for i in 7:
		var x := -5.70+1.90*i
		var low := -1.98 if i%2==0 else 1.36
		_box(x,-.31,-1.125,.125,3.41,.29,ALLOY)
		if i<6:
			_beam(Vector2(x,low),Vector2(x+1.9,-.62-low),-.31,.25,.29,ALLOY)
		_box(x,low,-.172,.50,.52,.18,COPPER)
		_box(x,low,-.045,.22,.114,.10,WORK)
	for side in [-1.,1.]:
		_box(side*5.69,-.03,-.87,.37,7.73,1.26,IRON)
		_beam(Vector2(side*5.66,-3.66),Vector2(side*3.32,-2.29),-.69,.31,.41,ALLOY)
		_box(side*4.4,2.44,-.70,.082,1.97,.085,ALLOY)
	_box(0.,3.58,-.97,11.93,.5,1.06,PLATE)
	_box(0.,3.31,-.41,10.92,.089,.084,COPPER)
	_box(1.21,2.48,-.93,4.11,1.54,.99,IRON)
	# Two octagonal drive drums, facing the street, bolted to the trolley.
	var drum := []
	for i in 8:
		drum.append(Vector2.from_angle(TAU*i/8.))
	for x in [.21,2.21]:
		_tool.set_color(COPPER)
		for j in 8:
			var a: Vector2 = drum[j]
			var b: Vector2 = drum[(j+1)%8]
			var p := Vector3(x+.68*a.x,2.48+.68*a.y,-.13)
			var q := Vector3(x+.68*b.x,2.48+.68*b.y,-.13)
			var back := Vector3.FORWARD*.35
			_triangle(Vector3(x,2.48,-.13),q,p)
			_triangle(p,q,q+back)
			_triangle(p,q+back,p+back)
		_box(x,2.48,-.064,.61,.61,.14,PLATE)
		_box(x,2.48,.026,.354,.107,.074,WORK)
