shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_draw_never, depth_test_disabled, shadows_disabled;

uniform sampler2D scene_depth : hint_depth_texture, filter_nearest, repeat_disable;
uniform float surface_m;
uniform float night_amount;

void vertex() {
	// Fullscreen geometry, rendered after the water and its wash.
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float depth = texture(scene_depth, SCREEN_UV).r;
	#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	depth = depth * 2.0 - 1.0;
	#endif
	vec4 eye_hit = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vec3 eye_ray = eye_hit.xyz / max(eye_hit.w, 0.000001);
	float distance_m = length(eye_ray);
	vec3 ray = mat3(INV_VIEW_MATRIX) * normalize(eye_ray);
	float lens_depth = max(0.0, surface_m - CAMERA_POSITION_WORLD.y);
	if (ray.y > 0.0001) {
		distance_m = min(distance_m, lens_depth / ray.y);
	}
	vec3 near_color = mix(vec3(0.036, 0.22, 0.27), vec3(0.011, 0.048, 0.065), night_amount);
	ALBEDO = near_color;
	ALPHA = min(0.94, 1.0 - exp(-0.13 * distance_m));
}
