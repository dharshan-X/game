shader_type sky;

uniform vec3 sky_zenith_color : source_color = vec3(0.16, 0.43, 0.76);
uniform vec3 sky_mid_color : source_color = vec3(0.38, 0.68, 0.88);
uniform vec3 sky_horizon_color : source_color = vec3(0.85, 0.91, 0.82);
uniform vec3 ground_color : source_color = vec3(0.30, 0.40, 0.30);
uniform vec3 sun_tint : source_color = vec3(1.0, 0.94, 0.76);
uniform vec3 cloud_lit_color : source_color = vec3(1.0, 0.98, 0.92);
uniform vec3 cloud_shadow_color : source_color = vec3(0.60, 0.72, 0.86);
uniform float cloud_speed = 0.008;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	mat2 rot = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80));
	for (int i = 0; i < 5; i++) {
		v += amp * value_noise(p);
		p = rot * p * 2.04;
		amp *= 0.5;
	}
	return v;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float up = dir.y;

	// Painterly 3-stop atmospheric sky dome gradient
	vec3 col = mix(sky_horizon_color, sky_mid_color, smoothstep(0.0, 0.30, max(up, 0.0)));
	col = mix(col, sky_zenith_color, smoothstep(0.22, 0.88, max(up, 0.0)));

	if (up < 0.0) {
		col = mix(sky_horizon_color, ground_color, smoothstep(0.0, -0.25, up));
	}

	// Sun disc and warm golden atmospheric glow
	if (LIGHT0_ENABLED) {
		float sun_dot = max(dot(dir, normalize(LIGHT0_DIRECTION)), 0.0);
		float mie_halo = pow(sun_dot, 7.0) * 0.28 + pow(sun_dot, 42.0) * 0.35;
		float sun_disc = smoothstep(0.9982, 0.9994, sun_dot);
		col += sun_tint * (mie_halo + sun_disc * 2.2);
	}

	// Stylized hand-painted billowy gouache clouds above horizon
	if (up > 0.015) {
		vec2 sky_uv = dir.xz / (up + 0.16);
		vec2 drift = vec2(TIME * cloud_speed, TIME * cloud_speed * 0.4);
		float base_cloud = fbm(sky_uv * 0.85 + drift);
		float puff_detail = fbm(sky_uv * 2.1 - drift * 0.5);
		float density = base_cloud * 0.72 + puff_detail * 0.34;

		// Sculpt crisp painterly cloud silhouettes + fade smoothly near horizon & zenith
		float horizon_fade = smoothstep(0.02, 0.16, up) * (1.0 - smoothstep(0.55, 0.92, up) * 0.45);
		float cloud_alpha = smoothstep(0.53, 0.65, density) * horizon_fade;

		// Top-vs-bottom gouache cloud shading by sampling slightly toward sun/upward
		float lit_sample = fbm((sky_uv + vec2(0.08, 0.10)) * 0.85 + drift);
		float cloud_shade = smoothstep(0.46, 0.68, density + (density - lit_sample) * 1.8);
		// Quantize subtly into soft gouache brush bands
		float soft_band = mix(cloud_shade, floor(cloud_shade * 3.5) / 3.5, 0.35);
		vec3 c_col = mix(cloud_shadow_color, cloud_lit_color, soft_band);

		col = mix(col, c_col, cloud_alpha * 0.92);
	}

	COLOR = col;
}
