class_name VaderlandTerminalConcourse
extends Node3D
## The surveyed terminal, including its portals and movement, remains in the solver.
## These accessories describe the passenger side bays outside the through lane.

const ARMILLARY: PackedScene = preload("res://world/terminal_assets/meridian-concourse-armillary.glb")
const FINISH := preload("res://world/vaderland_terminal_concourse.gdshader")
const SLATE := preload("res://world/facade_textures/slate-base.webp")
# The runway centreline passes 300 m from the open passenger hall.
const DRAW_RANGE := 470.0
const DRAW_MARGIN := 35.0
const PINS := {
	"vaderland-33": "3333e153ac809f473db60750c57f181207e0378e99e078a872a9a3d854317bed",
	"vaderland-33-playgrounds": "3f3f9026212a3ec98d5b174e5c902339f1fdcb93d7212601bc5252e7e731e16c",
	"vaderland-33-meridian": "99188c1472f474e035d9fd827375f0aece8afb07d9e60ba1fb30184de93bd491",
	"vaderland-33-loop-approaches": "3246de7571f50e2af2fb7edaf41094db32ff590ca3ff6275e69efde70e85d607",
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
var owned_ids := {}
var _batches: Dictionary = {}
var _surface_finishes: Array[ShaderMaterial] = []
var _practicals: Array[OmniLight3D] = []
var _pickup_lights: Array[SpotLight3D] = []
var _diffuser: StandardMaterial3D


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
		part.visibility_range_end_margin = DRAW_MARGIN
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
	_build_survey(world.get("obstacles", []))
	_diffuser = _pbr(Color("e9c694"),.12,.38,Color("ffd19b"),.91)
	var palette := {
		"silver":_pbr(Color("a3aeb1"),.42,.37),
		"graphite":_pbr(Color("344150"),.42,.39),
		"reveal":_pbr(Color("17222e"),.23,.49),
		"copper":_pbr(Color("966747"),.55,.38),
		"linen":_pbr(Color("999389"),.11,.54),
		"diffuser":_diffuser,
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
		# The armillary and kiosk accessories are near-field detail. The
		# surveyed shells replace real buildings and stay visible in flight.
		if key not in ["silver","graphite","reveal","copper","linen","diffuser"]:
			instance.visibility_range_end = DRAW_RANGE
			instance.visibility_range_end_margin = DRAW_MARGIN
			instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		elif key == "diffuser":
			instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(instance)
		extra_triangles += int(batch.points.size() / 3.0)
	set_night_amount(night_amount)
	stats = {"armillary_triangles":authored_triangles, "additional_triangles":extra_triangles,
		"additional_material_batches":_batches.size(), "kiosks":2, "visual_accessories":true,
		"through_lane_width_m":8.6, "aisle_finish_height_m":0.017, "native_stock_collision_changed":false,
		"matched_obstacles":owned_ids.size()}
	_batches.clear()
	return true


func set_night_amount(night: float) -> void:
	var dusk := clampf(night, 0.0, 1.0)
	if _diffuser:
		_diffuser.emission_energy_multiplier = lerpf(.29,1.34,dusk)
	for lamp in _pickup_lights:
		lamp.light_energy = lerpf(.11,3.15,dusk)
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


# The seven pickup column pairs are handled by the airfield. Each roof
# extrusion uses its own measured rising chord. Its original section runs
# from the 7.920 m soffit edge to the 8.316 m rolled lip and 1.280 m ridge.
class Canopy:
	var x0: float
	var x1: float
	var z: float
	var datum: float
	var slope: float

	func fit(part: Dictionary) -> bool:
		if part.vertices.size() != 14 or absf(float(part.half[1])-8.316) > .001:
			return false
		var half: float = part.half[0]
		var left := INF
		var right := INF
		for v: Array in part.vertices:
			if v[0] < 0:
				left = minf(left,v[2])
			else:
				right = minf(right,v[2])
		if not is_finite(left) or not is_finite(right):
			return false
		# The survey overlaps adjacent 12 m fields by 35 mm at bearings.
		x0 = ceilf(float(part.center[0]) - half)
		x1 = floorf(float(part.center[0]) + half)
		z = -float(part.center[1])
		slope = (right-left)/(2.0*half)
		datum = float(part.center[2])+left+(x0-float(part.center[0])+half)*slope
		return is_equal_approx(x1-x0,12.0)

	func at(x: float, across: float, above: float) -> Vector3:
		return Vector3(x,datum + (x-x0)*slope + above,z + across)

	# Sweep a rolled sheet around the shell, clockwise from the crown
	# out to the rim and underneath. The opposite eave mirrors the winding.
	func sheet(batch: Batch, side: float, profile: Array, a: float, b: float) -> void:
		for i in range(1,profile.size()):
			var u: Vector2 = profile[i-1]
			var v: Vector2 = profile[i]
			var p := at(a,side*u.x,u.y)
			var q := at(b,side*u.x,u.y)
			var r := at(b,side*v.x,v.y)
			var s := at(a,side*v.x,v.y)
			var normal := ((s-p).cross(q-p)*side).normalized()
			if side > 0:
				batch.quad(p,q,r,s,normal)
			else:
				batch.quad(p,s,r,q,normal)

	# A solid, variable-depth cross beam. Both the sloping web and its
	# bottom flange remain above the clear chord, including at the ends.
	func web(batch: Batch, x: float, width: float, shape: Array, side: float) -> void:
		var lo := maxf(x0,x-width*.5)
		var hi := minf(x1,x+width*.5)
		sheet(batch,side,shape,lo,hi)
		for end: float in [-1.,1.]:
			var u := lo if end < 0.0 else hi
			for i in range(1,floori((shape.size()-1)*.5)):
				var a: Vector2 = shape[i-1]
				var b: Vector2 = shape[i]
				var c: Vector2 = shape[-i-2]
				var d: Vector2 = shape[-i-1]
				var p := at(u,side*a.x,a.y)
				var q := at(u,side*b.x,b.y)
				var r := at(u,side*c.x,c.y)
				var s := at(u,side*d.x,d.y)
				if end*side > 0:
					batch.quad(p,s,r,q,Vector3.RIGHT*end)
				else:
					batch.quad(p,q,r,s,Vector3.RIGHT*end)

	func rib(batch: Batch, x: float, width: float, side: float, high: Array, low: Array) -> void:
		var outline := high.duplicate()
		for i in range(low.size()-1,-1,-1):
			outline.append(low[i])
		outline.append(high[0])
		web(batch,x,width,outline,side)


func _build_survey(obstacles: Array) -> void:
	for part: Dictionary in obstacles:
		var id: String = part.id
		if part.get("kind") != "mesh":
			continue
		if id.begins_with("pickup-canopy-"):
			var span := Canopy.new()
			if not span.fit(part):
				continue
			_pickup(span)
		elif id.begins_with("hall-pier-"):
			_hall_pier(part)
		elif id in ["engineering-south-wall","engineering-return","compliance-return"]:
			_gallery_wall(part)
		elif id in ["compliance-desk","dispatch-desk","operations-control-console"]:
			_counter(part)
		else:
			continue
		owned_ids[id] = true


func _pickup(span: Canopy) -> void:
	var alloy := _batch("silver")
	var beam := _batch("graphite")
	var dark := _batch("reveal")
	var metal := _batch("copper")
	var light := _batch("diffuser")
	var a := span.x0
	var b := span.x1
	for side: float in [-1.0,1.0]:
		# The crown, rolled cap and lower shoe share a narrow recessed
		# drainage seam. A protected guide follows the two outer edges.
		span.sheet(beam,side,[Vector2(0,1.267),Vector2(7.35,.718)],a,b)
		span.sheet(alloy,side,[Vector2(7.35,.718),Vector2(7.47,.678),Vector2(8.115,.400),
			Vector2(8.207,.355),Vector2(8.221,.330),Vector2(8.209,.306),Vector2(8.151,.28),
			Vector2(8.025,.278)],a,b)
		span.sheet(dark,side,[Vector2(8.025,.278),Vector2(8.005,.255),
			Vector2(7.985,.137),Vector2(8.047,.137)],a,b)
		span.sheet(light,side,[Vector2(8.038,.232),Vector2(8.025,.174),
			Vector2(7.999,.164)],a+.32,b-.32)
		span.sheet(alloy,side,[Vector2(8.047,.137),Vector2(8.018,.105),Vector2(7.94,.039),
			Vector2(7.894,.011),Vector2(7.826,.002),Vector2(7.417,.002),Vector2(7.35,.029),
			Vector2(7.283,.085),Vector2(7.254,.145)],a,b)
		span.sheet(metal,side,[Vector2(7.254,.145),Vector2(7.19,.212),Vector2(7.083,.24)],a,b)
		# Deep satin soffit, with sight lines through the cross frames.
		span.sheet(beam,side,[Vector2(7.083,.24),Vector2(6.37,.423),Vector2(4.25,.651),
			Vector2(2.55,.769),Vector2(0,.842)],a,b)
		for d: float in [2.5,5.75]:
			var h := .69 if d < 4.0 else .365
			span.sheet(dark,side,[Vector2(d+.166,h+.147),Vector2(d+.15,h),Vector2(d-.15,h),
				Vector2(d-.166,h+.147)],a,b)
			span.sheet(light,side,[Vector2(d+.057,h-.01),Vector2(d-.057,h-.01)],a+.38,b-.38)
		for i in 4:
			var middle := a+1.5+i*3.0
			for d: float in [0.76,1.42,3.11,3.68,4.83,6.42]:
				var h := .80-.0084*d*d
				span.sheet(metal,side,[Vector2(d+.04,h+.047),Vector2(d,h),Vector2(d-.04,h+.047)],middle-1.48,middle+1.48)
		# Deep flanged frames land on the column axes at both ends.
		var upper := [Vector2(0,.86),Vector2(3.9,.76),Vector2(6.20,.53),Vector2(7.65,.41)]
		var low := [Vector2(0,.30),Vector2(3.9,.24),Vector2(6.20,.118),Vector2(7.65,.085)]
		for i in 5:
			var x := a+i*3.
			var full := i == 0 or i == 4
			var w := .29 if full else .098
			var lower := low.duplicate()
			if not full:
				for j in low.size():
					lower[j] = low[j].lerp(upper[j],.44)
			span.rib(beam,x,w,side,upper,lower)
			var flange := []
			for v: Vector2 in lower:
				flange.append(v-Vector2(0,.073 if full else .038))
			span.rib(alloy,x,w*1.95,side,lower,flange)
			# The raised standing seams die into the rolled cap.
			span.rib(alloy,x,.093,side,[Vector2(0,1.28),Vector2(7.35,.731)],
				[Vector2(0,1.246),Vector2(7.35,.70)])
		for end: float in [-1.,1.]:
			var x := a if end > 0 else b
			# Each half-shoe is built on its own chord. At the internal
			# bearings the two meet over the 740 mm column head.
			var seat := Transform3D(Basis(Vector3.UP,0.0 if side > 0 else PI),span.at(x,0.,0.))
			var near := Vector3(side*end*.27,.043+span.slope*end*.27,7.064)
			var far := Vector3(side*end*2.19,.392+span.slope*end*2.19,6.65)
			_blade(alloy,seat,near,far,.226,.124,.094)
			_blade(metal,seat,near+Vector3.BACK*.012,far+Vector3.BACK*.012,.083,.046,.026)
			span.rib(beam,x,1.29,side,[Vector2(6.84,.232),Vector2(7.90,.175)],
				[Vector2(6.84,.054),Vector2(7.90,.024)])
			span.rib(alloy,x,1.10,side,[Vector2(6.87,.081),Vector2(7.91,.063)],
				[Vector2(6.87,.046),Vector2(7.91,.004)])
			for d: float in [6.47,7.01]:
				alloy.segment(span.at(x+end*.14,side*d,.102),span.at(x+end*2.65,side*(d-.74),.44),.080,8)
			for i in 3:
				var u := x+end*(.08+.14*i)
				metal.segment(span.at(u,side*6.98,.011),span.at(u,side*6.98,.103),.060,8)
		if is_equal_approx(a,-36.0) or is_equal_approx(b,36.0):
			var edge := a if a < 0 else b
			# Seal the two end returns only. Interior bearings share the
			# transparent length of the recessed fascia.
			var top := [Vector2(0,1.267),Vector2(4.25,.949),Vector2(7.08,.738),Vector2(7.9,.482)]
			var bottom := [Vector2(0,.842),Vector2(4.25,.651),Vector2(7.08,.239),Vector2(7.9,.015)]
			span.rib(beam,edge,.095,side,top,bottom)
	if int(a) in [-36,-12,12]:
		var lamp := SpotLight3D.new()
		lamp.position = span.at(b-.56,0,.22)
		lamp.rotation.x = -PI*.5
		lamp.light_color = Color("ffd9a2")
		lamp.spot_angle = 54.0
		lamp.spot_range = 17.5
		lamp.spot_attenuation = 2.0
		lamp.light_volumetric_fog_energy = 2.25
		lamp.shadow_enabled = true
		lamp.distance_fade_shadow = 56.0
		lamp.distance_fade_enabled = true
		lamp.distance_fade_begin = 110.0
		lamp.distance_fade_length = 56.0
		_pickup_lights.append(lamp)
		add_child(lamp)

# Four flared blanks carry the drum. Work within the apothem of the
# faceted survey at each end instead of fitting the larger bounding box.
static func _inradius(part: Dictionary, y: float) -> float:
	var radius := INF
	for plane: Array in part.planes:
		var axis := Vector2(plane[0],plane[1]).length()
		if axis > .01:
			radius = minf(radius,-(float(plane[2])*y + float(plane[3]))/axis)
	return radius-.004


static func _blade(batch: Batch, pivot: Transform3D, lo: Vector3, hi: Vector3,
		foot: float, head: float, depth: float) -> void:
	# 'lo' and 'hi' lie on the outward face, with the return behind them.
	var a := lo-Vector3.RIGHT*foot
	var b := lo+Vector3.RIGHT*foot
	var c := hi+Vector3.RIGHT*head
	var d := hi-Vector3.RIGHT*head
	var inset := Vector3.FORWARD*depth
	for f: Array in [[a,d,c,b],[a+inset,b+inset,c+inset,d+inset],[a,b,b+inset,a+inset],
			[c,d,d+inset,c+inset],[a,a+inset,d+inset,d],[b,c,c+inset,b+inset]]:
		var n: Vector3 = (f[2]-f[0]).cross(f[1]-f[0]).normalized()
		batch.quad(pivot*f[0],pivot*f[1],pivot*f[2],pivot*f[3],pivot.basis*n)


func _hall_pier(part: Dictionary) -> void:
	var y: float = part.half[2]
	var h := y*2.
	var pivot := Transform3D(Basis.IDENTITY,Vector3(part.center[0],float(part.center[2])-y,-float(part.center[1])))
	var foot := _inradius(part,-y)
	var head := _inradius(part,y)
	var dark := _batch("graphite")
	var metal := _batch("silver")
	var copper := _batch("copper")
	var glow := _batch("diffuser")
	dark.revolve([Vector2(foot,0),Vector2(foot,1.52),Vector2(foot*.77,1.88),
		Vector2(foot*.72,h*.63),Vector2(head*.76,h-1.10),Vector2(head*.82,h)],pivot,0,TAU,48)
	metal.revolve([Vector2(foot,.63),Vector2(foot+.014,.68),Vector2(foot+.026,1.42),
		Vector2(foot+.028,1.54),Vector2(foot-.013,1.61)],pivot,0,TAU,48)
	copper.revolve([Vector2(foot-.013,1.61),Vector2(foot+.045,1.68),Vector2(foot+.026,1.75),
		Vector2(foot-.08,1.86)],pivot,0,TAU,48)
	glow.revolve([Vector2(foot+.034,1.74),Vector2(foot+.017,1.78)],pivot,0,TAU,48)
	for i in 10:
		var local := pivot*Transform3D(Basis(Vector3.UP,i*TAU/10.),Vector3.ZERO)
		_blade(metal,local,Vector3(0,1.76,foot+.015),Vector3(0,h*.63,foot+.29),.158,.108,.381)
		_blade(metal,local,Vector3(0,h*.63,foot+.29),Vector3(0,h-.82,head-.142),.108,.300,.57)
		_blade(copper,local,Vector3(0,1.87,foot+.027),Vector3(0,h*.63,foot+.302),.026,.021,.033)
		for level: float in [1.97,h-.96]:
			var r := foot+.038 if level < 2.0 else head-.132
			dark.segment(local*Vector3(0,level,r-.02),local*Vector3(0,level,r+.015),.055,6)
	# The bell flares at the actual ceiling bearing. A recessed amber
	# ring picks up the same colour as the passenger hall's atlas.
	metal.revolve([Vector2(head-.36,h-1.35),Vector2(head-.21,h-1.08),
		Vector2(head-.095,h-.96),Vector2(head-.073,h-.91),Vector2(head-.073,h-.79),
		Vector2(head-.16,h-.76)],pivot,0,TAU,56)
	glow.revolve([Vector2(head-.143,h-.75),Vector2(head-.137,h-.68)],pivot,0,TAU,56)
	copper.revolve([Vector2(head-.18,h-.67),Vector2(head-.073,h-.59),Vector2(head-.055,h-.51)],pivot,0,TAU,56)
	dark.revolve([Vector2(head-.055,h-.51),Vector2(head-.098,h-.41),Vector2(head-.098,h-.17),
		Vector2(head-.014,h-.13),Vector2(head,h)],pivot,0,TAU,56)


func _gallery_wall(part: Dictionary) -> void:
	var crosswise: bool = part.half[0] < part.half[1]
	var h := 2.0*float(part.half[2])
	var d := minf(part.half[0],part.half[1])
	var length := 2.0*maxf(part.half[0],part.half[1])
	var pivot := Transform3D(Basis(Vector3.UP,PI*.5 if crosswise else 0.0),
		Vector3(part.center[0],float(part.center[2])-h*.5,-float(part.center[1])))
	var count := roundi(length/3.37)
	var pitch := length/count
	var web := _batch("graphite")
	var reveal := _batch("reveal")
	var sill := _batch("silver")
	var finishing := _batch("linen")
	var glow := _batch("diffuser")
	var bronze := _batch("copper")
	reveal.box(Vector3(0,h*.5,0),Vector3(length-.046,h-.04,d*.79),pivot)
	web.box(Vector3(0,.54,0),Vector3(length,1.08,2.*d),pivot)
	sill.box(Vector3(0,h-.24,0),Vector3(length,.48,2.*d),pivot)
	for side: float in [-1.,1.]:
		var local := pivot*Transform3D(Basis(Vector3.UP,PI if side < 0. else 0.),Vector3.ZERO)
		var line := h*.64
		for i in count:
			var x := -length*.5 + (i+.5)*pitch
			var prismatic: bool = (i % 3 == 1) and part.id != "compliance-return"
			var panel := web if prismatic else finishing
			var toe := Vector3(x,1.16,d*.81)
			var shoulder := Vector3(x,line-.29,d*.69)
			_blade(panel,local,toe,shoulder,pitch*.461,pitch*.401,.17)
			if prismatic:
				for j in 10:
					web.box(Vector3(x,1.5+.319*j,d*.879),Vector3(pitch*.704,.076,.064),local)
			var slope := -.115 if i%2 == 0 else .115
			var leg := Vector3(x+pitch*slope,line+.18,d-.024)
			var end := Vector3(x-pitch*slope,h-.48,d-.01)
			_blade(sill,local,leg,end,.093,.157,.24)
			for j in 3:
				bronze.box(Vector3(x,line+.53+.50*j,d*.59),Vector3(pitch-.22,.056,.082),local)
			glow.box(Vector3(x,line+.128,d*.89),Vector3(pitch-.34,.047,.038),local)
		for i in count+1:
			var x := lerpf(-length*.5+.089,length*.5-.089,float(i)/count)
			_blade(sill,local,Vector3(x,1.08,d-.017),Vector3(x,line,d),.082,.068,.22)
			web.box(Vector3(x,h*.82,d*.70),Vector3(.078,h*.30,.21),local)
		bronze.box(Vector3(0,1.091,d-.071),Vector3(length,.056,.142),local)
		sill.box(Vector3(0,line-.081,d-.088),Vector3(length,.287,.176),local)
		web.box(Vector3(0,line+.216,d-.06),Vector3(length,.13,.12),local)


func _counter(part: Dictionary) -> void:
	var h := 2.0*float(part.half[2])
	var d: float = part.half[1]
	var length := 2.0*float(part.half[0])
	var pivot := Transform3D(Basis.IDENTITY,Vector3(part.center[0],float(part.center[2])-h*.5,-float(part.center[1])))
	var count := maxi(1,roundi(length/1.82))
	var pitch := length/count
	var top := _batch("silver")
	var web := _batch("graphite")
	var edge := _batch("copper")
	var recess := _batch("reveal")
	var light := _batch("diffuser")
	recess.box(Vector3(0,h*.449,0),Vector3(length-.224,h*.898,d*1.15),pivot)
	web.box(Vector3(0,.13,0),Vector3(length-.12,.26,d*1.56),pivot)
	top.box(Vector3(0,h-.053,0),Vector3(length,.106,2.*d-.088),pivot)
	for side: float in [-1.,1.]:
		var local := pivot*Transform3D(Basis(Vector3.UP,PI if side<0 else 0.0),Vector3.ZERO)
		edge.box(Vector3(0,h-.083,d-.026),Vector3(length-.011,.044,.052),local)
		light.box(Vector3(0,h-.146,d*.913),Vector3(length-.18,.019,.024),local)
		for i in count:
			var x := (i+.5)*pitch-length*.5
			_blade(web,local,Vector3(x,.27,d*.69),Vector3(x,h-.169,d*.91),pitch*.424,pitch*.48,.072)
			_blade(edge,local,Vector3(x,.279,d*.698),Vector3(x,h-.169,d*.92),.032,.061,.033)
		for i in count+1:
			var x := lerpf(-length*.5+.043,length*.5-.043,float(i)/count)
			top.box(Vector3(x,h*.522,d*.723),Vector3(.078,h*.602,d*.351),local)
