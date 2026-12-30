class_name MiyuAnimationController
extends Node

const LOOP_CLIPS := {
	"Idle_Subtle": true,
	"Idle_Alert": true,
	"Walk": true,
	"Walk_Backwards": true,
	"Strafe_Left": true,
	"Strafe_Right": true,
	"Jog": true,
	"Run": true,
	"Sprint": true,
	"Crouch_Idle": true,
	"Sneak_Walk": true,
	"Stealth_Walk_Stand": true,
	"Stealth_Run": true,
	"Jump_Air": true,
	"Rifle_Idle": true,
	"Rifle_Walk": true,
	"Rifle_Run": true,
	"Swim_Idle": true,
	"Swim_Forward": true,
	"Swim_Fast": true,
	"Climb_Wall": true,
	"Climb_Ladder": true,
	"Climb_Idle": true,
	"Ledge_Hang": true,
}

const ALL_CLIPS: Array[String] = [
	"Idle_Subtle", "Idle_Alert", "Walk", "Walk_Backwards", "Strafe_Left",
	"Strafe_Right", "Jog", "Run", "Sprint", "Crouch_Idle", "Sneak_Walk",
	"Stealth_Walk_Stand", "Stealth_Run", "Kneel", "Jump_Start", "Jump_Air",
	"Jump_Land", "Jump_Running", "Dodge_Roll", "Dodge_Back", "Dodge_Left",
	"Dodge_Right", "Rifle_Idle", "Rifle_Walk", "Rifle_Run", "Rifle_Fire",
	"Rifle_Reload", "Hit_Chest", "Death",
	"Swim_Idle", "Swim_Forward", "Swim_Fast",
	"Climb_Wall", "Climb_Ladder", "Climb_Idle", "Ledge_Hang",
	"Ledge_Climb_Up", "Climb_Mantle",
]

var current_clip: String = ""
var anim_player: AnimationPlayer
var skeleton: Skeleton3D
var head_mesh: MeshInstance3D
var styled_materials: Array[StandardMaterial3D] = []

var _blink_timer: float = 2.6
var _blink_phase: float = 0.0
var _active_expr: String = ""
var _expr_weights: Dictionary = {}


func setup(model_root: Node3D) -> bool:
	anim_player = _find_anim_player(model_root)
	skeleton = _find_skeleton(model_root)
	if anim_player == null or skeleton == null:
		push_error("MiyuAnimationController missing AnimationPlayer or Skeleton3D")
		return false

	_configure_clip_loops()
	styled_materials = AnimeOutlineStyler.apply_character_style(model_root)
	head_mesh = _find_head_mesh(model_root)
	anim_player.playback_default_blend_time = 0.16
	anim_player.callback_mode_process = AnimationPlayer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE
	play_clip("Idle_Subtle", 0.0)
	return true


func has_clip(clip_name: String) -> bool:
	return anim_player != null and anim_player.has_animation(clip_name)


func play_clip(clip_name: String, blend: float = 0.16, speed: float = 1.0) -> void:
	if anim_player == null or not anim_player.has_animation(clip_name):
		return
	if current_clip == clip_name and anim_player.is_playing():
		anim_player.speed_scale = speed
		return
	current_clip = clip_name
	anim_player.speed_scale = speed
	anim_player.play(clip_name, blend, 1.0, speed < 0.0)


func restart_clip(
	clip_name: String, blend: float = 0.08, speed: float = 1.0, start_sec: float = 0.0
) -> void:
	if anim_player == null or not anim_player.has_animation(clip_name):
		return
	current_clip = clip_name
	anim_player.stop()
	anim_player.speed_scale = speed
	anim_player.play(clip_name, blend, 1.0, speed < 0.0)
	if start_sec > 0.001:
		anim_player.seek(start_sec, true)


func is_clip_finished(clip_name: String) -> bool:
	if anim_player == null or current_clip != clip_name:
		return true
	if not anim_player.is_playing():
		return true
	var anim := anim_player.get_animation(clip_name)
	if anim == null:
		return true
	return anim_player.current_animation_position >= anim.length - 0.03


func get_clip_list() -> Array[String]:
	var found: Array[String] = []
	if anim_player == null:
		return found
	for clip_name in ALL_CLIPS:
		if anim_player.has_animation(clip_name):
			found.append(clip_name)
	return found


func set_expression(expr_name: String) -> void:
	_active_expr = expr_name
	_apply_facial_weights(0.0)


func update_face(delta: float, is_dead: bool) -> void:
	if head_mesh == null:
		return
	if is_dead:
		_blink_phase = 1.0
		_apply_facial_weights(1.0)
		return
	_blink_timer -= delta
	if _blink_timer <= 0.0:
		_blink_timer = randf_range(2.8, 5.4)
		_blink_phase = 0.001
	var blink_w := 0.0
	if _blink_phase > 0.0:
		_blink_phase += delta * 7.5
		if _blink_phase >= 2.0:
			_blink_phase = 0.0
		else:
			blink_w = sin(_blink_phase * PI * 0.5)
	_apply_facial_weights(blink_w)


func set_outlines_enabled(enabled: bool) -> void:
	AnimeOutlineStyler.set_outlines_enabled(styled_materials, enabled)


func _configure_clip_loops() -> void:
	for anim_name in anim_player.get_animation_list():
		var anim := anim_player.get_animation(anim_name)
		if anim == null:
			continue
		if LOOP_CLIPS.get(String(anim_name), false):
			anim.loop_mode = Animation.LOOP_LINEAR
		else:
			anim.loop_mode = Animation.LOOP_NONE


func _apply_facial_weights(blink_w: float) -> void:
	if head_mesh == null or head_mesh.mesh == null:
		return
	var mesh := head_mesh.mesh as ArrayMesh
	if mesh == null:
		return
	var count := mesh.get_blend_shape_count()
	for i in range(count):
		var bname := String(mesh.get_blend_shape_name(i))
		var target := 0.0
		if bname == _active_expr:
			target = 1.0
		elif bname.to_lower().contains("blink") or bname == "Close":
			target = maxf(target, blink_w)
		var prev := float(_expr_weights.get(i, 0.0))
		var next := lerpf(prev, target, 0.35)
		_expr_weights[i] = next
		head_mesh.set_blend_shape_value(i, next)


func _find_anim_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for child in node.get_children():
		var found := _find_anim_player(child)
		if found != null:
			return found
	return null


func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D
	for child in node.get_children():
		var found := _find_skeleton(child)
		if found != null:
			return found
	return null


func _find_head_mesh(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D and node.name == "head":
		return node as MeshInstance3D
	for child in node.get_children():
		var found := _find_head_mesh(child)
		if found != null:
			return found
	return null
