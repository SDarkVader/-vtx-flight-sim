extends SceneTree
const Lap := preload("res://ui/meridian_circuit.gd")
const Setup := preload("res://ui/road_mission_panel.gd")
var timer := Lap.new()
var course: Dictionary
var errors := 0


func _initialize() -> void:
	test.call_deferred()


func expect(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		errors += 1


func observe(t: float, p: Array, run := "qa") -> void:
	timer.update_lap({"rendering_truth":{"body_poses":{"airframe":{"position":p}}},"vehicle_family":"nevaldi-nv001",
		"run_id":run, "active":true, "t":t},course)


func test() -> void:
	var args := OS.get_cmdline_user_args()
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	course = data.vaderland.meridian_alpine
	root.add_child(timer)
	var panel := Setup.new()
	root.add_child(panel)
	panel.configure(data,{})
	var count := 0
	for i in range(1,panel._presets.item_count):
		if panel._presets.get_item_text(i).begins_with("F01"):
			var preset: Dictionary = panel._presets.get_item_metadata(i)
			var gate: Dictionary = course.checkpoints[count]
			var near := Vector2(preset.start[0],preset.start[1])+35.*Vector2.from_angle(gate.yaw_rad)
			expect(near.distance_to(Vector2(gate.center[0],gate.center[1])) < .001,"Preset start alignment")
			expect(absf(angle_difference(deg_to_rad(90.-preset.heading_deg),gate.yaw_rad))<.0001,"Preset bearing")
			count += 1
	expect(count==5,"Five starts")
	var zero: Array = course.checkpoints[0].center
	for t in [1.,2.]:
		observe(t,[zero[0],zero[1]+3.-2.*t,zero[2]+1])
	expect(timer._next==0,"Reverse crossing")
	observe(3.,[zero[0],zero[1]+1.,zero[2]+1])
	expect(timer._next==1 and absf(timer._start-2.5)<.001,"Forward crossing")
	observe(4.,zero,"new")
	expect(timer._next==0 and timer._start<0.,"New run resets splits")
	if args.size()>1:
		var trace := FileAccess.open(args[1],FileAccess.READ)
		trace.get_line()
		while not trace.eof_reached():
			var row := trace.get_csv_line()
			if row.size()>=4:
				observe(float(row[0]),[float(row[1]),float(row[2]),float(row[3])],"drive")
		print("TIMING ",timer.text, " elapsed ",timer._last)
		expect(timer._last>0. and timer._next==1,"Complete lap")
	print("Circuit starts ",count," errors ",errors)
	quit(int(errors!=0))
