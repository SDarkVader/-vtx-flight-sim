extends SceneTree

const Permissions = preload("res://ui/gameplay_permissions.gd")
const CYCLES := 30

class Fixture extends Node:
	var cockpit_workspace: Dictionary

	func _init() -> void:
		var heading_controls := HBoxContainer.new()
		add_child(heading_controls)
		cockpit_workspace = {"mission_panel": {"heading_controls": heading_controls}}

func _initialize() -> void:
	_run.call_deferred()

func _cycle() -> bool:
	var unmounted := Permissions.new()
	var mounted := Permissions.new()
	for permissions in [unmounted, mounted]:
		for field in ["inspector", "mode", "configure", "confirm", "last_stop"]:
			if permissions.get(field) != null:
				push_error("Non-null before setup: " + field)
				return false
	var fixture := Fixture.new()
	root.add_child(fixture)
	var button: Button = mounted.setup(fixture)
	if not is_instance_valid(button) or button.get_parent() != null:
		fixture.free()
		return false
	fixture.add_child(button)
	var count := fixture.find_children("*", "", true, false).size()
	var again: Button = mounted.setup(fixture)
	var valid := is_instance_valid(again) and again == button
	valid = valid and fixture.find_children("*", "", true, false).size() == count
	if is_instance_valid(again) and again.get_parent() == null:
		again.free()
	fixture.free()
	return valid

func _run() -> void:
	if not OS.is_debug_build() or not _cycle():
		push_error("FAIL: debug build required or warmup failed")
		quit(1)
		return
	await process_frame
	await process_frame
	var before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	for i in CYCLES:
		if not _cycle():
			push_error("FAIL: permission lifecycle cycle %d" % (i + 1))
			quit(1)
			return
	await process_frame
	await process_frame
	var after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var passed := before == after
	print("%s: cycles=%d orphans_before=%d orphans_after=%d" % [
		"PASS" if passed else "FAIL", CYCLES, before, after])
	quit(0 if passed else 1)
