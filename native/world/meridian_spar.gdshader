shader_type spatial;
render_mode cull_disabled;
uniform float night_amount = 0.65;

void fragment() {
	float night = smoothstep(.04, .85, night_amount);
	float lens = step(.25, COLOR.a);
	float optic = step(.76, COLOR.a);
	float rim = pow(1. - clamp(dot(NORMAL, VIEW), 0., 1.), 3.);
	ALBEDO = COLOR.rgb;
	METALLIC = .68 * (1. - lens);
	ROUGHNESS = mix(.29,.15,lens);
	EMISSION = COLOR.rgb * mix(.075 + rim*.47, mix(3.2,8.4,optic), lens) * night;
}
