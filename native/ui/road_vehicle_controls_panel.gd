extends VBoxContainer
## Manual command targets and measured readbacks from the Road vehicle APIs.

signal target_changed(field: String, value: Variant, index: Array)
signal pilot_action(action: String)
signal yaw_changed
signal fan_input_changed
signal individual_fan_changed(field: String, value: float, index: Array)
var yaw_available := false
var _yaw: CheckBox

const InputTargets = preload("res://flight/road_vehicle_controls.gd")
const FlightInput = preload("res://flight/flight_input.gd")
const InstrumentStyle = preload("road_instrument_style.gd")
const PrecisionAxis = preload("road_precision_axis.gd")
const FAN_NAMES := ["All fans", "F1 / East", "F2 / North", "F3 / West", "F4 / South"]
const HELM_ROWS := [
	["Throttle", "throttle", 0.001], ["Rudder", "rudder_deg", 0.1], ["Reverse bucket", "reverse_bucket", 0.001],
	["Differential thrust", "differential_thrust", 0.001], ["Elevator", "elevator_deg", 0.1],
	# 0.05 preserves both the earlier 0.1 degree steps and Meridian's quarter degrees.
	["Ailerons", "aileron_deg", 0.1], ["Ski collective", "ski_incidence_deg", 0.05],
	["Ski differential", "ski_differential_deg", 0.05], ["Aft trim ski", "aft_ski_incidence_deg", 0.05],
	["Trim ECU assist", "ecu_assist", 0.001],
]
const DIM := Color("#a2aea9")

var _family := ""
var _view: Dictionary = {}
var _held: Dictionary = {}
var _enabled := false
var _fan := -1
var _direct_fans: CheckBox
var _fan_selector: OptionButton
var _individual_rows := {}
var _azimuth := {}
var _sliders: Dictionary = {}
var _actions: Array[Button] = []
var _posture: OptionButton
var _level: CheckBox
var _feedback: Label
var _names := {}
var _drive_keys: Label
var _drive_status: Label
var _switches := {}
var _selectors := {}
var _overrides := {}
# Keep the original Habilis stick scale on the wire. Show real angles to the pilot.
const HYDRO_RAD_PER_UNIT := {"pitch": 0.25, "roll": 0.5}


static func input_legend(family: String, input: FlightInput, xbox: bool) -> String:
	# The table below this legend remains the source of keyboard remaps.
	var key := {}
	for action: String in FlightInput.DEFAULT_KEY_BINDINGS:
		key[action] = input.key_name(action)
	match family:
		"r6":
			if xbox:
				return "Argon R6 · Left stick mixes fans. Right stick translates. Bumpers turn. Triggers adjust collective. X toggles engine, A toggles cabin levelling, hold B to feather.\nDirect fan input · Left stick tilts the selected fans. Right stick turns the cabin. Bumpers adjust the governor."
			var engine: String = key.deploy_wings + (" or X" if input.action_bound_to(KEY_X).is_empty() else "")
			var feather: String = key.airbrake + (" or Space" if input.action_bound_to(KEY_SPACE) in ["", "runway_rotate"] else "")
			return ("Argon R6 · Unassigned arrows translate. {yaw_left} / {yaw_right} turn. {legs} toggles cabin levelling. " +
				engine + " toggles engine. " + feather + " feathers.\nDirect fan input · Roll and pitch tilt the selected fans. Lift changes their collective. Yaw turns the cabin. Boost adjusts the governor.").format(key)
		"harpie":
			if xbox:
				return "Harpie · Triggers adjust throttle. A cycles posture. D-pad up stands, down goes prone. Right stick click or hold B centres the axes."
			return "Harpie · {collective_up} / {collective_down} adjust throttle. {legs} cycles posture. {pods_vertical} stands, {pods_forward} goes prone. {manual_collective} or {airbrake} centres the axes.".format(key)
		"ricochet":
			if xbox:
				return "Ricochet · Left stick controls elevator and ailerons. Right stick steers. Triggers adjust throttle, bumpers adjust differential thrust. A reverses, D-pad right or hold B cuts throttle."
			return "Ricochet · Pitch, roll and yaw operate elevator, ailerons and rudder. {collective_up} / {collective_down} adjust throttle, {boost_up} / {boost_down} adjust thrust bias. {legs} reverses, {brakes} or {airbrake} cuts throttle.".format(key)
		"habilis":
			if xbox:
				return "Habilis · Left stick pitches and rolls. Right stick steers. Triggers adjust signed thrust. A toggles skim. Bumpers trim ballast. X toggles overboost. D-pad right or hold B cuts thrust."
			return ("Habilis · {collective_up} / {collective_down} adjust signed thrust. {pitch_up} / {pitch_down} pitch, {roll_left} / {roll_right} roll, {yaw_left} / {yaw_right} steer. " +
				"{legs} toggles skim. {boost_up} / {boost_down} trim ballast. {deploy_wings} toggles overboost. {stow_wings} restores auto sweep. {brakes} or {airbrake} cuts thrust.").format(key)
		"nevaldi-nv001":
			if xbox:
				return ("NV-001 · Triggers adjust drive. Bumpers adjust lift. A selects road or hover. Right stick steers or yaws, pull back to brake. " +
					"D-pad up / down gives fine steering. Left stick steers and brakes on road, pitches and rolls in hover. D-pad right cuts drive. Hold B to cut drive and lift.")
			return ("NV-001 · {collective_up} / {collective_down} drive, {boost_up} / {boost_down} lift, {yaw_left} / {yaw_right} steer or yaw, {wheel_drive} brake. " +
				"{pods_vertical} / {pods_forward} give fine steering. On road hold {pitch_up} for full drive, {pitch_down} to brake and {roll_left} / {roll_right} to steer. Hover uses {pitch_up} / {pitch_down} pitch and {roll_left} / {roll_right} roll. " +
				"{legs} switches mode. {brakes} cuts drive. {airbrake} cuts drive and lift.").format(key)
	return ""


func set_key_names(input: FlightInput) -> void:
	for action: String in FlightInput.DEFAULT_KEY_BINDINGS:
		_names[action] = input.key_name(action)
	_update_key_names()


func _update_key_names() -> void:
	if _names.is_empty():
		return
	if _family == "r6" and is_instance_valid(_yaw):
		_yaw.text = "Hold heading · {yaw_left} / {yaw_right} to turn".format(_names)
	if _family in ["habilis", "nevaldi-nv001"] and is_instance_valid(_drive_keys):
		var hydro := _family == "habilis"
		var guide := "{collective_up} / {collective_down}   Power     {yaw_left} / {yaw_right}   Steer"
		if not hydro:
			guide += "\n{boost_up} / {boost_down}   Lift     {wheel_drive}   Brake\n{pods_vertical} / {pods_forward}   Fine steer"
		if hydro or _held.get("mode", false):
			guide += "\n{pitch_up} / {pitch_down}   Pitch     {roll_left} / {roll_right}   Roll"
		else:
			guide += "\n{pitch_up}   Drive   {pitch_down}   Brake   {roll_left} / {roll_right}   Steer"
		_drive_keys.text = guide.format(_names)
		_actions[0].text = _names.legs + ("   Dive / skim" if hydro else "   Road / hover")
		_actions[1].text = _names.brakes + ("   Cut throttle" if hydro else "   Cut drive")
		if not hydro:
			_actions[2].text = _names.airbrake + "   Cut drive and lift"


func update_view(family: String, view: Dictionary, held: Dictionary, enabled: bool) -> void:
	_view = view
	_held = held
	_enabled = enabled
	if _family != family:
		_family = family
		_rebuild()
	if not visible or _feedback == null:
		return
	for button in _actions:
		button.disabled = not enabled
	match family:
		"r6":
			_update_r6()
		"harpie":
			_update_harpie()
		"ricochet":
			_update_helm()
		"habilis", "nevaldi-nv001":
			_update_meridian(family == "habilis")


func _rebuild() -> void:
	for node in get_children():
		remove_child(node)
		node.queue_free()
	_sliders.clear()
	_actions.clear()
	_level = null
	_posture = null
	_feedback = null
	_drive_keys = null
	_drive_status = null
	_switches.clear()
	_selectors.clear()
	_overrides.clear()
	_fan = -1
	_direct_fans = null
	_fan_selector = null
	_individual_rows.clear()
	_azimuth.clear()
	visible = _family in ["r6", "harpie", "ricochet", "habilis", "nevaldi-nv001"]
	if not visible:
		return
	add_theme_constant_override("separation", 5)
	match _family:
		"r6":
			_build_r6()
		"harpie":
			_build_harpie()
		"habilis", "nevaldi-nv001":
			_build_meridian(_family == "habilis")
		"ricochet":
			_title("Helm")
			for spec in HELM_ROWS:
				if spec[1] == "differential_thrust":
					_action("Cut throttle", "cut_throttle")
					_title("Surface trim")
				_slider(spec[1], spec[0], 0, 1, spec[2], "°" if spec[1].ends_with("_deg") else "")
	_update_key_names()
	_feedback = _label("")
	_feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_feedback.add_theme_color_override("font_color", DIM)
	add_child(_feedback)
	if _family == "habilis":
		_build_hydro_surfaces()


func yaw_enabled() -> bool:
	return yaw_available and is_instance_valid(_yaw) and _yaw.button_pressed and not direct_fans_enabled()


func direct_fans_enabled() -> bool:
	return _family == "r6" and is_instance_valid(_direct_fans) and _direct_fans.button_pressed


func selected_fan() -> int:
	return _fan


func release_yaw() -> void:
	if yaw_enabled():
		_yaw.button_pressed = false


func _build_meridian(hydro: bool) -> void:
	_title("Pump jet and gyro" if hydro else "Drive and lift")
	_drive_status = _label("")
	_drive_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_drive_status.add_theme_font_override("font", InstrumentStyle.DISPLAY)
	add_child(_drive_status)
	_drive_keys = _label("")
	_drive_keys.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_drive_keys)
	_action("Dive / skim" if hydro else "Road / hover", "legs")
	_action("Cut throttle" if hydro else "Cut drive", "brakes")
	if hydro:
		_hydro_switch("zero_power", "Cut all power", "Disable thrust, gyro and servos. Clear to restore at zero throttle.")
		_slider("power", "Throttle (+ forward)", -1, 1, 0.001, "")
		_hydro_switch("overboost", "Overboost", "Request up to 450 kW within the 15 second boost budget.")
	else:
		_action("Cut drive and lift", "airbrake")
		_title("Kickstand")
		_stand_button("Release", false)
		_stand_button("Deploy", true)
		_slider("power", "Drive / surge", 0, 1, 0.001, "")
		_slider("brake", "Brake", 0, 1, 0.001, "")
	_slider("yaw", "Steer / yaw (+ left)", -1, 1, 0.001, "")
	if not hydro:
		_title("Hover targets")
		_slider("lift", "Lift", 0, 1, 0.001, "")
	_slider("pitch", "Pitch (+ nose up)", -90 if hydro else -1, 90 if hydro else 1,
		0.01 if hydro else 0.001, "°" if hydro else "")
	_slider("roll", "Roll (+ right)", -180 if hydro else -1, 180 if hydro else 1,
		0.01 if hydro else 0.001, "°" if hydro else "")
	_title("Measured forces")


func _stand_button(title: String, deployed: bool) -> void:
	var button := Button.new()
	button.text = title
	button.focus_mode = Control.FOCUS_NONE
	InstrumentStyle.style_key(button)
	button.pressed.connect(func() -> void:
		if _enabled:
			target_changed.emit("stand_deployed", deployed, []))
	add_child(button)
	_actions.append(button)


func _hydro_switch(key: String, title: String, tip: String) -> void:
	var toggle := CheckBox.new()
	toggle.text = title
	toggle.tooltip_text = tip
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.toggled.connect(func(active: bool) -> void:
		if _enabled and not toggle.disabled:
			target_changed.emit(key, active, []))
	_switches[key] = toggle
	add_child(toggle)


func _hydro_mode(key: String, title: String) -> void:
	add_child(_label(title))
	var options: Array = InputTargets.HYDRO_MODES[key]
	var selector := OptionButton.new()
	selector.focus_mode = Control.FOCUS_NONE
	for value: String in options:
		selector.add_item(value)
	selector.item_selected.connect(func(index: int) -> void:
		if _enabled and not selector.disabled and index >= 0 and index < options.size():
			target_changed.emit(key, options[index], []))
	_selectors[key] = selector
	add_child(selector)


func _build_hydro_surfaces() -> void:
	_title("Depth and trim")
	_slider("trim_ballast_l", "Trim ballast", 0, 90, 0.01, " L")
	var max_depth: float = _view.get("meridian_vehicle", {}).get("max_depth_m", 7.0)
	_slider("depth_hold_m", "Depth", 0, max_depth, 0.001, " m")
	_title("Gyro and cockpit")
	_hydro_mode("cmg_mode", "Gyro mode")
	_hydro_switch("desaturate_cmg", "Desaturate gyro", "Allow CMG momentum desaturation.")
	var rate: float = InputTargets.HYDRO_LIMITS.roll_rate_deg_s
	_slider("roll_rate_deg_s", "Free-roll rate", -rate, rate, 0.1, "°/s")
	_hydro_mode("cradle_mode", "Cockpit cradle")
	_title("Wings and X-tail")
	_hydro_mode("wing_sweep_mode", "Wing sweep")
	var note := _label("Tick Set to override a surface. Clear it to return that surface to automatic control.")
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(note)
	var surfaces := {"wing_collective_deg": "Wing collective", "wing_diff_deg": "Wing differential",
		"xtail_pitch_deg": "X-tail pitch", "xtail_yaw_deg": "X-tail yaw", "xtail_roll_deg": "X-tail roll"}
	for key: String in surfaces:
		var bound: float = InputTargets.HYDRO_LIMITS[key]
		_slider(key, surfaces[key], -bound, bound, 0.01, "°")


func _add_override(key: String, line: HBoxContainer) -> void:
	var toggle := CheckBox.new()
	toggle.text = "Hold" if key == "depth_hold_m" else "Set"
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.tooltip_text = "Hold current depth or release" if key == "depth_hold_m" else "Override or return to automatic"
	toggle.toggled.connect(func(active: bool) -> void:
		if _enabled and not toggle.disabled:
			target_changed.emit(key, _sliders[key].control.value if active else null, []))
	_overrides[key] = toggle
	line.add_child(toggle)


func _update_meridian(hydro: bool) -> void:
	var vehicle: Dictionary = _view.get("meridian_vehicle", {})
	var metrics: Dictionary = vehicle.get("telemetry", {})
	var mode := "Skim" if hydro else "Hover"
	if not _held.get("mode", false):
		mode = "Dive" if hydro else "Road"
	var cut: bool = _held.get("zero_power", false)
	_drive_status.text = "%s   ·   %.1f m/s" % [mode, float(vehicle.get("speed", 0.0))]
	_drive_status.add_theme_color_override("font_color", Color("#ffa47a") if cut else InstrumentStyle.FEEDBACK)
	if cut:
		_drive_status.text += "\nALL POWER OFF"
	elif hydro and _number(_held.get("depth_hold_m")):
		_drive_status.text += "\nDepth hold controls pitch"
	_update_key_names()
	for key: String in _switches:
		var toggle: CheckBox = _switches[key]
		toggle.disabled = not _enabled or not _held.get(key) is bool
		toggle.set_pressed_no_signal(_held.get(key) == true)
	for key: String in _selectors:
		var index: int = InputTargets.HYDRO_MODES[key].find(_held.get(key))
		var selector: OptionButton = _selectors[key]
		selector.disabled = not _enabled or index < 0
		selector.select(index)
	for key: String in _sliders:
		var value: Variant = _held.get(key)
		if _overrides.has(key):
			var toggle: CheckBox = _overrides[key]
			toggle.disabled = not _enabled or not _held.has(key)
			toggle.set_pressed_no_signal(_number(value))
			if value == null:
				var depth := key == "depth_hold_m"
				_display(key, metrics.get("depth_m", 0.0) if depth else 0.0, false)
				_sliders[key].target.text = "Off" if depth else "Auto"
				continue
		if hydro and key in HYDRO_RAD_PER_UNIT and _number(value):
			value = rad_to_deg(value * HYDRO_RAD_PER_UNIT[key])
		_display(key, value, key != "power" or not cut)
	var lines: Array[String] = []
	if hydro:
		_reading(lines, "Jet thrust", metrics.get("thrust_n"), " N")
		_reading(lines, "Lift", metrics.get("lift_total_n"), " N")
		_reading(lines, "Drag", metrics.get("drag_total_n"), " N")
		_reading(lines, "Shaft", metrics.get("shaft_power_kw"), " kW")
		_reading(lines, "Boost left", metrics.get("boost_remaining_s"), " s")
		_reading(lines, "Depth", metrics.get("depth_m"), " m")
		_reading(lines, "Keel clearance", metrics.get("keel_clearance_m"), " m")
		_reading(lines, "Wing sweep", metrics.get("wing_sweep_deg"), "°")
		_reading(lines, "Cradle roll", metrics.get("cradle_world_roll_deg"), "°")
		_series(lines, "Gyro XYZ", metrics.get("cmg_tau_body_nm"), " Nm")
	else:
		if _number(metrics.get("stand_rad")):
			_reading(lines, "Kickstand fold", rad_to_deg(metrics.stand_rad), "°")
		_reading(lines, "Steer", metrics.get("steer_deg"), "°")
		_reading(lines, "Rear torque", metrics.get("rear_drive_torque_nm"), " Nm")
		_reading(lines, "Front brake", metrics.get("front_brake_torque_nm"), " Nm")
		_reading(lines, "Front load", metrics.get("front_normal_n"), " N")
		_reading(lines, "Rear load", metrics.get("rear_normal_n"), " N")
		_reading(lines, "Surge", metrics.get("hover_surge_n"), " N")
		_reading(lines, "Yaw", metrics.get("hover_yaw_nm"), " Nm")
		_reading(lines, "Lift", metrics.get("lift_n"), " N")
		_series(lines, "FL / FR / RL / RR", metrics.get("lift_stations_n"), " N")
	_feedback.text = "\n".join(lines) if not lines.is_empty() else "Waiting for telemetry"


func _build_r6() -> void:
	_yaw = CheckBox.new()
	_yaw.text = "Hold heading · Q / E to turn"
	_yaw.tooltip_text = "Uses measured yaw and gyro rate to adjust opposed fan tilt. Individual tilt edits release the hold."
	_yaw.focus_mode = Control.FOCUS_NONE
	_yaw.button_pressed = yaw_available
	_yaw.toggled.connect(func(_on: bool) -> void: yaw_changed.emit())
	add_child(_yaw)
	_title("Engine and fans")
	_slider("engine", "Engine / shaft governor", 0, 1, 0.001, "")
	_fan_selector = OptionButton.new()
	_fan_selector.focus_mode = Control.FOCUS_NONE
	_fan_selector.tooltip_text = "Select which fan targets to change"
	for title in FAN_NAMES:
		_fan_selector.add_item(title)
	_fan_selector.item_selected.connect(func(item: int) -> void:
		if direct_fans_enabled() and _fan != item - 1:
			fan_input_changed.emit()
		_fan = item - 1
		_update_r6())
	add_child(_fan_selector)
	_direct_fans = CheckBox.new()
	_direct_fans.text = "Direct fan input"
	_direct_fans.focus_mode = Control.FOCUS_NONE
	_direct_fans.tooltip_text = "Use the earlier keyboard and Xbox fan layout. Changing layout or fan releases held inputs. Centre and re-arm the pad."
	add_child(_direct_fans)
	var guide := _label("Roll / pitch → tilt X / Y\nLift → selected collective\nYaw → cabin heading\nBoost → governor\nHeading hold off")
	guide.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	guide.hide()
	add_child(guide)
	_direct_fans.toggled.connect(func(active: bool) -> void:
		if active:
			_yaw.button_pressed = false
		guide.visible = active
		_yaw.disabled = not _enabled or active
		fan_input_changed.emit())
	_slider("collective_deg", "Collective", 0, 30, 0.1, "°")
	_slider("tilt_x", "Tilt X", -20, 20, 0.1, "°")
	_slider("tilt_y", "Tilt Y", -20, 20, 0.1, "°")
	_slider("azimuth", "Tilt direction", 0, 360, 1, "°")
	_slider("radius", "Tilt magnitude", 0, 20, 0.1, "°")
	_action("Feather", "feather")
	_build_individual_fans()
	_title("Cabin gimbal")
	_level = CheckBox.new()
	_level.text = "Cabin levelling"
	_level.focus_mode = Control.FOCUS_NONE
	_level.toggled.connect(func(value: bool) -> void:
		if _enabled:
			target_changed.emit("cabin_level", value, []))
	add_child(_level)
	_slider("cabin_x", "Cabin X", -15, 15, 0.1, "°")
	_slider("cabin_y", "Cabin Y", -15, 15, 0.1, "°")
	_slider("cabin_yaw", "Cabin heading", -180, 180, 0.1, "°")
	_action("Face direction of travel", "face_travel")


func _build_individual_fans() -> void:
	var expand := CheckButton.new()
	expand.text = "Individual fans"
	expand.focus_mode = Control.FOCUS_NONE
	expand.tooltip_text = "Each tilt edit keeps the other axis fixed within the 20° cone."
	add_child(expand)
	for i in 4:
		for axis in [-1, 0, 1]:
			var key := "fan_%d_%d" % [i, axis]
			var title: String = FAN_NAMES[i + 1] + " · " + ["Collective", "Tilt X", "Tilt Y"][axis + 1]
			_slider(key, title, 0 if axis < 0 else -20, 30 if axis < 0 else 20, 0.1, "°")
			_individual_rows[key] = {"field": "collective_deg" if axis < 0 else "tilt_deg",
				"index": [i] if axis < 0 else [i, axis]}
			_sliders[key].row.hide()
	expand.toggled.connect(func(open: bool) -> void:
		for key: String in _individual_rows:
			_sliders[key].row.visible = open)


func _build_harpie() -> void:
	_title("Harpie pilot")
	for field: String in ["pitch", "roll", "yaw", "throttle"]:
		_slider(field, field.capitalize() + " input", 0 if field == "throttle" else -1, 1, 0.001, "")
	add_child(_label("Body posture"))
	_posture = OptionButton.new()
	_posture.focus_mode = Control.FOCUS_NONE
	for title: String in ["Standing", "Swan dive", "Prone glide"]:
		_posture.add_item(title)
	_posture.item_selected.connect(func(index: int) -> void:
		if _enabled and index >= 0 and index < InputTargets.HARPIE_POSTURES.size():
			target_changed.emit("posture", InputTargets.HARPIE_POSTURES[index], []))
	add_child(_posture)
	_action("Centre axes", "center_axes")


func _label(title: String) -> Label:
	var label := Label.new()
	label.text = title
	label.add_theme_font_size_override("font_size", 12)
	return label


func _title(title: String) -> void:
	var label := _label(title)
	label.add_theme_font_override("font", InstrumentStyle.DISPLAY)
	label.add_theme_color_override("font_color", Color("#d4f66a"))
	add_child(label)


func _action(title: String, action: String) -> void:
	var button := Button.new()
	button.text = title
	button.focus_mode = Control.FOCUS_NONE
	InstrumentStyle.style_key(button)
	button.pressed.connect(func() -> void:
		if _enabled:
			pilot_action.emit(action))
	add_child(button)
	_actions.append(button)


func _slider(key: String, title: String, lo: float, hi: float, step: float, unit: String) -> void:
	var container := VBoxContainer.new()
	container.add_theme_constant_override("separation", 0)
	add_child(container)
	var line := HBoxContainer.new()
	container.add_child(line)
	var label := _label(title)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	line.add_child(label)
	if _family == "habilis" and key in InputTargets.HYDRO_OVERRIDES:
		_add_override(key, line)
	var target := _label("—")
	target.add_theme_font_override("font", InstrumentStyle.DISPLAY)
	line.add_child(target)
	var slider := HSlider.new()
	slider.focus_mode = Control.FOCUS_NONE
	slider.scrollable = false
	slider.min_value = lo
	slider.max_value = hi
	slider.step = step
	slider.tooltip_text = title
	slider.value_changed.connect(_on_slider.bind(key))
	var precision := PrecisionAxis.new()
	container.add_child(precision)
	precision.configure(slider, title, 1.0 if unit == "°" else 0.1, unit)
	_sliders[key] = {"control": slider, "row": container, "target": target, "unit": unit, "precision": precision}


func _on_slider(value: float, key: String) -> void:
	if not _enabled or not _sliders[key].control.editable:
		return
	if _family != "r6":
		if _family == "habilis" and key in HYDRO_RAD_PER_UNIT:
			value = deg_to_rad(value) / HYDRO_RAD_PER_UNIT[key]
		target_changed.emit(key, value, [])
		return
	if _individual_rows.has(key):
		var entry: Dictionary = _individual_rows[key]
		individual_fan_changed.emit(entry.field, value, entry.index)
		return
	var fan_index: Array = [] if _fan == -1 else [_fan]
	match key:
		"collective_deg":
			target_changed.emit(key, value, fan_index)
		"tilt_x", "tilt_y":
			target_changed.emit("tilt_deg", value, [_fan, 0 if key == "tilt_x" else 1])
		"azimuth", "radius":
			var angle: float = value if key == "azimuth" else _sliders.azimuth.control.value
			var radius: float = value if key == "radius" else _sliders.radius.control.value
			_azimuth[_fan] = angle
			target_changed.emit("tilt_deg", Vector2.from_angle(deg_to_rad(angle)) * radius, fan_index)
		"cabin_x", "cabin_y", "cabin_yaw":
			target_changed.emit("cabin_deg", value, [["cabin_x", "cabin_y", "cabin_yaw"].find(key)])
		_:
			target_changed.emit(key, value, [])


func _display(key: String, value: Variant, allow := true, mixed := false) -> void:
	var row: Dictionary = _sliders[key]
	var slider: HSlider = row.control
	slider.editable = _enabled and allow and _number(value)
	if _number(value):
		slider.set_value_no_signal(value)
		row.target.text = "Mixed" if mixed else (("%.*f" % [step_decimals(slider.step), value]) + row.unit)
	else:
		row.target.text = "—"
	row.precision.sync()


func _update_r6() -> void:
	_yaw.visible = yaw_available
	_yaw.disabled = not _enabled or direct_fans_enabled()
	_direct_fans.disabled = not _enabled
	_fan_selector.disabled = direct_fans_enabled() and not _enabled
	for key: String in _individual_rows:
		var entry: Dictionary = _individual_rows[key]
		var value: Variant = _at(_held.get(entry.field), entry.index[0])
		if entry.index.size() > 1:
			value = _at(value, entry.index[1])
		_display(key, value)
	_display("engine", _held.get("engine"))
	var pitch := _fan_values(_held.get("collective_deg"))
	var x := _fan_values(_held.get("tilt_deg"), 0)
	var y := _fan_values(_held.get("tilt_deg"), 1)
	_display("collective_deg", _mean(pitch), true, _mixed(pitch))
	_display("tilt_x", _mean(x), true, _mixed(x))
	_display("tilt_y", _mean(y), true, _mixed(y))
	var can_tilt := not x.is_empty() and not y.is_empty()
	var tilt := Vector2(_mean(x), _mean(y)) if can_tilt else Vector2.ZERO
	if tilt.length() > 0.001:
		_azimuth[_fan] = fposmod(rad_to_deg(tilt.angle()), 360.0)
	var mixed_tilt := _mixed(x) or _mixed(y)
	_display("azimuth", _azimuth.get(_fan, 0.0) if can_tilt else null, true, mixed_tilt)
	_display("radius", tilt.length() if can_tilt else null, true, mixed_tilt)
	var level: Variant = _held.get("cabin_level")
	_level.disabled = not _enabled or not level is bool
	_level.set_pressed_no_signal(level == true)
	for i in 3:
		_display(["cabin_x", "cabin_y", "cabin_yaw"][i], _at(_held.get("cabin_deg"), i), i == 2 or level == false)
	var obs: Dictionary = _view.get("observation", {})
	var lines: Array[String] = []
	if _fan < 0:
		_series(lines, "Fan RPM (E/N/W/S)", obs.get("rotor_rpm"), "")
		_series(lines, "Measured collective", obs.get("collective_feedback_deg"), "°")
	else:
		_reading(lines, "Fan RPM", _at(obs.get("rotor_rpm"), _fan), "")
		_reading(lines, "Measured collective", _at(obs.get("collective_feedback_deg"), _fan), "°")
		_series(lines, "Measured tilt X/Y", _at(obs.get("tilt_feedback_deg"), _fan), "°")
	_series(lines, "Gimbal X/Y/yaw", obs.get("cabin_feedback_deg"), "°")
	_feedback.text = "\n".join(lines)


func _fan_values(values: Variant, axis := -1) -> Array[float]:
	var result: Array[float] = []
	var fans: Array = range(4) if _fan < 0 else [_fan]
	for i: int in fans:
		var value: Variant = _at(values, i)
		if axis >= 0:
			value = _at(value, axis)
		if not _number(value):
			result.clear()
			break
		result.append(value)
	return result


func _update_harpie() -> void:
	for key: String in _sliders:
		_display(key, _held.get(key))
	var posture := InputTargets.HARPIE_POSTURES.find(_held.get("posture"))
	_posture.select(posture)
	_posture.disabled = not _enabled or posture < 0
	var details: Dictionary = _view.get("harpie", {})
	var obs: Dictionary = _view.get("observation", {})
	var lines: Array[String] = []
	_reading(lines, "Airspeed", obs.get("airspeed_mps"), " m/s")
	var attitude: Variant = obs.get("roll_pitch_heading_deg")
	_reading(lines, "Pitch", _at(attitude, 1), "°")
	_reading(lines, "Bank", _at(attitude, 0), "°")
	_reading(lines, "Clearance at centre of mass", details.get("clearance_m"), " m")
	_reading(lines, "Total thrust", details.get("propulsion", {}).get("total_thrust_n"), " N")
	_feedback.text = "\n".join(lines)


func _update_helm() -> void:
	var boat: Dictionary = _view.get("boat", {})
	var limits: Dictionary = boat.get("surface_limits", {})
	for key: String in _sliders:
		var row: Dictionary = _sliders[key]
		var limit: Dictionary = limits.get(key, {})
		var supported: bool = _number(limit.get("min")) and _number(limit.get("max")) and limit.min <= limit.max
		row.row.visible = supported
		if supported:
			var slider: HSlider = row.control
			slider.set_block_signals(true)
			slider.min_value = limit.min
			slider.max_value = limit.max
			slider.set_block_signals(false)
		_display(key, _held.get(key), supported and limit.get("min") != limit.get("max"))
	var lines: Array[String] = []
	_reading(lines, "Speed", boat.get("speed_mps"), " m/s")
	var surfaces: Dictionary = boat.get("control_surfaces", {})
	for key: String in ["rudder", "elevator", "aileron", "aft_ski"]:
		var surface: Dictionary = surfaces.get(key, {})
		var caption := "Aft trim ski" if key == "aft_ski" else key.capitalize()
		_reading(lines, caption + " measured", surface.get("achieved_deg"), "°", surface.get("saturated") == true)
	var skis: Dictionary = surfaces.get("skis", {})
	for key: String in ["port", "stbd"]:
		_reading(lines, ("Port" if key == "port" else "Starboard") + " ski", skis.get(key + "_achieved_deg"), "°", skis.get("saturated") == true)
	var ecu: Variant = surfaces.get("ecu", {}).get("mode")
	if ecu is String:
		lines.append("ECU  " + ecu)
	_feedback.text = "\n".join(lines)


static func _at(values: Variant, i: int) -> Variant:
	return values[i] if values is Array and i >= 0 and i < values.size() else null


static func _number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))


static func _mean(values: Array[float]) -> Variant:
	if values.is_empty():
		return null
	var total := 0.0
	for value in values:
		total += value
	return total / values.size()


static func _mixed(values: Array[float]) -> bool:
	for value in values:
		if not is_equal_approx(value, values[0]):
			return true
	return false


static func _format(value: float, unit: String) -> String:
	return "%.2f" % value if unit.is_empty() else "%.1f%s" % [value, unit]


static func _reading(lines: Array[String], title: String, value: Variant, unit: String, saturated := false) -> void:
	if _number(value):
		lines.append("%s  %s%s" % [title, _format(value, unit), " [SAT]" if saturated else ""])


static func _series(lines: Array[String], title: String, values: Variant, unit: String) -> void:
	if not values is Array or values.is_empty():
		return
	var text: PackedStringArray = []
	for value: Variant in values:
		if not _number(value):
			return
		text.append(_format(value, unit))
	lines.append(title + "  " + " / ".join(text))
