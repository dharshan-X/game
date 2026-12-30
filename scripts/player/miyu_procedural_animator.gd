class_name MiyuProceduralAnimator
extends Node

## Layers live procedural animation onto Miyu's baked clips before rifle/arm IK:
## 1) Pelvis squash spring, breathing & turn banking/acceleration lean
## 2) Terrain Foot IK & slope ankle alignment (via MiyuFootIK)
## 3) Camera look-at, rifle aim vertical pitch & recoil/hit flinch springs
## 4) Floating Halo hover/lag, hair/ahoge/equip wind + inertia & gentle hem flutter

@export var enabled: bool = true
@export var wind_direction: Vector3 = Vector3(0.82, 0.0, 0.57)
@export var wind_base_strength: float = 0.55

var _skel: Skeleton3D
var _modifier: MiyuProceduralModifier
var _foot_ik: MiyuFootIK = MiyuFootIK.new()
var _climb_ik: MiyuClimbIK = MiyuClimbIK.new()
var _ids: Dictionary = {}
var _hair_back: Array[Array] = []
var _hair_side: Array[Array] = []
var _hair_bang: Array[Array] = []
var _hair_tuft: Array[int] = []
var _equip_bones: Array[int] = []
var _skirt_hem: Array[Dictionary] = []
var _skirt_front_chains: Array[Array] = []

# Motion snapshot fed from MiyuPlayer each tick.
var _velocity: Vector3 = Vector3.ZERO
var _prev_velocity: Vector3 = Vector3.ZERO
var _is_grounded: bool = true
var _is_aiming: bool = false
var _is_crouching: bool = false
var _is_kneeling: bool = false
var _is_dead: bool = false
var _is_swimming: bool = false
var _is_climbing: bool = false
var _is_mantling: bool = false
var _climb_wall_nrm: Vector3 = Vector3.FORWARD
var _climb_slope_pitch: float = 0.0
var _climb_at_ledge: bool = false
var _climb_ledge_y: float = 0.0
var _pointers: MiyuPhysicsPointers
var _rifle_drawn: bool = false
var _clip_name: String = "Idle_Subtle"
var _cam_fwd: Vector3 = Vector3.FORWARD
var _cam_pitch: float = 0.0
var _char_fwd: Vector3 = Vector3.FORWARD
var _char_right: Vector3 = Vector3.RIGHT
var _char_yaw: float = PI
var _prev_yaw: float = PI
var _root_y: float = 0.0
var _player_rid: RID
var _world_3d: World3D

# Procedural spring states.
var _time: float = 0.0
var _pelvis_y: float = 0.0
var _pelvis_vy: float = 0.0
var _lean_roll: float = 0.0
var _lean_pitch: float = 0.0
var _look_yaw: float = 0.0
var _look_pitch: float = 0.0
var _aim_pitch: float = 0.0
var _recoil_x: float = 0.0
var _recoil_vx: float = 0.0
var _flinch_vec: Vector3 = Vector3.ZERO
var _flinch_vel: Vector3 = Vector3.ZERO
var _inertia: Vector3 = Vector3.ZERO
var _inertia_vel: Vector3 = Vector3.ZERO
var _yaw_whip: float = 0.0
var _halo_lag: Vector3 = Vector3.ZERO
var _halo_vel: Vector3 = Vector3.ZERO
var _prev_head_w: Vector3 = Vector3.ZERO
var _head_init: bool = false
var _last_ik_weight: float = 1.0
var _last_halo_bob: float = 0.0
var _last_wind_mag: float = 0.0


func setup(skel: Skeleton3D) -> void:
	_skel = skel
	_cache_bones()
	_foot_ik.setup(skel)
	_climb_ik.setup(skel)
	_modifier = MiyuProceduralModifier.new()
	_modifier.name = "MiyuProceduralModifier"
	_modifier.target_animator = self
	_skel.add_child(_modifier)


func set_motion_state(state: Dictionary) -> void:
	_prev_velocity = _velocity
	_velocity = state.get("velocity", Vector3.ZERO)
	_is_grounded = bool(state.get("grounded", true))
	_is_aiming = bool(state.get("aiming", false))
	_is_crouching = bool(state.get("crouching", false))
	_is_kneeling = bool(state.get("kneeling", false))
	_is_dead = bool(state.get("dead", false))
	_is_swimming = bool(state.get("swimming", false))
	_is_climbing = bool(state.get("climbing", false))
	_is_mantling = bool(state.get("mantling", false))
	_climb_wall_nrm = state.get("wall_normal", Vector3.FORWARD) as Vector3
	_climb_slope_pitch = float(state.get("wall_slope_pitch", 0.0))
	_climb_at_ledge = bool(state.get("at_ledge_lip", false))
	_climb_ledge_y = float(state.get("ledge_lip_y", 0.0))
	_pointers = state.get("pointers", null) as MiyuPhysicsPointers
	_rifle_drawn = bool(state.get("rifle_drawn", false))
	_clip_name = String(state.get("clip", "Idle_Subtle"))
	_cam_fwd = (state.get("cam_fwd", Vector3.FORWARD) as Vector3).normalized()
	_cam_pitch = float(state.get("cam_pitch", 0.0))
	_char_fwd = (state.get("char_fwd", Vector3.FORWARD) as Vector3).normalized()
	_char_right = (state.get("char_right", Vector3.RIGHT) as Vector3).normalized()
	_prev_yaw = _char_yaw
	_char_yaw = float(state.get("char_yaw", PI))
	_root_y = float(state.get("root_y", 0.0))
	_player_rid = state.get("rid", RID())
	_world_3d = state.get("world", null)


func add_landing_impulse(impact_vy: float) -> void:
	var mag := clampf(-impact_vy * 0.14, 0.25, 1.45)
	_pelvis_vy -= mag * 1.15
	_inertia_vel.y -= mag * 4.5
	_halo_vel.y -= mag * 0.35


func add_jump_impulse() -> void:
	_pelvis_vy += 0.45
	_inertia_vel.y += 3.2
	_halo_vel.y -= 0.18


func add_recoil_impulse(strength: float = 1.0) -> void:
	_recoil_vx += 2.6 * strength
	_inertia_vel -= _char_fwd * (2.4 * strength)


func add_hit_impulse(world_dir: Vector3 = Vector3.ZERO) -> void:
	var push := -_char_fwd if world_dir.length_squared() < 0.01 else world_dir.normalized()
	_flinch_vel += push * 4.8
	_pelvis_vy -= 0.65
	_inertia_vel += push * 4.5


func get_active_aim_pitch() -> float:
	return _aim_pitch if enabled else 0.0


func get_debug_state() -> Dictionary:
	return {
		"enabled": enabled,
		"foot_ik_weight": _last_ik_weight,
		"pelvis_offset_y": _foot_ik.pelvis_offset_y + _pelvis_y,
		"foot_l_off": _foot_ik.last_left_offset,
		"foot_r_off": _foot_ik.last_right_offset,
		"look_yaw_deg": rad_to_deg(_look_yaw),
		"look_pitch_deg": rad_to_deg(_look_pitch),
		"aim_pitch_deg": rad_to_deg(_aim_pitch),
		"lean_roll_deg": rad_to_deg(_lean_roll),
		"halo_bob_y": _last_halo_bob,
		"wind_strength": _last_wind_mag,
	}


func apply_procedural_pose(delta: float) -> void:
	if not enabled or _skel == null:
		return
	var dt := clampf(delta, 0.001, 0.05)
	_time += dt

	_step_springs(dt)
	_apply_breathing_and_lean()

	if _is_climbing and not _is_mantling and not _is_dead:
		_last_ik_weight = 0.0
		var climb_moving := _clip_name == "Climb_Wall" or _clip_name == "Climb_Ladder"
		_climb_ik.solve(
			dt, _climb_wall_nrm, _climb_slope_pitch, _climb_at_ledge,
			_climb_ledge_y, climb_moving, _char_right, _world_3d, _player_rid, _pointers
		)
	else:
		_climb_ik.reset_smoothing()
		var ik_w := _compute_foot_ik_weight()
		_last_ik_weight = ik_w
		_foot_ik.solve(
			dt, ik_w, _pelvis_y, _root_y, _char_fwd, _char_right, _world_3d, _player_rid, _pointers
		)
		if ik_w > 0.05 and not _is_dead:
			_resolve_skirt_ik_clearance()

	if not _is_dead:
		_apply_look_and_aim(dt)
	_apply_halo_motion(dt)
	_apply_secondary_wind_and_lag()


func _step_springs(dt: float) -> void:
	# 1. Pelvis vertical squash-and-recover spring.
	_pelvis_vy += (-95.0 * _pelvis_y - 14.5 * _pelvis_vy) * dt
	_pelvis_y = clampf(_pelvis_y + _pelvis_vy * dt, -0.14, 0.06)

	# 2. Recoil & hit-flinch upper-body springs.
	_recoil_vx += (-120.0 * _recoil_x - 16.0 * _recoil_vx) * dt
	_recoil_x = clampf(_recoil_x + _recoil_vx * dt, -0.08, 0.24)
	_flinch_vel += (-85.0 * _flinch_vec - 13.0 * _flinch_vel) * dt
	_flinch_vec = (_flinch_vec + _flinch_vel * dt).limit_length(0.35)

	# 3. Turn banking roll & acceleration lean.
	var spd_xz := Vector2(_velocity.x, _velocity.z).length()
	var yaw_rate := clampf(angle_difference(_prev_yaw, _char_yaw) / dt, -7.5, 7.5)
	var target_roll := 0.0
	var target_pitch := 0.0
	if not _is_dead and not _is_kneeling and _is_grounded and not _clip_name.begins_with("Dodge"):
		var bank_scale := clampf(spd_xz / 5.0, 0.0, 1.0)
		target_roll = clampf(-yaw_rate * 0.042 * bank_scale, -0.19, 0.19)
		var accel := (_velocity - _prev_velocity) / dt
		var fwd_acc := clampf(accel.dot(_char_fwd), -12.0, 12.0)
		target_pitch = clampf(fwd_acc * 0.010, -0.11, 0.13)
	var sm := 1.0 - exp(-9.5 * dt)
	_lean_roll = lerpf(_lean_roll, target_roll, sm)
	_lean_pitch = lerpf(_lean_pitch, target_pitch, sm)
	_yaw_whip = lerpf(_yaw_whip, clampf(yaw_rate * 0.18, -1.0, 1.0), 1.0 - exp(-10.0 * dt))

	# 4. World-space inertia spring for hair, equip straps, and lower skirt flutter.
	var target_inertia := (-_velocity * 0.14).limit_length(0.95)
	if not _is_grounded:
		target_inertia.y = clampf(-_velocity.y * 0.10, -0.65, 0.75)
	_inertia_vel += ((target_inertia - _inertia) * 42.0 - _inertia_vel * 7.5) * dt
	_inertia = (_inertia + _inertia_vel * dt).limit_length(1.1)


func _apply_breathing_and_lean() -> void:
	if _is_dead or _is_swimming or _is_climbing:
		return
	var spd_xz := Vector2(_velocity.x, _velocity.z).length()
	var breath_w := clampf(1.0 - spd_xz / 4.0, 0.25, 1.0)
	var breath := sin(_time * 1.95) * 0.018 * breath_w
	var sway := sin(_time * 0.92) * 0.012 * breath_w

	var pitch_total := _lean_pitch + breath
	var roll_total := _lean_roll + sway
	var flinch_pitch := _flinch_vec.dot(-_char_fwd) * 0.55
	var flinch_roll := _flinch_vec.dot(_char_right) * 0.45

	# Around _char_right: +angle leans BACK / pitches UP, -angle leans FORWARD / pitches DOWN.
	_rot_bone("Spine", _char_right, -(pitch_total - flinch_pitch) * 0.45)
	_rot_bone("Spine", _char_fwd, (roll_total + flinch_roll) * 0.55)
	_rot_bone("Chest", _char_right, -(pitch_total - flinch_pitch) * 0.55)
	_rot_bone("Chest", _char_fwd, (roll_total + flinch_roll) * 0.45)
	if absf(_recoil_x) > 0.001:
		_rot_bone("UpperChest", _char_right, _recoil_x * 0.72)
		_rot_bone("Head", _char_right, _recoil_x * 0.28)


func _apply_look_and_aim(dt: float) -> void:
	var sm := 1.0 - exp(-11.0 * dt)
	var aim_active := _is_aiming or _clip_name.begins_with("Rifle_")
	var target_aim := clampf(_cam_pitch, deg_to_rad(-32.0), deg_to_rad(32.0)) if aim_active else 0.0
	_aim_pitch = lerpf(_aim_pitch, target_aim, sm)

	# Relative yaw between camera look direction and Miyu's body forward.
	var cf_xz := Vector3(_cam_fwd.x, 0.0, _cam_fwd.z)
	var bf_xz := Vector3(_char_fwd.x, 0.0, _char_fwd.z)
	var rel_yaw := 0.0
	if cf_xz.length_squared() > 0.01 and bf_xz.length_squared() > 0.01:
		rel_yaw = bf_xz.normalized().signed_angle_to(cf_xz.normalized(), Vector3.UP)

	var look_w := 1.0
	if _clip_name.begins_with("Dodge") or _clip_name == "Hit_Chest":
		look_w = 0.0
	elif absf(rel_yaw) > deg_to_rad(105.0):
		# Fade head back forward when orbiting around to view Miyu's face.
		look_w = 0.0
	elif absf(rel_yaw) > deg_to_rad(68.0):
		look_w = 1.0 - (absf(rel_yaw) - deg_to_rad(68.0)) / deg_to_rad(37.0)

	var want_yaw := clampf(rel_yaw, deg_to_rad(-65.0), deg_to_rad(65.0)) * look_w
	var want_pitch := clampf(_cam_pitch, deg_to_rad(-28.0), deg_to_rad(28.0)) * look_w
	if _is_swimming and _clip_name != "Swim_Idle":
		# Keep head lifted over the water while swimming prone instead of dipping underwater.
		want_yaw *= 0.40
		want_pitch = clampf(want_pitch, deg_to_rad(0.0), deg_to_rad(16.0))
	elif _is_climbing:
		want_yaw *= 0.35
		want_pitch *= 0.40
	if aim_active:
		want_yaw *= 0.25
		want_pitch = 0.0
	_look_yaw = lerpf(_look_yaw, want_yaw, sm)
	_look_pitch = lerpf(_look_pitch, want_pitch, sm)

	# Positive _cam_pitch looks UP; rotating around _char_right by +angle pitches UP.
	if absf(_aim_pitch) > 0.002:
		_rot_bone("Spine", _char_right, _aim_pitch * 0.14)
		_rot_bone("Chest", _char_right, _aim_pitch * 0.18)
		_rot_bone("UpperChest", _char_right, _aim_pitch * 0.24)
		_rot_bone("Neck", _char_right, _aim_pitch * 0.16)
		_rot_bone("Head", _char_right, _aim_pitch * 0.28)

	if absf(_look_yaw) > 0.002 or absf(_look_pitch) > 0.002:
		_rot_bone("UpperChest", Vector3.UP, _look_yaw * 0.14)
		_rot_bone("Neck", Vector3.UP, _look_yaw * 0.30)
		_rot_bone("Neck", _char_right, _look_pitch * 0.35)
		_rot_bone("Head", Vector3.UP, _look_yaw * 0.56)
		_rot_bone("Head", _char_right, _look_pitch * 0.65)


func _apply_halo_motion(dt: float) -> void:
	var halo_id := int(_ids.get("Halo", -1))
	var head_id := int(_ids.get("Head", -1))
	if halo_id < 0 or head_id < 0:
		return
	var head_w := _bone_w(head_id)
	if not _head_init:
		_prev_head_w = head_w
		_head_init = true
	var head_vel := ((head_w - _prev_head_w) / dt).limit_length(8.0)
	_prev_head_w = head_w

	var target_lag := (-head_vel * 0.012).limit_length(0.042)
	_halo_vel += ((target_lag - _halo_lag) * 58.0 - _halo_vel * 8.5) * dt
	_halo_lag = (_halo_lag + _halo_vel * dt).limit_length(0.048)

	var bob := sin(_time * 2.15) * 0.018 if not _is_dead else 0.0
	_last_halo_bob = bob
	_shift_bone_world(halo_id, _halo_lag + Vector3(0.0, bob, 0.0), false)
	if not _is_dead:
		_rot_bone_id(halo_id, _char_fwd, sin(_time * 1.35) * 0.05 + _yaw_whip * 0.06, false)
		_rot_bone_id(halo_id, _char_right, cos(_time * 1.70) * 0.04, false)


func _apply_secondary_wind_and_lag() -> void:
	var gust := 0.65 + 0.35 * sin(_time * 1.35) + 0.20 * sin(_time * 2.95)
	var damp_mult := 0.22 if (_is_swimming or _is_climbing) else 1.0
	var wind_dir := wind_direction.normalized()
	var wind_vec := wind_dir * (wind_base_strength * gust * damp_mult)
	_last_wind_mag = wind_vec.length()
	var force := wind_vec + _inertia * damp_mult
	var lat := force.dot(_char_right)
	var back_push := maxf(0.0, force.dot(-_char_fwd))
	var vert := force.y

	# Long back hair (Hair_C L/M/R): trail backward & sway laterally, never forward through torso.
	# Leaf/secondary chains skip redundant C++ child-transform flushes (~60 fewer tree walks/frame).
	for c_idx in range(_hair_back.size()):
		var chain: Array = _hair_back[c_idx]
		var phase := float(c_idx) * 1.15
		for k in range(chain.size()):
			var w := float(k + 1) / float(chain.size())
			var flutter := sin(_time * 3.1 + phase - float(k) * 0.55) * 0.032 * gust
			var swing_back := clampf((back_push * 0.14 + maxf(0.0, -vert) * 0.08) * w, 0.0, 0.22)
			var swing_lat := clampf((lat * 0.12 - _yaw_whip * 0.14 + flutter) * w, -0.20, 0.20)
			_rot_bone_id(int(chain[k]), _char_right, -swing_back, false)
			_rot_bone_id(int(chain[k]), _char_fwd, -swing_lat, false)

	# Side hair locks & bangs: light breeze + turn whip clamped cleanly outside face.
	for chain in _hair_side:
		for k in range(chain.size()):
			var w := float(k + 1) / float(chain.size())
			var flutter := sin(_time * 3.6 - float(k) * 0.6) * 0.028 * gust
			var sw := clampf((lat * 0.09 - _yaw_whip * 0.10 + flutter) * w, -0.14, 0.14)
			_rot_bone_id(int(chain[k]), _char_fwd, -sw, false)
	for chain in _hair_bang:
		for k in range(chain.size()):
			var w := float(k + 1) / float(chain.size())
			var flutter := sin(_time * 4.0 + float(k)) * 0.018 * gust
			var bang_sway := clampf(-(lat * 0.04 + flutter) * w, -0.07, 0.07)
			_rot_bone_id(int(chain[k]), _char_fwd, bang_sway, false)

	# Ahoge hair tuft (points +Y): lively spring bounce.
	for k in range(_hair_tuft.size()):
		var w := 0.6 + 0.4 * float(k)
		var bounce := clampf((vert * 0.18 + sin(_time * 4.2) * 0.045 * gust) * w, -0.28, 0.28)
		var sway := clampf((lat * 0.15 - _yaw_whip * 0.20) * w, -0.26, 0.26)
		_rot_bone_id(_hair_tuft[k], _char_right, bounce, false)
		_rot_bone_id(_hair_tuft[k], _char_fwd, sway, false)

	# Binoculars & waist straps: subtle bounce on movement and landings.
	for k in range(_equip_bones.size()):
		var b_bounce := clampf(vert * 0.09 + back_push * 0.04, -0.14, 0.14)
		var b_sway := clampf((lat * 0.07 - _yaw_whip * 0.08), -0.12, 0.12)
		_rot_bone_id(_equip_bones[k], _char_right, -b_bounce, false)
		_rot_bone_id(_equip_bones[k], _char_fwd, -b_sway, false)

	# Lower skirt hem (.04/.05 only): subtle outward breeze ripple & fall flutter, never inward.
	if not _is_dead and not _is_swimming and not _is_climbing:
		var air_billow := clampf(-_velocity.y * 0.014, 0.0, 0.14) if not _is_grounded else 0.0
		for entry in _skirt_hem:
			var bid: int = entry["id"]
			var ang: float = entry["angle"]
			var tier_w: float = entry["w"]
			var wave := (0.5 + 0.5 * sin(_time * 3.4 + ang * 2.0)) * 0.045 * gust
			var out_ang := clampf((wave + air_billow) * tier_w, 0.0, 0.15)
			var out_dir := (_char_fwd * cos(ang) + _char_right * sin(ang)).normalized()
			var hinge_axis := out_dir.cross(Vector3.UP).normalized()
			_rot_bone_id(bid, hinge_axis, out_ang, false)


func _compute_foot_ik_weight() -> float:
	if _is_dead or not _is_grounded or _is_kneeling:
		return 0.0
	if (
		_clip_name.begins_with("Dodge")
		or _clip_name.begins_with("Jump")
		or _clip_name.begins_with("Swim")
		or _clip_name.begins_with("Climb")
		or _clip_name.begins_with("Ledge")
	):
		return 0.0
	var spd := Vector2(_velocity.x, _velocity.z).length()
	if spd < 0.35:
		return 1.0
	if spd < 2.8:
		return 0.65
	if spd < 5.2:
		return 0.28
	return 0.12


func _resolve_skirt_ik_clearance() -> void:
	# Push front/side skirt pleats cleanly over live Foot-IK-bent thighs on steep slopes.
	var thighs: Array[Dictionary] = []
	for side in ["L", "R"]:
		var uid := int(_ids.get("UpperLeg_" + side, -1))
		var lid := int(_ids.get("LowerLeg_" + side, -1))
		if uid >= 0 and lid >= 0:
			thighs.append({"a": _bone_w(uid), "b": _bone_w(lid)})
	if thighs.is_empty():
		return

	for chain in _skirt_front_chains:
		for k in range(chain.size() - 1):
			var bid: int = chain[k]
			var nid: int = chain[k + 1]
			var p_head := _bone_w(bid)
			var p_tip := _bone_w(nid)
			var pushed := p_tip
			var hit := false
			for th in thighs:
				var a: Vector3 = th["a"]
				var b: Vector3 = th["b"]
				var ab := b - a
				var lsq := ab.length_squared()
				if lsq < 1e-6:
					continue
				var t := clampf((pushed - a).dot(ab) / lsq, 0.0, 1.0)
				var closest := a + ab * t
				var r := lerpf(0.098, 0.074, t)
				var diff := pushed - closest
				var dsq := diff.length_squared()
				if dsq < r * r:
					var d := sqrt(maxf(1e-8, dsq))
					var n := diff / d
					# Bias outward/forward over top of uphill thigh instead of trapping underneath.
					var out_bias := (_char_fwd * 0.72 + Vector3.UP * 0.55).normalized()
					if n.dot(out_bias) < 0.25:
						n = (n + out_bias * 0.85).normalized()
					pushed = closest + n * r
					hit = true
			if hit:
				var cur_d := (p_tip - p_head).normalized()
				var dst_d := (pushed - p_head).normalized()
				if cur_d.length_squared() > 1e-6 and dst_d.length_squared() > 1e-6:
					_apply_world_rot_basis(bid, Basis(Quaternion(cur_d, dst_d)))


func _cache_bones() -> void:
	for bn in [
		"Hips", "Spine", "Chest", "UpperChest", "Neck", "Head", "Halo",
		"UpperLeg_L", "LowerLeg_L", "UpperLeg_R", "LowerLeg_R",
	]:
		var idx := _skel.find_bone(bn)
		if idx >= 0:
			_ids[bn] = idx
	var front_specs := [
		["Skirt_A", "F"], ["Skirt_A", "L"], ["Skirt_B", "L"], ["Skirt_A", "R"], ["Skirt_B", "R"],
	]
	for spec in front_specs:
		var ch := _find_chain(String(spec[0]), String(spec[1]), 5)
		if ch.size() >= 2:
			_skirt_front_chains.append(ch)
	for suf in ["L", "M", "R"]:
		_hair_back.append(_find_chain("Hair_C", suf, 8))
	for suf in ["L", "R"]:
		_hair_side.append(_find_chain("Hair_B", suf, 4))
	for spec in [["L", 3], ["M", 3], ["R", 4]]:
		_hair_bang.append(_find_chain("Hair_A", String(spec[0]), int(spec[1])))
	for bn in ["Hair_D_01", "Hair_D_02"]:
		var idx := _skel.find_bone(bn)
		if idx >= 0:
			_hair_tuft.append(idx)
	for bn in ["Equip_B", "Equip_B.01", "Equip_B.02", "Equip_C", "Equip_C.01", "Equip_01", "Equip_02"]:
		var idx := _skel.find_bone(bn)
		if idx >= 0:
			_equip_bones.append(idx)

	var ring := [
		["Skirt_A", "F"], ["Skirt_A", "L"], ["Skirt_B", "L"], ["Skirt_C", "L"], ["Skirt_D", "L"],
		["Skirt_A", "B"], ["Skirt_D", "R"], ["Skirt_C", "R"], ["Skirt_B", "R"], ["Skirt_A", "R"],
	]
	for i in range(ring.size()):
		var ang := (float(i) / float(ring.size())) * TAU
		for tier in [[4, 0.55], [5, 1.0]]:
			var bn := "%s.0%d_%s" % [ring[i][0], int(tier[0]), ring[i][1]]
			var idx := _skel.find_bone(bn)
			if idx >= 0:
				_skirt_hem.append({"id": idx, "angle": ang, "w": float(tier[1])})


func _find_chain(prefix: String, suf: String, count: int) -> Array[int]:
	var out: Array[int] = []
	for k in range(1, count + 1):
		var idx := _skel.find_bone("%s.%02d_%s" % [prefix, k, suf])
		if idx >= 0:
			out.append(idx)
	return out


func _rot_bone(bone_name: String, world_axis: Vector3, angle: float) -> void:
	var idx := int(_ids.get(bone_name, -1))
	if idx >= 0:
		_rot_bone_id(idx, world_axis, angle)


func _rot_bone_id(
	idx: int, world_axis: Vector3, angle: float, update_children: bool = true
) -> void:
	if absf(angle) < 1e-4 or world_axis.length_squared() < 1e-6:
		return
	_apply_world_rot_basis(idx, Basis(world_axis.normalized(), angle), update_children)


func _apply_world_rot_basis(
	idx: int, world_rot: Basis, update_children: bool = true
) -> void:
	var sk_b := _skel.global_transform.basis
	var cur_bw := (sk_b * _skel.get_bone_global_pose(idx).basis).orthonormalized()
	var target_bw := world_rot * cur_bw
	var pid := _skel.get_bone_parent(idx)
	var p_bw := sk_b if pid < 0 else (sk_b * _skel.get_bone_global_pose(pid).basis)
	var loc_b := p_bw.orthonormalized().inverse() * target_bw
	_skel.set_bone_pose_rotation(idx, loc_b.get_rotation_quaternion().normalized())
	if update_children:
		_skel.force_update_bone_child_transform(idx)


func _shift_bone_world(
	idx: int, delta_w: Vector3, update_children: bool = true
) -> void:
	var pid := _skel.get_bone_parent(idx)
	var p_bw := _skel.global_transform.basis
	if pid >= 0:
		p_bw = p_bw * _skel.get_bone_global_pose(pid).basis
	var delta_loc := p_bw.orthonormalized().inverse() * delta_w
	_skel.set_bone_pose_position(idx, _skel.get_bone_pose_position(idx) + delta_loc)
	if update_children:
		_skel.force_update_bone_child_transform(idx)


func _bone_w(idx: int) -> Vector3:
	return _skel.global_transform * _skel.get_bone_global_pose(idx).origin
