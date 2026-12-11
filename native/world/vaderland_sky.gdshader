shader_type sky;
render_mode disable_fog;

#include "res://world/vaderland_photo_sky.gdshaderinc"

void sky() {
	vec3 ray = normalize(vec3(EYEDIR.x, -EYEDIR.z, EYEDIR.y));
	vec3 ground_air = mix(vec3(0.069, 0.084, 0.101), vec3(0.007, 0.013, 0.03), night_amount);
	COLOR = mix(vtx_sample_photo_sky(ray), ground_air, smoothstep(0.0, 0.16, -ray.z));
}
