shader_type spatial;

uniform sampler2D gneiss : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
varying vec3 rock_position;
varying vec3 rock_normal;

void vertex() {
	rock_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	rock_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec3 weights = abs(normalize(rock_normal));
	vec3 xyz = rock_position * vec3(0.25, 0.43, 0.25);
	xyz.y += 0.24 * xyz.x - 0.12 * xyz.z;
	vec3 face_x = texture(gneiss, xyz.zy).rgb;
	vec3 face_y = texture(gneiss, xyz.xz).rgb;
	vec3 face_z = texture(gneiss, xyz.xy).rgb;
	vec3 stone = weights.x * face_x + weights.y * face_y + weights.z * face_z;
	float stratum = smoothstep(0.13, 0.26, abs(fract(xyz.y * 0.67) - 0.5));
	ALBEDO = stone * mix(vec3(0.46, 0.52, 0.56), vec3(0.80, 0.87, 0.93), stratum);
	ROUGHNESS = 0.96;
	SPECULAR = 0.18;
}
