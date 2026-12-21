extends Node3D

const OUTPUT_DIR := "/tmp/godot_showcase_renders"


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(OUTPUT_DIR)
	var main_packed := load("res://scenes/world/main.tscn") as PackedScene
	var main_inst := main_packed.instantiate()
	add_child(main_inst)

	var cam := main_inst.get_node("Camera3D") as FreeCamera
	var builder := main_inst.get_node("OpenWorld") as OpenWorldBuilder
	var presets := builder.get_cameras()

	# Allow sky radiance cubemap, shaders, and directional shadow cascades to settle
	for _w in range(6):
		await RenderingServer.frame_post_draw

	for idx in range(presets.size()):
		cam.apply_preset(idx)
		for _f in range(3):
			await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var shot_name := String(presets[idx].get("name", "shot_%02d" % idx))
		var out_path := OUTPUT_DIR + "/" + shot_name + ".png"
		img.save_png(out_path)
		print("SAVED_RENDER: ", out_path, " (", img.get_width(), "x", img.get_height(), ")")

	get_tree().quit(0)
