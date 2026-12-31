class_name PropLodBuilder
extends RefCounted

## Builds watertight vertex-clustered bark/rock LODs and thinned, volume-preserving leaf-card LODs.


static func build_tree_lods(src: ArrayMesh) -> Array[ArrayMesh]:
	return [
		_build_tree_lod(src, 0.0, 3, 2, 1.12),
		_build_tree_lod(src, 0.36, 3, 1, 1.44),
		_build_tree_lod(src, 0.68, 6, 1, 1.85),
	]


static func build_rock_lods(src: ArrayMesh) -> Array[ArrayMesh]:
	return [
		src,
		_cluster_mesh(src, 0.44),
	]


static func build_rock_collider_mesh(src: ArrayMesh, cell: float = 0.18) -> ArrayMesh:
	return _cluster_mesh(src, cell)


static func build_bush_lods(src: ArrayMesh) -> Array[ArrayMesh]:
	return [
		_build_card_mesh(src, 3, 2, 1.15),
		_build_card_mesh(src, 3, 1, 1.42),
	]


static func _build_tree_lod(
	src: ArrayMesh, bark_cell: float, card_mod: int, card_keep: int, card_scale: float
) -> ArrayMesh:
	var dst := ArrayMesh.new()
	for s_idx in range(src.get_surface_count()):
		var mat := src.surface_get_material(s_idx)
		var arrays := src.surface_get_arrays(s_idx)
		var out: Array
		if s_idx == 0:
			out = arrays if bark_cell <= 0.0 else _cluster_surface(arrays, bark_cell)
		else:
			out = _thin_card_surface(arrays, card_mod, card_keep, card_scale)
		if out.is_empty():
			out = arrays
		dst.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
		dst.surface_set_material(dst.get_surface_count() - 1, mat)
	return dst


static func _cluster_mesh(src: ArrayMesh, cell: float) -> ArrayMesh:
	var dst := ArrayMesh.new()
	for s_idx in range(src.get_surface_count()):
		var mat := src.surface_get_material(s_idx)
		var arrays := src.surface_get_arrays(s_idx)
		var out := _cluster_surface(arrays, cell)
		if out.is_empty():
			out = arrays
		dst.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
		dst.surface_set_material(dst.get_surface_count() - 1, mat)
	return dst


static func _build_card_mesh(
	src: ArrayMesh, card_mod: int, card_keep: int, card_scale: float
) -> ArrayMesh:
	var dst := ArrayMesh.new()
	for s_idx in range(src.get_surface_count()):
		var mat := src.surface_get_material(s_idx)
		var arrays := src.surface_get_arrays(s_idx)
		var out := _thin_card_surface(arrays, card_mod, card_keep, card_scale)
		if out.is_empty():
			out = arrays
		dst.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
		dst.surface_set_material(dst.get_surface_count() - 1, mat)
	return dst


static func _cluster_surface(arrays: Array, cell: float) -> Array:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uvs: Variant = arrays[Mesh.ARRAY_TEX_UV]
	var cols: Variant = arrays[Mesh.ARRAY_COLOR]
	var idxs: Variant = arrays[Mesh.ARRAY_INDEX]
	if verts.is_empty():
		return []

	var has_uv := uvs is PackedVector2Array and (uvs as PackedVector2Array).size() == verts.size()
	var has_col := cols is PackedColorArray and (cols as PackedColorArray).size() == verts.size()
	var uv_arr: PackedVector2Array = uvs if has_uv else PackedVector2Array()
	var col_arr: PackedColorArray = cols if has_col else PackedColorArray()

	var inv_cell := 1.0 / maxf(cell, 0.01)
	var cell_to_new: Dictionary = {}
	var remap := PackedInt32Array()
	remap.resize(verts.size())

	var sum_v: Array[Vector3] = []
	var sum_n: Array[Vector3] = []
	var rep_uv: Array[Vector2] = []
	var sum_c: Array[Color] = []
	var counts: PackedInt32Array = PackedInt32Array()

	for i in range(verts.size()):
		var p := verts[i]
		var gx := int(floor(p.x * inv_cell))
		var gy := int(floor(p.y * inv_cell))
		var gz := int(floor(p.z * inv_cell))
		# Cluster strictly by 3D cell so trunks and rocks stay 100% watertight with zero slits.
		var key := Vector3i(gx, gy, gz)
		var cid: int
		if cell_to_new.has(key):
			cid = int(cell_to_new[key])
			sum_v[cid] += p
			sum_n[cid] += norms[i] if i < norms.size() else Vector3.UP
			if has_col:
				sum_c[cid] += col_arr[i]
			counts[cid] += 1
		else:
			cid = sum_v.size()
			cell_to_new[key] = cid
			sum_v.append(p)
			sum_n.append(norms[i] if i < norms.size() else Vector3.UP)
			if has_uv:
				rep_uv.append(uv_arr[i])
			if has_col:
				sum_c.append(col_arr[i])
			counts.append(1)
		remap[i] = cid

	var new_v := PackedVector3Array()
	var new_n := PackedVector3Array()
	var new_uv := PackedVector2Array()
	var new_c := PackedColorArray()
	var n_cells := sum_v.size()
	new_v.resize(n_cells)
	new_n.resize(n_cells)
	if has_uv:
		new_uv.resize(n_cells)
	if has_col:
		new_c.resize(n_cells)

	for c in range(n_cells):
		var inv_cnt := 1.0 / float(counts[c])
		new_v[c] = sum_v[c] * inv_cnt
		var n := sum_n[c]
		new_n[c] = n.normalized() if n.length_squared() > 1e-6 else Vector3.UP
		if has_uv:
			new_uv[c] = rep_uv[c]
		if has_col:
			var sc := sum_c[c]
			new_c[c] = Color(sc.r * inv_cnt, sc.g * inv_cnt, sc.b * inv_cnt, sc.a * inv_cnt)

	var src_idx := _extract_indices(idxs, verts.size())
	var new_idx := PackedInt32Array()
	var tri_count := src_idx.size() / 3
	for t in range(tri_count):
		var a := remap[src_idx[t * 3]]
		var b := remap[src_idx[t * 3 + 1]]
		var c := remap[src_idx[t * 3 + 2]]
		if a != b and b != c and a != c:
			new_idx.append(a)
			new_idx.append(b)
			new_idx.append(c)

	if new_idx.is_empty():
		return []
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = new_v
	out[Mesh.ARRAY_NORMAL] = new_n
	if has_uv:
		out[Mesh.ARRAY_TEX_UV] = new_uv
	if has_col:
		out[Mesh.ARRAY_COLOR] = new_c
	out[Mesh.ARRAY_INDEX] = new_idx
	return out


static func _thin_card_surface(
	arrays: Array, card_mod: int, card_keep: int, card_scale: float
) -> Array:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uvs: Variant = arrays[Mesh.ARRAY_TEX_UV]
	var cols: Variant = arrays[Mesh.ARRAY_COLOR]
	var idxs: Variant = arrays[Mesh.ARRAY_INDEX]
	if verts.is_empty():
		return []

	var has_uv := uvs is PackedVector2Array and (uvs as PackedVector2Array).size() == verts.size()
	var has_col := cols is PackedColorArray and (cols as PackedColorArray).size() == verts.size()
	var tri_indices := _extract_indices(idxs, verts.size())
	var tri_count := tri_indices.size() / 3
	if tri_count < 8:
		return []

	var out_v := PackedVector3Array()
	var out_n := PackedVector3Array()
	var out_uv := PackedVector2Array()
	var out_c := PackedColorArray()

	var quad_idx := 0
	var t := 0
	while t < tri_count:
		var keep := (quad_idx % card_mod) < card_keep
		var pair_end := mini(t + 2, tri_count)
		if keep:
			var center := Vector3.ZERO
			var cnt := 0
			for k in range(t, pair_end):
				for corner in range(3):
					center += verts[tri_indices[k * 3 + corner]]
					cnt += 1
			center /= maxf(1.0, float(cnt))

			for k in range(t, pair_end):
				for corner in range(3):
					var vi := tri_indices[k * 3 + corner]
					out_v.append(center + (verts[vi] - center) * card_scale)
					out_n.append(norms[vi] if vi < norms.size() else Vector3.UP)
					if has_uv:
						out_uv.append((uvs as PackedVector2Array)[vi])
					if has_col:
						out_c.append((cols as PackedColorArray)[vi])
		quad_idx += 1
		t = pair_end

	if out_v.is_empty():
		return []
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = out_v
	out[Mesh.ARRAY_NORMAL] = out_n
	if has_uv:
		out[Mesh.ARRAY_TEX_UV] = out_uv
	if has_col:
		out[Mesh.ARRAY_COLOR] = out_c
	return out


static func _extract_indices(idxs: Variant, vert_count: int) -> PackedInt32Array:
	if idxs is PackedInt32Array and not (idxs as PackedInt32Array).is_empty():
		return idxs as PackedInt32Array
	var out := PackedInt32Array()
	out.resize(vert_count)
	for i in range(vert_count):
		out[i] = i
	return out
