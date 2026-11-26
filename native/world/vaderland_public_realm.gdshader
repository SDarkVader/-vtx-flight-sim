shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha;

uniform sampler2D paving : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool meadow = false;
uniform bool planter = false;
uniform sampler2D slate : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float night_amount = 0.65;
varying vec3 site;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 survey = vec2(site.x, -site.z);
	vec2 rotated = mat2(vec2(0.91, -0.41), vec2(0.41, 0.91)) * survey;
	float mineral = texture(paving, rotated / 3.4).r;
	float variation = texture(paving, rotated / 9.5 + vec2(0.34, 0.12)).g;
	float across = abs(UV.y);
	float vegetation = clamp(UV.x, 0.0, 1.0);
	float border = smoothstep(0.86, 1.0, across);
	vec3 stone = mix(vec3(0.080, 0.100, 0.112), vec3(0.230, 0.206, 0.169), variation);
	stone *= (0.81 + 0.40 * mineral) * (1.0 - border * 0.34);
	float grain = texture(paving, rotated * 0.58).g;
	vec3 ground = mix(vec3(0.039, 0.057, 0.025), vec3(0.129, 0.150, 0.071), variation);
	ground *= 0.78 + 0.56 * grain;
	float inlay = smoothstep(0.77, 0.81, across) * (1.0 - smoothstep(0.84, 0.87, across));
	float plate = smoothstep(0.22, 0.45, abs(fract(rotated.y * 0.46) - 0.5));
	if (meadow) {
		ALPHA = 1.0 - smoothstep(mix(0.94, 0.45, vegetation), 1.0, across);
		vec2 junction = survey - vec2(-1300.0, 1590.0);
		float road = min(dot(junction, vec2(0.99951, 0.03123)), dot(junction, vec2(0.05872, 0.99827)));
		ALPHA *= mix(smoothstep(8.18, 9.24, road), 1.0, vegetation);
	} else {
		float fine = 1.0 - smoothstep(0.05, 0.23, fwidth(rotated.y));
		stone = mix(stone, vec3(0.27, 0.173, 0.083), inlay * plate * fine * 0.45);
	}
	if (planter) {
		float grit = texture(slate, rotated / 0.73).r;
		float flecks = texture(slate, rotated * 3.71 + vec2(0.31, 0.14)).g;
		vec3 compost = mix(vec3(0.043,0.033,0.024),vec3(0.118,0.081,0.048),grit);
		vec3 mineral = mix(vec3(0.062,0.077,0.090),vec3(0.181,0.190,0.171),grit);
		ground = mix(compost,mineral,smoothstep(0.27,0.73,variation))*mix(0.83,1.12,flecks);
	}
	ALBEDO = mix(stone, ground, vegetation);
	EMISSION = vec3(0.035, 0.017, 0.005) * inlay * plate * night_amount * (1.0 - vegetation);
	ROUGHNESS = mix(0.67, 0.91, vegetation);
}
