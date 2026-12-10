extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# T4.2 BOSS 仪式开启的端到端覆盖（2026-12-02）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/boss_ceremony_flow_test.tscn
#       跳过变体：追加 `-- --skip`（点「跳过（直接入账）」而不是「佩戴」）
#
# 与契约套件的分工：契约套件直接调 _show_reward_screen(true)；本套件保持
# relic_ceremony_enabled = true，走真实入口：进 BOSS 房 → 击杀收口 → 仪式层
# → 佩戴/跳过 → 战利品屏 → 选走一项 → 房间流继续。
#
#   A3-1 仪式期间：run_relics 为空、奖励未发（金币/候选/战利品屏都没有）
#   A3-2 确认后：run_relics == 1、reward_screen.visible、reward_is_boss == true
#   A3-3 选完后：奖励屏关闭、进入歇态可继续、遗物不重复入账
#   A3-4 仪式阶段 loot rng.state 前后不变（零 RNG）
# ============================================================================

var _checks := 0
var _fails := 0
var _duel
var _skip := false
var _tag := "佩戴"


func _ready() -> void:
	_skip = OS.get_cmdline_user_args().has("--skip")
	_tag = "跳过" if _skip else "佩戴"
	await _run()
	print("BOSSCEREMONYFLOW|RESULT %s (checks=%d fails=%d mode=%s)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails, _tag])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	if TestRooms.legacy_only("boss_ceremony_flow：断言线性 BOSS 房序列与清房推进；节点模式 BOSS 节点由 node_mode_flow/run_nodes 覆盖"):
		return
	await _boot()
	var idx := _find_boss_slot()
	_check(idx >= 0, "前置：当前房序列有非最终 BOSS 房")
	if idx < 0:
		return
	var room = _duel.ROOMS[idx]
	var relic := String(room.boss_relic_path)
	_check(relic != "", "前置：该 BOSS 带遗物（%s）" % relic)

	_duel.start_room_data(room, idx)
	await _frames(2)
	var gold0 := int(_duel.gold)
	var loot_state0 := int(_duel._reward_system._loot._rng.state)

	# 真实击杀收口（T0-4A 的唯一死亡路径）。
	_duel.enemy_hp = 0
	_duel.game_state = DuelController.FlowState.PLAYING
	await _duel.turn_flow._settle_kill_async("T4.2 端到端：击杀 BOSS")
	await _frames(3)

	# A3-1：仪式期间不结算。
	_check(_duel.hud._special_dialog != null and _duel.hud._special_dialog.visible,
		"A3-1 仪式层出现")
	_check(String(_duel.hud._special_kind) == "relic",
		"A3-1 走遗物仪式层（kind=%s）" % String(_duel.hud._special_kind))
	_check(_duel.run_relics.is_empty(), "A3-1 仪式期间 run_relics 为空（实测 %d）" % _duel.run_relics.size())
	_check(not _duel.hud.reward_screen.visible, "A3-1 仪式期间战利品屏未开")
	_check(int(_duel.gold) == gold0, "A3-1 仪式期间未发清房金币（%d→%d）" % [gold0, int(_duel.gold)])
	_check(_duel.reward_choices.is_empty(), "A3-1 仪式期间未生成奖励候选")
	_check(int(_duel._reward_system._loot._rng.state) == loot_state0,
		"A3-4 仪式阶段 loot rng.state 不变")

	# 佩戴 / 跳过 → 同一条 _boss_reward_open。
	if _skip:
		_duel.hud._on_special_cancel()
	else:
		_duel.hud._on_special_action(0)
	await _frames(3)

	# A3-2：确认后入账 + 战利品屏为 BOSS 模式。
	_check(_duel.run_relics.size() == 1 and _duel.run_relics.has(relic),
		"A3-2 %s 后 run_relics == 1（实测 %s）" % [_tag, str(_duel.run_relics)])
	_check(_duel.hud.reward_screen.visible, "A3-2 %s 后战利品屏可见" % _tag)
	_check(bool(_duel.reward_is_boss), "A3-2 %s 后 reward_is_boss == true" % _tag)
	_check(_duel.hud._special_dialog != null and not _duel.hud._special_dialog.visible,
		"A3-2 %s 后仪式层关闭" % _tag)
	_check(int(_duel.gold) > gold0, "A3-2 确认后才发清房金币（%d→%d）" % [gold0, int(_duel.gold)])
	_check(int(_duel._reward_system._loot._rng.state) != loot_state0,
		"A3-4 奖励在确认后才生成（loot rng 前进）")

	# A3-3：选走一项 → 房间流继续。
	var grid: GridContainer = _duel.hud.reward_screen.reward_grid
	_check(grid.get_child_count() > 0, "A3-3 战利品屏有可选奖励（%d）" % grid.get_child_count())
	if grid.get_child_count() > 0:
		var card: Button = grid.get_child(0) as Button
		_check(card != null, "A3-3 首张奖励是按钮")
		if card != null:
			card.pressed.emit()
	await _frames(4)

	_check(not _duel.hud.reward_screen.visible, "A3-3 选完后奖励屏关闭")
	_check(bool(_duel.in_interroom), "A3-3 选完后进入歇态可继续（in_interroom=true）")
	_check(_duel.run_relics.size() == 1, "A3-3 选完不重复发遗物（实测 %d）" % _duel.run_relics.size())
	_check(not _duel._reward_system.grant_boss_relic(_duel.current_room),
		"A3-3 重复 grant 仍被去重")


# 当前房序列里第一个「非最终 + 带遗物」的 BOSS 房。
func _find_boss_slot() -> int:
	for i in range(_duel.ROOMS.size()):
		if i >= _duel.ROOMS.size() - 1:
			break
		if _duel.ROOMS[i].kind == "boss" and String(_duel.ROOMS[i].boss_relic_path) != "":
			return i
	return -1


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
	# 武器槽留 1 把：首张 BOSS 武器奖励可直接入槽，不会转去替换弹层，
	# 从而让「选完 → 房间流继续」这一条链路可判定。
	if _duel.selected_loadout.size() > 1:
		var keep: Array[String] = [_duel.selected_loadout[0]]
		_duel.selected_loadout.assign(keep)
		_duel._build_pool(_duel.selected_loadout)
	await get_tree().process_frame


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame
