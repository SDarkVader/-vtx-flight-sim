shader_type spatial;

uniform sampler2D slab : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform float night_amount = 0.;
varying vec2 site;
void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX,1.)).xz;
}

float strip(float d, float half_width, float px) {
	return (1.-smoothstep(half_width-px*.5,half_width+px*.5,abs(d)))*min(1.,2.*half_width/px);
}

void fragment() {
	vec2 px = max(vec2(.001), fwidth(UV));
	float width = 10.*COLOR.r;
	float border = strip(UV.y-.19,.19,px.y);
	float channel = strip(UV.y-.52,.12,px.y);
	float crosscut = strip(mod(UV.x+1.1,2.2)-1.1,.018,px.x);
	float joint = max(crosscut,strip(UV.y-.58*width,.014,px.y));
	float bars = strip(mod(UV.x+.065,.13)-.065,.02,px.x);
	vec3 grain = texture(slab,site*.19).rgb;
	vec3 stone = mix(vec3(.16,.19,.22),vec3(.21,.19,.16),COLOR.g)*(.72+grain*1.55);
	vec3 alloy = vec3(.32,.38,.43)*(.83+grain);
	vec3 surface = mix(stone,alloy,border)*(1.-joint*.69);
	surface = mix(surface,vec3(.012,.019,.032)+bars*alloy,channel);
	float warning = strip(UV.y-.76,.026,px.y);
	surface = mix(surface,vec3(.9,.51,.13),warning);
	// Flush housings with a pair of narrow ceramic guide lights per bay.
	float d = abs(mod(UV.x+4.4,8.8)-4.4);
	float housing = strip(d,.76,px.x)*strip(UV.y-.2,.138,px.y);
	float bulb = strip(abs(d-.33),.238,px.x)*strip(UV.y-.2,.066,px.y);
	ALBEDO = mix(surface,vec3(.019,.027,.041),housing);
	ROUGHNESS = .45-.19*border-.12*channel;
	METALLIC = .06+.63*border+.57*channel;
	vec3 led = mix(vec3(.10,.76,1.),vec3(1.,.47,.084),step(.74,COLOR.g));
	EMISSION = led*night_amount*bulb*3.2;
}
