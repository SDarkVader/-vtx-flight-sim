shader_type spatial;
render_mode unshaded, shadows_disabled;

// Eight 512 x 1024 portraits above four 1024 x 384 wraps. Keep the bezel in
// metres relative to the short edge. Use the same draw for curved and flat signs.
uniform sampler2D prints : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float city_seconds = 0.;
uniform float night_amount = 0.65;

void fragment() {
	float mark = floor(UV2.x + 0.5);
	bool portrait = mark < 8.;
	vec2 size = portrait ? vec2(512., 1024.) : vec2(1024., 384.);
	float slot = portrait ? mark : mark - 8.;
	float columns = portrait ? 4. : 2.;
	// Asynchronous display banks. Each shell keeps its aspect and one clock across all facets.
	float seed = COLOR.r;
	float clock = city_seconds / mix(7.2, 14., seed) + seed * 31.;
	float phase = fract(clock);
	float count = portrait ? 8. : 4.;
	float stride = seed < .5 ? 1. : 3.;
	slot = mod(slot + floor(clock)*stride,count);
	float next = mod(slot+stride,count);
	vec2 start = size * vec2(mod(slot, columns), floor(slot / columns));
	vec2 target = size * vec2(mod(next, columns), floor(next / columns));
	target.y += portrait ? 0. : 2048.;
	start.y += portrait ? 0. : 2048.;
	vec2 m = vec2(UV2.y, 1.) / min(1., UV2.y);
	vec2 to_edge = min(UV, 1. - UV) * m;
	float edge = min(to_edge.x, to_edge.y);
	float aa = max(0.0001, 0.6 * fwidth(edge));
	vec2 plate = clamp((UV - 0.5) / (1. - 0.074 / m) + 0.5, vec2(0.), vec2(1.));
	vec3 print_ink = texture(prints, (start + 3. + plate * (size - 6.)) / vec2(textureSize(prints,0))).rgb;
	vec3 incoming = texture(prints, (target + 3. + plate * (size - 6.)) / vec2(textureSize(prints,0))).rgb;
	float curtain = smoothstep(.83,.97,phase);
	float change = smoothstep(plate.y*.55,plate.y*.55+.45,curtain);
	print_ink = mix(print_ink,incoming,change);
	float face = smoothstep(0.037-aa, 0.037+aa, edge);
	float pin = 1. - smoothstep(0.002, 0.005 + aa, abs(edge-0.015));
	pin *= 1. - smoothstep(0.005, 0.016, aa);
	// Fine horizontal diffuser grooves disappear before they alias.
	float louver = (1. - smoothstep(0.2, 0.65, fwidth(plate.y)*size.y*0.25))
		* (0.5 + 0.5 * cos(plate.y * TAU * size.y * 0.25));
	float intensity = mix(1.95, 3.4, night_amount);
	vec3 panel = (print_ink + 0.007) * (1. - 0.11 * louver) * intensity;
	vec3 rim = mix(vec3(0.009, 0.015, 0.025), vec3(0.18, 0.41, 0.49) + 0.7 * print_ink, pin);
	float tick = fract(city_seconds / mix(3.8, 6.2, seed) + seed*11.);
	float pulse = smoothstep(.0,.09,tick) * (1.-smoothstep(.09,.24,tick));
	float inset = sin(phase*TAU*2. + UV.x*4.);
	vec3 tint = mix(vec3(.085,.78,1.),vec3(1.,.38,.115),step(.51,seed));
	rim += pin * tint * (1.6 + pulse*4.5) * night_amount;
	ALBEDO = mix(rim, panel * (1.+night_amount*.09*inset), face);
}
