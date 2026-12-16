shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;

#include "res://world/vaderland_photo_sky.gdshaderinc"
#include "res://world/vaderland_haze.gdshaderinc"

uniform int layer = 0;
uniform bool headwater_join = false;
uniform float scenery_time = 0.0;
uniform float channel_half_width_m = 23.0;
uniform float wake_length_m = 62.1;
uniform int particles_per_fall = 576;
uniform int spray_start = 408;

varying vec3 site;
varying vec3 terrain_normal;
varying float water_aeration;
varying float water_entry;
varying float water_grade;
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
	if (footprint >= 1.16) {
		return 0.5;
	}
	return mix(noise2(point), 0.5, smoothstep(0.34, 1.16, footprint));
}

float water_noise(vec2 point) {
	return 0.52 * filtered_noise(point) + 0.27 * filtered_noise(point * 2.07 + 23.0)
		+ 0.14 * filtered_noise(point * 4.1 + 91.0) + 0.07 * filtered_noise(point * 8.3);
}

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	terrain_normal = MODEL_NORMAL_MATRIX * NORMAL;
	water_aeration = COLOR.r;
	water_entry = COLOR.g;
	water_grade = COLOR.b;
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

void fragment() {
	vec2 uv = UV;
	vec3 sun = normalize(vec3(-0.89, 0.19, -0.46));
	vec3 rgb;
	float opacity;
	if (layer == 0) {
		float along = uv.y;
		// Only the reference survey has the upstream cirque. Other reaches
		// retain their original end treatment.
		bool feeder = headwater_join && along < 0.0;
		float cap = headwater_join ? 0.0 : max(0.0, 1.0 - along / channel_half_width_m);
		float side = min(1.0, length(vec2(uv.x, cap)));
		// Gravel lobes break up the shore below the final turn.
		if (headwater_join && along > -54.0 && along < 190.0) {
			float apron = smoothstep(-54.0, -28.0, along) * (1.0 - smoothstep(88.0, 190.0, along));
			float gravel = water_noise(vec2(uv.x * 3.0, along * 0.069));
			side += apron * smoothstep(0.42, 0.92, side) * (0.038 + 0.25 * smoothstep(0.34, 0.79, gravel));
		}
		float bank_edge = 0.78 + 0.13 * water_noise(vec2(uv.x * 6.0, along * 0.09));
		float cover = 1.0 - smoothstep(bank_edge, 1.0, side);
		// Road v33 wetChannel. Sample both current speeds in route metres, then
		// blend their amplitudes so a change of slope cannot split the phase.
		float slope = feeder ? water_grade : 1.0 - abs(normalize(terrain_normal).y);
		float chute = smoothstep(0.04, 0.55, slope);
		float fall = smoothstep(0.30, 0.75, slope);
		float breakers = water_noise(vec2(uv.x * 8.0, (along - scenery_time * 2.0) * 0.11));
		float foam = smoothstep(0.68, 0.82, breakers) * (0.24 + 0.5 * side);
		vec2 r1 = vec2(uv.x * 3.1, along * 0.21);
		vec2 r2 = vec2(uv.x * 7.3 + 1.7, along * 0.47);
		float w1 = water_noise(r1 - vec2(0.0, scenery_time * 0.63));
		float w2 = water_noise(r2 - vec2(0.0, scenery_time * 2.35));
		float sheet = 0.0;
		// The draped mesh has one normal per face. Skip the additional layers
		// on the long, shallow reaches above and below the two drops.
		if (chute > 0.0 && !feeder) {
			float strands = water_noise(vec2(uv.x * 23.0 + sin(along * 0.042) * 0.5, (along - scenery_time * 8.0) * 0.095));
			foam += smoothstep(0.27, 0.76, strands) * chute;
			w1 = mix(w1, water_noise(r1 - vec2(0.0, scenery_time * 2.94)), fall);
			w2 = mix(w2, water_noise(r2 - vec2(0.0, scenery_time * 10.34)), fall);
			sheet = fall * smoothstep(0.35, 0.70, water_noise(vec2(uv.x * 8.0 + 0.23 * w2, (along - scenery_time * 17.0) * 0.22)));
		}
		if (feeder) {
			// The terrain grade drives white water. Stone shelves split the
			// current into several strands that rejoin below each ledge.
			float upstream = mix(1.0, smoothstep(0.0, 24.0, -along), water_entry);
			float bed = water_noise(vec2(uv.x * 3.3, along * 0.056));
			float seam = uv.x * 6.0 + 3.7 * (bed - 0.5);
			float ribs = water_noise(vec2(seam, along * 0.033));
			float ledges = water_noise(vec2(uv.x * 2.5, along * 0.24 + 1.45 * bed));
			float sheets = water_noise(vec2(seam * 2.6, (along - scenery_time * 13.2) * 0.143));
			float spray = filtered_noise(vec2(seam * 4.7, (along - scenery_time * 9.0) * 0.74));
			float rapids = smoothstep(0.001, 0.23, slope);
			float wake = (1.0 - smoothstep(5.0, 42.0, abs(along + 49.0))) * water_entry;
			float channel = 0.49 + 0.95 * (bed - 0.5) + 0.85 * (ribs - 0.5)
				+ 0.51 * (ledges - 0.5) - 0.46 * side * side;
			float broken = smoothstep(0.22, 0.48, channel);
			float white = smoothstep(0.18, 0.80, sheets * 0.68 + spray * 0.32);
			float impact = smoothstep(0.46, 0.74, ledges);
			float torrent = 0.045 + 0.49 * white + 0.53 * impact + 0.31 * (ribs - 0.5);
			foam = mix(foam, torrent, upstream * rapids) + wake * (0.07 + 0.44 * white + 0.18 * impact);
			sheet = mix(sheet, 0.57 * white + 0.35 * impact, upstream * rapids);
			float mask = mix(0.04, 1.0, broken) * (1.0 - smoothstep(0.58, 1.0, side + 0.76 * (0.5 - bed)));
			cover *= water_aeration * mix(1.0, mask, upstream * (0.39 + 0.61 * rapids));
		}
		vec3 ripple = normalize(vec3((w1 - 0.5) * 0.22 + (w2 - 0.5) * 0.12, 1.0, -(w2 - 0.5) * 0.16));
		vec3 eye = normalize(CAMERA_POSITION_WORLD - site);
		vec3 ray = reflect(-eye, ripple);
		float fresnel = pow(1.0 - clamp(dot(ripple, eye), 0.0, 1.0), 4.0);
		vec3 body = mix(vec3(0.006, 0.030, 0.036), vec3(0.020, 0.090, 0.092), side * side);
		vec3 sky = reflected_sky(ray) * vec3(0.50, 0.62, 0.72);
		vec3 surface = mix(body, sky, 0.10 + 0.55 * fresnel);
		surface += vec3(1.0, 0.86, 0.62) * pow(max(dot(ray, sun), 0.0), 180.0) * 1.6 * (1.0 - night_amount);
		float bank_foam = smoothstep(0.80, 0.97, side) * smoothstep(0.45, 0.70, w2);
		float churn = clamp(foam * mix(0.8, 0.46, fall) + sheet * 0.40 + bank_foam * 0.7, 0.0, 1.0);
		vec3 suds = mix(vec3(0.30, 0.44, 0.47), vec3(0.86, 0.92, 0.90), w1) * mix(1.0, 0.78, fall);
		rgb = mix(surface, suds, churn) * mix(1.0, 0.36, night_amount);
		opacity = cover;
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
		float entry = smoothstep(-1.0, 2.5, fallen) * smoothstep(0.0, 1.0, water_entry);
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
