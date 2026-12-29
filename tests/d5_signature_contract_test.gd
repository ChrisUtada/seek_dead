extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# D5 专属签名 · 契约（2026-12-01，2026-12-03 扩到 16 条）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/d5_signature_contract_test.tscn
#
# 覆盖：
#   A 资源与 16/16：D5 表中 16 把的专属签名资源全部存在，新签名
#     base_pattern_id / key_paths / unlock_paths / 3 条件 / 规则键齐全。
#   B 可达性：每条新签名 ≥3 组真实 30 把正式池武器手牌，且**基础 W 与签名同时满足**；
#     用真实 DuelController 结算（cards_from_grid + find_signature）。
#   C 效果对账（固定手牌、真实结算）：
#     INFERNO  火伤 ×1.30、燃烧 +1、火伤普通伤害 25% 转穿透，转换不改变总量；
#     ICESTAFF 冰伤 ×1.30、霜冻层数不变；
#     VENOMQUEEN 毒层 -2、伤害 = 2 层 × 标准毒 × 2 跳；
#     SUNFORGED 光伤 ×1.25、圣灼 +2；
#     CINDERCLEAVER 火伤 ×1.20、燃烧 +1；
#     FROZENSPEAR 冰伤 ×1.20、霜冻 +1（_elem_strike 可选状态参数）。
#   D 反例：未携带 / 携带但牌型不满足 / VENOMQUEEN 毒 3 vs 4 / SUNFORGED 无光伤。
#   E 不叠加：基础 W 与签名同时满足时只应用签名一份（FLAMESTAFF vs INFERNO）。
# ============================================================================

const W := "res://resources/weapon_templates/"
const SYM := "res://resources/symbols/"

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")
const PEFFECTS := preload("res://scripts/battle/pattern_effects.gd")

# D5 保证表（design baseline §D5）
const D5 := [
	{"id": "fire_sword", "rarity": "rare", "sig": "SIG_W01_FIRESWORD"},
	{"id": "flame_staff", "rarity": "epic", "sig": "SIG_W01_FLAMESTAFF"},
	{"id": "inferno_axe", "rarity": "rare", "sig": "SIG_W01_INFERNO"},
	{"id": "ice_staff", "rarity": "rare", "sig": "SIG_W02_ICESTAFF"},
	{"id": "ice_gun", "rarity": "rare", "sig": "SIG_W02_ICEGUN"},
	{"id": "absolute_zero", "rarity": "epic", "sig": "SIG_W02_ZERO"},
	{"id": "glacier_greatsword", "rarity": "common", "sig": "SIG_W02_GLACIER"},
	{"id": "venom_queen", "rarity": "epic", "sig": "SIG_W03_VENOMQUEEN"},
	{"id": "plague_reaper", "rarity": "rare", "sig": "SIG_W03_REAPER"},
	{"id": "holy_sword", "rarity": "rare", "sig": "SIG_W04_HOLYSWORD"},
	{"id": "sunforged_blade", "rarity": "epic", "sig": "SIG_W04_SUNFORGED"},
	{"id": "night_scythe", "rarity": "rare", "sig": "SIG_W05_NIGHT"},
	{"id": "eclipse_blade", "rarity": "epic", "sig": "SIG_W05_ECLIPSE"},
	{"id": "executioner_axe", "rarity": "common", "sig": "SIG_W06_EXECAXE"},
	{"id": "cinder_cleaver", "rarity": "uncommon", "sig": "SIG_W01_CINDERCLEAVER"},
	{"id": "frozen_spear", "rarity": "uncommon", "sig": "SIG_W02_FROZENSPEAR"},
]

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
	_audit_d5()
	_test_reachability()
	_test_effects()
	_test_negatives()
	_test_no_stacking()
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


func _equip(paths: Array) -> void:
	_duel.selected_skills.clear()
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


# 固定手牌 → 真实结算（符号贡献 + 牌谱）。pre_status 模拟「回合开始前」的敌人状态。
func _play(weapons: Array, syms: Array, elems: Array, sources: Array,
		pre_status: Dictionary = {}) -> Dictionary:
	_equip(weapons)
	_duel.enemy_status.clear()
	_duel.enemy_status_pending.clear()
	for st in pre_status.keys():
		_duel.enemy_status[String(st)] = int(pre_status[st])
	_duel.enemy_element = "none"
	_duel.enemy_armor = 0
	_duel._pattern_enemy_atk_mult = 1.0
	_duel.enemy_intent = {"data": null, "type": "attack", "value": 0}
	for r in 3:
		_duel.grid[r][0] = load(String(syms[r]))
		_duel.grid_elem[r][0] = String(elems[r])
		_duel.reel_system._set_grid_src(r, 0, String(sources[r]))
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	acc["counts"] = _duel.combat._phase_symbols(acc)
	acc["_before_dmg"] = float(acc["dmg"])
	acc["_before_pierce"] = float(acc["pierce"])
	acc["_before_fire"] = float((acc["dmg_by_elem"] as Dictionary).get("fire", 0.0))
	acc["_before_ice"] = float((acc["dmg_by_elem"] as Dictionary).get("ice", 0.0))
	acc["_before_light"] = float((acc["dmg_by_elem"] as Dictionary).get("light", 0.0))
	acc["_before_bucket_fire"] = float((acc["dmg_bucket_by_elem"] as Dictionary).get("fire", 0.0))
	acc["_before_bucket_light"] = float((acc["dmg_bucket_by_elem"] as Dictionary).get("light", 0.0))
	_duel.combat._apply_patterns(acc)
	return acc


func _dmg_delta(acc: Dictionary) -> float:
	return float(acc["dmg"]) - float(acc["_before_dmg"])


func _pierce_delta(acc: Dictionary) -> float:
	return float(acc["pierce"]) - float(acc["_before_pierce"])


# ---------------------------------------------------------------------------
# A：D5 16/16 资源审计
# ---------------------------------------------------------------------------
func _audit_d5() -> void:
	print("=== A D5 16/16 审计 ===")
	var reachable := 0
	for row in D5:
		var wid := String(row["id"])
		var sig_id := String(row["sig"])
		var pat = _duel._pattern_system.get_pattern(sig_id)
		var ok := pat != null
		if ok:
			ok = String(pat.get("base_pattern_id")) != "" \
				and (pat.key_paths as Array).has(W + wid + ".tres") \
				and (pat.unlock_paths as Array).has(W + wid + ".tres") \
				and (pat.match_rule as Dictionary).get("all", []).size() == 3
		if ok:
			reachable += 1
		print("D5AUDIT|%s|%s|%s|%s" % [
			wid, sig_id, "可达资源" if ok else "缺失",
			"" if pat == null else String(pat.resource_path)])
	_check(reachable == 16, "A1 D5 16 把专属签名资源齐备（%d/16）" % reachable)
	# 四条新签名各自的资源细节
	var expect := {
		"SIG_W01_INFERNO": {"base": "W01", "tier": "epic_signature", "prio": 20,
			"effect": "flame_resonance", "weapon": "inferno_axe"},
		"SIG_W02_ICESTAFF": {"base": "W02", "tier": "rare_signature", "prio": 20,
			"effect": "elem_strike", "weapon": "ice_staff"},
		"SIG_W03_VENOMQUEEN": {"base": "W03", "tier": "epic_signature", "prio": 20,
			"effect": "venom_queen", "weapon": "venom_queen"},
		"SIG_W04_SUNFORGED": {"base": "W04", "tier": "epic_signature", "prio": 20,
			"effect": "sunforged", "weapon": "sunforged_blade"},
		"SIG_W01_CINDERCLEAVER": {"base": "W01", "tier": "uncommon_signature", "prio": 20,
			"effect": "flame_resonance", "weapon": "cinder_cleaver"},
		"SIG_W02_FROZENSPEAR": {"base": "W02", "tier": "uncommon_signature", "prio": 21,
			"effect": "elem_strike", "weapon": "frozen_spear"},
	}
	for sid in expect.keys():
		var pat = _duel._pattern_system.get_pattern(String(sid))
		var e: Dictionary = expect[sid]
		_check(pat != null, "A2 %s 已注册" % sid)
		if pat == null:
			continue
		_check(String(pat.base_pattern_id) == String(e["base"]),
			"A2 %s base_pattern_id=%s" % [sid, String(e["base"])])
		_check(String(pat.pattern_tier) == String(e["tier"]),
			"A2 %s tier=%s" % [sid, String(e["tier"])])
		_check(int(pat.priority) == int(e["prio"]), "A2 %s priority=%d" % [sid, int(e["prio"])])
		_check(String(pat.effect_id) == String(e["effect"]),
			"A2 %s effect_id=%s" % [sid, String(e["effect"])])
		_check((pat.key_paths as Array) == [W + String(e["weapon"]) + ".tres"],
			"A2 %s key_paths 指向 %s" % [sid, String(e["weapon"])])
		_check((pat.match_rule as Dictionary).get("all", []).size() == 3,
			"A2 %s 条件数=3（三格上限）" % sid)
	# 本回合新状态不得反向满足签名：规则键只吃快照（matcher 契约在 3slot 套件）。
	var vq = _duel._pattern_system.get_pattern("SIG_W03_VENOMQUEEN")
	_check(vq != null and int((vq.match_rule as Dictionary).get("enemy_status_min", {}).get("poison", 0)) == 4,
		"A2 SIG_W03_VENOMQUEEN enemy_status_min.poison=4")


# ---------------------------------------------------------------------------
# B：每条 ≥3 组真实手牌（基础 W 与签名同时满足）
# ---------------------------------------------------------------------------
const REACH_CASES := {
	"SIG_W01_INFERNO": [
		{"weapons": ["inferno_axe", "cinder_saber"],
			"syms": ["fire_slash", "fire_slash", "ember_ward"],
			"elems": ["fire", "fire", "fire"],
			"srcs": ["inferno_axe", "cinder_saber", "inferno_axe"]},
		{"weapons": ["inferno_axe", "fire_sword"],
			"syms": ["fire_slash", "fire_slash", "ember_ward"],
			"elems": ["fire", "fire", "fire"],
			"srcs": ["inferno_axe", "fire_sword", "inferno_axe"]},
		{"weapons": ["inferno_axe", "flame_staff"],
			"syms": ["fire_slash", "ember_spark", "ember_ward"],
			"elems": ["fire", "fire", "fire"],
			"srcs": ["inferno_axe", "flame_staff", "inferno_axe"]},
	],
	"SIG_W02_ICESTAFF": [
		{"weapons": ["ice_staff", "ice_gun"],
			"syms": ["ice_crystal", "ice_crystal", "ice_shot"],
			"elems": ["ice", "ice", "ice"],
			"srcs": ["ice_staff", "ice_staff", "ice_gun"]},
		{"weapons": ["ice_staff", "absolute_zero"],
			"syms": ["ice_crystal", "ice_crystal", "essence_ice"],
			"elems": ["ice", "ice", "ice"],
			"srcs": ["ice_staff", "ice_staff", "absolute_zero"]},
		{"weapons": ["ice_staff", "frost_dagger"],
			"syms": ["ice_crystal", "ice_crystal", "frost_slash"],
			"elems": ["ice", "ice", "ice"],
			"srcs": ["ice_staff", "ice_staff", "frost_dagger"]},
	],
	"SIG_W03_VENOMQUEEN": [
		{"weapons": ["venom_queen", "miasma_staff"],
			"syms": ["corrosive_spray", "corrosive_spray", "venom_bolt"],
			"elems": ["poison", "poison", "poison"],
			"srcs": ["venom_queen", "miasma_staff", "venom_queen"]},
		{"weapons": ["venom_queen", "miasma_staff"],
			"syms": ["corrosive_spray", "corrosive_spray", "corrosive_spray"],
			"elems": ["poison", "poison", "poison"],
			"srcs": ["venom_queen", "miasma_staff", "venom_queen"]},
		{"weapons": ["venom_queen", "miasma_staff"],
			"syms": ["corrosive_spray", "corrosive_spray", "plague_orb"],
			"elems": ["poison", "poison", "poison"],
			"srcs": ["venom_queen", "miasma_staff", "miasma_staff"]},
	],
	"SIG_W04_SUNFORGED": [
		{"weapons": ["sunforged_blade", "dawn_bow"],
			"syms": ["holy_slash", "dawn_bolt", "dawn_light"],
			"elems": ["light", "light", "light"],
			"srcs": ["sunforged_blade", "dawn_bow", "sunforged_blade"]},
		{"weapons": ["sunforged_blade", "dawn_bow"],
			"syms": ["holy_slash", "dawn_bolt", "holy_verdict"],
			"elems": ["light", "light", "light"],
			"srcs": ["sunforged_blade", "dawn_bow", "sunforged_blade"]},
		{"weapons": ["sunforged_blade", "dawn_bow"],
			"syms": ["holy_slash", "dawn_bolt", "holy_slash"],
			"elems": ["light", "light", "light"],
			"srcs": ["sunforged_blade", "dawn_bow", "sunforged_blade"]},
	],
	"SIG_W01_CINDERCLEAVER": [
		{"weapons": ["cinder_cleaver", "cinder_saber"],
			"syms": ["fire_slash", "flame_mark", "fire_slash"],
			"elems": ["fire", "fire", "fire"],
			"srcs": ["cinder_cleaver", "cinder_cleaver", "cinder_saber"]},
		{"weapons": ["cinder_cleaver", "cinder_cleaver"],
			"syms": ["fire_slash", "flame_mark", "fire_slash"],
			"elems": ["fire", "fire", "fire"],
			"srcs": ["cinder_cleaver", "cinder_cleaver", "cinder_cleaver"]},
		{"weapons": ["cinder_cleaver", "cinder_cleaver"],
			"syms": ["flame_mark", "flame_mark", "fire_slash"],
			"elems": ["fire", "fire", "fire"],
			"srcs": ["cinder_cleaver", "cinder_cleaver", "cinder_cleaver"]},
	],
	"SIG_W02_FROZENSPEAR": [
		# W02 基础要求恰一张 ice_crystal 牌：frozen_spear 自身不产，必须由搭档补。
		# 2026-12-03：rationale 改为相对判据后 FROZENSPEAR 采用 priority=21，
		# 冻原枪在场时优先于同基础的 ICESTAFF(rare/20) 与 ZERO(epic/20)——
		# 「专属武器更具体者先说话」；不在场时不受影响。
		{"weapons": ["frozen_spear", "absolute_zero"],
			"syms": ["frost_shard", "frost_shard", "ice_crystal"],
			"elems": ["ice", "ice", "ice"],
			"srcs": ["frozen_spear", "frozen_spear", "absolute_zero"]},
		{"weapons": ["frozen_spear", "absolute_zero"],
			"syms": ["frost_shard", "ice_crystal", "essence_ice"],
			"elems": ["ice", "ice", "ice"],
			"srcs": ["frozen_spear", "absolute_zero", "absolute_zero"]},
		{"weapons": ["frozen_spear", "absolute_zero"],
			"syms": ["frost_shard", "ice_crystal", "ice_crystal"],
			"elems": ["ice", "ice", "ice"],
			"srcs": ["frozen_spear", "absolute_zero", "absolute_zero"]},
	],
}


func _test_reachability() -> void:
	print("=== B Sprint 2A：16 条签名全部退役，不进解锁池且实机签名恒空 ===")
	var all_w: Array = []
	for row in D5:
		all_w.append(W + String(row["id"]) + ".tres")
		var pat = _duel._pattern_system.get_pattern(String(row["sig"]))
		_check(pat != null and String(pat.track) == "retired" and bool(pat.archived),
			"B0 %s track=retired 且 archived=true（.tres 保留）" % String(row["sig"]))
	_equip(all_w)
	var un: Array = _duel._pattern_system.unlocked_patterns(all_w, _duel._pattern_tag_of)
	var sig_in_un := false
	for u in un:
		if String(u.track) == "signature" or String(u.id).begins_with("SIG"):
			sig_in_un = true
	_check(not sig_in_un, "B1 全 D5 武器构筑下 unlocked_patterns 0 条签名泄漏")

	var total_hands := 0
	for sid in REACH_CASES.keys():
		for c in (REACH_CASES[sid] as Array):
			var weapons: Array = []
			for wid in c["weapons"]:
				weapons.append(W + String(wid) + ".tres")
			var syms: Array = []
			for s in c["syms"]:
				syms.append(SYM + String(s) + ".tres")
			var pre := {}
			if sid == "SIG_W03_VENOMQUEEN":
				pre["poison"] = 4
			var acc: Dictionary = _play(weapons, syms, c["elems"], c["srcs"], pre)
			total_hands += 1
			_check(String(acc.get("pattern_signature", "")) == "" \
				and not String(acc.get("pattern_equipment", "")).begins_with("SIG"),
				"B1 %s 退役手牌实机 pattern_signature 恒空（牌谱 %s）" % [
					String(sid), String(acc.get("pattern_equipment", ""))])
	_check(total_hands >= 16, "B2 退役抽样覆盖手牌组数 ≥16（实测 %d）" % total_hands)


# ---------------------------------------------------------------------------
# C：效果对账
# ---------------------------------------------------------------------------
func _test_effects() -> void:
	print("=== C Sprint 2A：签名效果函数保留可直调（供 2B 觉醒参考），引擎不再挂签名 ===")
	var sig_ids := ["SIG_W01_INFERNO", "SIG_W02_ICESTAFF", "SIG_W03_VENOMQUEEN",
		"SIG_W04_SUNFORGED", "SIG_W01_CINDERCLEAVER", "SIG_W02_FROZENSPEAR"]
	for sid in sig_ids:
		var pat = _duel._pattern_system.get_pattern(sid)
		var acc: Dictionary = _duel.combat._new_acc()
		acc["dmg"] = 60.0
		acc["pierce"] = 0.0
		acc["dmg_by_elem"] = {"fire": 40.0, "ice": 40.0, "light": 40.0, "poison": 20.0}
		acc["dmg_bucket_by_elem"] = {"fire": 40.0, "ice": 40.0, "light": 40.0, "poison": 20.0}
		_duel.enemy_status = {"poison": 6}
		_duel.enemy_status_pending.clear()
		_duel.enemy_hp_max = 1000
		_duel.enemy_hp = 1000
		_duel.enemy_armor = 0
		PEFFECTS.apply(acc, pat, {"ctrl": _duel, "enemy_status_at_turn_start": {"poison": 6}})
		_check(acc.has("lines") and (acc["lines"] as Array).size() > 0 and String(acc["lines"][-1]).contains("已触发"),
			"C 保留效果器 %s（effect_id=%s）仍可独立执行并写说明账" % [String(sid), String(pat.effect_id)])
	# 实机入口：携带专属武器与签名手牌也绝不挂签名。
	var live: Dictionary = _play(
		[W + "inferno_axe.tres", W + "cinder_saber.tres"],
		[SYM + "fire_slash.tres", SYM + "fire_slash.tres", SYM + "ember_ward.tres"],
		["fire", "fire", "fire"],
		["inferno_axe", "cinder_saber", "inferno_axe"])
	_check(String(live.get("pattern_signature", "")) == "" and String(live.get("pattern_weapon", "")) == "W01",
		"C-live 炼狱巨斧手牌引擎只结算基础 W01、不挂签名（W=%s sig=%s）" % [
			String(live.get("pattern_weapon", "")), String(live.get("pattern_signature", ""))])


# ---------------------------------------------------------------------------
# D：反例
# ---------------------------------------------------------------------------
func _test_negatives() -> void:
	print("=== D 反例 ===")
	# D1 未携带专属武器：INFERNO 不生效（基础 W01 由火焰剑签名接管）
	var a: Dictionary = _play(
		[W + "cinder_saber.tres", W + "fire_sword.tres"],
		[SYM + "fire_slash.tres", SYM + "fire_slash.tres", SYM + "ember_ward.tres"],
		["fire", "fire", "fire"],
		["cinder_saber", "fire_sword", "fire_sword"])
	_check(String(a.get("pattern_signature", "")) != "SIG_W01_INFERNO",
		"D1 未携带炼狱巨斧 → INFERNO 不生效（实际 %s）" % String(a.get("pattern_signature", "")))
	# D2 携带但牌型不满足：三张火牌全部来自 cinder_saber，没有 inferno_axe 来源
	var b: Dictionary = _play(
		[W + "inferno_axe.tres", W + "cinder_saber.tres"],
		[SYM + "fire_slash.tres", SYM + "fire_slash.tres", SYM + "fire_slash.tres"],
		["fire", "fire", "fire"],
		["cinder_saber", "cinder_saber", "cinder_saber"])
	_check(String(b.get("pattern_weapon", "")) == "W01",
		"D2 基础 W01 命中（%s）" % String(b.get("pattern_weapon", "")))
	_check(String(b.get("pattern_signature", "")) == "",
		"D2 携带炼狱巨斧但无其来源牌 → INFERNO 不生效（实际 %s）" % String(b.get("pattern_signature", "")))
	# D3 ICESTAFF：携带但牌型不满足（无 ice_staff 来源牌 / 基础 W02 不成立）
	var c: Dictionary = _play(
		[W + "ice_staff.tres", W + "ice_gun.tres"],
		[SYM + "glacier_spear.tres", SYM + "ice_shot.tres", SYM + "frost_ward.tres"],
		["ice", "ice", "ice"],
		["ice_gun", "ice_gun", "ice_gun"])
	_check(String(c.get("pattern_signature", "")) == "",
		"D3 携带霜晶法杖但牌型无其来源 → ICESTAFF 不生效（实际 %s）" % String(c.get("pattern_signature", "")))
	# D4 VENOMQUEEN：回合开始毒 3 层 → 不生效；基础 W03 照常 +2
	var d3: Dictionary = _play(
		[W + "venom_queen.tres", W + "miasma_staff.tres"],
		[SYM + "corrosive_spray.tres", SYM + "corrosive_spray.tres", SYM + "venom_bolt.tres"],
		["poison", "poison", "poison"],
		["venom_queen", "miasma_staff", "venom_queen"],
		{"poison": 3})
	_check(String(d3.get("pattern_signature", "")) == "",
		"D4 毒 3 层 → VENOMQUEEN 不生效（实际 %s）" % String(d3.get("pattern_signature", "")))
	_check(String(d3.get("pattern_weapon", "")) == "W03"
		and int(_duel.enemy_status.get("poison", 0)) == 5,
		"D4 毒 3 层时基础 W03 仍 +2 → 5 层（实际 %d）" % int(_duel.enemy_status.get("poison", 0)))
	# D5 SIG_W04_SUNFORGED：无光系伤害牌 → 不生效（基础 W04 仍成立）
	var e: Dictionary = _play(
		[W + "sunforged_blade.tres", W + "dawn_bow.tres"],
		[SYM + "holy_slash.tres", SYM + "dawn_bolt.tres", SYM + "radiant_ward.tres"],
		["light", "light", "light"],
		["sunforged_blade", "dawn_bow", "dawn_bow"])
	_check(String(e.get("pattern_weapon", "")) == "W04",
		"D5 基础 W04 命中（%s）" % String(e.get("pattern_weapon", "")))
	_check(String(e.get("pattern_signature", "")) == "",
		"D5 无光系伤害牌（第三张为辉光壁垒）→ SUNFORGED 不生效（实际 %s）"
			% String(e.get("pattern_signature", "")))
	# D6 未携带 SUNFORGED：圣辉长剑签名接管，不出现 SUNFORGED
	var f: Dictionary = _play(
		[W + "holy_sword.tres", W + "dawn_bow.tres"],
		[SYM + "holy_slash.tres", SYM + "dawn_bolt.tres", SYM + "holy_verdict.tres"],
		["light", "light", "light"],
		["holy_sword", "dawn_bow", "holy_sword"])
	_check(String(f.get("pattern_signature", "")) == "",
		"Sprint 2A D6 圣辉长剑签名亦已退役，不再接管（实际 %s）" % String(f.get("pattern_signature", "")))


# ---------------------------------------------------------------------------
# E：不叠加——基础 W 与签名同时满足时只应用签名一份
# ---------------------------------------------------------------------------
func _test_no_stacking() -> void:
	print("=== E Sprint 2A：无签名叠加，基础 W01 恰好结算一份 ===")
	var acc: Dictionary = _play(
		[W + "flame_staff.tres", W + "inferno_axe.tres"],
		[SYM + "ember_spark.tres", SYM + "ember_spark.tres", SYM + "fire_slash.tres"],
		["fire", "fire", "fire"],
		["flame_staff", "flame_staff", "inferno_axe"])
	_check(String(acc.get("pattern_weapon", "")) == "W01" and String(acc.get("pattern_signature", "")) == "",
		"E1 基础 W01 命中且无签名叠加（W=%s sig=%s）" % [
			String(acc.get("pattern_weapon", "")), String(acc.get("pattern_signature", ""))])
	var fire := float(acc["_before_fire"])
	_check(absf(_dmg_delta(acc) - fire * 0.25) < 1.0,
		"E2 只应用基础 W01 +25%% 火伤一份（Δ%.1f，期望 %.1f）" % [_dmg_delta(acc), fire * 0.25])
	_check(int((acc.get("pattern_status", {}) as Dictionary).get("burn", 0)) == 1,
		"E3 只应用基础燃烧 +1（实测 %d，未叠加成 +2）" % int((acc.get("pattern_status", {}) as Dictionary).get("burn", 0)))
	_check(absf(_pierce_delta(acc)) < 0.5, "E4 基础 W01 无额外穿透叠加（穿透 Δ%.1f）" % _pierce_delta(acc))


# ---------------------------------------------------------------------------
func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _finish() -> void:
	print("D5SIG|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)
