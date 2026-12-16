shader_type spatial;
render_mode unshaded, fog_disabled;

#include "res://world/vaderland_haze.gdshaderinc"

uniform sampler2D slate : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D slate_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D slate_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform vec2 centre;
uniform bool meridian_detail = false;
uniform vec2 crest_axis = vec2(1.,0.);
uniform vec4 lamps[16];
uniform vec4 classic_lamps[16];
uniform int lamp_count = 0;
uniform float night_amount = 0.65;
varying vec3 site;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float slab_seed(vec2 cell) {
	return fract(sin(dot(cell, vec2(14.1, 37.2))) * 11273.987);
}

float engraving(float distance_m) {
	float aa = clamp(fwidth(distance_m), 0.006, 0.32);
	return (1.0 - smoothstep(0.054, 0.125 + aa, abs(distance_m))) * min(1.0, 0.12 / aa);
}

void fragment() {
	vec2 xy = (site.xz - centre) * vec2(1.0, -1.0);
	vec2 pitch = vec2(1.62, 0.81);
	vec2 tile = xy / pitch;
	tile.x += 0.5 * mod(floor(tile.y), 2.0);
	vec2 cell = floor(tile);
	vec2 edge = (0.5 - abs(fract(tile) - 0.5)) * pitch;
	// Filter mortar and the three registered stone maps before row offsets
	// introduce discontinuities. Match district.js's 28 mm joints and 2.8 m stone.
	vec2 footprint = max(fwidth(xy), vec2(0.001));
	vec2 overlap = min(edge + footprint * 0.5, vec2(0.014)) - max(edge - footprint * 0.5, vec2(-0.014));
	vec2 resolved = 1.0 - smoothstep(vec2(0.21), vec2(0.72), footprint / pitch);
	resolved.x = min(resolved.x, resolved.y);
	vec2 coverage = mix(0.028 / pitch, clamp(overlap / footprint, vec2(0.0), vec2(1.0)), resolved);
	float joint = 1.0 - (1.0 - coverage.x) * (1.0 - coverage.y);
	vec2 seed = vec2(slab_seed(cell), slab_seed(cell + 4.0));
	float dressing = mix(0.5, seed.x, resolved.x);
	vec2 stone_uv = xy * vec2(1.0, -1.0) / 2.8;
	vec2 uv = stone_uv + (seed - 0.5) * vec2(0.16, -0.16) * resolved.x;
	vec2 stone_dx = dFdx(stone_uv);
	vec2 stone_dy = dFdy(stone_uv);
	vec3 slab = textureGrad(slate, uv, stone_dx, stone_dy).rgb;
	vec2 bump = textureGrad(slate_normal, uv, stone_dx, stone_dy).rg * 2.0 - 1.0;
	float polish = clamp(1.0 - textureGrad(slate_roughness, uv, stone_dx, stone_dy).r, 0.12, 0.82);
	vec3 view = normalize(CAMERA_POSITION_WORLD - site);
	vec3 normal = normalize(vec3(bump.x * 0.58 * resolved.x, 1.0, -bump.y * 0.58 * resolved.x));
	vec3 reflection = reflect(-view, normal);
	float fresnel = pow(1.0 - clamp(dot(view, normal), 0.0, 1.0), 3.0);
	float azimuth = dot(reflection.xz, reflection.xz) < 1e-12 ? 0.0 : atan(-reflection.z, reflection.x) / TAU;
	vec2 sky_uv = vec2(azimuth, 1.0 - clamp(asin(clamp(reflection.y, 0.0, 1.0)) * 0.63662, 0.001, 0.999));
	vec2 dx = dFdx(sky_uv);
	vec2 dy = dFdy(sky_uv);
	dx.x -= round(dx.x);
	dy.x -= round(dy.x);
	vec3 sky = mix(textureGrad(sky_day, sky_uv, dx, dy).rgb,
		textureGrad(sky_night, sky_uv, dx, dy).rgb, night_amount);
	vec3 stone = slab * 0.72 * mix(vec3(0.88, 0.97, 1.05), vec3(0.41, 0.50, 0.59), night_amount)
		* (0.76 + 0.39 * dressing) + vec3(0.040, 0.052, 0.064) * (0.7 + 0.4 * dressing);
	stone += sky * (0.06 + 0.46 * fresnel) * (0.4 + polish);
	float level = meridian_detail ? night_amount * night_amount : 0.;
	float radius = length(xy);
	// Slate darkens outside the pools. The bronze reveal around the four steps
	// picks up the revolving crest above it, using its actual turntable axis.
	stone *= mix(vec3(1.),vec3(.17,.24,.36),level);
	float shoulder = exp(-abs(radius - 18.65) * .44);
	float bearing = pow(abs(dot(xy/max(radius,.1),crest_axis)),10.);
	vec3 gold = vec3(1.,.365,.059);
	stone += gold * shoulder * (.13+.47*bearing) * level * (.7+polish);
	for (int i = 0; i < lamp_count; i++) {
		vec4 lens = meridian_detail ? lamps[i] : classic_lamps[i];
		vec3 delta = lens.xyz - site;
		float reach = dot(delta.xz, delta.xz);
		if (reach < 340.0) {
			float wash = 9.0 / (9.0 + reach);
			float shimmer = pow(max(0.0, dot(reflection, normalize(delta))), mix(19.0, 87.0, polish));
			vec3 tint = lens.w > 0.0 ? vec3(1.0, 0.53, 0.21) : vec3(0.53, 0.41, 1.0);
			stone += tint * abs(lens.w) * wash * (0.075 + shimmer * 0.83) * night_amount;
			bool stall = lens.w > 1.;
			vec2 radial = normalize(centre - lens.xz);
			vec2 beam = vec2(dot(-delta.xz, radial),dot(-delta.xz,vec2(-radial.y,radial.x)));
			float cone = exp(-.018 * pow(abs(beam.x-4.),2.) - .16 * beam.y*beam.y);
			float pool = stall ? exp(-reach*.048) : .62*cone + .37*wash;
			vec3 colour = stall ? vec3(1.,.46,.14) : (lens.w>0. ? gold : vec3(.06,.68,1.));
			float sparkle = 1.8*shimmer*polish;
			stone += level * colour * (pool * (.31+.45*dressing)+sparkle) * (1.-smoothstep(185.,335.,reach));
		}
	}
	float inlay = max(engraving(length(xy) - 43.4), engraving(min(abs(xy.x), abs(xy.y))) * 0.75);
	stone = mix(stone * (1.0 - 0.64 * joint), vec3(0.40, 0.19, 0.071) + sky * fresnel * 0.28, inlay * 0.72);
	// Segmented brass joints and a thin cyan reveal are cut into the existing ring.
	float az = atan(xy.y,xy.x);
	float interrupted = smoothstep(.08,.13,abs(sin(az*12.)));
	stone += level * interrupted * (.68*gold*inlay + vec3(.04,.67,1.) *
		(engraving(radius-43.73)*1.6 + exp(-abs(radius-43.73)*1.8)*.12));
	ALBEDO = vtx_aerial_haze(stone, site, CAMERA_POSITION_WORLD, night_amount);
}
