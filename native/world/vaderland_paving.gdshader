shader_type spatial;
render_mode diffuse_burley, specular_disabled;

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
uniform vec3 iris_bollards[32];
uniform int iris_bollard_count = 0;
uniform vec4 iris_bollard_bounds;
uniform int surface_kind; // 0 street, 1 footway, 2 runway, 3 Night Velocity.
uniform float night_amount = 0.65;

varying vec3 site;
varying vec3 normal_site;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	normal_site = normalize(MODEL_NORMAL_MATRIX * NORMAL);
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

// The original Meridian street and Night Velocity wet binder.
vec3 meridian_wet_finish(vec3 tint, vec3 aggregate, float polish, float sky_angle,
		vec3 reflected, float roughness) {
	float film = smoothstep(0.14, 0.84, polish);
	float damp = 0.57 + 0.29 * film;
	vec3 binder = mix(vec3(0.043, 0.046, 0.048), tint, 0.24);
	binder *= (0.75 + 0.57 * clamp(aggregate * 3.65, vec3(0.0), vec3(1.0))) * mix(1.12, 0.60, night_amount);
	binder *= mix(vec3(1.03, 1.00, 0.94), vec3(0.93, 1.00, 1.10), night_amount);
	float fresnel = 0.028 + 0.972 * pow(1.0 - clamp(sky_angle, 0.0, 1.0), 5.0);
	return binder * (1.0 - 0.28 * film) + reflected * fresnel * damp * (1.0 - 0.52 * roughness);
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
					* wetness * (0.34 + 1.15 * night_amount) * (1.0 - smoothstep(190.0, 260.0, reach))
					/ (1.0 + 0.0027 * reach);
			}
		}
	}
	return light;
}

vec3 iris_bollard_spill(vec3 pavement_normal) {
	float level = smoothstep(0.025, 0.65, night_amount) * (0.84 + 0.16 * night_amount);
	float spill = 0.0;
	for (int i = 0; i < iris_bollard_count; i++) {
		vec3 delta = iris_bollards[i] - site;
		float distance2 = dot(delta, delta);
		if (distance2 < 81.0) {
			float incidence = max(0.0, dot(pavement_normal, delta) * inversesqrt(max(distance2, 0.000001)));
			float reach = 1.0 - smoothstep(30.25, 81.0, distance2);
			spill += incidence * reach / (5.0 + distance2);
		}
	}
	return vec3(1.0, 0.58, 0.27) * (0.92 * level * spill);
}

void fragment() {
	vec2 survey = vec2(site.x, -site.z);
	vec2 uv = site.xz / 3.8;
	const mat2 alternate_orientation = mat2(vec2(0.78, 0.63), vec2(-0.63, 0.78));
	vec2 alternate_uv = alternate_orientation * uv * 1.58 + vec2(0.24, 0.39);
	vec3 normal = normalize(normal_site);
	vec3 view = normalize(CAMERA_POSITION_WORLD - site);
	float grain = mix(texture(asphalt, uv).r, texture(asphalt, alternate_uv).r, 0.52);
	float rough = mix(texture(asphalt_roughness, uv).r,
		texture(asphalt_roughness, alternate_uv).r, 0.52);
	vec2 bump = (texture(asphalt_normal, alternate_uv).rg * 2.0 - 1.0);
	vec3 textured_normal = normalize(normal + vec3(bump.x, 0.0, -bump.y) * 0.075);
	NORMAL = normalize((VIEW_MATRIX * vec4(textured_normal, 0.0)).xyz);
	if (surface_kind == 1) {
		float stone = texture(paving, site.xz / 2.40).r;
		vec2 joints = abs(fract(survey / vec2(1.8, 0.88) + 0.5) - 0.5);
		float seam = stripe(min(joints.x, joints.y), 0.016);
		ALBEDO = (vec3(0.170, 0.182, 0.195) + stone * vec3(0.28, 0.25, 0.22)) * (1.0 - 0.26 * seam);
		ROUGHNESS = 0.69;
		SPECULAR = 0.38;
	} else if (COLOR.a < 0.5) {
		ALBEDO = COLOR.rgb * (0.91 + grain * 0.27);
		EMISSION = COLOR.rgb * 0.027;
		ROUGHNESS = 0.74;
	} else {
		bool race = surface_kind == 3;
		float district = (1.0 - smoothstep(500.0, 1550.0, distance(survey, vec2(-12.0, 2328.0))));
		float court = smoothstep(2219.0, 2270.0, survey.y) * (1.0 - smoothstep(2425.0, 2480.0, survey.y))
			* (1.0 - smoothstep(33.0, 46.0, abs(survey.x + 21.0)));
		float wet = district * 0.19 + court * 0.81;
		bool meridian_asphalt = (surface_kind == 0 || race) && district > 0.001;
		normal = normalize(mix(vec3(0.0, 1.0, 0.0), normal, 0.48));
		textured_normal = normalize(normal + vec3(bump.x, 0.0, -bump.y) * (0.025 + (1.0 - wet) * 0.058));
		NORMAL = normalize((VIEW_MATRIX * vec4(textured_normal, 0.0)).xyz);
		float grazed = pow(1.0 - max(0.0, dot(view, textured_normal)), 3.0);
		vec3 reflected = skyline(reflect(-view, textured_normal), district * 0.59);
		vec3 base = mix(COLOR.rgb * 0.41, vec3(0.086, 0.092, 0.108), district);
		ALBEDO = base * (0.90 + grain * 0.34) * (1.0 - wet * 0.30);
		ROUGHNESS = mix(0.70, 0.32, wet) + rough * 0.067;
		SPECULAR = mix(0.40, 0.26, wet);
		METALLIC = 0.025 * wet;
		EMISSION = reflected * (grazed * (0.16 + wet * 0.52) + court * 0.068);
		if (meridian_asphalt) {
			vec2 road_uv = survey / 4.04;
			vec2 wear_uv = vec2(dot(survey, vec2(0.79, 0.61)), dot(survey, vec2(-0.61, 0.79))) / 19.6;
			vec3 aggregate = mix(texture(asphalt, road_uv).rgb,
				texture(asphalt, wear_uv * 0.69 + vec2(0.67, 0.21)).rgb, 0.34);
			vec2 road_bump = texture(asphalt_normal, road_uv).rg * 2.0 - 1.0;
			float road_roughness = texture(asphalt_roughness, road_uv).r;
			float polish = texture(asphalt_roughness, wear_uv).r;
			textured_normal = normalize(normal_site + vec3(road_bump.x, 0.0, -road_bump.y) * 0.11);
			NORMAL = normalize((VIEW_MATRIX * vec4(textured_normal, 0.0)).xyz);
			reflected = skyline(reflect(-view, textured_normal), district * 0.59);
			vec3 finish = meridian_wet_finish(COLOR.rgb, aggregate, polish,
				dot(view, textured_normal), reflected, road_roughness);
			ALBEDO = mix(ALBEDO, vec3(0.0), district);
			EMISSION = mix(EMISSION, finish, district);
			ROUGHNESS = mix(ROUGHNESS, road_roughness, district);
			wet = mix(wet, 0.57 + 0.29 * smoothstep(0.14, 0.84, polish), district);
		}
		if (court > 0.001) {
			EMISSION += storefront_bounce(reflect(-view, textured_normal), wet) * 0.84;
		}
		if (surface_kind == 0 && iris_bollard_count > 0 && night_amount > 0.025
				&& all(greaterThanEqual(site.xz, iris_bollard_bounds.xy))
				&& all(lessThanEqual(site.xz, iris_bollard_bounds.zw))) {
			EMISSION += iris_bollard_spill(textured_normal);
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
