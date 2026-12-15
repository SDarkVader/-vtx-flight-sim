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
	// Brushed steel lips around twin dark nacelle sections, a recessed
	// louvre and the narrow amber light signature of the Phantom.
	vec3 gold = vec3(1.,0.445,0.09);
	vec3 porcelain = vec3(0.67,0.83,1.);
	vec3 accent = gate == 2 ? porcelain : gold;
	vec3 ink = vec3(0.026,0.037,0.059);
	vec3 alloy = vec3(0.29,0.34,0.39);
	float lip = band(edge,0.045,0.028)+band(edge,0.32,0.014);
	float spine = band(UV.x,0.493,0.11);
	float vent = band(fract(v*1.65),0.5,0.24) * spine;
	vent *= 1.0 - smoothstep(0.12,0.51,fwidth(v));
	float separator = smoothstep(0.018,0.079,joint);
	float joint_plate = band(joint,0.18,0.076) * (1.-spine);
	float rib = band(fract(v*0.215),0.5,0.052);
	vec3 plate = mix(ink,alloy,0.05+0.84*lip+0.31*joint_plate);
	plate = mix(plate,ink*(0.15+2.1*vent+3.7*rib),spine);
	float first = band(UV.x,0.104,0.021);
	float second = band(UV.x,0.905,0.014);
	vec3 light = accent*first + gold*second;
	if (face == 3) {
		float dist = abs(UV.y-0.5);
		float lamp = band(dist,0.36,0.061) + band(dist,0.27,0.014);
		float join = band(dist,0.23,0.011) + band(dist,0.44,0.008);
		plate = mix(plate,alloy*0.7,join);
		light += porcelain*lamp*band(UV.x,0.49,0.047);
		light *= 1.-join;
	} else if (face == 1) {
		float foot = 1.-smoothstep(3.,3.15,v);
		float cuff = band(v,3.3,0.24)+band(v,4.14,0.08)+band(joint,1.45,0.12);
		plate = mix(plate,alloy,foot*0.5+cuff*0.52);
		light = light*(1.-foot)*(1.-cuff)+gold*band(v,3.7,0.063);
	} else if (face == 4) {
		float run = band(fract(v*0.32),0.5,0.29);
		light = accent*band(edge,0.07,0.014)+vec3(1.,0.76,0.41)*band(edge,0.3,0.033)*run;
	} else if (face == 5) {
		light = vec3(0.);
	} else if (face == 7) {
		// The fixed feet of Northlight carry the light back into the tower.
		float rib_u = abs(UV.x-.5);
		plate = mix(ink,alloy,0.07+0.72*band(rib_u,.148,.064));
		light = gold * band(rib_u,.113,.024) + porcelain * band(UV.x,.5,.014);
	}
	ALBEDO = mix(ink,plate,separator);
	METALLIC = 0.68;
	ROUGHNESS = 0.28+vent*0.26;
	vec3 view = normalize((INV_VIEW_MATRIX*vec4(VIEW,0.)).xyz);
	vec3 n = normalize((INV_VIEW_MATRIX*vec4(NORMAL,0.)).xyz);
	float gleam = 0.5 + 0.5*reflect(-view,n).y;
	vec3 steel = mix(vec3(0.052,0.042,0.035),vec3(0.4,0.56,0.68),smoothstep(.12,.76,gleam));
	EMISSION = plate*steel + light * mix(.48,1.,separator) * mix(1.35,7.4,night_amount) * (detailed ? 1.0 : .35);
}
