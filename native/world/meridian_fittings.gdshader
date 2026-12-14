shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
uniform float night_amount = 0.65;

void fragment() {
	bool metal = UV.x < 1.5;
	bool trim = UV.x > 0.5;
	vec3 base = trim ? vec3(0.34,0.225,0.13) : vec3(0.047,0.073,0.092);
	base = mix(base,vec3(0.21,0.29,0.35),0.44*COLOR.b);
	ALBEDO = metal ? base : 0.40*COLOR.rgb;
	METALLIC = metal ? 0.65 : 0.13;
	ROUGHNESS = trim ? 0.25 : 0.48;
	EMISSION = metal ? vec3(0.0) : COLOR.rgb*mix(0.32,2.63,smoothstep(0.0,0.76,night_amount));
}
