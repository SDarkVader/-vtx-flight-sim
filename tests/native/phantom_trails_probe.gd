extends SceneTree
## Headless, offline test. No aircraft, environment or live bridge is required.
const Wakes = preload("res://flight/phantom_trails.gd")
const Visual = preload("res://flight/phantom-a10b-visual.glb")

class Station:
	extends Node3D
	var measured_fraction: Variant = 0.5

var owner_node := Node3D.new()
var wakes := Wakes.new()
var pods: Dictionary[String, Station] = {}
var boosters: Dictionary[String, Station] = {}
var failed := false


func _initialize() -> void:
	run.call_deferred()


func check(condition: bool, message: String) -> void:
	if not condition:
		failed = true
		push_error(message)


func at(seconds: Variant, x: float, run_id := "one") -> void:
	owner_node.position = Vector3(x, 25, 100)
	wakes.sample({"t_s":seconds}, run_id, pods, boosters)


func vertex(index: int) -> Vector3:
	var offset := index * 12
	return Vector3(wakes._xyz.decode_float(offset), wakes._xyz.decode_float(offset+4), wakes._xyz.decode_float(offset+8))


func wing_tick(truth: Dictionary, t: float) -> void:
	owner_node.position = Vector3(t * 80.0, 25, 100)
	truth.t_s = t
	wakes.sample(truth, "wing run", {}, {})


func wings() -> void:
	var model := Visual.instantiate() as Node3D
	owner_node.add_child(model)
	wakes.setup(model)
	for side in 2:
		var panel := wakes._panels[side]
		check(panel != null, "Pinned wing panel")
		if not panel:
			return
		var tip := Vector3(-1.46, 2.429 if side == 0 else -2.429, 0.984787)
		check(wakes._tips[side].distance_to(tip) < 0.0002, "Measured trailing corner")
		var slide := panel.get_parent() as Node3D
		var joint: Dictionary = slide.get_meta("extras")
		check(joint.phantom_joint == Wakes.WINGS[side], "Physical wing side")
		var axis: Array = joint.axis_parent
		slide.position += Vector3(axis[0], axis[1], axis[2]) * -float(joint.q_rest)
	var left := {"name": "wing_left", "active": true, "q_pa": 4603.77, "cl": 0.88797}
	var right := {"name": "wing_right", "active": true, "q_pa": 4603.78, "cl": 0.88797}
	var flight := {"phantom": {"joints": {"wing_left": 0.0, "wing_right": 0.0}},
		"aero": {"surfaces": [right, left]}}
	wing_tick(flight, 0.0)
	wing_tick(flight, 0.04)
	check(wakes._count == 1 and wakes._drawn == 4, "Live tip endpoint between historical samples")
	check(vertex(1).distance_to(wakes._panels[0].to_global(wakes._tips[0])) < 0.0001, "No gap at the panel")
	wing_tick(flight, 0.08)
	check(wakes.visible and wakes._drawn == 4, "Independent loaded wing tips")
	for side in 2:
		var point := wakes._panels[side].to_global(wakes._tips[side])
		check(point.distance_to(vertex(1 + side * 2)) < 0.0001, "Geometry follows the moving panel")
		print(Wakes.WINGS[side], " deployed tip ", owner_node.to_local(point))
	check(wakes._rgba[4] > 55 and wakes._rgba[6] < 90, "Subtle pale white vapour")
	for i in range(2,15):
		wing_tick(flight, 0.08 * i)
	check(wakes._drawn <= 16, "Short vapour life")
	left.active = false
	wing_tick(flight, 1.2)
	check(wakes.visible and wakes._drawn <= 8, "Independent wing shutdown")
	flight.phantom.joints.wing_right = -1.205
	wing_tick(flight, 1.28)
	check(not wakes.visible, "Stowed wing")
	flight.phantom.joints.wing_right = 0.0
	flight.aero.surfaces.append(right)
	wing_tick(flight, 1.36)
	wing_tick(flight, 1.44)
	check(not wakes.visible, "Ambiguous wing data")
	flight.aero.surfaces.pop_back()
	for value in [null, INF, -1, "4000", 0.036]:
		right.q_pa = value
		wing_tick(flight, 1.52)
		wing_tick(flight, 1.60)
		check(not wakes.visible, "Low or invalid dynamic pressure")
	right.q_pa = 4603.78
	for coefficient in [0, NAN, "0.9"]:
		right.cl = coefficient
		wing_tick(flight, 1.68)
		wing_tick(flight, 1.76)
		check(not wakes.visible, "No loading")
	if OS.get_cmdline_user_args().size() == 1:
		var folder := OS.get_cmdline_user_args()[0]
		for scene: String in ["cruise", "hover"]:
			var path := folder.path_join(scene + ".json")
			var snapshot: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
			wing_tick(snapshot.rendering_truth, 0.0)
			wing_tick(snapshot.rendering_truth, 0.08)
			check(wakes.visible == (scene == "cruise"), "Recorded " + scene)


func run() -> void:
	root.add_child(owner_node)
	for i in 6:
		var station := Station.new()
		station.position = Vector3(-2, 0, i)
		owner_node.add_child(station)
		if i < 4:
			pods[Wakes.PODS[i]] = station
		else:
			boosters[Wakes.BOOSTERS[i-4]] = station
	owner_node.add_child(wakes)
	var mesh_id := wakes.mesh.get_rid()
	var layout := wakes._lines.surface_get_format(0)
	check(RenderingServer.mesh_surface_get_format_vertex_stride(layout, Wakes.VERTICES) == 12, "Vertex buffer stride")
	check(RenderingServer.mesh_surface_get_format_attribute_stride(layout, Wakes.VERTICES) == 4, "Colour buffer stride")
	check(wakes.top_level and wakes.layers == 2, "World space and belly-camera exclusion")
	at(0.0, 0.0)
	at(0.04, 1.0)
	check(not wakes.visible and wakes._count == 1, "No invented prehistory or oversampling")
	at(0.08, 2.0)
	check(wakes.visible and wakes._drawn == 12, "Four pods and two boosters")
	check(vertex(0) == Vector3(-2,25,100) and vertex(1) == Vector3(0,25,100), "Actual pod history")
	check(vertex(11) == boosters.right.global_position, "Measured right nozzle position")
	check(wakes._rgba[2] == 122 and wakes._rgba[6] == 128, "Power multiplied by two-second fade")
	check(wakes.custom_aabb.has_point(vertex(0)) and wakes.custom_aabb.has_point(vertex(11)), "World bounds")
	for i in 100:
		at(0.08, 2.0)
	check(wakes._count == 2, "Pause must hold the existing wake")
	owner_node.translate(Vector3(1,2,3))
	check(wakes.global_transform == Transform3D.IDENTITY and vertex(0) == Vector3(-2,25,100), "World points stay behind")
	at(0.08, 2)
	pods.FL.measured_fraction = null
	at(0.08, 2)
	check(wakes._drawn == 10, "Unavailable station clears alone")
	pods.FL.measured_fraction = 1.0
	at(0.08, 2)
	at(0.16, 4)
	check(wakes._drawn == 22 and vertex(0).x == 0.0, "Correction must not start at world origin")
	pods.FL.measured_fraction = 0.02
	at(0.24, 6)
	pods.FL.measured_fraction = 1.0
	at(0.32, 8)
	check(wakes._drawn == 42, "No segment across an idle gap")
	for i in range(5, 80):
		at(i * 0.08, i * 2.0)
	check(wakes._count == Wakes.SAMPLES and wakes._drawn <= 300 and wakes._drawn >= 288, "Bounded history over several wraps")
	check(wakes.mesh.get_rid() == mesh_id, "One persistent surface")
	for station in owner_node.get_children():
		if station is Station:
			station.measured_fraction = 0.0
	at(6.40, 160)
	check(wakes.visible, "Shutdown fades previous history")
	for i in range(81, 110):
		at(i * 0.08, 160)
	check(not wakes.visible, "Expired wake hidden")
	boosters.left.measured_fraction = 1
	at(9.0, 165)
	at(9.1, 170)
	check(wakes._drawn == 2, "Only one restarted station")
	at(9.1, 190)
	check(not wakes.visible, "Same-clock reposition clears")
	at(9.2, 195)
	at(9.3, 900)
	check(not wakes.visible, "No line across a teleport")
	at(9.4, 901)
	at(9.5, 902, "two")
	check(not wakes.visible, "Run change")
	at(9.6, 903, "two")
	at(1.0, 904, "two")
	check(not wakes.visible, "Clock rewind")
	at(1.1, 905, "two")
	at(2.2, 906, "two")
	check(not wakes.visible, "Stale gap")
	for invalid in [null, NAN, INF, -INF, "2", false]:
		at(invalid, 906)
		check(not wakes.visible and wakes._count == 0, "Invalid clock must clear")
	for invalid in [null, NAN, INF, -INF, "1", true]:
		boosters.left.measured_fraction = invalid
		at(2.4, 906)
		at(2.5, 907)
		check(not wakes.visible, "Invalid thrust")
	boosters.left.measured_fraction = 1.0
	at(2.6, 912)
	at(2.7, 917)
	check(wakes.visible, "Good telemetry after malformed input")
	owner_node.hide()
	check(not wakes.visible and wakes._count == 0, "Hidden airframe clears")
	owner_node.show()
	at(2.8, 920)
	check(not wakes.visible, "No stale history on reappearance")
	wings()
	print("Measured Phantom world-space trail probe ", "FAIL" if failed else "PASS")
	quit(1 if failed else 0)
