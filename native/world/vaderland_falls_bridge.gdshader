shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 route_datum;
uniform float road_width = 14.0;
uniform float night_amount = 0.65;
uniform int post_count_per_side = 13;

varying vec3 site;
varying vec3 normal_site;

void vertex() {
	// Keep the surveyed deck geometry exact while separating its top from
	// coincident terrain at the short bridge ties in the depth pass.
	VERTEX.y += 0.008 * step(3.5, UV.x);
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	normal_site = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

float hash_grid(vec2 point) {
	vec3 h = fract(vec3(point.xyx) * 0.1031);
	h += dot(h, h.yzx + 33.33);
	return fract((h.x + h.y) * h.z);
}

float grain_at(vec2 site_uv) {
	vec2 cell = floor(site_uv);
	vec2 f = fract(site_uv);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash_grid(cell), hash_grid(cell + vec2(1.0, 0.0)), f.x),
		mix(hash_grid(cell + vec2(0.0, 1.0)), hash_grid(cell + 1.0), f.x), f.y);
}

float line_coverage(float coordinate, float width) {
	float pixel = max(fwidth(coordinate), 0.003);
	float lo = max(coordinate - pixel * 0.5, -width);
	float hi = min(coordinate + pixel * 0.5, width);
	return clamp((hi - lo) / pixel, 0.0, 1.0);
}

float pool(float chain, float lateral, float side) {
	float station = clamp(round(chain / 46.0), 0.0, float(post_count_per_side - 1)) * 46.0;
	float across = (lateral - side * (road_width * 0.5 - 1.4)) / min(11.0, road_width * 0.55);
	float distance_to_pool = length(vec2((chain - station) / 29.0, across));
	float falloff = max(0.0, 1.0 - distance_to_pool);
	return falloff * falloff;
}

void fragment() {
	float part = floor(UV.x + 0.5);
	if (part > 3.5) {
		float chain = site.x - route_datum.x;
		float lateral = site.z - route_datum.z;
		vec2 survey = site.xz;
		vec2 texture_uv = mat2(vec2(0.922, -0.388), vec2(0.388, 0.922)) * survey / 5.34;
		float grain = texture(asphalt, texture_uv).r;
		float rough = texture(asphalt_roughness, texture_uv).r;
		float weather = grain_at(survey * 0.055);
		float route = step(0.0, chain) * step(site.x, route_datum.y);
		float road = route * (1.0 - smoothstep(road_width * 0.5 - 0.08, road_width * 0.5 + 0.02, abs(lateral)));
		vec3 binder = mix(vec3(0.047, 0.054, 0.061), vec3(0.098, 0.105, 0.113), weather)
			* (0.77 + 0.43 * grain);
		vec3 shoulder = COLOR.rgb * (0.64 + 0.46 * grain);
		vec2 bump = texture(asphalt_normal, texture_uv).rg * 2.0 - 1.0;
		vec3 surface_normal = normalize(vec3(bump.x * 0.07, 1.0, -bump.y * 0.07));
		NORMAL = normalize((VIEW_MATRIX * vec4(surface_normal, 0.0)).xyz);
		float edge = route * line_coverage(abs(lateral) - (road_width * 0.5 - 0.65), 0.525);
		// The native roadway already had 4.7 m dashes every 14 m.
		float dash = abs(mod(chain + 4.65, 14.0) - 7.0);
		float dash_pixel = clamp(fwidth(chain) * 0.5, 0.003, 2.3);
		float centre = route * line_coverage(lateral, 0.125)
			* (1.0 - smoothstep(2.35 - dash_pixel, 2.35 + dash_pixel, dash));
		vec3 marked = mix(mix(shoulder, binder, road), vec3(0.76, 0.40, 0.13) * (0.82 + grain * 0.26), edge);
		ALBEDO = mix(marked, vec3(0.73, 0.66, 0.49) * (0.78 + grain * 0.27), centre);
		ROUGHNESS = mix(0.64 + rough * 0.12, 0.76, max(edge, centre));
		METALLIC = 0.02;
		float lamps = (pool(chain, lateral, -1.0) + pool(chain, lateral, 1.0)) * road * night_amount;
		float guide_station = clamp(round(chain / 19.0), 0.0, floor((route_datum.y-route_datum.x) / 19.0)) * 19.0;
		float guide = exp(-abs(chain-guide_station)*0.80 - abs(abs(lateral)-(road_width*0.5-0.85))*2.8)
			* road * night_amount;
		vec3 guide_hue = lateral > 0.0 ? vec3(0.47, 0.31, 0.83) : vec3(0.95, 0.54, 0.19);
		EMISSION = vec3(0.50, 0.27, 0.084) * lamps * 0.37 + guide_hue * guide * 0.10;
	} else {
		bool shaft = part < 0.5;
		bool rail = part > 2.5;
		vec3 n = normalize(normal_site);
		float lift_distance = (fract(site.y / 1.2 + 0.5) - 0.5) * 1.2;
		float lift = line_coverage(lift_distance, 0.022) * (1.0 - smoothstep(0.22, 0.68, abs(n.y)));
		float streak = grain_at(vec2((site.x + site.z) * 0.90, site.y * 0.05));
		float grime = grain_at(site.xz * 0.15 + site.y * 0.02);
		float micro = texture(asphalt, vec2(dot(site.xz, vec2(0.77, 0.64)), site.y) * 0.32).r;
		float wet_base = (1.0 - smoothstep(0.04, 0.47, UV.y)) * float(shaft);
		vec3 cast_concrete = mix(COLOR.rgb, vec3(0.30, 0.285, 0.25), 0.61);
		cast_concrete *= (0.80 + 0.22 * grime) * (1.0 - 0.18 * streak) * (1.0 - 0.23 * lift)
			* (0.91 + 0.20 * micro) * (1.0 - 0.23 * wet_base);
		float seam = line_coverage((fract((site.x-route_datum.x)/58.0+0.5)-0.5)*58.0, 0.021);
		vec3 cast_metal = COLOR.rgb * (0.66 + 0.27 * grime + 0.22 * micro) * (1.0 - 0.25 * seam);
		ALBEDO = mix(cast_concrete, cast_metal, rail ? 0.83 : (shaft ? 0.0 : 0.48));
		ROUGHNESS = shaft ? mix(0.90, 0.74, wet_base) : (rail ? 0.55 : 0.72);
		METALLIC = shaft ? 0.02 : (rail ? 0.42 : 0.18);
	}
}
