extends Node

# ============================================================================
# I7 收口审计（2026-11-30，只验证/只报告；发现缺陷记 GAP，不改生产系统）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/i7_full_flow_test.tscn
#
# C1 每场合法战斗恰好 1 次 Draft；特殊房不额外产 Draft（I1 证据复用）
# C2 无重复/无皮肤/无非法卡；空池只同层转化
# C3 品质/候选/数值/替换对象冻结；重抽保持品质层（I3 证据复用）
# C4 跳过免费零收益；无补偿/无自动推荐/无自动装备（I5 证据复用）
# C5 卡面解释下一次 SPIN 的真实变化（数值来自真实 params）
# C6 五类满槽：武器 2 / 技能 / 回路 2 / 护符 / 消耗品；重复点击/重进不重复
# C7 玩家仍承担战斗风险、资源约束、换装代价
# C8 老档六改造技能 + 回路加载续跑；冻结表再生成零差异；导出预设检查
# ============================================================================

const TABLE_EXPORT := preload("res://scripts/dev/candidate_table_export.gd")
const TABLE_HEADER := preload("res://tests/tools/candidate_table_header.gd")
const TestRooms := preload("res://tests/helpers/test_rooms.gd")
const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const ICE_STAFF := "res://resources/weapon_templates/ice_staff.tres"
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"
const SIX_CONTROL := [
	"res://resources/skills/chill.tres",
	"res://resources/skills/ignite.tres",
	"res://resources/skills/blight.tres",
	"res://resources/skills/ember.tres",
	"res://resources/skills/holy_sear.tres",
	"res://resources/skills/shadow_curse.tres",
]

var _duel: DuelController
var _checks := 0
var _fails := 0
var _gaps := 0
var _run_rooms: Array = []


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = await _boot()
	if _duel == null:
		_check(false, "战斗场景可实例化")
		_finish()
		return
	_duel._confirm_loadout()
	_duel.hud.relic_ceremony_enabled = false   # T4.1：自动化整跑跳过佩戴仪式确认层（纯表现）
	await get_tree().process_frame
	_run_rooms = _duel.ROOMS.duplicate()
	if _duel.reel_system != null:
		_duel.reel_system._timer.stop()
	await _test_c1_draft_count()
	await _test_c2_no_duplicates()
	await _test_c3_freeze()
	await _test_c4_skip()
	await _test_c5_card_impact()
	await _test_c6_weapon_slot()
	await _test_c6_skill_slot()
	await _test_c6_circuit_slot()
	await _test_c6_charm_slot()
	await _test_c6_consumable_slot()
	await _test_c7_combined()
	await _test_c8_old_save_and_continue()
	await _test_c8_terminal_pipeline()
	_test_c8_freeze_zero_diff()
	_test_c8_export_presets()
	_finish()


func _boot() -> DuelController:
	var duel: DuelController = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.demo_config.enabled = false
	if duel.reel_system != null:
		duel.reel_system._timer.stop()
	return duel


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("I7|PASS|" + msg)
	else:
		_fails += 1
		print("I7|FAIL|" + msg)


func _gap(msg: String) -> void:
	_gaps += 1
	print("I7|GAP|" + msg)


func _find_room(kind: String) -> RoomData:
	for arr in [_run_rooms, _duel.ALL_ROOMS]:
		for r in arr:
			if r != null and String(r.kind) == kind:
				return r
	# 节点模式：宝箱/事件/营地是内存哨兵，不在固定跑局里；合成一间供 C1 取样本。
	if kind in ["chest", "event", "camp"]:
		return TestRooms.sentinel(kind)
	return null


func _prepare(kind: String = "normal") -> bool:
	var room := _find_room(kind)
	if room == null:
		_gap("找不到 %s 房间" % kind)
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
	# 合成特殊房会打开宝箱/事件/营地弹层；进下一间前先收起，避免跨样本遮挡。
	_duel.hud.hide_special_room()
	_duel.hud.hide_linear_camp()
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


func _first_scan(dir: String, count: int) -> Array:
	var out: Array = []
	for p in ResourceScan.scan_paths(dir):
		if out.size() >= count:
			break
		out.append(String(p))
	return out


# C1 每场战斗恰好 1 次；重复 begin 不追加；宝箱/事件不产 Draft。
func _test_c1_draft_count() -> void:
	if not await _prepare("normal"):
		return
	var d0 := int(_duel._telemetry.draft_shown)
	_duel.room_flow.begin_post_battle()
	var one := int(_duel._telemetry.draft_shown) - d0 == 1
	_duel.room_flow.begin_post_battle()
	var repeat := int(_duel._telemetry.draft_shown) - d0 == 1
	var special_ok := true
	var tested_special := 0
	for kind in ["chest", "event", "camp"]:
		if _find_room(kind) == null:
			continue
		if not await _prepare(kind):
			special_ok = false
			continue
		tested_special += 1
		var d1 := int(_duel._telemetry.draft_shown)
		await get_tree().process_frame
		if int(_duel._telemetry.draft_shown) != d1 or _duel.room_flow.post_battle_active:
			special_ok = false
	if tested_special == 0:
		_gap("C1 当前固定跑局无特殊房样本（I1 已覆盖宝箱/事件/营地）")
	_check(one and repeat and special_ok and tested_special > 0,
		"C1 合法战斗恰 1 次 Draft；重复 begin/特殊房不追加（I1 复用，特殊房 %d）" % tested_special)


# C2 同组无重复/无皮肤/无非法卡；空池只同层。
func _test_c2_no_duplicates() -> void:
	if not await _prepare("normal"):
		return
	var clean := true
	var detail := ""
	for i in range(20):
		var view: Dictionary = _duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true})
		var ids := {}
		var paths := {}
		for o in view.get("options", []):
			var d: Dictionary = o
			var id := String(d.get("id", ""))
			if id == "" or ids.has(id):
				clean = false
				detail = "重复/空 id " + id
			ids[id] = true
			if String(d.get("title", "")) == "" or String(d.get("category", "")) == "" \
					or String(d.get("effect_id", "")) == "" \
					or not ["common", "uncommon", "rare", "epic"].has(String(d.get("quality", ""))):
				clean = false
				detail = "字段缺失 " + id
			var wp := String(d.get("path", ""))
			if wp != "":
				if paths.has(wp):
					clean = false
					detail = "同组重复武器路径 " + wp
				paths[wp] = true
		if (view.get("options", []) as Array).size() > 3:
			clean = false
			detail = "超过 3 张"
	var lp: LootPool = _duel._reward_system._loot
	lp.reset_run(5150)
	var empty_ok := false
	for src in ["normal", "elite", "boss", "chest", "event", "shop"]:
		for cat in ["weapon", "passive", "active", "skill"]:
			var cand: Dictionary = lp.candidates(src, 1, {"category": cat})
			if not bool(cand.get("ok", false)):
				continue
			var present := {}
			for p in cand.get("items", []):
				present[String(lp._entry(String(p)).get("rarity", ""))] = true
			for q in ["common", "uncommon", "rare", "epic"]:
				if not present.has(q):
					var rr: Dictionary = lp.roll(src, 1, {"category": cat}, q)
					empty_ok = not bool(rr.get("ok", true)) and String(rr.get("reason", "")) == "empty_tier"
					break
			if empty_ok:
				break
		if empty_ok:
			break
	_check(clean and empty_ok, "C2 20 组 Draft 无重复/皮肤/非法卡；空池 only 同层（%s）" % detail)


# C3 预检冻结 plan；重抽保持品质层；满槽替换对象真实。
func _test_c3_freeze() -> void:
	if not await _prepare("normal"):
		return
	var v: Dictionary = _duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true})
	var def = _duel._reward_system._draft_result.rewards[0]
	var pf: Dictionary = _duel._reward_system._draft_resolver.preflight(def)
	var plan_before := JSON.stringify(pf.get("plan", []))
	if not (def.effects as Array).is_empty():
		var live_params: Dictionary = (def.effects[0] as Dictionary).get("params", {})
		live_params["__mutated__"] = 1
	var frozen := JSON.stringify(pf.get("plan", [])) == plan_before and bool(pf.get("ok", false))
	# 旧路径品质层冻结（I3 B1/B9 复用）
	var legacy: Dictionary = _duel._reward_system.build_loot_offer("normal", 1, {})
	var q0 := String(legacy.get("quality", ""))
	var rr: Dictionary = _duel._reward_system.reroll_loot_offer()
	var quality_kept := q0 != "" and String(_duel._reward_system.loot_offer_view().get("quality", "")) == q0
	# 满武器槽：替换对象 = 当前两把
	var wdefs: Array = _duel._reward_system._make_weapon_defs()
	var target_ok := false
	if not wdefs.is_empty():
		var opt: Dictionary = RewardPresentation.definition_to_option(wdefs[0], _duel)
		var t: Dictionary = opt.get("replace_target", {})
		var cands: Array = t.get("candidates", [])
		target_ok = bool(opt.get("needs_replace", false)) and cands.size() == 2 \
			and String((cands[0] as Dictionary).get("path", "")) == FIRE_SWORD
	_check(frozen and quality_kept and target_ok,
		"C3 预检 plan 深拷贝冻结；重抽保持品质层（%s）；替换对象真实" % q0)


# C4 跳过免费零收益；无补偿/推荐/自动装备。
func _test_c4_skip() -> void:
	if not await _prepare("normal"):
		return
	_duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true})
	var before := _snap_min()
	var res: Dictionary = _duel._reward_system.settle_loot_skip()
	var after := _snap_min()
	var exp_gold: int = [6, 10, 15][clampi(int(_duel.current_act), 1, 3) - 1]
	var gold_delta: int = int(after["gold"]) - int(before["gold"])
	after["gold"] = before["gold"]
	_check(bool(res.get("ok", false)) and int(res.get("gold", -1)) == exp_gold
		and gold_delta == exp_gold and int(res.get("power", -1)) == 0 and before == after,
		"C4 跳过按幕发补偿金币 +%d，无强化或自动装备（Sprint 3A）" % exp_gold)


# C5 卡面数值来自真实 params（符号强化的真实格数变化）。
func _test_c5_card_impact() -> void:
	if not await _prepare("normal"):
		return
	var defs: Array = _duel._reward_system._make_symbol_weight_defs()
	if defs.is_empty():
		_gap("C5 当前样例无符号强化候选，无法验证真实数值来源")
		return
	var def = defs[0]
	var params: Dictionary = (def.effects[0] as Dictionary).get("params", {})
	var opt: Dictionary = RewardPresentation.definition_to_option(def, _duel)
	var impact: Dictionary = opt.get("reel_impact", {})
	var real := int(impact.get("cells_before", -1)) == int(params.get("cells_before", -2)) \
		and int(impact.get("cells_after", -1)) == int(params.get("cells_after", -2)) \
		and int(impact.get("weight", -1)) == int(params.get("weight", -2)) \
		and int(params.get("cells_after", 0)) > int(params.get("cells_before", 0))
	_check(real and String(opt.get("result", "")).contains(str(params.get("cells_after", -1))),
		"C5 符号卡面格数/权重直接取真实 params（%d→%d）" % [
			int(params.get("cells_before", -1)), int(params.get("cells_after", -1))])


# C6-1 武器 2 槽：原位替换、旧熟练保留、重复调用幂等。
func _test_c6_weapon_slot() -> void:
	if not await _prepare("normal"):
		return
	_duel.mastery.mastery[FIRE_SWORD] = 5
	var ok1: bool = _duel.replace_weapon_at_slot(0, ICE_STAFF)
	var after1 := _duel.selected_loadout.duplicate()
	var ok2: bool = _duel.replace_weapon_at_slot(0, ICE_STAFF)
	_check(ok1 and ok2 and after1 == [ICE_STAFF, IRON_SWORD]
		and _duel.selected_loadout == after1 and int(_duel.mastery.mastery.get(FIRE_SWORD, 0)) == 5,
		"C6-1 武器 2 槽原位替换、旧熟练保留、重复替换幂等")


# C6-2 技能槽：满 3 时候选带 needs_replace/真实目标；替换后旧技能回收藏池；
# 缺目标/非法目标拒绝且不扣款；重复购买幂等；未满槽直接获得。
func _test_c6_skill_slot() -> void:
	if not await _prepare("normal"):
		return
	var skills: Array = []
	for p0 in _first_scan("res://resources/skills", 50):
		if not bool(load(String(p0)).get("archived")):
			skills.append(p0)
		if skills.size() >= 5:
			break
	_duel.skill_max = 3
	_duel.selected_skills.assign(skills.slice(0, 3))
	for p in _duel.selected_skills:
		if not _duel.meta["owned_skills"].has(p):
			_duel.meta["owned_skills"].append(p)
	var before: Array = _duel.selected_skills.duplicate()
	var gold0: int = _duel.gold
	var new_path := String(skills[3])
	var offer := {"kind": "skill", "path": new_path, "name": "测试技能", "price": 10, "sold": false}
	_duel._shop_system.decorate_offer(offer)
	var targets: Array = offer.get("replace_target", [])
	var decorated: bool = bool(offer.get("needs_replace", false)) \
		and String(offer.get("replace_kind", "")) == "skill" and targets.size() == 3 \
		and String(offer.get("replace_text", "")).begins_with("将替换：")
	for t in targets:
		if String((t as Dictionary).get("id", "")) == "" or String((t as Dictionary).get("name", "")) == "":
			decorated = false
	# 奖励侧：满槽缺 replace_id → 拒绝并返回真实目标，状态与金币不变。
	var grant: Dictionary = _duel._reward_system._grant_loot_item(new_path, "skill")
	var no_arg_ok: bool = String(grant.get("reason", "")) == "needs_replace" \
		and (grant.get("replace_target", []) as Array).size() == 3 \
		and _duel.selected_skills == before and int(_duel.gold) == gold0
	# 非法目标 → 拒绝，不扣款。
	var bad: Dictionary = _duel._shop_system.on_shop_buy_replace_pressed(offer, "res://resources/skills/nope.tres")
	var bad_ok: bool = String(bad.get("reason", "")) == "invalid_replace_target" \
		and _duel.selected_skills == before and int(_duel.gold) == gold0
	# 正例：真实替换，原位装入新技能；旧技能留在 owned_skills（可回整备重装）。
	var good: Dictionary = _duel._shop_system.on_shop_buy_replace_pressed(offer, String(before[0]))
	var after: Array = _duel.selected_skills.duplicate()
	var good_ok: bool = bool(good.get("ok", false)) and after.size() == 3 \
		and after.has(new_path) and not after.has(String(before[0])) \
		and _duel.meta["owned_skills"].has(String(before[0])) \
		and _duel.meta["owned_skills"].has(new_path) and int(_duel.gold) == gold0 - 10
	# 重复点击/重进：已售出 + 旧目标已不在槽 → 拒绝且不再扣款。
	var gold1: int = _duel.gold
	var rep: Dictionary = _duel._shop_system.on_shop_buy_replace_pressed(offer, String(before[0]))
	var rep2: Dictionary = _duel._shop_system.on_shop_buy_replace_pressed(offer, String(before[1]))
	var idem_ok: bool = not bool(rep.get("ok", true)) and not bool(rep2.get("ok", true)) \
		and int(_duel.gold) == gold1 and _duel.selected_skills == after
	# 未满槽：直接获得，不带 needs_replace。
	_duel.skill_max = 3
	_duel.selected_skills.assign(skills.slice(0, 1))
	var free_offer := {"kind": "skill", "path": String(skills[4]), "name": "第二技能", "price": 10, "sold": false}
	_duel._shop_system.decorate_offer(free_offer)
	var direct: Dictionary = _duel._reward_system._grant_loot_item(String(skills[4]), "skill")
	var direct_ok: bool = not bool(free_offer.get("needs_replace", false)) and bool(direct.get("ok", false)) \
		and _duel.selected_skills.size() == 2 and _duel.selected_skills.has(String(skills[4]))
	_check(decorated and no_arg_ok and bad_ok and good_ok and idem_ok and direct_ok,
		"C6-2 技能满槽 needs_replace/真实目标、替换回池、缺/非法目标拒绝、幂等、未满直接获得")


# C6-3 回路 2 槽：needs_replace + 真实替换 + 重复结算幂等。
func _test_c6_circuit_slot() -> void:
	if not await _prepare("normal"):
		return
	var cs = _duel.circuit_system
	var old1 := "circuit_pair"
	var old2 := "circuit_triple_echo"
	var new_id := "circuit_tri_color"
	cs.inventory.assign([old1, old2])
	cs.equipped.assign([old1, old2])
	var def = RewardRegistry.by_id(new_id)
	var opt: Dictionary = RewardPresentation.definition_to_option(def, _duel)
	var targets: Array = opt.get("replace_target", [])
	var needs := bool(opt.get("needs_replace", false)) and String(opt.get("replace_kind", "")) == "circuit" \
		and targets.size() == 2
	var draft := DraftResult.new([def], "i7_circuit_replace")
	_duel._reward_system._draft_result = draft
	_duel._reward_system._draft_active = true
	_duel._reward_system._loot_settled = false
	_duel._reward_system._loot_view = RewardPresentation.draft_to_view(draft, "测试", _duel)
	var res: Dictionary = _duel._reward_system.settle_loot_circuit_replace(0, old1)
	var eq_after: Array = cs.equipped.duplicate()
	var inv_after: Array = cs.inventory.duplicate()
	var res2: Dictionary = _duel._reward_system.settle_loot_circuit_replace(0, old2)
	_check(needs and bool(res.get("ok", false)) and eq_after.has(new_id) and not eq_after.has(old1)
		and inv_after.has(old1) and inv_after.has(new_id)
		and not bool(res2.get("ok", true)) and String(res2.get("reason", "")) == "already_settled"
		and cs.equipped == eq_after,
		"C6-3 回路 2 槽 needs_replace、真实替换并保留旧回路、重复结算幂等")


# C6-4 护符满 3：拒绝插入（放弃），重复点击不重复。
func _test_c6_charm_slot() -> void:
	if not await _prepare("normal"):
		return
	var charms := _first_scan("res://resources/charms", 4)
	_duel.charm_max = _duel.CHARM_CAP
	_duel.selected_charms.assign(charms.slice(0, 3))
	var before: int = _duel.selected_charms.size()
	var res: Dictionary = _duel._reward_system._grant_loot_item(String(charms[3]), "passive")
	var res2: Dictionary = _duel._reward_system._grant_loot_item(String(charms[3]), "passive")
	_check(String(res.get("reason", "")) == "charm_slots_full"
		and String(res2.get("reason", "")) == "charm_slots_full"
		and _duel.selected_charms.size() == before,
		"C6-4 护符满 3 拒绝插入（放弃），重复点击不重复")


# C6-5 消耗品腰带满 4：拒绝插入（放弃），重复点击不重复。
func _test_c6_consumable_slot() -> void:
	if not await _prepare("normal"):
		return
	var cons := _first_scan("res://resources/consumables", 5)
	_duel.consumable_slots.clear()
	for p in cons.slice(0, 4):
		_duel.consumable_slots.append({"path": String(p), "item_id": String(p).get_file().get_basename(),
			"charges": 1, "uid": "i7_%d" % _duel.consumable_slots.size()})
	var before: int = _duel.consumable_slots.size()
	var res: Dictionary = _duel._reward_system._grant_loot_item(String(cons[4]), "active")
	var res2: Dictionary = _duel._reward_system._grant_loot_item(String(cons[4]), "active")
	_check(String(res.get("reason", "")) == "belt_full" and String(res2.get("reason", "")) == "belt_full"
		and _duel.consumable_slots.size() == before,
		"C6-5 腰带满 4 拒绝插入（放弃），重复点击不重复")


# C7 战斗风险 + 资源约束 + 换装代价仍由玩家承担。
func _test_c7_combined() -> void:
	if not await _prepare("normal"):
		return
	var d0 := int(_duel._telemetry.draft_shown)
	_force_loss()
	var loss_ok := int(_duel._telemetry.draft_shown) == d0 and _duel.game_state == DuelController.FlowState.LOST
	if not await _prepare("normal"):
		return
	_duel.gold = 0
	_duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true})
	var rr: Dictionary = _duel._reward_system.reroll_loot_offer()
	var gold_ok := not bool(rr.get("ok", true)) and String(rr.get("reason", "")) == "insufficient_gold"
	_duel.gold = 100
	_duel.mastery.mastery[FIRE_SWORD] = 5
	var offer := {"sold": false, "path": ICE_STAFF, "name": "霜晶法杖", "price": 50}
	_duel._shop_system.on_shop_buy_replace_pressed(offer, FIRE_SWORD)
	var swap_ok := int(_duel.gold) == 50 and _duel.selected_loadout.has(ICE_STAFF) \
		and int(_duel.mastery.mastery.get(FIRE_SWORD, 0)) == 5
	_check(loss_ok and gold_ok and swap_ok,
		"C7 失败无奖励、金币不足不能重抽、换装真实扣 50 金且旧熟练保留")


# C8 老档六改造技能加载并续跑；旧档缺回路字段按空处理不报错；
# 回路装备经 lobby_data.json 持久化，新实例读档恢复；其它大厅字段不被覆盖。
func _test_c8_old_save_and_continue() -> void:
	SaveSystem.save_lobby_data({"anvil_meta": {"owned_skills": SIX_CONTROL.duplicate()}, "keep_me": 7})
	SaveSystem.flush_lobby_data()
	var d2: DuelController = await _boot()
	if d2 == null:
		_check(false, "C8 老档场景可实例化")
		return
	var owned: Array = d2.meta.get("owned_skills", [])
	var owned_ok := true
	for p in SIX_CONTROL:
		if not owned.has(p):
			owned_ok = false
	var old_empty: bool = d2.circuit_system.inventory.is_empty() and d2.circuit_system.equipped.is_empty()
	d2.selected_loadout.assign([FIRE_SWORD, IRON_SWORD])
	d2._confirm_loadout()
	d2.hud.relic_ceremony_enabled = false   # T4.1：自动化整跑跳过佩戴仪式确认层（纯表现）
	await get_tree().process_frame
	d2.selected_skills.assign(SIX_CONTROL)
	d2._build_pool(d2.selected_loadout)
	d2._start_room(0)
	await get_tree().process_frame
	var cont_ok: bool = d2.game_state == DuelController.FlowState.PLAYING \
		and d2.selected_skills.size() == 6
	# 回路持久化：装备 2 个（persist_enabled 自动落盘）→ 清缓存重读 → 新实例恢复。
	d2.circuit_system.acquire("circuit_pair")
	d2.circuit_system.acquire("circuit_tri_color")
	d2.circuit_system.equip("circuit_pair")
	d2.circuit_system.equip("circuit_tri_color")
	SaveSystem.flush_lobby_data()
	var lb: Dictionary = SaveSystem.load_lobby_data()
	var saved_ok: bool = (lb.get("circuit_inventory", []) as Array).size() == 2 \
		and (lb.get("circuit_equipped", []) as Array).size() == 2 and int(lb.get("keep_me", 0)) == 7
	SaveSystem._lobby_cache = {}
	SaveSystem._lobby_loaded = false
	var d3: DuelController = await _boot()
	var restored_ok: bool = d3 != null and d3.circuit_system.equipped.size() == 2 \
		and d3.circuit_system.equipped.has("circuit_pair") and d3.circuit_system.equipped.has("circuit_tri_color") \
		and d3.circuit_system.inventory.size() == 2
	_check(owned_ok and old_empty and cont_ok and saved_ok and restored_ok,
		"C8 老档六技能加载续跑、旧档回路按空、回路两槽随存档恢复、其它字段不变")
	if d3 != null:
		d3.queue_free()
	d2.queue_free()
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()


# C8 终局管道（与胜负解耦）：合法 ACT3 最终 Boss 前状态 → 胜利路径走完结算/元进度/回整备；
# 失败路径走完战败结算/弹层/回整备；重复触发不二次结算、不卡死。
func _test_c8_terminal_pipeline() -> void:
	var win_ok := await _terminal_win_path()
	var loss_ok := await _terminal_loss_path()
	_check(win_ok and loss_ok, "C8 终局管道：最终 Boss 胜/负两条路径均走完结算与结束流程，重复触发幂等")


func _setup_final_boss(duel: DuelController) -> int:
	duel.room_flow.reset_flow()
	duel.ROOMS = _run_rooms.duplicate()
	var idx := -1
	for i in range(duel.ROOMS.size() - 1, -1, -1):
		if duel.ROOMS[i] != null and bool(duel.ROOMS[i].final_boss):
			idx = i
			break
	if idx < 0:
		# 节点模式：ROOMS 随节点逐步追加，固定跑局里没有最终 Boss；直接取全量池。
		var fb: RoomData = TestRooms.final_boss(duel)
		if fb != null:
			# ROOMS 是 Array[RoomData]：必须用带类型的数组接，裸字面量会触发类型赋值错误而静默不生效。
			var only: Array[RoomData] = [fb]
			duel.ROOMS = only
			idx = 0
	if idx < 0:
		return -1
	duel.selected_loadout.assign([FIRE_SWORD, IRON_SWORD])
	duel.skill_max = 3
	duel.selected_skills.assign([String(SIX_CONTROL[0])])
	duel.selected_charms.clear()
	duel.selected_consumables.clear()
	duel.consumable_slots.clear()
	duel.gold = 100
	duel.player_hp_max = 100
	duel.player_hp = 100
	duel.player_shield = 0
	duel.peaceful_win = false
	duel._build_pool(duel.selected_loadout)
	duel._start_room(idx)
	return idx


func _terminal_win_path() -> bool:
	var idx := _setup_final_boss(_duel)
	await get_tree().process_frame
	if idx < 0 or _duel.current_room == null or not bool(_duel.current_room.final_boss):
		return false
	_duel.enemy_hp = 0
	_duel.game_state = DuelController.FlowState.PLAYING
	await _duel.turn_flow._settle_kill_async("I7 终局管道：胜利")
	await get_tree().process_frame
	var reward_shown: bool = _duel.hud.reward_screen.visible and _duel.game_state == DuelController.FlowState.WON
	if not reward_shown or _duel.reward_choices.is_empty():
		return false
	_duel._on_boss_reward_chosen(_duel.reward_choices[0])
	await get_tree().process_frame
	if _duel.hud._replace_dialog != null and _duel.hud._replace_dialog.visible:
		_duel.hud._on_replace_chosen(String(_duel.selected_loadout[0]))
		await get_tree().process_frame
	await get_tree().process_frame
	var meta_ok: bool = _duel.hud.meta_screen.visible \
		and _duel.game_state == DuelController.FlowState.WON
	if not meta_ok:
		return false
	var gold_before: int = int(_duel.gold)
	await _duel.turn_flow._settle_kill_async("I7 终局管道：重复胜利不应二次结算")
	await get_tree().process_frame
	var idem_ok: bool = _duel.hud.meta_screen.visible and int(_duel.gold) == gold_before
	_duel.room_flow.return_to_loadout()
	await get_tree().process_frame
	var back_ok: bool = _duel.hud.loadout_screen.visible \
		and _duel.game_state == DuelController.FlowState.PLAYING
	return idem_ok and back_ok


func _terminal_loss_path() -> bool:
	var d4: DuelController = await _boot()
	if d4 == null:
		return false
	d4.selected_loadout.assign([FIRE_SWORD, IRON_SWORD])
	d4._confirm_loadout()
	d4.hud.relic_ceremony_enabled = false   # T4.1：自动化整跑跳过佩戴仪式确认层（纯表现）
	await get_tree().process_frame
	_setup_final_boss(d4)
	await get_tree().process_frame
	d4.player_hp = 0
	d4.game_state = DuelController.FlowState.PLAYING
	d4.turn_flow.begin_player_turn()
	await get_tree().process_frame
	var lost_ok: bool = d4.game_state == DuelController.FlowState.LOST and d4.hud.overlay.visible
	if not lost_ok:
		d4.queue_free()
		return false
	d4.turn_flow.begin_player_turn()   # 重复触发：已终态直接返回，不二次收口
	await get_tree().process_frame
	var idem_ok: bool = d4.game_state == DuelController.FlowState.LOST and d4.hud.overlay.visible
	d4.room_flow.on_overlay_button_pressed()
	await get_tree().process_frame
	var back_ok: bool = d4.hud.loadout_screen.visible \
		and d4.game_state == DuelController.FlowState.PLAYING
	d4.queue_free()
	await get_tree().process_frame
	return idem_ok and back_ok


# C8 冻结表再生成零差异（与提交文件逐字节一致；头部由 TABLE_HEADER 统一拼装）。
# C8 冻结表再生成零差异（与提交文件逐字节一致；头部由 TABLE_HEADER 统一拼装）。
# 规范状态（W1-R1 P0-1）：生成只读 TABLE_EXPORT.prepare() 显式钉住的字段，与 i7 流程走到哪一房无关：
#   current_act（prepare:41）→ reward_system.gd:181/217 精英克制武器与缓存键；
#   room_index=-1（prepare:42）→ reward_system.gd:1578-1580 无房间元素主题、:218 缓存键；
#   selected_loadout（prepare:26-28）→ reward_system.gd:182/1583 排除已持有武器；
#   run_weapon_inventory（prepare:37）→ reward_system.gd:182 排除本局仓库；
#   _reward_system._loot 新实例 + ELITE_SEED（prepare:51-52）→ 精英克制武器抽取；
#   elite_counter_offered_acts / _elite_draft_cache（reset_run:81-82）→ 本幕是否已出克制候选。
func _test_c8_freeze_zero_diff() -> void:
	var gen1: String = _freeze_regen(0)
	var gen2: String = _freeze_regen(0)
	# 解耦证明：把 _duel 推到别的幕/房/构筑，换 3 个全局种子并先消耗随机流，再回到规范状态生成，
	# 结果必须与 gen1 逐字节一致（生成既不依赖 i7 流程状态，也不依赖全局 RNG）。
	var drift: Array[String] = []
	for s in [1, 20261206, 987654321]:
		_duel.current_act = 3
		_duel.room_index = 7
		_duel.selected_loadout.clear()
		_duel.selected_loadout.append("res://resources/weapon_templates/holy_sword.tres")
		_duel.run_weapon_inventory.clear()
		_duel.run_weapon_inventory.append("res://resources/weapon_templates/night_scythe.tres")
		_duel._reward_system.elite_counter_offered_acts.clear()
		_duel._reward_system._elite_draft_cache.clear()
		seed(s)
		randi()
		randf()
		if _freeze_regen(s) != gen1:
			drift.append(str(s))
	_check(drift.is_empty(),
		"C8 生成与流程状态/全局随机流解耦（扰动种子 %s）" % ("1/20261206/987654321 全部一致" if drift.is_empty() else "、".join(drift) + " 出现漂移"))
	var committed := FileAccess.get_file_as_string(TABLE_EXPORT.DOC_PATH)
	if gen1 != committed:
		var n: int = mini(gen1.length(), committed.length())
		var at := -1
		for i in range(n):
			if gen1.unicode_at(i) != committed.unicode_at(i):
				at = i
				break
		print("I7|DEBUG|freeze len gen1=%d gen2=%d committed=%d firstdiff=%d" % [
			gen1.length(), gen2.length(), committed.length(), at])
		if at >= 30:
			print("I7|DEBUG|gen1=[%s]" % gen1.substr(at - 30, 80))
			print("I7|DEBUG|comm=[%s]" % committed.substr(at - 30, 80))
			print("I7|DEBUG|hash gen1=%s file=%s" % [gen1.sha256_text(), FileAccess.get_sha256(TABLE_EXPORT.DOC_PATH)])
	_check(gen1 == gen2 and gen1 == committed and committed.length() > 0,
		"C8 冻结表再生成两次与提交文件零差异（%d bytes，%d 行）" % [
			committed.length(), committed.count("\n| ") - 6])


# C8 规范状态再生成：prepare() 重钉 act/room/loadout/HP 与奖励池 seed；外部种子只用于证明不被读取。
func _freeze_regen(s: int) -> String:
	TABLE_EXPORT.prepare(_duel)
	seed(s)
	return TABLE_HEADER.compose(TABLE_EXPORT.build(_duel))


# C8 导出预设存在且结构完整；真正导出由独立命令使用真实 APPDATA 执行。
func _test_c8_export_presets() -> void:
	var cfg := FileAccess.get_file_as_string("res://export_presets.cfg")
	var ok := cfg.contains("[preset.0]") and cfg.contains("[preset.1]") \
		and cfg.contains("Windows Desktop") and cfg.contains("ACT1 Demo")
	print("I7|NOTE|export_presets=%s|external_export=checked_separately" % ("ok" if ok else "missing"))
	_check(ok, "C8 导出预设结构完整（实际构建状态见独立导出命令）")


func _snap_min() -> Dictionary:
	return {
		"gold": int(_duel.gold), "hp": int(_duel.player_hp),
		"loadout": _duel.selected_loadout.duplicate(),
		"skills": _duel.selected_skills.duplicate(),
		"charms": _duel.selected_charms.duplicate(),
		"consumables": _duel.selected_consumables.duplicate(),
		"perks": _duel.growth.perk_ids.duplicate(),
		"circuits": _duel.circuit_system.inventory.duplicate() if _duel.circuit_system != null else [],
	}


func _finish() -> void:
	print("I7|RESULT %s (checks=%d fails=%d gaps=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails, _gaps])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
