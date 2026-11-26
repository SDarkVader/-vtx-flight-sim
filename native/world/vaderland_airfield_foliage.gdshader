shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#include "res://world/vaderland_haze.gdshaderinc"

uniform sampler2D foliage : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D forecourt_shade : filter_linear, repeat_disable;
uniform float pivot = 0.5282;
uniform float night_amount = 0.65;
varying vec3 world_point;
varying vec2 foot;

void vertex() {
	vec3 center = MODEL_MATRIX[3].xyz;
	float wide = length(MODEL_MATRIX[0].xyz);
	float tall = length(MODEL_MATRIX[1].xyz);
	vec3 base = center - vec3(0.0, tall * 0.5, 0.0);
	vec3 eye = normalize(CAMERA_POSITION_WORLD - base);
	vec3 right = normalize(vec3(eye.z, 0.000001, -eye.x));
	vec3 up = normalize(mix(vec3(0.0, 1.0, 0.0), cross(eye, right), 0.34 * abs(eye.y)));
	world_point = base + right * (UV.x - pivot) * wide + up * (1.0 - UV.y) * tall;
	foot = vec2(center.x, -center.z);
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(world_point, 1.0);
}

void fragment() {
	vec4 leaf = texture(foliage, UV);
	if (leaf.a < 0.45) {
		discard;
	}
	vec2 map_uv = (foot + vec2(480.0, 660.0)) / vec2(960.0, 800.0);
	float edge = min(min(map_uv.x, map_uv.y), min(1.0 - map_uv.x, 1.0 - map_uv.y));
	float contact = mix(1.0, texture(forecourt_shade, vec2(map_uv.x, 1.0 - map_uv.y)).r,
		smoothstep(0.0, 0.025, edge));
	float height = 1.0 - UV.y;
	vec3 color = leaf.rgb * mix(vec3(0.38, 0.48, 0.58), vec3(0.84, 0.79, 0.64),
		height * 0.55 + contact * 0.45) * mix(0.60, 1.0, height);
	float luma = dot(color, vec3(0.22, 0.67, 0.11));
	color = mix(color, vec3(luma * 0.93, luma, luma * 1.08), 0.24);
	ALBEDO = vtx_aerial_haze(color * mix(1.0, 0.38, night_amount), world_point, CAMERA_POSITION_WORLD, night_amount);
}
