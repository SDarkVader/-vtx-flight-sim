shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform float night_amount = 0.65;

void fragment() {
	vec3 delta = vec3(UV,UV2.x);
	float range_m = length(delta);
	float cone = smoothstep(0.19,0.68,delta.z/max(0.01,range_m));
	float fade = 1.0 - smoothstep(0.30,1.0,range_m/max(0.01,abs(UV2.y)));
	ALBEDO = UV2.y < 0.0 ? vec3(0.267,0.665,0.737) : vec3(0.776,0.468,0.202);
	ALPHA = cone*fade*16.0/(8.0+dot(delta,delta))*mix(0.012,0.63,night_amount);
}
