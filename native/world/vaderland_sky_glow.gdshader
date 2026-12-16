shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

uniform bool meridian_detail = false;
uniform float haze = 1.0;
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
	// Haze remains visible from inside the city. Sample a second parcel in
	// front of the camera, so looking down different streets picks up their light.
	vec3 source = CAMERA_POSITION_WORLD + ray * distance_to_glow;
	vec4 district = vtx_city_light_at(vec2(source.x, -source.z));
	vec3 near_site = CAMERA_POSITION_WORLD + ray * 520.0;
	vec4 local_light = vtx_city_light_at(vec2(near_site.x, -near_site.z));
	float far_air = exp(-dot(closest, closest)) * smoothstep(0.0, 360.0, distance_to_glow);
	float low_air = exp(-abs(near_site.y - 70.0) * 0.0046) * local_light.a;
	vec3 sodium = mix(vec3(0.093, 0.047, 0.025),vec3(.009,.024,.066),meridian_detail ? smoothstep(.62,.97,night_amount) : 0.);
	vec3 veil = sodium + vec3(0.035, 0.050, 0.076) * district.rgb;
	ALBEDO = veil * far_air * mix(0.48, 1.0, district.a)
		+ (mix(vec3(.033,.024,.039),vec3(.004,.012,.037),meridian_detail ? night_amount : 0.) + local_light.rgb * (meridian_detail ? vec3(.028,.055,.083) : vec3(.068,.054,.058))) * low_air;
	ALPHA = horizon * night_amount * (0.55 + 0.45 * haze);
}
