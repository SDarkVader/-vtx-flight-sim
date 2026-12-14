shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D paving : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float night_amount = 0.65;

varying vec3 site;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX,1.0)).xyz;
}

float stripe(float r, float width, float pixel) {
	float aa = max(0.001,pixel);
	return (1.0-smoothstep(width-aa*0.5,width+aa*0.5,abs(r)))*min(1.0,2.0*width/aa);
}

void fragment() {
	// Metres across the entrance and away from the display glass. The UV
	// frame is preserved through clipping at every triangle of the survey.
	float u = UV.x;
	float v = UV.y;
	vec2 pixel = fwidth(UV);
	float footprint = max(pixel.x,pixel.y);
	float resolved = 1.0-smoothstep(0.025,0.23,footprint);
	float dusk = smoothstep(0.08,0.86,night_amount);
	float span = COLOR.r*32.0;
	float door = COLOR.g*2.0;
	vec3 lens = COLOR.b > 0.6 ? vec3(0.42,0.72,1.0) : vec3(1.0,0.45,0.146);
	vec3 finish;
	float coverage;
	if (span < 0.1 && COLOR.g > 0.05) {
		// Retained light stations. UV zero is on the survey pole axis.
		// Flushed split plates, four sockets and two slotted drain covers.
		float r = length(UV);
		float socket = length(abs(UV)-vec2(0.157));
		float lip = stripe(r-0.281,0.019,footprint);
		float plate = 1.0-smoothstep(0.263,0.285,r);
		float collar = stripe(r-0.146,0.024,footprint);
		float joint = stripe(u,0.009,pixel.x);
		float stud = 1.0-smoothstep(0.017,0.029,socket);
		vec3 steel = mix(vec3(0.068,0.081,0.097),vec3(0.253,0.286,0.296),collar+stud);
		steel *= 1.0-joint*0.65;
		float lane = COLOR.g*1.28;
		float side = v-lane+0.176;
		float center = abs(u)-0.941;
		float long_edge = abs(center)-0.536;
		float short_edge = abs(side)-0.128;
		float rim = max(long_edge,short_edge);
		float iron = 1.0-smoothstep(-0.002,0.012,rim);
		float slots = stripe(mod(u+0.039,0.078)-0.039,0.020,pixel.x);
		float grate = slots*(1.0-smoothstep(-0.044,-0.029,rim));
		vec3 gutter = vec3(0.119,0.147,0.149)*(1.0-0.93*grate);
		gutter += vec3(0.102,0.094,0.077)*stripe(rim+0.015,0.007,footprint);
		vec3 mineral = texture(paving,site.xz/3.22).rgb;
		float saw = stripe(mod(u+0.195,0.39)-0.195,0.011,pixel.x);
		vec3 kerb = (vec3(0.078,0.087,0.089)+0.32*mineral)*(1.0-0.35*saw);
		float apron = 1.0-smoothstep(0.186,0.220,abs(side));
		apron *= 1.0-smoothstep(1.5,1.62,abs(u));
		float shade = 1.0-smoothstep(0.15,0.668,r);
		finish = mix(mix(kerb,gutter,iron),steel,plate);
		finish = mix(finish,vec3(0.33,0.185,0.079),lip);
		finish *= mix(1.0,0.27,dusk)*(1.0-0.61*shade);
		finish += lens*dusk*(0.058*iron+0.125*lip);
		coverage = max(apron,max(lip,plate+0.29*shade*(1.0-plate)));
	} else if (span < 0.1) {
		// Split cast-iron grates centred on surveyed tree trunks.
		float r = length(UV);
		float slots = stripe(mod(r+0.029,0.058)-0.029,0.013,footprint);
		float spokes = max(stripe(min(abs(u),abs(v)),0.014,footprint),
			stripe(abs(u)-abs(v),0.020,footprint));
		float perforation = slots*(1.0-spokes)*smoothstep(0.22,0.30,r)*(1.0-smoothstep(0.59,0.63,r));
		float rim = stripe(r-0.662,0.021,footprint);
		finish = mix(vec3(0.058,0.070,0.078)*(1.0-0.91*perforation),
			vec3(0.21,0.139,0.076),rim)*mix(1.0,0.29,dusk);
		coverage = 0.98*(1.0-smoothstep(0.681,0.763,r));
	} else {
		float side = abs(u)-door;
		float threshold = 1.0-smoothstep(0.12,0.21,side);
		vec3 stone = texture(paving,site.xz/vec2(5.4,5.28)).rgb;
		float mineral = clamp(dot(stone,vec3(1.8,4.9,0.94)),0.0,1.0);
		float shade = 1.0-smoothstep(0.10,1.72,v);
		float end = 1.0-smoothstep(span-0.73,span,abs(u));
		float walk = 1.0-smoothstep(0.86,1.1,v);
		// Dark sawn stone at the sill. Brass edging and transverse slots
		// remain flush, with filtered grooves at shallow viewing angles.
		float seam = stripe(mod(u+0.45,0.90)-0.45,0.011,pixel.x);
		float drain = stripe(v-0.265,0.079,pixel.y);
		float grille = stripe(mod(u+0.032,0.064)-0.032,0.013,pixel.x);
		float trim = max(stripe(v-0.373,0.014,pixel.y),stripe(v-0.151,0.010,pixel.y));
		vec3 flags = mix(stone,vec3(0.086,0.102,0.115),0.31)*(0.80+0.48*mineral);
		flags *= 1.0-0.48*seam;
		flags = mix(flags,vec3(0.095,0.106,0.114)*(1.0-0.91*grille),drain);
		flags = mix(flags,vec3(0.41,0.252,0.102),trim*resolved);
		float ribs = stripe(mod(v+0.031,0.062)-0.031,0.012,pixel.y);
		float tread = threshold*(1.0-smoothstep(0.84,0.89,v))*smoothstep(0.38,0.42,v);
		flags = mix(flags,vec3(0.048,0.058,0.061)*(1.0-0.58*ribs),tread);
		// Directional spill from the recessed jambs and the larger windows.
		float bay = 0.51 + 0.49*pow(0.5+0.5*cos(u*1.72+COLOR.a*4.0),2.0);
		float windows = bay*(1.0-smoothstep(0.10,4.36,v));
		float entry = 1.0-smoothstep(0.0,1.42+v*0.37,side);
		float streak = exp(-abs(side+0.032)*(4.1/(1.0+v*0.77))-v*0.88);
		float wash = entry*(1.0-smoothstep(0.06,3.81,v));
		vec3 bounce = vec3(1.0,0.52,0.229)*windows*0.126+ lens*(0.62*streak+0.19*wash);
		float source = stripe(abs(side-0.134),0.025,pixel.x)*stripe(v-0.664,0.183,pixel.y);
		float occlusion = 1.0-0.65*exp(-max(v,0.0)*3.8);
		finish = flags*mix(1.0,0.37,dusk)*occlusion;
		finish += bounce*mix(0.20,1.0,dusk)*(0.76+0.41*mineral) + lens*source*mix(0.18,1.32,dusk);
		coverage = end*max(0.98*walk,max(0.50*shade,(0.44+0.35*entry)*windows*mix(0.46,1.0,dusk)));
	}
	ALBEDO = finish;
	ALPHA = coverage * (1.0-smoothstep(0.37,1.2,footprint));
}
