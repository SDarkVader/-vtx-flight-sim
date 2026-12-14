extends Node3D
## Visual feedback from one measured Phantom booster station.

const PLUME_SHADER := preload("res://flight/booster_exhaust.gdshader")
const EXIT_X_M := -2.60

var measured_fraction: Variant = null
var _plume := MeshInstance3D.new()
var _core := MeshInstance3D.new()
var _light := OmniLight3D.new()
var _light_enabled := true
var _plume_material := ShaderMaterial.new()
var _core_material := ShaderMaterial.new()
var _liner_material: StandardMaterial3D
var _rest_emission := 0.0
var _rest_color := Color.BLACK
var _rest_enabled := false
var _petals: Array[Dictionary] = []
var _closure := 0.0
var _last_time := -1.0
var deflection_m := Vector2.ZERO


func _ready() -> void:
	# A replacement aircraft can join after the world received the graphics preset.
	add_to_group("vtx_world_graphics_quality")
	for member in get_tree().get_nodes_in_group("vtx_world_graphics_quality"):
		if member.has_method("get_graphics_quality_state"):
			var state: Dictionary = member.call("get_graphics_quality_state")
			set_graphics_quality(state.get("quality", "high"))
			break


func configure(liner: MeshInstance3D, model: Node3D, side: String) -> void:
	for hinge in model.find_children("VTX_VISUAL_BOOSTER_*_PETAL_*_HINGE", "Node3D", true, false):
		var info: Dictionary = hinge.get_meta("extras", {})
		if info.get("booster") != side:
			continue
		var axis: Array = info.axis_parent
		_petals.append({"node": hinge, "rest": hinge.quaternion,
			"axis": Vector3(axis[0], axis[1], axis[2]).normalized(),
			"limits": info.range_deg, "theta": deg_to_rad(info.theta_deg)})
	position = Vector3(EXIT_X_M, liner.position.y, liner.position.z)
	var nozzle_material := liner.get_active_material(0) as StandardMaterial3D
	if nozzle_material != null:
		_liner_material = nozzle_material.duplicate() as StandardMaterial3D
		_rest_emission = _liner_material.emission_energy_multiplier
		_rest_color = _liner_material.emission
		_rest_enabled = _liner_material.emission_enabled
		liner.set_surface_override_material(0, _liner_material)

	# Road's phantom-look.js places both open cones and the light on the vectoring exit.
	_plume.name = "Plume"
	_core.name = "HeatCore"
	_cone(_plume, _plume_material, 0.135, 0.050, 28)
	_cone(_core, _core_material, 0.064, 0.017, 24)
	_core_material.set_shader_parameter("heat_core", true)
	for material in [_core_material, _plume_material]:
		material.set_shader_parameter("phase", 0.0 if side == "left" else 2.37)
	_light.name = "BoosterLight"
	_light.light_color = Color("#4f9bff")
	_light.position.x = -0.45
	_light.omni_range = 4.5
	_light.omni_attenuation = 2.0
	_light.light_energy = 0.0
	_light.hide()
	add_child(_light)


func _cone(node: MeshInstance3D, material: ShaderMaterial, base: float, tip: float, segments: int) -> void:
	var shape := CylinderMesh.new()
	shape.bottom_radius = base
	shape.top_radius = tip
	shape.height = 1.0
	shape.radial_segments = segments
	shape.rings = 24
	shape.cap_top = false
	shape.cap_bottom = false
	node.mesh = shape
	node.extra_cull_margin = 1.6
	material.shader = PLUME_SHADER
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.rotation.z = PI * 0.5
	node.hide()
	add_child(node)


func set_graphics_quality(quality: String) -> void:
	_light_enabled = quality != "low"
	_update_light()


func _update_light() -> void:
	_light.visible = _light_enabled and measured_fraction != null and _plume.visible
	_light.light_energy = 2.5 * pow(float(measured_fraction), 1.2) if _light.visible else 0.0


func clear_measurement() -> void:
	measured_fraction = null
	_plume.hide()
	_core.hide()
	_light.hide()
	_light.light_energy = 0.0
	quaternion = Quaternion.IDENTITY
	_last_time = -1.0
	deflection_m = Vector2.ZERO
	for blade in _petals:
		blade.node.quaternion = blade.rest
	_plume_material.set_shader_parameter("thrust_fraction", 0.0)
	_core_material.set_shader_parameter("thrust_fraction", 0.0)
	if _liner_material != null:
		_liner_material.emission = _rest_color
		_liner_material.emission_energy_multiplier = _rest_emission
		_liner_material.emission_enabled = _rest_enabled


static func _liner_color(fraction: float) -> Color:
	# Three.Color.lerp works in linear RGB. Godot material colors are supplied as sRGB.
	var middle := Color("#ef8051").srgb_to_linear()
	if fraction < 0.5:
		return Color("#651d13").srgb_to_linear().lerp(middle, fraction * 2.0).linear_to_srgb()
	return middle.lerp(Color("#fff0d2").srgb_to_linear(), fraction * 2.0 - 1.0).linear_to_srgb()


func update_exhaust(fraction: float, pitch: float, yaw: float, flow: Vector3,
		seconds: float) -> void:
	# Authored visual-only vectoring cowl, in the CAD hinge frame. Respect
	# each original stop and Road's sixty-degree-per-second closure rate.
	var dt := seconds - _last_time
	var target := 10.0 - 14.0 * fraction
	_closure = target if _last_time < 0.0 or dt < 0.0 or dt > 0.35 else move_toward(_closure, target, 60.0 * dt)
	_last_time = seconds
	for blade in _petals:
		var tilt := pitch * cos(blade.theta) + yaw * sin(blade.theta)
		var deg := clampf(_closure + rad_to_deg(tilt), blade.limits[0], blade.limits[1])
		blade.node.quaternion = Quaternion(blade.axis, deg_to_rad(deg)) * blade.rest
	measured_fraction = fraction
	_plume_material.set_shader_parameter("thrust_fraction", fraction)
	_core_material.set_shader_parameter("thrust_fraction", fraction)
	if _liner_material != null:
		_liner_material.emission_enabled = true
		_liner_material.emission = _liner_color(fraction)
		_liner_material.emission_energy_multiplier = 3.4 * pow(fraction, 1.3)
	_plume.visible = fraction > 0.04
	_core.visible = _plume.visible
	_update_light()
	if not _plume.visible:
		deflection_m = Vector2.ZERO
		return
	_light.light_color = Color("#ff9951").lerp(Color("#fff0d2"), fraction)
	# Oppose the solver's thrust vector in the asset's X-forward, Z-up frame.
	var aft := -Vector3(cos(pitch) * cos(yaw), sin(yaw), sin(pitch) * cos(yaw))
	quaternion = Quaternion(Vector3.LEFT, aft)
	# In the nozzle frame only transverse flow bends the plume. The core
	# stays tangent at the lip. Crossflow entrains the cooler layers first.
	var local_air := quaternion.inverse() * flow
	var shear := Vector2(local_air.y, local_air.z)
	var stretch := clampf(-local_air.x / 130.0, -0.40, 1.0)
	var length := (0.3 + 2.6 * pow(fraction, 0.9)) * (1.0 + 0.18 * stretch)
	deflection_m = shear.limit_length(52.0) * (length / (76.0 + 114.0 * fraction))
	var width := 0.75 + 0.35 * fraction
	_plume.position.x = -length * 0.5
	_plume.scale = Vector3(width, length, width)
	var core_width := 0.8 + 0.45 * fraction
	_core.position.x = -length * 0.55 * 0.5
	_core.scale = Vector3(core_width, length * 0.55, core_width)
	_plume_material.set_shader_parameter("sweep", deflection_m / width)
	_core_material.set_shader_parameter("sweep", deflection_m * (0.55 * 0.55) / core_width)
	for material in [_core_material, _plume_material]:
		material.set_shader_parameter("clock_s", fposmod(seconds, 1024.0))
		material.set_shader_parameter("crossflow", minf(1.0, shear.length() / 40.0))
