shader_type spatial;
render_mode unshaded, fog_disabled;

#include "res://world/vaderland_haze.gdshaderinc"

// Same surveyed coverage and photographed materials as landscape.js's V33 terrain.
uniform sampler2D upland : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D gneiss : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D civic : filter_linear_mipmap, repeat_disable;
uniform sampler2D relief : filter_linear_mipmap, repeat_disable;
uniform sampler2D alpine : filter_linear_mipmap, repeat_disable;
uniform vec4 alpine_bounds = vec4(3720.0, 730.0, 3540.0, 4190.0);
uniform vec4 runway_bounds;
uniform vec4 course_cutout;
uniform vec4 course_bounds;
uniform vec4 course_tunnel;
uniform vec2 course_lamps[8];
uniform int course_lamp_count = 0;
uniform bool painted_course = false;
uniform sampler2D course_aggregate : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D course_pigment : filter_linear, repeat_disable;
uniform float map_span = 16000.0;
uniform vec3 sun_direction = vec3(-0.873, 0.186, -0.451);
uniform float night_amount = 0.65;
uniform int fall_rock_count = 0;
uniform float fall_bank_reach = 36.0;
uniform vec4 fall_rock_bounds;
uniform vec4 fall_rock_segments[24];

varying vec3 site;
varying vec3 normal_site;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	normal_site = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

float cell_value(vec2 cell) {
	vec3 h = fract(vec3(cell.xyx) * 0.1031);
	h += dot(h, h.yzx + 33.33);
	return fract((h.x + h.y) * h.z);
}

float field_noise(vec2 uv) {
	vec2 cell = floor(uv);
	vec2 w = fract(uv);
	w = w * w * (3.0 - 2.0 * w);
	return mix(mix(cell_value(cell), cell_value(cell + vec2(1.0, 0.0)), w.x),
		mix(cell_value(cell + vec2(0.0, 1.0)), cell_value(cell + vec2(1.0)), w.x), w.y);
}

float strata_noise(vec2 uv) {
	return 0.59 * field_noise(uv) + 0.30 * field_noise(uv * 2.07 + 23.0) +
		0.11 * field_noise(uv * 4.1 + 91.0);
}

float fall_rock_wetness(vec2 survey, float grain, float slope) {
	float distance_squared = fall_bank_reach * fall_bank_reach;
	for (int index = 0; index < fall_rock_count; index++) {
		vec4 segment = fall_rock_segments[index];
		vec2 bank = survey - segment.xy;
		vec2 tangent = segment.zw - segment.xy;
		float station = clamp(dot(bank, tangent) / max(dot(tangent, tangent), 0.001), 0.0, 1.0);
		vec2 offset = bank - tangent * station;
		distance_squared = min(distance_squared, dot(offset, offset));
	}
	float edge = fall_bank_reach - 7.0 + 5.0 * grain;
	float wet = 1.0 - smoothstep(19.0, edge, sqrt(distance_squared));
	return wet * mix(0.47, 0.96, smoothstep(0.06, 0.44, slope));
}

void fragment() {
	vec2 survey = vec2(site.x, -site.z);
	if (survey.x >= runway_bounds.x && survey.y >= runway_bounds.y
		&& survey.x <= runway_bounds.z && survey.y <= runway_bounds.w && runway_bounds.z > runway_bounds.x) {
		discard;
	}
	if (course_cutout.z > course_cutout.x && all(greaterThanEqual(survey, course_cutout.xy + 0.08))
		&& all(lessThanEqual(survey, course_cutout.zw - 0.08))) {
		discard;
	}

	vec3 normal = normalize(normal_site);
	float height = site.y;
	float slope = 1.0 - normal.y;
	float alpine_rock = smoothstep(620.0, 1080.0, height);
	float face_slope = 1.0 - abs(normalize(cross(dFdx(site), dFdy(site))).y);
	float snow_slope = mix(slope, max(slope, face_slope), alpine_rock * 0.64);
	vec2 map_uv = vec2(survey.x, -survey.y) / map_span + 0.5;
	vec2 urban = texture(civic, map_uv).rg;
	vec2 occlusion = texture(relief, map_uv).rg;
	float pattern = field_noise(survey * 0.0016);
	float variation = strata_noise(survey * 0.009 + pattern * 4.0);
	float grain = field_noise(survey * 0.095 + 17.0);

	vec3 substrate = texture(upland, site.xz * 0.088).rgb;
	vec3 grass = mix(vec3(0.018, 0.055, 0.032), vec3(0.212, 0.215, 0.062),
		smoothstep(0.27, 0.69, variation + pattern * 0.13));
	grass *= mix(vec3(1.0), clamp(substrate * 4.5, vec3(0.42), vec3(1.6)), 0.68);
	float ward_patch = strata_noise(survey * 0.006 + 11.0);
	float ward_green = field_noise(survey * 0.013 + 5.0);
	vec3 ward = mix(vec3(0.060, 0.064, 0.070), vec3(0.115, 0.100, 0.084),
		smoothstep(0.40, 0.64, ward_patch)) * (0.85 + 0.25 * grain);
	ward = mix(ward, vec3(0.035, 0.060, 0.034), smoothstep(0.58, 0.74, ward_green) * 0.70);
	grass = mix(grass, vec3(0.085, 0.094, 0.105) * (0.74 + 0.4 * grain), urban.g * 0.80);
	grass = mix(grass, ward, urban.r * 0.91);
	float apron_lawn = 1.0 - smoothstep(0.73, 1.0, length((survey - vec2(0.0, -397.0)) / vec2(390.0, 162.0)));
	float mowing = 0.5 + 0.5 * cos((survey.x * 0.68 + survey.y * 0.43) * 0.72);
	mowing = mix(mowing, 0.5, smoothstep(0.25, 2.0, max(fwidth(survey.x), fwidth(survey.y))));
	vec3 lawn = mix(vec3(0.030, 0.071, 0.038), vec3(0.093, 0.147, 0.061), variation)
		* (0.85 + 0.18 * mowing + 0.13 * grain) * clamp(substrate * 4.2, vec3(0.53), vec3(1.6));
	grass = mix(grass, lawn, apron_lawn * 0.94);

	float outcrop = smoothstep(0.035, 0.22, slope + variation * 0.075) * smoothstep(85.0, 305.0, height)
		+ 0.48 * smoothstep(520.0, 920.0, height);
	float gorge = 1.0 - smoothstep(0.64, 1.0, length((survey - vec2(-4950.0, 3580.0)) / vec2(820.0, 1130.0)));
	outcrop = max(outcrop, smoothstep(0.065, 0.31, slope) * gorge);
	float gully_light = 0.0;
	float rock_texture = 0.22;
	vec3 ground = grass;
	if (outcrop > 0.001) {
		vec3 weights = pow(abs(normal), vec3(4.0));
		weights /= max(dot(weights, vec3(1.0)), 0.001);
		vec3 detail = texture(gneiss, vec2(-site.z, -height) * 0.014).rgb * weights.x
			+ texture(gneiss, site.xz * 0.014).rgb * weights.y
			+ texture(gneiss, vec2(site.x, -height) * 0.014).rgb * weights.z;
		rock_texture = dot(detail, vec3(0.30, 0.57, 0.13));
		float layer = height + dot(survey, vec2(0.10, -0.064)) + field_noise(survey * 0.0021 + 7.0) * 52.0;
		float strata = strata_noise(vec2(layer * 0.042, (survey.x + survey.y) * 0.0017));
		float bed = field_noise(vec2(layer * 0.36, (survey.x - survey.y) * 0.009));
		vec2 down = normalize(vec2(normal.x, -normal.z) + vec2(0.0001));
		float across = dot(survey, vec2(-down.y, down.x));
		float gully = strata_noise(vec2(across * 0.052, height * 0.0055 + across * 0.0009));
		float steep = smoothstep(0.22, 0.72, slope);
		vec3 rock = mix(vec3(0.046, 0.075, 0.120), vec3(0.345, 0.225, 0.153), smoothstep(0.30, 0.76, strata));
		rock = mix(rock, vec3(0.13, 0.15, 0.19), 0.21 * bed);
		rock *= mix(1.0, 0.58 + 0.62 * gully, steep) * clamp(detail * 4.1, vec3(0.40), vec3(1.75));
		float ledge = smoothstep(0.60, 0.80, normal.y) * (1.0 - smoothstep(0.88, 0.96, normal.y))
			* smoothstep(0.42, 0.62, field_noise(survey * 0.031 + 2.0));
		rock = mix(rock, grass * 0.67, ledge * 0.78);
		ground = mix(grass, rock, clamp(outcrop, 0.0, 1.0));
		gully_light = (gully - 0.5) * steep;
	}
	float seam = strata_noise(vec2(survey.x * 0.012 + survey.y * 0.004 + height * 0.024,
		height * 0.013 - survey.y * 0.007));
	float snow = smoothstep(690.0, 1070.0, height + (seam - 0.42) * 440.0 - normal.z * 118.0 - snow_slope * 350.0);
	snow *= 1.0 - smoothstep(0.33, 0.81, snow_slope + (seam - 0.50) * 0.38);
	snow *= mix(1.0, 0.45, smoothstep(0.55, 0.85, ward_patch + normal.x * 0.25));
	float drift = field_noise(vec2(survey.x * 0.11 - height * 0.17, survey.y * 0.16 + height * 0.09));
	vec3 snow_color = vec3(0.65, 0.80, 0.99) * (0.77 + 0.14 * drift + clamp(rock_texture, 0.0, 0.55) * 0.18);
	ground = mix(ground, snow_color, snow);
	float sunlit = clamp(max(0.0, dot(normal, sun_direction)) + gully_light * 0.55, 0.0, 1.2);
	vec3 skylight = vec3(0.26, 0.39, 0.63) * occlusion.y;
	vec3 rim = vec3(1.93, 0.99, 0.49) * sunlit * occlusion.x;
	float blue_hour = mix(1.0, mix(0.075, 0.155, smoothstep(65.0, 480.0, height)), night_amount);
	vec3 lit = ground * (skylight + rim) * (0.88 + 0.19 * grain) * blue_hour;

	// Low key paving and garden patches under the bright occupied frontage.
	float city = smoothstep(0.12, 0.75, max(urban.r, urban.g * 0.67)) *
		(1.0 - smoothstep(90.0, 215.0, height));
	vec3 courts = mix(vec3(0.052, 0.055, 0.062), vec3(0.130, 0.111, 0.093), ward_patch);
	courts = mix(courts, grass * 0.68, smoothstep(0.60, 0.74, ward_green) * 0.75);
	vec3 surface = mix(lit, courts * mix(vec3(1.0), vec3(0.36, 0.40, 0.47), night_amount), city * 0.74);
	if (fall_rock_count > 0 && outcrop > 0.01 &&
			all(greaterThanEqual(survey, fall_rock_bounds.xy)) && all(lessThanEqual(survey, fall_rock_bounds.zw))) {
		float wet = fall_rock_wetness(survey, grain, max(slope, face_slope)) * min(outcrop, 1.0);
		vec3 view = normalize(CAMERA_POSITION_WORLD - site);
		float fresnel = 0.0204 + 0.9796 * pow(1.0 - clamp(dot(normal, view), 0.0, 1.0), 5.0);
		float sparkle = clamp(rock_texture * 1.8, 0.0, 0.55) * (0.63 + 0.4 * grain);
		vec3 wet_sky = vec3(0.105, 0.156, 0.226) * blue_hour * occlusion.y;
		surface = mix(surface, surface * vec3(0.48, 0.55, 0.61) + wet_sky * fresnel * sparkle, wet);
	}
	vec2 piste_uv = (survey - alpine_bounds.xy) / alpine_bounds.zw;
	if (all(greaterThan(piste_uv, vec2(0.0))) && all(lessThan(piste_uv, vec2(1.0)))) {
		vec4 piste = texture(alpine, piste_uv);
		vec3 trodden = mix(vec3(0.145, 0.112, 0.072), vec3(0.66, 0.77, 0.91), snow * 0.87);
		trodden *= (skylight + rim) * (0.81 + 0.19 * variation) * blue_hour;
		surface = mix(surface, trodden, piste.a * (0.44 - 0.13 * night_amount));
		surface += piste.rgb * min(night_amount * 1.42, 1.0) * 0.41;
	}
	if (painted_course) {
		vec2 map_size = vec2(textureSize(course_pigment, 0));
		vec2 local = (survey - course_bounds.xy) / (course_bounds.zw - course_bounds.xy);
		vec4 pigment = texture(course_pigment, (local * (map_size - 1.0) + 0.5) / map_size);
		if (pigment.a > 0.0) {
			vec3 aggregate = texture(course_aggregate, survey * 0.62).rgb;
			float texture_value = dot(aggregate, vec3(0.2126, 0.7152, 0.0722));
			float dirt = smoothstep(0.10, 0.20, pigment.r - pigment.b);
			float abrasion = strata_noise(survey * 0.105);
			float dirt_texture = mix(0.72, 1.36, abrasion) *
				mix(0.78, 1.35, clamp(dot(substrate, vec3(0.36, 0.48, 0.16)) * 3.8, 0.0, 1.0));
			vec3 track_light = mix(vec3(0.62, 0.68, 0.80), vec3(0.27, 0.34, 0.49), night_amount);
			track_light += vec3(0.78, 0.53, 0.33) * sunlit * (1.0 - night_amount);
			vec3 course = pigment.rgb * pigment.rgb * track_light
				* mix(0.66 + texture_value * 0.95 + 0.18 * grain, dirt_texture, dirt);
			vec2 tunnel_distance = abs(survey - course_tunnel.xy);
			if (course_lamp_count > 0 && tunnel_distance.x < 24.0 && tunnel_distance.y < 55.0) {
				float shelter = (1.0 - smoothstep(course_tunnel.z, course_tunnel.z + 1.0, tunnel_distance.x))
					* (1.0 - smoothstep(course_tunnel.w - 1.0, course_tunnel.w + 1.7, tunnel_distance.y));
				course *= 1.0 - shelter * 0.37;
				for (int i = 0; i < course_lamp_count; i++) {
					float pool = 1.0 - smoothstep(0.0, 10.0, distance(course_lamps[i], survey));
					course += vec3(0.10, 0.056, 0.022) * pool * pool * night_amount;
				}
			}
			surface = mix(surface, course, pigment.a);
		}
	}
	ALBEDO = vtx_aerial_haze(surface, site, CAMERA_POSITION_WORLD, night_amount);
}
