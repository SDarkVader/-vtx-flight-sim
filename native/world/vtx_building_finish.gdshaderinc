#ifndef VTX_BUILDING_FINISH_INCLUDED
#define VTX_BUILDING_FINISH_INCLUDED
#include "res://shaders/vtx_parallax_room.gdshaderinc"

// All distances in the sheet, formwork and jambs are measured in metres.
// Integrate the narrow joints over the pixel before they fall below resolution.
float vtx_cut(float edge, float radius, float pixel) {
	return (1.0 - smoothstep(max(0.0,radius-pixel), radius+pixel, edge))
		* min(1.0, radius/pixel);
}

vec3 vtx_gunmetal(vec2 metres, float grain, out vec2 slope, out float rough, out float occlusion) {
	vec2 pitch = vec2(2.4,1.6);
	vec2 folded = (fract(metres/pitch + 0.5)-0.5)*pitch;
	vec2 edge = abs(folded);
	float pixel = max(0.0015,max(fwidth(metres.x),fwidth(metres.y))*0.61);
	float distance_to_seam = min(edge.x,edge.y);
	float seam = vtx_cut(distance_to_seam,0.018,pixel);
	float wear = vtx_cut(abs(distance_to_seam-0.033),0.013,pixel);
	// Pressed corner gusset, bevel, washer, head and recessed socket.
	vec2 q = edge-vec2(0.051,0.049);
	float plate_edge = max(max(q.x-0.194,q.y-0.164),q.x+q.y-0.291);
	plate_edge = max(plate_edge,-min(q.x,q.y));
	float plate = (1.0-smoothstep(-pixel,pixel,plate_edge))*(1.0-smoothstep(0.064,0.18,pixel));
	vec2 pin = q-vec2(0.082,0.077);
	float radius = length(pin);
	float flange = vtx_cut(radius,0.044,pixel);
	float cap = vtx_cut(radius,0.031,pixel);
	float socket = vtx_cut(radius,0.012,pixel);
	vec2 direction = sign(folded);
	vec2 facet = edge.x<edge.y ? vec2(1.0,0.0) : vec2(0.0,1.0);
	slope = direction * (pin/max(radius,0.004)*(cap-socket)*0.62 - facet*wear*0.37);
	rough = clamp(0.465-0.19*grain-0.092*wear+0.21*seam-0.11*cap,0.24,0.73);
	occlusion = (1.0-0.65*seam)*(1.0-0.55*(flange-cap))*(1.0-0.92*socket);
	vec3 steel = vec3(0.046,0.057,0.071) * (0.91+0.37*grain);
	return clamp(steel+vec3(0.017*wear+0.006*plate+0.016*cap),vec3(0.04),vec3(0.09));
}

float vtx_cast_panel(vec2 metres, float height, float stone, out vec2 slope) {
	vec2 pitch = vec2(2.44,1.22);
	vec2 local = (fract(metres/pitch+0.5)-0.5)*pitch;
	vec2 edge = abs(local);
	float pixel = max(0.0015,max(fwidth(metres.x),fwidth(metres.y))*0.62);
	float joint = vtx_cut(min(edge.x,edge.y),0.013,pixel);
	vec2 tie = edge-vec2(0.262,0.206);
	float radius = length(tie);
	float hole = vtx_cut(radius,0.026,pixel);
	float bevel = vtx_cut(radius,0.039,pixel)-hole;
	slope = -tie/max(radius,0.006)*sign(local)*(bevel+0.45*hole)*0.53;
	float vertical = vtx_cut(abs(tie.x),0.046+0.052*stone,pixel);
	float run = vertical*smoothstep(0.01,0.14,0.206+local.y)*(1.0-smoothstep(0.0,0.43,local.y));
	float foot = 1.0 - smoothstep(0.03,0.63,height + 0.13*stone);
	return (1.0-0.46*joint)*(1.0-0.72*hole+0.15*bevel)*(1.0-0.16*run)*(1.0-0.49*foot);
}

// Air to clear architectural glass (n=1.52). Fresnel acts on incident
// radiance. Keep the photographed rooms in the transmitted component.
float vtx_glass_reflectance(float cosine) {
	return 0.04258 + 0.95742*pow(clamp(1.0-abs(cosine),0.0,1.0),5.0);
}
#endif
