class_name PlayerCamera
extends Node3D

@export var normal_distance: float = 3.35
@export var aim_distance: float = 1.65
@export var normal_fov: float = 54.0
@export var aim_fov: float = 40.0
@export var mouse_sensitivity: float = 0.0024
@export var normal_height: float = 1.24
@export var crouch_height: float = 0.96

var yaw: float = 0.0
var pitch: float = -0.14
var is_aiming: bool = false
var is_crouching: bool = false
var is_active: bool = true

@onready var spring_arm: SpringArm3D = $SpringArm3D
@onready var cam: Camera3D = $SpringArm3D/Camera3D

var _target_dist: float = 3.35
var _recoil_pitch: float = 0.0
var _recoil_yaw: float = 0.0
var _land_dip: float = 0.0


func _ready() -> void:
	top_level = true
	spring_arm.spring_length = normal_distance
	spring_arm.collision_mask = 1 | 2 | 16
	spring_arm.margin = 0.22
	var shape := SphereShape3D.new()
	shape.radius = 0.18
	spring_arm.shape = shape
	_target_dist = normal_distance
	cam.fov = normal_fov


func _unhandled_input(event: InputEvent) -> void:
	if not is_active:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		yaw -= mm.relative.x * mouse_sensitivity
		pitch = clampf(pitch - mm.relative.y * mouse_sensitivity, -1.05, 0.85)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_target_dist = clampf(_target_dist - 0.35, 1.8, 6.0)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_target_dist = clampf(_target_dist + 0.35, 1.8, 6.0)


func add_recoil(pitch_kick: float = 0.025, yaw_kick: float = 0.008) -> void:
	_recoil_pitch += pitch_kick
	_recoil_yaw += randf_range(-yaw_kick, yaw_kick)


func apply_touch_look(rel: Vector2) -> void:
	if not is_active:
		return
	yaw -= rel.x * 0.0052
	pitch = clampf(pitch - rel.y * 0.0046, -1.05, 0.85)


func add_landing_dip(strength: float) -> void:
	_land_dip = clampf(_land_dip + strength, 0.0, 0.22)


func update_follow(target_pos: Vector3, delta: float) -> void:
	if not is_active:
		return
	_recoil_pitch = lerpf(_recoil_pitch, 0.0, 1.0 - exp(-12.0 * delta))
	_recoil_yaw = lerpf(_recoil_yaw, 0.0, 1.0 - exp(-12.0 * delta))
	_land_dip = lerpf(_land_dip, 0.0, 1.0 - exp(-10.0 * delta))

	var aim_side := 0.48 if is_aiming else 0.0
	var pivot_h := crouch_height if is_crouching else normal_height
	var right_vec := Vector3(cos(yaw), 0.0, -sin(yaw))
	var desired := target_pos + Vector3(0.0, pivot_h - _land_dip, 0.0) + right_vec * aim_side

	var smooth := 1.0 - exp(-16.0 * delta)
	global_position = global_position.lerp(desired, smooth)
	rotation = Vector3(pitch + _recoil_pitch, yaw + _recoil_yaw, 0.0)

	var desired_len := aim_distance if is_aiming else _target_dist
	spring_arm.spring_length = lerpf(spring_arm.spring_length, desired_len, 1.0 - exp(-11.0 * delta))
	var desired_fov := aim_fov if is_aiming else normal_fov
	cam.fov = lerpf(cam.fov, desired_fov, 1.0 - exp(-10.0 * delta))


func snap_to_target(target_pos: Vector3) -> void:
	var pivot_h := crouch_height if is_crouching else normal_height
	global_position = target_pos + Vector3(0.0, pivot_h, 0.0)
	rotation = Vector3(pitch, yaw, 0.0)
	spring_arm.spring_length = aim_distance if is_aiming else _target_dist
	cam.fov = aim_fov if is_aiming else normal_fov


func get_forward_xz() -> Vector3:
	return Vector3(-sin(yaw), 0.0, -cos(yaw)).normalized()


func get_right_xz() -> Vector3:
	return Vector3(cos(yaw), 0.0, -sin(yaw)).normalized()
