extends Node3D
## Sunlit airborne dust outside the existing high-detail street layer.
## One instanced draw. The active 3D camera and the scenery clock drive the shader.

const AIR_SHADER := preload("res://world/vaderland_air_particles.gdshader")
const DENSITY := preload("res://world/environment_textures/meridian-city-density.png")
const COUNTS := {"low": 0, "medium": 384, "high": 768, "ultra": 1024}
const PERIOD := 1440.0

var _material := ShaderMaterial.new()
var _field := MultiMeshInstance3D.new()
var _batch := MultiMesh.new()
var _has_ground := false


func _init() -> void:
	name = "Vaderland airborne dust"
	_material.shader = AIR_SHADER
	_material.set_shader_parameter("city_light_density", DENSITY)
	_batch.transform_format = MultiMesh.TRANSFORM_3D
	_batch.use_custom_data = true
	_batch.mesh = QuadMesh.new()
	_batch.instance_count = COUNTS.ultra
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x56545841
	for i in _batch.instance_count:
		var anchor := Vector3(rng.randf(), rng.randf(), rng.randf())
		_batch.set_instance_transform(i, Transform3D(Basis.IDENTITY, anchor))
		_batch.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), rng.randf(), rng.randf()))
	_field.name = "Suspended motes"
	_field.multimesh = _batch
	_field.material_override = _material
	_field.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_field.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(_field)
	set_quality({"quality": "high"})


# Bind the same south-first survey as the terrain once, without retaining the
# original arrays. The shader samples the height at each moving point.
func bind_ground(heights: Array, half: float) -> void:
	var side := heights.size()
	_has_ground = false
	_field.visible = false
	if side < 2 or half <= 0.0 or not is_finite(half):
		return
	var values := PackedFloat32Array()
	for row: Array in heights:
		if row.size() != side:
			return
		values.append_array(PackedFloat32Array(row))
	var image := Image.create_from_data(side, side, false, Image.FORMAT_RF, values.to_byte_array())
	_material.set_shader_parameter("terrain", ImageTexture.create_from_image(image))
	_material.set_shader_parameter("half_extent", half)
	# Vertices are positioned in world space by the shader, including at
	# camera cuts. The source transforms only store a unit tile of seeds.
	_batch.custom_aabb = AABB(Vector3(-half, -half, -half), Vector3.ONE * half * 2.0)
	_has_ground = true
	_field.visible = _batch.visible_instance_count > 0


func set_quality(q: Variant) -> void:
	var preset := str(q.get("quality", "high") if q is Dictionary else q).to_lower()
	var count := int(COUNTS.get(preset, COUNTS.high))
	_batch.visible_instance_count = count
	_material.set_shader_parameter("city_air_active", count >= COUNTS.high)
	_field.visible = _has_ground and count > 0


func is_emitting() -> bool:
	return _field.visible


func set_weather(cover: float) -> void:
	_material.set_shader_parameter("cloud_cover", clampf(cover, 0.0, 1.0))


func set_light(sun: Vector3, night: bool, blue_hour: bool) -> void:
	_material.set_shader_parameter("sun_direction", sun.normalized())
	_material.set_shader_parameter("night_amount", 1.0 if night else (0.65 if blue_hour else 0.0))
	_material.set_shader_parameter("blue_hour", blue_hour)


func set_simulation_time(seconds: float) -> void:
	if is_finite(seconds):
		_material.set_shader_parameter("scenery_time", fposmod(seconds, PERIOD))
