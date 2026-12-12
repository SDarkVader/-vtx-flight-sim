shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, fog_disabled;
#include "res://world/vaderland_photo_sky.gdshaderinc"

varying vec3 site;
varying vec3 plane_normal;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX,1.0)).xyz;
	plane_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec3 n = normalize(plane_normal);
	vec3 eye = normalize(CAMERA_POSITION_WORLD-site);
	vec3 ray = reflect(-eye,n);
	float edge = pow(1.0-clamp(abs(dot(eye,n)),0.0,1.0),3.4);
	vec3 environment = vtx_sample_photo_sky(vec3(ray.x,-ray.z,abs(ray.y)));
	vec3 glass = environment*(0.40+0.43*edge)+vec3(0.024,0.089,0.107)*(1.0-night_amount*0.72);
	ALBEDO = vtx_aerial_haze(glass,site,CAMERA_POSITION_WORLD,night_amount);
	ALPHA = 0.21 + edge*0.56;
}
