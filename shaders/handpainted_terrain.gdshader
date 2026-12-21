shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D splatmap_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D macro_tex : source_color, filter_linear_mipmap, repeat_disable;

uniform sampler2D grass_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grass_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grass_roughness : filter_linear_mipmap, repeat_enable;
uniform sampler2D grass_height : filter_linear_mipmap, repeat_enable;

uniform sampler2D dirt_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dirt_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dirt_roughness : filter_linear_mipmap, repeat_enable;
uniform sampler2D dirt_height : filter_linear_mipmap, repeat_enable;

uniform sampler2D rock_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_roughness : filter_linear_mipmap, repeat_enable;
uniform sampler2D rock_height : filter_linear_mipmap, repeat_enable;

uniform sampler2D moss_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_roughness : filter_linear_mipmap, repeat_enable;
uniform sampler2D moss_height : filter_linear_mipmap, repeat_enable;

uniform float ground_uv_scale = 0.145;
uniform float rock_triplanar_scale = 0.095;
uniform float height_blend_sharpness = 9.0;
uniform float macro_tint_strength = 0.34;
uniform vec3 shadow_cool_tint : source_color = vec3(0.24, 0.36, 0.48);

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec4 v_color;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_color = COLOR;
}

vec3 sample_dual_scale_albedo(sampler2D tex, vec2 wp) {
	vec2 uv_near = wp * ground_uv_scale;
	// Rotated macro scale breaks up any periodic tiling across open-world vistas
	mat2 rot = mat2(vec2(0.866, -0.5), vec2(0.5, 0.866));
	vec2 uv_far = (rot * wp) * (ground_uv_scale * 0.27);
	return mix(texture(tex, uv_near).rgb, texture(tex, uv_far).rgb, 0.28);
}

void sample_triplanar_rock(
	vec3 wp,
	vec3 wn,
	out vec3 out_alb,
	out vec3 out_nrm,
	out float out_rgh,
	out float out_hgt
) {
	vec3 w = pow(abs(wn), vec3(4.0));
	w /= max(w.x + w.y + w.z, 1e-5);

	vec2 uv_x = wp.zy * rock_triplanar_scale;
	vec2 uv_y = wp.xz * rock_triplanar_scale;
	vec2 uv_z = wp.xy * rock_triplanar_scale;

	out_alb = texture(rock_albedo, uv_x).rgb * w.x
		+ texture(rock_albedo, uv_y).rgb * w.y
		+ texture(rock_albedo, uv_z).rgb * w.z;
	out_nrm = texture(rock_normal, uv_x).rgb * w.x
		+ texture(rock_normal, uv_y).rgb * w.y
		+ texture(rock_normal, uv_z).rgb * w.z;
	out_rgh = texture(rock_roughness, uv_x).r * w.x
		+ texture(rock_roughness, uv_y).r * w.y
		+ texture(rock_roughness, uv_z).r * w.z;
	out_hgt = texture(rock_height, uv_x).r * w.x
		+ texture(rock_height, uv_y).r * w.y
		+ texture(rock_height, uv_z).r * w.z;
}

void fragment() {
	vec4 splat = texture(splatmap_tex, UV);
	vec3 macro_col = texture(macro_tex, UV).rgb;

	vec2 uv_g = v_world_pos.xz * ground_uv_scale;
	vec3 g_alb = sample_dual_scale_albedo(grass_albedo, v_world_pos.xz);
	vec3 g_nrm = texture(grass_normal, uv_g).rgb;
	float g_rgh = texture(grass_roughness, uv_g).r;
	float g_hgt = texture(grass_height, uv_g).r;

	vec2 uv_d = v_world_pos.xz * (ground_uv_scale * 1.15);
	vec3 d_alb = sample_dual_scale_albedo(dirt_albedo, v_world_pos.xz * 1.15);
	vec3 d_nrm = texture(dirt_normal, uv_d).rgb;
	float d_rgh = texture(dirt_roughness, uv_d).r;
	float d_hgt = texture(dirt_height, uv_d).r;

	vec2 uv_m = v_world_pos.xz * (ground_uv_scale * 1.10);
	vec3 m_alb = sample_dual_scale_albedo(moss_albedo, v_world_pos.xz * 1.10);
	vec3 m_nrm = texture(moss_normal, uv_m).rgb;
	float m_rgh = texture(moss_roughness, uv_m).r;
	float m_hgt = texture(moss_height, uv_m).r;

	vec3 r_alb;
	vec3 r_nrm;
	float r_rgh;
	float r_hgt;
	sample_triplanar_rock(v_world_pos, normalize(v_world_normal), r_alb, r_nrm, r_rgh, r_hgt);

	// Crisp height-based splat blending so pebbles & rock ledges emerge cleanly through grass
	vec4 heights = vec4(g_hgt, d_hgt, r_hgt, m_hgt);
	vec4 score = splat * 1.35 + heights * 0.55;
	// Mask out zero-weight layers cleanly
	vec4 active = step(vec4(0.015), splat);
	float max_s = max(max(score.r, score.g), max(score.b, score.a));
	vec4 bw = exp((score - max_s) * height_blend_sharpness) * splat * active;
	bw /= max(bw.r + bw.g + bw.b + bw.a, 1e-5);

	vec3 albedo = g_alb * bw.r + d_alb * bw.g + r_alb * bw.b + m_alb * bw.a;
	vec3 nrm_map = g_nrm * bw.r + d_nrm * bw.g + r_nrm * bw.b + m_nrm * bw.a;
	float rough = g_rgh * bw.r + d_rgh * bw.g + r_rgh * bw.b + m_rgh * bw.a;

	// Apply subtle world-space painterly macro harmony (strongest on grass & moss, lighter on rock/road)
	float macro_mask = macro_tint_strength * (bw.r + bw.a * 0.8 + bw.g * 0.35 + bw.b * 0.25);
	vec3 macro_norm = macro_col / max(0.55, (macro_col.r + macro_col.g + macro_col.b) * 0.3333);
	albedo = mix(albedo, albedo * macro_norm * 1.08, macro_mask);

	// Subtle warm ridge crest highlight from baked convexity (v_color.b)
	albedo *= (0.95 + 0.11 * v_color.b);

	ALBEDO = albedo;
	NORMAL_MAP = nrm_map;
	NORMAL_MAP_DEPTH = 0.85;
	ROUGHNESS = clamp(rough, 0.45, 0.98);
	SPECULAR = 0.18;
	AO = clamp(v_color.r, 0.35, 1.0);
	AO_LIGHT_AFFECT = 0.55;
}

void light() {
	float ndotl = dot(NORMAL, LIGHT);
	// Soft painterly gouache lighting ramp (prevents harsh CG terminators)
	float lit = smoothstep(-0.08, 0.38, ndotl) * ATTENUATION;
	float highlight_band = smoothstep(0.58, 0.88, ndotl) * ATTENUATION * 0.14;
	vec3 sun_energy = LIGHT_COLOR / PI;

	vec3 shaded = mix(shadow_cool_tint * 0.16, vec3(1.0), lit) + vec3(highlight_band);
	DIFFUSE_LIGHT += shaded * sun_energy;
}
