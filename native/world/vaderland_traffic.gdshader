shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, fog_disabled;

uniform float scenery_time;
uniform float night_amount = 0.65;
varying vec2 profile;
varying float ends;
varying float facing;
varying vec3 site;

void vertex() {
	// Basis Z stores the surveyed traffic segment in metres. Local UV shapes the streak.
	vec3 span = MODEL_MATRIX[2].xyz;
	vec3 direction = normalize(span);
	vec3 side = normalize(cross(vec3(0.0, 1.0, 0.0), direction));
	float fraction = fract(INSTANCE_CUSTOM.r + scenery_time * INSTANCE_CUSTOM.g);
	ends = smoothstep(0.0, 0.06, fraction) * (1.0 - smoothstep(0.94, 1.0, fraction));
	vec3 centre = MODEL_MATRIX[3].xyz + span * fraction;
	vec3 to_camera = CAMERA_POSITION_WORLD - centre;
	facing = dot(direction, normalize(to_camera));
	float size_weight = clamp(length(to_camera) * 0.0016, 1.0, 4.0);
	profile = UV * 2.0 - 1.0;
	site = centre + direction * profile.x * (2.6 + 1.4 * size_weight)
		+ side * profile.y * 0.7 * size_weight + vec3(0.0, 0.15 * size_weight, 0.0);
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(site, 1.0);
}

void fragment() {
	float beam = exp(-profile.y * profile.y * 5.0) * (1.0 - smoothstep(0.55, 1.0, abs(profile.x)));
	vec3 head = vec3(1.0, 0.90, 0.74) * 1.3;
	vec3 tail = vec3(0.90, 0.06, 0.04);
	ALBEDO = mix(tail, head, smoothstep(-0.15, 0.15, facing));
	float distance_fade = exp(-length(site - CAMERA_POSITION_WORLD) * 0.00012);
	ALPHA = beam * ends * mix(0.12, 0.80, night_amount) * distance_fade;
}
