shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Earth and exterior concrete from landscape.js galleryFinish. The existing
// Cathedral shader continues to own the detailed alloy lining and carriageway.
uniform sampler2D granite : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D turf : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D alloy : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 bore; // West and east stations, south coordinate, grade
uniform float night_amount;
varying vec3 site;
varying vec3 axis;
varying flat int part;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX,1.0)).xyz;
	axis = abs(MODEL_NORMAL_MATRIX*NORMAL);
	part = int(round(COLOR.a*16.0));
}

float seam(float coord, float radius) {
	float w = max(0.0001,fwidth(coord));
	float d = abs(fract(coord+0.5)-0.5);
	return (1.0-smoothstep(max(0.0,radius-w*0.5),radius+w*0.5,d))
		* min(1.0,radius*2.0/w)*(1.0-smoothstep(0.23,0.65,w));
}

void fragment() {
	if (dot(NORMAL,VIEW)<0.0) NORMAL = -NORMAL;
	vec3 p = vec3(site.x,-site.z,site.y);
	vec2 uv = axis.y > 0.72 ? p.xy : vec2(axis.z>axis.x?p.x:p.y,p.z);
	float night = smoothstep(0.01,0.81,night_amount);
	float level = site.y-bore.w;
	float outer = abs(site.z-bore.z);
	vec3 c = COLOR.rgb;
	ROUGHNESS = 0.68;
	METALLIC = 0.035;
	if (part<=1) {
		float variation = clamp(texture(granite,uv*0.094).g*1.98,0.0,1.0);
		vec3 texture_detail = texture(granite,uv*0.39).rgb;
		float grain = texture_detail.r*0.64+0.84;
		if (part == 1) {
			float course = (p.z+p.x*0.004)*1.38;
			float joint = seam(course,0.033);
			float bond = seam(uv.x*0.51+floor(course)*0.34,0.011);
			vec3 face = mix(vec3(0.083,0.095,0.087),vec3(0.20,0.20,0.16),variation);
			face *= grain*(1.0-0.33*max(joint,bond));
			vec3 sod = mix(vec3(0.047,0.075,0.035),vec3(0.23,0.217,0.108),variation);
			vec3 grass = texture(turf,p.xy*0.053).rgb;
			float tufts = texture(turf,uv*0.17).g;
			float fringe = smoothstep(0.78,0.995,UV.y+tufts*0.37);
			sod = mix(sod,grass,0.63)*grain;
			c = mix(face,sod,max(smoothstep(0.4,0.8,axis.y),fringe*0.68));
			ROUGHNESS = 0.91;
		} else {
			float joint = seam((p.x-bore.x)/16.0,0.012);
			float panel = seam(uv.x/2.65,0.007)*seam(p.z/1.4,0.018);
			c = mix(vec3(0.115,0.132,0.15),vec3(0.25,0.235,0.19),variation) * grain;
			c *= (1.0-0.26*joint)*(1.0-0.60*panel);
			c *= mix(vec3(0.51,0.57,0.63),vec3(1.0),smoothstep(0.8,0.87,level));
			if (axis.y > 0.72 && level>8.0) {
				c = mix(vec3(0.105,0.128,0.066),texture(turf,p.xy*0.053).rgb,0.59);
			}
			float front = 1.0-smoothstep(0.2,0.65,min(abs(p.x-bore.x),abs(p.x-bore.y)));
			float rail = 1.0-smoothstep(0.06,0.14,abs(level-7.4));
			EMISSION = vec3(1.1,0.60,0.21)*front*rail*smoothstep(6.7,7.1,level)*(0.20+night);
			// Keep the physical inner face behind the detailed bore liner.
			if (outer<10.84 && level<6.65) c *= vec3(0.27,0.31,0.36);
		}
	} else if (part == 2) {
		c *= 0.79+0.69*texture(alloy,uv*0.27).r;
		METALLIC = 0.58;
		ROUGHNESS = 0.39;
	} else if (part == 3) {
		c *= 0.81+0.67*texture(granite,uv*0.50).r;
		c *= 1.0-0.25*seam(p.z/1.16,0.009);
		ROUGHNESS = 0.79;
	} else {
		EMISSION = c*(0.61+1.31*night);
		c *= 0.48;
	}
	ALBEDO = c;
}
