class_name GrassLodBuilder
extends RefCounted

## Builds [LOD0, LOD1, LOD2] meshes for grass tufts without reducing blade or flower counts.
static func build_lod_triplet(base_mesh: ArrayMesh) -> Array[ArrayMesh]:
	if base_mesh == null or base_mesh.get_surface_count() == 0:
		return [base_mesh, base_mesh, base_mesh]

	var arr0 := base_mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr0[Mesh.ARRAY_VERTEX]
	var idxs: PackedInt32Array = arr0[Mesh.ARRAY_INDEX]

	var stride := 0
	var mid_pair := Vector2i.ZERO
	var tip_idx := 0
	if verts.size() > 0 and verts.size() % 11 == 0 and idxs.size() % 21 == 0:
		# 4-segment blades (lush & tall tufts): base [0,2], mid [4,5], tip [9].
		stride = 11
		mid_pair = Vector2i(4, 5)
		tip_idx = 9
	elif verts.size() > 0 and verts.size() % 9 == 0 and idxs.size() % 15 == 0:
		# 3-segment blades (wildflower patches): base [0,2], mid [1,3], tip [7].
		stride = 9
		mid_pair = Vector2i(1, 3)
		tip_idx = 7
	else:
		return [base_mesh, base_mesh, base_mesh]

	var lod1 := _build_reduced_mesh(
		base_mesh,
		arr0,
		stride,
		[0, 2, mid_pair.x, mid_pair.y, tip_idx],
		[0, 2, 3, 0, 3, 1, 2, 4, 3]
	)
	var lod2 := _build_reduced_mesh(base_mesh, arr0, stride, [0, 2, tip_idx], [0, 2, 1])
	return [base_mesh, lod1, lod2]


static func _build_reduced_mesh(
	base_mesh: ArrayMesh,
	src_arrays: Array,
	stride: int,
	pick: Array[int],
	tri_pattern: Array[int]
) -> ArrayMesh:
	var src_verts: PackedVector3Array = src_arrays[Mesh.ARRAY_VERTEX]
	var blade_count := int(src_verts.size() / stride)
	var out_v_count := blade_count * pick.size()
	var out_i_count := blade_count * tri_pattern.size()

	var dst := []
	dst.resize(Mesh.ARRAY_MAX)

	var out_verts := PackedVector3Array()
	out_verts.resize(out_v_count)
	var has_nrm: bool = src_arrays[Mesh.ARRAY_NORMAL] != null
	var has_uv: bool = src_arrays[Mesh.ARRAY_TEX_UV] != null
	var has_col: bool = src_arrays[Mesh.ARRAY_COLOR] != null
	var src_nrms: PackedVector3Array = (
		src_arrays[Mesh.ARRAY_NORMAL] if has_nrm else PackedVector3Array()
	)
	var src_uvs: PackedVector2Array = (
		src_arrays[Mesh.ARRAY_TEX_UV] if has_uv else PackedVector2Array()
	)
	var src_cols: PackedColorArray = src_arrays[Mesh.ARRAY_COLOR] if has_col else PackedColorArray()

	var out_nrms := PackedVector3Array()
	var out_uvs := PackedVector2Array()
	var out_cols := PackedColorArray()
	if has_nrm:
		out_nrms.resize(out_v_count)
	if has_uv:
		out_uvs.resize(out_v_count)
	if has_col:
		out_cols.resize(out_v_count)

	var out_idxs := PackedInt32Array()
	out_idxs.resize(out_i_count)

	var p_len := pick.size()
	var t_len := tri_pattern.size()
	for b in range(blade_count):
		var s_base := b * stride
		var d_base := b * p_len
		for k in range(p_len):
			var si := s_base + pick[k]
			var di := d_base + k
			out_verts[di] = src_verts[si]
			if has_nrm:
				out_nrms[di] = src_nrms[si]
			if has_uv:
				out_uvs[di] = src_uvs[si]
			if has_col:
				out_cols[di] = src_cols[si]
		var i_base := b * t_len
		for t in range(t_len):
			out_idxs[i_base + t] = d_base + tri_pattern[t]

	dst[Mesh.ARRAY_VERTEX] = out_verts
	if has_nrm:
		dst[Mesh.ARRAY_NORMAL] = out_nrms
	if has_uv:
		dst[Mesh.ARRAY_TEX_UV] = out_uvs
	if has_col:
		dst[Mesh.ARRAY_COLOR] = out_cols
	dst[Mesh.ARRAY_INDEX] = out_idxs

	var out_mesh := ArrayMesh.new()
	out_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, dst)
	out_mesh.surface_set_material(0, base_mesh.surface_get_material(0))

	# Keep extra surfaces (wildflower blossoms) unchanged across all LODs.
	for s in range(1, base_mesh.get_surface_count()):
		out_mesh.add_surface_from_arrays(
			Mesh.PRIMITIVE_TRIANGLES, base_mesh.surface_get_arrays(s)
		)
		out_mesh.surface_set_material(s, base_mesh.surface_get_material(s))

	return out_mesh
