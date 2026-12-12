shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

#include "res://world/vaderland_city_density.gdshaderinc"

uniform sampler2D terrain : filter_linear, repeat_disable;
uniform float half_extent;
uniform float scenery_time;
uniform vec3 sun_direction = vec3(-0.89, 0.19, -0.46);
uniform float night_amount : hint_range(0.0, 1.0) = 0.65;
uniform bool blue_hour = true;
uniform float cloud_cover : hint_range(0.0, 1.0);
uniform bool city_air_active = true;

varying vec3 scattered;
varying float brightness;

// South-first Meridian survey, in metres. Leave the open terminal, the
// rotating office and the Cathedral bore clear, including their portals.
float outside(vec2 en, vec2 center, vec2 half_size) {
	vec2 edge = abs(en - center) - half_size;
	return smoothstep(0.0, 10.0, max(edge.x, edge.y));
}

void vertex() {
	vec4 seed = INSTANCE_CUSTOM;
	vec3 anchor = MODEL_MATRIX[3].xyz;
	// Two interleaved lengths keep the pattern from visibly repeating along
	// a straight runway. Wind and sway complete whole cycles in 24 minutes.
	float tile = mix(96.0, 113.0, step(0.5, seed.w));
	float t = scenery_time / 1440.0;
	float sway = sin(TAU * (seed.x + t * 96.0));
	float lift = sin(TAU * (seed.y + t * 160.0));
	vec2 drift = vec2(7.0, -3.0) * t * tile + vec2(0.68 * sway, 0.41 * lift);
	vec2 point = anchor.xz * tile + drift;
	// The active viewport picks the nearest copy. The camera doesn't drag
	// particles with it, and each copy fades before a wrap or camera cut.
	point += tile * floor((CAMERA_POSITION_WORLD.xz - point) / tile + 0.5);
	vec2 en = vec2(point.x, -point.y);
	vec2 grid = vec2(textureSize(terrain, 0));
	vec2 uv = (en / (2.0 * half_extent) + 0.5) * (grid - 1.0) + 0.5;
	float ground = textureLod(terrain, uv / grid, 0.0).r;
	float height = 1.05 + 15.0 * anchor.y * anchor.y + 0.39 * lift + 0.27 * sway;
	vec3 world = vec3(point.x, ground + height, point.y);
	vec4 eye = VIEW_MATRIX * vec4(world, 1.0);
	float distance_m = length(eye.xyz);
	float weight = smoothstep(6.0, 12.0, distance_m) * (1.0 - smoothstep(28.0, 46.0, distance_m));
	weight *= 1.0 - smoothstep(16.0, 30.0, abs(CAMERA_POSITION_WORLD.y - ground));
	weight *= smoothstep(0.0, 40.0, half_extent - max(abs(en.x), abs(en.y)));
	weight *= outside(en, vec2(0.0, -310.0), vec2(265.0, 145.0));
	weight *= outside(en, vec2(1000.0, -325.0), vec2(40.0, 38.0));
	weight *= outside(en, vec2(3200.0, -4350.0), vec2(303.0, 14.0));

	// Existing city dust owns the illuminated district at High and Ultra.
	float lights = vtx_city_light_at(en).a;
	if (city_air_active) {
		vec2 margin = min(en - vec2(-2800.0, 1400.0), vec2(2800.0, 4500.0) - en);
		weight *= 1.0 - smoothstep(0.0, 140.0, min(margin.x, margin.y)) * smoothstep(0.12, 0.64, lights);
	}
	vec4 clip = PROJECTION_MATRIX * eye;
	vec2 screen = clip.xy / max(clip.w, 0.001);
	weight *= smoothstep(0.10, 0.37, length(screen)) * step(0.1, clip.w);

	// Warm backlight through dry air, cooler and quieter below dense cover.
	vec3 ray = (world - CAMERA_POSITION_WORLD) / max(distance_m, 0.001);
	float sun = max(dot(ray, sun_direction), 0.0);
	float forward_lobe = sun * sun * sun * sun;
	float glint = smoothstep(0.29, 0.96, 0.62 * lift + 0.38 * sway);
	vec3 daylight = blue_hour ? vec3(1.0, 0.61, 0.30) : vec3(1.0, 0.88, 0.65);
	vec3 tint = mix(daylight, vec3(0.78, 0.86, 1.0), 0.76 * cloud_cover);
	vec3 nocturnal = mix(vec3(0.20, 0.32, 0.53), vec3(0.92, 0.59, 0.28), lights);
	scattered = mix(tint, nocturnal, night_amount * night_amount);
	float sparkle = 0.10 + 0.12 * glint + 0.16 * forward_lobe * (1.0 - night_amount);
	brightness = weight * sparkle * (0.45 + 0.55 * seed.z) * (1.0 - 0.55 * cloud_cover);

	// A soft core smaller than the quad. Cap projected size even in a
	// telephoto view. Depth testing remains enabled against opaque geometry.
	float max_pixels = clamp(VIEWPORT_SIZE.y * 0.0045, 3.0, 8.0);
	float cap = 2.0 * max_pixels * max(0.0, clip.w) / max(1.0, VIEWPORT_SIZE.y * abs(PROJECTION_MATRIX[1][1]));
	float diameter = min(0.048 + 0.058 * seed.z, cap) * step(0.0001, brightness);
	eye.xy += VERTEX.xy * diameter;
	POSITION = PROJECTION_MATRIX * eye;
}

global uniform vec3 vtx_air_light;

void fragment() {
	vec2 offset = UV * 2.0 - 1.0;
	float core = max(0.0, 1.0 - dot(offset, offset));
	ALBEDO = scattered * mix(vtx_air_light, vec3(1.0), 0.55 * night_amount);
	ALPHA = brightness * core * core * core;
}
