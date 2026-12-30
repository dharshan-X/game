shader_type spatial;
// Unshaded painterly anime water: zero PBR light-loop overhead and 100% GL Compatibility safe.
render_mode blend_mix, depth_draw_opaque, cull_back, unshaded;

uniform sampler2D wave_noise_tex : filter_linear_mipmap, repeat_enable;

uniform vec3 shallow_color : source_color = vec3(0.16, 0.74, 0.76);
uniform vec3 mid_color : source_color = vec3(0.08, 0.46, 0.66);
uniform vec3 deep_color : source_color = vec3(0.04, 0.21, 0.44);
uniform vec3 foam_color : source_color = vec3(0.95, 0.98, 1.0);

uniform vec3 sun_dir = vec3(0.55, 0.58, -0.60);
uniform vec3 sun_color : source_color = vec3(1.0, 0.94, 0.82);
uniform float sun_energy = 1.16;
uniform vec3 sky_horizon_color : source_color = vec3(0.83, 0.91, 0.84);
uniform vec3 sky_zenith_color : source_color = vec3(0.15, 0.43, 0.78);
uniform float night_factor = 0.0;

varying vec3 v_world_pos;
varying float v_depth;
varying float v_flow;
varying float v_crest;


void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Vertex COLOR.r stores pre-baked water depth (m); COLOR.g stores river flow weight.
	v_depth = COLOR.r;
	v_flow = COLOR.g;

	float open_w = smoothstep(0.25, 2.2, v_depth);
	float w1 = sin(wp.x * 0.24 + wp.z * 0.17 + TIME * 1.45);
	float w2 = cos(wp.x * 0.15 - wp.z * 0.29 + TIME * 1.12);
	float swell = (w1 * 0.60 + w2 * 0.40) * 0.14 * open_w;
	float ripple = sin(wp.x * 0.85 + wp.z * 0.65 - TIME * 2.4) * 0.025 * smoothstep(0.05, 0.5, v_depth);

	VERTEX.y += swell + ripple;
	v_crest = clamp((w1 + w2) * 0.5, 0.0, 1.0) * open_w;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}


void fragment() {
	vec2 xz = v_world_pos.xz;
	float flow_speed = mix(0.032, 0.085, v_flow);
	vec2 uv_a = xz * 0.055 + vec2(TIME * flow_speed, TIME * flow_speed * 0.68);
	vec2 uv_b = xz * 0.095 + vec2(-TIME * flow_speed * 0.72, TIME * flow_speed * 0.95);

	float n_a = texture(wave_noise_tex, uv_a).r;
	float n_b = texture(wave_noise_tex, uv_b).r;
	float n_dx = texture(wave_noise_tex, uv_a + vec2(0.02, 0.0)).r - n_a;
	float n_dz = texture(wave_noise_tex, uv_b + vec2(0.0, 0.02)).r - n_b;
	float wave_h = n_a * 0.55 + n_b * 0.45;

	// Analytical wave surface normal for crisp Fresnel reflection & sparkling sun glint.
	float n_strength = mix(0.55, 1.15, smoothstep(0.3, 2.5, v_depth));
	vec3 w_nrm = normalize(vec3(n_dx * 3.8 * n_strength, 1.0, n_dz * 3.8 * n_strength));
	vec3 view_dir = normalize(CAMERA_POSITION_WORLD - v_world_pos);
	vec3 l_dir = normalize(sun_dir);

	// 1. Depth-absorbed Ghibli water body color (turquoise shallows -> deep sapphire ocean).
	float d_mid = smoothstep(0.15, 1.65, v_depth);
	float d_deep = smoothstep(1.30, 3.80, v_depth);
	vec3 water_col = mix(shallow_color, mid_color, d_mid);
	water_col = mix(water_col, deep_color, d_deep);

	// Subtle sunlit caustics shimmering in shallow turquoise bays & rivers.
	float caustic_mask = (1.0 - smoothstep(0.2, 2.1, v_depth)) * (1.0 - night_factor * 0.75);
	float caust = smoothstep(0.60, 0.78, wave_h);
	water_col += vec3(0.22, 0.34, 0.30) * caust * caustic_mask;

	// Modulate base water brightness gently by current sun/moon illumination.
	float light_scale = mix(0.34, 1.08, clamp(sun_energy * 0.78, 0.0, 1.0));
	vec3 day_tint = mix(vec3(0.62, 0.74, 0.94), sun_color, 1.0 - night_factor * 0.65);
	water_col *= light_scale * mix(vec3(1.0), day_tint, 0.42);

	// 2. Stylized Fresnel sky reflection synced with live DayNightAtmosphere palette.
	float ndv = clamp(dot(w_nrm, view_dir), 0.0, 1.0);
	float one_m = 1.0 - ndv;
	float fresnel = clamp(0.06 + 0.72 * one_m * one_m * one_m, 0.0, 0.82);
	vec3 sky_refl = mix(sky_zenith_color, sky_horizon_color, smoothstep(0.0, 0.78, one_m));
	vec3 col = mix(water_col, sky_refl, fresnel * 0.68);

	// 3. Crisp anime sun / moon sparkle path (safe multiplication, zero pow(0.0, y)).
	vec3 h_vec = normalize(l_dir + view_dir);
	float ndh = max(dot(w_nrm, h_vec), 0.0);
	float s2 = ndh * ndh;
	float s4 = s2 * s2;
	float s16 = s4 * s4;
	float s64 = s16 * s16;
	float broad_glint = s16 * 0.44;
	float sharp_sparkle = smoothstep(0.28, 0.62, s64 * (0.72 + wave_h * 0.85)) * 1.45;
	col += sun_color * (broad_glint + sharp_sparkle) * clamp(sun_energy, 0.35, 1.40);

	// 4. Lapping shoreline foam bands + open-ocean whitecap highlights.
	float lap = sin(v_depth * 9.5 - TIME * 2.5 + wave_h * 5.0) * 0.5 + 0.5;
	float shore_edge = 1.0 - smoothstep(0.02, 0.34, v_depth);
	float shore_ring = (1.0 - smoothstep(0.18, 0.85, v_depth)) * smoothstep(0.56, 0.76, lap * wave_h * 1.45);
	float river_foam = v_flow * smoothstep(0.64, 0.80, wave_h) * 0.55;
	float ocean_crest = smoothstep(0.66, 0.84, wave_h + v_crest * 0.26) * smoothstep(1.2, 3.0, v_depth) * 0.52;
	float foam = clamp(shore_edge * 0.90 + shore_ring * 0.80 + river_foam + ocean_crest, 0.0, 1.0);
	vec3 lit_foam = foam_color * mix(vec3(0.45, 0.56, 0.74), sun_color * 1.02, 1.0 - night_factor * 0.75);
	col = mix(col, lit_foam, foam);

	// Smooth alpha fade right at the wet beach edge so water hugs sand seamlessly.
	float alpha = clamp(mix(0.46, 0.93, smoothstep(0.05, 1.9, v_depth)) + foam * 0.45, 0.0, 0.96);
	alpha *= smoothstep(0.0, 0.08, v_depth + 0.02);

	ALBEDO = col;
	ALPHA = alpha;
}
