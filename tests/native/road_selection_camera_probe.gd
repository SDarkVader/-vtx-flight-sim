extends SceneTree

const VehicleSelector = preload("res://ui/road_vehicle_selector.gd")
const FreeCamera = preload("res://ui/road_free_camera.gd")

var checks := 0
var failures: Array[String] = []


func _initialize() -> void:
	run.call_deferred()


func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures.append(label)


func pick(menu: OptionButton, selection: String) -> void:
	for index in menu.item_count:
		if menu.get_item_metadata(index) == selection:
			# Exercise OptionButton's own popup path, including allow_reselect.
			menu.get_popup().index_pressed.emit(index)
			return
	check(false, "Missing menu item: " + selection)


func check_vehicle_picker() -> void:
	var selector := VehicleSelector.new()
	root.add_child(selector)
	var requests: Array[Array] = []
	selector.vehicle_requested.connect(func(family: String, berth: String, profile: String) -> void:
		requests.append([family, berth, profile])
		selector.update_view(selector._family, selector._boat_id, selector._active, false))

	selector.update_view("phantom", "", false, true)
	pick(selector._current, "phantom")
	check(requests.is_empty() and not selector._dialog.visible, "Picking the confirmed aircraft again changes nothing")
	pick(selector._current, "ricochet")
	check(selector._dialog.visible and selector._current.get_selected_metadata() == "phantom" and requests.is_empty(),
		"Ricochet details open without changing the confirmed Mission selection")
	check(selector._dialog.find_children("*", "OptionButton", true, false).size() == 2,
		"The dialog has only berth and profile, so the Mission picker is the only vehicle list")
	check(selector._dialog.get_ok_button().disabled, "A profile must be chosen explicitly")

	pick(selector._berth, "ricochet-marina")
	pick(selector._profile, "rc01-hydrofoil-ski-v1")
	selector._dialog.confirmed.emit()
	check(requests == [["ricochet", "ricochet-marina", "rc01-hydrofoil-ski-v1"]], "One action requests the chosen berth and profile")
	check(selector._current.get_selected_metadata() == "phantom" and selector._dialog.get_ok_button().disabled
		and selector._profile.disabled and selector._berth.disabled, "Pending selection cannot change the confirmed vehicle or submit again")
	selector._dialog.confirmed.emit()
	check(requests.size() == 1, "A second confirmation is ignored while pending")

	selector.update_view("phantom", "", false, true)
	selector.finish("The harbour rejected the profile.")
	check(selector._dialog.visible and selector._message.text == "The harbour rejected the profile."
		and selector._profile.get_selected_metadata() == "rc01-hydrofoil-ski-v1"
		and selector._current.get_selected_metadata() == "phantom", "Rejected requests leave the confirmed vehicle and editable choices intact")
	selector.update_view("ricochet", "ricochet-marina", true, true)
	selector.finish("")
	check(not selector._dialog.visible and selector._current.get_selected_metadata() == "ricochet",
		"Only the simulator's confirmed selection sets the Mission vehicle")
	pick(selector._current, "ricochet")
	check(selector._dialog.visible and selector._berth.get_selected_metadata() == "ricochet-marina"
		and selector._profile.selected == 0 and selector._dialog.get_ok_button().disabled
		and requests.size() == 1, "The same Ricochet reopens profile choice at its confirmed berth without another request")
	selector._dialog.hide()
	pick(selector._current, "r6")
	check(requests.size() == 2 and requests.back() == ["r6", "", ""]
		and selector._current.get_selected_metadata() == "ricochet" and not selector._dialog.visible,
		"Other aircraft request selection directly without another vehicle dialog")
	selector.queue_free()


func motion(mask: MouseButtonMask, position: Vector2, shift := false) -> InputEventMouseMotion:
	var event := InputEventMouseMotion.new()
	event.button_mask = mask
	event.position = position
	event.screen_relative = Vector2(35.0, 12.0)
	event.shift_pressed = shift
	return event


func check_viewport_camera() -> void:
	var controls := FreeCamera.new()
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.global_position = Vector3(0.0, 30.0, 0.0)
	controls.enter(camera)
	var terrain := func(_point: Vector3) -> float: return 0.0
	var bounds := Rect2(240.0, 50.0, 650.0, 560.0)
	var inside := bounds.get_center()
	var outside := inside + Vector2(0.0, 360.0)
	var initial := camera.global_transform
	for mask: MouseButtonMask in [MOUSE_BUTTON_MASK_RIGHT, MOUSE_BUTTON_MASK_MIDDLE, MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_RIGHT]:
		check(not controls.pointer(camera, terrain, motion(mask, inside), bounds)
			and camera.global_transform.is_equal_approx(initial), "Non-left or mixed drag leaves the camera unchanged")
	check(not controls.pointer(camera, terrain, motion(MOUSE_BUTTON_MASK_LEFT, outside), bounds)
		and camera.global_transform.is_equal_approx(initial), "Left drag outside the flight viewport has no effect")
	check(controls.pointer(camera, terrain, motion(MOUSE_BUTTON_MASK_LEFT, inside), bounds)
		and camera.global_position.is_equal_approx(initial.origin) and not camera.global_basis.is_equal_approx(initial.basis),
		"Left drag inside the viewport rotates without translating")
	var oriented := camera.global_transform
	check(controls.pointer(camera, terrain, motion(MOUSE_BUTTON_MASK_LEFT, inside, true), bounds)
		and not camera.global_position.is_equal_approx(oriented.origin) and camera.global_basis.is_equal_approx(oriented.basis),
		"Shift+left drag inside the viewport pans without rotating")
	var scroll := InputEventMouseButton.new()
	scroll.button_index = MOUSE_BUTTON_WHEEL_UP
	scroll.pressed = true
	scroll.position = outside
	var panned := camera.global_transform
	check(not controls.pointer(camera, terrain, scroll, bounds) and camera.global_transform.is_equal_approx(panned),
		"The mouse wheel outside the flight viewport does not move the camera")
	scroll.position = inside
	check(controls.pointer(camera, terrain, scroll, bounds) and not camera.global_position.is_equal_approx(panned.origin),
		"The mouse wheel still moves the camera inside the flight viewport")
	camera.queue_free()


func run() -> void:
	check_vehicle_picker()
	check_viewport_camera()
	print(JSON.stringify({"checks": checks, "failures": failures}))
	await process_frame
	quit(0 if failures.is_empty() else 1)
