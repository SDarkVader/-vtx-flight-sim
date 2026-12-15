extends RefCounted
## Configuration requests are derived from the held pilot command. Travel is measured separately.

const ROAD_POD_MAX_DEG := 10.0
const ROAD_LEG_MAX_M := 0.02


static func queue_phantom_controls(queue: Dictionary, patch: Dictionary) -> void:
	# A direct lift setting, assisted lever and rate request have different
	# meanings. Keep only the latest lift input in each transport slot.
	# On mode change the FCC must rebase from its measured output.
	if patch.has("airbrake") or patch.has("stability_mode"):
		queue.erase("collective")
		queue.erase("vertical_speed_m_s")
	elif patch.has("collective"):
		queue.erase("vertical_speed_m_s")
	elif patch.has("vertical_speed_m_s"):
		queue.erase("collective")
	queue.merge(patch, true)


static func manual_flight(view: Dictionary) -> bool:
	return view.get("active", false) and not view.get("paused", false) \
		and view.get("mode") == "live" and view.get("authority") == "manual" \
		and view.get("run_id") is String and not view["run_id"].is_empty()


static func wheel_drive_allowed(view: Dictionary) -> bool:
	if not _runway_configured(view):
		return false
	var contacts: Dictionary = view.get("observation", {}).get("tyre_contact", {})
	for corner: String in ["FL", "FR", "RL", "RR"]:
		if contacts.get(corner, false) == true:
			return true
	return false


static func runway_pitch_allowed(view: Dictionary) -> bool:
	if not _runway_configured(view):
		return false
	var wings: Dictionary = view.get("observation", {}).get("wing_state", {})
	return wings.get("left") == "locked" and wings.get("right") == "locked"


static func _runway_configured(view: Dictionary) -> bool:
	if not manual_flight(view):
		return false
	var observation: Dictionary = view.get("observation", {})
	var truth: Dictionary = view.get("rendering_truth", {})
	var ecu: Dictionary = truth.get("phantom", {}).get("transition_ecu", {})
	return _all_near_zero(observation.get("pod_tilt_deg"), ROAD_POD_MAX_DEG) \
		and _all_near_zero(observation.get("leg_extension_m"), ROAD_LEG_MAX_M) \
		and _all_near_zero(truth.get("command", {}).get("brake"), 0.001) \
		and ecu.get("airbrake") == "off"


static func _all_near_zero(values: Variant, tolerance: float) -> bool:
	if not values is Array or values.size() != 4:
		return false
	for value: Variant in values:
		if (not value is int and not value is float) or not (absf(float(value)) <= tolerance):
			return false
	return true


static func configuration_patch(action: String, view: Dictionary) -> Dictionary:
	if not manual_flight(view):
		return {}
	var truth: Dictionary = view.get("rendering_truth", {})
	var command: Dictionary = truth.get("command", {})
	match action:
		"legs":
			var legs: Array = command.get("leg_extension_m", [])
			if legs.size() == 4:
				# A mixed or partial setting goes to full extension on the first press.
				var length := 0.0 if float(legs.min()) >= 0.519 else 0.52
				return {"leg_extension_m": [length, length, length, length]}
		"deploy_wings":
			return {"wing": "deploy", "canard_fold": "deployed"}
		"stow_wings":
			return {"wing": "stow", "canard_fold": "folded"}
		"pods_vertical", "pods_forward":
			var angle := 90.0 if action == "pods_vertical" else 0.0
			return {"pod_tilt_deg": [angle, angle, angle, angle]}
		"brakes":
			var brakes: Array = command.get("brake", [])
			if brakes.size() == 4:
				var amount := 0.0 if float(brakes.min()) >= 0.99 else 1.0
				return {"brake": [amount, amount, amount, amount]}
		"airbrake":
			var ecu: Dictionary = truth.get("phantom", {}).get("transition_ecu", {})
			if ecu.get("fitted", false):
				return {"airbrake": "off" if ecu.get("airbrake") == "on" else "on"}
		"manual_collective":
			return {"airbrake": "off", "stability_mode": "attitude"}
	return {}
