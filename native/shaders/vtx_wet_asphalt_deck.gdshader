shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

#include "res://shaders/vtx_wet_surface.gdshaderinc"

uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 base_tint : source_color = vec4(1.,1.,1.,1.);
uniform bool fabricated = false;
varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec2 v_fabrication;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX,1.)).xyz;
	v_world_normal = normalize(MODEL_NORMAL_MATRIX*NORMAL);
	v_fabrication = VERTEX.xz;
}

void fragment() {
	vec3 wn = normalize(v_world_normal);
	if (!FRONT_FACING) {wn = -wn;}
	vec3 tex_col;
	float tracks;
	if (fabricated) {
		// F01 is an unwrapped triangle survey. Use part-local metres for
		// fabrication and tyres, world metres for water across cut lines.
		// The independent marking geometry remains untouched.
		bool road = wheel_track_strength>0.;
		float fleck = texture(albedo_tex,v_fabrication/2.8).r;
		float patina = texture(albedo_tex,v_fabrication/6.16).g;
		vec2 detail = mat2(vec2(.63,-.78),vec2(.78,.63))*v_fabrication*.93;
		float grit = texture(albedo_tex,detail).r;
		vec3 stock = road ? vec3(.115,.126,.14) : vec3(.195,.218,.25);
		tex_col = stock*(.47+patina*1.29+fleck*1.18+grit*.41)*base_tint.rgb;
		float offset = (abs(v_fabrication.y+7.5)-1.05)/.255;
		tracks = road ? exp(-offset*offset) : 0.;
	} else {
		tex_col = texture(albedo_tex,UV).rgb*base_tint.rgb;
		float lane = mix(UV.x,UV.y,wheel_track_axis_x);
		vec2 delta = (fract(lane*2.)-vec2(.28,.72))*8.5;
		vec2 bands = exp(-delta*delta);
		tracks = clamp(bands.x+bands.y,0.,1.)*(1.-smoothstep(.035,.23,fwidth(lane)));
	}
	vec2 water = vtx_wet_masks(v_world_pos.xz,wn.y,tracks,0.);
	ALBEDO = tex_col*vtx_wet_porosity(water,tex_col);
	float damp = mix(dry_roughness,dry_roughness*.76,water.y);
	ROUGHNESS = mix(damp,wet_roughness,water.x);
	METALLIC = 0.;
	SPECULAR = mix(.45,.68,water.x);
	vec3 relief = vtx_wet_gradient(v_world_pos.xz,water.x,TIME);
	vec3 grad = vec3(relief.x,0.,relief.y);
	grad -= wn*dot(grad,wn);
	NORMAL = normalize(mat3(VIEW_MATRIX)*normalize(wn-grad));
	AO = mix(.84,1.,relief.z);
}
