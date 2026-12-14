extends Node3D
## The static records gallery in district.js is separate from the rotating
## axle. Keep the pin's furniture and inspection orbit in their own space.
const Furniture := preload("res://world/office_assets/finch-office-furniture.glb")
const Inspection := preload("res://world/office_assets/finch-on-inspection.glb")
const Iris := preload("res://world/vaderland_iris_exterior.gd")
var owned_ids := {}
var stats := {}
var _moves := {}
var _joints := {}


static func _point(p: Array) -> Vector3:
	return Vector3(p[0],p[2],-p[1])


func build(data: Dictionary, office: VaderlandIrisOffice, night: float) -> bool:
	var operations: Dictionary = data.get("vaderland",{}).get("operations",{})
	if office == null or not operations.has("staff_moves"):
		return false
	var annex: Dictionary = operations.annex
	var centre := _point(annex.center)
	var metal := Iris._material(Iris.METAL_SHADER,centre,annex.doors,night)
	metal.set_shader_parameter("alloy",Iris.ALLOY)
	metal.set_shader_parameter("slate",Iris.SLATE)
	var glass := Iris._material(Iris.GLASS_SHADER,centre,annex.doors,night)
	var shell := Iris.Geometry.new()
	var glazing := Iris.Geometry.new()
	var furniture := Furniture.instantiate() as Node3D
	# The source is stored relative to this Road origin. Validate its actual
	# transformed bounds against the corresponding proxy before suppressing it.
	furniture.position = Vector3(575.2,10.8,8.3)
	add_child(furniture)
	var proxy := {}
	var fitted := 0
	var staff := 0
	for o: Dictionary in data.obstacles:
		var id: String = o.id
		if id.begins_with("office-") and o.get("source_visual",false):
			proxy[id] = o
			continue
		if id.begins_with("finch-") and o.get("skin")=="staff":
			staff += 1
			owned_ids[id] = true
			continue
		if not office.clips_structure(id) and id not in ["office-records-mount","office-gallery-floor","office-ground-gallery-east"]:
			continue
		var finish := Iris.Finish.STONE
		match o.skin:
			"vault": finish = Iris.Finish.VAULT
			"wingglass","officeglass": finish = Iris.Finish.GLASS
			"walnut": finish = Iris.Finish.SOFFIT
		var batch := glazing if finish==Iris.Finish.GLASS else shell
		var vertices := PackedVector3Array()
		for v: Array in o.vertices:
			vertices.append(_point(o.center)+_point(v))
		for face: Array in o.faces:
			var a := vertices[face[0]]
			var b := vertices[face[1]]
			var c := vertices[face[2]]
			if office.clips_structure(id):
				var clipped := office.clip_triangle(a,b,c)
				for i in range(0,clipped.size(),3):
					batch.triangle(clipped[i],clipped[i+1],clipped[i+2],centre,Vector3.ZERO,finish)
			else:
				batch.triangle(a,b,c,centre,Vector3.ZERO,finish)
		owned_ids[id] = true
	var worst := 0.0
	for item: MeshInstance3D in furniture.find_children("*","MeshInstance3D",true,false):
		var id := "office-" + String(item.name).trim_prefix("Installed ")
		if not proxy.has(id):
			return false
		var o: Dictionary = proxy[id]
		var actual := (furniture.transform*item.transform)*item.get_aabb()
		var ext := _point(o.half).abs()
		var center := _point(o.center)
		var lower := (actual.position-center+ext).abs()
		var upper := (actual.end-center-ext).abs()
		var error := maxf(lower[lower.max_axis_index()],upper[upper.max_axis_index()])
		worst = maxf(worst,error)
		if error > .01:
			return false
		item.visibility_range_end = 260.
		owned_ids[id] = true
		fitted += 1
	_moves = operations.staff_moves
	var resident := Inspection.instantiate() as Node3D
	add_child(resident)
	for key: String in _moves:
		var joint := Node3D.new()
		joint.name = _moves[key].name
		_joints[key] = joint
		add_child(joint)
	var parts := 0
	for node: MeshInstance3D in resident.find_children("*","MeshInstance3D",true,false):
		var key: String = node.get_meta("extras",{}).get("movingPart","body")
		if not _moves.has(key):
			return false
		var spec: Dictionary = _moves[key]
		node.owner = null
		node.reparent(_joints[key],false)
		node.position += _point(spec.root)-_point(spec.origin)
		node.visibility_range_end = 150.
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parts += 1
	resident.free()
	if parts==0 or fitted==0 or fitted!=proxy.size() or staff==0:
		return false
	Iris._attach(shell,metal,"Cut foundation and Records returns",self)
	Iris._attach(glazing,glass,"North wing and Records glazing",self)
	var light := OmniLight3D.new()
	light.position = Vector3(1002.4,14.6,343.9)
	light.light_color = Color("#ffcc93")
	light.light_energy = 2.4
	light.omni_range = 9.0
	light.distance_fade_enabled = true
	light.distance_fade_begin = 75.
	light.distance_fade_length = 24.
	add_child(light)
	stats = {"ids":owned_ids.size(),"fitted":fitted,"furniture_error_m":worst,"inspection_parts":parts,"staff_hulls":staff}
	set_simulation_time(0.)
	return true


func set_simulation_time(seconds: float) -> void:
	for key: String in _moves:
		var spec: Dictionary = _moves[key]
		var path: Array = spec.orbit
		var phase := TAU * seconds / float(spec.period_s)
		var yaw := atan2(path[3]*cos(phase),-path[2]*sin(phase))-PI*.5
		var centre := Vector3(path[0]+path[2]*cos(phase),spec.root[2],-path[1]-path[3]*sin(phase))
		var rotation_y := Basis(Vector3.UP,yaw)
		var offset := rotation_y * (_point(spec.origin)-_point(spec.root))
		var stride := Basis(Vector3.RIGHT,spec.swing_rad*sin(spec.strides*phase))
		_joints[key].transform = Transform3D(rotation_y*stride,centre+offset)
