extends SceneTree


func _init() -> void:
	var main_node := _boot_main_scene()
	if main_node == null:
		return

	var builder := main_node.get_node("OpenWorld") as OpenWorldBuilder
	builder.build_world()
	builder.flush_pending_chunks()

	var all_ok := (
		_verify_infinite_terrain(builder)
		and _verify_streaming_window(builder)
		and _verify_biome_and_road_gen(builder)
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

	var required_nodes: Array[String] = [
		"WorldEnvironment", "SunLight", "OpenWorld", "Camera3D", "MiyuPlayer"
	]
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


func _verify_infinite_terrain(builder: OpenWorldBuilder) -> bool:
	var stats := builder.get_world_stats()
	if int(stats["chunks"]) < 25:
		_fail("Expected 5x5 = 25 streamed chunks, got %d" % int(stats["chunks"]))
		return false
	if int(stats["trees"]) < 55 or int(stats["rocks"]) < 30 or int(stats["grass"]) < 1500:
		_fail("Unexpected infinite world prop counts: %s" % stats)
		return false
	if int(stats["water_chunks"]) < 4:
		_fail("Expected ocean/river water chunks near spawn, got %d" % int(stats["water_chunks"]))
		return false

	# Verify terrain continuity across far infinite coordinates & open ocean depth.
	for pt in [Vector2(0.0, 0.0), Vector2(480.0, -320.0), Vector2(-1250.0, 940.0)]:
		var h := builder.sample_height(pt.x, pt.y)
		if h < 1.0 or h > 65.0:
			_fail("Invalid height at %s: %f" % [pt, h])
			return false
	var max_depth := 0.0
	for gz in range(-6, 7):
		for gx in range(-6, 7):
			max_depth = maxf(max_depth, builder.sample_water_depth(float(gx) * 32.0, float(gz) * 32.0))
	if max_depth < 2.0:
		_fail("Expected deep ocean water (>2m), got max_depth=%f" % max_depth)
		return false

	print(
		"INFINITE_TERRAIN_VERIFIED: chunks=%d water=%d max_depth=%.2fm trees=%d rocks=%d grass=%d"
		% [
			stats["chunks"], stats["water_chunks"], max_depth,
			stats["trees"], stats["rocks"], stats["grass"]
		]
	)
	return true


func _verify_streaming_window(builder: OpenWorldBuilder) -> bool:
	# Teleport far away (1.5 km) and verify new chunks stream cleanly while old chunks unload.
	var far_pos := Vector3(1440.0, 10.0, -960.0)
	builder.stream_around_sync(far_pos, 1)
	builder.flush_pending_chunks()
	var after_cnt := builder.get_active_chunk_count()
	if after_cnt < 25 or after_cnt > 49:
		_fail("Streaming chunk count out of bounded range after 1.5km jump: %d" % after_cnt)
		return false
	print("INFINITE_STREAMING_OK: far_pos=%s active_chunks=%d" % [far_pos, after_cnt])
	return true


func _verify_biome_and_road_gen(builder: OpenWorldBuilder) -> bool:
	var seen_biomes := {}
	for gz in range(-6, 7):
		for gx in range(-6, 7):
			seen_biomes[builder.get_biome_name(float(gx) * 85.0, float(gz) * 85.0)] = true
	if seen_biomes.size() < 3:
		_fail("Expected all 3 biomes across infinite map, saw: %s" % [seen_biomes.keys()])
		return false
	var sp := builder.get_spawn_position()
	var sp_splat := builder.sample_splat(sp.x, sp.z)
	if sp_splat.g < 0.4:
		_fail("Spawn should lie cleanly on sunlit dirt trail, dirt=%f" % sp_splat.g)
		return false
	print("BIOMES_AND_TRAIL_OK: biomes=%s spawn_dirt=%.2f" % [seen_biomes.keys(), sp_splat.g])
	return true


func _fail(msg: String) -> void:
	push_error(msg)
	quit(1)
