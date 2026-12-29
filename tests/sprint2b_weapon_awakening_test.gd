extends Node

# Sprint 2B-R（方案 1）契约测试：12 把 Rare/Epic 固有被动装备即生效 + 武器自动练级退役
# + 营地篝火三选一「⚒ 锻造」闭环 + 整备/底栏展示瘦身 + Forge 空壳与零全局 RNG。
# 运行：Godot --headless --fixed-fps 60 --path . res://tests/sprint2b_weapon_awakening_test.tscn
# 建议在隔离 APPDATA / TEMP 下运行；12 套被动均用同种子 A/B 真实 combat.evaluate() 验证。

const AW = preload("res://scripts/systems/weapon_awakening.gd")
const SG = preload("res://scripts/systems/weapon_slot_growth.gd")
const LC = preload("res://scripts/loadout/loadout_catalog.gd")

const W_DIR := "res://resources/weapon_templates/"
const IRON := "res://resources/weapon_templates/iron_sword.tres"
const SIG_KEYS: Array[String] = [
	"fire_sword", "inferno_axe", "ice_gun", "ice_staff", "holy_sword", "plague_reaper",
	"night_scythe", "flame_staff", "absolute_zero", "venom_queen", "sunforged_blade", "eclipse_blade",
]
const SIG_WORDS: Array[String] = [
	"裁刃!", "裂甲!", "穿刺!", "霜晶!", "圣辉!", "收割!",
	"夜幕!", "余震!", "零度!", "毒后!", "圣光!", "蚀日!",
]

var _checks := 0
var _fails := 0
var _duel = null
var _weapons30: Array = []


func _ready() -> void:
	get_tree().create_timer(600.0).timeout.connect(func() -> void:
		print("S2BWA|RESULT FAIL (timeout guard)")
		get_tree().quit(2))
	_run()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	await get_tree().process_frame
	_duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate()
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	_duel._confirm_loadout()
	for i in range(3):
		await get_tree().process_frame
	_duel.reel_system._timer.stop()
	_duel.game_state = _duel.FlowState.PLAYING
	_index_weapons()

	_test_passive_table_and_clean_18()
	await _test_12_passives_live()
	await _test_ice_staff_zero_hit_and_no_r4()
	_test_leveling_and_loot_retired()
	_test_camp_forge_flow()
	_test_ui_and_zero_rng()

	_duel.selected_charms.clear()
	_duel.enemy_status = {}
	_duel.mastery.reset_run()
	_duel.weapon_slots.reset_run()
	print("---")
	print("S2BWA|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# 基础工具
# ---------------------------------------------------------------------------
func _index_weapons() -> void:
	_weapons30.clear()
	var paths: Array = []
	for p in ResourceScan.scan_paths(W_DIR):
		paths.append(String(p))
	paths.sort()
	for p in paths:
		var w = load(p)
		if w != null and w.get("archived") != true:
			_weapons30.append(p)


func _wid(p: String) -> String:
	return String(p).get_file().get_basename()


func _sig_path(key: String) -> String:
	return W_DIR + key + ".tres"


func _dmg_sym(wpath: String) -> SymbolData:
	var w = load(wpath)
	for sw in w.symbols:
		if sw != null and sw.symbol != null and String(sw.symbol.kind) == "damage":
			return sw.symbol
	return load("res://resources/symbols/iron_slash.tres")


func _trash_symbol_path() -> String:
	return "res://resources/symbols/miss.tres"


func _els3(e: String) -> Array:
	return [e, e, e]


func _base_hand(wpath: String) -> Dictionary:
	var wid := _wid(wpath)
	var ds := _dmg_sym(wpath)
	return {"syms": [ds, ds, ds], "els": _els3(String(load(wpath).element)), "srcs": [wid, wid, wid]}


func _set_loadout_two(w1: String, w2: String = "") -> void:
	var arr: Array[String] = [w1]
	if w2 != "" and w2 != w1:
		arr.append(w2)
	_duel.selected_loadout = arr
	_duel._build_pool(_duel.selected_loadout)


func _reset_battle_state() -> void:
	_duel.presentation_skip = true
	_duel.selected_charms.clear()
	_duel.run_relics.clear()
	_duel._apply_charms()
	_duel.charm_effects.reset_room()
	_duel.current_gimmick = null
	_duel.game_state = _duel.FlowState.PLAYING
	_duel._busy = false
	_duel.turn_count = 5
	_duel.turn_resolved = false
	_duel.frozen_cols.clear()
	_duel.lock_cols.clear()
	_duel.confused_cols.clear()
	_duel.pending_attune = false
	_duel.enemy_element = "none"
	_duel.enemy_hp_max = 1000000
	_duel.enemy_hp = 1000000
	_duel.enemy_armor = 0
	_duel.enemy_status = {}
	_duel.enemy_status_pending.clear()
	_duel.enemy_intent = {"data": null, "type": "attack", "value": 10}
	_duel.player_hp_max = 100
	_duel.player_hp = 60
	_duel.player_shield = 0
	_duel.player_frost = 0
	_duel.player_status = {}
	_duel._pattern_enemy_atk_mult = 1.0
	if _duel.debuffs != null:
		_duel.debuffs.reset()
	_duel.mastery.enabled = true


func _apply_grid(syms: Array, elems: Array, srcs: Array) -> void:
	_duel.reel_system.reset_grid()
	for c in range(3):
		while (_duel.grid[c] as Array).size() < 1:
			(_duel.grid[c] as Array).append(null)
		while (_duel.grid_elem[c] as Array).size() < 1:
			(_duel.grid_elem[c] as Array).append("none")
		while (_duel.grid_src[c] as Array).size() < 1:
			(_duel.grid_src[c] as Array).append("")
		var it = syms[c]
		_duel.grid[c][0] = it if it is Resource else load(String(it))
		_duel.grid_elem[c][0] = String(elems[c])
		_duel.reel_system._set_grid_src(c, 0, String(srcs[c]))


func _apply_pre(pre: Dictionary) -> void:
	_duel.enemy_status = {}
	_duel.enemy_status_pending.clear()
	_duel.enemy_hp_max = 1000000
	_duel.enemy_hp = 1000000
	_duel.enemy_armor = 0
	_duel.player_hp_max = 100
	_duel.player_hp = 60
	_duel.player_shield = 0
	_duel.player_frost = 0
	_duel.player_status = {}
	_duel._pattern_enemy_atk_mult = 1.0
	if _duel.debuffs != null:
		_duel.debuffs.reset()
	for k in pre.keys():
		if k == "enemy_armor":
			_duel.enemy_armor = int(pre[k])
		elif k == "enemy_hp":
			_duel.enemy_hp = int(pre[k])
		elif k == "player_hp":
			_duel.player_hp = int(pre[k])
		elif k == "debuff":
			_duel.debuffs.apply(_duel, String(pre[k]), 3, 1)
		else:
			_duel.enemy_status[k] = int(pre[k])


func _snapshot_result() -> Dictionary:
	var acc: Dictionary = _duel.last_settlement_acc
	var pops: Array = []
	for p in (acc.get("pending_enemy_pops", []) as Array):
		pops.append(String((p as Dictionary).get("text", "")))
	var deb_n := 0
	var has_corr := false
	if _duel.debuffs != null:
		for dk in _duel.debuffs.active.keys():
			deb_n += int((_duel.debuffs.active[dk] as Dictionary).get("stacks", 1))
		has_corr = _duel.debuffs.active.has("corrode")
	return {
		"hp_loss": int(_duel.enemy_hp_max) - int(_duel.enemy_hp),
		"armor_now": int(_duel.enemy_armor),
		"enemy_status": _duel.enemy_status.duplicate(true),
		"player_hp": int(_duel.player_hp),
		"player_shield": int(_duel.player_shield),
		"total_damage": int(acc.get("total_damage", 0)),
		"dmg": float(acc.get("dmg", 0.0)),
		"pierce": float(acc.get("pierce", 0.0)),
		"pops": pops,
		"triggers": _duel._weapon_awakening.last_turn_triggers.duplicate(),
		"debuff_n": deb_n,
		"has_corrode": has_corr,
	}


# 固有被动同种子真实 evaluate A/B：同一把武器同在装备列表、熟练=0；A 关被动总开关、B 开固有被动。
func _prepare_ab(wpath: String, grid_syms: Array, grid_elems: Array, grid_srcs: Array, pre: Dictionary) -> void:
	var wa = _duel._weapon_awakening
	wa.reset_run()
	_duel.mastery.reset_run()
	_duel.weapon_slots.reset_run()
	_duel.mastery.mastery[wpath] = 0
	_reset_battle_state()
	_set_loadout_two(wpath)
	_apply_grid(grid_syms, grid_elems, grid_srcs)
	_apply_pre(pre)


func _run_passive_ab(wpath: String, grid_syms: Array, grid_elems: Array, grid_srcs: Array, pre: Dictionary = {}) -> Dictionary:
	var wa = _duel._weapon_awakening
	_prepare_ab(wpath, grid_syms, grid_elems, grid_srcs, pre)
	wa.enabled = false
	seed(20261230)
	await _duel.combat.evaluate()
	var base := _snapshot_result()

	_prepare_ab(wpath, grid_syms, grid_elems, grid_srcs, pre)
	wa.enabled = true
	seed(20261230)
	await _duel.combat.evaluate()
	var exp := _snapshot_result()
	wa.enabled = true
	var pd: Dictionary = wa.passive_def(wpath)
	return {"path": wpath, "aw": String(pd.get("id", "")), "word": String(pd.get("word", "")),
		"base": base, "exp": exp}


func _check_passive_fired(r: Dictionary, extra_ok: bool, label: String) -> void:
	var aid := String(r["aw"])
	var word := String(r["word"])
	var ok_fire: bool = r["exp"]["triggers"].has(aid) and not r["base"]["triggers"].has(aid)
	var ok_pop: bool = r["exp"]["pops"].has(word) and not r["base"]["pops"].has(word)
	_check(ok_fire and ok_pop and extra_ok,
		"固有被动 %s 装备即生效（0 熟练无 choose）：触发跳字「%s」且 A 对照无此被动（triggers=%s）" % [
			label, word, str(r["exp"]["triggers"])])


# ---------------------------------------------------------------------------
# 1) 表查询 12/12 + 18 把 Common/Uncommon 干净无自动被动
# ---------------------------------------------------------------------------
func _test_passive_table_and_clean_18() -> void:
	var wa = _duel._weapon_awakening
	_check(AW.SIG_CARDS.size() == 12 and SIG_KEYS.size() == 12, "SIG_CARDS 恰 12 套专属固有被动")
	var rare_n := 0
	var epic_n := 0
	var words_ok := true
	for i in range(SIG_KEYS.size()):
		var p := _sig_path(String(SIG_KEYS[i]))
		var wd = load(p)
		if wd == null or bool(wd.archived):
			_check(false, "12 把被动武器资源有效且非归档：" + p)
			continue
		if String(wd.rarity) == "rare":
			rare_n += 1
		elif String(wd.rarity) == "epic":
			epic_n += 1
		var d: Dictionary = wa.passive_def(p)
		if String(d.get("word", "")) != String(SIG_WORDS[i]) or String(d.get("name", "")) == "" or String(d.get("desc", "")) == "":
			words_ok = false
		_check(not wa.passive_line(p).is_empty() and wa.passive_line(p).begins_with("★ 专属被动 · ")
			and wa.passive_line(p).contains(String(d.get("name", ""))),
			"passive_def/passive_line 返回完整被动文案：%s" % _wid(p))
	_check(rare_n == 7 and epic_n == 5 and words_ok,
		"12 把构成 Rare 7 + Epic 5，12 个专属跳字短词与规格逐一一致（%d/%d words_ok=%s）" % [rare_n, epic_n, str(words_ok)])

	var cu_n := 0
	var cu_ok := true
	for p in _weapons30:
		var has_sig: bool = SIG_KEYS.has(_wid(String(p)))
		var pd: Dictionary = wa.passive_def(String(p))
		if has_sig and pd.is_empty():
			cu_ok = false
		if not has_sig:
			cu_n += 1
			if not pd.is_empty() or wa.passive_line(String(p)) != "":
				cu_ok = false
	_check(_weapons30.size() == 30 and cu_n == 18 and cu_ok,
		"30 把正式武器 = 12 把有固有被动 + 18 把 Common/Uncommon passive_def 返回 {} 且 passive_line 空（cu=%d）" % cu_n)

	# 18 把非专属武器即便强制装备列表跑 apply_turn 也零触发
	var non_sig_paths: Array[String] = []
	for p in _weapons30:
		if not SIG_KEYS.has(_wid(String(p))):
			non_sig_paths.append(String(p))
	_duel.selected_loadout = non_sig_paths
	wa.reset_run()
	wa.enabled = true
	var mock_acc := {"dmg": 10.0, "special": 0.0, "pierce": 0.0, "lines": [],
		"dmg_bucket_by_elem": {}, "source_dmg": {}, "pending_enemy_pops": []}
	wa.apply_turn(mock_acc)
	_check(wa.last_turn_triggers.is_empty() and (mock_acc["pending_enemy_pops"] as Array).is_empty()
		and is_equal_approx(float(mock_acc["dmg"]), 10.0),
		"18 把 Common/Uncommon 一起 apply_turn 不触发任何自动被动、不改伤害/跳字")

	# 归档武器不挂固有被动
	for p in ResourceScan.scan_paths(W_DIR):
		if load(String(p)).get("archived") == true:
			_check(wa.passive_def(String(p)).is_empty(), "归档武器 passive_def 返回 {}")
			break


# ---------------------------------------------------------------------------
# 2) 12 把固有被动 12/12 真实 evaluate A/B（熟练=0、无 choose）
# ---------------------------------------------------------------------------
func _test_12_passives_live() -> void:
	var cases := [
		{"key": "fire_sword", "pre": {}, "kind": "burn_more"},
		{"key": "inferno_axe", "pre": {"enemy_armor": 100000, "burn": 6}, "kind": "hp_more"},
		{"key": "ice_gun", "pre": {"frost": 3}, "kind": "dmg_more"},
		{"key": "ice_staff", "pre": {"frost": 4}, "kind": "frost_more"},
		{"key": "holy_sword", "pre": {"debuff": "corrode"}, "kind": "holy_cleanse"},
		{"key": "plague_reaper", "pre": {"poison": 4}, "kind": "poison_keep_burst"},
		{"key": "night_scythe", "pre": {"enemy_hp": 100000}, "kind": "dmg_more"},
		{"key": "flame_staff", "pre": {}, "kind": "trash_echo"},
		{"key": "absolute_zero", "pre": {"frost": 4}, "kind": "frost_more"},
		{"key": "venom_queen", "pre": {"poison": 5}, "kind": "venom_burst"},
		{"key": "sunforged_blade", "pre": {"player_hp": 50}, "kind": "sun_heal_dmg"},
		{"key": "eclipse_blade", "pre": {"enemy_armor": 100000, "enemy_hp": 100000}, "kind": "hp_more"},
	]
	for c in cases:
		var wp := _sig_path(String(c["key"]))
		var h: Dictionary = _base_hand(wp)
		if String(c["kind"]) == "trash_echo":
			var wt := load(_trash_symbol_path())
			var ff := _dmg_sym(wp)
			h = {"syms": [ff, wt, wt], "els": ["fire", "none", "none"],
				"srcs": [_wid(wp), _wid(wp), _wid(wp)]}
		var r: Dictionary = await _run_passive_ab(wp, h["syms"], h["els"], h["srcs"], c["pre"])
		var b: Dictionary = r["base"]
		var e: Dictionary = r["exp"]
		var ok_extra := false
		match String(c["kind"]):
			"burn_more":
				ok_extra = int(e["enemy_status"].get("burn", 0)) > int(b["enemy_status"].get("burn", 0))
			"hp_more":
				ok_extra = int(e["hp_loss"]) > int(b["hp_loss"])
			"dmg_more":
				ok_extra = int(e["total_damage"]) > int(b["total_damage"])
			"frost_more":
				ok_extra = int(e["enemy_status"].get("frost", 0)) > int(b["enemy_status"].get("frost", 0))
			"holy_cleanse":
				ok_extra = int(e["total_damage"]) > int(b["total_damage"]) \
					and int(e["debuff_n"]) < int(b["debuff_n"]) and not bool(e["has_corrode"])
			"poison_keep_burst":
				ok_extra = int(e["total_damage"]) > int(b["total_damage"]) \
					and int(e["enemy_status"].get("poison", 0)) == int(b["enemy_status"].get("poison", 0))
			"trash_echo":
				ok_extra = int(e["total_damage"]) > int(b["total_damage"]) \
					and int(e["enemy_status"].get("burn", 0)) > int(b["enemy_status"].get("burn", 0))
			"venom_burst":
				ok_extra = int(e["enemy_status"].get("poison", 0)) > int(b["enemy_status"].get("poison", 0)) \
					and int(e["total_damage"]) > int(b["total_damage"])
			"sun_heal_dmg":
				ok_extra = int(e["player_hp"]) > int(b["player_hp"]) and int(e["total_damage"]) > int(b["total_damage"])
		_check_passive_fired(r, ok_extra, String(c["key"]))

	# sunforged_blade 满血溢出治疗仍走 on_heal_overflow 联动 redemption_heart
	var sb := _sig_path("sunforged_blade")
	var hsb := _base_hand(sb)
	_prepare_ab(sb, hsb["syms"], hsb["els"], hsb["srcs"], {})
	_duel.selected_charms.append("res://resources/charms/redemption_heart.tres")
	_duel._apply_charms()
	_duel.charm_effects.reset_room()
	_duel.player_hp = 100
	_duel._weapon_awakening.enabled = true
	seed(20261230)
	await _duel.combat.evaluate()
	_check(int(_duel.player_hp) == 100 and int(_duel.player_shield) > 0 and _duel.charm_effects.has_trigger("redemption_heart"),
		"固有被动 sunforged_blade 满血回 5 溢出走 on_heal_overflow 触发 redemption_heart（HP=%d 盾=%d）" % [
			int(_duel.player_hp), int(_duel.player_shield)])
	_duel.selected_charms.clear()
	_duel._apply_charms()


func _test_ice_staff_zero_hit_and_no_r4() -> void:
	var wp := _sig_path("ice_staff")
	var wt := load(_trash_symbol_path())
	# 保留 4a38e762 已修的 sig_ice_staff 命中门控：全废铁 0 命中不挂霜不触发（敌预置 4 霜也不触发减攻/挂霜标记）
	var r0: Dictionary = await _run_passive_ab(wp, [wt, wt, wt], ["ice", "ice", "ice"],
		[_wid(wp), _wid(wp), _wid(wp)], {"frost": 4})
	_check(not r0["exp"]["triggers"].has("sig_ice_staff")
		and int(r0["exp"]["enemy_status"].get("frost", 0)) == int(r0["base"]["enemy_status"].get("frost", 0))
		and not r0["exp"]["pops"].has("霜晶!"),
		"sig_ice_staff 固有被动 0 命中（3 格全废铁）不挂霜、不触发 fired/霜晶跳字（frost %d→%d）" % [
			int(r0["base"]["enemy_status"].get("frost", 0)), int(r0["exp"]["enemy_status"].get("frost", 0))])

	# R4 神铸已退役：熟练强写 12 也不触发 R4 额外穿透/增伤或神铸跳字
	var wa = _duel._weapon_awakening
	var fp := _sig_path("fire_sword")
	var hf := _base_hand(fp)
	wa.reset_run()
	_duel.mastery.reset_run()
	_reset_battle_state()
	_duel.mastery.mastery[fp] = 12
	_set_loadout_two(fp)
	_apply_grid(hf["syms"], hf["els"], hf["srcs"])
	_apply_pre({"enemy_armor": 5000})
	seed(20261230)
	await _duel.combat.evaluate()
	var tr: Array = wa.last_turn_triggers
	var has_r4_key := false
	for t in tr:
		if String(t).begins_with("R4:") or String(t) == "R4_GODFORGE":
			has_r4_key = true
	_check(not wa.is_r4(fp) and not has_r4_key and not tr.has("arch_siege_break") and not tr.has("elem_ember_flare"),
		"退役 R4 神铸与 ARCH/ELEM 通用觉醒不再触发（triggers=%s，含专属 sig_fire_sword=%s）" % [
			str(tr), str(tr.has("sig_fire_sword"))])


# ---------------------------------------------------------------------------
# 3) 自动练级退役 + 战利品不注入武器成长 + mastery_gain 停发
# ---------------------------------------------------------------------------
func _test_leveling_and_loot_retired() -> void:
	var m = _duel.mastery
	var wa = _duel._weapon_awakening
	m.reset_run()
	_duel.weapon_slots.reset_run()
	wa.reset_run()
	var w_a := IRON
	var w_b := _sig_path("fire_sword")
	_duel.selected_loadout.assign([w_a, w_b])
	_duel._build_pool(_duel.selected_loadout)
	for k in ["normal", "elite", "boss"]:
		m.reset_room()
		m.settle_room(k)
	_check(int(m.mastery.get(w_a, 0)) == 0 and int(m.mastery.get(w_b, 0)) == 0
		and m.owed.is_empty() and m.owed_awaken.is_empty() and m.banner_events.is_empty(),
		"settle_room 普通/精英/Boss 均 no-op：熟练不涨、欠选与横幅全空")
	m.grant_points(w_a, 4, "契约核验")
	m.ensure_act_floor(w_b, 2)
	m.ensure_act_floor(w_b, 3)
	_check(m.owed.is_empty() and m.owed_awaken.is_empty() and m.banner_events.is_empty(),
		"grant_points 与 ensure_act_floor 不再产生欠选或升级横幅（banner=%d）" % m.banner_events.size())

	# GrowthLootOffer 即便在 owed 被强塞时也不注入 queued_growth 武器卡
	m.owed.append(w_a)
	var offer = load("res://scripts/systems/growth_loot_offer.gd").new(_duel, LootPool.new(_duel))
	var opts: Array = offer.options
	var q_count := 0
	for o in opts:
		if String((o as Dictionary).get("kind", "")) == "queued_growth":
			q_count += 1
	_check(q_count == 0, "GrowthLootOffer 不注入任何 queued_growth 武器卡（options=%d，queued=%d）" % [opts.size(), q_count])
	m.owed.clear()
	# 直接查 Draft extra 不含 mastery_gain
	var mg_n := 0
	for d in _duel._reward_system._draft_extra():
		if d is RewardDefinition and (d as RewardDefinition).first_effect_id() == "mastery_gain":
			mg_n += 1
	_check(mg_n == 0 and _duel._reward_system._make_mastery_defs().is_empty(),
		"战后 Draft 奖励池 mastery_gain 卡已停用/不再出货（_draft_extra 中 %d 张）" % mg_n)


# ---------------------------------------------------------------------------
# 4) 营地篝火「⚒ 锻造」完整闭环
# ---------------------------------------------------------------------------
func _find_camp_forge_btn(hud) -> Button:
	for c in hud._linear_camp_vbox.get_children():
		if c is Button and String(c.name) == "CampForgeBtn":
			return c
	return null


func _find_named_btn(hud, n: String) -> Button:
	for c in hud._linear_camp_vbox.get_children():
		if c is Button and String(c.name) == n:
			return c
	return null


func _test_camp_forge_flow() -> void:
	var hud = _duel.hud
	var m = _duel.mastery
	# 选两把含 forge 候选的非归档武器（archetype 1/2/3 含锋铸，避开 LIGHT 纯 tune+calibrate）
	var forge_w: Array = []
	for p in _weapons30:
		_duel.selected_loadout.assign([String(p)])
		if m.imprint_choices(String(p)).size() > 0:
			for c in m.imprint_choices(String(p)):
				if String(c.get("id", "")) == "forge":
					forge_w.append(String(p))
					break
		if forge_w.size() >= 2:
			break
	_check(forge_w.size() == 2, "找到两把具合法锋铸精锻候选的武器用于营地锻造测试")
	if forge_w.size() < 2:
		return
	_duel.selected_loadout.assign([String(forge_w[0]), String(forge_w[1])])
	_duel._build_pool(_duel.selected_loadout)
	m.reset_run()
	_duel.weapon_slots.reset_run()
	_duel._trim.granted = 0

	var camp_idx := -1
	for i in range(_duel.ROOMS.size()):
		if String(_duel.ROOMS[i].kind) == "camp":
			camp_idx = i
			break
	_check(camp_idx >= 0, "ROOMS 中存在 camp 房间节点（线性/节点统一 start_room_data → _start_linear_camp 入口）")
	if camp_idx < 0:
		return
	_duel.room_index = maxi(0, camp_idx - 1)
	_duel.player_hp_max = 100
	_duel.player_hp = 50
	_duel.start_room_data(_duel.ROOMS[camp_idx], camp_idx)
	_check(hud._linear_camp_dialog.visible and not _duel._linear_camp_done,
		"营地入口打开篝火弹层且未提前结算")
	var fb := _find_camp_forge_btn(hud)
	_check(fb != null and not fb.disabled and fb.text.contains("⚒ 锻造"),
		"主弹层可见可用「⚒ 锻造」按钮（休整/整理/锻造三选一）")

	# 点击 ⚒ 锻造进入子面板
	fb.pressed.emit()
	var sub_n: int = hud.linear_camp_forge_buttons.size()
	var labels_ok := sub_n > 0
	for b in hud.linear_camp_forge_buttons:
		var t := String(b.text)
		if not ((t.begins_with("[主手]") or t.begins_with("[副手]")) and t.contains("·")):
			labels_ok = false
	_check(sub_n > 0 and labels_ok and hud._linear_camp_dialog.visible,
		"锻造子面板列出 [主手]/[副手] 武器名·精锻名：具体收益（共 %d 项）" % sub_n)

	# 返回营地：不消耗机会、不改武器槽数值、回到三选一
	var slot_before_cancel: int = int(_duel.weapon_slots.total(0))
	var trims_before_back: int = int(_duel._trim.trims_left())
	var back_btn := _find_named_btn(hud, "CampForgeBackBtn")
	_check(back_btn != null and back_btn.text == "返回营地", "锻造子面板存在「返回营地」按钮")
	back_btn.pressed.emit()
	_check(_find_camp_forge_btn(hud) != null and _find_named_btn(hud, "CampForgeBackBtn") == null
		and not _duel._linear_camp_done and int(_duel.weapon_slots.total(0)) == slot_before_cancel
		and int(_duel._trim.trims_left()) == trims_before_back,
		"点「返回营地」取消不消耗营地机会、不施加精锻、回到三选一主弹层")

	# 再次进入锻造并真实点选锋铸按钮（走 Button.pressed 信号链路）
	_find_camp_forge_btn(hud).pressed.emit()
	var opts: Array = _duel._camp_forge_options()
	var pick_idx := -1
	for i in range(opts.size()):
		if String(opts[i]["id"]) == "forge" and int(opts[i]["slot"]) == 0:
			pick_idx = i
			break
	_check(pick_idx >= 0 and pick_idx < hud.linear_camp_forge_buttons.size(), "找到主手锋铸候选按钮 index=%d" % pick_idx)
	var p0 := String(_duel.selected_loadout[0])
	var pow_before: int = int(_duel.weapon_power(p0))
	if pick_idx >= 0:
		hud.linear_camp_forge_buttons[pick_idx].pressed.emit()
	var pow_after: int = int(_duel.weapon_power(p0))
	_check(_duel._linear_camp_done and int(_duel.weapon_slots.total(0)) == 1
		and pow_after == pow_before + SG.forge_step_for(float(load(p0).base_power))
		and int(_duel._trim.trims_left()) == 0 and not _duel._linear_camp_op_granted,
		"选中锋铸后真实生效并 _linear_camp_done 收口、回收未消费整理机会（攻 %d→%d，trims_left=%d）" % [
			pow_before, pow_after, int(_duel._trim.trims_left())])
	# 幂等：重复触发同一营地机会不再叠加精锻
	var again_ok: bool = _duel._linear_camp_forge_pick(opts[pick_idx])
	_check(not again_ok and int(_duel.weapon_slots.total(0)) == 1, "已结算营地重复锻造回调幂等拒绝（不双发）")
	_check(not hud._linear_camp_dialog.visible, "营地结算后篝火弹层收起")

	# 换装继承：主手槽换另一把武器，精锻仍在槽位并显示 ⚒1 角标
	var other := IRON if p0 != IRON else _sig_path("fire_sword")
	_duel.selected_loadout[0] = other
	_duel._build_pool(_duel.selected_loadout)
	hud._refresh_meta()
	_check(int(_duel.mastery.forge_bonus(other)) > 0 and int(_duel.weapon_slots.total(0)) == 1,
		"槽位精锻换装立即继承到新武器并按新 base_power 折算（+%d）" % int(_duel.mastery.forge_bonus(other)))

	# 满预算：两槽精锻预算耗尽且调律达上限 → 主弹层禁用锻造并显示「当前武器槽精锻已满」
	m.reset_run()
	_duel.weapon_slots.reset_run()
	_duel._trim.granted = 0
	_duel.selected_loadout.assign([String(forge_w[0]), String(forge_w[1])])
	_duel._build_pool(_duel.selected_loadout)
	for s in range(2):
		_duel.weapon_slots.choose(s, "forge")
		_duel.weapon_slots.choose(s, "forge")
		var wp := String(_duel.selected_loadout[s])
		var t_guard := 0
		while m._tune_count(wp) < m.IMPRINT_MAX and t_guard < 6:
			t_guard += 1
			m.choose(wp, "tune")
	_check(int(_duel.weapon_slots.total(0)) == 2 and int(_duel.weapon_slots.total(1)) == 2
		and m.imprint_choices(String(_duel.selected_loadout[0])).is_empty()
		and m.imprint_choices(String(_duel.selected_loadout[1])).is_empty(),
		"满预算与满调律夹具使两槽 imprint_choices 均为空（实测 %d/%d）" % [
			m.imprint_choices(String(_duel.selected_loadout[0])).size(),
			m.imprint_choices(String(_duel.selected_loadout[1])).size()])
	_duel._start_linear_camp(camp_idx)
	var fb_full := _find_camp_forge_btn(hud)
	_check(fb_full != null and fb_full.disabled and fb_full.text.contains("当前武器槽精锻已满"),
		"满预算时锻造按钮禁用并显示「当前武器槽精锻已满」（%s）" % (fb_full.text if fb_full != null else "null"))
	_duel._linear_camp_forge()
	_check(_find_named_btn(hud, "CampForgeBackBtn") == null and not _duel._linear_camp_done,
		"满预算直接调锻造回调也不进入子面板、不误结算")
	_duel._linear_camp_continue()
	_check(_duel._linear_camp_done and int(_duel._trim.trims_left()) == 0, "满预算营地可安全继续收口且不残留整理次数")

	m.reset_run()
	_duel.weapon_slots.reset_run()
	_duel._trim.granted = 0


# ---------------------------------------------------------------------------
# 5) 整备详情固有被动 + 底栏稀有度边框/⚒角标 + Forge 空壳 + 零全局 RNG
# ---------------------------------------------------------------------------
func _test_ui_and_zero_rng() -> void:
	var rare_p := _sig_path("fire_sword")
	var common_p := IRON
	var lines_r: Array = LC.detail_lines("weapon", rare_p, _duel, LC.default_lock())
	var lines_c: Array = LC.detail_lines("weapon", common_p, _duel, LC.default_lock())
	var has_p_r := false
	var has_p_c := false
	for ln in lines_r:
		if String((ln as Dictionary).get("text", "")).contains("★ 专属被动"):
			has_p_r = true
	for ln in lines_c:
		if String((ln as Dictionary).get("text", "")).contains("专属被动"):
			has_p_c = true
	_check(has_p_r and not has_p_c, "整备页 Rare/Epic 详情含「★ 专属被动」高亮行，Common 武器不含")

	# 底栏：无 RLevelBadge、无 r_level meta、稀有度边框色；精锻后 ForgeBadge ⚒n；tooltip 无 R1/熟练
	_duel.mastery.reset_run()
	_duel.weapon_slots.reset_run()
	_duel.selected_loadout.assign([rare_p, common_p])
	_duel._build_pool(_duel.selected_loadout)
	_duel.hud._refresh_meta()
	_duel.hud.panel_view.refresh_gear_icons()
	var pv = _duel.hud.panel_view
	var card_r = _find_wcard(rare_p)
	var card_c = _find_wcard(common_p)
	var rar_col: Color = pv._rarity_border_color("rare")
	var border_ok := false
	var no_r_badge := true
	if card_r != null:
		if card_r.find_child("RLevelBadge", true, false) != null:
			no_r_badge = false
		for n in card_r.find_children("*", "ReferenceRect", true, false):
			if (n as ReferenceRect).border_color == rar_col:
				border_ok = true
	var det_r: String = pv._weapon_detail_text(rare_p, _duel.mastery)
	_check(card_r != null and no_r_badge and border_ok and not card_r.has_meta("r_level")
		and card_r.tooltip_text.find("专属被动") >= 0 and card_r.tooltip_text.find("熟练") < 0
		and det_r.find("R1") < 0 and card_c != null and card_c.tooltip_text.find("专属被动") < 0,
		"底栏无 RLevelBadge/r_level，Rare 蓝色边框，被动/ tooltip 正确且无熟练字样")

	# 给槽 0 做一次营地/事件精锻 → 底栏出现 ⚒1 角标
	_duel.mastery.choose(rare_p, "forge")
	_duel.hud._refresh_meta()
	_duel.hud.panel_view.refresh_gear_icons()
	var card_r2 = _find_wcard(rare_p)
	var fb_lbl = card_r2.find_child("ForgeBadge", true, false) as Label if card_r2 != null else null
	_check(fb_lbl != null and fb_lbl.text.begins_with("⚒") and card_r2.find_child("RLevelBadge", true, false) == null,
		"底栏精锻后显示「⚒」精锻角标且无 R 角标（badge=%s）" % (fb_lbl.text if fb_lbl != null else "null"))
	_duel.weapon_slots.reset_run()
	_duel.hud._refresh_meta()

	# ForgeStyleSystem 仍为退役空壳且老档字段原样保留
	_duel.meta["forge_styles"] = {"legacy_key": "keep_me"}
	_duel._forge_styles._ensure_meta()
	var fs = _duel._forge_styles
	_check(not fs.is_supported(rare_p) and fs.selected_id(rare_p) == "" and fs.power_bonus(rare_p) == 0
		and not fs.set_style(rare_p, "lie_ren") and _duel.meta["forge_styles"].get("legacy_key", "") == "keep_me",
		"ForgeStyleSystem 空壳兼容老档（字段原样保留，战斗修正恒 0）")

	# 零全局 RNG：固有被动查询、被动短词、tooltip、整备行、底栏刷新前后 randi() 序列逐位一致
	seed(424242)
	var seq_a: Array = []
	for i in range(12):
		seq_a.append(randi())
	seed(424242)
	var wa = _duel._weapon_awakening
	for p in _weapons30:
		wa.passive_def(String(p))
		wa.passive_line(String(p))
		wa.summary_lines(String(p))
		wa.tooltip_text(String(p))
		LC.detail_lines("weapon", String(p), _duel, LC.default_lock())
	_duel.hud.panel_view.refresh_gear_icons()
	_duel._camp_forge_options()
	var seq_b: Array = []
	for i in range(12):
		seq_b.append(randi())
	_check(seq_a == seq_b, "固有被动查询 / 整备详情 / 底栏刷新 / 锻造候选全程零全局 randi 消耗")


func _find_wcard(path: String):
	var pv = _duel.hud.panel_view
	for c in pv.weapons_row.get_children():
		if String(c.name).begins_with("WCard_") and String(c.name).ends_with(_wid(path)):
			return c
	return null
