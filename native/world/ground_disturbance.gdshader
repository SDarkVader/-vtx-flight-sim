shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_lambert_wrap, specular_disabled;

// One instanced batch for both soft drifting dust and tiny ballistic grains.
// Keep normal depth testing, fog and scene light on these shallow plumes.
varying vec3 material_data;

void vertex() {
	vec4 eye = MODELVIEW_MATRIX[3];
	float distance_m = length(eye.xyz);
	float opacity = INSTANCE_CUSTOM.y * smoothstep(0.4, 1.6, distance_m)
		* (1.0 - smoothstep(55.0, 95.0, distance_m));
	float diameter = min(INSTANCE_CUSTOM.x, distance_m * 0.16);
	material_data = vec3(opacity, INSTANCE_CUSTOM.zw);
	MODELVIEW_MATRIX = mat4(vec4(1.0, 0.0, 0.0, 0.0),
		vec4(0.0, 1.0, 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), eye);
	VERTEX.xy *= diameter * vec2(1.0, mix(0.69, 0.93, INSTANCE_CUSTOM.z));
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float seed = material_data.y;
	float grain = material_data.z;
	float radius2 = dot(p, p);
	float edge = 1.0 - smoothstep(0.0, 1.0, radius2);
	float density = 0.78 + 0.22 * sin(7.0 * p.x + seed * 30.0) * cos(6.0 * p.y + seed * 17.0);
	float clod = 1.0 - smoothstep(0.36, 0.81, radius2);
	ALPHA = material_data.x * mix(edge * edge * density, clod, grain);
	ALBEDO = mix(vec3(0.27, 0.19, 0.115), vec3(0.078, 0.049, 0.027), grain) * (0.84 + 0.32 * seed);
	NORMAL = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	ROUGHNESS = 1.0;
}
