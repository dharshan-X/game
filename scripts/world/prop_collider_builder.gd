class_name PropColliderBuilder
extends RefCounted

## Builds accurate static physics shapes matching actual 3D prop meshes:
## - Concave trimesh rock colliders (zero convex shrink-wrap bloat, preserves ledges & crevices)
## - 3D bark trunk + root-flare trimesh colliders (filters out thin outer twigs/needles)
## - Smooth woody core capsules for tall shrubs (allows outer leaf brushing without center clipping)


static func build_rock_collider(src: ArrayMesh) -> ConcavePolygonShape3D:
	if src == null or src.get_surface_count() == 0:
		return null
	var clustered := PropLodBuilder.build_rock_collider_mesh(src, 0.18)
	var shape := clustered.create_trimesh_shape()
	if shape != null:
		shape.backface_collision = true
	return shape


static func build_tree_collider(src: ArrayMesh, species: String) -> ConcavePolygonShape3D:
	if src == null or src.get_surface_count() == 0:
		return null
	var arrays := src.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idxs: Variant = arrays[Mesh.ARRAY_INDEX]
	if verts.is_empty():
		return null

	var tri_idx := _extract_indices(idxs, verts.size())
	var tri_count := tri_idx.size() / 3
	var cell := 0.16 if species != "birch" else 0.12
	var inv_cell := 1.0 / cell
	var cell_map: Dictionary = {}
	var sum_v: Array[Vector3] = []
	var counts := PackedInt32Array()
	var kept_tris := PackedInt32Array()

	for t in range(tri_count):
		var i0 := tri_idx[t * 3]
		var i1 := tri_idx[t * 3 + 1]
		var i2 := tri_idx[t * 3 + 2]
		var p0 := verts[i0]
		var p1 := verts[i1]
		var p2 := verts[i2]
		if not _keep_bark_triangle(p0, p1, p2, species):
			continue
		var c0 := _cluster_vert(p0, inv_cell, cell_map, sum_v, counts)
		var c1 := _cluster_vert(p1, inv_cell, cell_map, sum_v, counts)
		var c2 := _cluster_vert(p2, inv_cell, cell_map, sum_v, counts)
		if c0 != c1 and c1 != c2 and c0 != c2:
			kept_tris.append(c0)
			kept_tris.append(c1)
			kept_tris.append(c2)

	if kept_tris.is_empty():
		return null

	var avg_v := PackedVector3Array()
	avg_v.resize(sum_v.size())
	for i in range(sum_v.size()):
		avg_v[i] = sum_v[i] / float(counts[i])

	var faces := PackedVector3Array()
	faces.resize(kept_tris.size())
	for i in range(kept_tris.size()):
		faces[i] = avg_v[kept_tris[i]]

	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = true
	return shape


static func build_bush_core_collider(species: String) -> CapsuleShape3D:
	# Fern thickets are low, soft ground fronds that the character wades cleanly through.
	if species == "fern_thicket":
		return null
	var cap := CapsuleShape3D.new()
	cap.radius = 0.34 if species == "wildrose" else 0.30
	cap.height = 0.96
	return cap


static func _keep_bark_triangle(p0: Vector3, p1: Vector3, p2: Vector3, species: String) -> bool:
	var min_y := minf(p0.y, minf(p1.y, p2.y))
	if min_y > 4.6:
		return false
	var max_r := maxf(
		Vector2(p0.x, p0.z).length(),
		maxf(Vector2(p1.x, p1.z).length(), Vector2(p2.x, p2.z).length())
	)
	match species:
		"pine":
			# Keep solid central trunk & flared root base; exclude thin horizontal outer needle twigs.
			var limit := 0.88 if min_y < 0.55 else 0.54
			return max_r <= limit
		"birch":
			var limit := 0.85 if min_y < 1.4 else 1.45
			return max_r <= limit
		_:
			# Ancient oak: wide flared root buttresses at ground + thick sculpted trunk & low boughs.
			var limit := 1.95 if min_y < 0.75 else (1.25 if min_y < 2.6 else 1.85)
			return max_r <= limit


static func _cluster_vert(
	p: Vector3,
	inv_cell: float,
	cell_map: Dictionary,
	sum_v: Array[Vector3],
	counts: PackedInt32Array
) -> int:
	var key := Vector3i(
		int(floor(p.x * inv_cell)),
		int(floor(p.y * inv_cell)),
		int(floor(p.z * inv_cell))
	)
	if cell_map.has(key):
		var cid := int(cell_map[key])
		sum_v[cid] += p
		counts[cid] += 1
		return cid
	var new_id := sum_v.size()
	cell_map[key] = new_id
	sum_v.append(p)
	counts.append(1)
	return new_id


static func _extract_indices(idxs: Variant, vert_count: int) -> PackedInt32Array:
	if idxs is PackedInt32Array and not (idxs as PackedInt32Array).is_empty():
		return idxs as PackedInt32Array
	var out := PackedInt32Array()
	out.resize(vert_count)
	for i in range(vert_count):
		out[i] = i
	return out
