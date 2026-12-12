shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D alloy : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D slate : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D offices : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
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
	} else if (finish == 12) {
		// The captured sky is already reflected by the laminated skin below.
		// Avoid a second, untinted environment reflection over the rooms.
		base = vec3(0.002, 0.006, 0.011);
		metal = 0.0;
		rough = 0.34;
		seam = 0.0;
	} else if (finish == 13) {
		base = vec3(0.074, 0.094, 0.119);
		metal = 0.57;
		rough = 0.46;
		seam = 0.0;
	} else if (finish == 14 || finish == 15) {
		vec2 grain_uv = vec2(relative.x + relative.z, world_point.y + relative.z * 0.55);
		float stone = texture(slate, grain_uv * 0.45).r;
		base = vec3(0.105, 0.118, 0.129) * (0.48 + 0.62 * stone);
		metal = 0.06;
		rough = 0.77;
		seam = pinstripe(grain_uv.x, 1.63, 0.014);
		if (finish == 14) {
			float footing = smoothstep(0.04,0.30,world_point.y + 0.036 * filament);
			base *= mix(0.38,1.18,footing);
		} else {
			// The leading edges and cheek trims are separate folded sections.
			// Two rough anti-slip inserts lie in the level sandstone behind them.
			float grip = max(pinstripe(relative.x+44.94,0.32,0.009),
				pinstripe(relative.x+44.90,0.32,0.009)) * abs(normal.y);
			base *= 1.0 - 0.62 * grip;
			rough += 0.12 * grip;
		}
	} else if (finish == 16) {
		float run = abs(relative.z) - 0.46 * relative.y;
		float joint = pinstripe(relative.x, 2.40, 0.024);
		float crease = pinstripe(relative.x - 0.082, 2.4, 0.021);
		float fold = smoothstep(0.40, 0.63, abs(normal.x));
		base = mix(vec3(0.056, 0.078, 0.101),vec3(0.23,0.27,0.31),max(fold,crease));
		rough = 0.43;
		seam = max(joint,pinstripe(run,4.20,0.019));
	} else if (finish >= 8) {
		// The profile, socket wells and raked joints are cut into the mesh.
		// Grain rides its polar UVs, while reflected light stays in the world.
		seam = 0.0;
		if (finish == 8) {
			base = vec3(0.315, 0.365, 0.397);
			metal = 0.75;
			rough = 0.30;
		} else if (finish == 9) {
			base = vec3(0.041, 0.064, 0.094);
			metal = 0.72;
			rough = 0.39;
		} else if (finish == 10) {
			base = vec3(0.010, 0.015, 0.020);
			metal = 0.18;
			rough = 0.70;
		} else {
			base = vec3(0.47, 0.229, 0.075);
			metal = 0.73;
			rough = 0.29;
		}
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
	// Stationary backing plate and inner stone reveal. Dark concentric
	// lands alongside the race keep a fixed reference for its movement.
	float end_face = smoothstep(0.80, 0.98, abs(normal.x));
	if (finish == 0 && near_face > 0.0 && radial < 19.0) {
		float socket = 1.0 - smoothstep(14.23, 14.56, radial);
		float lip = 1.0 - smoothstep(0.045, 0.092, abs(radial - 14.64));
		float recess = 1.0 - smoothstep(0.20, 0.31, abs(radial - 15.11));
		float track = 1.0 - smoothstep(0.09, 0.16, abs(radial - 17.91));
		float occlusion = max(socket, max(recess * 0.68, track));
		base = mix(base, vec3(0.034, 0.048, 0.065), end_face);
		base = mix(base, vec3(0.176, 0.192, 0.214), lip * end_face);
		base *= 1.0 - 0.72 * occlusion;
		rough = 0.56 + 0.16 * occlusion - 0.23 * lip;
		metal = 0.54;
	} else if (finish == 5 && near_face > 0.0 && radial < 15.93) {
		float reveal = 1.0 - smoothstep(0.26, 0.43, abs(radial - 12.87));
		float rim = 1.0 - smoothstep(0.064, 0.104, abs(radial - 12.51));
		float joint = max(pinstripe(UV.x, 0.30, 0.004), pinstripe(radial, 2.45, 0.038));
		base = mix(base, vec3(0.033, 0.056, 0.082), reveal);
		base = mix(base, vec3(0.23, 0.196, 0.133), rim);
		base *= 1.0 - joint * 0.61;
		metal = 0.08 + 0.55 * max(reveal, rim);
		rough = 0.67 - 0.33 * max(reveal, rim);
	}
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
	if (finish == 12) {
		// One complete room per bay, bounded by the actual extruded
		// mullions. Select interior pixels within the original 8x8 survey.
		vec2 inside = fract(UV);
		vec2 cell = vec2(UV2.y + 13.7 * normal.x + 9.81*normal.z, floor(UV.y));
		float bank = fract(sin(dot(vec2(floor(cell.x/5.8),cell.y),vec2(11.43,71.19))) * 4519.65);
		float suite = fract(sin(dot(cell,vec2(28.47,21.1))) * 1713.34);
		vec2 bay = floor(vec2(suite,bank) * 8.0);
		float occupied = smoothstep(0.27,0.69,0.64*bank + 0.36*suite);
		// Keep a mix of staffed rooms and dark shuttered bays even where
		// an entire course is just one light high, above the west stair.
		if (occupied > 0.52) {
			float pick = floor(fract(2.7*suite + 1.8*bank)*6.0);
			bay = pick < 1.0 ? vec2(1,0) : pick < 2.0 ? vec2(4,5)
				: pick < 3.0 ? vec2(6,3) : pick < 4.0 ? vec2(2,1)
				: pick < 5.0 ? vec2(3,6) : vec2(0,4);
		}
		float across = dot(view,vec3(normal.z,0.0,-normal.x));
		vec2 sight = inside - vec2(across,view.y)*0.17*inside*(1.0-inside)*4.0;
		vec2 span = vec2(0.108,0.100);
		vec2 uv = (bay+0.5)*vec2(0.125,0.120) + (sight-0.5)*span*vec2(1.0,-1.0);
		vec3 room = textureGrad(offices,uv,
			dFdx(UV)*span*vec2(1.0,-1.0),dFdy(UV)*span*vec2(1.0,-1.0)).rgb;
		float reveal = smoothstep(0.01,0.14,min(inside.x,1.0-inside.x))
			* (1.0 - smoothstep(0.76,0.98,inside.y));
		float light = mix(0.036,0.50+0.31*dark,occupied)*(0.53+0.47*reveal);
		vec3 pane = reflected * vec3(0.28,0.46,0.65) * (0.11+0.46*fresnel)
			* (0.71+0.29*reveal) * (0.72+0.31*suite);
		vec3 interior = room * light * vec3(1.12,0.90,0.69) * (1.0-0.78*fresnel);
		EMISSION = pane + interior/(1.0+interior*1.4);
		SPECULAR = 0.075;
		ROUGHNESS = 0.33 + 0.08*bank;
	} else if (finish >= 8 && finish <= 11) {
		float channel = exp(-3.2 * abs(radial - 12.38));
		float facing = clamp(dot(normal, normalize(vec3(-side * 0.36, polar.y, -polar.x))), -1.0, 1.0);
		vec3 bounce = vec3(1.0, 0.44, 0.135) * channel * max(0.0, 0.37-facing);
		EMISSION += (bounce * (0.12 + 0.33 * dark) + reflected * (0.08 + 0.16 * fresnel)) * metal;
		if (finish == 10) { EMISSION *= 0.13; }
	}
	if (finish == 0 || finish == 3 || finish == 4) {
		EMISSION += vec3(0.52, 0.21, 0.052) * dark * near_face * face_lip * 0.25;
	}
	if (finish == 1) {
		EMISSION += vec3(0.72, 0.241, 0.045) * dark * smoothstep(0.46, 0.93, abs(normal.x))
			* smoothstep(13.7, 20.0, radial) * 0.21;
	}
	if (finish == 6) {
		EMISSION += vec3(1.0, 0.358, 0.071) * bore_face * bore_seam * (0.18 + 0.64 * dark);
	}
}
