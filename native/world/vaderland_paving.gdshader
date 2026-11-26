shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D paving : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D avenue_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D avenue_night : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 storefronts[8];
uniform int storefront_count;
uniform int surface_kind; // 0 street, 1 footway, 2 runway, 3 Night Velocity.
uniform float night_amount = 0.65;

varying vec3 site;
varying vec3 normal_site;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	normal_site = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

float rain_noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 w = fract(p);
	w = w * w * (3.0 - 2.0 * w);
	vec4 r = fract(sin(vec4(dot(cell, vec2(127.1, 311.7))) +
		vec4(0.0, 127.1, 311.7, 438.8)) * 43758.545);
	return mix(mix(r.x, r.y, w.x), mix(r.z, r.w, w.x), w.y);
}

float stripe(float distance_to_line, float half_width) {
	float aa = max(0.006, fwidth(distance_to_line));
	return (1.0 - smoothstep(max(0.0, half_width - aa * 0.48),
		half_width + aa * 0.52, abs(distance_to_line))) * min(1.0, (half_width * 2.0) / aa);
}

vec3 sample_reflection(sampler2D photo, vec2 uv) {
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	dx.x -= round(dx.x);
	dy.x -= round(dy.x);
	return textureGrad(photo, uv, dx, dy).rgb;
}

vec3 skyline(vec3 ray, float city) {
	float azimuth = atan(-ray.z, ray.x) / TAU;
	float elevation = asin(clamp(ray.y, -1.0, 1.0)) / PI;
	vec2 sky_uv = vec2(azimuth, 1.0 - clamp(elevation * 2.0, 0.001, 0.999));
	vec2 city_uv = vec2(azimuth + 0.5, 0.5 - elevation);
	vec3 sky = mix(sample_reflection(sky_day, sky_uv), sample_reflection(sky_night, sky_uv), night_amount);
	vec3 avenue = mix(sample_reflection(avenue_day, city_uv), sample_reflection(avenue_night, city_uv), night_amount);
	return mix(sky, avenue, city);
}

vec3 storefront_bounce(vec3 ray, float wetness) {
	vec3 light = vec3(0.0);
	if (ray.x > 0.001) {
		for (int i = 0; i < storefront_count; i++) {
			vec3 source = storefronts[i];
			float reach = (source.x - site.x) / ray.x;
			if (reach > 0.0 && reach < 260.0) {
				vec3 hit = site + ray * reach;
				float side = abs(hit.z - source.z);
				float high = hit.y - source.y;
				float panel = exp(-abs(high) * 0.75) * (1.0 - smoothstep(4.5, 16.0, side));
				float jamb = 0.28 + 0.72 * pow(0.5 + 0.5 * cos(hit.z * 2.5), 0.68);
				float lamp = exp(-side * 0.43 - abs(high - 1.5) * 2.1);
				vec3 tint = i % 3 == 1 ? vec3(0.74, 0.33, 0.10) : vec3(1.37, 0.51, 0.115);
				light += tint * (panel * jamb * 0.35 + lamp * 0.26)
					* wetness * (0.34 + 1.15 * night_amount) / (1.0 + 0.0027 * reach);
			}
		}
	}
	return light;
}

void fragment() {
	vec2 survey = vec2(site.x, -site.z);
	vec2 uv = site.xz / 4.04;
	vec3 normal = normalize(normal_site);
	vec3 view = normalize(CAMERA_POSITION_WORLD - site);
	vec3 grain = texture(asphalt, uv).rgb;
	float rough = texture(asphalt_roughness, uv).r;
	vec2 bump = texture(asphalt_normal, uv).rg * 2.0 - 1.0;
	vec3 textured_normal = normalize(normal + vec3(bump.x, 0.0, -bump.y) * 0.25);
	NORMAL = normalize((VIEW_MATRIX * vec4(textured_normal, 0.0)).xyz);
	if (surface_kind == 1) {
		float stone = texture(paving, site.xz / 2.40).r;
		vec2 joints = abs(fract(survey / vec2(1.8, 0.88) + 0.5) - 0.5);
		float seam = stripe(min(joints.x, joints.y), 0.016);
		ALBEDO = (vec3(0.170, 0.182, 0.195) + stone * vec3(0.28, 0.25, 0.22)) * (1.0 - 0.26 * seam);
		ROUGHNESS = 0.69;
		SPECULAR = 0.38;
	} else if (COLOR.a < 0.5) {
		ALBEDO = COLOR.rgb * (0.79 + grain.r * 0.68);
		EMISSION = COLOR.rgb * 0.027;
		ROUGHNESS = 0.74;
	} else {
		bool race = surface_kind == 3;
		float district = (1.0 - smoothstep(500.0, 1550.0, distance(survey, vec2(-12.0, 2328.0))));
		float court = smoothstep(2219.0, 2270.0, survey.y) * (1.0 - smoothstep(2425.0, 2480.0, survey.y))
			* (1.0 - smoothstep(33.0, 46.0, abs(survey.x + 21.0)));
		float damp = smoothstep(0.32, 0.64, rain_noise(survey * vec2(0.61, 0.24)) * 0.75
			+ rain_noise(survey * vec2(1.32, 0.86)) * 0.25);
		float wet = court * (0.25 + 0.75 * damp);
		float grazed = pow(1.0 - max(0.0, dot(view, textured_normal)), 3.0);
		vec3 reflected = skyline(reflect(-view, textured_normal), district * (0.65 - rough * 0.12));
		ALBEDO = mix(COLOR.rgb * 0.48, grain * vec3(0.76, 0.81, 0.93), 0.70) * (1.0 - wet * 0.45);
		ROUGHNESS = mix(0.67 + rough * 0.20, 0.28 + rough * 0.22, max(wet, float(race) * 0.65));
		SPECULAR = 0.43 + wet * 0.16;
		METALLIC = 0.09 * wet;
		EMISSION = reflected * grazed * ((0.18 + (race ? 0.21 : 0.04)) + wet * 0.37);
		if (court > 0.001) {
			vec3 smoothed = normalize(normal + vec3(bump.x, 0.0, -bump.y) * (0.09 + rough * 0.06));
			EMISSION += storefront_bounce(reflect(-view, smoothed), wet) * 0.84;
		}
		if (race) {
			float u = abs(UV.x);
			float station = UV.y;
			vec3 edge = UV.x > 0.0 ? vec3(0.05, 0.78, 0.93) : vec3(0.64, 0.23, 0.91);
			float fade = 1.0 - smoothstep(0.6, 2.3, fwidth(UV.x));
			float lip = stripe(u - 12.90, 0.12);
			float outer = stripe(u - 13.28, 0.045);
			float inlay = stripe(u - 12.53, 0.062);
			float band = exp(-abs(u - 12.85) * 2.6) * (1.0 - rough * 0.53);
			float stud = stripe(mod(station + 6.0, 12.0) - 6.0, 0.37) * stripe(u - 12.79, 0.205);
			float skip = stripe(mod(station + 10.0, 20.0) - 10.0, 2.6) * (1.0 - smoothstep(1.0, 6.0, fwidth(station)));
			float lane = (stripe(u - 6.35, 0.090) + stripe(u, 0.075)) * skip;
			ALBEDO = mix(ALBEDO, vec3(0.56, 0.58, 0.56), lane * fade * 0.86);
			EMISSION += edge * (lip * mix(0.19, 1.72, night_amount) + inlay * 0.37
				+ band * night_amount * 0.25 + stud * mix(0.22, 1.72, night_amount)) * fade;
			EMISSION += vec3(0.27, 0.31, 0.36) * outer * fade;
		}
	}
}
