#include "res://world/vtx_palette.gdshaderinc"
uniform sampler2D meridian_spill : hint_default_black, filter_linear_mipmap, repeat_disable;
uniform bool meridian_spill_active = false;

vec2 spill_uv(vec2 en) {
	return (en - vec2(-3648., 480.)) / (4. * vec2(textureSize(meridian_spill, 0)));
}

// Linear irradiance. Local pools and distant returns share the same sources.
// Lobbies vary at street scale as the illuminated air moves past the glass.
vec3 spill_colour(vec4 watts, vec2 en, vec2 wind) {
	float modulation = 0.89 + 0.11 * sin(dot(en - wind * 0.33, vec2(.081,.052)));
	vec3 warm = mix(VTX_WORK_LIGHT, vec3(1.), .10);
	vec3 cool = mix(VTX_SKY_FILL, VTX_LANE_CYAN, .51);
	return warm * (.255 * watts.r + .32 * watts.b * modulation) +
		cool * (.236 * watts.g) + vec3(.036,.054,.089) * watts.a;
}

vec3 pavement_spill(vec3 p, vec3 camera, float night, vec2 wind) {
	if (!meridian_spill_active || night <= 0.) { return vec3(0.); }
	vec2 en = vec2(p.x, -p.z);
	vec2 uv = spill_uv(en);
	if (any(lessThan(uv,vec2(0))) || any(greaterThan(uv,vec2(1)))) { return vec3(0.); }
	float range_m = distance(camera,p);
	float lod = clamp(log2(max(range_m / 2100., 1.)),0.,3.);
	vec4 local = textureLod(meridian_spill, uv, lod);
	vec4 bounce = textureLod(meridian_spill, uv, max(3.,lod));
	return spill_colour(local + .21 * bounce, en, wind) * night * night;
}
