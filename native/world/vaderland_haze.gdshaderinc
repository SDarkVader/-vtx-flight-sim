#ifndef VTX_AERIAL_HAZE
#define VTX_AERIAL_HAZE

// Additional extinction in the low, moist air beneath the cloud deck.
// The shared aerial shaders bypass Environment fog, so use the same weather
// as the standard materials. Preserve close detail and distant high peaks.
uniform float air_density = 1.30;
#ifndef VTX_CLOUD_DRIFT
#define VTX_CLOUD_DRIFT
uniform vec2 cloud_drift_m = vec2(0.0);
#endif
uniform sampler2D wind_relief_field : filter_linear, repeat_enable;
uniform float wind_uv_scale = 0.0;

// Sample the last part of the sightline, where the moving air reads against
// a slope or water. No ray march or extra volume samples. Two independent
// speeds prevent stretching the field at the boundary of a lee after long
// flights. The cloud displacement is supplied by the simulation clock.
float vtx_relief_air(vec3 eye, vec3 site, float travel, float wetness) {
	if (wind_uv_scale <= 0.0 || travel <= 200.0) { return 0.0; }
	vec3 p = mix(eye, site, 0.86);
	vec2 uv = vec2(p.x, -p.z) * wind_uv_scale;
	float span = max(abs(uv.x), abs(uv.y));
	// Keep 08/26 and both approach axes free of extra veiling.
	float lateral = min(abs(site.z), abs(p.z));
	if (span >= 0.49 || lateral < 260.0) { return 0.0; }
	vec3 parcel = textureLod(wind_relief_field, uv + vec2(0.5), 0.0).rgb;
	float land = 4096.0 * parcel.r * parcel.r;
	float shore = 1.0 - smoothstep(9.0, 40.0, land);
	float lift = parcel.g;
	float lee = parcel.b;
	float layer = 42.0 + 45.0 * lee + 138.0 * lift;
	float height = max(0.0, p.y - land);
	float density = max(0.62 * shore, max(lift, 0.85 * lee)) * exp(-height / layer);
	if (density < 0.004) { return 0.0; }

	// Long, wind-aligned tails at exposed brows and a slower pool in
	// the basins. Feet of rising slopes remain fixed to the actual survey.
	vec2 along = vec2(0.92848, -0.37139);
	vec2 axis = vec2(dot(p.xz, along), dot(p.xz, vec2(-along.y, along.x)));
	float drift = dot(cloud_drift_m, along);
	vec2 pool = vec2(axis.x - 0.31 * drift, axis.y) * vec2(0.00018, 0.00031);
	vec2 crest = vec2(axis.x - 1.09 * drift, axis.y) * vec2(0.00023, 0.00062);
	float slow = textureLod(wind_relief_field, pool, 0.0).a;
	float fast = textureLod(wind_relief_field, crest + vec2(0.0, 0.042 * slow), 0.0).a;
	float curl = mix(slow, fast, clamp(0.22 + 0.76 * lift - 0.2 * lee, 0.0, 1.0));
	float fade = smoothstep(260.0, 620.0, lateral) * (1.0 - smoothstep(0.44, 0.49, span));
	fade *= smoothstep(200.0, 950.0, travel) * (1.0 - smoothstep(5500.0, 9800.0, travel));
	float opacity = 0.060 + 0.045 * smoothstep(0.2, 3.8, wetness);
	return opacity * fade * density * smoothstep(0.31, 0.69, curl);
}

// Stable average for a sloping ray in the exponential layer. Reuse the
// basin integral so a high cockpit looking down sees the same air as a
// driver looking up. No extra marching samples.
float vtx_column(float start_y, float end_y, float floor_m, float scale_m) {
	float bottom = min(start_y, end_y) - floor_m;
	float top = max(start_y, end_y) - floor_m;
	if (top <= 0.0) { return 1.0; }
	float rise = top - bottom;
	if (rise < 2.0) { return exp(-max(0.0, (top + bottom) * 0.5) / scale_m); }
	float below = max(0.0, -bottom);
	float above = scale_m * (exp(-max(bottom, 0.0) / scale_m) - exp(-top / scale_m));
	return clamp((below + above) / rise, 0.0, 1.0);
}

vec3 vtx_low_air(vec3 surface, vec3 eye, vec3 site, float travel, float night) {
	float wetness = max(0.0, air_density - 1.0);
	if (wetness <= 0.0 || travel < 35.0) { return surface; }
	float path = (travel - 35.0) * vtx_column(eye.y, site.y, 50.0, 357.14);
	float opacity = 1.0 - exp(-0.000073 * wetness * path);
	vec3 tint = mix(vec3(0.18,0.259,0.345), vec3(0.014,0.023,0.044), night);
	float wisps = vtx_relief_air(eye, site, travel, wetness);
	return mix(mix(surface, tint, opacity), tint * 1.38, wisps);
}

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

// atmosphere.js: mean density along a ray crossing the top of an inversion.
// The small-rise branch avoids subtracting nearly equal exponentials.
float vtx_layer_density(float z0, float z1, vec2 layer) {
	return vtx_column(z0,z1,layer.x,layer.y);
}

// Coordinates here are east, north, height. Only the part of the sightline
// inside the ellipse contributes. Both endpoints move continuously with the eye.
float vtx_basin_path(vec3 eye, vec3 ray, float travel, vec2 centre, vec2 extent, vec2 layer) {
	vec2 origin = (eye.xy - centre) / extent;
	vec2 direction = ray.xy / extent;
	float a = dot(direction, direction);
	float b = dot(origin, direction);
	float c = dot(origin, origin) - 1.0;
	float start_m = 100.0;
	float end_m = travel;
	if (a > 1e-12) {
		float disc = b * b - a * c;
		if (disc <= 0.0) { return 0.0; }
		float edge = sqrt(disc);
		start_m = max(start_m, (-b - edge) / a);
		end_m = min(end_m, (-b + edge) / a);
	} else if (c >= 0.0) {
		return 0.0;
	}
	if (end_m <= start_m) { return 0.0; }
	vec2 middle = origin + direction * (0.5 * (start_m + end_m));
	float span = end_m - start_m;
	float cross_section = clamp(1.0 - dot(middle, middle) - a * span * span / 12.0, 0.0, 1.0);
	return span * cross_section * vtx_layer_density(eye.z + ray.z * start_m, eye.z + ray.z * end_m, layer);
}

vec3 vtx_valley_scatter(vec3 surface, vec3 camera, vec3 ray, float travel, float night) {
	if (travel <= 140.0) { return surface; }
	vec3 eye = vec3(camera.x, -camera.z, camera.y);
	float harbour = vtx_basin_path(eye, ray, travel, vec2(-115.0, 1200.0), vec2(2660.0, 3460.0), vec2(18.0, 122.0));
	float falls = vtx_basin_path(eye, ray, travel, vec2(-4735.0, 3280.0), vec2(1140.0, 1370.0), vec2(93.0, 74.0));
	float depth_m = (harbour * 0.00043 + falls * 0.00049) * smoothstep(140.0, 520.0, travel);
	vec3 dusk = mix(vec3(0.074, 0.111, 0.171), vec3(0.158, 0.125, 0.135), vtx_twilight_west(ray) * 0.55);
	vec3 air = mix(dusk, vec3(0.024, 0.040, 0.073), night);
	return mix(surface, air, (1.0 - exp(-depth_m)) * 0.82);
}

vec3 vtx_twilight_haze(vec3 color, vec3 site, vec3 eye) {
	vec3 delta = site - eye;
	float distance_m = length(delta);
	vec3 ray = vec3(delta.x, -delta.z, delta.y) / max(distance_m, 0.001);
	float density = 0.29 + 0.71 * vtx_column(eye.y, site.y, 0.0, 1640.0);
	float extinction = 1.0 - exp(-max(0.0, distance_m - 270.0) * 0.000107 * density);
	vec3 air = mix(vec3(0.065, 0.108, 0.206), vtx_twilight_air(ray), 0.17);
	vec3 basin = vtx_valley_scatter(mix(color, air, extinction * 0.70), eye, ray, distance_m, 0.0);
	return vtx_low_air(basin, eye, site, distance_m, 0.65);
}

// Road V33 rooftop-pass aerial perspective in its original linear colours.
// For a surface using this directly, turn off the engine fog on that material.
vec3 vtx_aerial_haze(vec3 color, vec3 scene_position, vec3 camera_position, float haze_night) {
	// The native dusk preset is 0.65. Keep day, dawn and full night separate.
	if (abs(haze_night - 0.65) < 0.001) {
		return vtx_twilight_haze(color, scene_position, camera_position);
	}
	vec3 delta = scene_position - camera_position;
	float distance_m = max(length(delta), 0.001);
	vec3 ray = delta / distance_m;
	float warm = pow(max(0.0, dot(ray, normalize(vec3(0.92, 0.09, -0.36)))), 3.0);
	vec3 shade = mix(vec3(0.067, 0.122, 0.201), vec3(0.026, 0.044, 0.078), haze_night);
	vec3 sunset = mix(vec3(0.275, 0.171, 0.134), vec3(0.084, 0.047, 0.037), haze_night);
	float amount = 1.0 - exp(-max(distance_m - 35.0, 0.0) * 0.000047 * vtx_column(camera_position.y, scene_position.y, 0.0, 2040.8));
	vec3 scene = mix(color, mix(shade, sunset, warm * 0.83), amount);
	if (haze_night > 0.95) {
		scene = vtx_valley_scatter(scene, camera_position, vec3(ray.x, -ray.z, ray.y), distance_m, 1.0);
	}
	return vtx_low_air(scene, camera_position, scene_position, distance_m, haze_night);
}
// Match remote relief, open water and the lower sky where the surveyed
// landscape ends. The direction here is in Godot world coordinates.
vec3 vtx_open_sea(float night) {
	return mix(vec3(0.045,0.097,0.155),vec3(0.006,0.014,0.032),night);
}

vec3 vtx_below_horizon(vec3 direction, float night) {
	vec3 ray = vec3(direction.x, -direction.z, direction.y);
	float west = vtx_twilight_west(ray);
	vec3 air = mix(vec3(0.175,0.270,0.390),vec3(0.017,0.025,0.060),night);
	if (abs(night-0.65)<0.001) {
		air = mix(air, vtx_twilight_air(ray), 0.44);
	} else {
		air += west * vec3(0.22,0.115,0.037) * (1.0-night);
	}
	return mix(air, vtx_open_sea(night), smoothstep(0.0,0.34,-direction.y));
}
#endif
