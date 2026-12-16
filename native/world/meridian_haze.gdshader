shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;
#include "res://world/meridian_spill.gdshaderinc"
#include "res://world/vaderland_city_density.gdshaderinc"

uniform sampler2D opaque_depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform sampler2D ground : filter_linear, repeat_disable;
uniform vec3 ground_grid;
uniform float night_amount;
uniform float cloud_fraction;
uniform sampler3D cloud_volume : filter_linear, repeat_enable;
uniform vec2 cloud_drift_m;
varying vec3 world_ray;

void vertex() {
	vec3 ray = (INV_PROJECTION_MATRIX * vec4(VERTEX.xy, 0.5, 1.0)).xyz;
	world_ray = (INV_VIEW_MATRIX * vec4(ray, 0.0)).xyz;
	POSITION = vec4(VERTEX.xy, CLIP_SPACE_FAR + 0.0000001, 1.0);
}

void fragment() {
	// Integrate only the part of the open sight line inside the occupied district.
	// Frames, cockpits and nearby vehicles terminate the ray before any scatter.
	float depth = mix(CLIP_SPACE_FAR, 1.0, textureLod(opaque_depth, SCREEN_UV, 0.0).x);
	vec4 eye = INV_PROJECTION_MATRIX * vec4(SCREEN_UV*2.0-1.0, depth, 1.);
	float limit = min(15000., length(eye.xyz) / max(eye.w, 1e-6));
	vec3 ray = normalize(world_ray);
	vec3 origin = CAMERA_POSITION_WORLD;
	vec3 inv = 1.0 / (mix(vec3(-1.),vec3(1.),step(vec3(0.),ray)) * max(abs(ray),vec3(1e-5)));
	vec3 a = (vec3(-2800.,-3.,-4500.) - origin) * inv;
	vec3 b = (vec3(2800.,290.,-915.) - origin) * inv;
	vec3 lo = min(a,b);
	vec3 hi = max(a,b);
	float first = max(max(lo.x,lo.y),max(lo.z,8.));
	float last = min(min(hi.x,hi.y),min(hi.z,limit));
	float run = clamp(last-first,0.,840.);
	float density = 0.;
	float warmth = 0.;
	vec3 scatter = vec3(0.);
	if (run>0.) {
		// Use the existing weather volume at street scale. A weak vertical
		// component simulates rising thermals. Both motions stop on pause.
		for (int i=0; i<5; i++) {
			vec3 p = origin + ray * (first + run * (float(i)+0.5)*0.2);
			vec2 en = vec2(p.x,-p.z);
			vec2 edge = min(en-vec2(-2800.,915.), vec2(2800.,4500.)-en);
			float cover = smoothstep(0.,180.,min(edge.x,edge.y));
			vec2 uv = ((en-ground_grid.xy)*ground_grid.z+0.5)/vec2(textureSize(ground,0));
			float z = p.y - textureLod(ground,uv,0.).r;
			float lift = cloud_drift_m.x * 0.021;
			float plume = textureLod(cloud_volume,vec3((en-cloud_drift_m*0.19)/620.,(z-lift)/170.),0.).r;
			vec4 city = vtx_city_light_at(en);
			float sources = 0.27+0.73*smoothstep(0.03,0.6,city.a);
			float layer = exp(-max(z,0.)/(32.+31.*plume)) * smoothstep(-8.,2.,z);
			float sample_weight = cover * layer * sources * (0.63+0.81*plume);
			density += sample_weight;
			if (meridian_spill_active && night_amount > 0.0) {
				vec4 watts = textureLod(meridian_spill, spill_uv(en), 3.4);
				scatter += sample_weight * spill_colour(watts, en, cloud_drift_m) * (1. + plume);
			}
			warmth += sample_weight * (0.25+0.75*plume)*smoothstep(0.10,0.68,city.a);
		}
	}
	float twilight = smoothstep(0.1,0.72,night_amount);
	vec3 mist = mix(vec3(0.43,0.55,0.64),vec3(0.076,0.162,0.225),twilight);
	mist *= 1.0-0.56*smoothstep(0.75,1.0,night_amount);
	mist += vec3(.009,.019,.052)*twilight*(warmth/max(density,0.001));
	mist += twilight * scatter * vec3(.55,1.12,1.95) / max(density, .001);
	ALBEDO = mist;
	float tau = (run/5.)*density*mix(0.00050,0.00113,twilight)*(0.82+0.31*cloud_fraction);
	ALPHA = 0.32*(1.-exp(-tau/0.32));
}
