shader_type spatial;
uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D avenue_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D avenue_night : source_color, filter_linear_mipmap, repeat_enable;
uniform float night_amount = 0.65;

float strip(float x, float c, float w) {
	float pixel = max(.0001,.62*fwidth(x));
	return (1.-smoothstep(w-pixel,w+pixel,abs(x-c))) * min(1., 1.7*w/pixel);
}

void fragment() {
	int part = int(round(UV2.x));
	float u = UV.x;
	float s = UV.y;
	vec3 cool = vec3(.25,.77,1.);
	vec3 gold = vec3(1.,.48,.142);
	vec3 steel = vec3(.104,.138,.18);
	vec3 lamp = vec3(0.);
	vec3 plate = steel;
	float shine = .64;
	float rough = .33;
	if (part == 0) {
		vec2 st = UV*.19;
		float grit = texture(asphalt_roughness,st).r;
		vec3 lane = texture(asphalt,st).rgb * vec3(.39,.45,.5);
		float edge = UV2.y-abs(u);
		float tyre = strip(edge,1.96,.41)+strip(edge,3.67,.41);
		vec3 v = normalize(CAMERA_POSITION_WORLD-(INV_VIEW_MATRIX*vec4(VERTEX,1.)).xyz);
		vec2 refl = vec2(atan(v.x+.00001,v.z)/6.283185, .47 + .23*v.y + grit*.063);
		vec3 sky = mix(texture(avenue_day,refl).rgb,texture(avenue_night,refl).rgb,night_amount);
		float distance_fade = 1.-smoothstep(.55,3.1,fwidth(s));
		float dash = strip(fract(s/11.),.5,.152)*distance_fade;
		float white = strip(edge,.92,.096)+strip(abs(u)/UV2.y,.465,.012)*dash;
		float centre = strip(abs(u),.154,.073);
		float studs = strip(edge,.664,.057)*strip(fract(s/5.),.5,.069)*distance_fade;
		plate = mix(lane,vec3(.79,.79,.74),clamp(white,0.,1.));
		plate = mix(plate,gold,centre);
		lamp = sky*(.09+.34*pow(1.-clamp(v.y,0.,1.),3.)) + cool*studs*2.5 + gold*centre*.17;
		lamp += white*vec3(.108,.126,.136) + lane*.21;
		rough = .19+.23*grit-.049*tyre;
		shine = .12;
	} else if (part==1) {
		// Span below the expressway. Continuous steel stringers and
		// transverse ties surround warm, recessed work lighting.
		float edge = UV2.y-abs(u);
		float vent = strip(fract(s*.46),.5,.185);
		float cross_member = strip(fract(s/5.),.5,.056);
		float beam = strip(edge,1.22,.54)+strip(abs(u),2.85,.35);
		plate *= .18+.55*beam+.29*vent+cross_member;
		lamp = gold * strip(edge,1.23,.112) + cool * strip(abs(u),2.86,.087) * strip(fract(s/10.),.5,.34);
	} else if (part==2 || part==3) {
		float joint = strip(fract(s/5.),.5,.016);
		float slot = strip(u,.448,.21);
		float blade = strip(fract(s*.84+u*.51),.5,.095);
		plate *= .67+.75*strip(u,.92,.04)+.42*joint-.55*slot+.54*slot*blade;
		if (part==2) {
			lamp = gold*(strip(u,.155,.047)+.46*strip(u,.257,.032));
			lamp += cool*strip(u,.835,.063);
		} else {
			lamp = cool*strip(u,.78,.058)+gold*strip(u,.2,.053)*strip(fract(s/5.),.5,.063);
		}
		lamp *= 1.-joint;
	} else if (part==4 || part==5) {
		float edge = min(u,1.-u);
		float shoulder = .09+.22*pow(smoothstep(.53,1.,s),2.);
		float flange = strip(edge,shoulder,.072);
		plate *= .36+.81*flange+.43*strip(s,.9,.04);
		lamp = part==4 ? gold*strip(edge,shoulder,.019)+cool*strip(s,.87,.015) : gold*strip(s,.86,.018);
	}
	ALBEDO = plate;
	METALLIC = shine;
	ROUGHNESS = rough;
	EMISSION = part==0 ? lamp : (.28*plate+mix(1.1,4.5,night_amount)*lamp);
}
