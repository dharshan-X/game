shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D blade_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D terrain_grass_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D terrain_macro_tex : source_color, filter_linear_mipmap, repeat_disable;

uniform float world_size = 240.0;
uniform float ground_uv_scale = 0.145;
uniform vec3 mid_blade_color : source_color = vec3(0.24, 0.50, 0.21);
uniform vec3 tip_sun_color : source_color = vec3(0.50, 0.72, 0.26);
uniform vec3 wind_gust_sheen_color : source_color = vec3(0.74, 0.88, 0.36);

uniform float wind_strength = 0.34;
uniform float wind_speed = 1.85;
uniform vec2 wind_dir = vec2(0.82, 0.57);
uniform float terrain_blend_amount = 0.86;
uniform float subsurface_strength = 0.34;

varying vec3 v_meadow_view_normal;
varying vec4 v_color;
varying float v_gust_wave;
varying vec2 v_world_xz;
varying vec2 v_world_uv;

void vertex() {
	v_color = COLOR;
	vec3 world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_xz = world_pos.xz;
	v_world_uv = clamp((world_pos.xz + vec2(world_size * 0.5)) / world_size, vec2(0.002), vec2(0.998));

	vec2 wdir = normalize(wind_dir);
	float proj = dot(world_pos.xz, wdir);
	float cross_p = dot(world_pos.xz, vec2(-wdir.y, wdir.x));

	float macro_gust = sin(proj * 0.13 - TIME * wind_speed + sin(cross_p * 0.09 + TIME * 0.6) * 1.4);
	float ripple = sin(proj * 0.42 - TIME * (wind_speed * 1.9) + COLOR.g * 6.283);
	v_gust_wave = smoothstep(-0.2, 0.95, macro_gust);

	float bend_weight = COLOR.r;
	float total_bend = (macro_gust * 0.68 + 0.35 + ripple * 0.28) * wind_strength * bend_weight;

	vec3 world_disp = vec3(wdir.x * total_bend, -abs(total_bend) * 0.22 * bend_weight, wdir.y * total_bend);
	vec3 local_disp = (inverse(MODEL_MATRIX) * vec4(world_disp, 0.0)).xyz;
	VERTEX += local_disp;

	v_meadow_view_normal = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	NORMAL = normalize(v_meadow_view_normal);

	float h_frac = clamp(v_color.b, 0.0, 1.0);
	vec3 blade_tex = texture(blade_albedo, UV).rgb;

	// Sample exact underlying world-space hand-painted terrain grass + macro harmony!
	vec3 ground_tex = texture(terrain_grass_albedo, v_world_xz * ground_uv_scale).rgb;
	vec3 macro_col = texture(terrain_macro_tex, v_world_uv).rgb;
	vec3 macro_norm = macro_col / max(0.55, (macro_col.r + macro_col.g + macro_col.b) * 0.3333);
	vec3 exact_ground = mix(ground_tex, ground_tex * macro_norm * 1.08, 0.34);

	// Rich emerald mid-blade rising to warm sunlit gouache tips (never pale chalky yellow)
	vec3 grad_col = mix(mid_blade_color, tip_sun_color, smoothstep(0.28, 1.0, h_frac));
	vec3 painted_blade = mix(grad_col, blade_tex * 0.86, 0.35);
	float hue_jit = (v_color.g - 0.5) * 0.14;
	painted_blade.r *= (1.0 + hue_jit);
	painted_blade.b *= (1.0 - hue_jit * 0.55);
	painted_blade = mix(painted_blade, painted_blade * macro_norm, 0.28);

	// Fuse lower 60% of each blade seamlessly into the exact painted ground texture below!
	float root_weight = (1.0 - smoothstep(0.05, 0.68, h_frac)) * terrain_blend_amount;
	vec3 fused = mix(painted_blade, exact_ground * 0.94, root_weight);

	float sheen = v_gust_wave * smoothstep(0.52, 1.0, h_frac) * 0.18;
	ALBEDO = mix(fused, wind_gust_sheen_color, sheen);
	ROUGHNESS = mix(0.88, 0.66, h_frac);
	SPECULAR = 0.14;
	AO = mix(0.68, 1.0, smoothstep(0.0, 0.55, h_frac));
	AO_LIGHT_AFFECT = 0.45;
}

void light() {
	float ndotl = dot(NORMAL, LIGHT);
	float soft_lit = smoothstep(-0.12, 0.42, ndotl);
	float shadow_atten = mix(0.26, 1.0, ATTENUATION);

	float back_glow = pow(max(dot(-VIEW, LIGHT), 0.0), 3.0) * subsurface_strength * v_color.b * (0.35 + 0.65 * ATTENUATION);

	vec3 sun_e = LIGHT_COLOR / PI;
	DIFFUSE_LIGHT += (vec3(soft_lit * shadow_atten) + vec3(0.68, 0.90, 0.28) * back_glow) * sun_e;
}
