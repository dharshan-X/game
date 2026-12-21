shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D bark_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D bark_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D bark_roughness : filter_linear_mipmap, repeat_enable;
uniform sampler2D moss_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;

uniform float wind_strength = 0.16;
uniform float wind_speed = 1.35;
uniform float root_moss_strength = 0.55;
uniform vec3 shadow_cool_tint : source_color = vec3(0.24, 0.34, 0.46);

varying vec4 v_color;
varying float v_local_y;

void vertex() {
	v_color = COLOR;
	v_local_y = VERTEX.y;

	vec3 world_origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float phase = TIME * wind_speed + world_origin.x * 0.11 + world_origin.z * 0.09 + COLOR.g * 6.283;
	float sway = sin(phase) * wind_strength * COLOR.r;
	VERTEX.x += sway;
	VERTEX.z += cos(phase * 0.82) * wind_strength * 0.65 * COLOR.r;
}

void fragment() {
	vec3 bark_col = texture(bark_albedo, UV).rgb;
	vec3 moss_col = texture(moss_albedo, UV * 0.85).rgb;

	// Soft moss creeping up tree root flares near the ground
	float root_moss = (1.0 - smoothstep(0.05, 1.15, v_local_y)) * root_moss_strength;
	ALBEDO = mix(bark_col, moss_col, clamp(root_moss, 0.0, 0.72));
	NORMAL_MAP = texture(bark_normal, UV).rgb;
	NORMAL_MAP_DEPTH = 0.95;
	ROUGHNESS = texture(bark_roughness, UV).r;
	SPECULAR = 0.16;
	AO = clamp(v_color.b, 0.38, 1.0);
	AO_LIGHT_AFFECT = 0.50;
}

void light() {
	float ndotl = dot(NORMAL, LIGHT);
	float lit = smoothstep(-0.08, 0.36, ndotl) * ATTENUATION;
	DIFFUSE_LIGHT += mix(shadow_cool_tint * 0.18, vec3(1.04), lit) * (LIGHT_COLOR / PI);
}
