shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

#include "res://world/vtx_palette.gdshaderinc"
#include "res://world/vtx_aggregate.gdshaderinc"
#include "res://world/vaderland_cloud_light.gdshaderinc"
uniform vec3 sun_direction = vec3(-.873,.186,-.451);

uniform sampler2D asphalt_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float night_amount = 0.65;
uniform bool paint_only = false;

// U is signed lateral metres and V is chainage from the server's cross-sections.
varying vec3 site;
varying float section_finish;
varying float half_deck_width;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX,1.)).xyz;
	section_finish = COLOR.a;
	half_deck_width = COLOR.r * 16.0;
}

float stripe(float distance_to_paint, float half_width) {
	return vtx_line(distance_to_paint, half_width);
}

void fragment() {
	vec2 metres = UV;
	float primary_grain = texture(asphalt, metres / 3.7).r;
	float fine_grain = texture(asphalt, vec2(metres.y, -metres.x) / 1.42 + vec2(0.21, 0.57)).r;
	float grain = mix(primary_grain, fine_grain, 0.33);
	float micro = texture(asphalt_roughness, metres/3.7).r;
	float broad = texture(asphalt_roughness, metres/vec2(3.52,21.4)).r;
	float resolved = vtx_resolve(metres);
	float track = abs(metres.x)-.96;
	vec4 scan = vtx_aggregate(site.xz,(mat3(INV_VIEW_MATRIX)*NORMAL).y,micro, broad, exp(-5.*track*track), .87, resolved);
	float pigment = vtx_pigment(grain, micro, resolved);
	vec2 relief = texture(asphalt_normal,metres/3.7).rg*2.-1.;
	NORMAL = vtx_deck_normal(VERTEX,metres,NORMAL,relief * vtx_micro_normal(metres,scan,resolved));
	bool braking = section_finish > 0.50 && section_finish < 0.80;
	bool loop_arc = section_finish > 0.25 && section_finish < 0.50;
	bool east_road = section_finish > 0.08 && section_finish < 0.24;
	bool exit_road = section_finish >= 0.80;
	float outer_line = stripe(abs(metres.x) - max(half_deck_width - 0.90, 0.25), 0.105);
	float inner_line = stripe(abs(metres.x) - max(half_deck_width - 1.24, 0.25), 0.044);
	float dash = vtx_dash(metres.y+2.55,13.,5.1);
	float centre_line = stripe(metres.x, exit_road ? 0.095 : 0.13) * dash;
	float braking_bars = vtx_dash(metres.y+.37,18.,.74)
		* stripe(abs(metres.x) - max(half_deck_width - 2.35, 0.45), 0.78);
	vec3 pavement = vec3(0.081, 0.087, 0.092) * (.56 + grain * 1.64) * scan.w;
	vec3 stripe_color = vec3(0.82, 0.78, 0.66);
	if (east_road) {
		stripe_color = vec3(0.94, 0.95, 0.93);
	}
	vec3 amber = VTX_AMBER * pigment;
	stripe_color *= pigment;
	float curb = max(outer_line, inner_line * 0.70);
	float paint = max(centre_line, braking ? braking_bars * 0.74 : 0.0);
	// The approach guide and the actual deck use the same measured lane offset.
	float offset = abs(metres.x) - max(half_deck_width - 0.31, 0.25);
	float edge_light = stripe(offset, loop_arc ? 0.073 : 0.045);
	float stud_spacing = loop_arc ? 10.0 : 20.0;
	float stud_distance = mod(metres.y + stud_spacing * 0.5, stud_spacing) - stud_spacing * 0.5;
	float reflector = vtx_dash(metres.y+.27,stud_spacing,.54) * stripe(offset, 0.15);
	if (paint_only) {
		if (max(max(curb, paint), max(edge_light, reflector)) < 0.25) {
			discard;
		}
		pavement = amber;
	}
	ALBEDO = mix(mix(pavement, amber, curb), stripe_color, paint);
	ALBEDO *= 1.-.25*vtx_cloud_path(site,sun_direction)*(1.-night_amount);
	ROUGHNESS = scan.x;
	SPECULAR = mix(.45,.68,scan.y);
	EMISSION = night_amount * (amber * curb * 0.105 + stripe_color * paint * 0.025);
	if (!exit_road) {
		vec3 gold = VTX_AMBER;
		vec3 cyan = VTX_LANE_CYAN;
		vec3 violet = VTX_LANE_VIOLET;
		float edge_distance = max(0.0, half_deck_width - abs(metres.x));
		vec3 guide = mix(gold, cyan, step(0.0, metres.x));
		float bay = abs(stud_distance);
		float shade = 0.46 + 0.54 * exp(-0.35 * bay);
		float glancing = pow(1.0 - clamp(abs(dot(VIEW, NORMAL)), 0.0, 1.0), 2.0);
		float wash = exp(-0.63 * edge_distance) * shade;
		float bank = stripe(edge_distance - 0.53, 0.034);
		float marker = stripe(edge_distance - 0.53, 0.16) * vtx_dash(metres.y+.58,stud_spacing,1.16);
		// Paint-only aprons share the existing road. Elsewhere the shoulder
		// and the inward strip light leave a continuous diffuse and glossy wash.
		if (!paint_only) {
			float spread = (0.026 + 0.28 * night_amount) * (0.61 + grain + glancing * (.39 + .64*scan.y));
			EMISSION += guide * wash * spread;
			EMISSION += violet * exp(-0.87 * edge_distance - 0.49 * bay) * (0.11 + night_amount * 0.78);
			EMISSION += violet * (bank + marker) * (0.12 + 1.5 * night_amount);
		}
		ALBEDO = mix(ALBEDO, guide * 0.58, max(edge_light, reflector));
		EMISSION += guide * (edge_light * (0.12 + night_amount * (loop_arc ? 2.55 : 1.35))
			+ reflector * (0.36 + night_amount * 1.88));
	}
}
