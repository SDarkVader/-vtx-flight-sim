shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

#include "res://world/vtx_palette.gdshaderinc"

// Everything here is in the surveyed fabrication frame, in metres.
// Retain physical scale along the bend and keep adjoining panels in register.
uniform sampler2D sheet : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grain : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D aggregate : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D detail : filter_linear_mipmap_anisotropic, repeat_enable;
uniform int stock;
uniform vec3 tint;
uniform float evening;
uniform bool formed;

varying vec3 point;
varying vec3 face;


void vertex() {
	point = VERTEX;
	face = NORMAL;

	vec3 grain_dir = abs(NORMAL.x) < .88 ? vec3(1.,0.,0.) : vec3(0.,0.,1.);
	TANGENT = normalize(grain_dir - NORMAL * dot(grain_dir,NORMAL));
	BINORMAL = normalize(cross(NORMAL,TANGENT));
}

void fragment() {
	vec3 p = point;
	vec3 na = abs(normalize(face));
	bool horizontal = na.y > max(na.x,na.z);
	vec2 uv = horizontal ? p.xz : (na.x > na.z ? p.zy : p.xy);
	if (!FRONT_FACING) NORMAL = -NORMAL;
	vec3 base = tint;
	float rough = .44;
	float alloy = .03;
	vec3 lamp = vec3(0.);
	float coat = 0.;
	if (stock == 6 || stock == 7) {
		vec3 w = pow(na,vec3(4.));
		w /= max(dot(w,vec3(1.)),.0001);
		vec3 rock = texture(sheet,p.zy/8.73).rgb*w.x + texture(sheet,p.xz/10.11).rgb*w.y + texture(sheet,p.xy/7.31).rgb*w.z;
		float d = texture(sheet,mat2(vec2(.83,-.56),vec2(.56,.83))*uv/2.7).r;
		base = mix(vec3(.033,.034,.043),vec3(.238,.219,.228),clamp(rock*1.45+d*.41,0.,1.));
		base *= stock == 6 ? 1. : .73;
		rough = .83 - d*.14;
	} else if (stock == 1 || stock == 19) {
		// Poured faces with restrained tie seams and silica.
		float macro = texture(sheet,uv/5.69).r;
		float fine = texture(grain,uv*.91).g;
		vec2 seam = abs(fract((uv+vec2(.4,.0))/vec2(3.45,1.09))-.5)*vec2(3.45,1.09);
		float form = 1.-smoothstep(.003,.01+length(fwidth(uv)),min(seam.x,seam.y));
		base = mix(vec3(.109,.127,.149),vec3(.329,.347,.383),macro*1.75+fine*.26);
		if (stock == 19) base *= 1.22;
		base *= 1. - .22*form;
		NORMAL_MAP = texture(detail,uv*.62).rgb;
		NORMAL_MAP_DEPTH = .26;
		rough = .76 - fine*.16;
	} else if (stock == 8 || stock == 17) {
		bool road = stock == 8;
		float fleck = texture(aggregate,uv/2.8).r;
		float patina = texture(sheet,uv/6.16).g;
		float grit = texture(aggregate,mat2(vec2(.63,-.78),vec2(.78,.63))*uv*.93).r;
		base = (road ? vec3(.115,.126,.14) : vec3(.195,.218,.25)) * (.47 + patina*1.29 + fleck*1.18 + grit*.41);
		rough = (road ? .497 : .336) + .18*(grit-.28) + .115*patina;
		alloy = road ? .03 : .41;
		NORMAL_MAP = texture(detail,uv/2.8).rgb;
		NORMAL_MAP_DEPTH = road ? .235 : .076;
	} else if (stock == 5 || stock == 22 || stock == 12) {
		bool office = stock == 5;
		vec2 pane = vec2(uv.x, -uv.y);
		vec3 room = texture(sheet,pane/(office ? vec2(20.5,22.0) : vec2(9.6,6.8)) + vec2(.06,.83)).rgb;
		if (stock == 12) room = vec3(0.);
		base = vec3(.021,.041,.072) + room*.14;
		lamp = room * (.48+1.18*evening);
		alloy = .43;
		rough = .153;
		coat = .55;
	} else if (stock == 13 || stock == 14 || stock == 15 || stock == 20 || stock == 21) {
		vec3 led = VTX_WORK_LIGHT;
		if (stock == 14) led = VTX_AMBER;
		if (stock == 15) led = VTX_BEACON;
		if (stock == 20) led = VTX_LANE_CYAN;
		if (stock == 21) led = VTX_LANE_VIOLET;
		lamp = led * mix(4.,6.25,evening);
		if (stock == 14 && p.y > 13.) lamp = led*4.;
		base = led * .81;
		rough = .25;
	} else if (stock == 9) {
		rough = .47;
		lamp = vec3(.235,.212,.17);
	} else {
		float brush = texture(grain,uv*vec2(.42,2.7)).g;
		float k = texture(sheet,uv/3.78).g;
		bool dark = stock == 4;
		bool bright = stock == 2;
		if (formed) {
			if (stock == 3) base = vec3(.213,.267,.331);
			if (bright) base = vec3(.56,.621,.7);
			if (dark) base = vec3(.048,.055,.071);
			base *= .90 + .19*k + .24*brush;
			alloy = dark ? .81 : (bright ? .77 : .78);
			rough = (bright ? .265 : (dark ? .43 : .332)) + .123*(brush-.2) + .049*k;
			ANISOTROPY = bright ? .46 : .29;
			ANISOTROPY_FLOW = vec2(1.,0.);
			coat = bright ? .33 : .084;
		} else {
			base *= .66+ .56*k + .35*brush;
			alloy = .57;
			rough = .36;
		}
		if (stock == 10) {
			alloy = .17;
			rough = .29 + .08*brush;
			base = vec3(.88,.242,.023)*(.88+.25*k);
		}
	}
	ALBEDO = base;
	METALLIC = alloy;
	ROUGHNESS = clamp(rough,.1,.95);
	CLEARCOAT = coat;
	CLEARCOAT_ROUGHNESS = .21;
	EMISSION = lamp;
}
