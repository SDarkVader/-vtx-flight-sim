extends Node3D
## The surveyed Meridian walks and visible market dressing used by Road V33.

const WALK_RANGE := 390.0
const COATS := ["c28a43", "4a7682", "6f3845", "b7b8a7", "566f63", "6c7494",
	"bd6640", "bdad8d", "427b88", "9d6157", "73724f", "4e5665"]
const SKIN := ["6e4330", "a06c4e", "c28d69", "d3a081", "e3b894", "8f5b42"]
const PANTS := ["323c47", "514b42", "454453", "324d5e", "504551"]
const HAIR := ["27272b", "554034", "76553b", "353238", "a99d89"]
const STOCK := [
	["a66f36", "c68b4c", "87532d"], ["d57787", "8f86c0", "d0b75a"],
	["c9924c", "c48245", "8e552f"], ["aa5d43", "848f64", "cfaa70"]
]


class Batch:
	var mesh: MultiMesh
	var data := PackedFloat32Array()
	var count := 0

	func _init(shape: Mesh, capacity: int) -> void:
		mesh = MultiMesh.new()
		mesh.transform_format = MultiMesh.TRANSFORM_3D
		mesh.use_colors = true
		mesh.mesh = shape
		mesh.instance_count = capacity
		mesh.visible_instance_count = 0
		data.resize(capacity * 16)

	func put(position: Vector3, basis: Basis, color: Color) -> void:
		var offset := count * 16
		data[offset] = basis.x.x
		data[offset + 1] = basis.y.x
		data[offset + 2] = basis.z.x
		data[offset + 3] = position.x
		data[offset + 4] = basis.x.y
		data[offset + 5] = basis.y.y
		data[offset + 6] = basis.z.y
		data[offset + 7] = position.y
		data[offset + 8] = basis.x.z
		data[offset + 9] = basis.y.z
		data[offset + 10] = basis.z.z
		data[offset + 11] = position.z
		data[offset + 12] = color.r
		data[offset + 13] = color.g
		data[offset + 14] = color.b
		data[offset + 15] = 1.0
		count += 1

	func upload() -> void:
		mesh.visible_instance_count = count
		if count > 0:
			mesh.buffer = data


var owned_ids: Dictionary = {}
var stats: Dictionary = {}
var _stall_lamps: Array[OmniLight3D] = []
var _cloth := ShaderMaterial.new()
var _strings: StandardMaterial3D
var _people: Array = []
var _palette: Array[Array] = []
var _heads: Batch
var _bodies: Batch
var _limbs: Batch
var _last_tick := -1
var _last_eye := Vector2(INF, INF)
var _scenery_time := 0.0
var view_camera: Camera3D
var _bounds := Rect2()
var _shoe := Color("#323339").srgb_to_linear()


func build(world: Dictionary, terrain_height := Callable()) -> bool:
	var quarter: Dictionary = world.get("vaderland", {}).get("quarter", {})
	if quarter.is_empty() or not stats.is_empty():
		return false
	name = "Meridian surveyed market life"
	_cloth.shader = preload("res://world/meridian_market.gdshader")
	_people = quarter.get("people", [])
	if not _people.is_empty():
		_prepare_walks()
	var stalls: Array = quarter.get("stalls", [])
	var tables: Array = quarter.get("cafe_tables", [])
	var table_count := _dress_stalls(stalls, tables, world.get("obstacles", []), terrain_height)
	stats = {"people": _people.size(), "stalls": stalls.size(), "cafe_tables": table_count,
		"walking_cadence_hz": 24}
	return true


func set_night(night: float, detail := true) -> void:
	var amount := night if detail else 0.
	for label in ["Oiled ash frames and sockets","Market stall produce","Market stall string lights"]:
		var batch := get_node_or_null(label) as MultiMeshInstance3D
		if batch:
			batch.visible = detail
	for label in ["Original stall lights","Original stall produce"]:
		var batch := get_node_or_null(label) as MultiMeshInstance3D
		if batch:
			batch.visible = not detail
	_cloth.set_shader_parameter("night_amount", amount)
	for lamp in _stall_lamps:
		lamp.visible = amount > .01
		lamp.light_energy = 6.2 * amount
	if _strings:
		_strings.emission_energy_multiplier = (0.08 + 15.0 * amount) if detail else 1.25


func set_simulation_time(seconds: float) -> void:
	if is_finite(seconds):
		_scenery_time = seconds


func _process(_delta: float) -> void:
	if _people.is_empty():
		return
	var camera := view_camera if is_instance_valid(view_camera) else get_viewport().get_camera_3d()
	if camera == null:
		return
	var eye := Vector2(camera.global_position.x, -camera.global_position.z)
	var tick := floori(_scenery_time * 24.0)
	if tick == _last_tick and eye.distance_squared_to(_last_eye) < 36.0:
		return
	_last_tick = tick
	_last_eye = eye
	_heads.count = 0
	_bodies.count = 0
	_limbs.count = 0
	if _bounds.has_point(eye):
		_draw_walkers(eye, _scenery_time)
	_heads.upload()
	_bodies.upload()
	_limbs.upload()


func _prepare_walks() -> void:
	var material := _cloth
	_heads = _batch("Commuter heads, hands and shoes", _sphere(), _people.size() * 6, material)
	_bodies = _batch("Commuter coats", _coat(), _people.size(), material)
	_limbs = _batch("Commuter legs and arms", _cylinder(0.76, 0.60, 9), _people.size() * 8, material)
	var first: Array = _people[0]["center"]
	_bounds = Rect2(Vector2(first[0], first[1]), Vector2.ZERO)
	for index in range(_people.size()):
		var person: Dictionary = _people[index]
		var centre: Array = person["center"]
		var head: int = posmod(int(person["look"]), COATS.size())
		_palette.append([_ink(COATS[head]), _ink(PANTS[(index * 7) % PANTS.size()]),
			_ink(SKIN[(index * 5 + head) % SKIN.size()]), _ink(HAIR[(index + head) % HAIR.size()])])
		owned_ids[person["name"]] = true
		_bounds = _bounds.expand(Vector2(centre[0], centre[1]))
	_bounds = _bounds.grow(WALK_RANGE + 95.0)
	var scene_bounds := AABB(Vector3(_bounds.position.x, -30.0, -_bounds.end.y),
		Vector3(_bounds.size.x, 280.0, _bounds.size.y))
	for batch in [_heads, _bodies, _limbs]:
		batch.mesh.custom_aabb = scene_bounds


func _draw_walkers(eye: Vector2, seconds: float) -> void:
	for index in range(_people.size()):
		var person: Dictionary = _people[index]
		var location: Array = person["center"]
		var a: Array = person["a"]
		var b: Array = person["b"]
		var period: float = person["period_s"]
		var theta := float(person["phase"]) + seconds * TAU / period
		var sine := sin(theta)
		var cosine := cos(theta)
		var xy := Vector2(location[0] + a[0] * cosine + b[0] * sine,
			location[1] + a[1] * cosine + b[1] * sine)
		if eye.distance_squared_to(xy) > WALK_RANGE * WALK_RANGE:
			continue
		var heights: Array = person["heights"]
		var sample := fposmod(theta / TAU, 1.0) * heights.size()
		var row := floori(sample) % heights.size()
		var ground := lerpf(heights[row], heights[(row + 1) % heights.size()], fposmod(sample, 1.0))
		var motion := Vector2(-a[0] * sine + b[0] * cosine, -a[1] * sine + b[1] * cosine)
		var speed := motion.length()
		if speed < 0.0001:
			motion = Vector2.RIGHT
		else:
			motion /= speed
		var direction := Vector3(motion.x, 0.0, -motion.y)
		var side := Vector3(-motion.y, 0.0, -motion.x)
		var facing := Basis(direction, Vector3.UP, -side)
		var base := Vector3(xy.x, ground, -xy.y)
		var height: float = person["height_m"]
		var stride := minf(1.0, (speed * TAU / period) / 1.33)
		var step_angle := seconds * (5.1 + float(index % 4) * 0.28) + index * 1.63
		var bob := absf(cos(step_angle)) * 0.010 * stride
		var palette: Array = _palette[index]
		_body_part(_bodies, base, facing, height, Vector3(0.008, 0.593 + bob, 0.0),
			Vector3(0.098, 0.39 if index % 5 == 0 else 0.31, 0.144), palette[0])
		_body_part(_heads, base, facing, height, Vector3(0.015, 0.837 + bob, 0.0),
			Vector3(0.054, 0.065, 0.052), palette[2])
		_body_part(_heads, base, facing, height, Vector3(0.011, 0.878 + bob, 0.0),
			Vector3(0.058, 0.041, 0.053), palette[3])
		for flank: float in [-1.0, 1.0]:
			var offset := step_angle + (PI if flank < 0.0 else 0.0)
			var swing := sin(offset) * stride
			var hip := _at(base, facing, height, Vector3(0.0, 0.48 + bob, flank * 0.055))
			var knee := _at(base, facing, height, Vector3(0.037 + swing * 0.091, 0.262 + bob, flank * 0.055))
			var foot := _at(base, facing, height, Vector3(swing * 0.151,
				0.043 + maxf(0.0, -cos(offset)) * 0.055 * stride, flank * 0.054))
			_bone(_limbs, hip, knee, height * 0.071, palette[1])
			_bone(_limbs, knee, foot, height * 0.055, palette[1])
			_heads.put(foot + direction * 0.045 - Vector3.UP * 0.011,
				facing.scaled_local(Vector3(0.077, 0.030, 0.037) * height), _shoe)
			var shoulder := _at(base, facing, height, Vector3(0.0, 0.706 + bob, flank * 0.123))
			var elbow := _at(base, facing, height, Vector3(-0.032 - swing * 0.058, 0.56 + bob, flank * 0.139))
			var hand := _at(base, facing, height, Vector3(0.022 - swing * 0.097, 0.442 + bob, flank * 0.145))
			_bone(_limbs, shoulder, elbow, height * 0.059, palette[0])
			_bone(_limbs, elbow, hand, height * 0.038, palette[0])
			_heads.put(hand, facing.scaled_local(Vector3(0.033, 0.064, 0.034)), palette[2])


func _dress_stalls(stalls: Array, tables: Array, obstacles: Array, terrain_height: Callable) -> int:
	if not stalls.is_empty():
		var bulbs_material := StandardMaterial3D.new()
		_strings = bulbs_material
		bulbs_material.albedo_color = Color("#ffbf70")
		bulbs_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		bulbs_material.emission_enabled = true
		bulbs_material.emission = Color("#ffc373")
		bulbs_material.emission_energy_multiplier = 1.25
		var bulbs := _batch("Market stall string lights", _sphere(), stalls.size() * 11, bulbs_material)
		var wires := _batch("Market stall light wires", _cylinder(1.0, 1.0, 5), stalls.size() * 20, _paint(true))
		var stock := _batch("Market stall produce", _sphere(), stalls.size() * 31, _cloth)
		var classic_bulbs := _batch("Original stall lights",_sphere(),stalls.size()*11,bulbs_material)
		var classic_stock := _batch("Original stall produce",_sphere(),stalls.size()*31,_paint(true))
		var trim := _batch("Oiled ash frames and sockets", BoxMesh.new(), stalls.size() * 32, _cloth)
		var wire_ink := _ink("4e403a")
		for stall: Dictionary in stalls:
			var axis: Array = stall["axis"]
			var basis := Basis(Vector3(axis[0],0,-axis[1]), Vector3.UP, Vector3(axis[1],0,axis[0]))
			var wood := _ink("aa6f3e")
			var brass := _ink("dda859")
			for h in [1.16, 1.26]:
				trim.put(_stall_point(stall, 0., 1.15, h), basis.scaled_local(Vector3(4.48,.046,.062)), wood)
			for i in 6:
				trim.put(_stall_point(stall, (i-2.5)*.89, .52, 1.235), basis.scaled_local(Vector3(.035,.17,1.29)), wood)
			for side in [-1., 1.]:
				trim.put(_stall_point(stall, side*2.39, 1.39, 1.43), basis.scaled_local(Vector3(.225,.10,.225)), brass)
			var previous := Vector3.ZERO
			for index in range(21):
				var f := float(index) / 20.0
				var point := _stall_point(stall, -2.42 + 4.84 * f, 1.39, 3.21 + 0.17 * f - 0.26 * sin(f * PI))
				if index > 0:
					_bone(wires, previous, point, 0.009, wire_ink)
				previous = point
				if (index & 1) == 0:
					trim.put(point - Vector3.UP*.045, basis.scaled_local(Vector3(.075,.13,.075)), brass)
					classic_bulbs.put(point,Basis.from_scale(Vector3.ONE*.053),Color.WHITE)
					bulbs.put(point - Vector3.UP*.156, Basis.from_scale(Vector3(.069,.088,.069)), Color.WHITE)
			# The string lights the canopy, produce and passers-by. No global fill.
			var lamp := OmniLight3D.new()
			lamp.position = _stall_point(stall, 0., 1.39, 3.035)
			lamp.light_color = Color("ffbd80")
			lamp.omni_range = 10.5
			lamp.omni_attenuation = 1.18
			lamp.distance_fade_enabled = true
			lamp.distance_fade_begin = 68.
			lamp.distance_fade_length = 32.
			lamp.visible = false
			_stall_lamps.append(lamp)
			add_child(lamp)
			var kind: int = stall["kind"]
			for index in range(31):
				var point := _stall_point(stall, -2.1 + float(index % 11) * 0.388,
					0.19 + floorf(float(index) / 11.0) * 0.33, 1.32)
				var shape := Vector3(0.15, 0.27 if kind == 1 else 0.15, 0.112)
				stock.put(point, Basis(Vector3.UP, index * 2.21).scaled_local(shape), _ink(STOCK[kind][index % 3]))
				var size := Vector3(.15,.21 if kind == 1 else .096,.112)
				classic_stock.put(point-Vector3.UP*.11,Basis(Vector3.UP,index*2.21).scaled_local(size),_ink(STOCK[kind][index%3]))
		for batch in [bulbs, wires, stock, trim, classic_bulbs, classic_stock]:
			batch.upload()
	if tables.is_empty():
		return 0
	var cups := _batch("Café table cups", _cylinder(1.0, 0.76, 10), tables.size() * 2, _paint(true))
	for xy: Array in tables:
		var point := Vector2(xy[0], xy[1])
		var height := float(terrain_height.call(point)) + 0.95 if terrain_height.is_valid() else 0.0
		for obstacle: Dictionary in obstacles:
			var id: String = obstacle["id"]
			if not id.begins_with("market-kiosk-") or not id.contains("-table") or id.contains("-foot"):
				continue
			var centre: Array = obstacle["center"]
			if point.distance_squared_to(Vector2(centre[0], centre[1])) < 0.0001:
				height = float(centre[2]) + float(obstacle["half"][2])
				break
		for side: float in [-1.0, 1.0]:
			cups.put(Vector3(point.x + side * 0.29, height + 0.055, -point.y + side * 0.20),
				Basis.from_scale(Vector3(0.046, 0.11, 0.046)),
				_ink("c8c2ad" if side > 0.0 else "6c8c91"))
	cups.upload()
	return tables.size()


func _batch(label: String, shape: Mesh, capacity: int, material: Material) -> Batch:
	var batch := Batch.new(shape, capacity)
	var draw := MultiMeshInstance3D.new()
	draw.name = label
	draw.multimesh = batch.mesh
	draw.material_override = material
	draw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(draw)
	return batch


static func _at(base: Vector3, facing: Basis, height: float, point: Vector3) -> Vector3:
	return base + facing * (height * point)


static func _body_part(batch: Batch, base: Vector3, facing: Basis, height: float,
		point: Vector3, size: Vector3, tint: Color) -> void:
	batch.put(_at(base, facing, height, point), facing.scaled_local(size * height), tint)


static func _bone(batch: Batch, a: Vector3, b: Vector3, radius: float, tint: Color) -> void:
	var delta := b - a
	var length := maxf(0.0001, delta.length())
	var rotation := Basis(Quaternion(Vector3.UP, delta / length))
	batch.put(a.lerp(b, 0.5), rotation.scaled_local(Vector3(radius, length, radius)), tint)


static func _stall_point(stall: Dictionary, u: float, v: float, height: float) -> Vector3:
	var xy: Array = stall["xy"]
	var axis: Array = stall["axis"]
	var front: Array = stall["front"]
	return Vector3(xy[0] + axis[0] * u + front[0] * v, stall["z"] + height,
		-(xy[1] + axis[1] * u + front[1] * v))


static func _sphere() -> SphereMesh:
	var shape := SphereMesh.new()
	shape.radius = 1.0
	shape.height = 2.0
	shape.radial_segments = 10
	shape.rings = 8
	return shape


static func _cylinder(top: float, bottom: float, sides: int) -> CylinderMesh:
	var shape := CylinderMesh.new()
	shape.top_radius = top
	shape.bottom_radius = bottom
	shape.height = 1.0
	shape.radial_segments = sides
	shape.rings = 0
	return shape


static func _coat() -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var profile := [Vector2(0.61, -0.50), Vector2(0.81, -0.45), Vector2(0.80, -0.23),
		Vector2(0.73, 0.11), Vector2(0.99, 0.32), Vector2(0.94, 0.41), Vector2(0.56, 0.50)]
	for row in range(profile.size() - 1):
		for segment in range(12):
			var left := float(segment) * TAU / 12.0
			var right := float(segment + 1) * TAU / 12.0
			var a := _around(profile[row], left)
			var b := _around(profile[row], right)
			var c := _around(profile[row + 1], right)
			var d := _around(profile[row + 1], left)
			for point: Vector3 in [a, b, c, a, c, d]:
				surface.add_vertex(point)
	surface.generate_normals()
	return surface.commit()


static func _around(profile: Vector2, angle: float) -> Vector3:
	return Vector3(cos(angle) * profile.x, profile.y, sin(angle) * profile.x)


static func _ink(hex: String) -> Color:
	return Color(hex).srgb_to_linear()


static func _paint(instance_color: bool) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.roughness = 0.82
	material.metallic = 0.015
	material.vertex_color_use_as_albedo = instance_color
	return material
