shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

#define VTX_CLOUD_SKY_PASS
#include "res://world/vaderland_cloud_light.gdshaderinc"

uniform sampler2D opaque_depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform sampler3D density_field : filter_linear, repeat_enable;
uniform vec3 sun_direction = vec3(-0.873, 0.186, -0.451);
uniform float scenery_time = 0.0;
uniform float night_amount = 0.65;
uniform bool meridian_detail = false;
uniform bool blue_hour = true;
uniform float cloud_cover : hint_range(0.0, 1.0) = 0.5;
uniform int sample_count = 8;
varying vec3 world_ray;
const float CIRRUS_LEVEL = 4860.0;
const float CIRRUS_REACH = 53000.0;

void vertex() {
	vec3 ray = (INV_PROJECTION_MATRIX * vec4(VERTEX.xy, 0.5, 1.0)).xyz;
	world_ray = (INV_VIEW_MATRIX * vec4(ray, 0.0)).xyz;
	POSITION = vec4(VERTEX.xy, CLIP_SPACE_FAR + 0.0000001, 1.0);
}

float field_at(vec3 p) {
	return textureLod(density_field, p, 0.0).r;
}

float sun_density(vec3 uv, float h, float cut) {
	if (h >= 1.0) { return 0.0; }
	return smoothstep(-0.060, 0.11, field_at(uv) - vtx_cloud_cut(h, cut));
}

// Front-to-back integration. Accumulate scattered radiance, a height-weighted
// fill term and opacity independently so the bottoms retain their cool tint.
vec3 cumulus(vec3 eye, vec3 ray, float toward, float limit, vec3 layer) {
	float slope = abs(ray.y) < 0.00001 ? 0.00001 : ray.y;
	float low = (layer.x - eye.y) / slope;
	float high = (layer.x + layer.y - eye.y) / slope;
	float entry = max(0.0, min(low, high));
	float exit_m = min(limit, max(low, high));
	if (exit_m <= entry) { return vec3(0.0); }

	// At grazing incidence, equidistant height slices would place samples
	// kilometres apart along the ground and turn the noise into stacked
	// horizontal rows. March concentric shells instead, with a bounded
	// reach and a full set of samples on steeper paths through the layer.
	const float bank_reach = 1970.0;
	float step_m = min(bank_reach, layer.y / abs(slope)) / float(sample_count);
	float first = (floor(entry / step_m) + 0.5) * step_m;
	float incidence = smoothstep(0.06, 0.46, abs(ray.y));
	float extinction = min(step_m, 450.0) * mix(0.0026, 0.0069, incidence);
	float billow = 0.05 + 0.24 * incidence;
	vec2 drift = vec2(11.0, -4.4) * scenery_time;
	vec3 shear = vec3(0.00032, -0.00014, 0.00024) * scenery_time;
	float rise = sun_direction.y / layer.y;
	vec3 sunlight = vtx_cloud_direction(sun_direction) + vec3(0.022, 0.0, -0.009) * rise;
	float transmittance = 1.0;
	vec2 radiance = vec2(0.0);
	for (int i = 0; i < sample_count; i++) {
		float travel = first + float(i) * step_m;
		if (travel >= exit_m) { break; }
		vec3 point_m = eye + ray * travel;
		float h = clamp((point_m.y - layer.x) / layer.y, 0.0, 1.0);
		vec3 uv = vtx_cloud_uv(point_m, drift, h);
		float body = field_at(uv) - vtx_cloud_cut(h, layer.z);
		if (body < -0.05 - 0.5 * billow) { continue; }

		// Small billows erode the edges. Reduce the short wavelengths when
		// the ray crosses several hundred metres between samples.
		float detail = field_at(uv.zyx * vec3(3.97, 2.58, 4.31) + shear) - 0.50;
		float density = smoothstep(-0.049, 0.102, body + detail * billow);
		density *= smoothstep(0.0, 0.12, h) * (1.0 - smoothstep(0.78, 1.0, h));
		density *= 1.0 - smoothstep(0.68, 1.0, (travel - entry) / bank_reach);
		if (density > 0.001) {
			// Self-shadow near the surface and through a second lobe toward the sun.
			float occlusion = sun_density(uv + 175.0 * sunlight, h + 175.0 * rise, layer.z);
			if (sample_count >= 8) {
				float far_lobe = sun_density(uv + 625.0 * sunlight, h + 625.0 * rise, layer.z);
				occlusion = 0.78 * occlusion + 0.61 * far_lobe;
			}
			float beam = exp(-2.20 * occlusion - 0.53 * density);
			float rim = (1.0 - density) * (0.08 + 0.38 * toward);
			float direct = beam * (0.85 + 0.42 * toward + rim) + 0.075 * h;
			float visible = min(1.0, (exit_m - travel) / step_m);
			float absorbed = 1.0 - exp(-density * extinction * visible);
			radiance += transmittance * absorbed * vec2(direct, h);
			transmittance *= 1.0 - absorbed;
			if (transmittance < 0.018) { break; }
		}
	}
	float alpha = 1.0 - transmittance;
	float distance_fade = 1.0 - smoothstep(9500.0, 24000.0, entry);
	return vec3(radiance / max(alpha, 0.0001), alpha * distance_fade);
}

// Fine ice streaks travel higher and faster than the rounded lower bank.
float cirrus(vec3 eye, vec3 ray) {
	float travel = (CIRRUS_LEVEL - eye.y) / ray.y;
	if (travel <= 0.0 || travel >= CIRRUS_REACH) { return 0.0; }
	vec2 p = eye.xz + ray.xz * travel - vec2(21.5, -6.2) * scenery_time;
	vec2 wind = vec2(dot(p, vec2(0.96, -0.28)), dot(p, vec2(0.28, 0.96)));
	float tuft = field_at(vec3(wind * 0.000043, 0.82));
	float streak = field_at(vec3(wind * vec2(0.000081, 0.00038) + vec2(0.0, 0.32 * tuft), 0.53));
	float wisps = smoothstep(0.44, 0.74, 0.48 * tuft + 0.52 * streak);
	return wisps * smoothstep(150.0, 1800.0, travel) * (1.0 - smoothstep(25000.0, CIRRUS_REACH, travel));
}

void fragment() {
	vec3 ray = normalize(world_ray);
	vec3 colour = vec3(0.0);
	float alpha = 0.0;
	// Clip the integrated path to the first opaque object in front of the
	// aircraft. A mountain can enter the layer, a cockpit frame cannot.
	float raw_depth = textureLod(opaque_depth, SCREEN_UV, 0.0).x;
	float depth = mix(CLIP_SPACE_FAR, 1.0, raw_depth);
	vec4 eye_point = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	// Reverse-Z clears sky pixels to zero. Let those rays reach the end of
	// the cirrus fade, independent of the geometry clipping distance.
	float limit = raw_depth == 0.0 ? CIRRUS_REACH
		: min(38000.0, length(eye_point.xyz) / max(eye_point.w, 0.000001));
	float y = CAMERA_POSITION_WORLD.y;
	float end_y = y + ray.y * limit;
	vec3 layer = vtx_cloud_layer(cloud_cover);
	if (cloud_cover > 0.0 && max(y, end_y) > layer.x && min(y, end_y) < CIRRUS_LEVEL) {
		float toward = pow(clamp(dot(ray, sun_direction), 0.0, 1.0), 6.0);
		vec3 bank = cumulus(CAMERA_POSITION_WORLD, ray, toward, limit, layer);
		float high = 0.0;
		if (ray.y > 0.025 && end_y > CIRRUS_LEVEL) {
			high = cirrus(CAMERA_POSITION_WORLD, ray) * (0.19 + 0.27 * cloud_cover);
		}
		high *= 1.0 - bank.z;
		float cover = bank.z + high;
		vec2 light = (bank.xy * bank.z + vec2(0.61, 0.86) * high) / max(cover, 0.0001);

		float overcast = smoothstep(0.56, 0.98, cloud_cover);
		vec3 shade = mix(vec3(0.085, 0.118, 0.178), vec3(0.004, 0.008, 0.019), night_amount);
		vec3 direct = mix(vec3(0.84, 0.788, 0.71), vec3(0.044, 0.060, 0.107), night_amount);
		if (blue_hour && meridian_detail) {
			shade = vec3(0.014, 0.044, 0.071);
			direct = mix(vec3(0.128, 0.231, 0.264), vec3(0.61, 0.276, 0.144), toward);
		} else if (blue_hour) {
			shade = vec3(0.052, 0.044, 0.102);
			direct = mix(vec3(0.375, 0.211, 0.258), vec3(0.87, 0.369, 0.154), toward);
		}
		// Diffuse, skylit cloud tops and a colder underside. The near layer
		// keeps its relief even when distant clouds fade into the damp air.
		colour = shade * (0.80 + 1.34 * light.y + 0.34 * overcast)
			+ direct * light.x * (1.0 - 0.30 * overcast);
		float height = (y - layer.x) / layer.y;
		float within = smoothstep(-0.6, 0.0, height) * (1.0 - smoothstep(1.0, 1.6, height));
		float horizon = mix(smoothstep(0.044, 0.245, abs(ray.y)), 1.0, within);
		float haze = (1.0 - smoothstep(0.065, 0.41, abs(ray.y))) * (1.0 - within);
		colour = mix(colour, shade * 2.07, haze * 0.53);
		alpha = cover * horizon * smoothstep(0.0, 0.22, cloud_cover);
	}
	ALBEDO = colour;
	ALPHA = alpha;
}
