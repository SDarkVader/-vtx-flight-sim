shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

uniform float night_amount : hint_range(0.0, 1.0) = 0.65;
varying vec3 world_ray;

#include "res://world/vaderland_city_density.gdshaderinc"

void vertex() {
	vec3 ray = (INV_PROJECTION_MATRIX * vec4(VERTEX.xy, 0.5, 1.0)).xyz;
	world_ray = (INV_VIEW_MATRIX * vec4(ray, 0.0)).xyz;
	// Reverse-Z. The layer draws just in front of the sky, behind all scene geometry.
	POSITION = vec4(VERTEX.xy, 0.0000001, 1.0);
}

void fragment() {
	vec3 ray = normalize(world_ray);
	vec3 spread = vec3(1450.0, 260.0, 1350.0);
	vec3 origin = (CAMERA_POSITION_WORLD - vec3(440.0, 70.0, -2760.0)) / spread;
	vec3 direction = ray / spread;
	float distance_to_glow = max(0.0, -dot(origin, direction) / dot(direction, direction));
	vec3 closest = origin + direction * distance_to_glow;
	float horizon = smoothstep(-0.18, 0.04, ray.y) * exp(-max(0.0, ray.y - 0.02) * 3.8);
	float glow = exp(-dot(closest, closest)) * smoothstep(0.0, 160.0, distance_to_glow) * horizon;
	vec3 source = CAMERA_POSITION_WORLD + ray * distance_to_glow;
	vec4 district = vtx_city_light_at(vec2(source.x, -source.z));
	// Keep the original sky-only lobe. Districts contribute gently within that envelope.
	ALBEDO = vec3(0.075, 0.041, 0.019) + district.rgb * vec3(0.033, 0.042, 0.048);
	ALPHA = glow * night_amount * mix(0.55, 1.0, district.a);
}
