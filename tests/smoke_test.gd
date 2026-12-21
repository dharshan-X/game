extends SceneTree


func _init() -> void:
	var scene: PackedScene = load("res://scenes/world/main.tscn")
	if scene == null:
		push_error("Failed to load res://scenes/world/main.tscn")
		quit(1)
		return

	var instance: Node = scene.instantiate()
	if not (instance is Node3D):
		push_error("Main scene root must be a Node3D")
		instance.free()
		quit(1)
		return

	var required_nodes: Array[String] = ["WorldEnvironment", "SunLight", "Ground", "Camera3D"]
	for node_name in required_nodes:
		if not instance.has_node(node_name):
			push_error("Missing required node in main scene: %s" % node_name)
			instance.free()
			quit(1)
			return

	instance.free()
	print("SMOKE_TEST_OK")
	quit(0)
