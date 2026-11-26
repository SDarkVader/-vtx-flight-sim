shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D offices : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D alloy_scan : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D slate_scan : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform vec2 block_anchors[7];
uniform vec3 block_dimensions[7];
uniform float night_amount = 0.65;
uniform float scenery_clock = 0.0;

varying vec3 surface_position;
varying vec3 surface_normal;

void vertex() {
	surface_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	surface_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

float survey_hash(vec2 a) {
	vec3 p = fract(a.xyx * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float service_noise(vec2 a) {
	vec2 i = floor(a);
	vec2 f = fract(a);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(survey_hash(i), survey_hash(i + vec2(1.0, 0.0)), f.x),
		mix(survey_hash(i + vec2(0.0, 1.0)), survey_hash(i + 1.0), f.x), f.y);
}

vec3 sky_reflection(vec3 ray) {
	vec2 coordinates = vec2(atan(-ray.z, ray.x) / TAU, 1.0 - clamp(ray.y, 0.001, 0.999));
	vec2 dx = dFdx(coordinates);
	vec2 dy = dFdy(coordinates);
	dx.x -= round(dx.x);
	dy.x -= round(dy.x);
	return mix(textureGrad(sky_day, coordinates, dx, dy).rgb,
		textureGrad(sky_night, coordinates, dx, dy).rgb, night_amount);
}

void fragment() {
	int kind = int(floor(UV2.x + 0.5));
	int wall = int(floor(UV2.y + 0.5));
	int block = wall / 4;
	int side = wall % 4;
	vec2 anchor = block_anchors[block];
	vec3 dim = block_dimensions[block];
	vec3 n = normalize(surface_normal);
	vec3 view = normalize(CAMERA_POSITION_WORLD - surface_position);
	vec3 reflected = sky_reflection(reflect(-view, n));
	float grazing = 1.0 - clamp(dot(n, view), 0.0, 1.0);
	float dusk = smoothstep(0.05, 0.75, night_amount);
	float grain = texture(alloy_scan, vec2(UV.x / 2.9, 1.0 - UV.y * 0.22)).r;
	float identity = survey_hash(anchor);
	vec3 graphite = mix(vec3(0.040, 0.061, 0.083), vec3(0.100, 0.123, 0.135), identity);
	vec3 cladding = graphite * (0.78 + 0.27 * grain);
	ALBEDO = cladding;
	METALLIC = 0.49;
	ROUGHNESS = 0.53;
	SPECULAR = 0.48;
	EMISSION = reflected * (0.019 + 0.043 * grazing * grazing);

	if (kind == 4) {
		float standing_joints = abs(fract(UV.x / 1.18 + 0.5) - 0.5) * 1.18;
		float pixel = fwidth(UV.x);
		float seam = (1.0 - smoothstep(0.018, 0.038 + pixel, standing_joints))
			* (1.0 - smoothstep(0.15, 0.51, pixel));
		float wide_joins = abs(fract(UV.y / 4.6 + 0.5) - 0.5) * 4.6;
		float lap = 1.0 - smoothstep(0.021, 0.085 + fwidth(UV.y), wide_joins);
		ALBEDO = cladding * (0.81 - 0.27 * seam - 0.14 * lap);
		ROUGHNESS = mix(0.43, 0.65, max(seam, lap));
		EMISSION *= 0.80;
	} else if (kind == 5) {
		float along = side < 2 ? -surface_position.z : surface_position.x;
		vec2 cells = vec2(along / 6.0, (surface_position.y + 0.2) / 4.8);
		vec2 pane = fract(cells);
		vec2 filter = min(fwidth(cells), vec2(0.15));
		float glass = smoothstep(0.08 - filter.x, 0.13 + filter.x, pane.x)
			* (1.0 - smoothstep(0.88 - filter.x, 0.94 + filter.x, pane.x))
			* smoothstep(0.44 - filter.y, 0.50 + filter.y, pane.y)
			* (1.0 - smoothstep(0.87 - filter.y, 0.91 + filter.y, pane.y));
		glass *= 1.0 - smoothstep(0.15, 0.5, max(fwidth(cells.x), fwidth(cells.y)));
		float occupancy = step(0.62, survey_hash(vec2(floor(along / 12.0), floor(cells.y))));
		float narrow_flute = cos(along * 9.0) * (1.0 - smoothstep(0.10, 0.32, fwidth(along)));
		vec3 shaft = mix(vec3(0.039, 0.056, 0.075), vec3(0.095, 0.126, 0.161), grain);
		ALBEDO = mix(shaft * (0.83 + 0.15 * narrow_flute), vec3(0.021, 0.044, 0.066), glass);
		METALLIC = mix(0.48, 0.10, glass);
		ROUGHNESS = mix(0.63, 0.29, glass);
		EMISSION += glass * (reflected * 0.13 + vec3(0.40, 0.19, 0.053) * occupancy * (0.22 + 0.78 * dusk));
		float crown = 1.0 - smoothstep(0.045, 0.14 + fwidth(UV.y), abs(dim.z - UV.y - 0.39));
		EMISSION += vec3(0.78, 0.43, 0.14) * crown * (0.32 + 0.68 * dusk);
	} else {
		float face = side == 0 ? -3.0 : (side == 1 ? 3.0 : (side == 2 ? -7.0 : 7.0));
		float span = side < 2 ? dim.y : dim.x;
		float columns = max(2.0, floor(span / 6.4 + 0.5));
		float first_level = min(5.4, 0.52 * dim.z);
		float upper = max(1.0, dim.z - first_level - 0.82);
		float storeys = max(1.0, floor(upper / 4.25 + 0.5));
		float ht = UV.y;
		bool ground = ht < first_level;
		vec2 section = vec2(UV.x * columns / span, (ht - first_level) * storeys / upper);
		if (ground) {
			section.y = ht / first_level - 1.0;
		}
		vec2 dx = dFdx(section);
		vec2 dy = dFdy(section);
		vec2 aa = clamp((abs(dx) + abs(dy)) * 0.66, vec2(0.004), vec2(0.12));
		vec2 cell = min(floor(section), vec2(columns - 1.0, storeys - 1.0));
		vec2 at = clamp(section - cell, vec2(0.0), vec2(1.0));
		float room = survey_hash(cell + anchor + face);
		float tenancy = survey_hash(floor((cell + 1.0) / 2.0) + anchor + face);
		float spine = floor(columns * mix(0.24, 0.70, survey_hash(anchor + face)));
		float streak = service_noise(UV * vec2(6.2, 0.16) + anchor);
		float weather = service_noise(UV * vec2(0.34, 0.73) + anchor * 0.43);
		float joints = 1.0 - smoothstep(0.008, 0.027 + aa.x, min(at.x, 1.0 - at.x));
		float storey_joint = 1.0 - smoothstep(0.010, 0.044 + aa.y, min(at.y, 1.0 - at.y));

		if (kind == 0) {
			float core = 1.0 - step(0.5, abs(cell.x - spine));
			ALBEDO = mix(cladding, vec3(0.154, 0.129, 0.099), core * 0.53);
			ALBEDO *= (1.0 - 0.29 * joints - 0.18 * storey_joint);
			ALBEDO *= 1.0 - smoothstep(0.48, 0.78, streak) * 0.15 * (0.47 + 0.53 * weather);
			float crown = smoothstep(dim.z - 0.82, dim.z - 0.58, ht);
			ALBEDO *= mix(vec3(1.0), vec3(0.71, 0.78, 0.84), crown);
			float plinth = 1.0 - smoothstep(0.89, 0.99, ht);
			float stone = texture(slate_scan, vec2(UV.x / 2.6, 1.0 - UV.y / 2.6)).r;
			ALBEDO = mix(ALBEDO, vec3(0.087, 0.083, 0.074) * (0.68 + 0.62 * stone), plinth);
			METALLIC = mix(METALLIC, 0.035, plinth);
			ROUGHNESS = mix(ROUGHNESS, 0.84, plinth);
		} else if (kind == 1) {
			vec3 reveal = mix(vec3(0.030, 0.035, 0.041), vec3(0.163, 0.137, 0.106), 0.31 + 0.18 * identity);
			ALBEDO = reveal * (0.67 + 0.38 * streak);
			ROUGHNESS = 0.48;
			EMISSION *= 0.75;
		} else if (kind == 2) {
			float ribs = 1.0 - smoothstep(0.04, 0.16, abs(fract(ht / 0.24) - 0.5));
			ribs *= 1.0 - smoothstep(0.075, 0.25, fwidth(ht));
			ALBEDO = mix(vec3(0.046, 0.054, 0.057), vec3(0.104, 0.088, 0.065), tenancy)
				* (0.77 + 0.34 * grain - 0.20 * ribs);
			ROUGHNESS = 0.59;
			EMISSION = reflected * 0.029;
		} else {
			vec2 low = ground ? vec2(0.12, 0.32) : vec2(0.12, 0.43);
			vec2 top = ground ? vec2(0.88, 0.84) : vec2(0.88, 0.88);
			vec2 room_size = top - low - vec2(0.058, 0.084);
			vec2 uv = (at - low - vec2(0.029, 0.047)) / room_size;
			vec3 along = side < 2 ? vec3(0.0, 0.0, -1.0) : vec3(1.0, 0.0, 0.0);
			vec2 inset = clamp(uv - 0.14 * vec2(dot(view, along), view.y), vec2(0.025), vec2(0.975));
			vec2 atlas = vec2(4.0, 7.0);
			vec2 tile = floor(vec2(tenancy, room) * atlas);
			// The browser uploads these photos flipped in Y. Keep the photographed rooms upright.
			vec2 photo_uv = (tile + 0.065 + inset * 0.87) / atlas;
			vec2 photo_scale = vec2(0.87, -0.87) / (atlas * room_size);
			vec3 photo = textureGrad(offices, vec2(photo_uv.x, 1.0 - photo_uv.y),
				dx * photo_scale, dy * photo_scale).rgb;
			float occupied = smoothstep(0.31, 0.74, 0.78 * tenancy + 0.22 * room);
			float cycle = scenery_clock / (208.0 + room * 125.0) + room * 21.0 + tenancy * 9.0;
			float late = mix(survey_hash(cell + anchor + floor(cycle)), survey_hash(cell + anchor + floor(cycle) + 1.0),
				smoothstep(0.84, 0.98, fract(cycle)));
			occupied *= mix(1.0, 0.78 + 0.22 * late, step(0.80, room));
			vec3 lamp = mix(vec3(0.72, 0.86, 1.04), vec3(1.19, 0.76, 0.40),
				smoothstep(0.19, 0.78, tenancy * 0.67 + identity * 0.45));
			float sill = smoothstep(0.04, 0.23, inset.y);
			float lintel = 1.0 - 0.58 * smoothstep(0.71, 1.0, inset.y);
			float mullion = 1.0 - smoothstep(0.010, 0.027 + aa.x, abs(at.x - 0.50));
			float transom = (1.0 - smoothstep(0.012, 0.030 + aa.y, abs(uv.y - 0.74))) * step(0.55, room);
			float frame = 0.90 * max(mullion, transom);
			ALBEDO = mix(vec3(0.012, 0.022, 0.034), vec3(0.034, 0.043, 0.049), frame);
			EMISSION = (reflected * vec3(0.25, 0.36, 0.51) * (0.45 + 0.45 * grazing * grazing * grazing)
				+ photo * lamp * (0.19 + 0.73 * occupied * dusk) * sill * lintel * (1.0 - 0.60 * grazing)) * (1.0 - frame);
			METALLIC = mix(0.05, 0.55, frame);
			ROUGHNESS = mix(0.26, 0.52, frame);
		}
	}
}
