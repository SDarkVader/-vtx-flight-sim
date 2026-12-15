shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled;

#include "res://world/vaderland_haze.gdshaderinc"
#include "res://world/vaderland_cloud_light.gdshaderinc"

#include "res://world/vaderland_water_depth.gdshaderinc"
#include "res://world/vtx_palette.gdshaderinc"
uniform sampler2D avenue_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D avenue_night : source_color, filter_linear_mipmap, repeat_enable;
uniform bool meridian_reflection = false;
uniform sampler2D sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D race_flow : filter_linear_mipmap, repeat_disable;
uniform vec3 sun_direction = vec3(-0.873, 0.186, -0.451);
uniform float night_amount = 0.65;
uniform float ocean_span = 0.0;
uniform float scenery_time = 0.0;
uniform int gate_count = 0;
uniform vec3 gate_positions[16];
uniform vec3 gate_colors[16];
uniform int pier_count = 0;
uniform vec4 pier_bounds;
uniform vec4 pier_faces[12];
uniform vec2 pier_axes[12];
uniform float strip_height = 7.94;
uniform vec3 strip_color;
const float REFLECTION_REACH = 76.0;
const vec4 FLOW_BOUNDS = vec4(-660.0, -2310.0, 420.0, 700.0);
const vec2 REACH_AXIS = vec2(0.258819, 0.965926); // Survey's 75° axis.

vec3 reflected_sky(vec3 ray) {
	vec2 uv = vec2(atan(-ray.z, ray.x) / TAU, 1.0 - clamp(asin(max(ray.y, 0.0)) * 0.63662, 0.001, 0.999));
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	dx.x -= round(dx.x);
	dy.x -= round(dy.x);
	return mix(textureGrad(sky_day, uv, dx, dy).rgb, textureGrad(sky_night, uv, dx, dy).rgb, night_amount);
}

vec2 swell_slope(vec2 survey, vec2 direction, float wavelength, float phase_offset,
		float footprint) {
	float frequency = TAU / wavelength;
	float phase = frequency * dot(survey, direction) - sqrt(9.81 * frequency) * scenery_time + phase_offset;
	float reach = max(footprint, max(abs(dFdx(phase)), abs(dFdy(phase))) / frequency);
	return direction * cos(phase) * (1.0 - smoothstep(0.12, 0.46, reach / wavelength));
}

// Flow can stretch a cell far more than the unadvected survey footprint.
vec2 filtered_chop(vec2 uv) {
	vec2 p = uv * 1.13;
	float cells = max(length(dFdx(p)), length(dFdy(p)));
	return (vec2(swell(p), swell(p + 41.7)) - 0.5) * (1.0 - smoothstep(0.25, 1.12, cells));
}

// Meridian's photographed windows occupy only the reflected bearing
// and low angular height of the urban core. Open sea retains the sky.
vec3 harbour_skyline(vec3 sky, vec2 survey, vec3 ray, float footprint) {
	vec2 to_city = vec2(0.0, 2480.0) - survey;
	float range_m = max(length(to_city), 1.0);
	float along = dot(to_city, vec2(ray.x, -ray.z));
	float offset = abs(dot(to_city, ray.zx));
	float skyline = smoothstep(0.0, 0.65, along / range_m) * (1.0 - smoothstep(900.0, 2560.0, offset));
	skyline *= 1.0 - smoothstep(3600.0, 6350.0, range_m);
	skyline *= 1.0 - smoothstep(62.0, 440.0, max(ray.y, 0.0) * range_m);
	if (!meridian_reflection || skyline <= 0.0) { return sky; }
	vec2 uv = vec2(atan(-ray.z, ray.x) / TAU + 0.5, 0.5 - asin(clamp(ray.y, -1.0, 1.0)) / PI);
	float blur = 2.5 + 2.3 * smoothstep(0.025, 0.42, footprint);
	vec3 city = mix(textureLod(avenue_day, uv, blur).rgb, textureLod(avenue_night, uv, blur).rgb, night_amount);
	float lamps = smoothstep(0.028, 0.17, dot(city, vec3(0.2126, 0.7152, 0.0722)));
	city *= 1.0 + night_amount * (0.12 + 0.78 * lamps);
	return mix(sky, city, skyline * (0.44 + 0.29 * night_amount));
}

// Return the distance to the actual deck edge and its reflected strip.
// Share the rectangle projection so the two responses cannot drift apart.
vec2 pier_response(vec3 point, vec3 ray, float footprint) {
	if (pier_count == 0 || point.y >= strip_height ||
			any(lessThan(point.xz, pier_bounds.xy)) || any(greaterThan(point.xz, pier_bounds.zw))) {
		return vec2(REFLECTION_REACH, 0.0);
	}
	float clearance2 = REFLECTION_REACH * REFLECTION_REACH;
	float closest = REFLECTION_REACH;
	for (int index = 0; index < pier_count; index++) {
		vec4 pier = pier_faces[index];
		vec2 along = pier_axes[index];
		vec2 across = vec2(-along.y, along.x);
		vec2 offset = point.xz - pier.xy;
		vec2 from = vec2(dot(offset, along), dot(offset, across));
		vec2 rim = max(abs(from) - pier.zw, vec2(0.0));
		clearance2 = min(clearance2, dot(rim, rim));
		if (night_amount < 0.24 || ray.y <= 0.0) { continue; }
		vec2 projected = vec2(dot(ray.xz, along), dot(ray.xz, across));
		vec2 inverse = mix(vec2(-1.0), vec2(1.0), step(vec2(0.0), projected)) / max(abs(projected), vec2(0.00001));
		vec2 a = (-pier.zw - from) * inverse;
		vec2 b = (pier.zw - from) * inverse;
		vec2 near = min(a, b);
		vec2 far = max(a, b);
		float enter = max(near.x, near.y);
		if (enter > 0.0 && min(far.x, far.y) >= enter) {
			closest = min(closest, enter);
		}
	}
	float height_miss = abs(point.y + closest * ray.y - strip_height);
	float spread = 0.080 + closest * 0.0025 + min(footprint, 1.0) * ray.y * 0.55;
	float strip = (1.0 - smoothstep(0.028, spread, height_miss)) * (1.0 - smoothstep(38.0, REFLECTION_REACH, closest));
	return vec2(sqrt(clearance2), strip);
}

void fragment() {
	vec2 survey = vec2(site.x, -site.z);
	float footprint = max(length(dFdx(survey)), length(dFdy(survey)));
	vec2 flow_uv = (survey - FLOW_BOUNDS.xy) / FLOW_BOUNDS.zw;
	vec2 border = min(flow_uv, 1.0 - flow_uv);
	float in_race = smoothstep(0.0, 0.045, min(border.x, border.y));
	vec4 flow = texture(race_flow, flow_uv);
	vec2 current = (flow.gb - 0.50196) * 32.0 * in_race;
	float speed = length(current);
	vec2 across = vec2(-REACH_AXIS.y, REACH_AXIS.x);
	// Advect local world coordinates in two phases. Rotating the global coordinates
	// through a varying and quantised flow direction creates visible cell seams.
	float motion_phase = fract(scenery_time * 0.22);
	float other_phase = fract(motion_phase + 0.5);
	float phase_blend = abs(motion_phase - 0.5) * 2.0;
	vec2 moving = survey - FLOW_BOUNDS.xy - current * motion_phase * 4.5;
	vec2 other = survey - FLOW_BOUNDS.xy - current * other_phase * 4.5;
	vec2 ripple_uv = vec2(dot(moving, REACH_AXIS) * 0.64, dot(moving, across));
	vec2 other_uv = vec2(dot(other, REACH_AXIS) * 0.64, dot(other, across));
	float choppy = smoothstep(0.9, 3.8, speed);
	vec2 bed = water_bed(survey);
	float offshore = ocean_span > 0.0 ? max(0.0, -min(survey.x, survey.y) - ocean_span) : 0.0;
	if (offshore > 0.0) {
		if (CAMERA_POSITION_WORLD.y <= site.y) { discard; }
		bed = mix(bed, vec2(site.y - 7.0, 140.0), smoothstep(0.0, 250.0, offshore));
	}
	float signed_depth = water_depth(bed.x,SCREEN_UV,INV_PROJECTION_MATRIX,CAMERA_POSITION_WORLD);
	float depth = max(0.0, signed_depth);
	// Road's six wave bearings. The coast and island rings shelter the long
	// swells, while wind still moves small reflections across a deep marina.
	float sheltered = 1.0 - smoothstep(27.0, 130.0, bed.y);
	float warp = swell(survey * 0.033);
	float packet = swell(survey * vec2(0.027, 0.046) - scenery_time * vec2(0.017, 0.011) + 23.0);
	float wind_patch = swell(survey * vec2(0.093, 0.068) - scenery_time * vec2(0.031, 0.014));
	float cross_bend = swell(survey * vec2(0.058, 0.037) + 17.0) - 0.5;
	float long_water = mix(1.32, 0.13, sheltered) * mix(0.38, 1.22, smoothstep(0.20, 0.80, packet));
	float ripples = mix(0.45, 1.16, smoothstep(0.16, 0.84, wind_patch));
	float mid_water = mix(1.32, 0.37, sheltered) * ripples;
	vec2 bend = vec2(warp - 0.5, cross_bend) * mix(3.3, 6.7, sheltered);
	float crossing = mix(0.28, 0.72, smoothstep(0.26, 0.74, wind_patch));
	vec2 wave = swell_slope(survey, vec2(0.94, 0.342), 22.0, bend.x + 0.72 * bend.y, footprint) * 0.024 * long_water;
	wave += swell_slope(survey, vec2(-0.27, 0.963), 10.7, 8.1 * (packet - 0.5) + bend.y, footprint) * 0.021 * mid_water * crossing;
	wave += swell_slope(survey, vec2(-0.81, 0.587), 7.3, 6.5 * (wind_patch - 0.5) - bend.x, footprint) * 0.021 * mid_water * (1.0 - crossing);
	wave += swell_slope(survey, vec2(0.843, -0.538), 3.4, 2.9 * (packet - wind_patch), footprint) * 0.020 * mid_water;
	wave += swell_slope(survey, vec2(0.57, 0.822), 1.12, 2.6 * (wind_patch - 0.5) + 0.4 * bend.y, footprint) * 0.026 * ripples;
	wave += swell_slope(survey, vec2(-0.78, 0.626), 0.49, 1.9 * (packet - 0.5) - 0.72 * bend.x, footprint) * 0.016 * ripples;
	if (footprint < 1.1) {
		vec2 wind = survey - scenery_time * vec2(0.61, 0.28);
		vec2 facet = vec2(swell(wind * 0.48), swell(wind * 0.56 + 14.5)) - 0.5;
		wave += facet * 0.09 * (1.0 - smoothstep(0.21, 1.1, footprint));
	}
	vec2 chop = mix(filtered_chop(ripple_uv), filtered_chop(other_uv), phase_blend);
	wave += chop * (1.0 - smoothstep(0.16, 1.30, footprint)) * choppy * 0.37;
	// Longer, nonparallel wind seas carry the reflection when the smaller
	// bearings fall below the pixel footprint. Fade with fetch and depth,
	// including in aerial views looking down on sheltered moorings.
	vec2 wind_axis = vec2(dot(survey,vec2(.92848,.37139)), dot(survey,vec2(-.37139,.92848)));
	vec2 wind_m = wind_axis - vec2(2.5,.21)*scenery_time;
	float gust = swell(wind_m * vec2(.0029,.0098) + vec2(6.2, -4.3));
	float fetch = (1.0-sheltered)*smoothstep(.85,6.5,depth);
	float capillary = smoothstep(.22,.80,gust);
	float front = swell(wind_m*vec2(.011,.0056)+gust*1.22);
	float open = mix(.18,1.,fetch);
	float strength = open * mix(.47,1.17,capillary);
	vec2 long_slope = swell_slope(survey, vec2(.92848,.37139), 67., (front-.5)*5.7, footprint)*.035;
	long_slope += swell_slope(survey, vec2(.655,.756), 39., (gust-.5)*6.3+front*1.6, footprint)*.026;
	long_slope += swell_slope(survey, vec2(-.192,.9814), 94., gust*4.5, footprint)*.017;
	wave = wave * (1.+(.56*capillary-.13)*open) + long_slope*strength;
	vec3 sheet = cross(dFdx(site), dFdy(site));
	vec3 geometry_normal = abs(sheet.y) > 0.0000001 ? normalize(sheet) * sign(sheet.y) : vec3(0.0, 1.0, 0.0);
	vec3 normal = normalize(geometry_normal + vec3(wave.x, 0.0, -wave.y));
	if (!FRONT_FACING) {
		if (site.y <= bed.x) { discard; }
		// From below, light comes through the rippled free surface.
		vec3 up_ray = normalize(site - CAMERA_POSITION_WORLD);
		float angle = max(0.0, dot(up_ray, normal));
		vec3 through = mix(vec3(0.022, 0.174, 0.210), vec3(0.24, 0.49, 0.52), angle);
		float light_patch = smoothstep(0.24, 0.80, packet + dot(wave, sun_direction.xz));
		ALBEDO = through * mix(1.0, 0.29, night_amount) * mix(0.76, 1.20, light_patch);
		ALPHA = mix(0.82, 0.38, angle);
	} else {
	vec3 view = normalize(CAMERA_POSITION_WORLD - site);
	vec3 reflected = reflect(-view, normal);
	vec3 sky = reflected_sky(reflected) * mix(vec3(0.88, 0.95, 1.0), vec3(0.60, 0.71, 0.86), night_amount * 0.53);
	float sediment = swell(survey * 0.035);
	// Keep the visible bed under a cool, low-saturation shallows tint.
	float shoal_mud = smoothstep(0.21, 0.79, sediment + 0.15 * (wind_patch - 0.5));
	vec3 shoal = mix(vec3(0.020, 0.083, 0.095), vec3(0.069, 0.111, 0.094), shoal_mud);
	vec3 sea = mix(shoal, vec3(0.006, 0.037, 0.065), smoothstep(0.5, 7.0, depth)) * mix(1.0, 0.41, night_amount);
	// Broken blue-green light through the windward faces. No displacement
	// of the free surface, optical bed or charted shoreline.
	float windward = dot(normal.xz, sun_direction.xz);
	float lit_face = smoothstep(-.046,.071,windward);
	float day = 1.0-night_amount;
	sea *= 1.0 + open*((lit_face-.5)*.39 + (front-.5)*.24);
	sea += vec3(.004,.041,.049) * (0.26+day*.74) * fetch * lit_face * (.2+.8*capillary);
	float cos_angle = clamp(dot(normal, view), 0.0, 1.0);
	float fresnel = 0.0204 + 0.9796 * pow(1.0 - cos_angle, 5.0);
	fresnel *= 1.0 - choppy * 0.49;
	float absorption = mix(0.32 + 0.13 * shoal_mud, 0.49, smoothstep(0.25, 3.7, depth));
	float transmittance = exp(-absorption * depth / sqrt(1.0 - 0.568 * (1.0 - cos_angle * cos_angle)));
	float scatter = (1.0 - fresnel) * (1.0 - transmittance);
	float opacity = max(0.04, scatter + fresnel);
	// The reflected horizon shares the sky's blue falloff. A wind patch
	// mixes more of the upper sky, especially away from the sun bearing.
	float horizon = exp(-max(reflected.y,0.0)*4.3);
	vec3 blue = mix(vec3(.039,.145,.359), vec3(.345,.471,.613),horizon);
	sky = mix(sky, blue, (.16+.29*horizon)*day);
	sky *= 1.0 + open*(.19*(capillary-.5)+.17*(lit_face-.5));
	sky = vtx_cloud_reflection(sky, site, reflected, night_amount);
	sky = harbour_skyline(sky, survey, reflected, footprint);
	vec2 pier = pier_response(site, reflected, footprint);
	float shade = 1.0 - smoothstep(0.0, 1.86, pier.x);
	float thin = 1.0 - smoothstep(0.005, 0.23, depth);
	float margin = max(shade, thin * (1.0 - smoothstep(3.0, 14.0, bed.y)));
	vec3 color = (sea * scatter + sky * fresnel) / opacity;
	color *= 1.0 - 0.46 * margin;
	float ripple = swell(survey * 0.24 + vec2(0.19, -0.11) * scenery_time);
	float alignment = clamp(dot(reflected, sun_direction), 0.0, 1.0);
	float blur = smoothstep(.10,4.25,footprint);
	float resolved = mix(420.,128.,blur);
	float glint = pow(alignment,resolved) * (resolved / 155.);
	float skirt = pow(alignment,23.) * (.12+.18*capillary);
	float glint_mask = mix(.62+.38*ripple, .81, blur);
	float solar = 1.0-.76*smoothstep(.51,.90,cloud_fraction);
	color += mix(vec3(1.0,.90,.72),vec3(.95,.51,.23),night_amount) *
		(glint*glint_mask+skirt) * day * solar * mix(.45,1.,opacity);
	if (night_amount > 0.24) {
		color += strip_color * pier.y * fresnel / opacity *
			0.72 * smoothstep(0.24, 0.66, night_amount);
	}
	if (gate_count > 0 && survey.x > 420.0 && survey.x < 810.0 && survey.y > -1350.0 && survey.y < -1020.0) {
		for (int i = 0; i < gate_count; i++) {
			vec3 ray = gate_positions[i] - site;
			float d2 = dot(ray, ray);
			if (d2 < 2250.0) {
				float shine = pow(max(0.0, dot(reflected, ray * inversesqrt(max(d2, 0.01)))), 76.0);
				color += gate_colors[i] * shine * (22.0 / (12.0 + d2)) * mix(0.36, 1.4, night_amount);
			}
		}
	}
	float white = flow.r * in_race;
	vec2 foam_scale = vec2(0.37, 0.63);
	float lace = mix(swell(ripple_uv * foam_scale), swell(other_uv * foam_scale), phase_blend);
	lace = mix(lace, 0.50, smoothstep(0.29, 2.8, footprint));
	float foam = smoothstep(0.70 - 0.44 * white, 0.84 - 0.36 * white, lace) * smoothstep(0.05, 0.25, white);
	float wash = (1.0 - smoothstep(0.03, 0.16, flow.a)) * in_race * choppy *
		smoothstep(0.49, 0.76, swell(survey * 0.34 + scenery_time * 0.19));
	// Short capillary disturbances gather under fenders. Sparse cells
	// thin out before they can alias into a white line from the air.
	float eddy = 0.0;
	if (pier.x < 0.84 && footprint < 0.24) {
		float bubbles = swell(survey * 3.17 + 0.83 * vec2(ripple, packet) + vec2(-0.28, 0.12) * scenery_time);
		float rim = abs(pier.x - 0.09 - 0.34 * ripple);
		eddy = (1.0 - smoothstep(0.015, 0.36, rim)) * smoothstep(0.51, 0.80, bubbles);
		eddy *= (1.0 - smoothstep(0.05, 0.24, footprint)) * smoothstep(0.21, 0.68, ripple);
	}
	vec3 foam_color = mix(VTX_SKY_FILL * vec3(0.69, 0.84, 0.75), vec3(0.122, 0.18, 0.23), night_amount);
	float foam_cover = clamp(foam * 0.72 + wash * 0.19 + eddy * 0.29, 0.0, 0.72);
	color = mix(color, foam_color, foam_cover);
	opacity = mix(opacity, 1.0, foam_cover * 0.9);
	float edge_width = clamp(fwidth(signed_depth) * 0.45, 0.012, 0.16);
	opacity = max(opacity, smoothstep(0.08, 0.37, flow.r) * in_race * 0.96);
	opacity *= smoothstep(0.0, edge_width, signed_depth);
	if (signed_depth <= 0.0) { discard; }
	ALBEDO = vtx_aerial_haze(color, site, CAMERA_POSITION_WORLD, night_amount);
	// Only the distant open-water edge tends to the sea backdrop. The
	// actual playable water surface, depth rejection and foam stay intact.
	float distant = smoothstep(650.0, 2400.0, length(site - CAMERA_POSITION_WORLD));
	if (ocean_span > 0.0) {
		// Both edges converge on the same ray colour as the backdrop.
		// A smooth union avoids drawing the square corner in the water.
		vec2 edge = smoothstep(vec2(60.0), vec2(1640.0), survey + ocean_span);
		float far_sea = (1.0 - edge.x * edge.y) * distant * smoothstep(1.75, 3.5, depth);
		far_sea = max(far_sea, smoothstep(850.0, 5300.0, offshore));
		if (far_sea > 0.0) {
			ALBEDO = mix(ALBEDO, vtx_below_horizon(-view, night_amount), far_sea);
		}
	} else {
		float far_sea = smoothstep(7620.0, 8000.0, max(abs(site.x), abs(site.z))) * distant;
		ALBEDO = mix(ALBEDO, vtx_open_sea(night_amount), far_sea);
	}
	ALPHA = opacity * (1.0 - smoothstep(5250.0, 5980.0, offshore));
	}
}
