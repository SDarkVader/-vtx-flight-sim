shader_type spatial;
render_mode cull_disabled;

uniform float night_amount = 0.0;

void fragment() {
	// Keep the existing local lights. Sky and paving bounce keep the unlit
	// sides of coats readable in the absence of real-time indirect lighting.
	vec3 n = mat3(INV_VIEW_MATRIX) * NORMAL;
	float top = clamp(n.y * 0.5 + 0.5, 0., 1.);
	vec3 tint = mix(vec3(0.12, 0.075, 0.05), vec3(0.20, 0.28, 0.42), top);
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.82;
	EMISSION = COLOR.rgb * tint * night_amount;
}
