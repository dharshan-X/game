extends SceneTree


func _init() -> void:
	var main_node := _boot_main_scene()
	if main_node == null:
		return

	var builder := main_node.get_node("OpenWorld") as OpenWorldBuilder
	builder.build_world()

	var all_ok := (
		_verify_terrain(builder)
		and _verify_multimesh_groups(builder)
		and _verify_grass_road_exclusion(builder)
	)
	main_node.free()
	if not all_ok:
		return

	print("SMOKE_TEST_OK")
	quit(0)


func _boot_main_scene() -> Node3D:
	var scene := load("res://scenes/world/main.tscn") as PackedScene
	if scene == null:
		_fail("Failed to load res://scenes/world/main.tscn")
		return null

	var inst := scene.instantiate()
	if not (inst is Node3D):
		inst.free()
		_fail("Main scene root must be a Node3D")
		return null

	var required_nodes: Array[String] = ["WorldEnvironment", "SunLight", "OpenWorld", "Camera3D"]
	for node_name in required_nodes:
		if not inst.has_node(node_name):
			inst.free()
			_fail("Missing required node in main scene: %s" % node_name)
			return null

	if not (inst.get_node("OpenWorld") is OpenWorldBuilder):
		inst.free()
		_fail("OpenWorld node does not use OpenWorldBuilder")
		return null
	return inst as Node3D


func _verify_terrain(builder: OpenWorldBuilder) -> bool:
	var terrain_mi := builder.get_node_or_null("TerrainMesh") as MeshInstance3D
	if terrain_mi == null or terrain_mi.mesh == null:
		_fail("Missing TerrainMesh or its ArrayMesh")
		return false

	var tri_count := int(terrain_mi.mesh.get_faces().size() / 3.0)
	var mat := terrain_mi.mesh.surface_get_material(0) as ShaderMaterial
	var col_shape := (
		terrain_mi.get_node_or_null("TerrainStaticBody/TerrainCollision") as CollisionShape3D
	)
	if tri_count < 200000 or mat == null or mat.shader == null:
		_fail("Invalid terrain triangle count (%d) or ShaderMaterial" % tri_count)
		return false
	if col_shape == null or not (col_shape.shape is ConcavePolygonShape3D):
		_fail("Terrain trimesh collision shape missing")
		return false

	for sample_pt in [Vector2(0.0, 0.0), Vector2(-15.5, -37.5), Vector2(24.0, -64.0)]:
		var h := builder.sample_height(sample_pt.x, sample_pt.y)
		if h < 0.5 or h > 65.0:
			_fail("Terrain sample_height out of expected range at %s: %f" % [sample_pt, h])
			return false

	print("TERRAIN_VERIFIED: tris=", tri_count)
	return true


func _verify_multimesh_groups(builder: OpenWorldBuilder) -> bool:
	var tree_total := _sum_multimesh_children(builder.get_node_or_null("Trees"))
	var bush_total := _sum_multimesh_children(builder.get_node_or_null("Bushes"))
	var rock_total := _sum_multimesh_children(builder.get_node_or_null("Rocks"))
	var grass_total := _sum_multimesh_children(builder.get_node_or_null("Grass"))

	if tree_total < 70 or bush_total < 200 or rock_total < 40 or grass_total < 12000:
		_fail(
			(
				"Unexpected scatter counts: trees=%d bushes=%d rocks=%d grass=%d"
				% [tree_total, bush_total, rock_total, grass_total]
			)
		)
		return false

	var trunk_body := builder.get_node_or_null("Trees/TreeTrunkColliders") as StaticBody3D
	var wildrose := builder.get_node_or_null("Bushes/Bushes_wildrose") as MultiMeshInstance3D
	if trunk_body == null or trunk_body.get_child_count() != tree_total:
		_fail("TreeTrunkColliders count mismatch")
		return false
	if wildrose == null or wildrose.multimesh.mesh.get_surface_count() != 3:
		_fail("Wildrose bush mesh must have 3 surfaces (bark, leaves, 3D blossoms)")
		return false

	print(
		(
			"FOLIAGE_VERIFIED: trees=%d bushes=%d rocks=%d grass_tufts=%d"
			% [tree_total, bush_total, rock_total, grass_total]
		)
	)
	return true


func _verify_grass_road_exclusion(builder: OpenWorldBuilder) -> bool:
	var positions := builder.grass_positions
	var grass_total := _sum_multimesh_children(builder.get_node_or_null("Grass"))
	if positions.size() != grass_total:
		_fail(
			"Grass position record (%d) != MultiMesh total (%d)" % [positions.size(), grass_total]
		)
		return false

	var step := maxi(1, int(positions.size() / 750.0))
	var checked := 0
	for i in range(0, positions.size(), step):
		var pos := positions[i]
		var splat := builder.sample_splat(pos.x, pos.z)
		var ground_y := builder.sample_height(pos.x, pos.z)
		if splat.g > 0.40 or absf((pos.y + 0.02) - ground_y) > 0.15:
			_fail("Invalid grass placement at %s (dirt=%f)" % [pos, splat.g])
			return false
		checked += 1
	print("GRASS_PLACEMENT_VERIFIED: sampled=%d (no tufts on trail, all grounded)" % checked)
	return true


func _sum_multimesh_children(parent: Node) -> int:
	if parent == null:
		return 0
	var total := 0
	for child in parent.get_children():
		if child is MultiMeshInstance3D:
			var mmi := child as MultiMeshInstance3D
			if mmi.multimesh == null or mmi.multimesh.mesh == null:
				return -1
			for s in range(mmi.multimesh.mesh.get_surface_count()):
				if mmi.multimesh.mesh.surface_get_material(s) == null:
					return -1
			total += mmi.multimesh.instance_count
	return total


func _fail(msg: String) -> void:
	push_error(msg)
	quit(1)
