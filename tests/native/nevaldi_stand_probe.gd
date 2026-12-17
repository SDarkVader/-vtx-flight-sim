extends SceneTree
var values := []

func _initialize() -> void:
	var panel := preload("res://ui/road_vehicle_controls_panel.gd").new()
	var controls := preload("res://flight/road_vehicle_controls.gd")
	var viewer := preload("res://flight/meridian_vehicle_view.gd").new()
	root.add_child(panel)
	root.add_child(viewer)
	panel.target_changed.connect(func(field, value, _index):
		values.append(controls._edit_meridian("nevaldi-nv001", field, value, {}, {})))
	panel._stand_button("Release", false)
	panel._stand_button("Deploy", true)
	panel._actions[0].pressed.emit()
	panel._enabled = true
	panel._actions[0].pressed.emit()
	panel._actions[1].pressed.emit()
	viewer._update_stand({"stand_rad": 1.2})
	var ok := values == [{"stand_deployed": false}, {"stand_deployed": true}]
	ok = ok and viewer._stand.get_child_count() == 2 and is_equal_approx(viewer._stand.rotation.y, 1.2)
	print("stand buttons and measured angle ", ok)
	quit(0 if ok else 1)
