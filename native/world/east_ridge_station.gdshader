shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// The exported East Ridge materials retain authored linear vertex colours,
// separate alloy and timber/stone finishes and per-group lamp radiance.
uniform bool glazing;
uniform bool alloy;
uniform vec3 room_emission;
uniform float night_amount;
varying vec3 enu;

void vertex() {
	vec3 p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	enu = vec3(p.x, -p.z, p.y);
}

void fragment() {
	if (!FRONT_FACING) NORMAL = -NORMAL;
	vec3 c = COLOR.rgb;
	if (glazing) {
		ALBEDO = c * vec3(0.063, 0.101, 0.145);
		EMISSION = room_emission * smoothstep(0.015, 0.65, night_amount);
		ROUGHNESS = 0.29;
		METALLIC = 0.19;
	} else {
		// alpine-stations.js stores timber and stone in one cladding batch.
		// Timber in this palette has a red/blue difference > 0.04 in linear RGB.
		float wood = step(0.036, c.r - c.b);
		vec3 p = enu;
		float rings = sin(17.9*(p.x+p.y)+sin(p.z*6.0)*0.48)*sin((p.x-p.y)*8.7+p.z*2.3);
		float grain = rings * (1.0-smoothstep(0.018,0.14,length(fwidth(p.xy))));
		float courses = p.z*1.54+0.085*sin((p.x+p.y)*3.1);
		float fw = fwidth(courses);
		float groove = 1.0-smoothstep(0.023+fw*0.42,0.052+fw,abs(fract(courses+0.5)-0.5));
		float clad = 1.0 + wood*grain*0.12 - (1.0-wood)*groove*0.15*(1.0-smoothstep(0.08,0.35,fw));
		ALBEDO = alloy ? c : c * clad;
		ROUGHNESS = alloy ? 0.47 : 0.86;
		METALLIC = alloy ? 0.36 : 0.025;
	}
}
