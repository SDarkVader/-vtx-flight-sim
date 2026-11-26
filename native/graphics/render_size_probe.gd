extends CompositorEffect
## Reads the engine's actual 3D allocation without touching render buffers.

var _mutex := Mutex.new()
var _internal_size := Vector2i.ZERO
var _output_size := Vector2i.ZERO


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	enabled = false


func _render_callback(_callback_type: int, render_data: RenderData) -> void:
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null:
		return
	var internal_size := buffers.get_internal_size()
	var output_size := buffers.get_target_size()
	_mutex.lock()
	_internal_size = internal_size
	_output_size = output_size
	_mutex.unlock()


func snapshot() -> Dictionary:
	_mutex.lock()
	var sizes := {"internal": _internal_size, "output": _output_size}
	_mutex.unlock()
	return sizes


func invalidate() -> void:
	_mutex.lock()
	_internal_size = Vector2i.ZERO
	_output_size = Vector2i.ZERO
	_mutex.unlock()
