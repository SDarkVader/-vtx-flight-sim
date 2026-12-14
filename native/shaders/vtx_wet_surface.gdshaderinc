#ifndef VTX_WET_SURFACE_INCLUDED
#define VTX_WET_SURFACE_INCLUDED
// One world-locked water field. The fabricated deck and survey renderers
// each supply their own lane geometry and retain their existing paint.
uniform float wetness_amount : hint_range(0.0, 1.0) = 0.65;
uniform float puddle_threshold : hint_range(0.0, 1.0) = 0.48;
uniform float puddle_sharpness : hint_range(0.01, 0.30) = 0.07;
uniform float puddle_scale = 0.14;
uniform float wet_roughness : hint_range(0.02, 0.25) = 0.07;
uniform float dry_roughness : hint_range(0.45, 0.95) = 0.80;
uniform float wet_darken : hint_range(0.25, 1.0) = 0.45;
uniform float aggregate_scale = 14.0;
uniform float aggregate_bump : hint_range(0.0, 2.5) = 0.90;
uniform float wheel_track_strength : hint_range(0.0, 1.0) = 0.35;
uniform float wheel_track_axis_x : hint_range(0.0, 1.0) = 0.0;
uniform float rain_ripple_strength : hint_range(0.0, 1.0) = 0.0;

float vtx_wet_hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vtx_wet_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f*f*(3.0-2.0*f);
	return mix(mix(vtx_wet_hash(i),vtx_wet_hash(i+vec2(1.,0.)),u.x),
		mix(vtx_wet_hash(i+vec2(0.,1.)),vtx_wet_hash(i+vec2(1.)),u.x),u.y);
}

float vtx_wet_fbm4(vec2 p, float pixel) {
	float value = 0.;
	float amp = .5;
	mat2 rot = mat2(vec2(.80,-.60),vec2(.60,.80));
	for (int i=0;i<4;i++) {
		value += amp*mix(vtx_wet_noise(p),.5,smoothstep(.36,1.15,pixel));
		p = rot*p*2.03+vec2(17.1,31.7);
		pixel *= 2.03;
		amp *= .5;
	}
	return value;
}

// x = pooled film, y = absorbed water. The edge filter widens only as
// the projected pixel grows. Keeping coordinates unwrapped prevents seams.
vec2 vtx_wet_masks(vec2 metres, float up, float track, float local_bias) {
	vec2 p = metres*puddle_scale;
	float footprint = max(length(dFdx(p)),length(dFdy(p)));
	float macro_wet = vtx_wet_fbm4(p,footprint);
	float fine_wet = mix(vtx_wet_noise(p*4.5),.5,smoothstep(.08,.25,footprint));
	float signal_wet = macro_wet*.82 + fine_wet*.18 + track*wheel_track_strength*.22
		+ (wetness_amount-.5)*.65 + local_bias;
	float edge = max(puddle_sharpness, min(.19, fwidth(signal_wet)*.48));
	float puddle = smoothstep(puddle_threshold-edge,puddle_threshold+edge,signal_wet)
		* smoothstep(.65,.92,up);
	float damp = smoothstep(puddle_threshold-.22,puddle_threshold+.04,signal_wet);
	return vec2(puddle,damp);
}

float vtx_wet_porosity(vec2 water, vec3 base) {
	float luma = dot(base,vec3(.2126,.7152,.0722));
	float paint_resist = smoothstep(.32,.75,luma)*.55;
	float absorbed = clamp(water.y*.55+water.x*.45,0.,1.)*(1.-paint_resist);
	return mix(1.,wet_darken,absorbed);
}

float vtx_wet_height(vec2 p) {
	float coarse = vtx_wet_noise(p*aggregate_scale);
	float fine = vtx_wet_noise(p*aggregate_scale*2.7+vec2(11.3,5.7));
	return coarse*.65 + fine*.35;
}

float vtx_ripple_height(vec2 p, float clock_s) {
	vec2 cell = floor(p*3.5);
	vec2 local = fract(p*3.5)-.5;
	float phase = fract(clock_s*.85+vtx_wet_hash(cell));
	float d = length(local);
	return sin((d-phase*.5)*42.)*exp(-d*7.5)*(1.-phase)*(1.-smoothstep(.41,.45,d));
}

// Finite differences in metres. Avoid undersampled grains and glancing
// shimmer when the footprint no longer resolves the smaller noise scale.
vec3 vtx_wet_gradient(vec2 p, float film, float clock_s) {
	float width = max(length(dFdx(p)),length(dFdy(p)));
	float resolved = 1.-smoothstep(.095,.74,width*aggregate_scale);
	if (resolved<=0.) {return vec3(0.,0.,.5);}
	vec2 eps = vec2(.015,0.);
	float h = vtx_wet_height(p);
	vec2 dh = vec2(vtx_wet_height(p+eps.xy),vtx_wet_height(p+eps.yx))-h;
	vec2 slope = dh*(aggregate_bump*(1.-film*.93)*.035/eps.x);
	if (rain_ripple_strength>.001 && film>.05) {
		float c = vtx_ripple_height(p,clock_s);
		vec2 dr = vec2(vtx_ripple_height(p+eps.xy,clock_s),vtx_ripple_height(p+eps.yx,clock_s))-c;
		slope += dr*(rain_ripple_strength*film*.018/eps.x);
	}
	return vec3(slope*resolved,mix(.5,h,resolved));
}
#endif
