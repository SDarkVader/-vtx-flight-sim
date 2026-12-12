shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D offices : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D alloy_scan : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D slate_scan : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
#include "res://world/vaderland_photo_sky.gdshaderinc"
#include "res://world/vtx_palette.gdshaderinc"
#include "res://world/vtx_building_finish.gdshaderinc"
#include "res://world/vaderland_cloud_light.gdshaderinc"
#include "res://world/vtx_aggregate.gdshaderinc"

uniform vec3 sun_direction = vec3(-.873,.186,-.451);
uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 block_anchors[8];
uniform vec3 block_dimensions[8];
uniform vec3 block_pigments[8];
uniform float scenery_clock = 0.0;

varying vec3 surface_position;
varying vec3 surface_normal;

void vertex() {
	surface_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	surface_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

float survey_hash(vec2 a) {
	vec3 p = fract(a.xyx * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float service_noise(vec2 a) {
	vec2 i = floor(a);
	vec2 f = fract(a);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(survey_hash(i), survey_hash(i + vec2(1.0, 0.0)), f.x),
		mix(survey_hash(i + vec2(0.0, 1.0)), survey_hash(i + 1.0), f.x), f.y);
}

// Average narrow strips over a pixel at takeoff distances.
float fitting_strip(float coordinate, float half_width, float feather) {
	float pixel = max(fwidth(coordinate), 0.0001);
	float edge = max(feather, pixel * 0.5);
	return (1.0 - smoothstep(half_width - edge, half_width + edge, abs(coordinate)))
		* min(1.0, 2.0 * half_width / pixel);
}

void fragment() {
	int kind = int(floor(UV2.x + 0.5));
	int wall = int(floor(UV2.y + 0.5));
	int block = wall / 4;
	int side = wall % 4;
	vec2 anchor = block_anchors[block];
	vec3 dim = block_dimensions[block];
	vec3 n = normalize(surface_normal);
	vec3 view = normalize(CAMERA_POSITION_WORLD - surface_position);
	vec3 ray = reflect(-view, n);
	vec3 reflected = vtx_sample_photo_sky(vec3(ray.x, -ray.z, ray.y));
	reflected = vtx_cloud_reflection(reflected,surface_position,ray,night_amount);
	float grazing = 1.0 - clamp(dot(n, view), 0.0, 1.0);
	float dusk = smoothstep(0.05, 0.75, night_amount);
	vec2 metal_uv = UV;
	if (kind >= 6) {
		metal_uv = abs(n.y) > 0.7 ? surface_position.xz : vec2(
			abs(n.x) > 0.5 ? -surface_position.z : surface_position.x, surface_position.y);
	}
	float grain = texture(alloy_scan, vec2(metal_uv.x / 2.9, 1.0 - metal_uv.y * 0.22)).r;
	float identity = survey_hash(anchor);
	vec3 graphite = mix(vec3(0.040, 0.061, 0.083), vec3(0.100, 0.123, 0.135), identity);
	// Preserve the tint of each surveyed service block in its alloy finish.
	vec3 pigment = mix(graphite, block_pigments[block] * 0.72, 0.58);
	vec3 cladding = pigment * (0.69 + 0.44 * grain);
	ALBEDO = cladding;
	METALLIC = 0.49;
	ROUGHNESS = 0.53;
	SPECULAR = 0.48;
	EMISSION = reflected * (0.019 + 0.043 * grazing * grazing);

	if (kind >= 6 && kind <= 10) {
		// Surveyed hangar, shore shelters and pickup fittings from airfield.js.
		vec3 p = vec3(surface_position.x, -surface_position.z, surface_position.y);
		float fine = service_noise(p.xy * 0.13 + p.z * 0.05);
		vec3 steel = mix(vec3(0.018, 0.031, 0.049), vec3(0.073, 0.099, 0.14), fine);
		vec3 bronze = vec3(0.32, 0.156, 0.054);
		float from_top = UV.x;
		float height = UV.y;
		ALBEDO = steel;
		if (kind == 6) {
			float along = abs(n.x) > 0.5 ? p.y : p.x;
			float rib = fitting_strip(mod(along + 0.46, 0.92) - 0.46, 0.054, 0.026);
			// Eight bays across the original 46 m shell. Continue seams from
			// the inner walls onto the ceiling without narrowing the aperture.
			float frame = fitting_strip(mod(p.x - 62.0 + 2.875, 5.75) - 2.875, 0.086, 0.046);
			float lap = fitting_strip(mod(p.z + 1.1, 2.2) - 1.1, 0.018, 0.014);
			steel *= vec3(.78,.84,.93) * (.65 + .41 * grain);
			ALBEDO = steel * (0.85 + 0.22 * rib);
			ROUGHNESS = 0.61;
			SPECULAR = 0.24;
			if (n.y > 0.7) {
				// Sealed roof panels above the eight original hangar bays.
				float fold = fitting_strip(mod(p.y - 45.0 + 0.85, 1.7) - 0.85, 0.038, 0.02);
				float edge = min(23.0 - abs(p.x - 85.0), 17.0 - abs(p.y - 45.0));
				ALBEDO = steel * (1.23 - 0.33 * fold - 0.36 * frame);
				ALBEDO = mix(ALBEDO, vec3(0.19, 0.17, 0.134), 1.0 - smoothstep(0.18, 0.28, edge));
			} else if (n.y < -0.7) {
				float offset = mod(p.y - 45.0 + 3.4, 6.8) - 3.4;
				float lamp = fitting_strip(offset, 0.078, 0.042);
				ALBEDO = steel * (0.68 - 0.29 * frame);
				float soffit = smoothstep(15.84, 16.06, p.z);
				EMISSION += VTX_WORK_LIGHT * (lamp + 0.082 * exp(-2.5 * abs(offset))) * soffit;
			} else if (abs(n.y) < 0.7) {
				float footing = 1.0 - smoothstep(0.00, 0.57, p.z);
				float panel = abs(n.z) > 0.7 ? frame : 0.0;
				ALBEDO *= 1.0 - 0.39 * panel - 0.28 * lap - 0.19 * footing;
				float band = fitting_strip(p.z - 0.96, 0.36, 0.04);
				float stripe = along * 0.36 + p.z * 0.42;
				float edge = clamp(fwidth(stripe), 0.01, 0.49);
				float yellow = smoothstep(0.5 - edge, 0.5 + edge, fract(stripe));
				yellow = mix(yellow, 0.5, smoothstep(0.28, 0.8, fwidth(stripe)));
				ALBEDO = mix(ALBEDO, mix(vec3(0.065, 0.068, 0.063), vec3(0.59, 0.39, 0.12), yellow), band);
				if (abs(n.z) > 0.7) {
					float bay = mod(p.x - 62.0, 5.75);
					float rim = min(bay, 5.75 - bay);
					float window = smoothstep(0.35, 0.43, rim) * smoothstep(10.5, 10.6, p.z)
						* (1.0 - smoothstep(13.8, 13.9, p.z));
					float bar = fitting_strip(bay - 2.875, 0.06, 0.025);
					float pane = window * (1.0 - bar);
					ALBEDO = mix(ALBEDO, vec3(0.015, 0.031, 0.048), pane);
					EMISSION += pane * (reflected * 0.125 + vec3(0.114, 0.081, 0.049) * dusk);
					ALBEDO *= 0.65 + 0.35 * smoothstep(0.22, 0.67, rim);
				}
				if (abs(n.x) > 0.7 && abs(p.y - 45.0) < 6.5 && abs(p.z - 16.9) < 0.625) {
					ALBEDO = vec3(0.009, 0.019, 0.030);
				}
			}
			// Hangar frame material identifiers live in the fitting channel.
			if (wall > 0) {
				float join = fitting_strip(mod(UV.y + 1.8,3.6)-1.8,.009,.004);
				ALBEDO = (wall==1 ? vec3(.024,.037,.056) : (wall==2 ?
					vec3(.18,.213,.258) : vec3(.432,.382,.29)))*(.85+.5*grain-.42*join);
				ROUGHNESS = .28 + .24*grain;
				METALLIC = .69;
				EMISSION = reflected*(.024+.119*grazing*grazing);
				if (wall>=4) {
					vec3 lamp_rgb = wall==4 ? VTX_AMBER :
						(wall==5 ? VTX_LANE_CYAN : VTX_WORK_LIGHT);
					ALBEDO = lamp_rgb*.35;
					EMISSION = lamp_rgb * (4.+1.45*dusk);
					METALLIC = 0.0;
				}
			} else {
				float side_wash = max(0.,1.-abs(mod(p.x-62.+2.12,5.75)-2.875)/2.6);
				EMISSION += vec3(.085,.061,.048)*dusk*side_wash*smoothstep(.15,4.,p.z);
			}
		} else if (kind == 7) {
			float rib = fitting_strip(fract(p.x * 0.95 + 0.5) - 0.5, 0.04, 0.03);
			ALBEDO = steel * (1.0 - 0.51 * rib);
			if (n.y < -0.5) {
				float lamp = fitting_strip(abs(p.y + 536.8) - 2.95, 0.049, 0.024);
				ALBEDO = vec3(0.13, 0.088, 0.049) * (0.76 + 0.24 * fine);
				EMISSION += .93 * VTX_WORK_LIGHT * lamp;
			} else if (abs(n.y) < 0.5) {
				EMISSION += .91 * VTX_WORK_LIGHT * fitting_strip(from_top - 0.13, 0.063, 0.033);
			}
		} else if (kind == 8) {
			float collar = 1.0 - smoothstep(0.20, 0.25, from_top);
			float foot = 1.0 - smoothstep(0.66, 0.71, height);
			ALBEDO = mix(steel, bronze, max(collar, 0.79 * foot));
			ROUGHNESS = 0.34;
			EMISSION += reflected * 0.09 + vec3(0.32, 0.17, 0.068) * fitting_strip(height - 0.71, 0.027, 0.011);
		} else if (kind == 9) {
			ALBEDO = mix(steel, vec3(0.033, 0.059, 0.049), 0.63 * (1.0 - smoothstep(7.1, 7.2, p.z)));
		} else {
			float base = 1.0 - smoothstep(0.59, 0.72, height);
			float collar = fitting_strip(from_top - 0.44, 0.063, 0.02);
			ALBEDO = mix(vec3(0.064, 0.077, 0.082), bronze, max(base, collar));
			EMISSION += 1.7 * VTX_WORK_LIGHT * (1.0 - smoothstep(0.32, 0.38, from_top));
			EMISSION += .32 * VTX_WORK_LIGHT * exp(-2.8 * from_top) * dusk;
		}
	} else if (kind == 4) {
		float standing_joints = abs(fract(UV.x / 1.18 + 0.5) - 0.5) * 1.18;
		float pixel = fwidth(UV.x);
		float seam = (1.0 - smoothstep(0.018, 0.038 + pixel, standing_joints))
			* (1.0 - smoothstep(0.15, 0.51, pixel));
		float wide_joins = abs(fract(UV.y / 4.6 + 0.5) - 0.5) * 4.6;
		float lap = 1.0 - smoothstep(0.021, 0.085 + fwidth(UV.y), wide_joins);
		vec2 margins = min(UV, dim.xy - UV);
		float edge = min(margins.x, margins.y);
		float gutter = fitting_strip(edge - 0.72, 0.22, 0.055);
		float rail = fitting_strip(edge - 0.22, 0.105, 0.046);
		float dirt = service_noise(UV * 0.23 + anchor);
		float stains = service_noise(vec2(UV.x * 1.37, UV.y * 0.083) + anchor);
		float edge_shade = smoothstep(0.49, 1.46 + 0.43 * dirt, edge);
		ALBEDO = cladding * (0.94 + 0.22 * dirt - 0.26 * seam - 0.19 * lap);
		ALBEDO *= 0.67 + 0.33 * edge_shade - 0.29 * gutter - 0.12 * stains;
		ALBEDO += vec3(0.15, 0.14, 0.12) * rail;
		// Bonded nonslip aggregate on the sealed deck. Survey coordinates
		// make both halves of each landing face share the same wear field.
		vec2 metres = surface_position.xz;
		float resolved = vtx_resolve(metres);
		vec2 uv = metres/3.17;
		float micro = texture(asphalt_roughness,uv).r;
		float broad = texture(asphalt_roughness,metres/vec2(15.2,5.32)).r;
		float grit = texture(asphalt,uv).r;
		vec2 bump = texture(asphalt_normal,uv).rg*2.-1.;
		vec4 scan = vtx_aggregate(metres,n.y,micro,broad,0.,.94,resolved);
		vec3 finish_normal = normalize(n+vec3(bump.x,0.,-bump.y)*vtx_micro_normal(metres,scan,resolved));
		NORMAL = mat3(VIEW_MATRIX) * finish_normal;
		ALBEDO *= (.65 + 1.41*grit) * scan.w;
		ROUGHNESS = scan.x;
		SPECULAR = mix(.45,.68,scan.y);
		METALLIC = .09;
		EMISSION *= (.34 + .22*edge_shade) + scan.y * grazing;
		// Flush, surveyed load-bearing faces. Keep all rooftop details in
		// the finish so the actual top and the support height remain identical.
		if (n.y>.9) {
			vec2 local = UV - dim.xy*.5;
			float radius = min(dim.x,dim.y)*.324;
			float ring = fitting_strip(length(local)-radius,.13,.039);
			float inset = fitting_strip(length(local)-radius-.49,.042,.018);
			float cut = min(abs(local.x),abs(local.y));
			float tab = (1.-smoothstep(.27,.36,cut))*fitting_strip(length(local)-radius,.51,.04);
			float blades = fitting_strip(abs(local.x) - 1.2,.113,.042)*(1.-smoothstep(1.6,1.72,abs(local.y)));
			float dash = fitting_strip(local.y,.13,.04)*(1.-smoothstep(1.24,1.36,abs(local.x)));
			float cue = max(max(ring,tab),max(blades,dash));
			if (block!=3 && block!=7) {
				float field = min(margins.x,margins.y);
				float panels = fitting_strip(abs(local.y)-dim.y*.23,.115,.03);
				float cross = fitting_strip(mod(local.x+1.83,3.66)-1.83,.075,.024);
				float zone = 1.-smoothstep(.215,.23,abs(local.y)/dim.y);
				ALBEDO *= 1. - zone*.41;
				cue = max(panels,zone*cross)*smoothstep(2.5,3.1,field)*.21;
				inset = 0.;
			}
			float rail_light = fitting_strip(edge-.49,.063,.028)*vtx_dash(UV.x+UV.y+.985,3.125,1.97);
			ALBEDO = mix(ALBEDO,vec3(.79,.75,.66)*vtx_pigment(grit,micro,resolved),cue*.84);
			EMISSION += VTX_AMBER*(rail_light+inset*.54)*(.07+dusk*2.44);
		}
	} else if (kind == 5) {
		// The recessed cornice carries a warm, shielded strip around the cap.
		float top = dim.z - UV.y;
		float gap = smoothstep(0.44, 0.50, top) * (1.0 - smoothstep(0.75, 0.82, top));
		float joint = fitting_strip(mod(UV.x + 1.6, 3.2) - 1.6, 0.022, 0.014);
		float strip = fitting_strip(top - 0.56, 0.053, 0.023);
		ALBEDO = mix(cladding * vec3(1.33, 1.27, 1.12), vec3(0.012, 0.018, 0.024), gap);
		ALBEDO *= 1.0 - 0.45 * joint;
		ROUGHNESS = 0.42;
		EMISSION += .92 * VTX_WORK_LIGHT * strip * (0.12 + 0.88 * dusk);
	} else if (kind == 11) {
		// Inset roof plant. Use a filtered grille and circular guard on top.
		vec2 unit = UV - vec2(0.5);
		float ring = length(unit);
		float cover = 1.0 - smoothstep(0.30, 0.34, ring);
		float grate = fitting_strip(fract(UV.x * 16.0) - 0.5, 0.11, 0.05);
		float rim = fitting_strip(ring - 0.35, 0.023, 0.009);
		float lid = step(0.8, n.y);
		ALBEDO = mix(cladding * 0.47, vec3(0.132, 0.146, 0.151) * (0.84 + 0.24 * grain), lid);
		ALBEDO *= 1.0 - lid * (0.59 * cover + 0.27 * grate * cover - 0.62 * rim);
		ROUGHNESS = 0.59;
		EMISSION *= 0.35;
	} else if (kind >= 12) {
		float edge = pow(grazing,3.0);
		float bevel = 1.0 - smoothstep(0.015,0.087 + fwidth(UV.x),UV.x);
		if (kind == 15) {
			// Separate rolled inspection lights sit behind the shutter skin.
			float spec = vtx_glass_reflectance(dot(n,view));
			float seat = smoothstep(2.55,2.65,UV.y)*(1.0-smoothstep(2.92,3.02,UV.y));
			float falloff = .43+.57*survey_hash(vec2(floor(UV.x*.31),float(wall)));
			ALBEDO = vec3(.005,.012,.018);
			EMISSION = reflected*.056 + VTX_WORK_LIGHT*(1.0-spec)*seat*falloff*(.052+.113*dusk);
			METALLIC = 0.0;
			SPECULAR = .516;
			ROUGHNESS = .232;
		} else if (kind == 16) {
			ALBEDO = vec3(.17,.196,.206)*(.77+.73*grain);
			METALLIC = .79;
			ROUGHNESS = .39+.08*grain;
		} else if (kind == 17) {
			ALBEDO = VTX_AMBER*.54;
			METALLIC = .11;
			ROUGHNESS = .62;
		} else if (kind == 18 || kind == 19) {
			vec3 fitting = kind==18 ? VTX_BEACON : VTX_WORK_LIGHT;
			ALBEDO = fitting*.16;
			EMISSION = fitting*(.16+dusk*(kind==18 ? .71 : .87));
			METALLIC = .035;
			ROUGHNESS = .35;
		} else if (block<=1 && kind!=14) {
			vec2 slope;
			float rough;
			float seam;
			ALBEDO = vtx_gunmetal(metal_uv,grain,slope,rough,seam);
			ALBEDO *= kind==13 ? 0.78 : 1.0;
			vec3 tangent = cross(vec3(0.,1.,0.),n);
			NORMAL = mat3(VIEW_MATRIX)*normalize(n+tangent*slope.x+vec3(0.,slope.y,0.));
			AO = seam;
			AO_LIGHT_AFFECT = .64;
			METALLIC = .82;
			ROUGHNESS = rough;
		} else if (kind == 14) {
			vec3 strip = block<=1 ? VTX_AMBER : (side == 1 || (block == 6 && side == 3)) ?
				VTX_SKY_FILL : VTX_WORK_LIGHT;
			ALBEDO = strip * .44;
			EMISSION = strip * (block<=1 ? .028 + .115*dusk : .19 + dusk * 1.67);
			METALLIC = 0.12;
			ROUGHNESS = 0.29;
		} else {
			float panel = fitting_strip(mod(UV.y+.89,1.78)-.89,.012,.009);
			ALBEDO = (kind == 12 ? vec3(.315,.355,.397) : vec3(.037,.052,.078))
				* (.78+.48*grain) * (1.0-.33*panel+.14*bevel);
			ALBEDO = mix(ALBEDO,pigment,.14);
			METALLIC = .62;
			ROUGHNESS = .34 + .17*grain;
			EMISSION += reflected*(.042+.18*edge) + vec3(.034,.018,.008)*dusk*bevel;
		}
	} else if (kind == 2) {
		float span = side < 2 ? dim.y : dim.x;
		float bays = max(3.,floor(span/(block==0 ? 10.2 : 8.5)+.5));
		float offset = UV.x*bays/span;
		float gate = abs(fract(offset)-.5);
		float frame = smoothstep(.398,.454,gate);
		float rib = fitting_strip(mod(UV.y+.099,.198)-.099,.017,.011);
		float toe = 1.0-smoothstep(.07,.23,UV.y-.6);
		float stripe = fitting_strip(gate-.37,.024,.012)*step(.48,fract(UV.y*1.82+offset*8.));
		ALBEDO = mix(vec3(.117,.14,.155),vec3(.021,.03,.046),frame) *
			(0.71+.56*grain-.42*rib-.20*toe);
		ALBEDO = mix(ALBEDO,vec3(.58,.265,.043),stripe*(1.-smoothstep(1.15,1.57,UV.y)));
		// Grounded foot and restrained spill from the down-facing housing.
		ALBEDO *= 0.57+0.43*smoothstep(.60,1.10,UV.y+grain*.14);
		float wash = exp(-max(0.,dim.z*.65-UV.y)*.65)*(1.0-frame);
		EMISSION += VTX_WORK_LIGHT*wash*dusk*.044;
		ROUGHNESS = .53+.09*rib;
		METALLIC = .76;
	} else {
		// Set one complete photographic cell behind each bay, including at
		// corners. The glass normal follows the real inclination of each pane.
		float span = side < 2 ? dim.y : dim.x;
		float pitch = block==6 ? 2.34 : (block==2 ? 3.48 : 3.05);
		vec2 cell_size = vec2(span/round(span/pitch),block==6 ? 3.76 : 4.38);
		vec2 pane = (UV-vec2(0.,.54))/cell_size;
		vec2 coord = fract(pane);
		vec2 key = floor(pane)+anchor+float(side)*13.;
		float seed = survey_hash(key);
		float suite = survey_hash(floor(key/vec2(2.,1.)));
		vec2 edge = min(coord,1.-coord)*cell_size;
		float upright = fitting_strip(edge.x,.053,.031);
		float beam = fitting_strip(edge.y,.16,.058);
		float crossbar = fitting_strip((coord.y-.775)*cell_size.y,.037,.025);
		float frame = max(max(upright,beam),crossbar);
		float cut = 1.-smoothstep(.04,.23,edge.x);
		float sill = .62+.38*smoothstep(.1,.65,edge.y);
		vec3 axis = normalize(cross(vec3(0.,1.,0.),n));
		vec2 sight = vec2(dot(view,axis),view.y)/max(.04,abs(dot(n,view)));
		sight.x *= cell_size.y/cell_size.x;
		vec4 box = vtx_room_box(coord,sight,.625,length(fwidth(pane)),step(.65,seed),suite);
		vec2 room = box.xy;
		vec2 atlas = vec2(8.,7.);
		vec2 tile = floor(vec2(suite,seed)*atlas);
		vec2 sample_uv = (tile+.054+.892*room)/atlas;
		vec2 photo_scale = vec2(.892,-.892)/atlas;
		vec3 interior = textureGrad(offices,vec2(sample_uv.x,1.-sample_uv.y),
			dFdx(pane)*photo_scale,dFdy(pane)*photo_scale).rgb;
		float busy = mix(.13,1.,smoothstep(.24,.52,suite*.71+seed*.29));
		float cycle = scenery_clock/242.+seed*37.;
		busy *= .88+.12*sin(cycle);
		float fresnel = pow(grazing,3.);
		vec3 glass = mix(vec3(.055,.15,.21),vec3(.135,.19,.265),seed);
		ALBEDO = mix(.16*glass,vec3(.05,.062,.078),frame);
		vec3 desk = VTX_WORK_LIGHT*vtx_room_luma(box,interior);
		EMISSION = (desk*(.24+busy*(.68+1.02*dusk))*(1.-.75*fresnel)
			+reflected*mix(glass*.61,vec3(.34,.404,.46),fresnel)) *
			sill*(1.-.32*cut)*(1.-.92*frame);
		EMISSION += vec3(.041,.022,.012)*dusk*crossbar;
		METALLIC = mix(.15,.62,frame);
		ROUGHNESS = mix(.235,.45,frame);
		SPECULAR = mix(.23,.43,frame);
	}
	ALBEDO *= 1.-.24*vtx_cloud_path(surface_position,sun_direction)*(1.-night_amount);
}
