extends SceneTree
## Render synthetic geometry only. Run on a Forward+ device with an isolated
## profile, --fixed-fps 60 and --script. Append -- --baseline for R07 or preflight.
const Motion := preload("res://world/light_motion.gd")
const SIZE := Vector2i(960, 540)
const EDGE := Rect2i(8, 170, 112, 204)
const CENTRE := Rect2i(400, 220, 160, 100)
const NEAR := Rect2i(808, 245, 108, 50)
const HUD := Rect2i(801, 355, 136, 32)
const DISTANT := Rect2i(10, 10, 122, 72)
const LIGHTS := Rect2i(10, 455, 125, 62)
var scene := SubViewport.new()
var camera := Camera3D.new()
var actor := Node3D.new()
var motion := Motion.new()
var failures: Array[String] = []


func _initialize() -> void:
	root.unfocusable = true
	run.call_deferred()


func _target(depth: float, top: float, bottom: float, left := 0., right := 1., peak := .7) -> void:
	var span := Vector2(float(SIZE.x) / SIZE.y, 1.) * (2. * depth * tan(deg_to_rad(camera.fov * .5)))
	var board := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = span * Vector2(right-left, bottom-top)
	board.mesh = quad
	board.position = Vector3(span.x * (left+right-1.) * .5, span.y * (1.-top-bottom) * .5, -depth)
	var material := ShaderMaterial.new()
	material.shader = Shader.new()
	material.shader.code = """
shader_type spatial;
render_mode unshaded, fog_disabled;
uniform float peak;
void fragment() {
	float line = step(.56, fract(UV.x * 72.));
	ALBEDO = mix(vec3(.012,.024,.048), vec3(.75,.94,1.)*peak, line);
}
"""
	material.set_shader_parameter("peak", peak)
	board.material_override = material
	scene.add_child(board)


func _fixture() -> void:
	scene.size = SIZE
	scene.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	scene.msaa_3d = Viewport.MSAA_2X
	root.add_child(scene)
	scene.add_child(camera)
	camera.fov = 48.
	camera.far = 600.
	camera.set_meta("vtx_travelling_view", true)
	scene.add_child(actor)
	scene.add_child(motion)
	_target(450., 0., 1.)
	_target(20., .18, 1.)
	_target(18., .81, 1., 0., 1., 3.)
	_target(3., .42, .58, .82, .98)
	for i in 34:
		var tick := ColorRect.new()
		tick.position = HUD.position + Vector2i(4*i,0)
		tick.size = Vector2(4,32)
		tick.color = Color.WHITE if i%2 else Color.BLACK
		scene.add_child(tick)


func _read(label: String, level: float, speed := 23., light := 0., focus := 0.) -> Image:
	var view := {"active":true, "observation":{"velocity_world_m_s":[0.,speed,0.]}}
	camera.set_meta("vtx_motion_blur", level)
	camera.set_meta("vtx_light_motion", light)
	camera.set_meta("vtx_depth_of_field", focus)
	# The final eye is identical for every shot, only its approach changes.
	await process_frame
	camera.position = Vector3(0., 0., speed/60.)
	motion.update(view, actor, camera)
	await process_frame
	camera.position = Vector3.ZERO
	motion.update(view, actor, camera)
	await RenderingServer.frame_post_draw
	var shot := scene.get_texture().get_image()
	var output := OS.get_environment("VTX_OPTICS_OUTPUT")
	if not output.is_empty() and shot.save_png(output.path_join(label+".png")) != OK:
		failures.append("save "+label)
	return shot


func _difference(a: Image, b: Image, rect: Rect2i) -> float:
	var sum := 0.
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			sum += absf(a.get_pixel(x,y).g - b.get_pixel(x,y).g)
	return sum * 255. / float(rect.get_area())


func run() -> void:
	if RenderingServer.get_current_rendering_method() != "forward_plus":
		push_error("Run with Forward+ and --fixed-fps 60.")
		quit(1)
		return
	_fixture()
	await RenderingServer.frame_post_draw
	var off := await _read("off", 0.)
	var baseline := OS.get_cmdline_user_args().has("--baseline")
	var high: Image
	var last := 0.
	for level in [.25, .5, 1.]:
		var shot := await _read("scene-%d" % int(level*100.), level)
		var edge := _difference(off, shot, EDGE)
		print(JSON.stringify({"level":level, "edge_mean_abs_green_8bit":edge}))
		if not baseline and edge <= last + .5:
			failures.append("weak or unordered blur at "+str(level))
		high = shot
		last = edge
		for rect in [NEAR, HUD, CENTRE, DISTANT]:
			if off.get_region(rect).get_data() != shot.get_region(rect).get_data():
				failures.append("changed protected region "+str(rect))
	var combined := await _read("combined", 1., 23., 1., 1.)
	if not baseline:
		if _difference(combined, high, EDGE) > 0.:
			failures.append("light trails changed non-emissive scene blur")
		if _difference(combined, high, LIGHTS) < .5:
			failures.append("light trails missing in combined mode")
		for rect in [CENTRE, HUD, NEAR]:
			if off.get_region(rect).get_data() != combined.get_region(rect).get_data():
				failures.append("combined pass changed protected region "+str(rect))
	var hot := await _read("lights", 0., 23., 1.)
	var focus := await _read("focus", 0., 0., 0., 1.)
	var still := await _read("stationary", 1., 0., 1.)
	if not baseline and _difference(combined, focus, DISTANT) > 0.:
		failures.append("combined pass changed far focus")
	var light_change := _difference(off, hot, LIGHTS)
	var focus_change := _difference(off, focus, DISTANT)
	print(JSON.stringify({"lights":light_change, "distant_focus":focus_change}))
	if not baseline and (light_change <= .5 or focus_change <= .5):
		failures.append("independent light or focus pass missing")
	if _difference(off, hot, EDGE) > 0. or _difference(off, focus, EDGE) > 0.:
		failures.append("independent pass affected ordinary scenery")
	if off.get_data() != still.get_data():
		failures.append("stationary blur")
	print(JSON.stringify({"failures":failures}))
	quit(0 if failures.is_empty() else 1)
