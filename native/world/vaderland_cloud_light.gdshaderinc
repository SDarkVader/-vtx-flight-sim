// Survey east, up, south in metres. The volume, projected shade and water
// reflections share a ceiling, a density threshold and the same wind field.
// Rotate the long axes off the compass grid and shear through the noise
// volume so neighbouring banks have distinct silhouettes in the distance.
vec3 vtx_cloud_direction(vec3 metres) {
	float u = (0.822 * metres.x + 0.57 * metres.z) / 17900.0;
	float w = (-0.57 * metres.x + 0.822 * metres.z) / 15300.0;
	return vec3(u, metres.y / 7500.0 + 0.17 * u - 0.26 * w, w);
}

// x = condensation level, y = depth, z = fraction of noise to remove.
// The humid inversion in Mist sits below the deeper overcast deck.
vec3 vtx_cloud_layer(float fraction) {
	float closed = smoothstep(0.49, 0.91, fraction);
	float inversion = smoothstep(0.50, 0.68, fraction) * (1.0 - smoothstep(0.70, 0.88, fraction));
	return vec3(1250.0 - 380.0 * closed - 425.0 * inversion,
		920.0 - 170.0 * closed - 305.0 * inversion,
		0.751 - 0.457 * fraction + 0.048 * (1.0 - smoothstep(0.49, 0.81, fraction)));
}

vec3 vtx_cloud_uv(vec3 site, vec2 drift, float h) {
	vec3 p = vtx_cloud_direction(site - vec3(drift.x, 0.0, drift.y));
	// Winds tilt the upper lobes without sliding the condensation base.
	return p + vec3(0.17 + 0.022 * h, 0.22, 0.39 - 0.009 * h);
}

float vtx_cloud_cut(float h, float threshold) {
	float top = h * h;
	float base = (1.0 - h) * (1.0 - h);
	return threshold + 0.31 * top * top + 0.33 * base * base * base;
}

#ifndef VTX_CLOUD_SKY_PASS
uniform sampler3D cloud_volume : filter_linear, repeat_enable;
uniform float cloud_fraction = 0.0;
#ifndef VTX_CLOUD_DRIFT
#define VTX_CLOUD_DRIFT
uniform vec2 cloud_drift_m = vec2(0.0);
#endif

float vtx_cloud_shadow_sample(vec3 site, vec2 slope, vec3 layer, float h) {
	float level = layer.x + h * layer.y;
	vec2 at = site.xz + slope * (level - site.y);
	vec3 uv = vtx_cloud_uv(vec3(at.x, level, at.y), cloud_drift_m, h);
	float body = textureLod(cloud_volume, uv, 0.0).r;
	return smoothstep(-0.080, 0.115, body - vtx_cloud_cut(h, layer.z));
}

float vtx_cloud_path(vec3 site, vec3 direction) {
	if (cloud_fraction <= 0.0 || direction.y < 0.035) { return 0.0; }
	vec3 layer = vtx_cloud_layer(cloud_fraction);
	float height = (site.y - layer.x) / layer.y;
	if (height >= 1.0) { return 0.0; }
	// Resolve the slanted light path through both base and shoulders. Only
	// sample above the receiver, including when looking across a high ridge.
	vec2 slope = direction.xz / max(0.045, direction.y);
	float start = max(0.0, height);
	float lower = vtx_cloud_shadow_sample(site, slope, layer, mix(start, 1.0, 0.34));
	float upper = vtx_cloud_shadow_sample(site, slope, layer, mix(start, 1.0, 0.60));
	float shade = 1.0 - (1.0 - 0.77 * lower) * (1.0 - 0.70 * upper);
	return shade * (1.0 - smoothstep(0.0, 0.94, height))
		* smoothstep(0.035, 0.17, direction.y) * smoothstep(0.0, 0.22, cloud_fraction);
}

vec3 vtx_cloud_reflection(vec3 sky, vec3 site, vec3 ray, float night) {
	float overcast = smoothstep(0.6, 1.0, cloud_fraction);
	vec3 air = mix(vec3(0.40, 0.45, 0.52), vec3(0.018, 0.026, 0.047), night);
	return mix(sky, air, (0.59 + 0.18 * overcast) * vtx_cloud_path(site, ray));
}
#endif
