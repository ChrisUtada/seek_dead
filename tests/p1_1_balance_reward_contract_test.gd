extends Node

# ============================================================================
# P1-1 契约测试：精英三选一提质 + 生存/经济卡按幕缩放 + 普通怪循环多样性/幕次门禁
#
# 运行：
#   Godot --headless --fixed-fps 60 --path <项目> res://tests/p1_1_balance_reward_contract_test.tscn
# 隔离：外部覆盖 APPDATA 到临时目录后运行；串行单进程。
# 输出唯一结果行：P11BAL|RESULT PASS|FAIL (checks=N fails=M)
# ============================================================================

const RewardPresentation = preload("res://scripts/ui/reward_presentation.gd")
const RewardResolverScript = preload("res://scripts/reward/reward_resolver.gd")

const GOLD_DEF_PATH := "res://resources/rewards/defs/seed_gold_cache.tres"
const SHIELD_DEF_PATH := "res://resources/rewards/defs/seed_guardian_ember.tres"

const RULE_EFFECTS := ["circuit_acquire", "reel_control"]
const DIRECT_TYPES := ["attack", "heavy", "double"]
const STRONG_TYPES := ["jam", "lock", "steal", "auto_stop", "confuse", "chaos", "scramble", "attune"]

var _checks := 0
var _fails := 0
var _duel: DuelController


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

	_test_elite_draft_quality()
	_test_act_amount_scaling()
	_test_cycle_diversity_and_gates()

	print("---")
	print("P11BAL|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _rs():
	return _duel._reward_system


# ---------------------------------------------------------------------------
# 1. 精英三选一提质（保底规则改写 / 全拥有优雅回退 / 冻结 / 零全局 RNG / 恒 3 合法）
# ---------------------------------------------------------------------------
func _reset_elite_state() -> void:
	_rs()._elite_draft_cache.clear()
	_rs().elite_counter_offered_acts.clear()
	_duel.circuit_system.inventory.clear()
	_duel.circuit_system.equipped.clear()
	_duel.reel_controls.clear()
	# 构造足够长的当前幕房间表供克制武器 roll 读取元素（不落战斗、不结算）
	var rooms: Array[RoomData] = []
	for i in range(80):
		var r := RoomData.new()
		r.kind = "elite"
		r.element = ["ice", "fire", "dark", "light"][i % 4]
		rooms.append(r)
	_duel.ROOMS = rooms


func _power_defs_from_active() -> Array[RewardDefinition]:
	var out: Array[RewardDefinition] = []
	for d in _rs()._draft_result.rewards:
		if d != null and String(d.first_effect_id()) != "weapon_acquire":
			out.append(d)
	return out


func _global_rng_probe_and_build() -> bool:
	# 在相同种子下分别采样「纯 randi 序列」与「夹入两次精英 Draft 构建后的序列」
	var expected: Array[int] = []
	seed(884422)
	for i in range(6):
		expected.append(randi())
	seed(884422)
	_rs().build_elite_draft_view()
	_rs().build_elite_draft_view()
	var actual: Array[int] = []
	for i in range(6):
		actual.append(randi())
	return expected == actual


func _test_elite_draft_quality() -> void:
	_reset_elite_state()
	_check(_rs()._elite_rule_rewrite_pool().size() >= 3, "新档回路/操控强化池非空（含多张可选）")

	var signatures := {}
	var all_three_ok := true
	var all_preflight_ok := true
	var rule_floor_ok := true
	var ug_unique_ok := true
	var frozen_ok := true
	var rng_clean_ok := true
	var total_samples := 0
	var first_key := ""
	var first_ids: Array = []

	for act in [1, 2, 3]:
		for ri in range(10):
			_duel.current_act = act
			_duel.room_index = ri
			_duel.ROOMS[ri].act = act
			# 每次独立采样都用全新 <act>_<room> 键（ri 不重复；必要时清一次缓存覆盖首键）
			if not frozen_ok:
				break
			# 先验证冻结（同一 <act>_<room> 连调两次内容完全一致）
			var v1: Dictionary = _rs().build_elite_draft_view()
			var snap1: Array = []
			for o in v1.get("options", []):
				snap1.append(String((o as Dictionary).get("id", "")))
			var rewards1: Array[RewardDefinition] = _rs()._draft_result.rewards.duplicate()
			var v2: Dictionary = _rs().build_elite_draft_view()
			var snap2: Array = []
			for o in v2.get("options", []):
				snap2.append(String((o as Dictionary).get("id", "")))
			if snap1 != snap2 or snap1.size() != 3:
				frozen_ok = false
			if first_key == "":
				first_key = "%d_%d" % [act, ri]
				first_ids = snap1.duplicate()
			# 再清一次缓存验证未命中冻结缓存的首次生成同样不碰全局 RNG
			_rs()._elite_draft_cache.erase("%d_%d" % [act, ri])
			_rs().elite_counter_offered_acts.erase(act)
			if not _global_rng_probe_and_build():
				rng_clean_ok = false
			var defs: Array[RewardDefinition] = _rs()._draft_result.rewards
			total_samples += 1
			if defs.size() != 3:
				all_three_ok = false
			for d in defs:
				if d == null or not bool(_rs()._draft_resolver.preflight(d).get("ok", false)):
					all_preflight_ok = false
			var powers: Array[RewardDefinition] = _power_defs_from_active()
			var has_rule := false
			var ugs := {}
			var ids_sig: Array = []
			for d in powers:
				if RULE_EFFECTS.has(String(d.first_effect_id())):
					has_rule = true
				var ug: String = _rs()._def_ug(d)
				if ug != "" and ugs.has(ug):
					ug_unique_ok = false
				ugs[ug] = true
				ids_sig.append(String(d.id))
			# 含克制武器的 3 张里强化位为 2 张，不含时为 3 张；保底规则改写都在强化位内
			if not has_rule or powers.is_empty():
				rule_floor_ok = false
			ids_sig.sort()
			signatures["|".join(ids_sig)] = true
			# 恢复 <act>_<room> 缓存供跨键一致性检查无干扰（每个键只测一次）
			_rs()._elite_draft_cache["%d_%d" % [act, ri]] = defs.duplicate()

	_check(all_three_ok, "精英 Draft 跨三幕 30 个 <act>_<room> 恒为 3 张（实测全过=%s）" % str(all_three_ok))
	_check(all_preflight_ok, "精英 Draft 所有候选全部通过 RewardResolver.preflight")
	_check(rule_floor_ok, "精英强化位每次保底至少 1 张未拥有 circuit_acquire / reel_control")
	_check(ug_unique_ok, "精英强化位 unique_group 互不重复（按有效 ug 兜底唯一）")
	_check(frozen_ok, "同 <act>_<room> 重复打开/重进候选完全冻结一致")
	_check(rng_clean_ok, "精英强化抽样与重复构建前后全局 randi 序列逐位不变（零全局 RNG 污染）")
	_check(signatures.size() >= 6, "不同 <act>_<room> 强化组合不再死板相同（30 次抽样出现 %d 种组合签名）" % signatures.size())

	# 场景 2：已集齐全部回路与全部操控 → 规则池枯竭优雅回退，仍恒 3 张合法强化、无重复 ug
	_duel.circuit_system.inventory.clear()
	for cid_k in CircuitSystem.DEFINITIONS.keys():
		_duel.circuit_system.inventory.append(String(cid_k))
	for ctrl_id in ["trash_reroll", "mercy", "slow_ramp", "first_slow", "pair_focus", "triple_tempo", "scrap_guard", "heavy_ward"]:
		_duel.reel_controls[ctrl_id] = true
	_check(_rs()._elite_rule_rewrite_pool().is_empty(), "已集齐全部回路/操控后规则改写池正确枯竭")

	var fb_three := true
	var fb_preflight := true
	var fb_ug_unique := true
	for act in [1, 2, 3]:
		for ri in range(10, 16):
			_duel.current_act = act
			_duel.room_index = ri
			_duel.ROOMS[ri].act = act
			_rs().build_elite_draft_view()
			var defs: Array[RewardDefinition] = _rs()._draft_result.rewards
			if defs.size() != 3:
				fb_three = false
			var ugs := {}
			for d in defs:
				if d == null or not bool(_rs()._draft_resolver.preflight(d).get("ok", false)):
					fb_preflight = false
				var ug: String = _rs()._def_ug(d)
				if ug != "" and ugs.has(ug):
					fb_ug_unique = false
				ugs[ug] = true
	_check(fb_three and fb_preflight, "全拥有回退时仍恒 3 张且每张 preflight.ok == true（无空槽/无死卡）")
	_check(fb_ug_unique, "全拥有回退时所有强化候选 unique_group 不重复")

	# 恢复未拥有状态，避免影响后续缩放测试（防御性清理）
	_reset_elite_state()


# ---------------------------------------------------------------------------
# 2. 生存/经济卡按幕缩放单一真源（展示与结算 100% 一致）
# ---------------------------------------------------------------------------
func _test_act_amount_scaling() -> void:
	var gold_def: RewardDefinition = load(GOLD_DEF_PATH)
	var shield_def: RewardDefinition = load(SHIELD_DEF_PATH)
	_check(gold_def != null and shield_def != null, "两张缩放奖励定义资源可加载")
	if gold_def == null or shield_def == null:
		return
	var gold_amts := [12, 20, 30]
	var shield_amts := [10, 18, 28]
	var all_text_ok := true
	var all_impact_ok := true
	var all_resolve_ok := true
	var all_fallback_ok := true

	for act in [1, 2, 3]:
		_duel.current_act = act
		var want_g: int = int(gold_amts[act - 1])
		var want_s: int = int(shield_amts[act - 1])
		for pair in [[gold_def, want_g, "gold"], [shield_def, want_s, "shield"]]:
			var def: RewardDefinition = pair[0]
			var want := int(pair[1])
			var params: Dictionary = def.effects[0].get("params", {})
			if RewardResolverScript.effective_amount(params, act) != want:
				all_fallback_ok = false
			var opt: Dictionary = RewardPresentation.definition_to_option(def, _duel)
			var num_str := str(want)
			var expected_desc := ("立即获得 %s 金币，可在商店购买装备与补给" % num_str) if String(pair[2]) == "gold" \
				else ("下一场战斗开局获得 %s 护盾" % num_str)
			if String(opt.get("desc", "")) != expected_desc or String(opt.get("result", "")) != expected_desc \
					or not String(opt.get("tooltip", "")).contains(num_str):
				all_text_ok = false
			if int((opt.get("reel_impact", {}) as Dictionary).get("amount", -1)) != want:
				all_impact_ok = false

		# 实际结算 gold
		_duel.gold = 100
		var rg = _rs()._draft_resolver.resolve(gold_def)
		if not rg.ok or _duel.gold != 100 + int(gold_amts[act - 1]):
			all_resolve_ok = false
		# 实际结算 shield（run_shield_next 增量精确等于卡面数值）
		_rs().run_shield_next = 0
		var rs = _rs()._draft_resolver.resolve(shield_def)
		if not rs.ok or int(_rs().run_shield_next) != int(shield_amts[act - 1]):
			all_resolve_ok = false

	_check(all_fallback_ok and RewardResolverScript.effective_amount({"amount": 7}, 3) == 7,
		"静态 effective_amount(params, act) 三幕解析精确且兼容无 act_amounts 旧参数")
	_check(all_text_ok, "三幕下 seed_gold_cache / seed_guardian_ember 卡面 desc/result/tooltip 数字精确匹配 12/20/30 与 10/18/28")
	_check(all_impact_ok, "三幕下 reel_impact.amount 预览数值与实际分档完全一致")
	_check(all_resolve_ok, "RewardResolver.resolve 实际入账金币 / run_shield_next 增量与展示数字 100% 一致")
	_rs().run_shield_next = 0


# ---------------------------------------------------------------------------
# 3. 普通怪循环多样性 & 幕次门禁 & IntentDirector 纪律
# ---------------------------------------------------------------------------
func _list_room_paths() -> Array[String]:
	var out: Array[String] = []
	for f in ResourceLoader.list_directory("res://resources/rooms"):
		if String(f).ends_with(".tres"):
			out.append("res://resources/rooms/" + String(f))
	out.sort()
	return out


func _test_cycle_diversity_and_gates() -> void:
	var paths := _list_room_paths()
	var normal_cnt := 0
	var pure_ah := 0
	var total_battle_rooms := 0
	var lint_ok := true
	var act_gate_rng_ok := true

	# 权重表随机意图幕次门禁走局部 RNG 口径（保存并恢复全局种子状态由测试尾不再依赖 randi 保证）
	seed(20261229)
	for p in paths:
		var r: RoomData = load(p)
		if r == null:
			continue
		total_battle_rooms += 1
		var kind := String(r.kind)
		var act := int(r.act)
		# p0a 同口径：随机加权意图（roll_intent）幕次解锁门禁；非 Boss 按 p0a ①②③ 核验
		if kind == "normal" or kind == "elite":
			for n in range(40):
				var it: Dictionary = _duel.status_system.roll_intent(r)
				var t := String(it.get("type", ""))
				if act == 1 and not (t in ["attack", "heavy"]):
					act_gate_rng_ok = false
				if act < 3 and (t == "steal" or t == "auto_stop"):
					act_gate_rng_ok = false
				if act < 2 and (t == "jam" or t == "lock" or t == "scramble" or t == "attune" or t == "confuse"):
					act_gate_rng_ok = false
			# 权重表纯 attack/heavy 行为族约束（如 heavy_brawler）保持由 p0a 覆盖
			if kind == "normal":
				normal_cnt += 1
				var all_ah := not r.intent_cycle.is_empty()
				for c in r.intent_cycle:
					if not (String(c) in ["attack", "heavy"]):
						all_ah = false
				if all_ah:
					pure_ah += 1

		# 全部带循环房的 IntentDirector 纪律（含回绕）
		var cyc: Array = r.intent_cycle
		if cyc.is_empty():
			continue
		var n := cyc.size()
		var maxs := int(r.max_non_attack_streak)
		var run := 0
		var best_run := 0
		var has_direct := false
		for rep in range(2):
			for item in cyc:
				var tid := String(item)
				if not StatusSystem.INTENT_DEFS.has(tid):
					lint_ok = false
				if tid in DIRECT_TYPES:
					run = 0
					has_direct = true
				else:
					run += 1
					best_run = maxi(best_run, run)
		if maxs > 0 and (best_run > maxs or not has_direct):
			lint_ok = false
		if kind == "normal" or kind == "elite":
			for i in range(n):
				var hits := 0
				var full := 0
				for k in range(3):
					var t2 := String(cyc[(i + k) % n])
					if t2 in DIRECT_TYPES:
						hits += 1
						full += 1
					elif r.compound_intents.has(t2):
						hits += 1
				if kind == "normal" and hits < 2:
					lint_ok = false
				if kind == "elite" and full < 1:
					lint_ok = false
				if kind == "normal" and (String(cyc[i]) in STRONG_TYPES) \
						and (String(cyc[(i + 1) % n]) in STRONG_TYPES):
					lint_ok = false

	_check(normal_cnt == 36, "普通怪总数恰为 36（实测 %d）" % normal_cnt)
	_check(total_battle_rooms >= 61, "扫描到全部战斗房（≥61，实测 %d）" % total_battle_rooms)
	_check(pure_ah * 2 <= normal_cnt,
		"纯 attack/heavy 组合普通怪占比 ≤50%%（实测 %d/%d = %.1f%%）" % [pure_ah, normal_cnt, 100.0 * pure_ah / maxf(1.0, float(normal_cnt))])
	_check(lint_ok, "全部带循环房通过 IntentDirector 连续非攻击上限、三拍直接/复合规则与无连续强控")
	_check(act_gate_rng_ok, "非 Boss 房随机意图权重抽样符合 p0a 幕次门禁（ACT1 仅攻/重、ACT2 无夺轮、干扰按幕解锁）")
