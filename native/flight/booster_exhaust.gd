extends Node3D
## Visual feedback from one measured Phantom booster station.

const PLUME_SHADER := preload("res://flight/booster_exhaust.gdshader")
const EXIT_X_M := -2.60

var _plume := MeshInstance3D.new()
var _plume_material := ShaderMaterial.new()
var _liner_material: StandardMaterial3D
var _rest_emission := 0.0


func configure(liner: MeshInstance3D) -> void:
	position = Vector3(EXIT_X_M, liner.position.y, liner.position.z)
	var nozzle_material := liner.get_active_material(0) as StandardMaterial3D
	if nozzle_material != null:
		_liner_material = nozzle_material.duplicate() as StandardMaterial3D
		_rest_emission = _liner_material.emission_energy_multiplier
		liner.set_surface_override_material(0, _liner_material)

	var shape := CylinderMesh.new()
	shape.bottom_radius = 0.135
	shape.top_radius = 0.028
	shape.height = 1.0
	shape.radial_segments = 16
	shape.rings = 1
	shape.cap_top = false
	shape.cap_bottom = false
	_plume.name = "Plume"
	_plume.mesh = shape
	_plume.material_override = _plume_material
	_plume_material.shader = PLUME_SHADER
	_plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_plume.rotation.z = PI * 0.5
	_plume.hide()
	add_child(_plume)


func update_exhaust(fraction: float, pitch: float, yaw: float) -> void:
	if _liner_material != null:
		_liner_material.emission_energy_multiplier = _rest_emission + 3.4 * pow(fraction, 1.3)
	_plume.visible = fraction > 0.04
	if not _plume.visible:
		return
	# Oppose the solver's thrust vector in the asset's X-forward, Z-up frame.
	var aft := -Vector3(cos(pitch) * cos(yaw), sin(yaw), sin(pitch) * cos(yaw))
	quaternion = Quaternion(Vector3.LEFT, aft)
	var length := 0.3 + 2.6 * pow(fraction, 0.9)
	var width := 0.75 + 0.35 * fraction
	_plume.position.x = -length * 0.5
	_plume.scale = Vector3(width, length, width)
	_plume_material.set_shader_parameter("thrust_fraction", fraction)
