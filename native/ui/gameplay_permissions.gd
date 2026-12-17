extends RefCounted
## Developer UI and parked preview state are separate from the live vehicle.
var policy := {"placement":"free", "altitude":true, "pointer":true, "ai":true, "recording":true}
var owner := true
var diagnosing := false
var diagnostic_run := ""
var syncing := false
var panel: AcceptDialog
var inspector: Button
var mode: Label
var pending := {}
var picked_z: Variant = null
var picked_at := Vector2.INF
var adjusting := false
var configure: Button
var confirm: Button
var last_stop: Button

func allowed(key: String) -> bool:
	return owner or policy.get(key,false) == true

func placement() -> String:
	return "free" if owner else policy.placement

func decorate(draft: Dictionary) -> void:
	if picked_z != null and draft.has("start") and Vector2(draft.start[0],draft.start[1]).distance_to(picked_at) < 0.02:
		draft.surface_z_m = picked_z

func setup(main: Node) -> Button:
	# Nodes need a parent. Only create widgets in the workspace that mounts them.
	if is_instance_valid(configure):
		return configure
	inspector = Button.new()
	mode = Label.new()
	configure = Button.new()
	confirm = Button.new()
	last_stop = Button.new()
	configure.text = "Gameplay permissions"
	configure.pressed.connect(func() -> void: panel.popup_centered(Vector2i(440,350)))
	panel = AcceptDialog.new()
	panel.title = "VTX   /   Gameplay permissions"
	panel.ok_button_text = "Close"
	main.add_child(panel)
	var column := VBoxContainer.new()
	panel.add_child(column)
	var actor := CheckButton.new()
	actor.text = "Owner testing   ·   full access"
	actor.button_pressed = true
	column.add_child(actor)
	var picker := OptionButton.new()
	for name in ["Player   /   Free placement","Player   /   Presets only","Player   /   Locked start"]:
		picker.add_item(name)
	column.add_child(picker)
	var checks := {}
	for pair in [["altitude","Height adjustment"],["pointer","3D right-click"],["ai","AI pilot and handover"],["recording","Engineering recording"]]:
		var toggle := CheckButton.new()
		toggle.text = pair[1]
		toggle.button_pressed = true
		column.add_child(toggle)
		checks[pair[0]] = toggle
	var apply := Button.new()
	apply.text = "Apply permissions"
	column.add_child(apply)
	apply.pressed.connect(func() -> void:
		var draft := {"placement":["free","presets","locked"][picker.selected]}
		for key in checks:
			draft[key] = checks[key].button_pressed
		var selected := actor.button_pressed
		apply.disabled = true
		var ok: bool = await main.bridge.developer_request("permissions",permission_payload(main,selected,draft))
		apply.disabled = false
		if ok:
			owner = selected
			policy = draft
			if placement() != "free":
				pending.clear()
				adjusting = false
			var mission = main.cockpit_workspace.mission_panel
			mission.permissions(placement(),allowed("altitude"),allowed("ai"),allowed("recording"))
			main.road_vehicle_selector.page.placement_access = placement()
			apply.text = "Applied   ·   " + ("Owner" if owner else str(policy.placement))
		else:
			apply.text = "Unavailable   ·   Retry")
	mode.add_theme_font_size_override("font_size",11)
	mode.modulate = Color("77e6e0")
	var box = main.cockpit_workspace.mission_panel.heading_controls
	box.add_child(mode)
	mount_last_stop(main,box)
	confirm.text = "Keep heading"
	confirm.tooltip_text = "Finish preview rotation and return the wheel to zoom. Go starts the run."
	confirm.pressed.connect(func() -> void: adjusting = false)
	confirm.hide()
	box.add_child(confirm)
	box.add_child(inspector)
	inspector.hide()
	inspector.pressed.connect(func() -> void: change_diagnostics(main))
	return configure

func update(main: Node, view: Dictionary) -> void:
	var active: bool = view.get("active",false)
	var paused: bool = view.get("paused",false)
	if not active:
		diagnosing = false
		diagnostic_run = ""
	if not is_instance_valid(mode):
		return
	mode.text = "OWNER   /   FREE" if owner else "PLAYER   /   " + placement().to_upper()
	if not pending.is_empty():
		mode.text += "   ·   Start queued"
	elif diagnosing:
		mode.text = "DIAGNOSTICS   /   INPUTS LOCKED"
	elif active and diagnostic_run == view.get("run_id"):
		mode.text = "ENGINEERING CONTINUATION"
	last_stop.visible = can_restore_stop(main,view)
	confirm.visible = adjusting and not active and placement() == "free"
	inspector.visible = active and paused and (owner or diagnosing)
	inspector.text = "Leave diagnostics" if diagnosing else "Inspect paused run"
	inspector.disabled = syncing
	for page in ["Flight test dashboard","Physics experiments"]:
		if main.road_page_buttons.has(page):
			var enabled: bool = owner and (not active or diagnosing)
			main.road_page_buttons[page].disabled = not enabled
			if not enabled and main.cockpit_workspace.page_is_open(page):
				main.cockpit_workspace.show_page(page,false)

func change_diagnostics(main: Node) -> void:
	if syncing:
		return
	syncing = true
	var run: String = main.latest.get("run_id","")
	if await main.bridge.developer_request("diagnostics",{"run_id":run,"inspect":not diagnosing}):
		diagnostic_run = run
		diagnosing = not diagnosing
		main.options_owned_pause_run_id = ""
	else:
		main.cockpit_workspace.mission_panel.show_placement_error("Pause this run before inspection.")
	syncing = false

func permission_payload(main: Node, selected: bool, draft: Dictionary) -> Dictionary:
	var mission_panel: Variant = main.cockpit_workspace.mission_panel
	var rows: Array[Dictionary] = []
	var locked: Variant = null
	for source in range(3):
		if source == 2 and (selected or draft.get("placement") != "locked"):
			continue
		var picker: OptionButton = mission_panel._presets if source == 0 else mission_panel._sites
		var first: int = 1 if source == 0 else 0
		var count: int = 1 if source == 2 else picker.item_count
		for index in range(first, count):
			var data: Variant = main._departure_preview() if source == 2 else picker.get_item_metadata(index)
			if not data is Dictionary:
				continue
			var start: Variant = data.get("departure" if source == 1 else "start")
			if not start is Array or start.size() != 2:
				continue
			if not (start[0] is int or start[0] is float) or not (start[1] is int or start[1] is float):
				continue
			var heading: Variant = data.get("heading_deg")
			if source == 1 and not (heading is int or heading is float):
				heading = mission_panel.departure_heading().value
			if not (heading is int or heading is float):
				continue
			var row: Dictionary = {"start": [start[0], start[1]], "heading_deg": heading}
			for key in ["height_offset_m", "surface_z_m"]:
				if data.has(key) and (data[key] is int or data[key] is float):
					row[key] = data[key]
			if source == 2:
				locked = row
			else:
				rows.append(row)
	return {"owner": selected, "policy": draft, "starts": rows, "locked_start": locked}

func mount_last_stop(main: Node, box: Control) -> void:
	last_stop.text = "Last safe stop"
	last_stop.hide()
	box.add_child(last_stop)
	last_stop.pressed.connect(restore_stop.bind(main))

func can_restore_stop(main: Node, view: Dictionary) -> bool:
	if placement() != "free" or view.get("active", false) or not main._can_edit_placement():
		return false
	var family: Variant = view.get("vehicle_family")
	if family != main.live_vehicle_family or family not in ["harpie", "ricochet", "nevaldi-nv001", "habilis"]:
		return false
	var stop: Variant = view.get("last_departure")
	if not stop is Dictionary:
		return false
	var start: Variant = stop.get("start")
	if not start is Array or start.size() != 2:
		return false
	for n: Variant in [start[0], start[1], stop.get("heading_deg"), stop.get("surface_z_m")]:
		if not (n is float or n is int) or not is_finite(float(n)):
			return false
	return true

func restore_stop(main: Node) -> void:
	var view: Dictionary = main.latest
	if not can_restore_stop(main, view):
		return
	var stop: Dictionary = view["last_departure"]
	var start: Array = stop["start"]
	picked_at = Vector2(float(start[0]), float(start[1]))
	picked_z = stop["surface_z_m"]
	adjusting = true
	var mission_panel: Variant = main.cockpit_workspace.mission_panel
	mission_panel.height_offset.set_value_no_signal(0.0)
	mission_panel.place_on_scene(picked_at)
	mission_panel.departure_heading().value = float(stop["heading_deg"])
	main._queue_placement()
