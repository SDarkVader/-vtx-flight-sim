extends RefCounted
## Developer UI and parked preview state are separate from the live vehicle.
var policy := {"placement":"free", "altitude":true, "pointer":true, "ai":true, "recording":true}
var owner := true
var diagnosing := false
var diagnostic_run := ""
var syncing := false
var panel: AcceptDialog
var inspector := Button.new()
var mode := Label.new()
var pending := {}
var picked_z: Variant = null
var picked_at := Vector2.INF
var adjusting := false
var configure := Button.new()

func allowed(key: String) -> bool:
	return owner or policy.get(key,false) == true

func placement() -> String:
	return "free" if owner else policy.placement

func decorate(draft: Dictionary) -> void:
	if picked_z != null and draft.has("start") and Vector2(draft.start[0],draft.start[1]).distance_to(picked_at) < 0.02:
		draft.surface_z_m = picked_z

func setup(main: Node) -> Button:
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
		var ok: bool = await main.bridge.developer_request("permissions",{"owner":selected,"policy":draft})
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
	mode.text = "OWNER   /   FREE" if owner else "PLAYER   /   " + placement().to_upper()
	if not pending.is_empty():
		mode.text += "   ·   Start queued"
	elif diagnosing:
		mode.text = "DIAGNOSTICS   /   INPUTS LOCKED"
	elif active and diagnostic_run == view.get("run_id"):
		mode.text = "ENGINEERING CONTINUATION"
	inspector.visible = active and paused and (owner or diagnosing)
	inspector.text = "Leave diagnostics" if diagnosing else "Inspect paused run"
	inspector.disabled = syncing
	for page in ["Flight test dashboard","Physics experiments"]:
		if main.road_page_buttons.has(page):
			var enabled: bool = not active or diagnosing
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
