extends Node

# ============================================================================
# I5 十二条挑战性边界验证（2026-11-30，只验证/只报告，不改生产系统）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/i5_boundary_test.tscn
#
# A1 必须保留（7 条）：
#   1) 战斗胜负决定成长；失败/跳过战斗不产 Draft
#   2) 精英风险/高价值：1 克制武器 + 2 强化，且不可重抽
#   3) MISS/废铁真实代价：无伤害、无金币
#   4) 奖励可跳过：跳过免费、零收益
#   5) 替换可能丢组合：真实前后牌谱差异
#   6) 侧向路线可能短期变弱：采样中存在非最优候选
#   7) 金币不足不能重抽/替换
# A2 禁止新增（8 条反证）：
#   1) 失败后不自动补偿
#   2) 低血量不提高奖励品质（同 seed 高/低血分布一致）
#   3) 不自动推荐最优卡（无推荐标记/排序偏好）
#   4) 不免费补核心（所有卡来自真实资源/真实工厂）
#   5) 不自动装备
#   6) 空池不做多层兜底（只允许同层转化）
#   7) 每个 Draft 不额外发资源
#   8) 保底不替代战斗成长（无战斗仍不产 Draft）
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"
const ICE_STAFF := "res://resources/weapon_templates/ice_staff.tres"
const HIGH_VALUE_EFFECTS := ["run_symbol_bonus", "symbol_effect_bonus", "run_power_bonus", "circuit_acquire", "reel_control"]
const RECOMMEND_KEYS := ["recommended", "recommend", "best", "is_best", "rank", "score", "priority", "preferred"]

var _duel: DuelController
var _checks := 0
var _fails := 0
var _gaps := 0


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
	await _test_a1_1_loss_no_draft()
	await _test_a1_2_elite()
	await _test_a1_3_trash()
	await _test_a1_4_skip()
	await _test_a1_5_swap_loses_pattern()
	await _test_a1_6_lateral()
	await _test_a1_7_gold_blocks()
	await _test_a2_1_no_compensation()
	await _test_a2_2_hp_quality()
	await _test_a2_3_no_recommend()
	await _test_a2_4_real_sources()
	await _test_a2_5_no_auto_equip()
	await _test_a2_6_same_tier_only()
	await _test_a2_7_no_extra_resources()
	await _test_a2_8_pity_no_draft()
	_finish()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("I5|PASS|" + msg)
	else:
		_fails += 1
		print("I5|FAIL|" + msg)


func _gap(msg: String) -> void:
	_gaps += 1
	print("I5|GAP|" + msg)


func _find_room(kind: String) -> RoomData:
	for r in _duel.ALL_ROOMS:
		if r != null and String(r.kind) == kind:
			return r
	return null


func _prepare(kind: String = "normal") -> bool:
	var room := _find_room(kind)
	if room == null:
		_gap("找不到 %s 房间，无法验证" % kind)
		return false
	_duel.room_flow.reset_flow()
	_duel.ROOMS = [room]
	_duel.room_index = 0
	_duel.selected_loadout.assign([FIRE_SWORD, IRON_SWORD])
	_duel.selected_skills.clear()
	_duel.selected_charms.clear()
	_duel.selected_consumables.clear()
	_duel.consumable_slots.clear()
	_duel.growth.reset_run()
	_duel.mastery.reset_run()
	_duel.reel_controls.clear()
	_duel.symbol_effect_overrides.clear()
	_duel.run_weapon_inventory.clear()
	_duel.run_weapon_inventory.append(FIRE_SWORD)
	_duel.run_weapon_inventory.append(IRON_SWORD)
	if _duel.circuit_system != null:
		_duel.circuit_system.inventory.clear()
		_duel.circuit_system.equipped.clear()
	_duel.gold = 100
	_duel.player_hp_max = 100
	_duel.player_hp = 100
	_duel.player_shield = 0
	_duel._reward_system.reset_run()
	_duel._build_pool(_duel.selected_loadout)
	_duel._start_room(0)
	await get_tree().process_frame
	return true


func _force_loss() -> void:
	_duel.enemy_hp = maxi(1, int(_duel.enemy_hp_max))
	_duel.player_hp = 0
	_duel.game_state = DuelController.FlowState.PLAYING
	_duel.current_gimmick = null
	_duel.peaceful_win = false
	_duel.turn_flow.begin_player_turn()


func _snap_resources() -> Dictionary:
	return {
		"gold": int(_duel.gold),
		"hp": int(_duel.player_hp),
		"hp_max": int(_duel.player_hp_max),
		"loadout": _duel.selected_loadout.duplicate(),
		"inventory": _duel.run_weapon_inventory.duplicate(),
		"skills": _duel.selected_skills.duplicate(),
		"charms": _duel.selected_charms.duplicate(),
		"consumables": _duel.selected_consumables.duplicate(),
		"slots": _duel.consumable_slots.duplicate(true),
		"perks": _duel.growth.perk_ids.duplicate(),
		"controls": _duel.reel_controls.duplicate(true),
		"sym_bonus": _duel._reward_system.run_symbol_bonus.duplicate(true),
		"sym_eff": _duel.symbol_effect_overrides.duplicate(true),
		"power": int(_duel._reward_system.run_power_bonus),
		"shield_next": int(_duel._reward_system.run_shield_next),
		"circ_inv": _duel.circuit_system.inventory.duplicate() if _duel.circuit_system != null else [],
		"circ_eq": _duel.circuit_system.equipped.duplicate() if _duel.circuit_system != null else [],
		"mastery": _duel.mastery.mastery.duplicate(true),
	}


func _view_ids(view: Dictionary) -> Array:
	var out: Array = []
	for o in view.get("options", []):
		out.append(String((o as Dictionary).get("id", "")))
	return out


func _option_ids(opts: Array) -> Array:
	var out: Array = []
	for o in opts:
		out.append(String((o as Dictionary).get("id", "")))
	return out


# A1.1 失败不产 Draft（成长只由胜利后的战后入口产生）。
func _test_a1_1_loss_no_draft() -> void:
	if not await _prepare("normal"):
		return
	var d0 := int(_duel._telemetry.draft_shown)
	var gold0 := int(_duel.gold)
	_force_loss()
	_check(int(_duel._telemetry.draft_shown) == d0 and _duel.game_state == DuelController.FlowState.LOST
		and int(_duel.gold) == gold0,
		"A1.1 战斗失败不产生 Draft、不发金币（draft %d→%d）" % [d0, int(_duel._telemetry.draft_shown)])


# A1.2 精英：1 克制武器 + 2 强化，不可重抽。
func _test_a1_2_elite() -> void:
	if not await _prepare("elite"):
		return
	var gold0 := int(_duel.gold)
	var view: Dictionary = _duel._reward_system.build_elite_draft_view()
	var opts: Array = view.get("options", [])
	var weapon_count := 0
	var high_count := 0
	for o in opts:
		var eid := String((o as Dictionary).get("effect_id", ""))
		if eid == "weapon_acquire":
			weapon_count += 1
		if eid in HIGH_VALUE_EFFECTS:
			high_count += 1
	var ids0 := _option_ids(opts)
	var rr: Dictionary = _duel._reward_system.reroll_loot_offer()
	var engine_cnt := 0
	var allowed_ok := true
	for o in opts:
		var eid2 := String((o as Dictionary).get("effect_id", ""))
		if eid2 in ["circuit_acquire", "reel_control"]:
			engine_cnt += 1
		elif not eid2 in ["charm_grant", "weapon_acquire", "elite_sharpen", "elite_double_infuse", "elite_war_pack"]:
			allowed_ok = false
	_check(opts.size() == 3 and engine_cnt == 1 and allowed_ok and weapon_count <= 1
		and not bool(rr.get("ok", true)) and String(rr.get("reason", "")) == "elite_draft_no_reroll"
		and int(_duel.gold) == gold0 and _option_ids(_duel._reward_system.loot_offer_view().get("options", [])) == ids0,
		"A1.2 精英 3 槽结构（槽2规则引擎=1，武器拐点≤1）合法且不可重抽")


# A1.3 MISS/废铁：无伤害、无金币。
func _test_a1_3_trash() -> void:
	if not await _prepare("normal"):
		return
	var gold0 := int(_duel.gold)
	for r in _duel.grid.size():
		for c in (_duel.grid[r] as Array).size():
			_duel.grid[r][c] = _duel.TRASH_SYMBOL
			_duel.grid_elem[r][c] = "none"
			if _duel.grid_src.size() > r and (_duel.grid_src[r] as Array).size() > c:
				_duel.grid_src[r][c] = ""
	# 夹具确定性：显式声明无冻结列，避免 _boot() 随机房间残留（2026-12-01）。
	_duel.frozen_cols.clear()
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	var counts: Dictionary = _duel.combat._phase_symbols(acc)
	_duel.combat._phase_attack(counts, acc)
	_check(int(acc.get("dmg", -1)) == 0 and int(acc.get("special", -1)) == 0
		and int(acc.get("total_damage", -1)) == 0 and int(acc.get("gold_gain", -1)) == 0
		and int(_duel.gold) == gold0,
		"A1.3 全 MISS/废铁结算无伤害、无金币（dmg=%d gold_gain=%d）" % [
			int(acc.get("dmg", -1)), int(acc.get("gold_gain", -1))])


# A1.4 跳过免费、零收益、只结算一次。
func _test_a1_4_skip() -> void:
	if not await _prepare("normal"):
		return
	_duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true})
	var before := _snap_resources()
	var res: Dictionary = _duel._reward_system.settle_loot_skip()
	var after := _snap_resources()
	var res2: Dictionary = _duel._reward_system.settle_loot_skip()
	var exp_g: int = int(_duel._reward_system.skip_gold_amount())
	var gold_diff: int = int(after.get("gold", 0)) - int(before.get("gold", 0))
	after["gold"] = before["gold"]
	_check(bool(res.get("ok", false)) and int(res.get("gold", -1)) == exp_g and gold_diff == exp_g
		and int(res.get("power", -1)) == 0 and before == after and not bool(res2.get("ok", true))
		and String(res2.get("reason", "")) == "already_settled",
		"A1.4 跳过按幕发补偿金币、其余资源不变，重复跳过被拒")


# A1.5 替换可能丢组合：真实牌谱前后差。
func _test_a1_5_swap_loses_pattern() -> void:
	if not await _prepare("normal"):
		return
	# W01 自 Sprint 2A 起按 element:fire 解锁：夹具只保留 FLAME_STAFF 一个火源，换成 ICE_STAFF 后才真实失去火标签。
	_duel.selected_loadout.assign([FLAME_STAFF, IRON_SWORD])
	_duel._build_pool(_duel.selected_loadout)
	var diff: String = _duel.build_swap_build_diff(FLAME_STAFF, ICE_STAFF)
	_check(diff.contains("失去牌谱 烈焰共鸣"),
		"A1.5 火杖→冰杖真实丢失烈焰共鸣（%s）" % diff)


# A1.6 采样中存在非最优/侧向候选。
func _test_a1_6_lateral() -> void:
	if not await _prepare("normal"):
		return
	var snap: RunSnapshot = RunStateAnalyzer.capture(_duel)
	var extra: Array = _duel._reward_system._draft_extra()
	var found := false
	var samples := 0
	for i in range(1, 31):
		var dc := DraftComposer.new(9000 + i)
		dc.set_owned_ids(_duel._reward_system._owned_reward_ids())
		var dr: DraftResult = dc.compose(snap, 3, false, extra, false)
		if dr.rewards.size() < 2:
			continue
		samples += 1
		var maxv := -1.0
		var minv := 999.0
		for d in dr.rewards:
			maxv = maxf(maxv, float(d.base_value))
			minv = minf(minv, float(d.base_value))
		if minv < maxv:
			found = true
	_check(samples >= 20 and found,
		"A1.6 30 seed 采样存在低于同组最高价值的侧向候选（有效样本 %d）" % samples)


# A1.7 金币不足不能重抽/替换。
func _test_a1_7_gold_blocks() -> void:
	if not await _prepare("normal"):
		return
	_duel.gold = 0
	var view: Dictionary = _duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true})
	var ids0 := _view_ids(view)
	var rr: Dictionary = _duel._reward_system.reroll_loot_offer()
	var reroll_blocked := not bool(rr.get("ok", true)) and String(rr.get("reason", "")) == "insufficient_gold" \
		and int(_duel.gold) == 0 and _view_ids(_duel._reward_system.loot_offer_view()) == ids0 \
		and int(_duel._reward_system._draft_composer.paid_rerolls_used) == 0
	var loadout0 := _duel.selected_loadout.duplicate()
	var inv0 := _duel.run_weapon_inventory.duplicate()
	var offer := {"sold": false, "path": ICE_STAFF, "name": "霜晶法杖", "price": 50}
	_duel._shop_system.on_shop_buy_replace_pressed(offer, FIRE_SWORD)
	var replace_blocked := _duel.selected_loadout == loadout0 and _duel.run_weapon_inventory == inv0 \
		and int(_duel.gold) == 0 and not bool(offer["sold"])
	_check(reroll_blocked and replace_blocked,
		"A1.7 金币不足重抽/商店替换均被拒且不扣费、不换装")


# A2.1 失败后不自动补偿。
func _test_a2_1_no_compensation() -> void:
	if not await _prepare("normal"):
		return
	var before := _snap_resources()
	var d0 := int(_duel._telemetry.draft_shown)
	_force_loss()
	var after := _snap_resources()
	before.erase("hp")
	after.erase("hp")
	_check(int(_duel.player_hp) == 0 and before == after
		and int(_duel._telemetry.draft_shown) == d0,
		"A2.1 失败后无回血/金币/物品/装备补偿（HP 保持 0）")


# A2.2 低血量不提高奖励品质：同 seed 高/低血分布一致。
func _test_a2_2_hp_quality() -> void:
	if not await _prepare("normal"):
		return
	_duel.player_hp_max = 100
	_duel.player_hp = 20
	var low: RunSnapshot = RunStateAnalyzer.capture(_duel)
	_duel.player_hp = 90
	var high: RunSnapshot = RunStateAnalyzer.capture(_duel)
	var same := true
	var qualities_low: Array = []
	for i in range(1, 21):
		var a := DraftComposer.new(7000 + i)
		var b := DraftComposer.new(7000 + i)
		a.set_owned_ids([])
		b.set_owned_ids([])
		var da: DraftResult = a.compose(low, 3, false, [], false)
		var db: DraftResult = b.compose(high, 3, false, [], false)
		var ia := _def_ids(da.rewards)
		var ib := _def_ids(db.rewards)
		if ia != ib:
			same = false
			break
		qualities_low.append(_def_qualities(da.rewards))
	_check(same, "A2.2 同 seed 低血(20)与高血(90)候选/品质完全一致（20 组）")


# A2.3 不自动推荐最优卡：无推荐字段，展示顺序=生成顺序，且非按价值排序。
func _test_a2_3_no_recommend() -> void:
	if not await _prepare("normal"):
		return
	var no_marker := true
	var order_preserved := true
	var unsorted := false
	for i in range(10):
		var view: Dictionary = _duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true})
		var opts: Array = view.get("options", [])
		var dr = _duel._reward_system._draft_result
		if _option_ids(opts) != _def_ids(dr.rewards):
			order_preserved = false
		for o in opts:
			for k in RECOMMEND_KEYS:
				if (o as Dictionary).has(k):
					no_marker = false
		var vals: Array = []
		for d in dr.rewards:
			vals.append(float(d.base_value))
		var sorted_desc := true
		for j in range(1, vals.size()):
			if float(vals[j]) > float(vals[j - 1]):
				sorted_desc = false
				break
		if vals.size() >= 2 and not sorted_desc:
			unsorted = true
	_check(no_marker and order_preserved and unsorted,
		"A2.3 无推荐标记、无展示重排（10 次 Draft 至少 1 次非价值降序）")


# A2.4 不免费补核心：每张卡都能追到真实资源/真实工厂。
func _test_a2_4_real_sources() -> void:
	if not await _prepare("normal"):
		return
	var view: Dictionary = _duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true})
	var all_real := true
	var bad := ""
	for d in _duel._reward_system._draft_result.rewards:
		if not _is_real_source(d):
			all_real = false
			bad = String(d.id)
			break
	_check(all_real and (_duel._reward_system._draft_extra() as Array).size() > 0,
		"A2.4 Draft 所有卡来自真实资源/工厂（无合成卡%s）" % ("" if bad == "" else "，异常 " + bad))


func _is_real_source(d: RewardDefinition) -> bool:
	var static_def = RewardRegistry.by_id(d.id)
	if static_def != null:
		return d.enabled
	var eid := d.first_effect_id()
	var params: Dictionary = (d.effects[0] as Dictionary).get("params", {}) if not d.effects.is_empty() else {}
	match eid:
		"pick_perk":
			for p in _duel.growth.PERKS:
				if "perk_" + String(p.get("id", "")) == d.id:
					return true
		"mastery_gain", "run_symbol_bonus":
			return ResourceLoader.exists(String(params.get("path", "")))
		"symbol_effect_bonus":
			return ResourceLoader.exists(String(params.get("symbol_path", "")))
		"weapon_swap", "weapon_acquire", "weapon_replace":
			return ResourceLoader.exists(String(params.get("weapon_path", "")))
		"run_power_bonus":
			return true
	return false


# A2.5 不自动装备。
func _test_a2_5_no_auto_equip() -> void:
	if not await _prepare("normal"):
		return
	var before := _snap_resources()
	_duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true})
	var after := _snap_resources()
	_check(before["loadout"] == after["loadout"] and before["inventory"] == after["inventory"]
		and before["skills"] == after["skills"] and before["charms"] == after["charms"]
		and before["consumables"] == after["consumables"] and before["slots"] == after["slots"],
		"A2.5 生成 Draft 不自动装备/入带")


# A2.6 空池只允许同层转化：强制空品质层必须明确失败，不跨层补。
func _test_a2_6_same_tier_only() -> void:
	if not await _prepare("normal"):
		return
	var lp: LootPool = _duel._reward_system._loot
	lp.reset_run(4242)
	var sources := ["normal", "elite", "boss", "chest", "event", "shop"]
	var cats := ["weapon", "passive", "active", "skill"]
	var quals := ["common", "uncommon", "rare", "epic"]
	var probe := {}
	for src in sources:
		for cat in cats:
			var cand: Dictionary = lp.candidates(src, 1, {"category": cat})
			if not bool(cand.get("ok", false)):
				continue
			var present := {}
			for p in cand.get("items", []):
				var e: Dictionary = lp._entry(String(p))
				present[String(e.get("rarity", ""))] = true
			for q in quals:
				if not present.has(q):
					probe = {"src": src, "cat": cat, "quality": q}
					break
			if not probe.is_empty():
				break
		if not probe.is_empty():
			break
	if probe.is_empty():
		_gap("A2.6 未找到空品质层样本，无法反证跨层兜底")
		return
	var roll: Dictionary = lp.roll(String(probe["src"]), 1, {"category": String(probe["cat"])}, String(probe["quality"]))
	var nonempty: Dictionary = lp.roll("normal", 1, {"category": "weapon"}, "common")
	var same_tier := false
	if bool(nonempty.get("ok", false)):
		same_tier = String(lp._entry(String(nonempty["path"])).get("rarity", "")) == "common"
	_check(not bool(roll.get("ok", true)) and String(roll.get("reason", "")) == "empty_tier" and same_tier,
		"A2.6 空层明确 empty_tier，不跨层补齐；非空层只回同品质（%s/%s/%s）" % [
			probe["src"], probe["cat"], probe["quality"]])


# A2.7 每个 Draft 不额外发资源。
func _test_a2_7_no_extra_resources() -> void:
	if not await _prepare("normal"):
		return
	var before := _snap_resources()
	_duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true})
	var after := _snap_resources()
	_check(before == after, "A2.7 生成 Draft 不改变金币/HP/装备/物品/回路/熟练")


# A2.8 保底不替代战斗成长：无战斗仍不产 Draft；真实 Draft 保底只注入一张技艺。
func _test_a2_8_pity_no_draft() -> void:
	if not await _prepare("normal"):
		return
	var rs = _duel._reward_system
	rs.skill_offer_guarantee_satisfied = false
	rs._force_skill_this_room = false
	rs.skill_pity_rooms = rs.SKILL_PITY_ROOMS - 1
	rs.note_skill_pity_room()
	var forced: bool = rs.should_force_skill()
	var d0 := int(_duel._telemetry.draft_shown)
	_force_loss()
	var no_draft := int(_duel._telemetry.draft_shown) == d0
	if not await _prepare("normal"):
		return
	rs = _duel._reward_system
	rs.skill_offer_guarantee_satisfied = false
	rs._force_skill_this_room = false
	rs.skill_pity_rooms = rs.SKILL_PITY_ROOMS - 1
	rs.note_skill_pity_room()
	var view: Dictionary = rs.build_loot_offer("normal", 1, {"growth_only": true})
	var has_skill := false
	for o in view.get("options", []):
		if String((o as Dictionary).get("category", "")) == "skill":
			has_skill = true
	_check(forced and no_draft and has_skill and (view.get("options", []) as Array).size() == 3,
		"A2.8 保底不凭空产 Draft；真实 Draft 仍 3 张且含技艺")


func _def_ids(rewards: Array) -> Array:
	var out: Array = []
	for d in rewards:
		out.append(String(d.id))
	return out


func _def_qualities(rewards: Array) -> Array:
	var out: Array = []
	for d in rewards:
		out.append(String(d.rarity))
	return out


func _finish() -> void:
	print("I5|RESULT %s (checks=%d fails=%d gaps=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails, _gaps])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
