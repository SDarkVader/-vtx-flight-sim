shader_type spatial;
render_mode unshaded, fog_disabled;

#include "res://world/vaderland_haze.gdshaderinc"

uniform sampler2D slate : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform vec2 centre;
uniform vec4 lamps[16];
uniform int lamp_count = 0;
uniform float night_amount = 0.65;
varying vec3 site;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float filtered_joint(float distance_m, float footprint) {
	float aa = max(0.001, footprint * 0.5);
	return (1.0 - smoothstep(max(0.0, 0.014 - aa), 0.014 + aa, distance_m))
		* min(1.0, 0.028 / max(0.028, footprint));
}

float engraving(float distance_m) {
	float aa = clamp(fwidth(distance_m), 0.006, 0.32);
	return (1.0 - smoothstep(0.054, 0.125 + aa, abs(distance_m))) * min(1.0, 0.12 / aa);
}

void fragment() {
	vec2 xy = site.xz - centre;
	vec2 pitch = vec2(1.62, 0.81);
	vec2 tile = xy / pitch;
	tile.x += 0.5 * mod(floor(tile.y), 2.0);
	vec2 cell = floor(tile);
	vec2 edge = (0.5 - abs(fract(tile) - 0.5)) * pitch;
	vec2 footprint = fwidth(xy);
	float joint = max(filtered_joint(edge.x, footprint.x), filtered_joint(edge.y, footprint.y));
	float seed = fract(sin(dot(cell, vec2(14.1, 37.2))) * 11273.987);
	seed = mix(seed, 0.5, smoothstep(0.16, 0.75, max(footprint.x, footprint.y)));
	vec2 uv = xy / 2.9 + vec2(seed * 0.13, seed * 0.22);
	vec3 slab = textureGrad(slate, uv, dFdx(xy) / 2.9, dFdy(xy) / 2.9).rgb;
	vec3 view = normalize(CAMERA_POSITION_WORLD - site);
	vec3 normal = vec3(0.0, 1.0, 0.0);
	vec3 reflection = reflect(-view, normal);
	float fresnel = 0.029 + 0.971 * pow(1.0 - max(0.0, dot(view, normal)), 5.0);
	vec2 sky_uv = vec2(atan(-reflection.z, reflection.x) / TAU,
		1.0 - clamp(asin(max(0.0, reflection.y)) * 0.63662, 0.001, 0.999));
	vec2 dx = dFdx(sky_uv);
	vec2 dy = dFdy(sky_uv);
	dx.x -= round(dx.x);
	dy.x -= round(dy.x);
	vec3 sky = mix(textureGrad(sky_day, sky_uv, dx, dy).rgb,
		textureGrad(sky_night, sky_uv, dx, dy).rgb, night_amount);
	vec3 stone = slab * mix(vec3(0.77, 0.81, 0.89), vec3(0.57, 0.61, 0.68), night_amount)
		* (0.84 + 0.28 * seed) + vec3(0.032, 0.037, 0.047);
	stone += sky * fresnel * (0.13 + 0.29 * seed);
	for (int i = 0; i < lamp_count; i++) {
		vec3 delta = lamps[i].xyz - site;
		float reach = dot(delta.xz, delta.xz);
		if (reach < 340.0) {
			float wash = 9.0 / (9.0 + reach);
			float shimmer = pow(max(0.0, dot(reflection, normalize(delta))), mix(31.0, 72.0, seed));
			vec3 tint = lamps[i].w > 0.0 ? vec3(1.0, 0.53, 0.21) : vec3(0.53, 0.41, 1.0);
			stone += tint * abs(lamps[i].w) * wash * (0.075 + shimmer * 0.83) * night_amount;
		}
	}
	float inlay = max(engraving(length(xy) - 43.4), engraving(min(abs(xy.x), abs(xy.y))) * 0.75);
	stone = mix(stone * (1.0 - 0.57 * joint), vec3(0.40, 0.19, 0.071) + sky * fresnel * 0.28, inlay * 0.72);
	ALBEDO = vtx_aerial_haze(stone, site, CAMERA_POSITION_WORLD, night_amount);
}
