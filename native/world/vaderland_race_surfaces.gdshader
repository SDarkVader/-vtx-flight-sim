shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D granite : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float night_amount;
uniform float race_level;
varying flat int finish;
varying vec3 enu;
varying vec3 axis;

void vertex() {
	finish = int(round(COLOR.a*16.0));
	if (finish == 6) {
		// Original Lantern Race pennants, measured in metres from each pole.
		float sway = UV.x*(0.18*sin(TIME*1.7+UV.y*2.0+VERTEX.x)+0.06*sin(TIME*4.1+UV.x*5.0));
		VERTEX.xz += vec2(sway, 0.6*sway);
	}
	vec3 p = (MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
	enu = vec3(p.x,-p.z,p.y);
	axis = MODEL_NORMAL_MATRIX*NORMAL;
}

float joint(float coord, float half_width) {
	float w = max(0.001,fwidth(coord));
	float d = abs(fract(coord+0.5)-0.5);
	return (1.0-smoothstep(max(0.0,half_width-0.5*w),half_width+0.5*w,d))
		* min(1.0,2.0*half_width/w) * (1.0-smoothstep(0.24,0.55,w));
}

void fragment() {
	vec3 n = normalize(axis);
	if (dot(NORMAL,VIEW) < 0.0) NORMAL = -NORMAL;
	vec3 p = enu;
	float night = smoothstep(0.01,0.71,night_amount);
	ROUGHNESS = 0.79;
	METALLIC = 0.04;
	if (finish <= 3) {
		// Both course families paint the inclined surface itself. UVs are
		// signed metres along and across each ramp, even on the banked trail.
		bool ward = finish == 0;
		bool floating = finish == 1;
		bool slipway = finish == 3;
		float dry = smoothstep(race_level-0.2,race_level+0.35,p.z);
		float phase = (UV.x+abs(UV.y)*0.8)*(ward ? 0.30 : 0.32);
		float chevron = joint(phase+(ward ? 0.11 : 0.10),ward ? 0.11 : 0.10);
		float grooves = joint(UV.x*2.2,0.078);
		vec3 accent = floating ? vec3(0.62,0.36,0.10) : vec3(0.55,0.32,0.08);
		vec3 c = mix(vec3(0.045,0.045,0.052),accent,chevron);
		if (slipway) {
			c = mix(vec3(0.30,0.29,0.27),vec3(0.20,0.19,0.18),grooves);
			c = mix(vec3(0.06,0.10,0.08),c,dry);
		} else if (floating) {
			c = mix(vec3(0.02,0.05,0.05),c,dry);
		}
		vec3 grain = texture(asphalt,p.xy*0.27).rgb;
		float deck = step(0.2,n.y);
		ALBEDO = mix(vec3(0.07,0.07,0.08),c,deck)*(vec3(0.86)+0.56*grain);
		EMISSION = deck*c*night*(slipway ? 0.055 : 0.22*chevron);
		ROUGHNESS = mix(0.28,0.80,dry);
	} else if (finish <= 5) {
		// Contact hulls stay exact. Blend the basalt across the steep faces
		// in world space so the waterline and lichen wrap around the stones.
		vec3 weight = pow(abs(n),vec3(3.0));
		weight /= max(0.001,dot(weight,vec3(1.0)));
		vec3 rock = texture(granite,p.yz*0.35).rgb*weight.x
			+ texture(granite,p.xy*0.35).rgb*weight.y
			+ texture(granite,p.xz*0.35).rgb*weight.z;
		float natural = texture(granite,p.xy*0.11).g;
		float face = smoothstep(0.55,0.75,n.y);
		float dry = smoothstep(race_level-0.2,race_level+0.62,p.z+rock.x*0.18);
		float moss = smoothstep(0.17,0.43,natural)*dry*face;
		vec3 base = mix(vec3(0.047,0.051,0.060)+rock*0.38,vec3(0.15,0.16,0.084),moss*0.38);
		if (finish == 5) {
			// Columnar joints on the overlook's battered edges.
			float u = dot(p.xy,normalize(vec2(n.z,n.x)+vec2(0.00001)))/1.70;
			float wall = max(joint(u,0.06),joint(p.z/2.40+0.73*floor(u),0.035));
			base *= 1.0-0.50*wall*(1.0-face);
			base = mix(base,vec3(0.105)+rock*0.27,face);
		}
		ALBEDO = base*mix(0.43,1.0,dry);
		ROUGHNESS = mix(0.16,0.86,dry);
	} else {
		vec2 t = UV-vec2(0.5,0.55);
		float vee = (1.0-smoothstep(0.042,0.063,abs(t.y-abs(t.x)*1.5+0.12)))
			* (1.0-smoothstep(0.23,0.26,abs(t.y)));
		vec3 cloth = mix(COLOR.rgb,vec3(0.95,0.90,0.78),vee);
		ALBEDO = cloth;
		EMISSION = cloth*night*0.35;
	}
}
