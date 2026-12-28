extends Node

# 整备页 v2 契约测试（2026-12-28）。随工单分阶段扩充：
#   Phase 1：无顶栏两态骨架、5 工位路牌、折耳页签切换与 Esc 返回、存档分流兼容
# 运行：Godot_v4.7-stable_win64_console.exe --headless --fixed-fps 60 --path . \
#       res://tests/loadout_v2_contract_test.tscn

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const W := 480.0
const H := 270.0

var _pass := 0
var _fail := 0


func _ready() -> void:
	await _run()


func _run() -> void:
	get_window().size = Vector2i(int(W), int(H))
	await _frames(2)
	var duel: DuelController = load(DUEL_SCENE).instantiate() as DuelController
	duel.demo_config.enabled = true
	add_child(duel)
	await _frames(8)
	duel.hud._show_loadout_screen()
	await _frames(4)

	var lo: LoadoutScene = duel.hud.loadout_screen
	_check(lo != null and lo.visible, "整备场景已显示")
	if lo == null:
		_finish()
		return

	# ---- 无顶栏 / 旧隐形热区清理 ----
	for old in ["TitleLabel", "RuleLabel", "SubPanel", "BottomBar", "CharsRoot/Ring",
			"CharsRoot/Char_weapon/Sprite2D", "CharsRoot/Char_weapon/CollisionShape2D"]:
		_check(lo.get_node_or_null(old) == null, "已移除旧节点 %s" % old)
	_check(not lo.has_method("_set_sub_open"), "旧副屏滑出逻辑已移除")

	# ---- 态 A：营地总览 ----
	_check(lo.camp_mode and lo.camp_layer.visible, "默认进入态 A 营地总览")
	_check(not lo.workbench_layer.visible and not lo.camp_dim.visible, "态 A 无工作台与压暗层")
	_check(not lo.settings_btn.visible, "无通用设置入口时 ⚙ 隐藏")
	_check(lo.confirm_btn.text == "确认出发 ▶", "无存档时主按钮为「确认出发 ▶」")
	_check(not lo._new_run_btn.visible and lo._reset_btn.visible, "无存档时左下显示重置默认")
	var signs := [lo.st_weapon_btn, lo.st_skill_btn, lo.st_active_btn, lo.st_passive_btn, lo.st_anvil_btn]
	for s in signs:
		_check(s.visible and s.text.strip_edges() != "", "工位路牌可见且有文案：%s" % s.text)
		_check_in_screen(s, "路牌 %s" % s.text)
	_check(lo.st_weapon_btn.text.contains("2/2"), "武器路牌同步 2/2")
	_check(lo.st_anvil_btn.text.begins_with("📖 图鉴·解锁"), "铁砧路牌为图鉴·解锁入口")
	_check_in_screen(lo.act_label, "章节标题")
	for slot in [lo.slot_main_btn, lo.slot_off_btn, lo.slot_skill_btn, lo.slot_passive_btn, lo.slot_active_btn]:
		_check(slot.text.contains("·"), "配置槽有标签：%s" % slot.text)
		_check_in_screen(slot, "配置槽 %s" % slot.text)

	# ---- 态 B：折耳两栏工作台 ----
	for pair in [[lo.st_weapon_btn, "weapon"], [lo.st_skill_btn, "skill"],
			[lo.st_active_btn, "active"], [lo.st_passive_btn, "passive"]]:
		var btn: Button = pair[0]
		var tab: String = pair[1]
		btn.pressed.emit()
		await _frames(2)
		_check(not lo.camp_mode and lo.workbench_layer.visible and lo.camp_dim.visible,
			"点击路牌进入态 B：%s" % tab)
		_check(lo.selected_tab == tab, "页签切换正确：%s" % tab)
		_check(not lo.camp_layer.visible, "态 B 隐藏营地悬浮控件")
		_check_in_screen(lo.tab_bar, "折耳页签行")
		_check(lo.main_panel.size.x <= W and lo.main_panel.size.y <= H, "主面板不越出逻辑分辨率")
		_check(absf(lo.list_scroll.size.x - lo.detail_scroll.size.x) <= 3.0,
			"两栏等宽（%.1f / %.1f）" % [lo.list_scroll.size.x, lo.detail_scroll.size.x])
		_check_in_screen(lo.confirm_btn, "态 B 出发按钮")
		# Esc 返回营地
		var esc := InputEventKey.new()
		esc.keycode = KEY_ESCAPE
		esc.pressed = true
		lo._input(esc)
		await _frames(2)
		_check(lo.camp_mode and lo.camp_layer.visible and not lo.camp_dim.visible,
			"Esc 返回态 A（%s）" % tab)

	lo.preview_btn.pressed.emit()
	await _frames(2)
	_check(not lo.camp_mode and lo.selected_tab == "preview", "配置牌预览按钮直达构筑预览页签")
	lo.back_btn.pressed.emit()
	await _frames(2)
	_check(lo.camp_mode, "← 回营地 返回态 A")

	# ---- 兼容契约（既有测试）----
	_check(lo._career_btn != null and lo._career_panel != null and lo._career_box != null, "生涯成就覆盖层兼容")
	_check(lo._forge_btn != null and lo._forge_panel != null, "铸式覆盖层兼容访问器")
	_check(lo._preview_btn != null and lo._preview_panel != null, "预览覆盖层兼容访问器")
	lo._toggle_career()
	_check(lo._career_panel.visible and lo._career_box.get_child_count() == 13, "生涯成就面板 13 行")
	lo._toggle_career()

	_finish()


func _check_in_screen(ctl: Control, what: String) -> void:
	var p: Vector2 = ctl.get_global_position()
	var s: Vector2 = ctl.size
	_check(p.x >= -0.5 and p.y >= -0.5 and p.x + s.x <= W + 0.5 and p.y + s.y <= H + 0.5,
		"%s 在 480×270 内（%.1f,%.1f %.1f×%.1f）" % [what, p.x, p.y, s.x, s.y])


func _finish() -> void:
	print("LOADOUT_V2|RESULT %s (%d/%d)" % ["PASS" if _fail == 0 else "FAIL", _pass, _pass + _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _check(ok: bool, what: String) -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
		print("FAIL  " + what)


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame
