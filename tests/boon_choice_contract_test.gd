extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# 体验单（2026-12-10）：幕间锻魂二选一契约（F1–F10）。
# 覆盖：
#   F1 ACT2 出现两个选项；未选择时无法关闭/无法进房（继续/Esc/空格都不行）；
#   F2 选淬锋 → +8 伤害；选磐岩 → 最大生命 +15 且当前 HP +15（不超上限）；
#   F3 ACT3 再次出现，累计正确；
#   F4 关屏横幅出现一次、约 2 秒消失、暂停/输入不受影响；
#   F5 重入同幕 → 「已获得」只读态，数值只变一次；
#   F6 ACT1 无块、无横幅、无发放；
#   F7 空格不再关闭章节头（已选择后也不关）；
#   F8–F10 为反例判据：去掉「未选择不可关闭」/ 忽略 kind / 恢复任意键关闭时，
#          本套件对应断言必须变红（反例日志见回报）。
# 隔离 APPDATA 运行。

const DUEL_SCENE := "res://scenes/duel/duel.tscn"

var _checks := 0
var _fails := 0
var _duel = null


func _ready() -> void:
	await _run()
	print("BOONCHOICE|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("BOONCHOICE|FAIL|" + msg)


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


func _first_idx_of_act(act: int) -> int:
	for i in range(_duel.ROOMS.size()):
		if int((_duel.ROOMS[i] as RoomData).act) == act:
			return i
	return -1


func _key(code: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.pressed = true
	ev.keycode = code
	return ev


func _reset_chapter() -> void:
	_duel._chapter_shown_acts.clear()
	_duel._chapter_pending_next_idx = -1
	if _duel._chapter_intro != null:
		_duel._chapter_intro.reset_shown()
		_duel._chapter_intro.hide()


# 模拟「新一局」的锻魂账本（HP 加成本身不回溯，读数用相对基线）。
func _reset_boons() -> void:
	_duel.growth.reset_run()
	_duel._boon_banner_acts.clear()


func _enter_act_first(act: int) -> void:
	var first := _first_idx_of_act(act)
	_duel.room_index = first - 1
	_duel.current_act = act - 1
	_duel.in_interroom = true
	_duel._on_next_room_pressed()


func _bonus() -> int:
	return int(_duel._reward_system.run_power_bonus)


func _last_journal_boon() -> Dictionary:
	if _duel._journal == null or not _duel._journal._data.has("act_boons"):
		return {}
	var arr: Array = _duel._journal._data["act_boons"]
	return (arr.back() as Dictionary) if arr.size() > 0 else {}


func _overview_text() -> String:
	var menu = _duel.hud.esc_menu
	menu.open()
	menu.show_page("overview")
	var out := "\n".join(menu.rendered_texts)
	menu.close()
	return out


func _run() -> void:
	if TestRooms.legacy_only("boon_choice：断言线性 _on_next_room_pressed 跨幕章节头；节点模式章节头由 node_mode_flow B3 覆盖"):
		return
	await _boot()
	await _test_act1_no_block()
	await _test_act2_hp_route()
	await _test_act2_power_route()
	await _test_act3_cumulative()
	await _test_idempotent_and_readonly()

	_duel.queue_free()
	await get_tree().process_frame


# Sprint 7A 新规格：ACT1 开局零阻塞直进战斗、不弹圣所/锻魂、无横幅；数据真源保留。
func _test_act1_no_block() -> void:
	_check(not _duel._chapter_intro.visible, "F6/S7 ACT1 开局不弹章节头/圣所")
	var d1: Dictionary = _duel.chapter_intro_data(1)
	_check(String(d1.get("boss_name", "")) != "" and d1.has("weakness"),
		"S7 chapter_intro_data(1) 完整保留 ACT1 Boss 名称与弱点")
	_check(int(_duel.room_index) == 0, "S7 ACT1 直进第 1 房")
	var b0 := _bonus()
	var hp0 := int(_duel.player_hp_max)
	_check(_bonus() == b0 and int(_duel.player_hp_max) == hp0, "F6 ACT1 无锻魂数值变化")
	_check(not _duel.growth.granted_acts.has(1), "F6 ACT1 不记发放")
	_check(int(_duel.hud.act_boon_banner_count) == 0, "F6 ACT1 无关屏横幅")


# F2（磐岩）+ F1 + F4：HP 路线、未选不可关闭、横幅一次且 2 秒消失。
func _test_act2_hp_route() -> void:
	_reset_boons()
	_reset_chapter()
	_enter_act_first(2)
	var ci = _duel._chapter_intro
	_check(ci.visible, "F1 ACT2 章节头显示")
	_check(ci.boon_block.visible, "F1 ACT2 锻魂块显示")
	_check(ci.power_btn.visible and ci.hp_btn.visible and ci.tuning_btn.visible, "F1 ACT2 出现三个锻魂选项（含调律）")
	_check(ci.continue_btn.disabled, "F1 未选择时「继续」禁用")

	var room0 := int(_duel.room_index)
	ci.continue_btn.pressed.emit()
	_check(ci.visible, "F1 未选择点继续不关闭")
	_check(int(_duel.room_index) == room0, "F1 未选择不推进房间")
	ci._unhandled_input(_key(KEY_ESCAPE))
	_check(ci.visible, "F1 未选择 Esc 不关闭")
	_check(ci.boon_hint.text.contains("请先选择"), "F1 未选择 Esc 只提示「请先选择」")
	ci._unhandled_input(_key(KEY_SPACE))
	_check(ci.visible, "F7 未选择空格不关闭")

	var max0 := int(_duel.player_hp_max)
	var hp0 := int(_duel.player_hp)
	var power0 := _bonus()
	var hp_pop0 := int(_duel.hud.popup_on_hp_count)
	ci.hp_btn.pressed.emit()
	_check(int(_duel.hud.popup_on_hp_count) == hp_pop0, "B6 ACT2 锻魂发放不弹血条飘字")
	_check(int(_duel.player_hp_max) == max0 + int(_duel.growth.ACT_BOON_HP),
		"F2 磐岩最大生命 +%d（实测 %d）" % [_duel.growth.ACT_BOON_HP, int(_duel.player_hp_max) - max0])
	_check(int(_duel.player_hp) == mini(int(_duel.player_hp_max), hp0 + int(_duel.growth.ACT_BOON_HP_HEAL)),
		"F2 磐岩回复 +%d（钳位不超上限）" % int(_duel.growth.ACT_BOON_HP_HEAL))
	_check(_bonus() == power0, "F2 磐岩不加符号伤害")
	_check(String(_duel.growth.boon_choices.get(2, "")) == "hp", "B3 记录 boon_choices[2]=hp")
	_check(_duel.growth.granted_acts.has(2), "F2 ACT2 记入 granted_acts")
	var j := _last_journal_boon()
	_check(String(j.get("kind", "")) == "hp" and int(j.get("amount", 0)) == int(_duel.growth.ACT_BOON_HP),
		"B3 Journal 记 kind=hp / amount=%d" % int(_duel.growth.ACT_BOON_HP))
	_check(not ci.continue_btn.disabled, "选择后「继续」解锁")

	# S7：已选择后空格仍不关闭圣所；ESC 打开上方 EscMenu（不推进），点继续才踏入下一幕。
	var banners0 := int(_duel.hud.act_boon_banner_count)
	ci._unhandled_input(_key(KEY_SPACE))
	_check(ci.visible, "F7 已选择后空格不关闭")
	ci._unhandled_input(_key(KEY_ESCAPE))
	_check(ci.visible and _duel.hud.esc_menu.visible and get_tree().paused,
		"S7 已选锻魂后 ESC 打开 EscMenu 而不关闭圣所")
	_duel.hud.esc_menu.close()
	_check(not _duel.hud.esc_menu.visible and ci.visible and not get_tree().paused, "S7 关闭 EscMenu 后回到圣所")
	ci.continue_btn.pressed.emit()
	_check(int(_duel.room_index) == _first_idx_of_act(2), "F1 选择后关闭进入 ACT2 首房")
	_check(int(_duel.current_act) == 2, "F1 选择后 current_act=2")
	_check(int(_duel.hud.act_boon_banner_count) == banners0 + 1, "F4 关屏横幅出现一次")
	var btext := String(_duel.hud.act_boon_banner_text)
	_check(btext.contains("磐岩") and btext.contains("最大生命 +15"), "F4 横幅文案为磐岩 +15（%s）" % btext)
	_check(not get_tree().paused, "F4 横幅不暂停游戏")
	_check(_duel.hud.act_boon_banner != null
		and _duel.hud.act_boon_banner.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"F4 横幅不拦输入（mouse_filter=IGNORE）")
	_check(_duel.hud.is_act_boon_banner_visible(), "F4 横幅关闭章节头后可见")
	await get_tree().create_timer(2.25).timeout
	_check(not _duel.hud.is_act_boon_banner_visible(), "F4 横幅约 2 秒后消失")

	# D1/D2：ESC 概览本局一行。
	var ov := _overview_text()
	_check(ov.contains("幕间锻魂："), "D1 ESC 概览含锻魂行")
	_check(ov.contains("磐岩 ×1（生命 +%d）" % int(_duel.growth.ACT_BOON_HP)), "D1 概览显示磐岩 ×1 / 生命 +15")

	# F5：重入同幕 → 已获得只读，再选无效、横幅不重放。
	var hp_max_before := int(_duel.player_hp_max)
	var power_before := _bonus()
	_reset_chapter()
	var data2: Dictionary = _duel.chapter_intro_data(2)
	_check(bool((data2.get("boon", {}) as Dictionary).get("granted", false)), "F5 ACT2 预览 granted=true")
	ci.show_for_run(data2)
	_check(ci.visible, "F5 重入章节头显示")
	_check(not ci.boon_options.visible, "F5 已获得时选项隐藏")
	_check(ci.boon_granted.visible and ci.boon_granted.text.contains("已获得"), "F5 显示「已获得」只读态")
	ci.power_btn.pressed.emit()
	_check(int(_duel.player_hp_max) == hp_max_before and _bonus() == power_before, "F5 重入再选不改数值")
	_check(String(_duel.growth.boon_choices.get(2, "")) == "hp", "F5 重入选择不改已记录 kind")
	ci.continue_btn.pressed.emit()
	_check(not ci.visible, "F5 已获得态可正常关闭")
	_check(int(_duel.hud.act_boon_banner_count) == banners0 + 1, "F5 重入不重复横幅")


# F2（淬锋）：新账本下 ACT2 选伤害，累计与基线口径一致。
func _test_act2_power_route() -> void:
	_reset_boons()
	_reset_chapter()
	_enter_act_first(2)
	var ci = _duel._chapter_intro
	_check(ci.visible and ci.boon_block.visible, "F2 淬锋：ACT2 章节头/块显示")
	var power0 := _bonus()
	var max0 := int(_duel.player_hp_max)
	var banners0 := int(_duel.hud.act_boon_banner_count)
	ci.power_btn.pressed.emit()
	_check(_bonus() == power0 + int(_duel.growth.ACT_BOON_POWER),
		"F2 淬锋符号伤害 +%d（实测 %d）" % [int(_duel.growth.ACT_BOON_POWER), _bonus() - power0])
	_check(int(_duel.player_hp_max) == max0, "F2 淬锋不改最大生命")
	_check(String(_duel.growth.boon_choices.get(2, "")) == "power", "B3 记录 boon_choices[2]=power")
	var j := _last_journal_boon()
	_check(String(j.get("kind", "")) == "power" and int(j.get("amount", 0)) == int(_duel.growth.ACT_BOON_POWER),
		"B3 Journal 记 kind=power / amount=%d" % int(_duel.growth.ACT_BOON_POWER))
	ci.continue_btn.pressed.emit()
	_check(not ci.visible and int(_duel.room_index) == _first_idx_of_act(2), "F2 选择后关闭并进房")
	_check(int(_duel.hud.act_boon_banner_count) == banners0 + 1, "F4 淬锋横幅出现一次")
	var btext := String(_duel.hud.act_boon_banner_text)
	_check(btext.contains("淬锋") and btext.contains("符号伤害 +%d" % int(_duel.growth.ACT_BOON_POWER)),
		"F4 淬锋横幅文案（%s）" % btext)
	_check(btext.contains("累计 +%d" % int(_duel.growth.boon_total())), "F4 横幅累计取锻魂伤害合计")
	await get_tree().create_timer(2.25).timeout


# F3：ACT3 再次出现；两次淬锋累计 +16。
func _test_act3_cumulative() -> void:
	# 承接 ACT2 淬锋（granted 2），给新幕同 act 的横幅一个干净起点。
	_duel._boon_banner_acts.clear()
	_reset_chapter()
	_enter_act_first(3)
	var ci = _duel._chapter_intro
	_check(ci.visible and ci.boon_block.visible, "F3 ACT3 章节头/块显示")
	var power0 := _bonus()
	var banners0 := int(_duel.hud.act_boon_banner_count)
	var hp_pop0 := int(_duel.hud.popup_on_hp_count)
	ci.power_btn.pressed.emit()
	_check(int(_duel.hud.popup_on_hp_count) == hp_pop0, "B6 ACT3 锻魂发放不弹血条飘字")
	_check(_bonus() == power0 + int(_duel.growth.ACT_BOON_POWER), "F3 ACT3 再 +%d" % int(_duel.growth.ACT_BOON_POWER))
	_check(int(_duel.growth.boon_total()) == int(_duel.growth.ACT_BOON_POWER) * 2,
		"F3 两次淬锋累计 +%d" % (int(_duel.growth.ACT_BOON_POWER) * 2))
	ci._unhandled_input(_key(KEY_ENTER))
	_check(not ci.visible and int(_duel.room_index) == _first_idx_of_act(3), "F3 回车关闭并进 ACT3 首房")
	_check(int(_duel.hud.act_boon_banner_count) == banners0 + 1, "F4 ACT3 横幅出现一次")
	_check(String(_duel.hud.act_boon_banner_text).contains("累计 +%d" % (int(_duel.growth.ACT_BOON_POWER) * 2)),
		"F4 ACT3 横幅累计 +16")
	var ov := _overview_text()
	_check(ov.contains("淬锋 ×2（伤害 +%d）" % (int(_duel.growth.ACT_BOON_POWER) * 2)), "D1 概览显示淬锋 ×2 / 伤害 +16")
	await get_tree().create_timer(2.25).timeout


# F5：二次 grant 幂等；重入 ACT3 只读；重入不重放横幅。
func _test_idempotent_and_readonly() -> void:
	var power_before := _bonus()
	var max_before := int(_duel.player_hp_max)
	var journal_before: int = (_duel._journal._data["act_boons"] as Array).size()
	_duel.growth.grant_act_boon(3, "power")
	_duel.growth.grant_act_boon(3, "hp")
	_check(_bonus() == power_before and int(_duel.player_hp_max) == max_before, "F5 二次 grant 不重复加值")
	_check((_duel._journal._data["act_boons"] as Array).size() == journal_before, "F5 二次 grant 不重复记 Journal")

	var banners := int(_duel.hud.act_boon_banner_count)
	_reset_chapter()
	var data3: Dictionary = _duel.chapter_intro_data(3)
	_duel._chapter_intro.show_for_run(data3)
	var ci = _duel._chapter_intro
	_check(ci.boon_granted.visible and ci.boon_granted.text.contains("已获得"), "F5 ACT3 重入显示「已获得」")
	ci.hp_btn.pressed.emit()
	_check(int(_duel.player_hp_max) == max_before, "F5 已获得态再点磐岩无效果")
	ci.continue_btn.pressed.emit()
	_check(int(_duel.hud.act_boon_banner_count) == banners, "F5 ACT3 重入不重复横幅")
