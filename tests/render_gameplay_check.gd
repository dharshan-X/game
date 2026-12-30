extends Node3D

const OUT_DIR := "/tmp/godot_infinite_renders"


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var packed := load("res://scenes/world/main.tscn") as PackedScene
	var main := packed.instantiate() as Node3D
	add_child(main)

	var builder := main.get_node("OpenWorld") as OpenWorldBuilder
	var player := main.get_node("MiyuPlayer") as MiyuPlayer
	var atmo := main.get_node("DayNightAtmosphere") as DayNightAtmosphere
	atmo.paused = true
	atmo.set_time_hours(9.5)
	builder.flush_pending_chunks()
	for _i in range(25):
		await RenderingServer.frame_post_draw

	# 1. Measure sustained gameplay FPS at spawn (+31% textures + 8x AF + 0.84x 3D clarity).
	var t0 := Time.get_ticks_usec()
	for _i in range(60):
		await RenderingServer.frame_post_draw
	var avg_ms := float(Time.get_ticks_usec() - t0) / 60000.0
	var fps := 1000.0 / maxf(avg_ms, 0.001)
	print(
		"INFINITE_FPS_SPAWN: avg=%.2fms fps=%.1f draw=%d prims=%d vram=%.1fMB chunks=%d"
		% [
			avg_ms,
			fps,
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / (1024.0 * 1024.0),
			builder.get_active_chunk_count(),
		]
	)
	await _capture("01_infinite_spawn_trail.png")

	# 2. Simulate continuous sprinting forward while streaming chunks.
	Input.action_press("move_forward")
	Input.action_press("sprint")
	var t_run := Time.get_ticks_usec()
	for _i in range(60):
		await RenderingServer.frame_post_draw
	var run_ms := float(Time.get_ticks_usec() - t_run) / 60000.0
	Input.action_release("sprint")
	Input.action_release("move_forward")
	print("INFINITE_FPS_SPRINT: avg=%.2fms fps=%.1f pos=%s" % [
		run_ms, 1000.0 / maxf(run_ms, 0.001), player.global_position
	])

	# 3. Golden Hour ocean shot with Miyu actively swimming forward (Swim_Forward breaststroke!).
	var sea := builder.get_sea_level()
	var bay := Vector3(62.0, sea - 0.78, -46.0)
	builder.stream_around_sync(bay, 2)
	builder.flush_pending_chunks()
	atmo.set_time_hours(17.4)
	player.set_spawn_point(bay, 0.65)
	player.velocity = Vector3(1.8, 0.0, 2.2)
	player.player_cam.pitch = -0.18
	for _i in range(16):
		await get_tree().physics_frame
		await RenderingServer.frame_post_draw
	player.set_physics_process(false)
	player.anim_ctrl.play_clip("Swim_Forward", 0.0)
	player.anim_ctrl.anim_player.seek(0.45, true)
	var t_ocean := Time.get_ticks_usec()
	for _i in range(45):
		await RenderingServer.frame_post_draw
	var ocean_ms := float(Time.get_ticks_usec() - t_ocean) / 45000.0
	print("INFINITE_FPS_OCEAN: avg=%.2fms fps=%.1f draw=%d prims=%d" % [
		ocean_ms, 1000.0 / maxf(ocean_ms, 0.001),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
	])
	await _capture("02_swim_ocean_golden.png")

	# 4. Climbing shot on a sunlit hillside cliff with live F3 Physics Pointers + Hand/Foot IK!
	atmo.set_time_hours(10.2)
	var sp := builder.get_spawn_position()
	builder.stream_around_sync(sp, 2)
	builder.flush_pending_chunks()
	player.set_physics_process(true)
	var cliff_pt := _find_steep_cliff(builder, Vector2(sp.x, sp.z))
	var cy := builder.sample_height(cliff_pt.x, cliff_pt.y)
	var cnrm := builder.sample_normal(cliff_pt.x, cliff_pt.y)
	var flat_n := Vector3(cnrm.x, 0.0, cnrm.z).normalized()
	var face_yaw := atan2(-flat_n.x, -flat_n.z)
	player.set_spawn_point(Vector3(cliff_pt.x, cy + 0.55, cliff_pt.y) + flat_n * 0.42, face_yaw)
	player.toggle_physics_debug()
	player.climb_ctrl.is_climbing = true
	player.climb_ctrl.wall_normal = flat_n
	player.climb_ctrl.wall_slope_pitch = 0.25
	player.climb_ctrl.climb_clip = "Climb_Wall"
	player.physics_pointers.probe_wall_sensors(player, -flat_n, 0.9, 0.95)
	for _i in range(6):
		await get_tree().physics_frame
		await RenderingServer.frame_post_draw
	var cam := Camera3D.new()
	cam.fov = 48.0
	cam.near = 0.15
	cam.far = 165.0
	add_child(cam)
	cam.make_current()
	var side := Vector3.UP.cross(flat_n).normalized()
	var ppos := player.global_position
	cam.look_at_from_position(
		ppos + flat_n * 2.4 + side * 1.4 + Vector3(0.0, 0.95, 0.0),
		ppos + Vector3(0.0, 0.85, 0.0)
	)
	await _capture("03_climb_pointers_debug.png")
	player.toggle_physics_debug()
	player.climb_ctrl.release(player.physics_pointers)
	player.set_physics_process(false)

	# 5. Moonlit Night ocean with stars, fireflies, and Miyu treading water (Swim_Idle).
	atmo.set_time_hours(22.5)
	player.set_spawn_point(bay + Vector3(0.0, -0.18, 0.0), 0.65)
	player.anim_ctrl.play_clip("Swim_Idle", 0.0)
	player.anim_ctrl.anim_player.seek(1.1, true)
	cam.current = false
	player.player_cam.cam.current = true
	player.player_cam.snap_to_target(player.global_position)
	for _i in range(8):
		await RenderingServer.frame_post_draw
	await _capture("04_moonlit_night_ocean.png")

	# 6. Production Mobile HUD overlay visual verification (Morning sunlit meadow + touch controls).
	atmo.set_time_hours(9.5)
	player.set_spawn_point(sp, PI)
	player.anim_ctrl.play_clip("Idle_Subtle", 0.0)
	player.player_cam.snap_to_target(player.global_position)
	var hud := main.get_node("GameHud") as GameHud
	hud.set_mobile_mode(true)
	for _i in range(6):
		await RenderingServer.frame_post_draw
	await _capture("05_mobile_hud_overlay.png")
	hud.set_mobile_mode(false)

	get_tree().quit(0)


func _find_steep_cliff(builder: OpenWorldBuilder, center: Vector2) -> Vector2:
	var best := center + Vector2(0.0, -18.0)
	var min_ny := 1.0
	for dz in range(-28, 29, 2):
		for dx in range(-28, 29, 2):
			var tx := center.x + float(dx)
			var tz := center.y + float(dz)
			if builder.sample_height(tx, tz) < builder.get_sea_level() + 2.0:
				continue
			var ny := builder.sample_normal(tx, tz).y
			if ny < min_ny:
				min_ny = ny
				best = Vector2(tx, tz)
	return best


func _capture(filename: String) -> void:
	for _i in range(4):
		await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := OUT_DIR + "/" + filename
	img.save_png(path)
	print("SAVED_INFINITE_RENDER: ", path, " (", img.get_width(), "x", img.get_height(), ")")
