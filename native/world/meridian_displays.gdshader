shader_type spatial;
render_mode unshaded, shadows_disabled;

// Eight 512 x 1024 portraits above four 1024 x 384 wraps. Keep the bezel in
// metres relative to the short edge. Use the same draw for curved and flat signs.
uniform sampler2D prints : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float night_amount = 0.65;

void fragment() {
	float mark = floor(UV2.x + 0.5);
	bool portrait = mark < 8.;
	vec2 size = portrait ? vec2(512., 1024.) : vec2(1024., 384.);
	float slot = portrait ? mark : mark - 8.;
	float columns = portrait ? 4. : 2.;
	vec2 start = size * vec2(mod(slot, columns), floor(slot / columns));
	start.y += portrait ? 0. : 2048.;
	vec2 m = vec2(UV2.y, 1.) / min(1., UV2.y);
	vec2 to_edge = min(UV, 1. - UV) * m;
	float edge = min(to_edge.x, to_edge.y);
	float aa = max(0.0001, 0.6 * fwidth(edge));
	vec2 plate = clamp((UV - 0.5) / (1. - 0.074 / m) + 0.5, vec2(0.), vec2(1.));
	vec3 print_ink = texture(prints, (start + 3. + plate * (size - 6.)) / vec2(textureSize(prints,0))).rgb;
	float face = smoothstep(0.037-aa, 0.037+aa, edge);
	float pin = 1. - smoothstep(0.002, 0.005 + aa, abs(edge-0.015));
	pin *= 1. - smoothstep(0.005, 0.016, aa);
	// Fine horizontal diffuser grooves disappear before they alias.
	float louver = (1. - smoothstep(0.2, 0.65, fwidth(plate.y)*size.y*0.25))
		* (0.5 + 0.5 * cos(plate.y * TAU * size.y * 0.25));
	float intensity = mix(1.95, 3.4, night_amount);
	vec3 panel = (print_ink + 0.007) * (1. - 0.11 * louver) * intensity;
	vec3 rim = mix(vec3(0.009, 0.015, 0.025), vec3(0.18, 0.41, 0.49) + 0.7 * print_ink, pin);
	ALBEDO = mix(rim, panel, face);
}
