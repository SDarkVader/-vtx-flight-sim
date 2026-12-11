shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;

#include "res://world/vaderland_photo_sky.gdshaderinc"
#include "res://world/vaderland_haze.gdshaderinc"

uniform int layer = 0;
uniform float scenery_time = 0.0;
uniform float wake_length_m = 62.1;
uniform int particles_per_fall = 576;
uniform int spray_start = 408;

varying vec3 site;
varying vec3 terrain_normal;
varying float water_aeration;
varying vec2 spray_axis;
varying float spray_kind;
varying float spray_phase;
varying float mist_alpha;

float sample_hash(vec2 cell) {
	vec3 p = fract(vec3(cell.xyx) * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float noise2(vec2 position) {
	vec2 cell = floor(position);
	vec2 f = fract(position);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(sample_hash(cell), sample_hash(cell + vec2(1.0, 0.0)), f.x),
		mix(sample_hash(cell + vec2(0.0, 1.0)), sample_hash(cell + vec2(1.0)), f.x), f.y);
}

float filtered_noise(vec2 point) {
	float footprint = max(length(dFdx(point)), length(dFdy(point)));
	return mix(noise2(point), 0.5, smoothstep(0.34, 1.16, footprint));
}

float water_noise(vec2 point) {
	return 0.57 * filtered_noise(point) + 0.29 * filtered_noise(point * 2.07 + 23.0)
		+ 0.14 * filtered_noise(point * 4.1 + 91.0);
}

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	terrain_normal = MODEL_NORMAL_MATRIX * NORMAL;
	water_aeration = COLOR.r;
	if (layer == 3) {
		vec4 seed = INSTANCE_CUSTOM;
		vec2 stride = MODEL_MATRIX[0].xz;
		float strength = length(stride);
		vec2 down = stride / max(strength, 0.001);
		vec2 lateral = vec2(-down.y, down.x);
		spray_kind = step(float(spray_start), float(INSTANCE_ID % particles_per_fall));
		float life = fract(seed.w + scenery_time * mix(0.31, 0.96, spray_kind) * (0.83 + 0.34 * seed.y));
		vec2 travel = down * mix(5.0 + 15.0 * seed.y, 2.0 + 7.0 * seed.y, spray_kind)
			+ lateral * (seed.x - 0.5) * 6.0;
		float lift = (0.8 + 2.7 * seed.z) * sin(life * PI) + 0.52 * life;
		float spray_height = (2.0 + 5.7 * seed.z) * 4.0 * life * (1.0 - life);
		vec3 drift = vec3(travel.x * life, mix(lift, spray_height, spray_kind), travel.y * life);
		site = MODEL_MATRIX[3].xyz + drift * strength;
		vec4 view = VIEW_MATRIX * vec4(site, 1.0);
		float vertical_rate = mix(0.52 + (0.8 + 2.7 * seed.z) * PI * cos(life * PI),
			(2.0 + 5.7 * seed.z) * 4.0 * (1.0 - 2.0 * life), spray_kind);
		vec3 motion = mat3(VIEW_MATRIX) * vec3(travel.x, vertical_rate, travel.y);
		spray_axis = normalize(motion.xy - view.xy * motion.z / min(view.z, -1.0) + vec2(0.0001));
		spray_phase = seed.z * TAU + life * 2.7;

		float diameter = mix(4.3 + 6.1 * life + 0.8 * seed.z, 0.45 + 1.28 * seed.z, spray_kind) * sqrt(strength);
		float pixels_per_metre = PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y * 0.5 / max(1.0, -view.z);
		float pixels = diameter * pixels_per_metre;
		float decay = smoothstep(0.0, 0.13, life) * (1.0 - smoothstep(0.51, 1.0, life));
		float distance_fade = 1.0 - smoothstep(970.0, 2460.0, distance(CAMERA_POSITION_WORLD, site));
		mist_alpha = mix(0.018 + 0.022 * seed.y, 0.13 + 0.17 * seed.z, spray_kind)
			* decay * min(pixels * pixels, 1.0) * distance_fade;
		float radius = min(72.0, pixels) * 0.5 / pixels_per_metre;
		// Distant particles with no visible contribution collapse before rasterization.
		view.xy += VERTEX.xy * radius * step(0.001, mist_alpha);
		POSITION = PROJECTION_MATRIX * view;
	} else {
		POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(site, 1.0);
	}
}

vec3 reflected_sky(vec3 ray) {
	return vtx_sample_photo_sky(vec3(ray.x, -ray.z, ray.y));
}

vec3 stream_tangent(float bank, float chainage) {
	vec2 du = vec2(dFdx(bank), dFdy(bank));
	vec2 ds = vec2(dFdx(chainage), dFdy(chainage));
	float determinant = du.x * ds.y - du.y * ds.x;
	vec3 tangent = (dFdy(site) * du.x - dFdx(site) * du.y) * sign(determinant);
	tangent.y = 0.0;
	return normalize(tangent + vec3(0.000001, 0.0, 0.0));
}

void fragment() {
	vec2 uv = UV;
	vec3 sun = normalize(vec3(-0.89, 0.19, -0.46));
	vec3 rgb;
	float opacity;
	if (layer == 0) {
		float side = abs(uv.x);
		float along = uv.y;
		float bank_edge = 0.81 + 0.13 * water_noise(vec2(uv.x * 6.0, along * 0.079));
		float cover = 1.0 - smoothstep(bank_edge, 1.0, side);
		vec3 bed_normal = normalize(terrain_normal);
		float slope = 1.0 - abs(bed_normal.y);
		float chute = smoothstep(0.06, 0.62, slope);
		vec3 tangent = stream_tangent(uv.x, along);
		vec3 across = vec3(tangent.z, 0.0, -tangent.x);
		float current = 2.8 + 10.2 * chute;
		float advected = along - scenery_time * current;
		float crest = water_noise(vec2(uv.x * 5.6, advected * 0.13));
		float eddy = filtered_noise(vec2(uv.x * 11.1 + 13.0,
			(along - scenery_time * (1.9 + 5.8 * chute)) * 0.43));
		vec3 ripple = normalize(mix(vec3(0.0, 1.0, 0.0), bed_normal, chute * 0.69)
			+ across * (crest - 0.5) * (0.18 + 0.19 * chute)
			+ tangent * (eddy - 0.5) * (0.12 + 0.15 * chute));
		vec3 eye = normalize(CAMERA_POSITION_WORLD - site);
		vec3 ray = reflect(-eye, ripple);
		float facing = clamp(dot(ripple, eye), 0.0, 1.0);
		float fresnel = 0.0204 + 0.9796 * pow(1.0 - facing, 5.0);
		// This is the optical thickness of a film over the existing draped rocky bed.
		float film = mix(0.07, 0.58, (1.0 - side * side) * (0.74 + 0.26 * crest));
		float transmission = exp(-0.87 * film / sqrt(0.432 + 0.568 * facing * facing));
		float scatter = (1.0 - fresnel) * (1.0 - transmission);
		vec3 body = mix(vec3(0.022, 0.134, 0.109), vec3(0.010, 0.077, 0.088), chute);
		body *= mix(1.0, 0.38, night_amount);
		vec3 sky = reflected_sky(ray) * vec3(0.71, 0.91, 0.99);
		float sky_value = dot(sky, vec3(0.22, 0.71, 0.07));
		// Rock-driven ripples broaden the horizon lobe without a hard glare band.
		sky = mix(sky, vec3(0.74, 0.88, 1.0) * min(sky_value, 0.36), 0.38 + 0.34 * chute);
		float specular = pow(max(dot(ray, sun), 0.0), 128.0) * (1.0 - night_amount);
		vec3 film_light = body * scatter + (sky + vec3(1.0, 0.79, 0.53) * specular) * fresnel;
		float aeration = water_noise(vec2(uv.x * 17.0 + crest * 0.85, advected * 0.19));
		float whitewater = smoothstep(0.43, 0.79, aeration) * chute * 0.67;
		float edge_foam = smoothstep(0.76, 0.95, side) * smoothstep(0.63, 0.90, eddy) * 0.43;
		float foam = min(whitewater + edge_foam, 0.83);
		vec3 suds = mix(vec3(0.23, 0.42, 0.44), vec3(0.69, 0.82, 0.79), crest) * mix(1.0, 0.20, night_amount);
		float film_alpha = min(scatter + fresnel, 1.0);
		opacity = (foam + film_alpha * (1.0 - foam)) * cover;
		rgb = (film_light * (1.0 - foam) + suds * foam) / max(foam + film_alpha * (1.0 - foam), 0.001);
	} else if (layer == 1) {
		float side = abs(uv.x);
		float downstream = uv.y;
		float banks = 1.0 - smoothstep(0.53, 0.96, side);
		float wake = smoothstep(-0.16, 0.035, downstream) * (1.0 - smoothstep(0.28, 1.0, downstream));
		float travel = downstream * wake_length_m - scenery_time * 8.7;
		vec2 flow = vec2(uv.x * 3.9, travel * 0.075);
		float folds = water_noise(vec2(flow.x + 0.38 * sin(flow.y * 0.82), flow.y));
		float bubbles = filtered_noise(vec2(flow.x * 3.1 + 1.7, travel * 0.24));
		float cells = smoothstep(0.31, 0.79, folds * 0.71 + bubbles * 0.29);
		float impact = (1.0 - smoothstep(0.0, 0.29, abs(downstream))) * (1.0 - smoothstep(0.39, 0.84, side));
		opacity = banks * wake * (0.14 + 0.56 * cells + impact * 0.20);
		rgb = mix(vec3(0.22, 0.41, 0.45), vec3(0.74, 0.86, 0.83), cells)
			* (0.64 + 0.24 * max(dot(normalize(terrain_normal), sun), 0.0)) * mix(1.0, 0.13, night_amount);
	} else if (layer == 2) {
		float fallen = max(uv.y, 0.0);
		// Integrate travel time with a 3 m/s lip speed so each fold falls continuously.
		float speed = sqrt(9.0 + 19.62 * fallen);
		float phase = 2.0 * fallen / (3.0 + speed) - scenery_time;
		float folds = water_noise(vec2(uv.x * 5.6 + 0.36 * sin(fallen * 0.13 + phase * 0.92), phase * 2.15));
		float fine = filtered_noise(vec2(uv.x * 13.0 + 0.75 * folds, phase * 4.7));
		float sheet = smoothstep(0.24, 0.78, 0.68 * folds + 0.32 * fine);
		float torn_edge = 1.0 - smoothstep(0.67 + 0.18 * folds, 1.0, abs(uv.x));
		float aerated = smoothstep(0.02, 0.88, water_aeration);
		float entry = smoothstep(-1.0, 2.5, fallen);
		float impact_fade = 1.0 - smoothstep(0.76, 1.0, water_aeration);
		opacity = torn_edge * (0.31 + 0.51 * sheet) * (0.76 + 0.24 * aerated) * entry * impact_fade;
		rgb = mix(vec3(0.14, 0.33, 0.37), vec3(0.76, 0.85, 0.88), 0.54 * aerated + 0.43 * sheet);
		rgb *= (0.73 + 0.37 * max(dot(normalize(terrain_normal), sun), 0.0)) * mix(1.0, 0.14, night_amount);
	} else {
		vec2 point = vec2(uv.x, 1.0 - uv.y) * 2.0 - 1.0;
		vec2 across = vec2(-spray_axis.y, spray_axis.x);
		vec2 streak = vec2(dot(point, spray_axis), dot(point, across) * mix(1.6, 3.7, spray_kind));
		float core = max(0.0, 1.0 - dot(streak, streak));
		float torn_edge = 0.78 + 0.22 * smoothstep(-0.72, 0.67, sin(dot(streak, vec2(4.0, 2.7)) + spray_phase));
		opacity = core * core * mist_alpha * torn_edge;
		rgb = mix(vec3(0.34, 0.48, 0.52), vec3(0.68, 0.80, 0.84), spray_kind) * mix(1.0, 0.23, night_amount);
	}

	if (opacity < 0.001) {
		discard;
	}
	ALBEDO = vtx_aerial_haze(rgb, site, CAMERA_POSITION_WORLD, night_amount);
	ALPHA = opacity;
}
