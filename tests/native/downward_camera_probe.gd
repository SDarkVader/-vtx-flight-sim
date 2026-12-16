extends SceneTree
## Static instrument fixtures only. Recorded-pose flight verification runs separately.
const Air := preload("res://flight/road_air_vehicle.gd")
const Phantom := preload("res://flight/phantom_view.gd")
const Lens := preload("res://ui/road_phantom_down_view.gd")
var failed := 0
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		push_error(message)


func _run() -> void:
	var lens := Lens.new()
	root.add_child(lens)
	lens.mount_world(root.world_3d)
	lens.set_enabled(true)
	var craft := Air.new()
	root.add_child(craft)
	craft.family = "r6"
	craft.pose_ready = true
	craft.show()
	lens.present(craft, {}, true, true)
	_check(not lens.visible, "Unrecognised airframe stays hidden")
	craft.asset_sha256 = Air.R6_DISPLAY_SHA
	var phantom := Phantom.new()
	root.add_child(phantom)
	phantom.pose_ready = true
	phantom.show()
	for actor: Node3D in [craft, phantom]:
		var r6 := actor == craft
		var data := {"radar_clearance_m": 4.5, "gnss_velocity_mps": [0,0,-1.25]} if r6 else {"radar_altimeter_m": 4.5, "velocity_world_m_s": [0,0,-1.25]}
		actor.transform = Transform3D(Basis.from_euler(Vector3(1.35, 0.22, -0.3)), Vector3(5, 10, -7))
		var initial := actor.global_transform
		lens.present(actor, {"observation": data}, true, true)
		var nose := -initial.basis.y if r6 else initial.basis.x
		var offset := Vector3(0, 0, 0.210 if r6 else 0.155)
		_check(lens.visible and not lens._viewport.disable_3d, "View available")
		_check(lens._camera.global_basis.z.is_equal_approx(Vector3.UP), "Look straight down")
		_check(lens._camera.global_basis.y.is_equal_approx(nose.slide(Vector3.UP).normalized()), "Projected nose up")
		_check(lens._camera.global_position.is_equal_approx(initial * offset), "External lens")
		_check(lens._readout.text.contains("4.5") and lens._readout.text.contains("-1."), "Real readings")
		lens.present(actor, {}, true, false)
		_check(lens._viewport.disable_3d and not lens._picture.visible, "Stale view blanked")
		lens.present(actor, {}, false, true)
		_check(not lens.visible and initial == actor.global_transform, "Flight state unaffected")
	print("Downward camera ", checks, " checks, failures ", failed)
	quit(int(failed > 0))
