shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D foliage_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float alpha_cutoff = 0.42;
uniform float wind_sway_strength = 0.22;
uniform float wind_flutter_strength = 0.085;
uniform float wind_speed = 1.65;

uniform vec3 sunlit_warm_tint : source_color = vec3(1.05, 1.04, 0.90);
uniform vec3 inner_canopy_cool_tint : source_color = vec3(0.42, 0.66, 0.62);
uniform vec3 subsurface_tint : source_color = vec3(0.70, 0.92, 0.34);
uniform float subsurface_strength = 0.36;
uniform float hue_variation = 0.09;

// Preserve transferred spherical canopy-cloud normals on BOTH front and back faces!
varying vec3 v_canopy_view_normal;
varying vec4 v_color;

void vertex() {
	v_color = COLOR;
	vec3 world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;

	// Macro wind gust sway + crisp per-card leaf flutter
	float gust_phase = TIME * wind_speed + world_pos.x * 0.14 + world_pos.z * 0.11;
	float flutter_phase = TIME * (wind_speed * 2.6) + COLOR.g * 12.566 + world_pos.y * 0.9;

	float w = COLOR.r;
	vec3 offset = vec3(
		sin(gust_phase) * wind_sway_strength + sin(flutter_phase) * wind_flutter_strength,
		cos(flutter_phase * 1.15) * wind_flutter_strength * 0.45,
		cos(gust_phase * 0.85) * wind_sway_strength * 0.75 + cos(flutter_phase * 0.95) * wind_flutter_strength
	) * w;

	VERTEX += offset;

	// Transform transferred spherical canopy normal to View Space WITHOUT backface sign flip!
	v_canopy_view_normal = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec4 tex = texture(foliage_albedo, UV);
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;

	// Lock normal to smooth spherical canopy cloud lobe normal
	NORMAL = normalize(v_canopy_view_normal);

	// Subtle per-bouquet warm/cool hue variety + cool teal interior canopy depth (never murky black!)
	vec3 col = tex.rgb;
	float warm_shift = (v_color.g - 0.5) * 2.0 * hue_variation;
	col.r *= (1.0 + warm_shift * 0.9);
	col.g *= (1.0 + warm_shift * 0.35);
	col.b *= (1.0 - warm_shift * 0.55);

	float ao = clamp(v_color.b, 0.32, 1.0);
	col = mix(col * inner_canopy_cool_tint, col * sunlit_warm_tint, smoothstep(0.42, 0.94, ao));

	ALBEDO = col;
	ROUGHNESS = 0.78;
	SPECULAR = 0.12;
	AO = mix(0.48, 1.0, ao);
	AO_LIGHT_AFFECT = 0.52;
}

void light() {
	// Volumetric fluffy Ghibli cloud shading using our smooth spherical canopy normal
	float ndotl = dot(NORMAL, LIGHT);
	float soft_wrap = smoothstep(-0.18, 0.55, ndotl);
	float crown_highlight = smoothstep(0.50, 0.86, ndotl) * 0.24;
	float shadow_atten = mix(0.30, 1.0, ATTENUATION);

	// Warm sunlit leaf transmission / backlight glow when looking toward sun
	float back_dot = pow(max(dot(-VIEW, LIGHT), 0.0), 3.2);
	float thin_leaf_glow = back_dot * subsurface_strength * (0.40 + 0.60 * ATTENUATION) * v_color.b;

	vec3 sun_e = LIGHT_COLOR / PI;
	vec3 cool_shadow = vec3(0.10, 0.18, 0.22) * (1.0 - soft_wrap);
	vec3 lit_factor = cool_shadow + vec3((soft_wrap + crown_highlight) * shadow_atten) + subsurface_tint * thin_leaf_glow;
	DIFFUSE_LIGHT += lit_factor * sun_e;
}
