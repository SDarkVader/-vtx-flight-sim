shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

#include "res://world/vaderland_city_density.gdshaderinc"

uniform float night_amount = 0.65;
uniform bool blue_hour = true;

#include "res://world/vtx_palette.gdshaderinc"
varying float air_transmission;
varying float lamp_level;

void vertex() {
	// Road's lamp heads keep a readable size at altitude and remain depth-tested.
	vec4 centre = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	vec3 site = MODEL_MATRIX[3].xyz;
	lamp_level = vtx_street_light_level(vtx_city_light_at(vec2(site.x, -site.z)).a);
	if (COLOR.a < 0.75) {
		lamp_level = 1.25 + 0.6 * lamp_level;
	}
	float lit = blue_hour ? 0.85 : night_amount;
	float spread = 1.0 + 0.38 * smoothstep(0.35, 1.0, lamp_level);
	float size = max(0.49, -centre.z * 0.00155) * spread * lit * step(0.01, lamp_level);
	if (COLOR.a < .34) {
		float near_bank = 1. - smoothstep(120.,720.,length(centre.xyz));
		size *= mix(.90,2.1,near_bank);
		lamp_level *= mix(.62,1.35,near_bank);
	}
	POSITION = PROJECTION_MATRIX * (centre + vec4(VERTEX.xy * size, 0.0, 0.0));
	air_transmission = exp(-length(centre.xyz) * 0.00052);
}

void fragment() {
	vec2 offset = UV * 2.0 - 1.0;
	float radius_squared = dot(offset, offset);
	float spread = 1.0 + 0.38 * smoothstep(0.35, 1.0, lamp_level);
	// Keep the small source inside the actual housing at street level,
	// retaining a wider low-energy halo and the original distant cue.
	float close = 1.0 - smoothstep(0.020, 0.13, 1.0 - air_transmission);
	float core = exp(-radius_squared * mix(3.2, 11.0, close) * spread * spread) * mix(1.62, 0.98, close);
	float halo = 0.076 * exp(-radius_squared * 2.7) * smoothstep(0.35, 0.90, lamp_level);
	// Only the paired avenue lenses carry the cool vertex colour. The
	// fixtures in the original city and the runway stay on the warm circuit.
	bool cool = COLOR.b > COLOR.r;
	vec3 tint = cool ? mix(VTX_SKY_FILL, VTX_LANE_CYAN, 0.62) : VTX_WORK_LIGHT;
	float rim = cool ? close * 0.11 * exp(-abs(offset.y) * 15.0 - abs(offset.x) * 2.0) : 0.0;
	ALBEDO = tint * (core + halo + rim) * lamp_level * air_transmission;
	ALPHA = (1.0 - smoothstep(0.68, 1.0, radius_squared)) * (blue_hour ? 0.85 : night_amount);
}
