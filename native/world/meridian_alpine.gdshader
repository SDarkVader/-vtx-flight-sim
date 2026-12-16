shader_type spatial;
uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D gneiss : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float night_amount = .65;
varying vec3 xyz;
varying vec3 rock_normal;

void vertex(){
	xyz = (MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	rock_normal = MODEL_NORMAL_MATRIX*NORMAL;
}

float line_at(float x, float c, float w) {
	float px = max(.0001,.62*fwidth(x));
	return (1.-smoothstep(w-px,w+px,abs(x-c))) * min(1., 1.7*w/px);
}

float pulse(float x, float period, float width) {
	// Measure the unwrapped station. Distant dashes resolve to their
	// coverage rather than sparkling or disappearing at each wrap.
	float px = max(.0001,.62*fwidth(x));
	float distance_m = abs(mod(x,period) - period*.5);
	float mark = (1.-smoothstep(width-px,width+px,distance_m))*min(1.,width/px);
	return mix(mark,2.*width/period,smoothstep(.18,.51,px/period));
}

// Twelve metre light bays in the same station frame as the tunnel skin.
// The narrow guide stays lit between the main lamps. No time-driven flash.
float bay(float station) {
	return .21 + .79*pulse(station,12.,4.14);
}

vec3 fixture(float station, vec3 guide, vec3 service) {
	return mix(mix(vec3(.78,.91,1.),guide,.41),service,.68*pulse(station,60.,4.12));
}

void fragment(){
	int part = int(round(UV2.x));
	bool quarry = part>=64;
	bool shallow = (part/32)%2==1;
	part %= 32;
	float h = UV.x;
	float s = UV.y;
	vec3 ice = vec3(.24,.82,1.);
	vec3 warm = vec3(1.,.47,.101);
	vec3 white = vec3(.78,.91,1.);
	if (shallow) {
		ice = vec3(.98,.61,.25);
		warm = vec3(.21,.84,.98);
	}
	vec3 panel = vec3(.077,.109,.151);
	float metal = .71;
	float rough = .31;
	vec3 light = vec3(0.);
	if (part==0 || part==15) {
		float edge = UV2.y-abs(h);
		float grit = texture(asphalt_roughness,UV*.21).r;
		vec3 lane = texture(asphalt,UV*.21).rgb*vec3(.48,.56,.62);
		float seam = pulse(s,14.,.024);
		float sides = line_at(edge,.51,.095);
		float taper = smoothstep(4.9,7.8,UV2.y);
		float split = line_at(h,0.,.098)*pulse(s,12.,1.96)*taper;
		float pin = line_at(edge,.26,.075)*pulse(s,6.,.29);
		float studs = line_at(abs(h),.28,.055)*pulse(s,12.,.185)*taper;
		float margin = 1.-smoothstep(.1,.35,edge);
		float chevron = pulse(s-edge*1.8,4.,.51)*margin;
		vec3 view = normalize(CAMERA_POSITION_WORLD-xyz);
		vec3 grade = normalize(rock_normal);
		float slope = pow(1.-clamp(dot(view,grade),0.,1.),3.);
		float tyre = line_at(edge,1.92,.39)+line_at(edge,3.44,.41);
		// Imported R07 scan P5/P95 is .898 to .961. Roll off just below P95.
		// Break up broad repairs and the longitudinal polish independently.
		float fine = smoothstep(.898,.957,grit);
		float wear = smoothstep(.898,.957,texture(asphalt_roughness,UV*vec2(.84,.049)).r);
		float patchiness = smoothstep(.898,.957,texture(asphalt_roughness,UV*vec2(.097,.062)).r);
		float detail = 1.-smoothstep(.08,.55,max(length(dFdx(UV)),length(dFdy(UV))));
		float film = clamp(.15+.37*tyre+.42*patchiness+.27*(wear-.5),.04,.96);
		lane *= (1.-.28*seam-.22*tyre) * (1.+.29*(patchiness-.5)+detail*(.36*(fine-.5)+.26*(wear-.5)));
		panel = mix(lane,white,clamp(sides+split,0.,1.));
		panel = mix(panel,warm,chevron);
		light = ice*pin*2.6 + warm*(studs*3.+.25*chevron) + white*(.18*sides+.107*split);
		if (part == 15) {
			// Intersect the reflected ray with the lamp height above grade.
			// The shallow bore's lamps are below its 4.85 m spring line.
			vec3 dx = dFdx(xyz), dy = dFdy(xyz);
			vec2 du = dFdx(UV), dv = dFdy(UV);
			float hand = sign(du.x*dv.y-du.y*dv.x);
			vec3 across = dx*dv.y-dy*du.y;
			vec3 along = dy*du.x-dx*dv.x;
			across *= hand*inversesqrt(max(1e-15,dot(across,across)));
			along *= hand*inversesqrt(max(1e-15,dot(along,along)));
			vec3 ray = reflect(-view,grade);
			float height = shallow ? 4.22 : 5.61;
			float rail = shallow ? 9. : sqrt(81.-(5.61-2.25)*(5.61-2.25));
			vec2 hit = UV + vec2(dot(ray,across),dot(ray,along))*height/max(.06,dot(ray,grade));
			float ripple = (wear-.5)*.93 + detail*(fine-.5)*.42;
			float offset = abs(abs(hit.x+ripple)-rail);
			float band = exp(-offset*mix(.51,1.23,film));
			float shine = band*(.18+.83*film)*(.12+.81*slope)*(.75+.41*fine);
			light += fixture(hit.y,ice,warm)*bay(hit.y)*shine;
			float wash = (.16+.84*bay(s))*exp(-abs(edge)*.30);
			light += fixture(s,ice,warm)*wash*.13+.006*white+.03*ice*margin+lane*.18;
			panel *= .48;
		} else {
			vec2 refl = vec2(atan(view.x+.00001,view.z)/6.283185, .46+.25*view.y+grit*.053);
			light += mix(texture(sky_day,refl).rgb,texture(sky_night,refl).rgb,night_amount)*(.022+.159*slope)*(.58+.79*film);
		}
		rough = clamp(.48+.12*(fine-.5)-.33*film,.10,.64);
		metal = .13;
	} else if (part==3 || part==4) {
		float joint = pulse(s,5.,.035);
		float seam = pulse(h,.95,.017);
		float slots = pulse(s,.23,.044)*line_at(h,1.14,.18);
		float edging = line_at(h,1.48,.044)+line_at(h,4.63,.057);
		float weather = texture(asphalt_roughness,UV*.14).r;
		panel *= (1.+weather*.61-joint*.68-seam*.42-slots*.55+edging*.67);
		panel *= .26+.21*pulse(s,10.,.47);
		float height = shallow ? 4.22 : 5.61;
		float lamp = line_at(h,height,shallow ? .109 : .091);
		float guide = line_at(h,height+.33,.046);
		vec3 tint = fixture(s,ice,warm)*bay(s);
		light = panel*.22 + tint*(lamp*2.04+.126*exp(-abs(h-height)*1.43));
		light += ice*(.65*guide+.021*edging)+warm*line_at(h,.74,.054)*pulse(s,10.,.98)*1.82;
		light += white*line_at(h,2.90,.084)*pulse(s,26.,2.6)*.81;
		light += warm*line_at(h,9.68,.071)*pulse(s,19.,1.58)*.86;
	} else if (part==17) {
		float edge = line_at(h,.45,.23)+line_at(s,.5,.18);
		panel *= .71+.54*edge;
		light = panel*.38+ice*line_at(h,.38,.081)*.82;
		light += warm*line_at(s,.41,.054)*(.24+.51*line_at(UV2.y,8.2,1.63));
	} else if (part==5 || part==13 || part==16) {
		float joint = pulse(s,4.,.081);
		float beam = pulse(h,2.4,.138);
		panel *= .68+.34*beam-.37*joint;
		light = panel*.49 + white*line_at(abs(h),4.4,.081)*pulse(s,20.,4.2);
		if(part==16){
			float lip = shallow ? length(vec2(h,max(0.,s-4.85)*9./4.6))-9. : length(vec2(h,max(0.,s-2.25)))-9.;
			float band = line_at(lip,.49,.128)+.53*line_at(lip,.91,.057);
			panel *= .47 + .47*line_at(lip,.49,.36)+.39*pulse(lip,.34,.031);
			light = ice*band*2.96+warm*line_at(lip,1.29,.077)*pulse(abs(h)+s*1.61,1.,.34);
		}
		if(part==13){
			light += white*.22*line_at(h,.087,.073);
		}
	} else if (part==2) {
		light = warm*line_at(h,-.56,.06)+ice*line_at(h,-.147,.044);
	} else if(part==1){
		panel *= .43+.57*pulse(s,4.,.177);
		light = ice*line_at(abs(h),6.77,.075);
	} else if (part==14 || part==12) {
		vec2 uv = vec2(xyz.x+xyz.z,xyz.y);
		float joint = pulse(uv.x,6.,.047)+pulse(uv.y,2.4,.021);
		panel *= 1.3+texture(asphalt_roughness,uv*.15).r-.51*joint;
		light = panel*.29+warm*pulse(uv.y,12.,.071)*pulse(uv.x,6.,.84);
		metal = .24;
		rough = .65;
	} else {
		float profile = (part==9 || part==11) ? s : h;
		float flange = line_at(profile,.107,.054)+line_at(profile,.887,.053);
		float inset = line_at(profile,.5,.23);
		panel *= 1.08+.84*flange-.56*inset;
		light = panel*.28;
		if(part==7) {
			light += ice*line_at(h,.263,.055)*2.1 + warm*line_at(h,.79,.042);
		} else if(part==8){
			light += ice*line_at(h,.886,.028)*1.87 + warm*line_at(h,.751,.047)*pulse(s,1.,.07);
		} else if (part!=10){
			light += mix(ice,white,.46)*line_at(profile,.5,.068)*1.9 + warm*line_at(profile,.8,.036);
		}
	}
	if (quarry && (part==4 || part==5 || part==3 || part==16)) {
		vec3 weights = pow(abs(rock_normal),vec3(4.));
		weights /= max(dot(weights,vec3(1.)),.0001);
		vec3 site = xyz*.115;
		site.y += .14*site.x+.23*site.z+.079*sin(2.34*site.x+site.z);
		vec3 slab = texture(gneiss,site.zy).rgb*weights.x + texture(gneiss,site.xz).rgb*weights.y + texture(gneiss,site.xy).rgb*weights.z;
		float grit = texture(gneiss,vec2(site.x-site.z,site.y)*4.23).r;
		float fold = fract(site.y*3.72+.43*slab.g+.17*grit);
		float vein = smoothstep(.01,.18,fold)*smoothstep(.0,.08,1.-fold);
		float distance_from_rail = abs(h-(shallow ? 4.27 : 5.65));
		float mask = part==16 ? smoothstep(1.5,2.4,length(vec2(h,max(0.,s-(shallow?4.85:2.25))*(shallow?9./4.6:1.)))-9.) : (part==5 ? 1. : smoothstep(1.32,1.55,h)*smoothstep(.23,.48,distance_from_rail));
		vec3 rock = mix(vec3(.074,.099,.131),vec3(.34,.295,.233),smoothstep(.10,.33,slab.r))*(.3+slab*2.2+grit*.85)*(.41+.59*vein);
		panel = mix(panel,rock,mask);
		metal *= 1.-mask;
		rough = mix(rough,.93,mask);
		float spill = exp(-distance_from_rail*.61)*(.28+.59*bay(s))+.71*pulse(s,19.,1.64);
		light = mix(light,rock*(.22+(part==16 ? vec3(.02) : ice*spill)),mask);
		NORMAL = normalize(NORMAL+mask*.24*vec3(slab.r-grit,grit-.2,.0));
	}
	ALBEDO = panel;
	METALLIC = metal;
	ROUGHNESS = rough;
	EMISSION = light;
}
