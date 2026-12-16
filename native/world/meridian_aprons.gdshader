shader_type spatial;
#include "res://world/meridian_spill.gdshaderinc"
uniform float night_amount = .65;
uniform sampler2D slab : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
varying vec3 site;
void vertex() {
	site=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
}
float track(float x,float half_width,float pixel) {
	return (1.-smoothstep(half_width-pixel*.55,half_width+pixel*.55,abs(x)))*min(1.,half_width*2./pixel);
}
void fragment(){
	vec2 px=max(vec2(.001),fwidth(UV));
	float rim=10.*COLOR.r-UV.y;
	float drain=track(rim-.76,.21,px.y);
	float grate=step(.43,fract(UV.x*6.))*(1.-smoothstep(.06,.22,px.x));
	vec3 pavement=texture(slab,site.xz*.087).rgb;
	vec3 plate=mix(vec3(.079,.11,.154),vec3(.135,.14,.156),COLOR.g);
	plate *= .6+2.1*pavement;
	float stripe=track(rim-1.18,.036,px.y);
	float patch=track(mod(UV.x+2.,4.)-2.,.028,px.x);
	plate*=1.-patch*.67;
	plate=mix(plate,vec3(.013,.019,.027)+grate*.067,drain);
	plate+=stripe*vec3(.68,.49,.24);
	float dot_light=track(rim-.32,.088,px.y)*track(mod(UV.x+3.,6.)-3.,.41,px.x);
	float lamp=track(mod(UV.x+3.,6.)-3.,1.44,px.x);
	float spill=exp(-abs(rim-.35)*1.62);
	vec3 tone=mix(VTX_WORK_LIGHT,VTX_SKY_FILL,step(.71,COLOR.g));
	ALBEDO=plate;
	METALLIC=.14+.47*drain;
	ROUGHNESS=.27+.21*pavement.r;
	EMISSION=night_amount*(tone*(dot_light*3.8+spill*(.035+lamp*.075))+plate*.32)
		+ pavement_spill(site,CAMERA_POSITION_WORLD,night_amount,vec2(0.));
}

