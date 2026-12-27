class_name RouteReelView
extends Panel

# ============================================================================
# RouteReelView — 路线横向单带转轮展示控件（480×270 逻辑坐标）
# 5 格可见窗口（前 2 + 中央落线格 + 后 2），格尺寸 78×84，pitch 84：
#   窗口宽 = 5*78 + 4*6 = 414，居中于面板宽 440（中央格中心 = 220）。
# 只展示 cell.art_path（缩略立绘）与 cell.title（名称）；不读战斗 grid/RNG。
# 模型推进复用 RouteReel.advance(dt)：旋转与吸附在 _process 中推进，停轮锁定在 node_reel_stop。
# ============================================================================

const PANEL_W := 440
const PANEL_H := 168
const CELL_W := 78
const CELL_H := 84
const PITCH := 84
const WINDOW_W := 414
const WINDOW_H := 86
const WIN_X := 13
const WIN_Y := 26
const CENTER_X := 220
const POOL_SLOTS := 9
const SFX_SPIN = preload("res://assets/audio/reel/spin_start.ogg")
const SFX_TICK = preload("res://assets/audio/reel/tick_metal.ogg")
const SFX_LAND = preload("res://assets/audio/reel/reel_land.ogg")

var reel = null
var controller = null
var title_lbl: Label = null
var hint_lbl: Label = null
var window_ctrl: Control = null
var spin_btn: Button = null
var stop_btn: Button = null
var _slots: Array = []
var _tex_cache: Dictionary = {}
var _settled_sent: bool = false
var center_hit_btn: Button = null
var _sfx_spin: AudioStreamPlayer = null
var _sfx_land: AudioStreamPlayer = null
var _tick_players: Array[AudioStreamPlayer] = []
var _tick_idx: int = 0
var _last_tick_center: int = -999
var _prev_state: String = "idle"


func _init() -> void:
	name = "RouteReelView"
	custom_minimum_size = Vector2(PANEL_W, PANEL_H)
	size = Vector2(PANEL_W, PANEL_H)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#1d1219")
	sb.border_color = Color("#a99d89")
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(2)
	add_theme_stylebox_override("panel", sb)
	_build_children()


func _make_label(txt: String, fsize: int) -> Label:
	var l := Label.new()
	l.text = txt
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", fsize)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _build_children() -> void:
	title_lbl = _make_label("路线转轮", TypeScale.TITLE)
	title_lbl.position = Vector2(0, 3)
	title_lbl.size = Vector2(PANEL_W, 16)
	title_lbl.add_theme_color_override("font_color", Color("#e2d7bd"))
	add_child(title_lbl)

	window_ctrl = Control.new()
	window_ctrl.name = "StripWindow"
	window_ctrl.position = Vector2(WIN_X, WIN_Y)
	window_ctrl.size = Vector2(WINDOW_W, WINDOW_H)
	window_ctrl.clip_contents = true
	window_ctrl.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(window_ctrl)
	window_ctrl.gui_input.connect(_on_window_gui_input)

	for i in POOL_SLOTS:
		var cell := Panel.new()
		cell.custom_minimum_size = Vector2(CELL_W, CELL_H - 2)
		cell.size = Vector2(CELL_W, CELL_H - 2)
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var csb := StyleBoxFlat.new()
		csb.bg_color = Color("#261a22")
		csb.border_color = Color("#6e5f57")
		csb.set_border_width_all(1)
		cell.add_theme_stylebox_override("panel", csb)
		window_ctrl.add_child(cell)
		var icon := TextureRect.new()
		icon.position = Vector2(15, 4)
		icon.size = Vector2(48, 48)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		cell.add_child(icon)
		var nm := _make_label("", TypeScale.MEDIUM)
		nm.position = Vector2(1, 53)
		nm.size = Vector2(CELL_W - 2, 22)
		nm.add_theme_color_override("font_color", Color("#e2d7bd"))
		cell.add_child(nm)
		_slots.append({"root": cell, "icon": icon, "name": nm, "box": csb})

	# 中央格透明点击层（点击中央格停轮）
	var hit := Button.new()
	hit.name = "CenterHitBtn"
	hit.flat = true
	hit.position = Vector2(CENTER_X - CELL_W * 0.5, WIN_Y)
	hit.size = Vector2(CELL_W, CELL_H - 2)
	hit.focus_mode = Control.FOCUS_NONE
	hit.pressed.connect(trigger_primary)
	center_hit_btn = hit
	add_child(hit)

	hint_lbl = _make_label("", TypeScale.TINY)
	hint_lbl.position = Vector2(0, 114)
	hint_lbl.size = Vector2(PANEL_W, 14)
	hint_lbl.add_theme_color_override("font_color", Color("#a99d89"))
	add_child(hint_lbl)

	spin_btn = Button.new()
	spin_btn.name = "RouteSpinBtn"
	spin_btn.text = "SPIN"
	spin_btn.position = Vector2(125, 134)
	spin_btn.size = Vector2(90, 24)
	spin_btn.add_theme_font_size_override("font_size", TypeScale.MEDIUM)
	spin_btn.pressed.connect(_on_spin_pressed)
	add_child(spin_btn)

	_sfx_spin = AudioStreamPlayer.new()
	_sfx_spin.stream = SFX_SPIN
	add_child(_sfx_spin)
	_sfx_land = AudioStreamPlayer.new()
	_sfx_land.stream = SFX_LAND
	add_child(_sfx_land)
	for i in 3:
		var tp := AudioStreamPlayer.new()
		tp.stream = SFX_TICK
		add_child(tp)
		_tick_players.append(tp)

	stop_btn = Button.new()
	stop_btn.name = "RouteStopBtn"
	stop_btn.text = "STOP"
	stop_btn.position = Vector2(225, 134)
	stop_btn.size = Vector2(90, 24)
	stop_btn.add_theme_font_size_override("font_size", TypeScale.MEDIUM)
	stop_btn.pressed.connect(_on_stop_pressed)
	add_child(stop_btn)


func configure(p_reel, p_ctrl) -> void:
	reel = p_reel
	controller = p_ctrl
	_settled_sent = false
	if reel != null:
		title_lbl.text = "敌人转轮" if String(reel.route_kind) == "enemy" else "特殊房转轮"
		_prev_state = String(reel.state)
		_last_tick_center = reel.center_index()
	visible = true
	refresh()


func clear_reel() -> void:
	reel = null
	_prev_state = "idle"
	visible = false


# 旋转中或吸附中（两者均禁 ESC/手动保存）。
func is_spinning() -> bool:
	return reel != null and String(reel.state) in ["spinning", "absorbing"]


func trigger_primary() -> void:
	if reel == null:
		return
	if String(reel.state) == "idle":
		_on_spin_pressed()
	elif bool(reel.can_stop()):
		_on_stop_pressed()


func _on_spin_pressed() -> void:
	if reel == null or controller == null:
		return
	controller.node_reel_spin()
	refresh()


func _on_stop_pressed() -> void:
	if reel == null or controller == null:
		return
	if bool(reel.can_stop()):
		controller.node_reel_stop()
	refresh()


func _on_window_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if reel != null and String(reel.state) == "idle":
			_on_spin_pressed()
		elif reel != null and bool(reel.can_stop()):
			_on_stop_pressed()


func _process(delta: float) -> void:
	if not visible or reel == null:
		return
	var st := String(reel.state)
	if st != "spinning" and st != "absorbing":
		_prev_state = st
		return
	if st == "spinning" and _prev_state != "spinning" and _sfx_spin != null:
		_sfx_spin.play()
	if st == "absorbing" and _prev_state != "absorbing" and _sfx_land != null:
		_sfx_land.play()
	_prev_state = st
	var was_abs := st == "absorbing"
	reel.advance(delta)
	if reel.state == "spinning":
		var ci: int = reel.center_index()
		if ci != _last_tick_center:
			_last_tick_center = ci
			if not _tick_players.is_empty():
				_tick_players[_tick_idx % _tick_players.size()].play()
				_tick_idx += 1
	if was_abs and String(reel.state) == "stopped" and not _settled_sent:
		_settled_sent = true
		_prev_state = "stopped"
		refresh()
		if controller != null:
			controller._on_route_reel_settled()
		return
	refresh()


func refresh() -> void:
	if reel == null or _slots.is_empty():
		return
	var n: int = (reel.cells as Array).size()
	if n <= 0:
		return
	var pos := float(reel.position)
	var base := floori(pos + 0.5)
	var half_pool := POOL_SLOTS / 2
	for i in POOL_SLOTS:
		var j := base + (i - half_pool)
		var idx := posmod(j, n)
		var cell_d: Dictionary = reel.cells[idx]
		var slot: Dictionary = _slots[i]
		var root: Panel = slot["root"]
		var local_x := float(WINDOW_W) * 0.5 + (float(j) - pos) * float(PITCH) - float(CELL_W) * 0.5
		root.position = Vector2(local_x, 2.0)
		var box: StyleBoxFlat = slot["box"]
		if j == base:
			box.border_color = Color("#d5a33d")
			box.set_border_width_all(2)
		else:
			box.border_color = Color("#6e5f57")
			box.set_border_width_all(1)
		var icon: TextureRect = slot["icon"]
		var ap := String(cell_d.get("art_path", ""))
		if ap != "" and ResourceLoader.exists(ap):
			if not _tex_cache.has(ap):
				_tex_cache[ap] = load(ap)
			icon.texture = _tex_cache[ap]
		else:
			icon.texture = null
		(slot["name"] as Label).text = String(cell_d.get("title", ""))
	var st := String(reel.state)
	spin_btn.disabled = st != "idle"
	stop_btn.disabled = not bool(reel.can_stop())
	match st:
		"idle":
			hint_lbl.text = "待机：点 SPIN 或按空格开转"
		"spinning":
			hint_lbl.text = "旋转中：点击 STOP / 中央格 / 空格停轮" if bool(reel.can_stop()) else "起转锁定 0.35s（防误触）…"
		"absorbing":
			hint_lbl.text = "已锁定，停轮落点吸附中"
		_:
			hint_lbl.text = "已锁定"
	queue_redraw()


func _draw() -> void:
	# 中央落线框外描边 + 上下指针（绘制在 Panel 本地坐标，像素对齐）
	var left := float(CENTER_X) - float(CELL_W) * 0.5 - 1.0
	var top := float(WIN_Y) - 1.0
	var w := float(CELL_W) + 2.0
	var h := float(CELL_H - 2) + 2.0
	var col := Color("#d5a33d")
	draw_rect(Rect2(left, top, w, h), col, false, 2.0)
	draw_colored_polygon(PackedVector2Array([
		Vector2(CENTER_X - 5, top - 7), Vector2(CENTER_X + 5, top - 7), Vector2(CENTER_X, top - 1)]), col)
	var bot := top + h
	draw_colored_polygon(PackedVector2Array([
		Vector2(CENTER_X - 5, bot + 7), Vector2(CENTER_X + 5, bot + 7), Vector2(CENTER_X, bot + 1)]), col)
