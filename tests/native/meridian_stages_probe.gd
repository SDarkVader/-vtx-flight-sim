extends SceneTree
## Headless UI and gate arithmetic. Supply a candidate world JSON after --.
## Each gate uses an independent pair of samples with no vehicle or physics.
const Stage := preload("res://world/meridian_stages.gd")
const Clock := preload("res://ui/meridian_circuit.gd")
const MissionPanel := preload("res://ui/road_mission_panel.gd")
const Terrain := preload("res://world/meridian_world.gd")
var timer := Clock.new()
var panel := MissionPanel.new()
var world := Terrain.new()
var errors := 0
var checks := 0
var configuration := ""


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		push_error(message)
		errors += 1


func run() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(OS.get_cmdline_user_args()[0]))
	var survey: Dictionary = data.vaderland
	world._heights = data.heights_m
	world._grid = world._heights.size()
	world._half = data.half_m
	world._step = 2.0 * world._half / float(world._grid - 1)
	root.add_child(timer)
	root.add_child(panel)
	timer.configure_stages(survey, world.terrain_height_at)
	var stages := Stage.courses(survey)
	check(stages.size() == 2, "Two downhill stages")
	if stages.size() != 2:
		world.free()
		quit(1)
		return
	check(absf(stages[0].length_m - 4711.51) < 0.01 and stages[0].destination == [-3100.0, 3310.0], "Scree to city")
	check(absf(stages[1].length_m - 2156.394) < 0.01 and stages[1].start == [-5614.0, 6408.0], "Twin Falls right bank")
	check(_xy(stages[1].destination).distance_to(Vector2(-4871.625, 4455.402)) < 0.01, "Finish before the drop")
	panel.configure(data, {})
	panel.configuration_suggested.connect(func(value: String) -> void: configuration = value)
	panel.set_editable(true)
	_check_panel(survey, stages)
	for stage in stages:
		print(stage.name, " timed metres ", stage.length_m, " heading ", stage.heading_deg, " gates ", stage.gates.size())
		for i in stage.gates.size():
			_check_gate(stage, i)
		timer._stage = stage
		timer._stage_next = 1
		timer._point = Vector3.ZERO
		timer._time = 1.0
		timer.update_lap(_frame(Vector3.ZERO, 2.0), {})
		check(timer._stage.is_empty(), "Leaving the stage frees the clock")
	_check_marks(survey, stages)
	timer.update_lap({}, {})
	check(not timer.visible and timer._stage.is_empty(), "No timing in replay or after end")
	world.free()
	print(checks, " checks, ", errors, " failures")
	quit(int(errors != 0))


static func _xy(p: Array) -> Vector2:
	return Vector2(p[0], p[1])


func _choose(index: int) -> Dictionary:
	var choices := panel.departure_choices()
	choices.select(index)
	choices.item_selected.emit(index)
	return panel.departure_draft()


func _check_panel(survey: Dictionary, stages: Array[Dictionary]) -> void:
	var choices := panel.departure_choices()
	var common := choices.item_count
	panel.set_family("nevaldi-nv001")
	check(choices.item_count == common + 2, "NV offers both descents")
	for i in stages.size():
		var draft := _choose(common + i)
		var stage := stages[i]
		check(draft.start == stage.start and draft.heading_deg == stage.heading_deg, "Exact stage preview")
		check(panel.route().start == stage.start and configuration == "road", "Exact stage departure")
		check(_xy(panel.route().destination).distance_to(_xy(stage.destination)) < 0.01, "Finish at B")
		var forward := Vector2.from_angle(deg_to_rad(90.0 - draft.heading_deg))
		check((_xy(draft.start) + forward * 20.0).distance_to(stage.gates[0].center) < 0.001, "20 m staging")
	for family in ["phantom", "r6"]:
		panel.set_family(family)
		check(choices.item_count == common + 5, "Five aircraft deck locations")
		var stations := [Vector3(-3362.93,5658.08,0.5), Vector3(-633.02,6322.67,83.2),
			Vector3(2369.17,6303.08,82.3), Vector3(2523.61,5889.51,271.6), Vector3(-486.59,5860.20,273.4)]
		for i in panel._approaches.size():
			var expected: Vector3 = stations[i]
			var point := _choose(int(panel._approaches[i].item))
			check(_xy(point.start).distance_to(Vector2(expected.x, expected.y)) < 0.009 and absf(point.heading_deg-expected.z) < 0.051, "Supported aircraft approach")
		panel.set_map_point(false, Vector2(4, 8))
		panel._ignore.button_pressed = true
		for gate: Dictionary in survey.meridian_alpine.checkpoints:
			var draft := _choose(common + int(gate.index))
			var normal := Vector2(sin(gate.yaw_rad), -cos(gate.yaw_rad))
			var expected := _xy(gate.center) + normal * 12.5
			check(_xy(draft.start).distance_to(expected) < 0.001 and configuration == "vtol", "Cargo floor")
			check(Vector2.from_angle(deg_to_rad(90.0 - draft.heading_deg)).dot(normal) > 0.999999, "Deck bearing")
			check(panel.route().destination == [4.0, 8.0], "Deck choice leaves B intact")
			panel.set_map_point(false, Vector2(3, 7))
			check(panel.route().start == draft.start and panel.route().heading_deg == draft.heading_deg, "Retain A with custom B")
			check(panel._ignore.disabled and not panel.mission_options().ignore_scenery_collisions, "Deck requires collisions")
			panel.departure_heading().value += 0.1
			check(panel._ignore.disabled and not panel.mission_options().ignore_scenery_collisions, "Keep collisions after changing bearing")
			panel.set_map_point(false, Vector2(4, 8))
		panel.set_map_point(true, Vector2(100, 200))
		check(not panel._ignore.disabled and panel.mission_options().ignore_scenery_collisions, "Restore custom collision preference")
	panel.set_family("nevaldi-nv001")
	check(choices.item_count == common + 2, "No duplicate stages or aircraft decks")
	for row in panel._approaches:
		check(choices.get_item_metadata(row.item) == row.road, "Restore NV-001 approach on change")


func _frame(p: Vector3, t: float) -> Dictionary:
	return {"rendering_truth": {"body_poses": {"airframe": {"position": [p.x, p.y, p.z]}}},
		"vehicle_family": "nevaldi-nv001", "run_id": "clock", "active": true, "t": t}


func _check_gate(stage: Dictionary, index: int) -> void:
	var gate: Dictionary = stage.gates[index]
	var center: Vector2 = gate.center
	var z: float = gate.deck if gate.deck != null else world._height_at(center)
	var anchor := Vector3(center.x, center.y, z)
	var along := Vector3(gate.forward.x, gate.forward.y, 0)
	var side := Vector3(-along.y, along.x, 0) * (float(gate.half_width) + 0.5)
	var a := anchor - along
	var b := anchor + 3.0 * along
	timer._reset()
	timer._session = "clock"
	timer._time = 2.0
	timer._point = b
	check(timer._crossing(a, 3.0, gate) < 0.0, "Reject reverse")
	timer._point = a + side
	check(timer._crossing(b + side, 3.0, gate) < 0.0, "Reject outside the gate")
	var depth := z - world._height_at(center) if gate.deck != null else 4.0
	timer._point = a - Vector3.BACK * depth
	check(timer._crossing(b - Vector3.BACK * depth, 3.0, gate) < 0.0, "Reject wrong elevation or under deck")
	timer._point = a
	check(absf(timer._crossing(b, 3.0, gate) - 2.25) < 0.001, "Interpolated crossing time")
	if index > 0:
		timer._stage = stage
		timer._stage_next = index
		timer._stage_start = 1.0
	timer.update_lap(_frame(b, 2.0), {})
	check(timer._stage_next == index, "Paused clock")
	timer.update_lap(_frame(b, 3.0), {})
	check(timer.visible and timer._stage_next == index + 1, "Advance exactly one gate")
	if index == 0:
		check(absf(timer._stage_start - 2.25) < 0.001, "Real start time")
	elif index == stage.gates.size() - 1:
		check("FINISH   00:01.25" in timer.text, "Finish uses crossing time")
		timer.update_lap(_frame(b, 5.0), {})
		check("FINISH   00:01.25" in timer.text, "Finish freezes")
	timer.update_lap(_frame(b, 1.0), {})
	check(timer._stage.is_empty(), "Clock rollback invalidates stage")


func _check_marks(survey: Dictionary, stages: Array[Dictionary]) -> void:
	var draper := func(offset: float) -> Terrain.CourseRibbon:
		return Terrain.CourseRibbon.new(world._half, world._step, world._grid - 1, world._height_at, offset)
	check(Stage.paint(world, survey, draper) == 8, "All lines except existing summit apron")
	var marks := world.get_node("Downhill timing lines") as MeshInstance3D
	var vertices: PackedVector3Array = marks.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	for stage in stages:
		for gate: Dictionary in stage.gates:
			var count := 0
			for p in vertices:
				var en := Vector2(p.x, -p.z)
				if en.distance_to(gate.center) < gate.half_width + 1.0:
					var level: float = gate.deck if gate.deck != null else world._height_at(en)
					if absf(p.y - level - 0.012) < 0.001:
						count += 1
			var apron: bool = stage.name == Stage.PASS and gate.label == "Start"
			check(count == 0 if apron else count >= 6, "Draped timing paint at " + gate.label)
