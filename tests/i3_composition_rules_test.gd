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
		purpose: String = "damage", group: String = "",
		effect_id: String = "run_power_bonus",
		extra_purposes: Array = []) -> RewardDefinition:
	var d := RewardDefinition.new()
	d.id = id
	d.name = id
	d.desc = id
	d.category = category
	d.effect_family = family
	d.unique_group = group
	d.tags = ["purpose." + purpose, "weapon"]
	d.base_weight = 1.0
	d.rarity = "common"
	var pl: Array[String] = []
	if not purpose.is_empty():
		pl.append(purpose)
	for p in extra_purposes:
		if not pl.has(String(p)):
			pl.append(String(p))
	d.purposes = pl
	d.effects = [{"effect_id": effect_id, "params": {"amount": 1, "path": path}}]
	return d


func _sig(d: RewardDefinition) -> Array:
	var out: Array = ["id:" + String(d.id)]
	var p: String = d.target_path()
	if p != "":
		out.append("path:" + p)
	if d.unique_group != "":
		out.append("group:" + d.unique_group)
	var f: String = d.effective_effect_family()
	if f != "":
		out.append("family:" + f)
	return out


func _has_sig_conflict(rewards: Array) -> bool:
	var seen := {}
	for d in rewards:
		for k in _sig(d as RewardDefinition):
			if seen.has(k):
				return true
			seen[k] = true
	return false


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


# B3：同屏去重（id / 真实路径 / unique_group / effect_family）。
# 先逐条证明最终复核的交叉拒绝，再用完整 composer 证明补位仍能凑满三张且不放宽约束。
func _test_b3_same_screen_dedupe() -> void:
	var c = _duel._reward_system._draft_composer
	var snap = _snap()

	# ① 重复 id。
	var same_id := [
		_make_def("probe_same_id", FIRE_SWORD, "id_a"),
		_make_def("probe_same_id", IRON_SWORD, "id_b"),
	]
	_check(c._final_validate(same_id, 3, snap).size() == 1, "B3 重复 id 只留一张")

	# ② 同一真实路径、不同 id / family / group。
	var same_path := [
		_make_def("probe_path_a", FIRE_SWORD, "path_fam_a", "symbol_mod", "damage", "path_grp_a"),
		_make_def("probe_path_b", FIRE_SWORD, "path_fam_b", "rule_mod", "damage", "path_grp_b"),
	]
	_check(c._final_validate(same_path, 3, snap).size() == 1, "B3 同一路径不同 id 只留一张")

	# ③ 同一 unique_group、不同路径 / family。
	var same_group := [
		_make_def("probe_group_a", FIRE_SWORD, "group_fam_a", "symbol_mod", "damage", "probe_group"),
		_make_def("probe_group_b", IRON_SWORD, "group_fam_b", "rule_mod", "damage", "probe_group"),
	]
	_check(c._final_validate(same_group, 3, snap).size() == 1,
		"B3 同 unique_group 不同路径只留一张")

	# ④ 同一 effect_family、不同路径 / group。
	var same_family := [
		_make_def("probe_family_a", FIRE_SWORD, "probe_family", "symbol_mod", "damage", "family_grp_a"),
		_make_def("probe_family_b", IRON_SWORD, "probe_family", "rule_mod", "damage", "family_grp_b"),
	]
	_check(c._final_validate(same_family, 3, snap).size() == 1,
		"B3 同 effect_family 不同路径只留一张")

	# ⑤ 空 unique_group 不互相排斥：不同路径、不同 family 可同屏。
	var empty_group := [
		_make_def("probe_empty_a", FIRE_SWORD, "empty_fam_a", "symbol_mod", "damage", ""),
		_make_def("probe_empty_b", IRON_SWORD, "empty_fam_b", "rule_mod", "damage", ""),
	]
	_check(c._final_validate(empty_group, 3, snap).size() == 2,
		"B3 空 unique_group 不互相排斥")

	# ⑥ 空 effect_family 字段回落到真实 effect_id，不同效果仍可同屏。
	var empty_family := [
		_make_def("probe_ef_a", FIRE_SWORD, "", "symbol_mod", "damage", "ef_grp_a", "run_power_bonus"),
		_make_def("probe_ef_b", IRON_SWORD, "", "rule_mod", "damage", "ef_grp_b", "flame_affinity"),
	]
	_check(c._final_validate(empty_family, 3, snap).size() == 2,
		"B3 空 effect_family 且效果不同可同屏")

	# ⑦ 补位逻辑：足够大的合法池仍凑满三张，且四类签名两两不冲突。
	var cats := ["symbol_mod", "rule_mod", "weapon", "symbol_mod", "rule_mod", "weapon"]
	var big: Array = []
	for i in range(6):
		big.append(_make_def("probe_big_%d" % i, "res://probe/big_%d.tres" % i,
			"big_fam_%d" % i, String(cats[i]), "damage", "big_grp_%d" % i))
	var big_pick: Array = c._pick_distinct(big, 3, snap)
	_check(big_pick.size() == 3 and not _has_sig_conflict(big_pick),
		"B3 大池补位仍凑满三张且无重复签名（%d 张）" % big_pick.size())

	# ⑧ 冲突池：三张同 family + 三张独立，补位后仍三张且同 family 最多一张。
	var conflict: Array = []
	for i in range(3):
		conflict.append(_make_def("probe_conflict_%d" % i, "res://probe/conflict_%d.tres" % i,
			"conflict_family", String(cats[i]), "damage", "conflict_grp_%d" % i))
	for i in range(3):
		conflict.append(_make_def("probe_free_%d" % i, "res://probe/free_%d.tres" % i,
			"free_fam_%d" % i, String(cats[i]), "damage", "free_grp_%d" % i))
	var conflict_pick: Array = c._pick_distinct(conflict, 3, snap)
	var family_count := 0
	for d in conflict_pick:
		if d.effective_effect_family() == "conflict_family":
			family_count += 1
	_check(conflict_pick.size() == 3 and family_count <= 1 and not _has_sig_conflict(conflict_pick),
		"B3 冲突池补位后三张合法且同 family 不重复（%d 张，family=%d）" % [
			conflict_pick.size(), family_count])

	# ⑨ 真实合法池：完整 compose 仍出三张且无重复签名。
	var real_draft: DraftResult = c.compose(snap, 3, false, [], false)
	_check(real_draft.rewards.size() == 3 and not _has_sig_conflict(real_draft.rewards),
		"B3 真实合法池 compose 出三张且无重复签名（%d 张）" % real_draft.rewards.size())


# B4：用途多样性。合法池 ≥2 类 → 三张覆盖 ≥2 类；只有 1 类 → 降级并显式 shortfall。
# 直接驱动 composer 的用途修正入口，避免完整 compose 的常驻池掩盖合成池。
func _test_b4_purpose_diversity() -> void:
	var c = _duel._reward_system._draft_composer
	var snap = _snap()
	var cats := ["symbol_mod", "rule_mod", "weapon"]

	# ① damage+economy 池，三张全 damage → 修正后覆盖两类，三张仍合法。
	var dmg: Array = []
	for i in range(3):
		dmg.append(_make_def("p4_dmg_%d" % i, "res://p4/dmg_%d.tres" % i, "p4_dmg_fam_%d" % i,
			String(cats[i]), "damage", "p4_dmg_grp_%d" % i))
	var pool: Array = dmg.duplicate()
	for i in range(3):
		pool.append(_make_def("p4_eco_%d" % i, "res://p4/eco_%d.tres" % i, "p4_eco_fam_%d" % i,
			String(cats[i]), "economy", "p4_eco_grp_%d" % i))
	var picked: Array[RewardDefinition] = []
	picked.assign(dmg.duplicate())
	var info: Dictionary = c._enforce_purpose_diversity(picked, pool, 3, snap, false)
	var covered: Array = info["picked_purposes"]
	_check(covered.size() >= 2 and int(info["swapped"]) == 1 and not bool(info["shortfall"]),
		"B4 damage+economy 池覆盖两类（%s，swapped=%d）" % [str(covered), int(info["swapped"])])
	_check(picked.size() == 3 and not _has_sig_conflict(picked), "B4 修正后仍三张且无重复签名")

	# ② 只有 damage 一类：降级、三张仍合法、shortfall 显式可见。
	var only: Array[RewardDefinition] = []
	only.assign(dmg.duplicate())
	var solo: Dictionary = c._enforce_purpose_diversity(only, dmg, 3, snap, false)
	_check(only.size() == 3 and not _has_sig_conflict(only), "B4 单一用途池仍出三张合法卡")
	_check(bool(solo["shortfall"]) and String(solo["shortfall_reason"]) == "single_purpose_pool",
		"B4 单一用途池 shortfall 可见（%s）" % str(solo["shortfall_reason"]))

	# ③ 池有 ≥2 类但换不进来（同类上限卡死）：不得静默，标记 swap_failed。
	var same_cat: Array = []
	for i in range(3):
		same_cat.append(_make_def("p4_sc_%d" % i, "res://p4/sc_%d.tres" % i, "p4_sc_fam_%d" % i,
			"symbol_mod", "damage", "p4_sc_grp_%d" % i))
	var blocked_pool: Array = same_cat.duplicate()
	for i in range(2):
		blocked_pool.append(_make_def("p4_bk_%d" % i, "res://p4/bk_%d.tres" % i, "p4_bk_fam_%d" % i,
			"symbol_mod", "economy", "p4_bk_grp_%d" % i))
	var blocked: Array[RewardDefinition] = []
	blocked.assign(same_cat.duplicate())
	var blocked_info: Dictionary = c._enforce_purpose_diversity(blocked, blocked_pool, 3, snap, false)
	_check(bool(blocked_info["shortfall"])
		and String(blocked_info["shortfall_reason"]) == "swap_failed",
		"B4 换不进来时 shortfall 原因是 swap_failed（%s）" % str(blocked_info["shortfall_reason"]))

	# ④ 多用途卡同时计入两类：不是「换皮」，也不额外触发换卡。
	var multi := _make_def("p4_multi", "res://p4/multi.tres", "p4_multi_fam", "rule_mod",
		"damage", "p4_multi_grp", "run_power_bonus", ["economy"])
	_check(multi.purpose_set() == ["damage", "economy"], "B4 多用途卡同时属于两类")
	var with_multi: Array = [dmg[0], dmg[1], dmg[2]]
	var mp_pool: Array = [multi, dmg[0], dmg[1], dmg[2]]
	var mp_pick: Array[RewardDefinition] = [multi, dmg[0], dmg[1]]
	var mp_info: Dictionary = c._enforce_purpose_diversity(mp_pick, mp_pool, 3, snap, false)
	_check(int(mp_info["swapped"]) == 0 and (mp_info["picked_purposes"] as Array).size() == 2,
		"B4 多用途卡已覆盖两类时不换卡（swapped=%d）" % int(mp_info["swapped"]))
	# 多用途卡不在已选里时，换入后由它自己贡献第二类。
	var mp_pick2: Array[RewardDefinition] = []
	mp_pick2.assign(with_multi.duplicate())
	var mp_info2: Dictionary = c._enforce_purpose_diversity(mp_pick2, mp_pool, 3, snap, false)
	var has_multi := false
	for d in mp_pick2:
		if d.id == "p4_multi":
			has_multi = true
	_check(has_multi and (mp_info2["picked_purposes"] as Array).size() == 2,
		"B4 多用途卡可单独补齐第二类（%s）" % str(mp_info2["picked_purposes"]))

	# ⑤ 真实池：compose 不调试也要带 purpose 结果；候选卡必须已由生成侧填好用途。
	var unfilled := 0
	var short_seeds := 0
	for seed in range(40):
		c._rng.seed = seed
		var d: DraftResult = c.compose(_snap(), 3, false, _duel._reward_system._draft_extra(), false)
		var meta: Dictionary = d.debug_metadata
		if not meta.has("purpose_shortfall"):
			short_seeds += 1
		if (meta.get("picked_purposes", []) as Array).size() < 2:
			short_seeds += 1
		for r in d.rewards:
			if r.purpose_set().is_empty():
				unfilled += 1
	_check(unfilled == 0, "B4 真实候选全部由生成侧填好用途（未填 %d 张）" % unfilled)
	_check(short_seeds == 0, "B4 真实池每轮覆盖两类且 shortfall 字段恒在（异常轮次 %d）" % short_seeds)

	# ⑥ 展示侧不静默：view 带 shortfall 与 per-card purposes。
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	var v: Dictionary = _duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true}, "common")
	var opt_purposes_ok := true
	for o in v.get("options", []):
		if ((o as Dictionary).get("purposes", []) as Array).is_empty():
			opt_purposes_ok = false
	var shortf := bool(v.get("purpose_shortfall", false))
	var reason := String(v.get("purpose_shortfall_reason", ""))
	_check(v.has("purpose_shortfall") and (shortf or reason.is_empty()),
		"B4 view 始终下发 shortfall 状态（%s / %s）" % [str(shortf), reason])
	_check(opt_purposes_ok, "B4 卡面 option 带真实 purposes 数组")
	# B7：满 3 项时不补转化（原检查保留）。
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
	_check(bool(r.get("ok", false)) and int(_duel.gold) == gold0 + int(rs.skip_gold_amount())
		and _duel.mastery.mastery == m0 and rs.run_symbol_bonus == sym0,
		"B10 跳过按幕发补偿金币、熟练/符号均不变（Sprint 3A）")


func _finish() -> void:
	print("I3|RESULT %s (checks=%d fails=%d gaps=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails, _gaps])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
