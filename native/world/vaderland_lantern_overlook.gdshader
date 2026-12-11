shader_type spatial;
render_mode unshaded, depth_draw_never, cull_disabled, shadows_disabled;

uniform float night_amount : hint_range(0.0, 1.0) = 0.65;
varying vec2 survey_point;

void vertex() {
	survey_point = vec2(VERTEX.x, -VERTEX.z);
}

void fragment() {
	vec2 q = survey_point;
	vec2 bound = abs(q);
	if (bound.x > 14.0 || bound.y > 10.0) {
		discard;
	}
	vec2 local = q / 9.0;
	float r = length(local);
	float ring = smoothstep(0.88, 0.90, r) * (1.0 - smoothstep(0.95, 0.97, r));
	float vee = step(abs(local.x * 0.9 - abs(local.y) * 1.6 + 0.18), 0.06)
		* step(local.x, 0.40) * step(-0.36, local.x);
	float edge = step(13.55, bound.x) + step(9.55, bound.y);
	float lamps = edge * step(0.9, fract((q.x + q.y) * 0.25));
	ALBEDO = vec3(0.94, 0.90, 0.80) * (ring + vee * 0.85) * mix(0.32, 0.8, night_amount)
		+ vec3(1.0, 0.72, 0.38) * lamps * (0.5 + 1.6 * night_amount);
	ALPHA = clamp(ring + vee + lamps, 0.0, 1.0) * 0.92;
}
