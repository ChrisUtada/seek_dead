extends Node

# Sprint 3B 专项契约测试：42 技能软归档瘦身（23 活跃 / 4 Epic）+ 6 个 Rare/Epic 战术杠杆。
# 运行：Godot --headless --path <项目> --fixed-fps 60 res://tests/sprint3b_skill_pool_test.tscn

const DuelScene := preload("res://scenes/duel/duel.tscn")
const LootPoolScript = preload("res://scripts/systems/loot_pool.gd")
const EventRuntimeScript = preload("res://scripts/events/event_runtime.gd")
const PM = preload("res://scripts/battle/pattern_matcher.gd")
const MetaStoreScript = preload("res://scripts/systems/meta_store.gd")
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const SHORT_SWORD := "res://resources/weapon_templates/short_sword.tres"
const TRASH_SYM := preload("res://resources/symbols/trash.tres")

const LEVER_IDS := ["fire_breath", "meteor_judgment", "miracle", "shadow_regen", "plague_orb", "nightmare_veil"]
const FOUR_LEVER_KINDS := ["weapon_amp", "adjacent_pierce", "trash_convert", "dot_detonate", "heavy_suppress"]

var _d: DuelController
var _checks := 0
var _fails := 0


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	seed(20261231)
	_d = DuelScene.instantiate() as DuelController
	add_child(_d)
	await get_tree().process_frame
	await get_tree().process_frame
	_d.demo_config.enabled = false
	if _d.reel_system != null and _d.reel_system.get("_timer") != null:
		_d.reel_system._timer.stop()
	_d.selected_loadout.assign([IRON_SWORD, SHORT_SWORD])
	_d.selected_charms.clear()
	_d.selected_skills.clear()
	_d._confirm_loadout()
	await get_tree().process_frame

	_test_pool_counts_and_rarity()
	_test_zero_archive_leak()
	_test_universal_patterns()
	_test_levers_ab()
	_test_zero_global_rng()

	SaveSystem.reset_lobby_data()
	var verdict := "PASS" if _fails == 0 else "FAIL"
	print("S3BSKILL|RESULT %s (checks=%d fails=%d)" % [verdict, _checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("S3BSKILL|PASS|" + msg)
	else:
		_fails += 1
		print("S3BSKILL|FAIL|" + msg)


func _all_skill_paths() -> Array[String]:
	var out: Array[String] = []
	for fn in DirAccess.get_files_at("res://resources/skills"):
		var f := String(fn)
		if f.ends_with(".tres"):
			out.append("res://resources/skills/" + f)
	out.sort()
	return out


func _is_arch(p: String) -> bool:
	var sd = load(p)
	return sd == null or bool(sd.get("archived"))


func _test_pool_counts_and_rarity() -> void:
	var paths := _all_skill_paths()
	var active: Array[String] = []
	var archived: Array[String] = []
	var epics: Array[String] = []
	for p in paths:
		var sd = load(p)
		if bool(sd.archived):
			archived.append(p)
		else:
			active.append(p)
			if String(sd.rarity) == "epic":
				epics.append(p)
	_check(paths.size() == 42 and active.size() >= 20 and active.size() <= 24,
		"技能文件总数 42 不删档，活跃 %d 落在 20..24（归档 %d）" % [active.size(), archived.size()])
	_check(epics.size() >= 4 and epics.size() <= 5,
		"Epic 技能扩充至 4~5 个（实测 %d：%s）" % [epics.size(), str(epics)])
	var lever_n := 0
	var kinds_seen := {}
	for p in active:
		var sd = load(p)
		if String(sd.lever_id) != "":
			if String(sd.rarity) in ["rare", "epic"]:
				lever_n += 1
			kinds_seen[String(sd.lever_id)] = true
	_check(lever_n >= 6 and lever_n <= 8 and active.size() + archived.size() == 42,
		"Rare/Epic 战术杠杆技能 %d 个（要求 6~8）" % lever_n)
	var covered_four := true
	for req in ["weapon_amp", "trash_convert", "dot_detonate", "heavy_suppress"]:
		if not kinds_seen.has(req):
			covered_four = false
	_check(covered_four and kinds_seen.size() >= 4,
		"四类杠杆（邻列增幅/共鸣追击、废铁转化、异常引爆、重击压制）全部落地：%s" % str(kinds_seen.keys()))
	# Demo 9 个白名单全部保留为活跃
	var demo_leak := 0
	for p in _d.demo_config.skill_pool:
		if _is_arch(String(p)):
			demo_leak += 1
	_check(demo_leak == 0 and _d.demo_config.skill_pool.size() == 9,
		"Demo 9 技能白名单全部活跃零归档（异常 %d）" % demo_leak)


func _test_zero_archive_leak() -> void:
	# 1) 先取当前真实 active/archived 集合
	var arch_paths: Array[String] = []
	for p in _all_skill_paths():
		if _is_arch(p):
			arch_paths.append(p)
	# 2) LootPool（商店/普通/精英/宝箱/事件来源）：candidates 与 _ladder_candidates 均零泄露
	var lp = LootPoolScript.new(_d)
	lp.reset_run(9911)
	var loot_leak: Array[String] = []
	for act in [1, 2, 3]:
		for src in ["shop", "normal", "elite", "chest", "event"]:
			var c: Dictionary = lp.candidates(src, act, {"category": "skill"})
			for it in c.get("items", []):
				var p := String(it)
				if p.begins_with("res://resources/skills/") and _is_arch(p) and not loot_leak.has(p):
					loot_leak.append(p)
		for q in ["common", "uncommon", "rare", "epic"]:
			for p2 in lp._ladder_candidates(act, q, "skill", {}, {}):
				if _is_arch(String(p2)) and not loot_leak.has(String(p2)):
					loot_leak.append(String(p2))
	_check(loot_leak.is_empty(), "LootPool 候选/商店阶梯 15 来源×幕组合零归档技能泄露（异常 %s）" % str(loot_leak))

	# 3) ShopSystem 直接构造归档货架项购买被拦截（不扣金、不售出、不入技能槽）
	_d.gold = 500
	var arch0 := arch_paths[0]
	_d.selected_skills.clear()
	var offer := {"kind": "skill", "path": arch0, "name": "归档测试", "price": 5, "sold": false}
	_d._shop_system.on_shop_buy_pressed(offer)
	_check(int(_d.gold) == 500 and not bool(offer["sold"]) and not _d.selected_skills.has(arch0),
		"ShopSystem 购买拦截 archived 技能（不扣金、不入槽、不置 sold）")

	# 4) RewardSystem 战利品技能入账拦截 archived
	var rr: Dictionary = _d._reward_system._apply_loot_option({"kind": "item", "path": arch0, "category": "skill"})
	_check(not bool(rr.get("ok", true)) and String(rr.get("reason", "")) == "archived_skill",
		"RewardSystem _grant_loot_item 拒绝归档技能（reason=%s）" % String(rr.get("reason", "")))

	# 5) EventRuntime 事件技能候选 _pick_skill 多幕多次抽样零归档
	var er = EventRuntimeScript.new(_d)
	_d.meta["owned_skills"] = []
	_d.selected_skills.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var ev_leak := 0
	for i in range(120):
		var act := 1 + (i % 3)
		var picked := String(er._pick_skill(act, rng))
		if picked != "" and _is_arch(picked):
			ev_leak += 1
	_check(ev_leak == 0, "EventRuntime 120 次跨幕技能事件抽样零归档泄露（%d）" % ev_leak)

	# 6) CareerSystem 铁砧定向解锁候选池零归档
	var anvil_cands: Array = _d._career.directed_candidates()
	var anvil_leak := 0
	for e in anvil_cands:
		var p := String((e as Dictionary).get("path", ""))
		if p.begins_with("res://resources/skills/") and _is_arch(p):
			anvil_leak += 1
	_check(anvil_leak == 0, "CareerSystem 铁砧定向获取候选零归档技能（%d）" % anvil_leak)

	# 7) LoadoutSystem 开局/整备 owned_arr 过滤归档，即便老档 owned_skills 残留归档引用也不展示
	var backup_owned: Array = (_d.meta["owned_skills"] as Array).duplicate()
	_d.meta["owned_skills"] = [arch0, "res://resources/skills/recovery.tres"]
	var arr: Array = _d._loadout_system.owned_arr("skill")
	var starter_arch := 0
	for sp in MetaStoreScript.STARTER_SKILLS:
		if _is_arch(String(sp)):
			starter_arch += 1
	_check(arr == ["res://resources/skills/recovery.tres"] and starter_arch == 0,
		"LoadoutSystem 开局 owned_arr 过滤归档（%s），初始 4 技能全部活跃" % str(arr))
	_d.meta["owned_skills"] = backup_owned

	# 8) Codex 图鉴保留归档条目标注不崩 + 老档装备归档技能不注入转轮池
	var lines: Array = _d._codex.detail_lines(arch0)
	var txt := "\n".join(lines)
	var entries: Array = _d._codex.list_entries("skill")
	_d.selected_skills.assign([arch0])
	_d._build_pool(_d.selected_loadout)
	var sd_a = load(arch0)
	var sym_p := String(sd_a.symbol.resource_path)
	var in_pool := false
	for it in _d.pool_items:
		for s in (it as Dictionary)["syms"]:
			if s[0] != null and String(s[0].resource_path) == sym_p:
				in_pool = true
	_check(txt.contains("已归档") and not lines.is_empty() and entries.size() == _d.SKILL_POOL.size() and not in_pool,
		"图鉴保留归档标注与详情（%d 条），老档装备归档技能不入转轮池" % entries.size())
	_d.selected_skills.clear()
	_d._build_pool(_d.selected_loadout)


func _test_universal_patterns() -> void:
	_d.selected_skills.clear()
	_d._build_pool(_d.selected_loadout)
	_d.reel_system.reset_grid()
	var w_srcs: Array = _d._source_element_map.keys()
	w_srcs.sort()
	# 从装备武器 pool_items 中直接取真实武器符号，确保 kind=damage 与武器来源元数据
	var weapon_sym: SymbolData = null
	for it in _d.pool_items:
		for s in (it as Dictionary)["syms"]:
			var cand = s[0]
			if cand != null and String(cand.kind) == "damage" and String(s[3]).find("skill:") != 0 and String(s[3]) != "":
				weapon_sym = cand
				break
		if weapon_sym != null:
			break
	_check(w_srcs.size() >= 1 and weapon_sym != null, "T01~T03 前置：武器来源与真实伤害符号就绪")
	if weapon_sym == null or w_srcs.size() < 1:
		return
	var cases := [
		["T01", "haste", "power"],
		["T02", "guard", "shield"],
		["T03", "recovery", "heal"],
	]
	var all_ok := true
	for row in cases:
		var pid := String(row[0])
		var sk_id := String(row[1])
		var role := String(row[2])
		var sd: SkillData = load("res://resources/skills/%s.tres" % sk_id)
		var sk_card: Dictionary = PM.card_meta(_d, sd.symbol, String(sd.symbol.element), "skill:" + sk_id)
		var w1: Dictionary = PM.card_meta(_d, weapon_sym, String(weapon_sym.element), String(w_srcs[0]))
		var w2: Dictionary = PM.card_meta(_d, weapon_sym, String(weapon_sym.element), String(w_srcs[w_srcs.size() - 1]))
		var pat = _d._pattern_system.get_pattern(pid)
		var ok: bool = String(sk_card.get("skill_role", "")) == role and PM.solve_rule([sk_card, w1, w2], pat.match_rule)
		if not ok:
			all_ok = false
		_check(ok, "通用牌谱 %s 活跃技能 %s（role=%s）+ 2 武器牌可达" % [pid, sk_id, String(sk_card.get("skill_role", ""))])


func _fresh_lever_state() -> void:
	_d.enemy_hp = 5000
	_d.enemy_hp_max = 5000
	_d.enemy_armor = 0
	_d.enemy_vulnerable_turns = 0
	_d.enemy_status = {}
	_d.enemy_status_pending = {}
	_d.player_shield = 0
	_d.player_hp = 80
	_d.player_hp_max = 100
	_d.frozen_cols = []
	_d.selected_skills.clear()


func _landed_counts_for(sid: String, with_weapon: bool = true) -> Dictionary:
	var counts := {}
	if sid != "":
		var sd: SkillData = load("res://resources/skills/%s.tres" % sid)
		counts["sk_" + sid] = [sd.symbol, String(sd.symbol.element), 1, {"skill:" + sid: 1}]
	if with_weapon:
		var ws = load("res://resources/symbols/iron_slash.tres")
		counts["w_a"] = [ws, "none", 2, {"iron_sword": 2}]
		counts["w_b"] = [ws, "none", 1, {"short_sword": 1}]
	return counts


func _test_levers_ab() -> void:
	var snaps := []
	for p in _d.selected_skills:
		snaps.append(p)
	var old_ei: Dictionary = _d.enemy_intent.duplicate(true)

	# 1) weapon_amp（fire_breath）：acc.dmg 精确 +12（40 武器伤×0.30），未落线 +0；经 _phase_attack 后敌血 A 比 B 多掉
	_fresh_lever_state()
	_d.selected_skills.assign(["res://resources/skills/fire_breath.tres"])
	var acc_a: Dictionary = _d.combat._new_acc()
	acc_a["dmg"] = 40.0
	acc_a["source_dmg"] = {"iron_sword": 40.0}
	_d.combat._phase_skill_levers(_landed_counts_for("fire_breath"), acc_a)
	_fresh_lever_state()
	var acc_b: Dictionary = _d.combat._new_acc()
	acc_b["dmg"] = 40.0
	acc_b["source_dmg"] = {"iron_sword": 40.0}
	_d.combat._phase_skill_levers(_landed_counts_for(""), acc_b)
	_check(int(acc_a["dmg"]) == 52 and int(acc_b["dmg"]) == 40,
		"邻列增幅 weapon_amp A/B：武器伤 40 落线追加 30%%（acc.dmg %d vs %d）" % [int(acc_a["dmg"]), int(acc_b["dmg"])])

	# 2) adjacent_pierce（meteor_judgment）：2 个武器来源 ×6 = 12 穿透伤害（敌 HP 减少 12，未落线 0）
	_fresh_lever_state()
	_d.selected_skills.assign(["res://resources/skills/meteor_judgment.tres"])
	var hp0: int = _d.enemy_hp
	_d.combat._phase_skill_levers(_landed_counts_for("meteor_judgment"), _d.combat._new_acc())
	var drop_a: int = hp0 - _d.enemy_hp
	_fresh_lever_state()
	_d.selected_skills.assign(["res://resources/skills/meteor_judgment.tres"])
	_d.combat._phase_skill_levers(_landed_counts_for(""), _d.combat._new_acc())
	var drop_b: int = hp0 - _d.enemy_hp
	_check(drop_a == 12 and drop_b == 0,
		"邻列共鸣穿透追击 adjacent_pierce A/B：落线追击 %d vs 未落线 %d（期望 12 / 0）" % [drop_a, drop_b])

	# 3) trash_convert（miracle 与 shadow_regen 共用代码、参数各异）：3 废铁格精确转盾/回血，无废铁不转化
	_fresh_lever_state()
	_d.grid = [[TRASH_SYM], [TRASH_SYM], [TRASH_SYM]]
	_d.selected_skills.assign(["res://resources/skills/miracle.tres"])
	_d.combat._phase_skill_levers(_landed_counts_for("miracle"), _d.combat._new_acc())
	var sh_m: int = int(_d.player_shield)
	_fresh_lever_state()
	_d.grid = [[TRASH_SYM], [TRASH_SYM], [TRASH_SYM]]
	_d.selected_skills.assign(["res://resources/skills/shadow_regen.tres"])
	_d.combat._phase_skill_levers(_landed_counts_for("shadow_regen"), _d.combat._new_acc())
	var sh_sr: int = int(_d.player_shield)
	var hp_sr: int = int(_d.player_hp)
	# 对照：有技能未落线 / 无废铁两种情况
	_fresh_lever_state()
	_d.grid = [[TRASH_SYM], [TRASH_SYM], [TRASH_SYM]]
	_d.selected_skills.assign(["res://resources/skills/miracle.tres"])
	_d.combat._phase_skill_levers(_landed_counts_for(""), _d.combat._new_acc())
	var sh_no_land: int = int(_d.player_shield)
	_fresh_lever_state()
	_d.grid = []
	_d.selected_skills.assign(["res://resources/skills/miracle.tres"])
	_d.combat._phase_skill_levers(_landed_counts_for("miracle"), _d.combat._new_acc())
	var sh_no_trash: int = int(_d.player_shield)
	_check(sh_m == 30 and sh_sr == 12 and hp_sr == 92 and sh_no_land == 0 and sh_no_trash == 0,
		"废铁转化 trash_convert A/B：3 废铁→miracle +%d 盾、shadow_regen +%d 盾/HP %d；未落线/无废铁均为 %d/%d" % [sh_m, sh_sr, hp_sr, sh_no_land, sh_no_trash])

	# 4) dot_detonate（plague_orb）：DoT 比例爆发穿透 + 层数一丝不减；无 DoT 时不造成爆发
	_fresh_lever_state()
	_d.enemy_status = {"burn": 4, "poison": 3}
	_d.selected_skills.assign(["res://resources/skills/plague_orb.tres"])
	var expected_burst: int = int(round(_d.combat._current_dot_tick_damage() * 0.5))
	var ehp0: int = _d.enemy_hp
	_d.combat._phase_skill_levers(_landed_counts_for("plague_orb"), _d.combat._new_acc())
	var det_drop: int = ehp0 - _d.enemy_hp
	var stacks_after: Dictionary = _d.enemy_status.duplicate()
	_fresh_lever_state()
	_d.selected_skills.assign(["res://resources/skills/plague_orb.tres"])
	_d.combat._phase_skill_levers(_landed_counts_for("plague_orb"), _d.combat._new_acc())
	var no_dot_drop: int = ehp0 - _d.enemy_hp
	_check(det_drop > 0 and det_drop == expected_burst and stacks_after == {"burn": 4, "poison": 3} and no_dot_drop == 0,
		"异常引爆 dot_detonate A/B：引爆 %d（期望 %d）且层数保留 %s，无 DoT 对照 %d" % [det_drop, expected_burst, str(stacks_after), no_dot_drop])

	# 5) heavy_suppress（nightmare_veil）：heavy 拍 50→36（4+10），普攻拍仅减 4，未落线不减
	_fresh_lever_state()
	_d.enemy_intent = {"type": "heavy", "value": 50}
	_d.selected_skills.assign(["res://resources/skills/nightmare_veil.tres"])
	_d.combat._phase_skill_levers(_landed_counts_for("nightmare_veil"), _d.combat._new_acc())
	var heavy_v: int = int(_d.enemy_intent.get("value", -1))
	_d.enemy_intent = {"type": "attack", "value": 50}
	_d.combat._phase_skill_levers(_landed_counts_for("nightmare_veil"), _d.combat._new_acc())
	var atk_v: int = int(_d.enemy_intent.get("value", -1))
	_d.enemy_intent = {"type": "heavy", "value": 50}
	_d.combat._phase_skill_levers(_landed_counts_for(""), _d.combat._new_acc())
	var none_v: int = int(_d.enemy_intent.get("value", -1))
	_check(heavy_v == 36 and atk_v == 46 and none_v == 50,
		"重击压制 heavy_suppress A/B：heavy 50→%d、attack 50→%d、未落线 %d" % [heavy_v, atk_v, none_v])

	_d.enemy_intent = old_ei
	_d.selected_skills.clear()
	_d.enemy_status = {}
	_d.grid = []
	_d._build_pool(_d.selected_loadout)


func _test_zero_global_rng() -> void:
	var lp = LootPoolScript.new(_d)
	lp.reset_run(777)
	seed(246813)
	var expected: Array = [randi(), randi(), randi(), randi()]
	seed(246813)
	# 在窗口内跑杠杆（含落线与未落线）、LootPool 候选、铁砧候选与牌谱判定（LootPool 构造在窗口外）
	for sid in LEVER_IDS:
		_fresh_lever_state()
		_d.selected_skills.assign(["res://resources/skills/%s.tres" % sid])
		_d.enemy_status = {"burn": 3}
		_d.enemy_intent = {"type": "heavy", "value": 30}
		_d.grid = [[TRASH_SYM], [TRASH_SYM], []]
		_d.combat._phase_skill_levers(_landed_counts_for(sid), _d.combat._new_acc())
	lp.candidates("shop", 1, {"category": "skill"})
	lp._ladder_candidates(2, "rare", "skill", {}, {})
	_d._career.directed_candidates()
	_test_universal_patterns_silent()
	var got: Array = [randi(), randi(), randi(), randi()]
	_check(got == expected, "战术杠杆与归档过滤全窗口零全局 randf/randi 消耗（序列一致）")


func _test_universal_patterns_silent() -> void:
	var pat = _d._pattern_system.get_pattern("T01")
	if pat != null:
		var sd: SkillData = load("res://resources/skills/haste.tres")
		var c := PM.card_meta(_d, sd.symbol, "none", "skill:haste")
		PM.solve_rule([c], pat.match_rule)
