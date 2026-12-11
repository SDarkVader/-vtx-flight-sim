// Photographic directional sampling and the Road blue-hour grade.
// The input ray uses the survey's east, north, up axes.
uniform sampler2D survey_sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D survey_sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform float night_amount : hint_range(0.0, 1.0) = 0.65;
uniform bool blue_hour = true;

// Road's atmosphere.js uses the same west light in the sky and in the distance haze.
float vtx_twilight_west(vec3 ray) {
	vec2 azimuth = ray.xy / max(length(ray.xy), 0.001);
	return pow(max(0.0, dot(azimuth, vec2(-0.88838, 0.45912))), 4.0);
}

vec3 vtx_twilight_air(vec3 ray) {
	float height = max(0.0, ray.z);
	float west = vtx_twilight_west(ray);
	vec3 horizon = mix(vec3(0.173, 0.138, 0.248), vec3(0.66, 0.284, 0.107), west);
	vec3 middle = mix(vec3(0.083, 0.109, 0.235), vec3(0.172, 0.118, 0.202), west);
	return mix(mix(horizon, middle, smoothstep(0.012, 0.34, height)),
		vec3(0.025, 0.051, 0.131), smoothstep(0.17, 0.80, height));
}

vec3 vtx_twilight_haze(vec3 color, vec3 site, vec3 eye) {
	vec3 delta = site - eye;
	float distance_m = length(delta);
	vec3 ray = vec3(delta.x, -delta.z, delta.y) / max(distance_m, 0.001);
	float density = 0.29 + 0.71 * exp(-max(0.0, site.y) * 0.00061);
	float extinction = 1.0 - exp(-max(0.0, distance_m - 270.0) * 0.000107 * density);
	vec3 air = mix(vec3(0.065, 0.108, 0.206), vtx_twilight_air(ray), 0.17);
	return mix(color, air, extinction * 0.70);
}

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
	float west = vtx_twilight_west(ray);
	float clouds = smoothstep(0.19, 0.60, dot(daylight, vec3(0.2126, 0.7152, 0.0722)));
	vec3 cloud = mix(vec3(0.204, 0.157, 0.275), vec3(0.79, 0.365, 0.193), west);
	cloud = mix(cloud, vec3(0.095, 0.087, 0.180), smoothstep(0.06, 0.60, up));
	vec3 sky = mix(vtx_twilight_air(ray), cloud, clouds * 0.58);
	vec3 photo = daylight * mix(vec3(0.27, 0.39, 0.73), vec3(1.32, 0.61, 0.33), west * exp(-up * 3.8));
	return mix(sky, photo, 0.44) + vec3(0.10, 0.022, 0.005) * west * west * exp(-up * 10.0);
}
