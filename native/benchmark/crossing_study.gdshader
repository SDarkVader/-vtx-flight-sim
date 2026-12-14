shader_type canvas_item;
render_mode unshaded;
// A review of perceived deflection only. No feedback to gravity, clocks or steering.
uniform sampler2D scene : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D previous_view : source_color, filter_linear, repeat_disable;
uniform vec2 centre;
uniform float radius;
uniform float echo;

void fragment() {
	vec2 aspect = vec2(SCREEN_PIXEL_SIZE.y/SCREEN_PIXEL_SIZE.x,1.);
	vec2 delta = (SCREEN_UV-centre) * aspect;
	float d = length(delta);
	float r = d / max(radius,.001);
	vec2 outward = delta / max(d,.00001);
	// The radial mapping reverses parity near the core. Far edges stay fixed.
	float fade = 1.-smoothstep(1.8,3.35,r);
	float bend = fade*1.88/max(.62,r);
	float field = radius > 0. ? (r-bend)*radius : d;
	vec2 bent = clamp(centre + outward*field/aspect,vec2(.001),vec2(.999));
	vec3 now = textureLod(scene,bent,0.).rgb;
	float tangent = exp(-pow(abs(r-1.048)*21.,2.));
	vec3 opposite = textureLod(scene,centre - outward*radius*1.9/aspect,1.).rgb;
	now += step(.01,radius)*tangent*(now+opposite)*.61;
	float core = radius > 0. ? smoothstep(.973,1.009,r) : 1.;
	now = mix(vec3(.0014,.0021,.0035),now,core);
	if (echo>0.) {
		// Retain the actual luminance edges from the departure side of the cut.
		vec2 carried = SCREEN_UV + vec2(.006,-.004);
		vec3 old = textureLod(previous_view,carried,0.).rgb;
		vec3 prior = textureLod(previous_view,carried+SCREEN_PIXEL_SIZE*vec2(5.,2.),0.).rgb;
		float strength = (1.-smoothstep(.28,.475,d)) * (1.-smoothstep(.66,.79,SCREEN_UV.y));
		now += echo*strength*abs(old-prior)*vec3(.62,.82,1.);
	}
	COLOR = vec4(now,1.);
}
