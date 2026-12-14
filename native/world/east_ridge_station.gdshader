shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

#include "res://world/vtx_building_finish.gdshaderinc"

// The exported East Ridge materials retain authored linear vertex colours,
// separate alloy and timber/stone finishes and per-group lamp radiance.
uniform bool glazing;
uniform bool alloy;
uniform vec3 room_emission;
uniform float night_amount;
varying vec3 enu;

void vertex() {
	vec3 p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	enu = vec3(p.x, -p.z, p.y);
}

void fragment() {
	if (!FRONT_FACING) NORMAL = -NORMAL;
	vec3 c = COLOR.rgb;
	vec3 wn = mat3(INV_VIEW_MATRIX) * NORMAL;
	vec3 axis = normalize(vec3(wn.z, 0.0, -wn.x) + vec3(0.00001, 0., 0.));
	vec3 horizontal = mat3(VIEW_MATRIX) * axis;
	vec3 up = mat3(VIEW_MATRIX) * vec3(0., 1., 0.);
	vec2 wall = vec2(dot(vec3(enu.x,enu.z,-enu.y),axis),enu.z);
	if (glazing) {
		float facing = abs(dot(NORMAL, VIEW));
		float transmission = 1.0 - vtx_glass_reflectance(facing);
		float lamp = max(room_emission.r,max(room_emission.g,room_emission.b));
		float night = smoothstep(0.015, 0.65, night_amount);
		float pixel = length(fwidth(UV));
		// The short strips above the doors use the same batch as windows.
		float strip = 1.0-step(0.1,UV2.y);
		vec2 sign_uv = vec2(FRONT_FACING ? -1.0 : 1.0, 1.0);
		vec2 sight = vec2(dot(horizontal,VIEW),dot(up,VIEW))*sign_uv/max(facing,0.06);
		vec2 dims = max(UV2,vec2(0.1));
		float seat = fract(dot(c,vec3(4.73,9.2,2.31))+dims.x*0.212);
		vec4 room = vtx_room_box(UV,sight/dims,1.85,pixel,step(0.65,seat)*step(1.25,dims.y),seat);
		float bounce = vtx_room_luma(room,vec3(0.17));
		float frame = min(min(UV.x,1.0-UV.x)*dims.x,min(UV.y,1.0-UV.y)*dims.y);
		float edge = 1.0-smoothstep(0.005,0.033+pixel,frame);
		ALBEDO = mix(vec3(0.022,0.045,0.071),c*0.13,bounce*transmission);
		EMISSION = VTX_WORK_LIGHT * lamp * mix(0.085,1.0,night)
			* mix(2.6*bounce*transmission,1.65,strip);
		ROUGHNESS = 0.15+0.12*edge+0.06*strip;
		SPECULAR = 0.516;
		METALLIC = 0.0;
	} else {
		// alpine-stations.js stores timber and stone in one cladding batch.
		// Timber in this palette has a red/blue difference > 0.04 in linear RGB.
		float wood = step(0.036, c.r - c.b);
		vec3 p = enu;
		float rings = sin(17.9*(p.x+p.y)+sin(p.z*6.0)*0.48)*sin((p.x-p.y)*8.7+p.z*2.3);
		float grain = rings * (1.0-smoothstep(0.018,0.14,length(fwidth(p.xy))));
		float courses = p.z*1.54+0.085*sin((p.x+p.y)*3.1);
		float fw = fwidth(courses);
		float groove = 1.0-smoothstep(0.023+fw*0.42,0.052+fw,abs(fract(courses+0.5)-0.5));
		float clad = 1.0 + wood*grain*0.048 - (1.0-wood)*groove*0.15*(1.0-smoothstep(0.08,0.35,fw));
		if (alloy) {
			vec2 slope;
			float rough;
			float contact;
			vec2 sheet = abs(wn.y)>0.7 ? p.xy : wall;
			ALBEDO = vtx_gunmetal(sheet,0.5+0.38*grain,slope,rough,contact);
			NORMAL = normalize(NORMAL + mat3(VIEW_MATRIX) *
				(abs(wn.y)>0.7 ? vec3(slope.x,0.,-slope.y) : axis*slope.x+vec3(0.,slope.y,0.)));
			ROUGHNESS = rough;
			METALLIC = 0.82;
			AO = contact;
		} else {
			// 165 mm cedar boards. Fade joints independently of the grain.
			float board = wall.x/0.165;
			float seed = fract(sin(mod(floor(board), 1049.0)*17.317)*273.76);
			float x = (fract(board+0.5)-0.5)*0.165;
			float footprint = max(0.00025,0.5*fwidth(wall.x));
			float joint = vtx_cut(abs(x),0.004,footprint);
			float bevel = vtx_cut(abs(abs(x)-0.006),0.003,footprint);
			float clear = 1.0-smoothstep(0.025,0.102,footprint);
			float fiber = sin(371.0*fract(board)*0.165+seed*29.0+1.7*grain)
				*(1.0-smoothstep(0.002,0.014,footprint));
			float timber = 0.83+clear*(0.20*(seed-0.5)+0.052*fiber);
			float shade = 1.0-0.60*joint;
			ALBEDO = c*clad*mix(1.0,timber*shade,wood);
			NORMAL = normalize(NORMAL + horizontal*wood*(sign(x)*bevel*0.48+0.038*fiber));
			ROUGHNESS = mix(0.79+0.09*groove,0.61+0.095*grain+0.14*joint+0.045*fiber,wood);
			METALLIC = 0.025;
			AO = mix(1.0-0.24*groove,shade,wood);
		}
	}
}
