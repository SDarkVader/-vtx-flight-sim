shader_type spatial;
render_mode unshaded, fog_disabled;

#include "res://world/vaderland_haze.gdshaderinc"
#include "res://world/vaderland_cloud_light.gdshaderinc"

#include "res://world/vaderland_rock.gdshaderinc"

uniform vec3 sun_direction = vec3(-0.873,0.186,-0.451);
uniform float night_amount = 0.65;
uniform sampler2D relief : filter_linear_mipmap, repeat_disable;
uniform float map_span = 16000.;
varying vec3 normal_site;

uniform sampler2D rock : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 site;
varying vec3 up_axis;

void vertex() {
	site = VERTEX;
	normal_site = NORMAL;
	up_axis = abs(NORMAL);
	// Sink the low skyline into the slope before its tile drops away.
	VERTEX.y -= 4.0 * smoothstep(560.0, 960.0, distance(site, CAMERA_POSITION_WORLD));
}

void fragment() {
	vec3 face = normalize(normal_site);
	vec3 dx = dFdx(site);
	vec3 dy = dFdy(site);
	float footprint = max(length(dx), length(dy));
	vec3 weights = pow(up_axis, vec3(4.0));
	weights /= max(dot(weights, vec3(1.0)), 0.001);
	vec3 lens = vtx_mineral(rock, site, dx, dy, weights, 0.074);
	vec3 chips = lens;
	float nearby = 1.0 - smoothstep(0.045, 0.48, footprint);
	if (nearby > 0.0) {
		chips = mix(lens, vtx_mineral(rock, site, dx, dy, weights, 0.529), nearby);
	}
	// Preserve surveyed strike and dip. Interrupted joints collect
	// moisture under the projecting lips, leaving exposed shelves dry.
	float stratum = UV.x * (site.y + dot(site.xz, vec2(UV.y, UV.y * 0.53)))
		+ 0.11 * sin(dot(site.xz, vec2(0.58, 0.21))) + 0.32 * lens.g + 0.13 * chips.r;
	float detail = 1.0 - smoothstep(0.10, 0.47, fwidth(stratum));
	float joint = abs(fract(stratum + 0.5) - 0.5);
	float fault = (1.0 - smoothstep(0.008, 0.085, joint)) * detail;
	float cap = smoothstep(0.67, 0.96, face.y);
	float damp = (1.0 - smoothstep(0.075, 0.227, lens.r)) * (0.68 - 0.48 * cap);
	damp += (1.0 - damp) * fault * 0.88;
	vec3 n = vtx_stone_normal(face, dx, dy, 0.108 * lens.g + 0.015 * nearby * chips.g - 0.018 * fault);
	vec3 fleck = clamp(0.46 + 1.74 * lens + 1.46 * chips, vec3(0.53), vec3(1.62));
	vec3 albedo = mix(vec3(0.108, 0.123, 0.144), COLOR.rgb, 0.69) * fleck;
	float grain = 0.48 * lens.g + 0.52 * chips.g;
	albedo *= 1.0 + 0.08 * detail * sin(stratum * TAU);
	albedo = mix(albedo, vtx_wet_basalt(grain), damp);
	float cavity = vtx_stone_ao(grain, fault);
	vec2 occlusion = texture(relief, site.xz / map_span + 0.5).rg;
	float sunlit = max(0.0, dot(n, sun_direction)) * occlusion.x;
	sunlit *= 1.0 - 0.47 * vtx_cloud_path(site, sun_direction) * (1.0 - night_amount);
	vec3 skylight = vtx_stone_fill(occlusion.y, cap) * (0.93 + 0.14 * n.y);
	vec3 rim = vec3(1.62, 1.01, 0.63) * sunlit;
	float blue_hour = mix(1.0, mix(0.09, 0.17, smoothstep(65.0, 480.0, site.y)), night_amount);
	vec3 eye = normalize(CAMERA_POSITION_WORLD - site);
	vec3 stone = albedo * (skylight * cavity + rim);
	stone += damp * cavity * vtx_wet_sheen(n, eye, sun_direction, rim, grain);
	ALBEDO = vtx_aerial_haze(stone * blue_hour, site, CAMERA_POSITION_WORLD, night_amount);
}
