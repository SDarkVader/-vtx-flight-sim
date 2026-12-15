shader_type spatial;
render_mode cull_disabled, unshaded, fog_disabled;
#include "res://world/vaderland_haze.gdshaderinc"

#include "res://world/vaderland_rock.gdshaderinc"

uniform sampler2D gneiss : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float level;
uniform bool extend_offshore = false;
uniform float night_amount;
uniform vec3 sun_direction;
varying vec3 site;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// The outboard surface hides the chart boundary for above-water cameras.
	if (extend_offshore && COLOR.r < 0.01 && CAMERA_POSITION_WORLD.y > level) { discard; }
	vec3 dx = dFdx(site);
	vec3 dy = dFdy(site);
	vec3 n = normalize(cross(dx, dy));
	if (dot(n, CAMERA_POSITION_WORLD - site) < 0.0) { n = -n; }
	vec3 weights = pow(abs(n), vec3(4.0));
	weights /= max(dot(weights, vec3(1.0)), 0.001);
	float footprint = max(length(dx), length(dy));
	vec3 stones = vtx_mineral(gneiss, site, dx, dy, weights, 0.117);
	vec3 chips = stones;
	if (footprint < 0.42) {
		chips = mix(stones, vtx_mineral(gneiss, site, dx, dy, weights, 0.686),
			1.0 - smoothstep(0.046, 0.42, footprint));
	}
	vec3 grain = mix(stones, chips, 0.61);
	n = vtx_stone_normal(n, dx, dy, 0.065 * stones.g + 0.011 * chips.g);
	// The crest meets the water on both sides. Only its dry, inland
	// approach meets lowland turf. The submerged toe stays mineral.
	float inland = COLOR.g;
	float below = level - site.y;
	float wet = 1.0 - inland * smoothstep(0.05, 0.72, below + 0.53 * (stones.r - 0.16));
	float loose = smoothstep(0.083, 0.254, grain.g);
	vec3 shingle = mix(vec3(0.065, 0.066, 0.070), vec3(0.220, 0.194, 0.151), loose);
	shingle = mix(shingle * (0.77 + 1.12 * chips.r), vtx_wet_basalt(grain.g), wet);
	float cavity = vtx_stone_ao(grain.g, smoothstep(0.03, 0.18, stones.g - chips.g));
	float turf = inland * smoothstep(0.42, 2.3, below + (chips.r - 0.16) * 0.95);
	vec3 grass = mix(vec3(0.049, 0.075, 0.038), vec3(0.167, 0.150, 0.065), loose);
	shingle = mix(shingle, grass * (0.76 + 1.02 * stones.r), turf);
	vec3 direct = vec3(1.05, 0.88, 0.67) * max(dot(n, sun_direction), 0.0);
	vec3 light = vtx_stone_fill(1.0, abs(n.y)) * mix(cavity, 1.0, turf) + direct;
	vec3 view = normalize(CAMERA_POSITION_WORLD - site);
	vec3 sheen = vtx_wet_sheen(n, view, sun_direction, direct, grain.g) * wet * cavity;
	sheen *= 1.0 - smoothstep(0.0, 0.74, below);
	// Keep the black-tagged outer sea cross section continuous.
	vec3 sea = mix(vec3(.023,.097,.115), vec3(.006,.037,.065), smoothstep(0.0,5.0,level-site.y));
	vec3 color = mix(sea, shingle * light + sheen, COLOR.r) * mix(1.0, .32, night_amount);
	ALBEDO = vtx_aerial_haze(color,site,CAMERA_POSITION_WORLD,night_amount);
}
