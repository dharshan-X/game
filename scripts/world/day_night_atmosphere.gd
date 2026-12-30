class_name DayNightAtmosphere
extends Node

## Drives dynamic sun/moon shadow orbits, time-of-day sky/fog/ambient palettes, and water sync.

const PRESET_HOURS: Array[float] = [9.5, 13.0, 17.4, 18.7, 22.5]
const PRESET_NAMES: Array[String] = ["Morning", "Noon", "Golden Hour", "Sunset", "Moonlit Night"]

# Keyframes ordered across 24h (0..24); interpolated smoothly with wrap-around.
const KEYFRAMES: Array[Dictionary] = [
	{
		"h": 0.0,
		"zenith": Color(0.03, 0.06, 0.15), "mid": Color(0.06, 0.11, 0.24),
		"horizon": Color(0.11, 0.18, 0.31), "fog": Color(0.10, 0.16, 0.26),
		"amb": Color(0.24, 0.35, 0.56), "amb_e": 0.42,
		"sun_c": Color(0.68, 0.80, 1.0), "sun_e": 0.44,
		"cloud_lit": Color(0.28, 0.36, 0.52), "cloud_shd": Color(0.10, 0.15, 0.26),
		"exposure": 0.96, "stars": 1.0,
	},
	{
		"h": 5.5,
		"zenith": Color(0.12, 0.20, 0.42), "mid": Color(0.42, 0.38, 0.56),
		"horizon": Color(0.95, 0.62, 0.48), "fog": Color(0.84, 0.62, 0.56),
		"amb": Color(0.58, 0.48, 0.62), "amb_e": 0.52,
		"sun_c": Color(1.0, 0.72, 0.48), "sun_e": 0.78,
		"cloud_lit": Color(1.0, 0.78, 0.62), "cloud_shd": Color(0.44, 0.38, 0.54),
		"exposure": 0.94, "stars": 0.35,
	},
	{
		"h": 9.5,
		"zenith": Color(0.15, 0.43, 0.78), "mid": Color(0.37, 0.69, 0.90),
		"horizon": Color(0.83, 0.91, 0.84), "fog": Color(0.75, 0.87, 0.89),
		"amb": Color(0.50, 0.68, 0.86), "amb_e": 0.62,
		"sun_c": Color(1.0, 0.94, 0.82), "sun_e": 1.16,
		"cloud_lit": Color(1.0, 0.98, 0.92), "cloud_shd": Color(0.58, 0.71, 0.85),
		"exposure": 0.94, "stars": 0.0,
	},
	{
		"h": 13.0,
		"zenith": Color(0.12, 0.42, 0.82), "mid": Color(0.36, 0.71, 0.94),
		"horizon": Color(0.84, 0.93, 0.92), "fog": Color(0.76, 0.89, 0.93),
		"amb": Color(0.54, 0.72, 0.90), "amb_e": 0.66,
		"sun_c": Color(1.0, 0.97, 0.89), "sun_e": 1.24,
		"cloud_lit": Color(1.0, 1.0, 0.97), "cloud_shd": Color(0.60, 0.74, 0.88),
		"exposure": 0.92, "stars": 0.0,
	},
	{
		"h": 17.4,
		"zenith": Color(0.18, 0.34, 0.64), "mid": Color(0.58, 0.56, 0.70),
		"horizon": Color(0.98, 0.71, 0.46), "fog": Color(0.90, 0.70, 0.54),
		"amb": Color(0.72, 0.58, 0.52), "amb_e": 0.56,
		"sun_c": Color(1.0, 0.76, 0.44), "sun_e": 1.12,
		"cloud_lit": Color(1.0, 0.82, 0.54), "cloud_shd": Color(0.50, 0.44, 0.56),
		"exposure": 0.95, "stars": 0.08,
	},
	{
		"h": 18.8,
		"zenith": Color(0.09, 0.14, 0.34), "mid": Color(0.38, 0.25, 0.44),
		"horizon": Color(0.92, 0.46, 0.38), "fog": Color(0.62, 0.40, 0.46),
		"amb": Color(0.46, 0.38, 0.56), "amb_e": 0.48,
		"sun_c": Color(1.0, 0.54, 0.36), "sun_e": 0.62,
		"cloud_lit": Color(0.98, 0.56, 0.44), "cloud_shd": Color(0.28, 0.24, 0.40),
		"exposure": 0.96, "stars": 0.55,
	},
	{
		"h": 20.5,
		"zenith": Color(0.03, 0.06, 0.16), "mid": Color(0.07, 0.12, 0.26),
		"horizon": Color(0.12, 0.19, 0.33), "fog": Color(0.11, 0.17, 0.28),
		"amb": Color(0.24, 0.36, 0.58), "amb_e": 0.42,
		"sun_c": Color(0.68, 0.80, 1.0), "sun_e": 0.44,
		"cloud_lit": Color(0.28, 0.36, 0.52), "cloud_shd": Color(0.10, 0.15, 0.26),
		"exposure": 0.96, "stars": 1.0,
	},
]

@export var time_hours: float = 9.5
@export var cycle_hours_per_sec: float = 0.035
@export var paused: bool = false

var is_night: bool = false
var sun_direction: Vector3 = Vector3(0.55, 0.58, -0.60)
var active_light_dir: Vector3 = Vector3(0.55, 0.58, -0.60)
var current_horizon_color: Color = Color(0.83, 0.91, 0.84)
var current_zenith_color: Color = Color(0.15, 0.43, 0.78)
var current_sun_color: Color = Color(1.0, 0.94, 0.82)
var current_night_factor: float = 0.0

var _sun_light: DirectionalLight3D
var _env: Environment
var _sky_mat: ShaderMaterial
var _water_mat: ShaderMaterial
var _preset_idx: int = 0
var _last_sky_hours: float = -999.0


func setup(
	sun_light: DirectionalLight3D,
	world_env: WorldEnvironment,
	materials: HandpaintedMaterials
) -> void:
	_sun_light = sun_light
	_sky_mat = materials.get_sky_material()
	_water_mat = materials.get_water_material()

	var sky := Sky.new()
	sky.sky_material = _sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL

	_env = Environment.new()
	_env.background_mode = Environment.BG_SKY
	_env.sky = sky
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.ambient_light_sky_contribution = 0.62
	_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	_env.tonemap_white = 5.5
	_env.fog_enabled = true
	_env.fog_mode = Environment.FOG_MODE_DEPTH
	_env.fog_depth_begin = 54.0
	_env.fog_depth_end = 116.0
	_env.fog_sky_affect = 0.08
	_env.glow_enabled = false
	world_env.environment = _env

	# Full-res 1024px single-pass orthogonal shadow map gives crisp dynamic sun/moon shadows at 60 FPS.
	_sun_light.shadow_enabled = true
	_sun_light.shadow_bias = 0.04
	_sun_light.shadow_normal_bias = 1.05
	_sun_light.shadow_blur = 0.85
	_sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	_sun_light.directional_shadow_fade_start = 0.82
	_sun_light.directional_shadow_max_distance = 36.0

	_last_sky_hours = -999.0
	apply_time(time_hours, true)


func _process(delta: float) -> void:
	if _sun_light == null or _env == null:
		return
	if paused or cycle_hours_per_sec <= 0.0:
		return
	time_hours = fposmod(time_hours + delta * cycle_hours_per_sec, 24.0)
	apply_time(time_hours, false)


func set_time_hours(hours: float) -> void:
	time_hours = fposmod(hours, 24.0)
	apply_time(time_hours, true)


func scrub_hours(delta_hours: float) -> void:
	set_time_hours(time_hours + delta_hours)


func cycle_preset() -> void:
	_preset_idx = (_preset_idx + 1) % PRESET_HOURS.size()
	set_time_hours(PRESET_HOURS[_preset_idx])


func get_time_label() -> String:
	var h := int(floor(time_hours)) % 24
	var m := int(floor((time_hours - floor(time_hours)) * 60.0))
	var phase := "Night"
	if time_hours >= 5.2 and time_hours < 7.5:
		phase = "Dawn"
	elif time_hours >= 7.5 and time_hours < 11.5:
		phase = "Morning"
	elif time_hours >= 11.5 and time_hours < 16.0:
		phase = "Noon"
	elif time_hours >= 16.0 and time_hours < 18.2:
		phase = "Golden"
	elif time_hours >= 18.2 and time_hours < 20.0:
		phase = "Sunset"
	return "%02d:%02d %s" % [h, m, phase]


func apply_time(hours: float, force_sky_update: bool = true) -> void:
	var h := fposmod(hours, 24.0)
	var kf := _sample_keyframes(h)

	# Compute celestial arc: 06:00 rises east, 12:00 high south-west, 18:00 sets west.
	var sun_phase := ((h - 6.0) / 24.0) * TAU
	var elev := sin(sun_phase)
	var azim := cos(sun_phase)
	sun_direction = Vector3(azim * 0.84, elev, -0.44 - absf(elev) * 0.16).normalized()
	var moon_dir := (-sun_direction + Vector3(0.18, 0.08, 0.10)).normalized()

	# Smoothly hand off shadow caster between sun (day) and moon (night) with zero pop.
	var day_blend := clampf((elev + 0.04) / 0.12, 0.0, 1.0)
	is_night = day_blend < 0.5
	var shadow_dir := sun_direction if not is_night else moon_dir
	# Clamp shadow elevation above 13 deg so long dusk/moon shadows stay clean without stretching.
	shadow_dir.y = maxf(shadow_dir.y, 0.225)
	shadow_dir = shadow_dir.normalized()
	active_light_dir = shadow_dir

	var horizon_fade := 1.0 - smoothstep(0.0, 0.14, absf(elev + 0.02)) * 0.0
	var trans_fade := clampf(absf(elev - (-0.02)) / 0.06, 0.22, 1.0)
	_sun_light.look_at_from_position(shadow_dir * 40.0, Vector3.ZERO, Vector3.UP)
	_sun_light.light_color = kf["sun_c"] as Color
	_sun_light.light_energy = float(kf["sun_e"]) * trans_fade * horizon_fade

	current_zenith_color = kf["zenith"] as Color
	current_horizon_color = kf["horizon"] as Color
	current_sun_color = kf["sun_c"] as Color
	current_night_factor = float(kf["stars"])

	_env.ambient_light_color = kf["amb"] as Color
	_env.ambient_light_energy = float(kf["amb_e"])
	_env.tonemap_exposure = float(kf["exposure"])
	_env.fog_light_color = kf["fog"] as Color
	_env.fog_light_energy = lerpf(0.90, 0.55, current_night_factor)
	_env.fog_sun_scatter = lerpf(0.22, 0.05, current_night_factor)

	# Throttle sky uniform writes during slow orbit so Godot doesn't re-bake sky radiance every frame.
	var sky_delta := absf(h - _last_sky_hours)
	if sky_delta > 12.0:
		sky_delta = 24.0 - sky_delta
	if _sky_mat != null and (force_sky_update or sky_delta >= 0.025):
		_last_sky_hours = h
		_sky_mat.set_shader_parameter("sky_zenith_color", current_zenith_color)
		_sky_mat.set_shader_parameter("sky_mid_color", kf["mid"] as Color)
		_sky_mat.set_shader_parameter("sky_horizon_color", current_horizon_color)
		_sky_mat.set_shader_parameter("sun_tint", current_sun_color)
		_sky_mat.set_shader_parameter("sun_dir", sun_direction)
		_sky_mat.set_shader_parameter("sun_strength", clampf((elev + 0.12) / 0.22, 0.0, 1.0))
		_sky_mat.set_shader_parameter("moon_dir", moon_dir)
		_sky_mat.set_shader_parameter("star_intensity", current_night_factor)
		_sky_mat.set_shader_parameter("cloud_lit_color", kf["cloud_lit"] as Color)
		_sky_mat.set_shader_parameter("cloud_shadow_color", kf["cloud_shd"] as Color)

	if _water_mat != null:
		_water_mat.set_shader_parameter("sun_dir", shadow_dir)
		_water_mat.set_shader_parameter("sun_color", current_sun_color)
		_water_mat.set_shader_parameter("sun_energy", _sun_light.light_energy)
		_water_mat.set_shader_parameter("sky_horizon_color", current_horizon_color)
		_water_mat.set_shader_parameter("sky_zenith_color", current_zenith_color)
		_water_mat.set_shader_parameter("night_factor", current_night_factor)


func _sample_keyframes(h: float) -> Dictionary:
	var n := KEYFRAMES.size()
	var a_idx := n - 1
	var b_idx := 0
	for i in range(n - 1):
		if h >= float(KEYFRAMES[i]["h"]) and h < float(KEYFRAMES[i + 1]["h"]):
			a_idx = i
			b_idx = i + 1
			break
	var ka := KEYFRAMES[a_idx]
	var kb := KEYFRAMES[b_idx]
	var ha := float(ka["h"])
	var hb := float(kb["h"])
	var span := (hb - ha) if hb > ha else (24.0 - ha + hb)
	var dist := (h - ha) if h >= ha else (24.0 - ha + h)
	var t := smoothstep(0.0, 1.0, clampf(dist / maxf(span, 0.01), 0.0, 1.0))

	return {
		"zenith": (ka["zenith"] as Color).lerp(kb["zenith"] as Color, t),
		"mid": (ka["mid"] as Color).lerp(kb["mid"] as Color, t),
		"horizon": (ka["horizon"] as Color).lerp(kb["horizon"] as Color, t),
		"fog": (ka["fog"] as Color).lerp(kb["fog"] as Color, t),
		"amb": (ka["amb"] as Color).lerp(kb["amb"] as Color, t),
		"amb_e": lerpf(float(ka["amb_e"]), float(kb["amb_e"]), t),
		"sun_c": (ka["sun_c"] as Color).lerp(kb["sun_c"] as Color, t),
		"sun_e": lerpf(float(ka["sun_e"]), float(kb["sun_e"]), t),
		"cloud_lit": (ka["cloud_lit"] as Color).lerp(kb["cloud_lit"] as Color, t),
		"cloud_shd": (ka["cloud_shd"] as Color).lerp(kb["cloud_shd"] as Color, t),
		"exposure": lerpf(float(ka["exposure"]), float(kb["exposure"]), t),
		"stars": lerpf(float(ka["stars"]), float(kb["stars"]), t),
	}
