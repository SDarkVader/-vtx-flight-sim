shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

#include "res://world/vaderland_city_density.gdshaderinc"

uniform sampler2D ground : filter_linear, repeat_disable;
uniform vec3 ground_grid;
uniform vec4 district;
uniform float tile_metres;
uniform float night_amount : hint_range(0.0, 1.0) = 0.65;

varying vec3 scattered_light;
varying float strength;

float street_height(vec2 survey) {
	if (ground_grid.z <= 0.0) {
		return 6.0 + survey.y * 0.010;
	}
	vec2 texel = (survey - ground_grid.xy) * ground_grid.z + 0.5;
	return textureLod(ground, texel / vec2(textureSize(ground, 0)), 0.0).r;
}

void vertex() {
	vec3 anchor = MODEL_MATRIX[3].xyz;
	vec4 seed = INSTANCE_CUSTOM;
	// Complete whole cycles over Godot's default hour. The camera only picks
	// the nearest copy of a drifting world point; it never drives the wind.
	float phase = TAU * seed.x;
	float sway = sin(TIME * (TAU / 15.0) + phase);
	float lift = sin(TIME * (TAU / 9.0) + TAU * seed.y);
	vec2 wind = vec2(15.0, -6.0) * (TIME * tile_metres / 3600.0);
	vec2 point = anchor.xz + wind + vec2(0.38 * lift, 0.65 * sway);
	point += tile_metres * floor((CAMERA_POSITION_WORLD.xz - point) / tile_metres + 0.5);
	vec2 survey = vec2(point.x, -point.y);
	float street = street_height(survey);
	float height = 1.15 + 11.0 * anchor.y * anchor.y + 0.38 * sway + 0.25 * lift;
	vec4 eye = VIEW_MATRIX * vec4(point.x, street + height, point.y, 1.0);
	float range_m = length(eye.xyz);
	// Fade out before the nearest copy changes at half a tile. Keep the
	// foreground and the centre of the flight view clear, even on a tight zoom.
	float visibility = smoothstep(6.0, 11.0, range_m) * (1.0 - smoothstep(21.0, 36.0, range_m));
	visibility *= 1.0 - smoothstep(12.0, 26.0, CAMERA_POSITION_WORLD.y - street);
	vec2 margin = min(survey - district.xy, district.zw - survey);
	visibility *= smoothstep(0.0, 140.0, min(margin.x, margin.y));
	vec4 clip = PROJECTION_MATRIX * eye;
	vec2 screen = clip.xy / max(clip.w, 0.001);
	visibility *= smoothstep(0.16, 0.44, length(screen)) * step(0.1, clip.w);
	vec4 city = vtx_city_light_at(survey);
	visibility *= smoothstep(0.12, 0.64, city.a);

	float glint = smoothstep(0.25, 0.94, lift * 0.66 + sway * 0.34);
	float warm = smoothstep(0.28, 0.67, seed.z);
	vec3 tint = mix(vec3(0.50, 0.70, 1.0), vec3(1.0, 0.66, 0.33), warm);
	scattered_light = mix(vec3(1.0, 0.89, 0.72), tint, night_amount);
	strength = visibility * (0.42 + 0.58 * seed.w) * (0.075 + 0.14 * glint)
		* mix(0.75, 1.15, night_amount);
	// Suppress oversized points during telephoto inspection. Degenerate
	// invisible quads cost no fragment shading.
	float diameter = min(0.052 + 0.066 * seed.w, 0.010 * max(0.0, -eye.z) / abs(PROJECTION_MATRIX[1][1]));
	eye.xy += VERTEX.xy * diameter * step(0.0001, strength);
	POSITION = PROJECTION_MATRIX * eye;
}

global uniform vec3 vtx_air_light;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float core = max(0.0, 1.0 - dot(p, p));
	ALBEDO = scattered_light * mix(vtx_air_light, vec3(1.0), 0.61 * night_amount);
	ALPHA = strength * core * core * core;
}
