shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

#include "res://world/vaderland_city_density.gdshaderinc"

uniform float night_amount = 0.65;
uniform bool blue_hour = true;

varying vec3 lamp_tint;
varying float air_transmission;
varying float lamp_level;

void vertex() {
	// Road's lamp heads keep a readable size at altitude and remain depth-tested.
	vec4 centre = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	vec3 site = MODEL_MATRIX[3].xyz;
	lamp_level = vtx_street_light_level(vtx_city_light_at(vec2(site.x, -site.z)).a);
	float lit = blue_hour ? 0.85 : night_amount;
	float spread = 1.0 + 0.38 * smoothstep(0.35, 1.0, lamp_level);
	float size = max(0.55, -centre.z * 0.0021) * spread * lit * step(0.01, lamp_level);
	POSITION = PROJECTION_MATRIX * (centre + vec4(VERTEX.xy * size, 0.0, 0.0));
	lamp_tint = COLOR.rgb;
	air_transmission = mix(0.18, 1.0, exp(-length(centre.xyz) * 0.00007));
}

void fragment() {
	vec2 offset = UV * 2.0 - 1.0;
	float radius_squared = dot(offset, offset);
	float spread = 1.0 + 0.38 * smoothstep(0.35, 1.0, lamp_level);
	float core = exp(-radius_squared * 3.2 * spread * spread) * 1.9;
	float halo = 0.17 * exp(-radius_squared * 2.0) * smoothstep(0.35, 0.90, lamp_level);
	ALBEDO = lamp_tint * (core + halo) * lamp_level * air_transmission;
	ALPHA = (1.0 - smoothstep(0.68, 1.0, radius_squared)) * (blue_hour ? 0.85 : night_amount);
}
