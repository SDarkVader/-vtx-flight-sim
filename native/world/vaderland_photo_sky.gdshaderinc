// Photographic directional sampling and the Road blue-hour grade.
// The input ray uses the survey's east, north, up axes.
uniform sampler2D survey_sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D survey_sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform float night_amount : hint_range(0.0, 1.0) = 0.65;
uniform bool blue_hour = true;

#include "res://world/vaderland_haze.gdshaderinc"

vec3 vtx_sample_photo_sky(vec3 ray) {
	float up = clamp(ray.z, 0.0, 1.0);
	float azimuth = dot(ray.xy, ray.xy) < 1e-12 ? 0.0 : fract(atan(ray.y, ray.x) / TAU);
	// Three.js uses a bottom-left texture origin. The source files stay byte-identical.
	vec2 uv = vec2(azimuth, 1.0 - clamp(asin(up) * 0.63662, 0.001, 0.999));
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	dx.x -= floor(dx.x + 0.5);
	dy.x -= floor(dy.x + 0.5);
	vec3 daylight = textureGrad(survey_sky_day, uv, dx, dy).rgb;
	if (!blue_hour) {
		return mix(daylight, textureGrad(survey_sky_night, uv, dx, dy).rgb, night_amount);
	}
	float west = vtx_twilight_west(ray);
	float clouds = smoothstep(0.19, 0.60, dot(daylight, vec3(0.2126, 0.7152, 0.0722)));
	vec3 cloud = mix(vec3(0.204, 0.157, 0.275), vec3(0.79, 0.365, 0.193), west);
	cloud = mix(cloud, vec3(0.095, 0.087, 0.180), smoothstep(0.06, 0.60, up));
	vec3 sky = mix(vtx_twilight_air(ray), cloud, clouds * 0.58);
	vec3 photo = daylight * mix(vec3(0.27, 0.39, 0.73), vec3(1.32, 0.61, 0.33), west * exp(-up * 3.8));
	return mix(sky, photo, 0.44) + vec3(0.10, 0.022, 0.005) * west * west * exp(-up * 10.0);
}
