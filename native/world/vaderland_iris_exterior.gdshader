shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D alloy : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D slate : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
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

float pinstripe(float coordinate, float spacing, float half_width) {
	float interval = abs(fract(coordinate / spacing + 0.5) - 0.5) * spacing;
	float footprint = max(0.002, fwidth(coordinate));
	return (1.0 - smoothstep(half_width * 0.58, half_width + footprint, interval))
		* (1.0 - smoothstep(spacing * 0.24, spacing * 0.65, footprint));
}

vec3 reflected_air(vec3 ray) {
	vec2 at = vec2(atan(-ray.z, ray.x) / TAU, 1.0 - clamp(ray.y, 0.001, 0.999));
	vec2 dx = dFdx(at);
	vec2 dy = dFdy(at);
	dx.x -= round(dx.x);
	dy.x -= round(dy.x);
	return mix(textureGrad(sky_day, at, dx, dy).rgb, textureGrad(sky_night, at, dx, dy).rgb, night_amount);
}

float portal_wash(vec3 point, vec3 normal, vec3 lamp, vec3 aim) {
	vec3 offset = lamp - point;
	float distance2 = dot(offset, offset);
	vec3 light_ray = offset * inversesqrt(max(distance2, 0.000001));
	float beam = smoothstep(0.7961, 0.97, dot(-light_ray, normalize(aim - lamp)));
	float cutoff = 1.0 - smoothstep(32.0, 58.0, sqrt(distance2));
	return max(0.0, dot(normal, light_ray)) * beam * cutoff * (210.0 / (70.0 + distance2));
}

void fragment() {
	vec3 normal = normalize(world_normal) * (FRONT_FACING ? 1.0 : -1.0);
	vec3 view = normalize(CAMERA_POSITION_WORLD - world_point);
	vec3 relative = world_point - annex_centre;
	vec2 polar = vec2(-relative.z, relative.y);
	float radial = length(polar);
	float fresnel = pow(1.0 - clamp(dot(view, normal), 0.0, 1.0), 3.0);
	float dark = smoothstep(0.012, 0.78, night_amount);
	vec3 reflected = reflected_air(reflect(-view, normal));
	int finish = int(UV2.x + 0.5);
	float plate = texture(alloy, UV * vec2(0.47, 0.34)).r;
	float filament = texture(alloy, UV * vec2(0.16, 2.42) + vec2(0.24, 0.53)).r;
	float seam = max(pinstripe(UV.x, 0.75, 0.010), pinstripe(UV.y, 3.4, 0.024));
	vec3 base = vec3(0.050, 0.063, 0.080);
	float metal = 0.66;
	float rough = 0.46;

	if (finish == 1) { // Rolled silver entrance lip and original bolt heads.
		base = vec3(0.095, 0.125, 0.151);
		rough = 0.36;
	} else if (finish == 2) { // Deep formed soffit.
		base = vec3(0.038, 0.054, 0.077);
		rough = 0.46;
	} else if (finish == 3) { // Existing bearings and blade trim.
		base = vec3(0.265, 0.159, 0.064);
		rough = 0.39;
		metal = 0.74;
	} else if (finish == 4) { // Real hinged blade plates, using attached polar UVs.
		base = vec3(0.053, 0.071, 0.092);
		rough = 0.35;
		metal = 0.72;
		seam = max(pinstripe(UV.x, 1.5, 0.021), pinstripe(UV.y, 5.25, 0.015));
	} else if (finish == 5) { // Frame stone and original records stair.
		float grain = texture(slate, vec2(world_point.x + world_point.z * 0.28, world_point.y + world_point.z * 0.52) * 0.37).r;
		base = vec3(0.076, 0.085, 0.091) * (0.76 + grain * 0.67);
		metal = 0.025;
		rough = 0.82;
		seam = 0.0;
	} else if (finish == 6) {
		base = vec3(0.038, 0.054, 0.071);
		rough = 0.43;
	}

	float portal_x = relative.x < 0.0 ? portal_range.x : portal_range.y;
	float side = relative.x < 0.0 ? -1.0 : 1.0;
	vec3 portal = vec3(portal_x, annex_centre.y, annex_centre.z);
	float local = 1.0 - smoothstep(14.0, 26.0, abs(world_point.x - portal_x));
	float amber = portal_wash(world_point, normal, portal + vec3(side * 8.8, -15.2, 17.4),
		portal + vec3(0.0, 3.0, 5.7));
	float blue = portal_wash(world_point, normal, portal + vec3(side * 8.8, -15.2, -17.4),
		portal + vec3(0.0, 3.0, -5.7));
	float face_lip = exp(-3.4 * abs(radial - 12.38)) + 0.54 * exp(-3.1 * abs(radial - 17.98));
	float near_face = 1.0 - smoothstep(2.5, 6.3, abs(world_point.x - portal_x));
	float bore_seam = pinstripe(relative.x, 5.0, 0.062);
	float bore_face = smoothstep(13.6, 14.6, radial) * (1.0 - smoothstep(15.4, 16.25, radial))
		* (1.0 - smoothstep(29.0, 31.0, abs(relative.x)));

	ALBEDO = base * (0.82 + plate * 0.47 + 0.18 * filament) * (1.0 - 0.31 * seam);
	METALLIC = metal;
	ROUGHNESS = clamp(rough + 0.12 * (1.0 - filament), 0.23, 0.9);
	SPECULAR = 0.46;
	EMISSION = reflected * (0.024 + 0.080 * fresnel) * mix(0.58, 1.0, metal);
	EMISSION += local * (vec3(1.0, 0.42, 0.13) * amber * 0.21
		+ vec3(0.11, 0.23, 0.42) * blue * 0.12) * (0.14 + 0.86 * dark);
	if (finish == 0 || finish == 3 || finish == 4) {
		EMISSION += vec3(0.52, 0.21, 0.052) * dark * near_face * face_lip * 0.25;
	}
	if (finish == 1) {
		EMISSION += vec3(0.72, 0.241, 0.045) * dark * smoothstep(0.46, 0.93, abs(normal.x))
			* smoothstep(13.7, 20.0, radial) * 0.50;
	}
	if (finish == 6) {
		EMISSION += vec3(1.0, 0.358, 0.071) * bore_face * bore_seam * (0.18 + 0.64 * dark);
	}
}
