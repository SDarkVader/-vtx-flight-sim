extends VBoxContainer
## SDL logical axes; this panel edits only input normalization, never the plant.
signal bindings_changed

const Cal = preload("res://ui/pad_calibration.gd")
const FlightInput = preload("res://flight/flight_input.gd")
const Joystick = preload("res://flight/joystick_profile.gd")
const AXES_BY_VEHICLE := {
	"phantom": ["Roll", "Pitch", "Yaw", "Unused · R6 travel / NV brake", "Lift down", "Lift up"],
	"r6": ["Roll / fan tilt", "Pitch / fan tilt", "Sideways / cabin yaw", "Forward / back", "Collective down", "Collective up"],
	"harpie": ["Roll", "Pitch", "Yaw", "Unused · R6 travel / NV brake", "Throttle down", "Throttle up"],
	"ricochet": ["Ailerons", "Elevator", "Rudder", "Unused · R6 travel / NV brake", "Throttle down", "Throttle up"],
	"habilis": ["Roll", "Pitch", "Steer", "Unused · R6 travel / NV brake", "Thrust down", "Thrust up"],
	"nevaldi-nv001": ["Steer / roll", "Brake / pitch", "Steer / yaw", "Brake · pull back", "Drive down", "Drive up"],
}
# Same order as Joystick.BUTTONS. Inactive slots remain editable.
const BUTTON_NAMES := ["A", "X", "Y", "View", "Menu", "LS", "RS", "Left", "Up", "Down", "Right", "Hold B", "LB", "RB"]
const BUTTONS_BY_VEHICLE := {
	"phantom": ["Legs", "Deploy", "Manual lift", "Stow", "Vertical", "Forward", "Wheel brakes", "Airbrake", "Boost −", "Boost +"],
	"r6": ["Cabin level", "Engine", "", "", "", "", "", "Feather", "Turn / governor −", "Turn / governor +"],
	"harpie": ["Posture", "", "Centre axes", "", "Stand", "Prone", "", "Centre axes", "", ""],
	"ricochet": ["Reverse", "", "", "", "", "", "Cut throttle", "Cut throttle", "Bias −", "Bias +"],
	"habilis": ["Dive / skim", "Overboost", "Gyro mode", "Auto sweep", "Deploy wings", "Sweep wings", "Cut thrust", "Cut thrust", "Ballast −", "Ballast +"],
	"nevaldi-nv001": ["Road / hover", "", "", "", "Fine steer left", "Fine steer right", "Cut drive", "Cut drive + lift", "Lift −", "Lift +"],
}
var _axis_names: Array[Label] = []
var _button_names: Array[Label] = []
var _devices := OptionButton.new()
var _device_ids: Array[int] = []
var _xbox := VBoxContainer.new()
var _custom := VBoxContainer.new()
var _raw := Label.new()
var _message := Label.new()
var _axis_pickers := {}
var _button_pickers := {}
var _invert_axis := {}
var _tuning := {}
var _current_id := -2
var pilot: FlightInput
var pickers: Array[OptionButton] = []
var inversions: Array[CheckButton] = []
var ranges: Dictionary[String, HSlider] = {}
var numbers: Dictionary[String, Label] = {}
var _swap: CheckButton
var _full: CheckButton
var _range_button: Button
var _center_button: Button
var _monitor := Label.new()
var _status := Label.new()
var _last_monitor := -1

func setup(input: FlightInput) -> void:
	pilot = input
	add_child(_label("Controller · select a device to configure it"))
	add_child(_devices)
	_devices.focus_mode = Control.FOCUS_NONE
	_devices.fit_to_longest_item = false
	_devices.item_selected.connect(_select_device)
	add_child(_custom)
	add_child(_xbox)
	_build_custom()
	_refresh_devices()
	_xbox.add_child(_label("Xbox input calibration"))
	_monitor.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_xbox.add_child(_monitor)
	var grid := GridContainer.new()
	grid.columns = 3
	_xbox.add_child(grid)
	for i in Cal.LOGICAL.size():
		_axis_names.append(_label(""))
		grid.add_child(_axis_names.back())
		var p := OptionButton.new()
		p.focus_mode = Control.FOCUS_NONE
		for axis: String in Cal.NAMES:
			p.add_item(axis)
		grid.add_child(p)
		pickers.append(p)
		p.item_selected.connect(func(index: int) -> void:
			_edit()
			pilot.calibration.assign(i, Cal.STICKS[index])
			_read()
		)
		var invert := CheckButton.new()
		invert.text = "Invert"
		invert.focus_mode = Control.FOCUS_NONE
		grid.add_child(invert)
		inversions.append(invert)
		invert.toggled.connect(func(on: bool) -> void:
			_edit()
			pilot.calibration.inverted[i] = on
		)
	for spec: Array in [["Stick dead zone", "stick_zone", 0, 0.49], ["Trigger dead zone", "trigger_zone", 0, 0.49], ["Steering exponent", "yaw_curve", 1, 3]]:
		grid.add_child(_label(spec[0]))
		var field: String = spec[1]
		var s := HSlider.new()
		s.min_value = spec[2]
		s.max_value = spec[3]
		s.step = 0.01
		s.custom_minimum_size.x = 114
		s.focus_mode = Control.FOCUS_NONE
		s.scrollable = false
		s.tooltip_text = "1 is linear. Higher values soften centre steering while retaining full travel." if field == "yaw_curve" else spec[0]
		grid.add_child(s)
		ranges[field] = s
		var n := Label.new()
		numbers[field] = n
		grid.add_child(n)
		s.value_changed.connect(func(v: float) -> void:
			_edit()
			pilot.calibration.set(field, v)
			n.text = "%.2f" % v
		)
	var switches := HBoxContainer.new()
	_xbox.add_child(switches)
	_swap = CheckButton.new()
	_swap.text = "Swap triggers"
	_swap.focus_mode = Control.FOCUS_NONE
	switches.add_child(_swap)
	_swap.toggled.connect(func(on: bool) -> void:
		_edit()
		pilot.calibration.swap_triggers = on
	)
	_full = CheckButton.new()
	_full.text = "Full-travel Phantom keys"
	_full.tooltip_text = "The bound pitch, roll and yaw keys demand full travel. Off retains the trim-oriented preset."
	_full.focus_mode = Control.FOCUS_NONE
	switches.add_child(_full)
	_full.toggled.connect(func(on: bool) -> void:
		_edit()
		pilot.calibration.full_keys = on
	)
	var actions := HBoxContainer.new()
	_xbox.add_child(actions)
	_center_button = _button(actions, "Set centre", _center, "Release both sticks and both triggers first")
	_range_button = _button(actions, "Learn travel", _learn)
	var profile := HBoxContainer.new()
	_xbox.add_child(profile)
	_button(profile, "Save profile", _save)
	_button(profile, "Reload", _load)
	_button(profile, "Defaults", _defaults)
	_button(profile, "Earlier steering", _legacy_steering, "Set the previous native steering exponent of 1.70")
	_xbox.add_child(_status)
	_status.text = "Release controls, set centre, then sweep both sticks."
	visibility_changed.connect(func() -> void:
		if pilot.joystick != null:
			pilot.joystick.monitoring = is_visible_in_tree()
		if not is_visible_in_tree():
			pilot.calibration.learning = false
	)
	edit_profile(input, input.binding_family())


func edit_profile(input: FlightInput, family: String) -> void:
	if pilot != input:
		pilot.calibration.learning = false
		if pilot.joystick != null:
			pilot.joystick.monitoring = false
	pilot = input
	if pilot.joystick != null:
		pilot.joystick.monitoring = is_visible_in_tree()
	var axes: Array = AXES_BY_VEHICLE[family]
	for i in _axis_names.size():
		_axis_names[i].text = axes[i % axes.size()]
	var local: Array = BUTTONS_BY_VEHICLE[family]
	var buttons: Array = local.slice(0, 2) + ["Help", "Camera", "Start / pause", "Arm"] + local.slice(2)
	for i in _button_names.size():
		_button_names[i].text = BUTTON_NAMES[i] + " · " + ("Unused" if buttons[i].is_empty() else buttons[i])
	_full.visible = family == "phantom"
	_message.text = ""
	_status.text = "Release controls, set centre, then sweep both sticks."
	_current_id = -2
	_refresh_devices()
	_read()
	_sync_custom()


func _edit() -> void:
	pilot.disarm_pad()
	pilot.calibration.learning = false
	_status.text = "Input settings changed. Centre and re-arm. Save to keep."

func _center() -> void:
	_edit()
	_status.text = "Centre sampled." if pilot.calibrate_center() else "Not centred, not focused, or no mapped controller."

func _learn() -> void:
	if pilot.calibration.learning:
		_status.text = "Endpoints captured. Centre and re-arm." if pilot.calibration.finish_range() else "Incomplete sweep. Previous endpoints retained."
	elif pilot.pad_id >= 0:
		pilot.disarm_pad()
		pilot.calibration.begin_range()
		_status.text = "Sweep LX, LY, RX and RY to both stops, then finish travel."

func _save() -> void:
	if pilot.calibration.learning:
		_status.text = "Finish the travel sample before saving."
		return
	_status.text = "Profile saved." if pilot.calibration.save_profile() == OK else "Could not write controller profile."

func _load() -> void:
	_edit()
	pilot.calibration.load_profile()
	_status.text = "Saved profile loaded (defaults if unavailable)."
	_read()

func _defaults() -> void:
	_edit()
	pilot.calibration.reset_defaults()
	_status.text = "Default input profile staged. Save to keep."
	_read()

func _legacy_steering() -> void:
	_edit()
	pilot.calibration.yaw_curve = 1.7
	_read()

func _read() -> void:
	for i in pickers.size():
		pickers[i].select(Cal.STICKS.find(pilot.calibration.mapping[i]))
		inversions[i].set_pressed_no_signal(pilot.calibration.inverted[i])
	for field: String in ranges:
		var v := float(pilot.calibration.get(field))
		ranges[field].set_value_no_signal(v)
		numbers[field].text = "%.2f" % v
	_swap.set_pressed_no_signal(pilot.calibration.swap_triggers)
	_full.set_pressed_no_signal(pilot.calibration.full_keys)

func _process(_delta: float) -> void:
	if not is_visible_in_tree() or pilot == null or Time.get_ticks_msec() - _last_monitor < 75:
		return
	_last_monitor = Time.get_ticks_msec()
	_refresh_devices()
	if pilot.joystick != null:
		var joystick := pilot.joystick
		if joystick.device < 0:
			_raw.text = "Disconnected. Select a device again and centre it before arming."
			return
		var readings := PackedStringArray()
		for channel: int in joystick.raw:
			readings.append("%d  %+.3f" % [channel, joystick.raw[channel]])
		_raw.text = "Raw axes   " + "    ".join(readings) + "\nPressed buttons   " + str(joystick.pressed)
		return
	var v := pilot.axis_monitor()
	_monitor.text = "%s  ·  P %+.2f   R %+.2f   Y %+.2f   RY %+.2f   + %.2f   − %.2f" % [pilot.pad_name if pilot.pad_id >= 0 else "Disconnected", v.pitch, v.roll, v.yaw, v.ry, v.increase, v.decrease]
	_center_button.disabled = pilot.pad_id < 0
	_range_button.disabled = pilot.pad_id < 0
	_range_button.text = "Finish travel" if pilot.calibration.learning else "Learn travel"


func _label(caption: String) -> Label:
	var item := Label.new()
	item.text = caption
	return item


func _button(host: Control, caption: String, target: Callable, hint := "") -> Button:
	var item := Button.new()
	item.text = caption
	item.tooltip_text = hint
	item.focus_mode = Control.FOCUS_NONE
	item.pressed.connect(target)
	host.add_child(item)
	return item


func _refresh_devices() -> void:
	var ids: Array[int] = []
	for id: int in Input.get_connected_joypads():
		if not FlightInput.is_xbox_mapping(Input.is_joy_known(id), Input.get_joy_name(id), Input.get_joy_info(id).get("raw_name", "")):
			ids.append(id)
	var selected := -1 if pilot.joystick == null else pilot.joystick.device
	if ids == _device_ids and selected == _current_id and (pilot.joystick == null) == _xbox.visible:
		return
	_device_ids = ids
	_current_id = selected
	_devices.clear()
	_devices.add_item("Xbox / XInput · automatic")
	for device: int in ids:
		_devices.add_item("%s · device %d" % [Input.get_joy_name(device), device])
	_devices.select(0 if pilot.joystick == null else (ids.find(selected) + 1 if selected in ids else -1))
	_custom.visible = pilot.joystick != null
	_xbox.visible = not _custom.visible


func _select_device(index: int) -> void:
	if index < 0 or index > _device_ids.size():
		return
	pilot.select_device(-1 if index == 0 else _device_ids[index - 1])
	if pilot.joystick != null:
		pilot.joystick.monitoring = is_visible_in_tree()
	_current_id = -2
	_refresh_devices()
	_sync_custom()
	_message.text = "Disarmed. Confirm the raw channels and neutral positions before arming."
	if pilot.joystick != null and not pilot.joystick.unique_device():
		_message.text = "Device disconnected or indistinguishable from another controller. Profile saving and loading are disabled."


func _build_custom() -> void:
	var guide := _label("Move one control at a time. Match its raw number below. The guide uses Xbox names for the functions you assign. Leave unused controls unassigned. Release all controls, then set neutral. After returning to flight, arm with the keyboard or side panel.")
	for line: Label in [guide, _raw, _message]:
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_custom.add_child(line)
	var actions := HFlowContainer.new()
	_custom.add_child(actions)
	_button(actions, "Set neutral", _neutral)
	_button(actions, "Save joystick", _save_joystick)
	_button(actions, "Reload", _reload_joystick)
	_button(actions, "Unassign all", _clear_joystick)
	var grid := GridContainer.new()
	grid.columns = 3
	_custom.add_child(grid)
	for i in Joystick.AXES.size():
		var target: int = Joystick.AXES[i]
		_axis_names.append(_label(""))
		grid.add_child(_axis_names.back())
		_axis_pickers[target] = _channel_picker(grid, target, true)
		var invert := CheckButton.new()
		invert.text = "Invert"
		invert.focus_mode = Control.FOCUS_NONE
		invert.toggled.connect(_invert.bind(target))
		grid.add_child(invert)
		_invert_axis[target] = invert
	for field: String in ["zone", "trigger_zone", "curve"]:
		grid.add_child(_label({"zone":"Stick dead zone", "trigger_zone":"Trigger dead zone", "curve":"Steering exponent"}[field]))
		var amount := SpinBox.new()
		amount.min_value = 1.0 if field == "curve" else 0.0
		amount.max_value = 3.0 if field == "curve" else 0.49
		amount.step = 0.01
		amount.value_changed.connect(_tune.bind(field))
		grid.add_child(amount)
		grid.add_child(Control.new())
		_tuning[field] = amount
	for i in Joystick.BUTTONS.size():
		var target: int = Joystick.BUTTONS[i]
		_button_names.append(_label(""))
		grid.add_child(_button_names.back())
		_button_pickers[target] = _channel_picker(grid, target, false)
		grid.add_child(Control.new())


func _channel_picker(grid: GridContainer, target: int, axis: bool) -> OptionButton:
	var picker := OptionButton.new()
	picker.focus_mode = Control.FOCUS_NONE
	picker.add_item("Unassigned")
	for i in (JOY_AXIS_MAX if axis else JOY_BUTTON_MAX):
		picker.add_item(("Axis " if axis else "Button ") + str(i))
	picker.item_selected.connect(_map_channel.bind(target, axis))
	grid.add_child(picker)
	return picker


func _map_channel(index: int, target: int, axis: bool) -> void:
	var stick := pilot.joystick
	if stick == null:
		return
	pilot.disarm_pad()
	var ok := stick.bind_axis(target, index - 1) if axis else stick.bind_button(target, index - 1)
	_message.text = "Changed. Set neutral before arming." if ok else "Already assigned. Unassign that channel first."
	_sync_custom()


func _invert(enabled: bool, target: int) -> void:
	if pilot.joystick != null:
		pilot.disarm_pad()
		pilot.joystick.reversed[target] = enabled


func _tune(value: float, field: String) -> void:
	if pilot.joystick != null:
		pilot.disarm_pad()
		pilot.joystick.set(field, value)


func _sync_custom() -> void:
	bindings_changed.emit()
	var stick := pilot.joystick
	if stick == null:
		return
	for target: int in _axis_pickers:
		_axis_pickers[target].select(stick.axes.get(target, -1) + 1)
		_invert_axis[target].disabled = not stick.axes.has(target)
		_invert_axis[target].set_pressed_no_signal(stick.reversed.get(target, false))
	for target: int in _button_pickers:
		_button_pickers[target].select(stick.buttons.get(target, -1) + 1)
	for field: String in _tuning:
		_tuning[field].set_value_no_signal(stick.get(field))


func _neutral() -> void:
	pilot.disarm_pad()
	_message.text = "Neutral captured." if pilot.joystick.capture_center() else "Release buttons, centre assigned sticks and release lift axes."


func _save_joystick() -> void:
	_message.text = "Joystick profile saved." if pilot.joystick.save() == OK else "Could not save. Check assignments, neutral and device connection."


func _reload_joystick() -> void:
	pilot.disarm_pad()
	_message.text = "Joystick profile loaded." if pilot.joystick.load_profile() else "No compatible profile. All channels unassigned."
	_sync_custom()


func _clear_joystick() -> void:
	pilot.disarm_pad()
	pilot.joystick.clear()
	_sync_custom()
	_message.text = "All joystick channels unassigned for this session."
