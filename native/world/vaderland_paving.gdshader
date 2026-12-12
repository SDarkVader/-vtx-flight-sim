shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

#include "res://world/vtx_palette.gdshaderinc"
#include "res://world/vtx_aggregate.gdshaderinc"
#include "res://world/vaderland_cloud_light.gdshaderinc"

#include "res://world/vaderland_city_density.gdshaderinc"

uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D paving : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sky_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D sky_night : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D avenue_day : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D avenue_night : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 storefronts[8];
uniform int storefront_count;
uniform vec3 iris_bollards[32];
uniform int iris_bollard_count = 0;
uniform vec4 iris_bollard_bounds;
uniform int surface_kind; // 0 street, 1 footway, 2 runway, 3 Night Velocity.
uniform float night_amount = 0.65;
uniform vec3 sun_direction = vec3(-.873,.186,-.451);

varying vec3 site;
varying vec3 normal_site;

void vertex() {
	site = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	normal_site = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

float stripe(float distance_to_line, float half_width) {
	return vtx_line(distance_to_line,half_width);
}

// Route colours are sRGB hex codes packed in a vertex attribute. The colour
// textures already arrive in linear space on Forward+ and Mobile.
vec3 road_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

vec3 photo_color(vec3 c) {
	return OUTPUT_IS_SRGB ? road_linear(c) : c;
}

// Unwrap the panorama seam before deriving the footprint. Even a resolved
// reflection has a finite angular width from the stone or asphalt roughness.
vec3 sample_reflection(sampler2D photo, vec2 uv, float blur) {
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	dx.x -= round(dx.x);
	dy.x -= round(dy.x);
	vec2 dimensions = vec2(textureSize(photo, 0));
	float footprint = max(length(dx * dimensions), length(dy * dimensions));
	float width = max(footprint, dimensions.x * blur);
	float margin = min(0.49, width / dimensions.y);
	uv.y = clamp(uv.y, margin, 1.0 - margin);
	return photo_color(textureLod(photo, uv, log2(max(1.0, width))).rgb);
}

vec3 skyline(vec3 ray, vec3 cloud_ray, float city, float blur) {
	float azimuth = atan(-ray.z, ray.x) / TAU;
	float elevation = asin(clamp(ray.y, -1.0, 1.0)) / PI;
	vec2 sky_uv = vec2(azimuth, 1.0 - clamp(elevation * 2.0, 0.001, 0.999));
	vec2 city_uv = vec2(azimuth + 0.5, 0.5 - elevation);
	vec3 sky = mix(sample_reflection(sky_day, sky_uv, blur), sample_reflection(sky_night, sky_uv, blur), night_amount);
	// A millimetre-scale bump must not sweep a cloud across the ground.
	// Use the geometric reflection ray for the distant weather field.
	sky = vtx_cloud_reflection(sky, site, cloud_ray, night_amount);
	vec3 avenue = mix(sample_reflection(avenue_day, city_uv, blur), sample_reflection(avenue_night, city_uv, blur), night_amount);
	// The panoramas are LDR. Restore the contrast of lit windows after
	// filtering, without treating the whole sky as an emissive surface.
	float luminance = dot(avenue, vec3(0.2126, 0.7152, 0.0722));
	float windows = smoothstep(0.028, 0.17, luminance);
	avenue = max(vec3(0.0), mix(vec3(luminance), avenue, 1.24));
	avenue *= 1.0 + night_amount * (0.12 + 0.78 * windows);
	return mix(sky, avenue, city);
}

// The original Meridian street and Night Velocity wet binder.
vec3 meridian_wet_finish(vec3 tint, vec3 aggregate, float film, float sky_angle,
		vec3 reflected, float roughness) {
	float damp = 0.30 + 0.55 * film;
	vec3 binder = mix(vec3(.038, .041, .044), tint, .34);
	binder *= clamp(.20+aggregate*3.65,vec3(.48),vec3(1.76))*mix(1.04,.56,night_amount);
	binder *= mix(vec3(1.03, 1.00, 0.94), vec3(0.93, 1.00, 1.10), night_amount);
	float fresnel = .027 + .76 * pow(1.0 - clamp(sky_angle, 0.0, 1.0), 4.5);
	return binder * (1.0 - 0.30 * film) + reflected * fresnel * damp * (1.0 - 0.37 * roughness);
}

vec3 storefront_bounce(vec3 ray, float wetness) {
	vec3 light = vec3(0.0);
	if (ray.x > 0.001) {
		for (int i = 0; i < storefront_count; i++) {
			vec3 source = storefronts[i];
			float reach = (source.x - site.x) / ray.x;
			if (reach > 0.0 && reach < 260.0) {
				vec3 hit = site + ray * reach;
				float side = abs(hit.z - source.z);
				float high = hit.y - source.y;
				float panel = exp(-abs(high) * 0.75) * (1.0 - smoothstep(4.5, 16.0, side));
				float jamb = 0.28 + 0.72 * pow(0.5 + 0.5 * cos(hit.z * 2.5), 0.68);
				float lamp = exp(-side * 0.43 - abs(high - 1.5) * 2.1);
				vec3 tint = VTX_WORK_LIGHT * (i % 3 == 1 ? .74 : 1.30);
				light += tint * (panel * jamb * 0.35 + lamp * 0.26)
					* wetness * (0.34 + 1.15 * night_amount) * (1.0 - smoothstep(190.0, 260.0, reach))
					/ (1.0 + 0.0027 * reach);
			}
		}
	}
	return light;
}

vec3 iris_bollard_spill(vec3 pavement_normal) {
	float level = smoothstep(0.025, 0.65, night_amount) * (0.84 + 0.16 * night_amount);
	float spill = 0.0;
	for (int i = 0; i < iris_bollard_count; i++) {
		vec3 delta = iris_bollards[i] - site;
		float distance2 = dot(delta, delta);
		if (distance2 < 81.0) {
			float incidence = max(0.0, dot(pavement_normal, delta) * inversesqrt(max(distance2, 0.000001)));
			float reach = 1.0 - smoothstep(30.25, 81.0, distance2);
			spill += incidence * reach / (5.0 + distance2);
		}
	}
	return VTX_WORK_LIGHT * (0.92 * level * spill);
}

void fragment() {
	vec2 survey = vec2(site.x, -site.z);
	vec3 view = normalize(CAMERA_POSITION_WORLD - site);
	vec3 normal = normalize(normal_site);
	vec3 cloud_ray = reflect(-view, normal);
	float shade = (1.0 - night_amount) * vtx_cloud_path(site, sun_direction);
	float busy = smoothstep(0.09, 0.64, vtx_city_light_at(survey).a);
	vec3 surface;
	float diffuse_share;
	float reflectivity = .10;

	if (surface_kind == 1) {
		// Meridian's photograph already contains three by six staggered
		// flags. A second procedural grid cut straight across their joints.
		vec2 stone_uv = site.xz / vec2(5.4, 5.28);
		vec3 slab = photo_color(texture(paving, stone_uv).rgb);
		float mineral = dot(slab, vec3(0.30, 0.58, 0.12));
		float sheen = smoothstep(0.025, 0.16, mineral);
		float fine = 1.0 - smoothstep(0.028, 0.25, length(fwidth(survey)));
		// Derive a low-amplitude relief in metres from those same slabs.
		vec2 east = dFdx(site.xz);
		vec2 south = dFdy(site.xz);
		float det = east.x * south.y - east.y * south.x;
		vec2 slope = (vec2(south.y, -south.x) * dFdx(mineral) + vec2(-east.y, east.x) * dFdy(mineral))
			* sign(det) / max(abs(det), 0.000001);
		slope = clamp(slope * 0.009, vec2(-0.044), vec2(0.044)) * fine;
		normal = normalize(normal - vec3(slope.x, 0.0, slope.y));
		float grazing = pow(1.0 - clamp(abs(dot(normal, view)), 0.0, 1.0), 3.5);
		vec3 ray = reflect(-view, normal);
		vec3 sky = skyline(ray, cloud_ray, busy * 0.78, mix(0.009, 0.0024, sheen));
		vec3 stone = (slab * 1.25 + vec3(0.009, 0.011, 0.014)) * mix(vec3(1.0), vec3(0.32, 0.36, 0.43), night_amount);
		surface = stone + sky * (0.024 + grazing * (0.14 + 0.26 * sheen));
		if (storefront_count > 0 && abs(survey.y - 2356.0) < 165.0 && abs(survey.x) < 115.0) {
			surface += storefront_bounce(ray, 0.24 + 0.22 * sheen) * (0.12 + 0.47 * grazing);
		}
		diffuse_share = 0.65;
		reflectivity = mix(.12,.44,sheen);
		ROUGHNESS = mix(0.67, 0.39, sheen);
	} else if (COLOR.a < 0.5) {
		// Paint is a separate, opaque ribbon above the road.
		vec2 uv = site.xz / 4.04;
		float grain = photo_color(texture(asphalt, uv).rgb).r;
		float micro = texture(asphalt_roughness, uv).r;
		float wear = texture(asphalt_roughness, site.xz / 17.1).r;
		float resolved = vtx_resolve(site.xz);
		float pigment = vtx_pigment(grain, micro, resolved);
		vec4 scan = vtx_aggregate(site.xz,normal_site.y,micro, wear, 0., .69, resolved);
		vec2 slope = texture(asphalt_normal,uv).rg * 2. - 1.;
		normal = normalize(normal + vec3(slope.x,0.,-slope.y) * vtx_micro_normal(site.xz,scan,resolved));
		vec3 paint = road_linear(COLOR.rgb);
		float retro = pow(1. - clamp(dot(normal, view), .0, 1.), 3.);
		surface = paint * pigment * mix(1., .36, night_amount) * mix(1.,scan.w,.24);
		surface += paint * VTX_SKY_FILL * (.04 + .10 * scan.y) * retro;
		diffuse_share = .40;
		reflectivity = .31 + .12 * scan.y;
		ROUGHNESS = scan.x;
	} else {
		// Meridian road strips carry their finish in vertex alpha. Night
		// Velocity and the fallback runway have dedicated material kinds.
		bool race = surface_kind == 3;
		bool street = surface_kind == 0;
		bool secondary = street && COLOR.a < 0.70;
		bool urban = street && (COLOR.a > 0.90 || (secondary && COLOR.a > 0.60));
		bool mountain = street && COLOR.a>.702 && COLOR.a<.76;
		bool gravel = secondary && COLOR.a<.6;
		bool wet_road = urban || race;
		vec3 tint = race ? vec3(0.047, 0.055, 0.069) : road_linear(COLOR.rgb);
		if (surface_kind == 2) {
			// The fallback runway slab is already tinted numerically.
			tint = COLOR.rgb * 0.41;
		}

		// The two surveyed texture frames from velocity.js. Return the second
		// normal to east/north before blending; source images are top-first.
		vec2 rotated = vec2(dot(survey, vec2(0.79, 0.61)), dot(survey, vec2(-0.61, 0.79)));
		vec2 road_uv = site.xz / 4.04;
		vec2 seams = (rotated / 6.91 + vec2(0.31, 0.47)) * vec2(1.0, -1.0);
		vec2 wear_uv = rotated / 19.6;
		vec3 grain = photo_color(texture(asphalt, road_uv).rgb);
		vec3 stone = photo_color(texture(asphalt, (wear_uv * 0.69 + vec2(0.67, 0.21)) * vec2(1.0, -1.0)).rgb);
		vec2 bump = texture(asphalt_normal, road_uv).rg * 2.0 - 1.0;
		vec2 second = texture(asphalt_normal, seams).rg * 2.0 - 1.0;
		second = vec2(second.x * 0.79 - second.y * 0.61, second.x * 0.61 + second.y * 0.79);
		float rough = mix(texture(asphalt_roughness, road_uv).r, texture(asphalt_roughness, seams).r, 0.43);
		float wear = texture(asphalt_roughness, wear_uv * vec2(1.0, -1.0)).r;
		float resolved = vtx_resolve(survey);
		// Only Night Velocity carries measured lateral metres. Elsewhere
		// the surface scan drives streaks without inventing lane positions.
		float track = abs(mod(abs(UV.x), 6.35) - 3.175) - .93;
		float path = race ? exp(-track * track * 4.8) : 0.;
		float damp = wet_road ? mix(.83, 1.10, busy) : .50;
		vec4 scan = vtx_aggregate(site.xz,normal_site.y,rough, wear, path, damp, resolved);
		float film = scan.y;
		float polish = 1. - scan.z;
		// Sharp aggregate in the foreground, longer wavelengths in the distance.
		// Keep a coherent normal as the fine scan recedes down the carriageway.
		float coarse = gravel ? 1. : (mountain ? .78 : .32);
		float exposure = clamp((.27 - stone.g)*3.1 + .53,0.,1.);
		float binder = (.74 + .26*polish) * (1.-.33*coarse);
		vec3 basalt = clamp(grain*4.3,vec3(.42),vec3(2.14));
		vec3 fleck = clamp(stone*4.1,vec3(.51),vec3(1.74));
		float mosaic = mix(.5,exposure,.89)*resolved;
		bump = mix(bump,second,.20+.46*mosaic) * vtx_micro_normal(survey,scan,resolved);
		bump = clamp(bump,vec2(-.64),vec2(.64));
		normal = normalize(normal + vec3(bump.x, 0.0, -bump.y));
		vec3 ray = reflect(-view, normal);
		float incidence = clamp(dot(view, normal), 0.0, 1.0);
		float district = 1.0 - smoothstep(500.0, 1550.0, distance(survey, vec2(-12.0, 2328.0)));
		float court = smoothstep(2219.0, 2270.0, survey.y) * (1.0 - smoothstep(2425.0, 2480.0, survey.y))
			* (1.0 - smoothstep(33.0, 46.0, abs(survey.x + 21.0)));
		// Keep the reflected windows legible in smooth patches. Pixel
		// footprint still limits sharpness on distant or broken surfaces.
		float blur = mix(.0056, .0014, film) + .003 * (1. - resolved);
		float city = district * (wet_road ? 0.62 + 0.12 * film : 0.30);
		vec3 reflected = skyline(ray, cloud_ray, city, blur);
		if (wet_road) {
			surface = meridian_wet_finish(tint, mix(grain, stone, 0.34), film, incidence, reflected, scan.x);
		} else {
			// landscape.js: dry binder, coarse wear and a satin grazing lobe.
			vec3 base = tint*mix(vec3(1.),basalt,.56+.34*coarse);
			base *= mix(vec3(1.),fleck,.26+.20*coarse);
			base *= mix(vec3(1.0), 0.73 + 0.66 * clamp(stone * 3.6, vec3(0.0), vec3(1.0)), 0.39);
			base *= mix(vec3(0.94, 1.02, 1.13), vec3(0.70, 0.76, 0.90), night_amount);
			float satin = mix(.125,.033,coarse) + .15*(1. - rough)*wear;
			surface = base + reflected * pow(1.0 - incidence, 3.4) * satin;
		}
		if (secondary) {
			vec3 quarry = tint * mix(vec3(1.05,.97,.83),vec3(.52,.53,.59),night_amount);
			surface = mix(quarry*basalt*fleck,surface,gravel ? .57 : .86);
		}
		if (urban) {
			// The occupied frontage adds indirect light. Individual street
			// lamps and their pools remain independent of this field.
			vec3 tone = mix(vec3(0.093, 0.069, 0.049), vec3(0.059, 0.067, 0.075), district);
			surface += tone * night_amount * busy * mix(0.095, 0.035, film);
		}
		diffuse_share = wet_road ? 0.42 : 0.34;
		// Polished faces hold a travelling glint. Fine stone breaks it into
		// short reflections. Paint, runway cues and the authored racing inlays
		// remain independent geometry, with their original contrast.
		surface *= mix(1.,scan.w,.56);
		float chip = smoothstep(.18,.41,grain.g);
		float pore = (1.-chip)*resolved*exposure;
		surface *= 1.-pore*(.24+.16*coarse);
		ROUGHNESS = scan.x;
		reflectivity = mix(.36+.11*binder, .68,film) * (1.-.64*pore);
		if (street) {
			vec3 halfway = normalize(sun_direction+view);
			float lobe = pow(max(0.,dot(halfway,normal)),mix(42.,162.,film));
			float grazing = pow(1.-incidence,2.);
			float catchlight = (.018+.093*film)*(.44+grazing)*lobe;
			surface += vec3(1.,.71,.42)*catchlight*max(.0,sun_direction.y)
				*(1.-night_amount)*(1.-.53*coarse)*(1.-pore);
		}
		if (court > 0.001 && wet_road) {
			surface += storefront_bounce(ray, 0.57 + 0.29 * film) * (court * 0.84);
		}
		if (street && iris_bollard_count > 0 && night_amount > 0.025
				&& all(greaterThanEqual(site.xz, iris_bollard_bounds.xy))
				&& all(lessThanEqual(site.xz, iris_bollard_bounds.zw))) {
			surface += iris_bollard_spill(normal);
		}
		if (race) {
			float u = abs(UV.x);
			float station = UV.y;
			vec3 edge = UV.x > 0.0 ? VTX_LANE_CYAN : VTX_LANE_VIOLET;
			float fade = 1.0 - smoothstep(0.6, 2.3, fwidth(UV.x));
			float lip = stripe(u - 12.90, 0.12);
			float outer = stripe(u - 13.28, 0.045);
			float inlay = stripe(u - 12.53, 0.062);
			float band = exp(-abs(u - 12.85) * 2.6) * (1.0 - rough * 0.53);
			float stud = vtx_dash(station + .37, 12., .74) * stripe(u - 12.79, 0.205);
			float skip = vtx_dash(station + 2.6, 20., 5.2) * (1.0 - smoothstep(1.0, 6.0, fwidth(station)));
			float lane = (stripe(u - 6.35, 0.090) + stripe(u, 0.075)) * skip * vtx_pigment(grain.r,rough,resolved);
			surface = mix(surface, vec3(0.56, 0.58, 0.56) * mix(1.0, 0.38, night_amount), lane * fade * 0.86);
			surface += edge * (lip * mix(0.19, 1.72, night_amount) + inlay * 0.37
				+ band * night_amount * 0.31 + stud * mix(0.22, 1.72, night_amount)) * fade;
			surface += vec3(0.60, 0.66, 0.72) * outer * fade;
		}
	}
	surface *= 1. - .24 * shade;
	// Keep the photographic sky lobe. Local lights use the measured finish.
	SPECULAR = reflectivity;
	NORMAL = normalize((VIEW_MATRIX * vec4(normal, 0.0)).xyz);
	// The authored finish already includes the sky, reflected light and
	// time of day. Keep some response to Godot's lights and cast shadows.
	if (OUTPUT_IS_SRGB) {
		ALBEDO = vec3(0.0);
		EMISSION = mix(surface * 12.92, 1.055 * pow(surface, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), surface));
	} else {
		ALBEDO = surface * diffuse_share;
		EMISSION = surface * (1.0 - diffuse_share * 0.60 * (1.0 - night_amount));
	}
}
