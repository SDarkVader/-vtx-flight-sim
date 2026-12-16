extends Node3D
## Reuse the surveyed fixtures. Forward+ evaluates the pavement BRDF at each pixel.
## The distant batched lenses and pools remain visible beyond the local light fade.

var _lamps: Array[SpotLight3D] = []
var _flux := PackedFloat32Array()
var _night := 0.0
var _quality := "high"


func build(fixtures: Dictionary, night: float) -> void:
	name = "Meridian street irradiance"
	_night = night
	add_to_group("vtx_world_graphics_quality")
	for fixture: Dictionary in fixtures.values():
		var lamp := SpotLight3D.new()
		lamp.position = fixture.base + Vector3.UP * 5.25 + fixture.inward * 0.34
		lamp.light_color = preload("res://world/vtx_environment_finish.gd").WORK.linear_to_srgb()
		lamp.basis = Basis.looking_at((fixture.inward * .49 + Vector3.DOWN).normalized())
		lamp.spot_angle = 53.0
		lamp.spot_range = 16.0
		lamp.spot_attenuation = 2.0
		var energy := 24.
		if fixture.has("belt_head"):
			lamp.position = fixture.belt_head + Vector3.DOWN*.12
			lamp.basis = Basis.looking_at((fixture.inward*.28 + Vector3.DOWN).normalized())
			lamp.spot_angle = 57.
			lamp.spot_range = 25.
			lamp.light_color = Color(.77,.89,1.) if fixture.cool else Color(1.,.84,.66)
			energy = 164.
		elif fixture.has("upper"):
			energy = 71.
			lamp.position = fixture.upper + Vector3.DOWN*.12
			lamp.basis = Basis.looking_at((fixture.inward*1.12 + Vector3.DOWN).normalized())
			lamp.spot_angle = 51.
			lamp.spot_range = 43.
			lamp.light_color = Color(.62,.84,1.).linear_to_srgb()
		elif float(fixture.width) < 40.:
			# Shorter side streets have a single kerb lantern. Throw across the
			# near lane while keeping the broad edge below the horizon.
			var reach := clampf(fixture.width * .32, 2., 4.1)
			lamp.basis = Basis.looking_at((fixture.inward * reach + Vector3.DOWN * 5.25).normalized())
			lamp.spot_angle = 51.
			lamp.spot_range = 22.
			lamp.light_color = Color(.79,.91,1.) if fixture.cool else Color(1.,.81,.61)
			energy = 82.
		_flux.append(energy)
		lamp.spot_angle_attenuation = 0.69
		lamp.light_volumetric_fog_energy = 1.5
		lamp.distance_fade_shadow = 38.0
		lamp.shadow_bias = 0.045
		lamp.light_specular = 0.45
		lamp.distance_fade_enabled = true
		lamp.distance_fade_length = 45.0
		lamp.shadow_enabled = false
		add_child(lamp)
		_lamps.append(lamp)
	set_graphics_quality(_quality)


func set_night(amount: float) -> void:
	_night = amount
	set_graphics_quality(_quality)


func set_graphics_quality(quality: String) -> void:
	_quality = quality
	visible = quality in ["high", "ultra"] and _night > 0.0
	for i in _lamps.size():
		var lamp := _lamps[i]
		lamp.light_energy = _night * _flux[i]
		lamp.shadow_enabled = quality == "ultra"
		lamp.distance_fade_begin = 165.0 if quality == "ultra" else 92.0
