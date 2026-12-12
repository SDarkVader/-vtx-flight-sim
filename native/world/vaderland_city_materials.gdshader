shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

#include "res://world/vtx_building_finish.gdshaderinc"
#include "res://world/vtx_aggregate.gdshaderinc"

uniform sampler2D colour_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_map : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D finish_map : filter_linear_mipmap_anisotropic, repeat_enable;
uniform int stock = 0;
uniform int lens = 0;
uniform float night_amount = 0.;
uniform vec3 reflectance = vec3(.05,.058,.07);
uniform float metal = 0.;
uniform float rough = .45;
uniform float foot_y = 0.;
uniform float lane_pitch = 0.;
uniform bool along_z = false;

varying vec3 kit;
varying vec3 site;
varying vec2 sheet;

void vertex() {
	kit = VERTEX;
	site = (MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	// Local planes keep millimetre fittings registered through rotation.
	// Use the same face axes as the Blender builder, including underside.
	vec3 axis = abs(NORMAL);
	sheet = axis.y >= max(axis.x,axis.z) ? VERTEX.xz :
		(axis.x >= axis.z ? VERTEX.zy : VERTEX.xy);
}

void fragment() {
	if (lens > 0) {
		vec3 colour = lens == 1 ? VTX_AMBER : (lens == 2 ? VTX_LANE_CYAN :
			(lens == 3 ? VTX_LANE_VIOLET : VTX_BEACON));
		float power = lens == 4 ? 6.8 : (lens == 1 ? 4.15 : 5.15);
		EMISSION = colour*power*mix(.51,1.,smoothstep(.12,.65,night_amount));
		ALBEDO = colour*.24;
		ROUGHNESS = .23;
	} else {
		bool stone = stock == 2 || stock == 3;
		bool road = stock == 6;
		bool paint = stock == 5;
		// Gravel and wetness cross segment seams in world space. For cut
		// stone and rolled steel the fabrication axes follow each part.
		vec2 metres = road ? site.xz : sheet;
		vec2 uv = metres*(stone ? .296 : (road || paint ? .372 : .247));
		vec3 pigment = texture(colour_map,uv).rgb;
		vec2 detail = texture(normal_map,uv).rg*2.-1.;
		float finish = texture(finish_map,uv).r;
		float luma = dot(pigment,vec3(.2126,.7152,.0722));
		float resolved = vtx_resolve(metres);
		METALLIC = metal;
		if (road) {
			// Follow the kit's centre divider and pair of inset tyre paths
			// on each lane. Asphalt wetness never changes physical grip.
			float across = along_z ? kit.x : kit.z;
			float tyre = abs(mod(across,max(.1,lane_pitch))-.5*lane_pitch)-.94;
			float path = lane_pitch > 0. ? exp(-tyre*tyre*8.2) : 0.;
			float broad = texture(finish_map,metres*.056).r;
			vec4 scan = vtx_aggregate(metres,(mat3(INV_VIEW_MATRIX)*NORMAL).y,
				finish,broad,path,.97,resolved);
			ALBEDO = reflectance*clamp(pigment*4.57,vec3(.45),vec3(1.87))*scan.w;
			ROUGHNESS = scan.x;
			SPECULAR = mix(.45,.68,scan.y);
			detail *= vtx_micro_normal(metres,scan,resolved);
		} else {
			// Extract modulation from each linear scan about its measured
			// centre, retaining the alloy and stone values in the ledger.
			float gain = clamp(luma / (stone ? .092 : (paint ? .22 : .067)),.52,1.58);
			float spread = finish - (stone ? .445 : .65);
			float scale = .17 + .42*resolved;
			vec2 crease = vec2(0.);
			ALBEDO = reflectance*mix(1.,gain,.69);
			ROUGHNESS = clamp(rough + spread*.39,.19,.94);
			if (stock == 1) {
				float coat, contact;
				vec3 steel = vtx_gunmetal(metres,finish,crease,coat,contact);
				vec3 tint = steel * (reflectance / vec3(.05,.058,.07));
				ALBEDO = mix(ALBEDO,tint,.54);
				ROUGHNESS = mix(ROUGHNESS,coat,.58);
				AO = contact;
			} else if (stock == 2) {
				float form = vtx_cast_panel(metres,kit.y-foot_y,finish,crease);
				ALBEDO *= mix(1.,form,.64);
				AO = form;
			} else if (stock == 4) {
				// Brushed bronze remains smoother than the adjoining steel.
				scale *= .29;
				ROUGHNESS = clamp(rough+spread*.31,.23,.43);
			} else if (paint) {
				ALBEDO = reflectance*vtx_pigment(pigment.r,finish,resolved);
				ROUGHNESS = rough+.13*(finish-.9);
				scale *= .38;
			}
			detail = detail*scale + crease;
		}
		NORMAL = vtx_deck_normal(VERTEX,metres,NORMAL,clamp(detail,vec2(-.59),vec2(.59)));
	}
}
