shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D rock_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_roughness : filter_linear_mipmap, repeat_enable;
uniform sampler2D rock_height : filter_linear_mipmap, repeat_enable;

uniform sampler2D moss_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_roughness : filter_linear_mipmap, repeat_enable;
uniform sampler2D moss_height : filter_linear_mipmap, repeat_enable;

uniform float triplanar_scale = 0.32;
uniform float moss_amount = 0.85;
uniform vec3 ridge_highlight_color : source_color = vec3(0.88, 0.84, 0.74);
uniform vec3 shadow_cool_tint : source_color = vec3(0.24, 0.35, 0.48);

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec4 v_color;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_color = COLOR;
}

void fragment() {
	vec3 wn = normalize(v_world_normal);
	vec3 w = pow(abs(wn), vec3(4.0));
	w /= max(w.x + w.y + w.z, 1e-5);

	vec2 uv_x = v_world_pos.zy * triplanar_scale;
	vec2 uv_y = v_world_pos.xz * triplanar_scale;
	vec2 uv_z = v_world_pos.xy * triplanar_scale;

	vec3 r_alb = texture(rock_albedo, uv_x).rgb * w.x + texture(rock_albedo, uv_y).rgb * w.y + texture(rock_albedo, uv_z).rgb * w.z;
	vec3 r_nrm = texture(rock_normal, uv_x).rgb * w.x + texture(rock_normal, uv_y).rgb * w.y + texture(rock_normal, uv_z).rgb * w.z;
	float r_rgh = texture(rock_roughness, uv_x).r * w.x + texture(rock_roughness, uv_y).r * w.y + texture(rock_roughness, uv_z).r * w.z;
	float r_hgt = texture(rock_height, uv_x).r * w.x + texture(rock_height, uv_y).r * w.y + texture(rock_height, uv_z).r * w.z;

	vec3 m_alb = texture(moss_albedo, uv_y * 1.35).rgb;
	vec3 m_nrm = texture(moss_normal, uv_y * 1.35).rgb;
	float m_rgh = texture(moss_roughness, uv_y * 1.35).r;
	float m_hgt = texture(moss_height, uv_y * 1.35).r;

	// Height-blended velvety moss cap on upward boulder faces (v_color.r + world_n.y)
	float up_factor = smoothstep(0.45, 0.80, wn.y) * v_color.r * moss_amount;
	float moss_blend = clamp((up_factor * 1.4 + m_hgt * 0.45 - r_hgt * 0.38) * 3.2 - 0.65, 0.0, 1.0) * step(0.05, up_factor);

	vec3 alb = mix(r_alb, m_alb, moss_blend);
	// Chiseled edge rim paint highlight on rock ridges (v_color.g) where not covered by moss
	alb = mix(alb, ridge_highlight_color, clamp(v_color.g * 0.36 * (1.0 - moss_blend), 0.0, 0.45));

	ALBEDO = alb;
	NORMAL_MAP = mix(r_nrm, m_nrm, moss_blend);
	NORMAL_MAP_DEPTH = 0.90;
	ROUGHNESS = mix(r_rgh, m_rgh, moss_blend);
	SPECULAR = 0.22;
	AO = clamp(v_color.b, 0.32, 1.0);
	AO_LIGHT_AFFECT = 0.55;
}

void light() {
	float ndotl = dot(NORMAL, LIGHT);
	float lit = smoothstep(-0.06, 0.34, ndotl) * ATTENUATION;
	float chisel_band = smoothstep(0.55, 0.82, ndotl) * ATTENUATION * 0.16;
	DIFFUSE_LIGHT += (mix(shadow_cool_tint * 0.16, vec3(1.0), lit) + vec3(chisel_band)) * (LIGHT_COLOR / PI);
}
