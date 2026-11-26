shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;

#include "res://world/vaderland_photo_sky.gdshaderinc"
#include "res://world/vaderland_haze.gdshaderinc"

uniform int layer = 0;
uniform float scenery_time = 0.0;

varying vec3 site;
varying vec3 terrain_normal;
varying float water_aeration;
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
	return mix(mix(sample_hash(cell), sample_hash(cell + vec2(1, 0)), f.x),
		mix(sample_hash(cell + vec2(0, 1)), sample_hash(cell + vec2(1)), f.x), f.y);
}

float water_noise(vec2 position) {
	return 0.52 * noise2(position) + 0.27 * noise2(position * 2.07 + 23.0)
		+ 0.14 * noise2(position * 4.1 + 91.0) + 0.07 * noise2(position * 8.3);
}

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	terrain_normal = MODEL_NORMAL_MATRIX * NORMAL;
	water_aeration = COLOR.r;
	mist_alpha = 0.0;
	if (layer == 3) {
		vec4 seed = INSTANCE_CUSTOM;
		float life = fract(seed.w + scenery_time * (0.05 + 0.04 * seed.z));
		float phase = seed.x * TAU;
		float strength = length(MODEL_MATRIX[0].xyz);
		float radius = (4.0 + seed.y * 28.0) * (0.35 + 0.65 * life) * strength;
		vec3 particle = MODEL_MATRIX[3].xyz + vec3(cos(phase) * radius,
			2.0 + life * (14.0 + 26.0 * seed.z) * strength, -sin(phase) * radius);
		particle.xz += vec2(0.9, -0.35) * life * 18.0;
		vec4 view = VIEW_MATRIX * vec4(particle, 1.0);
		view.xy += VERTEX.xy * (12.0 + 30.0 * life) * 0.31;
		POSITION = PROJECTION_MATRIX * view;
		site = particle;
		mist_alpha = sin(life * PI) * (0.032 + 0.046 * seed.y) * smoothstep(0.0, 0.25, life);
	} else {
		POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(site, 1.0);
	}
}

vec3 reflected_sky(vec3 r) {
	return vtx_sample_photo_sky(vec3(r.x, -r.z, r.y));
}

void fragment() {
	vec2 uv = UV;
	vec3 sun = normalize(vec3(-0.89, 0.19, -0.46));
	vec3 rgb;
	float opacity;
	if (layer == 0) {
		float side = abs(uv.x);
		float along = uv.y;
		float edge = water_noise(vec2(uv.x * 6.0, along * 0.09)) * 0.13;
		opacity = 1.0 - smoothstep(0.78 + edge, 1.0, side);
		float grade = 1.0 - abs(normalize(terrain_normal).y);
		float chutes = smoothstep(0.04, 0.55, grade);
		float strands = water_noise(vec2(uv.x * 23.0 + sin(along * 0.042) * 0.5, (along - scenery_time * 8.0) * 0.095));
		float breakers = water_noise(vec2(uv.x * 8.0, (along - scenery_time * 2.0) * 0.11));
		float foam = smoothstep(0.27, 0.76, strands) * chutes + smoothstep(0.68, 0.82, breakers) * (0.24 + 0.5 * side);

		float drop = smoothstep(0.30, 0.75, grade);
		float w1 = water_noise(vec2(uv.x * 3.1, (along - scenery_time * (3.0 + 11.0 * drop)) * 0.21));
		float w2 = water_noise(vec2(uv.x * 7.3 + 1.7, (along - scenery_time * (5.0 + 17.0 * drop)) * 0.47));
		vec3 ripple = normalize(vec3((w1 - 0.5) * 0.22 + (w2 - 0.5) * 0.12, 1.0, -(w2 - 0.5) * 0.16));
		vec3 eye = normalize(CAMERA_POSITION_WORLD - site);
		vec3 reflected_ray = reflect(-eye, ripple);
		vec3 sky = reflected_sky(reflected_ray) * vec3(0.50, 0.62, 0.72);
		vec3 deep = mix(vec3(0.006, 0.030, 0.036), vec3(0.020, 0.090, 0.092), side * side);
		float fresnel = pow(1.0 - clamp(dot(ripple, eye), 0.0, 1.0), 4.0);
		vec3 flow = mix(deep, sky, 0.10 + 0.55 * fresnel);
		flow += vec3(1.0, 0.86, 0.62) * pow(max(dot(reflected_ray, sun), 0.0), 180.0) * 1.6 * (1.0 - night_amount);
		float sheet = drop * smoothstep(0.35, 0.70, water_noise(vec2(uv.x * 31.0, (along - scenery_time * 24.0) * 0.16)));
		float bank_foam = smoothstep(0.80, 0.97, side) * smoothstep(0.45, 0.70, w2);
		float churn = clamp(foam * 0.8 + sheet + bank_foam * 0.7, 0.0, 1.0);
		rgb = mix(flow, mix(vec3(0.30, 0.44, 0.47), vec3(0.86, 0.92, 0.90), w1), churn) * mix(1.0, 0.36, night_amount);
	} else if (layer == 1) {
		vec2 outward = normalize(uv + vec2(0.0001));
		float churn = water_noise(uv * 4.3 - outward * scenery_time * 0.9) * 0.7
			+ noise2(uv * 13.0 - outward * scenery_time * 2.1) * 0.3;
		opacity = smoothstep(0.36, 0.66, churn) * (1.0 - smoothstep(0.55, 1.0, length(uv))) * 0.85;
		rgb = vec3(0.86, 0.91, 0.92) * (0.72 + 0.30 * max(dot(normalize(terrain_normal), sun), 0.0)) * mix(1.0, 0.10, night_amount);
	} else if (layer == 2) {
		float fallen = max(uv.y, 0.0);
		float speed = 3.0 + sqrt(fallen * 19.6);
		float streak = water_noise(vec2(uv.x * 17.0, (fallen - scenery_time * speed) * 0.10));
		float fine = noise2(vec2(uv.x * 61.0, (fallen - scenery_time * speed) * 0.45));
		float sheet = smoothstep(0.34, 0.78, streak * 0.82 + fine * 0.34);
		float edge = 1.0 - smoothstep(0.68 + 0.2 * water_noise(vec2(fallen * 0.06, scenery_time * 0.35)), 1.0, abs(uv.x));
		opacity = edge * (0.30 + 0.60 * sheet) * (0.72 + 0.28 * water_aeration) * smoothstep(-1.0, 2.5, uv.y);
		rgb = mix(vec3(0.50, 0.64, 0.69), vec3(0.93, 0.96, 0.97), clamp(water_aeration * 0.75 + sheet * 0.35, 0.0, 1.0))
			* (0.70 + 0.40 * max(dot(normalize(terrain_normal), sun), 0.0)) * mix(1.0, 0.11, night_amount);
	} else {
		vec2 point = uv * 2.0 - 1.0;
		float radial = 1.0 - dot(point, point);
		opacity = max(0.0, radial) * max(0.0, radial) * mist_alpha;
		rgb = mix(vec3(0.74, 0.79, 0.83), vec3(0.035, 0.042, 0.06), night_amount);
	}
	if (opacity < 0.001) {
		discard;
	}
	ALBEDO = vtx_aerial_haze(rgb, site, CAMERA_POSITION_WORLD, night_amount);
	ALPHA = opacity;
}
