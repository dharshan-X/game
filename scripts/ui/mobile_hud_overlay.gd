class_name MobileHudOverlay
extends Control

## Production touchscreen HUD overlay for Android/mobile TPS play:
## left floating virtual joystick with auto-sprint lock, right-half drag camera look,
## ergonomic right-thumb radial action arc, and compact top-right world utility pills.

signal action_triggered(action_name: String)
signal sprint_toggled(active: bool)
signal aim_toggled(active: bool)

const JOY_OUTER_R := 66.0
const JOY_KNOB_R := 26.0
const JOY_DEADZONE := 0.14
const SPRINT_LOCK_Y := 0.84

var move_vector: Vector2 = Vector2.ZERO
var look_delta: Vector2 = Vector2.ZERO
var auto_sprint: bool = false
var sprint_toggle: bool = false
var aim_toggle: bool = false

var _joy_touch_id: int = -1
var _look_touch_id: int = -1
var _joy_rest_center: Vector2 = Vector2(132.0, 560.0)
var _joy_center: Vector2 = Vector2(132.0, 560.0)
var _joy_knob: Vector2 = Vector2(132.0, 560.0)

var _btn_fire: MobileActionButton
var _btn_jump: MobileActionButton
var _btn_aim: MobileActionButton
var _btn_crouch: MobileActionButton
var _btn_dodge: MobileActionButton
var _btn_sprint: MobileActionButton
var _btn_reload: MobileActionButton
var _btn_draw: MobileActionButton
var _top_bar: HBoxContainer
var _right_anchor: Control
var _laying_out: bool = false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_PASS
	_build_right_cluster()
	_build_top_quick_bar()
	resized.connect(_layout_controls)
	if get_viewport() != null:
		get_viewport().size_changed.connect(_layout_controls)
	call_deferred("_layout_controls")


func consume_look_delta() -> Vector2:
	var out := look_delta
	look_delta = Vector2.ZERO
	return out


func is_sprinting() -> bool:
	return auto_sprint or sprint_toggle


func sync_context(stance: String, weapon_drawn: bool, aiming: bool) -> void:
	aim_toggle = aiming
	if _btn_aim != null:
		_btn_aim.set_toggled(aiming)
	if _btn_draw != null:
		_btn_draw.set_toggled(weapon_drawn)
	if _btn_sprint != null:
		_btn_sprint.set_toggled(is_sprinting())
	if _btn_jump != null:
		if stance == "Climb":
			_btn_jump.set_label("LEAP")
		elif stance == "Swim":
			_btn_jump.set_label("HOP")
		else:
			_btn_jump.set_label("JUMP")
	if _btn_crouch != null:
		_btn_crouch.set_label("DROP" if stance == "Climb" else "CROUCH")


func reset_inputs() -> void:
	_joy_touch_id = -1
	_look_touch_id = -1
	move_vector = Vector2.ZERO
	look_delta = Vector2.ZERO
	auto_sprint = false
	_joy_center = _joy_rest_center
	_joy_knob = _joy_rest_center
	queue_redraw()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		var p := st.position
		if st.pressed:
			if _is_point_on_button(p):
				return
			if p.x < size.x * 0.42 and p.y > size.y * 0.24 and _joy_touch_id == -1:
				_joy_touch_id = st.index
				_joy_center = Vector2(
					clampf(p.x, JOY_OUTER_R + 22.0, size.x * 0.36),
					clampf(p.y, size.y * 0.46, size.y - JOY_OUTER_R - 22.0)
				)
				_update_joystick(p)
			elif p.x >= size.x * 0.42 and _look_touch_id == -1:
				_look_touch_id = st.index
		else:
			if st.index == _joy_touch_id:
				_joy_touch_id = -1
				move_vector = Vector2.ZERO
				auto_sprint = false
				_joy_center = _joy_rest_center
				_joy_knob = _joy_rest_center
				queue_redraw()
			elif st.index == _look_touch_id:
				_look_touch_id = -1
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if sd.index == _joy_touch_id:
			_update_joystick(sd.position)
		elif sd.index == _look_touch_id:
			look_delta += sd.relative


func _update_joystick(touch_pos: Vector2) -> void:
	var delta := touch_pos - _joy_center
	var dist := delta.length()
	var clamped := delta.limit_length(JOY_OUTER_R)
	_joy_knob = _joy_center + clamped
	var norm := clamped / JOY_OUTER_R
	if norm.length() < JOY_DEADZONE:
		move_vector = Vector2.ZERO
		auto_sprint = false
	else:
		move_vector = norm
		auto_sprint = norm.y <= -SPRINT_LOCK_Y and dist >= JOY_OUTER_R * 0.92
	queue_redraw()


func _draw() -> void:
	var active := _joy_touch_id != -1
	var base_col := Color(0.09, 0.12, 0.15, 0.50 if not active else 0.64)
	var ring_col := Color(0.86, 0.93, 0.93, 0.30 if not active else 0.58)
	var accent := Color(0.20, 0.70, 0.78, 0.92)

	draw_circle(_joy_center, JOY_OUTER_R, base_col)
	draw_arc(_joy_center, JOY_OUTER_R, 0.0, TAU, 48, ring_col, 1.8, true)

	# Cardinal guide ticks + top auto-sprint lock arc.
	for k in range(4):
		var a := float(k) * (PI * 0.5)
		var p0 := _joy_center + Vector2(cos(a), sin(a)) * (JOY_OUTER_R - 7.0)
		var p1 := _joy_center + Vector2(cos(a), sin(a)) * (JOY_OUTER_R - 2.0)
		draw_line(p0, p1, Color(0.90, 0.95, 0.95, 0.40), 1.5)
	var sprint_arc_col := accent if auto_sprint else Color(0.85, 0.92, 0.92, 0.28)
	draw_arc(_joy_center, JOY_OUTER_R + 5.0, -PI * 0.68, -PI * 0.32, 16, sprint_arc_col, 2.2, true)

	var knob_col := accent if active else Color(0.86, 0.92, 0.92, 0.66)
	draw_circle(_joy_knob, JOY_KNOB_R, Color(0.14, 0.19, 0.22, 0.85))
	draw_arc(_joy_knob, JOY_KNOB_R, 0.0, TAU, 32, knob_col, 2.2, true)


func _build_right_cluster() -> void:
	_right_anchor = Control.new()
	_right_anchor.name = "RightCluster"
	_right_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_right_anchor)

	_btn_fire = _add_circle("fire", "FIRE", Vector2(76, 76), true, func() -> void:
		action_triggered.emit("fire")
	)
	_btn_jump = _add_circle("jump", "JUMP", Vector2(60, 60), false, func() -> void:
		action_triggered.emit("jump")
	)
	_btn_aim = _add_circle("aim", "AIM", Vector2(56, 56), false, func() -> void:
		aim_toggle = not aim_toggle
		_btn_aim.set_toggled(aim_toggle)
		aim_toggled.emit(aim_toggle)
	)
	_btn_dodge = _add_circle("dodge", "DASH", Vector2(52, 52), false, func() -> void:
		action_triggered.emit("dodge")
	)
	_btn_crouch = _add_circle("crouch", "CROUCH", Vector2(52, 52), false, func() -> void:
		action_triggered.emit("crouch")
	)
	_btn_sprint = _add_circle("sprint", "FAST", Vector2(48, 48), false, func() -> void:
		sprint_toggle = not sprint_toggle
		_btn_sprint.set_toggled(sprint_toggle)
		sprint_toggled.emit(sprint_toggle)
	)
	_btn_draw = _add_circle("rifle", "GUN", Vector2(48, 48), false, func() -> void:
		action_triggered.emit("equip_toggle")
	)
	_btn_reload = _add_circle("reload", "RLD", Vector2(46, 46), false, func() -> void:
		action_triggered.emit("reload")
	)


func _build_top_quick_bar() -> void:
	_top_bar = HBoxContainer.new()
	_top_bar.name = "TopQuickBar"
	_top_bar.add_theme_constant_override("separation", 6)
	add_child(_top_bar)

	for spec in [
		["TIME", "time_cycle"],
		["INK", "outline_toggle"],
		["PHYS", "physics_debug"],
		["CAM", "camera_mode"],
	]:
		var btn := MobileActionButton.new()
		btn.is_pill = true
		btn.icon_kind = ""
		btn.label_text = String(spec[0])
		btn.custom_minimum_size = Vector2(52, 30)
		var act := String(spec[1])
		btn.pressed_down.connect(func() -> void: action_triggered.emit(act))
		_top_bar.add_child(btn)


func _add_circle(
	icon: String, lbl: String, sz: Vector2, primary: bool, cb: Callable
) -> MobileActionButton:
	var btn := MobileActionButton.new()
	btn.icon_kind = icon
	btn.label_text = lbl
	btn.is_primary = primary
	btn.size = sz
	btn.custom_minimum_size = sz
	btn.pressed_down.connect(cb)
	_right_anchor.add_child(btn)
	return btn


func _layout_controls() -> void:
	if _laying_out or not is_inside_tree():
		return
	_laying_out = true
	var vp_sz := get_viewport_rect().size
	var w := vp_sz.x if vp_sz.x > 100.0 else 1280.0
	var h := vp_sz.y if vp_sz.y > 100.0 else 720.0
	var target_sz := Vector2(w, h)
	if not size.is_equal_approx(target_sz):
		size = target_sz
	if _right_anchor != null:
		_right_anchor.size = target_sz

	_joy_rest_center = Vector2(124.0, h - 122.0)
	if _joy_touch_id == -1:
		_joy_center = _joy_rest_center
		_joy_knob = _joy_rest_center

	# Ergonomic radial arc around bottom-right thumb anchor (generous touch spacing).
	var anchor := Vector2(w - 110.0, h - 112.0)
	_place(_btn_fire, anchor)
	_place(_btn_jump, anchor + Vector2(22.0, -104.0))
	_place(_btn_aim, anchor + Vector2(-58.0, -86.0))
	_place(_btn_dodge, anchor + Vector2(-104.0, -16.0))
	_place(_btn_crouch, anchor + Vector2(-88.0, 56.0))
	_place(_btn_sprint, anchor + Vector2(-158.0, 42.0))
	_place(_btn_draw, anchor + Vector2(-128.0, -96.0))
	_place(_btn_reload, anchor + Vector2(-180.0, -48.0))

	if _top_bar != null:
		_top_bar.position = Vector2(w - 246.0, 16.0)
	_laying_out = false
	queue_redraw()


func _place(btn: Control, center: Vector2) -> void:
	if btn != null:
		btn.position = center - btn.size * 0.5


func _is_point_on_button(p: Vector2) -> bool:
	for parent in [_right_anchor, _top_bar]:
		if parent == null:
			continue
		for child in parent.get_children():
			var c := child as Control
			if c != null and c.visible and c.get_global_rect().has_point(p):
				return true
	return false
