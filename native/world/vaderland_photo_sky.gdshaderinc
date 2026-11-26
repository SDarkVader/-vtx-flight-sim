// Photographic directional sampling and the Road blue-hour grade.
// The input ray uses the survey's east, north, up axes.
uniform sampler2D survey_sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D survey_sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform float night_amount : hint_range(0.0, 1.0) = 0.65;
uniform bool blue_hour = true;

vec3 vtx_sample_photo_sky(vec3 ray) {
	float up = max(ray.z, 0.0);
	float azimuth = fract(atan(ray.y, ray.x) / TAU);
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
	float west = pow(max(dot(ray, normalize(vec3(-0.89, 0.46, 0.16))), 0.0), 4.0);
	float horizon = exp(-up * 3.75);
	vec3 color = daylight * mix(vec3(0.27, 0.36, 0.64), vec3(1.42, 0.64, 0.32), west * horizon);
	return color + vec3(0.17, 0.051, 0.016) * west * horizon
		* smoothstep(0.12, 0.65, dot(daylight, vec3(0.31, 0.51, 0.18)));
}
