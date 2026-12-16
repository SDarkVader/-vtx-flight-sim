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

// Match the two lamp lenses and enamel of meridian_entrance.gdshader.
const vec3 MERIDIAN_GOLD = vec3(1.0, 0.445, 0.09);
const vec3 MERIDIAN_ICE = vec3(0.67, 0.83, 1.0);
const vec3 MERIDIAN_INK = vec3(0.026, 0.037, 0.059);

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

#include "res://world/meridian_windows.gdshaderinc"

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

// Colour belongs to a tenancy, not to brightness. A bright office can be
// cool white or honey, and its unlit neighbours still reflect the same sky.
vec3 tenancy_light(float key) {
	vec3 ice = mix(vec3(0.48, 0.78, 1.08), VTX_SKY_FILL * 1.06, smoothstep(0.08, 0.34, key));
	vec3 pearl = mix(ice, vec3(1.11, 0.96, 0.77), smoothstep(0.36, 0.56, key));
	return mix(pearl, vec3(1.34, 0.70, 0.24), smoothstep(0.63, 0.83, key));
}

vec3 balanced_photo(vec3 photograph, vec3 lamp) {
	// Adapt the warm cast of the displays to the local lamp while keeping
	// colour in the merchandise.
	vec3 balanced = photograph * vec3(0.66, 1.13, 1.74);
	float luma = dot(photograph, vec3(0.30, 0.61, 0.09));
	return mix(vec3(luma), balanced, 0.36) * lamp;
}

// Use the same pair on every part of an address, from shop to crown.
vec3 frontage_hue(float address) {
	float paint = fract(address * 0.2676);
	if (paint < 0.46) return mix(MERIDIAN_GOLD, vec3(1.0, 0.72, 0.35), paint * 1.94);
	return mix(MERIDIAN_ICE, VTX_LANE_CYAN, (paint - 0.46) * 1.31);
}

// The illuminated edge is set into a broader translucent return. Both
// widths are in surface units and independently filtered before projection.
float inlaid_light(float offset, float radius, float pixel) {
	float edge = abs(offset);
	return 2.34 * vtx_cut(edge, radius, pixel) + 0.27 * vtx_cut(edge, radius * 2.78, pixel);
}

// Street and skyline share a rolled edge, a deep central recess and two
// narrow rails. Use the world-space horizontal position so the shoulder
// crosses corners, podium seams and the facets of curved towers intact.
// Filter against the continuous slope before wrapping at the next deck.
vec3 swept_collar(vec3 surface, vec3 probe, float vertical, float rise,
		float interval, float seed, vec3 accent, float scale_m, float power) {
	vec2 axis = seed < 0.5 ? vec2(0.89, -0.46) : vec2(0.68, 0.73);
	float run = dot(site.xz, axis) * mix(0.063, 0.124, fract(seed * 23.71));
	float sweep = 2.0 * smoothstep(-0.88, 0.92, sin(run + seed * TAU)) - 1.0;
	float offset = vertical + interval * (0.17 + 0.41 * fract(seed * 7.31))
		- scale_m * (1.35 + 1.13 * seed) * sweep;
	float px = max(0.018, 0.64 * fwidth(offset)) / scale_m;
	float deck = (mod(offset + 0.5 * interval, interval) - 0.5 * interval) / scale_m;
	float ends = smoothstep(0.15, 1.9, min(vertical, rise - vertical) / scale_m);
	float outer = vtx_cut(abs(deck), 1.27, px);
	float recess = vtx_cut(abs(deck + 0.11), 0.53, px);
	float lip = vtx_cut(abs(abs(deck) - 1.05), 0.118, px);
	vec3 casing = MERIDIAN_INK * 0.73 + min(probe, vec3(0.8)) * vec3(0.13, 0.24, 0.31);
	casing *= 1.0 - 0.81 * recess;
	casing += (MERIDIAN_ICE * 0.14 + probe * 0.27) * lip;
	vec3 lamps = accent * inlaid_light(deck - 0.57, 0.146, px);
	lamps += mix(MERIDIAN_GOLD, accent, 0.26) * inlaid_light(deck + 0.62, 0.065, px);
	return mix(surface, casing, outer * ends) + lamps * power * ends;
}

// The bank key belongs to a surveyed suite, independent of the camera.
// Keep staffed suites on, dim a few others between shifts. Both ends of
// each interval reference the same state at the seam, even during scrubs.


vec3 distant_glazing(vec2 metres, float seed, vec3 reflection, float illumination) {
	// Use overlapping tenancy groups for the unresolved component.
	vec2 scale_m = mix(vec2(9.6,13.5),vec2(28.2,6.9),fract(seed*21.7));
	vec2 tenants = metres / scale_m + seed * vec2(29.31, 17.71);
	float bank = smoothstep(.31,.74,.68*facade_noise(tenants)+.32*facade_noise(tenants*vec2(.43,2.31)+7.2));
	// Keep a warm occupied core after the windows fall below a pixel.
	// A continuous field avoids animating the whole tower or aliasing
	// individual floors as the pilot climbs.
	float evening = smoothstep(0.28, 0.89, night_amount);
	float shift = sin(scenery_clock * mix(0.041, 0.098, fract(seed * 15.7)) + seed * 61.0 + bank * 11.0);
	float occupied = bank * (1.0 + 0.29 * evening * shift);
	vec3 colour = mix(tenancy_light(fract(seed * 9.41)), VTX_WORK_LIGHT,
		evening * (0.13 + 0.28 * bank)) * (0.145 + 0.108 * evening);
	vec3 glass = vec3(0.009, 0.023, 0.034) + reflection * vec3(0.21, 0.36, 0.40);
	return glass * (.81+.56*bank) + colour * illumination * (.035 + 1.87*occupied*occupied);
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
		// Two flush intakes with round shoulders and bronze return
		// flanges. Fit the earlier grille footprint even on narrow roofs.
		float radius = min(1.18, half_size.y * 0.16);
		float span = 0.53 * half_size.x - radius;
		float slot = abs(local.y) - half_size.y * 0.56;
		float radial = length(vec2(max(0.0, abs(local.x) - span), slot)) / radius;
		float px = max(0.012, fwidth(radial) * 0.63);
		float vent = 1.0 - smoothstep(max(0.0, 1.0 - px), 1.0, radial);
		vent *= 1.0 - smoothstep(0.42, 1.43, px);
		float grid = max(ribbon(local.x,4.5,0.042),ribbon(local.y,2.25,0.033));
		float flange = max(ribbon(local.x,3.6,0.117),vtx_cut(abs(radial - 0.86),0.088,px));
		float screen = ribbon(local.x + slot * 0.34,0.27,0.046);
		vec3 duct = mix(MERIDIAN_INK + screen * vec3(0.064,0.079,0.085),
			vec3(0.19,0.26,0.34),flange);
		duct += MERIDIAN_GOLD * vtx_cut(abs(radial - 0.69), 0.049, px) * 0.32;
		finish *= 1.0 - 0.42 * grid;
		finish = mix(finish, duct * roof_light + reflection * (0.043 + flange * 0.26), vent);
		finish = mix(finish,vec3(0.058,0.074,0.096) * roof_light + reflection * 0.092,1.0-perimeter);
		float stripe = ribbon(edge-0.811,1.5,0.005) * (1.0-smoothstep(0.08,0.16,fwidth(edge)));
		finish += vec3(0.23,0.18,0.13) * stripe * roof_light;
		if (style > .38) {
			// Two service zones beyond the landing centre. Glazed strips
			// and standing-seam panels sit flush with the surveyed deck.
			vec2 inset = normalized - vec2(.0,.69);
			vec2 pixel = max(vec2(.001), fwidth(local) / half_size * .58);
			float mask = vtx_cut(inset.x,.72,pixel.x) * vtx_cut(abs(inset.y),.095,pixel.y);
			float hatch = max(ribbon(local.x,2.6,.085),ribbon(local.y,1.38,.068));
			vec3 trim = vec3(.15,.18,.21)*roof_light + reflection*.19;
			vec3 louvre = MERIDIAN_INK * (roof_light+.22) + reflection * (.31+.28*fresnel);
			if (style > .73) louvre = duct * roof_light + reflection * .055;
			finish = mix(finish,mix(louvre,trim,hatch),mask);
		}
	}
	return finish;
}

vec3 avenue_surface(vec2 wall, vec3 normal, vec3 view, float fresnel, vec3 reflection, float distance_sq, float density) {
	int kind = int(facade.x + 0.5);
	float address = floor(facade.z * 4095.0 + 0.5);
	float seed = address / 4095.0;
	float treatment = fract(address * 0.4033);
	vec3 hue = frontage_hue(address);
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
	// Blocks without a retail frontage can start at grade. Some short
	// courtyard lots share the podium ID across both shop and upper rooms.
	bool shop = kind == 0 && (height < 7.85 || top < 10.85);
	bool inset_shop = shop && building_envelope.z < 0.0;
	bool tower = kind == 5;
	bool residence = kind == 1 || kind == 3;
	bool brick = kind == 3 || (kind == 1 && seed < 0.53);
	vec3 graphite = mix(vec3(0.029, 0.046, 0.070), vec3(0.064, 0.106, 0.117), seed);
	vec3 copper = mix(vec3(0.18, 0.083, 0.042), vec3(0.38, 0.205, 0.105), seed);
	vec3 body = brick ? mix(vec3(0.100, 0.048, 0.041), vec3(0.24, 0.123, 0.084), seed) :
		residence ? mix(vec3(0.083, 0.087, 0.102), vec3(0.206, 0.216, 0.208), seed) :
		seed < 0.16 ? copper : seed < 0.71 ? graphite : vec3(0.168, 0.204, 0.220);
	vec3 light = mix(vec3(0.31, 0.38, 0.50) + vec3(1.18, 1.05, 0.88) * direct,
		vec3(0.052, 0.080, 0.132) + vec3(0.055, 0.073, 0.105) * max(0.0, -normal.z * 0.47 + 0.4), nightfall);
	body = mix(body, enamel, district * mix(0.24, 0.54, step(0.38, seed)));
	// Dark glazed stone, pale alloy and brick retain distinct values even
	// on adjacent residential blocks with identical floor and bay pitches.
	if (treatment > 0.69) body = mix(body, graphite, 0.76);
	else if (treatment < 0.21 && !brick) body = mix(body, vec3(0.31, 0.35, 0.36), 0.69);
	if (normal.y > 0.70 && kind < 7) {
		return avenue_roof(survey, seed, top - height, light, nightfall, reflection, fresnel);
	}
	bool fascia = kind == 6 && abs(normal.y) < 0.70;
	vec3 stone = sample_tiled(slate, (roof && !fascia ? survey : wall) / 2.8);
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
		vec2 sheet = roof && !fascia ? survey : wall;
		float seams = max(ribbon(sheet.x, 4.25, 0.035), ribbon(sheet.y, 7.0, 0.039));
		vec3 cover = mix(graphite * 1.9, copper * 0.81, step(0.82, seed));
		cover = mix(cover, enamel, 0.15 + 0.22 * district);
		vec3 folded_sheet = cover * (0.69 + stone * 0.92) * (1.0 - seams * 0.47) * light;
		vec3 panel = folded_sheet + reflection * (0.07 + 0.30 * fresnel)
			+ cover * vec3(0.10, 0.14, 0.24) * nightfall;
		// The return on most market roofs is only 540 mm deep.
		// The inset follows that folded edge, never the landing surface.
		if (meridian_detail && fascia && treatment > .26) {
			float trim = inlaid_light(top - height - .20, .102, max(.015,fwidth(height)*.65));
			panel += venue_colour(seed,0.) * trim * (.52 + 1.83*district) * nightfall;
		}
		if (fascia && top > 65.0) {
			// Only the vertical faces of plant caps receive louvres and
			// lights. Leave the top and every surveyed landing clear.
			float below = top - height;
			float grille = ribbon(below, 0.49, 0.137);
			float rib = ribbon(u, 3.21, 0.21);
			panel *= 0.84 - 0.42 * grille + 0.45 * rib;
			if (treatment > 0.49) {
				float py = max(0.015, fwidth(height) * 0.65);
				float halo = inlaid_light(below - 1.43, 0.29, py);
				float fillet = inlaid_light(below - 3.18, 0.12, py) * (1.0 - rib);
				panel += hue * (halo + fillet * 0.73) * (0.12 + 1.34 * nightfall);
			}
		}
		return panel;
	}

	float nominal_height = tower ? mix(3.50, 3.94, parcel) : mix(3.27, 3.77, parcel);
	float base_height = building_envelope.x - (site.y - height);
	float first_level = shop || (kind != 0 && abs(base_height) < 0.50) ? 0.0 : 7.85;
	float occupied_height = max(3.0, top - first_level);
	float floor_count = max(1.0, floor(occupied_height / nominal_height + 0.5));
	float floor_height = shop ? clamp(top, 3.0, 7.85) : occupied_height / floor_count;
	float bay_width = shop ? 3.34 : tower ? mix(2.53, 3.93, seed) :
		residence ? mix(3.05, 4.25, seed) : mix(3.62, 5.02, parcel);
	float perimeter = building_envelope.z;
	float columns = max(1.0, round(perimeter / bay_width));
	if (perimeter >= 4.0) {
		bay_width = perimeter / columns;
	}
	vec2 pitch = vec2(bay_width, floor_height);
	vec2 bays = vec2(u + seed * 13.0, height - first_level) / pitch;
	float distant = distant_weight(bays);
	vec2 cell = floor(bays);
	if (perimeter >= 4.0) {
		// Corner-spanning survey UVs use the same bay and room at their seam.
		cell.x = mod(cell.x, columns);
	}
	vec2 pattern = fract(bays);
	float phase = floor(seed * 701.0);
	// Match the three tower frames in Frontage.gallery. Split fins pick
	// out vertical shafts and some ledges carry horizontal light.
	// Keep the curved frames clear between the illuminated frontages.
	float tower_form = floor(fract(facade.z * 37.31) * 3.0);
	bool filaments = !shop && (tower ? tower_form == 2.0 : treatment > 0.69);
	bool terraces = !shop && (tower ? tower_form == 0.0 : treatment > 0.21 && treatment < 0.47);
	float stride = (tower ? 8.0 : 5.0) + floor(parcel * 3.0);
	float lane = mod(cell.x + phase, stride);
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
		ward_lamp = tenancy_light(fract(wing_seed * 3.38 + style * 0.29 + ward_bank * 0.27));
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
	// Leave enough room for the eave instead of discarding a full storey
	// when a standard tower window head falls inside the top 340 mm.
	if (!shop && cell.y == floor_count - 1.0) {
		high.y = min(high.y, 1.0 - 0.39 / floor_height);
	}
	float footprint = max(fwidth(u), fwidth(height));
	vec2 wall_dx = dFdx(wall);
	vec2 wall_dy = dFdy(wall);
	float aa = clamp(footprint * 0.68, 0.018, 0.70);
	float close_detail = 1.0 - smoothstep(0.86, 2.25, footprint);
	float edge = pane_distance(pattern, low, high, pitch);
	float finished_floor = (cell.y + high.y) * floor_height + first_level;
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
	float room_depth = (shop ? mix(0.38, 1.02, bank) : mix(0.56, 1.18, bank)) * close_detail;
	float travel = min(min(reach.x, reach.y), room_depth);
	float side_wall = (1.0 - smoothstep(0.0, 0.12 + room_depth, travel)) * close_detail;
	vec2 back = inside - sightline * travel / portal;
	inside = clamp(mix(back, inside, 0.51 * side_wall), vec2(0.018), vec2(0.982));
	if (inset_shop) {
		// The inclined reveals already occlude the room. Keep the image
		// inside their aperture as the eye moves past a pier.
		inside = (pattern - vec2(0.057, 0.116)) / vec2(0.886,0.754);
		inside = clamp(inside * 0.935 + 0.0325 - 0.056 * parallax, vec2(0.003), vec2(0.997));
		side_wall *= 0.51;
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
	// Adjacent panes share one tenant. A five-bay group can house a
	// two-storey shop, an upper studio, or a glazed lobby with a gallery.
	float tenant_group = floor(cell.x / 5.0);
	float business = room_hash(vec2(tenant_group + phase, facade.y + 21.7));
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
				vec2 uv = vec2((mod(cell.x, 5.0) + inside.x) * 0.2, inside.y);
				vec3 shop_photo;
				if (business < 0.23) {
					// This photograph spans all five leaves of the lobby.
					vec2 room_uv = uv * vec2(0.79, 0.72) + vec2(business * 0.87, 0.14);
					shop_photo = sample_atlas(lounge, room_uv, dx * vec2(0.158, 0.72), dy * vec2(0.158, 0.72));
				} else if (business < 0.60) {
					// Keep the pavement at the bottom of the photo off the wall.
					vec2 storefront = vec2(0.5, 0.505) + (uv - 0.5) * vec2(0.986, 0.842);
					shop_photo = sample_atlas(shops, storefront, dx * vec2(0.197, 0.842), dy * vec2(0.197, 0.842));
				} else {
					vec2 tile = vec2(step(0.80, business), 1.0) * 0.5;
					shop_photo = sample_atlas(street_fronts, tile + 0.006 + uv * 0.488,
						dx * vec2(0.0976, 0.488), dy * vec2(0.0976, 0.488));
				}
				float studio = mix(0.19, 0.81, bank);
				shop_photo *= mix(1.0, studio, smoothstep(0.52, 0.61, inside.y));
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

	// Leased strips carry a common lamp and switching schedule. Floor-wide
	// concourses read as horizontal lines, with local variation from blinds.
	float concourse = float(!residence && !shop) * smoothstep(0.82, 0.96, lease);
	float exposure = 0.58 * bank + 0.18 * room + 0.14 * lease + 0.10 * floors;
	float occupied = max(smoothstep(0.43, 0.63, exposure), concourse * 0.82);
	// Individual closing times blend through dusk. A threshold here
	// previously switched every window on one building at once.
	float closing = fract(seed * 7.31 + 0.17) + 0.10 * night_amount;
	float after_hours = night_amount == 0.0 ? step(0.77, closing) : smoothstep(0.75, 0.79, closing);
	float schedule = mix(1.0, 0.54, after_hours);
	// Set the service risers back into smoked glass. Large unlit areas
	// alternate with the occupied gallery strips on the terrace blocks.
	if (filaments && lane == 0.0) schedule *= mix(0.07, 1.0, distant);
	if (terraces && mod(cell.y + phase, 4.0) == 0.0) schedule *= mix(0.21, 1.0, distant);
	float level = shop ? mix(0.21, 0.94, smoothstep(0.11, 0.74, bank)) :
		(0.012 + mix(0.48, 1.01, room) * occupied) * schedule;
	level *= mix(0.78, 1.15, floors);
	if (!shop) level *= mix(0.78, 1.29, lease) * mix(0.91, 1.18, parcel);
	if (!shop && close_detail > 0.35) {
		level *= room_activity(cell, room, seed);
	}
	if (tower) {
		level *= 1.0 + nightfall * mix(0.33, 0.17, ward_view) * smoothstep(0.59, 0.84, exposure);
	}
	float evening = smoothstep(0.28, 0.89, night_amount);
	float shift = suite_level(shop ? business : bank, seed);
	level *= mix(1.0, shift, (1.0 - distant) * (shop ? 0.57 : 1.0));
	float temperature = fract(lease * 4.79 + floors * 0.37 + parcel * 3.29);
	if (shop) temperature = fract(seed * 13.61 + tenant_group * 0.37);
	if (residence) temperature = mix(0.32, 1.0, temperature);
	vec3 lamp = mix(tenancy_light(temperature), vec3(0.95, 0.94, 1.0), venue);
	if (ward) {
		lamp = mix(lamp, ward_lamp, 0.37 + 0.51 * ward_view);
	}
	float ceiling = exp(-pow(abs((inside.y - 0.89) / 0.075), 2.0)) * close_detail * (1.0 - 0.89 * venue);
	float shutter = smoothstep(0.72, 0.78, room) * smoothstep(0.96, 1.0, inside.y + (room - 0.70) * 2.45);
	float blinds = shop ? 1.0 : 1.0 - 0.60 * shutter * close_detail;
	float luminance = dot(interior, vec3(0.2126, 0.7152, 0.0722));
	vec3 display = balanced_photo(interior, lamp);
	vec3 glow = (display * 1.81 + lamp * (0.014 + ceiling * (0.068 + 0.65 * luminance))) * level * blinds;
	float transmission = 1.0-vtx_glass_reflectance(dot(normal,view));
	if (!shop) {
		vec4 box = vtx_room_box((recessed-low)/(high-low),sightline*portal.y/portal,
			0.56,footprint/3.1,step(0.72,room)*occupied,bank);
		float office_light = vtx_room_luma(box,interior)*1.54;
		if (!residence && !ward) glow = mix(glow, lamp * office_light * level * blinds, close_detail);
		// Recessed pelmet behind the glass. Clip it to the occupied pane
		// and let its apparent width integrate away under minification.
		float strip = vtx_cut(abs((recessed.y - high.y) * pitch.y + 0.23), 0.062, aa);
		strip *= smoothstep(0.03, 0.14, min(pattern.x, 1.0 - pattern.x)) * close_detail;
		glow += lamp * strip * level * blinds * (0.21 + 0.66 * concourse);
		glow *= transmission;
	}
	vec3 glass_tint = filaments ? vec3(0.28, 0.43, 0.59) : terraces ? vec3(0.48, 0.55, 0.78) :
		treatment < 0.21 ? vec3(0.64, 0.74, 0.81) : vec3(0.35, 0.58, 0.70);
	float sky_access = smoothstep(7.85, max(20.,top*.90), height);
	float crown_light = sky_access * (1.-nightfall);
	vec3 glazing = vec3(0.003, 0.012, 0.019) + reflection * glass_tint * (.43+.55*fresnel+.19*crown_light) * (1.0-.22*nightfall);
	glazing += vec3(.053,.091,.136) * crown_light*direct*(.54+.72*parcel);
	glazing += display * glass_tint * (0.12 + 0.13 * direct) * mix(1.0, 0.12, nightfall) * (1.0 - 0.94 * venue);
	// Upper-floor transmission has already been applied above.
	glazing += glow * (shop ? mix(.36,2.14,nightfall)*(1.-.64*fresnel) : mix(.50,2.64,nightfall));
	if (shop) {
		// Ray-intersect the returns, ceiling and back of the leased
		// space behind the actual glass. The front mullions stay fixed.
		vec4 alcove = vtx_room_box((pattern - low) / (high - low), sightline * portal.y / portal,
			room_depth / portal.y, footprint / portal.x, 0.0, room);
		vec3 shop_day = mix(display, interior, 0.25) * (0.59 + 0.36 * direct) + reflection * (0.054 + 0.15 * fresnel);
		glazing = mix(shop_day, glazing * 0.74 + display * 0.089, nightfall);
		glazing *= mix(1.0, 0.38 + 0.68 * alcove.z, close_detail);
		glazing += lamp * level * alcove.w * (0.29 + 0.42 * nightfall) * transmission;
		glazing += reflection * vec3(0.12, 0.19, 0.25) * (0.73 + fresnel);
		glazing = mix(glazing, glazing * (0.50 + 0.45 * reveal) + reflection * (0.026 + 0.091 * fresnel), venue);
	}
	// Reuse the room intersection above. A pair of recessed work lights
	// washes the lobby wall, spreads towards the floor and picks up the
	// threshold from above. Smaller offices use one off-centre desk lamp.
	// The pools move behind the fixed steel as the sightline changes.
	vec3 bounce = mix(lamp, VTX_WORK_LIGHT, shop ? 0.73 : 0.38);
	bounce *= evening * level * blinds * (1.0 - 0.87 * venue);
	if (close_detail > 0.0 && evening > 0.0) {
		float x = shop ? abs(back.x - 0.5) - 0.253 : back.x - mix(0.28, 0.72, bank);
		float drop = clamp(1.0 - back.y, 0.0, 1.0);
		float radius = 0.085 + 0.30 * drop + aa / portal.x;
		float cone = 1.0 - smoothstep(0.0, radius, abs(x));
		float wall_wash = cone * (0.61 - 0.33 * drop);
		float floor_pool = smoothstep(0.74, 1.0, drop) * (0.14 + 0.78 * cone);
		float lens = vtx_cut(abs(x) * portal.x, 0.093, aa)
			* vtx_cut(abs(drop - 0.056) * portal.y, 0.045, aa);
		vec3 wash = bounce * (shop ? 1.61 : 0.68) * close_detail * transmission;
		// Preserve silhouettes and dark furniture in the photographed bay.
		glazing += wash * ((wall_wash + floor_pool) * (0.32 + 0.68 * smoothstep(0.01, 0.24, luminance))
			+ 1.73 * lens);
	}
	// Compress the luminous photograph before mixing it with opaque reveals.
	glazing = lit_glass(glazing * (1.0 - 0.54 * side_wall));
	if (meridian_detail && shop && nightfall > 0.) {
		vec3 neon = display_light(seed,tenant_group,facade.y);
		float reveal_strip = 1.-smoothstep(.008,.027+min(.12,footprint*.22),abs(inside.y-.83));
		float shelf = exp(-abs(inside.y-.15)*9.);
		glazing = mix(glazing,glazing*(vec3(.51,.64,.8)+neon*.83)
			+ neon*(reveal_strip*1.6+.27*shelf+.135*transmission),nightfall);
	}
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
	float sill = ribbon(height - first_level, floor_height, mix(0.047, 0.119, parcel));
	float upright = ribbon(u + seed * 13.0, bay_width * (2.0 + floor(parcel * 4.0)), tower ? 0.105 : 0.14);
	float band = ribbon(height - first_level, floor_height * (tower ? 5.0 : 3.0), tower ? 0.23 : 0.14);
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
	// Catch the same light in the return, lower edge and adjacent alloy.
	// Keep dark piers between the pools, with no new geometry or light nodes.
	float return_light = (shop ? 0.33 : 0.16) * (1.0 - smoothstep(0.02, 0.48, inside.y));
	jamb += bounce * (0.08 + return_light) * (0.41 + finish);
	opaque += bounce * (shop ? 0.18 : 0.073) * close_detail
		* vtx_cut(abs(edge), shop ? 0.24 : 0.12, aa) * (0.33 + 0.67 * downlight);
	glazing = mix(glazing, jamb, (1.0 - reveal) * close_detail);
	if (shop) {
		// Join each group of five panes with a shadowed steel transom.
		// Its lower strip follows the metal on the entrance arches.
		float rail = height - 4.28;
		float px = max(0.015, fwidth(height) * 0.63);
		float apron = business < 0.23 ? 0.082 : 0.16 + business * 0.17;
		vec3 frame = MERIDIAN_INK * 0.55 + reflection * vec3(0.08, 0.18, 0.24);
		frame += MERIDIAN_ICE * 0.14 * vtx_cut(abs(rail - 0.65 * apron), 0.047, px);
		glazing = mix(glazing, frame, vtx_cut(abs(rail), apron, px));
		glazing += hue * (0.18 + nightfall * level) * inlaid_light(rail + apron * 0.62, 0.049, px);
		if (inset_shop && facade.y < 1.5) {
			// Keep the top lights separate from the occupied display.
			// A single tenant owns a bank of tinted clerestory panels.
			float clerestory = smoothstep(4.44,4.84,height);
			vec3 shade = mix(vec3(.21,.31,.41),vec3(.49,.31,.19),business);
			glazing *= mix(vec3(1.),shade,clerestory);
			glazing += reflection*.11*clerestory;
		}
	}
	vec3 surface = mix(opaque, glazing, pane);
	if (!shop && distant > 0.0) {
		// Density controls reflected city light. A lone occupied building
		// still has its own power on the outskirts.
		float illumination = nightfall * mix(density, 1.0, evening * 0.63) * schedule;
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
		float joint_line = ribbon(height - first_level, floor_height, 0.055);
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
	// Integrate each axis separately so that a grazing view along the
	// boulevard does not erase long horizontal rails.
	vec2 pixel = max(vec2(0.015), (abs(wall_dx) + abs(wall_dy)) * 0.65);
	float power = 0.24 + nightfall * (0.84 + 0.36 * district);
	if (shop) {
		float light_run = treatment > 0.21 && treatment < 0.47 ? 0.81 : 0.16 * district + 0.42 * court;
		surface += hue * light_run * power * inlaid_light(height - 6.63, 0.092, pixel.y);
	} else if (terraces && occupied_height > 14.0) {
		// The uninterrupted glass bands on these addresses can carry
		// the broad shoulder. Keep the vertical fins clear on others.
		float interval = floor_height * (tower ? 7.0 + floor(parcel * 4.0) : 4.0);
		surface = swept_collar(surface, reflection, height - first_level, occupied_height,
			interval, seed, hue, tower ? 1.17 : 0.68, power);
	} else {
		float floors_per_deck = terraces ? (tower ? 6.0 : 3.0) : (tower ? 9.0 : 5.0);
		float span = floor_height * floors_per_deck;
		float level_y = height - first_level;
		float deck = mod(level_y + floor_height * floor(seed * 3.0) + 0.5 * span, span) - 0.5 * span;
		float mechanical = vtx_cut(abs(deck), terraces ? 0.54 : 0.29, pixel.y);
		vec3 recessed_band = graphite * light * 0.42 + reflection * 0.08 + vec3(0.005, 0.011, 0.018);
		surface = mix(surface, recessed_band, mechanical * 0.79);
		if (meridian_detail && tower && !filaments && treatment > .34) {
			float bank_id = floor((level_y - deck) / span + .5);
			float lens = inlaid_light(deck + .18,.112,pixel.y);
			float bank_power = suite_level(room_hash(vec2(bank_id,seed)), seed);
			surface += venue_colour(seed,0.) * lens * nightfall * (.42+1.5*district) * bank_power;
		}
		if (filaments) {
			// Pair a tall spine with a shorter, finer illuminated jamb.
			// The dark bay in between still catches the sky and skyline.
			float nearest = floor(bays.x + 0.5);
			float joint_id = mod(mod(nearest, columns) + phase, stride);
			float offset = (bays.x - nearest) * pitch.x;
			float fine = float(joint_id == 1.0);
			float setback = fine * min(2.0 * floor_height, occupied_height * 0.23);
			float border = min(level_y - setback - 0.68, top - height - 1.40 - setback);
			float length_mask = smoothstep(-pixel.y, pixel.y, border) * float(joint_id < 2.0);
			float slot = inlaid_light(offset, mix(0.155, 0.076, fine), pixel.x);
			float end_cap = vtx_cut(abs(border - 0.34), 0.31, pixel.y);
			surface += hue * power * slot * length_mask * (1.0 + 0.48 * end_cap - 0.68 * mechanical);
		} else if (terraces) {
			float cornice = height - top + 0.66;
			surface += power * hue * inlaid_light(cornice, 0.084, pixel.y);
		}
	}
	return surface;
}

// The fixed civic towers and gold fins use the surveyed finishes in Road's district.js.
vec3 civic_tower_finish(vec3 normal, vec3 view, vec3 tint, float axis, float height, float direct, vec3 sky) {
	float fresnel = pow(1.0 - abs(dot(normal, view)), 3.0);
	if (abs(normal.y) > 0.74) {
		return (tint * (0.41 + 0.60 * direct) + sky * 0.22) * mix(1.0, 0.76, night_amount);
	}
	float seed = building_envelope.w;
	float rise = max(3.0, building_envelope.y - building_envelope.x);
	float pitch = rise / max(1.0, round(rise / 3.62));
	float vertical = height - building_envelope.x;
	vec2 bays = vec2(axis / 2.35, vertical / pitch);
	float distant = distant_weight(bays);
	vec2 cell = floor(bays);
	float phase = floor(seed * 701.0);
	float room = room_hash(cell + vec2(67.0 + phase, 41.0));
	float bank = room_hash(floor(cell / vec2(4.0, 1.0)) + phase);
	float lease = room_hash(vec2(cell.y, phase + 3.0));
	vec3 lamp = tenancy_light(fract(lease * 3.13 + seed + bank * 0.13));
	float occupancy = smoothstep(0.41, 0.66, room * 0.24 + bank * 0.58 + lease * 0.18);
	if (facade.y < 0.0) {
		// Lounge or office floors share a colour temperature and tenancy.
		// Set boundaries in the common tower datum, across all lifts.
		float wing = room_hash(vec2(floor(cell.y * 0.33333), phase));
		float group = smoothstep(0.21,0.89,wing*.46 + lease*.36 + bank*.18);
		lamp = mix(lamp,tenancy_light(fract(seed*17.91 + wing*.22)),.67);
		occupancy = mix(occupancy,group,.61);
	}
	float parallax = dot(view, vec3(-normal.z, 0.0, normal.x)) * 0.10;
	vec2 room_uv = clamp(fract(bays) + vec2(parallax, -view.y * 0.10), vec2(0.02), vec2(0.98));
	vec3 office = office_bay(vec2(room, bank), room_uv, dFdx(bays), dFdy(bays));
	vec3 glass = sky * vec3(0.41, 0.69, 0.88) * (0.46 + 0.42 * fresnel) + tint * 0.11;
	float strip = ribbon(vertical - pitch * 0.87, pitch, 0.073);
	occupancy *= mix(suite_level(bank, seed), 1.0, distant);
	float energy = occupancy * (0.57 + night_amount * 1.54) * (1.0 - 0.62 * fresnel);
	glass += balanced_photo(office, lamp) * (energy + 0.23 * (1.0 - night_amount));
	glass += lamp * (0.043 + 0.34 * strip) * energy;
	if (distant > 0.0) {
		vec3 far_window = distant_glazing(vec2(axis, height), building_envelope.w, sky, night_amount);
		glass = mix(glass, far_window + tint * 0.16, distant);
	}
	float floors = ribbon(vertical, pitch, 0.15);
	float mullions = ribbon(axis, 2.35, 0.068);
	float fins = ribbon(axis, 9.4, 0.12);
	vec3 finish = mix(glass, vec3(0.035, 0.042, 0.055), max(mullions, floors) * 0.63);
	finish = mix(finish, vec3(0.36, 0.29, 0.21) * (0.60 + 0.68 * direct), fins);
	vec3 ceramic_tile = sample_tiled(ceramic, vec2(axis, height) / 2.8);
	finish = mix(finish, ceramic_tile * (0.46 + 0.70 * direct) * mix(1.0, 0.29, night_amount),
		max(fins * 0.68, floors * 0.36));
	// The Exchange has three 118 m tapered sections, centred on the
	// same survey point below the two real gold fins. Keep the setback
	// channels continuous between meshes and on both sides of the tower.
	vec2 centre = vec2(104.0, 2301.0);
	vec2 local = vec2(site.x, -site.z) - centre;
	if (rise > 320.0 && dot(local, local) < 50.0 * 50.0) {
		float across = abs(normal.x) > abs(normal.z) ? local.y : local.x;
		float taper = mix(13.5, 5.8, vertical / rise);
		float rail = abs(across) - taper;
		float px = max(0.015, fwidth(rail) * 0.64);
		float py = max(0.015, fwidth(vertical) * 0.64);
		float stage = rise / 3.0;
		float slab = mod(vertical + stage * 0.5, stage) - stage * 0.5;
		float trim = inlaid_light(rail, 0.46, px) + 0.64 * inlaid_light(rail + 2.48, 0.16, px);
		float collar = inlaid_light(slab + 2.05, 0.59, py) + 0.52 * inlaid_light(slab + 4.41, 0.26, py);
		float recess = max(vtx_cut(abs(rail + 0.86), 2.18, px), vtx_cut(abs(slab + 2.5), 3.4, py));
		finish *= 0.77 - 0.61 * recess;
		finish += vec3(1.12, 0.45, 0.068) * max(trim, collar) * (0.17 + 1.46 * night_amount);
	} else if (facade.y >= 0.0) {
		// Continue the same metal at skyline scale. The stack seed
		// is common to every surveyed floor in the tapered towers.
		float group = fract(seed * 17.31);
		float interval = pitch * (7.0 + floor(group * 7.0));
		if (group < 0.81) {
			vec3 accent = frontage_hue(floor(seed * 4095.0 + 0.5));
			finish = swept_collar(finish, sky, vertical, rise, interval, seed, accent,
				1.38, 0.25 + 1.39 * night_amount);
		} else {
			float reveal = ribbon(vertical, interval, 1.47);
			finish = mix(finish, MERIDIAN_INK + sky * 0.14, reveal);
			finish += MERIDIAN_ICE * ribbon(vertical - 1.2, interval, 0.12) * (0.17 + 0.84 * night_amount);
		}
	}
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
	// A blue steel shoulder on smooth facets picks up the sky. Keep
	// rough seams, washers and downward-facing reveals in shadow.
	vec3 sky = smoothstep(-0.22, 0.68, reflect(-view,n).y) * vec3(0.11, 0.23, 0.33);
	vec3 radiance = min(probe,vec3(0.80))*(1.0-0.38*rough) + sky*(1.0-rough);
	return ao*(albedo*irradiance*(1.0-metallic)+f*(radiance+irradiance));
}

vec3 landmark_surface(vec2 uv, vec3 normal, vec3 view, float fresnel, vec3 reflection, vec3 tint) {
	int kind = int(facade.x + 0.5);
	float direct = max(dot(normal, sun_direction), 0.0) * (1.0 - 0.48 * vtx_cloud_path(site, sun_direction));
	float axis = abs(normal.x) > abs(normal.z) ? -site.z : site.x;
	float height = site.y;
	if (kind == 31) {
		// Recessed plant galleries. The leading armour carries end plates
		// and paired bolts. The light is sheltered by the upper return.
		float member = facade.y;
		float frame_id = floor(facade.z * 4095.0 + 0.5);
		float treatment = fract(frame_id * 0.4033);
		vec3 accent = frontage_hue(frame_id);
		vec2 gauge = vec2(uv.x * max(0.1,facade.w), height);
		if (member >= 5.0 && abs(normal.y) > 0.75) gauge = site.xz;
		float grain = sample_tiled(metal, gauge * vec2(0.37,0.55)).r;
		vec3 sky = min(reflection,vec3(0.68));
		if (member >= 5.0) {
			// The same U cross-section follows each real curved segment.
			// Narrow flanges retain a polished edge. Broader ones also
			// have a recessed groove and a rolled shoulder on either side.
			float width = max(0.1, facade.w);
			float edge = min(uv.x, 1.0 - uv.x) * width;
			float radius = clamp(0.23 * width, 0.05, 0.38);
			float px = max(0.004, 0.62 * fwidth(uv.x) * width);
			float roll = vtx_cut(edge, radius, px);
			float lip = vtx_cut(abs(edge - radius * 0.42), radius * 0.18, px);
			float groove = vtx_cut(abs(edge - radius * 1.1), radius * 0.12, px);
			float section = member == 6.0 ? 5.6 : 3.6;
			float seam = max(ribbon(gauge.y, section, 0.028), ribbon(gauge.x, 2.25, 0.019));
			float key = smoothstep(-0.56, 0.48, reflect(-view, normal).y);
			vec3 glint = mix(vec3(0.085, 0.086, 0.091), vec3(0.27, 0.48, 0.67), key);
			vec3 plate = member == 6.0 ? vec3(0.234, 0.132, 0.064) :
				mix(MERIDIAN_INK, vec3(0.073, 0.134, 0.201), 0.25 + 0.67 * treatment);
			plate *= (0.62 + direct * (1.0 - night_amount)) * (0.70 + 1.61 * grain);
			plate += sky * (0.14 + 0.36 * fresnel) + glint * (0.095 + 0.20 * roll);
			plate += (glint + MERIDIAN_ICE * 0.11) * lip * (0.43 + 0.42 * fresnel);
			if (meridian_detail && member == 5.0 && treatment > .38) {
				plate += venue_colour(facade.z,0.) * night_amount * lip * (.51 + .49 * fresnel);
			}
			if (member == 7.0) plate *= 0.19;
			return plate * (1.0 - 0.69 * seam) * (1.0 - 0.77 * groove);
		}
		vec3 skin = city_steel(gauge,normal,view,sky,grain,direct);
		vec3 lamp = tenancy_light(fract(facade.z * 7.93));
		if (member == 1.0) {
			float pane = floor(gauge.x / 3.55);
			float open = smoothstep(0.28,0.72,room_hash(vec2(pane,frame_id)));
			float slats = ribbon(height,0.29,0.048);
			float stiles = ribbon(gauge.x,3.55,0.107);
			vec3 void_colour = vec3(0.009,0.014,0.024) + sky * 0.048;
			void_colour += lamp * (0.028 + night_amount * 0.14) * open * (1.0 - slats);
			// Selected plant galleries have a comb of backlit blades. The
			// actual steelwork and returns occlude these at oblique angles.
			if (treatment > 0.47 && treatment < 0.69) {
				float blade = ribbon(gauge.x - 0.51, 1.24, 0.146);
				float cut = smoothstep(0.07, 0.32, uv.y) * (1.0 - smoothstep(0.81, 0.92, uv.y));
				void_colour += accent * blade * cut * (0.24 + 1.89 * night_amount) * (1.0 - 0.53 * slats);
			} else {
				void_colour += lamp * open * ribbon(uv.y - 0.87, 2.0, 0.024) * (0.23 + night_amount);
			}
			return mix(void_colour,skin * 0.64,max(stiles,slats * 0.49));
		}
		if (member == 2.0) {
			vec2 edge = min(uv,1.0 - uv);
			float plate = 1.0 - smoothstep(0.082,0.092,edge.y);
			float seam = 1.0 - smoothstep(0.06,0.115,edge.x);
			float aa = clamp(fwidth(uv.x),0.01,0.25);
			float bolt = length((edge - vec2(0.22,0.042)) * vec2(1.0,5.0));
			float pin = 1.0 - smoothstep(0.034,0.059 + aa,bolt);
			if (meridian_detail && treatment > .55) {
				float slot = inlaid_light(uv.x-.105,.022,aa);
				skin += venue_colour(facade.z,0.) * slot * night_amount * (1.-plate);
			}
			skin = mix(skin,skin * 0.43,plate);
			skin += vec3(0.14,0.125,0.1) * pin * (1.0-smoothstep(0.09,0.23,aa));
			return mix(skin,skin * 0.29,seam) + sky * vec3(0.13,0.19,0.23) * (1.0 - seam);
		}
		if (member == 3.0) {
			return skin * 0.28;
		}
		float gap = ribbon(gauge.x, 4.52,0.16);
		vec3 fascia = skin * (0.78 - 0.27 * gap);
		if (member == 4.0 && treatment > 0.21) {
			float py = max(0.004, fwidth(uv.y) * 0.64);
			float upper = inlaid_light(uv.y - 0.69, 0.132, py);
			float lower = inlaid_light(uv.y - 0.21, 0.058, py);
			fascia += accent * (upper + lower * (1.0 - gap)) * (0.12 + 1.05 * night_amount);
		}
		return fascia;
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
		return civic_tower_finish(normal, view, tint, axis, height, direct, reflection);
	}
	if (kind == 22) {
		vec3 ray = reflect(-view, normal);
		vec3 sky = vtx_cloud_reflection(vtx_sample_photo_sky(vec3(ray.x, -ray.z, ray.y)), site, ray, night_amount);
		float key = max(dot(normal, normalize(vec3(-0.40, 0.57, 0.72))), 0.0);
		float grain = sample_tiled(metal, vec2(axis, height) * 0.16).r;
		vec3 finish = tint * (0.27 + 1.07 * direct + 0.73 * key) * (0.83 + 0.18 * grain);
		finish += sky * (0.11 + 0.40 * fresnel);
		finish += vec3(0.89, 0.43, 0.16) * pow(max(dot(ray, normalize(vec3(0.84, 0.20, -0.41))), 0.0), 15.0);
		return finish * mix(1.0, 0.68, night_amount)
			+ vec3(1.42, 0.60, 0.073) * night_amount * (0.72 + grain + 0.47 * key);
	}
	vec2 finish_uv = vec2(axis, height);
	if (abs(normal.y) > 0.72) {
		finish_uv = vec2(site.x, -site.z);
	}
	if (kind == 17 || kind == 18) {
		if (building_envelope.z < 0.0) {
			// Only generated frame inserts. Preserve all individually
			// authored lamp, beacon and garden signal colours below.
			vec3 lens = kind == 17 ? MERIDIAN_GOLD : mix(MERIDIAN_ICE, VTX_LANE_CYAN, 0.39);
			float px = max(0.005, fwidth(uv.x) * 0.62);
			float core = vtx_cut(abs(uv.x - 0.5), 0.31, px);
			return lens * (0.56 + 0.73 * core) * (0.87 + 3.16 * night_amount + 0.25 * fresnel);
		}
		vec3 hue = kind == 17 ? vec3(1.0, 0.59, 0.23) : vec3(0.14, 0.91, 1.0);
		return mix(hue, tint, 0.48) * (1.02 + 1.14 * night_amount + fresnel * 0.33);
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
			// The 28 crestgold edges on the market V share a material
			// with unlit Iris hardware. Isolate the crest's surveyed extent
			// and keep its blacksteel wings and silver quills separate.
			if (tint.r > 0.97 && abs(site.x + 183.0) < 41.0 && abs(site.z + 2327.0) < 9.0) {
				vec3 amber = vec3(1.0, 0.42, 0.058);
				vec3 gold = tint * (0.42 + direct) * (0.78 + grain) + reflection * (0.13 + fresnel * 0.24);
				return gold + amber * night_amount * (2.84 + 0.79 * grain + 0.45 * fresnel);
			}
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
	float lease = room_hash(vec2(room_id.y, address + 19.4));
	float occupied = smoothstep(0.41, 0.64, room * 0.23 + bank * 0.50 + lease * 0.27);
	vec3 lamp = tenancy_light(fract(lease * 2.79 + bank * 0.19 + seed));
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
	activity *= mix(1.0, suite_level(bank, seed), close_photo);
	if (kind!=13 && !atrium) {
		vec2 sight = vec2(angle,view.y)/max(0.22,abs(dot(normal,view)));
		vec4 box = vtx_room_box(fract(cells),sight*pitch.y/pitch,0.56,footprint,
			step(0.70,room)*occupied,bank);
		interior = vec3(vtx_room_luma(box,interior));
		interior *= 1.0-vtx_glass_reflectance(dot(normal,view));
	} else {
		interior = balanced_photo(interior, vec3(1.0));
	}
	vec3 glass = vec3(0.007, 0.018, 0.031) + reflection * vec3(0.45, 0.75, 0.95) * (0.33 + 0.42 * fresnel)
		+ tint * vec3(0.12, 0.16, 0.21);
	float energy = occupied * activity * (1.15 + 1.17 * night_amount) * (1.0 - 0.53 * fresnel);
	glass += interior * lamp * (mix(0.24, 0.06, night_amount) + energy);
	if (kind == 12) {
		// Recessed working light behind the Parallax curtain wall.
		float ceiling = ribbon(vertical - pitch.y * 0.88, pitch.y, 0.085);
		glass += lamp * energy * ceiling * 0.37;
	} else if (atrium) {
		float wall_wash = 1.0 - smoothstep(0.03, 0.42, abs(fract(cells.x - 0.09 * angle) - 0.5));
		float threshold = 1.0 - smoothstep(0.0, 0.44, fract(cells.y));
		glass = interior * mix(vec3(1.15, 0.94, 0.75), lamp, 0.35) * (0.90 + night_amount * 0.38)
			+ reflection * vec3(0.45, 0.61, 0.96) * (0.09 + 0.27 * fresnel);
		glass += VTX_WORK_LIGHT * (0.08 + 0.48 * wall_wash) * (0.35 + threshold)
			* smoothstep(0.28, 0.89, night_amount) * close_photo * activity * (1.0 - fresnel);
	} else {
		float downlight = ribbon(vertical - pitch.y * 0.86, pitch.y, 0.070);
		glass += lamp * energy * downlight * 0.24;
	}
	float frame = max(ribbon(across, pitch.x, kind == 12 ? 0.10 : 0.068),
		ribbon(vertical, pitch.y, kind == 12 ? 0.20 : 0.15));
	float fins = ribbon(axis, pitch.x * 4.0, 0.12);
	vec3 surround = sample_tiled(ceramic, vec2(axis, height) / 2.8) * (0.28 + 0.41 * direct);
	vec3 frame_finish = (atrium ? vec3(0.028, 0.041, 0.053) : vec3(0.035, 0.042, 0.055))
		+ surround * vec3(0.46, 0.33, 0.26);
	glass = mix(glass, frame_finish, frame * 0.86);
	glass = mix(glass, surround * vec3(1.08, 0.91, 0.75) + reflection * 0.10, fins * 0.70);
	if (has_bounds && last_floor - first_floor > 18.0 && (kind == 12 || kind == 20)) {
		vec3 accent = frontage_hue(floor(seed * 4095.0 + 0.5));
		glass = swept_collar(glass, reflection, vertical, last_floor - first_floor,
			pitch.y * (kind == 12 ? 5.0 : 8.0), seed, accent, 0.84, 0.16 + 0.84 * night_amount);
	} else {
		glass += lamp * ribbon(vertical, pitch.y * (kind == 12 ? 3.0 : 8.0), 0.104) * 0.26;
	}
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
	vec2 repeat_size = shop ? vec2(16.7, 7.85) : vec2(17.85, 7.06);
	vec3 tangent = normalize(vec3(normal.z, 0.00001, -normal.x));
	vec2 frontage = wall / repeat_size + vec2(floor(seed * 5.0) * 0.20, 0.0);
	float slot = shop ? mod(floor(facade.y) + floor(frontage.x), 2.0) :
		kind == 1 || kind == 3 || facade.y > 2.5 ? 3.0 : 2.0;
	vec2 uv = frontage + vec2(dot(view, tangent), view.y) * 0.008;
	vec2 tile = vec2(mod(slot, 2.0), 1.0 - floor(slot * 0.5)) * 0.50;
	vec2 local_uv = clamp(uv - floor(frontage), vec2(0.0), vec2(1.0));
	vec3 photo = sample_atlas(street_fronts, tile + 0.006 + local_uv * 0.488, dFdx(uv) * 0.488, dFdy(uv) * 0.488);
	// Only the photograph moves with the eye. Keep lamp, mullion and
	// occupancy boundaries on the same static, surveyed two-floor grid.
	vec2 pitch = repeat_size / vec2(5.0, 2.0);
	vec2 bays = frontage * vec2(5.0, 2.0);
	vec2 tenant = floor(bays / vec2(shop ? 5.0 : 2.0, 1.0));
	float room = room_hash(tenant + vec2(facade.y, seed));
	vec3 lamp = tenancy_light(fract(seed * 13.07 + tenant.x * 0.33 + tenant.y * 0.71));
	vec2 bay = fract(bays);
	float opening = smoothstep(0.11, 0.18, bay.x) * (1.0 - smoothstep(0.85, 0.92, bay.x))
		* smoothstep(0.11, 0.22, bay.y) * (1.0 - smoothstep(0.83, 0.93, bay.y));
	float rooms = shop ? mix(0.27, 1.03, room) : mix(0.058, 1.16, smoothstep(0.31, 0.71, room));
	float footprint = max(fwidth(wall.x), fwidth(wall.y));
	if (!shop && footprint < 1.4) {
		rooms *= room_activity(tenant, room, seed);
	}
	rooms *= mix(suite_level(room, seed), 1.0, smoothstep(0.54, 2.1, footprint));
	vec3 display = balanced_photo(photo, lamp);
	float lighting = ribbon(wall.y - pitch.y * 0.79, pitch.y, 0.071);
	vec3 daylight = mix(photo, display, opening * 0.68) * (0.85 + 0.64 * direct) + reflection * (0.026 + fresnel * 0.105);
	vec3 evening = photo * (shop ? 0.23 : 0.12) + vec3(0.009, 0.023, 0.035)
		+ opening * ((display * 1.78 + lamp * lighting * 0.58) * rooms + reflection * (0.21 + 0.32 * fresnel));
	vec3 finish = mix(daylight, evening, night_amount);
	float distant = distant_weight(bays);
	if (!shop && distant > 0.0) {
		vec3 far_window = distant_glazing(wall, seed, reflection,
			mix(density, 1.0, 0.63 * smoothstep(0.28, 0.89, night_amount)) * night_amount);
		finish = mix(finish, mix(photo * mix(0.17, 0.063, night_amount), far_window, 0.56), distant);
	}
	float mullions = max(ribbon(wall.y, pitch.y, 0.075), ribbon(wall.x, pitch.x, 0.042));
	vec3 steel = MERIDIAN_INK + reflection * vec3(0.14, 0.22, 0.29);
	finish = mix(finish, steel, mullions * 0.76);
	vec3 accent = frontage_hue(floor(seed * 4095.0 + 0.5));
	if (shop) {
		float px = max(0.015, fwidth(wall.y) * 0.63);
		finish = mix(finish, steel, vtx_cut(abs(wall.y - 4.33), 0.26, px));
		finish += accent * (0.21 + 0.67 * night_amount) * inlaid_light(wall.y - 4.19, 0.064, px);
	} else if (facade.w > 16.0) {
		float interval = pitch.y * (kind == 5 ? 8.0 : 5.0);
		finish = swept_collar(finish, reflection, wall.y, facade.w, interval, seed, accent,
			kind == 5 ? 1.14 : 0.72, 0.19 + 1.04 * night_amount);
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
		surface = landmark_surface(UV, normal, view, fresnel, reflection, COLOR.rgb);
	}
	vec3 local_temperature = mix(vec3(1.0), vec3(0.91) + neighbouring_light.rgb * 0.18,
		smoothstep(0.04, 0.65, neighbouring_light.a) * 0.66);
	surface *= local_temperature;
	if (meridian_detail && night_amount > .35) {
		// Keep steel in shadow, expose lit rooms and separate groups of offices.
		float weight = smoothstep(.35,.99,night_amount);
		float luma = dot(surface,vec3(.2126,.7152,.0722));
		float core = 1.-smoothstep(.18,1.16,length((vec2(site.x,-site.z)-vec2(0.,2280.))/vec2(1370.,1190.)));
		float lit = smoothstep(.05,.46 - .16*core,luma);
		float key = floor(facade.z*4095.+.5)/4095.;
		vec3 tone = venue_colour(key,0.);
		float vertical = 1. - abs(normal.y);
		vec3 steel = surface*vec3(.39,.64,.90) + reflection*vec3(.014,.021,.028)*fresnel;
		vec3 lamps = surface*mix(vec3(1.08,1.16,1.24),tone*1.74,.38*vertical);
		float face_power = mix(.85,1.66,core);
		vec3 night = mix(steel,lamps * mix(1.,face_power,vertical),lit);
		// Let bright metallic trim and upper collars carry the accent across a block.
		if (facade.x < 10.5 || facade.x == 31.) {
			float trim = smoothstep(.54,1.48,luma);
			// Only selected crown strips carry a moving highlight. Independent from traffic signals.
			float chase = fract(key*19. + city_seconds*mix(.085,.18,key) - site.y*.009);
			float accent = smoothstep(.0,.045,chase) * (1.-smoothstep(.045,.24,chase));
			float gain = 1. + step(.56,fract(key*73.)) * accent * (.41+core*.82);
			night = mix(night,tone*(luma + .92)*face_power*gain,.69*trim*vertical);
		}
		surface = mix(surface,night,weight);
	}
	ALBEDO = blue_hour ? vtx_twilight_haze(surface, site, CAMERA_POSITION_WORLD) :
		vtx_aerial_haze(surface, site, CAMERA_POSITION_WORLD, night_amount);
}
