shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float night_amount = 0.65;
varying vec3 tint;

void vertex() {
	vec4 centre = MODELVIEW_MATRIX * vec4(0.0,0.0,0.0,1.0);
	float diameter = INSTANCE_CUSTOM.x;
	float scale = clamp(diameter * 1.6 + max(0.0,-centre.z) * 0.00063,0.18,2.8);
	POSITION = PROJECTION_MATRIX * (centre + vec4(VERTEX.xy * scale,0.0,0.0));
	tint = COLOR.rgb;
}

void fragment() {
	float radius = length(UV-0.5)*2.0;
	if (radius > 1.0) {
		discard;
	}
	float lens = 0.24 * exp(-radius * radius * 4.5) + 0.91 * exp(-radius * radius * 24.0);
	ALBEDO = tint * mix(0.62,2.7,night_amount);
	ALPHA = lens;
}
