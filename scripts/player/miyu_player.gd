class_name MiyuPlayer
extends CharacterBody3D

const STAND_HEIGHT := 1.46
const CROUCH_HEIGHT := 1.12
const CAPSULE_RADIUS := 0.24
const GRAVITY := 18.0

const SPEED_WALK := 1.9
const SPEED_JOG := 3.6
const SPEED_RUN := 5.0
const SPEED_SPRINT := 6.8
const SPEED_CROUCH := 2.0
const SPEED_STEALTH_RUN := 3.6
const SPEED_AIM_WALK := 2.6
const SPEED_AIM_RUN := 4.4
const JUMP_VELOCITY := 6.8
const DODGE_SPEED := 7.6
const SPEED_SWIM := 3.2
const SPEED_SWIM_FAST := 4.8
const SWIM_ENTER_DEPTH := 0.90
const SWIM_EXIT_DEPTH := 0.62
const MAX_AMMO := 5

const COLLISION_MASK_SOLID := 1 | 2 | 16
const COLLISION_MASK_PLAYER := 1 | 2 | 16 | 32

var world_builder: OpenWorldBuilder
var spawn_point: Vector3 = Vector3.ZERO
var sea_level: float = WorldGenerator.SEA_LEVEL
var wave_surface_y: float = WorldGenerator.SEA_LEVEL
var rifle_drawn: bool = false
var is_crouching: bool = false
var is_kneeling: bool = false
var is_dead: bool = false
var is_wading: bool = false
var is_swimming: bool = false
var water_submersion: float = 0.0
var ammo: int = MAX_AMMO
var free_cam_active: bool = false
var outlines_enabled: bool = true
var mobile_move_vec: Vector2 = Vector2.ZERO
var mobile_sprint: bool = false
var mobile_aim: bool = false
var physics_pointers: MiyuPhysicsPointers = MiyuPhysicsPointers.new()
var climb_ctrl: MiyuClimbController = MiyuClimbController.new()
var physics_debug: MiyuPhysicsDebugOverlay

@onready var col_shape: CollisionShape3D = $CollisionShape3D
@onready var model_pivot: Node3D = $ModelPivot
@onready var anim_ctrl: MiyuAnimationController = $MiyuAnimationController
@onready var proc_anim: MiyuProceduralAnimator = $MiyuProceduralAnimator
@onready var rifle_rig: MiyuRifleRig = $MiyuRifleRig
@onready var player_cam: PlayerCamera = $PlayerCamera

var _capsule: CapsuleShape3D
var _facing_yaw: float = PI
var _coyote_timer: float = 0.0
var _jump_buf_timer: float = 0.0
var _was_grounded: bool = true
var _air_vy_min: float = 0.0
var _idle_time: float = 0.0
var _combat_timer: float = 0.0

var _action_lock: String = ""
var _action_timer: float = 0.0
var _action_total: float = 0.0
var _dodge_dir: Vector3 = Vector3.ZERO
var _fire_spread: float = 0.0
var _ripple_timer: float = 0.0
var _water_time: float = 0.0
var _air_anim_grace: float = 0.0
var _mobile_jump_held: bool = false
var _was_in_water: bool = false
var _just_entered_swim: bool = false


func _ready() -> void:
	collision_layer = 4
	collision_mask = COLLISION_MASK_PLAYER
	floor_max_angle = deg_to_rad(46.0)
	floor_snap_length = 0.42
	floor_constant_speed = true
	floor_block_on_wall = true
	safe_margin = 0.02
	wall_min_slide_angle = deg_to_rad(14.0)

	_capsule = CapsuleShape3D.new()
	_capsule.radius = CAPSULE_RADIUS
	_capsule.height = STAND_HEIGHT
	col_shape.shape = _capsule
	col_shape.position = Vector3(0.0, STAND_HEIGHT * 0.5, 0.0)

	var model_root := model_pivot.get_node_or_null("MiyuModel") as Node3D
	if model_root != null and anim_ctrl.setup(model_root):
		# Order matters: procedural pose/IK modifier must run before rifle/arm IK modifier.
		proc_anim.setup(anim_ctrl.skeleton)
		rifle_rig.setup(anim_ctrl.skeleton)
	model_pivot.rotation.y = _facing_yaw
	physics_debug = MiyuPhysicsDebugOverlay.new()
	physics_debug.name = "MiyuPhysicsDebugOverlay"
	add_child(physics_debug)
	player_cam.snap_to_target(global_position)


func toggle_physics_debug() -> bool:
	if physics_debug != null:
		physics_debug.visible = not physics_debug.visible
		return physics_debug.visible
	return false


func handle_mobile_action(action_name: String) -> void:
	if free_cam_active:
		return
	match action_name:
		"fire":
			if not is_dead:
				_try_fire()
		"jump":
			if is_dead:
				_revive()
			else:
				_jump_buf_timer = 0.15
				_mobile_jump_held = true
				is_kneeling = false
		"crouch":
			if climb_ctrl.is_climbing:
				climb_ctrl.release(physics_pointers)
			elif is_crouching:
				if _can_stand_up():
					is_crouching = false
			else:
				is_crouching = true
				is_kneeling = false
		"dodge":
			if not is_dead:
				_try_dodge()
		"reload":
			if not is_dead:
				_start_reload()
		"equip_toggle":
			if not is_dead:
				rifle_drawn = not rifle_drawn
		"outline_toggle":
			outlines_enabled = not outlines_enabled
			anim_ctrl.set_outlines_enabled(outlines_enabled)
			rifle_rig.set_outlines_enabled(outlines_enabled)
		"physics_debug":
			toggle_physics_debug()


func get_hud_snapshot() -> Dictionary:
	var stance := "Stand"
	if is_dead:
		stance = "Down"
	elif climb_ctrl.is_mantling:
		stance = "Mantle"
	elif climb_ctrl.is_climbing:
		stance = "Climb"
	elif is_swimming:
		stance = "Swim"
	elif is_kneeling:
		stance = "Kneel"
	elif not is_on_floor():
		stance = "Air"
	elif is_wading:
		stance = "Wade"
	elif _action_lock.begins_with("Dodge"):
		stance = "Dodge"
	elif is_crouching:
		stance = "Crouch"
	elif player_cam.is_aiming:
		stance = "Aim"
	return {
		"clip": anim_ctrl.current_clip,
		"stance": stance,
		"weapon": rifle_rig.get_mode_label(),
		"ammo": ammo,
		"max_ammo": MAX_AMMO,
		"crosshair": (player_cam.is_aiming or rifle_drawn) and not is_dead,
		"spread": _fire_spread + (velocity.length() / SPEED_SPRINT) * 0.45,
	}


func get_registered_clips() -> Array[String]:
	return anim_ctrl.get_clip_list()


func set_spawn_point(pos: Vector3, yaw_rad: float = PI) -> void:
	spawn_point = pos
	global_position = pos
	_facing_yaw = yaw_rad
	if model_pivot != null:
		model_pivot.rotation.y = _facing_yaw
	if player_cam != null:
		player_cam.yaw = yaw_rad + PI
		player_cam.snap_to_target(pos)


func _unhandled_input(event: InputEvent) -> void:
	if free_cam_active:
		return
	if event.is_action_pressed("procedural_toggle"):
		proc_anim.enabled = not proc_anim.enabled
	elif event.is_action_pressed("outline_toggle"):
		outlines_enabled = not outlines_enabled
		anim_ctrl.set_outlines_enabled(outlines_enabled)
		rifle_rig.set_outlines_enabled(outlines_enabled)
	elif event.is_action_pressed("death_toggle"):
		_toggle_death()
	elif event.is_action_pressed("hit_test") and not is_dead:
		_trigger_hit()
	elif is_dead:
		if event.is_action_pressed("jump"):
			_revive()
		return
	elif event.is_action_pressed("crouch"):
		if climb_ctrl.is_climbing:
			climb_ctrl.release(physics_pointers)
		elif is_crouching:
			if _can_stand_up():
				is_crouching = false
		else:
			is_crouching = true
			is_kneeling = false
	elif event.is_action_pressed("kneel"):
		is_kneeling = not is_kneeling
		if is_kneeling:
			is_crouching = false
			anim_ctrl.restart_clip("Kneel", 0.14)
	elif event.is_action_pressed("equip_toggle"):
		rifle_drawn = not rifle_drawn
	elif event.is_action_pressed("reload"):
		_start_reload()
	elif event.is_action_pressed("fire"):
		_try_fire()
	elif event.is_action_pressed("dodge"):
		_try_dodge()
	elif event.is_action_pressed("jump"):
		_jump_buf_timer = 0.14
		is_kneeling = false


func _physics_process(delta: float) -> void:
	if free_cam_active:
		velocity.y -= GRAVITY * delta
		move_and_slide()
		player_cam.update_follow(global_position, delta)
		return

	_water_time += delta
	_fire_spread = maxf(0.0, _fire_spread - delta * 2.2)
	_combat_timer = maxf(0.0, _combat_timer - delta)
	_jump_buf_timer = maxf(0.0, _jump_buf_timer - delta)
	if _jump_buf_timer <= 0.0 and velocity.y <= 0.0:
		_mobile_jump_held = false
	if is_on_floor():
		_coyote_timer = 0.13
		_air_anim_grace = 0.09
	else:
		_coyote_timer = maxf(0.0, _coyote_timer - delta)
		_air_anim_grace = maxf(0.0, _air_anim_grace - delta)
		_air_vy_min = minf(_air_vy_min, velocity.y)

	_update_capsule_height(delta)
	var is_aiming := (
		(Input.is_action_pressed("aim") or mobile_aim) and not is_dead and not is_kneeling
	)
	if is_aiming:
		rifle_drawn = true
		_combat_timer = 4.0
	player_cam.is_aiming = is_aiming
	player_cam.is_crouching = is_crouching or is_kneeling

	var input_vec := Vector2.ZERO
	if not is_dead:
		input_vec = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
		if mobile_move_vec.length_squared() > input_vec.length_squared():
			input_vec = mobile_move_vec
	var cam_fwd := player_cam.get_forward_xz()
	var cam_right := player_cam.get_right_xz()
	var move_dir := (cam_right * input_vec.x - cam_fwd * input_vec.y)
	if move_dir.length_squared() > 1.0:
		move_dir = move_dir.normalized()

	if _action_timer > 0.0:
		_action_timer -= delta
		if _action_timer <= 0.0:
			_action_lock = ""

	_update_water_state(delta)
	climb_ctrl.tick_cooldown(delta)
	var sprinting_now := (
		(Input.is_action_pressed("sprint") or mobile_sprint) and move_dir.length_squared() > 0.05
	)
	if not is_dead and not climb_ctrl.is_climbing:
		var jump_grab := _jump_buf_timer > 0.0
		# Allow climbing tall cliffs on wall push/jump/air, AND allow vaulting out of water onto rocks/banks on Jump!
		var can_grab := (jump_grab if is_swimming else (not is_on_floor() or is_on_wall() or jump_grab))
		if (move_dir.length_squared() > 0.08 or jump_grab) and can_grab:
			var from_water := is_swimming or water_submersion > 0.45
			if climb_ctrl.try_engage(self, physics_pointers, move_dir, _facing_yaw, jump_grab, from_water):
				if is_swimming:
					_spawn_water_ripple(global_position, 1.30)
				is_swimming = false
				is_wading = false
				is_crouching = false
				is_kneeling = false
				_action_lock = ""
				_jump_buf_timer = 0.0
		elif not is_swimming and physics_debug != null and physics_debug.visible:
			var probe_d := Vector3(sin(_facing_yaw), 0.0, cos(_facing_yaw))
			physics_pointers.probe_wall_sensors(
				self, probe_d, MiyuClimbController.GRAB_REACH, MiyuClimbController.HEAD_GRAB_REACH
			)

	if climb_ctrl.is_climbing and not is_dead:
		floor_snap_length = 0.0
		if _jump_buf_timer > 0.0:
			_jump_buf_timer = 0.0
			var kick := climb_ctrl.jump_off(self, physics_pointers, input_vec)
			if kick.length_squared() > 0.1:
				velocity = kick
				_facing_yaw = atan2(kick.x, kick.z)
				_action_lock = "Jump_Start"
				_action_timer = 0.34
				_action_total = 0.34
				anim_ctrl.restart_clip("Jump_Start", 0.06, 1.55, 0.14)
		if climb_ctrl.is_climbing:
			var c_res := climb_ctrl.step_climb(
				self, physics_pointers, input_vec, sprinting_now, delta
			)
			_facing_yaw = lerp_angle(_facing_yaw, float(c_res["facing_yaw"]), 1.0 - exp(-14.0 * delta))
			model_pivot.rotation.y = _facing_yaw
	else:
		if not is_dead:
			_apply_movement(delta, input_vec, move_dir, is_aiming)
		else:
			velocity.x = lerpf(velocity.x, 0.0, 1.0 - exp(-8.0 * delta))
			velocity.z = lerpf(velocity.z, 0.0, 1.0 - exp(-8.0 * delta))

		if is_swimming:
			floor_snap_length = 0.0
			var splashed := MiyuMotionPhysics.step_swim_buoyancy(
				self, wave_surface_y, _just_entered_swim, delta
			)
			_just_entered_swim = false
			if splashed:
				_spawn_water_ripple(global_position, 1.85)
		else:
			floor_snap_length = 0.0 if velocity.y > 0.2 else 0.46
			var jump_held := Input.is_action_pressed("jump") or _mobile_jump_held
			MiyuMotionPhysics.step_vertical_gravity(self, jump_held, water_submersion, delta)
		move_and_slide()
		if not is_dead and not is_swimming and not _action_lock.begins_with("Dodge"):
			MiyuMotionPhysics.try_step_up(self, move_dir, CAPSULE_RADIUS, delta)

	if global_position.y < -10.0:
		set_spawn_point(spawn_point, _facing_yaw)
		velocity = Vector3.ZERO

	var grounded := is_on_floor()
	if grounded and not _was_grounded:
		_on_land(_air_vy_min)
		_air_vy_min = 0.0
	_was_grounded = grounded

	rifle_rig.world_floor_y = global_position.y
	_update_animation(delta, input_vec, move_dir, is_aiming)
	var char_fwd := model_pivot.global_transform.basis.z.normalized()
	var char_right := -model_pivot.global_transform.basis.x.normalized()
	proc_anim.set_motion_state({
		"velocity": velocity,
		"grounded": grounded,
		"aiming": is_aiming,
		"crouching": is_crouching,
		"kneeling": is_kneeling,
		"dead": is_dead,
		"swimming": is_swimming,
		"climbing": climb_ctrl.is_climbing,
		"mantling": climb_ctrl.is_mantling,
		"wall_normal": climb_ctrl.wall_normal,
		"wall_slope_pitch": climb_ctrl.wall_slope_pitch,
		"at_ledge_lip": climb_ctrl.at_ledge_lip,
		"ledge_lip_y": climb_ctrl.ledge_lip_y,
		"pointers": physics_pointers,
		"rifle_drawn": rifle_drawn,
		"clip": anim_ctrl.current_clip,
		"cam_fwd": player_cam.get_forward_xz(),
		"cam_pitch": player_cam.pitch,
		"char_fwd": char_fwd,
		"char_right": char_right,
		"char_yaw": _facing_yaw,
		"root_y": global_position.y,
		"rid": get_rid(),
		"world": get_world_3d(),
	})
	rifle_rig.is_aiming = is_aiming
	rifle_rig.aim_pitch_rad = proc_anim.get_active_aim_pitch()
	anim_ctrl.update_face(delta, is_dead)
	if physics_debug != null and physics_debug.visible:
		physics_debug.update_overlay(self, physics_pointers, CAPSULE_RADIUS, _capsule.height)
	player_cam.update_follow(global_position, delta)


func _apply_movement(
	delta: float, input_vec: Vector2, move_dir: Vector3, is_aiming: bool
) -> void:
	if _action_lock.begins_with("Dodge"):
		var d_vel := MiyuMotionPhysics.compute_dodge_velocity(
			self, _dodge_dir, _action_timer, _action_total, DODGE_SPEED
		)
		velocity.x = d_vel.x
		velocity.z = d_vel.z
		return
	if _action_lock in ["Hit_Chest"]:
		velocity.x = lerpf(velocity.x, 0.0, 1.0 - exp(-9.0 * delta))
		velocity.z = lerpf(velocity.z, 0.0, 1.0 - exp(-9.0 * delta))
		return

	if _jump_buf_timer > 0.0 and (_coyote_timer > 0.0 or is_swimming):
		_jump_buf_timer = 0.0
		_coyote_timer = 0.0
		_air_anim_grace = 0.0
		if is_crouching and _can_stand_up():
			is_crouching = false
		velocity.y = JUMP_VELOCITY * (0.84 if is_swimming else 1.0)
		if is_swimming:
			_spawn_water_ripple(global_position, 1.45)
		var spd_xz := Vector2(velocity.x, velocity.z).length()
		var jclip := "Jump_Running" if spd_xz > SPEED_JOG else "Jump_Start"
		_action_lock = jclip
		_action_timer = 0.34 if jclip == "Jump_Start" else 0.42
		_action_total = _action_timer
		if jclip == "Jump_Start":
			# Skip initial ground-crouch anticipation so Miyu springs upward immediately.
			anim_ctrl.restart_clip(jclip, 0.06, 1.55, 0.14)
		else:
			anim_ctrl.restart_clip(jclip, 0.08, 1.15)
		proc_anim.add_jump_impulse()

	var sprinting := (
		(Input.is_action_pressed("sprint") or mobile_sprint) and move_dir.length_squared() > 0.05
	)
	var walking := Input.is_action_pressed("walk_slow")
	var target_speed := SPEED_RUN
	if is_kneeling and move_dir.length_squared() > 0.05:
		is_kneeling = false
	if is_swimming:
		target_speed = SPEED_SWIM_FAST if sprinting else SPEED_SWIM
		is_crouching = false
		is_kneeling = false
	elif is_kneeling:
		target_speed = 0.0
	elif is_crouching:
		target_speed = SPEED_STEALTH_RUN if sprinting else SPEED_CROUCH
	elif is_aiming or rifle_drawn:
		target_speed = SPEED_AIM_RUN if sprinting else SPEED_AIM_WALK
	elif walking:
		target_speed = SPEED_WALK
	elif sprinting:
		target_speed = SPEED_SPRINT
	elif input_vec.length() > 0.1 and absf(input_vec.x) > 0.6 and absf(input_vec.y) < 0.25:
		target_speed = SPEED_JOG

	var in_foliage := (
		world_builder != null and is_on_floor() and world_builder.is_in_dense_foliage(global_position)
	)
	MiyuMotionPhysics.step_horizontal_velocity(
		self,
		move_dir,
		target_speed,
		input_vec.length(),
		is_swimming,
		water_submersion,
		SWIM_ENTER_DEPTH,
		in_foliage,
		delta
	)

	if is_aiming or _action_lock in ["Rifle_Fire", "Rifle_Reload"]:
		var aim_yaw := atan2(player_cam.get_forward_xz().x, player_cam.get_forward_xz().z)
		_facing_yaw = lerp_angle(_facing_yaw, aim_yaw, 1.0 - exp(-16.0 * delta))
	elif move_dir.length_squared() > 0.04:
		var target_yaw := atan2(move_dir.x, move_dir.z)
		var turn_rate := 8.5 if is_swimming else 13.5
		_facing_yaw = lerp_angle(_facing_yaw, target_yaw, 1.0 - exp(-turn_rate * delta))
	model_pivot.rotation.y = _facing_yaw


func _update_animation(
	delta: float, input_vec: Vector2, move_dir: Vector3, is_aiming: bool
) -> void:
	if is_dead:
		rifle_rig.current_mode = MiyuRifleRig.Mode.SLING
		rifle_rig.current_clip = "Death"
		anim_ctrl.play_clip("Death", 0.16)
		anim_ctrl.set_expression("Close")
		return

	var clip := "Idle_Subtle"
	var speed_xz := Vector2(velocity.x, velocity.z).length()
	var sprinting := (
		(Input.is_action_pressed("sprint") or mobile_sprint) and move_dir.length_squared() > 0.05
	)
	var walking := Input.is_action_pressed("walk_slow")

	if climb_ctrl.is_climbing:
		clip = climb_ctrl.climb_clip
	elif _action_lock != "":
		clip = _action_lock
	elif is_swimming:
		if speed_xz < 0.35:
			clip = "Swim_Idle"
		elif sprinting or speed_xz >= 3.8:
			clip = "Swim_Fast"
		else:
			clip = "Swim_Forward"
	elif not is_on_floor() and _air_anim_grace <= 0.0:
		clip = "Jump_Air"
	elif is_kneeling:
		clip = "Kneel"
	elif is_crouching:
		if speed_xz < 0.25:
			clip = "Crouch_Idle"
		elif sprinting:
			clip = "Stealth_Run"
		elif walking:
			clip = "Stealth_Walk_Stand"
		else:
			clip = "Sneak_Walk"
	elif (is_aiming or rifle_drawn) and speed_xz < 0.25:
		clip = "Rifle_Idle"
	elif is_aiming or rifle_drawn:
		if input_vec.y > 0.55 and absf(input_vec.x) < 0.45:
			clip = "Walk_Backwards"
		elif absf(input_vec.x) > 0.72 and absf(input_vec.y) < 0.35 and not sprinting:
			clip = "Strafe_Left" if input_vec.x < 0.0 else "Strafe_Right"
		else:
			clip = "Rifle_Run" if sprinting else "Rifle_Walk"
	elif speed_xz > 0.25:
		_idle_time = 0.0
		if sprinting:
			clip = "Sprint"
		elif walking:
			clip = "Walk"
		elif speed_xz > SPEED_JOG + 0.55:
			clip = "Run"
		else:
			clip = "Jog"
	else:
		_idle_time += delta
		clip = "Idle_Alert" if (_combat_timer > 0.0 or fmod(_idle_time, 12.0) > 6.5) else "Idle_Subtle"

	var want_rifle := clip.begins_with("Rifle_")
	if clip == "Rifle_Reload":
		rifle_rig.current_mode = MiyuRifleRig.Mode.RELOAD
	elif want_rifle:
		rifle_rig.current_mode = MiyuRifleRig.Mode.TWO_HAND
	else:
		rifle_rig.current_mode = MiyuRifleRig.Mode.SLING
	rifle_rig.current_clip = clip
	var play_spd := 1.0
	if climb_ctrl.is_climbing:
		play_spd = climb_ctrl.climb_anim_speed
	elif clip == "Dodge_Roll":
		play_spd = 2.0
	elif clip == "Jump_Start":
		play_spd = 1.55
	else:
		play_spd = MiyuMotionPhysics.compute_locomotion_anim_speed(clip, speed_xz)
	anim_ctrl.play_clip(clip, 0.14 if not _action_lock.begins_with("Dodge") else 0.08, play_spd)

	if clip == "Hit_Chest":
		anim_ctrl.set_expression("Surprised")
	elif want_rifle or is_aiming:
		anim_ctrl.set_expression("Serious")
	else:
		anim_ctrl.set_expression("")


func _on_land(impact_vy: float) -> void:
	proc_anim.add_landing_impulse(impact_vy)
	if impact_vy < -11.5:
		player_cam.add_landing_dip(0.18)
		_trigger_hit()
	elif impact_vy < -3.2:
		player_cam.add_landing_dip(clampf(-impact_vy * 0.015, 0.04, 0.14))
		_action_lock = "Jump_Land"
		_action_timer = 0.34
		anim_ctrl.restart_clip("Jump_Land", 0.06)


func _try_fire() -> void:
	if (
		_action_lock in ["Rifle_Fire", "Rifle_Reload", "Hit_Chest"]
		or _action_lock.begins_with("Dodge")
	):
		return
	if ammo <= 0:
		_start_reload()
		return
	rifle_drawn = true
	_combat_timer = 5.0
	ammo -= 1
	_fire_spread = minf(1.0, _fire_spread + 0.55)
	_action_lock = "Rifle_Fire"
	_action_timer = 0.45
	anim_ctrl.restart_clip("Rifle_Fire", 0.05)
	rifle_rig.trigger_muzzle_flash()
	proc_anim.add_recoil_impulse(1.0)
	player_cam.add_recoil(0.032, 0.010)
	_cast_bullet_impact()


func _start_reload() -> void:
	if ammo >= MAX_AMMO or _action_lock == "Rifle_Reload" or is_dead:
		return
	rifle_drawn = true
	_combat_timer = 5.0
	_action_lock = "Rifle_Reload"
	_action_timer = 2.45
	anim_ctrl.restart_clip("Rifle_Reload", 0.10)
	ammo = MAX_AMMO


func _try_dodge() -> void:
	if not is_on_floor() or _action_lock.begins_with("Dodge"):
		return
	var iv := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	if iv.length_squared() < mobile_move_vec.length_squared():
		iv = mobile_move_vec
	var fwd := player_cam.get_forward_xz()
	var right := player_cam.get_right_xz()
	var clip := "Dodge_Roll"
	if iv.y > 0.4:
		clip = "Dodge_Back"
		_dodge_dir = -fwd
	elif iv.x < -0.4:
		clip = "Dodge_Left"
		_dodge_dir = -right
	elif iv.x > 0.4:
		clip = "Dodge_Right"
		_dodge_dir = right
	else:
		_dodge_dir = fwd
	_facing_yaw = atan2(_dodge_dir.x, _dodge_dir.z) if clip == "Dodge_Roll" else _facing_yaw
	_action_lock = clip
	if clip == "Dodge_Roll":
		_action_timer = 0.86
		_action_total = 0.86
		anim_ctrl.restart_clip(clip, 0.06, 2.0)
	else:
		_action_timer = 0.55
		_action_total = 0.55
		anim_ctrl.restart_clip(clip, 0.06, 1.15)


func _trigger_hit() -> void:
	_action_lock = "Hit_Chest"
	_action_timer = 0.42
	anim_ctrl.restart_clip("Hit_Chest", 0.05)
	proc_anim.add_hit_impulse()
	player_cam.add_recoil(0.045, 0.028)


func _toggle_death() -> void:
	if is_dead:
		_revive()
	else:
		is_dead = true
		_action_lock = ""
		_action_timer = 0.0
		anim_ctrl.restart_clip("Death", 0.12)


func _revive() -> void:
	is_dead = false
	_action_lock = ""
	_action_timer = 0.0
	ammo = MAX_AMMO
	anim_ctrl.play_clip("Idle_Subtle", 0.20)


func _update_capsule_height(delta: float) -> void:
	# Raise & slim collision capsule onto upper torso while climbing so lower boulder bulges
	# never wedge Miyu's chest and hands away from sloped rock faces (legs use MiyuClimbIK).
	var climbing_wall := climb_ctrl.is_climbing and not climb_ctrl.is_mantling
	var target_r := 0.17 if climbing_wall else CAPSULE_RADIUS
	var target_h := 0.72 if climbing_wall else (CROUCH_HEIGHT if (is_crouching or is_kneeling) else STAND_HEIGHT)
	var target_cy := 0.96 if climbing_wall else (target_h * 0.5)
	var sm := 1.0 - exp(-16.0 * delta)
	if absf(_capsule.radius - target_r) > 0.002:
		_capsule.radius = lerpf(_capsule.radius, target_r, sm)
	if absf(_capsule.height - target_h) > 0.003 or absf(col_shape.position.y - target_cy) > 0.003:
		_capsule.height = lerpf(_capsule.height, target_h, sm)
		col_shape.position.y = lerpf(col_shape.position.y, target_cy, sm)


func _can_stand_up() -> bool:
	var space := get_world_3d().direct_space_state
	var q := PhysicsShapeQueryParameters3D.new()
	var test := CapsuleShape3D.new()
	test.radius = CAPSULE_RADIUS * 0.92
	test.height = STAND_HEIGHT
	q.shape = test
	q.transform = Transform3D(Basis.IDENTITY, global_position + Vector3(0.0, STAND_HEIGHT * 0.5, 0.0))
	q.collision_mask = COLLISION_MASK_SOLID
	q.exclude = [get_rid()]
	return space.intersect_shape(q, 1).is_empty()


func _cast_bullet_impact() -> void:
	var cam := player_cam.cam
	if cam == null:
		return
	var origin := cam.global_position
	var end := origin + (-cam.global_transform.basis.z) * 140.0
	var q := PhysicsRayQueryParameters3D.create(origin, end, COLLISION_MASK_SOLID, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return
	var puff := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 0.14
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.95, 0.88, 0.72, 0.85)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sph.material = mat
	puff.mesh = sph
	puff.top_level = true
	get_parent().add_child(puff)
	puff.global_position = hit["position"]
	var tw := puff.create_tween()
	tw.set_parallel(true)
	tw.tween_property(puff, "scale", Vector3.ONE * 2.8, 0.28)
	tw.tween_property(mat, "albedo_color:a", 0.0, 0.28)
	tw.chain().tween_callback(puff.queue_free)


func _update_water_state(delta: float) -> void:
	var floor_y := (
		world_builder.sample_height(global_position.x, global_position.z)
		if world_builder != null
		else (global_position.y - 2.0)
	)
	wave_surface_y = MiyuMotionPhysics.sample_wave_surface_y(
		global_position, sea_level, floor_y, _water_time
	)
	water_submersion = maxf(0.0, wave_surface_y - global_position.y)
	var prev_swim := is_swimming
	if is_dead:
		is_swimming = false
	elif is_swimming:
		# Hysteresis prevents prone buoyancy from ever oscillating in and out of Swim/Jump_Air.
		if is_on_floor() and water_submersion < 0.78:
			is_swimming = false
		elif water_submersion < SWIM_EXIT_DEPTH:
			is_swimming = false
	elif water_submersion >= SWIM_ENTER_DEPTH:
		is_swimming = true
	_just_entered_swim = is_swimming and not prev_swim
	is_wading = water_submersion > 0.08 and not is_swimming
	var in_water := water_submersion > 0.08
	physics_pointers.set_water_pointer(global_position, wave_surface_y, in_water)
	if in_water and not _was_in_water:
		_spawn_water_ripple(global_position, 1.35)
	_was_in_water = in_water
	if not in_water:
		return
	var spd := Vector2(velocity.x, velocity.z).length()
	_ripple_timer -= delta
	if _ripple_timer <= 0.0 and (spd > 0.45 or is_swimming):
		_ripple_timer = 0.34 if spd > 1.8 else 0.72
		_spawn_water_ripple(global_position, 1.15 if is_swimming else 0.90)


func _spawn_water_ripple(world_pos: Vector3, scale_mult: float) -> void:
	if get_parent() == null:
		return
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.255
	torus.outer_radius = 0.275
	torus.rings = 28
	torus.ring_segments = 4
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.95, 0.99, 1.0, 0.52)
	torus.material = mat
	ring.mesh = torus
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.top_level = true
	get_parent().add_child(ring)
	ring.global_position = Vector3(world_pos.x, wave_surface_y + 0.04, world_pos.z)
	ring.scale = Vector3(0.45, 0.15, 0.45) * scale_mult
	var tw := ring.create_tween()
	tw.set_parallel(true)
	tw.tween_property(ring, "scale", Vector3(2.8, 0.15, 2.8) * scale_mult, 0.65)
	tw.tween_property(mat, "albedo_color:a", 0.0, 0.65)
	tw.chain().tween_callback(ring.queue_free)
