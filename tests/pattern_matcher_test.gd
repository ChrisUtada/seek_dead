extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# 牌型匹配器 · Step 0 现状对照（2026-11-15）
# 方案：docs/转轮凑牌战斗重构_24种牌型与制作执行方案_2026-11-15.md §10 Step 0
#
# 本套现在只做一件事：把「当前结算的实际数值」钉成断言。
#
# 为什么要钉数值而不是钉「共鸣被激活了」：
# Step 1 会用 PatternMatcher 复算 G01–G03，Step 2 会用 S01–S06 替换掉现有三条永久装备共鸣。
# 替换期间新旧两套会短暂共存，如果对照只断言「触发了」，那么同一次攻击吃掉两份加成
# 也照样能通过。只有断言最终伤害数值，才能证明删旧效果时没有双份。
#
# 现有覆盖情况：weapon_archetype_test 已经钉了同源三连（72 / 39+21 / 54.6+29.4 / 138）
# 与元素共鸣（charge+1、状态再+1）。本套补的是它没覆盖的两块：
#   A 同族三连（同符号、多来源 → 固定 ×1.5，不使用武器专精倍率）
#   B 三条装备共鸣的真实数值（烈焰 / 冰火二重 / 黎明圣辉）
# ============================================================================

const DAGGER := "res://resources/weapon_templates/dagger.tres"
const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"
const EMBER_SWORD := "res://resources/weapon_templates/ember_sword.tres"
const ICE_STAFF := "res://resources/weapon_templates/ice_staff.tres"
const HOLY_SWORD := "res://resources/weapon_templates/holy_sword.tres"
const DAWN_BOW := "res://resources/weapon_templates/dawn_bow.tres"

const SYM_FIRE_SLASH := "res://resources/symbols/fire_slash.tres"
const SYM_BURN := "res://resources/symbols/burn.tres"
const SYM_HOLY_SLASH := "res://resources/symbols/holy_slash.tres"
const SYM_ICE_CRYSTAL := "res://resources/symbols/ice_crystal.tres"
const SYM_VENOM_BITE := "res://resources/symbols/venom_bite.tres"
const SYM_SHADOW_SLASH := "res://resources/symbols/shadow_slash.tres"

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")
const PATTERN_SYSTEM := preload("res://scripts/battle/pattern_system.gd")
const PATTERN_DATA := preload("res://scripts/battle/pattern_data.gd")
const PATTERN_EFFECTS := preload("res://scripts/battle/pattern_effects.gd")

var _checks := 0
var _fails := 0
var _duel


func _ready() -> void:
	await _run()


func _run() -> void:
	_duel = await _boot()
	if _duel == null:
		_check(false, "战斗场景可实例化")
		_finish()
		return

	print("=== A 现状对照：三连与元素共鸣 ===")
	_test_source_triple()
	_test_family_triple()
	_test_element_resonance()
	_test_single_card()

	print("=== B 现状对照：三条装备共鸣 ===")
	_test_flame_resonance()
	_test_frostfire()
	_test_holy_pair()

	print("=== C 守护：结算入口的既有语义 ===")
	_test_no_extra_swap_state()

	print("=== D Matcher 与现有结算一致 ===")
	_test_matcher_matches_settle()

	print("=== E Matcher 边界 ===")
	_test_matcher_edges()

	print("=== F 牌谱优先级 ===")
	_test_pattern_priority()

	print("=== G S01–S06 资源与解锁条件 ===")
	_test_equipment_patterns()

	print("=== M 六条参数签名 ===")
	_test_param_signatures()

	print("=== L 签名样板 ===")
	_test_signatures()

	print("=== K T01/T03 术式 ===")
	_test_t01_t03()
	_test_t04_t06_priority()
	_test_t07_t09_effects()
	_test_weapon_ledger()
	_test_t10_t12_effects()
	_test_anomaly_suppression()
	_test_u01_u04_effects()
	_test_u02_u03_u05_effects()

	print("=== J W02/W05/W06 效果 ===")
	_test_w02_w05_w06()

	print("=== J2 W08/W09 效果 ===")
	_test_w08_w09_effects()

	print("=== I 三轨隔离 ===")
	_test_tracks()

	print("=== N W03 同符号约束 ===")
	_test_w03_same_symbol()
	_test_w03_pair_matrix()

	print("=== H 牌谱效果真实生效 ===")
	_test_pattern_effects()
	_test_s04_venom()

	_finish()


func _boot():
	var duel = load("res://scenes/duel/duel.tscn").instantiate()
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.selected_consumables.clear()
	duel.selected_charms.clear()
	duel.selected_skills.clear()
	duel.growth.perk_ids.clear()
	duel._reward_system.run_power_bonus = 0
	duel._confirm_loadout()
	# 2026-12-11 夹具迁移：节点模式下不再自动开首房，按资源路径直接进战斗房。
	TestRooms.start_battle(duel)
	duel.reel_system._timer.stop()
	return duel


const SKILL_AEGIS := "res://resources/skills/aegis.tres"
# 2026-11-29：aegis 现在属于 T06（priority 20），通用 T02 的对照技能改用 guard。
const SKILL_GUARD := "res://resources/skills/guard.tres"


func _equip(paths: Array, skills: Array = []) -> void:
	_duel.selected_skills.clear()
	for sk in skills:
		_duel.selected_skills.append(String(sk))
	_duel.selected_loadout.clear()
	for p in paths:
		_duel.selected_loadout.append(String(p))
	_duel._build_pool(_duel.selected_loadout)
	_duel.frozen_cols.clear()
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_chaos = false
	if _duel._synergy_system != null:
		_duel._synergy_system.refresh()


# 铺三格并跑阶段 1（符号计数与贡献）。sources 为空时三个格都用第一个来源。
func _settle(sym_path: String, element: String, sources: Array) -> Dictionary:
	var sym = load(sym_path)
	for r in 3:
		_duel.grid[r][0] = sym
		_duel.grid_elem[r][0] = element
		var src := ""
		if not sources.is_empty():
			src = String(sources[mini(r, sources.size() - 1)])
		_duel.reel_system._set_grid_src(r, 0, src)
	_duel.enemy_element = "none"
	_duel.enemy_armor = 0
	_duel.charge_points = 0
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	acc["counts"] = _duel.combat._phase_symbols(acc)
	return acc


# 三格分别指定符号/元素/来源（同族、清一色、牌谱判定都要用）。
func _settle_cards(syms: Array, elems: Array, sources: Array) -> Dictionary:
	for r in 3:
		_duel.grid[r][0] = load(String(syms[r]))
		_duel.grid_elem[r][0] = String(elems[r])
		_duel.reel_system._set_grid_src(r, 0, String(sources[r]))
	_duel.enemy_element = "none"
	_duel.enemy_armor = 0
	_duel.charge_points = 0
	# 意图固定为 attack：T02 对 heavy/charge 给 +12，不钉住意图会让 +8 断言随机翻车。
	_duel.enemy_intent = {"data": null, "type": "attack", "value": 0}
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	acc["counts"] = _duel.combat._phase_symbols(acc)
	return acc


func _dmg(acc: Dictionary) -> float:
	return float(acc["dmg"]) + float(acc["special"])


# A1：同源三连——三个同族符号来自同一来源，用武器自己的专精倍率。
func _test_source_triple() -> void:
	_equip([FIRE_SWORD])
	var acc: Dictionary = _settle(SYM_FIRE_SLASH, "fire", ["fire_sword"])
	_check(bool(acc["triple"]), "同源三连标记 triple")
	var key := ReelSystem.source_key(SYM_FIRE_SLASH, "fire_sword")
	var crit: float = float(_duel._item_crit_map.get(key, 1.0))
	var flat: float = float(_duel._weapon_power_map.get(key, 0.0))
	_check(flat > 0.0, "武器攻击映射已建立（%.1f）" % flat)
	var expect: float = flat * 3.0 * crit
	_check(is_equal_approx(_dmg(acc), expect),
		"同源三连伤害 = 攻击×3×专精倍率（%.1f，期望 %.1f）" % [_dmg(acc), expect])


# A2：同族三连——同符号、三个不同来源，固定 ×1.5，不吃武器专精倍率。
func _test_family_triple() -> void:
	_equip([FIRE_SWORD, EMBER_SWORD])
	var acc: Dictionary = _settle(SYM_FIRE_SLASH, "fire", ["fire_sword", "ember_sword", "flame_staff"])
	_check(bool(acc["triple"]), "同族三连标记 triple")
	# 同族三连的倍率固定 1.5，而同源用武器专精倍率（本例 2.0），所以两者之比应为 0.75。
	# 不自己推绝对期望值：三个来源的攻击力可能不同，绝对值不该由测试假装知道。
	var single: Dictionary = _settle(SYM_FIRE_SLASH, "fire", ["fire_sword"])
	var src_triple: float = _dmg(single)
	_check(absf(_dmg(acc) / maxf(1.0, src_triple) - 0.75) < 0.02,
		"同族三连 = 同源三连的 0.75 倍（%.1f vs %.1f）" % [_dmg(acc), src_triple])


# A3：元素共鸣——三个不同符号同元素，充能 +1（不替代三连）。
func _test_element_resonance() -> void:
	_equip([FIRE_SWORD])
	var syms := [SYM_FIRE_SLASH, SYM_BURN, SYM_FIRE_SLASH]
	for r in 3:
		_duel.grid[r][0] = load(String(syms[r]))
		_duel.grid_elem[r][0] = "fire"
		_duel.reel_system._set_grid_src(r, 0, "fire_sword" if r != 1 else "")
	_duel.enemy_element = "none"
	_duel.charge_points = 0
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	acc["counts"] = _duel.combat._phase_symbols(acc)
	_check(bool(acc["element_resonance"]), "同元素 3 格标记元素共鸣")
	_check(_duel.charge_points >= 1, "元素共鸣提供充能（%d）" % _duel.charge_points)


# A4：单牌永远有效——1 格也要正常造成伤害，不能要求凑牌型。
func _test_single_card() -> void:
	_equip([FIRE_SWORD])
	for r in 3:
		_duel.grid[r][0] = load(SYM_FIRE_SLASH) if r == 0 else null
		_duel.grid_elem[r][0] = "fire" if r == 0 else "none"
		_duel.reel_system._set_grid_src(r, 0, "fire_sword" if r == 0 else "")
	# 单牌场景：grid 只放一格，另外两格用 trash（不产生伤害）
	var trash = DuelController.TRASH_SYMBOL
	for r in [1, 2]:
		_duel.grid[r][0] = trash
		_duel.grid_elem[r][0] = "none"
		_duel.reel_system._set_grid_src(r, 0, "")
	_duel.enemy_element = "none"
	_duel.charge_points = 0
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	acc["counts"] = _duel.combat._phase_symbols(acc)
	_check(_dmg(acc) > 0.0, "单牌也造成伤害（%.1f）" % _dmg(acc))
	_check(not bool(acc["triple"]), "单牌不算三连")


# B1：烈焰共鸣（2 件火装备）——现状是「只加符号权重，不改伤害」。
# flame_resonance.tres 的 element_boost 为空串，只有 weight_bonus（burn/fire_slash +2.0）；
# element_boost_mult = 1.2 因为绑定的 element_boost 为空而不会被 element_boost() 取用。
# 这条对照很关键：Step 2 要用 S01（烈焰共鸣牌谱）替换它，语义从「更容易摸到」变成「火伤 +25% + 燃烧 +1」，
# 属于真实的机制变化，必须留档。
func _test_flame_resonance() -> void:
	_equip([FIRE_SWORD, FLAME_STAFF])   # 两件 element:fire → 激活
	_check(_duel._synergy_system.active_synergies().size() >= 1, "两件火装备激活烈焰共鸣")
	var sym_fire = load(SYM_FIRE_SLASH)
	var sym_burn = load(SYM_BURN)
	var w_fire: float = _duel._synergy_system.weight_mod(sym_fire)
	var w_burn: float = _duel._synergy_system.weight_mod(sym_burn)
	# Step 2：旧共鸣的数值效果已移除，权重提升与伤害加成都改由牌谱 S01 接管。
	_check(is_equal_approx(w_fire, 0.0) and is_equal_approx(w_burn, 0.0),
		"烈焰共鸣不再加符号权重（%.1f / %.1f）——已由 S01 接管" % [w_fire, w_burn])
	var on: float = _dmg(_settle(SYM_FIRE_SLASH, "fire", ["fire_sword"]))
	var backup: Array = _duel._synergy_system._active.duplicate()
	_duel._synergy_system._active.clear()   # 只关共鸣、其它条件不变
	var off: float = _dmg(_settle(SYM_FIRE_SLASH, "fire", ["fire_sword"]))
	_duel._synergy_system._active.clear()
	_duel._synergy_system._active.append_array(backup)
	_check(is_equal_approx(on, off),
		"烈焰共鸣不再直接改伤害（%.1f / %.1f）——由 S01 牌谱生效" % [on, off])


# B2：冰火二重（冰火各一）→ crit_bonus +0.5，同源三连倍率 2.0 → 2.5。
func _test_frostfire() -> void:
	_equip([FIRE_SWORD, ICE_STAFF])    # element:fire + element:ice → 激活
	var on: float = _dmg(_settle(SYM_FIRE_SLASH, "fire", ["fire_sword"]))
	var backup2: Array = _duel._synergy_system._active.duplicate()
	_duel._synergy_system._active.clear()
	var off: float = _dmg(_settle(SYM_FIRE_SLASH, "fire", ["fire_sword"]))
	_duel._synergy_system._active.clear()
	_duel._synergy_system._active.append_array(backup2)
	# Step 2：crit_bonus 已清空，旧 ×1.25 不再出现；改由 S02 牌谱（穿透转换）接管。
	_check(is_equal_approx(on, off),
		"冰火二重不再改暴击倍率（%.1f / %.1f）——由 S02 接管" % [on, off])


# B3：黎明圣辉（圣辉长剑 + 破晓之弓）→ light 元素倍率 ×1.2。
func _test_holy_pair() -> void:
	_equip([HOLY_SWORD, DAWN_BOW])
	_check(_duel._synergy_system.active_synergies().size() >= 1, "圣辉长剑+破晓之弓激活黎明圣辉")
	var on: float = _dmg(_settle(SYM_HOLY_SLASH, "light", ["holy_sword"]))
	var backup3: Array = _duel._synergy_system._active.duplicate()
	_duel._synergy_system._active.clear()
	var off: float = _dmg(_settle(SYM_HOLY_SLASH, "light", ["holy_sword"]))
	_duel._synergy_system._active.clear()
	_duel._synergy_system._active.append_array(backup3)
	# Step 2：element_boost 已清空，旧 ×1.2 不再出现；改由 S03 牌谱（追加齐射）接管。
	_check(is_equal_approx(on, off),
		"黎明圣辉不再改光伤害（%.1f / %.1f）——由 S03 接管" % [on, off])


# C：守护——停列后直接结算，不允许任何「事后换牌」状态。
# Step 1–6 期间新增字段也要在这里显式登记，避免悄悄引入换牌窗口。
func _test_no_extra_swap_state() -> void:
	var forbidden := ["pending_swap", "awaiting_swap", "swap_tokens", "free_swap_left", "pending_redraw"]
	for name in forbidden:
		_check(_duel.get(name) == null, "不存在事后换牌状态字段 %s" % name)
	# 结算入口存在且是唯一入口：combat.evaluate 会置 turn_resolved
	_check(_duel.combat.has_method("evaluate"), "结算入口是 CombatSystem.evaluate")


# 当前实际条数。新增断言时同步上调：
# 运行时错误会中断函数、静默少检查，只有条数守卫能发现（见 Step 0 记录的假绿问题）。
const EXPECTED_CHECKS := 101


func _ids(patterns: Array) -> Array:
	var out: Array = []
	for p in patterns:
		out.append(String(p.get("id", "")))
	return out


# D：同一手牌，Matcher 的分类必须与现有结算一致（Step 1 的核心验收）。
func _test_matcher_matches_settle() -> void:
	# ① 同源三连
	_equip([FIRE_SWORD])
	var acc: Dictionary = _settle(SYM_FIRE_SLASH, "fire", ["fire_sword"])
	var m: Dictionary = MATCHER.match(MATCHER.cards_from_grid(_duel))
	_check(String(m["triple_kind"]) == "source",
		"同源三连：Matcher 判 source（实际 %s）" % String(m["triple_kind"]))
	_check(_ids(m["patterns"]).has("G01") and _ids(m["patterns"]).has("G02"),
		"同源同时命中 G01（同源刻）与 G02（同族刻）")
	_check(bool(acc["triple"]) == (String(m["triple_kind"]) != ""), "triple 标记与 Matcher 一致")

	# ② 同族三连（三来源各一格）
	_equip([FIRE_SWORD, EMBER_SWORD])
	var acc2: Dictionary = _settle(SYM_FIRE_SLASH, "fire", ["fire_sword", "ember_sword", "flame_staff"])
	var m2: Dictionary = MATCHER.match(MATCHER.cards_from_grid(_duel))
	_check(String(m2["triple_kind"]) == "family",
		"同族三连：Matcher 判 family（实际 %s，有效 %d，牌型 %s）" % [
			String(m2["triple_kind"]), int(m2["valid_count"]), str(_ids(m2["patterns"]))])
	_check(not _ids(m2["patterns"]).has("G01"), "多来源不命中 G01")
	_check(bool(acc2["triple"]), "现有结算也把同族算作 triple")

	# ③ 清一色（三个不同符号同元素）
	_equip([FIRE_SWORD])
	var syms := [SYM_FIRE_SLASH, SYM_BURN, SYM_FIRE_SLASH]
	for r in 3:
		_duel.grid[r][0] = load(String(syms[r]))
		_duel.grid_elem[r][0] = "fire"
		_duel.reel_system._set_grid_src(r, 0, "fire_sword" if r != 1 else "")
	_duel.enemy_element = "none"
	_duel.charge_points = 0
	var acc3: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	acc3["counts"] = _duel.combat._phase_symbols(acc3)
	var m3: Dictionary = MATCHER.match(MATCHER.cards_from_grid(_duel))
	_check(_ids(m3["patterns"]).has("G03") == bool(acc3["element_resonance"]),
		"G03（清一色）与现有 element_resonance 一致")
	_check(String(m3["triple_kind"]) == "", "不同符号不构成三连（实际 %s）" % String(m3["triple_kind"]))


# E：无序 / 重复牌 / 冻结列 / MISS / 无元素 / 来源去重
func _test_matcher_edges() -> void:
	var sym_fire = load(SYM_FIRE_SLASH)
	var sym_burn = load(SYM_BURN)
	var trash = DuelController.TRASH_SYMBOL

	# 无序：三种排列结果一致
	var base := [
		{"sym": sym_fire, "element": "fire", "source": "w", "valid": true},
		{"sym": sym_fire, "element": "fire", "source": "w", "valid": true},
		{"sym": sym_fire, "element": "fire", "source": "w", "valid": true},
	]
	var p1: Dictionary = MATCHER.match(base)
	var p2: Dictionary = MATCHER.match([base[2], base[0], base[1]])
	var p3: Dictionary = MATCHER.match([base[1], base[2], base[0]])
	_check(p1["triple_kind"] == p2["triple_kind"] and p1["triple_kind"] == p3["triple_kind"],
		"无序：三种排列判定一致")
	_check(_ids(p1["patterns"]).size() == _ids(p2["patterns"]).size(),
		"无序：命中牌型数量一致")

	# 重复牌（只有 2 张同族）：不算三连，但两张仍然有效
	var dup := [
		{"sym": sym_fire, "element": "fire", "source": "w", "valid": true},
		{"sym": sym_fire, "element": "fire", "source": "w", "valid": true},
		{"sym": sym_burn, "element": "fire", "source": "w", "valid": true},
	]
	var d: Dictionary = MATCHER.match(dup)
	_check(d["triple_kind"] == "", "两张同族不算三连")
	_check(d["valid_count"] == 3, "三张都算有效牌（%d）" % int(d["valid_count"]))
	_check(_ids(d["patterns"]).has("G03"), "同元素仍命中清一色")

	# 冻结列：那一格不参与，三格变两格 → 没有三连
	var frozen := [
		{"sym": sym_fire, "element": "fire", "source": "w", "valid": false},
		{"sym": sym_fire, "element": "fire", "source": "w", "valid": true},
		{"sym": sym_fire, "element": "fire", "source": "w", "valid": true},
	]
	var f: Dictionary = MATCHER.match(frozen)
	_check(f["valid_count"] == 2, "冻结列算无效牌（有效 %d）" % int(f["valid_count"]))
	_check(f["triple_kind"] == "", "冻结列后不构成三连")
	_check(String(f["reason"]) == "not_enough_valid", "冻结后给出 not_enough_valid")

	# MISS / 废铁：trash 不算有效牌
	var miss := [
		{"sym": trash, "element": "none", "source": "", "valid": true},
		{"sym": sym_fire, "element": "fire", "source": "w", "valid": true},
		{"sym": sym_fire, "element": "fire", "source": "w", "valid": true},
	]
	var mi: Dictionary = MATCHER.match(miss)
	_check(mi["valid_count"] == 2, "MISS/废铁不算有效牌（%d）" % int(mi["valid_count"]))
	_check(mi["triple_kind"] == "", "含废铁不构成三连")

	# 无元素：三格同符号 none → 三连成立，但不命中清一色
	var none_cards := [
		{"sym": sym_fire, "element": "none", "source": "w", "valid": true},
		{"sym": sym_fire, "element": "none", "source": "w", "valid": true},
		{"sym": sym_fire, "element": "none", "source": "w", "valid": true},
	]
	var nc: Dictionary = MATCHER.match(none_cards)
	_check(nc["triple_kind"] == "source", "无元素仍可构成三连")
	_check(not _ids(nc["patterns"]).has("G03"), "none 不构成清一色")

	# 来源去重：同符号同来源 = 同源；同符号多来源 = 同族
	var one_src: Dictionary = MATCHER.match(base)
	_check(one_src["triple_kind"] == "source", "单一来源 = 同源刻")
	var multi_src := [
		{"sym": sym_fire, "element": "fire", "source": "a", "valid": true},
		{"sym": sym_fire, "element": "fire", "source": "b", "valid": true},
		{"sym": sym_fire, "element": "fire", "source": "c", "valid": true},
	]
	var ms: Dictionary = MATCHER.match(multi_src)
	_check(ms["triple_kind"] == "family", "三个不同来源 = 同族刻（实际 %s）" % String(ms["triple_kind"]))
	# 空来源（技能符号）不能算同源刻
	var no_src := [
		{"sym": sym_fire, "element": "fire", "source": "", "valid": true},
		{"sym": sym_fire, "element": "fire", "source": "", "valid": true},
		{"sym": sym_fire, "element": "fire", "source": "", "valid": true},
	]
	_check(String(MATCHER.match(no_src)["triple_kind"]) == "family", "空来源只算同族，不算同源")


# F：装备牌谱每回合至多一条；priority 降序、同优先级 id 升序；连携优先
func _test_pattern_priority() -> void:
	var sys = PATTERN_SYSTEM.new()
	var p_low = PATTERN_DATA.new()
	p_low.id = "S_LOW"; p_low.priority = 1; p_low.kind = "equipment"; p_low.assist_allowed = true
	var p_hi_a = PATTERN_DATA.new()
	p_hi_a.id = "S_HI_A"; p_hi_a.priority = 9; p_hi_a.kind = "equipment"; p_hi_a.assist_allowed = true
	var p_hi_b = PATTERN_DATA.new()
	p_hi_b.id = "S_HI_B"; p_hi_b.priority = 9; p_hi_b.kind = "equipment"; p_hi_b.assist_allowed = true
	var p_g = PATTERN_DATA.new()
	p_g.id = "G01"; p_g.priority = 100; p_g.kind = "universal"
	for p in [p_low, p_hi_a, p_hi_b, p_g]:
		sys.register(p)
	_check(sys.all_patterns().size() == 4, "注册 4 条牌谱")

	var matched := ["S_LOW", "S_HI_A", "S_HI_B", "G01"]
	var unlocked: Array = sys.all_patterns()
	var pick = sys.resolve_equipment(matched, unlocked)
	_check(pick != null and String(pick.id) == "S_HI_A",
		"同优先级按 id 升序取第一条（%s）" % ("null" if pick == null else String(pick.id)))
	# 通用牌型即使 priority 更高，也不参与「装备一条」的竞争
	_check(pick != null and not bool(pick.is_universal()), "通用牌型不进装备选择")
	var uni: Array = sys.resolve_universal(matched, unlocked)
	_check(uni.size() == 1 and String(uni[0].id) == "G01", "通用牌型独立返回")
	# 连携指定的牌谱优先
	var assisted = sys.resolve_equipment(matched, unlocked, "S_LOW")
	_check(assisted != null and String(assisted.id) == "S_LOW", "连携已确定的牌谱优先")
	# 没有命中时不挑任何装备牌谱
	_check(sys.resolve_equipment([], unlocked) == null, "无命中时返回 null（不硬塞）")
	# 补牌候选：排除已命中的
	var cands: Array = sys.assist_candidates(unlocked, ["S_HI_A"])
	var cand_ids: Array = []
	for c in cands:
		cand_ids.append(String(c.id))
	_check(not cand_ids.has("S_HI_A") and cand_ids.has("S_LOW"), "补牌候选排除已命中的牌谱")


# G：Step 1 第 5 点——S01–S03 的资源就位、解锁条件正确。
# 效果实装在 Step 2（本轮故意不动旧共鸣的结算），所以这里只验数据与解锁。
func _test_equipment_patterns() -> void:
	var sys = PATTERN_SYSTEM.new()
	for f in ["w01_flame_resonance", "s02_frostfire_dual", "w04_holy_volley", "w03_venom_burst"]:
		var pd = load("res://resources/patterns/%s.tres" % f)
		_check(pd != null, "牌谱资源可加载 %s" % f)
		if pd != null:
			sys.register(pd)
	_check(sys.all_patterns().size() == 4, "注册 W01/W03/W04 与签名候选 SIG02（%d）" % sys.all_patterns().size())

	var tag_of := func(path: String) -> Array:
		var wd = load(path)
		if wd == null:
			return []
		var out: Array = []
		for t in (wd.family_tags as Array):
			out.append(String(t))
		var e := String(wd.element)
		if e != "" and e != "none":
			out.append("element:" + e)
		return out

	# S01 需要两件火装备
	_check(not bool(sys.get_pattern("W01").unlocked([FIRE_SWORD], tag_of)),
		"单件火装备不解锁 S01")
	_check(bool(sys.get_pattern("W01").unlocked([FIRE_SWORD, FLAME_STAFF], tag_of)),
		"两件火装备解锁 S01")
	# S02 已于 2026-12-03 移入 retired 轨：资源保留，但系统不再把它当作可用牌谱。
	var sig02 = sys.get_pattern("SIG02")
	_check(sig02 != null and String(sig02.track) == "retired",
		"S02 资源保留且 track=retired（%s）" % (String(sig02.track) if sig02 != null else "<null>"))
	# S03 按精确路径；2026-12-01 起补 element:light 标签通道（任意一件光系武器）
	_check(bool(sys.get_pattern("W04").unlocked([HOLY_SWORD, DAWN_BOW], tag_of)),
		"圣辉长剑+破晓之弓解锁 S03")
	_check(bool(sys.get_pattern("W04").unlocked(
		["res://resources/weapon_templates/sunforged_blade.tres", DAWN_BOW], tag_of)),
		"日铸圣剑+破晓之弓解锁 S03（element:light 通道）")
	_check(bool(sys.get_pattern("W04").unlocked([HOLY_SWORD, FIRE_SWORD], tag_of)),
		"任意一件光系武器即可解锁 S03（element:light，2026-12-01）")
	_check(not bool(sys.get_pattern("W04").unlocked([FIRE_SWORD, FLAME_STAFF], tag_of)),
		"无光系武器不解锁 S03")
	# 解锁集只返回满足条件的
	var unlocked: Array = sys.unlocked_patterns([FIRE_SWORD, ICE_STAFF], tag_of)
	var ids: Array = []
	for p in unlocked:
		ids.append(String(p.id))
	# 火+冰各一件：retired 的 S02 不再进入解锁集；S01 需要两件火，不满足；S03 需要指定光系武器，不满足
	_check(not ids.has("SIG02") and not ids.has("W01") and not ids.has("W04"),
		"火+冰各一件不解锁 retired S02（%s）" % str(ids))


# H：S01 / S05 的效果必须真的写进累计器（Step 2 的核心）。
func _test_pattern_effects() -> void:
	# —— S01 烈焰共鸣：火斩 + 燃烧 + 任意火，本轮火系伤害 +25% ——
	_equip([FIRE_SWORD, FLAME_STAFF])
	var acc: Dictionary = _settle_cards(
		[SYM_FIRE_SLASH, SYM_BURN, SYM_FIRE_SLASH],
		["fire", "fire", "fire"],
		["fire_sword", "fire_sword", "flame_staff"])
	var fire_before: float = float((acc["dmg_by_elem"] as Dictionary).get("fire", 0.0))
	var dmg_before: float = float(acc["dmg"]) + float(acc["special"])
	_duel.combat._apply_patterns(acc)
	var dmg_after: float = float(acc["dmg"]) + float(acc["special"])
	_check(String(acc.get("pattern_equipment", "")) == "W01",
		"S01 被判定为生效牌谱（%s）" % String(acc.get("pattern_equipment", "")))
	_check(dmg_after > dmg_before, "S01 提高本轮伤害（%.1f → %.1f）" % [dmg_before, dmg_after])
	# 火焰剑在场 → SIG_W01_FIRESWORD 生效，倍率从 1.25 提到 1.30
	_check(String(acc.get("pattern_signature", "")) == "SIG_W01_FIRESWORD",
		"火焰剑签名生效（%s）" % String(acc.get("pattern_signature", "")))
	_check(absf((dmg_after - dmg_before) - fire_before * 0.30) < 1.0,
		"W01 带签名时火系伤害 +30%%（+%.1f，期望 %.1f）" % [dmg_after - dmg_before, fire_before * 0.30])
	# 换一对无签名的火武器，验证基础 25%（cinder_cleaver 自 2026-12-03 起带签名，改用 cinder_saber）
	_equip(["res://resources/weapon_templates/cinder_saber.tres",
		"res://resources/weapon_templates/cinder_hatchet.tres"])
	var acc_b: Dictionary = _settle_cards(
		[SYM_FIRE_SLASH, SYM_BURN, SYM_FIRE_SLASH],
		["fire", "fire", "fire"],
		["cinder_saber", "cinder_saber", "cinder_hatchet"])
	var fire_b: float = float((acc_b["dmg_by_elem"] as Dictionary).get("fire", 0.0))
	var dmg_b: float = float(acc_b["dmg"]) + float(acc_b["special"])
	_duel.combat._apply_patterns(acc_b)
	_check(String(acc_b.get("pattern_signature", "")) == "", "无高阶火武器时不触发签名")
	_check(absf(((float(acc_b["dmg"]) + float(acc_b["special"])) - dmg_b) - fire_b * 0.25) < 1.0,
		"W01 无签名时火系伤害 +25%%（基础值）")
	# 牌谱新增的状态写在 pattern_status（status_stacks 在 _phase_defense 已落地过）
	_check(int((acc.get("pattern_status", {}) as Dictionary).get("burn", 0)) > 0,
		"S01 给燃烧加层（%d）" % int((acc.get("pattern_status", {}) as Dictionary).get("burn", 0)))
	# 演出：牌谱触发时横幅入队（2026-11-16 远端改为「结算入队、表现时统一播放」，
	# 配合「回合结算与表现分离」的重构；这里断言队列内容，不断言即时创建节点）
	var banners: Array = acc.get("pending_banners", [])
	_check(banners.size() > 0, "牌谱触发时横幅已入队（%d 条）" % banners.size())
	if banners.size() > 0:
		var btext := String((banners[0] as Dictionary).get("text", ""))
		_check(btext.find("W01") >= 0, "横幅文本含牌谱 id（%s）" % btext)
	# 常驻面板暂时关闭显示（实机上字号过大、遮挡左上 UI）。这里钉住「默认不显示」，
	# 防止以后不小心又打开却没调整表现。实现与数据层保留，开关见 battle_hud.PATTERN_TRAY_ENABLED。
	var tray = _duel.hud.get("_pattern_tray")
	_check(tray == null, "常驻面板默认不显示（实机遮挡问题待表现方案）")

	# —— 装备不足时不触发 ——
	_equip([FIRE_SWORD])
	var acc2: Dictionary = _settle_cards(
		[SYM_FIRE_SLASH, SYM_BURN, SYM_FIRE_SLASH],
		["fire", "fire", "fire"],
		["fire_sword", "fire_sword", "fire_sword"])
	_duel.combat._apply_patterns(acc2)
	_check(String(acc2.get("pattern_equipment", "")) == "",
		"单件火装备不触发 S01（%s）" % String(acc2.get("pattern_equipment", "")))

	# —— S05/S06 已退役：它们的 effect_id 不再被分发，牌谱也不在武器轨 ——
	var retired := 0
	for f in DirAccess.get_files_at("res://resources/patterns"):
		if f.ends_with(".tres"):
			var pd2 = load("res://resources/patterns/" + f)
			if pd2 != null and (String(pd2.id) == "S05" or String(pd2.id) == "S06"):
				retired += 1
	_check(retired == 0, "S05/S06 资源已删除（残留 %d）" % retired)


# H2：S04 毒爆连携——按 StatusSystem 真实口径算「毒 tick 的 50%」，且不消耗毒层。
func _test_s04_venom() -> void:
	var poison_weapon := "res://resources/weapon_templates/blight_spear.tres"
	var poison_weapon2 := "res://resources/weapon_templates/corrosive_bow.tres"
	var sym_venom := "res://resources/symbols/venom_bite.tres"
	_equip([poison_weapon, poison_weapon2])
	_duel.enemy_status.clear()
	_duel.enemy_status["poison"] = 4          # 先有 4 层
	var acc: Dictionary = _settle_cards([sym_venom, sym_venom, sym_venom],
		["poison", "poison", "poison"], ["blight_spear", "corrosive_bow", "blight_spear"])
	_duel.combat._apply_patterns(acc)
	_check(String(acc.get("pattern_equipment", "")) == "W03",
		"S04 被判定为生效牌谱（%s）" % String(acc.get("pattern_equipment", "")))
	# 层数：+2
	var ps: Dictionary = acc.get("pattern_status", {})
	_check(int(ps.get("poison", 0)) == 2, "S04 中毒 +2 层（%d）" % int(ps.get("poison", 0)))
	# 即时伤害 = (现有4 + 新增2) × base × 元素倍率 × 护符 × 50%
	var base := float(_duel.status_system.status_base("poison"))
	var mult: float = ElementCounter.multiplier("poison", String(_duel.enemy_element))
	var expect := 6.0 * base * mult * 0.5
	_check(float(acc["pierce"]) >= expect - 0.5,
		"S04 立即结算毒 tick 的 50%%（穿透 %.1f，期望 ≥%.1f）" % [float(acc["pierce"]), expect])
	# 不消耗毒层：+2 落地后是 6，即时结算没有再扣层（若是「消耗型」会小于 6）
	_check(int(_duel.enemy_status.get("poison", 0)) == 6,
		"S04 中毒 +2 落地且即时结算不消耗层数（4 → %d，期望 6）" % int(_duel.enemy_status.get("poison", 0)))


# M：六条纯参数签名——效果值必须真的被改写，且两把武器各带签名时有确定的裁决。
func _test_param_signatures() -> void:
	var W := "res://resources/weapon_templates/"
	var SYM_SHADOW := "res://resources/symbols/shadow_slash.tres"
	# 先确认这些签名真的被注册（tres 解析失败会静默跳过）
	var sig_ids: Array = []
	for pd in _duel._pattern_system.by_track("signature"):
		sig_ids.append(String(pd.id))
	_check(sig_ids.size() >= 11, "签名资源全部注册（%d 个：%s）" % [sig_ids.size(), str(sig_ids)])
	# —— 火焰剑 × W01：余烬处决（+30%，燃烧 +1）。
	# 余烬长剑签名 SIG_W01_EMBER 已随 ember_sword 归档，不再参与匹配（T3 阶段 1）；
	# 同装两把武器时由火焰剑签名接管，避免本条参数签名用例失效。
	# C1（2026-11-28）第三条件收紧为 {"source":"fire_sword"}（来源 id，非路径）：
	# 牌型必须实际含至少一张火焰剑来源牌；此处把燃烧牌改为火焰剑来源，
	# 使 A/B/C 三条条件能各分配到一张不同牌。
	_equip([W+"ember_sword.tres", W+"fire_sword.tres"])
	var a: Dictionary = _settle_cards([SYM_BURN, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["fire", "none", "none"], ["fire_sword", "ember_sword", "fire_sword"])
	var fire_a: float = float((a["dmg_by_elem"] as Dictionary).get("fire", 0.0))
	var d_a: float = float(a["dmg"]) + float(a["special"])
	_duel.combat._apply_patterns(a)
	_check(String(a.get("pattern_signature", "")) == "SIG_W01_FIRESWORD",
		"火焰剑签名生效、已归档的余烬长剑签名不参与（%s）" % String(a.get("pattern_signature", "")))
	_check(absf(((float(a["dmg"]) + float(a["special"])) - d_a) - fire_a * 0.30) < 1.0,
		"火焰剑把火伤加成提到 +30%%")
	_check(int((a.get("pattern_status", {}) as Dictionary).get("burn", 0)) == 1, "燃烧 +1")

	# —— 冰霜枪 × W02：霜冻 +3，阈值 3 ——
	_equip([W+"ice_gun.tres", W+"ice_staff.tres"])
	_duel.enemy_status.clear()
	_duel.enemy_status["frost"] = 0
	_duel._pattern_enemy_atk_mult = 1.0
	# 阶段 2 冰系批（2026-11-27）：W02 要求两张冰伤 + 其中一张为冰霜晶弹（ice_crystal）；
	# 签名 SIG_W02_ICEGUN 额外要求出现霜棘（glacier_spear）。
	# 2026-12-01 决胜规则：同基础多签名先比来源牌数（哪把专属武器出的牌多）。
	# 本手牌指向 ice_gun 的来源 2 张 > ice_staff 1 张，冰霜枪签名按新规则生效。
	var b: Dictionary = _settle_cards(["res://resources/symbols/glacier_spear.tres", "res://resources/symbols/ice_crystal.tres", "res://resources/symbols/ice_crystal.tres"],
		["ice", "ice", "ice"], ["ice_gun", "ice_gun", "ice_staff"])
	_duel.combat._apply_patterns(b)
	_check(String(b.get("pattern_signature", "")) == "SIG_W02_ICEGUN",
		"冰霜枪签名生效（%s）" % String(b.get("pattern_signature", "")))
	_check(int((b.get("pattern_status", {}) as Dictionary).get("frost", 0)) == 3, "霜冻 +3")
	_check(is_equal_approx(float(_duel._pattern_enemy_atk_mult), 0.85), "冰霜枪阈值 3 层即削弱到 ×0.85")

	# —— 冰川巨剑 × W02：×0.6 ——
	_equip([W+"glacier_greatsword.tres", W+"ice_staff.tres"])
	_duel.enemy_status.clear()
	_duel.enemy_status["frost"] = 4
	_duel._pattern_enemy_atk_mult = 1.0
	var c: Dictionary = _settle_cards(["res://resources/symbols/frost_slash.tres", "res://resources/symbols/ice_crystal.tres", "res://resources/symbols/ice_crystal.tres"],
		["ice", "ice", "ice"], ["glacier_greatsword", "glacier_greatsword", "ice_staff"])
	_duel.combat._apply_patterns(c)
	_check(String(c.get("pattern_signature", "")) == "SIG_W02_GLACIER",
		"冰川巨剑签名生效（%s）" % String(c.get("pattern_signature", "")))
	_check(is_equal_approx(float(_duel._pattern_enemy_atk_mult), 0.6), "冰川巨剑把敌方攻击压到 ×0.6")

	# —— 瘟疫收割者 × W03：中毒 +3、即时 60% ——
	_equip([W+"plague_reaper.tres", W+"corrosive_bow.tres"])
	_duel.enemy_status.clear()
	_duel.enemy_status["poison"] = 4
	var d: Dictionary = _settle_cards(["res://resources/symbols/venom_bite.tres", "res://resources/symbols/venom_bite.tres", "res://resources/symbols/venom_bite.tres"],
		["poison", "poison", "poison"], ["plague_reaper", "plague_reaper", "corrosive_bow"])
	_duel.combat._apply_patterns(d)
	_check(String(d.get("pattern_signature", "")) == "SIG_W03_REAPER",
		"瘟疫收割者签名生效（%s）" % String(d.get("pattern_signature", "")))
	_check(int((d.get("pattern_status", {}) as Dictionary).get("poison", 0)) == 3, "中毒 +3")

	# —— 蚀日之刃 × W05：35% / 处决线 60% ——
	_equip([W+"eclipse_blade.tres", W+"night_scythe.tres"])
	_duel.enemy_hp = 800          # 80%：高于签名的处决线 60% → 走 pierce_ratio 0.35
	_duel.enemy_hp_max = 1000
	var e: Dictionary = _settle_cards(["res://resources/symbols/shadow_slash.tres", "res://resources/symbols/shadow_slash.tres", "res://resources/symbols/shadow_slash.tres"],
		["dark", "dark", "dark"], ["eclipse_blade", "night_scythe", "eclipse_blade"])
	var bucket_e: float = float((e["dmg_bucket_by_elem"] as Dictionary).get("dark", 0.0))
	var dmg_e: float = float(e["dmg"])
	_duel.combat._apply_patterns(e)
	# 两把武器各带签名（蚀日之刃 epic / 夜幕镰刀 rare），同 prio 20 → 按 id 升序 ECLIPSE 胜，裁决必须确定
	_check(String(e.get("pattern_signature", "")) == "SIG_W05_ECLIPSE",
		"两把暗武器都有签名时裁决确定（%s）" % String(e.get("pattern_signature", "")))
	_check(absf((dmg_e - float(e["dmg"])) - bucket_e * 0.35) < 1.0,
		"蚀日之刃常态转移 35%" )
	# 处决线以下（签名把阈值提到 60%）→ 走 exec_ratio 0.6
	_duel.enemy_hp = 500
	var e2: Dictionary = _settle_cards([SYM_SHADOW, SYM_SHADOW, SYM_SHADOW],
		["dark", "dark", "dark"], ["eclipse_blade", "night_scythe", "eclipse_blade"])
	var bucket_e2: float = float((e2["dmg_bucket_by_elem"] as Dictionary).get("dark", 0.0))
	var dmg_e2: float = float(e2["dmg"])
	_duel.combat._apply_patterns(e2)
	_check(absf((dmg_e2 - float(e2["dmg"])) - bucket_e2 * 0.6) < 1.0,
		"蚀日之刃处决线（HP 50%% < 阈值 60%%）转移 60%%")

	# —— 处刑巨斧 × W06：+35% ——
	_equip([W+"executioner_axe.tres", W+"iron_sword.tres"])
	_duel.enemy_hp = 1000
	_duel.enemy_hp_max = 1000
	var f: Dictionary = _settle_cards([SYM_FIRE_SLASH, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["none", "none", "none"], ["executioner_axe", "iron_sword", "executioner_axe"])
	var none_f: float = float((f["dmg_by_elem"] as Dictionary).get("none", 0.0))
	var dmg_f: float = float(f["dmg"])
	_duel.combat._apply_patterns(f)
	_check(String(f.get("pattern_signature", "")) == "SIG_W06_EXECAXE",
		"处刑巨斧签名生效（%s）" % String(f.get("pattern_signature", "")))
	_check(absf((float(f["dmg"]) - dmg_f) - none_f * 0.35) < 1.0, "处刑巨斧无元素伤害 +35%")


# L：四条签名样板——绝对零度 × W02、焚世法杖 × W01、卸下即失效、不要求第三把武器。
func _test_signatures() -> void:
	var AZ := "res://resources/weapon_templates/absolute_zero.tres"
	var ICE_GUN := "res://resources/weapon_templates/ice_gun.tres"
	var FROST_BLADE := "res://resources/weapon_templates/frost_blade.tres"
	var ICE_STAFF := "res://resources/weapon_templates/ice_staff.tres"
	var FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"
	var SYM_ICE := "res://resources/symbols/ice_crystal.tres"
	var SYM_FLAME_SPECIAL := "res://resources/symbols/flame_special.tres"
	var SYM_EMBER_SPARK := "res://resources/symbols/ember_spark.tres"

	# —— 绝对零度 × W02：霜冻 +3、敌方攻击 ×0.7 ——
	_equip([AZ, ICE_GUN])
	_duel.enemy_status.clear()
	_duel.enemy_status["frost"] = 2
	_duel._pattern_enemy_atk_mult = 1.0
	# 签名 SIG_W02_ZERO 额外要求出现冰弹（ice_shot，来自冰霜枪）。
	var az: Dictionary = _settle_cards([SYM_ICE, SYM_ICE, "res://resources/symbols/ice_shot.tres"],
		["ice", "ice", "ice"], ["absolute_zero", "absolute_zero", "ice_gun"])
	_duel.combat._apply_patterns(az)
	_check(String(az.get("pattern_signature", "")) == "SIG_W02_ZERO",
		"绝对零度签名生效（%s）" % String(az.get("pattern_signature", "")))
	_check(int((az.get("pattern_status", {}) as Dictionary).get("frost", 0)) == 3,
		"签名把霜冻提高到 +3（%d）" % int((az.get("pattern_status", {}) as Dictionary).get("frost", 0)))
	_check(is_equal_approx(float(_duel._pattern_enemy_atk_mult), 0.7),
		"签名把敌方攻击削弱提高到 ×0.7（%.2f）" % float(_duel._pattern_enemy_atk_mult))
	# 只带两把武器，不依赖第三个槽
	_check(_duel.selected_loadout.size() == 2, "签名只需两把武器（%d）" % _duel.selected_loadout.size())

	# —— 焚世法杖 × W01：需要余烬迸发出现（2026-11-29 起）；同基础多签名按来源牌数决胜 ——
	# 阶段 2 第 1 批后火系签名不再依赖燃烧牌，改用两张火系伤害牌（火斩）＋余烬迸发凑牌。
	# 2026-12-01：来源牌数先于 priority；本手牌 flame_staff 2 张 > fire_sword 1 张，火焰法杖签名生效。
	_equip([FLAME_STAFF, FIRE_SWORD])
	var fs: Dictionary = _settle_cards([SYM_FIRE_SLASH, SYM_EMBER_SPARK, SYM_FIRE_SLASH],
		["fire", "fire", "fire"], ["flame_staff", "flame_staff", "fire_sword"])
	var fire_before: float = float((fs["dmg_by_elem"] as Dictionary).get("fire", 0.0))
	var dmg_before_fs: float = float(fs["dmg"]) + float(fs["special"])
	_duel.combat._apply_patterns(fs)
	_check(String(fs.get("pattern_signature", "")) == "SIG_W01_FLAMESTAFF",
		"火焰法杖签名优先于火焰剑签名（%s）" % String(fs.get("pattern_signature", "")))
	_check(absf(((float(fs["dmg"]) + float(fs["special"])) - dmg_before_fs) - fire_before * 0.40) < 1.5,
		"火焰法杖签名把火系加成提到 +40%")

	# —— 圣辉长剑 × W04：齐射 50% → 80%（光系补了 rare 后才有这条签名） ——
	var DAWN_BOW := "res://resources/weapon_templates/dawn_bow.tres"
	var HOLY_SWORD := "res://resources/weapon_templates/holy_sword.tres"
	var SYM_DAWN := "res://resources/symbols/dawn_bolt.tres"
	_equip([HOLY_SWORD, DAWN_BOW])
	var hv: Dictionary = _settle_cards([SYM_HOLY_SLASH, SYM_DAWN, SYM_HOLY_SLASH],
		["light", "light", "light"], ["holy_sword", "dawn_bow", "holy_sword"])
	_duel.combat._apply_patterns(hv)
	_check(String(hv.get("pattern_signature", "")) == "SIG_W04_HOLYSWORD",
		"圣辉长剑 × W04 签名生效（%s）" % String(hv.get("pattern_signature", "")))
	_check(float(hv["pierce"]) > 0.0, "W04 齐射进入穿透（%.0f）" % float(hv["pierce"]))

	# —— 签名随专属武器走：携带即生效，卸下即失效（全解锁，无习得环节） ——
	_equip([FIRE_SWORD, FLAME_STAFF])
	var with_key: Dictionary = _settle_cards([SYM_BURN, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["fire", "none", "none"], ["fire_sword", "fire_sword", "flame_staff"])
	_duel.combat._apply_patterns(with_key)
	_check(String(with_key.get("pattern_signature", "")) == "SIG_W01_FIRESWORD",
		"携带专属武器时签名生效（%s）" % String(with_key.get("pattern_signature", "")))
	# 换一对不带签名的火武器：签名因缺少专属武器而失效（cinder_cleaver 已带签名，改用 cinder_saber）
	_equip(["res://resources/weapon_templates/cinder_saber.tres",
		"res://resources/weapon_templates/cinder_hatchet.tres"])
	var without_key: Dictionary = _settle_cards([SYM_BURN, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["fire", "none", "none"], ["cinder_saber", "cinder_saber", "cinder_hatchet"])
	_duel.combat._apply_patterns(without_key)
	_check(String(without_key.get("pattern_signature", "")) == "",
		"卸下专属武器后签名失效（%s）" % String(without_key.get("pattern_signature", "")))
	_check(String(without_key.get("pattern_equipment", "")) == "W01",
		"基础牌谱仍然生效（%s）" % String(without_key.get("pattern_equipment", "")))


# K：T01 增伤术式（只强化武器）与 T03 恢复术式（满血不激活）。
func _test_t01_t03() -> void:
	var SKILL_POWER := "res://resources/skills/focus.tres"       # 蓄势：buff_effect = power
	var SKILL_HEAL := "res://resources/skills/herbal_tonic.tres"  # 草药汤：kind = heal
	var power_sym := String((load(SKILL_POWER) as SkillData).symbol.resource_path)
	var heal_sym := String((load(SKILL_HEAL) as SkillData).symbol.resource_path)

	# —— T01：power 技能 + 武器伤害牌 + 武器牌 ——
	_equip([FIRE_SWORD, FLAME_STAFF], [SKILL_POWER])
	_duel.enemy_hp = 1000
	_duel.enemy_hp_max = 1000
	var a1: Dictionary = _settle_cards([power_sym, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["none", "none", "none"], ["skill:focus", "fire_sword", "flame_staff"])
	var dmg_before1: float = float(a1["dmg"]) + float(a1["special"])
	var shield_before1 := float(a1["shield"])
	var status_before1 := JSON.stringify(a1.get("pattern_status", {}))
	var total1 := 0.0
	for e in (a1["dmg_by_elem"] as Dictionary):
		total1 += float(a1["dmg_by_elem"][e])
	_duel.combat._apply_patterns(a1)
	_check(String(a1.get("pattern_skill", "")) == "T01",
		"power 技能触发 T01（实际 %s）" % String(a1.get("pattern_skill", "")))
	var bonus1: float = (float(a1["dmg"]) + float(a1["special"])) - dmg_before1
	_check(absf(bonus1 - total1 * 0.15) < 1.0,
		"T01 武器伤害 +15%%（+%.1f，期望 %.1f）" % [bonus1, total1 * 0.15])
	# A2（2026-11-29 power_support 扩参后）：默认参数下护盾与状态逐项不变。
	_check(is_equal_approx(float(a1["shield"]), shield_before1),
		"T01 默认参数不改护盾（%.1f → %.1f）" % [shield_before1, float(a1["shield"])])
	_check(JSON.stringify(a1.get("pattern_status", {})) == status_before1,
		"T01 默认参数不追加状态（%s）" % JSON.stringify(a1.get("pattern_status", {})))

	# —— T03：未满血时激活，治疗 +25% ——
	_equip([DAGGER, FIRE_SWORD], [SKILL_HEAL])
	_duel.player_hp_max = 100
	_duel.player_hp = 50
	var a3: Dictionary = _settle_cards([heal_sym, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["none", "none", "none"], ["skill:herbal_tonic", "dagger", "fire_sword"])
	var heal_before: float = float(a3["heal"])
	_duel.combat._apply_patterns(a3)
	_check(String(a3.get("pattern_skill", "")) == "T03",
		"未满血时 heal 技能触发 T03（实际 %s）" % String(a3.get("pattern_skill", "")))
	_check(heal_before > 0.0 and float(a3["heal"]) > heal_before,
		"T03 提升本轮治疗（%.1f → %.1f）" % [heal_before, float(a3["heal"])])
	_check(bool(a3.get("recovery_purify", false)) == bool(_duel.debuffs.active.size() > 0),
		"HP≤50% 时标记净化（当前有减益时才算成功）")

	# —— T03 低血线真的移除一个减益（purify_one） ——
	_duel.debuffs.reset()
	_duel.debuffs.apply(_duel, "blind", 2)          # 干扰类，优先被净化
	_duel.debuffs.apply(_duel, "weak", 2)           # 状态类，排在后面
	_check(_duel.debuffs.has("blind") and _duel.debuffs.has("weak"), "测试前两个减益都在")
	_duel.player_hp_max = 100
	_duel.player_hp = 40
	var a3p: Dictionary = _settle_cards([heal_sym, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["none", "none", "none"], ["skill:herbal_tonic", "dagger", "fire_sword"])
	_duel.combat._apply_patterns(a3p)
	_check(String(a3p.get("pattern_skill", "")) == "T03", "低血线触发 T03")
	_check(not _duel.debuffs.has("blind"), "T03 净化掉干扰类减益（优先）")
	_check(_duel.debuffs.has("weak"), "状态类减益保留（每次只净化一个）")
	_check(bool(a3p.get("recovery_purify", false)), "T03 记录净化发生在本次结算")
	_duel.debuffs.reset()

	# —— T03 满血不激活 ——
	_duel.player_hp = 100
	var a3b: Dictionary = _settle_cards([heal_sym, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["none", "none", "none"], ["skill:herbal_tonic", "dagger", "fire_sword"])
	_duel.combat._apply_patterns(a3b)
	_check(String(a3b.get("pattern_skill", "")) == "",
		"满血时 T03 不激活（实际 %s）" % String(a3b.get("pattern_skill", "")))


# K2：T04/T05/T06 ——「具体压通用」：同一手牌里通用 T 也能命中，但只结算具体那条。
func _test_t04_t06_priority() -> void:
	var SKILL_IRON := "res://resources/skills/iron_wall.tres"     # kind=shield → T02 也可命中
	var SKILL_AEGIS := "res://resources/skills/aegis.tres"        # kind=shield → T02 也可命中
	var SKILL_GUARD := "res://resources/skills/guard.tres"        # kind=shield，仅 T02
	var SKILL_FIRE := "res://resources/skills/fire_breath.tres"   # buff_effect=damage_mult → T01 也可命中
	var W_AXE := "res://resources/weapon_templates/battle_axe.tres"
	var W_IRON := "res://resources/weapon_templates/iron_sword.tres"
	var W_CINDER := "res://resources/weapon_templates/cinder_saber.tres"
	var SYM_AXE := "res://resources/symbols/axe_slash.tres"
	var SYM_IRON := "res://resources/symbols/iron_slash.tres"

	var iron_sym := String((load(SKILL_IRON) as SkillData).symbol.resource_path)
	var aegis_sym := String((load(SKILL_AEGIS) as SkillData).symbol.resource_path)
	var guard_sym := String((load(SKILL_GUARD) as SkillData).symbol.resource_path)
	var fire_sym := String((load(SKILL_FIRE) as SkillData).symbol.resource_path)

	# —— T04 压过 T02：iron_wall 本身就是 shield 技能，T02 本来满足 ——
	_equip([W_AXE, W_IRON], [SKILL_IRON])
	var a4: Dictionary = _settle_cards([iron_sym, SYM_AXE, SYM_IRON],
		["none", "none", "none"], ["skill:iron_wall", "battle_axe", "iron_sword"])
	var shield4_before := float(a4["shield"])
	var hits4 := _skill_hits()
	_duel.combat._apply_patterns(a4)
	var lines4 := "\n".join(a4.get("lines", []))
	_check(String(a4.get("pattern_skill", "")) == "T04",
		"iron_wall 局面结算 T04（实际 %s）" % String(a4.get("pattern_skill", "")))
	_check(hits4.has("T04") and hits4.has("T02"),
		"T04 局面 T02 本可命中、被优先级抑制（候选 %s）" % str(hits4))
	_check(absf((float(a4["shield"]) - shield4_before) - 4.0) < 0.01,
		"T04 护盾增量恰为 +4（不是 8+4/12+4；实际 +%.1f）" % [float(a4["shield"]) - shield4_before])
	_check(not lines4.contains("防御术式") and lines4.contains("铁壁协同"),
		"T04 生效效果行只有具体牌谱（无 T02 残留）")

	# —— 对照：只有 T02 时护盾 +8（证明上面测的是抑制，不是 T02 本来不满足） ——
	_equip([W_AXE, W_IRON], [SKILL_GUARD])
	var a2: Dictionary = _settle_cards([guard_sym, SYM_AXE, SYM_IRON],
		["none", "none", "none"], ["skill:guard", "battle_axe", "iron_sword"])
	var shield2_before := float(a2["shield"])
	_duel.combat._apply_patterns(a2)
	_check(String(a2.get("pattern_skill", "")) == "T02",
		"guard 局面结算 T02（实际 %s）" % String(a2.get("pattern_skill", "")))
	_check(absf((float(a2["shield"]) - shield2_before) - 8.0) < 0.01,
		"T02 单独结算护盾 +8（实际 +%.1f）" % [float(a2["shield"]) - shield2_before])

	# —— T06 压过 T02：aegis 同样是 shield 技能 ——
	_equip([W_AXE, W_IRON], [SKILL_AEGIS])
	var a6: Dictionary = _settle_cards([aegis_sym, SYM_AXE, SYM_IRON],
		["none", "none", "none"], ["skill:aegis", "battle_axe", "iron_sword"])
	var shield6_before := float(a6["shield"])
	var hits6 := _skill_hits()
	_duel.combat._apply_patterns(a6)
	var lines6 := "\n".join(a6.get("lines", []))
	_check(String(a6.get("pattern_skill", "")) == "T06",
		"aegis 局面结算 T06（实际 %s）" % String(a6.get("pattern_skill", "")))
	_check(hits6.has("T06") and hits6.has("T02"),
		"T06 局面 T02 本可命中、被优先级抑制（候选 %s）" % str(hits6))
	_check(absf((float(a6["shield"]) - shield6_before) - 6.0) < 0.01,
		"T06 护盾增量恰为 +6（不是 8+6/12+6；实际 +%.1f）" % [float(a6["shield"]) - shield6_before])
	_check(not lines6.contains("防御术式") and lines6.contains("圣盾协同"),
		"T06 生效效果行只有具体牌谱（无 T02 残留）")

	# —— T05 压过 T01：fire_breath 的 skill_role 是 power，T01 本来满足 ——
	_equip([W_CINDER, W_AXE], [SKILL_FIRE])
	var a5: Dictionary = _settle_cards([fire_sym, SYM_FIRE_SLASH, SYM_AXE],
		["none", "fire", "none"], ["skill:fire_breath", "cinder_saber", "battle_axe"])
	var dmg5_before := float(a5["dmg"]) + float(a5["special"])
	var total5 := 0.0
	for e in (a5["dmg_by_elem"] as Dictionary):
		total5 += float(a5["dmg_by_elem"][e])
	var hits5 := _skill_hits()
	_duel.combat._apply_patterns(a5)
	var bonus5: float = (float(a5["dmg"]) + float(a5["special"])) - dmg5_before
	_check(String(a5.get("pattern_skill", "")) == "T05",
		"fire_breath 局面结算 T05（实际 %s）" % String(a5.get("pattern_skill", "")))
	_check(hits5.has("T05") and hits5.has("T01"),
		"T05 局面 T01 本可命中、被优先级抑制（候选 %s）" % str(hits5))
	_check(total5 > 0.0 and absf(bonus5 - total5 * 0.15) < 1.0,
		"T05 武器伤害 ×1.15（+%.1f，期望 %.1f）" % [bonus5, total5 * 0.15])
	_check(absf(bonus5 - total5 * 0.3225) > 1.0,
		"T05 不是 1.15×1.15 叠加（+%.1f，叠加会是 %.1f）" % [bonus5, total5 * 0.3225])
	_check(int((a5.get("pattern_status", {}) as Dictionary).get("burn", 0)) == 2,
		"T05 燃烧 +2 层（实际 %d）" % int((a5.get("pattern_status", {}) as Dictionary).get("burn", 0)))


# 当前装备下技能轨全部候选 id（用真实 match_rules 判定，不读结算结果）。
func _skill_hits() -> Array:
	var load_skill: Array = _duel.selected_skills.duplicate()
	var unlocked: Array = _duel._pattern_system.unlocked_patterns(load_skill, _duel._pattern_tag_of)
	var pool: Array = []
	for p in unlocked:
		if String(p.track) == "skill_support":
			pool.append(p)
	return MATCHER.match_rules(MATCHER.cards_from_grid(_duel), pool)


# K3：T07/T08/T09 效果对账——T07 走 pierce（毒跳 30%），T08/T09 按元素桶 ×1.10 + 穿透 5。
func _test_t07_t09_effects() -> void:
	var SKILL_VENOM := "res://resources/skills/venom_bolt.tres"
	var SKILL_LANCE := "res://resources/skills/radiant_lance.tres"
	var SKILL_SHADOW := "res://resources/skills/shadow_bolt.tres"
	var W_REAPER := "res://resources/weapon_templates/plague_reaper.tres"
	var W_POISON_DAGGER := "res://resources/weapon_templates/poison_dagger.tres"
	var W_HOLY := "res://resources/weapon_templates/holy_sword.tres"
	var W_NIGHT := "res://resources/weapon_templates/night_scythe.tres"
	var venom_sym := String((load(SKILL_VENOM) as SkillData).symbol.resource_path)
	var lance_sym := String((load(SKILL_LANCE) as SkillData).symbol.resource_path)
	var shadow_sym := String((load(SKILL_SHADOW) as SkillData).symbol.resource_path)

	# —— T07：中毒 +2；即时伤害 = 层数×基础×元素倍率×boost×0.3，走 pierce，不消耗毒层 ——
	_equip([W_REAPER, W_POISON_DAGGER], [SKILL_VENOM])
	var a7: Dictionary = _settle_cards([venom_sym, SYM_VENOM_BITE, SYM_VENOM_BITE],
		["none", "none", "none"], ["skill:venom_bolt", "poison_dagger", "plague_reaper"])
	_duel.enemy_status["poison"] = 3
	var base := float(_duel.status_system.status_base("poison"))
	var emult: float = ElementCounter.multiplier("poison", String(_duel.enemy_element))
	var boost := 1.0
	if int(_duel.deprived_level) < 1:
		boost = float(_duel.charm_status_boost)
	var full7 := float(3 + 2) * base * emult * boost
	var pierce7_before := float(a7["pierce"])
	var dmg7_before := float(a7["dmg"])
	_duel.combat._apply_patterns(a7)
	_check(String(a7.get("pattern_skill", "")) == "T07",
		"venom_bolt 局面结算 T07（实际 %s）" % String(a7.get("pattern_skill", "")))
	_check(int((a7.get("pattern_status", {}) as Dictionary).get("poison", 0)) == 2,
		"T07 中毒 +2 层（实际 %d）" % int((a7.get("pattern_status", {}) as Dictionary).get("poison", 0)))
	_check(absf((float(a7["pierce"]) - pierce7_before) - full7 * 0.3) < 0.01,
		"T07 即时伤害走 pierce = 毒跳 %.1f ×30%%（移入 %.1f）" % [
			full7, float(a7["pierce"]) - pierce7_before])
	_check(is_equal_approx(float(a7["dmg"]), dmg7_before),
		"T07 不加普通伤害（%.1f → %.1f）" % [dmg7_before, float(a7["dmg"])])
	_check(int(_duel.enemy_status.get("poison", 0)) == 5,
		"T07 不消耗毒层（3 层 + 新加 2 = %d）" % int(_duel.enemy_status.get("poison", 0)))
	_duel.enemy_status.erase("poison")

	# —— T08：光系**武器**伤害 ×1.10 差值精确、+5 穿透；技能牌自身伤害不放大 ——
	_equip([W_HOLY, W_NIGHT], [SKILL_LANCE])
	var a8: Dictionary = _settle_cards([lance_sym, SYM_HOLY_SLASH, SYM_SHADOW_SLASH],
		["light", "light", "dark"], ["skill:radiant_lance", "holy_sword", "night_scythe"])
	var light8 := float((a8["dmg_by_elem"] as Dictionary).get("light", 0.0))
	var dark8 := float((a8["dmg_by_elem"] as Dictionary).get("dark", 0.0))
	var weapon_light8 := float((a8["weapon_dmg_by_elem"] as Dictionary).get("light", 0.0))
	var skill_light8 := float((a8["source_dmg"] as Dictionary).get("skill:radiant_lance", 0.0))
	var dmg8_before := float(a8["dmg"])
	var pierce8_before := float(a8["pierce"])
	_duel.combat._apply_patterns(a8)
	_check(String(a8.get("pattern_skill", "")) == "T08",
		"radiant_lance 局面结算 T08（实际 %s）" % String(a8.get("pattern_skill", "")))
	_check(light8 > 0.0 and dark8 > 0.0,
		"T08 对账前提：同手有光/暗两种元素伤害（光 %.1f / 暗 %.1f）" % [light8, dark8])
	_check(weapon_light8 > 0.0 and skill_light8 > 0.0,
		"T08 对账前提：光系伤害含武器 %.1f + 技能 %.1f（技能不入武器账）" % [
			weapon_light8, skill_light8])
	_check(absf((float(a8["dmg"]) - dmg8_before) - weapon_light8 * 0.10) < 0.01,
		"T08 只放大武器光伤 ×1.10（+%.1f，期望 武器 %.1f×10%% = %.1f）" % [
			float(a8["dmg"]) - dmg8_before, weapon_light8, weapon_light8 * 0.10])
	_check((float(a8["dmg"]) - dmg8_before) < light8 * 0.10 - 0.01,
		"T08 不放大 radiant_lance 技能自身光伤（+%.1f < 全光伤×10%% %.1f）" % [
			float(a8["dmg"]) - dmg8_before, light8 * 0.10])
	_check(absf((float(a8["pierce"]) - pierce8_before) - 5.0) < 0.01,
		"T08 额外穿透 +5（实际 +%.1f）" % [float(a8["pierce"]) - pierce8_before])
	var triggers8 := 0
	for l in a8.get("lines", []):
		if String(l).begins_with("   ✦ 牌谱「"):
			triggers8 += 1
	_check(triggers8 == 1, "T08 技能轨每回合只结算一条（实际 %d）" % triggers8)

	# —— T09：暗系**武器**伤害 ×1.10；技能牌自身伤害不放大，同手的光系不受影响 ——
	_equip([W_NIGHT, W_HOLY], [SKILL_SHADOW])
	var a9: Dictionary = _settle_cards([shadow_sym, SYM_SHADOW_SLASH, SYM_HOLY_SLASH],
		["dark", "dark", "light"], ["skill:shadow_bolt", "night_scythe", "holy_sword"])
	var light9 := float((a9["dmg_by_elem"] as Dictionary).get("light", 0.0))
	var dark9 := float((a9["dmg_by_elem"] as Dictionary).get("dark", 0.0))
	var weapon_dark9 := float((a9["weapon_dmg_by_elem"] as Dictionary).get("dark", 0.0))
	var skill_dark9 := float((a9["source_dmg"] as Dictionary).get("skill:shadow_bolt", 0.0))
	var dmg9_before := float(a9["dmg"])
	var pierce9_before := float(a9["pierce"])
	_duel.combat._apply_patterns(a9)
	_check(String(a9.get("pattern_skill", "")) == "T09",
		"shadow_bolt 局面结算 T09（实际 %s）" % String(a9.get("pattern_skill", "")))
	_check(light9 > 0.0 and dark9 > 0.0,
		"T09 对账前提：同手有暗/光两种元素伤害（暗 %.1f / 光 %.1f）" % [dark9, light9])
	_check(weapon_dark9 > 0.0 and skill_dark9 > 0.0,
		"T09 对账前提：暗系伤害含武器 %.1f + 技能 %.1f（技能不入武器账）" % [
			weapon_dark9, skill_dark9])
	_check(absf((float(a9["dmg"]) - dmg9_before) - weapon_dark9 * 0.10) < 0.01,
		"T09 只放大武器暗伤 ×1.10（+%.1f，期望 武器 %.1f×10%% = %.1f）" % [
			float(a9["dmg"]) - dmg9_before, weapon_dark9, weapon_dark9 * 0.10])
	_check((float(a9["dmg"]) - dmg9_before) < dark9 * 0.10 - 0.01,
		"T09 不放大 shadow_bolt 技能自身暗伤（+%.1f < 全暗伤×10%% %.1f）" % [
			float(a9["dmg"]) - dmg9_before, dark9 * 0.10])
	_check(absf((float(a9["pierce"]) - pierce9_before) - 5.0) < 0.01,
		"T09 额外穿透 +5（实际 +%.1f）" % [float(a9["pierce"]) - pierce9_before])


# K4：weapon_dmg_by_elem 契约——只含武器普通伤害；技能 / 精华 / 金币 / MISS / 废铁不入账。
func _test_weapon_ledger() -> void:
	var SKILL_LANCE := "res://resources/skills/radiant_lance.tres"
	var W_HOLY := "res://resources/weapon_templates/holy_sword.tres"
	var W_NIGHT := "res://resources/weapon_templates/night_scythe.tres"
	var lance_sym := String((load(SKILL_LANCE) as SkillData).symbol.resource_path)
	_equip([W_HOLY, W_NIGHT], [SKILL_LANCE])
	var acc: Dictionary = _settle_cards([lance_sym, SYM_HOLY_SLASH, SYM_SHADOW_SLASH],
		["light", "light", "dark"], ["skill:radiant_lance", "holy_sword", "night_scythe"])
	var ledger: Dictionary = acc["weapon_dmg_by_elem"]
	var light_all := float((acc["dmg_by_elem"] as Dictionary).get("light", 0.0))
	var skill_light := float((acc["source_dmg"] as Dictionary).get("skill:radiant_lance", 0.0))
	var ledger_sum := 0.0
	for e in ledger:
		ledger_sum += float(ledger[e])
	_check(skill_light > 0.0, "A2 前提：技能光伤 %.1f 已入 dmg_by_elem" % skill_light)
	_check(absf(float(ledger.get("light", 0.0)) - (light_all - skill_light)) < 0.01,
		"weapon 账光系 = 光系总伤 %.1f − 技能 %.1f（实际 %.1f）" % [
			light_all, skill_light, float(ledger.get("light", 0.0))])
	_check(absf(ledger_sum - (_dmg(acc) - skill_light)) < 0.01,
		"weapon 账合计 = 普通伤害 %.1f − 技能 %.1f（实际 %.1f）" % [
			_dmg(acc), skill_light, ledger_sum])
	_check(not ledger.has("none") and not ledger.has("fire"),
		"weapon 账不含本回合未出现的元素（%s）" % str(ledger.keys()))
	# 精华符号（无来源 id）造成伤害，但不得入武器账。
	_equip([FIRE_SWORD])
	var a2: Dictionary = _settle_cards(
		["res://resources/symbols/essence_fire.tres", SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["fire", "fire", "fire"], ["", "fire_sword", "fire_sword"])
	var ledger2: Dictionary = a2["weapon_dmg_by_elem"]
	var fire_all2 := float((a2["dmg_by_elem"] as Dictionary).get("fire", 0.0))
	var fire_weapon2 := float((a2["source_dmg"] as Dictionary).get("fire_sword", 0.0))
	_check(fire_all2 > fire_weapon2,
		"A2 前提：精华火伤已计入总火伤（%.1f > 武器 %.1f）" % [fire_all2, fire_weapon2])
	_check(absf(float(ledger2.get("fire", 0.0)) - fire_weapon2) < 0.01,
		"精华（无来源）不入 weapon 账：账 %.1f == 武器来源 %.1f" % [
			float(ledger2.get("fire", 0.0)), fire_weapon2])


# K5：T10/T11/T12 效果对账（T10 增伤只认武器、T11 增伤+按元素转穿透、T12 固定金币）。
func _test_t10_t12_effects() -> void:
	var SKILL_RAGE := "res://resources/skills/rage.tres"
	var SKILL_METEOR := "res://resources/skills/meteor_judgment.tres"
	var SKILL_STONE := "res://resources/skills/stone_shot.tres"
	var W_AXE := "res://resources/weapon_templates/battle_axe.tres"
	var W_IRON := "res://resources/weapon_templates/iron_sword.tres"
	var W_REAPER := "res://resources/weapon_templates/plague_reaper.tres"
	var W_POISON_DAGGER := "res://resources/weapon_templates/poison_dagger.tres"
	var W_HOLY := "res://resources/weapon_templates/holy_sword.tres"
	var W_DAWN := "res://resources/weapon_templates/dawn_bow.tres"
	var SYM_AXE := "res://resources/symbols/axe_slash.tres"
	var SYM_IRON := "res://resources/symbols/iron_slash.tres"
	var SYM_HOLY := "res://resources/symbols/holy_slash.tres"
	var SYM_DAWN := "res://resources/symbols/dawn_bolt.tres"
	var rage_sym := String((load(SKILL_RAGE) as SkillData).symbol.resource_path)
	var meteor_sym := String((load(SKILL_METEOR) as SkillData).symbol.resource_path)
	var stone_sym := String((load(SKILL_STONE) as SkillData).symbol.resource_path)

	# —— T10：规则命中；无元素武器伤害 ×1.25，技能伤害不放大 ——
	_equip([W_AXE, W_IRON], [SKILL_RAGE])
	var a10: Dictionary = _settle_cards([rage_sym, SYM_AXE, SYM_IRON],
		["none", "none", "none"], ["skill:rage", "battle_axe", "iron_sword"])
	_duel.combat._apply_patterns(a10)
	_check(String(a10.get("pattern_skill", "")) == "T10",
		"rage 局面结算 T10（实际 %s）" % String(a10.get("pattern_skill", "")))
	var t10 = _duel._pattern_system.get_pattern("T10")
	var a10m: Dictionary = _settle_cards([rage_sym, SYM_AXE, SYM_IRON],
		["none", "none", "none"], ["skill:rage", "battle_axe", "iron_sword"])
	var w10 := float((a10m["weapon_dmg_by_elem"] as Dictionary).get("none", 0.0))
	var dmg10_before := _dmg(a10m)
	PATTERN_EFFECTS.apply(a10m, t10, {"ctrl": _duel})
	_check(w10 > 0.0 and absf((_dmg(a10m) - dmg10_before) - w10 * 0.25) < 0.01,
		"T10 无元素武器伤害 ×1.25（+%.1f，期望 %.1f×25%% = %.1f）" % [
			_dmg(a10m) - dmg10_before, w10, w10 * 0.25])
	# 同回合无元素技能伤害（stone_shot）不放大：直接对含技能伤害的 acc 应用 T10。
	_equip([W_AXE, W_IRON], [SKILL_STONE])
	var a10b: Dictionary = _settle_cards([stone_sym, SYM_AXE, SYM_IRON],
		["none", "none", "none"], ["skill:stone_shot", "battle_axe", "iron_sword"])
	var skill_none := float((a10b["source_dmg"] as Dictionary).get("skill:stone_shot", 0.0))
	var w10b := float((a10b["weapon_dmg_by_elem"] as Dictionary).get("none", 0.0))
	var none_all := float((a10b["dmg_by_elem"] as Dictionary).get("none", 0.0))
	var dmg10b_before := _dmg(a10b)
	PATTERN_EFFECTS.apply(a10b, t10, {"ctrl": _duel})
	_check(skill_none > 0.0 and w10b > 0.0,
		"T10 对账前提：同手无元素伤害含武器 %.1f + 技能 %.1f" % [w10b, skill_none])
	_check(absf((_dmg(a10b) - dmg10b_before) - w10b * 0.25) < 0.01,
		"T10 只放大无元素武器伤害（+%.1f，期望 %.1f×25%% = %.1f）" % [
			_dmg(a10b) - dmg10b_before, w10b, w10b * 0.25])
	_check((_dmg(a10b) - dmg10b_before) < none_all * 0.25 - 0.01,
		"T10 无元素技能伤害不放大（+%.1f < 全无元素×25%% %.1f）" % [
			_dmg(a10b) - dmg10b_before, none_all * 0.25])

	# —— T11：规则命中；护甲>0 增伤 10% + 转穿透 25%×1.1W，总伤害只增 10%；护甲=0 只增伤 ——
	_equip([W_REAPER, W_POISON_DAGGER], [SKILL_METEOR])
	var a11: Dictionary = _settle_cards([meteor_sym, SYM_VENOM_BITE, SYM_VENOM_BITE],
		["fire", "poison", "poison"], ["skill:meteor_judgment", "plague_reaper", "poison_dagger"])
	_duel.combat._apply_patterns(a11)
	_check(String(a11.get("pattern_skill", "")) == "T11",
		"meteor_judgment 局面结算 T11（实际 %s）" % String(a11.get("pattern_skill", "")))
	var t11 = _duel._pattern_system.get_pattern("T11")
	var a11m: Dictionary = _settle_cards([meteor_sym, SYM_VENOM_BITE, SYM_VENOM_BITE],
		["fire", "poison", "poison"], ["skill:meteor_judgment", "plague_reaper", "poison_dagger"])
	var w11 := float((a11m["weapon_dmg_by_elem"] as Dictionary).get("poison", 0.0))
	var skill_fire11 := float((a11m["source_dmg"] as Dictionary).get("skill:meteor_judgment", 0.0))
	var dmg11_before := _dmg(a11m)
	var pierce11_before := float(a11m["pierce"])
	var bucket11_before := float((a11m["dmg_bucket_by_elem"] as Dictionary).get("poison", 0.0))
	_duel.enemy_armor = 40
	PATTERN_EFFECTS.apply(a11m, t11, {"ctrl": _duel})
	_duel.enemy_armor = 0   # 模拟攻击破甲：已结算的 T11 不重算
	_check(w11 > 0.0 and skill_fire11 > 0.0,
		"T11 对账前提：武器毒伤 %.1f / 技能火伤 %.1f（技能不入 W）" % [w11, skill_fire11])
	# 普通伤害 = 增伤 W×10% − 转出 W×1.1×25%；穿透 = 转出量；总额只增 W×10%。
	_check(absf((_dmg(a11m) - dmg11_before) - (w11 * 0.10 - w11 * 1.1 * 0.25)) < 0.01,
		"T11 普通伤害 = 增伤 %.1f − 转出 %.1f（实际 %.1f）" % [
			w11 * 0.10, w11 * 1.1 * 0.25, _dmg(a11m) - dmg11_before])
	_check(absf((float(a11m["pierce"]) - pierce11_before) - w11 * 1.1 * 0.25) < 0.01,
		"T11 穿透恰为 W×1.1×25%%（+%.1f，期望 %.1f）" % [
			float(a11m["pierce"]) - pierce11_before, w11 * 1.1 * 0.25])
	var total11_delta := (_dmg(a11m) - dmg11_before) + (float(a11m["pierce"]) - pierce11_before)
	_check(absf(total11_delta - w11 * 0.10) < 0.01,
		"T11 总伤害只增 W×10%%（总增 %.1f，= 增伤 %.1f）" % [total11_delta, w11 * 0.10])
	_check(absf(float((a11m["dmg_bucket_by_elem"] as Dictionary).get("poison", 0.0))
		- (bucket11_before + w11 * 0.10 - w11 * 1.1 * 0.25)) < 0.01,
		"T11 按元素扣减桶（毒桶 %.1f → %.1f）" % [bucket11_before,
			float((a11m["dmg_bucket_by_elem"] as Dictionary).get("poison", 0.0))])
	# 护甲=0：只增伤、不转换。
	var a11z: Dictionary = _settle_cards([meteor_sym, SYM_VENOM_BITE, SYM_VENOM_BITE],
		["fire", "poison", "poison"], ["skill:meteor_judgment", "plague_reaper", "poison_dagger"])
	var w11z := float((a11z["weapon_dmg_by_elem"] as Dictionary).get("poison", 0.0))
	var dmg11z_before := _dmg(a11z)
	var pierce11z_before := float(a11z["pierce"])
	_duel.enemy_armor = 0
	PATTERN_EFFECTS.apply(a11z, t11, {"ctrl": _duel})
	_check(absf((_dmg(a11z) - dmg11z_before) - w11z * 0.10) < 0.01,
		"T11 护甲=0 仍增伤 W×10%%（+%.1f）" % [_dmg(a11z) - dmg11z_before])
	_check(absf(float(a11z["pierce"]) - pierce11z_before) < 0.01,
		"T11 护甲=0 不转穿透（+%.1f）" % [float(a11z["pierce"]) - pierce11z_before])

	# —— T12：金币恰 +2、gold_gain 恰 +2；换技能不发放；金币倍率在场仍为 +2 ——
	_equip([W_HOLY, W_DAWN], [SKILL_STONE])
	var a12: Dictionary = _settle_cards([stone_sym, SYM_HOLY, SYM_DAWN],
		["none", "light", "light"], ["skill:stone_shot", "holy_sword", "dawn_bow"])
	var gold_before: int = int(_duel.gold)
	_duel.combat._apply_patterns(a12)
	_check(String(a12.get("pattern_skill", "")) == "T12",
		"stone_shot 局面结算 T12（实际 %s）" % String(a12.get("pattern_skill", "")))
	_check(int(_duel.gold) == gold_before + 2, "T12 金币恰 +2（%d → %d）" % [gold_before, int(_duel.gold)])
	_check(int(a12.get("gold_gain", 0)) == 2, "T12 gold_gain 恰 +2（%d）" % int(a12.get("gold_gain", 0)))
	# 换掉 stone_shot → 不发放。
	_equip([W_HOLY, W_DAWN], [SKILL_RAGE])
	var a12b: Dictionary = _settle_cards([rage_sym, SYM_HOLY, SYM_DAWN],
		["none", "light", "light"], ["skill:rage", "holy_sword", "dawn_bow"])
	var gold_b: int = int(_duel.gold)
	_duel.combat._apply_patterns(a12b)
	_check(String(a12b.get("pattern_skill", "")) != "T12",
		"换掉 stone_shot 技能后不结算 T12（实际 %s）" % String(a12b.get("pattern_skill", "")))
	_check(int(_duel.gold) == gold_b, "换掉 stone_shot 技能 → 不发金币（%d）" % int(_duel.gold))
	# 金币倍率类效果在场（改 gold_per_coin）仍固定 +2。
	_equip([W_HOLY, W_DAWN], [SKILL_STONE])
	var bal = DuelController.BALANCE
	var old_coin: int = int(bal.gold_per_coin)
	bal.set("gold_per_coin", old_coin * 5)
	var a12c: Dictionary = _settle_cards([stone_sym, SYM_HOLY, SYM_DAWN],
		["none", "light", "light"], ["skill:stone_shot", "holy_sword", "dawn_bow"])
	var gold_c: int = int(_duel.gold)
	_duel.combat._apply_patterns(a12c)
	var gain_c: int = int(_duel.gold) - gold_c
	bal.set("gold_per_coin", old_coin)
	_check(gain_c == 2, "T12 不乘金币倍率（倍率×5 时仍 +%d）" % gain_c)
	# 清房不重复：+2 只在牌谱结算入口发放，清房路径不引用该效果。
	var refs: Array = _files_containing("_stone_support")
	refs.sort()
	_check(refs == ["res://scripts/battle/pattern_effects.gd"],
		"T12 金币只在牌谱结算入口发放（_stone_support 仅见于 %s）" % str(refs))


# K6：异常赛道 U 的统一抑制（2026-11-29）。
# U 先于 W/T 裁决；命中后 W/T/签名字段全空、无效果追加；未命中时 W 行为不变。
# 两个真实 U 的手牌结构上无法同时凑出 W/T，因此另注册一条「与 W 手牌重叠」的
# 合成异常牌谱，专门验证抑制分支真的在阻止 W 结算（不是恰好没命中）。
func _test_anomaly_suppression() -> void:
	var SYM_GOLD := "res://resources/symbols/gold.tres"
	var SYM_MISS := "res://resources/symbols/miss.tres"
	var SYM_TRASH := "res://resources/symbols/trash.tres"

	# —— U01 命中：金币×2 + 武器伤害 ——
	_equip([FIRE_SWORD], [])
	var a: Dictionary = _settle_cards([SYM_GOLD, SYM_GOLD, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["", "", "fire_sword"])
	_duel.combat._apply_patterns(a)
	_check(String(a.get("pattern_anomaly", "")) == "U01",
		"U01 局面结算异常牌谱（实际 %s）" % String(a.get("pattern_anomaly", "")))
	_check(String(a.get("pattern_weapon", "")) == "" and String(a.get("pattern_skill", "")) == ""
		and String(a.get("pattern_signature", "")) == "",
		"U01 命中：W/T/签名字段全空（%s/%s/%s）" % [
			String(a.get("pattern_weapon", "")), String(a.get("pattern_skill", "")),
			String(a.get("pattern_signature", ""))])
	var u01_line := false
	for l in a.get("lines", []):
		if String(l).contains("黄金弹"):
			u01_line = true
	_check(u01_line, "U01 命中：只有 U 效果行，无 W 牌谱行")

	# —— U04 命中：MISS + 废铁 + 金币 ——
	_equip([FIRE_SWORD], [])
	var b: Dictionary = _settle_cards([SYM_MISS, SYM_TRASH, SYM_GOLD],
		["none", "none", "none"], ["", "", ""])
	_duel.combat._apply_patterns(b)
	_check(String(b.get("pattern_anomaly", "")) == "U04",
		"U04 局面结算异常牌谱（实际 %s）" % String(b.get("pattern_anomaly", "")))
	_check(String(b.get("pattern_weapon", "")) == "" and String(b.get("pattern_skill", "")) == ""
		and String(b.get("pattern_signature", "")) == "",
		"U04 命中：W/T/签名字段全空")

	# —— U02 / U03 / U05 命中同样清空 W/T/签名（2026-11-30）——
	var SYM_GUARD := "res://resources/symbols/guard.tres"
	var SYM_ARCANE_BOLT := "res://resources/symbols/arcane_bolt.tres"
	_equip([FIRE_SWORD], [SKILL_GUARD])
	var u2: Dictionary = _settle_cards([SYM_MISS, SYM_GUARD, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["", "skill:guard", "fire_sword"])
	_duel.combat._apply_patterns(u2)
	_check(String(u2.get("pattern_anomaly", "")) == "U02",
		"U02 局面结算异常牌谱（实际 %s）" % String(u2.get("pattern_anomaly", "")))
	_check(String(u2.get("pattern_weapon", "")) == "" and String(u2.get("pattern_skill", "")) == ""
		and String(u2.get("pattern_signature", "")) == "",
		"U02 命中：W/T/签名字段全空")

	_equip([FIRE_SWORD], [SKILL_GUARD])
	var u3: Dictionary = _settle_cards([SYM_TRASH, SYM_GUARD, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["", "skill:guard", "fire_sword"])
	_duel.combat._apply_patterns(u3)
	_check(String(u3.get("pattern_anomaly", "")) == "U03",
		"U03 局面结算异常牌谱（实际 %s）" % String(u3.get("pattern_anomaly", "")))
	_check(String(u3.get("pattern_weapon", "")) == "" and String(u3.get("pattern_skill", "")) == ""
		and String(u3.get("pattern_signature", "")) == "",
		"U03 命中：W/T/签名字段全空")

	_equip([FIRE_SWORD], [])
	var u5: Dictionary = _settle_cards([SYM_MISS, SYM_MISS, SYM_ARCANE_BOLT],
		["none", "none", "light"], ["", "", "skill:magic_bolt"])
	_duel.combat._apply_patterns(u5)
	_check(String(u5.get("pattern_anomaly", "")) == "U05",
		"U05 局面结算异常牌谱（实际 %s）" % String(u5.get("pattern_anomaly", "")))
	_check(String(u5.get("pattern_weapon", "")) == "" and String(u5.get("pattern_skill", "")) == ""
		and String(u5.get("pattern_signature", "")) == "",
		"U05 命中：W/T/签名字段全空")

	# —— U 未命中：W 行为与改动前一致（固定手牌 fire_sword×3 → W01）——
	# W01 解锁条件是 element:fire ×2，必须装两把火武器（与已有 W01 用例同口径）。
	_equip([FIRE_SWORD, FLAME_STAFF], [])
	var c: Dictionary = _settle_cards([SYM_FIRE_SLASH, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["fire", "fire", "fire"], ["fire_sword", "fire_sword", "fire_sword"])
	_duel.combat._apply_patterns(c)
	_check(String(c.get("pattern_anomaly", "")) == "",
		"U 未命中：pattern_anomaly 为空（%s）" % String(c.get("pattern_anomaly", "")))
	_check(String(c.get("pattern_weapon", "")) == "W01",
		"U 未命中：W01 照常结算（实际 %s）" % String(c.get("pattern_weapon", "")))

	# —— U 未命中：T 行为与改动前一致（guard + 两武器 → T02）——
	_equip([FIRE_SWORD, FLAME_STAFF], [SKILL_GUARD])
	var t_miss: Dictionary = _settle_cards(
		["res://resources/symbols/guard.tres", SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["none", "fire", "fire"], ["skill:guard", "fire_sword", "flame_staff"])
	_duel.combat._apply_patterns(t_miss)
	_check(String(t_miss.get("pattern_anomaly", "")) == ""
		and String(t_miss.get("pattern_skill", "")) == "T02",
		"U 未命中：T02 照常结算（anomaly=%s skill=%s）" % [
			String(t_miss.get("pattern_anomaly", "")), String(t_miss.get("pattern_skill", ""))])

	# —— 合成异常牌谱：规则与 W01 手牌重叠，命中时必须压掉 W ——
	var old_sys = _duel._pattern_system
	var sys = PATTERN_SYSTEM.new()
	for p in old_sys.all_patterns():
		sys.register(p)
	var syn = PATTERN_DATA.new()
	syn.id = "U_SYN"; syn.name = "合成异常"; syn.track = "anomaly"
	syn.priority = 99; syn.effect_id = ""
	syn.match_rule = {"all": [{"source_kind": "weapon"}, {"source_kind": "weapon"},
		{"source_kind": "weapon"}]}
	sys.register(syn)
	_duel._pattern_system = sys
	var d: Dictionary = _settle_cards([SYM_FIRE_SLASH, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["fire", "fire", "fire"], ["fire_sword", "fire_sword", "fire_sword"])
	_duel.combat._apply_patterns(d)
	_duel._pattern_system = old_sys
	_check(String(d.get("pattern_anomaly", "")) == "U_SYN",
		"合成 U 命中（%s）" % String(d.get("pattern_anomaly", "")))
	_check(String(d.get("pattern_weapon", "")) == ""
		and String(d.get("pattern_signature", "")) == "",
		"合成 U 命中：本会结算 W01 的手牌被抑制（weapon=%s sig=%s）" % [
			String(d.get("pattern_weapon", "")), String(d.get("pattern_signature", ""))])
	# 对照：同一手牌在原系统下确实会命中 W01（证明上一条不是「本来就不命中」）。
	var e: Dictionary = _settle_cards([SYM_FIRE_SLASH, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["fire", "fire", "fire"], ["fire_sword", "fire_sword", "fire_sword"])
	_duel.combat._apply_patterns(e)
	_check(String(e.get("pattern_weapon", "")) == "W01",
		"对照：同手牌原系统命中 W01（%s）" % String(e.get("pattern_weapon", "")))
	# U 不改变基础符号结算：C 手牌（U 未命中）伤害与旧断言同源，仍 >0。
	_check(_dmg(c) > 0.0, "U 未命中不影响基础符号伤害（%.1f）" % _dmg(c))


# K7：U01 黄金弹 / U04 垃圾淘金——伤害与收益对账。
# U01 定位：solve_rule_assignment 的条件 2 = 武器伤害牌；W 读该武器 source_dmg。
# 提醒项已落断言：本手无符号级穿透时 source_dmg[wid] == 普通伤害合计。
func _test_u01_u04_effects() -> void:
	var SYM_GOLD := "res://resources/symbols/gold.tres"
	var SYM_MISS := "res://resources/symbols/miss.tres"
	var SYM_TRASH := "res://resources/symbols/trash.tres"
	var u01 = load("res://resources/patterns/u01_gold_bullet.tres")
	var u04 = load("res://resources/patterns/u04_scrap_gold.tres")

	# —— U01：金币×2 + fire_sword 伤害（无符号级穿透）——
	_equip([FIRE_SWORD], [])
	var a: Dictionary = _settle_cards([SYM_GOLD, SYM_GOLD, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["", "", "fire_sword"])
	var w := float((a["source_dmg"] as Dictionary).get("fire_sword", 0.0))
	var normal_before := float(a["dmg"]) + float(a["special"])
	_check(w > 0.0 and absf(w - normal_before) < 0.01,
		"U01 前提：source_dmg[fire_sword] %.1f == 普通伤害合计 %.1f（本手无穿透）" % [
			w, normal_before])
	var dmg0 := float(a["dmg"])
	var pierce0 := float(a["pierce"])
	var bucket0 := float((a["dmg_bucket_by_elem"] as Dictionary).get("fire", 0.0))
	_duel.combat._apply_patterns(a)
	_check(String(a.get("pattern_anomaly", "")) == "U01", "U01 命中")
	var dmg_delta := float(a["dmg"]) - dmg0
	var pierce_delta := float(a["pierce"]) - pierce0
	_check(absf(dmg_delta - w * 0.08) < 0.01,
		"U01 普通伤害净增 W×8%%（+%.2f，期望 %.2f）" % [dmg_delta, w * 0.08])
	_check(absf(pierce_delta - w * 0.12) < 0.01,
		"U01 穿透增 W×12%%（+%.2f，期望 %.2f）" % [pierce_delta, w * 0.12])
	_check(absf((dmg_delta + pierce_delta) - w * 0.20) < 0.01,
		"U01 总伤害增 W×20%%（+%.2f，期望 %.2f）" % [dmg_delta + pierce_delta, w * 0.20])
	_check(absf(float((a["dmg_bucket_by_elem"] as Dictionary).get("fire", 0.0))
		- (bucket0 + w * 0.08)) < 0.01,
		"U01 火元素桶净增 W×8%%（%.1f → %.1f）" % [
			bucket0, float((a["dmg_bucket_by_elem"] as Dictionary).get("fire", 0.0))])
	var ua: Array = MATCHER.solve_rule_assignment(MATCHER.cards_from_grid(_duel),
		load("res://resources/patterns/u01_gold_bullet.tres").match_rule, true)
	var ua_txt: Array[String] = []
	for c in ua:
		var cd: Dictionary = c
		var src := String(cd.get("source", ""))
		ua_txt.append((src if src != "" else String(cd["sym"].resource_path).get_file().get_basename()))
	print("U01RECON|W=%.2f|dmg+%.2f|pierce+%.2f|total+%.2f|assign=%s" % [
		w, dmg_delta, pierce_delta, dmg_delta + pierce_delta, " > ".join(ua_txt)])

	# —— U01 只影响被分配的那把武器：合成两把武器账，另一把元素桶不变 ——
	var acc2: Dictionary = _duel.combat._new_acc()
	acc2["source_dmg"] = {"weapon_a": 60.0, "weapon_b": 40.0}
	acc2["dmg"] = 100.0
	acc2["dmg_bucket_by_elem"] = {"fire": 60.0, "ice": 40.0}
	var card_a := {"sym": load(SYM_FIRE_SLASH), "element": "fire", "source": "weapon_a",
		"source_kind": "weapon", "source_element": "fire", "valid": true}
	var gold_card := {"sym": load(SYM_GOLD), "element": "none", "source": "",
		"source_kind": "resource", "source_element": "none", "valid": true}
	PATTERN_EFFECTS.apply(acc2, u01, {"ctrl": _duel,
		"assignment": [gold_card, gold_card, card_a]})
	_check(absf(float(acc2["pierce"]) - 7.2) < 0.01 and absf(float(acc2["dmg"]) - 104.8) < 0.01,
		"U01 合成账：W=60 → 普通 +4.8 / 穿透 +7.2（dmg %.1f pierce %.1f）" % [
			float(acc2["dmg"]), float(acc2["pierce"])])
	_check(absf(float((acc2["dmg_bucket_by_elem"] as Dictionary).get("ice", 0.0)) - 40.0) < 0.01,
		"U01 另一把武器（ice 桶）不受影响（%.1f）" % float(
			(acc2["dmg_bucket_by_elem"] as Dictionary).get("ice", 0.0)))

	# —— U04：金币 +4 / 护盾 +3 / 伤害账零变化 ——
	_equip([FIRE_SWORD], [])
	var b: Dictionary = _settle_cards([SYM_MISS, SYM_TRASH, SYM_GOLD],
		["none", "none", "none"], ["", "", ""])
	var gold_b := int(_duel.gold)
	var gg_b := int(b.get("gold_gain", 0))
	var bdmg := float(b["dmg"])
	var bpierce := float(b["pierce"])
	var bspecial := float(b["special"])
	var bbucket := JSON.stringify(b["dmg_bucket_by_elem"])
	var belem := JSON.stringify(b["dmg_by_elem"])
	var bshield := int(b["shield"])
	_duel.combat._apply_patterns(b)
	_check(String(b.get("pattern_anomaly", "")) == "U04", "U04 命中")
	_check(int(_duel.gold) == gold_b + 4, "U04 金币恰 +4（%d → %d）" % [gold_b, int(_duel.gold)])
	_check(int(b.get("gold_gain", 0)) == gg_b + 4,
		"U04 gold_gain 恰 +4（%d → %d）" % [gg_b, int(b.get("gold_gain", 0))])
	_check(int(b["shield"]) == bshield + 3, "U04 护盾恰 +3（%d → %d）" % [bshield, int(b["shield"])])
	_check(is_equal_approx(float(b["dmg"]), bdmg) and is_equal_approx(float(b["pierce"]), bpierce)
		and is_equal_approx(float(b["special"]), bspecial),
		"U04 不造成任何伤害（dmg/pierce/special 不变）")
	_check(JSON.stringify(b["dmg_bucket_by_elem"]) == bbucket
		and JSON.stringify(b["dmg_by_elem"]) == belem,
		"U04 不写伤害桶 / 元素账（桶与元素账不变）")
	print("U04RECON|gold+%d|shield+%d|dmg+%.1f|pierce+%.1f|bucket_same=%s" % [
		int(_duel.gold) - gold_b, int(b["shield"]) - bshield,
		float(b["dmg"]) - bdmg, float(b["pierce"]) - bpierce,
		str(JSON.stringify(b["dmg_bucket_by_elem"]) == bbucket)])

	# 位置互换仍命中（集合匹配）。
	var b2: Dictionary = _settle_cards([SYM_TRASH, SYM_GOLD, SYM_MISS],
		["none", "none", "none"], ["", "", ""])
	var gold_b2 := int(_duel.gold)
	_duel.combat._apply_patterns(b2)
	_check(String(b2.get("pattern_anomaly", "")) == "U04"
		and int(_duel.gold) == gold_b2 + 4,
		"U04 MISS/废铁位置互换仍命中且 +4（金币 %d → %d）" % [gold_b2, int(_duel.gold)])

	# 缺项不命中：MISS×2+金币 / 废铁+金币+武器。
	var b3: Dictionary = _settle_cards([SYM_MISS, SYM_MISS, SYM_GOLD],
		["none", "none", "none"], ["", "", ""])
	var gold_b3 := int(_duel.gold)
	_duel.combat._apply_patterns(b3)
	_check(String(b3.get("pattern_anomaly", "")) != "U04" and int(_duel.gold) == gold_b3,
		"U04 只有 MISS×2+金币 → 不命中、不发金币")
	_equip([FIRE_SWORD], [])
	var b4: Dictionary = _settle_cards([SYM_TRASH, SYM_GOLD, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["", "", "fire_sword"])
	var gold_b4 := int(_duel.gold)
	_duel.combat._apply_patterns(b4)
	_check(String(b4.get("pattern_anomaly", "")) != "U04" and int(_duel.gold) == gold_b4,
		"U04 缺 MISS（废铁+金币+武器）→ 不命中、不发金币")


# K8：U02 漏网之盾 / U03 废铁壁垒 / U05 绝地反击——收益与伤害对账（2026-11-30）。
# U05 定位：solve_rule_assignment 条件 3 = 攻击技能牌；D 只读 source_dmg["skill:<id>"]，
# 不是同回合技能伤害总和，也不给武器加成。
func _test_u02_u03_u05_effects() -> void:
	var SYM_MISS := "res://resources/symbols/miss.tres"
	var SYM_TRASH := "res://resources/symbols/trash.tres"
	var SYM_GOLD := "res://resources/symbols/gold.tres"
	var SYM_GUARD := "res://resources/symbols/guard.tres"
	var SYM_ARCANE_BOLT := "res://resources/symbols/arcane_bolt.tres"
	var SYM_FIRE_BREATH := "res://resources/symbols/buff_fire_breath.tres"
	var u05 = load("res://resources/patterns/u05_last_stand.tres")

	# —— U02：MISS + 护盾技能 + 武器 → 护盾恰 +10，伤害账零变化 ——
	_equip([FIRE_SWORD], [SKILL_GUARD])
	var a: Dictionary = _settle_cards([SYM_MISS, SYM_GUARD, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["", "skill:guard", "fire_sword"])
	var sh_a := int(a["shield"])
	var dmg_a := float(a["dmg"])
	var pierce_a := float(a["pierce"])
	var gold_a := int(_duel.gold)
	var gg_a := int(a.get("gold_gain", 0))
	_duel.combat._apply_patterns(a)
	_check(String(a.get("pattern_anomaly", "")) == "U02", "U02 命中")
	_check(int(a["shield"]) == sh_a + 10,
		"U02 护盾恰 +10（%d → %d）" % [sh_a, int(a["shield"])])
	_check(is_equal_approx(float(a["dmg"]), dmg_a) and is_equal_approx(float(a["pierce"]), pierce_a)
		and int(_duel.gold) == gold_a and int(a.get("gold_gain", 0)) == gg_a,
		"U02 不造成伤害、不发金币")
	print("U02RECON|shield+%d|dmg+%.1f|pierce+%.1f|gold+%d" % [
		int(a["shield"]) - sh_a, float(a["dmg"]) - dmg_a, float(a["pierce"]) - pierce_a,
		int(_duel.gold) - gold_a])

	# —— U03：废铁 + 护盾技能 + 武器 → 护盾 +8、金币 +1，伤害账零变化 ——
	_equip([FIRE_SWORD], [SKILL_GUARD])
	var b: Dictionary = _settle_cards([SYM_TRASH, SYM_GUARD, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["", "skill:guard", "fire_sword"])
	var sh_b := int(b["shield"])
	var gold_b := int(_duel.gold)
	var gg_b := int(b.get("gold_gain", 0))
	var bdmg := float(b["dmg"])
	var bpierce := float(b["pierce"])
	var bspecial := float(b["special"])
	var bbucket := JSON.stringify(b["dmg_bucket_by_elem"])
	var belem := JSON.stringify(b["dmg_by_elem"])
	_duel.combat._apply_patterns(b)
	_check(String(b.get("pattern_anomaly", "")) == "U03", "U03 命中")
	_check(int(b["shield"]) == sh_b + 8, "U03 护盾恰 +8（%d → %d）" % [sh_b, int(b["shield"])])
	_check(int(_duel.gold) == gold_b + 1, "U03 金币恰 +1（%d → %d）" % [gold_b, int(_duel.gold)])
	_check(int(b.get("gold_gain", 0)) == gg_b + 1,
		"U03 gold_gain 恰 +1（%d → %d）" % [gg_b, int(b.get("gold_gain", 0))])
	_check(is_equal_approx(float(b["dmg"]), bdmg) and is_equal_approx(float(b["pierce"]), bpierce)
		and is_equal_approx(float(b["special"]), bspecial)
		and JSON.stringify(b["dmg_bucket_by_elem"]) == bbucket
		and JSON.stringify(b["dmg_by_elem"]) == belem,
		"U03 不造成任何伤害（dmg/pierce/special/桶/元素账不变）")
	print("U03RECON|shield+%d|gold+%d|gold_gain+%d|dmg+%.1f|pierce+%.1f" % [
		int(b["shield"]) - sh_b, int(_duel.gold) - gold_b, int(b.get("gold_gain", 0)) - gg_b,
		float(b["dmg"]) - bdmg, float(b["pierce"]) - bpierce])

	# —— U05：MISS×2 + 攻击技能 → 该技能伤害 +50%，只进普通伤害与该元素桶 ——
	_equip([FIRE_SWORD], ["res://resources/skills/magic_bolt.tres"])
	var c: Dictionary = _settle_cards([SYM_MISS, SYM_MISS, SYM_ARCANE_BOLT],
		["none", "none", "light"], ["", "", "skill:magic_bolt"])
	var d_skill := float((c["source_dmg"] as Dictionary).get("skill:magic_bolt", 0.0))
	_check(d_skill > 0.0, "U05 前提：技能牌已入账伤害 D=%.1f" % d_skill)
	var dmg_c := float(c["dmg"])
	var pierce_c := float(c["pierce"])
	var light_c := float((c["dmg_bucket_by_elem"] as Dictionary).get("light", 0.0))
	_duel.combat._apply_patterns(c)
	_check(String(c.get("pattern_anomaly", "")) == "U05", "U05 命中")
	var dmg_delta := float(c["dmg"]) - dmg_c
	_check(absf(dmg_delta - d_skill * 0.5) < 0.01,
		"U05 指定技能伤害 +50%%（+%.2f，期望 %.2f）" % [dmg_delta, d_skill * 0.5])
	_check(absf(float((c["dmg_bucket_by_elem"] as Dictionary).get("light", 0.0))
		- (light_c + d_skill * 0.5)) < 0.01,
		"U05 补进该技能元素桶（light %.1f → %.1f）" % [
			light_c, float((c["dmg_bucket_by_elem"] as Dictionary).get("light", 0.0))])
	_check(is_equal_approx(float(c["pierce"]), pierce_c),
		"U05 不追加穿透（pierce %.1f → %.1f）" % [pierce_c, float(c["pierce"])])
	var ua: Array = MATCHER.solve_rule_assignment(MATCHER.cards_from_grid(_duel),
		u05.match_rule, true)
	var ua_txt: Array[String] = []
	for card in ua:
		var cd: Dictionary = card
		var src := String(cd.get("source", ""))
		ua_txt.append(src if src != "" else String(cd["sym"].resource_path).get_file().get_basename())
	print("U05RECON|D=%.2f|dmg+%.2f|pierce+%.2f|assign=%s" % [
		d_skill, dmg_delta, float(c["pierce"]) - pierce_c, " > ".join(ua_txt)])

	# —— U05 白盒：同回合另一技能与武器都不放大（只读分配到的 skill:<id>）——
	var acc2: Dictionary = _duel.combat._new_acc()
	acc2["source_dmg"] = {"skill:magic_bolt": 20.0, "skill:frost_shard": 30.0, "fire_sword": 100.0}
	acc2["dmg"] = 150.0
	acc2["dmg_bucket_by_elem"] = {"light": 20.0, "ice": 30.0, "fire": 100.0}
	var bolt_card := {"sym": load(SYM_ARCANE_BOLT), "element": "light",
		"source": "skill:magic_bolt", "source_kind": "skill",
		"source_element": "light", "valid": true}
	var miss_card := {"sym": load(SYM_MISS), "element": "none", "source": "",
		"source_kind": "resource", "source_element": "none", "valid": true}
	var src_before := JSON.stringify(acc2["source_dmg"])
	PATTERN_EFFECTS.apply(acc2, u05, {"ctrl": _duel,
		"assignment": [miss_card, miss_card, bolt_card]})
	_check(is_equal_approx(float(acc2["dmg"]), 160.0),
		"U05 白盒：D=20 → dmg 150→160（%.1f）" % float(acc2["dmg"]))
	_check(is_equal_approx(float((acc2["dmg_bucket_by_elem"] as Dictionary).get("light", 0.0)), 30.0)
		and is_equal_approx(float((acc2["dmg_bucket_by_elem"] as Dictionary).get("ice", 0.0)), 30.0)
		and is_equal_approx(float((acc2["dmg_bucket_by_elem"] as Dictionary).get("fire", 0.0)), 100.0),
		"U05 白盒：其它技能（ice 30）与武器（fire 100）桶不变")
	_check(JSON.stringify(acc2["source_dmg"]) == src_before,
		"U05 白盒：source_dmg 账不被改写")

	# —— U05 覆盖 special 攻击技能：holy_verdict + MISS×2 → 只放大圣裁自身 ——
	var SYM_HOLY_VERDICT := "res://resources/symbols/holy_verdict.tres"
	_equip([FIRE_SWORD], ["res://resources/skills/holy_verdict.tres"])
	var hv: Dictionary = _settle_cards([SYM_MISS, SYM_MISS, SYM_HOLY_VERDICT],
		["none", "none", "light"], ["", "", "skill:holy_verdict"])
	var hv_d := float((hv["source_dmg"] as Dictionary).get("skill:holy_verdict", 0.0))
	var hv_dmg0 := float(hv["dmg"])
	_duel.combat._apply_patterns(hv)
	_check(String(hv.get("pattern_anomaly", "")) == "U05",
		"U05 special 局面结算异常牌谱（实际 %s）" % String(hv.get("pattern_anomaly", "")))
	_check(hv_d > 0.0 and absf((float(hv["dmg"]) - hv_dmg0) - hv_d * 0.5) < 0.01,
		"U05 holy_verdict 伤害 +50%%（D=%.1f，+%.2f）" % [hv_d, float(hv["dmg"]) - hv_dmg0])
	print("U05HOLY|D=%.2f|dmg+%.2f|anomaly=%s" % [
		hv_d, float(hv["dmg"]) - hv_dmg0, String(hv.get("pattern_anomaly", ""))])

	var acc3: Dictionary = _duel.combat._new_acc()
	acc3["source_dmg"] = {"skill:holy_verdict": 20.0, "skill:magic_bolt": 30.0,
		"fire_sword": 100.0}
	acc3["dmg"] = 150.0
	acc3["dmg_bucket_by_elem"] = {"light": 20.0, "ice": 30.0, "fire": 100.0}
	var hv_card := {"sym": load(SYM_HOLY_VERDICT), "element": "light",
		"source": "skill:holy_verdict", "source_kind": "skill",
		"source_element": "light", "valid": true}
	PATTERN_EFFECTS.apply(acc3, u05, {"ctrl": _duel,
		"assignment": [miss_card, miss_card, hv_card]})
	_check(is_equal_approx(float(acc3["dmg"]), 160.0),
		"U05 白盒 holy_verdict：D=20 → dmg 150→160（%.1f）" % float(acc3["dmg"]))
	_check(is_equal_approx(float((acc3["dmg_bucket_by_elem"] as Dictionary).get("light", 0.0)), 30.0)
		and is_equal_approx(float((acc3["dmg_bucket_by_elem"] as Dictionary).get("ice", 0.0)), 30.0)
		and is_equal_approx(float((acc3["dmg_bucket_by_elem"] as Dictionary).get("fire", 0.0)), 100.0),
		"U05 白盒 holy_verdict：其它技能（ice 30）与武器（fire 100）桶不变")

	# —— 反例：缺项不命中，且不产生 U 收益 ——
	_equip([FIRE_SWORD], [])
	var n1: Dictionary = _settle_cards([SYM_MISS, SYM_TRASH, SYM_ARCANE_BOLT],
		["none", "none", "light"], ["", "", "skill:magic_bolt"])
	_duel.combat._apply_patterns(n1)
	_check(String(n1.get("pattern_anomaly", "")) == "",
		"U05 MISS＋废铁＋攻击技能 → 无 U（实际 %s）" % String(n1.get("pattern_anomaly", "")))
	_equip([FIRE_SWORD], [SKILL_GUARD])
	var n2: Dictionary = _settle_cards([SYM_MISS, SYM_MISS, SYM_GUARD],
		["none", "none", "none"], ["", "", "skill:guard"])
	_duel.combat._apply_patterns(n2)
	_check(String(n2.get("pattern_anomaly", "")) == "",
		"U05 MISS×2＋护盾技能 → 无 U（实际 %s）" % String(n2.get("pattern_anomaly", "")))
	_equip([FIRE_SWORD], ["res://resources/skills/fire_breath.tres"])
	var n3: Dictionary = _settle_cards([SYM_MISS, SYM_FIRE_BREATH, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["", "skill:fire_breath", "fire_sword"])
	var gold_n3 := int(_duel.gold)
	_duel.combat._apply_patterns(n3)
	_check(String(n3.get("pattern_anomaly", "")) == ""
		and int(_duel.gold) == gold_n3,
		"U02 power 技能 → 无 U（实际 %s）" % String(n3.get("pattern_anomaly", "")))
	_equip([FIRE_SWORD], [SKILL_GUARD])
	var n4: Dictionary = _settle_cards([SYM_MISS, SYM_GUARD, SYM_GOLD],
		["none", "none", "none"], ["", "skill:guard", ""])
	_duel.combat._apply_patterns(n4)
	_check(String(n4.get("pattern_anomaly", "")) == "",
		"U02 缺武器（MISS+护盾技能+金币）→ 无 U（实际 %s）" % String(n4.get("pattern_anomaly", "")))


func _files_containing(needle: String, root: String = "res://scripts") -> Array:
	var out: Array = []
	for path in _scan_gd(root):
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			continue
		var txt := f.get_as_text()
		f.close()
		if txt.contains(needle):
			out.append(path)
	return out


func _scan_gd(root: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(root)
	if d == null:
		return out
	d.list_dir_begin()
	var name := d.get_next()
	while name != "":
		if d.current_is_dir():
			if name != "." and name != "..":
				out.append_array(_scan_gd(root + "/" + name))
		elif name.ends_with(".gd"):
			out.append(root + "/" + name)
		name = d.get_next()
	d.list_dir_end()
	return out



func _test_w02_w05_w06() -> void:
	var ICE_GUN := "res://resources/weapon_templates/ice_gun.tres"
	var FROST_BLADE := "res://resources/weapon_templates/frost_blade.tres"
	var ICE_STAFF := "res://resources/weapon_templates/ice_staff.tres"
	var SYM_ICE := "res://resources/symbols/ice_crystal.tres"
	var NIGHT := "res://resources/weapon_templates/night_scythe.tres"
	var ABYSS := "res://resources/weapon_templates/abyss_scythe.tres"
	var SYM_SHADOW := "res://resources/symbols/shadow_slash.tres"
	var IRON := "res://resources/weapon_templates/iron_sword.tres"

	# —— W02 霜封：霜冻 +2；已有 ≥4 层时敌方攻击 ×0.8 ——
	# 2026-12-01：ice_staff 现在自带 SIG_W02_ICESTAFF（会替换基础效果），
	# 改用「两把带签名武器但本手牌两条签名都不成立」的正式池组合测 W02 基础数值：
	# 手牌全部来自 absolute_zero，ICESTAFF 的 source=ice_staff 不成立；
	# ZERO 的 ice_shot 不出现。基础 W02 仍由 ice_crystal + 两张冰伤成立。
	var ABSOLUTE_ZERO := "res://resources/weapon_templates/absolute_zero.tres"
	var SYM_ESSENCE := "res://resources/symbols/essence_ice.tres"
	_equip([ICE_STAFF, ABSOLUTE_ZERO])
	_duel.enemy_status.clear()
	_duel.enemy_status["frost"] = 0
	var a2: Dictionary = _settle_cards([SYM_ICE, SYM_ESSENCE, SYM_ICE],
		["ice", "ice", "ice"], ["absolute_zero", "absolute_zero", "absolute_zero"])
	_duel.combat._apply_patterns(a2)
	_check(String(a2.get("pattern_equipment", "")) == "W02",
		"W02 被判定生效（%s）" % String(a2.get("pattern_equipment", "")))
	_check(String(a2.get("pattern_signature", "")) == "",
		"W02 基础数值手牌不触发任何冰系签名（%s）" % String(a2.get("pattern_signature", "")))
	_check(int((a2.get("pattern_status", {}) as Dictionary).get("frost", 0)) == 2,
		"W02 霜冻 +2（%d）" % int((a2.get("pattern_status", {}) as Dictionary).get("frost", 0)))
	_check(is_equal_approx(float(_duel._pattern_enemy_atk_mult), 1.0),
		"W02 未达 4 层时不削弱敌方攻击")
	# 已有 2 层 + 本次 2 层 = 4 → 触发削弱
	_duel.enemy_status["frost"] = 2
	_duel._pattern_enemy_atk_mult = 1.0
	var a2b: Dictionary = _settle_cards([SYM_ICE, SYM_ESSENCE, SYM_ICE],
		["ice", "ice", "ice"], ["absolute_zero", "absolute_zero", "absolute_zero"])
	_duel.combat._apply_patterns(a2b)
	_check(is_equal_approx(float(_duel._pattern_enemy_atk_mult), 0.8),
		"W02 达到 4 层时敌方攻击 ×0.8（%.2f）" % float(_duel._pattern_enemy_atk_mult))

	# —— W05 暗影处刑：暗伤害按比例转穿透；HP 低于 35% 时比例提高 ——
	_equip([NIGHT, ABYSS])
	_duel.enemy_hp = 1000
	_duel.enemy_hp_max = 1000
	var a5: Dictionary = _settle_cards(["res://resources/symbols/shadow_slash.tres", "res://resources/symbols/shadow_slash.tres", "res://resources/symbols/shadow_slash.tres"],
		["dark", "dark", "dark"], ["night_scythe", "abyss_scythe", "night_scythe"])
	var dark_bucket: float = float((a5["dmg_bucket_by_elem"] as Dictionary).get("dark", 0.0))
	var dmg_before: float = float(a5["dmg"])
	_duel.combat._apply_patterns(a5)
	_check(String(a5.get("pattern_equipment", "")) == "W05",
		"W05 被判定生效（%s）" % String(a5.get("pattern_equipment", "")))
	_check(float(a5["pierce"]) > 0.0, "W05 把暗伤害转成穿透（%.1f）" % float(a5["pierce"]))
	# 夜幕镰刀在场 → SIG_W05_NIGHT：比例 30%
	_check(String(a5.get("pattern_signature", "")) == "SIG_W05_NIGHT",
		"夜幕镰刀签名生效（%s）" % String(a5.get("pattern_signature", "")))
	_check(absf((dmg_before - float(a5["dmg"])) - dark_bucket * 0.3) < 1.0,
		"W05 带签名常态转移 30%%（移出 %.1f，期望 %.1f）" % [dmg_before - float(a5["dmg"]), dark_bucket * 0.3])
	# HP 低于 35% → 35%
	_duel.enemy_hp = 100
	_duel.enemy_hp_max = 1000
	var a5b: Dictionary = _settle_cards(["res://resources/symbols/shadow_slash.tres", "res://resources/symbols/shadow_slash.tres", "res://resources/symbols/shadow_slash.tres"],
		["dark", "dark", "dark"], ["night_scythe", "abyss_scythe", "night_scythe"])
	var bucket_b: float = float((a5b["dmg_bucket_by_elem"] as Dictionary).get("dark", 0.0))
	var dmg_b_before: float = float(a5b["dmg"])
	_duel.combat._apply_patterns(a5b)
	# 签名把处决线从 35% 提到 50%
	_check(absf((dmg_b_before - float(a5b["dmg"])) - bucket_b * 0.5) < 1.0,
		"W05 带签名处决线以下转移 50%%（移出 %.1f，期望 %.1f）" % [dmg_b_before - float(a5b["dmg"]), bucket_b * 0.5])
	# 换一对无签名的暗武器，验证基础 20% / 35%
	_equip(["res://resources/weapon_templates/abyss_scythe.tres",
		"res://resources/weapon_templates/gloom_saber.tres"])
	_duel.enemy_hp = 1000
	_duel.enemy_hp_max = 1000
	var a5c: Dictionary = _settle_cards(["res://resources/symbols/shadow_slash.tres", "res://resources/symbols/shadow_slash.tres", "res://resources/symbols/shadow_slash.tres"],
		["dark", "dark", "dark"], ["abyss_scythe", "gloom_saber", "abyss_scythe"])
	var bucket_c: float = float((a5c["dmg_bucket_by_elem"] as Dictionary).get("dark", 0.0))
	var dmg_c: float = float(a5c["dmg"])
	_duel.combat._apply_patterns(a5c)
	_check(String(a5c.get("pattern_signature", "")) == "", "无高阶暗武器时不触发签名")
	_check(absf((dmg_c - float(a5c["dmg"])) - bucket_c * 0.2) < 1.0, "W05 无签名时基础 20%")

	# —— W06 无锋磨砺：无元素伤害 +20% ——
	_equip([DAGGER, IRON])
	_duel.enemy_hp = 1000
	_duel.enemy_hp_max = 1000
	var a6: Dictionary = _settle_cards([SYM_FIRE_SLASH, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["none", "none", "none"], ["dagger", "iron_sword", "dagger"])
	var none_dmg: float = float((a6["dmg_by_elem"] as Dictionary).get("none", 0.0))
	var d6_before: float = float(a6["dmg"])
	_duel.combat._apply_patterns(a6)
	_check(String(a6.get("pattern_equipment", "")) == "W06",
		"W06 被判定生效（%s）" % String(a6.get("pattern_equipment", "")))
	_check(absf((float(a6["dmg"]) - d6_before) - none_dmg * 0.2) < 1.0,
		"W06 无元素伤害 +20%%（+%.1f，期望 %.1f）" % [float(a6["dmg"]) - d6_before, none_dmg * 0.2])
	_check(float(a6["dmg"]) > 0.0 and not (a6["status_stacks"] as Dictionary).has("gold"),
		"W06 不提供金币或其它资源")


# J2：W08 冰火二重 / W09 坚壁协同——固定手牌结算对账。
func _test_w08_w09_effects() -> void:
	var FROST_DAGGER := "res://resources/weapon_templates/frost_dagger.tres"
	var IRON_SLASH := "res://resources/symbols/iron_slash.tres"
	var IRON_WALL := "res://resources/symbols/iron_wall.tres"

	# W08：火斩＋冰晶＋任意武器；火冰伤害 20% 转穿透，燃烧/霜冻各 +1。
	_equip([FIRE_SWORD, FROST_DAGGER])
	var a8: Dictionary = _settle_cards([SYM_FIRE_SLASH, SYM_ICE_CRYSTAL, SYM_FIRE_SLASH],
		["fire", "ice", "fire"], ["fire_sword", "frost_dagger", "fire_sword"])
	var fire_ice := float((a8["dmg_bucket_by_elem"] as Dictionary).get("fire", 0.0)) \
		+ float((a8["dmg_bucket_by_elem"] as Dictionary).get("ice", 0.0))
	var pierce8_before := float(a8["pierce"])
	_duel.combat._apply_patterns(a8)
	_check(String(a8.get("pattern_equipment", "")) == "W08",
		"W08 被判定生效（%s）" % String(a8.get("pattern_equipment", "")))
	_check(absf((float(a8["pierce"]) - pierce8_before) - fire_ice * 0.2) < 0.01,
		"W08 火冰伤害 20%% 转穿透（移入 %.1f，期望 %.1f）" % [
			float(a8["pierce"]) - pierce8_before, fire_ice * 0.2])
	_check(int((a8.get("pattern_status", {}) as Dictionary).get("burn", 0)) == 1
		and int((a8.get("pattern_status", {}) as Dictionary).get("frost", 0)) == 1,
		"W08 燃烧/霜冻各 +1")
	print("W08RECON|fire_sword|火冰 %.1f|移入穿透 %.1f|期望 %.1f|燃烧 %d|霜冻 %d" % [
		fire_ice, float(a8["pierce"]) - pierce8_before, fire_ice * 0.2,
		int((a8.get("pattern_status", {}) as Dictionary).get("burn", 0)),
		int((a8.get("pattern_status", {}) as Dictionary).get("frost", 0))])

	# C1/C2：换武器不改效果。W08 只读 dmg_bucket_by_elem 的 fire/ice 桶，不绑定具体武器；
	# 主门禁构筑 cinder_saber + frost_dagger 与第二复核 inferno_axe + frost_dagger 必须
	# 与 fire_sword 构筑给出同一套结算（20% 转穿透、燃烧 +1、霜冻 +1）。
	for pair in [
		["res://resources/weapon_templates/cinder_saber.tres", "cinder_saber"],
		["res://resources/weapon_templates/inferno_axe.tres", "inferno_axe"],
	]:
		_equip([String(pair[0]), FROST_DAGGER])
		var src_id := String(pair[1])
		var ax: Dictionary = _settle_cards([SYM_FIRE_SLASH, SYM_ICE_CRYSTAL, SYM_FIRE_SLASH],
			["fire", "ice", "fire"], [src_id, "frost_dagger", src_id])
		var fi := float((ax["dmg_bucket_by_elem"] as Dictionary).get("fire", 0.0)) \
			+ float((ax["dmg_bucket_by_elem"] as Dictionary).get("ice", 0.0))
		var pierce_x := float(ax["pierce"])
		_duel.combat._apply_patterns(ax)
		_check(String(ax.get("pattern_equipment", "")) == "W08",
			"W08（%s 构筑）被判定生效（%s）" % [src_id, String(ax.get("pattern_equipment", ""))])
		_check(absf((float(ax["pierce"]) - pierce_x) - fi * 0.2) < 0.01,
			"W08（%s 构筑）火冰伤害 20%% 转穿透（移入 %.1f，期望 %.1f）" % [
				src_id, float(ax["pierce"]) - pierce_x, fi * 0.2])
		_check(int((ax.get("pattern_status", {}) as Dictionary).get("burn", 0)) == 1
			and int((ax.get("pattern_status", {}) as Dictionary).get("frost", 0)) == 1,
			"W08（%s 构筑）燃烧/霜冻各 +1" % src_id)
		print("W08RECON|%s|火冰 %.1f|移入穿透 %.1f|期望 %.1f|燃烧 %d|霜冻 %d" % [
			src_id, fi, float(ax["pierce"]) - pierce_x, fi * 0.2,
			int((ax.get("pattern_status", {}) as Dictionary).get("burn", 0)),
			int((ax.get("pattern_status", {}) as Dictionary).get("frost", 0))])

	# W09：铁斩＋铁壁＋任意武器；铁斩伤害 ×1.25（追加差值），护盾 +2。
	_equip(["res://resources/weapon_templates/mace.tres", "res://resources/weapon_templates/iron_sword.tres"])
	var a9: Dictionary = _settle_cards([IRON_SLASH, IRON_WALL, IRON_SLASH],
		["none", "none", "none"], ["mace", "mace", "iron_sword"])
	var iron_dmg := float((a9["dmg_by_sym"] as Dictionary).get(IRON_SLASH, 0.0))
	var dmg9_before := float(a9["dmg"])
	var shield9_before := int(a9["shield"])
	_duel.combat._apply_patterns(a9)
	_check(String(a9.get("pattern_equipment", "")) == "W09",
		"W09 被判定生效（%s）" % String(a9.get("pattern_equipment", "")))
	_check(absf((float(a9["dmg"]) - dmg9_before) - iron_dmg * 0.25) < 0.01,
		"W09 铁斩 ×1.25 追加差值（+%.1f，期望 %.1f）" % [
			float(a9["dmg"]) - dmg9_before, iron_dmg * 0.25])
	_check(int(a9["shield"]) - shield9_before == 2,
		"W09 铁誓护盾 +2（实际 +%d）" % (int(a9["shield"]) - shield9_before))


# I：三轨隔离——技能牌不能填武器牌谱，T 恰好 1 技能 + 2 武器，每轨各最多一条。
func _test_tracks() -> void:
	var aegis = load(SKILL_AEGIS)
	var aegis_sym := String(aegis.symbol.resource_path)
	var guard = load(SKILL_GUARD)
	var guard_sym := String(guard.symbol.resource_path)

	# ① 2 张武器牌 + 1 张技能牌 → W01 不能触发（「任意武器牌」不接受技能牌）
	_equip([FIRE_SWORD, FLAME_STAFF], [SKILL_AEGIS])
	var acc: Dictionary = _settle_cards([SYM_FIRE_SLASH, SYM_BURN, aegis_sym],
		["none", "fire", "none"], ["fire_sword", "fire_sword", "skill:aegis"])
	_duel.combat._apply_patterns(acc)
	_check(String(acc.get("pattern_equipment", "")) == "",
		"技能牌不能充当武器牌谱的组件（实际 %s）" % String(acc.get("pattern_equipment", "")))
	var kinds := []
	for c in MATCHER.cards_from_grid(_duel):
		kinds.append(String(c.get("source_kind", "")))
	_check(kinds.count("skill") == 1 and kinds.count("weapon") == 2,
		"来源类别判定正确（%s）" % str(kinds))

	# ② 1 技能 + 2 武器触发真实 T02（guard 是通用 shield 技能，不归 T04/T06）
	_equip([FIRE_SWORD, FLAME_STAFF], [SKILL_GUARD])
	var acc2: Dictionary = _settle_cards([guard_sym, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["none", "none", "none"], ["skill:guard", "fire_sword", "fire_sword"])
	var shield_before2: float = float(acc2["shield"])
	_duel.combat._apply_patterns(acc2)
	_check(String(acc2.get("pattern_skill", "")) == "T02",
		"1 技能 + 2 武器触发 T02（实际 %s）" % String(acc2.get("pattern_skill", "")))
	_check(float(acc2["shield"]) > shield_before2,
		"防御术式效果落地（护盾 %.0f → %.0f）" % [shield_before2, float(acc2["shield"])])

	# ③ 2 张技能牌不触发术式（基础设计只要求 1 个技能槽）
	var acc3: Dictionary = _settle_cards([aegis_sym, aegis_sym, SYM_FIRE_SLASH],
		["none", "none", "none"], ["skill:aegis", "skill:aegis", "fire_sword"])
	_duel.combat._apply_patterns(acc3)
	_check(String(acc3.get("pattern_skill", "")) == "",
		"两张技能牌不触发术式（实际 %s）" % String(acc3.get("pattern_skill", "")))

	# ④ 同一回合 W 与 T 可以各触发一条（不同轨互不挤占）
	var acc4: Dictionary = _settle_cards([SYM_FIRE_SLASH, SYM_BURN, guard_sym],
		["none", "fire", "none"], ["fire_sword", "fire_sword", "skill:guard"])
	_equip([FIRE_SWORD, FLAME_STAFF], [SKILL_GUARD])
	_duel.combat._apply_patterns(acc4)
	# 这里只有 2 张武器牌，W01 不触发；但 T 需要 shield 技能，guard 是 shield → 可触发
	_check(String(acc4.get("pattern_skill", "")) == "T02",
		"W 不成立时技能轨仍独立触发（实际 %s）" % String(acc4.get("pattern_skill", "")))


# N：W03 同符号约束——三张毒系武器伤害牌，至少两张同符号。
# 同符号约束只在分配完成后校验，不放松条件匹配；不同符号/技能毒伤都不能顶替。
func _test_w03_same_symbol() -> void:
	var pd: PatternData = load("res://resources/patterns/w03_venom_burst.tres")
	var rule: Dictionary = pd.match_rule
	var vb := _raw_card("res://resources/symbols/venom_bite.tres", "poison_dagger")
	var vb2 := _raw_card("res://resources/symbols/venom_bite.tres", "venom_sickle")
	var viper := _raw_card("res://resources/symbols/viper_lash.tres", "venom_sickle")
	var bolt := _raw_card("res://resources/symbols/plague_bolt.tres", "plague_reaper")
	var orb := _raw_card("res://resources/symbols/plague_orb.tres", "miasma_staff")
	var skill_poison := _raw_card("res://resources/symbols/plague_bolt.tres",
		"skill:venom_bolt", "skill")
	_check(int(pd.same_symbol_min) == 2 and int(rule.get("same_symbol_min", 0)) == 2,
		"N W03 same_symbol_min 字段与规则一致（字段 %d / 规则 %d）" % [
			int(pd.same_symbol_min), int(rule.get("same_symbol_min", 0))])
	_check(MATCHER.solve_rule([vb, vb2, orb], rule),
		"N W03 两把武器各出一张同符号 + 一张异符号 → 命中")
	_check(MATCHER.solve_rule([vb, vb2, _raw_card("res://resources/symbols/venom_bite.tres", "poison_dagger")], rule),
		"N W03 三张同符号但来自两把武器 → 命中")
	_check(not MATCHER.solve_rule([vb, viper, bolt], rule),
		"N W03 三张异符号毒伤武器 → 不命中（same_symbol_min=2）")
	_check(not MATCHER.solve_rule([vb, vb, viper], rule),
		"N W03 同符号对子来自同一把武器 → 不命中（必须两把武器共同凑）")
	_check(not MATCHER.solve_rule([vb, vb, vb], rule),
		"N W03 单武器贡献两张同符号 + 第三张同源 → 不命中")
	var loose: Dictionary = rule.duplicate(true)
	loose["same_symbol_cross_source"] = false
	_check(MATCHER.solve_rule([vb, vb, vb], loose),
		"N W03 仅关掉 cross_source 时同源三张同符号会命中（判别力证明）")
	_check(not MATCHER.solve_rule([vb, vb2, skill_poison], rule),
		"N W03 第三张为技能毒伤 → 不命中（来源必须是武器）")
	_check(MATCHER.solve_rule([vb, viper, orb], {"all": [
		{"kind": "damage", "source_element": "poison", "source_kind": "weapon"},
		{"kind": "damage", "source_element": "poison", "source_kind": "weapon"},
		{"kind": "damage", "source_element": "poison", "source_kind": "weapon"},
	]}), "N 未写 same_symbol_min 的同条件规则仍按原语义命中（默认不约束）")


func _raw_card(path: String, src: String, kind: String = "weapon") -> Dictionary:
	var s = load(path)
	return {"sym": s, "element": "poison", "source": src,
		"source_kind": kind, "source_element": "poison", "valid": true}


# A1：W03 十对矩阵——同线 4 对命中，跨线 6 对不命中，且三张毒伤都满足基础三条件。
# 每条都打印逐对结果，失败时带同符号数/来源数与三张牌，便于定位。
func _test_w03_pair_matrix() -> void:
	var pd: PatternData = load("res://resources/patterns/w03_venom_burst.tres")
	var rule: Dictionary = pd.match_rule
	var control: Dictionary = {"all": [
		{"kind": "damage", "source_element": "poison", "source_kind": "weapon"},
		{"kind": "damage", "source_element": "poison", "source_kind": "weapon"},
		{"kind": "damage", "source_element": "poison", "source_kind": "weapon"},
	]}
	var vb := "res://resources/symbols/venom_bite.tres"
	var viper := "res://resources/symbols/viper_lash.tres"
	var bolt := "res://resources/symbols/plague_bolt.tres"
	var vbolt := "res://resources/symbols/venom_bolt.tres"
	var spray := "res://resources/symbols/corrosive_spray.tres"
	var orb := "res://resources/symbols/plague_orb.tres"
	var pairs := [
		# 同线：毒咬线 3 对 + 腐蚀线 1 对 → 命中
		{"name": "毒咬 dagger+sickle", "cards": [vb, "poison_dagger", vb, "venom_sickle", vb, "poison_dagger"], "hit": true},
		{"name": "毒咬 dagger+reaper", "cards": [vb, "poison_dagger", vb, "plague_reaper", vb, "poison_dagger"], "hit": true},
		{"name": "毒咬 sickle+reaper", "cards": [vb, "venom_sickle", vb, "plague_reaper", viper, "venom_sickle"], "hit": true},
		{"name": "腐蚀 queen+miasma", "cards": [spray, "venom_queen", spray, "miasma_staff", orb, "miasma_staff"], "hit": true},
		# 跨线：6 对 → 不命中；三张符号互不相同，避免用同源对子假证
		{"name": "跨线 dagger+queen", "cards": [vb, "poison_dagger", vbolt, "venom_queen", spray, "venom_queen"], "hit": false},
		{"name": "跨线 dagger+miasma", "cards": [vb, "poison_dagger", orb, "miasma_staff", spray, "miasma_staff"], "hit": false},
		{"name": "跨线 sickle+queen", "cards": [viper, "venom_sickle", vbolt, "venom_queen", spray, "venom_queen"], "hit": false},
		{"name": "跨线 sickle+miasma", "cards": [viper, "venom_sickle", orb, "miasma_staff", spray, "miasma_staff"], "hit": false},
		{"name": "跨线 reaper+queen", "cards": [bolt, "plague_reaper", vbolt, "venom_queen", spray, "venom_queen"], "hit": false},
		{"name": "跨线 reaper+miasma", "cards": [bolt, "plague_reaper", orb, "miasma_staff", spray, "miasma_staff"], "hit": false},
	]
	for pair in pairs:
		var raw: Array = pair["cards"]
		var cards: Array = [
			_raw_card(String(raw[0]), String(raw[1])),
			_raw_card(String(raw[2]), String(raw[3])),
			_raw_card(String(raw[4]), String(raw[5])),
		]
		var hit: bool = MATCHER.solve_rule(cards, rule)
		var settled: bool = MATCHER.solve_rule(cards, control)
		var stats := _same_symbol_stats(cards)
		var desc := "%s:%s / %s:%s / %s:%s" % [
			String(raw[1]), String(raw[0]).get_file().get_basename(),
			String(raw[3]), String(raw[2]).get_file().get_basename(),
			String(raw[5]), String(raw[4]).get_file().get_basename()]
		print("  W03MATRIX %-20s hit=%s control=%s same=%d/%d srcs=%d cards=%s" % [
			String(pair["name"]), str(hit), str(settled), stats[0], stats[1], stats[2], desc])
		_check(hit == bool(pair["hit"]),
			"A1 W03 矩阵 %s：期望 %s 实际 %s（同符号 %d/%d，来源 %d；%s）" % [
				String(pair["name"]), "命中" if bool(pair["hit"]) else "不命中",
				"命中" if hit else "不命中", stats[0], stats[1], stats[2], desc])
		_check(settled,
			"A1 W03 矩阵 %s：三张毒伤正常结算（不是空转）" % String(pair["name"]))


func _same_symbol_stats(cards: Array) -> Array:
	var counts := {}
	var srcs := {}
	for c in cards:
		var path := String((c["sym"] as SymbolData).resource_path)
		counts[path] = int(counts.get(path, 0)) + 1
		if not srcs.has(path):
			srcs[path] = {}
		(srcs[path] as Dictionary)[String(c.get("source", ""))] = true
	var best := 0
	var best_srcs := 0
	for path in counts:
		best = maxi(best, int(counts[path]))
		best_srcs = maxi(best_srcs, (srcs[path] as Dictionary).size())
	return [best, int(cards.size()), best_srcs]


func _finish() -> void:
	# 防假绿：运行时错误会中断函数、静默少检查，只看 fails 会误判通过。
	if _checks < EXPECTED_CHECKS:
		_fails += 1
		print("PATTERNMATCH|FAIL|检查数不足：%d < %d（疑似运行时错误中断）" % [_checks, EXPECTED_CHECKS])
	print("---")
	print("PATTERNMATCH|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("PATTERNMATCH|FAIL|" + what)
