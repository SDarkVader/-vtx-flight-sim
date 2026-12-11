extends VBoxContainer
## The main vehicles and Ricochet choices from Road's model selector.

signal vehicle_requested(family: String, berth: String, profile: String)

const VEHICLES := {
	"phantom": "Phantom A10-D",
	"r6": "Argon R6",
	"ricochet": "Ricochet RC-01",
	"harpie": "Harpie",
}
const BERTHS := {"ricochet-airport": "Airport Landing", "ricochet-marina": "Lantern Marina"}
const PROFILES := {"rc01-planing-3pt-v1": "RC01-P1-R1 · Planing skis", "rc01-hydrofoil-ski-v1": "RC01-H1-R1 · Hydrofoil skis"}

var _current := OptionButton.new()
var _dialog := ConfirmationDialog.new()
var _choice := OptionButton.new()
var _berth := OptionButton.new()
var _profile := OptionButton.new()
var _ricochet := VBoxContainer.new()
var _message := Label.new()
var _family := "phantom"
var _boat_id := ""
var _active := false
var _enabled := false


func _ready() -> void:
	name = "RoadVehicleSelector"
	_labeled(self, "Vehicle", _current, VEHICLES, "Choose a vehicle")
	_current.name = "MainVehicle"
	_current.fit_to_longest_item = false
	_current.item_selected.connect(_choose_main)
	_current.disabled = true
	_dialog.title = "Choose vehicle"
	_dialog.ok_button_text = "Load vehicle"
	_dialog.get_cancel_button().text = "Close"
	_dialog.dialog_hide_on_ok = false
	add_child(_dialog)
	var content := VBoxContainer.new()
	content.custom_minimum_size.x = 310.0
	_dialog.add_child(content)
	_labeled(content, "Vehicle", _choice, VEHICLES, "Choose a vehicle")
	_choice.name = "VehicleChoice"
	_choice.item_selected.connect(func(_index: int) -> void: _update_dialog())
	content.add_child(_ricochet)
	_labeled(_ricochet, "Ricochet berth", _berth, BERTHS)
	_berth.name = "RicochetBerth"
	_labeled(_ricochet, "Ricochet nine-surface profile", _profile, PROFILES, "Choose a profile")
	_profile.name = "RicochetProfile"
	_profile.item_selected.connect(func(_index: int) -> void: _update_dialog())
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(_message)
	_dialog.confirmed.connect(_load_dialog_choice)


func open(family := "") -> void:
	if not _enabled:
		return
	_select(_choice, _family if family.is_empty() else family)
	_select(_berth, "ricochet-airport" if _boat_id.is_empty() else _boat_id)
	_profile.select(0)
	_message.text = "Changing aircraft saves the current flight in Flight records." if _active else ""
	_update_dialog()
	_dialog.popup_centered()


func update_view(family: String, boat_id: String, active: bool, enabled: bool) -> void:
	_family = family
	_boat_id = boat_id
	_active = active
	_enabled = enabled
	_select(_current, family)
	_current.disabled = not enabled


func finish(error: String) -> void:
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
	if family == "ricochet":
		open(family)
	elif family != _family:
		vehicle_requested.emit(family, "", "")


func _load_dialog_choice() -> void:
	var family: String = _choice.get_selected_metadata()
	if not _enabled:
		return
	if family == "ricochet":
		var profile: String = _profile.get_selected_metadata()
		if profile.is_empty():
			return
		vehicle_requested.emit(family, _berth.get_selected_metadata(), profile)
	elif family == _family:
		_dialog.hide()
		return
	else:
		vehicle_requested.emit(family, "", "")
	if not _enabled:
		_message.text = "Loading vehicle…"
		_dialog.get_ok_button().disabled = true


func _update_dialog() -> void:
	_ricochet.visible = _choice.get_selected_metadata() == "ricochet"
	_dialog.get_ok_button().disabled = not _enabled or _choice.selected == 0 or (_ricochet.visible and _profile.selected == 0)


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
