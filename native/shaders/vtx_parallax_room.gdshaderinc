#ifndef VTX_PARALLAX_ROOM_INCLUDED
#define VTX_PARALLAX_ROOM_INCLUDED
#include "res://world/vtx_palette.gdshaderinc"

// Local pane axes right and UP. Sight points from pane to observer, in
// cell widths/heights per unit normal travel. Depth is positive inwards.
// Return rear-photo coordinates, transmitted weight and local illumination.
vec4 vtx_room_box(vec2 pane, vec2 sight, float depth, float pixel, float person, float seat) {
	vec2 at = clamp(pane,vec2(0.0),vec2(1.0));
	vec2 span = mix(1.0-at,at,step(vec2(0.0),sight));
	vec2 limit = span/max(abs(sight),vec2(0.00001));
	limit = mix(vec2(10000.0),limit,step(vec2(0.00001),abs(sight)));
	float travel = min(depth,min(limit.x,limit.y));
	vec2 hit = clamp(at-sight*travel,vec2(0.0),vec2(1.0));
	float z = travel/max(0.001,depth);
	float aa = clamp(0.6*pixel,0.003,0.09);
	float fade = 1.0-smoothstep(0.052,0.28,pixel);
	float ambient = 0.0;
	float photo = 0.0;
	if (travel >= depth) {
		vec2 edge = min(hit,1.0-hit);
		float occlusion = smoothstep(0.0,0.13,min(edge.x,edge.y));
		float joint = smoothstep(0.01,0.05+aa,abs(fract(hit.x*4.0)-0.5));
		float console = 1.0-smoothstep(0.035,0.048+aa,abs(hit.y-0.47));
		photo = (0.43+0.57*occlusion)*(0.84+0.16*joint);
		ambient = (0.044+0.07*hit.y+0.108*console*fade)*photo;
	} else if (limit.y <= limit.x) {
		if (hit.y > 0.5) {
			float strip = 1.0-smoothstep(0.019,0.03+aa,abs(abs(hit.x-0.5)-0.225));
			float ends = smoothstep(0.11,0.18,min(z,1.0-z));
			ambient = 0.112 + 0.94*strip*ends*fade;
		} else {
			ambient = 0.027+0.012*(1.0-z);
		}
	} else {
		float rib = smoothstep(0.024,0.07+aa,abs(fract(z*4.0)-0.5));
		ambient = (0.043+0.103*hit.y)*(0.67+0.33*rib)*(1.0-0.52*z);
	}

	// Silhouette lies on an intermediate plane and is clipped by nearer
	// returns. Keep head above shoulders, with a desk below both.
	vec2 p = at-sight*(depth*0.42)-vec2(0.25+0.5*seat,0.0);
	float head = length((p-vec2(0.009,0.488))*vec2(1.0,0.82))-0.043;
	float torso = length((p-vec2(0.0,0.326))*vec2(1.0,0.61))-0.094;
	float desk = max(abs(p.x)-0.30,abs(p.y-0.265)-0.024);
	float shape = 1.0-smoothstep(-aa,aa,min(head,min(torso,desk)));
	float shadow = 1.0-0.90*fade*step(0.42,z)*person*shape;
	return vec4(hit,mix(0.45,photo*shadow,fade),mix(0.063,ambient*shadow,fade));
}

float vtx_room_luma(vec4 box, vec3 photograph) {
	return box.w + box.z * dot(photograph,vec3(0.2126,0.7152,0.0722));
}
#endif
