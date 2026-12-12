shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

#include "res://shaders/vtx_parallax_room.gdshaderinc"

// UV assets use rooms per UV tile. Fabricated panes use rooms per local
// metre, with the cell origin shifted by room_offset (in room units).
uniform bool fabricated = false;
uniform vec2 room_grid = vec2(6.0,3.0);
uniform vec2 room_offset = vec2(0.0);
uniform float room_depth : hint_range(0.4,3.0) = 1.25;
uniform float flip_y : hint_range(-1.0,1.0) = 1.0;
uniform sampler2D offices : source_color, hint_default_black, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 warm_light_color = vec3(1.0,0.45863,0.13540);
uniform float emission_energy : hint_range(0.0,10.0) = 2.8;
uniform float lit_probability : hint_range(0.0,1.0) = 0.72;
uniform float silhouette_probability : hint_range(0.0,1.0) = 0.45;
uniform float mullion_thickness : hint_range(0.0,0.25) = 0.055;
uniform vec3 mullion_albedo = vec3(0.045,0.052,0.062);
uniform float glass_roughness : hint_range(0.01,0.30) = 0.06;
uniform float seed_offset = 0.0;

varying vec2 projected;
varying vec3 axis_u;
varying vec3 axis_v;

float room_hash(vec2 p) {
	p = fract(p*vec2(234.34,435.345));
	p += dot(p,p+34.23);
	return fract(p.x*p.y);
}

void vertex() {
	bool side = abs(NORMAL.x)>abs(NORMAL.z);
	projected = side ? VERTEX.zy : VERTEX.xy;
	axis_u = normalize(MODELVIEW_MATRIX[side ? 2 : 0].xyz);
	axis_v = normalize(MODELVIEW_MATRIX[1].xyz);
}

void fragment() {
	vec3 n = dot(NORMAL,VIEW)<0.0 ? -NORMAL : NORMAL;
	NORMAL = n;
	vec3 right = TANGENT;
	vec3 upward = BINORMAL;
	vec2 uv_x = dFdx(UV);
	vec2 uv_y = dFdy(UV);
	vec3 dp_x = dFdx(VERTEX);
	vec3 dp_y = dFdy(VERTEX);
	float det = uv_x.x*uv_y.y-uv_x.y*uv_y.x;
	bool project = fabricated || abs(det)<1e-14;
	if (project) {
		right = axis_u;
		upward = axis_v;
	} else if (dot(right,right)<0.25 || dot(upward,upward)<0.25) {
		right = normalize((dp_x*uv_y.y-dp_y*uv_x.y)*sign(det));
		upward = normalize((dp_y*uv_x.x-dp_x*uv_y.x)*sign(det));
	}
	float up_sign = (dot(upward,axis_v)<0.0 ? -1.0 : 1.0)*(flip_y<0.0 ? -1.0 : 1.0);
	vec2 grid = max(room_grid,vec2(0.0001));
	vec2 cells = (project ? projected : UV)*grid + room_offset;
	vec2 dx = dFdx(cells);
	vec2 dy = dFdy(cells);
	vec2 pixel = max(abs(dx)+abs(dy),vec2(0.0001));
	vec2 at = fract(cells);
	vec2 edge = min(at,1.0-at);
	vec2 opening = smoothstep(vec2(mullion_thickness)-0.5*pixel,vec2(mullion_thickness)+0.5*pixel,edge);
	float frame = 1.0-opening.x*opening.y;
	if (up_sign < 0.0) at.y = 1.0-at.y;
	vec2 id = floor(cells)+vec2(seed_offset,seed_offset*1.7);
	float lit = step(1.0-lit_probability,room_hash(id+vec2(1.3,4.7)));
	float variety = room_hash(id+vec2(9.2,2.1));
	float person = lit*step(1.0-silhouette_probability,room_hash(id+vec2(5.4,8.9)));
	float seat = room_hash(id+vec2(3.1,7.6));
	float cosine = clamp(dot(n,VIEW),0.0,1.0);
	vec2 sight = vec2(dot(right,VIEW),up_sign*dot(upward,VIEW))/max(cosine,0.001);
	if (project) sight.x *= grid.x/grid.y;
	float footprint = max(pixel.x,pixel.y);
	vec4 box = vtx_room_box(at,sight,0.5*room_depth,footprint,person,seat);
	vec2 atlas = vec2(8.0,7.0);
	vec2 tile = floor(vec2(variety,seat)*atlas);
	vec2 uv = (tile+0.075+0.85*vec2(box.x,1.0-box.y))/atlas;
	vec3 photo = textureGrad(offices,uv,dx*0.85/atlas,dy*0.85/atlas).rgb;
	float transmission = 0.95742*(1.0-pow(1.0-cosine,5.0));
	float power = mix(0.06,mix(0.65,1.15,variety),lit);
	float energy = mix(power*vtx_room_luma(box,photo),0.116*lit_probability,smoothstep(0.19,0.58,footprint));
	ALBEDO = mix(vec3(0.015,0.022,0.032),mullion_albedo,frame);
	METALLIC = mix(0.0,0.82,frame);
	ROUGHNESS = mix(glass_roughness,0.42,frame);
	SPECULAR = mix(0.516,0.55,frame);
	EMISSION = warm_light_color*energy*emission_energy*transmission*(1.0-frame);
}
