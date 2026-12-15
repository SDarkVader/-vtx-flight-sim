shader_type spatial;
uniform float night_amount = 0.65;
uniform bool detailed = true;

// Enamelled outer rail, titanium seams and recessed twin light pipes. UV.x
// follows the radial thickness on all three arches, including the soffits.
float band(float u, float center, float half_width) {
	float aa = max(0.0002, fwidth(u) * 0.58);
	return 1.0 - smoothstep(half_width-aa, half_width+aa, abs(u-center));
}

void fragment() {
	int key = int(round(UV2.x));
	int gate = key / 10;
	int face = key % 10;
	float v = UV.y * UV2.y;
	float edge = min(UV.x, 1.0-UV.x);
	float joint = min(UV.y, 1.0-UV.y)*UV2.y;
	vec3 gold = vec3(1.0,0.43,0.058);
	vec3 cool = vec3(0.09,0.89,1.0);
	vec3 accent = gate == 2 ? vec3(0.63,0.48,1.) : (gate == 1 ? gold : cool);
	vec3 ink = vec3(0.016,0.033,0.055);
	vec3 alloy = vec3(0.14,0.189,0.24);
	float bevel = band(edge,0.072,0.042) + band(edge,0.297,0.026);
	float vent = band(fract(v*2.5),0.5,0.28)*band(edge,0.428,0.073);
	vent *= 1.0 - smoothstep(0.08,0.25,fwidth(v));
	float bar = band(edge,0.176,0.060);
	float thin = band(edge,0.263,0.015);
	float separator = smoothstep(0.035,0.11,joint);
	vec3 plate = mix(ink,alloy,0.11 + 0.64 * bevel + 0.25 * vent);
	vec3 light = accent*bar + vec3(0.69,0.89,1.0)*thin;
	if (face == 3) {
		float x = abs(UV.y - 0.5)*UV2.y;
		float boss = 1.0 - smoothstep(5.55,5.66,x+abs(UV.x-0.5)*2.8);
		float slash = band(x+abs(UV.x-0.5)*2.8,5.77,0.13);
		float inlay = smoothstep(0.10,0.12,UV.x)*(1.0-smoothstep(0.89,0.91,UV.x));
		float half_wing = max(0.,UV.x-0.42) * 3.42;
		float outer = 0.54 + (UV.x-0.10)*2.84;
		float aa = max(0.008, fwidth(x)*0.6);
		float crest = smoothstep(half_wing-aa,half_wing+aa,x+0.01) * (1.0-smoothstep(outer-aa,outer+aa,x));
		plate = mix(plate, ink*0.28,boss);
		light = light*(1.0-boss) + gold*(crest*inlay*boss+slash*0.6);
	} else if (face == 1) {
		float foot = 1.0 - smoothstep(3.0,3.15,v);
		float cuff = band(v,3.3,0.24)+band(v,4.14,0.08)+band(joint,1.45,0.12);
		plate = mix(plate,alloy,foot*0.5+cuff*0.52);
		light = light*(1.0-foot)*(1.0-cuff) + gold*band(v,3.7,0.098);
	} else if (face == 4) {
		float run = band(fract(v*0.32),0.5,0.29);
		light = accent*band(edge,0.07,0.025) + vec3(1.,0.76,0.41)*band(edge,0.3,0.052)*run;
	} else if (face == 5) {
		light = vec3(0.);
	}
	ALBEDO = mix(ink,plate,separator);
	METALLIC = 0.56;
	ROUGHNESS = 0.36 + vent*0.19;
	EMISSION = light * mix(0.42,1.0,separator) * mix(1.25,5.9,night_amount) * (detailed ? 1.0 : 0.35);
}
