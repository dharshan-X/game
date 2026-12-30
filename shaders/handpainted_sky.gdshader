shader_type sky;

uniform sampler2D cloud_noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 sky_zenith_color : source_color = vec3(0.16, 0.43, 0.76);
uniform vec3 sky_mid_color : source_color = vec3(0.38, 0.68, 0.88);
uniform vec3 sky_horizon_color : source_color = vec3(0.85, 0.91, 0.82);
uniform vec3 ground_color : source_color = vec3(0.24, 0.34, 0.32);
uniform vec3 sun_tint : source_color = vec3(1.0, 0.94, 0.76);
uniform vec3 sun_dir = vec3(0.55, 0.58, -0.60);
uniform float sun_strength = 1.0;
uniform vec3 moon_dir = vec3(-0.55, -0.58, 0.60);
uniform vec3 moon_tint : source_color = vec3(0.76, 0.86, 1.0);
uniform float star_intensity = 0.0;
uniform vec3 cloud_lit_color : source_color = vec3(1.0, 0.98, 0.92);
uniform vec3 cloud_shadow_color : source_color = vec3(0.58, 0.70, 0.84);
uniform float cloud_speed = 0.008;


float star_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}


void sky() {
	vec3 dir = normalize(EYEDIR);
	float up = dir.y;

	vec3 col = mix(sky_horizon_color, sky_mid_color, smoothstep(0.0, 0.28, max(up, 0.0)));
	col = mix(col, sky_zenith_color, smoothstep(0.20, 0.86, max(up, 0.0)));
	if (up < 0.0) {
		col = mix(sky_horizon_color, ground_color, smoothstep(0.0, -0.25, up));
	}

	// Sun disc & warm Mie horizon scatter (safe multiplications, never pow(0.0, y)).
	if (sun_strength > 0.01) {
		vec3 sdir = normalize(sun_dir);
		float sdot = max(dot(dir, sdir), 0.0);
		float s2 = sdot * sdot;
		float s4 = s2 * s2;
		float s8 = s4 * s4;
		float s32 = s8 * s8 * s8 * s8;
		float mie_halo = s4 * 0.18 + s8 * 0.26 + s32 * s8 * 0.42;
		float sun_disc = smoothstep(0.9980, 0.9993, sdot);
		col += sun_tint * (mie_halo + sun_disc * 2.4) * sun_strength;
	}

	// Soft luminous moon + crisp twinkling stars during twilight & night.
	if (star_intensity > 0.01 && up > 0.01) {
		vec3 mdir = normalize(moon_dir);
		float mdot = max(dot(dir, mdir), 0.0);
		float m8 = mdot * mdot;
		m8 = m8 * m8;
		m8 = m8 * m8;
		float moon_halo = m8 * m8 * 0.24;
		float moon_disc = smoothstep(0.9988, 0.9995, mdot);
		col += moon_tint * (moon_halo + moon_disc * 1.45) * star_intensity;

		vec2 star_uv = dir.xz / (up + 0.35) * 85.0;
		vec2 cell = floor(star_uv);
		vec2 f = fract(star_uv) - 0.5;
		float rnd = star_hash(cell);
		if (rnd > 0.962) {
			float dist = length(f);
			float twinkle = 0.65 + 0.35 * sin(TIME * (2.2 + rnd * 4.0) + rnd * 62.8);
			float pt = smoothstep(0.24, 0.04, dist) * twinkle * smoothstep(0.03, 0.22, up);
			col += vec3(0.88, 0.93, 1.0) * pt * star_intensity * 1.15;
		}
	}

	// Fast 2-tap tileable painterly clouds tinted by current time-of-day sun/moon palette.
	if (up > 0.015) {
		vec2 sky_uv = dir.xz / (up + 0.16);
		vec2 drift = vec2(TIME * cloud_speed, TIME * cloud_speed * 0.4);
		vec2 uv_a = sky_uv * 0.14 + drift;
		float base_cloud = texture(cloud_noise_tex, uv_a).r;
		if (base_cloud > 0.30) {
			float detail = texture(cloud_noise_tex, sky_uv * 0.34 - drift * 0.5).r;
			float density = base_cloud * 0.72 + detail * 0.34;
			float horizon_fade = smoothstep(0.02, 0.16, up) * (1.0 - smoothstep(0.55, 0.92, up) * 0.45);
			float cloud_alpha = smoothstep(0.52, 0.65, density) * horizon_fade;
			if (cloud_alpha > 0.001) {
				float lit_sample = texture(cloud_noise_tex, uv_a + vec2(0.015, 0.018)).r;
				float cloud_shade = smoothstep(0.46, 0.68, density + (density - lit_sample) * 2.1);
				float soft_band = mix(cloud_shade, floor(cloud_shade * 3.5) / 3.5, 0.35);
				vec3 c_col = mix(cloud_shadow_color, cloud_lit_color, soft_band);
				col = mix(col, c_col, cloud_alpha * 0.92);
			}
		}
	}

	COLOR = col;
}
