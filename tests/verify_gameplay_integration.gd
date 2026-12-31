extends SceneTree


func _initialize() -> void:
	call_deferred("_run_checks")


func _run_checks() -> void:
	var packed := load("res://scenes/world/main.tscn") as PackedScene
	if packed == null:
		return _fail("Failed to load main.tscn")
	var main := packed.instantiate() as Node3D
	root.add_child(main)
	for _i in range(6):
		await physics_frame

	var builder := main.get_node("OpenWorld") as OpenWorldBuilder
	var player := main.get_node("MiyuPlayer") as MiyuPlayer
	if builder == null or player == null:
		return _fail("Missing OpenWorld or MiyuPlayer")

	var ok := (
		_verify_world_physics(builder, player)
		and _verify_all_38_clips(player)
		and _verify_anime_outlines(player)
		and _verify_day_night_atmosphere(main)
		and await _verify_movement_and_infinite_streaming(builder, player)
		and await _verify_climbing_mechanics(builder, player)
		and _verify_combat_states(player)
		and await _verify_procedural_animation(builder, player)
	)
	main.queue_free()
	await process_frame
	if ok:
		print("GAMEPLAY_INTEGRATION_OK")
		quit(0)


func _verify_world_physics(builder: OpenWorldBuilder, player: MiyuPlayer) -> bool:
	var chunks_root := builder.get_node_or_null("Chunks")
	if chunks_root == null or chunks_root.get_child_count() < 9:
		return _fail("Missing streamed world chunks")
	var first_chunk := chunks_root.get_child(0) as WorldChunk
	var t_body := first_chunk.get_node_or_null("TerrainBody") as StaticBody3D
	var o_body := first_chunk.get_node_or_null("ObstacleBody") as StaticBody3D
	var tr_body := first_chunk.get_node_or_null("TreeBody") as StaticBody3D
	var f_body := first_chunk.get_node_or_null("FoliageBody") as StaticBody3D
	if t_body == null or o_body == null or tr_body == null or f_body == null:
		return _fail("Chunk missing TerrainBody, ObstacleBody, TreeBody, or FoliageBody")
	var t_col := t_body.get_child(0) as CollisionShape3D
	if t_col == null or not (t_col.shape is HeightMapShape3D):
		return _fail("Chunk terrain collider must be HeightMapShape3D")
	if player.collision_layer != 4 or player.collision_mask != 51:
		return _fail("Unexpected player collision layer/mask: %d/%d" % [
			player.collision_layer, player.collision_mask
		])
	var arm := player.get_node("PlayerCamera/SpringArm3D") as SpringArm3D
	if arm == null or arm.collision_mask != 19 or arm.shape == null:
		return _fail("SpringArm3D missing solid collision mask (19)/shape")
	print(
		"WORLD_PHYSICS_OK: active_chunks=%d heightmap=33x33 player_mask=51 cam_mask=19"
		% [builder.get_active_chunk_count()]
	)
	return true


func _verify_anime_outlines(player: MiyuPlayer) -> bool:
	var char_mats := player.anim_ctrl.styled_materials
	var rifle_mats := player.rifle_rig.styled_materials
	if char_mats.size() < 8 or rifle_mats.size() < 1:
		return _fail(
			"Expected styled outline materials on character/rifle, got %d/%d"
			% [char_mats.size(), rifle_mats.size()]
		)
	for mat in char_mats:
		var np := mat.next_pass as ShaderMaterial
		if np == null or np.shader == null:
			return _fail("Character material missing anime_outline ShaderMaterial next_pass")
	var head_mesh := player.anim_ctrl.head_mesh
	if head_mesh == null or (head_mesh.mesh as ArrayMesh).get_blend_shape_count() != 28:
		return _fail("Head mesh lost blend shapes after smooth-normal baking")
	var halo := player.model_pivot.find_child("halo", true, false) as MeshInstance3D
	if halo != null and halo.get_active_material(0) != null and halo.get_active_material(0).next_pass != null:
		return _fail("Halo should not receive dark outline pass")
	print(
		"ANIME_OUTLINES_OK: char_mats=%d rifle_mats=%d head_blend_shapes=28"
		% [char_mats.size(), rifle_mats.size()]
	)
	return true


func _verify_all_38_clips(player: MiyuPlayer) -> bool:
	var clips := player.get_registered_clips()
	if clips.size() != 38:
		return _fail("Expected 38 registered clips (29 base + 3 swim + 6 climb), got %d" % clips.size())
	for req in ["Swim_Idle", "Swim_Forward", "Swim_Fast", "Climb_Wall", "Ledge_Hang", "Ledge_Climb_Up", "Climb_Mantle"]:
		if not (req in clips):
			return _fail("Missing swim/climb clip: " + req)
	var bone_cnt := player.anim_ctrl.skeleton.get_bone_count()
	if bone_cnt != 165:
		return _fail("Expected 165 bones on Miyu, got %d" % bone_cnt)
	print("ANIMATIONS_VERIFIED_OK: count=%d bones=%d" % [clips.size(), bone_cnt])
	return true


func _verify_movement_and_infinite_streaming(
	builder: OpenWorldBuilder, player: MiyuPlayer
) -> bool:
	# 1. Confirm Miyu settles cleanly onto HeightMapShape3D at spawn.
	for _i in range(25):
		await physics_frame
	var gy := builder.sample_height(player.global_position.x, player.global_position.z)
	if absf(player.global_position.y - gy) > 0.30 or not player.is_on_floor():
		return _fail("Player failed to settle on terrain: y=%f gy=%f floor=%s" % [
			player.global_position.y, gy, player.is_on_floor()
		])

	# 2. Confirm crouch shrinks capsule height.
	player.is_crouching = true
	for _i in range(20):
		await physics_frame
	var cap := player.col_shape.shape as CapsuleShape3D
	var crouch_h := cap.height
	if crouch_h > 1.20:
		return _fail("Crouch capsule did not shrink: h=%f" % crouch_h)
	player.is_crouching = false
	for _i in range(20):
		await physics_frame

	# 3. Teleport >1 km away to dry infinite land and verify HeightMapShape3D grounding!
	var far_x := 1210.0
	var far_z := -880.0
	var sea := builder.get_sea_level()
	for step in range(40):
		var tx := 1210.0 + float(step) * 18.0
		var tz := -880.0 - float(step) * 12.0
		if builder.sample_height(tx, tz) > sea + 1.4:
			far_x = tx
			far_z = tz
			break
	var far_y := builder.sample_height(far_x, far_z)
	builder.stream_around_sync(Vector3(far_x, far_y, far_z), 1)
	player.set_spawn_point(Vector3(far_x, far_y + 0.15, far_z), PI)
	player.velocity = Vector3.ZERO
	for _i in range(25):
		await physics_frame
	var settled_err := absf(player.global_position.y - far_y)
	if settled_err > 0.35 or not player.is_on_floor():
		return _fail(
			"Infinite far chunk collision failed at (%.0f, %.0f): y=%f expected=%f floor=%s"
			% [far_x, far_z, player.global_position.y, far_y, player.is_on_floor()]
		)

	# 4. Drop Miyu into deep coastal ocean water and verify buoyant swimming + Swim_Idle / Swim_Forward!
	var bay_x := 68.0
	var bay_z := -52.0
	var bay_y := builder.sample_height(bay_x, bay_z)
	builder.stream_around_sync(Vector3(bay_x, bay_y, bay_z), 1)
	player.set_spawn_point(Vector3(bay_x, sea - 1.0, bay_z), PI)
	player.velocity = Vector3.ZERO
	for _i in range(30):
		await physics_frame
	if (
		not player.is_swimming
		or absf(player.global_position.y - (sea - 1.08)) > 0.35
		or player.anim_ctrl.current_clip != "Swim_Idle"
	):
		return _fail(
			"Ocean swimming buoyancy/clip failed: swim=%s y=%.2f clip=%s"
			% [player.is_swimming, player.global_position.y, player.anim_ctrl.current_clip]
		)

	# Verify forward swimming stays continuously locked in Swim_Forward (zero Swim/Jump_Air spasm!).
	Input.action_press("move_forward")
	for _i in range(35):
		await physics_frame
		if not player.is_swimming:
			Input.action_release("move_forward")
			return _fail("Forward swimming oscillated out of water at y=%.2f" % player.global_position.y)
	var swim_fwd_clip := player.anim_ctrl.current_clip
	Input.action_release("move_forward")
	if swim_fwd_clip != "Swim_Forward":
		return _fail("Expected Swim_Forward during water movement, got %s" % swim_fwd_clip)

	# 5. Verify water-to-rock climb-out: swimming up to a coastal rock + Jump mantles cleanly out!
	var dock := _make_test_box(Vector3(2.4, 1.8, 1.2))
	player.get_parent().add_child(dock)
	var swim_pos := player.global_position
	dock.global_position = Vector3(swim_pos.x, sea - 0.15, swim_pos.z - 0.90)
	player.player_cam.yaw = 0.0
	await physics_frame
	await physics_frame
	player.handle_mobile_action("jump")
	Input.action_press("move_forward")
	for _i in range(6):
		await physics_frame
	Input.action_release("move_forward")
	var vaulted_out := player.climb_ctrl.is_mantling and not player.is_swimming
	player.climb_ctrl.release(player.physics_pointers)
	player.climb_ctrl.tick_cooldown(1.0)
	dock.queue_free()
	if not vaulted_out:
		return _fail("Failed to mantle out of water onto coastal rock!")

	# 6. Verify low-obstacle step-up assist (0.26m stone step traversed smoothly without jumping).
	var flat_plat := _make_test_box(Vector3(6.0, 0.4, 6.0))
	var low_step := _make_test_box(Vector3(2.4, 0.26, 1.4))
	player.get_parent().add_child(flat_plat)
	player.get_parent().add_child(low_step)
	var plat_top := Vector3(16.0, 28.0, 0.0)
	flat_plat.global_position = plat_top - Vector3(0.0, 0.20, 0.0)
	low_step.global_position = plat_top + Vector3(0.0, 0.13, -1.10)
	player.set_spawn_point(plat_top + Vector3(0.0, 0.04, 0.0), PI)
	player.player_cam.yaw = 0.0
	player.velocity = Vector3.ZERO
	for _i in range(8):
		await physics_frame
	var pre_step_y := player.global_position.y
	Input.action_press("move_forward")
	for _i in range(24):
		await physics_frame
	Input.action_release("move_forward")
	var stepped_dy := player.global_position.y - pre_step_y
	flat_plat.queue_free()
	low_step.queue_free()
	if stepped_dy < 0.20:
		return _fail("Low-obstacle step-up assist failed: stepped_dy=%.3f" % stepped_dy)

	print(
		"PHYSICS_INFINITE_OK: crouch_h=%.2f far_err=%.3fm swim=%s water_vault=ok step_up=%.2fm chunks=%d"
		% [crouch_h, settled_err, swim_fwd_clip, stepped_dy, builder.get_active_chunk_count()]
	)
	return true


func _verify_climbing_mechanics(_builder: OpenWorldBuilder, player: MiyuPlayer) -> bool:
	# 1. Regression check: waist-high 1.0m boulder MUST NOT trigger overhead Ledge_Hang!
	var boulder := _make_test_box(Vector3(3.0, 1.0, 1.2))
	player.get_parent().add_child(boulder)
	var b_base := Vector3(12.0, 22.0, 0.0)
	boulder.global_position = b_base + Vector3(0.0, 0.5, -1.0)
	player.set_spawn_point(b_base + Vector3(0.0, 0.05, 0.0), PI)
	player.velocity = Vector3.ZERO
	await physics_frame
	await physics_frame
	var bad_hang := player.climb_ctrl.try_engage(
		player, player.physics_pointers, Vector3(0.0, 0.0, -1.0), PI, false
	)
	if bad_hang or player.climb_ctrl.is_climbing:
		boulder.queue_free()
		return _fail("Short 1.0m boulder wrongly engaged climb/Ledge_Hang!")

	# Explicit Space press near the 1.0m boulder should smoothly mantle onto its top.
	var mantled := player.climb_ctrl.try_engage(
		player, player.physics_pointers, Vector3(0.0, 0.0, -1.0), PI, true
	)
	if not mantled or not player.climb_ctrl.is_mantling or player.climb_ctrl.climb_clip != "Climb_Mantle":
		boulder.queue_free()
		return _fail("Short 1.0m boulder Space-mantle failed: mantled=%s clip=%s" % [
			mantled, player.climb_ctrl.climb_clip
		])
	player.climb_ctrl.release(player.physics_pointers)
	player.climb_ctrl.tick_cooldown(1.0)
	boulder.queue_free()

	# 2. Tall 4.0m cliff wall: both Chest & Head pointers hit -> Climb_Wall + live Hand/Foot IK!
	var wall := _make_test_box(Vector3(4.0, 4.0, 0.5))
	player.get_parent().add_child(wall)
	var base := Vector3(0.0, 20.0, 0.0)
	wall.global_position = base + Vector3(0.0, 2.0, -0.70)
	player.set_spawn_point(base + Vector3(0.0, 0.1, -0.02), PI)
	player.velocity = Vector3.ZERO
	player.toggle_physics_debug()
	await physics_frame
	await physics_frame

	var engaged := player.climb_ctrl.try_engage(
		player, player.physics_pointers, Vector3(0.0, 0.0, -1.0), PI, false
	)
	if not engaged or not player.climb_ctrl.is_climbing:
		wall.queue_free()
		return _fail("MiyuClimbController failed to engage tall 4.0m cliff wall")
	var start_y := player.global_position.y
	var hand_l_hit := false
	var hand_r_hit := false
	Input.action_press("move_forward")
	for _i in range(20):
		await physics_frame
		await process_frame
		hand_l_hit = hand_l_hit or bool(player.physics_pointers.hand_l["active"])
		hand_r_hit = hand_r_hit or bool(player.physics_pointers.hand_r["active"])
	var climbed_dy := player.global_position.y - start_y
	var c_clip := player.anim_ctrl.current_clip
	Input.action_release("move_forward")
	player.toggle_physics_debug()
	player.climb_ctrl.release(player.physics_pointers)
	wall.queue_free()
	var climb_ok := c_clip in ["Climb_Wall", "Ledge_Climb_Up", "Climb_Mantle"]
	if climbed_dy < 0.35 or not climb_ok or not (hand_l_hit or hand_r_hit):
		return _fail(
			"Tall cliff climbing/Hand-IK pointers failed: dy=%.2f clip=%s handL=%s handR=%s"
			% [climbed_dy, c_clip, hand_l_hit, hand_r_hit]
		)
	print(
		"CLIMB_AND_POINTERS_OK: boulder_no_airhang=ok mantle=ok climbed_dy=%.2fm hand_ik=(%s,%s)"
		% [climbed_dy, hand_l_hit, hand_r_hit]
	)
	return true


func _make_test_box(size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 2
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	body.add_child(cs)
	return body


func _verify_day_night_atmosphere(main: Node3D) -> bool:
	var atmo := main.get_node_or_null("DayNightAtmosphere") as DayNightAtmosphere
	var sun := main.get_node_or_null("SunLight") as DirectionalLight3D
	if atmo == null or sun == null:
		return _fail("Missing DayNightAtmosphere or SunLight")
	atmo.set_time_hours(17.4)
	var golden_night := atmo.is_night
	var golden_e := sun.light_energy
	atmo.set_time_hours(22.5)
	var night_flag := atmo.is_night
	var night_stars := atmo.current_night_factor
	atmo.set_time_hours(9.5)
	if golden_night or not night_flag or night_stars < 0.8 or golden_e < 0.6:
		return _fail("DayNightAtmosphere states invalid: golden_night=%s night=%s stars=%.2f" % [
			golden_night, night_flag, night_stars
		])
	print("DAY_NIGHT_ATMO_OK: golden_e=%.2f night_stars=%.2f" % [golden_e, night_stars])
	return true


func _verify_combat_states(player: MiyuPlayer) -> bool:
	player.ammo = MiyuPlayer.MAX_AMMO
	player.call("_try_fire")
	if player.ammo != MiyuPlayer.MAX_AMMO - 1 or not player.rifle_drawn:
		return _fail("Fire did not decrement ammo or draw rifle")
	player.call("_start_reload")
	if player.ammo != MiyuPlayer.MAX_AMMO:
		return _fail("Reload did not restore ammo")
	player.call("_toggle_death")
	if not player.is_dead:
		return _fail("Death toggle failed")
	player.call("_revive")
	if player.is_dead:
		return _fail("Revive failed")
	print("COMBAT_STATES_OK: fire/reload/death/revive verified")
	return true


func _verify_procedural_animation(builder: OpenWorldBuilder, player: MiyuPlayer) -> bool:
	var skel := player.anim_ctrl.skeleton
	var proc_idx := -1
	var rig_idx := -1
	for i in range(skel.get_child_count()):
		var c := skel.get_child(i)
		if c is MiyuProceduralModifier:
			proc_idx = i
		elif c is MiyuRigModifier:
			rig_idx = i
	if proc_idx < 0 or rig_idx < 0 or proc_idx > rig_idx:
		return _fail("SkeletonModifier3D order invalid: proc=%d rig=%d" % [proc_idx, rig_idx])

	# Search nearby for a dry sloped hillside point to test Foot IK.
	var slope_pos := Vector2.ZERO
	var best_slope := 0.0
	var sea := builder.get_sea_level()
	for iz in range(-10, 11):
		for ix in range(-10, 11):
			var tx := float(ix) * 8.0
			var tz := float(iz) * 8.0
			if builder.sample_height(tx, tz) < sea + 1.2:
				continue
			var s := 1.0 - builder.sample_normal(tx, tz).y
			if s > best_slope and s < 0.22:
				best_slope = s
				slope_pos = Vector2(tx, tz)
	var sy := builder.sample_height(slope_pos.x, slope_pos.y)
	builder.stream_around_sync(Vector3(slope_pos.x, sy, slope_pos.y), 1)
	player.set_spawn_point(Vector3(slope_pos.x, sy + 0.05, slope_pos.y), PI)
	player.velocity = Vector3.ZERO
	player.player_cam.yaw = 0.75
	player.player_cam.pitch = 0.42
	for _i in range(28):
		await physics_frame
		await process_frame
	var dbg := player.proc_anim.get_debug_state()
	var foot_diff := absf(float(dbg["foot_l_off"]) - float(dbg["foot_r_off"]))
	if float(dbg["foot_ik_weight"]) < 0.8 or foot_diff < 0.008:
		return _fail("Slope Foot IK inactive on hillside: %s" % dbg)
	if absf(float(dbg["look_yaw_deg"])) < 10.0:
		return _fail("Head Look-At yaw did not track camera: %s" % dbg)

	player.rifle_drawn = true
	player.player_cam.pitch = 0.46
	for _i in range(20):
		await physics_frame
		await process_frame
	dbg = player.proc_anim.get_debug_state()
	if float(dbg["aim_pitch_deg"]) < 12.0 or player.rifle_rig.aim_pitch_rad < 0.20:
		return _fail("Aim pitch did not propagate to procedural spine/rifle: %s" % dbg)

	player.proc_anim.add_landing_impulse(-8.5)
	for _i in range(3):
		await process_frame
	var dbg_land := player.proc_anim.get_debug_state()
	if float(dbg_land["pelvis_offset_y"]) > -0.015:
		return _fail("Landing squash impulse did not compress pelvis: %s" % dbg_land)

	print(
		"PROCEDURAL_ANIM_OK: slope_foot_diff=%.3fm look_yaw=%.1fdeg aim_pitch=%.1fdeg land_pelvis=%.3fm"
		% [
			foot_diff,
			float(dbg["look_yaw_deg"]),
			float(dbg["aim_pitch_deg"]),
			float(dbg_land["pelvis_offset_y"]),
		]
	)
	return true


func _fail(msg: String) -> bool:
	push_error(msg)
	quit(1)
	return false
