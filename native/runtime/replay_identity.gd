extends RefCounted
## Recorded world identity and frame provenance follow public/world-sync.js and replay-presentation.js.

const Phantom = preload("res://flight/phantom_view.gd")
const RoadAirVehicle = preload("res://flight/road_air_vehicle.gd")
const R6_ASSET := "/assets/" + RoadAirVehicle.R6_RECORDED_DISPLAY
const R6_LEDGER_SHA := "787b032b82c724984a88df596e81708687a5ae5f4d23396113e88fc1a162ab3e"


static func world_matches(world: Dictionary, context: Dictionary) -> bool:
	var expected: Variant = context.get("environment")
	return expected is Dictionary and expected.get("key") is String 		and world.get("environment") == expected.get("key") 		and world.get("id") == expected.get("id") 		and world.get("version") == expected.get("version") 		and expected.get("seed") != null and world.get("seed") == expected.get("seed") 		and _sha(expected.get("displayed_world_sha256")) 		and world.get("displayed_world_sha256") == expected.get("displayed_world_sha256")


static func phantom_matches(frame: Dictionary, context: Dictionary) -> bool:
	var expected: Variant = context.get("visual")
	var provenance: Variant = frame.get("provenance")
	if not expected is Dictionary or not provenance is Dictionary 			or expected.get("status") != "server-asset-matches-record" 			or expected.get("variant") != Phantom.VARIANT 			or expected.get("config_sha256") != Phantom.CONFIG_SHA256 			or expected.get("render_asset") != Phantom.VISUAL_URI 			or expected.get("render_asset_sha256") != Phantom.asset_sha256 			or not _sha(expected.get("model_xml_sha256")):
		return false
	if frame.get("variant") != expected.variant or frame.get("config_sha256") != expected.config_sha256 			or provenance.get("airframe_variant") != expected.variant 			or provenance.get("model_xml_sha256") != expected.model_xml_sha256 			or provenance.get("config_sha256") != expected.config_sha256 			or provenance.get("render_asset") != expected.render_asset:
		return false
	return _valid_phantom(frame)


static func _valid_phantom(frame: Dictionary) -> bool:
	var poses: Variant = frame.get("body_poses")
	var phantom: Variant = frame.get("phantom")
	var mass: Variant = frame.get("mass", {})
	if not poses is Dictionary or not phantom is Dictionary or not phantom.get("joints") is Dictionary 			or not mass is Dictionary or not _vector(mass.get("cg_world_m", []), 3, true):
		return false
	if not poses.has("airframe") or not frame.get("boosters", []) is Array:
		return false
	for key: String in ["airframe", "cabin", "pod_FL", "pod_FR", "pod_RL", "pod_RR",
			"pod_FL_wheel", "pod_FR_wheel", "pod_RL_wheel", "pod_RR_wheel"]:
		if not poses.has(key):
			continue
		var pose: Variant = poses[key]
		if not pose is Dictionary or not _vector(pose.get("position"), 3) 				or not _vector(pose.get("quaternion_wxyz"), 4):
			return false
		var q: Array = pose.quaternion_wxyz
		if Quaternion(float(q[1]), float(q[2]), float(q[3]), float(q[0])).length_squared() <= 0.000001:
			return false
	for value: Variant in phantom.joints.values():
		if not _finite(value):
			return false
	return true


static func r6_matches(frame: Dictionary, context: Dictionary) -> bool:
	var expected: Variant = context.get("visual")
	var provenance: Variant = frame.get("provenance")
	return expected is Dictionary and provenance is Dictionary \
		and expected.get("status") == "server-asset-matches-record" \
		and expected.get("variant") in ["r6", "r6-argon-20261103"] \
		and expected.get("render_asset") == R6_ASSET and expected.get("render_asset_sha256") == RoadAirVehicle.R6_RECORDED_SHA \
		and _sha(expected.get("model_xml_sha256")) and provenance.get("model_xml_sha256") == expected.model_xml_sha256 \
		and provenance.get("airframe_variant") == expected.variant \
		and provenance.get("render_asset") == R6_ASSET and provenance.get("ledger_sha256") == R6_LEDGER_SHA \
		and provenance.get("config_sha256") == expected.get("config_sha256") \
		and frame.get("variant", expected.variant) == expected.variant \
		and _vector(frame.get("pitch_deg"), 4)


static func airframe_track_point(frame: Dictionary) -> Vector3:
	var bodies: Variant = frame.get("body_poses")
	var pose: Variant = bodies.get("airframe") if bodies is Dictionary else null
	var position: Variant = pose.get("position") if pose is Dictionary else frame.get("position_enu_m")
	if not _vector(position, 3):
		return Vector3.INF
	return Vector3(float(position[0]), float(position[2]), -float(position[1]))


static func telemetry_frame(frame: Dictionary) -> Dictionary:
	var available: Variant = frame.get("observation")
	var observation := {}
	if available is Dictionary:
		for key: String in ["velocity_world_m_s", "gnss_velocity_mps", "gnss_xy_m", "attitude_xyz_deg"]:
			var channels: Variant = available.get(key)
			if channels is Array and not channels.is_empty() and channels.all(_finite):
				observation[key] = channels
		for key: String in ["heading_deg", "baro_m", "radar_clearance_m", "radar_altimeter_m",
				"radar_altimeter_ground_reference_m", "generator_kw", "engine_shaft_kw", "airspeed_m_s"]:
			if _finite(available.get(key)):
				observation[key] = available[key]
		var attitude: Variant = available.get("attitude_deg")
		if attitude is Dictionary and _finite(attitude.get("pitch")) and _finite(attitude.get("roll")):
			observation.attitude_deg = attitude
	var fuel: Variant = frame.get("fuel_kg")
	if fuel is Array and not fuel.is_empty() and fuel.all(_finite):
		observation.fuel_kg = fuel
	return {"observation": observation}


static func fuel_text(frame: Dictionary) -> String:
	var fuel: Variant = frame.get("fuel_kg")
	if not fuel is Array or fuel.is_empty():
		return "—"
	var total := 0.0
	for tank: Variant in fuel:
		if not _finite(tank):
			return "—"
		total += float(tank)
	return "%.1f kg" % total


static func _sha(value: Variant) -> bool:
	return value is String and value.length() == 64 and value.is_valid_hex_number()


static func _vector(value: Variant, count: int, allow_empty := false) -> bool:
	if not value is Array:
		return false
	if allow_empty and value.is_empty():
		return true
	if value.size() != count:
		return false
	for element: Variant in value:
		if not _finite(element):
			return false
	return true


static func _finite(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))
