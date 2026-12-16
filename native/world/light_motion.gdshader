shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// Opaque world only. Keep the instrument layer and text out of the kernel.
// All samples are from this frame so a relocation never leaves an old image.
uniform sampler2D scene : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D z_buffer : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 travel_m;
uniform vec3 motion_m;
uniform float defocus = 0.;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1., 1.);
}

// Reverse Z. Reject the other side of silhouettes rather than bleeding
// bright pavement over a passing strut, the windscreen or the vehicle.
float same_surface(vec2 tap, float z) {
	float d = textureLod(z_buffer,tap,0.).r;
	return 1.-smoothstep(.07,.21,abs(d-z)/max(z,.000001));
}

vec3 shutter(vec3 motion, mat4 projection, vec3 point, vec2 ndc, vec2 size) {
	vec4 prev = projection * vec4(point + motion, 1.);
	vec2 span = (ndc - prev.xy/max(prev.w,.01))*.5*size;
	return vec3(span,length(span));
}

void fragment() {
	vec2 ndc = SCREEN_UV * 2. - 1.;
	float edge = smoothstep(.44, .89, length(ndc*vec2(1., .76)));
	if (edge <= 0.) discard;
	float z = textureLod(z_buffer,SCREEN_UV,0.).r;
	vec4 p = INV_PROJECTION_MATRIX * vec4(ndc,z,1.);
	float depth = -p.z / max(p.w,1e-7);
	if (depth < 7. || (depth > 180. && defocus <= 0.) || z <= 0.) discard;
	vec3 centre = textureLod(scene,SCREEN_UV,0.).rgb;
	vec3 result = centre;
	float coverage = 0.;
	if (depth <= 180.) {
		float fade = smoothstep(7.,12.,depth);
		vec3 point = p.xyz / max(p.w,1e-7);
		if (dot(travel_m,travel_m) > 0.) {
			// Preserve the existing independent, highlight-only exposure.
			vec3 span = shutter(mat3(VIEW_MATRIX)*travel_m, PROJECTION_MATRIX, point, ndc, VIEWPORT_SIZE);
			if (span.z >= .55) {
				vec2 step_uv = span.xy * min(1., VIEWPORT_SIZE.y * .008 / span.z) / (VIEWPORT_SIZE * 5.);
				vec3 delta = vec3(0.);
				for (int i=1; i<=5; i++) {
					vec2 tap = SCREEN_UV + step_uv * float(i);
					vec3 light = textureLod(scene,tap,0.).rgb;
					vec3 peak = max(light,centre);
					float hot = smoothstep(.79,1.95,max(peak.r,max(peak.g,peak.b)));
					delta += (light-centre)*same_surface(tap,z)*hot*(6.-float(i))/15.;
				}
				coverage = .29*smoothstep(.55,3.5,span.z)*fade;
				result += coverage * delta;
			}
		}
		if (dot(motion_m,motion_m) > 0.) {
			vec3 span = shutter(mat3(VIEW_MATRIX)*motion_m, PROJECTION_MATRIX, point, ndc, VIEWPORT_SIZE);
			if (span.z > .25) {
				// Centre the shutter, with at most 4 pixels of total travel at 1080p.
				vec2 step_uv = span.xy * min(1., VIEWPORT_SIZE.y / (270. * span.z)) / (4. * VIEWPORT_SIZE);
				vec3 delta = vec3(0.);
				for (int j=0; j<4; j++) {
					float k = float(j < 2 ? j-2 : j-1);
					vec2 tap = SCREEN_UV + step_uv*k;
					delta += (textureLod(scene,tap,0.).rgb-centre)*same_surface(tap,z)*(.3-.075*abs(k));
				}
				float mix_in = .64*smoothstep(.25,2.,span.z)*fade*(1.-smoothstep(125.,180.,depth));
				result += mix_in * delta;
				coverage += mix_in;
			}
		}
	}
	// Far-only focus rolloff, capped at a 1.5 px radius at 1080p. A distant
	// object on the driving line stays in focus in the centre of the view.
	if (defocus > 0. && depth > 140.) {
		float radius = defocus * smoothstep(140.,420.,depth);
		vec2 pitch = (VIEWPORT_SIZE.y / 720.) * radius / VIEWPORT_SIZE;
		vec3 delta = vec3(0.);
		for (int i=0; i<6; i++) {
			float theta = float(i)*1.04719755;
			vec2 tap = SCREEN_UV + vec2(cos(theta),sin(theta))*pitch;
			delta += (textureLod(scene,tap,0.).rgb-centre)*same_surface(tap,z);
		}
		result += delta * (.105*radius);
		coverage += radius;
	}
	if (coverage <= 0.) discard;
	ALBEDO = max(result,vec3(0.));
	ALPHA = edge;
}
