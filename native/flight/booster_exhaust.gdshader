shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

uniform float thrust_fraction : hint_range(0.0, 1.0) = 0.0;
uniform bool heat_core = false;
uniform vec2 sweep;
uniform float crossflow;
uniform float clock_s;
uniform float phase;
varying float distance_from_exit;
varying vec2 radial;

void vertex() {
	float t = clamp(VERTEX.y + 0.5, 0.0, 1.0);
	distance_from_exit = t;
	radial = normalize(VERTEX.xz);
	float drift = clock_s * 9.5 + phase;
	float eddy = sin(t * 17.0 - drift + radial.y) * cos(t * 6.0 - drift * 0.48 + radial.x);
	float spread = heat_core ? 0.26 : 0.86 + crossflow * 0.24;
	VERTEX.xz *= 1.0 + spread * t + t * eddy * 0.23;
	vec2 curl = vec2(sin(7.0 * t - drift), cos(11.0 * t - drift * 1.16));
	VERTEX.xz += t * t * (sweep + (0.035 + 0.04 * crossflow) * curl * (heat_core ? 0.18 : 1.0));
}

global uniform vec3 vtx_air_light;

void fragment() {
	float t = distance_from_exit;
	float power = thrust_fraction;
	float drift = clock_s * 11.0 + phase;
	float noise = sin(19.0*t - drift + radial.x*3.0) * sin(13.0*t - drift*0.69 + radial.y*4.0);
	float striation = pow(0.5 + 0.5 * cos(32.0 * t - 6.0 * t*t + 0.43 * noise), 3.0);
	float falloff = 1.0 - smoothstep(0.04, 1.0, t);
	float edge = pow(abs(dot(normalize(NORMAL), VIEW)), 0.87);
	float facing = mix(0.13, 1.0, edge);
	vec3 warm = vec3(1.0, 0.32, 0.085);
	vec3 pale = vec3(1.0, 0.69, 0.35);
	vec3 cool = vec3(0.10, 0.33, 0.97);
	float heat = power * (1.0 - 0.74 * t);
	vec3 tint = mix(warm, cool, smoothstep(0.12, 0.55, heat + t * 0.29));
	tint = mix(tint, pale, (1.0 - smoothstep(0.0, 0.36, t)) * (0.52 + 0.48 * power));
	float intensity = (0.24 + 0.34 * power) * (0.80 + 0.25 * noise + 0.35 * striation);
	if (heat_core) {
		tint = mix(pale, vec3(0.59, 0.79, 1.0), t);
		intensity *= 1.70 + 1.05 * striation;
	} else {
		tint = mix(tint, warm, 0.48 * (1.0 - edge) + 0.29 * t);
	}
	vec3 scatter = mix(vtx_air_light, vec3(1.0), 0.68 + 0.32 * clamp(heat,0.0,1.0));
	ALBEDO = tint * scatter * intensity * (0.74 + 0.49 * power);
	ALPHA = facing * falloff * smoothstep(0.035, 0.29, power);
}
