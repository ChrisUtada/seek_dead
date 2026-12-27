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
#   R1–R6 单槽：空槽直接装备 / 第二件二选一 / 保留 / 替换 / 存档恢复 / 旧档多遗物规范化
# ============================================================================

const BOSS_ROOM := "深渊监视者"
const RELIC := "res://resources/charms/abyss_gaze_relic.tres"
const RELIC_NEW := "res://resources/charms/stone_shard_relic.tres"
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")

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
	_check(is_equal_approx(float(_duel.charm_pierce_chance), 0.0),
		"B4-4 仪式前被动未生效（pierce_pct=%d）" % int(round(float(_duel.charm_pierce_chance) * 100.0)))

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
	_check(is_equal_approx(float(_duel.charm_pierce_chance), 0.0),
		"B4-4 展示后被动仍未生效（pierce_pct=%d）" % int(round(float(_duel.charm_pierce_chance) * 100.0)))

	# 点「佩戴」→ 生产路径结算。
	_duel.hud._on_special_action(0)
	_check(_duel.run_relics.size() == 1 and _duel.run_relics.has(RELIC),
		"B4-1 确认后含且只含一个（实测 %s）" % str(_duel.run_relics))
	_check(_duel.hud._special_dialog != null and not _duel.hud._special_dialog.visible,
		"B4-1 确认后弹层关闭")
	_check(_duel.hud.reward_screen.visible, "A1-1 佩戴后战利品屏可见")
	_check(bool(_duel.reward_is_boss), "A1-2 佩戴后战利品屏为 BOSS 模式")
	_duel._apply_charms()
	_check(is_equal_approx(float(_duel.charm_pierce_chance), 0.35),
		"B4-4 确认后被动生效（pierce_pct=%d）" % int(round(float(_duel.charm_pierce_chance) * 100.0)))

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
	_check(is_equal_approx(float(_duel.charm_pierce_chance), 0.0), "B4-2 复位后被动归零（实测 %d）" % int(round(float(_duel.charm_pierce_chance) * 100.0)))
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

	# ---- 2026-12-13：遗物单槽 + 二选一 ----
	# 当前 run_relics=[RELIC]（深渊凝视：armor_pierce 0.35）。
	_duel.hud.hide_special_room()
	_duel.pending_boss_relic = ""
	_duel.run_relics.assign([RELIC])
	_duel._apply_charms()
	_check(_duel.run_relics.size() == 1 and is_equal_approx(float(_duel.charm_pierce_chance), 0.35),
		"R1 空槽首件直接装备且生效（size=%d pierce_pct=%d）" % [_duel.run_relics.size(), int(round(float(_duel.charm_pierce_chance) * 100.0))])
	# 第二件：触发二选一；选择前不生效、不进 run_relics。
	_check(not _grant_path(RELIC_NEW), "R2 第二件不入 run_relics（返回 false）")
	_check(String(_duel.pending_boss_relic) == RELIC_NEW, "R2 第二件进入 pending")
	_check(_duel.run_relics.size() == 1 and String(_duel.run_relics[0]) == RELIC,
		"R2 二选一前 run_relics 不变（%s）" % str(_duel.run_relics))
	_check(_duel.meta["owned_charms"].has(RELIC_NEW), "R2 新遗物先写跨局图鉴")
	_check(_duel.hud._special_dialog != null and _duel.hud._special_dialog.visible,
		"R2 二选一弹层已展示")
	var choice_row: Control = _duel.hud._special_vbox.get_node_or_null("BossRelicChoiceRow")
	_check(choice_row != null and choice_row.get_child_count() == 2, "R2 两张卡（保留/替换）")
	if choice_row != null and choice_row.get_child_count() == 2:
		_check(not (choice_row.get_child(0) as Button).has_focus()
			and not (choice_row.get_child(1) as Button).has_focus(),
			"R2 二选一无默认焦点")
	_check(is_equal_approx(float(_duel.charm_pierce_chance), 0.35) and float(_duel.charm_thorns) == 0.0,
		"R2 选择前只生效旧遗物（pierce_pct=%d thorns=%.2f）" % [int(round(float(_duel.charm_pierce_chance) * 100.0)), float(_duel.charm_thorns)])

	# 选保留：旧仍生效，新只进图鉴（数字键 1 亦可）。
	_duel.hud._unhandled_input(_key(KEY_1))
	_check(String(_duel.pending_boss_relic) == "", "R3 保留后清 pending")
	_check(_duel.run_relics.size() == 1 and String(_duel.run_relics[0]) == RELIC,
		"R3 保留后 run_relics 仍是旧（%s）" % str(_duel.run_relics))
	_check(not _duel.hud._special_dialog.visible, "R3 保留后弹层关闭")
	_duel._apply_charms()
	_check(is_equal_approx(float(_duel.charm_pierce_chance), 0.35) and float(_duel.charm_thorns) == 0.0,
		"R3 保留后只有旧遗物生效（pierce_pct=%d thorns=%.2f）" % [int(round(float(_duel.charm_pierce_chance) * 100.0)), float(_duel.charm_thorns)])

	# 再次触发并选替换：只剩新遗物，旧不返还（数字键 2）。
	_check(not _grant_path(RELIC_NEW), "R4 再次触发二选一")
	_duel.hud._unhandled_input(_key(KEY_2))
	_check(String(_duel.pending_boss_relic) == "", "R4 替换后清 pending")
	_check(_duel.run_relics.size() == 1 and String(_duel.run_relics[0]) == RELIC_NEW,
		"R4 替换后 run_relics 只有新（%s）" % str(_duel.run_relics))
	_check(not _duel.run_relics.has(RELIC), "R4 旧遗物不返还")
	_check(float(_duel.charm_thorns) == 0.2 and is_equal_approx(float(_duel.charm_pierce_chance), 0.0),
		"R4 效果只来自新遗物（thorns=%.2f pierce_pct=%d）" % [float(_duel.charm_thorns), int(round(float(_duel.charm_pierce_chance) * 100.0))])

	# 存档/读档：单槽 + pending 二选一都恢复，不自动替换。
	_duel.run_relics.assign([RELIC])
	_duel.pending_boss_relic = RELIC_NEW
	_duel._apply_charms()
	_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)), "R5 pending 二选一入档")
	_check(RUN_SAVE.load_run(_duel), "R5 pending 二选一读档")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(_duel.run_relics.size() == 1 and String(_duel.run_relics[0]) == RELIC,
		"R5 读档不自动替换（%s）" % str(_duel.run_relics))
	_check(String(_duel.pending_boss_relic) == RELIC_NEW, "R5 读档恢复 pending")
	_check(_duel.hud._special_dialog != null and _duel.hud._special_dialog.visible,
		"R5 读档恢复二选一")
	_duel.hud._on_boss_relic_choice_keep()
	_check(_duel.run_relics.size() == 1 and String(_duel.run_relics[0]) == RELIC,
		"R5 读档后选择仍可收口")

	# 旧档多遗物：只保留第一个，其余丢弃。
	_duel.pending_boss_relic = ""
	_duel.run_relics.assign([RELIC, RELIC_NEW])
	_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)), "R6 多遗物旧档写入")
	_check(RUN_SAVE.load_run(_duel), "R6 多遗物旧档读取")
	await get_tree().process_frame
	_check(_duel.run_relics.size() == 1 and String(_duel.run_relics[0]) == RELIC,
		"R6 旧档多遗物只保留第一个（%s）" % str(_duel.run_relics))
	_duel._apply_charms()
	_check(is_equal_approx(float(_duel.charm_pierce_chance), 0.35) and float(_duel.charm_thorns) == 0.0,
		"R6 旧档丢弃的遗物不生效（pierce_pct=%d thorns=%.2f）" % [int(round(float(_duel.charm_pierce_chance) * 100.0)), float(_duel.charm_thorns)])


func _grant_path(p: String) -> bool:
	var room := RoomData.new()
	room.boss_relic_path = p
	return _duel._reward_system.grant_boss_relic(room)


func _key(keycode: int) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = keycode
	e.pressed = true
	return e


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
