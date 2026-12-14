#include "res://world/vtx_palette.gdshaderinc"

// Same east, north and up projections on a cut block and the hillside.
// Use the full world differential so a vertical face keeps its own mip.
vec3 vtx_mineral(sampler2D source_map, vec3 point, vec3 dx, vec3 dy, vec3 weights, float scale) {
	vec3 p = point * scale;
	vec3 x = dx * scale;
	vec3 y = dy * scale;
	return textureGrad(source_map, -p.zy, -x.zy, -y.zy).rgb * weights.x
		+ textureGrad(source_map, p.xz, x.xz, y.xz).rgb * weights.y
		+ textureGrad(source_map, vec2(p.x, -p.y), vec2(x.x, -x.y), vec2(y.x, -y.y)).rgb * weights.z;
}

// Recover the tangent slope of the blended scans in metres. Relief is
// strictly optical. Limit projected slopes on thin or edge-on triangles.
vec3 vtx_stone_normal(vec3 n, vec3 dx, vec3 dy, float relief_m) {
	vec3 u = cross(dy, n);
	vec3 v = cross(n, dx);
	float area = dot(dx, u);
	vec3 slope = (dFdx(relief_m) * u + dFdy(relief_m) * v) * sign(area);
	slope /= max(abs(area), 0.0000001);
	return normalize(n - slope * inversesqrt(1.0 + 4.8 * dot(slope, slope)));
}

// Skylight follows the survey. In a slot the opposing stone still
// returns diffuse light, with a warmer floor than the open sky.
vec3 vtx_stone_fill(float sky_view, float up) {
	vec3 bounce = vec3(0.204, 0.178, 0.151) * (1.0 - 0.43 * up);
	return VTX_SKY_FILL * (0.138 + 0.36 * sky_view) + bounce * (1.0 - 0.72 * sky_view);
}

// Linear diffuse albedo of the saturated basalt end member. Keep
// absorption separate from visibility, sky response and specular light.
vec3 vtx_wet_basalt(float grain) {
	return mix(vec3(0.040, 0.045, 0.049), vec3(0.083, 0.094, 0.100),
		smoothstep(0.056, 0.294, grain));
}

float vtx_wet_roughness(float grain) {
	return mix(0.25, 0.40, smoothstep(0.058, 0.275, grain));
}

float vtx_stone_ao(float grain, float fissure) {
	float pores = 1.0 - smoothstep(0.06, 0.16, grain);
	return 1.0 - 0.17 * pores - 0.28 * clamp(fissure, 0.0, 1.0);
}

// The unshaded survey materials supply their own light. Use perceptual
// roughness for the width of the normalized GGX highlight, with a
// bounded peak and a grazing sky reflection on the thin water film.
vec3 vtx_wet_sheen(vec3 n, vec3 eye, vec3 sun, vec3 direct, float grain) {
	float rough = vtx_wet_roughness(grain);
	float a2 = rough * rough * rough * rough;
	vec3 h = eye + sun;
	float nh = clamp(dot(n, h) * inversesqrt(max(0.000001, dot(h, h))), 0.0, 1.0);
	float lobe = a2 / (1.0 + nh * nh * (a2 - 1.0));
	float graze = pow(1.0 - clamp(dot(n, eye), 0.0, 1.0), 5.0);
	return VTX_SKY_FILL * (0.009 + 0.050 * graze) * (1.0 - rough)
		+ direct * (0.13 * lobe * lobe);
}
