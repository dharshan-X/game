class_name MiyuProceduralModifier
extends SkeletonModifier3D

## Runs procedural body/foot/look/secondary animation right before MiyuRigModifier.
var target_animator: Node


func _process_modification() -> void:
	if target_animator != null and target_animator.has_method("apply_procedural_pose"):
		target_animator.call("apply_procedural_pose", get_process_delta_time())
