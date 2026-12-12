extends RefCounted
## Timber, steel and stone trim fitted to the seven original station designs.
## Profiles are from alpine-layout.js, alpine-resort.js and alpine-stations.js.
## The survey mesh supplies the window openings and the complete roofs.
const Frames := preload("res://world/vertical_loops.gd")
const X := Vector3.RIGHT
const Y := Vector3.UP
const Z := Vector3.BACK
# Name, EN location, section size, opening codes, eave, ridge and rake.
const LODGES := [
	["East Ridge",3920,810,42,22,11,"lgddglgg",0.81,0.93,0.07],
	["Equipment rental",3877,823,16,12,6,"gds",0.78,0.94,0.13],
	["Workshop",3962,827,16,12,6,"vsv",0.80,0.93,-0.21],
	["Warming hut",3909,774,16,12,6,"dgg",0.71,0.99,0.0],
	["Mid-station",4170,1100,22,14,8,"vggs",0.81,0.97,-0.09],
	["Ridge lift",4600,1930,22,14,8,"vgs",0.70,0.89,0.16],
	["High lift",6240,3680,22,14,8,"gvg",0.78,0.95,-0.16],
]

var oak := Frames.tint(10,Color("#ae7851"))
var beam := Frames.tint(10,Color("#654532"))
var steel := Frames.tint(2,Color("#354454"))
var trim := Frames.tint(3,Color("#a8a8a1"))
var slate := Frames.tint(0,Color("#868684"))
var glow := Color(0.52,0.30,0.14,6.0/16.0)
var _ground: Callable
var _batch: Frames.Batch
var _parent: Node3D
var stats := {"lodges":0,"frames":0,"porches":0,"stairs":0,"lift_pylons":0,"piste_lamps":0}


func fit(parent: Node3D, resort: Node3D, terrain: Callable, finish: ShaderMaterial) -> Dictionary:
	_ground = terrain
	_parent = parent
	for site: Array in LODGES:
		_batch = Frames.Batch.new()
		_lodge(site)
		_batch.attach(parent,site[0]+" timber framing and access",finish,true)
		stats.lodges += 1
	_pylons(resort,finish)
	return stats


func _z(east: float, south: float) -> float:
	return _ground.call(Vector2(east,-south))


func _box(p: Vector3, x: float, y: float, z: float, ink: Color) -> void:
	_batch.box(p,X*x,Y*y,Z*z,ink)


func _member(a: Vector3, b: Vector3, thickness: float, ink: Color, depth := 0.0) -> void:
	var half := (b-a)*0.5
	if half.length_squared() < 0.00001:
		return
	var n := half.normalized()
	var face := (Z if absf(n.z)<0.90 else Y).cross(n).normalized()
	var other := n.cross(face)
	_batch.box((a+b)*0.5,half,face*thickness,other*(depth if depth > 0 else thickness),ink)


func _lodge(site: Array) -> void:
	var ex := float(site[1])
	var sz := -float(site[2])
	var w := float(site[3])*0.5
	var d := float(site[4])*0.5
	var h := float(site[5])
	var bays := str(site[6])
	var mid: bool = site[0] == "Mid-station"
	var left := ex - w*(0.54 if mid else 0.94)
	var right := ex + w*(0.78 if mid else 0.94)
	var rear := sz - d*(0.60 if mid else 0.94)
	var front := sz + d*0.94
	var width := (right-left)/bays.length()
	var ground := _z(ex,sz)
	var datum := ground-h*0.24
	var en := d*1.18*cos(0.14)+h*0.075*sin(0.14)
	var peak := h*0.85+d*1.18*sin(0.14)+h*0.075*cos(0.14)
	# Repeat the source's 25-point hillside setback to meet its actual front
	# wall. An uphill retaining side may be partially buried by design.
	while front > rear+0.7:
		var low := INF
		for i in 25:
			low = minf(low,_z(lerpf(left,right,float(i)/24.0),front))
		if low >= datum+0.075:
			break
		front -= 0.16
	var eave := minf(sz+en,front+(0.52 if mid else minf(2.2,h*0.21)))
	var ridge := lerpf(front,rear,0.46+float(site[9]))
	var edge := ground+peak*float(site[7])
	var crest := ground+peak*float(site[8])-0.06
	var roof_w := right-ex+0.98 if mid else w*1.15
	var cap := lerpf(edge,crest,(eave-front)/(eave-ridge))-0.13
	var eave_p := Vector3(ex,edge,eave)
	var ridge_p := Vector3(ex,crest,ridge)
	var rear_p := Vector3(ex,edge+peak*float(site[9])*0.28,maxf(sz-en,rear-h*0.095))
	_roof(eave_p,ridge_p,roof_w,true)
	_roof(rear_p,ridge_p,roof_w,false)
	var signed := false
	for i in bays.length()+1:
		var at := left+width*i
		var foot := _z(at,front+0.23)
		var top := Vector3(at,cap-0.15,front+0.14)
		if top.y > foot+0.6:
			_box(Vector3(at,foot+0.20,front+0.14),0.275,0.51,0.32,slate)
			_member(Vector3(at,foot+0.43,front+0.14),top,0.15,oak,0.19)
			_box(Vector3(at,foot+0.74,front+0.14),0.18,0.18,0.22,steel)
			_box(top-Y*0.25,0.20,0.24,0.22,steel)
			_member(top-Y*minf(1.75,(top.y-foot)*0.34),eave_p+X*(at-ex)-Y*0.48,0.105,beam)
			stats.frames += 1
		if i==bays.length():
			break
		var middle := at+width*0.5
		var low_a := maxf(datum+0.035,_z(at,front))
		var low_b := maxf(datum+0.035,_z(at+width,front))
		var base := maxf(maxf(low_a,low_b),_z(middle,front))
		var code := bays[i]
		var door := code=="v" or code=="d"
		var sill := base+(0.10 if door else h*0.105)
		if not door:
			sill = maxf(sill,minf(maxf(low_a,low_b)+0.69,cap-0.065))
		var lintel := minf(cap-0.35,sill+h*(0.36 if door else 0.275 if code=="l" else 0.234))
		var x := width*0.36
		if code=="s" or lintel < sill+0.55:
			_lattice(Vector3(middle,base+0.37,front),width*0.5-0.21,cap-base-0.75)
			continue
		_window(Vector3(middle,sill,front),x,lintel-sill,code)
		_lattice(Vector3(middle,lintel+0.42,front),width*0.5-0.21,cap-lintel-0.73)
		if door:
			var entry := Vector3(middle,sill,front)
			_porch(entry,minf(x+0.37,width*0.478),lintel-sill,sz+en-front,str(site[0]) if not signed else "")
			signed = true
	if not signed:
		_nameplate(Vector3((left+right)*0.5,cap-0.75,front+0.41),width*0.90,str(site[0]))
	_box(Vector3((left+right)*0.5,cap-0.17,front+0.17),(right-left)*0.5+0.2,0.16,0.21,beam)


func _roof(lip: Vector3, ridge: Vector3, radius: float, front: bool) -> void:
	var slope := ridge-lip
	var out := Z if front else -Z
	var half := slope*0.5
	# Deep folded fascia, suspended eaves, doubled snow rails with standoffs.
	_box(lip-Y*0.24,radius,0.18,0.12,steel)
	_box(lip-Y*0.37+out*0.04,radius,0.057,0.16,trim)
	for side: float in [-1.0,1.0]:
		_batch.box(lip+half+X*side*(radius-0.10)-Y*0.27,X*0.12,Y*0.14,half,beam)
	var guard := lip.lerp(ridge,minf(0.29,0.73/maxf(0.5,slope.length())))
	var rail_height := minf(0.29,(ridge.y-guard.y)*0.69)
	if rail_height > 0.10:
		for level: float in [0.42,1.0]:
			_box(guard+Y*(rail_height*level),radius-0.34,0.034,0.04,trim)
	var n := ceili(radius*2.0/2.3)
	for j in range(n):
		var at := X*((j+0.5)*2.0*radius/n-radius)
		if rail_height > 0.10:
			_box(guard+at+Y*(rail_height*0.5),0.052,rail_height*0.5,0.062,steel)
		if front:
			_batch.box(lip+at+half*0.55-Y*0.32,X*0.09,Y*0.098,half*0.55,oak)
			_box(lip+at-Y*0.48-out*0.18,0.19,0.06,0.10,glow)


func _lattice(p: Vector3, radius: float, high: float) -> void:
	if high < 0.46:
		return
	var foot := p+Z*0.165
	var cap := foot+Y*high
	_box(foot,radius,0.125,0.13,beam)
	_box(foot+Y*0.124,radius,0.025,0.155,trim)
	var courses := maxi(1,floori(high/0.39))
	for k in range(1,courses):
		_box(p+Y*(high*k/courses)+Z*0.05,radius,0.044,0.068,beam)
	if high > 0.86:
		for side: float in [-1.0,1.0]:
			_member(foot+X*side*radius,cap,0.095,oak,0.12)
			_box(foot+X*side*(radius-0.13)+Z*0.125,0.125,0.15,0.024,steel)
			for lift: float in [-0.065,0.065]:
				_box(foot+X*side*(radius-0.13)+Z*0.159+Y*lift,0.026,0.026,0.024,trim)
		_box(cap,0.26,0.18,0.16,steel)


func _window(p: Vector3, r: float, h: float, code: String) -> void:
	var door := code == "d" or code == "v"
	for side: float in [-1.0,1.0]:
		_box(p+X*side*(r+0.068)+Y*h*0.5+Z*0.075,0.080,h*0.5,0.11,beam)
		_box(p+X*side*(r-0.045)+Y*h*0.5-Z*0.19,0.04,h*0.5,0.075,trim)
	_box(p+Y*(h+0.10)+Z*0.09,r+0.23,0.098,0.25,steel)
	_box(p-Y*0.047+Z*0.08,r+0.18,0.075,0.23,slate)
	_box(p+Y*(h*0.78)-Z*0.215,r,0.044,0.068,steel)
	if door:
		_box(p+Y*h*0.5-Z*0.204,0.057,h*0.5,0.092,steel)
		for side: float in [-1.0,1.0]:
			_box(p+X*side*0.19+Y*1.24-Z*0.088,0.026,0.34,0.05,trim)


func _porch(p: Vector3, r: float, h: float, available: float, title: String) -> void:
	var reach := clampf(available*0.46,0.82,2.16)
	var nose := p+Z*reach
	var canopy := nose+Y*(h+0.16)
	var along := Z*(reach*0.5)
	# Guide each porch hood into the adjacent timber bays. A dark return
	# under the folded silver drip edge protects the inset strip lamp.
	var previous := PackedVector3Array()
	for i in 13:
		var f := (i-6)/6.0
		var lip := canopy+X*r*f+Z*(0.15-0.42*f*f)-Y*0.12*f*f
		var back := canopy+X*r*f-Z*reach
		var ring := PackedVector3Array([back+Y*0.29,lip+Y*0.166-Z*0.15,lip+Y*0.09,
			lip-Y*0.036,lip-Y*0.086-Z*0.073,lip-Y*0.167-Z*0.088,
			lip-Y*0.211-Z*0.147,back+Y*0.055])
		if not previous.is_empty():
			for k in range(7):
				var ink := glow if k==4 else trim if k in [1,2] else beam if k==6 else steel
				_batch.quad(previous[k],previous[k+1],ring[k],ring[k+1],ink)
		if i in [0,12]:
			for k in range(1,7):
				_batch.face(ring[0],ring[k],ring[k+1],steel)
		previous = ring
	_box(nose-along-Y*0.135,r,0.13,reach*0.5,oak)
	_box(nose-Y*0.19,r,0.17,0.11,beam)
	for side: float in [-1.0,1.0]:
		var at := nose+X*side*(r-0.17)-Z*0.14
		var base := _z(at.x,at.z)
		_member(at+Y*(base-at.y-0.34),at+Y*(h+0.07),0.126,beam)
		_box(at+Y*(base-at.y+0.08),0.22,0.39,0.20,slate)
		_member(at+Y*(h-0.79),at+Y*h-X*side*0.66,0.082,oak)
		_box(at+Y*0.30,0.15,0.23,0.16,steel)
		_box(at+Y*(h-0.40)+Z*0.14,0.16,0.20,0.044,steel)
		_box(at+Y*(h-0.40)+Z*0.194,0.105,0.115,0.022,glow)
	if not title.is_empty():
		_nameplate(canopy+Y*0.295+Z*0.195,r-0.21,title)
	stats.porches += 1
	# Follow the descending slope in short risers. The timber stair stops
	# inside the former station eave limits, clear of the trail network.
	var length := minf(4.6,available-reach-0.24)
	if length < 0.48:
		return
	var count := maxi(2,ceili(length/0.32))
	var run := length/count
	var drop := p.y-_z(nose.x,nose.z+length)-0.063
	if drop < 0.08:
		return
	var half := minf(1.38,r-0.21)
	for j in count:
		var at := nose+Z*((j+0.5)*run)-Y*(drop*(j+1)/count)
		_box(at-Y*0.093,half,0.091,run*0.496,oak)
		_box(at+Z*(run*0.44)-Y*0.028,half,0.032,0.023,trim)
		stats.stairs += 1
	for side: float in [-1.0,1.0]:
		var at := nose+X*side*(half-0.062)
		var delta := Z*length-Y*drop
		_member(at-Y*0.21,at+delta-Y*0.21,0.128,beam)
		for t: float in [0.0,0.50,1.0]:
			_box(at+delta*t+Y*0.36,0.047,0.60,0.047,steel)
		_member(at+Y*0.96,at+delta+Y*0.96,0.056,oak)
		_member(at+Y*0.58,at+delta+Y*0.58,0.021,trim)


func _nameplate(p: Vector3, radius: float, title: String) -> void:
	_box(p,radius,0.35,0.075,steel)
	_box(p-Y*0.308+Z*0.08,radius*0.94,0.014,0.016,glow)
	var label := Label3D.new()
	label.name = title+" lettering"
	label.text = title.to_upper()
	label.font = Frames.TYPEFACE
	label.font_size = 80
	label.outline_size = 2
	label.modulate = Color("#ffe1b5")
	label.double_sided = false
	label.visibility_range_end = 650.0
	label.position = p+Z*0.102
	var size := label.font.get_string_size(label.text,HORIZONTAL_ALIGNMENT_LEFT,-1,80)
	label.pixel_size = minf(radius*1.83/size.x,0.62/size.y)
	_parent.add_child(label)


func _pylons(resort: Node3D, finish: ShaderMaterial) -> void:
	# The original bake represents a support as two survey endpoints and a
	# six-sided cylinder. Fit fittings to those actual vertices, preserving
	# every wire, light and centre line. Do not include signal crown beams.
	var post := StandardMaterial3D.new()
	post.albedo_color = Color("#48545d")
	post.metallic = 0.54
	post.roughness = 0.48
	for obj: MeshInstance3D in resort.find_children("*","MeshInstance3D",true,false):
		var source := obj.mesh.surface_get_material(0) as StandardMaterial3D
		if not source:
			continue
		var color := source.albedo_color.to_html(false)
		if color in ["768a95","ffe4b4","9ee8e6"]:
			obj.set_surface_override_material(0,post)
			continue
		if color not in ["8c8e89","737b80"]:
			continue
		obj.set_surface_override_material(0,post)
		_batch = Frames.Batch.new()
		var vertices: PackedVector3Array = obj.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for start in range(0,vertices.size()-71,72):
			var bounds := AABB(vertices[start],Vector3.ZERO)
			for j in range(start+1,start+72):
				bounds = bounds.expand(vertices[j])
			var pos := bounds.get_center()
			var at := Vector3(pos.x,bounds.end.y,pos.z)
			if color == "8c8e89":
				_pylon(at,bounds.size.y)
				stats.lift_pylons += 1
			else:
				_lamp(at,bounds.size.y)
				stats.piste_lamps += 1
		_batch.attach(_parent,"Lift and piste fittings "+str(obj.name),finish)


func _pylon(head: Vector3, height: float) -> void:
	var foot := head-Y*height
	_box(foot,0.95,0.67,0.95,slate)
	_box(foot+Y*0.86,0.60,0.25,0.60,steel)
	_box(head-Y*0.59,2.15,0.15,0.53,steel)
	_box(head-Y*0.38,2.21,0.089,0.58,trim)
	_box(head-Y*2.58,0.53,0.33,0.50,steel)
	for side: float in [-1.0,1.0]:
		_member(head-Y*2.60,head+X*side*1.88-Y*0.63,0.105,steel)
		_box(head+X*side*1.79-Y*0.11,0.28,0.24,0.38,steel)
		_box(head+X*side*2.00-Y*0.56+Z*0.50,0.125,0.089,0.097,glow)
	var levels := clampi(int(height/7.5),1,14)
	for i in range(1,levels):
		var at := foot+Y*(height*i/levels)
		_box(at,0.455,0.12,0.455,steel)
		_box(at+Y*0.126,0.44,0.047,0.44,trim)


func _lamp(head: Vector3, height: float) -> void:
	var foot := head-Y*height
	_box(foot,0.57,0.46,0.57,slate)
	_box(foot+Y*0.65,0.427,0.23,0.427,steel)
	_box(head-Y*0.56,0.70,0.093,0.70,steel)
	_box(head+Y*0.55,0.76,0.12,0.76,steel)
	_box(head+Y*0.74,0.50,0.082,0.50,trim)
	for side: float in [-1.0,1.0]:
		for row: float in [-1.0,1.0]:
			_box(head+X*side*0.43+Z*row*0.43,0.051,0.60,0.051,steel)
