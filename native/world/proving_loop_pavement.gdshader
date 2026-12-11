shader_type spatial;
render_mode diffuse_burley, specular_disabled;

uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float night_amount = 0.65;
uniform bool paint_only = false;

// U is signed lateral metres and V is chainage from the server's cross-sections.
varying float section_finish;
varying float half_deck_width;

void vertex() {
	section_finish = COLOR.a;
	half_deck_width = COLOR.r * 16.0;
}

float stripe(float distance_to_paint, float half_width) {
	float antialias = max(0.004, fwidth(distance_to_paint));
	return (1.0 - smoothstep(max(0.0, half_width - antialias * 0.5),
		half_width + antialias * 0.5, abs(distance_to_paint))) * min(1.0, half_width * 2.0 / antialias);
}

void fragment() {
	vec2 metres = UV;
	float primary_grain = texture(asphalt, metres / 3.7).r;
	float fine_grain = texture(asphalt, vec2(metres.y, -metres.x) / 1.42 + vec2(0.21, 0.57)).r;
	float grain = mix(primary_grain, fine_grain, 0.33);
	bool braking = section_finish > 0.50 && section_finish < 0.80;
	bool loop_arc = section_finish > 0.25 && section_finish < 0.50;
	bool east_road = section_finish > 0.08 && section_finish < 0.24;
	bool exit_road = section_finish >= 0.80;
	float outer_line = stripe(abs(metres.x) - max(half_deck_width - 0.90, 0.25), 0.105);
	float inner_line = stripe(abs(metres.x) - max(half_deck_width - 1.24, 0.25), 0.044);
	float dash = stripe(mod(metres.y + 6.5, 13.0) - 6.5, 2.55);
	float centre_line = stripe(metres.x, exit_road ? 0.095 : 0.13) * dash;
	float braking_bars = stripe(mod(metres.y + 9.0, 18.0) - 9.0, 0.37)
		* stripe(abs(metres.x) - max(half_deck_width - 2.35, 0.45), 0.78);
	vec3 pavement = vec3(0.081, 0.087, 0.092) * (0.71 + grain * 0.64);
	vec3 stripe_color = vec3(0.82, 0.78, 0.66);
	if (east_road) {
		stripe_color = vec3(0.94, 0.95, 0.93);
	}
	vec3 amber = vec3(0.91, 0.42, 0.079);
	float curb = max(outer_line, inner_line * 0.70);
	float paint = max(centre_line, braking ? braking_bars * 0.74 : 0.0);
	if (paint_only) {
		if (max(curb, paint) < 0.25) {
			discard;
		}
		pavement = amber;
	}
	ALBEDO = mix(mix(pavement, amber, curb), stripe_color, paint);
	float wear = texture(asphalt_roughness, metres / 4.04).r;
	ROUGHNESS = mix(0.63 + wear * 0.21, 0.65, paint);
	EMISSION = night_amount * (amber * curb * 0.105 + stripe_color * paint * 0.025);
	if (loop_arc) {
		float offset = abs(metres.x) - max(half_deck_width - 0.31, 0.25);
		float edge_light = stripe(offset, 0.045);
		float reflector = stripe(mod(metres.y + 5.0, 10.0) - 5.0, 0.18) * stripe(offset, 0.12);
		ALBEDO = mix(ALBEDO, amber * 0.42, max(edge_light, reflector));
		EMISSION += amber * night_amount * (edge_light * 0.23 + reflector * 0.49);
	}
}
