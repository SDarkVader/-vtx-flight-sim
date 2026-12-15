shader_type spatial;
render_mode unshaded, cull_disabled;

uniform vec4 bore; // West and east easting, scene Z centre, altitude of the road.
uniform float clear_width;
uniform float clear_height;
varying vec3 survey;
varying vec3 normal_world;

float grain(vec2 p) {
	vec3 h = fract(vec3(p.xyx) * 0.1031);
	h += dot(h, h.yzx + 33.33);
	return fract((h.x + h.y) * h.z);
}

float alloy_variation(vec2 p) {
	vec2 corner = floor(p);
	vec2 weight = fract(p);
	weight *= weight * (3.0 - 2.0 * weight);
	return mix(mix(grain(corner), grain(corner + vec2(1.0, 0.0)), weight.x),
		mix(grain(corner + vec2(0.0, 1.0)), grain(corner + vec2(1.0)), weight.x), weight.y);
}

float line_profile(float distance, float width) {
	float footprint = max(fwidth(distance) * 0.65, 0.004);
	float coverage = min(1.0, width / footprint);
	return coverage * (1.0 - smoothstep(max(0.0, width - footprint), width + footprint, abs(distance)));
}

vec3 liner_color(vec3 position, vec3 camera, float ceiling) {
	float x = position.x - bore.x;
	float y = position.y - bore.w;
	float z = position.z - bore.z;
	float phase = fract(x / 16.0);
	float station = min(phase, 1.0 - phase) * 16.0;
	float collar = 1.0 - smoothstep(0.24, 0.60, station);
	float wash = exp(-station * 0.64);
	vec3 violet = vec3(0.51, 0.26, 1.64);
	vec3 amber = vec3(2.23, 0.91, 0.21);
	vec3 cyan = vec3(0.047, 0.71, 1.0);
	vec3 lamp = mix(violet, amber, smoothstep(-4.5, 4.5, z));
	vec2 surface = vec2(x, mix(y, z, ceiling));
	vec2 metal_uv = surface * vec2(11.0, 17.0);
	float grain_filter = 1.0 - smoothstep(0.35, 1.8, max(fwidth(metal_uv.x), fwidth(metal_uv.y)));
	float texture_value = mix(0.5, alloy_variation(metal_uv), grain_filter);
	vec3 graphite = vec3(0.010, 0.014, 0.026) + texture_value * vec3(0.009, 0.010, 0.014);
	float groove = line_profile(abs(fract(y / 1.42 + 0.5) - 0.5) * 1.42, 0.020);
	float guard = line_profile(y - 0.62, 0.062);
	float service = line_profile(y - 4.36, 0.049);
	float service_zone = smoothstep(0.08, 0.18, phase) * (1.0 - smoothstep(0.34, 0.43, phase));
	float beacon = line_profile(y - 1.12, 0.106) * line_profile(station, 0.19);
	vec3 wall = graphite * (0.98 + 0.23 * smoothstep(0.8, 1.1, y)) * (1.0 - 0.70 * groove);
	wall *= 1.0 - 0.34 * collar;
	wall += lamp * (0.087 * wash * exp(-abs(y - 4.9) * 0.57) + 0.61 * service * service_zone + 0.65 * beacon);
	wall += cyan * guard * (0.54 + 0.91 * wash);
	wall += cyan * 0.074 * exp(-abs(y - 0.62) * 2.1);
	wall += lamp * 0.13 * wash * (0.72 + 0.28 * texture_value);
	wall += vec3(0.015, 0.024, 0.029) * smoothstep(0.52, 0.87, 1.0 - y / clear_height);
	float coffer = line_profile(abs(fract(z / 2.40 + 0.5) - 0.5) * 2.40, 0.20);
	float spine = 1.0 - smoothstep(0.52, 0.72, abs(z));
	float tube = line_profile(station, 0.076);
	float fine = line_profile(station - 0.21, 0.046);
	float socket = smoothstep(0.10, 0.15, abs(fract(z * 0.245 + 0.5) - 0.5));
	vec3 roof = graphite * (0.99 - 0.59 * coffer) * (1.0 - 0.32 * collar);
	roof += lamp * (0.095 * wash + 1.84 * tube * socket + 0.67 * fine);
	roof += vec3(0.080, 0.128, 0.205) * spine * (0.27 + 0.44 * wash);
	vec3 color = mix(wall, roof, ceiling);
	float depth = max(0.0, distance(camera, position) - 18.0);
	return mix(color, vec3(0.063, 0.050, 0.068), 0.16 * (1.0 - exp(-depth * 0.006)));
}

void vertex() {
	survey = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	normal_world = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	float finish = COLOR.a;
	ALBEDO = vec3(0.012, 0.016, 0.023);
	if (finish > 0.95) {
		ALBEDO = COLOR.rgb * 0.58;
	} else if (finish > 0.915) {
		ALBEDO = vec3(0.016, 0.23, 0.26);
		EMISSION = vec3(0.053, 1.78, 2.12);
	} else if (finish > 0.60) {
		vec3 light = finish > 0.80 ? vec3(0.65, 0.29, 2.04) : vec3(2.80, 1.21, 0.30);
		ALBEDO = light * 0.18;
		EMISSION = light * 1.30;
	} else if (finish > 0.53) {
		ALBEDO = liner_color(survey, CAMERA_POSITION_WORLD, step(0.6, abs(normal_world.y)));
	} else {
		float x = survey.x - bore.x;
		float z = survey.z - bore.z;
		float y = survey.y - bore.w;
		float ceiling = step(0.6, abs(normal_world.y));
		float inside = step(bore.x - 0.5, survey.x) * step(survey.x, bore.y + 0.5);
		inside *= step(abs(z), clear_width * 0.5 + 0.40) * step(y, clear_height + 0.20);
		float lateral = mix(survey.z, survey.x, abs(normal_world.z));
		vec2 grain_uv = vec2(lateral, survey.y) * 6.7 + vec2(survey.x * 1.6, survey.z * ceiling);
		float grain_filter = 1.0 - smoothstep(0.45, 2.0, max(fwidth(grain_uv.x), fwidth(grain_uv.y)));
		float texture_value = mix(0.5, grain(floor(grain_uv)), grain_filter);
		float seams = abs(fract((y + 0.20) / 1.12 + 0.5) - 0.5);
		float depth = abs(fract(z / 2.40 + 0.5) - 0.5);
		float seam = 1.0 - smoothstep(0.012, 0.032, seams);
		float rib = 1.0 - smoothstep(0.095, 0.15, depth);
		float frame = exp(-abs(fract(x / 16.0 + 0.5) - 0.5) * 22.0);
		vec3 amber = vec3(1.0, 0.38, 0.078);
		vec3 violet = vec3(0.34, 0.15, 0.83);
		vec3 light = mix(violet, amber, smoothstep(-4.2, 4.2, z));
		vec3 dark_metal = mix(vec3(0.034, 0.043, 0.062), vec3(0.053, 0.065, 0.086), ceiling);
		dark_metal *= (0.84 + texture_value * 0.28) * (1.0 - 0.47 * mix(seam, rib, ceiling));
		dark_metal += light * frame * mix(0.065, 0.035, ceiling) * inside;
		vec3 stone = vec3(0.124, 0.101, 0.090) * (0.82 + texture_value * 0.38) * (1.0 - 0.33 * seam);
		ALBEDO = finish < 0.20 ? stone + light * frame * inside * 0.029 : dark_metal;
		if (finish > 0.40) {
			float recess = smoothstep(0.10, 0.21, length(fract(grain_uv) - vec2(0.5)));
			ALBEDO *= 0.55 + 0.45 * recess;
		}
	}
}
