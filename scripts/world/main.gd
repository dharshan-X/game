extends Node3D

@onready var world_env: WorldEnvironment = $WorldEnvironment
@onready var sun_light: DirectionalLight3D = $SunLight
@onready var world_builder: OpenWorldBuilder = $OpenWorld
@onready var camera: FreeCamera = $Camera3D
@onready var player: MiyuPlayer = $MiyuPlayer
@onready var hud: GameHud = $GameHud

var atmosphere: DayNightAtmosphere
var motes: AmbientAtmosphereMotes
var _free_cam_mode: bool = false


func _ready() -> void:
	world_builder.build_world()

	atmosphere = DayNightAtmosphere.new()
	atmosphere.name = "DayNightAtmosphere"
	add_child(atmosphere)
	atmosphere.setup(sun_light, world_env, world_builder.materials)

	motes = AmbientAtmosphereMotes.new()
	motes.name = "AmbientAtmosphereMotes"
	add_child(motes)

	camera.preset_cameras = world_builder.get_cameras()
	if not camera.preset_cameras.is_empty():
		camera.apply_preset(0)

	var spawn := world_builder.get_spawn_position()
	player.world_builder = world_builder
	player.sea_level = world_builder.get_sea_level()
	player.set_spawn_point(spawn, PI)
	world_builder.set_focus_node(player)
	_set_camera_mode(false)
	_wire_mobile_hud()
	Input.mouse_mode = (
		Input.MOUSE_MODE_VISIBLE if hud.mobile_mode else Input.MOUSE_MODE_CAPTURED
	)

	# Native 100% crisp 2D HUD + balanced 0.76x 3D render clarity with +31% high-res BC7 textures.
	var vp := get_viewport()
	if vp != null:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = 0.76


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("camera_mode"):
		_set_camera_mode(not _free_cam_mode)
	elif event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo:
			if ke.keycode == KEY_ESCAPE:
				Input.mouse_mode = (
					Input.MOUSE_MODE_VISIBLE
					if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
					else Input.MOUSE_MODE_CAPTURED
				)
			elif ke.keycode == KEY_T:
				atmosphere.cycle_preset()
			elif ke.keycode == KEY_N:
				atmosphere.paused = not atmosphere.paused
			elif ke.keycode == KEY_BRACKETLEFT:
				atmosphere.scrub_hours(-0.75)
			elif ke.keycode == KEY_BRACKETRIGHT:
				atmosphere.scrub_hours(0.75)
			elif ke.keycode == KEY_F3:
				player.toggle_physics_debug()
			elif ke.keycode == KEY_M:
				hud.set_mobile_mode(not hud.mobile_mode)
				Input.mouse_mode = (
					Input.MOUSE_MODE_VISIBLE if hud.mobile_mode else Input.MOUSE_MODE_CAPTURED
				)


func _process(delta: float) -> void:
	if Input.is_physical_key_pressed(KEY_BRACKETLEFT):
		atmosphere.scrub_hours(-delta * 2.4)
	elif Input.is_physical_key_pressed(KEY_BRACKETRIGHT):
		atmosphere.scrub_hours(delta * 2.4)

	if hud.mobile_mode and hud.mobile_overlay != null:
		player.mobile_move_vec = hud.mobile_overlay.move_vector
		player.mobile_sprint = hud.mobile_overlay.is_sprinting()
		var look_d := hud.mobile_overlay.consume_look_delta()
		if look_d.length_squared() > 0.0:
			player.player_cam.apply_touch_look(look_d)
	else:
		player.mobile_move_vec = Vector2.ZERO
		player.mobile_sprint = false
		player.mobile_aim = false

	var snap := player.get_hud_snapshot()
	if hud.mobile_mode and hud.mobile_overlay != null:
		hud.mobile_overlay.sync_context(
			String(snap["stance"]), player.rifle_drawn, player.player_cam.is_aiming
		)
	var pos := camera.global_position if _free_cam_mode else player.global_position
	var chunk := world_builder.world_to_chunk(pos)
	var biome := world_builder.get_biome_name(pos.x, pos.z)
	motes.update_motes(delta, pos, atmosphere.current_night_factor, world_builder.get_sea_level())
	hud.update_state(
		String(snap["clip"]),
		String(snap["stance"]),
		String(snap["weapon"]),
		int(snap["ammo"]),
		int(snap["max_ammo"]),
		bool(snap["crosshair"]),
		float(snap["spread"]),
		_free_cam_mode,
		Engine.get_frames_per_second(),
		biome,
		chunk,
		atmosphere.get_time_label()
	)


func _set_camera_mode(use_free_cam: bool) -> void:
	_free_cam_mode = use_free_cam
	player.free_cam_active = use_free_cam
	player.player_cam.is_active = not use_free_cam
	player.player_cam.cam.current = not use_free_cam
	camera.current = use_free_cam
	camera.set_process(use_free_cam)
	camera.set_process_unhandled_input(use_free_cam)
	world_builder.set_focus_node(camera if use_free_cam else player)


func _wire_mobile_hud() -> void:
	if hud.mobile_overlay == null:
		return
	hud.mobile_overlay.action_triggered.connect(_on_mobile_action)
	hud.mobile_overlay.aim_toggled.connect(func(active: bool) -> void:
		player.mobile_aim = active
	)


func _on_mobile_action(action_name: String) -> void:
	if action_name == "time_cycle":
		atmosphere.cycle_preset()
	elif action_name == "camera_mode":
		_set_camera_mode(not _free_cam_mode)
	else:
		player.handle_mobile_action(action_name)
