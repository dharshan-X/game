shader_type spatial;
render_mode diffuse_lambert_wrap, specular_disabled;

uniform sampler2D rock_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;

uniform float triplanar_scale = 0.32;
uniform float moss_amount = 0.85;
uniform vec3 ridge_highlight_color : source_color = vec3(0.86, 0.82, 0.72);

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
	vec3 awn = abs(wn);
	vec2 uv_r = v_world_pos.xz * triplanar_scale;
	if (awn.x > awn.y && awn.x > awn.z) {
		uv_r = v_world_pos.zy * triplanar_scale;
	} else if (awn.z > awn.y) {
		uv_r = v_world_pos.xy * triplanar_scale;
	}

	vec3 alb = texture(rock_albedo, uv_r).rgb;
	float up_factor = smoothstep(0.45, 0.80, wn.y) * v_color.r * moss_amount;
	float moss_blend = 0.0;
	if (up_factor >= 0.05) {
		vec3 m_alb = texture(moss_albedo, v_world_pos.xz * (triplanar_scale * 1.35)).rgb;
		float r_lum = dot(alb, vec3(0.3, 0.59, 0.11));
		float m_lum = dot(m_alb, vec3(0.3, 0.59, 0.11));
		moss_blend = clamp((up_factor * 1.45 + m_lum * 0.35 - r_lum * 0.32) * 3.0 - 0.55, 0.0, 1.0);
		alb = mix(alb, m_alb, moss_blend);
	}

	alb = mix(alb, ridge_highlight_color, clamp(v_color.g * 0.34 * (1.0 - moss_blend), 0.0, 0.42));
	ALBEDO = alb;
	ROUGHNESS = 0.88;
	AO = clamp(v_color.b, 0.36, 1.0);
	AO_LIGHT_AFFECT = 0.55;
}
