shader_type spatial;
render_mode cull_disabled;
uniform float clock_seconds = 0.0;
varying flat float offset_seconds;

void vertex() {
	offset_seconds = INSTANCE_CUSTOM.x;
}

void fragment() {
	// Opposing axes differ by exactly 30 s. Each has 24 s green, 3 s
	// amber, and 3 s of mutual red before the next axis gets green.
	float t = mod(clock_seconds + offset_seconds,60.0);
	float active_lens = t < 24.0 ? 4.0 : (t < 27.0 ? 3.0 : 2.0);
	vec3 paint = UV.x < .5 ? vec3(.031,.047,.063) : vec3(.54,.43,.28);
	float metal = .55;
	if (UV.x > 1.5) {
		vec3 tint = UV.x < 2.5 ? vec3(1.,.003,.001) :
			(UV.x < 3.5 ? vec3(1.,.33,.002) : vec3(.001,1.,.093));
		float on = float(abs(UV.x-active_lens) < .25);
		float rim = 1.0-smoothstep(.78,1.,UV.y)*.65;
		// Resolve the glass diffuser only within a few metres of a head.
		float detail = 1.0 - smoothstep(.04,.13,length(fwidth(UV2)));
		float cells = smoothstep(.28,.43,length(fract(UV2*5.5)-.5));
		EMISSION = tint * on * 5.8 * rim * (1.0 - .58*cells*detail);
		paint = vec3(.012) + tint*.045;
		metal = .08;
	} else {
		EMISSION = paint * .24;
	}
	ALBEDO = paint;
	ROUGHNESS = .39;
	METALLIC = metal;
}
