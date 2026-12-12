extends Control

signal action_requested(action: String)
signal refresh_requested

const InstrumentStyle = preload("res://ui/road_instrument_style.gd")
const FORK := "fork"
const FRESH := "fresh"
const RESUME := "resume"
const TITLE := "Saved flight recovery"

var _recovery: Dictionary = {}
var _blocked_reason := ""
var _lookup := false
var _pending := false
var _action := ""
var _replay_suppressed := false
var _status_message := ""
var _retry := false

var _offer: Button
var _dialog: Window
var _detail: Label
var _status: Label
var _close: Button
var _refresh: Button
var _fork: Button
var _fork_help: Label
var _fresh: Button
var _fresh_help: Label
var _resume: Button


func _ready() -> void:
	name = "RoadCheckpointRecovery"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_offer = _button(self, TITLE, open_offer)
	_offer.position = Vector2(16.0, 80.0)
	_dialog = Window.new()
	_dialog.name = "SavedFlightRecovery"
	_dialog.title = TITLE
	_dialog.visible = false
	_dialog.transient = true
	_dialog.exclusive = true
	_dialog.borderless = true
	_dialog.unresizable = true
	_dialog.close_requested.connect(_close_offer)
	_dialog.window_input.connect(_dialog_input)
	add_child(_dialog)
	_build_dialog()
	_render()


func has_offer() -> bool:
	return not _replay_suppressed and (not _recovery.is_empty() or not _blocked_reason.is_empty())


func set_recovery_blocked(reason: String) -> void:
	if _pending or reason == _blocked_reason:
		return
	_blocked_reason = reason
	_recovery.clear()
	_lookup = false
	_retry = false
	_status_message = ""
	if reason.is_empty() and is_node_ready():
		_dialog.hide()
	_render()


func set_replay_suppressed(suppressed: bool) -> void:
	if suppressed == _replay_suppressed:
		return
	_replay_suppressed = suppressed
	if suppressed and not _pending and is_node_ready():
		_dialog.hide()
	_render()


func begin_lookup() -> void:
	if _pending or _lookup:
		return
	_lookup = true
	_retry = false
	_status_message = "Checking saved flight…"
	_render()


func present(recovery: Dictionary) -> void:
	if _pending:
		return
	_lookup = false
	_retry = false
	_recovery = recovery.duplicate(true) if recovery.get("available") == true else {}
	_status_message = ""
	if _recovery.is_empty():
		_status_message = "No saved flight needs recovery."
	elif not (_can_fork() or _can_start_fresh() or _can_resume()):
		_status_message = "No recovery action is available for this saved flight."
	_render()


func finish_lookup(error: String) -> void:
	if _pending:
		return
	_lookup = false
	if not error.is_empty():
		_status_message = "Could not check the saved flight. " + error
		_retry = true
	_render()


func open_offer() -> void:
	if not is_node_ready() or not has_offer() or _dialog.visible:
		return
	_dialog.popup_centered_clamped(Vector2i(960, 320), 0.85)
	_close.grab_focus()
	if not _lookup and not _pending and (_recovery.is_empty() or _retry):
		refresh_requested.emit()


func set_pending(pending: bool) -> void:
	_pending = pending
	if pending:
		_lookup = false
		_retry = false
	_render()


func finish_action(error: String) -> void:
	if not _pending:
		return
	_pending = false
	if error.is_empty():
		_recovery.clear()
		_blocked_reason = ""
		_status_message = ""
		if is_node_ready():
			_dialog.hide()
	else:
		var failure := "Could not continue the saved flight."
		if _action == FRESH:
			failure = "Could not start fresh."
		elif _action == RESUME:
			failure = "Could not restore the saved flight."
		_status_message = failure + " " + error
		_retry = true
		if _replay_suppressed and is_node_ready():
			_dialog.hide()
	_action = ""
	_render()


func _build_dialog() -> void:
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = InstrumentStyle.PANEL
	style.border_color = InstrumentStyle.BORDER
	style.set_border_width_all(1)
	style.content_margin_left = 24.0
	style.content_margin_right = 24.0
	style.content_margin_top = 20.0
	style.content_margin_bottom = 20.0
	panel.add_theme_stylebox_override("panel", style)
	_dialog.add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 10)
	panel.add_child(rows)
	var header := HBoxContainer.new()
	rows.add_child(header)
	var title := _label(header, TITLE)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 21)
	title.add_theme_color_override("font_color", InstrumentStyle.INK)
	_close = _button(header, "Close", _close_offer)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	rows.add_child(scroll)
	var choices := VBoxContainer.new()
	choices.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choices.add_theme_constant_override("separation", 10)
	scroll.add_child(choices)
	_detail = _label(choices, "")
	_status = _label(choices, "")
	_fresh_help = _label(choices, "The previous flight and checkpoint will be retained. Return to vehicle selection to start a new mission.")
	_fresh = _button(choices, "Keep previous flight and start fresh", _request_action.bind(FRESH))
	_fork_help = _label(choices, "A separate flight will continue from the checkpoint and open paused. The original record and its later evidence stay available.")
	_fork = _button(choices, "Create continuation", _request_action.bind(FORK))
	_resume = _button(choices, "Restore paused flight", _request_action.bind(RESUME))
	_refresh = _button(choices, "Refresh recovery choices", _request_refresh)


func _request_refresh() -> void:
	if not _pending and not _lookup and not _replay_suppressed:
		refresh_requested.emit()


func _request_action(action: String) -> void:
	if _pending or _lookup or not has_offer() or not _dialog.visible:
		return
	match action:
		FRESH:
			if not _can_start_fresh():
				return
			_status_message = "Preserving the previous flight…"
		FORK:
			if not _can_fork():
				return
			_status_message = "Creating continuation…"
		RESUME:
			if not _can_resume():
				return
			_status_message = "Restoring paused flight…"
		_:
			return
	_action = action
	set_pending(true)
	action_requested.emit(action)


func _can_fork() -> bool:
	return _recovery.get("fork_available") == true and _checkpoint_identified()


func _can_start_fresh() -> bool:
	return _recovery.get("fresh_start_available") == true and _has_text(_recovery.get("recovery_token"))


func _can_resume() -> bool:
	return _recovery.get("restore_available") == true and _checkpoint_identified() and _has_text(_recovery.get("recovery_token"))


func _checkpoint_identified() -> bool:
	return _has_text(_recovery.get("run_id")) and _has_text(_recovery.get("checkpoint_sha256")) and _finite_time(_recovery.get("checkpoint_time_s"))


func _render() -> void:
	if not is_node_ready():
		return
	_offer.visible = has_offer()
	_fork.visible = _can_fork()
	_fork_help.visible = _fork.visible
	_fresh.visible = _can_start_fresh()
	_fresh_help.visible = _fresh.visible
	_resume.visible = _can_resume()
	_refresh.visible = _retry
	for button: Button in [_fork, _fresh, _resume, _refresh]:
		button.disabled = _pending or _lookup or _replay_suppressed
	_close.disabled = _pending
	var description := PackedStringArray()
	var run_id: Variant = _recovery.get("run_id")
	var checkpoint: Variant = _recovery.get("checkpoint_time_s")
	if _has_text(run_id):
		if _finite_time(checkpoint):
			description.append("Flight %s at %.2f s." % [run_id, checkpoint])
		else:
			description.append("Flight %s." % run_id)
	var reason: Variant = _recovery.get("reason")
	if not _has_text(reason):
		reason = _blocked_reason
	if _has_text(reason):
		description.append(reason)
	_detail.text = " ".join(description)
	_detail.visible = not _detail.text.is_empty()
	_status.text = _status_message
	_status.visible = not _status_message.is_empty()


func _close_offer() -> void:
	if not _pending:
		_dialog.hide()


func _dialog_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_dialog.set_input_as_handled()
		_close_offer()


static func _has_text(value: Variant) -> bool:
	return value is String and not value.is_empty()


static func _finite_time(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


static func _button(parent: Control, label: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = label
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	button.pressed.connect(action)
	parent.add_child(button)
	return button


static func _label(parent: Control, caption: String) -> Label:
	var label := Label.new()
	label.text = caption
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override("font_color", InstrumentStyle.MUTED)
	label.add_theme_font_size_override("font_size", 14)
	parent.add_child(label)
	return label
