class_name AmbientAtmosphereMotes
extends Node3D

## Single-draw-call ambient motes: sunlit pollen drifting by day, glowing golden fireflies at night.

const MOTE_COUNT := 44
const WRAP_RADIUS := 18.0

var _mmi: MultiMeshInstance3D
var _mm: MultiMesh
var _mat: StandardMaterial3D
var _offsets: Array[Vector3] = []
var _phases: PackedFloat32Array = PackedFloat32Array()
var _time: float = 0.0


func _ready() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(0.085, 0.085)

	_mat = StandardMaterial3D.new()
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_mat.albedo_texture = _make_radial_glow_tex()
	_mat.albedo_color = Color(1.0, 0.96, 0.78, 0.55)
	quad.material = _mat

	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.mesh = quad
	_mm.instance_count = MOTE_COUNT

	var rng := RandomNumberGenerator.new()
	rng.seed = 9091
	_phases.resize(MOTE_COUNT)
	for i in range(MOTE_COUNT):
		_offsets.append(Vector3(
			rng.randf_range(-WRAP_RADIUS, WRAP_RADIUS),
			rng.randf_range(0.5, 4.2),
			rng.randf_range(-WRAP_RADIUS, WRAP_RADIUS)
		))
		_phases[i] = rng.randf_range(0.0, TAU)

	_mmi = MultiMeshInstance3D.new()
	_mmi.name = "MotesMultiMesh"
	_mmi.multimesh = _mm
	_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mmi.extra_cull_margin = WRAP_RADIUS + 4.0
	add_child(_mmi)


func update_motes(
	delta: float, focus_pos: Vector3, night_factor: float, sea_level: float
) -> void:
	if _mm == null:
		return
	_time += delta
	global_position = Vector3(focus_pos.x, 0.0, focus_pos.z)

	# Day: soft sunlit pollen dust; Dusk/Night: glowing warm chartreuse-gold fireflies.
	var day_col := Color(1.0, 0.97, 0.84, 0.28)
	var firefly_col := Color(0.92, 1.0, 0.42, 0.88)
	_mat.albedo_color = day_col.lerp(firefly_col, smoothstep(0.15, 0.75, night_factor))

	var base_y := maxf(focus_pos.y, sea_level + 0.2)
	var scale_base := lerpf(0.75, 1.35, night_factor)
	for i in range(MOTE_COUNT):
		var ph := _phases[i]
		var off := _offsets[i]
		var dx := sin(_time * 0.42 + ph) * 1.15
		var dy := sin(_time * 0.95 + ph * 1.7) * 0.48
		var dz := cos(_time * 0.37 + ph * 1.3) * 1.15
		var pulse := 0.55 + 0.45 * sin(_time * (2.6 if night_factor > 0.3 else 1.1) + ph * 2.3)
		var sc := scale_base * pulse
		var pos := Vector3(off.x + dx, base_y + off.y + dy, off.z + dz)
		_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * sc), pos))


func _make_radial_glow_tex() -> ImageTexture:
	const S := 16
	var img := Image.create(S, S, false, Image.FORMAT_RGBA8)
	var half := float(S - 1) * 0.5
	for y in range(S):
		for x in range(S):
			var d := Vector2((float(x) - half) / half, (float(y) - half) / half).length()
			var a := clampf(1.0 - d, 0.0, 1.0)
			a = a * a
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return ImageTexture.create_from_image(img)
