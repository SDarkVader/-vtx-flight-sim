shader_type sky;
render_mode disable_fog;

#include "res://world/vaderland_photo_sky.gdshaderinc"

uniform bool meridian_detail = false;
uniform vec3 solar_direction = vec3(-0.873, 0.186, -0.451);
uniform float weather_cover : hint_range(0.0, 1.0) = 0.46;

void sky() {
	// Sky maps use east, north, up. The light vector is already in Godot space.
	vec3 ray = normalize(vec3(EYEDIR.x, -EYEDIR.z, EYEDIR.y));
	vec3 dip = vtx_below_horizon(EYEDIR, night_amount);
	vec3 sky = vtx_sample_photo_sky(ray);
	float low = exp(-max(ray.z, 0.0) * 4.3);
	float day = 1.0 - smoothstep(0.22, 0.64, night_amount);
	float closed = smoothstep(0.53, 0.96, weather_cover);
	vec3 blue = mix(vec3(0.039, 0.145, 0.359), vec3(0.345, 0.471, 0.613), low);
	sky = mix(sky, blue, day * (0.28 + 0.27 * low));

	// Scatter toward the same sun that lights the bank. The moving foreground
	// then eclipses this glow without rebuilding a cubemap on every frame.
	float alignment = clamp(dot(EYEDIR, solar_direction), 0.0, 1.0);
	float aureole = 0.16 * pow(alignment, 7.0) + 0.29 * pow(alignment, 58.0);
	aureole += (1.0-smoothstep(0.0,0.28,night_amount)) * (0.36*pow(alignment,132.0) + 3.8*smoothstep(0.99976,0.999987,alignment));
	vec3 warm = mix(vec3(1.0, 0.81, 0.56), vec3(1.0, 0.405, 0.155),
		smoothstep(0.02, 0.45, night_amount));
	sky += aureole * warm * (1.0 - closed) * (1.0 - night_amount);
	vec3 veil_tint = mix(vec3(0.18, 0.259, 0.345), vec3(0.014, 0.023, 0.044), night_amount);
	float veil = smoothstep(1.3, 10.0, air_density) * (0.36 + 0.61 * low);
	sky = mix(sky, veil_tint, max(veil, closed * (0.46 + 0.25 * low)));
	if (meridian_detail && blue_hour) {
		float light = dot(sky, vec3(0.2126, 0.7152, 0.0722));
		vec3 dusk = vec3(0.44, 1.00, 1.22) * light + vec3(0.008, 0.021, 0.023) * low;
		sky = mix(sky, dusk, 0.84 - 0.52 * vtx_twilight_west(ray));
	}
	COLOR = mix(sky, dip, smoothstep(-0.015, 0.040, -ray.z));
}
