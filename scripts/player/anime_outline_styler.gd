class_name AnimeOutlineStyler
extends RefCounted

const OUTLINE_SHADER := preload("res://shaders/anime_outline.gdshader")
const NO_OUTLINE_MESHES := ["halo", "speak", "teleport"]
const NO_SHADOW_RECV_MESHES := ["head", "halo", "speak", "teleport"]
const NO_SHADOW_CAST_MESHES := [
	"halo", "hairband", "leaveandbranch", "shocks", "equip", "hair_001", "shoes"
]


static func apply_character_style(root: Node) -> Array[StandardMaterial3D]:
	var mats: Array[StandardMaterial3D] = []
	_style_recursive(root, true, mats)
	return mats


static func apply_weapon_style(root: Node) -> Array[StandardMaterial3D]:
	var mats: Array[StandardMaterial3D] = []
	_style_recursive(root, false, mats)
	return mats


static func set_outlines_enabled(mats: Array[StandardMaterial3D], enabled: bool) -> void:
	for mat in mats:
		if mat == null:
			continue
		if enabled:
			var saved: Variant = mat.get_meta("anime_outline_pass", null)
			if saved is Material:
				mat.next_pass = saved as Material
		else:
			if mat.next_pass != null and not mat.has_meta("anime_outline_pass"):
				mat.set_meta("anime_outline_pass", mat.next_pass)
			mat.next_pass = null


static func _style_recursive(
	node: Node, is_character: bool, out_mats: Array[StandardMaterial3D]
) -> void:
	if node is MeshInstance3D:
		_style_mesh_instance(node as MeshInstance3D, is_character, out_mats)
	for child in node.get_children():
		_style_recursive(child, is_character, out_mats)


static func _style_mesh_instance(
	mi: MeshInstance3D, is_character: bool, out_mats: Array[StandardMaterial3D]
) -> void:
	if mi.mesh == null:
		return
	var lower := mi.name.to_lower()
	# Hide unused effect helper meshes (teleport alone has 5,130 skinned vertices).
	if lower == "teleport" or lower == "speak":
		mi.visible = false
		return
	var want_outline := not (lower in NO_OUTLINE_MESHES)
	var no_recv := is_character and (lower in NO_SHADOW_RECV_MESHES or lower.begins_with("hair"))
	mi.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if (is_character and lower in NO_SHADOW_CAST_MESHES)
		else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	)

	if want_outline and mi.mesh is ArrayMesh:
		mi.mesh = _bake_smooth_normals(mi.mesh as ArrayMesh)

	for s in range(mi.mesh.get_surface_count()):
		var base := mi.get_active_material(s) as StandardMaterial3D
		if base == null:
			continue
		var dup := base.duplicate() as StandardMaterial3D
		dup.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
		dup.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
		dup.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		dup.roughness = 1.0 if is_character else 0.85
		dup.vertex_color_use_as_albedo = false
		var mname := base.resource_name.to_lower()
		if is_character and (
			mname.contains("hair") or mname.contains("cloth") or mname.contains("misc")
		):
			dup.cull_mode = BaseMaterial3D.CULL_DISABLED
		if no_recv:
			dup.disable_receive_shadows = true

		if want_outline:
			var outline := _create_outline_material(lower, is_character, dup.albedo_texture)
			dup.next_pass = outline
			dup.set_meta("anime_outline_pass", outline)
			out_mats.append(dup)
		mi.set_surface_override_material(s, dup)


static func _create_outline_material(
	mesh_lower: String, is_character: bool, albedo_tex: Texture2D
) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = OUTLINE_SHADER
	if albedo_tex != null:
		mat.set_shader_parameter("albedo_tex", albedo_tex)
		mat.set_shader_parameter("use_albedo_tint", true)
	else:
		mat.set_shader_parameter("use_albedo_tint", false)

	if not is_character:
		mat.set_shader_parameter("outline_tint", Color(0.24, 0.25, 0.30))
		mat.set_shader_parameter("outline_width", 0.0017)
		mat.set_shader_parameter("distance_scale", 0.00060)
		mat.set_shader_parameter("max_width", 0.0046)
		mat.set_shader_parameter("z_push", 0.0012)
	elif mesh_lower == "head":
		# Delicate warm sepia-plum line + extra z_push keeps face silhouette crisp and eyes clean.
		mat.set_shader_parameter("outline_tint", Color(0.44, 0.28, 0.30))
		mat.set_shader_parameter("fallback_color", Color(0.28, 0.18, 0.20))
		mat.set_shader_parameter("outline_width", 0.0010)
		mat.set_shader_parameter("distance_scale", 0.00042)
		mat.set_shader_parameter("min_width", 0.0007)
		mat.set_shader_parameter("max_width", 0.0028)
		mat.set_shader_parameter("z_push", 0.0032)
	elif mesh_lower.begins_with("hair"):
		mat.set_shader_parameter("outline_tint", Color(0.30, 0.22, 0.34))
		mat.set_shader_parameter("outline_width", 0.0017)
		mat.set_shader_parameter("distance_scale", 0.00062)
		mat.set_shader_parameter("max_width", 0.0048)
		mat.set_shader_parameter("z_push", 0.0016)
	elif mesh_lower.contains("leave"):
		mat.set_shader_parameter("outline_tint", Color(0.32, 0.28, 0.20))
		mat.set_shader_parameter("outline_width", 0.0012)
		mat.set_shader_parameter("distance_scale", 0.00045)
		mat.set_shader_parameter("max_width", 0.0034)
		mat.set_shader_parameter("z_push", 0.0014)
	else:
		mat.set_shader_parameter("outline_tint", Color(0.26, 0.25, 0.34))
		mat.set_shader_parameter("outline_width", 0.0018)
		mat.set_shader_parameter("distance_scale", 0.00068)
		mat.set_shader_parameter("max_width", 0.0050)
		mat.set_shader_parameter("z_push", 0.0014)
	return mat


static func _bake_smooth_normals(src: ArrayMesh) -> ArrayMesh:
	var dst := ArrayMesh.new()
	dst.blend_shape_mode = src.blend_shape_mode
	for bi in range(src.get_blend_shape_count()):
		dst.add_blend_shape(src.get_blend_shape_name(bi))

	for s in range(src.get_surface_count()):
		var arrays := src.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var tangs: Variant = arrays[Mesh.ARRAY_TANGENT]
		if verts.size() > 0 and norms.size() == verts.size() and tangs is PackedFloat32Array:
			arrays[Mesh.ARRAY_COLOR] = _encode_tangent_smooth_normals(
				verts, norms, tangs as PackedFloat32Array
			)
		var bs_arrays := src.surface_get_blend_shape_arrays(s)
		var prim := src.surface_get_primitive_type(s)
		dst.add_surface_from_arrays(prim, arrays, bs_arrays)
		dst.surface_set_name(s, src.surface_get_name(s))
		dst.surface_set_material(s, src.surface_get_material(s))
	return dst


static func _encode_tangent_smooth_normals(
	verts: PackedVector3Array, norms: PackedVector3Array, tangs: PackedFloat32Array
) -> PackedColorArray:
	var accum: Dictionary = {}
	var keys: Array[Vector3i] = []
	keys.resize(verts.size())
	for i in range(verts.size()):
		var v := verts[i]
		var key := Vector3i(
			int(round(v.x * 5000.0)), int(round(v.y * 5000.0)), int(round(v.z * 5000.0))
		)
		keys[i] = key
		if accum.has(key):
			accum[key] = (accum[key] as Vector3) + norms[i]
		else:
			accum[key] = norms[i]

	var cols := PackedColorArray()
	cols.resize(verts.size())
	for i in range(verts.size()):
		var sn := (accum[keys[i]] as Vector3)
		sn = sn.normalized() if sn.length_squared() > 1e-8 else norms[i]
		var n := norms[i].normalized()
		var t_idx := i * 4
		var t := Vector3(tangs[t_idx], tangs[t_idx + 1], tangs[t_idx + 2])
		var t_sign := tangs[t_idx + 3]
		if t.length_squared() < 1e-6:
			cols[i] = Color(0.5, 0.5, 1.0, 1.0)
			continue
		t = (t - n * t.dot(n)).normalized()
		var b := n.cross(t).normalized() * t_sign
		var ts := Vector3(sn.dot(t), sn.dot(b), sn.dot(n)).normalized()
		cols[i] = Color(ts.x * 0.5 + 0.5, ts.y * 0.5 + 0.5, ts.z * 0.5 + 0.5, 1.0)
	return cols
