shader_type spatial;
uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform float night_amount = .65;
varying vec3 xyz;

void vertex(){
	xyz = (MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
}

float line_at(float x, float c, float w) {
	float px = max(.0001,.62*fwidth(x));
	return (1.-smoothstep(w-px,w+px,abs(x-c))) * min(1., 1.7*w/px);
}

float pulse(float x, float period, float width) {
	return line_at(mod(x,period), period*.5,width);
}

void fragment(){
	int part = int(round(UV2.x));
	float h = UV.x;
	float s = UV.y;
	vec3 ice = vec3(.24,.82,1.);
	vec3 warm = vec3(1.,.47,.101);
	vec3 white = vec3(.78,.91,1.);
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
		float slope = pow(1.-clamp(view.y,0.,1.),3.);
		float tyre = line_at(edge,1.92,.39)+line_at(edge,3.44,.41);
		lane *= 1.-.27*seam-.29*tyre;
		panel = mix(lane,white,clamp(sides+split,0.,1.));
		panel = mix(panel,warm,chevron);
		light = ice*pin*2.6 + warm*(studs*3.+.25*chevron) + white*(.18*sides+.107*split);
		if (part == 15) {
			// Shoulder luminaires mirrored below the observer in the wet tread.
			float scatter = grit*.32 + texture(asphalt_roughness,vec2(h*1.4,s*.06)).g*.3;
			float x = h-view.x*6.83/max(.045,view.y);
			float band = exp(-.43*abs(abs(x+scatter)-7.8));
			light += (.41+scatter)*ice*band*(.21+slope)+.019*white+.06*ice*margin;
			light += .068*ice*line_at(edge,1.55,1.4)+lane*.48;
		} else {
			vec2 refl = vec2(atan(view.x+.00001,view.z)/6.283185, .46+.25*view.y+grit*.053);
			light += mix(texture(sky_day,refl).rgb,texture(sky_night,refl).rgb,night_amount)*(.022+.159*slope);
		}
		rough = .19+.24*grit-.055*tyre;
		metal = .13;
	} else if (part==3 || part==4) {
		float joint = pulse(s,5.,.035);
		float seam = pulse(h,.95,.017);
		float slots = pulse(s,.23,.044)*line_at(h,1.14,.18);
		float edging = line_at(h,1.48,.044)+line_at(h,4.63,.057);
		float weather = texture(asphalt_roughness,UV*.14).r;
		panel *= (1.+weather*.61-joint*.68-seam*.42-slots*.55+edging*.67);
		float lamp = line_at(h,6.54,.121)+.73*line_at(h,6.94,.056);
		light = panel*(.36+.53*smoothstep(1.,6.6,h)) + mix(white,ice,.58)*lamp*3.8;
		light += ice*(.22*exp(-abs(h-6.57)*1.64)+.05*edging)+warm*line_at(h,.74,.059)*pulse(s,10.,.98)*2.41;
		light += white*line_at(h,3.28,.113)*pulse(s,26.,2.6)*1.13;
	} else if (part==5 || part==13 || part==16) {
		float joint = pulse(s,4.,.081);
		float beam = pulse(h,2.4,.138);
		panel *= .68+.34*beam-.37*joint;
		light = panel*.49 + white*line_at(abs(h),4.4,.081)*pulse(s,20.,4.2);
		if(part==16){
			float lip = max(max(abs(h)-9.,s-8.),(abs(h)+s-14.5)*.7071);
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
	ALBEDO = panel;
	METALLIC = metal;
	ROUGHNESS = rough;
	EMISSION = light;
}
