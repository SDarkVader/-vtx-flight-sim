shader_type spatial;
render_mode unshaded, fog_disabled;

#include "res://world/vaderland_haze.gdshaderinc"

uniform sampler2D relief : filter_linear_mipmap, repeat_disable;
uniform sampler2D sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D islands : filter_linear, repeat_disable;
uniform sampler2D race_flow : filter_linear_mipmap, repeat_disable;
uniform vec4 harbour_chart;
uniform float map_span = 16000.0;
uniform float night_amount = 0.65;
uniform float scenery_time = 0.0;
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
	vec2 wide_wave = vec2(swell(survey * 0.038 + scenery_time * 0.015),
		swell(survey * 0.047 - scenery_time * 0.018)) - 0.5;
	vec2 chop = mix(vec2(swell(ripple_uv * 1.13), swell(ripple_uv * 1.13 + 41.7)),
		vec2(swell(other_uv * 1.13), swell(other_uv * 1.13 + 41.7)), phase_blend) - 0.5;
	chop *= (1.0 - smoothstep(0.16, 1.30, footprint)) * choppy;
	vec3 normal = normalize(vec3(wide_wave.x * 0.105 + chop.x * 0.37, 1.0, wide_wave.y * 0.105 - chop.y * 0.37));
	vec3 view = normalize(CAMERA_POSITION_WORLD - site);
	vec3 sky = reflected_sky(reflect(-view, normal)) * vec3(0.65, 0.78, 0.90);
	float chart_depth = texture(relief, site.xz / map_span + 0.5).b;
	float depth = mix(chart_depth, flow.a, in_race);
	vec3 sea = mix(vec3(0.011, 0.275, 0.260), vec3(0.004, 0.036, 0.074), smoothstep(0.04, 0.72, depth));
	sea *= (0.78 + 0.41 * swell(survey * 0.003)) * mix(1.0, 0.44, night_amount);
	float fresnel = pow(1.0 - clamp(dot(normal, view), 0.0, 1.0), 3.0);
	vec3 color = mix(sea, sky, (0.025 + 0.42 * fresnel) * (1.0 - choppy * 0.49));
	float white = flow.r * in_race;
	vec2 foam_scale = vec2(0.37, 0.63);
	float lace = mix(swell(ripple_uv * foam_scale), swell(other_uv * foam_scale), phase_blend);
	lace = mix(lace, 0.50, smoothstep(0.29, 2.8, footprint));
	float foam = smoothstep(0.70 - 0.44 * white, 0.84 - 0.36 * white, lace) * smoothstep(0.05, 0.25, white);
	float wash = (1.0 - smoothstep(0.03, 0.16, depth)) * in_race * choppy *
		smoothstep(0.49, 0.76, swell(survey * 0.34 + scenery_time * 0.19));
	vec3 foam_color = mix(vec3(0.57, 0.71, 0.75), vec3(0.25, 0.40, 0.49), night_amount);
	color = mix(color, foam_color, clamp(foam * 0.72 + wash * 0.19, 0.0, 0.72));
	ALBEDO = vtx_aerial_haze(color, site, CAMERA_POSITION_WORLD, night_amount);
}
