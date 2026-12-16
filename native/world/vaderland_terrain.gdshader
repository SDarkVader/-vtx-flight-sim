shader_type spatial;
render_mode unshaded, fog_disabled;

#include "res://world/meridian_spill.gdshaderinc"
#include "res://world/vaderland_haze.gdshaderinc"
#include "res://world/vaderland_cloud_light.gdshaderinc"
#include "res://world/vaderland_iris_ground.gdshaderinc"
#include "res://world/vaderland_rock.gdshaderinc"
#include "res://shaders/vtx_basalt_core.gdshaderinc"

#include "res://world/vaderland_city_density.gdshaderinc"
uniform sampler2D court_field : filter_linear, repeat_disable;
uniform bool use_courts = false;
uniform sampler2D forecourt_light : hint_default_white, filter_linear_mipmap, repeat_disable;
#include "res://world/vaderland_airside.gdshaderinc"
uniform bool marina_survey = false;
uniform sampler2D coast_field : filter_linear, repeat_disable;
uniform vec3 coast_grid = vec3(0.0);
uniform float tide_level;
uniform vec2 sea_limit;

// Same surveyed coverage and photographed materials as landscape.js's V33 terrain.
uniform sampler2D soil_field : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform sampler2D verge_field : hint_default_black, filter_linear, repeat_disable;
uniform sampler2D sealed : hint_default_black, filter_linear, repeat_disable;
uniform float soil_pitch = 186.0;
uniform sampler2D soil_scan : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D upland : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D gneiss : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D court_stone : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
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
// Set only on a private copy for locally surveyed cut-ins.
uniform vec3 review_patch = vec3(0.0);
varying vec2 cut_local;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	normal_site = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	cut_local = VERTEX.xz;
	if (review_patch.z > 0.) {
		vec2 d = abs(site.xz - review_patch.xy);
		float edge = max(d.x,d.y)-review_patch.z;
		VERTEX.y += .24*smoothstep(-3.,-.1,edge)-.62*smoothstep(0.,.55,edge);
	}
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
	return 0.52 * field_noise(uv) + 0.27 * field_noise(uv * 2.07 + 23.0) +
		0.14 * field_noise(uv * 4.1 + 91.0) + 0.07 * field_noise(uv * 8.3);
}

// Road woodland-dressing.js. Leave the runway approaches, town and high slopes exposed.
vec3 valley_ground(vec3 base, vec3 substrate, vec2 survey, float height, float slope,
		float pattern, float grain, float variation, float town) {
	float meadow = (1.0 - smoothstep(0.085, 0.36, slope)) * (1.0 - smoothstep(600.0, 1040.0, height));
	if (meadow <= 0.0 || town >= 1.0) {
		return base;
	}
	float ridge = abs(field_noise(survey * 0.0039 + vec2(variation * 1.7, 3.7)) - 0.48);
	float drainage = (1.0 - smoothstep(0.020, 0.12, ridge)) * (1.0 - smoothstep(0.10, 0.22, slope));
	float grass_line = smoothstep(12.0, 47.0, height) * (1.0 - smoothstep(560.0, 960.0, height));
	float wood = smoothstep(0.37, 0.75, pattern + 0.18 * grain + 0.08 * drainage) * grass_line;
	vec3 moss = mix(vec3(0.028, 0.063, 0.031), vec3(0.095, 0.123, 0.053), variation);
	vec3 prairie = mix(vec3(0.089, 0.126, 0.049), vec3(0.20, 0.191, 0.083), smoothstep(0.20, 0.70, grain));
	vec3 turf = mix(prairie, moss, wood * 0.82);
	float earth = smoothstep(0.56, 0.83, variation + 0.20 * slope) * (1.0 - wood * 0.45);
	vec3 soil = mix(vec3(0.087, 0.076, 0.058), vec3(0.167, 0.128, 0.081), grain);
	turf = mix(turf, soil, earth * 0.46) * mix(vec3(1.0), clamp(substrate * 4.6, vec3(0.47), vec3(1.55)), 0.52);
	float approach = (1.0 - smoothstep(220.0, 470.0, abs(survey.y))) * (1.0 - smoothstep(3950.0, 4750.0, abs(survey.x)));
	return mix(base, turf, 0.69 * meadow * (1.0 - town) * (1.0 - approach * 0.79));
}

// The 8 m field stores building apron, wall contact and street shoulder respectively.
// Join facing aprons over narrow paths. One nearby building cannot fill an open park.
float court_coverage(vec2 uv, vec3 places, float occupied) {
	float paved = max(places.r, places.b * 0.86);
	if (paved < 0.37 && occupied > 0.08) {
		vec2 dx = vec2(2.0 / 825.0, 0.0);
		vec2 dy = vec2(0.0, 2.0 / 450.0);
		float east_west = min(textureLod(court_field, uv - dx, 0.0).r, textureLod(court_field, uv + dx, 0.0).r);
		float north_south = min(textureLod(court_field, uv - dy, 0.0).r, textureLod(court_field, uv + dy, 0.0).r);
		paved = max(paved, max(east_west, north_south) * 0.68 * smoothstep(0.08, 0.42, occupied));
	}
	return smoothstep(0.08, 0.31, paved);
}

// Footways and court paving share a single photographed joint pattern.

float cliff_erosion(vec2 uv) {
	return 0.68 * field_noise(uv) + 0.32 * field_noise(uv * 2.09 + vec2(23.0, 7.0));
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
	vec3 face = abs(normalize(cross(dFdx(site), dFdy(site))));
	float face_slope = 1.0 - face.y;
	vec2 map_uv = vec2(survey.x, -survey.y) / map_span + 0.5;
	// Ease the last texel into open terrain outside the measured square.
	// Clamping that texel across the whole backdrop would draw straight bands.
	float rim_m = max(abs(survey.x), abs(survey.y)) - map_span * 0.5;
	float surveyed = 1.0 - smoothstep(0.0, 60.0, rim_m);
	// The old whole-map civic raster includes rectangular lot bounds,
	// even around round buildings. Hand off to the wall-outline survey
	// before mixing soil and turf, otherwise the old squares show through.
	vec2 court_uv = (survey - vec2(-3300.0, 1400.0)) / vec2(6600.0, 3600.0);
	vec2 edge_m = min(court_uv, vec2(1.0) - court_uv) * vec2(6600.0, 3600.0);
	float court_blend = use_courts ? smoothstep(0.0, 110.0, min(edge_m.x, edge_m.y)) : 0.0;
	vec2 urban = texture(civic, map_uv).rg * surveyed * (1.0 - court_blend);
	vec2 occlusion = mix(vec2(1.0), texture(relief, map_uv).rg, surveyed);
	vec2 footprint = fwidth(survey);
	vec2 survey_dx = dFdx(survey);
	vec2 survey_dy = dFdy(survey);
	vec2 height_d = vec2(dFdx(height), dFdy(height));
	float pixel_m = max(footprint.x, footprint.y);
	float face_pixel_m = max(pixel_m, abs(height_d.x) + abs(height_d.y));
	float pattern = strata_noise(survey * 0.0016);
	float variation = strata_noise(survey * 0.009 + pattern * 4.0);
	vec2 grain_uv = survey * 0.095 + 17.0;
	float grain = field_noise(grain_uv);
	if (pixel_m < 2.6) {
		float fine = 0.27 * field_noise(grain_uv * 2.07 + 23.0) + 0.14 * field_noise(grain_uv * 4.1 + 91.0)
			+ 0.07 * field_noise(grain_uv * 8.3);
		grain = mix(grain * 0.52 + fine, grain, smoothstep(0.4, 2.6, pixel_m));
	}
	grain = mix(grain, 0.5, smoothstep(3.5, 10.0, pixel_m));

	// Dephase the photograph along the drainage field. Keep its real
	// gradients at grazing angles, with broad leeward colours at distance.
	vec2 mantle = site.xz + vec2(variation - .5, pattern - .5) * vec2(7.1, 15.3);
	vec3 substrate = texture(upland, mantle * 0.088).rgb;
	float distant_sod = smoothstep(.13, 1.45, pixel_m);
	substrate = mix(substrate, vec3(.186, .202, .117), .53 * distant_sod);
	vec3 grass = mix(vec3(0.018, 0.055, 0.032), vec3(0.212, 0.215, 0.062),
		smoothstep(0.27, 0.69, variation + pattern * 0.13));
	grass *= mix(vec3(1.0), clamp(substrate * 4.5, vec3(0.42), vec3(1.6)), 0.68);
	grass = valley_ground(grass, substrate, survey, height, slope, pattern, grain, variation, max(urban.r, urban.g));
	float coast = 1.0 - smoothstep(0.52, 1.0, length((survey - vec2(-30.0, -493.0)) / vec2(626.0, 340.0)));
	// Keep the physical loose-soil field. Dry meadow first turns to straw,
	// then exposes the original quarry scan between the surviving clumps.
	float cover = (1.0 - smoothstep(0.07, 0.26, max(slope, face_slope)))
		* (1.0 - smoothstep(580.0, 960.0, height)) * (1.0 - max(urban.r, urban.g)*(1.0-coast));
	// Match the instance mask. Sheltered verges retain sod longer. The
	// loose-soil and sealed channels are unchanged by this appearance pass.
	vec2 verge = textureLod(verge_field,survey/map_span+.5,0.).rg;
	float road_edge_m = 24.-32.*verge.r;
	verge = vec2(1.-smoothstep(2.,15.,road_edge_m),verge.g)*surveyed;
	float grade = length(normal.xz)/max(normal.y,.05);
	float grit = smoothstep(.045,.24,grade);
	float weathering = verge.r*(1.-.62*verge.g);
	float fetch = dot(normal.xz,vec2(-.928,.371));
	float exposed = smoothstep(.018,.39,fetch)*(1.-verge.g);
	// The Landing lawn has its own colour, but shares the photograph and
	// metre-scale relief of the meadow beneath it. Carry those channels
	// through the tint pass instead of wiping them out at the water's edge.
	float turf_relief = 0.0;
	float thatch_gain = 1.0;
	float worn_bank = 0.0;
	vec3 bank_soil = vec3(0.);
	if (cover > 0.0 && pixel_m < 4.8) {
		const mat2 turf_turn = mat2(vec2(0.8,-0.6),vec2(0.6,0.8));
		vec2 skew = turf_turn * (survey + vec2(15.0, -10.0) * (variation - .5));
		vec2 skew_dx = turf_turn * survey_dx;
		vec2 skew_dy = turf_turn * survey_dy;
		float field = textureGrad(soil_field, survey / soil_pitch, survey_dx / soil_pitch, survey_dy / soil_pitch).r;
		float frequency = 6.35 / soil_pitch;
		float flecks = textureGrad(soil_field, skew * frequency + vec2(0.37,0.23),
			skew_dx * frequency, skew_dy * frequency).r;
		float dirt = mix(field, flecks, 0.35);
		float clumps = mix(field_noise(skew * 0.32 + grain * 0.75), 0.5, smoothstep(0.42, 1.7, pixel_m));
		float open_ground = 1.0 - textureLod(sealed,survey/map_span+0.5,0.0).r;
		float shoulder = 1.-smoothstep(3.+1.5*grit,10.+2.*grit,road_edge_m);
		open_ground = mix(open_ground,smoothstep(-.5,1.5,road_edge_m),verge.r);
		float straw = smoothstep(0.42, 0.77, dirt + 0.07*(clumps-0.5));
		float warm = clamp(0.51*straw + 0.28*variation + 0.21*grain, 0.0, 1.0);
		vec3 turf = mix(vec3(0.038,0.093,0.030), vec3(0.179,0.163,0.054), warm);
		turf = mix(grass, turf, 0.58) * (0.75 + 0.36*clumps + 0.14*grain);
		// Break up the near-field repeat with the meter and field scales of the
		// upland photograph. Use the actual rotated gradients at grazing angles.
		vec3 meadow = textureGrad(upland, skew*0.043 + vec2(0.37,0.61), skew_dx*0.043, skew_dy*0.043).rgb;
		const vec3 luma = vec3(1.94,5.66,0.65);
		float tuft = clamp(dot(meadow,luma),.20,1.86);
		float mass = smoothstep(.22,.79,.46*clumps+.29*field+.25*flecks+.14*(tuft-.8));
		float resolved = 1.0-smoothstep(.84,3.2,pixel_m);
		thatch_gain = mix(1.,clamp(.45+.42*tuft+.46*mass,.56,1.62),resolved*(1.-.58*distant_sod));
		turf *= thatch_gain;
		turf_relief = (.046*(mass-.5)+.019*(tuft-.8))*resolved;
		if (pixel_m < 0.95) {
			vec2 leaf_uv = skew*0.68 + vec2(.39,-.21)*field + vec2(.07,.13)*clumps;
			vec3 leaf = textureGrad(upland, leaf_uv, skew_dx*0.68, skew_dy*0.68).rgb;
			float detail = clamp(dot(leaf,luma), 0.18, 1.95);
			float near_grain = 1.0 - smoothstep(0.21, 0.95, pixel_m);
			float bare = smoothstep(.54,.8,dirt+.175*weathering+.075*grit+.06*(clumps-.5)+.047*(.94-detail));
			bare *= open_ground * (1.0 - 0.57*smoothstep(0.07,0.52,pixel_m));
			float wash = smoothstep(.18,.71,clumps+.26*(grain-.5)+.15*exposed);
			bare = max(bare,open_ground*shoulder*verge.r*(.45+.53*wash));
			float tips = clamp(.31 + .87*detail,.49,1.93);
			vec3 sod = turf * tips;
			vec3 soil = textureGrad(soil_scan, survey*.37 + vec2(-.27,.33)*field, survey_dx*.37, survey_dy*.37).rgb;
			vec3 humus = soil * mix(vec3(0.75,0.81,0.69), vec3(1.11,1.13,0.98), grain);
			// Loose fines settle on the low side of rough routes. On a
			// rising rocky shoulder replace the fines with fractured stone.
			if (verge.r>.018) {
				vec2 chips = textureGrad(gneiss,skew*.81,skew_dx*.81,skew_dy*.81).rg;
				float bank = .62*grit+.24*clumps+.26*exposed;
				float scatter = smoothstep(.13,.67,verge.r+grain*.25-.16);
				float rock = smoothstep(.29,.78,bank+chips.g-.2);
				vec3 pebble = mix(vec3(.052,.047,.042),vec3(.18,.166,.145),chips.r*2.15);
				pebble = mix(pebble,vec3(.18,.205,.235)*(.41+chips.g*2.36),rock);
				vec3 fines = mix(vec3(.076,.064,.052),vec3(.214,.172,.127),wash);
				fines *= clamp(.43+chips.r*2.1,.51,1.42);
				humus = mix(humus,fines,shoulder*scatter*(.67-.39*verge.g));
				humus = mix(humus,pebble,scatter*(.29+.66*rock));
				sod *= 1.-.26*scatter*(1.-rock);
			}
			turf = mix(turf, mix(sod,humus,bare), near_grain);
			// Lower the optical surface where the weathered soil is exposed.
			// Fade the small slopes before they sparkle on a fast approach.
			float leaf_m = .009*(detail-.8);
			float earth_m = .007*(clamp(dot(humus,luma),.16,1.65)-.6);
			turf_relief += mix(leaf_m,earth_m,bare)*(1.-smoothstep(.018,.21,pixel_m))-.025*bare*near_grain;
			thatch_gain *= mix(1.,tips,near_grain);
			worn_bank = near_grain*bare;
			bank_soil = humus;
		}
		grass = mix(grass, turf, cover * (1.0 - smoothstep(1.7, 4.8, pixel_m)));
	}
	// Damp spruce hollows, warm upland shoulders and pale summer
	// grasses in exposed cols. Preserve the designed airport/urban lawns.
	float uncultivated = (1.-max(urban.r,urban.g))*smoothstep(8.,67.,height);
	float lee = max(verge.g,smoothstep(.08,.43,-fetch));
	float weather_factor = (exposed*.69 + grit*.28) * uncultivated;
	grass *= mix(vec3(1.),vec3(.76,.96,.91),lee*uncultivated*.71);
	grass *= mix(vec3(1.),vec3(1.39,1.07,.80),weather_factor);
	float ward_patch = strata_noise(survey * 0.006 + 11.0);
	float ward_green = field_noise(survey * 0.013 + 5.0);
	// Banks of paler dry grass and darker mineral-rich drainage survive
	// the transition from the near-field tufts to an aerial silhouette.
	float runnel = abs(ward_patch + .24*(variation-.5) + .06*(grain-.5) - .49);
	float hollow = 1.-smoothstep(.012, .087, runnel);
	float open_meadow = cover * (1.-coast) * (1.-verge.r) * smoothstep(12., 54., height);
	float straw_bank = smoothstep(.47,.74,.47*ward_green+.53*variation+.16*grit);
	grass *= mix(vec3(1.),mix(vec3(.77,.94,.98),vec3(1.38,1.19,.89),straw_bank),open_meadow);
	grass *= 1.-.29*hollow*open_meadow;
	vec3 ward = mix(vec3(0.060, 0.064, 0.070), vec3(0.115, 0.100, 0.084),
		smoothstep(0.40, 0.64, ward_patch)) * (0.85 + 0.25 * grain);
	ward = mix(ward, vec3(0.035, 0.060, 0.034), smoothstep(0.58, 0.74, ward_green) * 0.70);
	grass = mix(grass, vec3(0.085, 0.094, 0.105) * (0.74 + 0.4 * grain), urban.g * 0.80);
	grass = mix(grass, ward, urban.r * 0.91);
	// Arrival lawn and rough, damp harbour turf from Road's full coastal pass.
	if (coast > 0.0) {
		float apron_lawn = 1.0 - smoothstep(0.73, 1.0, length((survey - vec2(0.0, -397.0)) / vec2(390.0, 162.0)));
		float shelter = 0.69 * field_noise(survey * 0.026 + vec2(19.0, 7.0)) + 0.31 * variation;
		float damp = smoothstep(0.28, 0.72, shelter + 0.16 * (1.0 - smoothstep(1.0, 11.0, height)));
		vec3 field = mix(vec3(0.148, 0.133, 0.069), vec3(0.046, 0.095, 0.054), damp);
		float thatch = smoothstep(0.37, 0.74, field_noise(survey * 0.43 + 3.0) * 0.72 + grain * 0.28);
		field *= 0.79 + 0.39 * mix(thatch, 0.5, smoothstep(0.55, 2.0, pixel_m));
		vec3 cut = mix(vec3(0.042, 0.086, 0.048), vec3(0.108, 0.143, 0.060), shelter);
		cut *= 1.0 + 0.053 * cos(dot(survey, vec2(0.025, 0.046)) + (shelter - 0.5) * 0.65);
		vec3 planted = mix(field, cut, apron_lawn) * mix(vec3(1.0), clamp(substrate * 4.8, vec3(0.50), vec3(1.61)), 0.54);
		// The maintained strip has short thatch. Exposed banks retain
		// intervening mineral patches and the coarse grit beside the road.
		planted *= mix(1.,clamp(thatch_gain,.38,2.05),cover*(.89-.21*apron_lawn));
		planted = mix(planted,bank_soil,worn_bank*cover*(.94-.44*apron_lawn));
		grass = mix(grass, planted, coast * (1.0 - smoothstep(0.04, 0.29, slope)) * 0.89);
	}

	float outcrop = smoothstep(0.035, 0.22, slope + variation * 0.075) * smoothstep(85.0, 305.0, height)
		+ 0.48 * smoothstep(520.0, 920.0, height);
	float gorge = 1.0 - smoothstep(0.64, 1.0, length((survey - vec2(-4950.0, 3580.0)) / vec2(820.0, 1130.0)));
	float exposure = smoothstep(0.065, 0.31, slope) * gorge;
	// Keep the sharp low gorge walls. Above the treeline use interpolated
	// slopes for both rock and snow so survey triangles cannot tint a ridge.
	float wall = smoothstep(0.25, 0.65, mix(face_slope, slope, alpine_rock));
	outcrop = max(outcrop, max(exposure, wall));
	outcrop = max(outcrop,weathering*smoothstep(.19,.45,grade)*(.59+.36*grain));
	float gully_light = 0.0;
	float gully_scour = 0.0;
	float rock_texture = 0.16;
	vec3 rock_dx = vec3(survey_dx.x, height_d.x, -survey_dx.y);
	vec3 rock_dy = vec3(survey_dy.x, height_d.y, -survey_dy.y);
	// Break the synchronous horizontal rows on distant walls. Bend the
	// broad lenses only, leaving the fine stone at its measured scale.
	vec3 fold_site = site + vec3(21.*(ward_patch-.5),
		dot(survey,vec2(.143,-.097)) + 49.*(variation-.5), 37.*(pattern-.5));
	vec3 fold_dx = dFdx(fold_site);
	vec3 fold_dy = dFdy(fold_site);
	float mineral_relief = 0.0;
	float crevice = 0.0;
	vec3 ground = grass;
	if (outcrop > 0.001) {
		vec3 weights = pow(mix(abs(normal), face, wall * 0.8 * (1.0 - alpine_rock)), vec3(4.0));
		weights /= max(dot(weights, vec3(1.0)), 0.001);
		// Broad lenses remain in the distant ridges. Resolve a second
		// scan in the foreground on benches as well as upright faces.
		vec3 lens = vtx_mineral(gneiss, fold_site, fold_dx, fold_dy, weights, 0.014);
		vec3 detail = lens;
		float resolve = 1.0 - smoothstep(0.065, 0.72, face_pixel_m);
		mineral_relief = 0.287 * (lens.g - 0.16);
		if (resolve > 0.0) {
			vec3 chips = vtx_mineral(gneiss, site, rock_dx, rock_dy, weights, 0.241);
			detail = mix(lens, chips, 0.56 * resolve);
			mineral_relief += 0.042 * (chips.g - 0.16) * resolve;
		}
		rock_texture = dot(detail, vec3(0.30, 0.57, 0.13));
		float layer = fold_site.y + strata_noise(survey * 0.0021 + 7.0) * 52.0;
		float strata = strata_noise(vec2(layer * 0.027, dot(survey,vec2(.009,.014)) + .73*ward_green));
		float bed = field_noise(vec2(layer * 0.36, (survey.x - survey.y) * 0.009));
		bed = mix(bed, 0.5, smoothstep(0.78, 3.2, face_pixel_m));
		float steep = max(wall, smoothstep(0.22, 0.72, slope));
		float gully = 0.5;
		if (steep > 0.0) {
			// World-fixed erosion follows either cliff face as the normal turns.
			float fault = 0.46 * (strata - 0.5);
			vec2 east = vec2(survey.y * 0.048 + fault, height * 0.020 + survey.y * 0.006);
			vec2 north = vec2(survey.x * 0.048 + fault + 17.0, height * 0.020 - survey.x * 0.006 + 11.0);
			vec2 sides = weights.xz / max(weights.x + weights.z, 0.001);
			gully = dot(sides, vec2(cliff_erosion(east), cliff_erosion(north)));
		}
		// Slate and pale granite share the bedding, with thinner iron
		// lenses. Keep the broad colour changes off the height contours.
		float feldspar = smoothstep(0.29, 0.73, 0.37 * strata + 0.41 * variation + .22*gully + .76 * (lens.r - 0.16));
		vec3 rock = mix(vec3(0.052, 0.067, 0.087), vec3(0.241, 0.234, 0.224), feldspar);
		float oxide = smoothstep(0.56, 0.82, 0.58 * bed + 0.42 * gully);
		rock = mix(rock, vec3(0.242, 0.157, 0.102), 0.49 * oxide);
		rock *= mix(1.0, 0.68 + 0.57 * gully, steep) * clamp(0.39 + detail * 3.75, vec3(0.53), vec3(1.72));
		crevice = (1.0 - smoothstep(0.18, 0.49, 0.68 * gully + 0.84 * rock_texture)) * steep;
		// Breaks in the same tilted bedding carry across adjoining
		// triangles. Narrow rifts disappear before becoming sub-pixel.
		if (steep > .09 && face_pixel_m < .64) {
			float fold = layer*.517+.57*strata+.09*grain+.27*lens.g;
			float rift = abs(fract(fold)-.5);
			float span = max(.018,face_pixel_m*.39);
			float shadow = (1.-smoothstep(.016,.026+span,rift))*(1.-smoothstep(.13,.56,face_pixel_m));
			float lip = smoothstep(.02,.075,rift)*(1.-smoothstep(.075,.19,rift));
			float facing = max(0.,dot(normal,sun_direction));
			rock *= 1.+steep*(.26*lip*facing-.31*shadow)*(.4+.6*bed);
			crevice = max(crevice, steep * shadow);
			mineral_relief -= 0.032 * shadow;
		}
		float ledge = smoothstep(0.60, 0.80, normal.y) * (1.0 - smoothstep(0.88, 0.96, normal.y))
			* smoothstep(0.42, 0.62, strata_noise(survey * 0.031 + 2.0));
		if (ledge > 0.0) {
			vec3 moss = mix(vec3(0.022, 0.058, 0.041), vec3(0.104, 0.134, 0.056), strata_noise(survey * 0.07));
			rock = mix(rock, moss, ledge * 0.78);
		}
		float scree = smoothstep(0.16, 0.30, slope) * (1.0 - smoothstep(0.44, 0.58, slope));
		if (scree > 0.0) {
			scree *= smoothstep(0.52, 0.68, strata_noise(survey * 0.018 + 3.0));
			float gravel = smoothstep(0.08, 0.27, rock_texture + 0.09 * (grain - 0.5));
			rock = mix(rock, vec3(0.235, 0.225, 0.215) * (0.68 + 0.62 * gravel), scree * 0.55);
		}
		ground = mix(grass, rock, clamp(outcrop, 0.0, 1.0));
		if (exposure > 0.0) {
			float bedding = strata_noise(vec2(survey.x * 0.023 + survey.y * 0.007, height * 0.15 + survey.x * 0.017));
			vec3 bedrock = mix(vec3(0.043, 0.073, 0.083), vec3(0.32, 0.28, 0.22), smoothstep(0.23, 0.78, bedding + 0.16 * normal.x));
			ground = mix(ground, bedrock * clamp(0.39 + detail * 3.75, vec3(0.53), vec3(1.72)), exposure);
		}
		gully_light = (gully - 0.5) * steep;
		gully_scour = 0.5 * steep * gully;
	}
	float seam = strata_noise(vec2(survey.x * 0.012 + survey.y * 0.004 + height * 0.024,
		height * 0.013 - survey.y * 0.007));
	// Snow blown off the upwind face settles on lee shelves. Outcrops
	// interrupt the melt line without changing the surveyed ski mask.
	float drift_line = height + (seam - 0.42) * 440.0 - normal.z * 118.0 - slope * 350.0;
	drift_line += 79.0 * lee - 96.0 * exposed + 146.0 * (rock_texture - 0.16);
	float snow = smoothstep(690.0, 1070.0, drift_line);
	snow *= 1.0 - smoothstep(0.33, 0.81, slope + (seam - 0.50) * 0.38);
	snow *= mix(1.0, 0.45, smoothstep(0.55, 0.85, ward_patch + normal.x * 0.25)) * (1.0 - gully_scour);
	float drift = field_noise(vec2(survey.x * 0.11 - height * 0.17, survey.y * 0.16 + height * 0.09));
	drift = mix(drift, 0.5, smoothstep(1.8, 6.0, face_pixel_m));
	vec3 snow_color = mix(vec3(0.54, 0.645, 0.765), vec3(0.90, 0.92, 0.94), drift);
	snow_color *= 0.915 + 0.28 * clamp(rock_texture, 0.0, 0.55);
	ground = mix(ground, snow_color, snow);
	// Evaluate the relief gradient outside the material branch, then
	// fade it into the original face normal under snow and grass.
	float stone_cover = clamp(outcrop, 0.0, 1.0);
	float cavity = mix(1.0, vtx_stone_ao(rock_texture, crevice), stone_cover * (1.0 - snow));
	// Evaluate both gradients across the whole quad. Their weights follow
	// the optical cover only, leaving survey heights and ground contacts intact.
	vec3 turf_n = vtx_stone_normal(normal,rock_dx,rock_dy,turf_relief);
	vec3 sod_n = mix(normal,turf_n,cover*(1.-snow)*.84);
	vec3 facet_normal = vtx_stone_normal(normal, rock_dx, rock_dy, mineral_relief);
	vec3 lit_normal = normalize(mix(sod_n, facet_normal, stone_cover * (1.0 - 0.87 * snow)));
	float sunlit = clamp(max(0.0, dot(lit_normal, sun_direction)) + gully_light * 0.55, 0.0, 1.2);
	vec3 skylight = vec3(0.26, 0.39, 0.63) * occlusion.y;
	skylight = mix(skylight, vtx_stone_fill(occlusion.y, max(lit_normal.y, 0.0)), max(stone_cover, snow));
	sunlit *= 1.0 - 0.47 * vtx_cloud_path(site, sun_direction) * (1.0 - night_amount);
	vec3 rim = mix(vec3(1.93, 0.99, 0.49), vec3(1.62, 1.01, 0.63), max(stone_cover, snow)) * sunlit * occlusion.x;
	float blue_hour = mix(1.0, mix(0.075, 0.155, smoothstep(65.0, 480.0, height)), night_amount);
	vec3 lit = ground * (skylight * cavity + rim) * (0.88 + 0.19 * grain) * blue_hour;
	// The valley floor collects moisture. Exposed scree stays granular.
	// Modulate the view response with the same stone and soil already
	// sampled on this face. Resolve it out before it turns into sparkle.
	if (pixel_m < 1.1 && snow < 1. && uncultivated > .01) {
		vec3 eye = normalize(CAMERA_POSITION_WORLD-site);
		float rind = clamp(rock_texture*2.4,.08,.88);
		float pore = smoothstep(.19,.63,.33*variation+.46*grain+.21*rind);
		float dew = clamp(.71*lee+.38*(1.-exposed)*verge.r+.25*(1.-grit),0.,1.);
		float film = max(dew*pore, stone_cover*crevice)*(1.-snow)*uncultivated*(1.-smoothstep(.18,1.1,face_pixel_m));
		float grazing = pow(1.-clamp(dot(lit_normal,eye),0.,1.),4.);
		float facet = pow(max(0.,dot(lit_normal,normalize(eye+sun_direction))),mix(20.,74.,rind));
		float dew_cover = film * (1.0 - stone_cover);
		lit *= 1.0 - 0.19 * dew_cover;
		lit += (skylight * 0.053 * grazing + rim * 0.16 * facet) * dew_cover * blue_hour;
		if (stone_cover * film > 0.001) {
			vec3 wet_face = vtx_wet_basalt(rock_texture) * (skylight * cavity + rim);
			wet_face += vtx_wet_sheen(lit_normal, eye, sun_direction, rim, rock_texture) * cavity;
			lit = mix(lit, wet_face * blue_hour, stone_cover * film);
		}
	}
	// Same top-first contact field as the surveyed terminal hardstanding.
	vec2 court_span = vec2(960.0, 800.0);
	vec2 apron_uv = (survey + vec2(480.0, 660.0)) / court_span;
	vec2 apron_edge = min(apron_uv, 1.0 - apron_uv);
	float contact = smoothstep(0.0, 0.025, min(apron_edge.x, apron_edge.y));
	if (contact > 0.0) {
		vec2 apron_scale = vec2(1.0, -1.0) / court_span;
		vec2 shade = textureGrad(forecourt_light, vec2(apron_uv.x, 1.0 - apron_uv.y),
			survey_dx * apron_scale, survey_dy * apron_scale).rg;
		shade = mix(vec2(1.0), shade, contact);
		lit *= mix(vec3(0.52, 0.66, 0.88), vec3(1.0), shade.x) * mix(0.69, 1.0, shade.y);
	}

	// Lantern Marina's low sediment strand belongs to this surveyed parcel
	// alone. Filter the small grass flecks toward their mean in flight.
	if (marina_survey && abs(survey.x - 1023.0) < 185.0 && abs(survey.y + 1170.0) < 205.0) {
		float parcel = 1.0 - smoothstep(0.64, 1.0, length((survey - vec2(1023.0, -1170.0)) / vec2(185.0, 205.0)));
		float green = strata_noise(survey * 0.034 + vec2(4.3, 59.7));
		float flecks = mix(strata_noise(survey * 0.46), 0.5, smoothstep(0.25, 1.65, pixel_m));
		vec3 turf = mix(vec3(0.032, 0.071, 0.049), vec3(0.129, 0.174, 0.097), green) * (0.68 + 0.61 * flecks);
		float exposed = smoothstep(0.046, 0.29, slope + 0.075 * green);
		float sediment = strata_noise(vec2(survey.x * 0.028 + survey.y * 0.014, height * 0.156 + flecks * 0.12));
		vec3 grit = mix(vec3(0.040, 0.064, 0.076), vec3(0.191, 0.169, 0.130), sediment);
		float strand = 1.0 - smoothstep(6.0, 11.5, height);
		vec3 bank = mix(turf, grit, max(exposed, 0.86 * strand));
		bank *= mix(1.,clamp(thatch_gain,.45,1.88),.77*cover*(1.-strand)*(1.-exposed));
		bank = mix(bank,bank_soil,.81*worn_bank*cover*(1.-strand));
		bank *= mix(vec3(0.66, 0.69, 0.62), vec3(0.36, 0.40, 0.50), night_amount) * (0.66 + 0.74 * sunlit);
		lit = mix(lit, bank, parcel * 0.96);
	}

	// Low key paving and garden patches under the bright occupied frontage.
	float city = smoothstep(0.12, 0.75, max(urban.r, urban.g * 0.67)) *
		(1.0 - smoothstep(90.0, 215.0, height));
	vec3 courts = mix(vec3(0.052, 0.055, 0.062), vec3(0.130, 0.111, 0.093), ward_patch);
	courts = mix(courts, grass * 0.68, smoothstep(0.60, 0.74, ward_green) * 0.75);
	vec3 surface = mix(lit, courts * mix(vec3(1.0), vec3(0.36, 0.40, 0.47), night_amount), city * 0.74);
	// Road landscape.js uses the original 8 m south-first survey, not texture-flipped terrain UV.
	if (court_blend > 0.0) {
		vec4 plot = textureLod(court_field, court_uv, 0.0);
		vec3 places = plot.rgb;
		float occupied = vtx_city_light_at(survey).a;
		float hardscape = court_coverage(court_uv, places, occupied);
		// Keep the Lower Market meadow between its authored gravel walk and flower beds.
		vec2 lower_market = abs(survey - vec2(-1254.0, 1632.0));
		float meadow = (1.0 - smoothstep(32.0, 42.0, lower_market.x)) * (1.0 - smoothstep(25.0, 34.0, lower_market.y));
		hardscape *= 1.0 - meadow * (1.0 - smoothstep(0.25, 0.69, max(places.g, places.b)));

		// Road's displaced aggregate and wear scales beneath the surveyed footways.
		// Explicit gradients keep the grain stable across masks and at low viewing angles.
		const mat2 turn = mat2(vec2(0.86, -0.51), vec2(0.51, 0.86));
		vec2 wear_uv = turn * survey;
		float aggregate = textureGrad(gneiss, wear_uv / 1.27, turn * survey_dx / 1.27, turn * survey_dy / 1.27).r;
		float worn = textureGrad(upland, wear_uv / 6.8 + vec2(0.37, 0.63), turn * survey_dx / 6.8, turn * survey_dy / 6.8).r;
		// Map the actual three-by-six photo in the same handedness and
		// physical dimensions as the adjoining raised pavement.
		vec2 pitch = vec2(1./5.40,-1./5.28);
		vec3 stone_scan = textureGrad(court_stone,survey*pitch,survey_dx*pitch,survey_dy*pitch).rgb;
		float mineral = dot(stone_scan,vec3(.30,.58,.12));
		float tone = smoothstep(0.24, 0.75, strata_noise(survey * 0.0045 + 3.1) + 0.28 * (mineral - 0.33));
		vec3 basalt = mix(vec3(0.065, 0.077, 0.093), vec3(0.133, 0.149, 0.159), tone);
		vec3 stone = mix(vec3(0.095, 0.087, 0.078), vec3(0.199, 0.174, 0.146), tone);
		float sandstone = smoothstep(0.42, 0.69, strata_noise(survey * 0.011 + 17.0));
		vec3 paving = mix(basalt, stone, sandstone * (1.0 - 0.66 * places.b));
		paving *= (.59+.52*aggregate+.26*worn)*clamp(.21+stone_scan*11.6,vec3(.26),vec3(1.74));
		float edge_polish = smoothstep(.014,.097,mineral)*smoothstep(.15,.58,aggregate+.3*worn);
		float grazing = pow(1.-clamp(dot(normal,normalize(CAMERA_POSITION_WORLD-site)),0.,1.),3.);
		paving += mix(vec3(.084,.115,.162),vec3(.13,.071,.035),occupied)*grazing*edge_polish;
		// Occupancy controls the amount of formal paving and borrowed light.
		// Even an isolated, unlit ward still has a foundation and a footway.
		float density = smoothstep(.13,.65,occupied);
		float scuff = clamp(.48*grain+.32*worn+.20*aggregate,0.,1.)-.36;
		float contact_apron = smoothstep(.50,.87,places.r+.24*scuff);
		float lip = smoothstep(.46,.91,places.b+.15*scuff);
		float apron = max(contact_apron,lip);
		float sealed_court = mix(apron,hardscape,density);
		// A stores 1 - squared distance / 16² to the surveyed street links.
		// Leave a softer, broken gravel transition beyond the compacted core.
		float path = smoothstep(.776,.942,plot.a+.076*scuff);
		float fringe = smoothstep(.52,.86,plot.a+.14*scuff);
		float bed = smoothstep(.038,.62,max(places.r,places.b)*(1.+.38*scuff));
		float gravel = max(fringe, bed)*(.74+.23*grain);
		float work = max(max(gravel, path), sealed_court) * (1.-meadow*(1.-hardscape));
		vec3 fines = mix(vec3(.058,.055,.049),vec3(.178,.149,.106),
			smoothstep(.18,.74,.46*tone+.31*ward_green+.23*grain));
		fines *= clamp(.52+2.03*aggregate+1.18*worn,.53,1.41);
		vec3 footway = mix(fines, paving, .21+.57*path);
		vec3 court = mix(footway,paving,sealed_court);
		// The same daylight and cloud shadow as the adjoining hillside.
		// Limit work-light bounce to occupied frontage and keep wall contact dark.
		vec3 bounce = vec3(.48,.311,.187)*night_amount*occupied*max(places.r,.51*places.b);
		vec3 court_light = (skylight + rim)*blue_hour + bounce;
		surface = mix(surface,court*court_light*(1.-.56*places.g),work*court_blend);
	}
	if (fall_rock_count > 0 && outcrop > 0.01 &&
			all(greaterThanEqual(survey, fall_rock_bounds.xy)) && all(lessThanEqual(survey, fall_rock_bounds.zw))) {
		float wet = fall_rock_wetness(survey, grain, max(slope, face_slope)) * min(outcrop, 1.0);
		vec3 view = normalize(CAMERA_POSITION_WORLD - site);
		vec3 slick = vtx_wet_basalt(rock_texture) * (skylight * cavity + rim);
		slick += vtx_wet_sheen(lit_normal, view, sun_direction, rim, rock_texture) * cavity;
		surface = mix(surface, slick * blue_hour, wet);
	}
	vec2 piste_uv = (survey - alpine_bounds.xy) / alpine_bounds.zw;
	if (all(greaterThan(piste_uv, vec2(0.0))) && all(lessThan(piste_uv, vec2(1.0)))) {
		vec4 piste = textureGrad(alpine, piste_uv, survey_dx / alpine_bounds.zw, survey_dy / alpine_bounds.zw);
		vec3 trodden = vec3(0.145, 0.112, 0.072) * (0.45 + sunlit) * (0.81 + 0.19 * variation);
		surface = mix(surface, trodden, piste.a * (1.0 - night_amount) * 0.44);
		if (night_amount > 0.0 && dot(piste.rgb, vec3(1.0)) > 0.002) {
			vec2 scale = vec2(0.155, -0.155);
			float mineral = textureGrad(gneiss, survey * scale, survey_dx * scale, survey_dy * scale).r;
			float tone = clamp(dot(lit, vec3(0.2126, 0.7152, 0.0722)) * 6.0 / blue_hour, 0.0, 1.0);
			vec3 response = mix(vec3(0.61, 0.65, 0.68), vec3(0.94, 0.90, 0.83), mineral);
			surface += piste.rgb * response * min(night_amount * 1.42, 1.0) * 0.41
				* mix(0.62, 1.0, normal.y) * (0.67 + 0.31 * tone);
		}
	}
	if (painted_course && rim_m <= 0.0) {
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
	// Road's intertidal shingle on the actual opaque land/bed layer.
	// Limit it to the coastal distance field, keeping inland meadows dry.
	float above = height - tide_level;
	if (coast_grid.z > 0.0 && abs(above) < 3.0) {
		vec2 uv = ((survey - coast_grid.xy)*coast_grid.z + 0.5) / vec2(textureSize(coast_field, 0));
		if (all(greaterThanEqual(uv,vec2(0.0))) && all(lessThanEqual(uv,vec2(1.0)))) {
			float shore_m = textureLod(coast_field,uv,0.0).g;
			float reach = (1.0-smoothstep(12.0,35.0,shore_m)) * (1.0-smoothstep(2.0,3.0,abs(above)));
			// Coarse shoulders turn to finer deposits on sheltered shelves.
			// Bed, damp belt and dry land share the same scan and tide.
			vec3 weights = pow(abs(normal), vec3(4.0));
			weights /= max(dot(weights, vec3(1.0)), 0.001);
			vec3 stones = vtx_mineral(gneiss, site, rock_dx, rock_dy, weights, 0.117);
			if (face_pixel_m < 0.42) {
				vec3 chips = vtx_mineral(gneiss, site, rock_dx, rock_dy, weights, 0.686);
				stones = mix(stones, chips, 0.61 * (1.0 - smoothstep(0.046, 0.42, face_pixel_m)));
			}
			float loose = smoothstep(0.083, 0.254, stones.g + 0.077 * (grain - 0.5));
			float swash = above + 0.44 * (grain - 0.5) + 0.18 * (loose - 0.5);
			float band = reach * (1.0 - smoothstep(0.44, 2.42, swash));
			float wet = 1.0 - smoothstep(0.18, 0.91 + 0.59 * slope, swash);
			float submerged = 1.0 - smoothstep(-1.78, 0.03, above);
			vec3 shingle = mix(vec3(0.065, 0.066, 0.070), vec3(0.220, 0.194, 0.151), loose);
			shingle = mix(shingle * (0.78 + 0.47 * grain), vtx_wet_basalt(stones.g), wet);
			float shelter = vtx_stone_ao(stones.g, 1.0 - smoothstep(0.04, 0.13, stones.r));
			vec3 direct = vec3(1.05, 0.88, 0.67) * sunlit * occlusion.x;
			vec3 light = vtx_stone_fill(occlusion.y, max(normal.y, 0.0)) * shelter + direct;
			vec3 view = normalize(CAMERA_POSITION_WORLD - site);
			vec3 film = vtx_wet_sheen(lit_normal, view, sun_direction, direct, stones.g);
			vec3 finish = shingle * light + film * wet * (1.0 - submerged) * shelter;
			surface = mix(surface, finish * mix(1.0, 0.28, night_amount), band * 0.96);
		}
	}
	if (marina_survey && abs(height)<1.5) {
		surface = airside_ground(surface, survey, sun_direction, night_amount, pixel_m, true);
	}
	vec2 iris_q = iris_ground_local(survey);
	if (use_courts && iris_ground_site(iris_q)) {
		vec3 bed = iris_ground_profile(iris_q,survey.x<1000.0);
		// Crushed stone at the drain, worn fines through the service sweep.
		// Use explicit metre gradients across this small masked footprint.
		const mat2 roll = mat2(vec2(0.8,0.6),vec2(-0.6,0.8));
		vec3 chips = textureGrad(gneiss,roll*survey*0.73,roll*survey_dx*0.73,roll*survey_dy*0.73).rgb;
		vec3 fines = textureGrad(soil_scan,survey*0.216,survey_dx*0.216,survey_dy*0.216).rgb;
		float grit_m = clamp(dot(chips,vec3(0.59,1.62,0.19)),0.05,1.2);
		float fringe = bed.x + 0.64*(grain-0.5) + 0.37*(grit_m-0.46);
		float coverage = 1.0-smoothstep(-0.03,1.85,fringe);
		float shoulder = smoothstep(-0.65,0.72,fringe);
		float track = 1.0-smoothstep(0.15,1.2,abs(bed.x+1.75)+0.3*(grain-0.5));
		float stairs = 1.0-smoothstep(-0.74,-0.04,bed.z);
		vec3 worn = mix(vec3(0.083,0.083,0.081),vec3(0.194,0.174,0.141),0.26+0.40*track+0.31*stairs);
		worn *= 0.61+0.70*grit_m+0.17*grain;
		vec3 apron = mix(worn,mix(vec3(0.095,0.083,0.065),fines,0.57),shoulder);
		// Runoff collects in a narrow channel inside the rolled edge.
		// Resolve its two stone lips only while the footprint supports it.
		float waterline = bed.x+0.45;
		float damp = 1.0-smoothstep(0.04,0.43,abs(waterline)+0.11*(grain-0.5));
		float groove = air_stripe(waterline,0.060,pixel_m);
		float lip = air_stripe(abs(waterline)-0.107,0.033,pixel_m);
		apron *= (1.0-0.32*damp)*(1.0-0.58*groove+0.24*lip);
		float seat = smoothstep(-0.12,1.35,bed.y);
		vec3 light = skylight*(0.52+0.48*seat) + rim*(0.18+0.82*seat);
		vec3 finish = apron*light*blue_hour;
		finish += apron*vec3(0.28,0.19,0.115)*(1.0-smoothstep(0.2,6.5,bed.y))*night_amount;
		surface = mix(surface,finish,coverage);
	}
	if (review_patch.z > 0.) {
		vec2 d = abs(site.xz - review_patch.xy);
		if (max(d.x,d.y) > review_patch.z+.55) discard;
		// Quarry cut follows the shoulder of the road. Feather out to the
		// production highland surface well before the outer survey contour.
		float radius = length(cut_local*vec2(.92,1.15));
		vec3 fissure = texture(gneiss,cut_local/7.93).rgb;
		vec3 secondary = texture(gneiss,mat2(vec2(.85,-.53),vec2(.53,.85))*cut_local*.314).rgb;
		float cut = 1.-smoothstep(22.,49.,radius+8.*(grain-.5)+6.*(secondary.r-.25));
		float h = vtx_strata(site,normal,face_pixel_m);
		float frost, tide;
		vec4 bed = vtx_basalt_finish(site,normal,h,tide_level,frost,tide);
		vec3 cut_n = vtx_stone_normal(normal,rock_dx,rock_dy,(h*.14+fissure.g*.039)*rock_bump);
		float ao = mix(.30,1.,smoothstep(.18,.72,h));
		vec3 bounce = mix(vec3(.46,.54,.65),vec3(.29,.39,.55),night_amount);
		vec3 direct = mix(vec3(.83,.78,.70),vec3(.22,.38,.59),night_amount)*max(0.,dot(cut_n,sun_direction));
		vec3 rock = bed.rgb * (bounce*ao + direct) * clamp(.77+fissure.g*1.15,.75,1.18);
		rock += vtx_wet_sheen(cut_n,normalize(CAMERA_POSITION_WORLD-site),sun_direction,direct,secondary.r)*ao*(1.-bed.a);
		surface = mix(surface,rock,cut);
	}
	surface += pavement_spill(site, CAMERA_POSITION_WORLD, night_amount, cloud_drift_m)
		* (0.38 + 0.34 * clamp(surface.g * 12., 0., 1.)) * max(normal.y, 0.);
	vec3 shaded = vtx_aerial_haze(surface, site, CAMERA_POSITION_WORLD, night_amount);
	if (rim_m > 0.0) {
		// The visual apron reaches 300 grid cells (6 km) beyond the survey.
		// Meet the sky before its outermost row, including the corner wedges.
		vec3 air = vtx_below_horizon(normalize(site - CAMERA_POSITION_WORLD), night_amount);
		// Continue the sea at the two open chart edges. Elsewhere keep
		// dry lowland intact to the rim and round its outer silhouette
		// using the same world-space contours as the surrounding turf.
		vec2 from_chart = survey - sea_limit;
		float open_water = 1.0 - smoothstep(-45.0, 85.0, max(from_chart.x, from_chart.y));
		float shelf = mix(80.0, 475.0, smoothstep(0.25, 0.76, pattern + 0.20 * (variation - 0.5)));
		float shore = max(open_water, smoothstep(shelf - 36.0, shelf + 36.0, rim_m));
		float sea = shore * (1.0 - smoothstep(tide_level - 2.0, tide_level + 5.0, height));
		float reach = mix(2900.0, 5750.0, smoothstep(0.0, 150.0, height));
		shaded = mix(shaded, air, max(sea, smoothstep(80.0, reach, rim_m)));
	}
	ALBEDO = shaded;
}
