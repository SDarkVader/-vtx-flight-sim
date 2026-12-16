shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, fog_disabled;

#include "res://world/vtx_palette.gdshaderinc"
#include "res://world/vtx_aggregate.gdshaderinc"

#include "res://world/vaderland_haze.gdshaderinc"
#include "res://world/vaderland_cloud_light.gdshaderinc"

#include "res://world/vaderland_airside.gdshaderinc"

uniform vec3 sun_direction = vec3(-0.873, 0.186, -0.451);
uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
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

// Keep the texture's local contrast as the 5.34 m scan recedes. Both taps
// follow the projected pixel footprint, including along shallow sight lines.
float runway_grain(vec2 uv, float aggregate, float resolved) {
	float local_mean = textureGrad(asphalt, uv, dFdx(uv) * 6.0, dFdy(uv) * 6.0).r;
	return resolved * clamp((aggregate - local_mean) / max(0.035, local_mean), -0.62, 0.62);
}

vec3 reflected_sky(vec3 ray, float blur) {
	vec2 uv = vec2(atan(-ray.z, ray.x) / TAU, 1.0 - clamp(asin(clamp(ray.y,0.0,1.0)) * 0.63662, 0.001, 0.999));
	vec2 dx = dFdx(uv), dy = dFdy(uv);
	dx.x -= round(dx.x);
	dy.x -= round(dy.x);
	if (blur > 0.0) {
		// Avoid a hard mirror of the horizon and wrapping the sky at grazing angles.
		float radius = min(0.24, sqrt(blur * blur + max(dot(dx, dx), dot(dy, dy))));
		dx = vec2(radius, 0.0);
		dy = vec2(0.0, radius);
		uv.y = clamp(uv.y, radius * 2.0, 1.0 - radius * 2.0);
	}
	return mix(textureGrad(sky_day,uv,dx,dy).rgb, textureGrad(sky_night,uv,dx,dy).rgb, night_amount);
}

void fragment() {
	vec2 xy = vec2(site.x, -site.z);
	float kind = round(COLOR.r * 3.0);
	bool concrete = kind == 1.0;
	bool runway = kind == 2.0;
	bool flags = kind == 3.0;
	vec2 oblique = mat2(vec2(0.922,-0.388), vec2(0.388,0.922)) * xy;
	vec2 pixel = fwidth(xy);
	float resolved = 1.0 - smoothstep(0.045, 0.55, max(pixel.x, pixel.y));
	// Paint is a separate, shared layer. Limit wear to the 30 m survey strip.
	bool strip_paint = paint && abs(xy.y - runway_datum.z) <= 15.0 &&
		xy.x >= runway_datum.x && xy.x <= runway_datum.y;
	vec2 asphalt_uv = oblique / 5.34;
	if ((runway && !paint) || strip_paint) {
		asphalt_uv.y = -asphalt_uv.y;
	}
	float aggregate = texture(asphalt, asphalt_uv).r;
	float micro = texture(asphalt_roughness, asphalt_uv).r;
	vec2 apron_uv = oblique / 17.8;
	vec2 strip_uv = (xy - runway_datum.xz) / vec2(29.2, 3.48);
	float broad = texture(asphalt_roughness, ((!paint && runway) || strip_paint) ? strip_uv : apron_uv).r;
	float track = (abs(xy.y-runway_datum.z)-3.8)*.39;
	float rubber = .57 + .43*weather(vec2(xy.x*.058,xy.y*.43));
	float trail = ((!paint && runway) || strip_paint) ? exp(-track*track)*rubber : .0;
	vec4 scan = vtx_aggregate(site.xz,1.,micro,broad,trail,.95,resolved);
	vec3 normal = vec3(0.,1.,0.);
	vec3 view = normalize(CAMERA_POSITION_WORLD-site);
	vec3 color;
	if (paint) {
		float pigment = vtx_pigment(aggregate,micro,resolved);
		color = COLOR.rgb * pigment * mix(1.,.48,night_amount) * mix(1.,scan.w,.24);
		if (strip_paint) {
			float grain = runway_grain(asphalt_uv, aggregate, resolved);
			float wear = weather(xy * vec2(0.62, 3.2)) * resolved;
			color *= clamp(0.95 + grain * 0.31 - wear * 0.14, 0.64, 1.0);
		}
	} else {
		float variation = weather(oblique * 0.045 + 0.38);
		float patches = weather(xy * 0.014 + vec2(8.1,13.7));
		float grain = smoothstep(0.05,0.44,aggregate);
		float damp = 0.42 + 0.32 * smoothstep(0.19,0.81,variation);
		float blur = 0.0;
		color = mix(vec3(0.048,0.057,0.062),vec3(0.089,0.092,0.086),patches) *
			(0.78 + 0.39 * grain + 0.16 * variation);
		if (concrete) {
			color = mix(vec3(0.145,0.145,0.132),vec3(0.238,0.223,0.195),patches) *
				(0.85 + 0.22 * grain + 0.14 * variation) * (1.0 - 0.22 * joints(xy,vec2(12.2,9.1),0.027));
			vec2 slab = floor(xy / vec2(12.2,9.1));
			float slab_tone = cell(slab);
			float scuff = weather(oblique * vec2(0.16, 0.65));
			float deposit = 1.0 - smoothstep(0.20, 0.56, patches * 0.45 + variation * 0.29 + scuff * 0.26);
			color *= 0.67 + 0.24 * slab_tone + 0.145 * scuff + 0.18 * runway_grain(asphalt_uv,aggregate,resolved);
			color *= mix(vec3(1.0),vec3(0.64,0.61,0.54),deposit * 0.54);
			// Independent fine aggregate, expansion seals and tyre scuffing.
			// Lateral cuts share the existing slab origins so the pattern
			// cannot creep across the aisle under camera motion.
			float visible = 1. - smoothstep(.033,.18,max(pixel.x,pixel.y));
			float fine = texture(asphalt,oblique*.81+slab_tone*.021).r;
			float raw = texture(slate,xy/4.18).g;
			float seal = joints(xy,vec2(12.2,9.1),.036);
			float wear = weather(vec2(xy.x*.42,xy.y*1.16));
			color *= (.76+.38*raw+.16*wear+.18*slab_tone) * (1.-.55*seal);
			color *= mix(1.,.81+.66*fine+.21*scuff,visible);
			damp *= .78+.38*wear-.16*seal;
		} else if (flags) {
			vec3 stone = texture(slate,oblique / 3.9).rgb;
			color = mix(vec3(0.086,0.099,0.104),vec3(0.197,0.171,0.135),patches);
			color *= (0.78 + 0.58 * clamp(stone*2.15,vec3(0.0),vec3(1.0))) *
				(1.0 - 0.29 * joints(xy,vec2(2.2,1.1),0.018));
			damp += 0.15;
		} else if (runway) {
			// Keep the surveyed wheel paths and touchdown limits. Slight polish
			// continues along the roll, with finer rubber deposits at both ends.
			float from_end = min(xy.x-runway_datum.x,runway_datum.y-xy.x);
			float zone = smoothstep(64.0,210.0,from_end)*(1.0-smoothstep(468.0,1030.0,from_end));
			float grooves = weather(xy * vec2(0.019, 3.2));
			float groove_detail = 1.0 - smoothstep(0.075, 0.32, max(pixel.x * 0.006, pixel.y));
			float wear = trail * (1.0 + (grooves - 0.5) * groove_detail);
			float chips = runway_grain(asphalt_uv, aggregate, resolved);
			color *= (1.0 + 0.62 * chips) * (1.0 - mix(0.12, 0.38, zone) * wear);
			damp *= .62 * (1.10 - .18 * scan.x + .22 * wear);
		}
		vec2 grit = (flags ? texture(slate_normal,oblique/3.9).rg : texture(asphalt_normal,asphalt_uv).rg) * 2.0 - 1.0;
		blur = mix(.002,.013,scan.x) + .005*(1.-resolved);
		damp *= .71 + .91*scan.y;
		float relief_scale = vtx_micro_normal(xy,scan,resolved);
		vec2 slope = mat2(vec2(.922,.388),vec2(-.388,.922)) * vec2(grit.x,runway ? grit.y : -grit.y);
		normal = normalize(vec3(slope.x * relief_scale,1.,-slope.y * relief_scale));
		// Resolve the broad canopy without flickering across the micro facets.
		vec3 reflection = reflect(-view,normalize(mix(vec3(0.,1.,0.),normal,.25)));
		vec3 sky = reflected_sky(reflection, blur);
		sky = vtx_cloud_reflection(sky,site,reflect(-view,vec3(0.,1.,0.)),night_amount);
		float fresnel = 0.03 + 0.97 * pow(1.0-clamp(dot(normal,view),0.0,1.0),5.0);
		color = color * mix(1.,scan.w,.79) + sky * fresnel * damp * (runway ? 0.13 : (flags ? 0.32 : 0.25));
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
			color += 1.1*VTX_WORK_LIGHT*(glints + 0.16 * fill)*damp*(0.11+0.62*night_amount);
		}
		float shade = texture(relief,site.xz/map_span+0.5).r;
		vec2 uv = (xy+vec2(480.0,660.0))/vec2(960.0,800.0);
		float edge = min(min(uv.x,uv.y),min(1.0-uv.x,1.0-uv.y));
		vec2 contact = mix(vec2(1.0),texture(forecourt_light,vec2(uv.x,1.0-uv.y)).rg,smoothstep(0.0,0.025,edge));
		color *= mix(vec3(0.46,0.58,0.83),vec3(1.30,1.10,0.91),shade) *
			mix(vec3(0.45,0.55,0.71),vec3(1.0),contact.x) * mix(0.67,1.0,contact.y) *
			mix(1.0,0.38,night_amount);
	}
	if (!runway && !paint) {
		color = airside_ground(color, xy, sun_direction, night_amount, max(pixel.x,pixel.y), false);
	}
	color *= 1.0 - 0.31 * vtx_cloud_path(site, sun_direction) * (1.0 - night_amount);
	// Receive moving lights and shadows without lighting the atmospheric
	// air path a second time. Keep the authored contrast of strip paint.
	NORMAL = normalize(mat3(VIEW_MATRIX) * normal);
	ROUGHNESS = scan.x;
	// The distant apron already contains the sky reflection and aerial haze.
	// Fade the local specular pass alongside the local diffuse contribution.
	float near_field = 1. - smoothstep(160.,1050.,distance(CAMERA_POSITION_WORLD,site));
	SPECULAR = mix(.45,.68,scan.y) * near_field;
	vec3 aerial = vtx_aerial_haze(color,site,CAMERA_POSITION_WORLD,night_amount);
	float local = near_field * (.52 - .22 * night_amount);
	ALBEDO = aerial * local;
	EMISSION = aerial * (1. - local * .71);
}
