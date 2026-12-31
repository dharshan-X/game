class_name MiyuClimbIK
extends RefCounted

## Hugs Miyu's pelvis/spine close to 3D sloped rock contours and pins her hands & feet
## directly onto real rock surface holds via 2-bone IK with zero floating air gap.

const WALL_MASK := 1 | 2
const HIPS_CLEARANCE := 0.215
const CHEST_CLEARANCE := 0.225
const HAND_CLEARANCE := 0.048
const FOOT_CLEARANCE := 0.068

var _skel: Skeleton3D
var _hips_id: int = -1
var _spine_id: int = -1
var _chest_id: int = -1
var _upper_chest_id: int = -1
var _smooth_hips_shift: Vector3 = Vector3.ZERO
var _smooth_spine_pitch: float = 0.0
var _hips_shift_init: bool = false
var _arms: Array[Dictionary] = []
var _legs: Array[Dictionary] = []


func setup(skel: Skeleton3D) -> void:
	_skel = skel
	_hips_id = skel.find_bone("Hips")
	_spine_id = skel.find_bone("Spine")
	_chest_id = skel.find_bone("Chest")
	_upper_chest_id = skel.find_bone("UpperChest")
	if _upper_chest_id < 0:
		_upper_chest_id = _chest_id
	_arms.clear()
	_legs.clear()
	for side in ["L", "R"]:
		var ua := skel.find_bone("UpperArm_" + side)
		var la := skel.find_bone("LowerArm_" + side)
		var hd := skel.find_bone("Hand_" + side)
		if ua >= 0 and la >= 0 and hd >= 0:
			_arms.append({
				"side": side, "u": ua, "l": la, "e": hd,
				"smooth_pos": Vector3.ZERO, "init": false,
			})
		var ul := skel.find_bone("UpperLeg_" + side)
		var ll := skel.find_bone("LowerLeg_" + side)
		var ft := skel.find_bone("Foot_" + side)
		if ul >= 0 and ll >= 0 and ft >= 0:
			_legs.append({
				"side": side, "u": ul, "l": ll, "e": ft,
				"smooth_pos": Vector3.ZERO, "init": false,
			})


func reset_smoothing() -> void:
	_hips_shift_init = false
	_smooth_hips_shift = Vector3.ZERO
	_smooth_spine_pitch = 0.0
	for a in _arms:
		a["init"] = false
	for l in _legs:
		l["init"] = false


func solve(
	delta: float,
	wall_normal: Vector3,
	slope_pitch: float,
	at_ledge_lip: bool,
	ledge_lip_y: float,
	is_moving: bool,
	char_right: Vector3,
	world_3d: World3D,
	exclude_rid: RID,
	pointers: MiyuPhysicsPointers
) -> void:
	if _skel == null or world_3d == null or wall_normal.length_squared() < 0.1:
		return
	var space := world_3d.direct_space_state
	var into_wall := -wall_normal.normalized()
	var right_n := char_right.normalized()
	var sm := 1.0 - exp(-18.0 * clampf(delta, 0.001, 0.05))

	# 1. Closed-loop 2-DOF torso hug: shift Hips to HIPS_CLEARANCE, then pitch Spine/Chest
	# so UpperChest also hugs sloped boulders at CHEST_CLEARANCE without pushing Hips into bulges.
	_hug_torso_to_rock(space, into_wall, wall_normal, right_n, slope_pitch, exclude_rid, sm)

	# 2. Pin hands directly onto the rock surface (with downward crown-grip fallback near summits).
	var hand_blend := 0.94 if is_moving else 1.0
	for arm in _arms:
		var side := String(arm["side"])
		var shoulder_w := _bone_w(int(arm["u"]))
		var hand_w := _bone_w(int(arm["e"]))
		var hit := _probe_limb_hold(
			space, hand_w, shoulder_w, wall_normal, into_wall, at_ledge_lip, ledge_lip_y, true, exclude_rid
		)
		if hit.is_empty():
			if pointers != null:
				pointers.set_hand_contact(
					side, hand_w + wall_normal * 0.25, hand_w + into_wall * 0.95, false, hand_w, wall_normal
				)
			continue

		var h_pos := hit["position"] as Vector3
		var h_nrm := (hit["normal"] as Vector3).normalized()
		var lift_arc := 0.0
		if is_moving:
			var rel_reach := (hand_w.y - shoulder_w.y)
			lift_arc = clampf((rel_reach - 0.14) * 0.08, 0.0, 0.022)
		var target := h_pos + h_nrm * (HAND_CLEARANCE + lift_arc)
		if at_ledge_lip:
			target.y = ledge_lip_y + 0.02

		if not bool(arm["init"]):
			arm["smooth_pos"] = target
			arm["init"] = true
		else:
			arm["smooth_pos"] = (arm["smooth_pos"] as Vector3).lerp(target, sm)

		var solved_t := hand_w.lerp(arm["smooth_pos"] as Vector3, hand_blend)
		if pointers != null:
			pointers.set_hand_contact(
				side, hit["ray_start"] as Vector3, hit["ray_end"] as Vector3, true, h_pos, h_nrm
			)

		var side_sign := -1.0 if side == "L" else 1.0
		# Anchor elbow pole below shoulder so elbows always point naturally downward like a climber.
		var pole := shoulder_w + wall_normal * 0.26 + right_n * (0.22 * side_sign) + Vector3.DOWN * 0.28
		_solve_two_bone(int(arm["u"]), int(arm["l"]), int(arm["e"]), solved_t, pole)

	# 4. Plant feet directly onto rock footholds with zero floating gap.
	var foot_blend := 0.86 if is_moving else 0.96
	for leg in _legs:
		var side := String(leg["side"])
		var hip_w := _bone_w(int(leg["u"]))
		var knee_w := _bone_w(int(leg["l"]))
		var foot_w := _bone_w(int(leg["e"]))
		var hit := _probe_limb_hold(
			space, foot_w, hip_w, wall_normal, into_wall, false, 0.0, false, exclude_rid
		)
		if hit.is_empty():
			if pointers != null:
				pointers.set_foot_contact(
					side, foot_w + wall_normal * 0.25, foot_w + into_wall * 0.95, false, foot_w, wall_normal
				)
			continue

		var h_pos := hit["position"] as Vector3
		var h_nrm := (hit["normal"] as Vector3).normalized()
		var target := h_pos + h_nrm * FOOT_CLEARANCE
		if not bool(leg["init"]):
			leg["smooth_pos"] = target
			leg["init"] = true
		else:
			leg["smooth_pos"] = (leg["smooth_pos"] as Vector3).lerp(target, sm)

		var solved_t := foot_w.lerp(leg["smooth_pos"] as Vector3, foot_blend)
		if pointers != null:
			pointers.set_foot_contact(
				side, hit["ray_start"] as Vector3, hit["ray_end"] as Vector3, true, h_pos, h_nrm
			)

		var side_sign := -1.0 if side == "L" else 1.0
		var pole := knee_w + wall_normal * 0.24 + right_n * (0.24 * side_sign)
		_solve_two_bone(int(leg["u"]), int(leg["l"]), int(leg["e"]), solved_t, pole)


func _hug_torso_to_rock(
	space: PhysicsDirectSpaceState3D,
	into_wall: Vector3,
	wall_normal: Vector3,
	right_n: Vector3,
	slope_pitch: float,
	exclude_rid: RID,
	sm: float
) -> void:
	if _hips_id < 0:
		return

	# Step A: Position Hips cleanly at HIPS_CLEARANCE outside the lower rock surface.
	var hips_w := _bone_w(_hips_id)
	var h_hit := _probe_torso_ray(space, hips_w, into_wall, wall_normal, exclude_rid)
	var target_shift := Vector3.ZERO
	if not h_hit.is_empty():
		var h_gap := ((h_hit["position"] as Vector3) - hips_w).dot(into_wall)
		target_shift = into_wall * clampf(h_gap - HIPS_CLEARANCE, -0.18, 0.36)

	if not _hips_shift_init:
		_smooth_hips_shift = target_shift
	else:
		_smooth_hips_shift = _smooth_hips_shift.lerp(target_shift, sm)
	if _smooth_hips_shift.length_squared() > 1e-6:
		_shift_bone_world(_hips_id, _smooth_hips_shift)

	# Step B: Measure UpperChest gap AFTER shifting Hips, and pitch Spine/Chest forward so
	# shoulders hug sloped rocks (and cancel Climb_Wall's backward torso lean) within arm reach.
	var probe_id := _upper_chest_id if _upper_chest_id >= 0 else _hips_id
	var chest_w := _bone_w(probe_id)
	var new_hips_w := _bone_w(_hips_id)
	var c_hit := _probe_torso_ray(space, chest_w, into_wall, wall_normal, exclude_rid)
	var want_pitch := slope_pitch * 0.75
	if not c_hit.is_empty():
		var c_gap := ((c_hit["position"] as Vector3) - chest_w).dot(into_wall)
		var lever := maxf(0.24, chest_w.distance_to(new_hips_w))
		want_pitch = clampf(
			atan2(c_gap - CHEST_CLEARANCE, lever),
			deg_to_rad(-8.0),
			deg_to_rad(46.0)
		)

	if not _hips_shift_init:
		_smooth_spine_pitch = want_pitch
		_hips_shift_init = true
	else:
		_smooth_spine_pitch = lerpf(_smooth_spine_pitch, want_pitch, sm)

	if absf(_smooth_spine_pitch) > 0.005:
		_apply_world_rot(_hips_id, Basis(right_n, -_smooth_spine_pitch * 0.32))
		if _spine_id >= 0:
			_apply_world_rot(_spine_id, Basis(right_n, -_smooth_spine_pitch * 0.40))
		if _chest_id >= 0:
			_apply_world_rot(_chest_id, Basis(right_n, -_smooth_spine_pitch * 0.28))


func _probe_torso_ray(
	space: PhysicsDirectSpaceState3D,
	origin_w: Vector3,
	into_wall: Vector3,
	wall_normal: Vector3,
	exclude_rid: RID
) -> Dictionary:
	var r_from := origin_w + wall_normal * 0.30
	var r_to := origin_w + into_wall * 1.15
	var hit := space.intersect_ray(
		PhysicsRayQueryParameters3D.create(r_from, r_to, WALL_MASK, [exclude_rid])
	)
	if hit.is_empty():
		r_to = origin_w + (into_wall - Vector3.UP * 0.45).normalized() * 1.15
		hit = space.intersect_ray(
			PhysicsRayQueryParameters3D.create(r_from, r_to, WALL_MASK, [exclude_rid])
		)
	return hit


func _probe_limb_hold(
	space: PhysicsDirectSpaceState3D,
	limb_w: Vector3,
	root_w: Vector3,
	wall_normal: Vector3,
	into_wall: Vector3,
	at_ledge_lip: bool,
	ledge_lip_y: float,
	is_hand: bool,
	exclude_rid: RID
) -> Dictionary:
	var start := limb_w + wall_normal * 0.32
	var end_p := limb_w + into_wall * 0.98
	if at_ledge_lip and is_hand:
		start.y = ledge_lip_y - 0.04
		end_p.y = ledge_lip_y - 0.04
	var hit := space.intersect_ray(
		PhysicsRayQueryParameters3D.create(start, end_p, WALL_MASK, [exclude_rid])
	)
	if not hit.is_empty():
		hit["ray_start"] = start
		hit["ray_end"] = end_p
		return hit

	# Fallback angled downward ray catches sloped boulder crowns & recessed rock shelves cleanly.
	var crown_dir := (into_wall - Vector3.UP * (0.58 if is_hand else 0.32)).normalized()
	var c_start := (root_w.lerp(limb_w, 0.65)) + wall_normal * 0.26
	var c_end := c_start + crown_dir * 1.05
	hit = space.intersect_ray(
		PhysicsRayQueryParameters3D.create(c_start, c_end, WALL_MASK, [exclude_rid])
	)
	if not hit.is_empty():
		hit["ray_start"] = c_start
		hit["ray_end"] = c_end
	return hit


func _solve_two_bone(
	u_id: int, l_id: int, e_id: int, target_w: Vector3, pole_w: Vector3
) -> void:
	var p_u := _bone_w(u_id)
	var p_l := _bone_w(l_id)
	var p_e := _bone_w(e_id)
	var len1 := p_u.distance_to(p_l)
	var len2 := p_l.distance_to(p_e)
	var to_t := target_w - p_u
	var raw_d := to_t.length()
	if raw_d < 0.005:
		return
	var d := clampf(raw_d, absf(len1 - len2) + 0.012, len1 + len2 - 0.003)
	var dir := to_t / raw_d
	var pole_dir := pole_w - p_u
	pole_dir -= dir * pole_dir.dot(dir)
	if pole_dir.length_squared() < 1e-6:
		return
	pole_dir = pole_dir.normalized()

	var cos_a := clampf((len1 * len1 + d * d - len2 * len2) / (2.0 * len1 * d), -1.0, 1.0)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
	var mid_w := p_u + dir * (cos_a * len1) + pole_dir * (sin_a * len1)

	_aim_bone(u_id, p_l, mid_w)
	p_e = _bone_w(e_id)
	_aim_bone(l_id, p_e, target_w)


func _aim_bone(idx: int, child_w: Vector3, target_w: Vector3) -> void:
	var origin_w := _bone_w(idx)
	var cur_d := (child_w - origin_w).normalized()
	var dst_d := (target_w - origin_w).normalized()
	if cur_d.length_squared() < 1e-6 or dst_d.length_squared() < 1e-6:
		return
	_apply_world_rot(idx, Basis(Quaternion(cur_d, dst_d)))


func _apply_world_rot(idx: int, world_rot: Basis) -> void:
	var sk_b := _skel.global_transform.basis
	var cur_bw := (sk_b * _skel.get_bone_global_pose(idx).basis).orthonormalized()
	var target_bw := world_rot * cur_bw
	var pid := _skel.get_bone_parent(idx)
	var p_bw := sk_b if pid < 0 else (sk_b * _skel.get_bone_global_pose(pid).basis)
	var loc_b := p_bw.orthonormalized().inverse() * target_bw
	_skel.set_bone_pose_rotation(idx, loc_b.get_rotation_quaternion().normalized())
	_skel.force_update_bone_child_transform(idx)


func _shift_bone_world(idx: int, delta_w: Vector3) -> void:
	var pid := _skel.get_bone_parent(idx)
	var p_bw := _skel.global_transform.basis
	if pid >= 0:
		p_bw = p_bw * _skel.get_bone_global_pose(pid).basis
	var delta_loc := p_bw.orthonormalized().inverse() * delta_w
	_skel.set_bone_pose_position(idx, _skel.get_bone_pose_position(idx) + delta_loc)
	_skel.force_update_bone_child_transform(idx)


func _bone_w(idx: int) -> Vector3:
	return _skel.global_transform * _skel.get_bone_global_pose(idx).origin
