class_name MiyuRifleRig
extends Node3D

enum Mode { SLING, TWO_HAND, RELOAD, HIDDEN }

const RIFLE_SCENE := preload("res://assets/models/weapons/miyu_rifle.glb")
const RIFLE_SCALE := 0.84
const BUTT_ANCHOR := Vector3(0.0, -0.032, -0.390)
const GRIP_ANCHOR := Vector3(0.0, -0.012, -0.072)
const FOREGRIP_ANCHOR := Vector3(-0.004, 0.020, 0.140)
const MUZZLE_ANCHOR := Vector3(0.0, 0.063, 0.625)
const SLING_MID_ANCHOR := Vector3(-0.008, -0.214, -0.028)

const SLING_DEFAULT_OFFSET := Vector3(-0.04, -0.10, 0.08)
const SLING_DEFAULT_ROT_Y := deg_to_rad(-20.0)
const SLING_PIVOT_LOCAL := Vector3(0.0, 0.0, -0.14)
const SLING_SAMPLES := [
	{"p": Vector3(0.0, -0.032, -0.380), "r": 0.034},
	{"p": Vector3(0.0, -0.045, -0.220), "r": 0.032},
	{"p": Vector3(0.0, 0.035, -0.040), "r": 0.042},
	{"p": Vector3(0.0, 0.045, 0.220), "r": 0.034},
	{"p": Vector3(0.0, 0.060, 0.560), "r": 0.024},
]

var current_mode: Mode = Mode.SLING
var current_clip: String = "Idle_Subtle"
var world_floor_y: float = 0.0
var is_aiming: bool = false
var aim_pitch_rad: float = 0.0
var styled_materials: Array[StandardMaterial3D] = []

var _skel: Skeleton3D
var _modifier: MiyuRigModifier
var _rifle_holder: Node3D
var _rifle_root: Node3D
var _rifle_skel: Skeleton3D
var _muzzle_light: OmniLight3D
var _muzzle_flash: MeshInstance3D
var _flash_timer: float = 0.0

var _bone_ids: Dictionary = {}
var _sling_chains: Array[Dictionary] = []
var _last_sling_mode: int = -1
var _last_sling_clip: String = ""

var _sb_init: bool = false
var _sb_clip: String = ""
var _sb_prev_pos: Vector3 = Vector3.ZERO
var _sb_prev_vel: Vector3 = Vector3.ZERO
var _sb_lin_off: Vector3 = Vector3.ZERO
var _sb_lin_vel: Vector3 = Vector3.ZERO
var _sb_ang_off: Vector3 = Vector3.ZERO
var _sb_ang_vel: Vector3 = Vector3.ZERO

var _torso_up: Vector3 = Vector3.UP
var _torso_left: Vector3 = Vector3.RIGHT
var _torso_right: Vector3 = Vector3.LEFT
var _torso_fwd: Vector3 = Vector3.BACK
var _torso_back: Vector3 = Vector3.FORWARD
var _chest_pos: Vector3 = Vector3.ZERO


func setup(character_skel: Skeleton3D) -> void:
	_skel = character_skel
	_cache_bone_ids()

	_rifle_holder = Node3D.new()
	_rifle_holder.name = "RifleHolder"
	_rifle_holder.top_level = true
	add_child(_rifle_holder)

	_rifle_root = RIFLE_SCENE.instantiate() as Node3D
	_rifle_root.scale = Vector3.ONE * RIFLE_SCALE
	styled_materials = AnimeOutlineStyler.apply_weapon_style(_rifle_root)
	_rifle_holder.add_child(_rifle_root)

	_rifle_skel = _find_skeleton(_rifle_root)
	_build_muzzle_fx()
	_init_sling_chains()

	_modifier = MiyuRigModifier.new()
	_modifier.name = "MiyuRigModifier"
	_modifier.target_rig = self
	_skel.add_child(_modifier)


func set_outlines_enabled(enabled: bool) -> void:
	AnimeOutlineStyler.set_outlines_enabled(styled_materials, enabled)


func trigger_muzzle_flash() -> void:
	_flash_timer = 0.065
	if _muzzle_light != null:
		_muzzle_light.light_energy = 4.2
	if _muzzle_flash != null:
		_muzzle_flash.visible = true
		_muzzle_flash.rotation.z = randf() * TAU


func get_muzzle_world_pos() -> Vector3:
	if _rifle_holder == null:
		return global_position
	return _rifle_holder.global_transform * (MUZZLE_ANCHOR * RIFLE_SCALE)


func get_mode_label() -> String:
	match current_mode:
		Mode.TWO_HAND:
			return "Rifle Ready"
		Mode.RELOAD:
			return "Reloading"
		Mode.HIDDEN:
			return "Stowed"
		_:
			return "Back Sling"


func apply_skeleton_modification(delta: float) -> void:
	if _skel == null or _rifle_holder == null:
		return
	if _flash_timer > 0.0:
		_flash_timer -= delta
		if _flash_timer <= 0.0:
			if _muzzle_light != null:
				_muzzle_light.light_energy = 0.0
			if _muzzle_flash != null:
				_muzzle_flash.visible = false

	if current_mode == Mode.HIDDEN:
		_rifle_holder.visible = false
		return
	_rifle_holder.visible = true
	if not _compute_torso_basis():
		return

	if current_mode == Mode.SLING:
		_update_back_sling(delta)
	else:
		_update_held_rifle()
	_update_wp_band_sling(delta)


func _update_back_sling(delta: float) -> void:
	var fwd := (
		_torso_right * 0.68 + _torso_up * -0.73 + _torso_back * 0.04
	).normalized()
	var up := (_torso_back * 0.96 + _torso_left * 0.25).normalized()
	var right := up.cross(fwd).normalized()
	up = fwd.cross(right).normalized()
	var base_b := Basis(right, up, fwd)

	var is_fast := current_clip in ["Sprint", "Run", "Stealth_Run"]
	var back_dist := 0.13 if current_clip == "Death" else (0.185 if is_fast else 0.165)
	var base_pos := _chest_pos + _torso_back * back_dist + _torso_right * 0.01 + _torso_up * -0.055
	base_pos += base_b * SLING_DEFAULT_OFFSET
	var rot_y_b := Basis(Vector3.UP, SLING_DEFAULT_ROT_Y)
	var base_q := (base_b * rot_y_b).get_rotation_quaternion().normalized()
	_update_slung_physics(base_pos, base_q, delta)


func _update_slung_physics(base_pos: Vector3, base_q: Quaternion, dt: float) -> void:
	var pivot_loc := SLING_PIVOT_LOCAL * RIFLE_SCALE
	var jumped := _sb_prev_pos.distance_to(base_pos) > 0.35
	if not _sb_init or _sb_clip != current_clip or jumped:
		_sb_init = true
		_sb_clip = current_clip
		_sb_prev_pos = base_pos
		_sb_prev_vel = Vector3.ZERO
		_sb_lin_off = Vector3.ZERO
		_sb_lin_vel = Vector3.ZERO
		_sb_ang_off = Vector3.ZERO
		_sb_ang_vel = Vector3.ZERO
		_resolve_rifle_collisions(base_pos, base_q, pivot_loc)
		return

	if dt > 0.0005:
		var sdt := minf(dt, 0.033)
		var vel := (base_pos - _sb_prev_pos) / sdt
		var acc := ((vel - _sb_prev_vel) / sdt).limit_length(18.0)
		_sb_prev_pos = base_pos
		_sb_prev_vel = vel
		var acc_loc := base_q.inverse() * acc

		_sb_lin_vel += (
			Vector3(-acc_loc.x * 0.14, -acc_loc.y * 0.18, -acc_loc.z * 0.12)
			- 64.0 * _sb_lin_off
			- 10.5 * _sb_lin_vel
		) * sdt
		_sb_lin_off = (_sb_lin_off + _sb_lin_vel * sdt).limit_length(0.085)

		_sb_ang_vel += (
			Vector3(-acc_loc.y * 0.65, acc_loc.x * 0.55, -acc_loc.z * 0.28)
			- 48.0 * _sb_ang_off
			- 8.8 * _sb_ang_vel
		) * sdt
		_sb_ang_off = _clamp_ang(_sb_ang_off + _sb_ang_vel * sdt)

		var feedback := _resolve_rifle_collisions(base_pos, base_q, pivot_loc)
		_sb_lin_vel = (_sb_lin_vel + feedback["push"] * 2.5).limit_length(1.2)
		_sb_ang_vel = (_sb_ang_vel + feedback["torque"] * 3.5).limit_length(3.5)
	else:
		_sb_lin_off = Vector3.ZERO
		_sb_ang_off = Vector3.ZERO
		_resolve_rifle_collisions(base_pos, base_q, pivot_loc)


func _resolve_rifle_collisions(
	base_pos: Vector3, base_q: Quaternion, pivot_loc: Vector3
) -> Dictionary:
	var cols := _build_body_colliders()
	var q_inv := base_q.inverse()
	var pivot_w := base_pos + base_q * pivot_loc
	var total_push := Vector3.ZERO
	var total_torque := Vector3.ZERO

	for _pass in range(3):
		var delta_q := Quaternion.from_euler(_sb_ang_off)
		var q_cur := (base_q * delta_q).normalized()
		var pos_cur := pivot_w - q_cur * pivot_loc + base_q * _sb_lin_off
		var push_sum := Vector3.ZERO
		var torque_sum := Vector3.ZERO
		var max_pen := 0.0

		for sample in SLING_SAMPLES:
			var p_w := pos_cur + q_cur * ((sample["p"] as Vector3) * RIFLE_SCALE)
			var sr := float(sample["r"]) * RIFLE_SCALE
			var floor_lim := world_floor_y + 0.02 + sr
			if p_w.y < floor_lim:
				var fpen := floor_lim - p_w.y
				var fdiff := Vector3(0.0, fpen, 0.0)
				push_sum.y = maxf(push_sum.y, fpen)
				torque_sum += (p_w - pivot_w).cross(fdiff)
				max_pen = maxf(max_pen, fpen)

			for col in cols:
				var diff := _capsule_penetration(p_w, sr, col)
				if diff == Vector3.ZERO:
					continue
				max_pen = maxf(max_pen, diff.length())
				push_sum += diff * 0.42
				torque_sum += (p_w - pivot_w).cross(diff)

		if max_pen < 0.001:
			break
		var push_loc := (q_inv * push_sum).limit_length(0.045)
		_sb_lin_off = Vector3(
			clampf(_sb_lin_off.x + push_loc.x * 0.65, -0.07, 0.07),
			clampf(_sb_lin_off.y + push_loc.y * 0.65, -0.05, 0.14),
			clampf(_sb_lin_off.z + push_loc.z * 0.65, -0.06, 0.06)
		)
		var torq_loc := q_inv * torque_sum
		_sb_ang_off = _clamp_ang(
			_sb_ang_off + Vector3(torq_loc.x * 1.45, torq_loc.y * 0.95, torq_loc.z * 0.55)
		)
		total_push += push_loc
		total_torque += torq_loc

	var final_q := (base_q * Quaternion.from_euler(_sb_ang_off)).normalized()
	var final_pos := pivot_w - final_q * pivot_loc + base_q * _sb_lin_off
	_rifle_holder.global_transform = Transform3D(Basis(final_q), final_pos)
	return {"push": total_push, "torque": total_torque}


func _update_held_rifle() -> void:
	var sh_r := _bone_world_pos("UpperArm_R")
	var sh_l := _bone_world_pos("UpperArm_L")
	var hr_w := _bone_world_pos("Hand_R")
	var hl_w := _bone_world_pos("Hand_L")
	var butt_target := sh_r
	var aim_dir := _torso_fwd
	var left_mag_blend := 0.0

	if current_clip == "Rifle_Fire" or (is_aiming and current_mode == Mode.TWO_HAND):
		var hand_dist := (hr_w - sh_r).dot(_torso_fwd)
		var kick := 0.0
		if current_clip == "Rifle_Fire":
			kick = clampf((hand_dist - 0.26) * 0.5, -0.025, 0.015)
		butt_target += _torso_fwd * (0.032 + kick) + _torso_up * -0.010 + _torso_left * 0.018
		aim_dir = _torso_fwd * 0.96 + _torso_left * 0.26 + _torso_up * maxf(0.0, -kick * 0.9)
		var pitch_y := sin(clampf(aim_pitch_rad, deg_to_rad(-32.0), deg_to_rad(32.0)))
		aim_dir.y = clampf(aim_dir.y + pitch_y * 0.92, -0.60, 0.60)
	elif current_mode == Mode.RELOAD or current_clip == "Rifle_Reload":
		butt_target += _torso_fwd * 0.085 + _torso_up * -0.095 + _torso_left * 0.025
		aim_dir = _torso_fwd * 0.76 + _torso_left * 0.62 + _torso_up * 0.14
		left_mag_blend = clampf((hr_w.y - hl_w.y - 0.02) / 0.08, 0.0, 1.0)
	elif current_clip == "Rifle_Run":
		butt_target += _torso_fwd * 0.075 + _torso_up * -0.105 + _torso_left * 0.028
		aim_dir = _torso_fwd * 0.78 + _torso_left * 0.56 + _torso_up * -0.24
	elif current_clip == "Rifle_Walk":
		butt_target += _torso_fwd * 0.065 + _torso_up * -0.085 + _torso_left * 0.020
		aim_dir = _torso_fwd * 0.88 + _torso_left * 0.42 + _torso_up * -0.18
	else:
		butt_target += _torso_fwd * 0.065 + _torso_up * -0.095 + _torso_left * 0.020
		aim_dir = _torso_fwd * 0.86 + _torso_left * 0.46 + _torso_up * -0.22

	if current_clip != "Rifle_Fire" and current_mode != Mode.RELOAD and absf(aim_pitch_rad) > 0.02:
		aim_dir.y = clampf(aim_dir.y + sin(aim_pitch_rad) * 0.55, -0.52, 0.52)

	var fwd := aim_dir.normalized()
	var up := Vector3.UP
	if absf(fwd.dot(up)) > 0.94:
		up = Vector3.BACK
	var right := up.cross(fwd).normalized()
	up = fwd.cross(right).normalized()
	var r_basis := Basis(right, up, fwd)
	var r_pos := butt_target - r_basis * (BUTT_ANCHOR * RIFLE_SCALE)
	_rifle_holder.global_transform = Transform3D(r_basis, r_pos)

	var grip_w := _rifle_holder.global_transform * (GRIP_ANCHOR * RIFLE_SCALE)
	grip_w += right * -0.014 + up * -0.006 + fwd * -0.024
	var fore_w := _rifle_holder.global_transform * (FOREGRIP_ANCHOR * RIFLE_SCALE)
	fore_w += up * -0.008 + right * 0.010
	if left_mag_blend > 0.01:
		fore_w = fore_w.lerp(hl_w, left_mag_blend * 0.85)

	var pole_r := sh_r + _torso_right * 0.22 + _torso_up * -0.26 + _torso_fwd * 0.08
	var pole_l := sh_l + _torso_left * 0.16 + _torso_up * -0.28 + _torso_fwd * 0.14
	_solve_two_bone_ik("R", grip_w, pole_r)
	if left_mag_blend < 0.98:
		_solve_two_bone_ik("L", fore_w, pole_l)


func _solve_two_bone_ik(side: String, target_w: Vector3, pole_w: Vector3) -> void:
	var ua_id := int(_bone_ids.get("UpperArm_" + side, -1))
	var la_id := int(_bone_ids.get("LowerArm_" + side, -1))
	var hd_id := int(_bone_ids.get("Hand_" + side, -1))
	if ua_id < 0 or la_id < 0 or hd_id < 0:
		return

	var p_u := _skel.global_transform * _skel.get_bone_global_pose(ua_id).origin
	var p_l := _skel.global_transform * _skel.get_bone_global_pose(la_id).origin
	var p_h := _skel.global_transform * _skel.get_bone_global_pose(hd_id).origin
	var len1 := p_u.distance_to(p_l)
	var len2 := p_l.distance_to(p_h)
	var to_t := target_w - p_u
	var raw_d := to_t.length()
	if raw_d < 0.001:
		return
	var d := clampf(raw_d, absf(len1 - len2) + 0.015, len1 + len2 - 0.006)
	var dir := to_t / raw_d
	var pole_dir := pole_w - p_u
	pole_dir -= dir * pole_dir.dot(dir)
	if pole_dir.length_squared() < 1e-6:
		pole_dir = (Vector3(-0.4 if side == "R" else 0.4, -1.0, -0.2))
		pole_dir -= dir * pole_dir.dot(dir)
	pole_dir = pole_dir.normalized()

	var cos_a := clampf((len1 * len1 + d * d - len2 * len2) / (2.0 * len1 * d), -1.0, 1.0)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
	var elbow_w := p_u + dir * (cos_a * len1) + pole_dir * (sin_a * len1)

	_aim_bone_toward(ua_id, p_l, elbow_w)
	p_h = _skel.global_transform * _skel.get_bone_global_pose(hd_id).origin
	_aim_bone_toward(la_id, p_h, target_w)


func _aim_bone_toward(idx: int, child_w: Vector3, target_w: Vector3) -> void:
	var sk_xf := _skel.global_transform
	var cur_gp := _skel.get_bone_global_pose(idx)
	var origin_w := sk_xf * cur_gp.origin
	var cur_dir := (child_w - origin_w).normalized()
	var dst_dir := (target_w - origin_w).normalized()
	if cur_dir.length_squared() < 1e-6 or dst_dir.length_squared() < 1e-6:
		return
	var dot := cur_dir.dot(dst_dir)
	var delta_q := Quaternion.IDENTITY
	if dot < -0.999:
		var orth := cur_dir.cross(Vector3.UP)
		if orth.length_squared() < 1e-5:
			orth = cur_dir.cross(Vector3.RIGHT)
		delta_q = Quaternion(orth.normalized(), PI)
	else:
		delta_q = Quaternion(cur_dir, dst_dir)
	var cur_bw := (sk_xf.basis * cur_gp.basis).orthonormalized()
	var target_bw := Basis(delta_q) * cur_bw
	var parent_idx := _skel.get_bone_parent(idx)
	var parent_bw := sk_xf.basis
	if parent_idx >= 0:
		parent_bw = sk_xf.basis * _skel.get_bone_global_pose(parent_idx).basis
	var local_b := parent_bw.orthonormalized().inverse() * target_bw
	_skel.set_bone_pose_rotation(idx, local_b.get_rotation_quaternion().normalized())
	_skel.force_update_bone_child_transform(idx)


func _init_sling_chains() -> void:
	if _rifle_skel == null:
		return
	var defs := [
		["Wp_Band.01", "Wp_Band.02", "Wp_Band.03", "Wp_Band.04", "Wp_Band.05"],
		["Wp_Band.09", "Wp_Band.08", "Wp_Band.07", "Wp_Band.06"],
	]
	var seam_loc := SLING_MID_ANCHOR * RIFLE_SCALE
	for names in defs:
		var ids: Array[int] = []
		var pts: Array[Vector3] = []
		var prev: Array[Vector3] = []
		var rest_loc: Array[Vector3] = []
		var seg_lens: Array[float] = []
		var rest_quats: Array[Quaternion] = []
		var rest_dirs: Array[Vector3] = []
		for bn in names:
			var bid := _rifle_skel.find_bone(bn)
			if bid < 0:
				continue
			ids.append(bid)
			var gp := _rifle_skel.get_bone_global_rest(bid)
			var loc_p := _rifle_holder.to_local(_rifle_skel.global_transform * gp.origin)
			rest_loc.append(loc_p)
			pts.append(_rifle_holder.global_transform * loc_p)
			prev.append(pts[-1])
			rest_quats.append(_rifle_skel.get_bone_rest(bid).basis.get_rotation_quaternion())
		if ids.size() < 2:
			continue
		rest_loc.append(seam_loc)
		pts.append(_rifle_holder.global_transform * seam_loc)
		prev.append(pts[-1])
		for i in range(ids.size()):
			seg_lens.append(maxf(0.015, rest_loc[i].distance_to(rest_loc[i + 1])))
			var r_gp := _rifle_skel.get_bone_global_rest(ids[i])
			var dir_w := (_rifle_holder.global_transform * rest_loc[i + 1] - pts[i]).normalized()
			var bw := (_rifle_skel.global_transform.basis * r_gp.basis).orthonormalized()
			rest_dirs.append((bw.inverse() * dir_w).normalized())
		_sling_chains.append({
			"ids": ids, "pts": pts, "prev": prev, "rest_loc": rest_loc,
			"seg_lens": seg_lens, "rest_quats": rest_quats, "rest_dirs": rest_dirs,
		})


func _update_wp_band_sling(dt: float) -> void:
	if _rifle_skel == null or _sling_chains.is_empty():
		return
	var reset := _last_sling_mode != current_mode or _last_sling_clip != current_clip or dt <= 0.0
	if reset:
		for ch in _sling_chains:
			var rloc: Array = ch["rest_loc"]
			for i in range(rloc.size()):
				var wp := _rifle_holder.global_transform * (rloc[i] as Vector3)
				ch["pts"][i] = wp
				ch["prev"][i] = wp
		_last_sling_mode = current_mode
		_last_sling_clip = current_clip

	var cols := _build_body_colliders()
	var is_slung := current_mode == Mode.SLING
	var substeps := 2 if is_slung else 3
	var iters := 2 if is_slung else 3
	var h := clampf(dt, 0.008, 0.033) / float(substeps)
	var grav := -1.4 if is_slung else -9.8

	for _s in range(substeps):
		for ch in _sling_chains:
			var pts: Array = ch["pts"]
			var prev: Array = ch["prev"]
			var rloc: Array = ch["rest_loc"]
			var root_id: int = ch["ids"][0]
			var root_w := _rifle_skel.global_transform * _rifle_skel.get_bone_global_pose(root_id).origin
			pts[0] = root_w
			prev[0] = root_w
			for i in range(1, pts.size()):
				var p: Vector3 = pts[i]
				var vel := (p - (prev[i] as Vector3)) * 0.84
				prev[i] = p
				p += vel + Vector3(0.0, grav * h * h, 0.0)
				var tgt := _rifle_holder.global_transform * (rloc[i] as Vector3)
				p = p.lerp(tgt, 0.42 if is_slung else 0.12)
				pts[i] = _push_out_all(p, 0.008, cols)
		for _it in range(iters):
			for ch in _sling_chains:
				var pts: Array = ch["pts"]
				var lens: Array = ch["seg_lens"]
				for i in range(lens.size()):
					var a: Vector3 = pts[i]
					var b: Vector3 = pts[i + 1]
					var d := b - a
					var dist := d.length()
					if dist < 1e-5:
						continue
					var diff := (dist - float(lens[i])) / dist
					if i == 0:
						pts[i + 1] = b - d * diff
					else:
						pts[i] = a + d * (diff * 0.5)
						pts[i + 1] = b - d * (diff * 0.5)
			if _sling_chains.size() == 2:
				var p0: Array = _sling_chains[0]["pts"]
				var p1: Array = _sling_chains[1]["pts"]
				var mid := ((p0[-1] as Vector3) + (p1[-1] as Vector3)) * 0.5
				p0[-1] = mid
				p1[-1] = mid

	var sk_b := _rifle_skel.global_transform.basis
	for ch in _sling_chains:
		var ids: Array = ch["ids"]
		var pts: Array = ch["pts"]
		var rquats: Array = ch["rest_quats"]
		var rdirs: Array = ch["rest_dirs"]
		for i in range(ids.size()):
			var bid: int = ids[i]
			var pid := _rifle_skel.get_bone_parent(bid)
			var pb := (
				sk_b if pid < 0 else (sk_b * _rifle_skel.get_bone_global_pose(pid).basis)
			).orthonormalized()
			var bw := (pb * Basis(rquats[i] as Quaternion)).orthonormalized()
			var cur_d := (bw * (rdirs[i] as Vector3)).normalized()
			var dst_d := ((pts[i + 1] as Vector3) - (pts[i] as Vector3)).normalized()
			if dst_d.length_squared() < 1e-6:
				continue
			var dq := Quaternion(cur_d, dst_d)
			var lb := pb.inverse() * (Basis(dq) * bw)
			_rifle_skel.set_bone_pose_rotation(bid, lb.get_rotation_quaternion().normalized())
			_rifle_skel.force_update_bone_child_transform(bid)


func _compute_torso_basis() -> bool:
	if not _bone_ids.has("UpperChest") or not _bone_ids.has("Hips"):
		return false
	_chest_pos = _bone_world_pos("UpperChest")
	var hips := _bone_world_pos("Hips")
	var sh_l := _bone_world_pos("Shoulder_L")
	var sh_r := _bone_world_pos("Shoulder_R")
	_torso_up = (_chest_pos - hips).normalized()
	_torso_left = (sh_l - sh_r).normalized()
	_torso_fwd = _torso_left.cross(_torso_up).normalized()
	_torso_left = _torso_up.cross(_torso_fwd).normalized()
	_torso_right = -_torso_left
	_torso_back = -_torso_fwd
	return _torso_fwd.length_squared() > 0.5


func _build_body_colliders() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var specs := [
		["Hips", "Spine", 0.088, 0.072, true],
		["Spine", "UpperChest", 0.072, 0.070, true],
		["UpperChest", "Neck", 0.068, 0.056, true],
		["UpperLeg_L", "LowerLeg_L", 0.082, 0.064, true],
		["UpperLeg_R", "LowerLeg_R", 0.082, 0.064, true],
		["LowerLeg_L", "Foot_L", 0.058, 0.048, true],
		["LowerLeg_R", "Foot_R", 0.058, 0.048, true],
		["UpperArm_L", "LowerArm_L", 0.052, 0.044, false],
		["UpperArm_R", "LowerArm_R", 0.052, 0.044, false],
		["LowerArm_L", "Hand_L", 0.044, 0.038, false],
		["LowerArm_R", "Hand_R", 0.044, 0.038, false],
	]
	for s in specs:
		if _bone_ids.has(s[0]) and _bone_ids.has(s[1]):
			out.append({
				"a": _bone_world_pos(s[0]), "b": _bone_world_pos(s[1]),
				"ra": s[2], "rb": s[3], "back": s[4],
			})
	if _bone_ids.has("Head"):
		var hc := _bone_world_pos("Head") + _torso_up * 0.055
		out.append({"a": hc, "b": hc, "ra": 0.086, "rb": 0.086, "back": true})
	return out


func _capsule_penetration(p: Vector3, pr: float, col: Dictionary) -> Vector3:
	var a: Vector3 = col["a"]
	var b: Vector3 = col["b"]
	var ab := b - a
	var lsq := ab.length_squared()
	var t := 0.0 if lsq < 1e-8 else clampf((p - a).dot(ab) / lsq, 0.0, 1.0)
	var closest := a + ab * t
	var diff := p - closest
	var r := lerpf(float(col["ra"]), float(col["rb"]), t) + pr
	var dsq := diff.length_squared()
	if dsq >= r * r:
		return Vector3.ZERO
	var d := sqrt(maxf(1e-10, dsq))
	var n := diff / d
	if bool(col["back"]) and n.dot(_torso_back) < 0.25:
		n = (n + _torso_back * 1.1).normalized()
	elif not bool(col["back"]):
		n = (n + _torso_back * 0.45).normalized()
	return n * (r - d)


func _push_out_all(p: Vector3, pr: float, cols: Array[Dictionary]) -> Vector3:
	var res := p
	for col in cols:
		res += _capsule_penetration(res, pr, col)
	return res


func _clamp_ang(v: Vector3) -> Vector3:
	return Vector3(clampf(v.x, -0.52, 0.52), clampf(v.y, -0.35, 0.35), clampf(v.z, -0.20, 0.20))


func _cache_bone_ids() -> void:
	for bn in [
		"Hips", "Spine", "UpperChest", "Neck", "Head", "Shoulder_L", "Shoulder_R",
		"UpperArm_L", "LowerArm_L", "Hand_L", "UpperArm_R", "LowerArm_R", "Hand_R",
		"UpperLeg_L", "LowerLeg_L", "Foot_L", "UpperLeg_R", "LowerLeg_R", "Foot_R",
	]:
		var idx := _skel.find_bone(bn)
		if idx >= 0:
			_bone_ids[bn] = idx


func _bone_world_pos(bone_name: String) -> Vector3:
	var idx := int(_bone_ids.get(bone_name, -1))
	if idx < 0:
		return Vector3.ZERO
	return _skel.global_transform * _skel.get_bone_global_pose(idx).origin


func _build_muzzle_fx() -> void:
	var pos := MUZZLE_ANCHOR * RIFLE_SCALE
	_muzzle_light = OmniLight3D.new()
	_muzzle_light.position = pos
	_muzzle_light.light_color = Color(1.0, 0.86, 0.56)
	_muzzle_light.light_energy = 0.0
	_muzzle_light.omni_range = 6.5
	_rifle_holder.add_child(_muzzle_light)

	_muzzle_flash = MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.005
	cone.bottom_radius = 0.075
	cone.height = 0.22
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.90, 0.55, 0.92)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.78, 0.35)
	mat.emission_energy_multiplier = 3.5
	cone.material = mat
	_muzzle_flash.mesh = cone
	_muzzle_flash.position = pos + Vector3(0.0, 0.0, 0.11)
	_muzzle_flash.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	_muzzle_flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_muzzle_flash.visible = false
	_rifle_holder.add_child(_muzzle_flash)


func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D
	for child in node.get_children():
		var found := _find_skeleton(child)
		if found != null:
			return found
	return null
