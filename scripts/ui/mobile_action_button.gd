class_name MobileActionButton
extends Control

## Crisp vector-drawn circular or pill mobile touch button with multi-touch index isolation.

signal pressed_down
signal released_up

@export var icon_kind: String = "fire"
@export var label_text: String = ""
@export var is_primary: bool = false
@export var is_pill: bool = false
@export var toggled: bool = false

var _touch_id: int = -1
var _pressed: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP


func set_toggled(val: bool) -> void:
	if toggled != val:
		toggled = val
		queue_redraw()


func set_label(txt: String) -> void:
	if label_text != txt:
		label_text = txt
		queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed and _touch_id == -1:
			_touch_id = st.index
			_set_pressed(true)
			accept_event()
		elif not st.pressed and st.index == _touch_id:
			_touch_id = -1
			_set_pressed(false)
			accept_event()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_set_pressed(mb.pressed)
			accept_event()


func _set_pressed(down: bool) -> void:
	if _pressed == down:
		return
	_pressed = down
	queue_redraw()
	if down:
		pressed_down.emit()
	else:
		released_up.emit()


func _draw() -> void:
	var c := size * 0.5
	var r := minf(size.x, size.y) * 0.5 - 1.5
	var accent := Color(0.19, 0.65, 0.72, 0.96)
	var warm := Color(0.84, 0.38, 0.28, 0.95)
	var active := _pressed or toggled

	var bg := Color(0.09, 0.12, 0.15, 0.68)
	var ring := Color(0.86, 0.92, 0.92, 0.34)
	var fg := Color(0.94, 0.97, 0.96, 0.95)
	if is_primary:
		bg = warm if _pressed else Color(0.16, 0.22, 0.25, 0.78)
		ring = warm if active else Color(0.92, 0.62, 0.48, 0.75)
	elif active:
		bg = Color(0.14, 0.42, 0.48, 0.86)
		ring = accent

	if is_pill:
		var rect := Rect2(Vector2(1.0, 1.0), size - Vector2(2.0, 2.0))
		draw_rect(rect, bg, true)
		draw_rect(rect, ring, false, 1.5)
	else:
		draw_circle(c, r, bg)
		draw_arc(c, r, 0.0, TAU, 36, ring, 2.0 if is_primary else 1.5, true)
		if _pressed:
			draw_arc(c, r - 3.5, 0.0, TAU, 32, Color(1.0, 1.0, 1.0, 0.35), 1.5, true)

	_draw_vector_icon(c, r * 0.46, fg)
	if not label_text.is_empty():
		var font := ThemeDB.fallback_font
		var fsize := 10 if not is_pill else 11
		var tsize := font.get_string_size(label_text, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize)
		var ly := c.y + fsize * 0.36 if is_pill else size.y - 6.0
		draw_string(
			font, Vector2(c.x - tsize.x * 0.5, ly), label_text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.90, 0.95, 0.95, 0.90)
		)


func _draw_vector_icon(c: Vector2, s: float, col: Color) -> void:
	var ic := c - Vector2(0.0, 4.0) if (not is_pill and not label_text.is_empty()) else c
	match icon_kind:
		"fire":
			draw_arc(ic, s * 0.85, 0.0, TAU, 24, col, 2.0, true)
			draw_line(ic + Vector2(-s * 1.15, 0), ic + Vector2(-s * 0.45, 0), col, 2.0)
			draw_line(ic + Vector2(s * 0.45, 0), ic + Vector2(s * 1.15, 0), col, 2.0)
			draw_line(ic + Vector2(0, -s * 1.15), ic + Vector2(0, -s * 0.45), col, 2.0)
			draw_line(ic + Vector2(0, s * 0.45), ic + Vector2(0, s * 1.15), col, 2.0)
			draw_circle(ic, 2.4, Color(0.92, 0.44, 0.32, 1.0))
		"jump":
			draw_line(ic + Vector2(-s * 0.75, s * 0.25), ic + Vector2(0, -s * 0.65), col, 2.4)
			draw_line(ic + Vector2(0, -s * 0.65), ic + Vector2(s * 0.75, s * 0.25), col, 2.4)
			draw_line(ic + Vector2(-s * 0.45, s * 0.65), ic + Vector2(s * 0.45, s * 0.65), col, 1.8)
		"aim":
			draw_arc(ic, s * 0.75, 0.0, TAU, 24, col, 1.8, true)
			draw_circle(ic, 2.2, col)
		"crouch":
			draw_line(ic + Vector2(-s * 0.70, -s * 0.25), ic + Vector2(0, s * 0.55), col, 2.2)
			draw_line(ic + Vector2(0, s * 0.55), ic + Vector2(s * 0.70, -s * 0.25), col, 2.2)
		"dodge":
			draw_line(ic + Vector2(-s * 0.75, -s * 0.45), ic + Vector2(-s * 0.10, 0), col, 2.0)
			draw_line(ic + Vector2(-s * 0.10, 0), ic + Vector2(-s * 0.75, s * 0.45), col, 2.0)
			draw_line(ic + Vector2(-s * 0.05, -s * 0.45), ic + Vector2(s * 0.65, 0), col, 2.2)
			draw_line(ic + Vector2(s * 0.65, 0), ic + Vector2(-s * 0.05, s * 0.45), col, 2.2)
		"sprint":
			draw_line(ic + Vector2(-s * 0.65, s * 0.45), ic + Vector2(s * 0.10, -s * 0.55), col, 2.2)
			draw_line(ic + Vector2(s * 0.10, -s * 0.55), ic + Vector2(s * 0.65, -s * 0.55), col, 2.2)
			draw_line(ic + Vector2(-s * 0.30, s * 0.45), ic + Vector2(s * 0.45, 0.0), col, 2.0)
		"reload":
			draw_arc(ic, s * 0.72, 0.35, TAU - 0.55, 22, col, 2.0, true)
			var tip := ic + Vector2(cos(0.35), sin(0.35)) * (s * 0.72)
			draw_line(tip, tip + Vector2(-5.5, -2.5), col, 2.0)
			draw_line(tip, tip + Vector2(-1.5, 5.5), col, 2.0)
		"rifle":
			draw_line(ic + Vector2(-s * 0.95, s * 0.25), ic + Vector2(s * 0.95, -s * 0.28), col, 2.6)
			draw_line(ic + Vector2(-s * 0.20, s * 0.05), ic + Vector2(-s * 0.32, s * 0.52), col, 2.0)
			draw_line(ic + Vector2(s * 0.05, -s * 0.22), ic + Vector2(s * 0.40, -s * 0.32), col, 2.0)
		_:
			pass
