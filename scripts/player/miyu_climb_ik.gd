class_name MiyuClimbIK
extends RefCounted

## Pins Miyu's hands and feet onto actual rock/cliff/ledge contact points via 2-bone IK
## while climbing or hanging, and writes live contact coordinates into MiyuPhysicsPointers.

const WALL_MASK := 1 | 2
const HAND_CLEARANCE := 0.035
const FOOT_CLEARANCE := 0.055

var _skel: Skeleton3D
var _hips_id: int = -1
var _arms: Array[Dictionary] = []
var _legs: Array[Dictionary] = []


func setup(skel: Skeleton3D) -> void:
	_skel = skel
	_hips_id = skel.find_bone("Hips")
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
	var sm := 1.0 - exp(-15.0 * clampf(delta, 0.001, 0.05))
	# Keep IK light during active climbing swings so hands reach naturally instead of scraping rock.
	var hand_blend := 0.36 if is_moving else 0.82
	var foot_blend := 0.32 if is_moving else 0.72

	# Gently pitch hips forward so torso hugs sloped cliff faces instead of floating upright.
	if _hips_id >= 0 and absf(slope_pitch) > 0.02:
		_apply_world_rot(_hips_id, Basis(char_right.normalized(), -slope_pitch * 0.55))

	# 1. Pin both hands onto the real rock face or exact ledge lip edge.
	for arm in _arms:
		var side := String(arm["side"])
		var hand_w := _bone_w(int(arm["e"]))
		var elbow_w := _bone_w(int(arm["l"]))
		var start := hand_w + wall_normal * 0.36
		var end_p := hand_w + into_wall * 0.58
		if at_ledge_lip:
			start.y = ledge_lip_y - 0.04
			end_p.y = ledge_lip_y - 0.04

		var q := PhysicsRayQueryParameters3D.create(start, end_p, WALL_MASK, [exclude_rid])
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			if pointers != null:
				pointers.set_hand_contact(side, start, end_p, false, end_p, wall_normal)
			continue

		var h_pos := hit["position"] as Vector3
		var h_nrm := (hit["normal"] as Vector3).normalized()
		var target := h_pos + h_nrm * HAND_CLEARANCE
		if at_ledge_lip:
			target.y = ledge_lip_y + 0.02
		if not bool(arm["init"]):
			arm["smooth_pos"] = target
			arm["init"] = true
		else:
			arm["smooth_pos"] = (arm["smooth_pos"] as Vector3).lerp(target, sm)

		var solved_t := hand_w.lerp(arm["smooth_pos"] as Vector3, hand_blend)
		if solved_t.distance_to(hand_w) > 0.24:
			solved_t = hand_w + (solved_t - hand_w).normalized() * 0.24
		if pointers != null:
			pointers.set_hand_contact(side, start, end_p, true, h_pos, h_nrm)

		var side_sign := -1.0 if side == "L" else 1.0
		var pole := elbow_w + wall_normal * 0.32 + char_right * (0.18 * side_sign) + Vector3.DOWN * 0.14
		_solve_two_bone(int(arm["u"]), int(arm["l"]), int(arm["e"]), solved_t, pole)

	# 2. Plant feet onto rock footholds while climbing vertical/sloped faces.
	for leg in _legs:
		var side := String(leg["side"])
		var foot_w := _bone_w(int(leg["e"]))
		var knee_w := _bone_w(int(leg["l"]))
		var start := foot_w + wall_normal * 0.38
		var end_p := foot_w + into_wall * 0.62
		var q := PhysicsRayQueryParameters3D.create(start, end_p, WALL_MASK, [exclude_rid])
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			if pointers != null:
				pointers.set_foot_contact(side, start, end_p, false, end_p, wall_normal)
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
		if solved_t.distance_to(foot_w) > 0.24:
			solved_t = foot_w + (solved_t - foot_w).normalized() * 0.24
		if pointers != null:
			pointers.set_foot_contact(side, start, end_p, true, h_pos, h_nrm)

		var side_sign := -1.0 if side == "L" else 1.0
		var pole := knee_w + wall_normal * 0.25 + char_right * (0.28 * side_sign)
		_solve_two_bone(int(leg["u"]), int(leg["l"]), int(leg["e"]), solved_t, pole)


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
	var d := clampf(raw_d, absf(len1 - len2) + 0.015, len1 + len2 - 0.005)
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


func _bone_w(idx: int) -> Vector3:
	return _skel.global_transform * _skel.get_bone_global_pose(idx).origin
