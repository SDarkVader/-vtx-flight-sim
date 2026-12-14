shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

#include "res://world/vaderland_rock.gdshaderinc"

uniform sampler2D alloy : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D granite : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float night_amount = 0.65;
uniform float tide_level = -1000.0;
varying vec3 site;
varying vec3 facing;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX,1.0)).xyz;
	facing = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

float seam(float at, float period, float half_width) {
	float distance_m = abs(fract(at/period+0.5)-0.5) * period;
	float pixel = max(0.002,fwidth(at));
	return (1.0-smoothstep(half_width,half_width+pixel,distance_m)) * min(1.0,2.0*half_width/pixel);
}

void fragment() {
	// The authored palette follows lantern-marina.js. The upright and roof
	// planes share world metres, including the pitched roof sections.
	int kind = int(UV2.x + 0.5);
	vec3 p = vec3(site.x,-site.z,site.y);
	vec3 axis = abs(facing);
	vec2 plane = axis.y > 0.64 ? p.xy : (axis.x>axis.z ? p.yz : p.xz);
	vec2 dx = dFdx(plane);
	vec2 dy = dFdy(plane);
	float dusk = smoothstep(0.05,0.82,night_amount);
	float rough = 0.49;
	float metal = 0.56;
	vec3 base = vec3(0.043,0.081,0.102);
	vec3 light = vec3(0.0);
	if (kind == 13) {
		// Flamed granite slabs and slotted bronze drains along the ridge.
		// The apron and gangway share one continuous metre grid.
		float grit = textureGrad(granite,plane*0.83,dx*0.83,dy*0.83).g;
		float vein = textureGrad(granite,plane*0.20,dx*0.20,dy*0.20).r;
		float joint = max(seam(site.x,1.2,0.009),seam(site.z,0.60,0.009));
		bool quay = site.x < 500.0;
		float run = quay ? site.x : site.z;
		float cross_m = quay ? site.z-538.0 : site.x-999.4;
		float slot = seam(run,0.089,0.019);
		float drain = 1.0-smoothstep(0.072,0.088,abs(abs(cross_m)-1.625));
		float edge = seam(cross_m-1.75,3.5,0.021);
		base = mix(vec3(0.166,0.193,0.187),vec3(0.40,0.36,0.288),smoothstep(0.02,0.59,vein));
		base *= (0.82+0.78*grit)*(1.0-0.48*joint);
		base = mix(base,vec3(0.093,0.106,0.127)*(1.0-0.93*slot),drain);
		base = mix(base,vec3(0.465,0.296,0.164),edge);
		rough = 0.77-0.26*drain;
		metal = 0.035+0.52*drain;
	} else if (kind == 14) {
		float row = seam(site.y,0.034,0.004);
		base = vec3(0.016,0.042,0.062);
		light = vec3(0.038,0.207,0.253)*(0.52+row*0.71);
		rough = 0.25;
		metal = 0.04;
	} else if (kind == 1 || kind == 3 || kind == 11) {
		float aggregate = textureGrad(granite,plane*0.63,dx*0.63,dy*0.63).r;
		if (kind == 1) {
			float joint = max(seam(plane.x,1.8,0.016),seam(plane.y,3.3,0.017));
			base = vec3(0.285,0.264,0.215)*(0.82+0.61*aggregate)*(1.0-0.44*joint);
		} else if (kind == 3) {
			float vein = textureGrad(granite,plane*0.16,dx*0.16,dy*0.16).g;
			base = mix(vec3(0.054,0.076,0.085),vec3(0.225,0.193,0.157),smoothstep(0.08,0.54,vein));
			base *= 0.68 + 0.96*aggregate;
		} else {
			base = vec3(0.20,0.24,0.236)*(0.75+0.56*aggregate)*(1.0-0.28*seam(p.x,0.039,0.006));
		}
		rough = 0.79;
		metal = 0.02;
	} else if (kind == 2) {
		vec2 wood = plane * vec2(0.15,3.6);
		float ribbons = textureGrad(granite,wood,dx*vec2(0.15,3.6),dy*vec2(0.15,3.6)).r;
		base = vec3(0.34,0.18,0.082)*(0.62+0.94*ribbons)*(1.0-0.36*seam(plane.y,0.36,0.009));
		metal = 0.025;
		rough = 0.61;
	} else if (kind == 4 || kind == 5 || kind == 12) {
		vec3 lamp = kind == 5 ? vec3(0.24,1.52,1.68) : vec3(2.76,1.42,0.53);
		if (kind == 12) { lamp = vec3(0.67,0.32,0.069); }
		base = lamp*0.18;
		light = lamp*mix(0.26,1.0,dusk);
		rough = 0.24;
		metal = 0.14;
	} else if (kind == 7) {
		base = vec3(0.021,0.028,0.035)*(1.0-0.33*seam(p.z,0.052,0.007));
		rough = 0.72;
		metal = 0.02;
	} else {
		float plate = textureGrad(alloy,plane*0.32,dx*0.32,dy*0.32).g;
		if (kind == 6) { base = vec3(0.27,0.34,0.355); }
		if (kind == 8) { base = vec3(0.48,0.241,0.083); }
		if (kind == 9) {
			base = mix(vec3(0.052,0.094,0.11),vec3(0.125,0.228,0.24),axis.y);
			base *= 1.0 - 0.24*seam(plane.y,3.4,0.018);
			rough = 0.4;
		}
		if (kind == 10) { base = vec3(0.018,0.046,0.058); }
		base *= clamp(0.68 + 1.1*plate,0.72,1.36);
		rough -= 0.16*plate;
	}
	// Spray on the lower float frames, rubber and basalt walling.
	// The chart water level follows this specific harbour.
	float cavity = 1.0;
	float above = site.y - tide_level;
	if (above < 0.59 && (kind == 0 || kind == 3 || kind == 6 || kind == 7 || kind == 8)) {
		float splash = textureGrad(granite, plane * 0.61, dx * 0.61, dy * 0.61).r;
		float damp = 1.0 - smoothstep(0.046, 0.35, above + 0.29 * (splash - 0.22));
		if (kind == 3) {
			base = mix(base, vtx_wet_basalt(splash), damp);
			cavity = vtx_stone_ao(splash, 1.0 - smoothstep(0.04, 0.12, splash));
		} else {
			base *= mix(vec3(1.0), vec3(0.54, 0.66, 0.68), damp);
		}
		rough = mix(rough, vtx_wet_roughness(splash), damp);
	}
	AO = cavity;
	ALBEDO = base;
	ROUGHNESS = rough;
	METALLIC = metal;
	EMISSION = light;
}
