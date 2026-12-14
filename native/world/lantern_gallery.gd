extends RefCounted
## Structural face of the cut-and-cover Lantern Gallery. The original 14
## collision boxes define the stepped crowns and all three bore contact planes.
const Frames := preload("res://world/vertical_loops.gd")
const Finish := preload("res://world/lantern_gallery.gdshader")
const UPLAND := preload("res://world/surface_textures/upland.jpg")
const X := Vector3.RIGHT
const Y := Vector3.UP
const Z := Vector3.BACK

var _body := Frames.Batch.new()
var _hardware := Frames.Batch.new()
var _steel := Frames.tint(2,Color("#525f6d"))
var _liner := Frames.tint(2,Color("#212d37"))
var _silver := Frames.tint(2,Color("#bbc3c8"))
var _stone := Frames.tint(3,Color("#97958b"))
var _centre := 0.0
var _floor := 0.0
var _clear := 0.0
var _ceiling := 0.0


func build(parent: Node3D, data: Dictionary, panels: Array[Dictionary], owned: Dictionary, night: float) -> int:
	if panels.is_empty() or data.get("portal_x_m",[]).size() != 2:
		return 0
	_centre = -float(data.center[1])
	_floor = float(data.floor_z_m)
	_clear = float(data.clear_width_m)*0.5
	_ceiling = float(data.ceiling_z_m)
	var west := float(data.portal_x_m[0])
	var east := float(data.portal_x_m[1])
	var finish := ShaderMaterial.new()
	finish.shader = Finish
	finish.set_shader_parameter("granite",Frames.GRANITE)
	finish.set_shader_parameter("turf",UPLAND)
	finish.set_shader_parameter("alloy",Frames.ALLOY)
	finish.set_shader_parameter("night_amount",night)
	finish.set_shader_parameter("bore",Vector4(west,east,_centre,_floor))
	for item: Dictionary in panels:
		var p := Vector3(item.center[0],item.center[2],-item.center[1])
		var half := Vector3(item.half[0],item.half[2],item.half[1])
		var cover: bool = item.role == "cover"
		_shell(p,half,cover,item.role == "wall")
		var side := signf(p.z-_centre)
		if item.role == "wall":
			# The return extends beyond the existing jamb, never into the
			# 21.5 m clear opening or the lower corner of the portal sign.
			for end: float in [-1.0,1.0]:
				var portal := Vector3(west if end<0 else east,_floor,_centre)
				_shoulder(portal,end,side,half.z*2.0)
		elif cover and side != 0.0:
			_bank(parent,p,half,side,west,east)
		owned[item.id] = true
	_body.attach(parent,"Lantern Gallery surveyed wall, crown and earthworks",finish,true)
	_hardware.attach(parent,"Lantern Gallery portal returns and retaining shoes",finish,true)
	return panels.size()


func _shell(p: Vector3, half: Vector3, earth: bool, wall: bool) -> void:
	var low := p-Y*half.y
	var high := p+Y*half.y
	var x := X*half.x
	var z := Z*half.z
	var tint := Frames.tint(1 if earth else 0,Color.WHITE)
	# The wall overlaps the roof by 320 mm inside the contact solids.
	# Trim only that buried overlap to keep the outer end faces coplanar.
	if wall:
		high.y = _ceiling
	else:
		_body.quad(high-x-z,high+x-z,high-x+z,high+x+z,tint)
	_body.quad(low-x-z,low+x-z,low-x+z,low+x+z,tint)
	for side: float in [-1.0,1.0]:
		var a := x*side
		var b := z*side
		_body.quad(low+a-z,high+a-z,low+a+z,high+a+z,tint)
		_body.quad(low+b-x,high+b-x,low+b+x,high+b+x,tint)


func _shoulder(origin: Vector3, end: float, side: float, wall_width: float) -> void:
	var out := X*end
	var lateral := Z*side
	var outer := origin+lateral*(_clear+wall_width)
	var accent := Frames.tint(4,Frames.GOLD if end < 0 else Frames.VIOLET)
	# A folded structural return rises from a deep shoe to meet the cornice.
	# Each section specifies height, projection, reveal and shoulder width.
	var rows := [
		Vector4(-0.22,0.58,0.83,2.59), Vector4(0.74,0.58,0.83,2.59),
		Vector4(1.13,0.39,0.94,2.43), Vector4(4.95,0.18,1.02,2.31),
		Vector4(5.88,0.29,0.92,2.36), Vector4(6.63,0.68,0.81,2.48),
		Vector4(7.16,0.92,0.77,2.55), Vector4(7.65,0.98,0.77,2.56),
		Vector4(8.19,0.71,0.77,2.50), Vector4(8.59,0.22,0.81,2.43),
	]
	var previous := PackedVector3Array()
	for s: Vector4 in rows:
		var core := origin+Y*s.x
		var edge := core+out*s.y
		var ring := PackedVector3Array([
			core+lateral*(_clear+s.z),edge+lateral*(_clear+s.z),
			edge+lateral*(_clear+s.w-0.27),
			edge+lateral*(_clear+s.w)-out*0.22,
			core+lateral*(_clear+s.w)-out*0.32])
		if not previous.is_empty():
			for j in 4:
				var metal := _silver if j == 2 else _steel if j == 0 else _stone
				if s.x>=6.63 and j==1:
					metal = _liner if s.x==7.65 else _silver
				_hardware.quad(previous[j],previous[j+1],ring[j],ring[j+1],metal)
		previous = ring
	var at := origin+lateral*(_clear+1.54)
	_hardware.box(at+Y*7.41+out*0.988,out*0.034,Y*0.050,lateral*0.56,accent)
	_hardware.box(at+Y*0.34+out*0.59,out*0.043,Y*0.28,lateral*0.65,_liner)
	for i in 3:
		var mark := at+out*(0.585-i*0.022)+Y*(0.84+i*0.078)
		_hardware.box(mark,out*0.022,Y*0.019,lateral*0.49,_silver)
	# Four service bays connect each end wall to the adjacent rock bank.
	# The west arch is already seated 1.5 m outside this plane.
	for j in 4:
		var bay := outer-out*(1.57+j*2.90)
		_hardware.box(bay+Y*3.98+lateral*0.036,X*1.38,Y*2.70,Z*0.052,_liner)
		_hardware.box(bay+Y*1.03+lateral*0.114,X*1.41,Y*0.21,Z*0.136,_steel)
		for k in 7:
			var p := bay+Y*(1.58+k*0.65)+lateral*0.124
			_hardware.box(p,X*1.31,Y*0.21+Z*side*0.042,Z*0.085,_steel)
		_hardware.box(bay+Y*6.20+lateral*0.137,X*1.17,Y*0.044,Z*0.071,accent)
		var rib := bay+out*1.406
		_hardware.box(rib+Y*3.81+lateral*0.164,X*0.089,Y*3.82,Z*0.188,_silver)
	var head := outer-out*6.0
	_hardware.box(head+Y*7.01+lateral*0.18,X*5.98,Y*0.26,Z*0.25,_steel)
	_hardware.box(head+Y*7.34+lateral*0.26,X*5.97,Y*0.075,Z*0.26,_silver)


func _bank(parent: Node3D, p: Vector3, half: Vector3, side: float, west: float, east: float) -> void:
	var top := p+Y*half.y
	var lateral := Z*side
	var edge := top+lateral*half.z
	# Cap courses hug the original shelves. No addition projects above a
	# landable top. The sloping footing keys into the hillside below grade.
	_hardware.box(edge-Y*0.29+lateral*0.072,X*(half.x-0.016),Y*0.142,Z*0.13,_stone)
	_hardware.box(edge-Y*0.49+lateral*0.061,X*(half.x-0.018),Y*0.043,Z*0.113,_liner)
	var bays := maxi(1,ceili(half.x/7.8))
	for j in bays:
		var anchor := edge+X*(2.0*(j+0.5)/bays-1.0)*half.x
		_retainer(anchor,lateral,X,half.y*2.0)
	if p.x <= (west+east)*0.5:
		_wing(parent,top,half,-1.0,west,east)
	if p.x >= (west+east)*0.5:
		_wing(parent,top,half,1.0,west,east)


func _wing(parent: Node3D, top: Vector3, half: Vector3, end: float, west: float, east: float) -> void:
	var out := X*end
	var mouth := top+out*half.x
	var distance := minf(absf(mouth.x-west),absf(mouth.x-east))
	if distance > 60.0:
		return
	var h := 3.48 if distance>14.0 else 5.15
	_hardware.box(mouth-Y*0.265+out*0.14,X*0.18,Y*0.12,Z*(half.z-0.06),_stone)
	_hardware.box(mouth-Y*0.435+out*0.12,X*0.16,Y*0.043,Z*(half.z-0.11),_liner)
	for j: float in [-0.91,-0.665,0.665,0.91]:
		_retainer(mouth+Z*half.z*j,out,Z,h)
	if distance>14.0:
		return
	# Recover Road's Lantern Gallery lettering on the retaining wings.
	# The existing Cathedral identity remains centred over the traffic bore.
	var sign := mouth+out*0.22-Y*2.04
	var accent := Frames.tint(4,Frames.GOLD if end < 0 else Frames.VIOLET)
	_hardware.box(sign,X*0.205,Y*0.925,Z*5.03,_steel)
	_hardware.box(sign+out*0.203,X*0.037,Y*0.743,Z*4.87,_liner)
	_hardware.box(sign+out*0.24-Y*0.625,X*0.025,Y*0.023,Z*4.70,accent)
	var label := Label3D.new()
	label.name = "Lantern Gallery wing"
	label.text = "LANTERN  GALLERY"
	label.font = Frames.TYPEFACE
	label.font_size = 90
	label.pixel_size = 0.009
	label.modulate = Color("#f3ebd7")
	label.outline_size = 2
	label.double_sided = false
	label.visibility_range_end = 700.0
	label.rotation.y = end*PI*0.5
	label.position = sign+out*0.296
	parent.add_child(label)


func _retainer(top: Vector3, normal: Vector3, across: Vector3, height: float) -> void:
	var upper := top-Y*0.49+normal*0.088
	var foot := top-Y*height+normal*0.40
	var depth := (upper-foot)*0.5
	var mid := (upper+foot)*0.5
	_hardware.box(mid,across*0.32,depth,normal*0.27,_stone)
	_hardware.box(mid+normal*0.29,across*0.207,depth*0.975,normal*0.059,_steel)
	_hardware.box(upper-Y*0.135,across*0.375,Y*0.155,normal*0.342,_silver)
	_hardware.box(foot+Y*0.36,across*0.45,Y*0.48,normal*0.48,_stone)
	for elevation: float in [0.24,0.76]:
		var plate := foot.lerp(upper,elevation)+normal*0.344
		_hardware.box(plate,across*0.25,Y*0.16,normal*0.052,_liner)
		for side: float in [-1.0,1.0]:
			_hardware.box(plate+across*side*0.153+normal*0.070,across*0.044,Y*0.047,normal*0.033,_silver)
