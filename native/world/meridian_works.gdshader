shader_type spatial;
render_mode cull_disabled;
uniform float night_amount = .65;
uniform float city_seconds = 0.;
uniform sampler2D alloy : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rooms : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D reflectors : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
varying flat vec3 key;
varying vec3 local;
varying vec3 facing;
varying vec3 sight;

void vertex(){
	key = INSTANCE_CUSTOM.rgb;
	local = VERTEX;
	facing = NORMAL;
	sight = (CAMERA_POSITION_WORLD-(MODEL_MATRIX*vec4(VERTEX,1.)).xyz)*mat3(MODEL_MATRIX);
	if (UV.x > .5) {
		float speed = mix(.76,2.07,key.b) * (key.g < .5 ? -1. : 1.);
		float angle = city_seconds*speed+key.r*TAU;
		mat2 fan = mat2(vec2(cos(angle),sin(angle)),vec2(-sin(angle),cos(angle)));
		VERTEX.xy = fan*VERTEX.xy;
		NORMAL.xy = fan*NORMAL.xy;
	}
}
void fragment(){
	float night=smoothstep(.1,.87,night_amount);
	float rim=pow(1.-clamp(dot(NORMAL,VIEW),0.,1.),3.);
	float lens=step(.27,COLOR.a);
	vec3 tint=key.r<.28?vec3(.57,.30,1.):(key.r<.65?vec3(.024,.81,1.):vec3(.046,1.,.66));
	vec3 paint=COLOR.rgb;
	if (lens>.5 && COLOR.a<.8 && COLOR.b>COLOR.r){paint=tint;}
	float flux=.95+.05*sin(city_seconds*.94+key.r*52.);
	vec3 view=normalize(sight);
	vec2 plane=abs(facing.z)>.55?local.xy:(abs(facing.x)>.55?local.zy:local.xz);
	vec3 grain=texture(alloy,plane*.28+key.rg).rgb;
	float brushed=clamp(.29+3.4*grain.g,.36,1.58);
	float gloss=.5+.5*sin(local.y*1.7+local.x*.29+key.r*8.+view.y*3.5);
	float shine=pow(gloss,8.);
	vec3 bounce=mix(tint,vec3(1.,.49,.19),smoothstep(-2.4,2.6,local.y));
	ALBEDO=mix(paint*brushed,paint,lens);
	METALLIC=.67*(1.-lens);
	ROUGHNESS=mix(.38-grain.r*.26,.17,lens);
	vec3 fill=paint*(vec3(.33,.45,.59)+rim*.78+shine*bounce*1.48)*brushed;
	fill+=bounce*(.009+.025*shine);
	if (COLOR.a>.09 && COLOR.a<.25) {
		// Retreat behind the rail, with opposing motion on the outer pane.
		vec2 room_uv=local.xy/vec2(21.,7.26)+vec2(key.b,.5)+view.xy*.052;
		vec3 room=texture(rooms,vec2(room_uv.x,1.-room_uv.y)).rgb;
		vec3 reflection=texture(reflectors,local.xy*.078-view.xy*.19+key.rr).rgb;
		vec3 lamp=mix(vec3(1.5,.92,.51),vec3(.46,.94,1.35),key.g);
		float rail=step(.17,COLOR.a);
		fill=room*lamp*mix(2.66,.23,rail)+reflection*(.26+rim+rail*.57)+tint*.018;
		ALBEDO=paint*.36+room*.16;
		METALLIC=.24;
		ROUGHNESS=.14;
	}
	EMISSION=mix(fill*(.08+night*.74),paint*(.21+night*mix(3.78,5.4,step(.8,COLOR.a))*flux),lens);
}
