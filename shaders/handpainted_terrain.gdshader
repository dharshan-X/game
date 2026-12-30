shader_type spatial;
render_mode diffuse_lambert_wrap, specular_disabled;

uniform sampler2D macro_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grass_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dirt_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;

uniform float ground_uv_scale = 0.145;
uniform float rock_uv_scale = 0.095;
uniform float macro_uv_scale = 0.0055;
uniform float height_blend_sharpness = 3.2;
uniform float macro_tint_strength = 0.32;
uniform float sea_level = 5.4;
uniform vec3 beach_sand_color : source_color = vec3(0.84, 0.75, 0.54);
uniform vec3 seabed_tint : source_color = vec3(0.32, 0.58, 0.62);

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec4 v_splat;


void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	// Vertex COLOR stores infinite procedural splat weights (R=grass, G=dirt, B=rock, A=moss).
	v_splat = COLOR;
}


void fragment() {
	vec4 splat = v_splat;
	vec2 wp_xz = v_world_pos.xz;
	vec2 uv_g = wp_xz * ground_uv_scale;
	vec4 active = step(vec4(0.02), splat);
	bool multi = (active.r + active.g + active.b + active.a) > 1.5;

	vec3 g_alb = active.r > 0.5 ? texture(grass_albedo, uv_g).rgb : vec3(0.0);
	vec3 d_alb = active.g > 0.5 ? texture(dirt_albedo, uv_g * 1.15).rgb : vec3(0.0);
	vec3 m_alb = active.a > 0.5 ? texture(moss_albedo, uv_g * 1.10).rgb : vec3(0.0);

	vec3 r_alb = vec3(0.0);
	if (active.b > 0.5) {
		vec3 wn = abs(normalize(v_world_normal));
		vec2 uv_r = wp_xz * rock_uv_scale;
		if (wn.x > wn.y && wn.x > wn.z) {
			uv_r = v_world_pos.zy * rock_uv_scale;
		} else if (wn.z > wn.y) {
			uv_r = v_world_pos.xy * rock_uv_scale;
		}
		r_alb = texture(rock_albedo, uv_r).rgb;
	}

	vec3 macro_col = texture(macro_tex, wp_xz * macro_uv_scale).rgb;
	vec4 bw;
	if (multi) {
		// Subtle painterly edge breakup turns 2m vertex-grid trail transitions into organic brushstrokes.
		float edge_break = (macro_col.r - 0.5) * 0.16;
		vec4 lum = vec4(
			dot(g_alb, vec3(0.3, 0.59, 0.11)),
			dot(d_alb, vec3(0.3, 0.59, 0.11)) + edge_break,
			dot(r_alb, vec3(0.3, 0.59, 0.11)) - edge_break * 0.5,
			dot(m_alb, vec3(0.3, 0.59, 0.11))
		);
		vec4 score = splat * 1.35 + lum * 0.36;
		float max_s = max(max(score.r, score.g), max(score.b, score.a));
		bw = exp((score - max_s) * height_blend_sharpness) * splat * active;
		bw /= max(bw.r + bw.g + bw.b + bw.a, 1e-5);
	} else {
		bw = active;
	}

	vec3 albedo = g_alb * bw.r + d_alb * bw.g + r_alb * bw.b + m_alb * bw.a;

	// World-repeating painterly macro variation works seamlessly across infinite coordinates.
	float macro_mask = macro_tint_strength * (bw.r + bw.a * 0.8 + bw.g * 0.35 + bw.b * 0.25);
	vec3 macro_norm = macro_col / max(0.55, (macro_col.r + macro_col.g + macro_col.b) * 0.3333);
	albedo = mix(albedo, albedo * macro_norm * 1.05, macro_mask);

	// Golden coastal beach sand, wet darkened shoreline, and sunlit shallow seabed caustics.
	float rel_y = v_world_pos.y - sea_level;
	float flat_shore = smoothstep(0.66, 0.86, v_world_normal.y);
	float sand_band = (1.0 - smoothstep(0.15, 1.30, rel_y)) * flat_shore * (1.0 - bw.b * 0.8);
	if (sand_band > 0.01) {
		float grain = dot(albedo, vec3(0.3, 0.59, 0.11));
		vec3 sand_col = beach_sand_color * (0.82 + grain * 0.38);
		albedo = mix(albedo, sand_col, sand_band * 0.86);
		// Darken damp sand right along the lapping waterline.
		float wet = 1.0 - smoothstep(-0.15, 0.42, rel_y);
		albedo *= mix(1.0, 0.72, wet * sand_band);
	}
	if (rel_y < 0.0) {
		float under = clamp(-rel_y / 3.0, 0.0, 1.0);
		float caust = sin(wp_xz.x * 1.8 + TIME * 1.5) * sin(wp_xz.y * 1.9 - TIME * 1.2);
		albedo = mix(albedo, albedo * seabed_tint * 1.15, under * 0.65);
		albedo += vec3(0.10, 0.18, 0.16) * smoothstep(0.45, 0.95, caust) * (1.0 - under);
	}

	ALBEDO = albedo;
	ROUGHNESS = 0.94;
}
