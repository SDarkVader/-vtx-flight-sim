shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back;
#include "res://world/vaderland_photo_sky.gdshaderinc"
varying vec3 pos;
varying vec3 n;
void vertex(){
	pos = (MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	n = normalize(MODEL_NORMAL_MATRIX*NORMAL);
}
void fragment(){
	vec3 view = normalize(CAMERA_POSITION_WORLD-pos);
	float edge = pow(1.-clamp(dot(view,n),0.,1.),3.);
	vec3 bounce = reflect(-view,n);
	vec3 sky = vtx_sample_photo_sky(vec3(bounce.x,-bounce.z,bounce.y));
	bool optic = UV2.x>9.5;
	ALBEDO = optic ? vec3(.051,.165,.22) : vec3(.02,.048,.078);
	ROUGHNESS = .117;
	SPECULAR = .31;
	EMISSION = sky*(.34+.55*edge);
	ALPHA = optic ? .23+.39*edge : .092+.27*edge;
}

