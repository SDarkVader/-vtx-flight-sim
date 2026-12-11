extends RefCounted
## Free roaming from the Road viewport. Motion only changes the view.

const MOVE_KEYS := [KEY_W, KEY_S, KEY_A, KEY_D, KEY_Q, KEY_E, KEY_SPACE, KEY_PAGEUP, KEY_PAGEDOWN,
	KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_SHIFT, KEY_Z]
const ROTATE_SPEED := 0.0035
const PITCH_LIMIT := PI * 0.48

var _yaw := 0.0
var _pitch := 0.0
var _keys := {}


func enter(camera: Camera3D) -> void:
	var forward := -camera.global_basis.z
	_yaw = atan2(-forward.x, -forward.z)
	_pitch = clampf(asin(forward.y), -PITCH_LIMIT, PITCH_LIMIT)
	_align_camera(camera)
	clear_keys()


func clear_keys() -> void:
	_keys.clear()


func record_key(event: InputEventKey) -> bool:
	if event.physical_keycode not in MOVE_KEYS:
		return false
	if event.pressed:
		_keys[event.physical_keycode] = true
	else:
		_keys.erase(event.physical_keycode)
	return true


func move(camera: Camera3D, terrain_at: Callable, delta: float) -> void:
	var forward := _key_weight([KEY_W, KEY_UP]) - _key_weight([KEY_S, KEY_DOWN])
	var side := _key_weight([KEY_D, KEY_RIGHT]) - _key_weight([KEY_A, KEY_LEFT])
	var elevation := _key_weight([KEY_E, KEY_SPACE, KEY_PAGEUP]) - _key_weight([KEY_Q, KEY_PAGEDOWN])
	var height := _height_above(camera, terrain_at)
	var metres := clampf(height * 1.1, 18.0, 4000.0) * _modifier() * minf(delta, 0.1)
	var basis := camera.global_basis
	var path := -basis.z * forward + basis.x * side + Vector3.UP * elevation
	camera.global_position += path * metres
	_apply_floor(camera, terrain_at)


func pointer(camera: Camera3D, terrain_at: Callable, event: InputEvent, live_bounds: Rect2) -> bool:
	if not event is InputEventMouse or not live_bounds.has_point(event.position):
		return false
	if event is InputEventMouseMotion and event.button_mask == MOUSE_BUTTON_MASK_LEFT:
		if event.shift_pressed:
			var height := _height_above(camera, terrain_at)
			var along := -camera.global_basis.z.slide(Vector3.UP).normalized()
			var lateral := camera.global_basis.x
			camera.global_position += (along * event.screen_relative.y - lateral * event.screen_relative.x) * (0.0016 * height + 0.03)
			_apply_floor(camera, terrain_at)
		else:
			_yaw = wrapf(_yaw - event.screen_relative.x * ROTATE_SPEED, -PI, PI)
			_pitch = clampf(_pitch - event.screen_relative.y * ROTATE_SPEED, -PITCH_LIMIT, PITCH_LIMIT)
			_align_camera(camera)
		return true
	if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		var notches := clampf(event.factor if event.factor > 0.0 else 1.0, 0.0, 5.0)
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			notches = -notches
		var metres := notches * maxf(3.0, _height_above(camera, terrain_at) * 0.2) * _modifier()
		camera.global_position -= camera.global_basis.z * metres
		_apply_floor(camera, terrain_at)
		return true
	return false


func _align_camera(camera: Camera3D) -> void:
	camera.global_rotation = Vector3(_pitch, _yaw, 0.0)


func _key_weight(members: Array) -> float:
	return 1.0 if members.any(func(key: Key) -> bool: return _keys.has(key)) else 0.0


func _modifier() -> float:
	return (4.0 if _keys.has(KEY_SHIFT) else 1.0) / (4.0 if _keys.has(KEY_Z) else 1.0)


static func _height_above(camera: Camera3D, terrain_at: Callable) -> float:
	return maxf(1.0, camera.global_position.y - float(terrain_at.call(camera.global_position)))


static func _apply_floor(camera: Camera3D, terrain_at: Callable) -> void:
	var position := camera.global_position
	position.y = maxf(position.y, maxf(0.8, float(terrain_at.call(position)) + 1.5))
	camera.global_position = position
