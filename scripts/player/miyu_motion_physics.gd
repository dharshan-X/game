class_name MiyuMotionPhysics
extends RefCounted

## Handles grounded locomotion traction, slope dynamics, low-obstacle step-up assist,
## variable-height jump gravity, dodge curves, and hydrodynamic wave buoyancy/drag.

const GRAVITY_RISE := 18.2
const GRAVITY_SHORT_HOP := 29.5
const GRAVITY_FALL := 24.2
const MAX_FALL_SPEED := 28.0

const ACCEL_GROUND := 15.5
const BRAKE_GROUND := 21.0
const TURN_GROUND := 25.0
const ACCEL_AIR := 5.6
const DRAG_AIR := 1.3
const ACCEL_SWIM := 6.2
const DRAG_SWIM := 3.4

const STEP_MAX_HEIGHT := 0.34
const STEP_MIN_HEIGHT := 0.05
const STEP_PROBE_MASK := 1 | 2 | 16

const CLIP_BASE_SPEEDS := {
	"Walk": 1.85,
	"Walk_Backwards": 2.10,
	"Strafe_Left": 2.50,
	"Strafe_Right": 2.50,
	"Jog": 3.55,
	"Run": 5.00,
	"Sprint": 6.80,
	"Sneak_Walk": 2.00,
	"Stealth_Walk_Stand": 1.85,
	"Stealth_Run": 3.60,
	"Rifle_Walk": 2.60,
	"Rifle_Run": 4.40,
	"Swim_Forward": 3.15,
	"Swim_Fast": 4.75,
}


static func sample_wave_surface_y(
	pos: Vector3, sea_level: float, floor_y: float, time_sec: float
) -> float:
	var depth := maxf(0.0, sea_level - floor_y)
	var open_w := smoothstep(0.25, 2.20, depth)
	var w1 := sin(pos.x * 0.24 + pos.z * 0.17 + time_sec * 1.45)
	var w2 := cos(pos.x * 0.15 - pos.z * 0.29 + time_sec * 1.12)
	return sea_level + (w1 * 0.60 + w2 * 0.40) * 0.14 * open_w


static func step_horizontal_velocity(
	player: CharacterBody3D,
	move_dir: Vector3,
	base_target_speed: float,
	input_mag: float,
	is_swimming: bool,
	water_submersion: float,
	swim_enter_depth: float,
	in_foliage: bool,
	delta: float
) -> void:
	var dir_len := move_dir.length()
	var dir_norm := move_dir / dir_len if dir_len > 0.001 else Vector3.ZERO
	var analog_scale := lerpf(0.38, 1.0, clampf(input_mag, 0.0, 1.0)) if dir_len > 0.02 else 0.0
	var speed := base_target_speed * analog_scale

	# Apply natural uphill effort, progressive wading resistance, and foliage leaf-brushing drag.
	if not is_swimming:
		if player.is_on_floor() and dir_len > 0.02:
			var slope_dot := dir_norm.dot(player.get_floor_normal())
			if slope_dot < -0.06:
				speed *= clampf(1.0 + slope_dot * 0.30, 0.78, 1.0)
			elif slope_dot > 0.08:
				speed *= clampf(1.0 + slope_dot * 0.08, 1.0, 1.05)
		if water_submersion > 0.08:
			var wade_t := clampf((water_submersion - 0.08) / maxf(0.1, swim_enter_depth - 0.08), 0.0, 1.0)
			speed *= lerpf(0.96, 0.68, wade_t)
		if in_foliage:
			speed *= 0.88

	var target_vel := dir_norm * speed
	var cur_xz := Vector2(player.velocity.x, player.velocity.z)
	var cur_spd := cur_xz.length()
	var rate := ACCEL_GROUND

	if is_swimming:
		rate = ACCEL_SWIM if dir_len > 0.02 else DRAG_SWIM
	elif not player.is_on_floor():
		rate = ACCEL_AIR if dir_len > 0.02 else DRAG_AIR
	elif dir_len <= 0.02:
		rate = BRAKE_GROUND
	elif cur_spd > 1.1:
		var cur_dir := Vector3(player.velocity.x, 0.0, player.velocity.z) / cur_spd
		if cur_dir.dot(dir_norm) < -0.15:
			rate = TURN_GROUND

	var blend := 1.0 - exp(-rate * delta)
	player.velocity.x = lerpf(player.velocity.x, target_vel.x, blend)
	player.velocity.z = lerpf(player.velocity.z, target_vel.z, blend)


static func step_vertical_gravity(
	player: CharacterBody3D, jump_held: bool, water_submersion: float, delta: float
) -> void:
	if player.is_on_floor():
		# Keep light downward contact velocity on downhill slopes so floor snapping stays locked.
		if player.velocity.y < 0.0:
			player.velocity.y = maxf(player.velocity.y, -2.0)
		return

	var grav := GRAVITY_FALL
	if player.velocity.y > 0.0:
		grav = GRAVITY_RISE if (jump_held or player.velocity.y <= 1.6) else GRAVITY_SHORT_HOP
	# Mild buoyancy reduction when jumping/falling in knee-to-waist-deep wading water.
	if water_submersion > 0.15:
		grav *= lerpf(1.0, 0.65, clampf(water_submersion, 0.0, 0.85))
	player.velocity.y = maxf(-MAX_FALL_SPEED, player.velocity.y - grav * delta)


static func step_swim_buoyancy(
	player: CharacterBody3D, surface_y: float, just_entered_swim: bool, delta: float
) -> bool:
	var splashed := false
	if just_entered_swim and player.velocity.y < -3.0:
		player.velocity.y *= 0.45
		splashed = true

	var spd_xz := Vector2(player.velocity.x, player.velocity.z).length()
	# Prone swim skims the wave surface; idle treads chin-high, both safely above SWIM_EXIT_DEPTH.
	var target_y := surface_y - (0.86 if spd_xz > 0.35 else 1.08)
	var err := target_y - player.global_position.y
	var acc_y := clampf(err * 16.5 - player.velocity.y * 5.8, -16.0, 18.0)
	player.velocity.y = clampf(player.velocity.y + acc_y * delta, -5.2, 4.2)
	return splashed


static func compute_dodge_velocity(
	player: CharacterBody3D, dodge_dir: Vector3, rem_time: float, total_time: float, peak_spd: float
) -> Vector3:
	var progress := clampf(1.0 - rem_time / maxf(total_time, 0.1), 0.0, 1.0)
	var taper := 1.0 - smoothstep(0.58, 1.0, progress) * 0.58
	var spd := peak_spd * (1.16 * taper)
	var dir := dodge_dir.normalized()
	if player.is_on_floor():
		var fn := player.get_floor_normal()
		var tang := (dir - fn * dir.dot(fn))
		if tang.length_squared() > 0.05:
			dir = tang.normalized()
	return dir * spd


static func try_step_up(
	player: CharacterBody3D, move_dir: Vector3, capsule_radius: float, delta: float
) -> void:
	if not player.is_on_floor() or not player.is_on_wall():
		return
	var flat_dir := Vector3(move_dir.x, 0.0, move_dir.z)
	if flat_dir.length_squared() < 0.04:
		return
	flat_dir = flat_dir.normalized()

	var w3d := player.get_world_3d()
	if w3d == null:
		return
	var space := w3d.direct_space_state
	var excl := [player.get_rid()]

	# 1. Confirm a low shin-height obstacle directly ahead (trail stone, root flare, rock step).
	var shin_from := player.global_position + Vector3(0.0, 0.11, 0.0)
	var shin_to := shin_from + flat_dir * (capsule_radius + 0.24)
	var shin_hit := space.intersect_ray(
		PhysicsRayQueryParameters3D.create(shin_from, shin_to, STEP_PROBE_MASK, excl)
	)
	if shin_hit.is_empty():
		return

	# 2. Confirm upper knee/thigh height is clear (otherwise it's a wall/cliff, not a low step).
	var knee_from := player.global_position + Vector3(0.0, STEP_MAX_HEIGHT + 0.10, 0.0)
	var knee_to := knee_from + flat_dir * (capsule_radius + 0.26)
	if not space.intersect_ray(
		PhysicsRayQueryParameters3D.create(knee_from, knee_to, STEP_PROBE_MASK, excl)
	).is_empty():
		return

	# 3. Measure exact walkable step top height.
	var down_from := player.global_position + flat_dir * (capsule_radius + 0.16) + Vector3(0.0, STEP_MAX_HEIGHT + 0.08, 0.0)
	var down_to := down_from - Vector3(0.0, STEP_MAX_HEIGHT + 0.06, 0.0)
	var top_hit := space.intersect_ray(
		PhysicsRayQueryParameters3D.create(down_from, down_to, STEP_PROBE_MASK, excl)
	)
	if top_hit.is_empty():
		return
	var top_nrm := top_hit["normal"] as Vector3
	var lift := (top_hit["position"] as Vector3).y - player.global_position.y
	if top_nrm.y < 0.72 or lift < STEP_MIN_HEIGHT or lift > STEP_MAX_HEIGHT:
		return

	# 4. Collision-verified upward + forward step via PhysicsBody3D.test_move (zero tunneling).
	var up_vec := Vector3(0.0, lift + 0.025, 0.0)
	if player.test_move(player.global_transform, up_vec):
		return
	var lifted_xf := player.global_transform.translated(up_vec)
	var fwd_step := flat_dir * minf(0.12, maxf(0.04, delta * 3.5))
	if player.test_move(lifted_xf, fwd_step):
		return
	player.global_position += up_vec + fwd_step


static func compute_locomotion_anim_speed(clip_name: String, speed_xz: float) -> float:
	if not CLIP_BASE_SPEEDS.has(clip_name):
		return 1.0
	var base := float(CLIP_BASE_SPEEDS[clip_name])
	return clampf(speed_xz / maxf(base, 0.2), 0.72, 1.26)
