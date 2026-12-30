class_name MiyuPhysicsDebugOverlay
extends Node3D

## Toggleable (F3) 3D wireframe overlay displaying Miyu's live character physics pointers:
## Hand L/R, Foot L/R, Chest, Head/Overhead, Ledge-Top, Water Buoyancy, and Collision Capsule.

var _mesh: ImmediateMesh
var _mi: MeshInstance3D


func _ready() -> void:
	top_level = true
	visible = false

	_mesh = ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.no_depth_test = true

	_mi = MeshInstance3D.new()
	_mi.name = "DebugPointersMesh"
	_mi.mesh = _mesh
	_mi.material_override = mat
	_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mi)


func update_overlay(
	player: CharacterBody3D,
	pointers: MiyuPhysicsPointers,
	capsule_radius: float,
	capsule_height: float
) -> void:
	if not visible or _mesh == null or pointers == null:
		return
	_mesh.clear_surfaces()
	_mesh.surface_begin(Mesh.PRIMITIVE_LINES)

	# 1. Player collision capsule wireframe (white/teal).
	_draw_capsule(player.global_position, capsule_radius, capsule_height, Color(0.80, 0.96, 1.0))

	# 2. Sensor rays & contact crosses color-coded by role.
	_draw_pointer(pointers.chest, Color(1.0, 0.68, 0.22), Color(0.55, 0.42, 0.24))
	_draw_pointer(pointers.head, Color(1.0, 0.36, 0.36), Color(0.55, 0.28, 0.28))
	_draw_pointer(pointers.ledge_top, Color(1.0, 0.92, 0.24), Color(0.50, 0.48, 0.24))
	_draw_pointer(pointers.hand_l, Color(0.18, 0.95, 1.0), Color(0.18, 0.45, 0.55))
	_draw_pointer(pointers.hand_r, Color(0.18, 0.95, 1.0), Color(0.18, 0.45, 0.55))
	_draw_pointer(pointers.foot_l, Color(0.32, 1.0, 0.42), Color(0.22, 0.48, 0.28))
	_draw_pointer(pointers.foot_r, Color(0.32, 1.0, 0.42), Color(0.22, 0.48, 0.28))
	if bool(pointers.water["active"]):
		var wp := pointers.water["pos"] as Vector3
		_draw_ring(wp, 0.42, Color(0.25, 0.78, 1.0))
		_draw_line(pointers.water["origin"] as Vector3, wp, Color(0.25, 0.78, 1.0))

	# 3. Live velocity vector arrow from pelvis.
	var vel := player.velocity
	if vel.length_squared() > 0.04:
		var p0 := player.global_position + Vector3(0.0, 0.85, 0.0)
		_draw_line(p0, p0 + vel * 0.22, Color(0.95, 0.45, 1.0))

	_mesh.surface_end()


func _draw_pointer(ptr: Dictionary, hit_col: Color, miss_col: Color) -> void:
	var orig := ptr["origin"] as Vector3
	var end_p := ptr["end"] as Vector3
	if orig == end_p:
		return
	var active := bool(ptr["active"])
	if active:
		var hit_p := ptr["pos"] as Vector3
		var nrm := ptr["normal"] as Vector3
		_draw_line(orig, hit_p, hit_col)
		_draw_cross(hit_p, 0.065, hit_col)
		_draw_line(hit_p, hit_p + nrm * 0.22, Color(1.0, 1.0, 1.0))
	else:
		_draw_line(orig, end_p, miss_col)


func _draw_capsule(base: Vector3, r: float, h: float, col: Color) -> void:
	var y_bot := base.y + r
	var y_top := base.y + maxf(r, h - r)
	_draw_ring(Vector3(base.x, y_bot, base.z), r, col)
	_draw_ring(Vector3(base.x, y_top, base.z), r, col)
	for k in range(4):
		var a := float(k) * (PI * 0.5)
		var off := Vector3(cos(a) * r, 0.0, sin(a) * r)
		_draw_line(Vector3(base.x, y_bot, base.z) + off, Vector3(base.x, y_top, base.z) + off, col)


func _draw_ring(center: Vector3, r: float, col: Color) -> void:
	const SEGS := 16
	for i in range(SEGS):
		var a0 := (float(i) / float(SEGS)) * TAU
		var a1 := (float(i + 1) / float(SEGS)) * TAU
		var p0 := center + Vector3(cos(a0) * r, 0.0, sin(a0) * r)
		var p1 := center + Vector3(cos(a1) * r, 0.0, sin(a1) * r)
		_draw_line(p0, p1, col)


func _draw_cross(center: Vector3, sz: float, col: Color) -> void:
	_draw_line(center - Vector3(sz, 0.0, 0.0), center + Vector3(sz, 0.0, 0.0), col)
	_draw_line(center - Vector3(0.0, sz, 0.0), center + Vector3(0.0, sz, 0.0), col)
	_draw_line(center - Vector3(0.0, 0.0, sz), center + Vector3(0.0, 0.0, sz), col)


func _draw_line(a: Vector3, b: Vector3, col: Color) -> void:
	_mesh.surface_set_color(col)
	_mesh.surface_add_vertex(a)
	_mesh.surface_set_color(col)
	_mesh.surface_add_vertex(b)
