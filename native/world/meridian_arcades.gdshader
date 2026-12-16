shader_type spatial;
render_mode cull_disabled;

uniform float night_amount = 0.65;
uniform float city_seconds = 0.0;
varying vec3 site;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX,1.0)).xyz;
}

void fragment() {
	float night = smoothstep(.28, .94, night_amount);
	float lens = COLOR.a;
	vec3 steel = COLOR.rgb;
	float edge = pow(1.0 - min(1.0, abs(dot(NORMAL, VIEW))), 3.0);
	vec3 tint = UV.x < 0.0 ? vec3(.31,.19,1.) : vec3(.03,.64,1.);
	float wave = .5 + .5 * sin(-site.z * .23 + site.y * .13 - city_seconds * 1.25 + UV.y);
	float tracer = .88 + .36 * pow(wave, 5.0);
	vec3 enamel = mix(vec3(.26,.32,.39), steel, .73);
	ALBEDO = mix(steel * mix(1.34, 1., night), enamel, lens);
	ROUGHNESS = mix(.32,.20,lens);
	METALLIC = mix(.39, .73, night) * (1. - lens);
	EMISSION = night * mix(steel * (.17 + .82 * edge) + tint * (.037 + .105 * edge),
		steel * (mix(2.75, 5.15, COLOR.b) * tracer), lens);
}
