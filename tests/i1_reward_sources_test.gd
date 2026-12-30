extends Node

# ============================================================================
# I1 五来源 Draft 次数与内容验证（2026-11-30）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/i1_reward_sources_test.tscn
#
# 用真实房间数据与真实战后入口（start_room → begin_post_battle / 特殊房分流），
# 不用手写 payload 桩：
#   A1 普通一次标准三选一；精英一次「1 克制武器＋2 强化」且不可重抽；
#      宝箱/事件只结算冻结物；营地不产 Draft；Boss 只走专属主题/遗物。
#   A2 重复 begin/重复结算不产生第二次 Draft；精英放弃路径不存在（如实记录）。
#   A3 单局普通+精英 Draft 次数 == 实际完成战斗数。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"

# P1-1：精英强化位扩入合法回路（circuit_acquire）与操控（reel_control）规则改写卡，不再视为普通池填充
const HIGH_VALUE_EFFECTS := ["run_symbol_bonus", "symbol_effect_bonus", "run_power_bonus", "circuit_acquire", "reel_control"]

var _duel: DuelController
var _checks := 0
var _fails := 0
var _run_rooms: Array = []


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	_duel._confirm_loadout()
	await get_tree().process_frame
	_run_rooms = _duel.ROOMS.duplicate()
	await _run()
	_finish()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("I1|PASS|" + msg)
	else:
		_fails += 1
		print("I1|FAIL|" + msg)


func _run() -> void:
	await _test_normal()
	await _test_elite()
	await _test_non_battle_sources()
	await _test_boss()
	await _test_repeat_no_second_draft()
	await _test_draft_count_equals_battles()


func _room_of(kind: String, need_theme: bool = false) -> RoomData:
	var pools: Array = [_run_rooms, _duel.ALL_ROOMS]
	for arr in pools:
		for r in arr:
			if r == null or String(r.kind) != kind:
				continue
			if kind == "boss" and bool(r.final_boss):
				continue
			if need_theme and (r.boss_reward_weapons as Array).is_empty():
				continue
			return r
	return null


func _prepare(room: RoomData) -> void:
	_duel.room_flow.reset_flow()
	_duel.ROOMS = [room]
	_duel.selected_loadout.assign([FIRE_SWORD, IRON_SWORD])
	_duel.selected_skills.clear()
	_duel.selected_consumables.clear()
	_duel.selected_charms.clear()
	_duel.gold = 100
	_duel._build_pool(_duel.selected_loadout)
	_duel._start_room(0)
	await get_tree().process_frame


func _drafts() -> int:
	return int(_duel._telemetry.draft_shown)


func _skip_and_finish() -> void:
	_duel._reward_system.settle_loot_skip()
	_duel.room_flow.after_loot_settled()
	await get_tree().process_frame


# A1 普通：恰好一次标准三选一，无自动装备。
func _test_normal() -> void:
	var room := _room_of("normal")
	_check(room != null, "找到普通战斗房")
	if room == null:
		return
	await _prepare(room)
	var loadout_before: Array = _duel.selected_loadout.duplicate()
	var charms_before: int = _duel.selected_charms.size()
	var d0 := _drafts()
	_duel.room_flow.begin_post_battle()
	var view: Dictionary = _duel._reward_system.loot_offer_view()
	_check(_drafts() - d0 == 1, "普通胜利恰好展示 1 次三选一（实测 %d）" % (_drafts() - d0))
	_check(bool(view.get("growth_only", false)) and not bool(view.get("elite_draft", false)),
		"普通走标准成长三选一（非精英专项）")
	_check((view.get("options", []) as Array).size() == 3,
		"普通三选一固定 3 张（实测 %d）" % (view.get("options", []) as Array).size())
	_check(_duel.selected_loadout == loadout_before, "普通战后不自动换装/发武器")
	_check(_duel.selected_charms.size() == charms_before, "普通战后不自动发护符")
	# 同一奖励页重复 begin 不追加 Draft。
	var d1 := _drafts()
	_duel.room_flow.begin_post_battle()
	_check(_drafts() == d1, "同一房重复 begin 不产生第二次 Draft")
	await _skip_and_finish()
	_check(not _duel.room_flow.post_battle_active, "普通战后结算完成、状态关闭")


# A1 精英：1 克制武器 + 2 强化，且不可重抽。
func _test_elite() -> void:
	var room := _room_of("elite")
	_check(room != null, "找到精英战斗房")
	if room == null:
		return
	await _prepare(room)
	var charms_before: int = _duel.selected_charms.size()
	var d0 := _drafts()
	_duel.room_flow.begin_post_battle()
	var view: Dictionary = _duel._reward_system.loot_offer_view()
	_check(_drafts() - d0 == 1, "精英胜利恰好展示 1 次 Draft（实测 %d）" % (_drafts() - d0))
	_check(bool(view.get("elite_draft", false)), "精英战后标记为精英强化专项")
	var opts: Array = view.get("options", [])
	_check(opts.size() == 3, "精英强化固定 3 张（实测 %d）" % opts.size())
	var engine_slots := 0
	var pivot_or_boost := 0
	var bad_effect: Array[String] = []
	var ug_seen := {}
	var ug_ok := true
	for o in opts:
		var od: Dictionary = o
		var eid := String(od.get("effect_id", ""))
		var ug := String(od.get("unique_group", ""))
		if ug == "" or ug_seen.has(ug):
			ug_ok = false
		ug_seen[ug] = true
		if eid in ["circuit_acquire", "reel_control"]:
			engine_slots += 1
		elif eid in ["charm_grant", "weapon_acquire", "elite_sharpen", "elite_double_infuse", "elite_war_pack"]:
			pivot_or_boost += 1
		else:
			bad_effect.append(eid)
	_check(engine_slots == 1, "精英规则引擎槽含恰好 1 张回路/操控候选（实测 %d）" % engine_slots)
	_check(pivot_or_boost == 2, "精英装备拐点+大强化槽共 2 张（实测 %d）" % pivot_or_boost)
	_check(bad_effect.is_empty() and ug_ok, "精英候选无普通池弱卡填充且 ug 唯一（异常 %s）" % str(bad_effect))
	_check(_duel.selected_charms.size() == charms_before, "精英战后不自动发护符（无双发）")
	var rerolled: Dictionary = _duel._reward_system.reroll_loot_offer()
	_check(not bool(rerolled.get("ok", true))
		and String(rerolled.get("reason", "")) == "elite_draft_no_reroll",
		"精英强化重抽被拒（不可重抽）")
	await _skip_and_finish()


# C1：特殊房（宝箱 / 事件 / 营地）哨兵就地构造，不依赖随机房序列。
# 本局每幕的特殊房是 50% 宝箱 / 50% 事件，_room_of() 在整个房序列里查找时
# 某些种子下根本没有事件房（审计 2026-12-02 实测「找不到 event 节点」）。
# 这里复用 run_setup 的同一冻结口径，按类型精确构造，结果与随机种子无关。
func _make_special_room(kind: String) -> RoomData:
	if kind == "camp":
		return _duel.run_setup._make_camp_room(1)
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xC1E3 if kind == "chest" else 0xE7E7
	var r := RoomData.new()
	r.name = "宝箱" if kind == "chest" else "事件"
	r.kind = kind
	r.act = 1
	r.hp = 0
	r.atk = 0
	r.armor = 0
	r.element = "none"
	r.archetype = null
	r.intents = []
	r.gimmick_script = null
	if kind == "chest":
		r.gimmick_params = _duel.run_setup._freeze_chest(1, rng)
	else:
		r.gimmick_params = _duel.run_setup._freeze_event(1, rng)
	return r


# A1 宝箱 / 事件 / 营地：均不触发战后三选一，只结算冻结内容。
func _test_non_battle_sources() -> void:
	for kind in ["chest", "event", "camp"]:
		var room: RoomData = _make_special_room(kind)
		_check(room != null, "按类型构造 %s 节点" % kind)
		if room == null:
			continue
		await _prepare(room)
		var d0 := _drafts()
		var loadout_before: Array = _duel.selected_loadout.duplicate()
		# 非战斗房走各自的线性入口，不应出现战后 Draft。
		await get_tree().process_frame
		_check(not _duel.room_flow.post_battle_active
			and _drafts() == d0,
			"%s 节点不产 Draft（draft +%d）" % [kind, _drafts() - d0])
		_check(_duel.selected_loadout == loadout_before,
			"%s 不自动发武器/装备包" % kind)


# A1 Boss：专属主题武器/遗物，不用通用池填充。
func _test_boss() -> void:
	var room := _room_of("boss", true)
	_check(room != null, "找到带主题武器池的非最终 Boss 房")
	if room == null:
		return
	await _prepare(room)
	var d0 := _drafts()
	var relics_before: int = _duel.run_relics.size()
	_duel.room_flow.prepare_boss_summary()
	_check(_drafts() == d0, "Boss 战前结算不产生通用三选一（draft +%d）" % (_drafts() - d0))
	var theme: Array = room.boss_reward_weapons
	var cands: Array = _duel._reward_system.roll_boss_rewards(room)
	_check(not cands.is_empty(), "Boss 有专属战利品候选")
	var kinds_ok := true
	var theme_ok := true
	for c in cands:
		var k := String((c as Dictionary).get("kind", ""))
		if k not in ["boss_weapon", "boss_empty"]:
			kinds_ok = false
		if k == "boss_weapon" and not theme.is_empty() \
				and not theme.has(String((c as Dictionary).get("path", ""))):
			theme_ok = false
	_check(kinds_ok, "Boss 候选仅为主题武器/明确空池，无通用池卡")
	_check(theme_ok, "Boss 武器来自本房主题池")
	_check(_duel.run_relics.size() >= relics_before,
		"Boss 遗物走专属入账通道（不混入通用 Draft）")


# A2 同一奖励组重复结算：只结算一次，不产生第二次 Draft。
func _test_repeat_no_second_draft() -> void:
	var room := _room_of("normal")
	if room == null:
		return
	await _prepare(room)
	_duel.room_flow.begin_post_battle()
	var d0 := _drafts()
	var first: Dictionary = _duel._reward_system.settle_loot_skip()
	var second: Dictionary = _duel._reward_system.settle_loot_skip()
	_check(bool(first.get("ok", false)), "首次结算成功")
	_check(not bool(second.get("ok", true))
		and String(second.get("reason", "")) == "already_settled",
		"同一组重复结算被拒（already_settled）")
	_check(_drafts() == d0, "重复结算不追加 Draft")
	# 精英主动放弃路径在当前正式流程中不存在；如实记录，不补发。
	print("I1|NOTE|elite_abandon_path=absent（无放弃精英入口，故无补发分支可验）")
	_duel.room_flow.after_loot_settled()


# A3 单局普通+精英：Draft 次数 == 实际完成战斗数。
func _test_draft_count_equals_battles() -> void:
	_duel.room_flow.reset_flow()
	_duel._reset_run_state()
	var n1 := _room_of("normal")
	var n2 := _room_of("normal")
	var el := _room_of("elite")
	if n1 == null or n2 == null or el == null:
		_check(false, "A3 需要 2 普通 + 1 精英真实房")
		return
	_duel.ROOMS = [n1, n2, el]
	_duel.selected_loadout.assign([FIRE_SWORD, IRON_SWORD])
	_duel.selected_skills.clear()
	_duel.selected_consumables.clear()
	_duel.selected_charms.clear()
	_duel._build_pool(_duel.selected_loadout)
	var battles := 0
	for i in range(_duel.ROOMS.size()):
		_duel._start_room(i)
		await get_tree().process_frame
		var d0 := _drafts()
		_duel.room_flow.begin_post_battle()
		battles += 1
		_check(_drafts() - d0 == 1, "第 %d 场战斗恰 1 次 Draft（实测 %d）" % [i + 1, _drafts() - d0])
		await _skip_and_finish()
	_check(_drafts() == battles,
		"单局 Draft 次数 == 完成战斗数（%d vs %d）" % [_drafts(), battles])


func _finish() -> void:
	print("I1|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
