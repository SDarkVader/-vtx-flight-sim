shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

#include "res://world/vaderland_haze.gdshaderinc"
#include "res://world/vaderland_cloud_light.gdshaderinc"
#include "res://world/vaderland_city_density.gdshaderinc"
#include "res://world/vaderland_photo_sky.gdshaderinc"
#include "res://world/vtx_building_finish.gdshaderinc"

// The surveyed walls use the metre UVs and parcel data from market.js.
// The photographed maps retain the browser renderer's colour space and atlas layout.
uniform sampler2D offices : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D lounge : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D shops : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D street_fronts : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D court_rooms : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D metal : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D alloy_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D alloy_rough : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D alloy : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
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
	if (CUSTOM0.x >= 27.0 && CUSTOM0.x < 30.0) {
		// Positive survey yaw, converted from east/north to east/south.
		float a = TAU * fract(scenery_clock / CUSTOM1.w);
		mat2 spin = mat2(vec2(cos(a), -sin(a)), vec2(sin(a), cos(a)));
		VERTEX.xz = CUSTOM1.xy + spin * (VERTEX.xz - CUSTOM1.xy);
		NORMAL.xz = spin * NORMAL.xz;
	}
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	survey_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

float room_hash(vec2 cell) {
	vec3 p = fract(vec3(cell.xyx) * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

// Road's continuous value field. Coordinates are in surveyed metres, never
// pixels, so both wear and groups of distant windows stay fixed to a facade.
float facade_noise(vec2 at) {
	vec2 base = floor(at);
	vec2 t = smoothstep(vec2(0.0), vec2(1.0), fract(at));
	return mix(mix(room_hash(base), room_hash(base + vec2(1.0, 0.0)), t.x),
		mix(room_hash(base + vec2(0.0, 1.0)), room_hash(base + 1.0), t.x), t.y);
}

// city-window-detail.js differentiates the continuous bay coordinate before
// fract(). This keeps panes from sparkling as the aircraft crosses bay edges.
float distant_weight(vec2 bays) {
	vec2 footprint = fwidth(bays);
	// Resolve a three-metre bay for as long as it has usable pixels.
	// Fixed metre thresholds hid resolved rooms in the native 4K view.
	float span = max(footprint.x, footprint.y);
	return smoothstep(.21,.82,span);
}

vec3 distant_glazing(vec2 metres, float seed, vec3 reflection, float illumination) {
	// Use overlapping tenancy groups for the unresolved component.
	vec2 scale_m = mix(vec2(9.6,13.5),vec2(28.2,6.9),fract(seed*21.7));
	vec2 tenants = metres / scale_m + seed * vec2(29.31, 17.71);
	float bank = smoothstep(.31,.74,.68*facade_noise(tenants)+.32*facade_noise(tenants*vec2(.43,2.31)+7.2));
	vec3 colour = mix(vec3(0.096, 0.109, 0.130), vec3(0.263, 0.123, 0.046),
		0.59 + 0.33 * smoothstep(0.11, 0.76, seed));
	vec3 glass = vec3(0.012, 0.019, 0.032) + reflection * vec3(0.20, 0.25, 0.36);
	return glass * (.81+.56*bank) + colour * illumination * (.035 + 1.70*bank*bank);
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

// The survey photo contains eight columns and eight complete floors. Sample
// inside the room, leaving the photographed frames to the actual surrounds.
vec3 office_bay(vec2 pick, vec2 inside, vec2 dx, vec2 dy) {
	vec2 tile = floor(pick * 8.0);
	vec2 stride = vec2(0.125, 0.120);
	vec2 aperture = stride * vec2(0.86, 0.84);
	vec2 centre = vec2(0.0, 0.04) + (tile + 0.5) * stride;
	return sample_atlas(offices, centre + (inside - 0.5) * aperture, dx * aperture, dy * aperture);
}

// Shoulder only bright glazing. Preserve the colour of the lamp and the
// furniture in front of it instead of clipping each channel to white.
vec3 lit_glass(vec3 value) {
	float peak = max(value.r, max(value.g, value.b));
	float excess = max(0.0, peak - 0.52);
	return value * ((peak - excess + excess / (1.0 + 0.32 * excess)) / max(peak, 0.00001));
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
	vec3 sky = vtx_cloud_reflection(vtx_sample_photo_sky(vec3(ray.x, -ray.z, ray.y)), site, ray, night_amount);
	float amount = (1.0 - smoothstep(0.12, 0.75, ray.y)) * (1.0 - 0.77 * smoothstep(100.0, 280.0, site.y));
	return mix(sky, buildings, amount * 0.90);
}

// The view from above is dominated by the upper surfaces of the setbacks.
// Use the original four roof finishes and run standing seams along one axis.
vec3 avenue_roof(vec2 xy, float seed, float below_top, vec3 light, float nightfall,
		vec3 reflection, float fresnel) {
	float style = fract(seed * 19.37 + 0.13);
	float phase = floor(seed * 701.0);
	vec2 deck = seed < 0.47 ? xy : xy.yx;
	vec2 grain_uv = xy / 1.85 + vec2(seed * 12.0, seed * 5.0);
	float granules = sample_tiled(slate, grain_uv).r;
	float weather = facade_noise(xy * 0.073 + phase);
	float wear = smoothstep(0.23, 0.77, facade_noise(deck * vec2(0.032, 0.069) + phase));
	float setback = smoothstep(0.40, 3.8, below_top);
	vec3 membrane = mix(vec3(0.042, 0.056, 0.076), vec3(0.098, 0.123, 0.132), seed);
	vec3 aggregate = mix(vec3(0.150, 0.122, 0.088), vec3(0.207, 0.183, 0.133), seed);
	vec3 stone = mix(vec3(0.056, 0.102, 0.087), vec3(0.091, 0.126, 0.103), seed);
	vec3 sheet = mix(vec3(0.120, 0.148, 0.167), vec3(0.183, 0.097, 0.054), step(0.86, style));
	vec3 base = style < 0.35 ? membrane : style < 0.58 ? aggregate : style < 0.74 ? stone : sheet;
	base *= mix(0.79, 1.13, wear) * mix(1.0, 0.84, setback);
	float joints = style > 0.74 ? ribbon(deck.x, 1.65 + 0.68 * seed, 0.034) : 0.0;
	vec3 roof_light = light + vec3(0.25, 0.26, 0.27) * nightfall;
	vec3 finish = base * (0.80 + 0.30 * granules + 0.23 * weather) * (1.0 - 0.26 * joints) * roof_light
		+ reflection * (0.027 + (style > 0.74 ? 0.25 : 0.088) * fresnel);
	if (facade.x == 6.0) {
		// Keep the original landing mesh. Set flush service cassettes into
		// its outboard strips and leave the landing and beacon zone clear.
		vec2 half_size = max(building_envelope.zw,vec2(1.0));
		vec2 local = (xy - vec2(building_envelope.x,-building_envelope.y));
		if (half_size.y > half_size.x) {
			half_size = half_size.yx;
			local = local.yx;
		}
		vec2 normalized = abs(local) / half_size;
		float edge = max(max(normalized.x,normalized.y),dot(normalized,vec2(0.57)));
		float perimeter = 1.0 - smoothstep(0.81,0.84,edge);
		vec2 aa = clamp(fwidth(local),vec2(0.016),vec2(0.75));
		float slot = abs(abs(local.y) - half_size.y * 0.56);
		float vent = 1.0 - smoothstep(1.23,1.23+aa.y,slot);
		vent *= 1.0 - smoothstep(0.54,0.59,normalized.x);
		float grid = max(ribbon(local.x,4.5,0.042),ribbon(local.y,2.25,0.033));
		float flange = max(ribbon(local.x,3.6,0.117),ribbon(slot-1.07,8.0,0.084));
		float screen = ribbon(local.x,0.27,0.046);
		vec3 duct = mix(vec3(0.022,0.032,0.044) + screen * vec3(0.064,0.079,0.085),
			vec3(0.24,0.29,0.32),flange);
		finish *= 1.0 - 0.42 * grid;
		finish = mix(finish,duct * roof_light + reflection * 0.055,vent);
		finish = mix(finish,vec3(0.058,0.074,0.096) * roof_light + reflection * 0.092,1.0-perimeter);
		float stripe = ribbon(edge-0.811,1.5,0.005) * (1.0-smoothstep(0.08,0.16,fwidth(edge)));
		finish += vec3(0.23,0.18,0.13) * stripe * roof_light;
	}
	return finish;
}

vec3 avenue_surface(vec2 wall, vec3 normal, vec3 view, float fresnel, vec3 reflection, float distance_sq, float density) {
	int kind = int(facade.x + 0.5);
	float seed = floor(facade.z * 4095.0 + 0.5) / 4095.0;
	float top = facade.w;
	float u = wall.x;
	float height = wall.y;
	vec2 survey = vec2(site.x, -site.z);
	float direct = max(dot(normal, sun_direction), 0.0) * (1.0 - 0.48 * vtx_cloud_path(site, sun_direction));
	float nightfall = smoothstep(0.01, 0.91, night_amount);
	float district = 1.0 - smoothstep(370.0, 1240.0, distance(survey, vec2(-200.0, 2210.0)));
	float court = 1.0 - smoothstep(210.0, 440.0, length((survey - vec2(28.0, 2356.0)) * vec2(1.24, 0.93)));
	float parcel = fract(seed * 13.91);
	vec3 enamel = parcel < 0.20 ? vec3(0.26, 0.120, 0.064) : parcel < 0.38 ? vec3(0.113, 0.239, 0.204) :
		parcel < 0.59 ? vec3(0.080, 0.136, 0.216) : parcel < 0.83 ? vec3(0.262, 0.250, 0.207) : vec3(0.219, 0.125, 0.147);
	bool roof = normal.y > 0.70 || kind == 6;
	bool shop = kind == 0;
	bool inset_shop = shop && building_envelope.z < 0.0;
	bool tower = kind == 5;
	bool residence = kind == 1 || kind == 3;
	bool brick = kind == 3 || (kind == 1 && seed < 0.53);
	vec3 graphite = mix(vec3(0.029, 0.046, 0.070), vec3(0.064, 0.106, 0.117), seed);
	vec3 copper = mix(vec3(0.18, 0.083, 0.042), vec3(0.38, 0.205, 0.105), seed);
	vec3 body = brick ? mix(vec3(0.185, 0.052, 0.034), vec3(0.28, 0.118, 0.065), seed) :
		residence ? mix(vec3(0.115, 0.078, 0.067), vec3(0.26, 0.24, 0.178), seed) :
		seed < 0.30 ? copper : seed < 0.75 ? graphite : vec3(0.155, 0.178, 0.185);
	vec3 light = mix(vec3(0.31, 0.38, 0.50) + vec3(1.18, 1.05, 0.88) * direct,
		vec3(0.052, 0.080, 0.132) + vec3(0.055, 0.073, 0.105) * max(0.0, -normal.z * 0.47 + 0.4), nightfall);
	body = mix(body, enamel, district * mix(0.30, 0.76, step(0.38, seed)));
	if (normal.y > 0.70 && kind < 7) {
		return avenue_roof(survey, seed, top - height, light, nightfall, reflection, fresnel);
	}
	vec3 stone = sample_tiled(slate, (roof ? survey : wall) / 2.8);
	float stone_grain = dot(stone, vec3(0.30, 0.55, 0.15));
	float metal_grain = sample_tiled(alloy, wall * vec2(0.39, 0.45)).r;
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

	float nominal_height = tower ? mix(3.50, 3.94, parcel) : mix(3.27, 3.77, parcel);
	float occupied_height = max(nominal_height, top - 7.85);
	float floor_count = max(1.0, floor(occupied_height / nominal_height + 0.5));
	float floor_height = shop ? 7.85 : occupied_height / floor_count;
	float bay_width = shop ? 3.34 : tower ? mix(2.53, 3.93, seed) :
		residence ? mix(3.05, 4.25, seed) : mix(3.62, 5.02, parcel);
	float perimeter = building_envelope.z;
	float columns = max(1.0, round(perimeter / bay_width));
	if (perimeter >= 4.0) {
		bay_width = perimeter / columns;
	}
	vec2 pitch = vec2(bay_width, floor_height);
	vec2 bays = vec2(u + seed * 13.0, height - (shop ? 0.0 : 7.85)) / pitch;
	float distant = distant_weight(bays);
	vec2 cell = floor(bays);
	if (perimeter >= 4.0) {
		// Corner-spanning survey UVs use the same bay and room at their seam.
		cell.x = mod(cell.x, columns);
	}
	vec2 pattern = fract(bays);
	float phase = floor(seed * 701.0);
	// Give each leasing floor an independent rhythm while retaining the
	// surveyed mullions and wrapping the cell indices at the corner.
	float lease = room_hash(vec2(cell.y, phase+37.1));
	float span_bays = 2.+floor(lease*5.);
	float bank = room_hash(vec2(floor((cell.x+floor(lease*13.))/span_bays), cell.y) + vec2(phase, 13.0));
	float room = room_hash(cell + vec2(13.2 + phase, phase * 0.73 + 19.0));
	float floors = room_hash(vec2(floor(cell.x / 5.0), floor(cell.y / 3.0)) + vec2(phase, 8.3));
	// Ward wings share a service core, lamp temperature and transfer decks.
	// Use the existing parcel and bay IDs, including around rounded corners.
	bool ward = tower && building_envelope.w > 0.5;
	float ward_view = 0.0;
	float ward_panel = 0.0;
	float ward_bank = 0.0;
	float ward_finish = 0.0;
	vec3 ward_lamp = vec3(0.0);
	if (ward) {
		float style = floor(fract(seed * 47.681 + 0.17) * 3.0);
		float width_bays = 5.0 + style * 2.0;
		float column = cell.x + floor(seed * 23.0);
		float wing = floor(column / width_bays);
		float wing_seed = room_hash(vec2(wing, phase + 31.0));
		float deck_height = 4.0 + style;
		float storey = cell.y + floor(seed * 7.0);
		ward_bank = room_hash(vec2(wing + phase, floor(storey / deck_height) + 47.0));
		float warmth = clamp((style + 0.32) / 2.60 + 0.52 * (wing_seed - 0.5) + 0.20 * (ward_bank - 0.5), 0.04, 0.96);
		ward_lamp = mix(VTX_SKY_FILL*0.61, VTX_WORK_LIGHT*1.27, warmth);
		ward_finish = clamp(0.19 + 0.25 * style + 0.29 * (wing_seed - 0.5), 0.04, 0.94);
		ward_view = smoothstep(55.0 * 55.0, 260.0 * 260.0, distance_sq);
		bool core = mod(column, width_bays) < (style == 0.0 ? 2.0 : 1.0) && wing_seed > 0.17;
		bool transfer = style > 0.5 && mod(storey, deck_height) == 0.0 && wing_seed > 0.40 && ward_bank < 0.62;
		ward_panel = float((core || transfer) && cell.y >= 1.0 && cell.y < floor_count - 1.0);
	}
	float venue = shop ? 1.0 - smoothstep(100.0, 152.0, length((survey - vec2(63.0, 2370.0)) * vec2(1.45, 1.0))) : 0.0;
	float pier = (tower ? 0.049 : shop ? mix(0.052, 0.084, venue) : brick ? 0.19 : residence ? 0.141 : 0.086)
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
	float depth = shop ? mix(0.28, 0.44, venue) : tower ? 0.12 : brick ? 0.32 : 0.23;
	if (inset_shop) {
		// Street-facing lintels and sills are already real geometry.
		depth = 0.024;
		pane = 1.0;
	}
	vec3 tangent = normalize(vec3(normal.z, 0.00001, -normal.x));
	vec2 parallax = vec2(dot(view, tangent), view.y);
	vec2 sightline = parallax / max(0.16, dot(view, normal));
	vec2 recessed = pattern - sightline * depth / pitch;
	float reveal = smoothstep(-aa, aa, pane_distance(recessed, low, high, pitch));
	vec2 inside = clamp((recessed - low) / (high - low), vec2(0.009), vec2(0.991));
	// From the glass plane, intersect the viewing ray with the three
	// possible back, jamb or soffit surfaces of this bay. Keep the image
	// continuous on a side wall and shade it as the view becomes oblique.
	vec2 portal = (high - low) * pitch;
	vec2 to_wall = mix(1.0 - inside, inside, step(vec2(0.0), sightline)) * portal;
	vec2 reach = to_wall / max(abs(sightline), vec2(0.0001));
	float room_depth = (shop ? 0.14 : mix(0.56, 1.18, bank)) * close_detail;
	float travel = min(min(reach.x, reach.y), room_depth);
	float side_wall = (1.0 - smoothstep(0.0, 0.12 + room_depth, travel)) * close_detail;
	vec2 back = inside - sightline * travel / portal;
	inside = clamp(mix(back, inside, 0.51 * side_wall), vec2(0.018), vec2(0.982));
	if (inset_shop) {
		// The inclined reveals already occlude the room. Keep the photo
		// planar and let each real pier cross it as the eye moves.
		inside = (pattern - vec2(0.057, 0.116)) / vec2(0.886,0.754);
		inside = clamp(inside * 0.935 + 0.0325 - 0.026 * parallax, vec2(0.003), vec2(0.997));
		side_wall = 0.0;
		reveal = 1.0;
	}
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
			if (venue > 0.001) {
				float column = cell.x + phase;
				float tenant = mod(floor(column * 0.5) + floor(seed * 715.0) + cell.y + facade.y, 4.0);
				vec2 tile = 0.5 * vec2(mod(tenant, 2.0), 1.0 - floor(tenant * 0.5));
				vec2 room_uv = vec2((mod(column, 2.0) + inside.x) * 0.5, inside.y);
				// The venue plate is a single level. Place the display
				// below the canopy and furnish the storey above separately.
				float floor_split = smoothstep(0.53,0.56,inside.y);
				room_uv.y = clamp(inside.y * 1.84, 0.012, 0.988);
				interior = sample_atlas(court_rooms, tile + 0.014 + room_uv * 0.472,
					dx * vec2(0.236, 0.868), dy * vec2(0.236, 0.868));
				vec2 upper = vec2(inside.x, clamp((inside.y - 0.54) * 2.17, 0.02, 0.98));
				vec3 suite = office_bay(vec2(room,bank),upper,dx * vec2(1.0,2.17),dy * vec2(1.0,2.17));
				interior = mix(interior, suite * (0.27 + 0.56 * room), floor_split);
			}
			if (venue < 0.999) {
				float slot = mod(facade.y + floor(seed * 17.0), 2.0);
				// Five adjoining bays of a single frontage. Keep the two
				// real shop floors aligned with the surveyed ground and fascia.
				vec2 uv = vec2((cell.x + inside.x) / 5.0, inside.y);
				vec2 tile = vec2(slot, 1.0) * 0.5;
				vec2 grad_x = dx * vec2(0.0976, 0.488);
				vec2 grad_y = dy * vec2(0.0976, 0.488);
				vec3 shop_photo = sample_atlas(street_fronts, tile + 0.006 + fract(uv) * 0.488, grad_x, grad_y);
				if (inset_shop ? facade.y < 1.5 : parcel < 0.56) {
					// Keep the pavement at the bottom of the photo off the wall.
					vec2 storefront = vec2(0.5, 0.505) + (fract(uv) - 0.5) * vec2(0.986, 0.842);
					shop_photo = sample_atlas(shops, storefront, dx * vec2(0.197, 0.842), dy * vec2(0.197, 0.842));
					shop_photo = mix(shop_photo, shop_photo * vec3(0.79,0.63,0.43), smoothstep(0.51,0.64,inside.y));
				}
				interior = mix(shop_photo, interior, venue);
			}
		} else {
			vec3 office = office_bay(vec2(room, bank), inside, dx, dy);
			vec2 suite_scale = vec2(0.109, 0.68);
			vec2 uv = vec2(fract(cell.x * 0.139 + phase * 0.083), 0.14) + inside * suite_scale;
			vec3 suite = sample_atlas(lounge, uv, dx * suite_scale, dy * suite_scale);
			interior = mix(office, suite, residence ? 0.57 : 0.075);
		}
		interior = mix(distant_room, interior, close_detail);
	}

	float exposure = 0.61 * bank + 0.25 * room + 0.14 * floors;
	float occupied = smoothstep(0.46, 0.71, exposure);
	float closed = step(0.64 - 0.10 * night_amount * night_amount, fract(seed * 7.31 + 0.17));
	float level = shop ? mix(0.070, 1.10, smoothstep(0.18, 0.70, bank)) :
		mix(0.002, 0.11 + 1.08 * room, occupied * occupied) * mix(1.0, 0.22, closed);
	level *= mix(0.59, 1.48, floors);
	if (!shop) level *= mix(.74,1.84,lease)*mix(.90,1.52,parcel);
	if (!shop && close_detail > 0.35) {
		level *= room_activity(cell, room, seed);
	}
	if (tower) {
		level *= 1.0 + nightfall * mix(1.05, 0.56, ward_view) * smoothstep(0.59, 0.84, exposure);
	}
	vec3 amber = VTX_WORK_LIGHT * (1.08+room*0.25);
	vec3 neutral = mix(VTX_SKY_FILL*0.68, VTX_WORK_LIGHT,0.24+room*0.58);
	vec3 lamp = shop || residence ? mix(amber, neutral, smoothstep(0.67, 0.94, bank)) :
		mix(neutral, amber, smoothstep(0.45, 0.73, bank + seed * 0.10));
	lamp = mix(lamp, vec3(0.95, 0.94, 1.0), venue);
	if (ward) {
		lamp = mix(lamp, ward_lamp, 0.37 + 0.51 * ward_view);
	}
	float ceiling = exp(-pow(abs((inside.y - 0.89) / 0.075), 2.0)) * close_detail * (1.0 - 0.89 * venue);
	float shutter = smoothstep(0.72, 0.78, room) * smoothstep(0.96, 1.0, inside.y + (room - 0.70) * 2.45);
	float blinds = shop ? 1.0 : 1.0 - 0.60 * shutter * close_detail;
	float luminance = dot(interior, vec3(0.2126, 0.7152, 0.0722));
	vec3 glow = (interior * 1.72 + vec3(0.014, 0.011, 0.008) + ceiling * (0.068 + 0.65 * luminance)) * lamp * level * blinds;
	float transmission = 1.0-vtx_glass_reflectance(dot(normal,view));
	if (!shop) {
		vec4 box = vtx_room_box((recessed-low)/(high-low),sightline*portal.y/portal,
			0.56,footprint/3.1,step(0.72,room)*occupied,bank);
		float office_light = vtx_room_luma(box,interior)*1.54;
		if (!residence && !ward) glow = mix(glow,VTX_WORK_LIGHT*office_light*level*blinds,close_detail);
		glow *= transmission;
	}
	vec3 glass_tint = seed < 0.24 ? vec3(0.35, 0.57, 0.58) : seed < 0.69 ? vec3(0.35, 0.50, 0.70) : vec3(0.67, 0.55, 0.45);
	float sky_access = smoothstep(7.85, max(20.,top*.90), height);
	float crown_light = sky_access * (1.-nightfall);
	vec3 glazing = vec3(0.002, 0.004, 0.008) + reflection * glass_tint * (.32+.58*fresnel+.28*crown_light) * (1.0-.32*nightfall);
	glazing += vec3(.053,.091,.136) * crown_light*direct*(.54+.72*parcel);
	glazing += interior * glass_tint * (0.12 + 0.13 * direct) * mix(1.0, 0.12, nightfall) * (1.0 - 0.94 * venue);
	// Upper-floor transmission has already been applied above.
	glazing += glow * (shop ? mix(.36,2.14,nightfall)*(1.-.64*fresnel) : mix(.50,2.64,nightfall));
	if (shop) {
		vec3 shop_day = interior * (0.61 + 0.36 * direct) + reflection * (0.054 + 0.15 * fresnel);
		glazing = mix(shop_day, glazing * 0.79 + interior * 0.16, nightfall);
		glazing = mix(glazing, glazing * (0.50 + 0.45 * reveal) + reflection * (0.026 + 0.091 * fresnel), venue);
	}
	// Compress the luminous photograph before mixing it with opaque reveals.
	glazing = lit_glass(glazing * (1.0 - 0.54 * side_wall));
	float joint = 0.0;
	if (brick) {
		float course = floor(height / 0.19);
		joint = max(ribbon(u + mod(course, 2.0) * 0.24, 0.48, 0.024), ribbon(height, 0.19, 0.018));
	}
	vec3 opaque = body * (0.70 + 0.42 * stone + 0.22 * metal_grain) * light * (1.0 - 0.30 * joint);
	opaque += body * vec3(0.13, 0.11, 0.14) * (0.58 + stone_grain * 0.42);
	if (!brick && !tower) {
		vec2 relief;
		opaque *= vtx_cast_panel(wall,height,stone_grain,relief)*(1.0+0.22*relief.y);
	}
	float sill = ribbon(height - 7.85, floor_height, mix(0.047, 0.119, parcel));
	float upright = ribbon(u + seed * 13.0, bay_width * (2.0 + floor(parcel * 4.0)), tower ? 0.105 : 0.14);
	float band = ribbon(height - 7.85, floor_height * (tower ? 5.0 : 3.0), tower ? 0.23 : 0.14);
	opaque = mix(opaque, (graphite * 0.55 + reflection * 0.075) * light + copper * 0.31 * direct, upright * 0.86);
	opaque += vec3(0.097, 0.082, 0.069) * sill * (0.48 + 0.52 * max(0.0, normal.x));
	opaque += enamel * district * (0.11 + 0.23 * direct) * band;
	opaque *= 1.0 - 0.55 * (1.0 - smoothstep(0.0, depth + 0.10, -edge)) * (1.0 - pane);
	float trim = exp(-abs(edge + 0.035) / max(0.030, aa * 0.65)) * close_detail;
	opaque += mix(copper * 0.27, vec3(0.041, 0.064, 0.083), float(tower)) * trim;
	opaque += lamp * level * exp(-max(0.0, -edge) / 0.13) * nightfall * 0.12 * (1.0 - pane) * (1.0 - 0.93 * venue);
	// The brushed jamb, sill lip and shadow return sit between the outer
	// face and the glass. Their widths use metres and fade before aliasing.
	vec3 finish = sample_tiled(metal, wall * vec2(0.35, 0.52));
	vec3 alloy_face = (0.032 + 1.30 * finish) * mix(vec3(0.77, 0.89, 1.03), vec3(1.22, 0.91, 0.62), parcel);
	vec3 casting = alloy_face * (light + 0.10) + reflection * (0.12 + 0.19 * fresnel);
	float edge_resolved = 1.0 - smoothstep(0.11, 0.46, footprint);
	float sill_face = 1.0 - smoothstep(0.045, 0.085 + aa, abs((pattern.y - low.y) * pitch.y + 0.070));
	float downlight = exp(-abs((pattern.y - low.y) * pitch.y + 0.16) * 5.3);
	float cap = 1.0 - smoothstep(0.10, 0.17 + aa, abs(height - (shop ? 7.51 : top - 0.40)));
	opaque *= 1.0 - 0.46 * downlight * edge_resolved;
	opaque = mix(opaque, casting * 1.18, max(sill_face * edge_resolved, cap) * 0.95);
	vec3 jamb = casting * (0.36 + 0.51 * max(sightline.y, 0.0) / (1.0 + abs(sightline.y)));
	jamb += lamp * nightfall * min(level, 1.0) * (0.038 + 0.14 * finish);
	glazing = mix(glazing, jamb, (1.0 - reveal) * close_detail);
	float transom = ribbon(height - 4.28, 7.85, 0.071);
	if (shop) {
		glazing = mix(glazing, casting * 0.49, transom);
		glazing += lamp * min(level, 0.75) * nightfall * ribbon(height - 4.16, 7.85, 0.023) * 0.70;
	}
	vec3 surface = mix(opaque, glazing, pane);
	if (!shop && distant > 0.0) {
		float illumination = nightfall * density * mix(1.0, 0.22, closed);
		vec3 far_window = distant_glazing(wall, seed, reflection, illumination);
		if (ward) {
			vec3 stack_window = reflection * vec3(0.18, 0.24, 0.35) + vec3(0.014, 0.020, 0.032);
			stack_window += ward_lamp * 0.23 * illumination * smoothstep(0.24, 0.79, ward_bank);
			far_window = mix(far_window, stack_window, ward_view * 0.41);
		}
		float area = (high.x - low.x) * (high.y - low.y);
		surface = mix(surface, mix(body * light, far_window, area), distant);
	}
	if (ward) {
		vec3 steel = mix(vec3(0.045, 0.071, 0.101), vec3(0.181, 0.101, 0.061), ward_finish);
		float fold = ribbon(u + seed * 13.0, bay_width, 0.034);
		float joint_line = ribbon(height - 7.85, floor_height, 0.055);
		vec3 core = steel * (0.77 + 0.38 * metal_grain) * (light + vec3(0.15, 0.17, 0.21) * nightfall);
		// The alloy survey was authored in wall coordinates. The colour map
		// is sRGB, while the two material channels are linear.
		vec2 sheet_uv = wall * vec2(0.39, -0.45);
		vec2 relief = texture(alloy_normal, sheet_uv).rg * 2.0 - 1.0;
		float brushed = texture(alloy_rough, sheet_uv).r;
		vec3 tangent = cross(vec3(0.0, 1.0, 0.0), normal);
		vec3 grain_normal = normalize(normal + (tangent * relief.x + vec3(0.0, relief.y, 0.0)) * 0.14);
		float glint = pow(1.0 - clamp(dot(grain_normal, view), 0.0, 1.0), 4.0);
		core += reflection * (0.14 + 0.25 * glint) * (1.14 - 0.32 * brushed) * mix(vec3(0.72, 0.87, 1.12), vec3(1.07, 0.84, 0.64), ward_finish);
		surface = mix(surface, core * (1.0 - 0.33 * fold - 0.27 * joint_line), ward_panel*(1.-distant));
	}
	float belt = height - (shop ? 6.63 : top - 0.78);
	float width = tower ? 18.4 : 32.0;
	float spine = abs(fract((u + seed * 4.0) / width + 0.5) - 0.5) * width;
	float breaks = smoothstep(0.09, 0.19, fract((u + phase) / 7.2));
	vec3 hue = mix(VTX_AMBER,VTX_WORK_LIGHT,seed);
	float belt_light = exp(-abs(belt) * 3.8) * 0.20 + exp(-abs(belt) * 24.0) * breaks * 0.89;
	float spine_fade = smoothstep(9.0, 17.0, height) * (1.0 - smoothstep(top - 4.0, top - 0.48, height));
	float spine_light = (exp(-spine * 22.0) * 0.86 + exp(-spine * 3.0) * 0.114) * spine_fade * float(tower);
	surface += hue * court * nightfall * (belt_light + spine_light);
	if (!shop) {
		float span = floor_height * (tower ? 7.0 + floor(parcel * 5.0) : 5.0 + floor(parcel * 3.0));
		float mechanical = ribbon(height - 7.85 + floor_height * floor(seed * 4.0), span, tower ? 0.39 : 0.19);
		surface = mix(surface, body * 0.56 * light + reflection * 0.09 + vec3(0.006, 0.012, 0.021), mechanical * 0.61);
		surface += mix(copper, vec3(0.085, 0.32, 0.36), step(0.81, seed))
			* (1.0 - smoothstep(0.08, 0.29 + aa, abs(height - top + 0.57))) * (0.27 + 0.44 * nightfall);
	}
	if (tower && top > 60.0 && seed > 0.40) {
		float crown = top - 3.1 - 2.0 * floor(seed * 3.0);
		vec3 signal = VTX_AMBER * (0.45+seed*0.37);
		surface += signal * night_amount * night_amount * 1.51 * exp(-abs(height - crown) * 2.7);
	}
	return surface;
}

// The fixed civic towers and gold fins use the surveyed finishes in Road's district.js.
vec3 civic_tower_finish(vec3 normal, vec3 view, vec3 tint, float axis, float height, float direct, float distance_sq) {
	vec3 ray = reflect(-view, normal);
	vec3 sky = vtx_cloud_reflection(vtx_sample_photo_sky(vec3(ray.x, -ray.z, ray.y)), site, ray, night_amount);
	float fresnel = pow(1.0 - abs(dot(normal, view)), 3.0);
	if (abs(normal.y) > 0.74) {
		return (tint * (0.41 + 0.60 * direct) + sky * 0.22) * mix(1.0, 0.76, night_amount);
	}
	vec2 bays = vec2(axis / 2.35, height / 3.62);
	float distant = distant_weight(bays);
	vec2 cell = floor(bays);
	float room = room_hash(cell + vec2(67.0, 41.0));
	float bank = room_hash(floor(cell / vec2(3.0, 2.0)));
	vec3 lamp = mix(VTX_SKY_FILL*0.62,VTX_WORK_LIGHT,0.28+0.72*bank);
	float occupancy = smoothstep(0.47, 0.84, room * 0.44 + bank * 0.56);
	float parallax = dot(view, vec3(-normal.z, 0.0, normal.x)) * 0.026;
	vec3 interior = sample_tiled(lounge, vec2(axis / 18.0 + parallax, height / 10.86));
	vec3 glass = sky * (0.33 + 0.41 * fresnel) + tint * 0.27
		+ interior * (0.18 + 0.61 * smoothstep(0.56, 0.93, room)) * vec3(1.25, 0.85, 0.51);
	vec3 office = sample_tiled(offices, vec2(axis / 22.4, height / 28.96));
	glass = mix(glass, office * (1.04 + 0.28 * direct) + sky * (0.10 + 0.19 * fresnel), 0.89);
	glass = mix(glass, glass * lamp * (0.07 + occupancy * 2.48) + sky * 0.11, night_amount);
	if (distant > 0.0) {
		vec3 far_window = distant_glazing(vec2(axis, height), building_envelope.w, sky, night_amount);
		glass = mix(glass, far_window + tint * 0.16, distant);
	}
	float floors = ribbon(height, 3.62, 0.15);
	float mullions = ribbon(axis, 2.35, 0.068);
	float fins = ribbon(axis, 9.4, 0.12);
	vec3 finish = mix(glass, vec3(0.035, 0.042, 0.055), max(mullions, floors) * 0.63);
	finish = mix(finish, vec3(0.36, 0.29, 0.21) * (0.60 + 0.68 * direct), fins);
	vec3 ceramic_tile = sample_tiled(ceramic, vec2(axis, height) / 2.8);
	finish = mix(finish, ceramic_tile * (0.46 + 0.70 * direct) * mix(1.0, 0.29, night_amount),
		max(fins * 0.68, floors * 0.36));
	finish += vec3(0.83, 0.39, 0.095) * ribbon(height, 28.96, 0.104) * (0.35 + 0.60 * direct);
	return lit_glass(finish * mix(1.0, 0.76, night_amount));
}

vec3 operations_glass(vec2 uv, vec3 normal, vec3 view, float fresnel, vec3 reflection, float direct, bool cab) {
	vec2 pitch = cab ? vec2(1.80, 4.79) : vec2(2.47, 13.28);
	vec2 point = uv * pitch;
	vec2 edge = min(point, pitch - point);
	vec2 footprint = clamp(fwidth(point) * 0.73, vec2(0.009), vec2(0.76));
	float leaf = facade.y;
	float bank = room_hash(vec2(floor(leaf / 3.0), 59.0));
	float pane = room_hash(vec2(leaf, 71.0));
	float use = smoothstep(0.25, 0.82, bank * 0.73 + pane * 0.27);
	vec3 tangent = normalize(vec3(normal.z, 0.0, -normal.x));
	vec2 slope = vec2(dot(view, tangent), view.y) / max(0.24, dot(normal, view));
	vec2 angle = clamp(slope * vec2(0.11, 0.051), vec2(-0.17), vec2(0.17));
	// The observed edge is a real reveal. Sample beyond the glass only,
	// so no orange lounge panorama is projected onto the piers or roof.
	vec2 q = clamp(uv - angle, vec2(0.02), vec2(0.98));
	vec2 du = dFdx(uv);
	vec2 dv = dFdy(uv);
	vec2 scene = vec2((leaf + q.x) / 9.0, 0.063 + q.y * 0.87);
	vec3 room = sample_atlas(lounge, scene, du * vec2(0.111,0.87), dv * vec2(0.111,0.87));
	if (cab) {
		vec4 box = vtx_room_box(uv,slope*pitch.y/pitch,0.52,max(length(du),length(dv)),step(0.64,pane),bank);
		room = vec3(vtx_room_luma(box,office_bay(vec2(pane,bank),box.xy,du,dv)));
	}
	vec3 ray = reflect(-view, normal);
	vec3 sky = vtx_cloud_reflection(vtx_sample_photo_sky(vec3(ray.x, -ray.z, ray.y)), site, ray, night_amount);
	vec3 outside = mix(reflection, sky, smoothstep(-0.35, 0.17, ray.y));
	float silver = mix(0.30, 0.48, pane) + 0.43 * fresnel;
	vec3 glass = vec3(0.009, 0.026, 0.048) + outside * vec3(0.52,0.77,1.05) * silver;
	vec3 lamp = VTX_WORK_LIGHT;
	float energy = mix(0.055, 0.23, use) * mix(0.74, 3.65, night_amount);
	glass += room * lamp * energy * (1.0 - 0.72 * fresnel);
	float ceiling = ribbon(point.y - (cab ? 4.53 : 12.96), pitch.y, 0.034);
	glass += vec3(0.53,0.31,0.13) * ceiling * use * (0.28 + night_amount);
	float band = cab ? 0.0 : ribbon(point.y - 4.14, 4.83, 0.119);
	float shadow = smoothstep(0.0, 0.22 + footprint.x, edge.x)
		* smoothstep(0.0, 0.32 + footprint.y, edge.y);
	float stop = max(band, 1.0 - smoothstep(0.016, 0.054 + footprint.x, edge.x));
	vec3 frame = vec3(0.027,0.041,0.059) * (0.46 + direct) + outside * 0.12;
	return lit_glass(mix(glass * mix(0.37, 1.0, shadow), frame, stop));
}

vec3 plaza_finish(vec3 normal, vec3 reflection, float direct, bool timber) {
	vec2 plan = site.xz - building_envelope.xy;
	float height = site.y - building_envelope.z;
	bool large = facade.y > 0.5;
	float light = mix(0.47 + direct * 0.78, 0.21 + 0.13 * direct, night_amount);
	if (timber) {
		vec2 wood = large ? plan.yx : plan;
		float board = large ? 0.31 : 0.143;
		float grain = sample_tiled(metal, wood * vec2(1.93, 0.24)).r;
		float stave = 0.82 + 0.29 * room_hash(vec2(floor(wood.x / board + 0.5), 4.0));
		vec3 walnut = mix(vec3(0.16,0.055,0.022),vec3(0.44,0.20,0.075),grain);
		float gap = ribbon(wood.x, board, large ? 0.013 : 0.006);
		walnut *= stave * light * (1.0 - gap * 0.91);
		if (large && normal.y < -0.8) {
			walnut += vec3(0.91,0.44,0.12) * ribbon(wood.x,1.86,0.034) * (0.36 + 0.42 * night_amount);
		}
		return walnut + reflection * (0.025 + 0.06 * grain);
	}
	float r = length(plan);
	vec2 tiles = plan / vec2(1.65, 0.825);
	vec3 base = sample_tiled(slate, plan / 3.7) * vec3(0.86,0.84,0.78);
	float grout = max(ribbon(tiles.x,1.0,0.010), ribbon(tiles.y,1.0,0.019));
	base *= 1.0 - grout * 0.56;
	float inlay = ribbon(height - 0.12, 2.0, 0.023);
	if (large) {
		float arc = atan(plan.y,plan.x) * (16.0 / TAU);
		float dial = ribbon(arc,1.0,0.014) * smoothstep(16.8,17.0,r);
		float star = 1.0 - smoothstep(0.0, 0.12, r - max(0.0, 15.0 - 31.0 * abs(fract(arc * 0.5 + 0.5) - 0.5)));
		inlay = max(dial, max(star * 0.73, max(ribbon(r - 17.0,30.0,0.092),ribbon(r - 21.96,30.0,0.13))));
	}
	return mix(base * light, vec3(0.48,0.24,0.08) * light + reflection * 0.29, inlay);
}

// The city batch is unshaded so the measured sky and cloud probes also
// light the gunmetal. Use the same relief, metallic fraction and finish
// as the physically shaded, individually lit steel at Lantern Quarry.
vec3 city_steel(vec2 metres, vec3 normal, vec3 view, vec3 probe, float grain, float direct) {
	vec2 slope;
	float rough;
	float ao;
	vec3 albedo = vtx_gunmetal(metres,grain,slope,rough,ao);
	vec3 n = normalize(normal+cross(vec3(0.0,1.0,0.0),normal)*slope.x+vec3(0.0,slope.y,0.0));
	float metallic = 0.82;
	vec3 f0 = mix(vec3(0.04),albedo,metallic);
	vec3 f = mix(f0,vec3(1.0),pow(1.0-clamp(dot(n,view),0.0,1.0),5.0));
	float key = max(0.0,dot(reflect(-view,n),sun_direction));
	float glint = pow(key,mix(98.0,9.0,rough))*direct;
	vec3 irradiance = mix(VTX_SKY_FILL*0.51,VTX_SKY_FILL*0.13,night_amount);
	irradiance += vec3(0.92,0.84,0.72)*(direct+glint)*(1.0-night_amount);
	return ao*(albedo*irradiance*(1.0-metallic)+f*(min(probe,vec3(0.80))*(1.0-0.38*rough)+irradiance));
}

vec3 landmark_surface(vec2 uv, vec3 normal, vec3 view, float fresnel, vec3 reflection, vec3 tint, float distance_sq) {
	int kind = int(facade.x + 0.5);
	float direct = max(dot(normal, sun_direction), 0.0) * (1.0 - 0.48 * vtx_cloud_path(site, sun_direction));
	float axis = abs(normal.x) > abs(normal.z) ? -site.z : site.x;
	float height = site.y;
	if (kind == 31) {
		// Recessed plant galleries. The leading armour carries end plates
		// and paired bolts. The light is sheltered by the upper return.
		float member = facade.y;
		vec2 gauge = vec2(uv.x * max(0.1,facade.w), height);
		float grain = sample_tiled(metal, gauge * vec2(0.37,0.55)).r;
		vec3 sky = min(reflection,vec3(0.68));
		vec3 skin = city_steel(gauge,normal,view,sky,grain,direct);
		vec3 lamp = VTX_WORK_LIGHT;
		if (member == 1.0) {
			float pane = floor(gauge.x / 3.55);
			float open = smoothstep(0.28,0.72,room_hash(vec2(pane,floor(facade.z*4095.0))));
			float slats = ribbon(height,0.29,0.048);
			float stiles = ribbon(gauge.x,3.55,0.107);
			vec3 void_colour = vec3(0.009,0.014,0.024) + sky * 0.048;
			void_colour += lamp * (0.04 + night_amount * 0.28) * open * (1.0 - slats);
			return mix(void_colour,skin * 0.64,max(stiles,slats * 0.49));
		}
		if (member == 2.0) {
			vec2 edge = min(uv,1.0 - uv);
			float plate = 1.0 - smoothstep(0.082,0.092,edge.y);
			float seam = 1.0 - smoothstep(0.06,0.115,edge.x);
			float aa = clamp(fwidth(uv.x),0.01,0.25);
			float bolt = length((edge - vec2(0.22,0.042)) * vec2(1.0,5.0));
			float pin = 1.0 - smoothstep(0.034,0.059 + aa,bolt);
			skin = mix(skin,skin * 0.43,plate);
			skin += vec3(0.14,0.125,0.1) * pin * (1.0-smoothstep(0.09,0.23,aa));
			return mix(skin,skin * 0.29,seam);
		}
		if (member == 3.0) {
			return skin * 0.28;
		}
		float fringe = ribbon(uv.y - 0.37,2.0,0.069);
		float gap = ribbon(gauge.x, 4.52,0.16);
		float embedded = member == 4.0 ? fringe * (1.0-gap) : 0.0;
		return skin * (0.64 - 0.27 * gap) + lamp * embedded * (0.14 + 0.68 * night_amount);
	}
	if (kind == 30) {
		float above = height - building_envelope.x;
		float across = abs(normal.x) > abs(normal.z) ? -site.z : site.x;
		float grain = sample_tiled(metal, vec2(across * 0.66, above * 0.79)).r;
		vec3 patina = mix(vec3(0.040,0.052,0.065),vec3(0.166,0.106,0.067),smoothstep(0.98,1.04,above));
		float cut = max(ribbon(above - 1.0,1.52,0.013),ribbon(across,0.64,0.010));
		float bead = max(ribbon(above - 1.085,10.0,0.035),ribbon(above - 1.22,10.0,0.016));
		vec3 forged = patina * (0.49 + direct * 0.46) * (0.62 + 1.24 * grain);
		forged += vec3(0.34,0.20,0.087) * bead * (0.68 + direct * 0.34);
		forged += min(reflection,vec3(0.64)) * (0.048 + 0.09 * fresnel);
		return forged * (1.0 - 0.71 * cut);
	}
	if (kind == 23 || kind == 24) {
		return operations_glass(uv,normal,view,fresnel,reflection,direct,kind == 24);
	}
	if (kind == 25 || kind == 26) {
		return plaza_finish(normal,reflection,direct,kind == 25);
	}
	if (kind >= 27 && kind <= 29) {
		vec2 local = vec2(length(site.xz - building_envelope.xy), site.y - building_envelope.z);
		float grain = sample_tiled(metal, local * vec2(0.53,1.7)).r;
		float joint = ribbon(local.y, 1.04, 0.024);
		vec3 pale = kind == 27 ? vec3(1.0,0.69,0.38) : vec3(0.70,0.85,1.0);
		float key = pow(max(0.0,dot(reflect(-view,normal),sun_direction)),14.0);
		vec3 finish = tint * (0.25 + 0.68 * direct) * (0.62 + grain) * (1.0 - joint * 0.46);
		finish += pale * (reflection * (0.19 + 0.48 * fresnel) + key * 0.49);
		if (kind == 29) {
			finish += vec3(0.91,0.42,0.135) * ribbon(local.y - 0.24, 1.0, 0.045) * (0.15 + night_amount);
		}
		return finish;
	}
	if (kind == 11) {
		return civic_tower_finish(normal, view, tint, axis, height, direct, distance_sq);
	}
	if (kind == 22) {
		vec3 ray = reflect(-view, normal);
		vec3 sky = vtx_cloud_reflection(vtx_sample_photo_sky(vec3(ray.x, -ray.z, ray.y)), site, ray, night_amount);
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
		vec3 hue = kind == 17 ? VTX_AMBER : VTX_SKY_FILL;
		return tint * 0.32 + hue * (0.64 + fresnel * 0.27);
	}
	if (kind == 14 || kind == 15 || kind == 16 || kind == 19) {
		float grain = kind == 19 ? sample_tiled(slate, finish_uv / 2.8).r :
			sample_tiled(metal, finish_uv * vec2(0.32, 0.44)).r;
		vec3 finish = kind == 16 ? tint * vec3(0.51, 0.62, 0.76) : tint;
		if (kind==15 || kind==16) {
			vec3 steel = city_steel(finish_uv,normal,view,reflection,grain,direct);
			float soffit = smoothstep(0.42,0.98,-normal.y)*float(kind==16);
			return steel+VTX_WORK_LIGHT*soffit*(0.028+0.053*night_amount);
		}
		if (kind==19 && abs(normal.y)<0.72) {
			vec2 slope;
			finish *= vtx_cast_panel(finish_uv,height-building_envelope.x,grain,slope)*(1.0+0.23*slope.y);
		}
		if (kind == 14) {
			finish = mix(finish, vec3(0.12,0.092,0.068), 0.46);
		}
		float panels = max(ribbon(finish_uv.x, 3.2, 0.032), ribbon(finish_uv.y, 5.4, 0.043));
		vec3 reflected_tint = kind == 14 ? vec3(1.13, 0.79, 0.58) : vec3(0.65, 0.83, 1.12);
		float brass = float(kind == 14 || kind == 16);
		float recess = brass * smoothstep(0.29, 0.97, -normal.y);
		vec3 soffit = vec3(0.106, 0.046, 0.015) * recess * (0.46 + 0.54 * night_amount) * (0.64 + grain * 0.54);
		return soffit + finish * (0.26 + 0.52 * direct) * (0.54 + grain * 0.72) * (1.0 - panels * 0.49)
			+ min(reflection,vec3(0.67)) * reflected_tint * (kind == 19 ? 0.04 : 0.051 + 0.089 * fresnel);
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
	float occupied = smoothstep(0.43, 0.74, room * 0.48 + bank * 0.52);
	vec3 lamp = mix(VTX_SKY_FILL*0.62,VTX_WORK_LIGHT*1.18,0.37+0.63*bank);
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
			vec2 window = clamp(fract(cells) - vec2(angle, view.y) * 0.115, vec2(0.04), vec2(0.96));
			vec3 photo = office_bay(vec2(room, bank), window, room_dx, room_dy);
			interior = mix(interior, photo, close_photo * 0.87);
		}
	}
	float activity = close_photo > 0.35 && kind != 13 ? room_activity(room_id, room, seed) : 1.0;
	if (kind!=13 && !atrium) {
		vec2 sight = vec2(angle,view.y)/max(0.22,abs(dot(normal,view)));
		vec4 box = vtx_room_box(fract(cells),sight*pitch.y/pitch,0.56,footprint,
			step(0.70,room)*occupied,bank);
		interior = vec3(vtx_room_luma(box,interior));
		lamp = VTX_WORK_LIGHT;
		interior *= 1.0-vtx_glass_reflectance(dot(normal,view));
	}
	vec3 glass = vec3(0.010, 0.017, 0.030) + reflection * vec3(0.51, 0.69, 1.0) * (0.20 + 0.42 * fresnel)
		+ tint * vec3(0.12, 0.16, 0.21);
	glass += interior * lamp * (mix(0.24, 0.06, night_amount) + occupied * 1.38 * activity) * (1.0 - 0.53 * fresnel);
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
	return lit_glass(glass);
}

vec3 market_surface(vec2 wall, vec3 normal, vec3 view, float fresnel, vec3 reflection, float distance_sq, float density) {
	int kind = int(facade.x + 0.5) - 32;
	float seed = facade.z;
	float direct = max(0.0, dot(normal, sun_direction)) * (1.0 - 0.48 * vtx_cloud_path(site, sun_direction));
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
	float distant = distant_weight(wall / vec2(3.57, 3.53));
	if (!shop && distant > 0.0) {
		vec3 far_window = distant_glazing(wall, seed, reflection, density * night_amount);
		finish = mix(finish, mix(photo * mix(0.17, 0.063, night_amount), far_window, 0.56), distant);
	}
	float mullions = max(ribbon(wall.y, 3.53, 0.075), ribbon(wall.x, 3.57, 0.042));
	finish = mix(finish, finish * 0.63 + vec3(0.048, 0.064, 0.077), mullions * 0.68);
	if (shop) {
		finish += mix(VTX_AMBER,VTX_WORK_LIGHT,seed)
			* ribbon(wall.y - 4.22, 100.0, 0.042);
	}
	float peak = max(finish.r, max(finish.g, finish.b));
	return finish / (1.0 + max(0.0, peak - 0.35) * (shop ? 0.94 : 0.65));
}

void fragment() {
	vec3 normal = normalize(survey_normal);
	if (!FRONT_FACING) {
		normal = -normal;
	}
	vec3 to_camera = CAMERA_POSITION_WORLD - site;
	float distance_sq = dot(to_camera, to_camera);
	vec3 view = normalize(to_camera);
	float fresnel = pow(1.0 - clamp(dot(normal, view), 0.0, 1.0), 4.0);
	vec3 reflection = reflected_city(reflect(-view, normal));
	vec4 neighbouring_light = vtx_city_light_at(vec2(site.x, -site.z));
	vec3 surface;
	if (facade.x < 10.5) {
		surface = avenue_surface(UV, normal, view, fresnel, reflection, distance_sq, neighbouring_light.a);
	} else if (facade.x >= 32.0) {
		surface = market_surface(UV, normal, view, fresnel, reflection, distance_sq, neighbouring_light.a);
	} else {
		surface = landmark_surface(UV, normal, view, fresnel, reflection, COLOR.rgb, distance_sq);
	}
	vec3 local_temperature = mix(vec3(1.0), vec3(0.91) + neighbouring_light.rgb * 0.18,
		smoothstep(0.04, 0.65, neighbouring_light.a) * 0.66);
	surface *= local_temperature;
	ALBEDO = blue_hour ? vtx_twilight_haze(surface, site, CAMERA_POSITION_WORLD) :
		vtx_aerial_haze(surface, site, CAMERA_POSITION_WORLD, night_amount);
}
