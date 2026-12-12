#ifndef VTX_AGGREGATE_INCLUDED
#define VTX_AGGREGATE_INCLUDED
#include "res://shaders/vtx_wet_surface.gdshaderinc"
// Linear roughness scan, 5th/50th/95th percentiles .898/.933/.957.
// Keep the low frequency wear field after individual stones cease resolving.
// A tyre path is a measured lateral mask, not a simulated change of traction.
float vtx_resolve(vec2 metres) {
	return 1.0 - smoothstep(.043, .41, max(length(dFdx(metres)), length(dFdy(metres))));
}

vec4 vtx_aggregate(vec2 metres, float up, float micro_r, float broad_r, float path, float damp, float resolved) {
	float grain = smoothstep(.898, .957, micro_r);
	float patch = smoothstep(.898, .957, broad_r);
	float abrasion = mix(patch, grain, .39 * resolved);
	float dry = mix(.72, .88, abrasion);
	float slick = mix(.05, .14, .77 * abrasion + .23 * (1. - path));
	// Use the same water field as the fabricated road. Survey relief
	// breaks up its edges and steers pooling along measured wheel paths.
	float bias = .105 * (.5-patch) + .21 * (damp-1.);
	vec2 water = vtx_wet_masks(metres,up,path,bias);
	float film = water.x;
	float filtered = mix(.14, slick, resolved);
	float r = mix(dry + dry_roughness-.80, filtered + wet_roughness-.07, film);
	return vec4(clamp(r,.02,.95),film,abrasion,vtx_wet_porosity(water,vec3(.12)));
}

// Apply the measured two-channel slopes directly at resolving distance.
// Once one pixel spans many stones, roll off the micro lobe separately
// from the much larger wet patches, retaining a small broad normal.
float vtx_micro_normal(vec2 metres, vec4 scan, float resolved) {
	float width = max(length(dFdx(metres)),length(dFdy(metres)));
	float gain = mix(1.4, 2.0, scan.z * (1.-scan.y));
	float filtered = smoothstep(.004, .048, width);
	return mix(gain, mix(.18,.055,scan.y), filtered) * resolved
		* (aggregate_bump/.90) * (1.-.93 * scan.y);
}

float vtx_pigment(float red, float micro_r, float resolved) {
	float scuff = smoothstep(.901, .958, micro_r);
	float chip = 1. - smoothstep(.14, .218, red);
	return mix(.94, 1. - chip * (.21 + .25 * scuff) - .071 * scuff, resolved);
}

// Pixel coverage of a continuous line and a train of rectangular dashes.
// Differentiate unwrapped chainage so a wrap never makes one dash vanish.
float vtx_line(float offset, float radius) {
	float px = max(.004, fwidth(offset));
	return clamp((min(radius, offset + px * .5) - max(-radius, offset - px * .5)) / px, 0., 1.);
}

float vtx_dash(float chain, float repeat_m, float length_m) {
	float px = max(.012, fwidth(chain));
	vec2 x = mod(chain, repeat_m) + vec2(-.5, .5) * px;
	vec2 sum = floor(x / repeat_m) * length_m + min(mod(x, repeat_m), vec2(length_m));
	return clamp((sum.y - sum.x) / px, 0., 1.);
}

// Deck UVs follow the surveyed running direction through inversions.
// Reconstruct the tangent frame locally without changing the mesh.
vec3 vtx_deck_normal(vec3 pos, vec2 uv, vec3 n, vec2 slopes) {
	vec3 dx = dFdx(pos), dy = dFdy(pos);
	vec2 du = dFdx(uv), dv = dFdy(uv);
	float handed = sign(du.x * dv.y - du.y * dv.x);
	vec3 across = dx * dv.y - dy * du.y;
	vec3 along = dy * du.x - dx * dv.x;
	across *= handed * inversesqrt(max(1e-15, dot(across, across)));
	along *= handed * inversesqrt(max(1e-15, dot(along, along)));
	return normalize(n + across * slopes.x - along * slopes.y);
}
#endif
