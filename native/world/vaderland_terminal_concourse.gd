class_name VaderlandTerminalConcourse
extends Node3D
## The surveyed terminal, including its portals and movement, remains in the solver.
## These accessories describe the passenger side bays outside the through lane.

const ARMILLARY: PackedScene = preload("res://world/terminal_assets/meridian-concourse-armillary.glb")
const FINISH := preload("res://world/vaderland_terminal_concourse.gdshader")
const SLATE := preload("res://world/facade_textures/slate-base.webp")
const DRAW_RANGE := 235.0
const PINS := {
	"vaderland-33": "3333e153ac809f473db60750c57f181207e0378e99e078a872a9a3d854317bed",
	"vaderland-33-playgrounds": "3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c",
	"vaderland-33-proving-east-access": "cd77696c6b53276a1a63712acd3308ecc4e9f62c55c0b48d191f325465fa0fdf",
}


class Batch:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, normal: Vector3) -> void:
		points.append_array([a,b,c,a,c,d])
		for i in 6:
			normals.append(normal)

	func segment(a: Vector3, b: Vector3, radius: float, sides: int, taper := 1.0) -> void:
		var basis := Basis.looking_at(b - a, Vector3.RIGHT if absf((b-a).normalized().y) > .98 else Vector3.UP)
		for side in sides:
			var start := TAU * side / sides
			var finish := TAU * (side + 1) / sides
			var u := basis.x * cos(start) + basis.y * sin(start)
			var v := basis.x * cos(finish) + basis.y * sin(finish)
			quad(a + u * radius, a + v * radius, b + v * radius * taper, b + u * radius * taper, (u+v).normalized())

	func revolve(profile: Array, transform: Transform3D, start: float, finish: float, segments: int) -> void:
		for section in range(1, profile.size()):
			var p: Vector2 = profile[section-1]
			var q: Vector2 = profile[section]
			var gradient := q - p
			for index in segments:
				var theta0 := lerpf(start, finish, float(index) / segments)
				var theta1 := lerpf(start, finish, float(index + 1) / segments)
				var a := Vector3(sin(theta0), 0.0, cos(theta0))
				var b := Vector3(sin(theta1), 0.0, cos(theta1))
				var near: Vector3 = transform * (a*p.x + Vector3.UP*p.y)
				var far: Vector3 = transform * (b*p.x + Vector3.UP*p.y)
				var upper_near: Vector3 = transform * (a*q.x + Vector3.UP*q.y)
				var upper_far: Vector3 = transform * (b*q.x + Vector3.UP*q.y)
				var n := (transform.basis * ((a+b)*(.5*gradient.y) - Vector3.UP*gradient.x)).normalized()
				quad(near, upper_near, upper_far, far, n)

	func box(center: Vector3, width: Vector3, transform := Transform3D.IDENTITY) -> void:
		var half := width * .5
		var vertices: Array[Vector3] = []
		for v: Vector3 in [Vector3(-1,-1,-1),Vector3(1,-1,-1),Vector3(1,1,-1),Vector3(-1,1,-1),
				Vector3(-1,-1,1),Vector3(1,-1,1),Vector3(1,1,1),Vector3(-1,1,1)]:
			vertices.append(transform * (center + v * half))
		for f: Array in [[0,1,2,3,Vector3.FORWARD],[5,4,7,6,Vector3.BACK],[4,0,3,7,Vector3.LEFT],
				[1,5,6,2,Vector3.RIGHT],[3,2,6,7,Vector3.UP],[4,5,1,0,Vector3.DOWN]]:
			quad(vertices[f[0]],vertices[f[1]],vertices[f[2]],vertices[f[3]],transform.basis*f[4])

	func mesh(material: Material) -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = points
		arrays[Mesh.ARRAY_NORMAL] = normals
		var result := ArrayMesh.new()
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		result.surface_set_material(0, material)
		return result


var stats: Dictionary = {}
var _batches: Dictionary = {}
var _surface_finishes: Array[ShaderMaterial] = []
var _practicals: Array[OmniLight3D] = []


func build(world: Dictionary, night_amount := 0.65) -> bool:
	var pin: String = str(world.get("displayed_world_sha256", ""))
	var arrivals: Dictionary = world.get("vaderland", {}).get("arrivals", {})
	if not stats.is_empty() or pin.is_empty() or PINS.get(str(world.get("id", ""))) != pin:
		return false
	if arrivals.get("asset") != "meridian-open-terminal.glb":
		return false
	name = "Meridian Terminal passenger concourse"
	var exhibit := ARMILLARY.instantiate() as Node3D
	var authored_triangles := 0
	for part: MeshInstance3D in exhibit.find_children("*", "MeshInstance3D", true, false):
		authored_triangles += int(part.mesh.surface_get_array_index_len(0) / 3.0)
		part.visibility_range_end = DRAW_RANGE
		match String(part.name):
			"Inlay": part.set_surface_override_material(0, _finish(1))
			"Light": part.set_surface_override_material(0, _pbr(Color("#ffae65"), .32, .25, Color("#ff8c3e"), 1.8))
			"Legend": part.set_surface_override_material(0, _pbr(Color("#263742"), .07, .59))
	if authored_triangles != 14876:
		exhibit.free()
		return false
	add_child(exhibit)
	_build_plaque()
	_build_kiosk(Transform3D(Basis(Vector3.UP, PI/2.0), Vector3(-12.0, .021, 337.0)), true)
	_build_kiosk(Transform3D(Basis(Vector3.UP, -PI/2.0), Vector3(12.0, .021, 319.0)), false)
	_build_passenger_floor()
	_build_ceiling_atlas()
	var palette := {
		"stone":_pbr(Color("#454b50"),.12,.46),
		"nickel":_pbr(Color("#545b69"),.73,.35),
		"bronze":_pbr(Color("#ab7244"),.76,.32),
		"brass":_pbr(Color("#ce9b58"),.77,.29),
		"walnut":_pbr(Color("#493326"),.19,.47),
		"glazing":_pbr(Color(.32,.48,.56,.32),.11,.27),
		"shade":_pbr(Color("#24292e"),.37,.43),
		"amber":_pbr(Color("#e8a168"),.21,.35,Color("#ffae5c"),1.9),
		"art":_finish(4), "floor":_finish(0), "atlas":_finish(2), "enamel":_finish(3),
	}
	var extra_triangles := 0
	for key: String in _batches:
		var batch: Batch = _batches[key]
		if batch.points.is_empty():
			continue
		var instance := MeshInstance3D.new()
		instance.name = "Concourse " + key
		instance.mesh = batch.mesh(palette[key])
		instance.visibility_range_end = DRAW_RANGE
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(instance)
		extra_triangles += int(batch.points.size() / 3.0)
	set_night_amount(night_amount)
	stats = {"armillary_triangles":authored_triangles, "additional_triangles":extra_triangles,
		"additional_material_batches":_batches.size(), "kiosks":2, "visual_accessories":true,
		"through_lane_width_m":8.6, "aisle_finish_height_m":0.017, "native_stock_collision_changed":false}
	_batches.clear()
	return true


func set_night_amount(night: float) -> void:
	for finish in _surface_finishes:
		finish.set_shader_parameter("night_amount", clampf(night, 0.0, 1.0))
	for practical in _practicals:
		practical.light_energy = lerpf(.61, 1.14, clampf(night, 0.0, 1.0))


func _batch(key: String) -> Batch:
	if not _batches.has(key):
		_batches[key] = Batch.new()
	return _batches[key]


func _finish(kind: int) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = FINISH
	material.set_shader_parameter("slate_tiles", SLATE)
	material.set_shader_parameter("kind", kind)
	_surface_finishes.append(material)
	return material


static func _pbr(color: Color, metal: float, rough: float, emit := Color.BLACK, power := 0.0) -> StandardMaterial3D:
	var finish := StandardMaterial3D.new()
	finish.albedo_color = color
	finish.metallic = metal
	finish.roughness = rough
	finish.cull_mode = BaseMaterial3D.CULL_DISABLED
	if color.a < 1.0:
		finish.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if power > 0.0:
		finish.emission_enabled = true
		finish.emission = emit
		finish.emission_energy_multiplier = power
	return finish


func _label(text: String, transform: Transform3D, color: Color, letter_size: float,
		serif := false, distant := 68.0) -> void:
	var label := Label3D.new()
	label.name = text.replace("\n", " ")
	label.text = text
	label.transform = transform
	label.font_size = 72
	label.pixel_size = letter_size / 72.0
	label.modulate = color
	label.outline_size = 0
	label.no_depth_test = false
	label.double_sided = false
	if serif:
		var font := SystemFont.new()
		font.font_names = PackedStringArray(["Georgia", "Times New Roman"])
		label.font = font
	label.visibility_range_end = distant
	add_child(label)


func _build_plaque() -> void:
	var toward := Vector3(.24,.55,.80).normalized()
	var position := Vector3(-11.12, .783, 319.77)
	var mounting := Basis.looking_at(-toward, Vector3.UP)
	_label("REFERENCE FRAMES", Transform3D(mounting, position + toward*.026 + mounting.y*.046),
		Color("#f8e5b6"),.059,false,38.0)
	_label("MERIDIAN TERMINAL", Transform3D(mounting, position + toward*.026 - mounting.y*.045),
		Color("#e1b888"),.034,false,38.0)


func _build_kiosk(pivot: Transform3D, frame_shop: bool) -> void:
	# Walk-up openings face the public hall. Doors and passage keep their stock positions.
	_batch("stone").revolve([Vector2(0,.001),Vector2(2.62,.001),Vector2(2.69,.067),
		Vector2(2.67,.114),Vector2(0,.114)],pivot,0,TAU,64)
	_batch("bronze").revolve([Vector2(2.48,.11),Vector2(2.56,.138),Vector2(2.56,.174),Vector2(2.48,.174)],pivot,0,TAU,64)
	_batch("walnut").revolve([Vector2(2.49,.173),Vector2(2.48,.552)],pivot,.86,TAU-.86,48)
	_batch("bronze").revolve([Vector2(2.47,.52),Vector2(2.53,.55),Vector2(2.52,.618),Vector2(2.46,.64)],pivot,.84,TAU-.84,48)
	_batch("glazing").revolve([Vector2(2.474,.633),Vector2(2.466,2.69)],pivot,.87,TAU-.87,48)
	_batch("walnut").revolve([Vector2(2.446,.12),Vector2(2.441,2.66)],pivot,2.20,4.08,20)
	_batch("bronze").revolve([Vector2(2.37,2.57),Vector2(2.55,2.58),Vector2(2.62,2.73),
		Vector2(2.59,2.83),Vector2(2.42,2.89)],pivot,0,TAU,64)
	_batch("amber").revolve([Vector2(2.596,2.728),Vector2(2.603,2.765)],pivot,0,TAU,64)
	_batch("nickel").revolve([Vector2(2.48,2.77),Vector2(2.57,2.80),Vector2(2.52,2.99),
		Vector2(2.37,3.19),Vector2(2.06,3.38),Vector2(1.62,3.53),Vector2(1.08,3.62),
		Vector2(.49,3.66),Vector2(0,3.67)],pivot,0,TAU,64)
	_batch("enamel").revolve([Vector2(2.43,2.789),Vector2(2.488,2.91),Vector2(2.41,3.08),
		Vector2(2.31,3.18),Vector2(2.07,3.34),Vector2(1.62,3.514),Vector2(1.33,3.57)],
		pivot,-.93,.93,24)
	for lip: Vector2 in [Vector2(2.528,2.98),Vector2(2.389,3.20),Vector2(2.075,3.39),Vector2(1.645,3.538)]:
		_batch("bronze").revolve([lip-Vector2(.006,.007),lip+Vector2(.012,.009)],pivot,0,TAU,64)
	for i in 17:
		var angle := lerpf(.86, TAU-.86, float(i)/16.0)
		var direction := Vector3(sin(angle),0,cos(angle))
		_batch("brass").segment(pivot * (direction*2.487+Vector3.UP*.18),
			pivot * (direction*2.475+Vector3.UP*2.71),.030 if i not in [0,16] else .060,8)
	for i in 12:
		var a := float(i) * TAU / 12.0
		var radial := Vector3(sin(a),0.0,cos(a))
		var dome := [Vector2(2.521,2.984),Vector2(2.378,3.19),Vector2(2.069,3.382),Vector2(1.624,3.533),
			Vector2(1.084,3.617),Vector2(.491,3.662)]
		for j in range(1,dome.size()):
			var q: Vector2 = dome[j-1]
			var r: Vector2 = dome[j]
			_batch("bronze").segment(pivot*(radial*q.x+Vector3.UP*q.y),pivot*(radial*r.x+Vector3.UP*r.y),.018,6)
	_batch("shade").box(Vector3(0,2.654,2.582),Vector3(2.81,.335,.062),pivot)
	_batch("brass").box(Vector3(0,2.827,2.594),Vector3(2.81,.023,.027),pivot)
	_batch("brass").box(Vector3(0,2.479,2.590),Vector3(2.81,.022,.026),pivot)
	var sign := pivot * Transform3D(Basis.IDENTITY, Vector3(0,2.65,2.62))
	_label("Vader's Frame Shop" if frame_shop else "Vader's Taxes", sign, Color("#ffe0a0"), .249, true)
	var banner := pivot * Transform3D(Basis.IDENTITY, Vector3(0,2.385,2.17))
	_label("Frames for every frame of reference" if frame_shop else "Meridian Revenue Office",
		banner,Color("#e9c392"),.112)
	# Swept desk front and an open side facing the pedestrian bay.
	_batch("walnut").revolve([Vector2(1.57,.173),Vector2(1.57,.977)],pivot,-.69,.69,26)
	_batch("brass").revolve([Vector2(1.575,.25),Vector2(1.587,.278)],pivot,-.69,.69,26)
	_batch("nickel").revolve([Vector2(1.17,.969),Vector2(1.64,.969),Vector2(1.66,.999),
		Vector2(1.64,1.039),Vector2(1.17,1.039),Vector2(1.17,.969)],pivot,-.72,.72,28)
	if frame_shop:
		_build_frame_rack(pivot)
	else:
		_build_tax_desk(pivot)
	for sample: Vector3 in [Vector3(-1.22,2.56,.47),Vector3(1.22,2.56,.47),Vector3(0,2.72,-1.28)]:
		_batch("amber").segment(pivot*(sample-Vector3.UP*.044),pivot*sample,.110,16,.9)
		var lamp := OmniLight3D.new()
		lamp.position = pivot * (sample-Vector3.UP*.10)
		lamp.light_color = Color("#ffbc83")
		lamp.omni_range = 6.0
		lamp.omni_attenuation = 1.8
		_practicals.append(lamp)
		add_child(lamp)


func _build_frame_rack(pivot: Transform3D) -> void:
	for frame: Vector4 in [Vector4(-1.26,1.08,.52,.64),Vector4(-.58,1.12,.56,.73),Vector4(.22,1.13,.72,.79),
			Vector4(1.13,1.08,.57,.61),Vector4(-1.11,1.96,.64,.66),Vector4(-.26,2.04,.72,.57),Vector4(.82,1.96,.95,.66)]:
		var z := -2.04 + absf(frame.x)*.18
		var center := Vector3(frame.x,frame.y,z)
		_batch("shade").box(center,Vector3(frame.z,frame.w,.06),pivot)
		_batch("art").box(center+Vector3.BACK*.045,Vector3(frame.z*.86,frame.w*.84,.021),pivot)
		for side: float in [-1.0,1.0]:
			_batch("brass").box(center+Vector3(0,side*frame.w*.5,.062),Vector3(frame.z+.050,.053,.041),pivot)
			_batch("brass").box(center+Vector3(side*frame.z*.5,0,.062),Vector3(.050,frame.w,.041),pivot)
	_batch("walnut").box(Vector3(-1.45,.75,-1.18),Vector3(.42,1.19,.56),pivot)
	_batch("bronze").box(Vector3(-1.45,1.37,-1.18),Vector3(.51,.048,.58),pivot)


func _build_tax_desk(pivot: Transform3D) -> void:
	for x: float in [-.56,.55]:
		_batch("shade").box(Vector3(x,1.064,1.35),Vector3(.272,.042,.205),pivot)
		_batch("nickel").segment(pivot*Vector3(x,1.08,1.35),pivot*Vector3(x,1.21,1.35),.026,10)
		_batch("shade").box(Vector3(x,1.31,1.35),Vector3(.364,.211,.041),pivot)
		_batch("enamel").box(Vector3(x,1.31,1.375),Vector3(.330,.178,.008),pivot)
		_batch("brass").box(Vector3(x,1.232,1.381),Vector3(.118,.004,.004),pivot)
	_batch("walnut").box(Vector3(0,.858,-1.79),Vector3(2.8,1.42,.40),pivot)
	_batch("bronze").box(Vector3(0,1.602,-1.79),Vector3(2.89,.052,.463),pivot)
	for j in 7:
		_batch("brass").box(Vector3(-1.18 + .393*j,1.01,-1.567),Vector3(.115,.037,.022),pivot)


func _build_passenger_floor() -> void:
	# The through lane uses a flush finish on the same flat surveyed support.
	# This visual surface has no body, curb, barrier or changes to the route.
	_batch("floor").quad(Vector3(-4.84,.017,347.85),Vector3(4.84,.017,347.85),
		Vector3(4.84,.017,277.0),Vector3(-4.84,.017,277.0),Vector3.UP)
	# North/south ranges follow only the straight inboard route, whose edge is x=±4.3.
	for side: float in [-1.0,1.0]:
		var previous := Vector3(side*5.0,.017,347.85)
		for j in range(1, 38):
			var v := float(j) / 37.0
			var width := 19.0 * pow(maxf(0.0, sin(v*PI)),.8)
			var next := Vector3(side*(5.0+width),.017,lerpf(347.85,277.0,v))
			var a := Vector3(side*4.84,.017,previous.z)
			var b := Vector3(side*4.84,.017,next.z)
			_batch("floor").quad(a,b,next,previous,Vector3.UP)
			previous = next


func _build_ceiling_atlas() -> void:
	var axis := Transform3D(Basis.IDENTITY, Vector3(0,14.550,303.0))
	_batch("atlas").revolve([Vector2(0,-.038),Vector2(6.05,-.038)],axis,0,TAU,72)
	_batch("bronze").revolve([Vector2(5.99,-.056),Vector2(6.10,-.065),Vector2(6.14,-.036),
		Vector2(6.14,.018)],axis,0,TAU,72)
	_batch("amber").revolve([Vector2(6.065,-.066),Vector2(6.088,-.067)],axis,0,TAU,72)
