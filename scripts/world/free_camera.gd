class_name FreeCamera
extends Camera3D

@export var move_speed: float = 14.0
@export var sprint_multiplier: float = 2.6
@export var mouse_sensitivity: float = 0.0026

var preset_cameras: Array = []

var _yaw: float = 0.0
var _pitch: float = 0.0
var _capturing_mouse: bool = false


func _ready() -> void:
	var euler := global_transform.basis.get_euler()
	_pitch = euler.x
	_yaw = euler.y


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_capturing_mouse = mb.pressed
			Input.mouse_mode = (
				Input.MOUSE_MODE_CAPTURED if _capturing_mouse else Input.MOUSE_MODE_VISIBLE
			)
	elif event is InputEventMouseMotion and _capturing_mouse:
		var mm := event as InputEventMouseMotion
		_yaw -= mm.relative.x * mouse_sensitivity
		_pitch = clampf(_pitch - mm.relative.y * mouse_sensitivity, -1.45, 1.45)
		rotation = Vector3(_pitch, _yaw, 0.0)
	elif event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo:
			var idx := int(ke.keycode) - int(KEY_1)
			if idx >= 0 and idx < preset_cameras.size():
				apply_preset(idx)


func _process(delta: float) -> void:
	var dir := Vector3.ZERO
	if Input.is_physical_key_pressed(KEY_W):
		dir -= global_transform.basis.z
	if Input.is_physical_key_pressed(KEY_S):
		dir += global_transform.basis.z
	if Input.is_physical_key_pressed(KEY_A):
		dir -= global_transform.basis.x
	if Input.is_physical_key_pressed(KEY_D):
		dir += global_transform.basis.x
	if Input.is_physical_key_pressed(KEY_E):
		dir += Vector3.UP
	if Input.is_physical_key_pressed(KEY_Q):
		dir -= Vector3.UP

	if dir.length_squared() > 1e-5:
		var spd := move_speed
		if Input.is_physical_key_pressed(KEY_SHIFT):
			spd *= sprint_multiplier
		global_position += dir.normalized() * spd * delta


func apply_preset(index: int) -> void:
	if index < 0 or index >= preset_cameras.size():
		return
	var entry: Dictionary = preset_cameras[index]
	var p: Array = entry.get("pos", [0.0, 10.0, 20.0])
	var t: Array = entry.get("target", [0.0, 5.0, 0.0])
	fov = float(entry.get("fov", 54.0))
	var pos := Vector3(float(p[0]), float(p[1]), float(p[2]))
	var tgt := Vector3(float(t[0]), float(t[1]), float(t[2]))
	look_at_from_position(pos, tgt, Vector3.UP)
	var euler := global_transform.basis.get_euler()
	_pitch = euler.x
	_yaw = euler.y
