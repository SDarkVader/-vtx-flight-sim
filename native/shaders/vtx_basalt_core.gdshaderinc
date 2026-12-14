#ifndef VTX_BASALT_CORE
#define VTX_BASALT_CORE
// World metres. The optical survey and the Forward+ cut stone share this
// projection, independent of tangent data or the mesh's local pivot.
uniform float rock_scale = .085;
uniform float detail_scale = .75;
uniform float rock_bump : hint_range(0.,3.) = 1.45;
uniform float cliff_wet_roughness : hint_range(.1,.6) = .28;
uniform float scree_roughness : hint_range(.5,.98) = .82;
uniform float snow_start_y = 420.;
uniform float snow_blend_height = 140.;
uniform float tide_band_height = 3.5;

float basalt_hash(vec2 p) {
	p = fract(p * vec2(127.1,311.7));
	p += dot(p,p+34.53);
	return fract(p.x*p.y);
}

float basalt_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f*f*(3.-2.*f);
	return mix(mix(basalt_hash(i),basalt_hash(i+vec2(1,0)),u.x),
		mix(basalt_hash(i+vec2(0,1)),basalt_hash(i+vec2(1)),u.x),u.y);
}

float basalt_ridges(vec2 p, float footprint) {
	vec2 q = p*rock_scale;
	float amp = .55;
	float h = 0.;
	float freq = footprint*rock_scale;
	for (int i=0;i<4;i++) {
		float n = 1.-abs(basalt_noise(q)*2.-1.);
		h += amp*mix(n*n,.42,smoothstep(.35,.86,freq));
		q = mat2(vec2(.8,-.6),vec2(.6,.8))*q*2.12+vec2(19.3,7.1);
		freq *= 2.12;
		amp *= .48;
	}
	float small = mix(basalt_noise(p*detail_scale),.5,smoothstep(.24,.67,footprint*detail_scale));
	return h*.78+small*.22;
}

float vtx_strata(vec3 p,vec3 n,float footprint) {
	vec3 w = pow(abs(n),vec3(4.));
	w /= max(dot(w,vec3(1.)),.00001);
	return dot(w,vec3(basalt_ridges(p.zy,footprint),basalt_ridges(p.xz,footprint),basalt_ridges(p.xy,footprint)));
}

// Return diffuse RGB and perceptual roughness. Snow follows the face,
// the tide follows the measured water plane. Land uses the measured
// snowline elsewhere when it also carries vegetation and wind shelter.
vec4 vtx_basalt_finish(vec3 p,vec3 n,float h,float sea,out float snow,out float tide) {
	float cliff = smoothstep(.18,.52,1.-n.y);
	float bands = .5+.5*sin(p.y*.45+h*4.5);
	float mineral = clamp(h*.75+bands*.25,0.,1.);
	vec3 basalt = mix(vec3(.04,.045,.049),vec3(.083,.094,.10),mineral);
	vec3 base = mix(vec3(.052,.056,.064),basalt,cliff);
	float rough = mix(scree_roughness,clamp(cliff_wet_roughness+.12*(h-.21),.25,.40),cliff);
	snow = smoothstep(snow_start_y,snow_start_y+max(1.,snow_blend_height),p.y+h*28.)*smoothstep(.48,.76,n.y);
	base = mix(base,vec3(.58,.64,.74),snow);
	rough = mix(rough,.62,snow);
	tide = 1.-smoothstep(sea,sea+max(.05,tide_band_height),p.y);
	return vec4(base*mix(1.,.42,tide),mix(rough,.10,tide));
}
#endif
