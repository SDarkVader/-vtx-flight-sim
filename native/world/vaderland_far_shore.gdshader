shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#include "res://world/vtx_palette.gdshaderinc"
#include "res://world/vaderland_haze.gdshaderinc"
uniform float night_amount = 0.65;
varying vec3 site;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX,1.0)).xyz;
}

void fragment() {
	vec3 delta = site - CAMERA_POSITION_WORLD;
	float range_m = max(1.0,length(delta));
	vec3 ray = delta/range_m;
	vec3 horizon = vtx_below_horizon(vec3(ray.x,0.0,ray.z),night_amount);
	float wet = smoothstep(1.3,8.0,air_density);
	float column = vtx_column(site.y, CAMERA_POSITION_WORLD.y, 0.0, 1780.0);
	float extinction = 1.0 - exp(-range_m*.000052*column*(1.0+wet));
	float shoulder = smoothstep(750.0,3400.0,site.y);
	vec3 base = mix(vec3(.054,.091,.144),vec3(.008,.012,.024),night_amount);
	float far_slope = step(.5,UV.x)*(1.0-step(1.5,UV.x));
	vec3 rock = base*(.74+.22*UV.y+.21*shoulder);
	// The silhouette is beyond the playable relief. Keep air between the
	// two even from above the layer and dissolve the foot into sea mist.
	float high_eye = smoothstep(800.,4200.,CAMERA_POSITION_WORLD.y);
	float low_bank = 1.-smoothstep(60.,860.,site.y);
	float air = .29+.33*extinction+.17*far_slope+.16*high_eye+.14*low_bank+.12*wet;
	if (UV.x>1.5) air = .50*extinction+.14*wet;
	vec3 land = mix(rock,horizon,clamp(air,.0,.94));
	// Integrate lit floors into small clusters. Fade their variation before
	// they become sub-pixel, preserving the energy of distant window light.
	float floors = site.y*.0785;
	float avg = smoothstep(.13,.54,fwidth(floors));
	float lit = mix(.5+.5*sin(TAU*floors+UV.y*19.7),.5,avg);
	float line = 0.0;
	if (UV.x>2.5 && UV.x<3.5) {
		line = .29+.035*cos(site.x*.012);
	} else if (UV.x>3.5 && UV.x<4.5) {
		line = (.024+.21*UV.y*UV.y)*lit;
	}
	float reach = smoothstep(.18,.88,night_amount) * exp(-.000056*range_m*air_density);
	ALBEDO = land + VTX_WORK_LIGHT * line * reach;
}
