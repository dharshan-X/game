extends Node3D

const OUTPUT_DIR := "/tmp/godot_miyu_renders"


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(OUTPUT_DIR)
	_setup_stage_environment()

	var miyu_scene := load("res://assets/models/characters/miyu/miyu_tpose.glb") as PackedScene
	var rifle_scene := load("res://assets/models/weapons/miyu_rifle.glb") as PackedScene

	var miyu := miyu_scene.instantiate() as Node3D
	miyu.position = Vector3(-0.35, 0.0, 0.0)
	_apply_anime_toon_shading(miyu)
	add_child(miyu)

	var rifle := rifle_scene.instantiate() as Node3D
	# Display extracted rifle beside Miyu in profile to show barrel, scope, stock, and sling
	rifle.position = Vector3(0.68, 0.92, 0.0)
	rifle.rotation_degrees = Vector3(0.0, -90.0, 0.0)
	_apply_anime_toon_shading(rifle)
	add_child(rifle)

	var cam := Camera3D.new()
	add_child(cam)
	cam.make_current()

	for _w in range(5):
		await RenderingServer.frame_post_draw

	# Shot 1: Front T-pose + extracted rifle side-by-side
	_configure_persp_cam(cam, Vector3(0.18, 0.92, 2.85), Vector3(0.18, 0.88, 0.0), 42.0)
	await _capture("01_miyu_tpose_and_extracted_rifle.png")

	# Shot 2: 3/4 turnaround view of Miyu T-pose (centered on Miyu alone)
	rifle.visible = false
	miyu.position = Vector3.ZERO
	_configure_persp_cam(cam, Vector3(1.42, 1.08, 1.98), Vector3(0.0, 0.86, 0.0), 40.0)
	await _capture("02_miyu_tpose_three_quarter.png")

	# Shot 3: Top-down orthographic alignment proof in Godot 4.8
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 1.55
	cam.global_position = Vector3(0.0, 3.2, 0.0)
	cam.global_rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	await _capture("03_miyu_tpose_top_ortho.png")

	# Shot 4: Close-up of the separately extracted rifle (RABBIT stencil side & 3/4 detail)
	miyu.visible = false
	rifle.visible = true
	rifle.position = Vector3(0.0, 0.85, 0.0)
	rifle.rotation_degrees = Vector3(0.0, 90.0, 0.0)
	_configure_persp_cam(cam, Vector3(0.18, 0.88, 1.25), Vector3(0.05, 0.83, 0.0), 38.0)
	await _capture("04_extracted_miyu_rifle_closeup.png")

	get_tree().quit(0)


func _setup_stage_environment() -> void:
	var mats := HandpaintedMaterials.new()
	var sky := Sky.new()
	sky.sky_material = mats.get_sky_material()

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.20, 0.24, 0.30)
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.96, 0.96, 0.98)
	env.ambient_light_energy = 0.82
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC

	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	# Soft frontal-elevated anime key light so hand-painted face & uniform textures read cleanly
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-18.0, 22.0, 0.0)
	sun.light_color = Color(1.0, 0.98, 0.95)
	sun.light_energy = 0.48
	sun.shadow_enabled = false
	add_child(sun)

	# Subtle turntable pedestal disc under Miyu's feet (y = 0)
	var disc_mi := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.85
	cyl.bottom_radius = 0.88
	cyl.height = 0.03
	var disc_mat := StandardMaterial3D.new()
	disc_mat.albedo_color = Color(0.28, 0.32, 0.39)
	disc_mat.roughness = 0.95
	cyl.material = disc_mat
	disc_mi.mesh = cyl
	disc_mi.position = Vector3(0.0, -0.016, 0.0)
	add_child(disc_mi)


func _apply_anime_toon_shading(root_node: Node) -> void:
	if root_node is MeshInstance3D:
		var mi := root_node as MeshInstance3D
		if mi.mesh != null:
			for s in range(mi.mesh.get_surface_count()):
				var base_mat := mi.get_active_material(s) as StandardMaterial3D
				if base_mat != null:
					var dup := base_mat.duplicate() as StandardMaterial3D
					dup.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
					dup.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
					dup.roughness = 1.0
					mi.set_surface_override_material(s, dup)
	for child in root_node.get_children():
		_apply_anime_toon_shading(child)


func _configure_persp_cam(cam: Camera3D, pos: Vector3, target: Vector3, fov_deg: float) -> void:
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.fov = fov_deg
	cam.look_at_from_position(pos, target, Vector3.UP)


func _capture(filename: String) -> void:
	for _f in range(3):
		await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var out_path := OUTPUT_DIR + "/" + filename
	img.save_png(out_path)
	print("SAVED_MIYU_RENDER: ", out_path, " (", img.get_width(), "x", img.get_height(), ")")
