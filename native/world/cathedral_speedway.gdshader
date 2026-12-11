shader_type spatial;
render_mode cull_disabled, specular_disabled;

uniform sampler2D aggregate : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 surface_tint : source_color = vec4(0.32, 0.34, 0.34, 1.0);
uniform float detail_scale = 0.5;
uniform float roughness = 0.85;
varying vec3 site_position;

void vertex() {
	site_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 position = site_position.xz;
	vec3 grains = texture(aggregate, position * detail_scale).rgb;
	float texture_value = dot(grains, vec3(0.2126, 0.7152, 0.0722));
	float patches = sin(position.x * 0.109 + sin(position.y * 0.111))
		* sin(position.y * 0.159 + sin(position.x * 0.058));
	ALBEDO = surface_tint.rgb * (0.80 + texture_value * 0.85 + patches * 0.075);
	ROUGHNESS = roughness;
	EMISSION = ALBEDO * 0.17;
}
