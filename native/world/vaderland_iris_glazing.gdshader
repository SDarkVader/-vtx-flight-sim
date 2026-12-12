shader_type spatial;
render_mode cull_disabled, blend_mix, depth_draw_opaque, shadows_disabled, specular_schlick_ggx;

uniform sampler2D sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 annex_centre;
uniform vec2 portal_range;
uniform float night_amount;

varying vec3 world_point;
varying vec3 world_normal;

void vertex() {
	world_point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

float strip(float along, float spacing, float radius) {
	float distance_to_joint = abs(fract(along / spacing + 0.5) - 0.5) * spacing;
	float footprint = max(0.002, fwidth(along));
	return (1.0 - smoothstep(radius * 0.62, radius + footprint, distance_to_joint))
		* (1.0 - smoothstep(spacing * 0.25, spacing * 0.5, footprint));
}

void fragment() {
	vec3 normal = normalize(world_normal) * (FRONT_FACING ? 1.0 : -1.0);
	vec3 view = normalize(CAMERA_POSITION_WORLD - world_point);
	vec3 ray = reflect(-view, normal);
	vec2 at = vec2(atan(-ray.z, ray.x) / TAU, 1.0 - clamp(ray.y, 0.001, 0.999));
	vec2 dx = dFdx(at);
	vec2 dy = dFdy(at);
	dx.x -= round(dx.x);
	dy.x -= round(dy.x);
	vec3 reflected = mix(textureGrad(sky_day, at, dx, dy).rgb,
		textureGrad(sky_night, at, dx, dy).rgb, night_amount);
	float axis = world_point.x - annex_centre.x;
	float fresnel = pow(1.0 - abs(dot(view, normal)), 4.0);
	float frame = strip(axis, 5.0, 0.11);
	float inner_lamp = strip(axis - 0.24, 5.0, 0.046);
	float from_entry = min(abs(world_point.x - portal_range.x), abs(world_point.x - portal_range.y));
	float engagement = smoothstep(0.025, 0.72, night_amount);
	float warm = inner_lamp * (0.16 + engagement * 0.52)
		+ engagement * 0.32 * exp(-from_entry * 0.29) * (0.25 + 0.75 * fresnel);
	ALBEDO = mix(vec3(0.023, 0.049, 0.082), vec3(0.051, 0.074, 0.096), frame);
	METALLIC = 0.10 + 0.48 * frame;
	ROUGHNESS = mix(0.22, 0.48, frame);
	EMISSION = reflected * vec3(0.34, 0.53, 0.66) * (0.14 + 0.36 * fresnel)
		+ vec3(0.82, 0.308, 0.079) * warm;
	ALPHA = clamp(0.13 + 0.29 * fresnel + frame * 0.77 + inner_lamp * 0.62, 0.0, 1.0);
	if (UV2.x > 16.5) {
		// Static Records window. Its metal jambs and sill are geometry.
		// Admit the furnished scene without projecting the barrel lights.
		float tint = smoothstep(0.32, 0.81, abs(ray.y));
		ALBEDO = mix(vec3(0.016,0.031,0.049), vec3(0.028,0.061,0.081),tint);
		METALLIC = 0.12;
		ROUGHNESS = 0.225;
		EMISSION = reflected * vec3(0.44,0.61,0.76) * (0.23 + 0.52*fresnel);
		ALPHA = clamp(mix(0.32,0.21,engagement) + 0.57*fresnel,0.20,0.85);
	}
}
