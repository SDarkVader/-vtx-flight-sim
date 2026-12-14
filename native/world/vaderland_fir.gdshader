shader_type spatial;
render_mode cull_disabled, specular_disabled;

uniform sampler2D spruce : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float night_amount = 0.0;
varying vec3 branch_normal;
varying float height;

void vertex() {
	// Use the outside of the whole crown as the light receiver on both
	// sides of each spray. Thin backlit needles still receive skylight.
	vec3 ray = MODEL_MATRIX[0].xyz * VERTEX.x + MODEL_MATRIX[2].xyz * VERTEX.z;
	height = VERTEX.y + 0.5;
	ray.y = length(MODEL_MATRIX[0].xyz) * (0.49 + 0.49 * height);
	branch_normal = mat3(VIEW_MATRIX) * normalize(ray);
}

void fragment() {
	vec4 leaf = texture(spruce, UV);
	float footprint = max(fwidth(UV.x), fwidth(UV.y));
	float distance_mix = smoothstep(0.014, 0.21, footprint);
	if (leaf.a < mix(0.43, 0.27, distance_mix)) {
		discard;
	}
	NORMAL = normalize(branch_normal);
	float lightness = dot(leaf.rgb, vec3(0.23, 0.67, 0.10));
	float detail = clamp(0.42 + 3.8 * lightness, 0.44, 1.75);
	vec3 needles = mix(vec3(0.051, 0.102, 0.075), COLOR.rgb, 0.52);
	vec3 diffuse = (needles * detail + leaf.rgb * vec3(0.16, 0.22, 0.25))
		* mix(0.75, 1.19, height);
	ALBEDO = diffuse;
	ROUGHNESS = 0.95;
	EMISSION = diffuse * vec3(0.14, 0.18, 0.21) * mix(1.0, 0.055, night_amount);
}
