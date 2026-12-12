shader_type spatial;
render_mode cull_disabled;
#include "res://world/vaderland_photo_sky.gdshaderinc"
uniform vec3 lamps[15];
uniform sampler2D slate : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D steel : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float seconds;
varying vec3 pos;
varying vec3 norm;

void vertex(){
	pos = (MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	norm = normalize(MODEL_NORMAL_MATRIX*NORMAL);
}

void fragment(){
	int kind = int(round(UV2.x));
	vec3 n = normalize(norm)*(FRONT_FACING?1.:-1.);
	vec3 view = normalize(CAMERA_POSITION_WORLD-pos);
	vec3 ray = reflect(-view,n);
	vec3 sky = vtx_sample_photo_sky(vec3(ray.x,-ray.z,ray.y));
	float fres = pow(1.-abs(dot(n,view)),3.);
	vec2 panel = abs(n.y)>.65 ? UV : vec2(UV.x+UV.y,UV2.y);
	vec3 pool = vec3(0.);
	if (kind<5) {
		for(int i=0; i<15; i++){
			vec3 l = lamps[i]-pos;
			float d2 = max(.2,dot(l,l));
			l *= inversesqrt(d2);
			float direct = max(0.,dot(n,l));
			float shine = pow(max(0., dot(n, normalize(view+l))),kind==0?22.:89.);
			vec3 hue = i>=9 && i<14 ? vec3(.18,.8,1.) : vec3(1.,.52,.19);
			pool += hue*(.73*direct+1.36*shine)/(1.+d2*.8);
		}
		pool *= mix(.68,1.1,night_amount);
	}
	if(kind<2){
		vec2 joint = abs(fract((panel+vec2(floor(panel.y/.88)*.71,0.))/vec2(1.42,.88)+.5)-.5);
		float seam = 1.-smoothstep(.009,.025,min(joint.x,joint.y));
		vec3 stone = texture(slate,panel/2.28).rgb;
		float r = length(UV-vec2(-4.18,-5.57));
		float ring = (1.-smoothstep(.023,.045,min(abs(r-2.21),abs(r-2.38))))*float(kind==1);
		ALBEDO = mix((.035+stone*.27)*(1.-.55*seam),vec3(.32,.135,.049),ring);
		ROUGHNESS = kind==1?.33:.62;
		METALLIC = ring*.72;
		EMISSION = pool*(kind==1?.37:.16)+sky*(.02+.11*fres);
	} else if(kind<5){
		float grain = texture(steel,panel*vec2(.64,1.3)).r;
		vec3 pigment = kind==2?vec3(.47,.251,.072):vec3(.081,.123,.163);
		if(kind==4) {
			grain = texture(steel,panel*vec2(.23,3.47)).r;
			pigment=vec3(.187,.074,.03);
		}
		ALBEDO = pigment*(.53+grain*.91);
		METALLIC = kind==4?.13:.68;
		ROUGHNESS = kind==4?.49:.3+grain*.091;
		EMISSION = ALBEDO*(.19+pool*1.68) + pool*.097+sky*(.043+.16*fres);
	} else if(kind==5 || kind==6){
		float r = length(UV);
		float a = atan(UV.y,UV.x);
		float ticks = (1.-smoothstep(.08,.16,abs(fract(a/TAU*38.+.5)-.5)))*smoothstep(.71,.78,r);
		float major = (1.-smoothstep(.06,.15,abs(fract(a/TAU*9.+.5)-.5)))*smoothstep(.60,.67,r);
		float angle = 1.4+.61*sin(seconds*.79+pos.x*.83)+.16*sin(seconds*2.4);
		float needle = exp(-abs(sin(a-angle))*63.)*(1.-smoothstep(.74,.87,r))*step(0.,cos(a-angle));
		vec3 hue = kind==5?vec3(.12,.76,1.18):vec3(1.11,.50,.14);
		ALBEDO = vec3(.014,.032,.042);
		ROUGHNESS = .24;
		EMISSION = hue*(max(ticks,major)*(1.-smoothstep(.89,.94,r))+.81*needle+.38*exp(-abs(r-.94)*96.));
	} else {
		vec3 hue = kind==7?vec3(2.43,1.33,.61):vec3(.1,1.1,1.62)*(.83+.17*sin(UV2.y*166.+seconds*3.));
		ALBEDO = hue*.32;
		ROUGHNESS = .43;
		EMISSION = hue*mix(.53,1.,night_amount);
	}
}

