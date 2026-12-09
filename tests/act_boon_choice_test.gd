extends Node

# W18（2026-12-09）：幕间锻魂二选一契约（第 116 步）。
# 方案：docs/幕间锻魂_改版设计方案_2026-12-09.md §9。
# 正向：
#   1 ACT2 两选项；未选择时「继续」禁用、章节头不关、不能进房；
#   2 选淬锋 → run_power_bonus +8，Journal kind=power；
#   3 选磐岩 → 最大生命 +15 且 HP +15（不超上限），Journal kind=hp；
#   4 ACT3 再选，累计正确（power+power=+16；混合各自累加）；
#   5 确认后横幅一次、2 秒淡出、不拦输入、不消耗 RNG；
#   6 ESC 概览选择/累计正确（含混合）；
#   7 ACT1 章节头无该区块。
# 隔离 APPDATA 运行。

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const ESC_MENU_SCENE := "res://scenes/ui/esc_menu.tscn"

var _checks := 0
var _fails := 0
var _duel = null
var _menu = null
var _base_hp_max := 0
var _base_power := 0


func _ready() -> void:
	await _run()
	print("ACTBOON|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("ACTBOON|FAIL|" + msg)


func _boot() -> void:
	var scene: PackedScene = load(DUEL_SCENE)
	_duel = scene.instantiate()
	add_child(_duel)
	for i in 3:
		await get_tree().process_frame
	_duel.demo_config.enabled = false
	_duel.demo_config.act_only = false
	_duel._confirm_loadout()
	for i in 3:
		await get_tree().process_frame
	_duel.reel_system._timer.stop()
	_base_hp_max = int(_duel.player_hp_max)
	_base_power = int(_duel._reward_system.run_power_bonus)


func _first_idx_of_act(act: int) -> int:
	for i in range(_duel.ROOMS.size()):
		if int((_duel.ROOMS[i] as RoomData).act) == act:
			return i
	return -1


# 清空本局锻魂账本与派生状态（只用于测试里多次复现场景）。
func _reset_boon() -> void:
	_duel.growth.reset_run()
	_duel._reward_system.run_power_bonus = _base_power
	_duel.player_hp_max = _base_hp_max
	_duel.player_hp = _base_hp_max
	_duel._chapter_shown_acts.clear()
	_duel._chapter_pending_next_idx = -1
	_duel._chapter_intro.reset_shown()
	_duel._chapter_intro.hide()


func _reset_chapter() -> void:
	_duel._chapter_shown_acts.clear()
	_duel._chapter_pending_next_idx = -1
	_duel._chapter_intro.reset_shown()
	_duel._chapter_intro.hide()


# 通过真实入口打开某幕首房前的章节头。返回该幕首房下标（-1 = 未找到）。
func _open_intro(act: int) -> int:
	_reset_chapter()
	var first := _first_idx_of_act(act)
	if first <= 0:
		return -1
	_duel.room_index = first - 1
	_duel.current_act = act - 1
	_duel.in_interroom = true
	_duel._on_next_room_pressed()
	return first


func _bonus() -> int:
	return int(_duel._reward_system.run_power_bonus)


func _journal_last() -> Dictionary:
	if _duel._journal == null or not _duel._journal._data.has("act_boons"):
		return {}
	var arr: Array = _duel._journal._data["act_boons"]
	return arr[-1] if not arr.is_empty() else {}


func _choose_and_confirm(kind: String) -> void:
	_check(_duel._chapter_intro.select_choice(kind), "可选择 %s" % kind)
	_duel._chapter_intro.continue_btn.pressed.emit()


func _ensure_menu() -> void:
	if _menu != null:
		return
	var scene: PackedScene = load(ESC_MENU_SCENE)
	_menu = scene.instantiate()
	add_child(_menu)
	await get_tree().process_frame
	_menu.configure(_duel, _duel.hud)


func _run() -> void:
	await _boot()

	# ---------- 1 + 2：ACT2 两选项；未选择不可关闭；选淬锋 +8 ----------
	_reset_boon()
	var a2first := _open_intro(2)
	_check(a2first > 0, "存在 ACT2 首房下标（%d）" % a2first)
	_check(_duel._chapter_intro.visible, "1 ACT2 章节头显示")
	_check(_duel._chapter_intro.has_pending_choice(), "1 ACT2 进入必选态")
	_check(_duel._chapter_intro.continue_btn.disabled, "1 未选择时「继续」禁用")
	_check(_duel._chapter_intro.boon_power_btn.visible, "1 淬锋按钮可见")
	_check(_duel._chapter_intro.boon_hp_btn.visible, "1 磐岩按钮可见")
	var power_text := String(_duel._chapter_intro.boon_power_btn.text)
	var hp_text := String(_duel._chapter_intro.boon_hp_btn.text)
	_check(power_text.contains("淬锋"), "1 淬锋按钮文案含名称")
	_check(power_text.contains("+8"), "1 淬锋按钮文案含 +8")
	_check(hp_text.contains("磐岩"), "1 磐岩按钮文案含名称")
	_check(hp_text.contains("+15"), "1 磐岩按钮文案含 +15")
	var room_before: int = int(_duel.room_index)
	var power_before := _bonus()
	# 未选择：点继续（禁用态）不得关闭/进房/加值
	_duel._chapter_intro.continue_btn.pressed.emit()
	_check(_duel._chapter_intro.visible, "1 未选择点继续不关闭")
	_check(int(_duel.room_index) == room_before, "1 未选择不进房")
	_check(_bonus() == power_before, "1 未选择不加值")
	# ESC 在必选态只提示：不关闭、不弹 ESC 菜单、不暂停，且事件被吞掉。
	var ev_esc := InputEventKey.new()
	ev_esc.pressed = true
	ev_esc.keycode = KEY_ESCAPE
	_duel._chapter_intro._unhandled_input(ev_esc)
	_check(_duel._chapter_intro.visible, "1 未选择 ESC 不关闭")
	_check(not _duel.hud.esc_menu.visible, "1 未选择 ESC 不弹 ESC 菜单")
	_check(not get_tree().paused, "1 未选择 ESC 不暂停")
	_check(get_viewport().is_input_handled(), "1 必选态 ESC 事件被吞")
	# 选淬锋并确认
	_check(_duel._chapter_intro.select_choice("power"), "2 可选淬锋")
	_check(not _duel._chapter_intro.continue_btn.disabled, "2 选择后「继续」可用")
	_duel._chapter_intro.continue_btn.pressed.emit()
	_check(not _duel._chapter_intro.visible, "2 确认后章节头关闭")
	_check(_bonus() == power_before + 8, "2 淬锋令 run_power_bonus +8")
	var j2 := _journal_last()
	_check(String(j2.get("kind", "")) == "power", "2 Journal kind=power")
	_check(int(j2.get("power", 0)) == 8 and int(j2.get("hp", 0)) == 0, "2 Journal power=8/hp=0")

	# ---------- 5：确认横幅（非模态 / 2 秒 / 不消耗 RNG） ----------
	_check(_duel.hud.boon_banner_shown_count == 1, "5 确认后横幅出现一次")
	_check(_duel.hud.boon_banner_label != null, "5 横幅节点已建立")
	if _duel.hud.boon_banner_label != null:
		_check(String(_duel.hud.boon_banner_label.text).contains("淬锋"), "5 横幅文案含淬锋")
		_check(String(_duel.hud.boon_banner_label.text).contains("+8"), "5 横幅文案含 +8")
	_check(is_equal_approx(float(_duel.hud.boon_banner_hold_seconds()), 2.0), "5 横幅停留 2 秒")
	_check(_duel.hud.boon_banner.mouse_filter == Control.MOUSE_FILTER_IGNORE, "5 横幅不拦输入")
	_check(not get_tree().paused, "5 横幅不暂停游戏")
	var rng_before := int(_duel._reward_system._loot.seed_value())
	_duel.hud.show_boon_banner("横幅 RNG 哨兵")
	_check(int(_duel._reward_system._loot.seed_value()) == rng_before, "5 横幅不消耗 RNG")
	_check(_duel.hud.boon_banner_shown_count == 2, "5 横幅显式调用只加一次计数")

	# ---------- 3：ACT3 选磐岩 → 最大生命/HP +15，伤害不加 ----------
	_reset_boon()
	var a3first_hp := _open_intro(3)
	_check(a3first_hp > 0, "存在 ACT3 首房下标（%d）" % a3first_hp)
	_check(_duel._chapter_intro.has_pending_choice(), "3 ACT3 进入必选态")
	var hp_before := int(_duel.player_hp)
	var hp_max_before := int(_duel.player_hp_max)
	var power_before_hp := _bonus()
	_check(_duel._chapter_intro.select_choice("hp"), "3 可选磐岩")
	_duel._chapter_intro.continue_btn.pressed.emit()
	_check(int(_duel.player_hp_max) == hp_max_before + 15, "3 磐岩令最大生命 +15")
	_check(int(_duel.player_hp) == mini(int(_duel.player_hp_max), hp_before + 15), "3 磐岩回复 15（不超上限）")
	_check(_bonus() == power_before_hp, "3 磐岩不加符号伤害")
	_check(int(_duel.growth.boon_total()) == 0, "3 磐岩不计入伤害累计")
	var j3 := _journal_last()
	_check(String(j3.get("kind", "")) == "hp", "3 Journal kind=hp")
	_check(int(j3.get("hp", 0)) == 15 and int(j3.get("power", 0)) == 0, "3 Journal hp=15/power=0")

	# ---------- 4a：ACT2+ACT3 均淬锋 → 累计 +16 ----------
	_reset_boon()
	_open_intro(2)
	_choose_and_confirm("power")
	var after2 := _bonus()
	_open_intro(3)
	_choose_and_confirm("power")
	_check(_bonus() == after2 + 8, "4 两次淬锋再 +8")
	_check(int(_duel.growth.boon_total()) == 16, "4 两次淬锋伤害累计 +16")
	_check(String(_duel.growth.boon_summary_label()) == "幕间锻魂：淬锋 ×2（伤害 +16）",
		"4 全淬锋概览文案（实测 %s）" % String(_duel.growth.boon_summary_label()))

	# ---------- 4b + 6：混合（ACT2 磐岩 / ACT3 淬锋）→ 各自累加 ----------
	_reset_boon()
	_open_intro(2)
	_choose_and_confirm("hp")
	_open_intro(3)
	_choose_and_confirm("power")
	_check(_bonus() == _base_power + 8, "6 混合：伤害只 +8")
	_check(int(_duel.player_hp_max) == _base_hp_max + 15, "6 混合：最大生命 +15")
	_check(int(_duel.growth.boon_total()) == 8, "6 混合：伤害累计只算淬锋")
	var mixed := String(_duel.growth.boon_summary_label())
	_check(mixed == "幕间锻魂：磐岩 ×1（生命 +15）· 淬锋 ×1（伤害 +8）",
		"6 混合概览文案（实测 %s）" % mixed)
	var overview: Dictionary = _duel.run_overview()
	_check(String(overview.get("boon_text", "")) == mixed, "6 run_overview 提供组合文案")
	_check(int(overview.get("boon_total", -1)) == 8, "6 run_overview 伤害累计=8")
	_check(int(overview.get("grind_total", -1)) == 0, "6 run_overview 研磨=0（未购买）")
	# ESC 概览页实际渲染
	await _ensure_menu()
	_menu._render_overview()
	var overview_text := "\n".join(_menu.rendered_texts)
	_check(overview_text.contains("幕间锻魂：磐岩 ×1（生命 +15）· 淬锋 ×1（伤害 +8）"),
		"6 ESC 概览显示锻魂组合文案")
	_menu._render_help()
	var help_text := "\n".join(_menu.rendered_texts)
	_check(help_text.contains("二选一") and help_text.contains("淬锋") and help_text.contains("磐岩"),
		"6 ESC 帮助页写明二选一")

	# ---------- 7：ACT1 无必选区，保持快速关闭 ----------
	_reset_boon()
	var d1: Dictionary = _duel.chapter_intro_data(1)
	_check(d1.has("boon") and (d1.get("boon", {}) as Dictionary).is_empty(), "7 ACT1 预览无锻魂")
	_check(_duel._chapter_intro.show_for_run(d1), "7 ACT1 章节头显示")
	_check(not _duel._chapter_intro.has_pending_choice(), "7 ACT1 无必选态")
	_check(not _duel._chapter_intro.continue_btn.disabled, "7 ACT1「继续」可用")
	_check(not _duel._chapter_intro.boon_box.visible, "7 ACT1 不显示必选区")
	var ev := InputEventKey.new()
	ev.pressed = true
	ev.keycode = KEY_SPACE
	_duel._chapter_intro._unhandled_input(ev)
	_check(not _duel._chapter_intro.visible, "7 ACT1 按键快速关闭")

	if _menu != null:
		_menu.queue_free()
	_duel.queue_free()
	await get_tree().process_frame
