shader_type spatial;
uniform sampler2D brushed : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 lights[4];
uniform int count = 0;
uniform int finish = 0;
uniform float night_amount = .65;
uniform bool meridian_detail = false;
varying vec3 site;
varying vec3 local;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX,1.)).xyz;
	local = VERTEX;
}

float rail(float t, float centre, float width) {
	float pixel = max(.0001, fwidth(t)*.56);
	return (1.-smoothstep(width-pixel,width+pixel,abs(t-centre))) * min(1., 1.7*width/pixel);
}

void fragment() {
	vec3 n = normalize((INV_VIEW_MATRIX * vec4(NORMAL,0.)).xyz);
	vec3 view = normalize(CAMERA_POSITION_WORLD-site);
	float grain = texture(brushed,UV).g;
	float roll = smoothstep(-.4,.76,reflect(-view,n).y);
	float glow = mix(.8,2.55,night_amount);
	vec3 warm = vec3(1.,.355,.052);
	vec3 ice = vec3(.55,.79,1.);
	float height = clamp(UV2.x,0.,1.);
	float lip = rail(height,.086,.014);
	float edge = rail(height,.91,.017);
	vec3 wash = vec3(0.);
	for (int i=0;i<count;i++) {
		vec3 l = lights[i]-site;
		float incidence = max(dot(n,normalize(l)),0.);
		wash += (i%2==0 ? warm : ice) * (87./(430.+dot(l,l))) * incidence;
	}
	float seam = min(UV2.y,1.-UV2.y);
	float joint = rail(seam,0.,.012);
	vec3 nickel = mix(vec3(.018,.028,.042),vec3(.14,.21,.29),roll);
	vec3 alloy = vec3(.026,.041,.062);
	vec3 light = vec3(0.);
	float metal = .8;
	float satin = .245;
	if (finish==1) {
		alloy = vec3(.63,.27,.045);
		light = warm * glow * (.48+.25*roll);
	} else if (finish==2) {
		alloy = vec3(.4,.51,.61);
		light = ice*(.042+.19*roll+.08*night_amount)+warm*edge*glow;
	} else if (finish==3 || finish==6) {
		float collar = finish==3 ? rail(height,.44,.06)+rail(height,.73,.024) : .34*rail(height,.2,.042);
		alloy = vec3(.17,.075,.021);
		light = warm*(.022+glow*collar);
	} else if (finish==4) {
		// Brushed brass reveals between the seventeen stone panels.
		float rim = rail(height,.905,.007)+rail(height,.065,.005);
		float fluting = rail(seam,.055,.015)*smoothstep(.4,.93,height);
		float spill = pow(height,8.)+.24*pow(1.-height,11.);
		float brass = max(rim,max(fluting,joint));
		alloy = mix(vec3(.051,.062,.08),vec3(.31,.15,.046),brass);
		light = warm*(.036*joint+.25*fluting+glow*(.36*rim+.095*spill));
		light += vec3(.19,.25,.33)*grain*(1.-brass);
		metal = mix(.13,.76,brass);
		satin = .42-.16*brass;
		wash *= .41;
	} else if (finish==5) {
		alloy = vec3(.12,.097,.079);
		metal = .12;
		satin = .48;
		light = warm*(.022+glow*.35*rail(height,.55,.079)) + vec3(.21,.18,.15)*grain;
		wash *= .3;
	} else {
		float taper = smoothstep(1.,4.,abs(local.x));
		alloy = mix(alloy,nickel,.32)*(1.-.75*joint);
		light = warm*(lip+.19*edge)*glow*taper;
		light += ice*(.025*joint+.084*grain);
		light += mix(warm,ice,smoothstep(.1,.7,height)) * (.008+.037*roll+.014*night_amount);
	}
	if (meridian_detail) {
		float level = night_amount*night_amount;
		if (finish == 5) {
			// Recessed amber riser and a cool, grazing return on the treads.
			light += level * (warm*rail(height,.65,.055)*3.4 + ice*.065*max(0.,n.y));
		} else if (finish == 4) {
			light += level * (vec3(.03,.72,1.)*rail(height,.94,.009)*2.3 + warm*.65*pow(1.-height,6.));
		} else if (finish == 1 || finish == 2 || finish == 0) {
			light += level * (wash * 3.8 + warm * rail(height,.91,.009)*3.1);
		}
	}
	ALBEDO = alloy*(.73+.64*grain);
	METALLIC = metal;
	ROUGHNESS = satin+.11*grain;
	EMISSION = light + nickel*(.032+.134*roll) + wash*(.22+.68*night_amount)*(.72+.45*grain);
}
