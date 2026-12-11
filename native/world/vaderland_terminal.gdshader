shader_type spatial;
render_mode unshaded, fog_disabled, shadows_disabled;

#include "res://world/vaderland_photo_sky.gdshaderinc"
#include "res://world/vaderland_haze.gdshaderinc"

uniform sampler2D lounge_photo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roof_mark : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D band_mark : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform int finish;
varying vec3 world_position;
varying vec3 world_normal;

float survey_hash(vec2 a) {
	vec3 p = fract(a.xyx * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float survey_noise(vec2 a) {
	vec2 i = floor(a);
	vec2 f = fract(a);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(survey_hash(i), survey_hash(i + vec2(1.0, 0.0)), f.x),
		mix(survey_hash(i + vec2(0.0, 1.0)), survey_hash(i + 1.0), f.x), f.y);
}

float survey_grain(vec2 a) {
	return 0.52 * survey_noise(a) + 0.27 * survey_noise(a * 2.07 + 23.0)
		+ 0.14 * survey_noise(a * 4.1 + 91.0) + 0.07 * survey_noise(a * 8.3);
}

float seam(float x, float pitch, float thickness) {
	float pix = fwidth(x);
	float s = abs(fract(x / pitch + 0.5) - 0.5) * pitch;
	return (1.0 - smoothstep(thickness, thickness + max(0.0001, min(pix, pitch * 0.25)), s))
		* (1.0 - smoothstep(pitch * 0.19, pitch * 0.65, pix));
}

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
}

void fragment() {
	vec3 p = vec3(world_position.x, -world_position.z, world_position.y);
	vec3 N = normalize(vec3(world_normal.x, -world_normal.z, world_normal.y));
	vec3 eye = CAMERA_POSITION_WORLD - world_position;
	vec3 V = normalize(vec3(eye.x, -eye.z, eye.y));
	vec3 R = reflect(-V, N);
	vec3 sun = normalize(vec3(-0.89, 0.46, 0.19));
	float direct = max(dot(N, sun), 0.0);
	float fres = pow(1.0 - clamp(dot(V, N), 0.0, 1.0), 3.0);
	vec3 sky = vtx_sample_photo_sky(R);
	float grain = survey_grain(p.xy * 0.16 + p.z * 0.11);
	vec2 xy = p.xy - vec2(0.0, -300.0);
	float radius = length(xy);
	float angle = atan(xy.x, -xy.y);
	bool hub = radius < 88.0 && p.z > -0.8;
	float along = hub ? angle * max(radius, 1.0) : abs(p.x) * 0.86 - (p.y + 310.0) * 0.50;
	vec3 c;
	if (finish == 0) {
		bool tower = length(p.xy - vec2(116.0, -235.0)) < 14.0;
		float floor_z = tower ? 90.5 : (hub && p.z > 15.5 ? 16.0 : 0.6);
		float height = tower ? 5.5 : (hub ? 13.6 : 12.0);
		float level = (p.z - floor_z) / height;
		vec2 room = vec2(along / (tower ? 24.0 : 42.0), clamp(level, 0.0, 1.0));
		vec3 tangent = normalize(vec3(-N.y, N.x, 0.0) + vec3(0.000001));
		room += vec2(dot(V, tangent) * 0.048, V.z * 0.067);
		vec3 interior = texture(lounge_photo, vec2(room.x, 1.0 - clamp(room.y, 0.012, 0.988))).rgb;
		float division = max(seam(along, 3.85, 0.052), seam(p.z - floor_z, height * 0.51, 0.064));
		float shade = 1.0 - 0.56 * smoothstep(0.80, 1.0, level);
		c = interior * vec3(1.46, 1.31, 1.12) * shade + vec3(0.014, 0.026, 0.039);
		c = mix(c, sky * vec3(0.67, 0.80, 0.99), 0.115 + 0.57 * fres);
		c = mix(c, vec3(0.036, 0.044, 0.052) * (0.73 + 0.66 * direct), division);
		if (hub && abs(angle) < 0.89 && p.z > 23.4 && p.z < 27.8) {
			vec4 word = texture(band_mark, vec2(angle / 1.78 + 0.5, 1.0 - (p.z - 23.4) / 4.4));
			float end = 1.0 - smoothstep(0.865, 0.89, abs(angle));
			c = mix(c, vec3(0.020, 0.029, 0.041), 0.95 * end);
			c = mix(c, word.rgb * 1.36, word.a * end);
		}
	} else if (finish == 2) {
		c = mix(vec3(0.014, 0.047, 0.074) + sky * (0.28 + 0.31 * fres),
			vec3(0.065, 0.073, 0.076), seam(along, 4.8, 0.079));
	} else if (finish == 4) {
		c = vec3(1.8, 0.89, 0.24);
	} else if (finish == 3) {
		c = vec3(0.19, 0.083, 0.025) * (0.55 + 0.92 * direct) + sky * (0.12 + 0.44 * fres)
			+ vec3(0.04, 0.024, 0.009);
	} else if (finish == 5 || finish == 6) {
		c = (finish == 5 ? vec3(0.19, 0.176, 0.15) : vec3(0.032, 0.080, 0.042))
			* (0.7 + 0.5 * grain) * (0.62 + 0.8 * direct);
	} else if (finish == 7) {
		c = vec3(0.14, 0.079, 0.043) * (0.78 + 0.20 * grain);
		if (N.z < -0.6) {
			float board = fract((p.x + 0.1) / 0.27);
			float wood = survey_grain(vec2(p.x * 7.4, p.y * 0.52));
			c = mix(vec3(0.055, 0.033, 0.024), vec3(0.246, 0.134, 0.061), wood);
			c *= 1.0 - 0.65 * seam(p.x + 0.1, 0.27, 0.020);
			c *= 0.78 + 0.22 * smoothstep(0.04, 0.78, board);
			c += vec3(1.25, 0.69, 0.22) * seam(p.y + 395.0, 4.65, 0.078);
		}
	} else if (finish == 8) {
		c = mix(vec3(0.18), vec3(0.39, 0.35, 0.30), 0.5 + 0.5 * dot(N, sun)) + sky * 0.12;
	} else {
		float join_line = hub ? max(seam(radius, 5.0, 0.043), seam(angle * 60.0, 6.73198, 0.034))
			: seam(along, 2.35, 0.040);
		c = mix(vec3(0.040, 0.060, 0.088), vec3(0.096, 0.121, 0.137), grain) * (0.68 + 0.64 * direct);
		c += sky * vec3(0.26, 0.29, 0.35) * (0.55 + 0.75 * fres);
		c *= 1.0 - 0.43 * join_line;
		c += vec3(0.51, 0.24, 0.067) * pow(max(0.0, dot(R, normalize(vec3(0.91, 0.35, 0.12)))), 36.0);
		if (hub && p.z > 30.9 && N.z > 0.30) {
			c = mix(c, c * vec3(0.55, 0.64, 0.83), 0.73);
			vec4 logo = texture(roof_mark, vec2(xy.x / 137.0 + 0.5, 0.5 - xy.y / 137.0));
			if (max(abs(xy.x), abs(xy.y)) < 68.5) {
				c = mix(c, logo.rgb * 1.65, logo.a);
			}
			c += vec3(0.57, 0.284, 0.065) * (1.0 - smoothstep(0.06, 0.21, abs(radius - 62.0)));
		}
	}
	if (hub && N.z < -0.87 && p.z > 13.9 && p.z < 16.0) {
		float ribs = max(seam(radius, 7.0, 0.16), seam(angle * 40.0, 7.854, 0.13));
		float lamp = seam(radius, 14.0, 0.085) * (0.40 + 0.60 * step(0.23, fract(angle * 3.81)));
		c = mix(vec3(0.039, 0.049, 0.060), vec3(0.105, 0.086, 0.070), grain) * (1.0 - ribs * 0.65);
		c += vec3(1.76, 0.82, 0.21) * lamp + vec3(0.21, 0.084, 0.026)
			* exp(-abs(fract(radius / 14.0 + 0.5) - 0.5) * 19.0);
	}
	c *= mix(1.0, (finish == 0 || finish == 4) ? 0.90 : 0.54, night_amount);
	ALBEDO = vtx_aerial_haze(c, world_position, CAMERA_POSITION_WORLD, night_amount);
}
