shader_type spatial;
uniform sampler2D brushed : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 lights[4];
uniform int count = 0;
uniform int finish = 0;
uniform float night_amount = .65;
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
	float glow = mix(1.35,4.7,night_amount);
	vec3 warm = vec3(1.,.46,.099);
	vec3 ice = vec3(.55,.79,1.);
	float height = UV2.x;
	float lip = rail(height,.086,.014);
	float edge = rail(height,.91,.017);
	vec3 wash = vec3(0.);
	for (int i=0;i<count;i++) {
		vec3 l = lights[i]-site;
		float incidence = max(dot(n,normalize(l)),0.);
		wash += (i%2==0 ? warm : ice) * (1200./(340.+dot(l,l))) * incidence;
	}
	vec3 nickel = mix(vec3(.038,.059,.09),vec3(.35,.46,.54),roll);
	vec3 alloy = vec3(.062,.083,.102);
	vec3 light = vec3(0.);
	if (finish==1) {
		alloy = vec3(.63,.27,.045);
		light = warm * glow * 1.2;
	} else if (finish==2) {
		alloy = vec3(.4,.51,.61);
		light = ice*(.12+.44*roll+.38*night_amount)+warm*edge*glow;
	} else if (finish==3) {
		// Machined collar on the fixed perimeter below the bearing.
		float collar = rail(height,.44,.06)+rail(height,.73,.024);
		alloy = vec3(.29,.13,.055);
		light = warm*(.09+glow*collar);
	} else {
		float taper = smoothstep(1.,4.,abs(local.x));
		alloy = mix(alloy,nickel,.43);
		light = warm*(lip+.36*edge)*glow*taper;
		light += mix(warm,ice,smoothstep(.1,.7,height)) * (.035+.17*roll+.15*night_amount);
	}
	ALBEDO = alloy*(.73+.64*grain);
	METALLIC = .74;
	ROUGHNESS = .29+.11*grain;
	EMISSION = light + nickel*(.12+.47*roll) + wash*(.22+.68*night_amount)*(.72+.45*grain);
}
