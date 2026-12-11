shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never;

uniform float thrust_fraction : hint_range(0.0, 1.0) = 0.0;
varying float nozzle_falloff;

void vertex() {
	nozzle_falloff = clamp(0.5 - VERTEX.y, 0.0, 1.0);
}

void fragment() {
	ALBEDO = mix(vec3(0.10, 0.32, 1.0), vec3(0.58, 0.83, 1.0), nozzle_falloff);
	ALPHA = (0.10 + 0.76 * thrust_fraction) * pow(nozzle_falloff, 1.5);
}
