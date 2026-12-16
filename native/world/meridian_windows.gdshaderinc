// Colour and dimming belong to the tenant, shared by the pane and its wet reflection.
uniform float city_seconds = 0.;
uniform bool meridian_detail = false;
float room_hash(vec2 cell) {
	vec3 p = fract(vec3(cell.xyx) * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float suite_level(float key, float seed) {
	float phase = fract(17.23 * key + seed * 5.71);
	if (phase < 0.48 || night_amount <= 0.28) return 1.0;
	float clock = city_seconds / mix(13.0, 43.0, fract(phase * 9.73)) + phase * 17.0;
	float shift = floor(clock);
	float offset = phase * 71.0;
	float a = room_hash(vec2(offset, shift));
	float b = room_hash(vec2(offset, shift + 1.0));
	float use = mix(smoothstep(0.18, 0.52, a), smoothstep(0.18, 0.52, b),
		smoothstep(0.72, 0.96, fract(clock)));
	return mix(1.0, mix(0.33, 1.17, use), smoothstep(0.28, 0.89, night_amount));
}

vec3 venue_colour(float seed,float lease) {
	float pick = fract(seed*13.61 + lease*.37);
	if (pick < .21) return vec3(.035,.79,1.45);
	if (pick < .40) return vec3(.42,.12,1.42);
	if (pick < .56) return vec3(.03,1.17,.76);
	if (pick < .71) return vec3(1.35,.12,.38);
	return vec3(1.48,.51,.073);
}

// Display banks cross-fade independently. No strobing or changes to the clock.
vec3 display_light(float seed,float lease,float district) {
	float phase = floor(seed*701.);
	float key = room_hash(vec2(lease+phase,district+21.7));
	float use = suite_level(key,seed);
	float cycle = city_seconds / mix(6.,14.,key) + key*101.;
	float first = room_hash(vec2(phase+lease,floor(cycle)));
	float second = room_hash(vec2(phase+lease,floor(cycle)+1.));
	float level = mix(first,second,smoothstep(.13,.87,fract(cycle)));
	return venue_colour(seed,lease)*use*(.26+1.35*level*level);
}
