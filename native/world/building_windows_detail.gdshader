shader_type spatial;
#include "res://world/vtx_building_finish.gdshaderinc"

uniform float night_amount = 0.65;

varying vec3 site;
varying vec3 wall_normal;

float hash_grid(vec2 cell) {
	vec3 p = fract(vec3(cell.xyx) * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wall_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.82;
	if (COLOR.a > 0.20 && abs(wall_normal.y) < 0.32) {
		float glazed = step(0.51, COLOR.a) * (1.0 - step(0.85, COLOR.a));
		float commercial = step(0.85, COLOR.a);
		float longitude = abs(wall_normal.x) > abs(wall_normal.z) ? site.z : site.x;
		vec2 cells = vec2(longitude, site.y) / vec2(3.55 + 0.38 * commercial, 3.25 + 0.55 * glazed + 0.40 * commercial);
		vec2 pixel = fract(cells);
		vec2 footprint = fwidth(cells);
		vec2 edge = clamp(footprint * 0.62, vec2(0.025), vec2(0.26));
		vec2 inset = vec2(0.19 - 0.11 * glazed - 0.09 * commercial, 0.32 - 0.16 * glazed - 0.10 * commercial);
		vec2 opening = smoothstep(inset - edge, inset + edge, pixel)
			* (1.0 - smoothstep(vec2(1.0) - inset - edge, vec2(1.0) - inset + edge, pixel));
		vec2 block = floor(site.xz / 26.0);
		vec2 floor_and_bay = floor(cells);
		float section = hash_grid(floor(floor_and_bay / vec2(3.0, 2.0)) + block);
		float room = hash_grid(floor_and_bay + vec2(21.9, 10.4) + block);
		float region = hash_grid(floor(site.xz / 95.0));
		float occupied = smoothstep(0.40, 0.67, section * 0.72 + room * 0.28 + 0.14 * commercial);
		float detail = 1.0 - smoothstep(0.24, 0.64, max(footprint.x, footprint.y));
		float panes = opening.x * opening.y;
		float ledge = (1.0 - smoothstep(0.035, 0.035 + edge.y, abs(pixel.y - 0.05))) * detail;
		float glass_factor = mix(0.23, 0.65, glazed);
		vec3 sky_glass = mix(vec3(0.075, 0.125, 0.19), vec3(0.21, 0.32, 0.39), region);
		ALBEDO = mix(ALBEDO * (1.0 - 0.23 * ledge), sky_glass, panes * detail * glass_factor);
		ROUGHNESS = mix(ROUGHNESS, 0.49, panes * glazed * detail);
		// An occupied run of rooms shares fixtures, with a small variation
		// in individual lamps. Keep the frame dark beside the lit reveals.
		float office = smoothstep(0.31, 0.69, section * 0.33 + region * 0.47 + glazed * 0.35);
		vec3 room_light = mix(vec3(1.0, 0.57, 0.28), vec3(0.42, 0.81, 1.0), office);
		room_light = mix(room_light, vec3(1.0, 0.86, 0.63), 0.46 * room);
		vec3 eye = normalize(CAMERA_POSITION_WORLD-site);
		float cos_view = abs(dot(eye,wall_normal));
		vec2 sight = vec2(dot(eye,vec3(wall_normal.z,0.0,-wall_normal.x)),eye.y)/max(0.22,cos_view);
		vec2 glass_uv = (pixel-inset)/(1.0-2.0*inset);
		vec4 box = vtx_room_box(glass_uv,sight,0.56,length(footprint),step(0.76,room),section);
		float transmission = 1.0-vtx_glass_reflectance(cos_view);
		float room_depth = (box.w+box.z*0.68)*transmission;
		SPECULAR = mix(0.32,0.516,panes);
		// Fade single panes before they alias and keep a restrained block light at distance.
		float light = mix(0.045 + 0.055 * region + 0.035 * glazed, panes * occupied*room_depth, detail);
		float dusk = mix(1.0, 1.35, min(night_amount / 0.65, 1.0));
		float window_brightness = 1.04*mix(dusk, 1.8, max(0.0, (night_amount - 0.65) / 0.35));
		EMISSION = room_light * light * (1.04 + 0.14 * commercial) * window_brightness;
		vec2 slope;
		float form = vtx_cast_panel(vec2(longitude,site.y),1.0,0.34,slope);
		ALBEDO *= mix(form,1.0,panes);
		float rail = vtx_cut(abs(pixel.y - 0.075), 0.021, max(0.001, footprint.y));
		float ribbon = step(0.5, region) * (1.0 - step(1.0, mod(floor_and_bay.y, 5.0)));
		EMISSION += rail * detail * ribbon * mix(vec3(1.0, 0.62, 0.34), vec3(0.08, 0.87, 1.0), glazed)
			* (0.55 + 1.85 * night_amount);
	}
}
