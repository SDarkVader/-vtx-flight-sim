extends RefCounted
## Presentation only. Keep a short history of measured poses and sample it
## on a continuous display clock. Never project beyond the newest solver pose.
const BUFFER_S := 0.135
const MAX_GAP_S := 0.35
var _times: Array[float] = []
var _frames: Array[Transform3D] = []
var _mounts: Array[Transform3D] = []
var _channels: Array[PackedFloat32Array] = []
var _interpolated := PackedFloat32Array()
var _weight := 0.0
var displayed_mount := Transform3D.IDENTITY
var _run: Variant
var _stamp := 0.0
var _cursor := 0.0
var _pace := 1.0
var _silence := 0.0


func reset() -> void:
	_frames.clear()
	_mounts.clear()
	_channels.clear()
	_weight = 0.0
	_times.clear()
	_cursor = -BUFFER_S
	_pace = 1.0
	_silence = 0.0


func display_time(stamp: float, view: Dictionary) -> float:
	if _times.is_empty():
		return stamp
	var delay := clampf(_times.back() - _cursor, 0.0, _times.back() - _times.front())
	return stamp - delay * float(view.get("time_scale", 1.0))


# Interpolate the measured seat or visor relative to its parent, using
# exactly the same timestamps as the vehicle. A fixed eye needs only the root.
func present(actor: Node3D, view: Dictionary, delta: float, tour := false) -> void:
	var mount: Node3D = actor.cockpit_mount() if actor.has_method("cockpit_mount") else null
	var local := mount.transform if mount else Transform3D.IDENTITY
	var values: PackedFloat32Array = actor.motion_channels(view) if actor.has_method("motion_channels") else PackedFloat32Array()
	actor.global_transform = sample(actor.global_transform, view, delta, tour, local, values)
	if not values.is_empty():
		# The articulated head carries its own eye. Apply it once alongside
		# the other joints, including on pause or an immediate correction.
		actor.apply_motion_channels(_channel_sample(values))
	elif mount:
		mount.transform = displayed_mount


func _channel_sample(raw: PackedFloat32Array) -> PackedFloat32Array:
	if _channels.is_empty():
		return raw
	if _weight <= 0.0 or _channels.size() < 2:
		return _channels[0]
	var a := _channels[0]
	var b := _channels[1]
	if _interpolated.size() != a.size():
		_interpolated.resize(a.size())
	# Harpie uses bounded servo angles. Compose multi-axis joints in
	# physical joint order after interpolation, just as for a raw pose.
	for i in a.size():
		_interpolated[i] = lerpf(a[i], b[i], _weight)
	# The extended Harpie packet carries two independent measured engine
	# fractions after the 19 angles, then ENU airflow and solver time.
	if a.size() == 25:
		for i in range(19, 21):
			if a[i] < 0.0 or b[i] < 0.0:
				_interpolated[i] = -1.0
	return _interpolated


func _append(pose: Transform3D, mount: Transform3D, values: PackedFloat32Array, stamp: float) -> void:
	_frames.append(pose)
	_mounts.append(mount)
	if not values.is_empty():
		# Actors may reuse the same input buffer on the next packet.
		_channels.append(values.duplicate())
	_times.append(stamp)


func sample(pose: Transform3D, view: Dictionary, delta: float, tour := false,
		mount := Transform3D.IDENTITY, values := PackedFloat32Array()) -> Transform3D:
	displayed_mount = mount
	_weight = 0.0
	var packet: Variant = view.get("rendering_truth")
	var stamp: Variant = packet.get("t_s") if packet is Dictionary else null
	var scale_value: Variant = view.get("time_scale", 1.0)
	if (not tour and not view.get("active", false)) or view.get("paused", false) \
			or not (stamp is float or stamp is int) or not is_finite(stamp) \
			or not (scale_value is float or scale_value is int) or not is_finite(scale_value) or scale_value <= 0:
		reset()
		return pose
	var run: Variant = view.get("run_id")
	var dt := maxf(0.0, delta)
	var step := (float(stamp) - _stamp) / maxf(0.01, float(scale_value))
	_silence += dt
	var stride: int = 0 if _channels.is_empty() else _channels.back().size()
	if _frames.is_empty() or run != _run or step < 0.0 or step > MAX_GAP_S \
			or values.size() != stride \
			or (step == 0.0 and stride > 0 and values != _channels.back()) \
			or (step == 0.0 and not pose.is_equal_approx(_frames.back())) \
			or (step > 0.0 and (_silence > MAX_GAP_S or pose.origin.distance_to(_frames.back().origin) > 80.0)):
		reset()
		_run = run
		_stamp = stamp
		_append(pose, mount, values, 0.0)
		return pose
	_cursor += dt * _pace
	if step > 0.0:
		_stamp = stamp
		_silence = 0.0
		var newest := float(_times.back()) + step
		_append(pose, mount, values, newest)
		# Correct sustained clock drift gently. A late packet does not
		# restart a full interpolation or retime the last frame.
		var error := newest - _cursor - BUFFER_S
		_pace = lerpf(_pace, 1.0 + clampf(error * 1.6, -0.12, 0.12), 0.20)
		if _frames.size() > 64:
			_cursor = maxf(_cursor, newest - BUFFER_S)
	_cursor = minf(_cursor, _times.back())
	while _times.size() >= 2 and _times[1] <= _cursor:
		_times.pop_front()
		_frames.pop_front()
		_mounts.pop_front()
		if not _channels.is_empty():
			_channels.pop_front()
	if _frames.size() == 1 or _cursor <= _times[0]:
		displayed_mount = _mounts[0]
		return _frames[0]
	_weight = (_cursor - _times[0]) / (_times[1] - _times[0])
	displayed_mount = _mounts[0].interpolate_with(_mounts[1], _weight)
	return _frames[0].interpolate_with(_frames[1], _weight)
