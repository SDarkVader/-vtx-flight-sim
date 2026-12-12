shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never;

// A ducted fan produces a contracted slipstream and a widening shear layer.
// +Y is downstream in each emitter's frame. Crossflow is in local XZ metres.
uniform float load_fraction : hint_range(0.0, 1.0);
uniform float solver_time;
uniform float station_phase;
uniform vec2 drift_m;

varying float along;
varying vec2 radial;

void vertex() {
	float t = clamp(VERTEX.y + 0.5, 0.0, 1.0);
	along = t;
	radial = normalize(VERTEX.xz);
	float span = 0.18 + 1.65 * sqrt(load_fraction);
	float spread = t * t;
	float radius = 0.19 - 0.046 * smoothstep(0.0, 0.34, t) + 0.178 * spread;
	// Start normal to the measured disc before the surrounding air entrains
	// the wake. Keep both the tangent and centreline continuous at the lip.
	VERTEX.xz = radial * radius + drift_m * spread;
	VERTEX.y = span * t;
	NORMAL = normalize(vec3(radial.x, -2.0 * t * dot(radial, drift_m) / span, radial.y));
}

global uniform vec3 vtx_air_light;

void fragment() {
	// Phase is solver time, including recorded scrubbing and paused views.
	float t = along;
	float phase = station_phase + solver_time * (4.0 + 4.0 * load_fraction);
	float wave = sin(t * 20.0 - phase + 3.5 * radial.x);
	float wisp = sin(t * 32.0 - phase * 1.37 + 4.0 * radial.y + wave);
	float heat = 1.0 - smoothstep(0.01, 0.29, t);
	float shear = 0.57 + 0.21 * wave + 0.19 * wisp;
	float profile = pow(abs(dot(NORMAL, VIEW)), 1.45);
	float falloff = smoothstep(0.0, 0.08, t) * (1.0 - smoothstep(0.15, 1.0, t));
	// A short warm reflection at the hub fades into cool, translucent air.
	ALBEDO = mix(vec3(0.48, 0.56, 0.64) * vtx_air_light, vec3(1.37, 0.049, 0.016), heat);
	EMISSION = vec3(1.2,0.052,0.004)*heat*heat*load_fraction;
	ALPHA = (0.125 + 0.30 * heat) * sqrt(load_fraction) * shear * profile * falloff;
}
