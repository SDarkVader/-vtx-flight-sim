shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

global uniform vec3 vtx_air_light;
uniform float clock_s;
varying float density;
varying float salt;
varying float spray;

// Slots are stamped at the ski on the rendered water datum. The side
// sheets peel outwards and the aft ski disturbs a narrower channel.
void vertex() {
	float age = max(0.0, clock_s - INSTANCE_CUSTOM.x);
	float load = INSTANCE_CUSTOM.y;
	float side = INSTANCE_CUSTOM.z;
	float speed = INSTANCE_CUSTOM.w;
	float slot = float(INSTANCE_ID % 3);
	salt = fract(sin(float(INSTANCE_ID) * 18.314 + side * 7.571) * 137.73);
	spray = step(0.5, slot);
	float thrown = (0.11 + 0.29 * salt) * sqrt(load);
	float life = mix(0.59 + 0.33 * load, thrown, spray);
	float t = min(1.0, age / max(life, 0.001));
	float drift = (0.36 + min(abs(speed) * 0.23, 3.2)) * age;
	float spread = mix(side, side + 0.62 * (salt - 0.5), spray);
	vec3 p = vec3(-speed * age * 0.073, 0.0, spread * drift);
	vec2 at = VERTEX.xy;
	if (spray > 0.5) {
		// A ballistic arc starting and landing on the surface.
		p.y += 4.905 * age * max(0.0, life - age);
		float size = (0.026 + 0.096 * salt) * (0.63 + load);
		p.xz += at * size;
		p.y += at.y * size * 0.7;
	} else {
		p.x += at.x * (0.54 + abs(speed) * 0.073 + 0.79 * t);
		p.z += at.y * (0.31 + 0.73 * load + 0.76 * t);
	}
	VERTEX = p;
	density = load * (1.0 - smoothstep(0.16, 1.0, t)) * mix(0.36, 0.64, spray);
	if (age >= life) { VERTEX = vec3(0.0); }
}

void fragment() {
	vec2 q = UV * 2.0 - 1.0;
	float edge = 1.0 - smoothstep(0.13, 1.0, dot(q, q));
	float rib = sin(8.0 * q.x + 5.0 * q.y + 31.0 * salt) + sin(14.0 * q.y - 4.0 * q.x);
	float cells = mix(0.56 + 0.18 * rib, 0.61, smoothstep(0.03, 0.20, length(fwidth(UV))));
	ALBEDO = vec3(0.72, 0.84, 0.88) * vtx_air_light * (0.81 + 0.19 * salt);
	ALPHA = edge * density * mix(cells, 1.0, spray);
}
