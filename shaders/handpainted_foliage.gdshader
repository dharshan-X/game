shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;

uniform sampler2D foliage_albedo : source_color, filter_linear_mipmap, repeat_disable;
uniform float alpha_cutoff = 0.42;
uniform float wind_sway_strength = 0.22;
uniform float wind_flutter_strength = 0.085;
uniform float wind_speed = 1.65;

uniform vec3 sunlit_warm_tint : source_color = vec3(1.04, 1.03, 0.88);
uniform vec3 inner_canopy_cool_tint : source_color = vec3(0.42, 0.66, 0.62);
uniform float hue_variation = 0.09;

varying vec4 v_color;


void vertex() {
	v_color = COLOR;
	vec3 world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;

	float gust_phase = TIME * wind_speed + world_pos.x * 0.14 + world_pos.z * 0.11;
	float flutter_phase = TIME * (wind_speed * 2.6) + COLOR.g * 12.566 + world_pos.y * 0.9;

	float w = COLOR.r;
	vec3 offset = vec3(
		sin(gust_phase) * wind_sway_strength + sin(flutter_phase) * wind_flutter_strength,
		cos(flutter_phase * 1.15) * wind_flutter_strength * 0.45,
		cos(gust_phase * 0.85) * wind_sway_strength * 0.75 + cos(flutter_phase * 0.95) * wind_flutter_strength
	) * w;

	VERTEX += offset;
}


void fragment() {
	vec4 tex = texture(foliage_albedo, UV);
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;

	// Per-bouquet warm/cool hue variety + cool teal interior canopy depth.
	vec3 col = tex.rgb;
	float warm_shift = (v_color.g - 0.5) * 2.0 * hue_variation;
	col.r *= (1.0 + warm_shift * 0.9);
	col.g *= (1.0 + warm_shift * 0.35);
	col.b *= (1.0 - warm_shift * 0.55);

	float ao = clamp(v_color.b, 0.34, 1.0);
	col = mix(col * inner_canopy_cool_tint, col * sunlit_warm_tint, smoothstep(0.40, 0.94, ao));

	ALBEDO = col;
	ROUGHNESS = 0.85;
	AO = mix(0.50, 1.0, ao);
	AO_LIGHT_AFFECT = 0.55;
}
