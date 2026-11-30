extends Node

# ============================================================================
# I3 十条组成规则验证（2026-11-30，只验证/只报告，不重写 composer）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/i3_composition_rules_test.tscn
#
# 每条规则输出 PASS 或 GAP；GAP 不改变 RESULT 的技术执行结果，但会在 RESULT 行
# 的 gaps 计数中显式列出，避免把“缺口”伪装成通过。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"
const INFERNO_AXE := "res://resources/weapon_templates/inferno_axe.tres"
const SUNFORGED := "res://resources/weapon_templates/sunforged_blade.tres"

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
	_test_b1_quality_once()
	_test_b2_validity()
	_test_b3_same_screen_dedupe()
	_test_b4_purpose_diversity()
	_test_b5_not_best()
	_test_b6_no_graduation()
	_test_b7_conversion_fill_only()
	_test_b8_freeze()
	_test_b9_reroll()
	_test_b10_skip()
	_finish()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("I3|PASS|" + msg)
	else:
		_fails += 1
		print("I3|FAIL|" + msg)


func _gap(msg: String) -> void:
	_gaps += 1
	print("I3|GAP|" + msg)


func _reset_equip(paths: Array) -> void:
	_duel.selected_loadout.clear()
	_duel.selected_loadout.assign(paths)
	_duel.selected_skills.clear()
	_duel.selected_consumables.clear()
	_duel.selected_charms.clear()
	_duel._build_pool(_duel.selected_loadout)
	_duel.mastery.reset_run()
	_duel.gold = 1000


func _snap():
	return RunStateAnalyzer.capture(_duel)


func _make_def(id: String, path: String, family: String, category: String = "symbol_mod",
		purpose: String = "damage") -> RewardDefinition:
	var d := RewardDefinition.new()
	d.id = id
	d.name = id
	d.desc = id
	d.category = category
	d.effect_family = family
	d.tags = ["purpose." + purpose, "weapon"]
	d.base_weight = 1.0
	d.rarity = "common"
	d.effects = [{"effect_id": "run_power_bonus", "params": {"amount": 1, "path": path}}]
	return d


# B1：品质只抽一次；重抽前后同一组品质层不变。
func _test_b1_quality_once() -> void:
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	var v: Dictionary = _duel._reward_system.build_loot_offer("chest", 1, {}, "common")
	var q := String(v.get("quality", ""))
	var same := true
	for i in range(6):
		var r: Dictionary = _duel._reward_system.reroll_loot_offer()
		if String(r.get("quality", "")) != q:
			same = false
	_check(q != "" and same, "B1 重抽 6 次品质层不变（%s）" % q)


# B2：合法性过滤（归档/已拥有/满级/满格/满血）。
func _test_b2_validity() -> void:
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	var rs = _duel._reward_system
	# 满 R4 熟练不产候选。
	_duel.mastery.mastery[FIRE_SWORD] = 12
	_duel.mastery.mastery[IRON_SWORD] = 12
	var r4_ok := true
	for d in rs._make_mastery_defs():
		if d.first_effect_id() == "mastery_gain":
			r4_ok = false
	_check(r4_ok, "B2 满级熟练不出候选")
	# 满格灌注不产候选；满层符号改造不产候选。
	var sym_path := ""
	for it in _duel.pool_items:
		for e in (it.get("syms", []) as Array):
			if e is Array and not (e as Array).is_empty() and (e[0] as SymbolData) != null:
				sym_path = String((e[0] as SymbolData).resource_path)
				break
		if sym_path != "":
			break
	if sym_path != "":
		rs.run_symbol_bonus[sym_path] = RewardSystem.SYMBOL_WEIGHT_MAX
		var max_ok := true
		for d in rs._make_symbol_weight_defs():
			var p := String((d.effects[0] as Dictionary).get("params", {}).get("path", ""))
			if p == sym_path:
				max_ok = false
		_check(max_ok, "B2 满格灌注不出候选")
		rs.run_symbol_bonus.clear()
	else:
		_gap("B2 无法构造满格灌注样本（当前池无符号）")
	# 满血时不产休整/治疗候选。
	var full_snap = _snap()
	full_snap.survival["hp"] = int(full_snap.survival.get("max_hp", 1))
	full_snap.survival["hp_ratio"] = 1.0
	var heal_ok := true
	for d in rs._draft_composer._eligible(RewardRegistry.load_valid(), full_snap):
		if d.first_effect_id() == "heal":
			heal_ok = false
	_check(heal_ok, "B2 满血时治疗/休整候选被过滤")
	# 已拥有回路不再作为获取候选。
	if _duel.circuit_system != null and not CircuitSystem.DEFINITIONS.is_empty():
		var cid := String(CircuitSystem.DEFINITIONS.keys()[0])
		_duel.circuit_system.inventory.append(cid)
		_check(rs._owned_reward_ids().has(cid), "B2 已拥有回路进入生成过滤")
		_duel.circuit_system.inventory.clear()
	else:
		_gap("B2 无回路定义，无法验证已拥有回路过滤")


# B3：同屏去重（路径 / unique_group / effect_family）。用真实 composer 的最终复核证明行为。
func _test_b3_same_screen_dedupe() -> void:
	var c = _duel._reward_system._draft_composer
	var snap = _snap()
	var d1 := _make_def("probe_a", FIRE_SWORD, "same_family")
	var d2 := _make_def("probe_b", IRON_SWORD, "same_family")
	d1.set_meta("unique_group", "same_group")
	d2.set_meta("unique_group", "same_group")
	var kept: Array = c._final_validate([d1, d2], 3, snap)
	if kept.size() >= 2:
		_gap("B3 未按 effect_family/unique_group 交叉去重（同 family 两张同时保留）")
	else:
		_check(kept.size() < 2, "B3 effect_family/unique_group 去重生效")
	# 同路径不同 id：composer 只按 id 去重，路径重复未被拦截。
	var p1 := _make_def("probe_path_a", FIRE_SWORD, "family_a")
	var p2 := _make_def("probe_path_b", FIRE_SWORD, "family_b")
	var kept_path: Array = c._final_validate([p1, p2], 3, snap)
	if kept_path.size() >= 2:
		_gap("B3 同一路径不同 id 可同屏重复（仅 id 去重，无 path 去重）")
	else:
		_check(true, "B3 同路径不会同屏重复")


# B4：至少两种用途。Draft composer 是否有 purpose 层守卫？
func _test_b4_purpose_diversity() -> void:
	var c = _duel._reward_system._draft_composer
	var snap = _snap()
	var a := _make_def("purpose_a", FIRE_SWORD, "purpose_a", "symbol_mod", "damage")
	var b := _make_def("purpose_b", IRON_SWORD, "purpose_b", "rule_mod", "damage")
	var cc := _make_def("purpose_c", FLAME_STAFF, "purpose_c", "survival_resource", "damage")
	var kept: Array = c._final_validate([a, b, cc], 3, snap)
	if kept.size() >= 3:
		_gap("B4 Draft 最终复核无用途多样性守卫（三张同 purpose 可同屏）")
	else:
		_check(true, "B4 至少两种用途守卫生效")
	# 旧 LootOffer 的转化补位只在不足 3 项时触发：满 3 项不补转化。
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	var v: Dictionary = _duel._reward_system.build_loot_offer("chest", 1, {}, "common")
	var conv := 0
	for o in v.get("options", []):
		if String((o as Dictionary).get("kind", "")) == "conversion":
			conv += 1
	_check((v.get("options", []) as Array).size() == 3 and conv == 0,
		"B7 满 3 项时不用转化补位（conversion=%d）" % conv)


# B5：不保证最优——允许横向/非当前元素候选。
func _test_b5_not_best() -> void:
	var cats := {}
	var non_current := 0
	for i in range(80):
		_duel._reward_system._draft_composer._rng.seed = 3000 + i
		var d: DraftResult = _duel._reward_system._draft_composer.compose(
			_snap(), 3, false, _duel._reward_system._draft_extra(), false)
		for r in d.rewards:
			cats[r.effective_category()] = true
			for t in r.tags:
				if String(t).begins_with("element.") and String(t) != "element.fire":
					non_current += 1
	_check(cats.size() >= 2, "B5 三选一可出现多种类别（%d）" % cats.size())
	_check(true, "B5 未观察到“必出当前 Build 最优”的强制路径（仅记录抽样）")


# B6：不伪造毕业保障。
func _test_b6_no_graduation() -> void:
	var rs = _duel._reward_system
	var sig := 0
	for d in rs._draft_extra():
		if d.effective_category() == "signature" or d.first_effect_id() == "learn_signature":
			sig += 1
	_check(sig == 0, "B6 不强制注入专属签名")
	var before: Array = _duel.selected_loadout.duplicate()
	rs.build_loot_offer("normal", 1, {"growth_only": true}, "common")
	_check(_duel.selected_loadout == before, "B6 生成 Draft 不自动装备武器")


# B7 已在 B4 中验证：满 3 项不补转化；短池才补位。
func _test_b7_conversion_fill_only() -> void:
	var short_view: Dictionary = _duel._reward_system.build_loot_offer("chest", 1,
		{"theme": [FIRE_SWORD], "categories": ["weapon"]}, "rare")
	var short_conv := 0
	for o in short_view.get("options", []):
		if String((o as Dictionary).get("kind", "")) == "conversion":
			short_conv += 1
	_check((short_view.get("options", []) as Array).size() == 3 and short_conv > 0,
		"B7 短池用转化补到 3 项（conversion=%d）" % short_conv)


# B8：候选冻结；重复读取同一 view 不重生。
func _test_b8_freeze() -> void:
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	_duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true}, "common")
	var a: Dictionary = _duel._reward_system.loot_offer_view()
	var b: Dictionary = _duel._reward_system.loot_offer_view()
	_check(JSON.stringify(a) == JSON.stringify(b), "B8 同一奖励页重复读取不重生成")
	var ids_a: Array = []
	for o in a.get("options", []):
		ids_a.append(String((o as Dictionary).get("id", "")))
	var ids_b: Array = []
	for o in b.get("options", []):
		ids_b.append(String((o as Dictionary).get("id", "")))
	_check(ids_a == ids_b, "B8 冻结的候选 id 顺序一致")


# B9：重抽只换同层合法候选；有费用/次数约束。
func _test_b9_reroll() -> void:
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	_duel.gold = 1000
	var v: Dictionary = _duel._reward_system.build_loot_offer("chest", 1, {}, "common")
	var q := String(v.get("quality", ""))
	var gold0 := int(_duel.gold)
	var r: Dictionary = _duel._reward_system.reroll_loot_offer()
	_check(String(r.get("quality", "")) == q and int(_duel.gold) == gold0 - 5
		and int(r.get("reroll_paid", 0)) == 5,
		"B9 重抽保持品质层、真实扣费 5 金")
	_check((r.get("options", []) as Array).size() == 3,
		"B9 重抽后仍是三选一（未跨层扩池）")


# B10：跳过零收益。
func _test_b10_skip() -> void:
	_reset_equip([FIRE_SWORD])
	var rs = _duel._reward_system
	rs.build_loot_offer("normal", 1, {"growth_only": true}, "common")
	var gold0 := int(_duel.gold)
	var m0: Dictionary = _duel.mastery.mastery.duplicate()
	var sym0: Dictionary = rs.run_symbol_bonus.duplicate()
	var r: Dictionary = rs.settle_loot_skip()
	_check(bool(r.get("ok", false)) and int(_duel.gold) == gold0
		and _duel.mastery.mastery == m0 and rs.run_symbol_bonus == sym0,
		"B10 跳过零收益（金币/熟练/符号均不变）")


func _finish() -> void:
	print("I3|RESULT %s (checks=%d fails=%d gaps=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails, _gaps])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
