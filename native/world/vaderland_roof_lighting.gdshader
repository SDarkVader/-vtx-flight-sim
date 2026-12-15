shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

uniform float pulse_time = 0.0;

varying vec2 marker;
varying float is_pad;
varying float pulse;
varying float distance_to_camera;
varying vec3 pad_tint;

void vertex() {
	vec4 view_center = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	marker = VERTEX.xy;
	is_pad = INSTANCE_CUSTOM.y;
	pad_tint = COLOR.rgb;
	distance_to_camera = length(view_center.xyz);
	float cycle = (pulse_time * 0.5 + INSTANCE_CUSTOM.x) * 6.2831853;
	pulse = mix(0.31, 0.06 + 0.94 * pow(max(0.0, sin(cycle)), 8.0), INSTANCE_CUSTOM.w);
	float scale = max(INSTANCE_CUSTOM.z, -view_center.z * mix(0.00122, 0.00080, is_pad));
	view_center.xy += VERTEX.xy * scale;
	POSITION = PROJECTION_MATRIX * view_center;
}

void fragment() {
	float r = dot(marker, marker);
	if (r > 1.0) {
		discard;
	}
	float edge = 1.0 - smoothstep(0.65, 1.0, r);
	float air = mix(0.18, 1.0, exp(-distance_to_camera * 0.00007));
	vec3 red = vec3(0.85, 0.026, 0.012) * exp(-r * 3.0) * 1.4 * pulse * (1.0 - smoothstep(2600.0, 5600.0, distance_to_camera));
	float pad_visibility = 1.0 - smoothstep(850.0, 2100.0, distance_to_camera);
	vec3 pad = mix(pad_tint, vec3(1.0), exp(-r * 14.0)) * exp(-r * 4.5) * 1.4 * pad_visibility;
	ALBEDO = mix(red, pad, is_pad) * edge * air;
	ALPHA = 1.0;
}
