extends VBoxContainer
## SDL logical axes; this panel edits only input normalization, never the plant.
const Cal = preload("res://ui/pad_calibration.gd")
const FlightInput = preload("res://flight/flight_input.gd")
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
	add_child(_label("Xbox input calibration"))
	_monitor.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_monitor)
	var grid := GridContainer.new()
	grid.columns = 3
	add_child(grid)
	for i in Cal.LOGICAL.size():
		grid.add_child(_label(["Roll / lateral", "Pitch / longitudinal", "Yaw / R6 sideways", "R6 forward / back"][i]))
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
	add_child(switches)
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
	add_child(actions)
	_center_button = _button(actions, "Set centre", _center, "Release both sticks and both triggers first")
	_range_button = _button(actions, "Learn travel", _learn)
	var profile := HBoxContainer.new()
	add_child(profile)
	_button(profile, "Save profile", _save)
	_button(profile, "Reload", _load)
	_button(profile, "Defaults", _defaults)
	_button(profile, "Earlier steering", _legacy_steering, "Set the previous native steering exponent of 1.70")
	add_child(_status)
	_status.text = "Release controls, set centre, then sweep both sticks."
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			pilot.calibration.learning = false
	)
	_read()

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
