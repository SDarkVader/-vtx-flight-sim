extends Node3D
## Mounted on the two-axis Blendstra nozzle. Distances here are visual only.

const PLUME := preload("res://flight/booster_exhaust.gdshader")
const LIP_M := 0.105
var _layers: Array[MeshInstance3D] = []


func setup(phase: float) -> void:
	name = "MeasuredExhaust"
	position = Vector3.DOWN * LIP_M
	hide()
	for core in [false, true]:
		var tube := CylinderMesh.new()
		tube.height = 1.0
		tube.bottom_radius = 0.026 if core else 0.046
		tube.top_radius = 0.007 if core else 0.014
		tube.cap_top = false
		tube.cap_bottom = false
		tube.rings = 20
		tube.radial_segments = 24
		var material := ShaderMaterial.new()
		material.shader = PLUME
		material.set_shader_parameter("heat_core", core)
		material.set_shader_parameter("phase", phase)
		var layer := MeshInstance3D.new()
		layer.mesh = tube
		layer.material_override = material
		layer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		layer.extra_cull_margin = 0.4
		layer.rotation.x = PI
		add_child(layer)
		_layers.append(layer)


func present(power: float, world_flow: Vector3, stamp: float) -> void:
	visible = power > 0.04
	if not visible:
		return
	var flow := global_basis.inverse() * world_flow if is_inside_tree() else Vector3.ZERO
	var lateral := Vector2(flow.x, -flow.z)
	var crossflow := clampf(lateral.length() / 50.0, 0.0, 1.0)
	for i in _layers.size():
		var layer := _layers[i]
		var length_m := (0.13 + 0.78 * power) * (0.47 if i else 1.0)
		layer.scale.y = length_m
		layer.position.y = -length_m / 2.0
		var material := layer.material_override as ShaderMaterial
		material.set_shader_parameter("clock_s", stamp)
		material.set_shader_parameter("thrust_fraction", power)
		material.set_shader_parameter("crossflow", crossflow)
		material.set_shader_parameter("sweep", lateral.limit_length(65.0) * length_m / (90.0 + 130.0 * power))
