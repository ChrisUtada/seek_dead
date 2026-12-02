extends Node

# ============================================================================
# T4.1 BOSS 遗物佩戴仪式契约（2026-12-02）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/boss_relic_ceremony_contract_test.tscn
# 反例：追加 `-- --negative`（确认前先 append 遗物）→ 契约必须红。
#
# 仪式是**表现层**：只负责「展示 + 确认」，入账仍由确认后调用的生产路径
# （prepare_boss_summary → grant_boss_relic）完成。
#   B4-1 仪式未确认前 run_relics 不含该遗物；确认后含且只含一个
#   B4-2 跳过与佩戴语义等价（同一条入账、日志只一次）
#   B4-3 连点/重复确认只入账一次
#   B4-4 被动在确认后才生效
#   B4-5 仪式展示期间不消耗任何 RNG
#   B4-6 已入账后不再弹仪式
# ============================================================================

const BOSS_ROOM := "深渊监视者"
const RELIC := "res://resources/charms/abyss_gaze_relic.tres"

var _checks := 0
var _fails := 0
var _duel
var _negative := false


func _ready() -> void:
	_negative = OS.get_cmdline_user_args().has("--negative")
	await _run()
	print("BOSSCEREMONY|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	await _boot()
	_enter_room(BOSS_ROOM)
	_check(_duel.current_room != null and String(_duel.current_room.boss_relic_path) == RELIC,
		"前置：当前房带深渊凝视（实测 %s）" % String(_duel.current_room.boss_relic_path))
	if _negative:
		# 反例注入：确认前就 append，后续「仪式前为空」与「被动未生效」必须红。
		_duel.run_relics.append(RELIC)
		print("NEGATIVE|确认前已 append 遗物")

	# B4-1 / B4-4：仪式之前既不进 run_relics，也不产生被动。
	_check(_duel.run_relics.is_empty(), "B4-1 仪式前 run_relics 为空（实测 %d）" % _duel.run_relics.size())
	_duel._apply_charms()
	_check(int(_duel.charm_charge_start) == 0,
		"B4-4 仪式前被动未生效（charm_charge_start=%d）" % int(_duel.charm_charge_start))

	# B4-5：仪式展示阶段零 RNG——用「同种子首抽」与战利品 RNG state 双重校验。
	seed(4242)
	var expect_first := randi()
	seed(4242)
	var loot_state0 := int(_duel._reward_system._loot._rng.state)
	_duel.hud._show_reward_screen(true)
	_check(randi() == expect_first, "B4-5 仪式展示不消耗全局 RNG")
	_check(int(_duel._reward_system._loot._rng.state) == loot_state0,
		"B4-5 仪式展示不消耗战利品 RNG")

	_check(_duel.hud._special_dialog != null and _duel.hud._special_dialog.visible,
		"B4-1 仪式弹层已展示")
	_check(String(_duel.hud._special_kind) == "relic", "B4-1 走遗物仪式层（kind=%s）" % String(_duel.hud._special_kind))
	_check(_duel.run_relics.is_empty(), "B4-1 展示后仍未入账（实测 %d）" % _duel.run_relics.size())
	_duel._apply_charms()
	_check(int(_duel.charm_charge_start) == 0,
		"B4-4 展示后被动仍未生效（charm_charge_start=%d）" % int(_duel.charm_charge_start))

	# 点「佩戴」→ 生产路径结算。
	_duel.hud._on_special_action(0)
	_check(_duel.run_relics.size() == 1 and _duel.run_relics.has(RELIC),
		"B4-1 确认后含且只含一个（实测 %s）" % str(_duel.run_relics))
	_check(_duel.hud._special_dialog != null and not _duel.hud._special_dialog.visible,
		"B4-1 确认后弹层关闭")
	_check(_duel.hud.reward_screen.visible, "A1-1 佩戴后战利品屏可见")
	_check(bool(_duel.reward_is_boss), "A1-2 佩戴后战利品屏为 BOSS 模式")
	_duel._apply_charms()
	_check(int(_duel.charm_charge_start) == 1,
		"B4-4 确认后被动生效（charm_charge_start=%d）" % int(_duel.charm_charge_start))

	# B4-3：连点不重复入账；直接再 grant 也返回 false（日志只一次）。
	_duel.hud._on_special_action(0)
	_duel.hud._on_special_action(0)
	_check(_duel.run_relics.size() == 1, "B4-3 连点不重复入账（遗物 %d）" % _duel.run_relics.size())
	_check(not _grant(), "B4-3 重复 grant 被去重（返回 false）")

	# B4-6：已入账不再弹仪式。
	_check(String(_duel.hud._pending_boss_relic_path()) == "",
		"B4-6 已入账不再弹仪式（实测 %s）" % String(_duel.hud._pending_boss_relic_path()))

	# B4-2 / A1：跳过路径等价。先回到未入账态（只清本局遗物栏，不动 meta），
	# 再走真实入口 _show_reward_screen(true) → 取消（跳过）→ 同一条 _boss_reward_open。
	_duel.run_relics.clear()
	_duel._apply_charms()
	_check(int(_duel.charm_charge_start) == 0, "B4-2 复位后被动归零（实测 %d）" % int(_duel.charm_charge_start))
	_duel.hud.hide_reward_screen()
	_duel.hud._show_reward_screen(true)
	_check(_duel.hud._special_dialog != null and _duel.hud._special_dialog.visible,
		"A1-1 跳过路径仪式层已展示")
	_duel.hud._on_special_cancel()
	_check(_duel.run_relics.size() == 1 and _duel.run_relics.has(RELIC),
		"B4-2 跳过与佩戴等价（实测 %s）" % str(_duel.run_relics))
	_check(_duel.hud._special_dialog != null and not _duel.hud._special_dialog.visible,
		"B4-2 跳过后弹层关闭")
	_check(_duel.hud.reward_screen.visible, "A1-1 跳过后战利品屏可见")
	_check(bool(_duel.reward_is_boss), "A1-2 跳过后战利品屏为 BOSS 模式")


func _grant() -> bool:
	return _duel._reward_system.grant_boss_relic(_duel.current_room)


func _enter_room(room_name: String) -> void:
	for r in _duel.ALL_ROOMS:
		if String(r.name) == room_name:
			_duel.ROOMS.clear()
			_duel.ROOMS.append(r)
			_duel.start_room_data(r, 0, 0, true)
			return


func _boot() -> void:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	_duel = scene.instantiate()
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.selected_consumables.clear()
	_duel.selected_charms.clear()
	_duel.selected_skills.clear()
	_duel.growth.perk_ids.clear()
	_duel._confirm_loadout()
	await get_tree().process_frame
