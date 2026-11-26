shader_type spatial;
render_mode fog_disabled;

#include "res://world/vaderland_haze.gdshaderinc"

uniform float strip_height = 7.94;
uniform vec3 strip_color;
uniform float night_amount = 0.65;

varying vec3 site;
varying vec3 surface_up;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	surface_up = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	float deck = smoothstep(0.25, 0.82, surface_up.y);
	vec2 along = vec2(site.x + site.z, site.y);
	float wear = 0.5 + 0.25 * sin(along.x * 0.117 + sin(along.x * 0.072) * 2.15);
	float brush_footprint = fwidth(along.x);
	float brush = 0.5 + 0.5 * sin(along.x * 24.0) * (1.0 - smoothstep(0.02, 0.12, brush_footprint));
	vec3 side = mix(vec3(0.085, 0.096, 0.112), vec3(0.18, 0.20, 0.22), wear);
	vec3 top = vec3(0.16, 0.18, 0.21) * (0.86 + 0.20 * wear);
	float edge = abs(site.y - strip_height);
	float strip = (1.0 - smoothstep(0.028, 0.080 + fwidth(site.y) * 0.46, edge)) * (1.0 - deck);
	float dusk = smoothstep(0.24, 0.66, night_amount);
	ALBEDO = vtx_aerial_haze(mix(side * (0.90 + brush * 0.14), top, deck), site, CAMERA_POSITION_WORLD, night_amount);
	METALLIC = mix(0.68, 0.18, deck);
	ROUGHNESS = mix(0.39, 0.53, deck);
	EMISSION = strip_color * strip * dusk * 1.5;
}
