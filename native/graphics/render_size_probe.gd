extends CompositorEffect
## Reads the engine's actual 3D allocation without touching render buffers.

var _mutex := Mutex.new()
var _internal_size := Vector2i.ZERO
var _output_size := Vector2i.ZERO
var _scaling_mode := -1


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	enabled = false


static func attach(camera: Camera3D, probe: CompositorEffect) -> void:
	var compositor := camera.compositor.duplicate() as Compositor if camera.compositor != null else Compositor.new()
	var effects := compositor.compositor_effects
	effects.append(probe)
	compositor.compositor_effects = effects
	camera.compositor = compositor


func _render_callback(_callback_type: int, render_data: RenderData) -> void:
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null:
		return
	var internal_size := buffers.get_internal_size()
	var output_size := buffers.get_target_size()
	var scaling_mode := buffers.get_scaling_3d_mode()
	_mutex.lock()
	_internal_size = internal_size
	_output_size = output_size
	_scaling_mode = scaling_mode
	_mutex.unlock()


func snapshot() -> Dictionary:
	_mutex.lock()
	var sizes := {"internal": _internal_size, "output": _output_size, "scaling_mode": _scaling_mode}
	_mutex.unlock()
	return sizes


func invalidate() -> void:
	_mutex.lock()
	_internal_size = Vector2i.ZERO
	_output_size = Vector2i.ZERO
	_scaling_mode = -1
	_mutex.unlock()
