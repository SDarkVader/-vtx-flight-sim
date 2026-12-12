shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
#include "res://world/vtx_palette.gdshaderinc"

// The survey exports these triangle batches with POSITION alone. Recover
// the geometric normal from view-space derivatives without rebaking LODs.
uniform sampler2D microfinish : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 reflectance;
uniform float metal;
uniform float night_amount;
uniform bool lamp;
uniform bool guide;
varying vec3 survey_position;

void vertex() {
	survey_position = VERTEX;
}

void fragment() {
	vec3 facet = cross(dFdx(VERTEX), dFdy(VERTEX));
	vec3 n = facet / max(length(facet), 1e-15);
	NORMAL = dot(n,VIEW) < 0.0 ? -n : n;
	vec3 weights = abs(mat3(INV_VIEW_MATRIX) * NORMAL);
	weights *= weights;
	vec3 p = survey_position * 1.6;
	float finish = dot(weights,vec3(texture(microfinish,p.yz).r,
		texture(microfinish,p.zx).r,texture(microfinish,p.xy).r));
	float patina = smoothstep(0.31,0.82,finish);
	ALBEDO = reflectance * mix(0.85,1.0,patina);
	METALLIC = metal;
	ROUGHNESS = mix(0.41,0.72,finish) - metal*0.22;
	AO = 0.87+0.13*patina;
	if (lamp) {
		EMISSION = (guide ? VTX_LANE_CYAN : VTX_WORK_LIGHT)
			* mix(0.15,4.1,smoothstep(0.04,0.75,night_amount));
	}
}
