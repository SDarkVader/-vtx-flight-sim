// Road V33 rooftop-pass aerial perspective in its original linear colours.
// For a surface using this directly, turn off the engine fog on that material.
vec3 vtx_aerial_haze(vec3 color, vec3 scene_position, vec3 camera_position, float haze_night) {
	vec3 delta = scene_position - camera_position;
	float distance_m = max(length(delta), 0.001);
	vec3 ray = delta / distance_m;
	float warm = pow(max(0.0, dot(ray, normalize(vec3(0.92, 0.09, -0.36)))), 3.0);
	vec3 shade = mix(vec3(0.067, 0.122, 0.201), vec3(0.026, 0.044, 0.078), haze_night);
	vec3 sunset = mix(vec3(0.275, 0.171, 0.134), vec3(0.084, 0.047, 0.037), haze_night);
	float amount = (1.0 - exp(-distance_m * 0.000047)) * exp(-max(0.0, scene_position.y) * 0.00049);
	return mix(color, mix(shade, sunset, warm * 0.83), amount);
}
