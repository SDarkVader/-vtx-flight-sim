shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float night_amount = 0.65;
varying vec3 tint;

void vertex() {
	vec4 centre = MODELVIEW_MATRIX * vec4(0.0,0.0,0.0,1.0);
	float diameter = INSTANCE_CUSTOM.x;
	// Road's point sprites have a visible minimum and a capped close halo.
	// Apply the diameter in screen space, keeping the same spread at UHD.
	float pixels = clamp(1.6 + diameter * 530.0 / max(1.0, -centre.z), 1.6, 19.0);
	pixels *= max(1.0, VIEWPORT_SIZE.y / 1080.0);
	vec4 clip = PROJECTION_MATRIX * centre;
	clip.xy += VERTEX.xy * (2.0 * pixels / VIEWPORT_SIZE) * clip.w;
	POSITION = clip;
	tint = COLOR.rgb;
}

void fragment() {
	float radius = length(UV-0.5)*2.0;
	if (radius > 1.0) {
		discard;
	}
	float square_radius = radius * radius;
	ALBEDO = tint * (1.15 + exp(-square_radius * 24.0)) * mix(1.0, 1.26, night_amount);
	ALPHA = exp(-square_radius * 4.1);
}
