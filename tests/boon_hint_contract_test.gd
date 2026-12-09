extends Node

# 体验单（2026-12-09）：幕间锻魂呈现契约（二选一改版）。
# 验证：
#   B1 ACT2 首次进入：章节头出现二选一（淬锋/磐岩）、未选择不可关闭，选淬锋后 +8；
#   B2 ACT3 首次进入：再次二选一，选淬锋后累计 +16；
#   B3 ACT1：章节头不含锻魂文本，run_power_bonus 不变；
#   B4 幂等：二次 grant 不重复加值，重入章节头文案走「已获得」；
#   B6 发放过程不得出现锚在玩家血条上的飘字（血条 +8 会被误读为回血）。
# 数值断言全部取自 growth.act_boon_preview()，不写死完整句子（B7）。
# 隔离 APPDATA 运行。

const DUEL_SCENE := "res://scenes/duel/duel.tscn"

var _checks := 0
var _fails := 0
var _duel = null

func _ready() -> void:
	await _run()
	print("BOONHINT|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)

func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("BOONHINT|FAIL|" + msg)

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

func _reset_chapter() -> void:
	_duel._chapter_shown_acts.clear()
	_duel._chapter_pending_next_idx = -1
	if _duel._chapter_intro != null:
		_duel._chapter_intro.reset_shown()
		_duel._chapter_intro.hide()

func _flow_text() -> String:
	return String(_duel._chapter_intro.flow_label.text)

func _bonus() -> int:
	return int(_duel._reward_system.run_power_bonus)

func _is_granted(act: int) -> bool:
	return (_duel.growth.granted_acts as Dictionary).has(act)

func _open_act_intro(act: int) -> int:
	_reset_chapter()
	var first := _first_idx_of_act(act)
	if first <= 0:
		return -1
	_duel.room_index = first - 1
	_duel.current_act = act - 1
	_duel.in_interroom = true
	_duel._on_next_room_pressed()
	return first

func _journal_last() -> Dictionary:
	if _duel._journal == null or not _duel._journal._data.has("act_boons"):
		return {}
	var arr: Array = _duel._journal._data["act_boons"]
	return arr[-1] if not arr.is_empty() else {}

func _run() -> void:
	await _boot()

	# 推导值（B7）：单档 +8 / +15，全部来自被测算术。
	var pv2: Dictionary = _duel.growth.act_boon_preview(2)
	var pv3: Dictionary = _duel.growth.act_boon_preview(3)
	var power := int(pv2.get("power", 0))
	var hp := int(pv2.get("hp", 0))
	_check((pv2.get("options", []) as Array).size() == 2, "预览给出两个选项")
	_check(power > 0 and hp > 0, "两个选项都是正数（+%d / +%d）" % [power, hp])
	_check(int(pv2.get("power_total", -1)) == 0, "开局 power_total=0")
	_check(not _is_granted(2) and not _is_granted(3), "开局未发放 ACT2/ACT3")

	# --- B3：ACT1 开局章节头不含锻魂，bonus 不变 ---
	_check(_duel._chapter_intro.visible, "B3 ACT1 开局章节头显示")
	var b0 := _bonus()
	_check(not _flow_text().contains("锻魂"), "B3 ACT1 章节头不含「锻魂」")
	_check(not _flow_text().contains("符号伤害"), "B3 ACT1 章节头不含「符号伤害」")
	_check(not _duel._chapter_intro.has_pending_choice(), "B3 ACT1 无必选区块")
	_duel._chapter_intro.continue_btn.pressed.emit()
	_check(_bonus() == b0, "B3 ACT1 确认后 run_power_bonus 不变")
	_check(not _is_granted(1), "B3 ACT1 不记发放")

	# --- B1：ACT2 首次进入（二选一、未选择不可关闭） ---
	var a2first := _open_act_intro(2)
	_check(a2first > 0, "存在 ACT2 首房下标（%d）" % a2first)
	if a2first > 0:
		_check(_duel._chapter_intro.visible, "B1 ACT2 章节头显示")
		_check(_duel._chapter_intro.has_pending_choice(), "B1 ACT2 进入必选态")
		_check(_duel._chapter_intro.continue_btn.disabled, "B1 未选择时「继续」禁用")
		var t2 := _flow_text()
		_check(t2.contains("幕间锻魂"), "B1 章节头含「幕间锻魂」")
		_check(t2.contains("淬锋"), "B1 章节头含「淬锋」")
		_check(t2.contains("磐岩"), "B1 章节头含「磐岩」")
		_check(t2.contains("+%d" % power), "B1 章节头含伤害 +%d" % power)
		_check(t2.contains("+%d" % hp), "B1 章节头含生命 +%d" % hp)
		_check(not t2.contains("已获得"), "B1 首次进入不是「已获得」")
		var before2 := _bonus()
		# 未选择：点「继续」/按空格/按 ESC 都不得关闭或进房
		_duel._chapter_intro.continue_btn.pressed.emit()
		_check(_duel._chapter_intro.visible, "B1 未选择时点继续不关闭")
		var ev_space := InputEventKey.new()
		ev_space.pressed = true
		ev_space.keycode = KEY_SPACE
		_duel._chapter_intro._unhandled_input(ev_space)
		_check(_duel._chapter_intro.visible, "B1 未选择时空格不关闭")
		var ev_esc := InputEventKey.new()
		ev_esc.pressed = true
		ev_esc.keycode = KEY_ESCAPE
		_duel._chapter_intro._unhandled_input(ev_esc)
		_check(_duel._chapter_intro.visible, "B1 未选择时 ESC 不关闭")
		_check(_bonus() == before2, "B1 显示/拦截期间未提前加值")
		# 选择淬锋后确认
		_check(_duel._chapter_intro.select_choice("power"), "B1 可选择淬锋")
		_check(not _duel._chapter_intro.continue_btn.disabled, "B1 选择后「继续」可用")
		var hp_pop_before2 := int(_duel.hud.popup_on_hp_count)
		_duel._chapter_intro.continue_btn.pressed.emit()
		_check(not _duel._chapter_intro.visible, "B1 确认后章节头关闭")
		_check(_bonus() == before2 + power, "B1 确认后 run_power_bonus +%d" % power)
		_check(_is_granted(2), "B1 ACT2 记入 granted_acts")
		var j2 := _journal_last()
		_check(String(j2.get("kind", "")) == "power", "B1 Journal kind=power")
		_check(int(j2.get("power", 0)) == power, "B1 Journal power=%d" % power)
		_check(int(_duel.hud.popup_on_hp_count) == hp_pop_before2, "B6 ACT2 发放不弹血条飘字")
		_check(_duel.hud.boon_banner_shown_count == 1, "B1 确认后横幅出现一次")
		_check(String(_duel.hud.boon_banner_label.text).contains("淬锋"), "B1 横幅文案含淬锋")

	# --- B2：ACT3 首次进入（再次二选一，本次仍 +8） ---
	var a3first := _open_act_intro(3)
	_check(a3first > 0, "存在 ACT3 首房下标（%d）" % a3first)
	if a3first > 0:
		_check(_duel._chapter_intro.visible, "B2 ACT3 章节头显示")
		_check(_duel._chapter_intro.has_pending_choice(), "B2 ACT3 进入必选态")
		var t3 := _flow_text()
		_check(t3.contains("幕间锻魂"), "B2 ACT3 章节头含「幕间锻魂」")
		_check(t3.contains("淬锋") and t3.contains("磐岩"), "B2 章节头含两个选项")
		_check(not t3.contains("已获得"), "B2 首次进入不是「已获得」")
		var before3 := _bonus()
		_check(_duel._chapter_intro.select_choice("power"), "B2 可选择淬锋")
		_duel._chapter_intro.continue_btn.pressed.emit()
		_check(_bonus() == before3 + power, "B2 确认后 run_power_bonus +%d" % power)
		_check(_is_granted(3), "B2 ACT3 记入 granted_acts")
		_check(int(_duel.growth.boon_total()) == power * 2, "B2 伤害累计 = 两档（%d）" % (power * 2))

	# --- B4：幂等（二次 grant 不重复加值；重入章节头走「已获得」） ---
	var b4 := _bonus()
	_duel.growth.grant_act_boon(3)
	_check(_bonus() == b4, "B4 二次 grant_act_boon(3) 不重复加值")

	_reset_chapter()
	var data3: Dictionary = _duel.chapter_intro_data(3)
	var boon3: Dictionary = data3.get("boon", {})
	_check(bool(boon3.get("granted", false)), "B4 ACT3 预览 granted=true")
	_check(_duel._chapter_intro.show_for_run(data3), "B4 ACT3 重入章节头显示")
	var t4 := _flow_text()
	_check(t4.contains("已获得"), "B4 重入文案走「已获得」")
	_check(t4.contains("淬锋"), "B4 已获得文案含本幕选择")
	_check(not _duel._chapter_intro.has_pending_choice(), "B4 已获得态不再必选")
	_check(not _duel._chapter_intro.continue_btn.disabled, "B4 已获得态可直接继续")
	_duel._chapter_intro.continue_btn.pressed.emit()

	_duel.queue_free()
	await get_tree().process_frame
