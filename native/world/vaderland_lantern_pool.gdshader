shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform float night_amount : hint_range(0.0, 1.0) = 0.65;

void fragment() {
	float radius = length(UV);
	ALBEDO = vec3(1.0, 0.62, 0.26);
	ALPHA = pow(max(0.0, 1.0 - radius), 2.2) * 0.30 * night_amount;
}
