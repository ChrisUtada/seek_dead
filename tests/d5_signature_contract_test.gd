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
	_duel.charge_points = 0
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
	print("=== B 六条签名 ≥3 组真实可达手牌（基础 W 与签名同时满足）===")
	var bases := {"SIG_W01_INFERNO": "W01", "SIG_W02_ICESTAFF": "W02",
		"SIG_W03_VENOMQUEEN": "W03", "SIG_W04_SUNFORGED": "W04",
		"SIG_W01_CINDERCLEAVER": "W01", "SIG_W02_FROZENSPEAR": "W02"}
	for sid in REACH_CASES.keys():
		var cases: Array = REACH_CASES[sid]
		var ok_count := 0
		for i in range(cases.size()):
			var c: Dictionary = cases[i]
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
			var got_base := String(acc.get("pattern_weapon", ""))
			var got_sig := String(acc.get("pattern_signature", ""))
			var ok := got_base == String(bases[sid]) and got_sig == String(sid)
			if ok:
				ok_count += 1
			_check(ok, "B1 %s 组合%d：基础=%s 签名=%s（%s）" % [
				sid, i + 1, got_base, got_sig, " / ".join(c["srcs"])])
		_check(ok_count >= 3, "B2 %s 真实可达组合 ≥3（%d）" % [sid, ok_count])


# ---------------------------------------------------------------------------
# C：效果对账
# ---------------------------------------------------------------------------
func _test_effects() -> void:
	print("=== C 六条签名效果对账（固定手牌、真实结算）===")

	# —— INFERNO：火伤 ×1.30、燃烧 +1、25% 转穿透、总量只增 30% ——
	var a: Dictionary = _play(
		[W + "inferno_axe.tres", W + "cinder_saber.tres"],
		[SYM + "fire_slash.tres", SYM + "fire_slash.tres", SYM + "ember_ward.tres"],
		["fire", "fire", "fire"],
		["inferno_axe", "cinder_saber", "inferno_axe"])
	_check(String(a.get("pattern_signature", "")) == "SIG_W01_INFERNO", "C1 INFERNO 生效")
	var fire_a := float(a["_before_fire"])
	var bucket_a := float(a["_before_bucket_fire"])
	var bonus_a := fire_a * 0.30
	var take_a := minf((bucket_a + bonus_a) * 0.25, bucket_a)
	_check(absf(_dmg_delta(a) - (bonus_a - take_a)) < 1.0,
		"C1 INFERNO 火伤 +30%% 后转出 25%% 普通伤害（dmg Δ%.1f，期望 %.1f）" % [
			_dmg_delta(a), bonus_a - take_a])
	_check(absf(_pierce_delta(a) - take_a) < 1.0,
		"C1 INFERNO 穿透 Δ%.1f = 25%%×（火伤普通 %.1f + 加成 %.1f）[上限桶 %.1f]" % [
			_pierce_delta(a), bucket_a, bonus_a, bucket_a])
	_check(absf((_dmg_delta(a) + _pierce_delta(a)) - bonus_a) < 1.0,
		"C1 INFERNO 转换不改变总量：总伤只增 %.1f（=火伤×30%%）" % bonus_a)
	_check(int((a.get("pattern_status", {}) as Dictionary).get("burn", 0)) == 1,
		"C1 INFERNO 燃烧 +1（%d）" % int((a.get("pattern_status", {}) as Dictionary).get("burn", 0)))

	# —— ICESTAFF：冰伤 ×1.30、不追加霜冻 ——
	var b: Dictionary = _play(
		[W + "ice_staff.tres", W + "ice_gun.tres"],
		[SYM + "ice_crystal.tres", SYM + "ice_crystal.tres", SYM + "ice_shot.tres"],
		["ice", "ice", "ice"],
		["ice_staff", "ice_staff", "ice_gun"])
	_check(String(b.get("pattern_signature", "")) == "SIG_W02_ICESTAFF", "C2 ICESTAFF 生效")
	var ice_b := float(b["_before_ice"])
	_check(absf(_dmg_delta(b) - ice_b * 0.30) < 1.0,
		"C2 ICESTAFF 冰伤 ×1.30（dmg Δ%.1f，期望 %.1f）" % [_dmg_delta(b), ice_b * 0.30])
	_check(absf(_pierce_delta(b)) < 0.5, "C2 ICESTAFF 不追加穿透（Δ%.1f）" % _pierce_delta(b))
	_check(not (b.get("pattern_status", {}) as Dictionary).has("frost"),
		"C2 ICESTAFF 不追加霜冻（pattern_status 无 frost）")
	_check(int(_duel.enemy_status.get("frost", 0)) == 0,
		"C2 ICESTAFF 敌人霜冻层数仍为 0（%d）" % int(_duel.enemy_status.get("frost", 0)))

	# —— VENOMQUEEN：毒层 -2、2 层 × 标准毒 × 2 跳 ——
	var c: Dictionary = _play(
		[W + "venom_queen.tres", W + "miasma_staff.tres"],
		[SYM + "corrosive_spray.tres", SYM + "corrosive_spray.tres", SYM + "venom_bolt.tres"],
		["poison", "poison", "poison"],
		["venom_queen", "miasma_staff", "venom_queen"],
		{"poison": 4})
	_check(String(c.get("pattern_signature", "")) == "SIG_W03_VENOMQUEEN", "C3 VENOMQUEEN 生效")
	var base_c := float(_duel.status_system.status_base("poison"))
	var mult_c: float = ElementCounter.multiplier("poison", String(_duel.enemy_element))
	var boost_c := float(_duel.charm_status_boost)
	if int(_duel.deprived_level) >= 1:
		boost_c = 1.0
	var expect_c := 2.0 * base_c * mult_c * boost_c * 2.0
	_check(absf(_pierce_delta(c) - expect_c) < 1.0,
		"C3 VENOMQUEEN 伤害 = 2 层×标准毒×2 跳（Δ%.1f，期望 %.1f）" % [_pierce_delta(c), expect_c])
	_check(int(_duel.enemy_status.get("poison", 0)) == 2,
		"C3 VENOMQUEEN 回合开始毒 4 → 消耗 2 层后剩 %d（期望 2）" % int(_duel.enemy_status.get("poison", 0)))
	_check(int((c.get("pattern_status_consume", {}) as Dictionary).get("poison", 0)) == 2,
		"C3 VENOMQUEEN 状态变更账消耗 2 层")
	_check(int((c.get("pattern_status", {}) as Dictionary).get("poison", 0)) == 0,
		"C3 VENOMQUEEN 替换基础毒爆（未再追加基础 +2 层）")

	# —— SUNFORGED：光伤 ×1.25、圣灼 +2 ——
	var d: Dictionary = _play(
		[W + "sunforged_blade.tres", W + "dawn_bow.tres"],
		[SYM + "holy_slash.tres", SYM + "dawn_bolt.tres", SYM + "dawn_light.tres"],
		["light", "light", "light"],
		["sunforged_blade", "dawn_bow", "sunforged_blade"])
	_check(String(d.get("pattern_signature", "")) == "SIG_W04_SUNFORGED", "C4 SUNFORGED 生效")
	var light_d := float(d["_before_light"])
	var bonus_d := light_d * 0.25
	_check(absf(_dmg_delta(d) - bonus_d) < 1.0,
		"C4 SUNFORGED 光伤 ×1.25（dmg Δ%.1f，期望 %.1f）" % [_dmg_delta(d), bonus_d])
	_check(absf(float((d["dmg_bucket_by_elem"] as Dictionary).get("light", 0.0))
		- (float(d["_before_bucket_light"]) + bonus_d)) < 1.0,
		"C4 SUNFORGED 同步补光桶")
	_check(int((d.get("pattern_status", {}) as Dictionary).get("holy_burn", 0)) == 2,
		"C4 SUNFORGED 圣灼 +2（%d）" % int((d.get("pattern_status", {}) as Dictionary).get("holy_burn", 0)))

	# —— CINDERCLEAVER：火伤 ×1.20、燃烧 +1（flame_resonance） ——
	var e: Dictionary = _play(
		[W + "cinder_cleaver.tres", W + "cinder_saber.tres"],
		[SYM + "fire_slash.tres", SYM + "flame_mark.tres", SYM + "fire_slash.tres"],
		["fire", "fire", "fire"],
		["cinder_cleaver", "cinder_cleaver", "cinder_saber"])
	_check(String(e.get("pattern_signature", "")) == "SIG_W01_CINDERCLEAVER", "C5 CINDERCLEAVER 生效")
	var fire_e := float(e["_before_fire"])
	_check(absf(_dmg_delta(e) - fire_e * 0.20) < 1.0,
		"C5 CINDERCLEAVER 火伤 ×1.20（dmg Δ%.1f，期望 %.1f）" % [_dmg_delta(e), fire_e * 0.20])
	_check(int((e.get("pattern_status", {}) as Dictionary).get("burn", 0)) == 1,
		"C5 CINDERCLEAVER 燃烧 +1（%d）" % int((e.get("pattern_status", {}) as Dictionary).get("burn", 0)))

	# —— FROZENSPEAR：冰伤 ×1.20、霜冻 +1（elem_strike 可选状态参数） ——
	var f: Dictionary = _play(
		[W + "frozen_spear.tres", W + "absolute_zero.tres"],
		[SYM + "frost_shard.tres", SYM + "frost_shard.tres", SYM + "ice_crystal.tres"],
		["ice", "ice", "ice"],
		["frozen_spear", "frozen_spear", "absolute_zero"])
	_check(String(f.get("pattern_signature", "")) == "SIG_W02_FROZENSPEAR", "C6 FROZENSPEAR 生效")
	var ice_f := float(f["_before_ice"])
	_check(absf(_dmg_delta(f) - ice_f * 0.20) < 1.0,
		"C6 FROZENSPEAR 冰伤 ×1.20（dmg Δ%.1f，期望 %.1f）" % [_dmg_delta(f), ice_f * 0.20])
	_check(int((f.get("pattern_status", {}) as Dictionary).get("frost", 0)) == 1,
		"C6 FROZENSPEAR 霜冻 +1（%d）" % int((f.get("pattern_status", {}) as Dictionary).get("frost", 0)))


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
	_check(String(f.get("pattern_signature", "")) == "SIG_W04_HOLYSWORD",
		"D6 未携带日铸圣剑 → 圣辉长剑签名接管（实际 %s）" % String(f.get("pattern_signature", "")))


# ---------------------------------------------------------------------------
# E：不叠加——基础 W 与签名同时满足时只应用签名一份
# ---------------------------------------------------------------------------
func _test_no_stacking() -> void:
	print("=== E 不叠加（基础 W01 与签名同场）===")
	# flame_staff + inferno_axe 同时携带；基础 W01 与 FLAMESTAFF 签名同时满足。
	# 期望：只应用签名（+40%、燃烧 +2）一份；基础 W01（+25%、燃烧 +1）不叠加。
	# 与 C1 的 INFERNO 对照：两条签名各自替换基础效果，既有 FLAMESTAFF 语义未变。
	var acc: Dictionary = _play(
		[W + "flame_staff.tres", W + "inferno_axe.tres"],
		[SYM + "ember_spark.tres", SYM + "ember_spark.tres", SYM + "fire_slash.tres"],
		["fire", "fire", "fire"],
		["flame_staff", "flame_staff", "inferno_axe"])
	_check(String(acc.get("pattern_weapon", "")) == "W01", "E1 基础 W01 命中")
	_check(String(acc.get("pattern_signature", "")) == "SIG_W01_FLAMESTAFF",
		"E1 基础与签名同时满足时只保留签名（实际 %s）"
			% String(acc.get("pattern_signature", "")))
	var fire := float(acc["_before_fire"])
	_check(absf(_dmg_delta(acc) - fire * 0.40) < 1.0,
		"E2 只应用签名 +40%% 火伤（Δ%.1f，期望 %.1f；基础 +25%% 未叠加）" % [
			_dmg_delta(acc), fire * 0.40])
	_check(int((acc.get("pattern_status", {}) as Dictionary).get("burn", 0)) == 2,
		"E3 只应用签名燃烧 +2（%d；基础 +1 未叠加）"
			% int((acc.get("pattern_status", {}) as Dictionary).get("burn", 0)))
	_check(absf(_pierce_delta(acc)) < 0.5,
		"E4 基础 W01 没有额外伤害/穿透叠加（穿透 Δ%.1f）" % _pierce_delta(acc))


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
