class_name MiyuPhysicsPointers
extends RefCounted

## Central registry of live body physics sensor/contact pointers on Miyu:
## chest, head, ledge_top, hand_l, hand_r, foot_l, foot_r, and water buoyancy.

const WALL_MASK := 1 | 2

var chest: Dictionary = _empty_ptr()
var head: Dictionary = _empty_ptr()
var ledge_top: Dictionary = _empty_ptr()
var hand_l: Dictionary = _empty_ptr()
var hand_r: Dictionary = _empty_ptr()
var foot_l: Dictionary = _empty_ptr()
var foot_r: Dictionary = _empty_ptr()
var water: Dictionary = _empty_ptr()


func probe_wall_sensors(
	player: CharacterBody3D, dir: Vector3, reach: float, head_reach: float
) -> void:
	var flat_dir := Vector3(dir.x, 0.0, dir.z)
	if flat_dir.length_squared() < 1e-4:
		clear_wall_sensors()
		return
	flat_dir = flat_dir.normalized()

	chest = _cast_ray(
		player,
		player.global_position + Vector3(0.0, 0.78, 0.0),
		flat_dir,
		reach
	)
	head = _cast_ray(
		player,
		player.global_position + Vector3(0.0, 1.36, 0.0),
		flat_dir,
		head_reach
	)
	ledge_top = _scan_ledge_top(player, flat_dir, chest)


func clear_wall_sensors() -> void:
	chest["active"] = false
	head["active"] = false
	ledge_top["active"] = false


func clear_hand_pointers() -> void:
	hand_l["active"] = false
	hand_r["active"] = false


func set_foot_contact(
	side: String, origin: Vector3, end_pos: Vector3, hit: bool, pos: Vector3, nrm: Vector3
) -> void:
	var ptr := foot_l if side == "L" else foot_r
	ptr["origin"] = origin
	ptr["end"] = end_pos
	ptr["active"] = hit
	ptr["pos"] = pos
	ptr["normal"] = nrm


func set_hand_contact(
	side: String, origin: Vector3, end_pos: Vector3, hit: bool, pos: Vector3, nrm: Vector3
) -> void:
	var ptr := hand_l if side == "L" else hand_r
	ptr["origin"] = origin
	ptr["end"] = end_pos
	ptr["active"] = hit
	ptr["pos"] = pos
	ptr["normal"] = nrm


func set_water_pointer(world_pos: Vector3, sea_level: float, active: bool) -> void:
	water["origin"] = world_pos + Vector3(0.0, 0.90, 0.0)
	water["end"] = Vector3(world_pos.x, sea_level, world_pos.z)
	water["pos"] = Vector3(world_pos.x, sea_level, world_pos.z)
	water["normal"] = Vector3.UP
	water["active"] = active


func get_all_pointers() -> Dictionary:
	return {
		"chest": chest,
		"head": head,
		"ledge_top": ledge_top,
		"hand_l": hand_l,
		"hand_r": hand_r,
		"foot_l": foot_l,
		"foot_r": foot_r,
		"water": water,
	}


func _cast_ray(
	player: CharacterBody3D, origin: Vector3, dir: Vector3, dist: float
) -> Dictionary:
	var end_pos := origin + dir * dist
	var w3d := player.get_world_3d()
	if w3d == null:
		return {"origin": origin, "end": end_pos, "active": false, "pos": end_pos, "normal": Vector3.UP}
	var q := PhysicsRayQueryParameters3D.create(origin, end_pos, WALL_MASK, [player.get_rid()])
	var hit := w3d.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return {"origin": origin, "end": end_pos, "active": false, "pos": end_pos, "normal": Vector3.UP}
	return {
		"origin": origin,
		"end": end_pos,
		"active": true,
		"pos": hit["position"] as Vector3,
		"normal": (hit["normal"] as Vector3).normalized(),
	}


func _scan_ledge_top(
	player: CharacterBody3D, into_wall: Vector3, chest_hit: Dictionary
) -> Dictionary:
	# Anchor the downward top-of-ledge scan past the actual rock face so domed boulders & sloped cliffs hit.
	var base_xz := player.global_position
	var offsets := [0.66, 0.95]
	if bool(chest_hit["active"]):
		var hp := chest_hit["pos"] as Vector3
		base_xz = Vector3(hp.x, player.global_position.y, hp.z)
		offsets = [0.28, 0.56]
	var last_res := _empty_ptr()
	for off in offsets:
		var top_start := base_xz + into_wall * float(off) + Vector3(0.0, 2.15, 0.0)
		var res := _cast_ray(player, top_start, Vector3.DOWN, 1.90)
		last_res = res
		if bool(res["active"]):
			var nrm := res["normal"] as Vector3
			if nrm.y >= 0.52:
				return res
	last_res["active"] = false
	return last_res


static func _empty_ptr() -> Dictionary:
	return {
		"origin": Vector3.ZERO,
		"end": Vector3.ZERO,
		"active": false,
		"pos": Vector3.ZERO,
		"normal": Vector3.UP,
	}
