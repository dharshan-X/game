shader_type spatial;
render_mode diffuse_lambert_wrap, specular_disabled;

uniform sampler2D bark_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;

uniform float wind_strength = 0.16;
uniform float wind_speed = 1.35;
uniform float root_moss_strength = 0.55;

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
	float root_moss = clamp((1.0 - smoothstep(0.05, 1.15, v_local_y)) * root_moss_strength, 0.0, 0.72);
	if (root_moss > 0.01) {
		vec3 moss_col = texture(moss_albedo, UV * 0.85).rgb;
		ALBEDO = mix(bark_col, moss_col, root_moss);
	} else {
		ALBEDO = bark_col;
	}
	ROUGHNESS = 0.90;
	AO = clamp(v_color.b, 0.40, 1.0);
	AO_LIGHT_AFFECT = 0.52;
}
