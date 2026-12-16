shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, fog_disabled;

#include "res://world/vaderland_city_density.gdshaderinc"

uniform float night_amount = 0.65;
uniform bool blue_hour = true;

varying vec3 ground_position;
varying float pool_level;

void vertex() {
	ground_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 site = MODEL_MATRIX[3].xyz;
	float density = vtx_city_light_at(vec2(site.x, -site.z)).a;
	pool_level = vtx_street_light_level(density) * smoothstep(0.16, 0.78, density);
	if (COLOR.a < .5) { pool_level = max(1.32, pool_level * 1.3); }
}

void fragment() {
	vec2 offset = UV * 2.0 - 1.0;
	float radius = dot(offset, offset);
	float falloff = exp(-3.9 * radius) * (1.0 - smoothstep(0.55, 1.0, radius));
	vec3 to_viewer = CAMERA_POSITION_WORLD - ground_position;
	float facing = smoothstep(0.05, 0.45, normalize(to_viewer).y);
	float air = exp(-length(to_viewer) * 0.0028);
	ALBEDO = COLOR.rgb;
	ALPHA = falloff * 0.089 * mix(0.32, 1.0, facing) * air * pool_level * (blue_hour ? 0.85 : night_amount);
}
