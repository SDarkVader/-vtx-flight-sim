// The original Road grid samples the centre of 100 m cells. Alpha is occupancy density.
uniform sampler2D city_light_density : hint_default_black, filter_linear, repeat_disable;

vec4 vtx_city_light_at(vec2 east_north) {
	vec2 uv = (east_north - vec2(-4200.0, -1300.0)) / vec2(8400.0, 7200.0);
	vec2 edge = min(uv, vec2(1.0) - uv) * vec2(84.0, 72.0);
	// Continue the boundary cell to a zero-valued neighbour, like Road's sample().
	float coverage = clamp(edge.x + 0.5, 0.0, 1.0) * clamp(edge.y + 0.5, 0.0, 1.0);
	return texture(city_light_density, uv) * coverage;
}

float vtx_street_light_level(float density) {
	return step(0.035, density) * (0.30 + 0.70 * smoothstep(0.05, 0.85, density));
}
