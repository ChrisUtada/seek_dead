extends Node

# ============================================================================
# W05 / W06 HEAD 探针（2026-11-29）
#
# 只测不采用：本套件数字是探针口径，不是 pattern_sample 官方覆盖项，
# 不写入任何官方门禁断言，也不改 W05/W06 的 desc / match_rule /
# effect_params / min_sources / 武器权重。
#
# 口径与 t3_phase3_freq_ab_test 一致：真实转轮带，每列随机取一格，
# 5 固定种子 × 1200 轮，组成率中位数为报告值；固定全局种子，禁止 randomize()。
#
# W05：night_scythe + abyss_staff；HEAD 规则实测；若 >33%，用同一构筑/种子
#      临时把运行时 match_rule 换成“三张暗系武器伤害牌”候选，测完立即还原
#      （只改内存实例，不落盘、不提交候选）。
# W06：两组构筑（iron_sword + mace / iron_sword + battle_axe），另对触发手牌
#      逐手统计：含非无元素武器牌、三张全部同一把武器。
# 真值表（2026-11-29 采用来源约束后）：W06/W05 均声明
#      min_distinct_sources=2，三张同源不再触发；effect_params.min_sources 已删除。
# ============================================================================

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")

const NIGHT_SCYTHE := "res://resources/weapon_templates/night_scythe.tres"
const ABYSS_STAFF := "res://resources/weapon_templates/abyss_staff.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const MACE := "res://resources/weapon_templates/mace.tres"
const BATTLE_AXE := "res://resources/weapon_templates/battle_axe.tres"

const ROUNDS := 1200
const SEEDS := [20261115, 20261116, 20261117, 20261118, 20261119]
const SEED_BASE := 20261115

# 候选（只测）：三张暗系武器伤害牌。测完还原，不写入资源。
const W05_CAND := {"all": [
	{"kind": "damage", "source_element": "dark", "source_kind": "weapon"},
	{"kind": "damage", "source_element": "dark", "source_kind": "weapon"},
	{"kind": "damage", "source_element": "dark", "source_kind": "weapon"},
]}

var _duel
var _rng := RandomNumberGenerator.new()
var _checks := 0
var _fails := 0


func _ready() -> void:
	seed(SEED_BASE)
	await _run()
	print("W56PROBE|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	_duel = scene.instantiate()
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.selected_consumables.clear()
	_duel.selected_skills.clear()
	_duel.growth.perk_ids.clear()
	_duel._reward_system.run_power_bonus = 0
	_duel.enemy_hp = 999999
	_duel.enemy_hp_max = 999999
	_duel.player_hp = 999999
	_duel.player_hp_max = 999999
	_rng.seed = SEED_BASE

	print("=== W05 HEAD（night_scythe + abyss_staff）===")
	_measure("W05|HEAD", [NIGHT_SCYTHE, ABYSS_STAFF], "W05", {}, true)

	print("=== W05 候选（三张暗系武器伤害牌，只测不采用）===")
	_measure("W05|CAND", [NIGHT_SCYTHE, ABYSS_STAFF], "W05", W05_CAND)

	print("=== W06 两组构筑（HEAD）===")
	_measure("W06|A 铁剑+钉锤", [IRON_SWORD, MACE], "W06", {}, true)
	_measure("W06|B 铁剑+战斧", [IRON_SWORD, BATTLE_AXE], "W06", {}, true)

	_truth_tables()
	_duel.queue_free()
	await get_tree().process_frame


func _equip(weapons: Array) -> void:
	_duel.selected_skills.clear()
	_duel.selected_loadout.clear()
	for w in weapons:
		_duel.selected_loadout.append(String(w))
	_duel.selected_charms.clear()
	_duel._confirm_loadout()
	_duel._build_pool(_duel.selected_loadout)
	_duel.frozen_cols.clear()
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_chaos = false
	if _duel._synergy_system != null:
		_duel._synergy_system.refresh()


func _draw_from_strips() -> void:
	_duel.reel_system.build_strips()
	var strips: Array = _duel.reel_system.reel_strips
	for c in 3:
		var strip: Array = strips[c] if strips.size() > c else []
		if strip.is_empty():
			continue
		var cell: Array = strip[_rng.randi_range(0, strip.size() - 1)]
		_duel.grid[c][0] = cell[0]
		_duel.grid_elem[c][0] = String(cell[1]) if cell.size() > 1 else "none"
		var src := String(cell[2]) if cell.size() > 2 else ""
		_duel.reel_system._set_grid_src(c, 0, src)


# override_rule 非空时临时替换运行时 match_rule（内存实例），测完还原。
# collect_w06_stats=true 时对每个触发手牌统计来源分布。
func _measure(label: String, weapons: Array, pattern_id: String,
		override_rule: Dictionary, collect_stats: bool = false) -> Dictionary:
	# 每次测量前重置全局种子：build_strips 的洗带用全局 randi()，
	# 只有从同一全局状态起跑，HEAD 与候选才是同一批带子的配对比较。
	seed(SEED_BASE)
	_equip(weapons)
	var pat = null
	var saved: Dictionary = {}
	if not override_rule.is_empty():
		pat = _duel._pattern_system.get_pattern(pattern_id)
		if pat != null:
			saved = (pat.match_rule as Dictionary).duplicate(true)
			pat.match_rule = override_rule.duplicate(true)
	var rates: Array = []
	var evens: Array = []
	var triggers := 0
	var non_none := 0
	var same_source := 0
	var seed_parts: Array[String] = []
	for s in SEEDS:
		_rng.seed = int(s)
		var hit := 0
		var s_trig := 0
		var s_non := 0
		var s_same := 0
		for i in range(ROUNDS):
			_draw_from_strips()
			_duel.enemy_element = "none"
			_duel.enemy_armor = 0
			var acc: Dictionary = _duel.combat._new_acc()
			_duel.combat._reset_turn_state()
			acc["counts"] = _duel.combat._phase_symbols(acc)
			_duel.combat._apply_patterns(acc)
			if String(acc.get("pattern_equipment", "")) == pattern_id:
				hit += 1
				if collect_stats:
					var st := _hand_stats()
					triggers += 1
					non_none += int(st["non_none"])
					same_source += int(st["same_source"])
					s_trig += 1
					s_non += int(st["non_none"])
					s_same += int(st["same_source"])
		rates.append(100.0 * float(hit) / float(ROUNDS))
		evens.append(float(ROUNDS) / maxf(1.0, float(hit)))
		seed_parts.append("%d/%d" % [s_same, s_trig])
	var med_rate := _median(rates)
	var med_every := _median(evens)
	print("W56PROBE|%s|组成率 %.1f%%|每 %.2f 回合|种子 %s" % [
		label, med_rate, med_every, _join(rates)])
	if collect_stats:
		var pct_nn := 100.0 * float(non_none) / maxf(1.0, float(triggers))
		var pct_ss := 100.0 * float(same_source) / maxf(1.0, float(triggers))
		print("W56PROBE|%s|STATS|触发手牌 %d|含非无元素武器牌 %d（%.1f%%）|三张同一把武器 %d（%.1f%%）|逐种子 单源/触发 %s" % [
			label, triggers, non_none, pct_nn, same_source, pct_ss,
			"/".join(seed_parts)])
	if pat != null and not saved.is_empty():
		pat.match_rule = saved
		_check(JSON.stringify(pat.match_rule) == JSON.stringify(saved),
			"%s 候选规则已还原（%s）" % [pattern_id, JSON.stringify(pat.match_rule)])
	return {"rate": med_rate, "every": med_every, "rates": rates,
		"triggers": triggers, "non_none": non_none, "same_source": same_source}


# 对当前触发手牌逐手统计（3 张支付线）：
#   non_none：是否存在 source_kind=weapon 且 source_element!=none 的牌（第三格可由它顶替）
#   same_source：三张是否全部来自同一把武器（source 非空且唯一）
func _hand_stats() -> Dictionary:
	var cards: Array = MATCHER.cards_from_grid(_duel)
	var non_none := false
	var all_weapon := true
	var srcs := {}
	var count := 0
	for c in cards:
		if not bool(c.get("valid", true)):
			continue
		count += 1
		var sk := String(c.get("source_kind", "resource"))
		if sk == "weapon":
			if String(c.get("source_element", "none")) != "none":
				non_none = true
			srcs[String(c.get("source", ""))] = true
		else:
			all_weapon = false
	var same := count == 3 and all_weapon and srcs.size() == 1 and not srcs.has("")
	return {"non_none": non_none, "same_source": same}


func _truth_tables() -> void:
	var w06 = _duel._pattern_system.get_pattern("W06")
	_check(w06 != null, "W06 资源已注册")
	if w06 == null:
		return
	var rule: Dictionary = w06.match_rule
	var iron_a := _card("iron_slash", "none", "weapon", "none", "iron_sword")
	var iron_b := _card("iron_slash", "none", "weapon", "none", "iron_sword")
	var iron_c := _card("iron_slash", "none", "weapon", "none", "iron_sword")
	var fire_weapon := _card("fire_slash", "fire", "weapon", "fire", "fire_sword")

	_check(MATCHER.solve_rule([iron_a, iron_b, fire_weapon], rule),
		"T1 两张无元素伤害（同一把武器）+ 另一把武器牌 → 命中（两个来源）")
	_check(not MATCHER.solve_rule([iron_a, iron_b, iron_c], rule),
		"T2 三张无元素伤害全部同一把武器 → 不命中（min_distinct_sources=2）")
	for kind in ["gold", "miss", "trash"]:
		var non_weapon := _card(kind, "none", "resource", "none")
		_check(not MATCHER.solve_rule([iron_a, iron_b, non_weapon], rule),
			"T3 %s 顶第三格 → 不命中（第三格必须是武器牌）" % kind)

	# 2026-11-29 采用：来源约束落到 match_rule，死参数 min_sources 已删除。
	_check(int((w06.match_rule as Dictionary).get("min_distinct_sources", 0)) == 2,
		"W06 match_rule 已声明 min_distinct_sources=2")
	_check(not (w06.effect_params as Dictionary).has("min_sources"),
		"W06 effect_params.min_sources 死参数已删除")
	print("W56PROBE|TRUTH|min_distinct_sources=2 生效；min_sources 死参数已删除")


func _card(sym_id: String, elem: String, src_kind: String, src_elem: String,
		src_id: String = "") -> Dictionary:
	return {
		"sym": load("res://resources/symbols/" + sym_id + ".tres"),
		"element": elem,
		"source": src_id,
		"source_kind": src_kind,
		"source_element": src_elem,
		"valid": true,
	}


func _median(values: Array) -> float:
	var a: Array = values.duplicate()
	a.sort()
	var n := a.size()
	if n == 0:
		return 0.0
	if n % 2 == 1:
		return float(a[n / 2])
	return (float(a[n / 2 - 1]) + float(a[n / 2])) * 0.5


func _join(values: Array) -> String:
	var out: Array[String] = []
	for v in values:
		out.append("%.1f%%" % float(v))
	return " / ".join(out)
