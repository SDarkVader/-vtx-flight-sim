extends VBoxContainer
## The main vehicles and Ricochet choices from Road's model selector.

signal page_requested
signal vehicle_requested(family: String, berth: String, profile: String)

const VEHICLES := {
	"phantom": "Phantom A10-D",
	"r6": "Argon R6",
	"ricochet": "Ricochet RC-01",
	"harpie": "Harpie",
	"habilis": "JS-Habilis R0.1",
	"nevaldi-nv001": "JS-Nevaldi R0.1 · NV-001",
}
const BERTHS := {"ricochet-airport": "Airport Landing", "ricochet-marina": "Lantern Marina"}
const PROFILES := {"rc01-planing-3pt-v1": "RC01-P1-R1 · Planing skis", "rc01-hydrofoil-ski-v1": "RC01-H1-R1 · Hydrofoil skis"}

const ChangePage = preload("change_vehicle.gd")
var page: ChangePage
var pending: Dictionary = {}
var _change: Button
var meridian := false
var _current: OptionButton
var _dialog: VBoxContainer
var _load: Button
var _cancel: Button
var _berth: OptionButton
var _profile: OptionButton
var _message: Label
var _family := "phantom"
var _boat_id := ""
var _active := false
var _enabled := false


func _ready() -> void:
	name = "RoadVehicleSelector"
	if meridian:
		_change = Button.new()
		_change.name = "ChangeVehicle"
		_change.text = "Change vehicle"
		_change.disabled = true
		_change.focus_mode = Control.FOCUS_NONE
		_change.pressed.connect(func() -> void: page_requested.emit())
		add_child(_change)
		var layer := CanvasLayer.new()
		layer.layer = 16
		add_child(layer)
		page = ChangePage.new()
		layer.add_child(page)
		page.setup(BERTHS, PROFILES)
		page.requested.connect(_request_change)
		return
	_current = OptionButton.new()
	_dialog = VBoxContainer.new()
	_load = Button.new()
	_cancel = Button.new()
	_berth = OptionButton.new()
	_profile = OptionButton.new()
	_message = Label.new()
	var choices := VEHICLES.duplicate()
	choices.erase("habilis")
	choices.erase("nevaldi-nv001")
	_labeled(self, "Vehicle", _current, choices, "Choose a vehicle")
	_current.name = "MainVehicle"
	_current.fit_to_longest_item = false
	# Selecting the already-loaded Ricochet opens its profile choices again.
	_current.allow_reselect = true
	_current.item_selected.connect(_choose_main)
	_current.disabled = true
	_dialog.hide()
	add_child(_dialog)
	var content := _dialog
	_berth.fit_to_longest_item = false
	_profile.fit_to_longest_item = false
	_labeled(content, "Berth", _berth, BERTHS)
	_berth.name = "RicochetBerth"
	_labeled(content, "Nine-surface profile", _profile, PROFILES, "Choose a profile")
	_profile.name = "RicochetProfile"
	_profile.item_selected.connect(func(_index: int) -> void: _update_dialog())
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(_message)
	var actions := HBoxContainer.new()
	content.add_child(actions)
	_load.text = "Load Ricochet"
	_cancel.text = "Cancel"
	actions.add_child(_load)
	actions.add_child(_cancel)
	_load.pressed.connect(_load_ricochet)
	_cancel.pressed.connect(_dialog.hide)


func _open_ricochet() -> void:
	_select(_berth, "ricochet-airport" if _boat_id.is_empty() else _boat_id)
	_profile.select(0)
	_message.text = "Loading Ricochet ends the current run. Its recording setting still applies." if _active else ""
	_update_dialog()
	_dialog.show()


func update_view(family: String, boat_id: String, active: bool, enabled: bool) -> void:
	_family = family
	_boat_id = boat_id
	_active = active
	_enabled = enabled
	if meridian:
		_change.disabled = not enabled
		_change.tooltip_text = VEHICLES.get(family, "Choose a vehicle")
		page.update_view(family, active, enabled)
		return
	_select(_current, family)
	_current.disabled = not enabled
	if _dialog.visible:
		_update_dialog()


func confirmed_family() -> String:
	return page._confirmed_family if meridian else str(_current.get_selected_metadata())


func page_open() -> bool:
	return is_instance_valid(page) and page.visible


func _request_change(family: String, berth: String, profile: String, data: Dictionary) -> void:
	if not _enabled or not pending.is_empty():
		page.finish("The simulator is busy.")
		return
	pending = data
	vehicle_requested.emit(family, berth, profile)


func finish(error: String) -> void:
	if meridian:
		pending = {}
		page.finish(error)
		return
	if not _dialog.visible:
		return
	if error.is_empty():
		_dialog.hide()
	else:
		_message.text = error
		_update_dialog()


func _choose_main(index: int) -> void:
	var family: String = _current.get_item_metadata(index)
	_select(_current, _family)
	if not _enabled or family.is_empty():
		return
	if family == "ricochet":
		_open_ricochet()
	else:
		_dialog.hide()
		if family != _family:
			vehicle_requested.emit(family, "", "")


func _load_ricochet() -> void:
	if not _enabled or not _dialog.visible or _profile.selected <= 0:
		return
	vehicle_requested.emit("ricochet", _berth.get_selected_metadata(), _profile.get_selected_metadata())
	if not _enabled:
		_message.text = "Loading vehicle…"
		_update_dialog()


func _update_dialog() -> void:
	_berth.disabled = not _enabled
	_profile.disabled = not _enabled
	_cancel.disabled = not _enabled
	_load.disabled = not _enabled or _profile.selected <= 0


static func _labeled(parent: Control, title: String, control: OptionButton, items: Dictionary, placeholder := "") -> void:
	var label := Label.new()
	label.text = title
	parent.add_child(label)
	if not placeholder.is_empty():
		control.add_item(placeholder)
		control.set_item_metadata(0, "")
		control.set_item_disabled(0, true)
	for key: String in items:
		control.add_item(items[key])
		control.set_item_metadata(control.item_count - 1, key)
	control.focus_mode = Control.FOCUS_NONE
	parent.add_child(control)


static func _select(control: OptionButton, value: String) -> void:
	for index in control.item_count:
		if control.get_item_metadata(index) == value:
			control.select(index)
			return
	control.select(0)
