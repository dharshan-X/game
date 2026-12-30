shader_type spatial;
// depth_draw_never skips the shadow-caster pass on the outline (~33k fewer skinned shadow tris/frame)
// while still depth-testing cleanly against the opaque character mesh drawn in pass 0.
render_mode cull_front, unshaded, depth_draw_never;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform bool use_albedo_tint = true;
uniform vec3 outline_tint : source_color = vec3(0.26, 0.25, 0.34);
uniform vec3 fallback_color : source_color = vec3(0.14, 0.12, 0.18);

uniform float outline_width : hint_range(0.0, 0.015) = 0.0019;
uniform float distance_scale : hint_range(0.0, 0.004) = 0.0007;
uniform float min_width : hint_range(0.0, 0.008) = 0.0010;
uniform float max_width : hint_range(0.0, 0.020) = 0.0052;
uniform float far_fade_start = 24.0;
uniform float far_fade_end = 48.0;
uniform float z_push : hint_range(0.0, 0.020) = 0.0014;
uniform bool use_smooth_normals = true;
uniform float alpha_scissor : hint_range(0.0, 1.0) = 0.35;


void vertex() {
	vec3 extrude_n = NORMAL;
	if (use_smooth_normals) {
		vec3 ts = COLOR.rgb * 2.0 - 1.0;
		float ts_len = length(ts);
		// Guard against unbaked pure-white vertex color (1,1,1) -> length ~1.732.
		if (ts_len > 0.25 && ts_len < 1.25) {
			vec3 t = normalize(TANGENT);
			vec3 b = normalize(BINORMAL);
			vec3 n = normalize(NORMAL);
			extrude_n = normalize(t * ts.x + b * ts.y + n * ts.z);
		}
	}

	vec3 world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float cam_dist = distance(CAMERA_POSITION_WORLD, world_pos);
	float far_fade = 1.0 - smoothstep(far_fade_start, far_fade_end, cam_dist);
	float width = clamp(outline_width + cam_dist * distance_scale, min_width, max_width) * far_fade;

	VERTEX += extrude_n * width;

	// Push outline slightly back along view ray using orthonormal basis transpose (no inverse()).
	if (z_push > 0.0 && far_fade > 0.0) {
		vec3 view_w = normalize(CAMERA_POSITION_WORLD - world_pos);
		float inv_scale_sq = 1.0 / max(dot(MODEL_MATRIX[0].xyz, MODEL_MATRIX[0].xyz), 1e-6);
		vec3 view_m = normalize((view_w * mat3(MODEL_MATRIX)) * inv_scale_sq);
		VERTEX -= view_m * (z_push * far_fade);
	}
}


void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	if (tex.a < alpha_scissor) {
		discard;
	}
	vec3 ink = fallback_color;
	if (use_albedo_tint) {
		ink = mix(fallback_color, tex.rgb * outline_tint, 0.88);
	}
	ALBEDO = clamp(ink, vec3(0.04), vec3(0.42));
}
