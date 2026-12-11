shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

#include "res://world/vaderland_haze.gdshaderinc"
#include "res://world/vaderland_city_density.gdshaderinc"
#include "res://world/vaderland_photo_sky.gdshaderinc"

// The surveyed walls use the metre UVs and parcel data from market.js.
// The photographed maps retain the browser renderer's colour space and atlas layout.
uniform sampler2D offices : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D lounge : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D shops : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D street_fronts : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D court_rooms : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D metal : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D slate : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ceramic : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D reflection_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D reflection_night : source_color, filter_linear_mipmap, repeat_enable;

// Simulation scenery time keeps recorded views repeatable.
uniform float scenery_clock = 0.0;

uniform vec3 sun_direction = vec3(-0.873, 0.186, -0.451);

varying flat vec4 facade;
varying flat vec4 building_envelope;
varying vec3 site;
varying vec3 survey_normal;

void vertex() {
	facade = CUSTOM0;
	building_envelope = CUSTOM1;
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	survey_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

float room_hash(vec2 cell) {
	vec3 p = fract(vec3(cell.xyx) * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float room_activity(vec2 cell, float selector, float building_seed) {
	// Only some tenancies change, at independent intervals with long fades.
	if (selector < 0.80) {
		return 1.0;
	}
	vec2 key = cell + vec2(building_seed * 127.0, building_seed * 211.0);
	float phase = room_hash(key + vec2(17.0, 43.0));
	float interval = mix(38.0, 104.0, phase);
	float clock = scenery_clock / interval + phase * 7.0;
	float turn = floor(clock);
	float prior = room_hash(key + vec2(turn, turn * 0.61));
	float next = room_hash(key + vec2(turn + 1.0, (turn + 1.0) * 0.61));
	return mix(0.66, 1.10, mix(prior, next, smoothstep(0.82, 0.97, fract(clock))));
}

float ribbon(float coordinate, float period, float width) {
	float distance_to_line = abs(fract(coordinate / period + 0.5) - 0.5) * period;
	float footprint = max(fwidth(coordinate) * 0.63, 0.015);
	return (1.0 - smoothstep(max(width - footprint, 0.0), width + footprint, distance_to_line))
		* min(1.0, width / footprint) * (1.0 - smoothstep(period * 0.40, period, footprint));
}

float pane_distance(vec2 coordinate, vec2 low, vec2 high, vec2 pitch) {
	vec2 edges = min(coordinate - low, high - coordinate) * pitch;
	return min(edges.x, edges.y);
}

// Three.js flips these photographs on upload. Convert its atlas coordinates to Godot UVs.
vec3 sample_atlas(sampler2D image, vec2 uv, vec2 dx, vec2 dy) {
	return textureGrad(image, vec2(uv.x, 1.0 - uv.y),
		vec2(dx.x, -dx.y), vec2(dy.x, -dy.y)).rgb;
}

vec3 sample_tiled(sampler2D image, vec2 uv) {
	return texture(image, vec2(uv.x, 1.0 - uv.y)).rgb;
}

vec3 sample_probe(sampler2D image, vec2 uv, vec2 dx, vec2 dy) {
	return textureGrad(image, vec2(uv.x, 1.0 - uv.y),
		vec2(dx.x, -dx.y), vec2(dy.x, -dy.y)).rgb;
}

vec3 reflected_city(vec3 ray) {
	float azimuth = atan(-ray.z, ray.x) / TAU;
	float elevation = asin(clamp(ray.y, -1.0, 1.0)) / PI;
	vec2 uv = vec2(azimuth + 0.5, elevation + 0.5);
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	dx.x -= round(dx.x);
	dy.x -= round(dy.x);
	vec3 buildings = mix(sample_probe(reflection_day, uv, dx, dy),
		sample_probe(reflection_night, uv, dx, dy), night_amount);
	vec3 sky = vtx_sample_photo_sky(vec3(ray.x, -ray.z, ray.y));
	float amount = (1.0 - smoothstep(0.12, 0.75, ray.y)) * (1.0 - 0.77 * smoothstep(100.0, 280.0, site.y));
	return mix(sky, buildings, amount * 0.90);
}

vec3 avenue_surface(vec2 wall, vec3 normal, vec3 view, float fresnel, vec3 reflection) {
	int kind = int(facade.x + 0.5);
	float seed = floor(facade.z * 4095.0 + 0.5) / 4095.0;
	float top = facade.w;
	float u = wall.x;
	float height = wall.y;
	vec2 survey = vec2(site.x, -site.z);
	float direct = max(dot(normal, sun_direction), 0.0);
	float nightfall = smoothstep(0.01, 0.91, night_amount);
	float district = 1.0 - smoothstep(370.0, 1240.0, distance(survey, vec2(-200.0, 2210.0)));
	float court = 1.0 - smoothstep(210.0, 440.0, length((survey - vec2(28.0, 2356.0)) * vec2(1.24, 0.93)));
	float parcel = fract(seed * 13.91);
	vec3 enamel = parcel < 0.20 ? vec3(0.26, 0.120, 0.064) : parcel < 0.38 ? vec3(0.113, 0.239, 0.204) :
		parcel < 0.59 ? vec3(0.080, 0.136, 0.216) : parcel < 0.83 ? vec3(0.262, 0.250, 0.207) : vec3(0.219, 0.125, 0.147);
	bool roof = normal.y > 0.70 || kind == 6;
	bool shop = kind == 0;
	bool tower = kind == 5;
	bool residence = kind == 1 || kind == 3;
	bool brick = kind == 3 || (kind == 1 && seed < 0.53);
	vec3 graphite = mix(vec3(0.029, 0.046, 0.070), vec3(0.064, 0.106, 0.117), seed);
	vec3 copper = mix(vec3(0.18, 0.083, 0.042), vec3(0.38, 0.205, 0.105), seed);
	vec3 body = brick ? mix(vec3(0.185, 0.052, 0.034), vec3(0.28, 0.118, 0.065), seed) :
		residence ? mix(vec3(0.115, 0.078, 0.067), vec3(0.26, 0.24, 0.178), seed) :
		seed < 0.30 ? copper : seed < 0.75 ? graphite : vec3(0.155, 0.178, 0.185);
	vec3 light = mix(vec3(0.31, 0.38, 0.50) + vec3(0.92, 0.74, 0.54) * direct,
		vec3(0.052, 0.080, 0.132) + vec3(0.055, 0.073, 0.105) * max(0.0, -normal.z * 0.47 + 0.4), nightfall);
	body = mix(body, enamel, district * mix(0.30, 0.76, step(0.38, seed)));
	vec3 stone = sample_tiled(slate, (roof ? survey : wall) / 2.8);
	float stone_grain = dot(stone, vec3(0.30, 0.55, 0.15));
	float metal_grain = sample_tiled(metal, wall * vec2(0.39, 0.45)).r;
	if (kind == 8) {
		return vec3(0.095, 0.063, 0.038) * (0.81 + 0.52 * stone_grain) * 0.70;
	}
	if (kind == 9) {
		vec3 fabric = mix(vec3(0.035, 0.24, 0.28), vec3(0.48, 0.16, 0.054), step(0.5, seed));
		return fabric * (0.41 + 0.30 * direct) + reflection * 0.12;
	}
	if (kind == 10) {
		return vec3(0.026, 0.038, 0.040) + metal_grain * 0.19;
	}
	if (roof || kind == 7) {
		vec2 sheet = roof ? survey : wall;
		float seams = max(ribbon(sheet.x, 4.25, 0.035), ribbon(sheet.y, 7.0, 0.039));
		vec3 cover = mix(graphite * 1.9, copper * 0.81, step(0.82, seed));
		cover = mix(cover, enamel, 0.15 + 0.22 * district);
		vec3 folded_sheet = cover * (0.69 + stone * 0.92) * (1.0 - seams * 0.47) * light;
		return folded_sheet + reflection * (0.07 + 0.30 * fresnel)
			+ cover * vec3(0.10, 0.14, 0.24) * nightfall;
	}

	float floor_height = shop ? 7.85 : tower ? 3.72 : 3.48;
	float bay_width = shop ? 3.34 : tower ? mix(2.55, 3.78, seed) : residence ? mix(3.05, 4.15, seed) : 4.34;
	float perimeter = building_envelope.z;
	float columns = max(1.0, round(perimeter / bay_width));
	if (perimeter >= 4.0) {
		bay_width = perimeter / columns;
	}
	vec2 pitch = vec2(bay_width, floor_height);
	vec2 bays = vec2(u + seed * 13.0, height - (shop ? 0.0 : 7.85)) / pitch;
	vec2 cell = floor(bays);
	if (perimeter >= 4.0) {
		// Corner-spanning survey UVs use the same bay and room at their seam.
		cell.x = mod(cell.x, columns);
	}
	vec2 pattern = fract(bays);
	float phase = floor(seed * 701.0);
	float bank = room_hash(vec2(floor((cell.x + phase) / 3.0), cell.y) + vec2(phase, 13.0));
	float room = room_hash(cell + vec2(13.2 + phase, phase * 0.73 + 19.0));
	float floors = room_hash(vec2(floor(cell.x / 5.0), floor(cell.y / 3.0)) + vec2(phase, 8.3));
	float pier = (tower ? 0.049 : shop ? 0.061 : brick ? 0.19 : residence ? 0.141 : 0.086)
		+ step(0.94, room) * float(residence) * 0.13;
	vec2 low = vec2(pier, tower ? 0.13 : shop ? 0.11 : residence ? 0.23 : 0.17);
	vec2 high = vec2(1.0 - pier, tower ? 0.96 : shop ? 0.88 : residence ? 0.85 : 0.91);
	float footprint = max(fwidth(u), fwidth(height));
	vec2 wall_dx = dFdx(wall);
	vec2 wall_dy = dFdy(wall);
	float aa = clamp(footprint * 0.68, 0.018, 0.70);
	float close_detail = 1.0 - smoothstep(0.86, 2.25, footprint);
	float edge = pane_distance(pattern, low, high, pitch);
	float finished_floor = (cell.y + high.y) * floor_height + (shop ? 0.0 : 7.85);
	float lintel = top - (shop ? 0.12 : 0.34);
	float full_bay = step(0.0, cell.y) * step(finished_floor, lintel);
	float pane = mix((high.x - low.x) * (high.y - low.y), smoothstep(-aa, aa, edge) * full_bay, close_detail);
	float depth = shop ? 0.28 : tower ? 0.12 : brick ? 0.32 : 0.23;
	vec3 tangent = normalize(vec3(normal.z, 0.00001, -normal.x));
	vec2 parallax = vec2(dot(view, tangent), view.y);
	vec2 recessed = pattern - parallax * depth / (max(0.20, dot(view, normal)) * pitch);
	float reveal = smoothstep(-aa, aa, pane_distance(recessed, low, high, pitch));
	vec2 inside = clamp((recessed - low) / (high - low), vec2(0.009), vec2(0.991));
	vec2 dx = dFdx(bays) / (high - low);
	vec2 dy = dFdy(bays) / (high - low);
	// Keep photographed colour at a distance using lower mip levels, with stable
	// repeated wall coordinates instead of a different photograph for every tiny bay.
	vec3 distant_room = vec3(0.18, 0.15, 0.12);
	if (close_detail < 1.0) {
		vec2 repeat_size = vec2(22.4, 28.96);
		vec2 uv = wall / repeat_size;
		distant_room = sample_atlas(offices, fract(uv + seed), wall_dx / repeat_size, wall_dy / repeat_size);
	}
	vec3 interior = distant_room;
	if (close_detail > 0.0) {
		if (shop) {
			float venue = 1.0 - smoothstep(100.0, 152.0, length((survey - vec2(63.0, 2370.0)) * vec2(1.45, 1.0)));
			if (venue > 0.001) {
				float column = cell.x + phase;
				float tenant = mod(floor(column * 0.5) + floor(seed * 715.0) + cell.y + facade.y, 4.0);
				vec2 tile = 0.5 * vec2(mod(tenant, 2.0), 1.0 - floor(tenant * 0.5));
				vec2 room_uv = vec2((mod(column, 2.0) + inside.x) * 0.5, inside.y);
				room_uv = clamp(room_uv + 0.068 * vec2(-parallax.x, parallax.y), vec2(0.02), vec2(0.98));
				interior = sample_atlas(court_rooms, tile + 0.014 + room_uv * 0.472,
					dx * vec2(0.236, 0.472), dy * vec2(0.236, 0.472));
			}
			if (venue < 0.999) {
				float slot = mod(facade.y + floor(seed * 17.0), 2.0);
				vec2 uv = vec2(u / 16.7 + seed, height / 7.85) + parallax * 0.014;
				vec2 tile = vec2(slot, 1.0) * 0.5;
				vec2 grad_x = wall_dx / vec2(16.7, 7.85) * 0.488;
				vec2 grad_y = wall_dy / vec2(16.7, 7.85) * 0.488;
				vec3 shop_photo = sample_atlas(street_fronts, tile + 0.006 + fract(uv) * 0.488, grad_x, grad_y);
				interior = mix(shop_photo, interior, venue);
			}
		} else if (residence) {
			vec2 scale = vec2(0.109, 0.68);
			vec2 uv = vec2(fract(cell.x * 0.139 + phase * 0.083), 0.14) + inside * scale;
			interior = sample_atlas(lounge, uv, dx * scale, dy * scale);
		} else {
			vec2 scale = vec2(4.0, 7.0);
			vec2 tile = floor(vec2(bank, room) * scale);
			interior = sample_atlas(offices, (tile + 0.05 + 0.90 * inside) / scale, dx * 0.90 / scale, dy * 0.90 / scale);
		}
		interior = mix(distant_room, interior, close_detail);
	}

	float exposure = 0.61 * bank + 0.25 * room + 0.14 * floors;
	float occupied = smoothstep(0.39, 0.66, exposure);
	float closed = step(0.64 - 0.10 * night_amount * night_amount, fract(seed * 7.31 + 0.17));
	float level = shop ? mix(0.070, 1.10, smoothstep(0.18, 0.70, bank)) :
		mix(0.002, 0.11 + 1.08 * room, occupied * occupied) * mix(1.0, 0.22, closed);
	level *= mix(0.59, 1.48, floors);
	if (!shop && close_detail > 0.35) {
		level *= room_activity(cell, room, seed);
	}
	if (tower) {
		level *= 1.0 + 1.05 * smoothstep(0.59, 0.84, exposure);
	}
	vec3 amber = mix(vec3(1.14, 0.48, 0.17), vec3(1.28, 0.79, 0.43), room);
	vec3 neutral = mix(vec3(0.63, 0.85, 1.17), vec3(1.02, 0.98, 0.86), room);
	vec3 lamp = shop || residence ? mix(amber, neutral, smoothstep(0.67, 0.94, bank)) :
		mix(neutral, amber, smoothstep(0.45, 0.73, bank + seed * 0.10));
	float ceiling = exp(-pow(abs((inside.y - 0.88) / 0.13), 2.0)) * close_detail;
	vec3 glow = (interior * 1.85 + vec3(0.038, 0.031, 0.020) + ceiling * 0.20) * lamp * level;
	vec3 glass_tint = seed < 0.24 ? vec3(0.35, 0.57, 0.58) : seed < 0.69 ? vec3(0.35, 0.50, 0.70) : vec3(0.67, 0.55, 0.45);
	vec3 glazing = vec3(0.002, 0.004, 0.008) + reflection * glass_tint * (0.30 + 0.57 * fresnel);
	if (tower) {
		glazing *= vec3(0.63, 0.73, 0.86);
	}
	glazing += glow * mix(0.33, 2.10, nightfall) * mix(0.30, 1.0, reveal) * (1.0 - 0.55 * fresnel);
	if (shop) {
		glazing += interior * (0.33 + 0.43 * direct);
	}
	float joint = 0.0;
	if (brick) {
		float course = floor(height / 0.19);
		joint = max(ribbon(u + mod(course, 2.0) * 0.24, 0.48, 0.024), ribbon(height, 0.19, 0.018));
	}
	vec3 opaque = body * (0.70 + 0.42 * stone + 0.22 * metal_grain) * light * (1.0 - 0.30 * joint);
	opaque += body * vec3(0.13, 0.11, 0.14) * (0.58 + stone_grain * 0.42);
	float sill = ribbon(height - 7.85, floor_height, 0.076);
	float upright = ribbon(u + seed * 13.0, bay_width * (tower ? 3.0 : 4.0), tower ? 0.105 : 0.14);
	float band = ribbon(height - 7.85, floor_height * (tower ? 5.0 : 3.0), tower ? 0.23 : 0.14);
	opaque = mix(opaque, (graphite * 0.55 + reflection * 0.075) * light + copper * 0.31 * direct, upright * 0.86);
	opaque += vec3(0.097, 0.082, 0.069) * sill * (0.48 + 0.52 * max(0.0, normal.x));
	opaque += enamel * district * (0.11 + 0.23 * direct) * band;
	opaque *= 1.0 - 0.45 * (1.0 - smoothstep(0.0, depth + 0.10, -edge)) * (1.0 - pane);
	opaque += lamp * level * exp(-max(0.0, -edge) / 0.13) * nightfall * 0.12 * (1.0 - pane);
	vec3 surface = mix(opaque, glazing / (1.0 + max(0.0, max(glazing.r, max(glazing.g, glazing.b)) - 0.24) * 0.47), pane);
	float belt = height - (shop ? 6.63 : top - 0.78);
	float width = tower ? 18.4 : 32.0;
	float spine = abs(fract((u + seed * 4.0) / width + 0.5) - 0.5) * width;
	float breaks = smoothstep(0.09, 0.19, fract((u + phase) / 7.2));
	vec3 hue = shop ? mix(vec3(1.50, 0.56, 0.12), vec3(0.06, 0.98, 1.35), step(0.73, seed)) :
		mix(vec3(0.085, 1.02, 1.56), vec3(1.54, 0.52, 0.105), step(0.48, seed));
	float belt_light = exp(-abs(belt) * 3.8) * 0.20 + exp(-abs(belt) * 24.0) * breaks * 0.89;
	float spine_fade = smoothstep(9.0, 17.0, height) * (1.0 - smoothstep(top - 4.0, top - 0.48, height));
	float spine_light = (exp(-spine * 22.0) * 0.86 + exp(-spine * 3.0) * 0.114) * spine_fade * float(tower);
	surface += hue * court * nightfall * (belt_light + spine_light);
	if (!shop) {
		surface += mix(copper, vec3(0.085, 0.32, 0.36), step(0.81, seed))
			* (1.0 - smoothstep(0.08, 0.29 + aa, abs(height - top + 0.57))) * (0.27 + 0.44 * nightfall);
	}
	if (tower && top > 60.0 && seed > 0.40) {
		float crown = top - 3.1 - 2.0 * floor(seed * 3.0);
		vec3 signal = seed < 0.49 ? vec3(1.65, 0.53, 0.095) : seed < 0.73 ? vec3(0.53, 0.24, 1.27) : vec3(0.97, 0.19, 0.43);
		surface += signal * night_amount * night_amount * 1.51 * exp(-abs(height - crown) * 2.7);
	}
	return surface;
}

// The fixed civic towers and gold fins use the surveyed finishes in Road's district.js.
vec3 civic_tower_finish(vec3 normal, vec3 view, vec3 tint, float axis, float height, float direct) {
	vec3 ray = reflect(-view, normal);
	vec3 sky = vtx_sample_photo_sky(vec3(ray.x, -ray.z, ray.y));
	float fresnel = pow(1.0 - abs(dot(normal, view)), 3.0);
	if (abs(normal.y) > 0.74) {
		return (tint * (0.41 + 0.60 * direct) + sky * 0.22) * mix(1.0, 0.76, night_amount);
	}
	vec2 cell = floor(vec2(axis / 2.35, height / 3.62));
	float room = room_hash(cell + vec2(67.0, 41.0));
	float bank = room_hash(floor(cell / vec2(3.0, 2.0)));
	vec3 lamp = mix(vec3(0.67, 0.84, 1.0), vec3(1.0, 0.72, 0.47), bank);
	float occupancy = smoothstep(0.32, 0.83, room * 0.50 + bank * 0.67);
	float parallax = dot(view, vec3(-normal.z, 0.0, normal.x)) * 0.026;
	vec3 interior = sample_tiled(lounge, vec2(axis / 18.0 + parallax, fract(height / 10.86)));
	vec3 glass = sky * (0.33 + 0.41 * fresnel) + tint * 0.27
		+ interior * (0.18 + 0.61 * smoothstep(0.56, 0.93, room)) * vec3(1.25, 0.85, 0.51);
	vec3 office = sample_tiled(offices, vec2(axis / 22.4, height / 28.96));
	glass = mix(glass, office * (1.20 + 0.43 * direct) + sky * (0.10 + 0.19 * fresnel), 0.89);
	glass = mix(glass, glass * lamp * (0.19 + occupancy * 2.65) + sky * 0.14, night_amount);
	float floors = ribbon(height, 3.62, 0.15);
	float mullions = ribbon(axis, 2.35, 0.068);
	float fins = ribbon(axis, 9.4, 0.12);
	vec3 finish = mix(glass, vec3(0.035, 0.042, 0.055), max(mullions, floors) * 0.63);
	finish = mix(finish, vec3(0.36, 0.29, 0.21) * (0.60 + 0.68 * direct), fins);
	vec3 ceramic_tile = sample_tiled(ceramic, vec2(axis, height) / 2.8);
	finish = mix(finish, ceramic_tile * (0.46 + 0.70 * direct) * mix(1.0, 0.29, night_amount),
		max(fins * 0.68, floors * 0.36));
	finish += vec3(0.83, 0.39, 0.095) * ribbon(height, 28.96, 0.104) * (0.35 + 0.60 * direct);
	return finish * mix(1.0, 0.76, night_amount);
}

vec3 landmark_surface(vec3 normal, vec3 view, float fresnel, vec3 reflection, vec3 tint) {
	int kind = int(facade.x + 0.5);
	float direct = max(dot(normal, sun_direction), 0.0);
	float axis = abs(normal.x) > abs(normal.z) ? -site.z : site.x;
	float height = site.y;
	if (kind == 11) {
		return civic_tower_finish(normal, view, tint, axis, height, direct);
	}
	if (kind == 22) {
		vec3 ray = reflect(-view, normal);
		vec3 sky = vtx_sample_photo_sky(vec3(ray.x, -ray.z, ray.y));
		float key = max(dot(normal, normalize(vec3(-0.40, 0.57, 0.72))), 0.0);
		float grain = sample_tiled(metal, vec2(axis, height) * 0.16).r;
		vec3 finish = tint * (0.27 + 1.07 * direct + 0.73 * key) * (0.83 + 0.18 * grain);
		finish += sky * (0.11 + 0.40 * fresnel);
		finish += vec3(0.89, 0.43, 0.16) * pow(max(dot(ray, normalize(vec3(0.84, 0.20, -0.41))), 0.0), 15.0);
		return finish * mix(1.0, 0.68, night_amount);
	}
	vec2 finish_uv = vec2(axis, height);
	if (abs(normal.y) > 0.72) {
		finish_uv = vec2(site.x, -site.z);
	}
	if (kind == 17 || kind == 18) {
		vec3 hue = kind == 17 ? vec3(1.24, 0.57, 0.18) : vec3(0.21, 0.87, 1.10);
		return tint * 0.32 + hue * (0.64 + fresnel * 0.27);
	}
	if (kind == 14 || kind == 15 || kind == 16 || kind == 19) {
		float grain = kind == 19 ? sample_tiled(slate, finish_uv / 2.8).r :
			sample_tiled(metal, finish_uv * vec2(0.32, 0.44)).r;
		vec3 finish = kind == 16 ? tint * vec3(0.61, 0.82, 1.25) : tint;
		float panels = max(ribbon(finish_uv.x, 3.2, 0.032), ribbon(finish_uv.y, 5.4, 0.043));
		vec3 reflected_tint = kind == 14 ? vec3(1.13, 0.79, 0.58) : vec3(0.65, 0.83, 1.12);
		return finish * (0.28 + 0.55 * direct) * (0.54 + grain * 0.72) * (1.0 - panels * 0.33)
			+ reflection * reflected_tint * (kind == 19 ? 0.07 : 0.14 + 0.21 * fresnel);
	}
	if (abs(normal.y) > 0.74) {
		vec3 tile = sample_tiled(ceramic, finish_uv / 4.25);
		float joints = max(ribbon(finish_uv.x, 4.25, 0.045), ribbon(finish_uv.y, 7.0, 0.044));
		return tint * vec3(0.65, 0.81, 1.10) * (0.26 + 0.35 * direct)
			* (0.68 + tile * 0.57) * (1.0 - joints * 0.32) + reflection * vec3(0.11, 0.15, 0.21);
	}
	if (kind == 12) {
		axis = -site.z * 0.76 + site.x * 0.65;
	}
	bool atrium = kind == 21;
	vec2 pitch = kind == 12 ? vec2(3.10, 4.53) : atrium ? vec2(4.15) : vec2(2.35, 3.62);
	bool has_bounds = building_envelope.y > building_envelope.x + 1.0;
	float seed = has_bounds ? building_envelope.w : facade.z;
	float first_floor = 0.0;
	float last_floor = 0.0;
	if (has_bounds) {
		float span = building_envelope.y - building_envelope.x;
		first_floor = building_envelope.x + clamp(span * 0.020, 0.25, 1.0);
		last_floor = building_envelope.y - clamp(span * 0.012, 0.29, 1.25);
		float floors = max(1.0, round((last_floor - first_floor) / pitch.y));
		pitch.y = (last_floor - first_floor) / floors;
	}
	float across = axis;
	float vertical = height - first_floor;
	vec2 cells = vec2(across, vertical) / pitch;
	vec2 room_id = floor(cells);
	vec2 room_dx = dFdx(cells);
	vec2 room_dy = dFdy(cells);
	float footprint = max(length(room_dx), length(room_dy));
	float close_photo = 1.0 - smoothstep(0.21, 0.60, footprint);
	float address = floor(seed * 371.0);
	float room = room_hash(room_id + vec2(67.0 + address, 41.0));
	float bank = room_hash(floor(room_id / vec2(3.0, 2.0)) + vec2(address, 73.0));
	float occupied = smoothstep(0.29, 0.76, room * 0.48 + bank * 0.52);
	vec3 lamp = mix(vec3(0.67, 0.85, 1.0), vec3(1.25, 0.77, 0.44), bank);
	float angle = dot(view, normalize(vec3(normal.z, 0.00001, -normal.x)));
	vec3 interior;
	if (atrium) {
		interior = sample_tiled(lounge, vec2(axis / 29.0 + angle * 0.044, height / 8.3));
	} else if (kind == 12 || kind == 20) {
		interior = sample_tiled(lounge, vec2(cells.x / 6.2 + angle * 0.034, cells.y / 3.0 - view.y * 0.046));
	} else if (kind == 13) {
		interior = sample_tiled(shops, vec2(axis / 18.0, (height - 29.4) / 10.7)) * 1.28;
	} else {
		vec2 uv = vec2(axis / 22.4, vertical / 28.96);
		interior = sample_atlas(offices, fract(uv), room_dx * pitch / vec2(22.4, 28.96),
			room_dy * pitch / vec2(22.4, 28.96));
		if (close_photo > 0.0) {
			// Choose an actual room from the existing office photograph atlas.
			vec2 atlas = vec2(4.0, 7.0);
			vec2 tile = floor(vec2(bank, room) * atlas);
			vec2 window = clamp(fract(cells) + vec2(angle, view.y) * 0.042, vec2(0.04), vec2(0.96));
			vec3 photo = sample_atlas(offices, (tile + 0.08 + window * 0.84) / atlas,
				room_dx * 0.84 / atlas, room_dy * 0.84 / atlas);
			interior = mix(interior, photo, close_photo * 0.63);
		}
	}
	float activity = close_photo > 0.35 && kind != 13 ? room_activity(room_id, room, seed) : 1.0;
	vec3 glass = vec3(0.010, 0.017, 0.030) + reflection * vec3(0.51, 0.69, 1.0) * (0.20 + 0.42 * fresnel)
		+ tint * vec3(0.12, 0.16, 0.21);
	glass += interior * lamp * (0.28 + occupied * 1.38 * activity) * (1.0 - 0.53 * fresnel);
	if (kind == 12) {
		// Parallax glazing receives coloured sky, occupied bays and the warm inner ceiling reveal.
		float ceiling = exp(-34.0 * abs(fract(cells.y) - 0.88));
		glass = vec3(0.008, 0.016, 0.029) + reflection * vec3(0.39, 0.57, 0.94) * (0.20 + 0.44 * fresnel);
		glass += interior * lamp * (0.12 + occupied * 1.16 * activity) * (1.0 - 0.62 * fresnel);
		glass += vec3(1.18, 0.66, 0.29) * occupied * ceiling * 0.16;
	} else if (atrium) {
		glass = interior * vec3(1.26, 0.91, 0.62) * (0.90 + night_amount * 0.38)
			+ reflection * vec3(0.45, 0.61, 0.96) * (0.09 + 0.27 * fresnel);
	}
	float frame = max(ribbon(across, pitch.x, kind == 12 ? 0.10 : 0.068),
		ribbon(vertical, pitch.y, kind == 12 ? 0.20 : 0.15));
	float fins = ribbon(axis, pitch.x * 4.0, 0.12);
	vec3 surround = sample_tiled(ceramic, vec2(axis, height) / 2.8) * (0.28 + 0.41 * direct);
	vec3 frame_finish = (atrium ? vec3(0.028, 0.041, 0.053) : vec3(0.035, 0.042, 0.055))
		+ surround * vec3(0.46, 0.33, 0.26);
	glass = mix(glass, frame_finish, frame * 0.86);
	glass = mix(glass, surround * vec3(1.08, 0.91, 0.75) + reflection * 0.10, fins * 0.70);
	glass += lamp * ribbon(vertical, pitch.y * (kind == 12 ? 3.0 : 8.0), 0.104) * 0.26;
	if (has_bounds) {
		// Glazing stops at the structural apron and eave even on sloping panels.
		float edge_aa = clamp(fwidth(height) * 0.63, 0.035, 0.65);
		float sky_band = smoothstep(-edge_aa, edge_aa, min(height - first_floor, last_floor - height));
		vec3 solid = tint * vec3(0.22, 0.27, 0.38) * (0.64 + surround * 0.46)
			+ reflection * vec3(0.08, 0.12, 0.18);
		glass = mix(solid, glass, sky_band);
	}
	return glass;
}

vec3 market_surface(vec2 wall, vec3 normal, vec3 view, float fresnel, vec3 reflection) {
	int kind = int(facade.x + 0.5) - 32;
	float seed = facade.z;
	float direct = max(0.0, dot(normal, sun_direction));
	bool roof = normal.y > 0.83;
	if (roof || kind > 5) {
		vec2 uv = (roof ? vec2(site.x, -site.z) : wall) / 3.1;
		vec3 stone = sample_tiled(slate, uv);
		if (kind == 10) {
			return vec3(0.026, 0.038, 0.04) + sample_tiled(metal, uv).rgb * 0.29;
		}
		if (kind == 9) {
			vec3 fabric = mix(vec3(0.035, 0.24, 0.28), vec3(0.48, 0.16, 0.054), step(0.5, seed));
			return fabric * (0.74 + 0.41 * direct) + reflection * 0.12 + vec3(0.11, 0.073, 0.032) * night_amount;
		}
		if (kind == 8) {
			return vec3(0.095, 0.063, 0.038) * (0.81 + 0.52 * stone.r);
		}
		float seam = max(ribbon(uv.x, 1.6, 0.012), ribbon(uv.y, 1.6, 0.012));
		vec3 graphite = vec3(0.055, 0.086, 0.13);
		vec3 warm_slate = vec3(0.16, 0.10, 0.066);
		vec3 cover = mix(graphite, warm_slate, smoothstep(0.46, 0.87, seed));
		return (cover + stone * vec3(0.21, 0.25, 0.34)) * (0.48 + 0.27 * direct) * (1.0 - seam * 0.33)
			+ reflection * 0.085;
	}
	bool shop = kind == 0 || (wall.y < 7.7 && kind < 5);
	float slot = shop ? mod(floor(facade.y), 2.0) : kind == 1 || kind == 3 || facade.y > 2.5 ? 3.0 : 2.0;
	vec2 repeat_size = shop ? vec2(16.7, 7.85) : vec2(17.85, 7.06);
	vec3 tangent = normalize(vec3(normal.z, 0.00001, -normal.x));
	vec2 uv = wall / repeat_size + vec2(floor(seed * 5.0) * 0.20, 0.0) + vec2(dot(view, tangent), view.y) * 0.008;
	vec2 tile = vec2(mod(slot, 2.0), 1.0 - floor(slot * 0.5)) * 0.50;
	vec3 photo = sample_atlas(street_fronts, tile + 0.006 + fract(uv) * 0.488, dFdx(uv) * 0.488, dFdy(uv) * 0.488);
	float room = room_hash(floor(wall / vec2(7.15, 3.53)) + vec2(facade.y, seed));
	vec3 lamp = mix(vec3(0.65, 0.84, 1.03), vec3(1.38, 1.02, 0.64), room);
	vec2 bay = fract(uv * vec2(5.0, 2.0));
	float opening = smoothstep(0.11, 0.18, bay.x) * (1.0 - smoothstep(0.85, 0.92, bay.x))
		* smoothstep(0.11, 0.22, bay.y) * (1.0 - smoothstep(0.83, 0.93, bay.y));
	float rooms = shop ? 0.94 : mix(0.12, 0.91, smoothstep(0.22, 0.76, room));
	float footprint = max(fwidth(wall.x), fwidth(wall.y));
	if (!shop && footprint < 1.4) {
		rooms *= room_activity(floor(wall / vec2(7.15, 3.53)), room, seed);
	}
	vec3 daylight = photo * (0.85 + 0.64 * direct) + reflection * (0.026 + fresnel * 0.105);
	vec3 evening = photo * (shop ? 0.33 : 0.17) + vec3(0.014, 0.024, 0.037)
		+ opening * (photo * (shop ? 1.78 : 1.48) * lamp * rooms + reflection * (0.14 + 0.32 * fresnel));
	vec3 finish = mix(daylight, evening, night_amount);
	float mullions = max(ribbon(wall.y, 3.53, 0.075), ribbon(wall.x, 3.57, 0.042));
	finish = mix(finish, finish * 0.63 + vec3(0.048, 0.064, 0.077), mullions * 0.68);
	if (shop) {
		finish += mix(vec3(0.88, 0.46, 0.17), vec3(0.24, 0.68, 0.73), step(0.68, seed))
			* ribbon(wall.y - 4.22, 100.0, 0.042);
	}
	return finish;
}

void fragment() {
	vec3 normal = normalize(survey_normal);
	if (!FRONT_FACING) {
		normal = -normal;
	}
	vec3 view = normalize(CAMERA_POSITION_WORLD - site);
	float fresnel = pow(1.0 - clamp(dot(normal, view), 0.0, 1.0), 4.0);
	vec3 reflection = reflected_city(reflect(-view, normal));
	vec3 surface;
	if (facade.x < 10.5) {
		surface = avenue_surface(UV, normal, view, fresnel, reflection);
	} else if (facade.x >= 32.0) {
		surface = market_surface(UV, normal, view, fresnel, reflection);
	} else {
		surface = landmark_surface(normal, view, fresnel, reflection, COLOR.rgb);
	}
	vec4 neighbouring_light = vtx_city_light_at(vec2(site.x, -site.z));
	vec3 local_temperature = mix(vec3(1.0), vec3(0.91) + neighbouring_light.rgb * 0.18,
		smoothstep(0.04, 0.65, neighbouring_light.a) * 0.66);
	surface *= local_temperature;
	ALBEDO = blue_hour ? vtx_twilight_haze(surface, site, CAMERA_POSITION_WORLD) :
		vtx_aerial_haze(surface, site, CAMERA_POSITION_WORLD, night_amount);
}
