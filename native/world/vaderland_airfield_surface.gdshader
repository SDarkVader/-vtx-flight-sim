shader_type spatial;
render_mode unshaded, fog_disabled, shadows_disabled;

#include "res://world/vaderland_haze.gdshaderinc"

uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D slate : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D slate_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D relief : filter_linear_mipmap, repeat_disable;
uniform sampler2D forecourt_light : filter_linear_mipmap, repeat_disable;
uniform vec3 runway_datum;
uniform vec3 canopy_lamps[18];
uniform float night_amount = 0.65;
uniform float map_span = 16000.0;
uniform bool paint = false;
varying vec3 site;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float cell(vec2 p) {
	vec3 h = fract(vec3(p.xyx) * 0.1031);
	h += dot(h, h.yzx + 33.33);
	return fract((h.x + h.y) * h.z);
}

float weather(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(cell(i), cell(i+vec2(1.0,0.0)), f.x),
		mix(cell(i+vec2(0.0,1.0)), cell(i+1.0), f.x), f.y);
}

float joints(vec2 p, vec2 pitch, float width) {
	vec2 delta = abs(fract(p / pitch + 0.5) - 0.5) * pitch;
	vec2 px = max(fwidth(p), vec2(0.001));
	vec2 lo = max(delta - px * 0.5, vec2(-width));
	vec2 hi = min(delta + px * 0.5, vec2(width));
	vec2 cover = clamp((hi-lo)/px, 0.0, 1.0);
	cover = mix(cover, 2.0 * width / pitch, smoothstep(pitch * 0.25, pitch * 0.8, px));
	return 1.0 - (1.0-cover.x)*(1.0-cover.y);
}

vec3 reflected_sky(vec3 ray) {
	vec2 uv = vec2(atan(-ray.z, ray.x) / TAU, 1.0 - clamp(asin(max(0.0,ray.y)) * 0.63662, 0.001, 0.999));
	vec2 dx = dFdx(uv), dy = dFdy(uv);
	dx.x -= round(dx.x);
	dy.x -= round(dy.x);
	return mix(textureGrad(sky_day,uv,dx,dy).rgb, textureGrad(sky_night,uv,dx,dy).rgb, night_amount);
}

void fragment() {
	vec2 xy = vec2(site.x, -site.z);
	float kind = round(COLOR.r * 3.0);
	bool concrete = kind == 1.0;
	bool runway = kind == 2.0;
	bool flags = kind == 3.0;
	vec2 oblique = mat2(vec2(0.922,-0.388), vec2(0.388,0.922)) * xy;
	vec3 color;
	if (paint) {
		float aggregate = texture(asphalt, oblique / 5.34).r;
		color = COLOR.rgb * (0.82 + 0.22 * aggregate) * mix(1.0, 0.48, night_amount);
	} else {
		float variation = weather(oblique * 0.045 + 0.38);
		float patches = weather(xy * 0.014 + vec2(8.1,13.7));
		float aggregate = texture(asphalt,oblique / 5.34).r;
		float grain = smoothstep(0.05,0.44,aggregate);
		float damp = 0.42 + 0.32 * smoothstep(0.19,0.81,variation);
		color = mix(vec3(0.048,0.057,0.062),vec3(0.089,0.092,0.086),patches) *
			(0.78 + 0.39 * grain + 0.16 * variation);
		if (concrete) {
			color = mix(vec3(0.145,0.145,0.132),vec3(0.238,0.223,0.195),patches) *
				(0.85 + 0.22 * grain + 0.14 * variation) * (1.0 - 0.22 * joints(xy,vec2(12.2,9.1),0.027));
		} else if (flags) {
			vec3 stone = texture(slate,oblique / 3.9).rgb;
			color = mix(vec3(0.086,0.099,0.104),vec3(0.197,0.171,0.135),patches);
			color *= (0.78 + 0.58 * clamp(stone*2.15,vec3(0.0),vec3(1.0))) *
				(1.0 - 0.29 * joints(xy,vec2(2.2,1.1),0.018));
			damp += 0.15;
		} else if (runway) {
			float from_end = min(xy.x-runway_datum.x,runway_datum.y-xy.x);
			float zone = smoothstep(64.0,210.0,from_end)*(1.0-smoothstep(468.0,1030.0,from_end));
			float track = (abs(xy.y-runway_datum.z)-3.8)*0.39;
			float rubber = 0.57 + 0.43 * weather(vec2(xy.x*0.058,xy.y*0.43));
			color *= 1.0 - 0.38 * zone * exp(-track*track) * rubber;
			damp *= 0.63;
		}
		vec2 grit = (flags ? texture(slate_normal,oblique/3.9).rg : texture(asphalt_normal,oblique/5.34).rg) * 2.0 - 1.0;
		float relief_scale = runway ? 0.055 : (flags ? 0.11 : 0.079);
		vec3 normal = normalize(vec3(grit.x * relief_scale,1.0,-grit.y * relief_scale));
		vec3 view = normalize(CAMERA_POSITION_WORLD-site);
		vec3 reflection = reflect(-view,normal);
		vec3 sky = reflected_sky(reflection);
		float fresnel = 0.03 + 0.97 * pow(1.0-max(0.0,dot(normal,view)),5.0);
		color = color * (1.0-damp*0.22) + sky * fresnel * damp * (runway ? 0.13 : (flags ? 0.31 : 0.20));
		if (!runway && abs(xy.x)<92.0 && xy.y>-496.0 && xy.y<-349.0) {
			// The 18 authored fittings lie on one transverse, shallow curved rail.
			// Sample its few nearby specular sources along the reflected ray.
			float reach = min(180.0,(10.15-site.y)/max(0.06,reflection.y));
			float reflected_x = site.x + reflection.x * reach;
			float along = clamp((abs(reflected_x)-3.0)/3.35,0.0,8.0);
			float slot = reflected_x < 0.0 ? 8.0-along : 9.0+along;
			int centre = int(round(slot));
			float glints = 0.0;
			for (int i=max(0,centre-2); i<min(18,centre+3); i++) {
				vec3 from_lamp = canopy_lamps[i]-site;
				vec3 light = normalize(from_lamp);
				float glint = pow(clamp(dot(normal,normalize(light+view)),0.0,1.0),flags ? 96.0 : 48.0);
				float weight = 1.0-smoothstep(1.45,2.5,abs(float(i)-slot));
				glints += weight*glint/(1.0+0.036*dot(from_lamp,from_lamp));
			}
			vec3 rail = vec3(clamp(site.x,-29.8,29.8),10.0,400.65)-site;
			float fill = max(0.0,dot(normal,normalize(rail))) / (1.0+dot(rail,rail)*0.037);
			color += vec3(1.1,0.60,0.25)*(glints + 0.16 * fill)*damp*(0.11+0.62*night_amount);
		}
		float shade = texture(relief,site.xz/map_span+0.5).r;
		vec2 uv = (xy+vec2(480.0,660.0))/vec2(960.0,800.0);
		float edge = min(min(uv.x,uv.y),min(1.0-uv.x,1.0-uv.y));
		vec2 contact = mix(vec2(1.0),texture(forecourt_light,vec2(uv.x,1.0-uv.y)).rg,smoothstep(0.0,0.025,edge));
		color *= mix(vec3(0.46,0.58,0.83),vec3(1.30,1.10,0.91),shade) *
			mix(vec3(0.45,0.55,0.71),vec3(1.0),contact.x) * mix(0.67,1.0,contact.y) *
			mix(1.0,0.38,night_amount);
	}
	ALBEDO = vtx_aerial_haze(color,site,CAMERA_POSITION_WORLD,night_amount);
}
