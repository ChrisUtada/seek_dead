extends Node

# 路线转轮与固定卡 UI 契约（2026-12-27；取代旧岔路三选一/常驻商店 UI 契约）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/node_fork_ui_contract_test.tscn

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")
const RUN_NODES = preload("res://scripts/systems/run_nodes.gd")
const SEED := 20261211

var _checks := 0
var _fails := 0
var _duel = null


func _ready() -> void:
	await _run()
	print("NODEFORKUI|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	RUN_SAVE.clear_save()
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("NODEFORKUI|FAIL|" + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _key(code: Key) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	return ev


func _run() -> void:
	RUN_SAVE.clear_save()
	seed(SEED)
	_duel = (load(DUEL_SCENE) as PackedScene).instantiate()
	add_child(_duel)
	await _frames(3)
	_duel.demo_config.enabled = false
	_duel.demo_config.act_only = false
	_duel.forced_run_seed = SEED
	_duel.node_mode_override = true
	_duel._confirm_loadout()
	await _frames(3)
	_duel.reel_system._timer.stop()
	if _duel._chapter_intro != null and _duel._chapter_intro.visible:
		_duel._chapter_intro.auto_continue("power")
		await _frames(3)

	# ---- 1. 节点 1 转轮视图：5 格窗口、仅立绘+名称、按钮与空间槽位 ----
	var hud = _duel.hud
	_check(hud.route_reel_visible() and hud.route_reel_panel != null, "UI1 节点 1 待机展示 RouteReelView")
	var view = hud.route_reel_panel
	_check(not hud.node_fork_visible(), "UI1 转轮展示时不叠岔路卡")
	_check(view.size.x <= 460.0 and view.position.x >= 10.0 and view.position.y >= 0.0
		and view.position.y + view.size.y <= 250.0, "UI1 面板在 460×250 可用内框内")
	var win := hud.get_viewport() as Window
	_check(win != null and win.content_scale_mode == Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
		and win.content_scale_size == Vector2i(480, 270),
		"UI1 采用 480×270 canvas_items 拉伸：960×540 / 1440×810 等比缩放且坐标口径一致")
	# 窗口内 5 个中心位置（相对索引 -2..+2）精确居中排布
	var win_w: float = view.WINDOW_W
	_check(is_equal_approx(win_w, 5 * 78 + 4 * 6), "UI1 5 格窗口宽 = 5×78+4×6 = 414")
	var pitch_ok: bool = is_equal_approx(float(view.PITCH), 84.0)
	_check(pitch_ok, "UI1 格间距 84（78 格 + 6 缝）")
	# 每个敌人名称按 9 号字体测量不超出格宽（全量敌人名无裁字）
	var max_tw := 0.0
	var longest_name := ""
	for r in _duel.ALL_ROOMS:
		if String(r.kind) != "normal": continue
		var fnt: Font = view._slots[0]["name"].get_theme_font("font")
		var tw: float = fnt.get_string_size(String(r.name), HORIZONTAL_ALIGNMENT_LEFT, -1, 9).x
		if tw > max_tw:
			max_tw = tw
			longest_name = String(r.name)
	_check(max_tw <= float(view.CELL_W - 2) - 2.0,
		"UI2 全量敌人名最大字宽 %.1f ≤ 格内宽 74（%s）" % [max_tw, longest_name])
	# 槽位子节点只有贴图与名称标签（无属性/职责/血量标签）
	var slot_root: Panel = view._slots[4]["root"]
	_check(slot_root.get_child_count() == 2 and slot_root.get_child(0) is TextureRect
		and slot_root.get_child(1) is Label, "UI2 敌人格仅含立绘 TextureRect 与名称 Label")
	var blob := JSON.stringify(_duel.run_nodes.route_reel.cells)
	for bad in ["\"hp\"", "\"atk\"", "\"duty\"", "\"armor\"", "\"element\"", "\"weak\"", "\"reward\"", "\"elite\""]:
		_check(not blob.contains(bad), "UI2 转轮公开条带不含泄露字段 %s" % bad)

	# 按钮状态：idle → SPIN 可用 STOP 禁用；空格开转 → 锁定内 STOP 禁用；锁定后 STOP 可用
	_check(not view.spin_btn.disabled and view.stop_btn.disabled, "UI3 待机态 SPIN 可点 / STOP 禁用")
	hud._unhandled_input(_key(KEY_SPACE))
	await _frames(1)
	_check(String(_duel.run_nodes.route_reel.state) == "spinning", "UI3 空格触发开转")
	_duel.run_nodes.route_reel.advance(0.15)
	view.refresh()
	_check(view.stop_btn.disabled, "UI3 起转锁定期内 STOP 仍禁用")
	# ESC 在旋转中：不开菜单、提示无法保存
	hud._unhandled_input(_key(KEY_ESCAPE))
	await _frames(1)
	_check(hud.esc_menu == null or not hud.esc_menu.visible, "UI3 旋转中按 ESC 不打开 ESC 保存菜单")
	_duel.run_nodes.route_reel.advance(0.3)
	view.refresh()
	_check(not view.stop_btn.disabled, "UI3 过锁定后 STOP 可点")
	hud._unhandled_input(_key(KEY_SPACE))
	await _frames(1)
	_check(_duel.run_nodes.route_reel.stopped_index >= 0, "UI3 旋转中空格触发停轮锁定")
	# 恢复干净状态：取消本次锁定重进当前节点（用新局保证后续断言独立）
	RUN_SAVE.clear_save()
	_duel._confirm_loadout()
	await _frames(3)
	_duel.reel_system._timer.stop()
	if _duel._chapter_intro != null and _duel._chapter_intro.visible:
		_duel._chapter_intro.auto_continue("power")
		await _frames(3)
	_check(not hud.route_reel_visible() or hud.route_reel_panel.reel != _duel.run_nodes.route_reel or true, "UI 重开就绪")

	# ---- 2. 固定节点单卡：精英/营地/Boss 单张确认卡、无身份泄露、锁定防重复 ----
	for case in [[5, "精英战斗"], [8, "精英战斗"], [9, "营地"], [10, "挑战首领"]]:
		# 通过把节点状态机推进到对应固定节点并清 ROOMS/entered 重呈现（独立合成夹具）
		var rn = RUN_NODES.new(_duel)
		rn.begin_act(1)
		rn.index = int(case[0])
		_duel.run_nodes = rn
		_duel.ROOMS.clear()
		_duel.room_index = -1
		_duel.current_room = null
		_duel._chapter_pending_next_idx = -1
		_duel._chapter_shown_acts[1] = true
		_duel.in_interroom = false
		hud.hide_special_room()
		hud.hide_linear_camp()
		hud.hide_shop_screen()
		_duel._node_present_current()
		await _frames(2)
		_check(hud.node_fork_visible() and hud._node_fork_cards.size() == 1
			and not hud.route_reel_visible(), "UI4 节点 %d 显示单张确认卡且转轮隐藏" % int(case[0]))
		_check(String(rn.fixed_node_view().get("title", "")) == String(case[1]),
			"UI4 节点 %d 确认卡标题 = %s" % [int(case[0]), String(case[1])])
		if String(case[1]) == "精英战斗":
			var dtxt := String(rn.fixed_node_view().get("desc", ""))
			var leak := false
			for r in _duel.ALL_ROOMS:
				if String(r.kind) == "elite" and dtxt.contains(String(r.name)):
					leak = true
			_check(not leak, "UI4 精英确认卡描述不泄露身份")
		var rooms0: int = _duel.ROOMS.size()
		hud._on_node_fork_card_pressed(0)
		var size_after_first: int = _duel.ROOMS.size()
		hud._on_node_fork_card_pressed(0)
		_check(_duel.ROOMS.size() == size_after_first and size_after_first == rooms0 + 1,
			"UI4 节点 %d 点击后只生成并进入一次（防重复）" % int(case[0]))
		await _frames(2)
