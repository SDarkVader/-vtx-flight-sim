shader_type spatial;
render_mode unshaded, fog_disabled;

#include "res://world/vaderland_haze.gdshaderinc"

uniform sampler2D bed_elevation : filter_nearest, repeat_disable;
uniform vec3 bed_grid;
uniform sampler2D sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D islands : filter_linear, repeat_disable;
uniform sampler2D race_flow : filter_linear_mipmap, repeat_disable;
uniform vec4 harbour_chart;
uniform float night_amount = 0.65;
uniform float scenery_time = 0.0;
uniform int pier_count = 0;
uniform vec4 pier_bounds;
uniform vec4 pier_faces[12];
uniform vec2 pier_axes[12];
uniform float strip_height = 7.94;
uniform vec3 strip_color;
const float REFLECTION_REACH = 76.0;
const vec4 FLOW_BOUNDS = vec4(-660.0, -2310.0, 420.0, 700.0);
const vec2 REACH_AXIS = vec2(0.258819, 0.965926); // Survey's 75° axis.

varying vec3 site;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float sample_hash(vec2 cell) {
	vec3 v = fract(vec3(cell.xyx) * 0.1031);
	v += dot(v, v.yzx + 33.33);
	return fract((v.x + v.y) * v.z);
}

float swell(vec2 p) {
	vec2 cell = floor(p);
	vec2 weight = fract(p);
	weight = weight * weight * (3.0 - 2.0 * weight);
	return mix(mix(sample_hash(cell), sample_hash(cell + vec2(1.0, 0.0)), weight.x),
		mix(sample_hash(cell + vec2(0.0, 1.0)), sample_hash(cell + vec2(1.0)), weight.x), weight.y);
}

vec3 reflected_sky(vec3 ray) {
	vec2 uv = vec2(atan(-ray.z, ray.x) / TAU, 1.0 - clamp(asin(max(ray.y, 0.0)) * 0.63662, 0.001, 0.999));
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	dx.x -= round(dx.x);
	dy.x -= round(dy.x);
	return mix(textureGrad(sky_day, uv, dx, dy).rgb, textureGrad(sky_night, uv, dx, dy).rgb, night_amount);
}

// Use the same diagonal as the surveyed terrain. Bilinear sampling produces
// a second, mismatched shoreline when dry ground crosses a grid cell.
float water_bed(vec2 survey) {
	vec2 limit = vec2(textureSize(bed_elevation, 0)) - 1.0001;
	vec2 grid = clamp((survey - bed_grid.xy) * bed_grid.z, vec2(0.0), limit);
	ivec2 cell = ivec2(floor(grid));
	vec2 part = fract(grid);
	float first = texelFetch(bed_elevation, cell, 0).r;
	float last = texelFetch(bed_elevation, cell + ivec2(1), 0).r;
	if (part.x > part.y) {
		float middle = texelFetch(bed_elevation, cell + ivec2(1, 0), 0).r;
		return first * (1.0 - part.x) + middle * (part.x - part.y) + last * part.y;
	}
	float middle = texelFetch(bed_elevation, cell + ivec2(0, 1), 0).r;
	return first * (1.0 - part.y) + middle * (part.y - part.x) + last * part.x;
}

vec2 swell_slope(vec2 survey, vec2 direction, float wavelength, float phase_offset,
		float footprint) {
	float frequency = TAU / wavelength;
	float phase = frequency * dot(survey, direction) - sqrt(9.81 * frequency) * scenery_time + phase_offset;
	float reach = max(footprint, max(abs(dFdx(phase)), abs(dFdy(phase))) / frequency);
	return direction * cos(phase) * (1.0 - smoothstep(0.14, 0.48, reach / wavelength));
}


float pier_reflection(vec3 point, vec3 ray, float footprint) {
	if (pier_count == 0 || ray.y <= 0.0 || point.y >= strip_height ||
			any(lessThan(point.xz, pier_bounds.xy)) || any(greaterThan(point.xz, pier_bounds.zw))) {
		return 0.0;
	}
	float closest = REFLECTION_REACH;
	for (int index = 0; index < pier_count; index++) {
		vec4 pier = pier_faces[index];
		vec2 along = pier_axes[index];
		vec2 across = vec2(-along.y, along.x);
		vec2 offset = point.xz - pier.xy;
		vec2 from = vec2(dot(offset, along), dot(offset, across));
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
	return (1.0 - smoothstep(0.028, spread, height_miss)) * (1.0 - smoothstep(38.0, REFLECTION_REACH, closest));
}

void fragment() {
	vec2 chart = (site.xz - harbour_chart.xy) / harbour_chart.zw;
	if (texture(islands, chart).r > 0.52) {
		discard;
	}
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
	float packet = swell(survey * vec2(0.029, 0.044) - scenery_time * 0.012);
	float crossing = swell(survey * vec2(0.056, 0.035) + 17.0);
	float mix_amount = mix(0.26, 0.74, smoothstep(0.19, 0.81, crossing));
	float signed_depth = site.y - water_bed(survey);
	float depth = max(0.0, signed_depth);
	float open_water = mix(0.38, 1.0, smoothstep(0.3, 2.2, depth));
	vec2 wave = (
		swell_slope(survey, vec2(0.94, 0.342), 22.0, (crossing - 0.5) * 4.9, footprint) * 0.017 +
		swell_slope(survey, vec2(-0.27, 0.963), 10.7, (packet - 0.5) * 8.1, footprint) * mix_amount * 0.027 +
		swell_slope(survey, vec2(-0.81, 0.587), 7.3, (crossing - 0.5) * 6.5, footprint) * (1.0 - mix_amount) * 0.027 +
		swell_slope(survey, vec2(0.57, 0.822), 1.2, (packet - 0.5) * 3.5, footprint) * 0.020) * open_water;
	vec2 chop = mix(vec2(swell(ripple_uv * 1.13), swell(ripple_uv * 1.13 + 41.7)),
		vec2(swell(other_uv * 1.13), swell(other_uv * 1.13 + 41.7)), phase_blend) - 0.5;
	wave += chop * (1.0 - smoothstep(0.16, 1.30, footprint)) * choppy * 0.37;
	vec3 normal = normalize(vec3(wave.x, 1.0, -wave.y));
	vec3 view = normalize(CAMERA_POSITION_WORLD - site);
	vec3 reflected = reflect(-view, normal);
	vec3 sky = reflected_sky(reflected) * vec3(0.73, 0.85, 0.96);
	vec3 sea = mix(vec3(0.026, 0.185, 0.151), vec3(0.005, 0.038, 0.074), smoothstep(0.55, 7.0, depth));
	sea *= (0.88 + 0.27 * swell(survey * 0.003)) * mix(1.0, 0.44, night_amount);
	float cos_angle = clamp(dot(normal, view), 0.0, 1.0);
	float fresnel = 0.0204 + 0.9796 * pow(1.0 - cos_angle, 5.0);
	fresnel *= 1.0 - choppy * 0.49;
	float transmittance = exp(-0.43 * depth / sqrt(1.0 - 0.568 * (1.0 - cos_angle * cos_angle)));
	float scatter = (1.0 - fresnel) * (1.0 - transmittance);
	float opacity = max(0.0204, scatter + fresnel);
	vec3 color = (sea * scatter + sky * fresnel) / opacity;
	if (night_amount > 0.24) {
		color += strip_color * pier_reflection(site, reflected, footprint) * fresnel / opacity *
			0.92 * smoothstep(0.24, 0.66, night_amount);
	}
	float white = flow.r * in_race;
	vec2 foam_scale = vec2(0.37, 0.63);
	float lace = mix(swell(ripple_uv * foam_scale), swell(other_uv * foam_scale), phase_blend);
	lace = mix(lace, 0.50, smoothstep(0.29, 2.8, footprint));
	float foam = smoothstep(0.70 - 0.44 * white, 0.84 - 0.36 * white, lace) * smoothstep(0.05, 0.25, white);
	float wash = (1.0 - smoothstep(0.03, 0.16, flow.a)) * in_race * choppy *
		smoothstep(0.49, 0.76, swell(survey * 0.34 + scenery_time * 0.19));
	vec3 foam_color = mix(vec3(0.57, 0.71, 0.75), vec3(0.25, 0.40, 0.49), night_amount);
	float shore_wash = swell(survey * 0.21 - scenery_time * vec2(0.12, -0.08));
	float breaker = 1.0 - smoothstep(0.055, 0.22, abs(depth - (0.26 + 0.27 * (shore_wash - 0.5))));
	breaker *= smoothstep(0.47, 0.84, shore_wash) * smoothstep(0.015, 0.15, depth);
	float foam_cover = clamp(foam * 0.72 + wash * 0.19 + breaker * 0.27, 0.0, 0.72);
	color = mix(color, foam_color, foam_cover);
	opacity = mix(opacity, 1.0, foam_cover * 0.9);
	float edge_width = clamp(fwidth(signed_depth) * 0.45, 0.012, 0.16);
	opacity *= smoothstep(-0.035, edge_width, signed_depth);
	if (signed_depth < -0.08) {
		discard;
	}
	ALBEDO = vtx_aerial_haze(color, site, CAMERA_POSITION_WORLD, night_amount);
	ALPHA = opacity;
}
