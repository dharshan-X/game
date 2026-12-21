extends SceneTree


func _init() -> void:
	var ok := _verify_tpose_character() and _verify_standalone_rifle()
	if not ok:
		return
	print("MIYU_ASSETS_VERIFIED_OK")
	quit(0)


func _verify_tpose_character() -> bool:
	var scene := load("res://assets/models/characters/miyu/miyu_tpose.glb") as PackedScene
	if scene == null:
		return _fail("Failed to load res://assets/models/characters/miyu/miyu_tpose.glb")

	var inst := scene.instantiate() as Node3D
	if inst == null:
		return _fail("miyu_tpose.glb root is not Node3D")

	var skel := _find_skeleton(inst)
	if skel == null:
		inst.free()
		return _fail("Missing Skeleton3D in miyu_tpose.glb")

	var meshes: Array[MeshInstance3D] = []
	_collect_meshes(inst, meshes)
	var ok := _check_tpose_skeleton(skel) and _check_character_meshes(meshes)
	inst.free()
	return ok


func _check_tpose_skeleton(skel: Skeleton3D) -> bool:
	if skel.get_bone_count() != 165:
		return _fail("Expected 165 character bones, got %d" % skel.get_bone_count())

	# Ensure zero weapon bones remain on character rig and every bone is in true rest pose
	for i in range(skel.get_bone_count()):
		var bname := skel.get_bone_name(i)
		if bname.begins_with("Weapon") or bname.begins_with("Wp_Band"):
			return _fail("Leftover weapon bone found on character rig: %s" % bname)
		if not skel.get_bone_pose(i).is_equal_approx(skel.get_bone_rest(i)):
			return _fail("Bone '%s' pose != rest (T-pose must be true rest pose)" % bname)

	# Verify horizontal T-pose rest alignment in Godot Y-up space:
	# Left arm extends along +X at Y ~= 1.255m; Right arm extends along -X at Y ~= 1.255m.
	var ua_l := _global_rest_origin(skel, "UpperArm_L")
	var la_l := _global_rest_origin(skel, "LowerArm_L")
	var ha_l := _global_rest_origin(skel, "Hand_L")
	var ua_r := _global_rest_origin(skel, "UpperArm_R")
	var la_r := _global_rest_origin(skel, "LowerArm_R")
	var ha_r := _global_rest_origin(skel, "Hand_R")
	var halo := _global_rest_origin(skel, "Halo")

	var arm_level_err := (
		maxf(absf(la_l.y - ua_l.y), absf(ha_l.y - ua_l.y))
		+ maxf(absf(la_r.y - ua_r.y), absf(ha_r.y - ua_r.y))
	)
	var sym_err := absf(ha_l.x + ha_r.x) + absf(ha_l.y - ha_r.y) + absf(ha_l.z - ha_r.z)
	if arm_level_err > 0.003 or sym_err > 0.003 or ha_l.x < 0.48 or ha_r.x > -0.48:
		return _fail(
			(
				"T-pose arm alignment failed: L=(%s,%s,%s) R=(%s,%s,%s)"
				% [ua_l, la_l, ha_l, ua_r, la_r, ha_r]
			)
		)
	if halo.y < 1.55 or absf(halo.x) > 0.01:
		return _fail("Halo rest origin not positioned above head: %s" % halo)

	print(
		(
			"TPOSE_SKELETON_OK: bones=%d Hand_L=%s Hand_R=%s Halo=%s"
			% [skel.get_bone_count(), ha_l, ha_r, halo]
		)
	)
	return true


func _check_character_meshes(meshes: Array[MeshInstance3D]) -> bool:
	if meshes.size() != 13:
		return _fail("Expected 13 character MeshInstance3D nodes, got %d" % meshes.size())

	var found_head := false
	for mi in meshes:
		if mi.name.to_lower().contains("weapon") or mi.name.to_lower().contains("rifle"):
			return _fail("Weapon mesh still present in character scene: %s" % mi.name)
		if not _verify_mesh_textures(mi):
			return false
		if mi.name == "head":
			found_head = true
			var arr_mesh := mi.mesh as ArrayMesh
			var bs_count := 0 if arr_mesh == null else arr_mesh.get_blend_shape_count()
			if bs_count != 28:
				return _fail("Expected 28 facial blend shapes on head, got %d" % bs_count)

	if not found_head:
		return _fail("Missing 'head' MeshInstance3D in character scene")
	print("TPOSE_MESHES_OK: count=%d head_blend_shapes=28" % meshes.size())
	return true


func _verify_standalone_rifle() -> bool:
	var scene := load("res://assets/models/weapons/miyu_rifle.glb") as PackedScene
	if scene == null:
		return _fail("Failed to load res://assets/models/weapons/miyu_rifle.glb")

	var inst := scene.instantiate() as Node3D
	var skel := _find_skeleton(inst)
	var meshes: Array[MeshInstance3D] = []
	_collect_meshes(inst, meshes)

	if skel == null or skel.get_bone_count() != 10 or meshes.size() != 1:
		var bcnt := -1 if skel == null else skel.get_bone_count()
		inst.free()
		return _fail("Unexpected rifle structure: bones=%d meshes=%d" % [bcnt, meshes.size()])

	var rifle_mi := meshes[0]
	var tex_ok := _verify_mesh_textures(rifle_mi)
	var aabb := rifle_mi.mesh.get_aabb()
	inst.free()

	if not tex_ok:
		return false
	if aabb.size.z < 0.95 or aabb.size.z > 1.10 or aabb.size.y < 0.30 or aabb.size.y > 0.45:
		return _fail("Unexpected rifle AABB size (meters): %s" % aabb.size)

	print("STANDALONE_RIFLE_OK: bones=10 aabb_size=%s" % aabb.size)
	return true


func _verify_mesh_textures(mi: MeshInstance3D) -> bool:
	if mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return _fail("MeshInstance3D '%s' has empty mesh" % mi.name)
	for s in range(mi.mesh.get_surface_count()):
		var mat := mi.get_active_material(s) as BaseMaterial3D
		if mat == null or mat.albedo_texture == null:
			return _fail(
				"Missing BaseMaterial3D or albedo_texture on '%s' surface %d" % [mi.name, s]
			)
	return true


func _global_rest_origin(skel: Skeleton3D, bone_name: String) -> Vector3:
	var idx := skel.find_bone(bone_name)
	if idx < 0:
		return Vector3.ZERO
	return skel.get_bone_global_rest(idx).origin


func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D
	for child in node.get_children():
		var found := _find_skeleton(child)
		if found != null:
			return found
	return null


func _collect_meshes(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D:
		out.append(node as MeshInstance3D)
	for child in node.get_children():
		_collect_meshes(child, out)


func _fail(msg: String) -> bool:
	push_error(msg)
	quit(1)
	return false
