shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// Draw after the opaque world and before the independent instrument layer.
// Reproject a short piece of real translation. Far lights move less. No
// feedback from old frames on abrupt turns, time changes or camera cuts.
uniform sampler2D scene : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D z_buffer : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 travel_m;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1., 1.);
}

void fragment() {
	vec2 ndc = SCREEN_UV * 2. - 1.;
	float edge = smoothstep(.44, .89, length(ndc*vec2(1., .76)));
	if (edge <= 0.) discard;
	float z = textureLod(z_buffer,SCREEN_UV,0.).r;
	vec4 p = INV_PROJECTION_MATRIX * vec4(ndc,z,1.);
	float depth = -p.z / max(p.w,1e-7);
	// Keep the aircraft, cabin glass, signs at distance and sky sharp.
	if (depth < 7. || depth > 180.) discard;
	vec4 prev = PROJECTION_MATRIX * vec4(p.xyz/p.w + mat3(VIEW_MATRIX)*travel_m,1.);
	vec2 span = (ndc - prev.xy/prev.w)*.5*VIEWPORT_SIZE;
	float pixels = length(span);
	if (pixels < .55) discard;
	span *= min(1., VIEWPORT_SIZE.y * .008 / pixels);
	vec2 step_uv = span / (VIEWPORT_SIZE * 5.);
	vec3 centre = textureLod(scene,SCREEN_UV,0.).rgb;
	vec3 delta = vec3(0.);
	for (int i=1; i<=5; i++) {
		vec2 tap = SCREEN_UV + step_uv * float(i);
		// Reverse Z. Reject foreground/background discontinuities.
		float d = textureLod(z_buffer,tap,0.).r;
		float valid = 1.-smoothstep(.07,.21,abs(d-z)/max(z,.000001));
		vec3 light = textureLod(scene,tap,0.).rgb;
		vec3 peak = max(light,centre);
		float hot = smoothstep(.79,1.95,max(peak.r,max(peak.g,peak.b)));
		delta += (light-centre)*valid*hot*(6.-float(i))/15.;
	}
	ALBEDO = max(centre + delta,vec3(0.));
	ALPHA = edge*.29*smoothstep(.55,3.5,pixels)*smoothstep(7.,12.,depth);
}
