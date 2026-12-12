shader_type spatial;
render_mode depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;
#include "res://shaders/vtx_basalt_core.gdshaderinc"
#include "res://world/vaderland_rock.gdshaderinc"

uniform float water_level_y = 0.;
uniform sampler2D gneiss : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 site;
varying vec3 axis;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX,1.)).xyz;
	axis = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec3 n = normalize(axis);
	if (dot(n,CAMERA_POSITION_WORLD-site)<0.) n=-n;
	vec3 dx = dFdx(site), dy = dFdy(site);
	float span = max(length(dx),length(dy));
	vec3 w = pow(abs(n),vec3(4.));
	w /= max(dot(w,vec3(1.)),.00001);
	float chip = vtx_mineral(gneiss,site,dx,dy,w,.45).g;
	float h = vtx_strata(site,n,span);
	float snow,tide;
	vec4 finish = vtx_basalt_finish(site,n,h,water_level_y,snow,tide);
	// Recover slopes of one filtered height field in screen differentials.
	// Four complete triplanar evaluations per pixel cost far more in 4K.
	vec3 normal = vtx_stone_normal(n,dx,dy,(h*.14+chip*.039)*rock_bump*(1.-snow*.65));
	// The scan carries baked quarry shadows. Use a restrained reflectance
	// variation here and let the real crevices take contact shadow once.
	vec3 dry_stone = clamp(finish.rgb * clamp(.96+chip*.69,.96,1.18),vec3(.04),vec3(.1));
	ALBEDO = mix(dry_stone,finish.rgb,max(tide,snow));
	ROUGHNESS = finish.a;
	METALLIC = 0.;
	SPECULAR = mix(.42,.65,max(tide,.6*(1.-clamp(n.y,0.,1.))));
	AO = mix(.67,1.,smoothstep(.18,.72,h));
	NORMAL = normalize((VIEW_MATRIX * vec4(normal,0.)).xyz);
}
