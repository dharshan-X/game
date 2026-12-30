class_name WaterChunkBuilder
extends RefCounted

## Builds lightweight wave-subdivided water meshes only for chunks containing ocean, lake, or river.

const GRID_RES := 24


static func build_water_mesh(
	gen: WorldGenerator, cx: int, cz: int, water_mat: Material
) -> ArrayMesh:
	var ox := float(cx) * WorldGenerator.CHUNK_SIZE
	var oz := float(cz) * WorldGenerator.CHUNK_SIZE
	var step := WorldGenerator.CHUNK_SIZE / float(GRID_RES)
	var side := GRID_RES + 1
	var sea := WorldGenerator.SEA_LEVEL

	var depths := PackedFloat32Array()
	var flows := PackedFloat32Array()
	depths.resize(side * side)
	flows.resize(side * side)

	var has_water := false
	for iz in range(side):
		var wz := oz + float(iz) * step
		var row := iz * side
		for ix in range(side):
			var wx := ox + float(ix) * step
			var h := gen.sample_height(wx, wz)
			var d := sea - h
			depths[row + ix] = d
			flows[row + ix] = gen.sample_river_mask(wx, wz)
			if d > 0.02:
				has_water = true

	if not has_water:
		return null

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var idxs := PackedInt32Array()
	var vert_map := PackedInt32Array()
	vert_map.resize(side * side)
	vert_map.fill(-1)

	# Only emit water quads where at least one corner or the quad center is actually submerged.
	for iz in range(GRID_RES):
		for ix in range(GRID_RES):
			var i0 := iz * side + ix
			var i1 := i0 + 1
			var i2 := i0 + side
			var i3 := i2 + 1
			if (
				depths[i0] <= 0.02
				and depths[i1] <= 0.02
				and depths[i2] <= 0.02
				and depths[i3] <= 0.02
			):
				var mid_d := sea - gen.sample_height(
					ox + (float(ix) + 0.5) * step, oz + (float(iz) + 0.5) * step
				)
				if mid_d <= 0.02:
					continue
			var v0 := _ensure_vert(
				i0, ix, iz, step, sea, depths, flows, vert_map, verts, norms, cols
			)
			var v1 := _ensure_vert(
				i1, ix + 1, iz, step, sea, depths, flows, vert_map, verts, norms, cols
			)
			var v2 := _ensure_vert(
				i2, ix, iz + 1, step, sea, depths, flows, vert_map, verts, norms, cols
			)
			var v3 := _ensure_vert(
				i3, ix + 1, iz + 1, step, sea, depths, flows, vert_map, verts, norms, cols
			)
			idxs.append(v0); idxs.append(v1); idxs.append(v2)
			idxs.append(v1); idxs.append(v3); idxs.append(v2)

	if idxs.is_empty():
		return null

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = idxs

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, water_mat)
	return mesh


static func _ensure_vert(
	grid_i: int,
	ix: int,
	iz: int,
	step: float,
	sea: float,
	depths: PackedFloat32Array,
	flows: PackedFloat32Array,
	vert_map: PackedInt32Array,
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	cols: PackedColorArray
) -> int:
	if vert_map[grid_i] >= 0:
		return vert_map[grid_i]
	var vi := verts.size()
	vert_map[grid_i] = vi
	verts.append(Vector3(float(ix) * step, sea, float(iz) * step))
	norms.append(Vector3.UP)
	var d := depths[grid_i]
	cols.append(Color(maxf(0.0, d), flows[grid_i], maxf(0.0, -d), 1.0))
	return vi
