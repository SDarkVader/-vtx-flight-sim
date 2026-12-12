extends SceneTree
const Phantom = preload("res://flight/phantom_view.gd")
var failed := false
var actor := Phantom.new()

func _initialize() -> void:
	run.call_deferred()

func check(view: Dictionary, left: Variant, right: Variant) -> void:
	actor.update_from_view(view,0.016)
	for side in ["left","right"]:
		var station = actor._booster_exhausts[side]
		var target: Variant = left if side == "left" else right
		if station.measured_fraction != target or station._plume.visible != (target != null and target>0.04) \
				or (target == null and station._liner_material.emission_energy_multiplier != station._rest_emission):
			failed = true
			push_error("Unexpected %s measurement, expected %s, got %s" % [side,target,station.measured_fraction])

func run() -> void:
	root.add_child(actor)
	var view: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(OS.get_cmdline_user_args()[0]))
	var t: Dictionary = view.rendering_truth
	var p: Dictionary = t.phantom
	if actor._booster_exhausts.size()!=2:
		quit(1)
		return
	check(view,null,null)
	p.erase("booster_vector_deg")
	p.erase("booster_vector_yaw_deg")
	p.booster_thrust_max_n = 3000
	t.boosters = [{"side":"right","thrust_n":1500},{"side":"left","thrust_n":6000}]
	check(view,1.0,0.5)
	t.boosters[1].thrust_n = -10
	check(view,0.0,0.5)
	for invalid in ["100",true,null,NAN,INF,-INF]:
		t.boosters[1].thrust_n = invalid
		check(view,null,0.5)
		p.booster_vector_deg = invalid
		check(view,null,null)
		p.erase("booster_vector_deg")
		p.booster_thrust_max_n = invalid
		check(view,null,null)
		p.booster_thrust_max_n = 3000
	t.boosters[1].thrust_n = 3000
	t.boosters.append(t.boosters[0])
	check(view,1.0,null)
	t.boosters.clear()
	view.run_id = "second"
	check(view,null,null)
	t.boosters = [{"side":"left","thrust_n":1500}]
	t.t_s = 1.0
	check(view,0.5,null)
	t.erase("boosters")
	t.t_s = 0
	check(view,null,null)
	t.boosters = [{"side":"left","thrust_n":1500}]
	check(view,0.5,null)
	check({"rendering_truth":null},null,null)
	print("Rear telemetry corrections and station isolation ", "FAIL" if failed else "PASS")
	quit(1 if failed else 0)
