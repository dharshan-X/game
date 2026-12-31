class_name TerrainChunkBuilder
extends RefCounted

## Builds seamless skirted LOD terrain meshes and fast HeightMapShape3D colliders per chunk.

const SKIRT_DROP := 2.4


static func build_terrain_lods(
	gen: WorldGenerator, cx: int, cz: int, mat: Material
) -> Dictionary:
	var ox := float(cx) * WorldGenerator.CHUNK_SIZE
	var oz := float(cz) * WorldGenerator.CHUNK_SIZE
	var size := WorldGenerator.CHUNK_SIZE

	# Sample 33x33 grid (1.5m step) once and reuse for LOD0 (32), LOD1 (16), LOD2 (8), & HeightMapShape3D.
	const N := 32
	const SIDE := N + 1
	var step := size / float(N)
	var heights := PackedFloat32Array()
	var normals := PackedVector3Array()
	var splats := PackedColorArray()
	heights.resize(SIDE * SIDE)
	normals.resize(SIDE * SIDE)
	splats.resize(SIDE * SIDE)

	for iz in range(SIDE):
		var wz := oz + float(iz) * step
		var row := iz * SIDE
		for ix in range(SIDE):
			var wx := ox + float(ix) * step
			var idx := row + ix
			heights[idx] = gen.sample_height(wx, wz)
			normals[idx] = gen.sample_normal(wx, wz)
			splats[idx] = gen.sample_splat(wx, wz)

	var lod0 := _build_grid_mesh(heights, normals, splats, SIDE, 1, step, mat)
	var lod1 := _build_grid_mesh(heights, normals, splats, SIDE, 2, step, mat)
	var lod2 := _build_grid_mesh(heights, normals, splats, SIDE, 4, step, mat)

	var hm := HeightMapShape3D.new()
	hm.map_width = SIDE
	hm.map_depth = SIDE
	hm.map_data = heights

	return {
		"lods": [lod0, lod1, lod2] as Array[ArrayMesh],
		"heightmap": hm,
		"step": step,
		"center_y": heights[(SIDE / 2) * SIDE + (SIDE / 2)],
	}


static func _build_grid_mesh(
	heights: PackedFloat32Array,
	normals: PackedVector3Array,
	splats: PackedColorArray,
	side: int,
	stride: int,
	base_step: float,
	mat: Material
) -> ArrayMesh:
	var g_side := ((side - 1) / stride) + 1
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var uvs := PackedVector2Array()
	var idxs := PackedInt32Array()

	verts.resize(g_side * g_side)
	norms.resize(g_side * g_side)
	cols.resize(g_side * g_side)
	uvs.resize(g_side * g_side)

	var inv_span := 1.0 / float(g_side - 1)
	for gz in range(g_side):
		var sz := gz * stride
		var lz := float(sz) * base_step
		for gx in range(g_side):
			var sx := gx * stride
			var lx := float(sx) * base_step
			var s_idx := sz * side + sx
			var d_idx := gz * g_side + gx
			verts[d_idx] = Vector3(lx, heights[s_idx], lz)
			norms[d_idx] = normals[s_idx]
			cols[d_idx] = splats[s_idx]
			uvs[d_idx] = Vector2(float(gx) * inv_span, float(gz) * inv_span)

	for gz in range(g_side - 1):
		for gx in range(g_side - 1):
			var a := gz * g_side + gx
			var b := a + 1
			var c := a + g_side
			var d := c + 1
			idxs.append(a); idxs.append(b); idxs.append(c)
			idxs.append(b); idxs.append(d); idxs.append(c)

	# Add subtle downward perimeter skirts so LOD0/LOD1/LOD2 chunk borders never show cracks.
	_append_skirt_edge(verts, norms, cols, uvs, idxs, g_side, 0, 1, false)
	_append_skirt_edge(verts, norms, cols, uvs, idxs, g_side, (g_side - 1) * g_side, 1, true)
	_append_skirt_edge(verts, norms, cols, uvs, idxs, g_side, 0, g_side, true)
	_append_skirt_edge(verts, norms, cols, uvs, idxs, g_side, g_side - 1, g_side, false)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idxs

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, mat)
	return mesh


static func _append_skirt_edge(
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	cols: PackedColorArray,
	uvs: PackedVector2Array,
	idxs: PackedInt32Array,
	count: int,
	start_idx: int,
	step_idx: int,
	flip_winding: bool
) -> void:
	var base := verts.size()
	for i in range(count):
		var src := start_idx + i * step_idx
		verts.append(verts[src] - Vector3(0.0, SKIRT_DROP, 0.0))
		norms.append(norms[src])
		cols.append(cols[src])
		uvs.append(uvs[src])
	for i in range(count - 1):
		var t0 := start_idx + i * step_idx
		var t1 := start_idx + (i + 1) * step_idx
		var b0 := base + i
		var b1 := base + i + 1
		if flip_winding:
			idxs.append(t0); idxs.append(t1); idxs.append(b0)
			idxs.append(t1); idxs.append(b1); idxs.append(b0)
		else:
			idxs.append(t0); idxs.append(b0); idxs.append(t1)
			idxs.append(t1); idxs.append(b0); idxs.append(b1)
