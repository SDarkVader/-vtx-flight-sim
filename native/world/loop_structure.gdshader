shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

#include "res://world/vtx_palette.gdshaderinc"
#include "res://world/vtx_aggregate.gdshaderinc"
#include "res://world/vaderland_cloud_light.gdshaderinc"
uniform vec3 sun_direction = vec3(-.873,.186,-.451);

// Shared by Cathedral's measured hulls, Proving structures and the edge girders.
// Vertex alpha carries the surface kind. RGB holds each track's linear accent.
uniform sampler2D asphalt_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D alloy : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D granite : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float night_amount = 0.65;
uniform float deck_half_width;
varying vec3 position_m;
varying flat int finish;

void vertex() {
	position_m = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	finish = int(round(COLOR.a * 16.0));
}

float strip(float d, float radius) {
	float width = max(0.002, fwidth(d));
	return (1.0 - smoothstep(max(0.0, radius - width * 0.5), radius + width * 0.5, abs(d)))
		* min(1.0, 2.0 * radius / width);
}

void fragment() {
	vec3 p = vec3(position_m.x, -position_m.z, position_m.y);
	vec2 uv = vec2(0.51*p.x + 0.74*p.y, p.z + 0.31*p.x - 0.21*p.y);
	vec3 accent = COLOR.rgb;
	vec3 lamp = accent * mix(vec3(1.0), accent, 0.28);
	float night = night_amount;
	ROUGHNESS = 0.68;
	if (finish < 2) {
		// Lateral fraction and longitudinal chainage stay continuous over
		// the crown, where a horizontal world projection degenerates.
		vec2 metres = vec2(UV.x*deck_half_width,UV.y);
		vec2 detail = metres/3.17;
		vec3 grain = texture(asphalt, detail).rgb;
		float micro = texture(asphalt_roughness,detail).r;
		float broad = texture(asphalt_roughness,metres/vec2(3.94,21.2)).r;
		float track = abs(metres.x) - .95;
		vec4 scan = vtx_aggregate(position_m.xz,(mat3(INV_VIEW_MATRIX)*NORMAL).y,micro,broad,exp(-5.*track*track),.95,vtx_resolve(metres));
		vec2 bump = texture(asphalt_normal, detail).rg*2.-1.;
		NORMAL = vtx_deck_normal(VERTEX,metres,NORMAL,bump*vtx_micro_normal(metres,scan,vtx_resolve(metres)));
		ALBEDO = finish == 0 ? grain * 0.74 : vec3(0.026, 0.022, 0.036) + grain * 0.46;
		// A paired diffuse falloff is baked in track metres. Unlike point
		// lights it wraps the inversion and costs nothing on other streets.
		float side = clamp(UV.x, -1.0, 1.0);
		vec3 cyan = VTX_LANE_CYAN;
		lamp = accent.b>accent.r ? VTX_LANE_VIOLET : VTX_AMBER;
		vec3 spill = lamp * exp(-3.65 * (1.0 + side)) + cyan * exp(-3.65 * (1.0 - side));
		float interval = abs(mod(UV.y + 6.0, 12.0) - 6.0);
		float pool = 0.58 + 0.42 * exp(-interval * 0.66);
		float sheen = pow(1.0 - clamp(abs(dot(VIEW, NORMAL)), 0.0, 1.0), 3.0);
		float joint = vtx_dash(UV.y+.025,12.,.05);
		ALBEDO *= (1.0 - .26*joint) * scan.w;
		ALBEDO *= 1.-.25*vtx_cloud_path(position_m,sun_direction)*(1.-night);
		EMISSION = spill * pool * (0.014 + 0.27 * night) * (0.65 + grain + sheen * 0.45);
		if (finish == 1) {
			float guide = strip(abs(side) - 0.86, 0.015);
			float stud = strip(abs(side) - 0.74, 0.036) * vtx_dash(UV.y+.28,12.,.56);
			EMISSION += mix(lamp, cyan, step(0.0, side)) * (guide + 1.8 * stud) * (0.22 + 1.22 * night);
		}
		ROUGHNESS = scan.x;
		SPECULAR = mix(.45,.68,scan.y);
	} else if (finish == 3) {
		ALBEDO = texture(granite, uv * 0.32).rgb * vec3(0.90, 0.87, 0.79);
		ROUGHNESS = 0.87;
	} else if (finish == 6) {
		// Preserve the gold or violet lens even in the overcast dusk exposure.
		ALBEDO = 0.24 * accent;
		EMISSION = lamp * mix(0.95, 3.2, night);
	} else if (finish == 7 || finish == 8) {
		vec3 ink = finish == 7 ? vec3(0.50, 0.47, 0.43) : accent;
		ALBEDO = ink;
		EMISSION = ink * night * (finish == 7 ? 0.11 : 0.43);
	} else if (finish == 9) {
		vec2 inset = min(UV, vec2(1.0) - UV);
		float border = strip(min(inset.x * 7.0, inset.y) - 0.058, 0.018);
		ALBEDO = mix(vec3(0.008, 0.011, 0.019), accent, border);
		EMISSION = accent * border * (0.42 + night);
	} else {
		vec3 grain = texture(alloy, uv * 0.48).rgb;
		vec3 steel = vec3(0.023, 0.035, 0.052) + grain * 0.24;
		ALBEDO = steel * (finish == 5 ? 0.62 : 1.0);
		METALLIC = 0.35;
		ROUGHNESS = 0.42;
		if (finish == 4) {
			// A recessed lamp and its softer surround share the opaque fascia.
			float line = strip(UV.y - 0.35, 0.225);
			float surround = strip(UV.y - 0.35, 0.34);
			ALBEDO = mix(steel, 0.50 * accent, line);
			EMISSION = lamp * (line * mix(1.25, 3.1, night) + surround * 0.31 * night);
		} else if (finish == 5) {
			EMISSION = lamp * (0.012 * night);
		}
	}
}
