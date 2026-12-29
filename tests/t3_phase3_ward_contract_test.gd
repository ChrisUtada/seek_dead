extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# T3 阶段 3（修正版 A）· 元素护盾符号契约（2026-11-28）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3_phase3_ward_contract_test.tscn
#
# 覆盖：
#   A2 四个 ward 符号存在且字段正确
#   A1 正式 + 归档武器都不再持有 kind=="status" 符号
#   四个 ward 只被 11 把正式武器引用，不进技能/增益/其它池
#   D1 护盾四档：单张 1 / 两张 2 / 同源三连 3×crit_mult / 跨来源三连 4.5
#   D2 护盾牌不产伤害/穿透/特殊/元素/充能/状态/on_hit_status
#   D3 护盾牌可作「任意武器牌」，不可作「攻击牌」或「防御技能牌」
#   D5 symbol_category=="flame" 成员精确为 {burn, fire_slash, flame_special, ember_ward}
#   D6 护盾牌不满足 W01/W04/W05/W07 的任何伤害/特殊条件
#   D7 类别条件与 kind 条件的正反例：{flame} 命中 ember_ward，{flame, kind=damage} 不命中
#   D8 ember_ward 只提供 1 点护盾，不改变 dmg / dmg_by_elem / source_dmg
#   D9 W07 三例：铁剑+两张 ember、铁剑+ember+fire_slash 命中；铁剑+两张非 ember ward 不命中
#
# 改前（ward 未建、11 把仍带状态）本套件应为红；改后全绿。
# ============================================================================

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")
const WEAPON_DIR := "res://resources/weapon_templates"
const SYMBOL_DIR := "res://resources/symbols"
const PATTERN_DIR := "res://resources/patterns"

# D6 反证用：四条带伤害/特殊条件的牌谱。
const DAMAGE_PATTERNS := {
	"W01": PATTERN_DIR + "/w01_flame_resonance.tres",
	"W04": PATTERN_DIR + "/w04_holy_volley.tres",
	"W05": PATTERN_DIR + "/w05_shadow_execution.tres",
	"W07": PATTERN_DIR + "/w07_enhanced_ember.tres",
}

# D5 冻结的 flame 类别成员（顺序无关）。
const FLAME_MEMBERS := ["burn", "fire_slash", "flame_special", "ember_ward"]

# C 组：W07 描述（完整 desc / 卡面短版 card_desc）。
const W07_PATH := PATTERN_DIR + "/w07_enhanced_ember.tres"
const W07_DESC := "需装备铁剑：刀刃牌×1＋火焰牌×2，余烬壁垒也计入火焰牌；燃烧＋1，不增加直接伤害。"
const W07_CARD_DESC := "刀刃×1＋火焰牌×2（含余烬壁垒）"

const WARDS := {
	"ember_ward": {"path": SYMBOL_DIR + "/ember_ward.tres", "label": "🔥🛡", "name": "余烬壁垒", "element": "fire", "category": "flame"},
	"frost_ward": {"path": SYMBOL_DIR + "/frost_ward.tres", "label": "❄🛡", "name": "寒霜壁垒", "element": "ice", "category": "none"},
	"radiant_ward": {"path": SYMBOL_DIR + "/radiant_ward.tres", "label": "✨🛡", "name": "辉光壁垒", "element": "light", "category": "none"},
	"umbral_ward": {"path": SYMBOL_DIR + "/umbral_ward.tres", "label": "🌑🛡", "name": "幽影壁垒", "element": "dark", "category": "none"},
}

# 11 把正式武器 → 本批替换进去的 ward。
const MIGRATED := {
	"fire_sword": "ember_ward",
	"cinder_saber": "ember_ward",
	"inferno_axe": "ember_ward",
	"frost_dagger": "frost_ward",
	"acolyte_blade": "radiant_ward",
	"dawn_bow": "radiant_ward",
	"holy_sword": "radiant_ward",
	"gloom_saber": "umbral_ward",
	"shadow_dagger": "umbral_ward",
	"night_scythe": "umbral_ward",
	"eclipse_blade": "umbral_ward",
}

var _checks := 0
var _fails := 0
var _duel


func _ready() -> void:
	await _run()
	print("PH3WARD|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func w04_bad_kind_check(rule: Dictionary) -> bool:
	for c in (rule.get("all", []) as Array):
		if c is Dictionary and (c as Dictionary).has("kind") and String((c as Dictionary)["kind"]) not in ["damage", "special"]:
			return false
	return true


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	# A2：四个 ward 资源与字段。
	for id in WARDS:
		var spec: Dictionary = WARDS[id]
		var sym = load(String(spec["path"]))
		_check(sym != null, "A2 ward 存在：%s" % id)
		if sym == null:
			continue
		_check(String(sym.kind) == "shield", "%s kind=shield（实测 %s）" % [id, String(sym.kind)])
		_check(is_equal_approx(float(sym.base), 1.0), "%s base=1（实测 %.2f）" % [id, float(sym.base)])
		_check(String(sym.element) == String(spec["element"]),
			"%s element=%s（实测 %s）" % [id, String(spec["element"]), String(sym.element)])
		_check(String(sym.status_type) == "", "%s status_type 为空" % id)
		_check(String(sym.symbol_category) == String(spec["category"]),
			"%s symbol_category=%s（实测 %s）" % [id, String(spec["category"]), String(sym.symbol_category)])
		_check(not bool(sym.pierce_armor), "%s pierce_armor=false" % id)
		_check(String(sym.label) == String(spec["label"]), "%s label=%s" % [id, String(spec["label"])])
		_check(String(sym.name) == String(spec["name"]), "%s name=%s" % [id, String(spec["name"])])

	# A1：正式 + 归档武器都不能再持有 status 符号。
	var status_weapons: Array[String] = []
	var archived_status: Array[String] = []
	for w in _load_weapons():
		var wid := _weapon_id(w)
		if _has_status_symbol(w):
			if bool(w.get("archived")):
				archived_status.append(wid)
			else:
				status_weapons.append(wid)
	status_weapons.sort()
	archived_status.sort()
	_check(status_weapons.is_empty(), "A1 正式武器状态符号 == 0（实测 %d %s）" % [status_weapons.size(), str(status_weapons)])
	_check(archived_status.is_empty(), "A1 归档武器状态符号 == 0（实测 %d %s）" % [archived_status.size(), str(archived_status)])

	# 每个 ward 的引用文件：只允许 11 把武器中的对应项。
	var ref_files := _ward_reference_files()
	for id in WARDS:
		var want: Array[String] = []
		for wid in MIGRATED:
			if String(MIGRATED[wid]) == id:
				want.append(wid)
		want.sort()
		var got: Array = ref_files.get(id, [])
		got.sort()
		_check(got == want, "%s 只被 %s 引用（实测 %s）" % [id, str(want), str(got)])

	# 建池：11 把全装备后，四个 ward 都在池中，且没有 status 符号。
	await _boot()
	_check(_boot_ok(), "战斗场景可实例化")
	if not _boot_ok():
		return
	_duel.selected_skills.clear()
	_duel.selected_loadout.clear()
	for wid in MIGRATED:
		_duel.selected_loadout.append("%s/%s.tres" % [WEAPON_DIR, wid])
	_duel._build_pool(_duel.selected_loadout)

	var pool_paths := {}
	for item in _duel.pool_items:
		for s in item.get("syms", []):
			if s.size() > 0 and s[0] != null:
				pool_paths[String(s[0].resource_path)] = true
	for id in WARDS:
		_check(pool_paths.has(String(WARDS[id]["path"])), "建池含 %s" % id)
	for p in ["burn", "frost", "holy_burn", "shadow_blight"]:
		_check(not pool_paths.has(SYMBOL_DIR + "/" + p + ".tres"), "池中无状态符号 %s" % p)

	# D1：护盾四档。临时关闭随机暴击，跑完还原。
	var bal = load("res://resources/config/balance_config.tres")
	var old_crit: float = float(bal.crit_chance)
	bal.crit_chance = 0.0
	for sk in _ward_crit_keys():
		_duel._item_crit_chance_map[sk] = -1.0
	var ember := "res://resources/symbols/ember_ward.tres"
	_check(is_equal_approx(_shield_of([[ember, "fire", "fire_sword"]]), 1.0),
		"D1 单张护盾 = 1（实测 %.2f）" % _shield_of([[ember, "fire", "fire_sword"]]))
	_check(is_equal_approx(_shield_of([[ember, "fire", "fire_sword"], [ember, "fire", "fire_sword"]]), 2.0),
		"D1 两张护盾 = 2（实测 %.2f）" % _shield_of([[ember, "fire", "fire_sword"], [ember, "fire", "fire_sword"]]))
	_check(is_equal_approx(_shield_of([
		[ember, "fire", "fire_sword"], [ember, "fire", "fire_sword"], [ember, "fire", "fire_sword"]]), 6.0),
		"D1 同源三连 ×2.0 = 6（实测 %.2f）" % _shield_of([
			[ember, "fire", "fire_sword"], [ember, "fire", "fire_sword"], [ember, "fire", "fire_sword"]]))
	_check(is_equal_approx(_shield_of([
		[ember, "fire", "inferno_axe"], [ember, "fire", "inferno_axe"], [ember, "fire", "inferno_axe"]]), 7.5),
		"D1 同源三连 ×2.5 = 7.5（实测 %.2f）" % _shield_of([
			[ember, "fire", "inferno_axe"], [ember, "fire", "inferno_axe"], [ember, "fire", "inferno_axe"]]))
	_check(is_equal_approx(_shield_of([
		[ember, "fire", "fire_sword"], [ember, "fire", "inferno_axe"], [ember, "fire", "inferno_axe"]]), 4.5),
		"D1 跨来源三连 = 4.5（实测 %.2f）" % _shield_of([
			[ember, "fire", "fire_sword"], [ember, "fire", "inferno_axe"], [ember, "fire", "inferno_axe"]]))
	bal.crit_chance = old_crit

	# D2：单张护盾牌的结算面上只有 shield。
	var d2 := _settle_ward([[ember, "fire", "inferno_axe"]])
	var acc: Dictionary = d2["acc"]
	_check(int(acc.get("dmg", 0)) == 0, "D2 护盾牌 dmg=0（实测 %s）" % str(acc.get("dmg", 0)))
	_check(int(acc.get("pierce", 0)) == 0, "D2 护盾牌 pierce=0")
	_check(int(acc.get("special", 0)) == 0, "D2 护盾牌 special=0")
	_check((acc.get("dmg_by_elem", {}) as Dictionary).is_empty(), "D2 无 dmg_by_elem")
	_check((acc.get("source_dmg", {}) as Dictionary).is_empty(), "D2 无 source_dmg")
	_check(not bool(acc.get("element_resonance", false)), "D2 单张不触发元素共鸣")
	_check(not bool(_duel._eval_adv), "D2 无元素克制标记")
	_check(_duel.get("_charge_elem_counts") == null and _duel.get("charge_points") == null, "D2 元素充能字段已退役")
	_check((acc.get("status_stacks", {}) as Dictionary).is_empty(), "D2 无状态层数")
	_check(_duel.enemy_status.is_empty(), "D2 无 on_hit_status（实测 %s）" % str(_duel.enemy_status))
	_check((acc.get("source_shield", {}) as Dictionary).has("inferno_axe"), "D2 护盾按武器来源入账")

	# D3：牌面元数据与条件正反例。
	var mock := MockSourceCtrl.new()
	var ward = load(ember)
	var weapon_card: Dictionary = MATCHER.card_meta(mock, ward, "fire", "inferno_axe")
	_check(String(weapon_card["source_kind"]) == "weapon", "D3 护盾牌 source_kind=weapon（%s）" % String(weapon_card["source_kind"]))
	_check(MATCHER.solve_rule([weapon_card], {"all": [{"source_kind": "weapon"}]}),
		"D3 可满足「任意武器牌」")
	_check(not MATCHER.solve_rule([weapon_card], {"all": [{"kind": "damage"}]}),
		"D3 不可满足「攻击牌 damage」")
	_check(not MATCHER.solve_rule([weapon_card], {"all": [{"kind": "special"}]}),
		"D3 不可满足「攻击牌 special」")
	_check(not MATCHER.solve_rule([weapon_card], {"all": [{"kind": "shield", "source_kind": "skill"}]}),
		"D3 武器护盾牌不可冒充「防御技能牌」")

	# D5：flame 类别成员精确断言（全量扫描 symbols 目录）。
	var flame_members := _flame_category_members()
	var want_flame: Array = FLAME_MEMBERS.duplicate()
	want_flame.sort()
	_check(flame_members == want_flame,
		"D5 symbol_category==flame 恰为 %s（实测 %s）" % [str(want_flame), str(flame_members)])
	for id in ["frost_ward", "radiant_ward", "umbral_ward"]:
		var wsym = load(SYMBOL_DIR + "/" + id + ".tres")
		_check(wsym != null and String(wsym.symbol_category) == "none",
			"D5 %s symbol_category=none（实测 %s）" % [id, String(wsym.symbol_category) if wsym != null else "<缺失>"])

	# D6：护盾牌不得满足任何 kind=="damage" / kind=="special" 条件。
	# 逐条取出 W01/W04/W05/W07 的伤害/特殊条件（含精确伤害符号条件），传入四张 ward 卡反证。
	for pid in DAMAGE_PATTERNS:
		var pd = load(String(DAMAGE_PATTERNS[pid]))
		_check(pd != null, "D6 牌谱资源存在：%s" % pid)
		if pd == null:
			continue
		var dconds := _damage_conditions(pd.match_rule)
		if pid == "W07":
			# W07 按配方标签判定，本身不要求 kind=damage/special（由 D5/D6 的成员清单与负例守护）。
			_check(dconds.is_empty(), "D6 W07 无 kind=damage/special 条件（实测 %d 条）" % dconds.size())
		else:
			_check(not dconds.is_empty(), "D6 %s 含伤害/特殊条件（%d 条）" % [pid, dconds.size()])
		var hits := 0
		for wid in WARDS:
			var wc: Dictionary = MATCHER.card_meta(mock, load(String(WARDS[wid]["path"])),
				String(WARDS[wid]["element"]), "inferno_axe")
			for cond in dconds:
				if MATCHER.solve_rule([wc], {"all": [cond]}):
					hits += 1
		_check(hits == 0, "D6 %s：四张 ward 对全部伤害/特殊条件零命中（实测 %d 次误命中）" % [pid, hits])

	# D7：类别条件与 kind 条件的正反例；W01/W04 等伤害组合仍显式检查 kind。
	var ember_card: Dictionary = MATCHER.card_meta(mock, ward, "fire", "inferno_axe")
	_check(MATCHER.solve_rule([ember_card], {"all": [{"symbol_category": "flame"}]}),
		"D7 {symbol_category:flame} 命中 ember_ward")
	_check(not MATCHER.solve_rule([ember_card], {"all": [{"symbol_category": "flame", "kind": "damage"}]}),
		"D7 {symbol_category:flame, kind:damage} 不命中 ember_ward")
	for pid in ["W01", "W05"]:
		var pd2 = load(String(DAMAGE_PATTERNS[pid]))
		var kind_damage := 0
		for c in (pd2.match_rule.get("all", []) as Array):
			if c is Dictionary and c.has("kind") and String((c as Dictionary)["kind"]) == "damage":
				kind_damage += 1
		_check(kind_damage >= 1, "D7 %s 条件显式含 kind=damage（%d 条）" % [pid, kind_damage])
	var w04_rule: Dictionary = (load(String(DAMAGE_PATTERNS["W04"])) as PatternData).match_rule
	var w04_light_dmg := 0
	var w04_category_only := 0
	var w04_sym_count := 0
	for c in (w04_rule.get("all", []) as Array):
		if not (c is Dictionary):
			continue
		var cd: Dictionary = c
		if cd.has("symbol_category"):
			w04_category_only += 1
		if cd.has("sym"):
			w04_sym_count += 1
		if cd.get("kind", "") == "damage" and cd.get("source_element", "") == "light":
			w04_light_dmg += 1
	_check(w04_category_only == 0, "D7 W04 不靠 symbol_category 判定攻击（实测 %d 条）" % w04_category_only)
	_check(w04_light_dmg >= 2 and w04_sym_count == 0 and w04_bad_kind_check(w04_rule),
		"D7 Sprint 2A W04 用光系伤害条件锁定攻击牌且无具体符号绑死（光伤条件 %d 条）" % w04_light_dmg)

	# D8：ember_ward 只提供 1 点护盾，前后 dmg / dmg_by_elem / source_dmg 完全不变。
	var d8_base := _settle_ward([])
	var d8_ember := _settle_ward([[ember, "fire", "fire_sword"]])
	var a_base: Dictionary = d8_base["acc"]
	var a_ember: Dictionary = d8_ember["acc"]
	_check(is_equal_approx(float(d8_ember["shield"]), 1.0),
		"D8 ember_ward 单张只提供 1 点护盾（实测 %.2f）" % float(d8_ember["shield"]))
	_check(int(a_ember.get("dmg", 0)) == int(a_base.get("dmg", 0)),
		"D8 dmg 不变（%s → %s）" % [str(a_base.get("dmg", 0)), str(a_ember.get("dmg", 0))])
	_check((a_ember.get("dmg_by_elem", {}) as Dictionary).is_empty(),
		"D8 dmg_by_elem 不变（仍为空）")
	_check((a_ember.get("source_dmg", {}) as Dictionary).is_empty(),
		"D8 source_dmg 不变（仍为空）")

	# D9：W07 三例。
	var iron_sym = load(SYMBOL_DIR + "/iron_slash.tres")
	var fire_sym = load(SYMBOL_DIR + "/fire_slash.tres")
	var frost_sym = load(SYMBOL_DIR + "/frost_ward.tres")
	var radiant_sym = load(SYMBOL_DIR + "/radiant_ward.tres")
	var iron_card: Dictionary = MATCHER.card_meta(mock, iron_sym, "none", "inferno_axe")
	var fire_card: Dictionary = MATCHER.card_meta(mock, fire_sym, "fire", "inferno_axe")
	var frost_card: Dictionary = MATCHER.card_meta(mock, frost_sym, "ice", "inferno_axe")
	var radiant_card: Dictionary = MATCHER.card_meta(mock, radiant_sym, "light", "inferno_axe")
	var w07_rule: Dictionary = (load(W07_PATH) as PatternData).match_rule
	_check(MATCHER.solve_rule([iron_card, ember_card, ember_card], w07_rule),
		"D9 铁剑 + 两张 ember_ward 命中 W07")
	_check(MATCHER.solve_rule([iron_card, ember_card, fire_card], w07_rule),
		"D9 铁剑 + ember_ward + fire_slash 命中 W07")
	_check(not MATCHER.solve_rule([iron_card, frost_card, radiant_card], w07_rule),
		"D9 铁剑 + 两张非 ember ward（frost/radiant）不命中 W07")

	# C 组：W07 描述修订（只改描述字段，条件/参数/优先级/解锁路径不动）。
	var w07: PatternData = load(W07_PATH)
	_check(w07 != null, "C W07 资源存在")
	if w07 != null:
		_check(String(w07.desc) == W07_DESC, "C W07 desc 为完整描述（实测 %s）" % String(w07.desc))
		_check(String(w07.card_desc) == W07_CARD_DESC, "C W07 card_desc 为卡面短版（实测 %s）" % String(w07.card_desc))
		_check(w07.priority == 20, "C W07 priority 仍为 20（实测 %d）" % w07.priority)
		_check(w07.unlock_paths == ["res://resources/weapon_templates/iron_sword.tres"],
			"C W07 unlock_paths 未改（实测 %s）" % str(w07.unlock_paths))
		_check(String(w07.effect_id) == "flame_resonance", "C W07 effect_id 未改")
		_check(w07.effect_params == {"damage_mult": 1.0, "burn_extra": 1},
			"C W07 effect_params 未改（实测 %s）" % str(w07.effect_params))
		_check(w07.match_rule == {"all": [
			{"symbol_category": "blade"}, {"symbol_category": "flame"}, {"symbol_category": "flame"}]},
			"C W07 match_rule 未改（实测 %s）" % str(w07.match_rule))

	_duel.queue_free()
	await get_tree().process_frame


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
	# 2026-12-11 夹具迁移：节点模式下不再自动开首房，按资源路径直接进战斗房。
	TestRooms.start_battle(_duel)


func _boot_ok() -> bool:
	return _duel != null and is_instance_valid(_duel)


# 铺设 entries（[symbol, element, source]），跑符号→防御，返回 acc。
# frozen：显式声明的初始冻结列（默认空 = 不冻结）。不声明就依赖 _boot() 随机
# 房间的残留状态——冰锋群蝠「首回合冻结 1 列」会让某一格静默不结算（2026-12-01）。
func _settle_ward(entries: Array, frozen: Array = []) -> Dictionary:
	_duel.enemy_status.clear()
	_duel.enemy_status_pending.clear()
	_duel.enemy_element = "none"
	_duel.enemy_armor = 0
	_duel.enemy_hp = 500
	_duel.enemy_hp_max = 500
	_duel.player_hp = 500
	_duel.player_hp_max = 500
	_duel.player_shield = 0
	_duel._eval_adv = false
	_duel._eval_dis = false
	for r in 3:
		if r < entries.size():
			var e: Array = entries[r]
			_duel.grid[r][0] = load(String(e[0]))
			_duel.grid_elem[r][0] = String(e[1])
			_duel.reel_system._set_grid_src(r, 0, String(e[2]))
		else:
			_duel.grid[r][0] = DuelController.GOLD_SYMBOL
			_duel.grid_elem[r][0] = "none"
			_duel.reel_system._set_grid_src(r, 0, "")
	# 夹具确定性（2026-12-01）：本套件不开回合，直接摆三格再走结算阶段。但 _boot()
	# 会随机进一个房间，冰锋群蝠的「首回合冻结 1 列」会写 frozen_cols，而
	# _phase_symbols 对冻结列整列 continue（不计数、不结算、不成三连），于是 D1
	# 少算一格 → 实测 1.00 / 2.00 的假红（改前红已用 frozen_cols=[1] 复现）。
	# _reset_turn_state() 不清 frozen_cols，故由夹具显式声明初始态。
	_duel.frozen_cols.assign(frozen)
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_chaos = false
	# setup 自检（只打印、不计 checks，保持 110 基线）：声明的冻结列必须原样生效。
	if _duel.frozen_cols != frozen:
		print("PH3WARD|SETUP|frozen_cols 期望 %s 实际 %s"
			% [str(frozen), str(_duel.frozen_cols)])
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	_audit_payline(entries)
	acc["counts"] = _duel.combat._phase_symbols(acc)
	# 结算面自检：三格必须全部进入 counts，否则说明有列被跳过（冻结列/失效格）。
	var counted := 0
	for key in acc["counts"]:
		counted += int(acc["counts"][key][2])
	if counted != 3:
		print("PH3WARD|PRECOND|只结算了 %d/3 格|frozen_cols=%s"
			% [counted, str(_duel.frozen_cols)])
	_duel.combat._phase_defense(acc)
	_duel.combat._phase_attack(acc["counts"], acc)
	_duel.combat._phase_migrated_status(acc)
	_duel.combat._phase_skill_status(acc)
	return {"acc": acc, "shield": float(acc.get("shield", 0.0))}


func _shield_of(entries: Array) -> float:
	return float(_settle_ward(entries)["shield"])


# B 组（2026-12-01）：结算前自检三格赔付线是否真的落成了传入的符号。
# 只打印、不计入 checks（保持 110 基线），用于把「某一格没落地」这类假红
# 从「护盾少 1」直接变成可定位的格面差异——D1 路径全部同步（五个 _phase_*
# 无 await），不存在需要等待的异步管线，故不引入固定帧/轮询等待。
func _audit_payline(entries: Array) -> void:
	var want: Array[String] = []
	var got: Array[String] = []
	var ok := true
	for r in 3:
		var w := ""
		if r < entries.size():
			w = String(entries[r][0])
		want.append(w)
		var g := ""
		var cell = _duel.grid[r][0]
		if cell != null:
			g = String((cell as Resource).resource_path)
		got.append(g)
		if w != "" and g != w:
			ok = false
	if not ok:
		print("PH3WARD|PRECOND|赔付线未落地|期望 %s|实际 %s" % [str(want), str(got)])


func _ward_crit_keys() -> Array[String]:
	var out: Array[String] = []
	for id in WARDS:
		var p := String(WARDS[id]["path"])
		out.append(p)
		for wid in MIGRATED:
			out.append(p + "|" + wid)
	return out


# D5：扫描 symbols 目录，返回 symbol_category=="flame" 的符号 id（排序）。
func _flame_category_members() -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(SYMBOL_DIR)
	if dir == null:
		return out
	for f in dir.get_files():
		if not f.ends_with(".tres"):
			continue
		var sym = load(SYMBOL_DIR + "/" + f)
		if sym != null and String(sym.symbol_category) == "flame":
			out.append(f.get_basename())
	out.sort()
	return out


# D6：从 match_rule 中取出「要求 kind=damage/special」或「精确符号本身是 damage/special」的条件。
func _damage_conditions(rule: Dictionary) -> Array:
	var out: Array = []
	for c in (rule.get("all", []) as Array):
		if not (c is Dictionary):
			continue
		var d: Dictionary = c
		if d.has("kind") and String(d["kind"]) in ["damage", "special"]:
			out.append(d)
			continue
		if d.has("sym"):
			var s = load(String(d["sym"]))
			if s != null and String(s.kind) in ["damage", "special"]:
				out.append(d)
	return out

func _load_weapons() -> Array:
	var out: Array = []
	var dir := DirAccess.open(WEAPON_DIR)
	if dir == null:
		return out
	for f in dir.get_files():
		if f.ends_with(".tres"):
			var w = load(WEAPON_DIR + "/" + f)
			if w != null:
				out.append(w)
	return out


func _weapon_id(w) -> String:
	return String(w.resource_path).get_file().get_basename()


func _has_status_symbol(w) -> bool:
	for entry in w.symbols:
		if entry != null and entry.symbol != null and String(entry.symbol.kind) == "status":
			return true
	return false


# 扫描 resources/ 下所有 .tres，返回 ward id → 引用它的武器 id 列表。
func _ward_reference_files() -> Dictionary:
	var out := {}
	for id in WARDS:
		out[id] = []
	var files: Array[String] = []
	_scan_tres("res://resources", files)
	for path in files:
		if path == String(WARDS["ember_ward"]["path"]) or path == String(WARDS["frost_ward"]["path"]) \
				or path == String(WARDS["radiant_ward"]["path"]) or path == String(WARDS["umbral_ward"]["path"]):
			continue
		var text := FileAccess.get_file_as_string(path)
		for id in WARDS:
			if text.contains(String(WARDS[id]["path"])):
				var base := path.get_file().get_basename()
				(out[id] as Array).append(base)
	return out


func _scan_tres(dir_path: String, out: Array[String]) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for f in dir.get_files():
		if f.ends_with(".tres"):
			out.append(dir_path + "/" + f)
	for d in dir.get_directories():
		_scan_tres(dir_path + "/" + d, out)


# card_meta 只需要来源表；最小 mock 避免为本套件启动完整战斗。
class MockSourceCtrl:
	var _source_element_map := {"inferno_axe": "fire"}
	var _weapon_data_by_id := {}
