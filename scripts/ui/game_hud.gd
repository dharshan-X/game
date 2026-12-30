class_name GameHud
extends CanvasLayer

var _status_panel: PanelContainer
var _controls_panel: PanelContainer
var _status_label: Label
var _sub_label: Label
var _perf_label: Label
var _crosshair: Control
var _cross_gap: float = 8.0
var mobile_overlay: MobileHudOverlay
var mobile_mode: bool = false


func _ready() -> void:
	layer = 5
	_build_status_card()
	_build_perf_badge()
	_build_controls_hint()
	_build_crosshair()
	_build_mobile_overlay()
	set_mobile_mode(is_mobile_platform())


static func is_mobile_platform() -> bool:
	return (
		OS.has_feature("android")
		or OS.has_feature("ios")
		or OS.has_feature("mobile")
		or DisplayServer.is_touchscreen_available()
	)


func set_mobile_mode(enabled: bool) -> void:
	mobile_mode = enabled
	if mobile_overlay != null:
		mobile_overlay.visible = enabled
		if not enabled:
			mobile_overlay.reset_inputs()
	if _controls_panel != null:
		_controls_panel.visible = not enabled
	if _status_panel != null:
		# Dock compact status pill under top-left FPS badge on mobile so joystick stays unobstructed.
		if enabled:
			_status_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
			_status_panel.position = Vector2(20.0, 52.0)
		else:
			_status_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
			_status_panel.position = Vector2(20.0, -76.0)


func update_state(
	clip_name: String,
	stance: String,
	weapon_label: String,
	ammo: int,
	max_ammo: int,
	show_crosshair: bool,
	spread: float,
	free_cam: bool,
	fps: float = 60.0,
	biome: String = "Sunlit Meadow",
	chunk: Vector2i = Vector2i.ZERO,
	time_label: String = "09:30 Morning"
) -> void:
	_perf_label.text = (
		"%d FPS  ·  %s  ·  %s (%d, %d)"
		% [int(round(fps)), time_label, biome, chunk.x, chunk.y]
	)
	if free_cam:
		_status_label.text = "Free Camera  (V to return)"
		_sub_label.text = "1-3 Presets  ·  RMB Orbit  ·  WASD Fly"
		_crosshair.visible = false
		return
	_status_label.text = "%s  ·  %s" % [clip_name.replace("_", " "), stance]
	_sub_label.text = "%s   |   %d / %d" % [weapon_label, ammo, max_ammo]
	_crosshair.visible = show_crosshair
	_cross_gap = lerpf(_cross_gap, 6.0 + spread * 14.0, 0.25)
	_crosshair.queue_redraw()


func _build_status_card() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	panel.position = Vector2(20.0, -76.0)
	panel.add_theme_stylebox_override("panel", _panel_style(0.72, 0.24, 12, 8))
	add_child(panel)
	_status_panel = panel

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 2)
	panel.add_child(vbox)

	_status_label = Label.new()
	_status_label.add_theme_font_size_override("font_size", 13)
	_status_label.add_theme_color_override("font_color", Color(0.95, 0.96, 0.94))
	vbox.add_child(_status_label)

	_sub_label = Label.new()
	_sub_label.add_theme_font_size_override("font_size", 11)
	_sub_label.add_theme_color_override("font_color", Color(0.68, 0.82, 0.84))
	vbox.add_child(_sub_label)


func _build_perf_badge() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.position = Vector2(20.0, 16.0)
	panel.add_theme_stylebox_override("panel", _panel_style(0.64, 0.20, 10, 6))
	add_child(panel)

	_perf_label = Label.new()
	_perf_label.add_theme_font_size_override("font_size", 11)
	_perf_label.add_theme_color_override("font_color", Color(0.88, 0.94, 0.92))
	panel.add_child(_perf_label)


func _build_controls_hint() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.position = Vector2(-20.0, -64.0)
	panel.add_theme_stylebox_override("panel", _panel_style(0.62, 0.18, 10, 6))
	add_child(panel)
	_controls_panel = panel

	var lbl := Label.new()
	lbl.text = (
		"WASD Move/Swim/Climb · Shift Fast · C Crouch/Drop · Space Jump/Mantle · Alt Dodge\n"
		+ "RMB/Q Aim · LMB Fire · R Reload · E Draw · T Time · [ ] Sun · F3 Phys · M Mobile"
	)
	lbl.add_theme_font_size_override("font_size", 10)
	lbl.add_theme_color_override("font_color", Color(0.86, 0.90, 0.90, 0.88))
	panel.add_child(lbl)


func _panel_style(bg_a: float, border_a: float, pad_x: int, pad_y: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.11, 0.14, 0.16, bg_a)
	style.border_color = Color(0.82, 0.88, 0.88, border_a)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.content_margin_left = pad_x
	style.content_margin_right = pad_x
	style.content_margin_top = pad_y
	style.content_margin_bottom = pad_y
	return style


func _build_crosshair() -> void:
	_crosshair = Control.new()
	_crosshair.set_anchors_preset(Control.PRESET_CENTER)
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_crosshair.visible = false
	_crosshair.draw.connect(_draw_crosshair)
	add_child(_crosshair)


func _draw_crosshair() -> void:
	var col := Color(0.95, 0.98, 0.96, 0.90)
	var g := _cross_gap
	var ln := 6.0
	_crosshair.draw_line(Vector2(-g - ln, 0.0), Vector2(-g, 0.0), col, 1.5)
	_crosshair.draw_line(Vector2(g, 0.0), Vector2(g + ln, 0.0), col, 1.5)
	_crosshair.draw_line(Vector2(0.0, -g - ln), Vector2(0.0, -g), col, 1.5)
	_crosshair.draw_line(Vector2(0.0, g), Vector2(0.0, g + ln), col, 1.5)
	_crosshair.draw_circle(Vector2.ZERO, 1.5, Color(0.18, 0.65, 0.72, 0.95))


func _build_mobile_overlay() -> void:
	mobile_overlay = MobileHudOverlay.new()
	mobile_overlay.name = "MobileHudOverlay"
	add_child(mobile_overlay)
