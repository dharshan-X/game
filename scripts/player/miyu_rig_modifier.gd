class_name MiyuRigModifier
extends SkeletonModifier3D

## Invokes MiyuRifleRig right after AnimationPlayer updates skeleton poses each frame.
var target_rig: Node


func _process_modification() -> void:
	if target_rig != null and target_rig.has_method("apply_skeleton_modification"):
		target_rig.call("apply_skeleton_modification", get_process_delta_time())
