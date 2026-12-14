shader_type spatial;
render_mode cull_disabled;

#include "res://world/vtx_palette.gdshaderinc"
#include "res://world/vtx_aggregate.gdshaderinc"
#include "res://world/vaderland_cloud_light.gdshaderinc"
uniform vec3 sun_direction = vec3(-.873,.186,-.451);
uniform float night_amount = .65;

uniform sampler2D aggregate : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool sealed_deck = false;
uniform vec4 surface_tint : source_color = vec4(0.32, 0.34, 0.34, 1.0);
uniform float detail_scale = 0.5;
uniform float roughness = 0.85;
varying vec3 site_position;

void vertex() {
	site_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 position = site_position.xz;
	vec2 uv = position * detail_scale;
	vec3 grains = texture(aggregate, uv).rgb;
	float texture_value = dot(grains, vec3(0.2126, 0.7152, 0.0722));
	float patches = sin(position.x * 0.109 + sin(position.y * 0.111))
		* sin(position.y * 0.159 + sin(position.x * 0.058));
	ALBEDO = surface_tint.rgb * (0.80 + texture_value * 0.85 + patches * 0.075);
	ROUGHNESS = roughness;
	SPECULAR = 0.0;
	if (sealed_deck) {
		// Keep the surveyed banking. The normal's green channel points north (-Z).
		vec2 bump = texture(asphalt_normal, uv).rg * 2.0 - 1.0;
		float rough = texture(asphalt_roughness, uv).r;
		float resolved = vtx_resolve(position);
		vec2 angled = mat2(vec2(.8,-.6), vec2(.6,.8))*position;
		float broad = texture(asphalt_roughness, angled/19.6).r;
		vec4 scan = vtx_aggregate(position,(mat3(INV_VIEW_MATRIX)*NORMAL).y,rough,broad,0.,.96,resolved);
		vec3 relief = mat3(VIEW_MATRIX) * vec3(bump.x, 0.0, -bump.y);
		NORMAL = normalize(NORMAL + relief * vtx_micro_normal(position,scan,resolved));
		ROUGHNESS = scan.x;
		SPECULAR = mix(.45,.68,scan.y);
		ALBEDO *= scan.w * (.91+.19*scan.z);
		ALBEDO *= 0.73 + clamp(grains * 2.15, vec3(0.0), vec3(0.78));
	}
	ALBEDO *= 1.-.26*vtx_cloud_path(site_position,sun_direction)*(1.-night_amount);
	EMISSION = ALBEDO * mix(vec3(.14), VTX_SKY_FILL*.16, night_amount);
}
