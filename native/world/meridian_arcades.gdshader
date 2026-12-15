shader_type spatial;
render_mode cull_disabled;

uniform float night_amount = 0.65;

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = mix(0.29, 0.51, COLOR.a);
	METALLIC = 0.62 * (1. - COLOR.a);
	EMISSION = COLOR.rgb * mix(1.1, 5.6, night_amount) * COLOR.a;
}
