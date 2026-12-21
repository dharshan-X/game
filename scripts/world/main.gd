extends Node3D

@onready var world_env: WorldEnvironment = $WorldEnvironment
@onready var sun_light: DirectionalLight3D = $SunLight
@onready var world_builder: OpenWorldBuilder = $OpenWorld
@onready var camera: FreeCamera = $Camera3D


func _ready() -> void:
	world_builder.build_world()
	_configure_atmosphere_and_lighting()
	camera.preset_cameras = world_builder.get_cameras()
	if not camera.preset_cameras.is_empty():
		camera.apply_preset(0)


func _configure_atmosphere_and_lighting() -> void:
	var sky := Sky.new()
	sky.sky_material = world_builder.materials.get_sky_material()
	sky.radiance_size = Sky.RADIANCE_SIZE_128

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.72
	env.ambient_light_color = Color(0.50, 0.68, 0.86)
	env.ambient_light_energy = 0.74

	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.05
	env.tonemap_white = 5.5

	# Painterly aerial-perspective horizon fog blending distant ridges into misty sky
	env.fog_enabled = true
	env.fog_light_color = Color(0.76, 0.87, 0.88)
	env.fog_light_energy = 0.90
	env.fog_sun_scatter = 0.22
	env.fog_density = 0.0016
	env.fog_sky_affect = 0.08

	env.glow_enabled = true
	env.glow_intensity = 0.28
	env.glow_bloom = 0.06
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	world_env.environment = env

	# Warm golden-hour sunlight casting crisp foliage & cliff shadows across the valley
	sun_light.light_color = Color(1.0, 0.94, 0.80)
	sun_light.light_energy = 1.42
	sun_light.shadow_enabled = true
	sun_light.shadow_blur = 1.25
	sun_light.directional_shadow_max_distance = 155.0
	sun_light.rotation_degrees = Vector3(-36.0, -42.0, 0.0)
