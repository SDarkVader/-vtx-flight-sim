shader_type spatial;
render_mode unshaded, fog_disabled;

#include "res://world/vaderland_haze.gdshaderinc"

uniform float night_amount = 0.65;

varying vec3 site;
varying vec2 deck;
varying float half_width;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Positions may be clipped at a walkway junction. UV still holds the
	// original along/across distances in metres for this chart segment.
	deck = UV;
	half_width = UV2.x;
}

float board_hash(vec2 cell) {
	vec3 v = fract(vec3(cell.xyx) * 0.1031);
	v += dot(v, v.yzx + 33.33);
	return fract((v.x + v.y) * v.z);
}

float board_noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 weight = fract(p);
	weight = weight * weight * (3.0 - 2.0 * weight);
	return mix(mix(board_hash(cell), board_hash(cell + vec2(1.0, 0.0)), weight.x),
		mix(board_hash(cell + vec2(0.0, 1.0)), board_hash(cell + vec2(1.0)), weight.x), weight.y);
}

void fragment() {
	// landing.js measures all cuts and lamp insets in each structure's local metres.
	float board = floor(deck.x / 0.34);
	float s = fract(deck.x / 0.34);
	float groove = min(s, 1.0 - s) * 0.34;
	float joint = (1.0 - smoothstep(0.007, 0.020 + min(0.025, fwidth(groove)), groove))
		* (1.0 - smoothstep(0.036, 0.20, fwidth(deck.x)));
	vec2 p = deck * vec2(13.0, 0.64);
	float timber = 0.52 * board_noise(p) + 0.27 * board_noise(p * 2.07 + 23.0)
		+ 0.14 * board_noise(p * 4.1 + 91.0) + 0.07 * board_noise(p * 8.3);
	vec3 c = mix(vec3(0.065, 0.045, 0.034), vec3(0.24, 0.142, 0.075),
		0.30 + 0.50 * timber + 0.18 * board_hash(vec2(board, 14.0)));
	c *= 1.0 - 0.58 * joint;
	float edge = half_width - abs(deck.y);
	c = mix(c, vec3(0.030, 0.046, 0.058), 1.0 - smoothstep(0.08, 0.16, edge));
	float inset = (1.0 - smoothstep(0.08, 0.15, abs(edge - 0.25)))
		* (1.0 - smoothstep(0.24, 0.35, abs(mod(deck.x + 2.0, 4.0) - 2.0)));
	float darkness = smoothstep(0.05,0.8,night_amount);
	c *= mix(1.0,0.27,darkness);
	c += vec3(0.88,0.48,0.12)*inset*mix(0.44,1.48,darkness);
	float lobe = abs(mod(deck.x+2.0,4.0)-2.0);
	c += vec3(0.25,0.113,0.025)*exp(-2.1*length(vec2(edge,lobe)))*darkness;
	ALBEDO = vtx_aerial_haze(c,site,CAMERA_POSITION_WORLD,night_amount);
}
