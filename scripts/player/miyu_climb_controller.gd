class_name MiyuClimbController
extends RefCounted

## Height-aware cliff/wall climbing and boulder mantling driven by MiyuPhysicsPointers.
## Prevents short waist-high boulders from ever triggering overhead Ledge_Hang in empty sky.

const CLIMB_SPEED := 2.15
const CLIMB_FAST_SPEED := 2.95
const SHIMMY_SPEED := 1.70
const WALL_OFFSET := 0.36
const MAX_WALL_NORMAL_Y := 0.76
const MAX_MANTLE_WALL_NY := 0.84
const GRAB_REACH := 1.06
const HEAD_GRAB_REACH := 1.38
const REGRAB_COOLDOWN := 0.38

# Ledge height thresholds relative to player's feet.
const MANTLE_MIN_HEIGHT := 0.40
const MANTLE_MAX_HEIGHT := 1.68
const HANG_MIN_HEIGHT := 1.44
const HANG_MAX_HEIGHT := 2.10
const HANG_HAND_OFFSET := 1.62

var is_climbing: bool = false
var is_mantling: bool = false
var at_ledge_lip: bool = false
var wall_normal: Vector3 = Vector3.FORWARD
var wall_slope_pitch: float = 0.0
var ledge_lip_y: float = 0.0
var climb_clip: String = "Climb_Idle"
var climb_anim_speed: float = 1.0

var _cooldown: float = 0.0
var _mantle_start: Vector3 = Vector3.ZERO
var _mantle_end: Vector3 = Vector3.ZERO
var _mantle_t: float = 0.0
var _mantle_dur: float = 0.56


func tick_cooldown(delta: float) -> void:
	_cooldown = maxf(0.0, _cooldown - delta)


func try_engage(
	player: CharacterBody3D,
	pointers: MiyuPhysicsPointers,
	move_dir: Vector3,
	facing_yaw: float,
	jump_pressed: bool
) -> bool:
	if is_climbing or is_mantling or _cooldown > 0.0:
		return false
	var fwd := Vector3(sin(facing_yaw), 0.0, cos(facing_yaw))
	var probe_dir := move_dir.normalized() if move_dir.length_squared() > 0.04 else fwd
	if move_dir.length_squared() < 0.04 and not jump_pressed:
		return false

	pointers.probe_wall_sensors(player, probe_dir, GRAB_REACH, HEAD_GRAB_REACH)
	if not bool(pointers.chest["active"]):
		return false
	var nrm := pointers.chest["normal"] as Vector3
	var max_ny := MAX_MANTLE_WALL_NY if jump_pressed else MAX_WALL_NORMAL_Y
	if nrm.y >= max_ny or probe_dir.dot(-nrm) < 0.30:
		return false

	var flat_n := Vector3(nrm.x, 0.0, nrm.z).normalized()
	if flat_n.length_squared() < 0.1:
		flat_n = -probe_dir

	# Case A: Short boulder/rock (head sensor sees open sky above the rock!).
	# NEVER enter Ledge_Hang with arms in thin air; only mantle onto it on explicit Space press.
	if not bool(pointers.head["active"]):
		if jump_pressed and bool(pointers.ledge_top["active"]):
			var top_p := pointers.ledge_top["pos"] as Vector3
			var lift := top_p.y - player.global_position.y
			if lift >= MANTLE_MIN_HEIGHT and lift <= MANTLE_MAX_HEIGHT:
				wall_normal = flat_n
				wall_slope_pitch = 0.0
				_begin_mantle(player, top_p + Vector3(0.0, 0.06, 0.0))
				return true
		return false

	# Case B: Real tall cliff/wall (BOTH chest & overhead head sensors hit solid steep rock!).
	var head_nrm := pointers.head["normal"] as Vector3
	if nrm.y >= MAX_WALL_NORMAL_Y or head_nrm.y >= MAX_WALL_NORMAL_Y + 0.08:
		# Tapered rock top above head height: allow mantle on Jump press instead of failing completely.
		if jump_pressed and bool(pointers.ledge_top["active"]):
			var top_p := pointers.ledge_top["pos"] as Vector3
			var lift := top_p.y - player.global_position.y
			if lift >= MANTLE_MIN_HEIGHT and lift <= MANTLE_MAX_HEIGHT:
				wall_normal = flat_n
				wall_slope_pitch = 0.0
				_begin_mantle(player, top_p + Vector3(0.0, 0.06, 0.0))
				return true
		return false

	is_climbing = true
	at_ledge_lip = false
	wall_normal = flat_n
	wall_slope_pitch = _compute_slope_pitch(nrm)
	var p := pointers.chest["pos"] as Vector3
	player.global_position.x = p.x + wall_normal.x * WALL_OFFSET
	player.global_position.z = p.z + wall_normal.z * WALL_OFFSET
	player.velocity = Vector3.ZERO
	climb_clip = "Climb_Idle"
	return true


func step_climb(
	player: CharacterBody3D,
	pointers: MiyuPhysicsPointers,
	input_vec: Vector2,
	sprinting: bool,
	delta: float
) -> Dictionary:
	if is_mantling:
		return _step_mantle(player, delta)

	var into_wall := -wall_normal
	pointers.probe_wall_sensors(player, into_wall, 1.18, 1.44)
	var chest_ok := bool(pointers.chest["active"])
	var head_ok := bool(pointers.head["active"])
	var ledge_ok := bool(pointers.ledge_top["active"])

	if not chest_ok:
		if ledge_ok:
			var top_p := pointers.ledge_top["pos"] as Vector3
			if top_p.y - player.global_position.y <= MANTLE_MAX_HEIGHT + 0.55:
				_begin_mantle(player, top_p + Vector3(0.0, 0.06, 0.0))
				return {"facing_yaw": atan2(into_wall.x, into_wall.z), "exited": false}
		release(pointers)
		return {"facing_yaw": atan2(into_wall.x, into_wall.z), "exited": true}

	var nrm := pointers.chest["normal"] as Vector3
	if nrm.y >= MAX_WALL_NORMAL_Y + 0.08:
		release(pointers)
		return {"facing_yaw": atan2(into_wall.x, into_wall.z), "exited": true}

	var flat_n := Vector3(nrm.x, 0.0, nrm.z).normalized()
	if flat_n.length_squared() > 0.1:
		wall_normal = wall_normal.slerp(flat_n, 1.0 - exp(-12.0 * delta)).normalized()
	wall_slope_pitch = lerpf(wall_slope_pitch, _compute_slope_pitch(nrm), 1.0 - exp(-10.0 * delta))
	into_wall = -wall_normal

	# True ledge lip exists ONLY when overhead misses AND ledge_top detects real rock at hand height.
	var ledge_lift := 0.0
	if ledge_ok:
		ledge_lip_y = (pointers.ledge_top["pos"] as Vector3).y
		ledge_lift = ledge_lip_y - player.global_position.y
	var real_ledge := (
		not head_ok
		and ledge_ok
		and ledge_lift >= HANG_MIN_HEIGHT
		and ledge_lift <= HANG_MAX_HEIGHT
		and not player.is_on_floor()
	)
	at_ledge_lip = real_ledge

	# If short rock slipped below real hang height while on ground, exit cleanly instead of air-hang!
	if not head_ok and not real_ledge:
		if ledge_ok and (-input_vec.y) > 0.15 and ledge_lift >= MANTLE_MIN_HEIGHT:
			var top_p := pointers.ledge_top["pos"] as Vector3
			_begin_mantle(player, top_p + Vector3(0.0, 0.06, 0.0))
			return {"facing_yaw": atan2(into_wall.x, into_wall.z), "exited": false}
		if player.is_on_floor() or not ledge_ok:
			release(pointers)
			return {"facing_yaw": atan2(into_wall.x, into_wall.z), "exited": true}

	var climb_up_in := -input_vec.y
	if at_ledge_lip and climb_up_in > 0.18 and ledge_ok:
		var top_p := pointers.ledge_top["pos"] as Vector3
		_begin_mantle(player, top_p + Vector3(0.0, 0.06, 0.0))
		return {"facing_yaw": atan2(into_wall.x, into_wall.z), "exited": false}

	var wall_right := Vector3.UP.cross(wall_normal).normalized()
	var up_spd := CLIMB_FAST_SPEED if sprinting else CLIMB_SPEED
	var target_vel := Vector3.UP * (climb_up_in * up_spd) + wall_right * (input_vec.x * SHIMMY_SPEED)

	# Lock vertical height cleanly at a real ledge lip so raised hands grip the rock edge.
	if at_ledge_lip and climb_up_in >= -0.15:
		var ideal_y := ledge_lip_y - HANG_HAND_OFFSET
		target_vel.y = clampf((ideal_y - player.global_position.y) * 10.0, -2.5, 2.5)

	var hit_p := pointers.chest["pos"] as Vector3
	var dist_err := (player.global_position - hit_p).dot(wall_normal) - WALL_OFFSET
	target_vel -= wall_normal * clampf(dist_err * 9.0, -2.5, 2.5)

	player.velocity = player.velocity.lerp(target_vel, 1.0 - exp(-14.0 * delta))
	player.move_and_slide()

	if climb_up_in < -0.25 and player.is_on_floor():
		release(pointers)
		return {"facing_yaw": atan2(into_wall.x, into_wall.z), "exited": true}

	var move_mag := Vector2(input_vec.x, climb_up_in).length()
	if move_mag > 0.18:
		climb_clip = "Climb_Wall"
		if climb_up_in < -0.20:
			climb_anim_speed = -0.95
		else:
			climb_anim_speed = 1.30 if sprinting else 1.05
	elif at_ledge_lip:
		climb_clip = "Ledge_Hang"
		climb_anim_speed = 1.0
	else:
		climb_clip = "Climb_Idle"
		climb_anim_speed = 1.0

	return {"facing_yaw": atan2(into_wall.x, into_wall.z), "exited": false}


func jump_off(player: CharacterBody3D, pointers: MiyuPhysicsPointers) -> Vector3:
	if is_mantling:
		return Vector3.ZERO
	if at_ledge_lip and bool(pointers.ledge_top["active"]):
		var top_p := pointers.ledge_top["pos"] as Vector3
		_begin_mantle(player, top_p + Vector3(0.0, 0.06, 0.0))
		return Vector3.ZERO
	var kick := wall_normal * 4.2 + Vector3.UP * 6.0
	release(pointers)
	return kick


func release(pointers: MiyuPhysicsPointers = null) -> void:
	is_climbing = false
	is_mantling = false
	at_ledge_lip = false
	wall_slope_pitch = 0.0
	_cooldown = REGRAB_COOLDOWN
	if pointers != null:
		pointers.clear_hand_pointers()


func _begin_mantle(player: CharacterBody3D, target_pos: Vector3) -> void:
	is_climbing = true
	is_mantling = true
	at_ledge_lip = false
	_mantle_start = player.global_position
	_mantle_end = target_pos
	_mantle_t = 0.0
	var lift := target_pos.y - _mantle_start.y
	if lift > 1.30:
		climb_clip = "Ledge_Climb_Up"
		_mantle_dur = 1.15
		climb_anim_speed = 1.22
	else:
		climb_clip = "Climb_Mantle"
		_mantle_dur = 0.62
		climb_anim_speed = 1.0
	player.velocity = Vector3.ZERO


func _step_mantle(player: CharacterBody3D, delta: float) -> Dictionary:
	_mantle_t = minf(1.0, _mantle_t + delta / maxf(_mantle_dur, 0.1))
	var up_u := smoothstep(0.0, 0.65, _mantle_t)
	var fwd_u := smoothstep(0.30, 1.0, _mantle_t)
	player.global_position = Vector3(
		lerpf(_mantle_start.x, _mantle_end.x, fwd_u),
		lerpf(_mantle_start.y, _mantle_end.y, up_u),
		lerpf(_mantle_start.z, _mantle_end.z, fwd_u)
	)
	player.velocity = Vector3.ZERO
	var into_wall := -wall_normal
	if _mantle_t >= 1.0:
		release()
		return {"facing_yaw": atan2(into_wall.x, into_wall.z), "exited": true}
	return {"facing_yaw": atan2(into_wall.x, into_wall.z), "exited": false}


func _compute_slope_pitch(nrm: Vector3) -> float:
	# Tilt torso slightly backward/forward to match angled cliffs (never more than 32 deg).
	return clampf(asin(clampf(nrm.y, 0.0, 0.55)), 0.0, deg_to_rad(32.0))
