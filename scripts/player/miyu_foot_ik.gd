class_name MiyuFootIK
extends RefCounted

const RAY_UP := 0.55
const RAY_DOWN := 0.50
const MAX_PELVIS_DROP := 0.24
const MAX_FOOT_LIFT := 0.26
const MAX_FOOT_TILT := deg_to_rad(26.0)
const ANKLE_GROUND_H := 0.11

var pelvis_offset_y: float = 0.0
var last_left_offset: float = 0.0
var last_right_offset: float = 0.0

var _skel: Skeleton3D
var _hips_id: int = -1
var _legs: Array[Dictionary] = []


func setup(skel: Skeleton3D) -> void:
	_skel = skel
	_hips_id = skel.find_bone("Hips")
	_legs.clear()
	for side in ["L", "R"]:
		var u_id := skel.find_bone("UpperLeg_" + side)
		var l_id := skel.find_bone("LowerLeg_" + side)
		var f_id := skel.find_bone("Foot_" + side)
		if u_id >= 0 and l_id >= 0 and f_id >= 0:
			_legs.append({
				"side": side,
				"u_id": u_id,
				"l_id": l_id,
				"f_id": f_id,
				"smooth_off": 0.0,
				"smooth_nrm": Vector3.UP,
			})


func solve(
	delta: float,
	ik_weight: float,
	extra_pelvis_y: float,
	root_y: float,
	char_fwd: Vector3,
	char_right: Vector3,
	world_3d: World3D,
	exclude_rid: RID,
	pointers: MiyuPhysicsPointers = null
) -> void:
	if _skel == null or _hips_id < 0 or _legs.size() < 2:
		return

	var dt := clampf(delta, 0.001, 0.05)
	var smooth := 1.0 - exp(-15.0 * dt)

	# Snapshot animated foot world positions before shifting hips so targets stay world-anchored.
	var anim_feet: Array[Vector3] = []
	var anim_knees: Array[Vector3] = []
	var ray_hits: Array[bool] = []
	var space := world_3d.direct_space_state if world_3d != null else null

	for leg in _legs:
		var foot_w := _bone_w(int(leg["f_id"]))
		var knee_w := _bone_w(int(leg["l_id"]))
		anim_feet.append(foot_w)
		anim_knees.append(knee_w)
		var target_off := 0.0
		var target_nrm := Vector3.UP
		var hit_ok := false
		if space != null and ik_weight > 0.01:
			var start := Vector3(foot_w.x, root_y + RAY_UP, foot_w.z)
			var end := Vector3(foot_w.x, root_y - RAY_DOWN, foot_w.z)
			var q := PhysicsRayQueryParameters3D.create(start, end, 1 | 2, [exclude_rid])
			var hit := space.intersect_ray(q)
			if not hit.is_empty():
				hit_ok = true
				var h_pos := hit["position"] as Vector3
				target_off = clampf(h_pos.y - root_y, -MAX_PELVIS_DROP, MAX_FOOT_LIFT)
				target_nrm = (hit["normal"] as Vector3).normalized()
				if pointers != null:
					pointers.set_foot_contact(String(leg["side"]), start, end, true, h_pos, target_nrm)
			elif pointers != null:
				pointers.set_foot_contact(String(leg["side"]), start, end, false, end, Vector3.UP)
		ray_hits.append(hit_ok)
		leg["smooth_off"] = lerpf(float(leg["smooth_off"]), target_off * ik_weight, smooth)
		var cur_nrm: Vector3 = leg["smooth_nrm"]
		leg["smooth_nrm"] = cur_nrm.lerp(target_nrm, smooth).normalized()

	var off_l := float(_legs[0]["smooth_off"])
	var off_r := float(_legs[1]["smooth_off"])
	last_left_offset = off_l
	last_right_offset = off_r

	# Drop pelvis to reach the downhill foot so neither leg over-extends on slopes.
	var want_pelvis := clampf(minf(off_l, off_r), -MAX_PELVIS_DROP, 0.04) * ik_weight
	pelvis_offset_y = lerpf(pelvis_offset_y, want_pelvis, smooth)
	var total_pelvis_y := pelvis_offset_y + extra_pelvis_y
	if absf(total_pelvis_y) > 0.0005:
		_shift_bone_world(_hips_id, Vector3(0.0, total_pelvis_y, 0.0))

	if ik_weight <= 0.01:
		return

	for i in range(_legs.size()):
		if not ray_hits[i]:
			continue
		var leg := _legs[i]
		var foot_off := float(leg["smooth_off"])
		var anim_foot := anim_feet[i]
		var foot_h := anim_foot.y - root_y
		var target_foot := anim_foot + Vector3(0.0, foot_off, 0.0)
		var side_sign := -1.0 if String(leg["side"]) == "L" else 1.0
		var pole_w := anim_knees[i] + char_fwd * 0.35 + char_right * (0.06 * side_sign)
		_solve_leg_two_bone(int(leg["u_id"]), int(leg["l_id"]), int(leg["f_id"]), target_foot, pole_w)

		# Align foot pitch/roll softly to ground normal only while planted near terrain.
		var plant_w := clampf(1.0 - (foot_h - ANKLE_GROUND_H) / 0.14, 0.0, 1.0) * ik_weight
		if plant_w > 0.05:
			_align_foot_normal(int(leg["f_id"]), leg["smooth_nrm"] as Vector3, plant_w)


func _solve_leg_two_bone(
	u_id: int, l_id: int, f_id: int, target_w: Vector3, pole_w: Vector3
) -> void:
	var p_u := _bone_w(u_id)
	var p_l := _bone_w(l_id)
	var p_f := _bone_w(f_id)
	var len1 := p_u.distance_to(p_l)
	var len2 := p_l.distance_to(p_f)
	var to_t := target_w - p_u
	var raw_d := to_t.length()
	if raw_d < 0.005:
		return
	var d := clampf(raw_d, absf(len1 - len2) + 0.02, len1 + len2 - 0.005)
	var dir := to_t / raw_d
	var pole_dir := pole_w - p_u
	pole_dir -= dir * pole_dir.dot(dir)
	if pole_dir.length_squared() < 1e-6:
		return
	pole_dir = pole_dir.normalized()

	var cos_a := clampf((len1 * len1 + d * d - len2 * len2) / (2.0 * len1 * d), -1.0, 1.0)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
	var knee_w := p_u + dir * (cos_a * len1) + pole_dir * (sin_a * len1)

	_aim_bone(u_id, p_l, knee_w)
	p_f = _bone_w(f_id)
	_aim_bone(l_id, p_f, target_w)


func _align_foot_normal(foot_id: int, ground_nrm: Vector3, weight: float) -> void:
	var up_dot := clampf(Vector3.UP.dot(ground_nrm), -1.0, 1.0)
	var ang := acos(up_dot)
	if ang < 0.01:
		return
	var axis := Vector3.UP.cross(ground_nrm)
	if axis.length_squared() < 1e-6:
		return
	var tilt := minf(ang, MAX_FOOT_TILT) * weight
	var rot := Basis(axis.normalized(), tilt)
	_apply_world_rot(foot_id, rot)


func _aim_bone(idx: int, child_w: Vector3, target_w: Vector3) -> void:
	var origin_w := _bone_w(idx)
	var cur_d := (child_w - origin_w).normalized()
	var dst_d := (target_w - origin_w).normalized()
	if cur_d.length_squared() < 1e-6 or dst_d.length_squared() < 1e-6:
		return
	var dq := Quaternion(cur_d, dst_d)
	_apply_world_rot(idx, Basis(dq))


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
