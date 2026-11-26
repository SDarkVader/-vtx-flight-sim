shader_type spatial;
render_mode unshaded, cull_disabled;

uniform vec4 bore; // West and east easting, scene Z centre, altitude of the road.
uniform float clear_height;
uniform float half_width;
uniform float median_half;
uniform float divider;
varying vec3 survey;

float hash_cell(vec2 p) {
	vec3 h = fract(vec3(p.xyx) * 0.1031);
	h += dot(h, h.yzx + 33.33);
	return fract((h.x + h.y) * h.z);
}

float mottling(vec2 p) {
	vec2 corner = floor(p);
	vec2 weight = fract(p);
	weight = weight * weight * (3.0 - 2.0 * weight);
	return mix(mix(hash_cell(corner), hash_cell(corner + vec2(1.0, 0.0)), weight.x),
		mix(hash_cell(corner + vec2(0.0, 1.0)), hash_cell(corner + vec2(1.0)), weight.x), weight.y);
}

float stripes(float distance, float width) {
	float aa = clamp(fwidth(distance) * 0.65, 0.015, width);
	return 1.0 - smoothstep(width - aa, width + aa, abs(distance));
}

void vertex() {
	survey = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float x = survey.x - bore.x;
	float z = survey.z - bore.z;
	vec2 road = vec2(x, z);
	vec2 fine = road * 18.0;
	float fine_filter = 1.0 - smoothstep(0.35, 1.8, max(fwidth(fine.x), fwidth(fine.y)));
	float grain = mix(0.5, mottling(fine), fine_filter);
	float patch = mottling(road * vec2(1.27, 1.95));
	float wet = smoothstep(0.31, 0.72, mottling(road * vec2(0.43, 0.76)));
	float portal = smoothstep(0.0, 20.0, x) * smoothstep(0.0, 20.0, bore.y - survey.x);
	vec3 pavement = vec3(0.070, 0.080, 0.10) * (0.75 + 0.34 * patch + 0.21 * grain);
	pavement = mix(pavement * 1.11, pavement * 0.82, wet);
	vec3 viewer = normalize(CAMERA_POSITION_WORLD - survey);
	vec3 reflected = reflect(-viewer, vec3(0.0, 1.0, 0.0));
	vec3 bounce = survey + reflected * (clear_height / max(0.022, reflected.y));
	float reflection_bay = abs(fract((bounce.x - bore.x) / 16.0 + 0.5) - 0.5);
	float rib = exp(-reflection_bay * (38.0 + 14.0 * patch));
	float distance_mask = step(bore.x, bounce.x) * step(bounce.x, bore.y);
	float bounded_side = (1.0 - smoothstep(half_width * 0.81, half_width, abs(bounce.z - bore.z)));
	vec3 amber = vec3(0.85, 0.30, 0.071);
	vec3 violet = vec3(0.27, 0.12, 0.60);
	vec3 tint = mix(violet, amber, smoothstep(-4.0, 4.0, bounce.z - bore.z));
	float reflected_light = rib * wet * grain * bounded_side * distance_mask * portal;
	pavement += tint * reflected_light * (0.25 + 0.44 * pow(1.0 - abs(viewer.y), 2.0));
	float wash = exp(-abs(fract(x / 16.0 + 0.5) - 0.5) * 8.0);
	pavement += mix(violet, amber, smoothstep(-7.0, 7.0, z)) * wash * portal * (0.025 + 0.040 * patch);
	float median = stripes(abs(z) - median_half, 0.07);
	float road_edge = stripes(abs(z) - half_width + 0.27, 0.09);
	float dash_on = 1.0 - smoothstep(0.34, 0.35 + min(fwidth(x / 12.0), 0.1), fract(x / 12.0));
	float lane_mark = stripes(abs(z) - divider, 0.09) * dash_on;
	pavement = mix(pavement, vec3(0.77, 0.62, 0.35), 0.82 * median);
	pavement = mix(pavement, vec3(0.75, 0.80, 0.87), 0.86 * max(road_edge, lane_mark));
	float stud_bay = abs(fract(x / 8.0 + 0.5) - 0.5);
	float studs = stripes(abs(z) - half_width + 0.37, 0.15) * (1.0 - smoothstep(0.03, 0.05, stud_bay));
	pavement += mix(violet, amber, step(0.0, z)) * studs * 0.64;
	ALBEDO = pavement;
}
