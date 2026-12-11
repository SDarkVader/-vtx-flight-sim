shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;

uniform float night_amount;

void fragment() {
	float engaged = smoothstep(0.0, 0.85, night_amount);
	float guidance = step(0.5, UV2.x);
	float gain = mix(mix(0.72, 1.07, engaged), mix(1.16, 2.90, engaged), guidance);
	ALBEDO = COLOR.rgb * gain;
}
