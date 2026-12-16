extends SceneTree
## Offline windowed fixture. The only scene is a camera and a box.

const Workspace = preload("res://ui/road_cockpit_workspace.gd")
const RenderSize = preload("res://graphics/render_size_probe.gd")
const LOGICAL := Vector2(1920, 1080)
const SIZES := [Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3840, 2160), Vector2i(1920, 1080)]

var workspace := Workspace.new()
var circuit := preload("res://ui/meridian_circuit.gd").new()
var probe := RenderSize.new()
var hud_rects := {}
var failures: Array[String] = []
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures.append(label)
		push_error(label)


func _run() -> void:
	if RenderingServer.get_rendering_device() == null or root.mode != Window.MODE_WINDOWED:
		push_error("Use a windowed Forward+ Vulkan or D3D12 fixture")
		quit(1)
		return
	root.borderless = true
	root.add_child(workspace)
	workspace.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	workspace.show_flight_instrument(true, true)
	workspace.show_view_bearing(Vector3.FORWARD)
	workspace.mount_circuit(circuit)
	circuit.text = "F01   03:54.22     ·     LAST   04:11.52     ·     BRAKE   /   F01 right bend"
	circuit.show()
	for slot in 6:
		var tool := Button.new()
		tool.custom_minimum_size.x = 110.0
		workspace.viewport_tools.add_child(tool)
	var camera := Camera3D.new()
	root.add_child(camera)
	workspace.mount_camera(camera)
	RenderSize.attach(camera, probe)
	probe.enabled = true
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	box.position.z = -3.0
	root.add_child(box)
	workspace.scene_viewport.disable_3d = false
	# Keep the same dock state across each physical resize, then exercise
	# logical resizing independently at the new window dimensions.
	var docked := true
	for requested: Vector2i in SIZES:
		root.size = requested
		await _sample(requested, docked)
		docked = not docked
		workspace.set_mission_open(docked)
		workspace.set_systems_open(docked)
		await _sample(requested, docked)
	print(JSON.stringify({"checks":checks, "failures":failures}))
	probe.enabled = false
	quit(0 if failures.is_empty() else 1)


func _sample(requested: Vector2i, docked: bool) -> void:
	probe.invalidate()
	for frame in 6:
		await RenderingServer.frame_post_draw
	var output := DisplayServer.window_get_size(root.get_window_id())
	var logical := root.get_visible_rect().size
	var surface := workspace._scene_surface
	var hud := [surface.get_global_rect(), workspace._view_compass.get_global_rect(), workspace._flight_strip.get_global_rect()]
	var expected := Vector2i((surface.size * float(requested.x) / LOGICAL.x).round())
	var measured := probe.snapshot()
	var label := "%s %s" % [requested, "docked" if docked else "open"]
	print(label, " client=", output, " HUD=", logical, " scene=", surface.size, " target=", measured.output, " internal=", measured.internal)
	_check(root.mode == Window.MODE_WINDOWED and output == requested, label + " client pixels")
	_check(logical.is_equal_approx(LOGICAL) and workspace.size.is_equal_approx(LOGICAL), label + " logical canvas")
	_check((surface.size.x < LOGICAL.x) if docked else surface.size.is_equal_approx(LOGICAL), label + " dock allocation")
	_check(hud_rects.get(docked, hud) == hud, label + " unchanged HUD and compass")
	var lap := circuit.get_global_rect()
	_check(lap.position.y >= workspace.viewport_tools.get_global_rect().end.y, label + " radio and tools above F01")
	_check(lap.position.y >= workspace._view_compass.get_global_rect().end.y, label + " compass above F01")
	_check(surface.get_global_rect().encloses(lap) and lap.size.y > 0, label + " F01 contained inside vehicle view")
	hud_rects[docked] = hud
	_check(workspace.scene_viewport.size == expected, label + " viewport size")
	_check(Vector2i(workspace.scene_viewport.get_texture().get_size()) == expected, label + " texture")
	_check(measured.output == expected and measured.internal == expected, label + " measured 3D buffer at 100%")
