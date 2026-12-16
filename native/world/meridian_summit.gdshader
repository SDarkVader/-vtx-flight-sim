shader_type spatial;

uniform sampler2D lounge : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D stone : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform float start;
uniform float night_amount = .65;
varying vec3 point;
varying vec3 face;

void vertex(){
	point = VERTEX;
	face = NORMAL;
}

float band(float x, float centre, float halfwidth) {
	float px = max(.0001, .58*fwidth(x));
	return (1.-smoothstep(halfwidth-px,halfwidth+px,abs(x-centre))) * min(1.,1.6*halfwidth/px);
}

float repeat_band(float x, float period, float width){
	float px = max(.0001, .58*fwidth(x));
	float q = abs(mod(x,period)-.5*period);
	float mask = (1.-smoothstep(width-px,width+px,q))*min(1.,1.6*width/px);
	return mix(mask, 2.*width/period, smoothstep(.15,.48,px/period));
}

void fragment(){
	int part = int(round(UV2.x));
	float x = point.x;
	float y = point.y;
	float s = point.z;
	float u = UV.x;
	float v = UV.y;
	float edge = min(v,1.-v);
	float night = night_amount;
	vec3 gold = vec3(1.,.424,.117);
	vec3 pearl = vec3(.795,.906,1.);
	vec3 ice = vec3(.24,.82,1.);
	vec3 ink = vec3(.022,.035,.049);
	vec3 alloy = vec3(.43,.49,.55);
	vec3 base = ink;
	vec3 lit = vec3(0.);
	float gloss = .25;
	float metal = .71;
	vec3 view = normalize(transpose(mat3(MODEL_MATRIX))*mat3(INV_VIEW_MATRIX)*VIEW);
	vec3 ray = reflect(-view,face);
	float rim = pow(1.-clamp(dot(view,face),.0,1.),3.);
	vec2 sky = vec2(atan(ray.x+.00001,ray.z)/6.283185,.46+.28*ray.y);
	vec3 reflection = mix(texture(sky_day,sky).rgb,texture(sky_night,sky).rgb,night);
	vec3 sheen = mix(vec3(.065,.058,.052),vec3(.49,.66,.85),smoothstep(-.3,.65,ray.y));
	if (part == 0 || part == 3) {
		// Split-face masonry and the bronze ribs under the observatory.
		float mortar = repeat_band(y, .76,.013)+repeat_band(u+floor(y/.76)*.59,1.82,.018);
		float mullion = repeat_band(u,.39,.069);
		vec3 grain = texture(stone,vec2(u,y)*.172).rgb;
		base = mix(ink,grain,.46)*(.74-.48*mortar);
		gloss = .84;
		metal = .12;
		float height = y + max(0.,s)*.14;
		float slot = band(height,1.,.09)*repeat_band(u,3.,.82);
		lit = gold*(slot*1.6+.08*exp(-abs(height-1.)*1.9)) + base*.28;
		if (part == 3) {
			base = mix(ink,vec3(.39,.19,.08),mullion);
			metal = .65;
			gloss = .36;
			lit = gold*(1.-mullion)*(.058+.47*pow(v,4.)) + sheen*base;
		}
	} else if (part == 1) {
		float trim = band(edge,.15,.038);
		float rail = band(v,.31,.065);
		float joint = repeat_band(u,3.2,.018);
		if (abs(face.y) > .92) {
			float seam = repeat_band(s,.48,.023);
			float join = repeat_band(x,1.92,.037)+repeat_band(s,3.84,.033);
			float r = length(vec2(x-21.,s+7.));
			float ring = band(r,8.2,.062)+band(r,8.52,.046);
			float ribs = repeat_band(r,1.65,.028);
			float hatch = repeat_band(x,.24,.068)*band(abs(s),10.,.94)*band(abs(x),20.,3.4);
			float lamp = repeat_band(x,6.,.063)*repeat_band(s,5.,1.53);
			base = mix(vec3(.13,.16,.19),ink,clamp(.73*seam+.46*join+.72*hatch+.46*ribs,0.,1.));
			lit = face.y > 0. ? base*sheen+ring*gold*.52 : vec3(.049,.04,.032)+gold*lamp*2.;
		} else {
			base = mix(alloy,ink,clamp(.81*band(v,.63,.24)+.37*trim+.74*joint,0.,1.));
			lit = base*sheen+gold*rail*1.87+pearl*band(v,.79,.029);
		}
	} else if (part == 2) {
		// Let the room move behind its metal mullions as the eye passes.
		// Continuous arc length from the nose, across the straight and
		// around the rear cap of each curved floor. The bridge is flat.
		if (abs(x) > 8. || y>14.) {
			float mid = y>14. ? 21. : sign(x)*20.;
			float rear = y>14. ? -7. : -17.;
			float front = y>14. ? -7. : (x>0. ? 9. : 16.);
			float z = clamp(s,rear,front);
			vec2 local = vec2(x-mid,s-z);
			float r = y>24. ? 5. : 11.4;
			u = atan(local.x,local.y)*r+(front-z)*sign(local.x);
		}
		float bay = repeat_band(u,2.14,.048);
		float lip = band(edge,.087,.024);
		float frame = max(bay,max(lip,band(edge,0.,.063)));
		vec3 tangent = cross(vec3(0.,1.,0.),face);
		vec2 offset = vec2(dot(tangent,view),-view.y);
		vec2 room = vec2(u*.061+.41*step(6.5,y)+.13*step(14.,y),.938-.84*v) - offset*vec2(.112,.16);
		vec3 interior = texture(lounge,room).rgb;
		float blinds = repeat_band(u+.53*v,.26,.051)*repeat_band(u,9.33,1.09);
		float clear = (1.-frame)*(1.-.82*blinds);
		base = mix(alloy*.32,vec3(.052,.088,.105),clear);
		gloss = .13+.18*frame;
		metal = .42+.31*frame;
		lit = mix(base*sheen,interior*(1.13+1.68*night)*(.83-.74*rim)
			+ reflection*(.24+.58*rim)+pearl*(.012+.051*rim),clear);
	} else if (part == 4) {
		// Polished edges enclose two recessed light channels. UV.x
		// follows each rolled return across the full run of the arch.
		float rim_u = min(u,1.-u);
		float lip = band(rim_u,.038,.021)+band(rim_u,.304,.023);
		float vent = repeat_band(v,.14,.033)*band(u,.5,.115);
		float cover = band(u,.5,.284);
		base = mix(alloy,ink,clamp(.85*cover-.37*lip+.14*vent,.0,1.));
		float bend = sin(3.14159*u);
		lit = base*(sheen+.37*bend+.42*lip+reflection*.4);
		lit += gold*band(u,.128,.047)*2.17 + ice*band(u,.87,.025)*1.65;
		lit += pearl*band(u,.52,.13)*vent*.094;
	} else if (part == 5) {
		float panel = repeat_band(s,3.,1.453);
		float pipe = band(v,.893,.047);
		float marker = band(v,.702,.069)*repeat_band(s,3.,.38);
		base = mix(ink,alloy,.38*panel);
		lit = base*sheen+ice*pipe*2.2+gold*marker*2.4;
	} else if (part == 6) {
		float border = band(edge,.072,.017);
		float wear = repeat_band(x,.18,.019)*repeat_band(y,.18,.017);
		// Matching pairs of folded mountain motifs at both ends.
		float dx = (abs(x)-5.035)*1.28;
		float peaks = band(y+.94*abs(dx+.31),4.57,.105)
			+ band(y+.94*abs(dx-.44),4.23,.095);
		base = ink*(.6+wear*.42);
		lit = base*.48+mix(ice,gold,step(.5,v))*border;
		lit += gold*min(peaks,1.)*band(y,3.94,.64)*3.;
		lit += pearl*band(abs(x),6.31,.053)*2.41;
	} else if (part == 7) {
		base = alloy*.61;
		lit = base*sheen+gold*band(v,.917,.014);
	} else if (part == 8) {
		lit = vec3(8.,.053,.017);
	} else {
		// Paving coordinates measure the same downslope metres as the
		// timing plane. Profile the sill and overhead pools in this frame.
		vec2 p = vec2(x,s);
		float grit = texture(asphalt_roughness,p*.245).r;
		float fine = smoothstep(.898,.96,grit)-.5;
		float edge_x = abs(x);
		float margin = band(edge_x,5.25,.092);
		float shoulder = smoothstep(5.34,5.39,edge_x);
		float tyre = band(edge_x,.96,.36);
		float grid = band(s,start,.6)*band(x,0.,5.26);
		float checks = .5+.5*sign(sin(x*5.23599)*sin((s-start)*5.23599));
		float mark = max(margin,band(abs(s-start),.754,.045)*band(x,0.,5.26));
		float chevron = repeat_band(s+1.21*abs(edge_x-4.55),4.5,.151)*band(edge_x,4.55,.44);
		float box = max(band(s,13.7,.06)*band(x,0.,1.36),band(edge_x,1.33,.05)*band(s,12.,1.7));
		base = texture(asphalt,p*.232).rgb*(.69-.2*tyre+.37*fine);
		base = mix(base,ink,shoulder*.76);
		base = mix(base,mix(ink*.21,pearl,checks),grid);
		base = mix(base,pearl,max(mark,box));
		base = mix(base,gold,chevron);
		metal = .092;
		gloss = .4+.14*fine-.13*tyre;
		vec2 reflected = p+ray.xz*.98/max(.08,dot(ray,face))+.48*fine;
		float beam = exp(-abs(abs(reflected.x)-6.26)*1.72);
		float spill = exp(-abs(edge_x-6.26)*1.18);
		float pool = exp(-abs(s-start)*.52)+exp(-abs(s-12.)*.38);
		lit = ice*(.127*spill+.49*beam*rim)+gold*(.056*pool+.38*chevron);
		lit += reflection*rim*.15+pearl*(.18*mark+.17*box+.18*checks*grid);
		lit += base*(.1+.11*night);
		if (edge_x>6.58 || s< -18.) {
			float slab = repeat_band(x,1.24,.017)+repeat_band(s,1.24,.016);
			float drain = band(edge_x,7.15,.127)*repeat_band(s,.136,.042);
			float d = length(vec2(edge_x-20.,s-clamp(s,-17.,x>0. ? 9. : 16.)));
			float rim_light = band(d,13.82,.046);
			float fade = exp(-.47*abs(d-12.));
			base = (ink+texture(stone,p*.119).rgb*.27)*(.89-.38*slab-.52*drain);
			gloss = .58;
			lit = gold*(.14*fade+.37*rim_light)+base*.14;
		}
	}
	ALBEDO = base;
	ROUGHNESS = gloss;
	METALLIC = metal;
	EMISSION = lit;
}
