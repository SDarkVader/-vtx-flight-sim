shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

#include "res://world/vtx_building_finish.gdshaderinc"
uniform sampler2D offices : source_color, filter_linear_mipmap_anisotropic, repeat_disable;

uniform sampler2D alloy : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D granite : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float night_amount;
varying flat int kind;
varying vec3 enu;
varying vec3 surface_axis;
varying vec3 outward;

void vertex() {
	vec3 p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	enu = vec3(p.x, -p.z, p.y);
	outward = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	surface_axis = abs(outward);
	kind = int(round(COLOR.a * 16.0));
}

// Joint widths are measured on the surface. Filter them out before they
// collapse to subpixel lines, especially on the long repeating bridge webs.
float joint(float coord, float half_width) {
	float w = max(0.001, fwidth(coord));
	float d = abs(fract(coord + 0.5) - 0.5);
	return (1.0 - smoothstep(max(0.0, half_width-w*0.5),half_width+w*0.5,d))
		* min(1.0,2.0*half_width/w) * (1.0 - smoothstep(0.24,0.55,w));
}

void fragment() {
	if (dot(NORMAL,VIEW) < 0.0) NORMAL = -NORMAL;
	vec3 p = enu;
	vec2 uv = surface_axis.y > 0.71 ? p.xy : vec2(surface_axis.z > surface_axis.x ? p.x : p.y, p.z);
	vec3 c = COLOR.rgb;
	float night = smoothstep(0.015, 0.75, night_amount);
	vec3 n = FRONT_FACING ? outward : -outward;
	vec2 slope = vec2(0.0);
	ROUGHNESS = 0.63;
	METALLIC = 0.06;
	if (kind == 0 || kind == 1 || kind == 8) {
		// Cast stone, quarry basalt, bridge shafts.
		vec2 st = kind == 8 ? vec2((p.x + 0.6*p.y)*0.43,p.z*0.12) : uv*0.29;
		vec3 rock = texture(granite,st).rgb;
		float lift = joint(p.z/1.35,0.012) * (1.0-smoothstep(0.24,0.76,surface_axis.y));
		c *= (kind == 1 ? vec3(0.38)+1.45*rock : vec3(0.67)+0.72*rock) * (1.0-lift*0.32);
		if (surface_axis.y < 0.71) {
			float height = kind==8 ? 8.0*UV.y : 2.4*UV.y;
			c *= vtx_cast_panel(uv,height,rock.r,slope);
		}
		if (kind == 8) {
			// Concrete casting marks and staining at the water line.
			c *= 1.0 - 0.32*(1.0-smoothstep(0.0,0.19,UV.y));
			c *= 1.0 - 0.18*joint(uv.x*0.32,0.008);
		}
		ROUGHNESS = 0.87;
	} else if (kind == 2 || kind == 3) {
		vec3 grain = texture(alloy,uv*0.43).rgb;
		float rough;
		float seam;
		vec3 steel = vtx_gunmetal(uv,grain.r,slope,rough,seam);
		c = kind==2 ? steel : c*(0.72+grain*0.81);
		ROUGHNESS = rough;
		METALLIC = kind==2 ? 0.82 : 0.72;
		AO = seam;
		AO_LIGHT_AFFECT = 0.62;
	} else if (kind == 4) {
		c *= 0.56 + texture(asphalt,uv*0.18).rgb*1.44;
		ROUGHNESS = 0.82;
	} else if (kind == 5) {
		// Recessed control-room panes are the only occupied glass here.
		vec2 cell = vec2(floor(UV.x*0.5),step(0.5,surface_axis.x));
		vec2 at = clamp(UV-vec2(cell.x*2.0,0.0),vec2(0.0),vec2(1.0));
		vec3 eye = normalize(CAMERA_POSITION_WORLD-vec3(p.x,p.z,-p.y));
		float cosine = abs(dot(n,eye));
		vec2 ray = vec2(dot(eye,normalize(cross(vec3(0.0,1.0,0.0),n))),eye.y)/max(0.2,cosine);
		float room = fract(dot(cell,vec2(0.6180339,0.327))+0.37);
		float bank = fract(dot(floor(cell/3.0),vec2(0.399,0.431))+0.67);
		float pixel = length(fwidth(UV));
		vec4 box = vtx_room_box(at,ray,0.56,pixel,step(0.67,room),bank);
		vec2 back = box.xy;
		vec2 tile = floor(vec2(room,bank)*8.0);
		vec2 span = vec2(0.107,-0.098);
		vec2 tex = (tile+0.5)*vec2(0.125,0.120)+(back-0.5)*span;
		vec3 scene = textureGrad(offices,tex,dFdx(UV)*span,dFdy(UV)*span).rgb;
		float occupancy = mix(smoothstep(0.26,0.73,bank*0.63+room*0.37),0.47,smoothstep(0.13,0.51,pixel));
		vec3 lamps = VTX_WORK_LIGHT * vtx_room_luma(box,scene);
		EMISSION = lamps*(0.083+1.31*occupancy*(0.27+night))*(1.0-vtx_glass_reflectance(cosine));
		c = vec3(0.004,0.009,0.015);
		METALLIC = 0.0;
		SPECULAR = 0.516;
		ROUGHNESS = 0.25;
	} else if (kind == 6) {
		// RGB encodes lamp radiance divided by four. No new real-time lights.
		EMISSION = c * (0.60 + 3.40*night);
		c *= 0.42;
		ROUGHNESS = 0.32;
	} else if (kind == 9) {
		// A projected wash inside each measured workshop bay. UV is in
		// local metres relative to the matching lamp, not a repeated atlas.
		vec2 lamp = vec2(max(0.0,abs(UV.x)-10.5),UV.y);
		float falloff = clamp(1.0-(dot(lamp,lamp)+60.0)/255.0,0.0,1.0);
		EMISSION = vec3(0.235,0.145,0.077)*falloff*falloff*night;
		c *= 0.56 + texture(asphalt,uv*0.18).rgb*1.44;
		ROUGHNESS = 0.82;
	} else if (kind == 10) {
		vec3 knots = texture(granite,uv*vec2(0.28,0.84)).rgb;
		float rings = 0.057*sin(uv.y*36.0+knots.r*5.0)*(1.0-smoothstep(0.018,0.098,fwidth(uv.y)));
		c *= 0.88+knots.r*0.61+rings;
		ROUGHNESS = 0.73;
		METALLIC = 0.0;
	} else if (kind == 11) {
		c *= 0.62;
		ROUGHNESS = 0.72;
	} else if (kind == 12) {
		c = VTX_AMBER*0.49;
		ROUGHNESS = 0.45;
	} else if (kind == 13) {
		EMISSION = VTX_BEACON*(0.39+1.15*night);
		c = VTX_BEACON*0.074;
	} else if (kind==14 || kind==15) {
		vec3 light_colour = kind==14 ? VTX_WORK_LIGHT : VTX_AMBER;
		EMISSION = light_colour*c.r*(0.60+3.40*night);
		c = light_colour*0.15;
		ROUGHNESS = 0.34;
	} else {
		EMISSION = c * 0.16*night;
	}
	if (kind<=3 || kind==8) {
		vec3 tangent = surface_axis.z>surface_axis.x || surface_axis.y>0.71 ? vec3(1.0,0.0,0.0) : vec3(0.0,0.0,-1.0);
		vec3 up = surface_axis.y>0.71 ? vec3(0.0,0.0,-1.0) : vec3(0.0,1.0,0.0);
		NORMAL = normalize(mat3(VIEW_MATRIX)*(n+tangent*slope.x+up*slope.y));
	}
	ALBEDO = c;
}
