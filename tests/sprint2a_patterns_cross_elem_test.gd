extends Node

# Sprint 2A：牌谱与旧共鸣合一瘦身 + 6 对跨元素化学反应契约测试。
# 运行：Godot --headless --fixed-fps 60 --path . res://tests/sprint2a_patterns_cross_elem_test.tscn
# 必须在隔离 APPDATA / TEMP 下运行。

const MATCHER = preload("res://scripts/battle/pattern_matcher.gd")
const PEFFECTS = preload("res://scripts/battle/pattern_effects.gd")
const ComboCat = preload("res://scripts/battle/combo_catalog.gd")

const EXPECTED_ACTIVE := [
	"W01", "W02", "W03", "W04", "W05", "W06",
	"W08", "W10", "W11", "W12", "W13", "W14",
	"T01", "T02", "T03",
	"U01", "U02", "U03", "U04", "U05",
]

const CROSS_IDS := ["W08", "W10", "W11", "W12", "W13", "W14"]
const CROSS_PAIRS := {
	"W08": ["fire", "ice"],
	"W10": ["fire", "poison"],
	"W11": ["ice", "dark"],
	"W12": ["light", "dark"],
	"W13": ["light", "fire"],
	"W14": ["poison", "ice"],
}

var _checks := 0
var _fails := 0
var _duel = null
var _elem_weapon := {}     # element -> weapon path（每种元素选一把非归档代表武器）


func _ready() -> void:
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
	_duel.demo_config.enabled = false
	add_child(_duel)
	for i in range(4):
		await get_tree().process_frame
	_duel.reel_system.reset_grid()
	_index_element_weapons()

	_test_active_roster_and_retirement()
	_test_w01_w06_simplified()
	_test_cross_unlock_and_effects()
	_test_cinder_heart_hook_all_six()
	_test_zero_global_rng()

	_duel.selected_charms.clear()
	_duel.selected_loadout.clear()
	print("---")
	print("S2APAT|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _index_element_weapons() -> void:
	var paths: Array = []
	for p in ResourceScan.scan_paths("res://resources/weapon_templates/"):
		paths.append(String(p))
	paths.sort()
	for p in paths:
		var w = load(p)
		if w == null or w.get("archived") == true:
			continue
		var el := String(w.element)
		if not _elem_weapon.has(el):
			_elem_weapon[el] = p


func _damage_symbol_of_weapon(wpath: String) -> SymbolData:
	var w = load(wpath)
	for sw in w.symbols:
		if sw != null and sw.symbol != null and String(sw.symbol.kind) == "damage":
			return sw.symbol
	return null


func _wpath_base(wpath: String) -> String:
	return String(wpath).get_file().get_basename()


func _set_selected_weapons(paths: Array) -> void:
	var arr: Array[String] = []
	for p in paths:
		arr.append(String(p))
	_duel.selected_loadout = arr
	_duel._build_pool(_duel.selected_loadout)


func _set_selected_charms(paths: Array) -> void:
	var arr: Array[String] = []
	for p in paths:
		arr.append(String(p))
	_duel.selected_charms = arr
	_duel.run_relics.clear()
	_duel.deprived_level = 0
	_duel._apply_charms()
	if _duel.charm_effects != null:
		_duel.charm_effects.reset_room()


func _make_hand(syms: Array, elems: Array, sources: Array) -> Dictionary:
	_duel.frozen_cols.clear()
	_duel.lock_cols.clear()
	_duel.confused_cols.clear()
	_duel.pending_attune = false
	for r in range(3):
		var sitem = syms[r]
		_duel.grid[r][0] = sitem if sitem is Resource else load(String(sitem))
		_duel.grid_elem[r][0] = String(elems[r])
		_duel.reel_system._set_grid_src(r, 0, String(sources[r]))
	_duel.enemy_element = "none"
	_duel.enemy_intent = {"data": null, "type": "attack", "value": 0}
	_duel.enemy_status = {}
	_duel.enemy_status_pending.clear()
	_duel._pattern_enemy_atk_mult = 1.0
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	acc["counts"] = _duel.combat._phase_symbols(acc)
	return acc


func _cross_hand_and_setup(wid: String) -> Array:
	var pair: Array = CROSS_PAIRS[wid]
	var w1 := String(_elem_weapon[pair[0]])
	var w2 := String(_elem_weapon[pair[1]])
	_set_selected_weapons([w1, w2])
	_duel.current_room = null
	var s1 := _damage_symbol_of_weapon(w1)
	var s2 := _damage_symbol_of_weapon(w2)
	var s3 := _damage_symbol_of_weapon(w1)
	var sources := [_wpath_base(w1), _wpath_base(w2), _wpath_base(w1)]
	var elems := [String(pair[0]), String(pair[1]), String(pair[0])]
	return [s1, s2, s3, elems, sources, w1, w2]


func _test_active_roster_and_retirement() -> void:
	var ps = _duel._pattern_system
	var active_ids: Array[String] = []
	for p in ps.all_patterns():
		if bool(p.get("archived")) or String(p.track) == "retired":
			continue
		active_ids.append(String(p.id))
	active_ids.sort()
	var want := EXPECTED_ACTIVE.duplicate()
	want.sort()
	_check(active_ids == want, "活跃牌谱精确等于 20 条目标清单（实测 %d 条：%s）" % [active_ids.size(), str(active_ids)])
	_check(EXPECTED_ACTIVE.size() == 20, "活跃牌谱规模常量 20（6 同系+6 跨元素+3 通用技能+5 烂牌）")

	# 退役精确清单：16 个活跃 SIG + 9 个 T04–T12 + W07/W09（另余烬签名本已退役）。
	var sig16 := [
		"sig_absolute_zero.tres", "sig_cinder_cleaver.tres", "sig_eclipse.tres",
		"sig_exec_axe.tres", "sig_fire_sword.tres", "sig_flame_staff.tres",
		"sig_frozen_spear.tres", "sig_glacier.tres", "sig_holy_sword.tres",
		"sig_ice_gun.tres", "sig_ice_staff.tres", "sig_inferno.tres",
		"sig_night_scythe.tres", "sig_plague_reaper.tres", "sig_sunforged.tres",
		"sig_venom_queen.tres",
	]
	var retired_ok := true
	for fn in sig16:
		var sp = load("res://resources/patterns/" + String(fn))
		if sp == null or String(sp.track) != "retired":
			retired_ok = false
	_check(retired_ok and sig16.size() == 16, "全部 16 个单武器签名 SIG 均为 track=retired（.tres 保留未删）")
	for i in range(4, 13):
		var tid := "T%02d" % i
		var tp = ps.get_pattern(tid)
		if tp == null or String(tp.track) != "retired":
			retired_ok = false
	for wid in ["W07", "W09"]:
		var wp = ps.get_pattern(wid)
		if wp == null or String(wp.track) != "retired":
			retired_ok = false
	_check(retired_ok, "T04–T12（9 条）与 W07/W09（2 条）均为 track=retired")

	# 全元素+全武器解锁输入下 unlocked_patterns 也绝不出现退役/签名 id。
	var all_paths: Array = []
	for k in _elem_weapon.keys():
		all_paths.append(String(_elem_weapon[k]))
	var unlocked_all: Array = ps.unlocked_patterns(all_paths, _duel._pattern_tag_of)
	var leak := false
	for p in unlocked_all:
		if String(p.track) == "retired" or String(p.track) == "signature" or String(p.id).begins_with("SIG"):
			leak = true
	_check(not leak, "全元素构筑下 unlocked_patterns 0 条 SIG / 0 条退役牌谱泄漏")

	# 牌谱面板目录（ComboCatalog.build_rows）无退役/SIG 行；全标签解锁时 unlocked 行恰为 20。
	var rows: Array = ComboCat.build_rows(ps, all_paths, _duel._pattern_tag_of, {})
	var unlocked_rows := 0
	var retired_in_rows := false
	for r in rows:
		var rid := String(r["id"])
		if not rid.begins_with("G0"):
			if bool(r.get("unlocked", false)):
				unlocked_rows += 1
			if rid.begins_with("SIG") or rid in ["W07", "W09"] or (rid.begins_with("T") and int(rid.substr(1)) >= 4):
				retired_in_rows = true
	_check(not retired_in_rows and unlocked_rows == 20,
		"牌谱面板目录不含任何 SIG/退役行，且六元素齐备时 unlocked 行 = 20（实测 %d）" % unlocked_rows)


func _test_w01_w06_simplified() -> void:
	var w_elems := {"W01": "fire", "W02": "ice", "W03": "poison", "W04": "light", "W05": "dark", "W06": "none"}
	for wid in ["W01", "W02", "W03", "W04", "W05", "W06"]:
		var p = _duel._pattern_system.get_pattern(wid)
		var rule: Dictionary = p.match_rule
		var clean_keys: bool = not rule.has("min_distinct_sources") and not rule.has("same_symbol_min") \
			and not rule.has("same_symbol_cross_source") and int(p.same_symbol_min) == 0
		var conds: Array = rule.get("all", [])
		var has_sym_cond := false
		for c in conds:
			if (c as Dictionary).has("sym"):
				has_sym_cond = true
		_check(clean_keys and not has_sym_cond and conds.size() == 3 and int(p.unlock_count) == 1,
			"%s 规则已去多来源/同符号/指定符号门槛且 count=1（ssm=%d）" % [wid, int(p.same_symbol_min)])

		var el := String(w_elems[wid])
		var wp := String(_elem_weapon[el])
		# 单同系武器即可解锁（非双武器专属）
		_set_selected_weapons([wp])
		var un: Array = _duel._pattern_system.unlocked_patterns([wp], _duel._pattern_tag_of)
		var has_self := false
		for u in un:
			if String(u.id) == wid:
				has_self = true
		_check(has_self, "%s 单把 %s 系武器即可解锁" % [wid, el])

		# 同一来源单武器的 2 张伤害 + 任意武器牌（甚至第 3 张也非伤害）→ 纯规则命中
		var dsym := _damage_symbol_of_weapon(wp)
		var nonsym := _non_damage_symbol()
		var same_src_cards := [
			MATCHER.card_meta(_duel, dsym, el, _wpath_base(wp)),
			MATCHER.card_meta(_duel, dsym, el, _wpath_base(wp)),
			MATCHER.card_meta(_duel, nonsym, "none", _wpath_base(wp)),
		]
		_check(MATCHER.solve_rule(same_src_cards, rule),
			"%s 单武器同源 2 张伤害牌 + 1 非伤害武器牌命中（不强制两把武器）" % wid)
		# 仅 1 张本系伤害牌则不命中
		var one_dmg := [
			MATCHER.card_meta(_duel, dsym, el, _wpath_base(wp)),
			MATCHER.card_meta(_duel, nonsym, "none", _wpath_base(wp)),
			MATCHER.card_meta(_duel, nonsym, "none", _wpath_base(wp)),
		]
		_check(not MATCHER.solve_rule(one_dmg, rule), "%s 只有 1 张本系伤害时不命中" % wid)

		# 实机单武器 2 格同系伤害 + 任意第 3 格 → pattern_weapon 命中该 W
		var hand := _make_hand([dsym, dsym, dsym], [el, el, el], [_wpath_base(wp), _wpath_base(wp), _wpath_base(wp)])
		_duel.enemy_status = {}
		_duel.combat._apply_patterns(hand)
		_check(String(hand.get("pattern_equipment", "")) == wid and String(hand.get("pattern_signature", "")) == "",
			"%s 单武器三格实机命中 pattern_equipment=%s（签名 %s）" % [
				wid, String(hand.get("pattern_equipment", "")), String(hand.get("pattern_signature", ""))])


func _non_damage_symbol() -> SymbolData:
	return load("res://resources/symbols/iron_wall.tres")


func _test_cross_unlock_and_effects() -> void:
	_set_selected_charms([])
	var tag_cb := Callable(_duel, "_pattern_tag_of")
	for wid in CROSS_IDS:
		var p = _duel._pattern_system.get_pattern(wid)
		var pair: Array = CROSS_PAIRS[wid]
		_check(p != null and String(p.track) == "weapon_attack" and int(p.priority) == 15
			and int(p.unlock_count) == 1 and (p.unlock_tags as Array) == ["element:" + String(pair[0]), "element:" + String(pair[1])],
			"%s 结构参数：track=weapon_attack / priority=15 / 双元素 tags count=1" % wid)

		# 解锁正反例：只带一种元素 + 无属性武器时不解锁；两种元素各一把时解锁。
		var wa := String(_elem_weapon[pair[0]])
		var wb := String(_elem_weapon[pair[1]])
		var neutral := String(_elem_weapon.get("none", "res://resources/weapon_templates/iron_sword.tres"))
		_check(not bool(p.unlocked([wa, neutral], tag_cb)) and bool(p.unlocked([wa, wb], tag_cb)),
			"%s 双元素标签解锁：单元素+无属性不解锁，双元素各一解锁" % wid)
		var rows: Array = ComboCat.build_rows(_duel._pattern_system, [wa, wb], tag_cb, {})
		var row_un := false
		for r in rows:
			if String(r["id"]) == wid and bool(r["unlocked"]):
				row_un = true
		_check(row_un, "%s 构筑预览 ComboCatalog 显示已解锁可见" % wid)

		# 精华标签通道：精华 .tres 携带 element 字段，经 _pattern_tag_of 满足对应 element 标签。
		var ess_el := String(pair[1])
		var ess_path := "res://resources/consumables/%s_essence.tres" % (ess_el if ess_el != "ice" else "ice")
		if ResourceLoader.exists(ess_path):
			_check(bool(p.unlocked([wa, ess_path], tag_cb)),
				"%s 本房精华元素（%s essence 提供 element:%s 标签）可满足解锁" % [wid, ess_el, ess_el])

		# 真实结算效果逐一核对（每次无护符干扰）。
		_set_selected_charms([])
		_duel.debuffs.reset()
		_duel.player_frost = 0
		_duel.player_status = {}
		_duel.room_element_mult = {}

		if wid == "W08":
			var setup: Array = _cross_hand_and_setup(wid)
			var acc: Dictionary = _make_hand(setup.slice(0, 3), setup[3], setup[4])
			var bf := float((acc["dmg_bucket_by_elem"] as Dictionary).get("fire", 0.0))
			var bi := float((acc["dmg_bucket_by_elem"] as Dictionary).get("ice", 0.0))
			var p0 := float(acc["pierce"])
			_duel.combat._apply_patterns(acc)
			_check(String(acc.get("pattern_equipment", "")) == "W08"
				and absf((float(acc["pierce"]) - p0) - (bf + bi) * 0.2) < 0.01
				and int(acc.get("pattern_status", {}).get("burn", 0)) == 1
				and int(acc.get("pattern_status", {}).get("frost", 0)) == 1,
				"W08 冰火二重：命中（压过同系）＋火冰 20%% 转穿透＋燃烧/霜冻各 +1（移入 %.2f）" % (float(acc["pierce"]) - p0))
		elif wid == "W10":
			# 无毒保底 12 穿透
			var s0: Array = _cross_hand_and_setup(wid)
			var a0: Dictionary = _make_hand(s0.slice(0, 3), s0[3], s0[4])
			_duel.enemy_status = {}
			var pz0 := float(a0["pierce"])
			_duel.combat._apply_patterns(a0)
			_check(String(a0.get("pattern_equipment", "")) == "W10" and absf((float(a0["pierce"]) - pz0) - 12.0) < 0.01
				and int(a0.get("pattern_status", {}).get("burn", 0)) == 1,
				"W10 爆燃毒爆：无毒时保底 12 穿透爆裂＋灼烧 +1")
			# 有 6 层毒：按当前 6 层毒伤 50% 爆裂，不消层
			var s6: Array = _cross_hand_and_setup(wid)
			var a6: Dictionary = _make_hand(s6.slice(0, 3), s6[3], s6[4])
			_duel.enemy_status = {"poison": 6}
			_duel.enemy_status_pending.clear()
			var base := float(_duel.status_system.status_base("poison"))
			var em: float = ElementCounter.multiplier("poison", "none")
			var boost := 1.0 if int(_duel.deprived_level) >= 1 else float(_duel.charm_status_boost)
			var want6 := float(6) * base * em * boost * 0.5
			var pz6 := float(a6["pierce"])
			_duel.combat._apply_patterns(a6)
			_check(absf((float(a6["pierce"]) - pz6) - want6) < 0.05 and int(_duel.enemy_status.get("poison", 0)) == 6,
				"W10 当前 6 层毒按毒伤 50%% 爆裂穿透（%.2f）且不消层（余 %d）" % [
					float(a6["pierce"]) - pz6, int(_duel.enemy_status.get("poison", 0))])
		elif wid == "W11":
			var s: Array = _cross_hand_and_setup(wid)
			var acc: Dictionary = _make_hand(s.slice(0, 3), s[3], s[4])
			_duel.enemy_armor = 40
			var bi := float((acc["dmg_bucket_by_elem"] as Dictionary).get("ice", 0.0))
			var bd := float((acc["dmg_bucket_by_elem"] as Dictionary).get("dark", 0.0))
			var p0 := float(acc["pierce"])
			_duel.combat._apply_patterns(acc)
			_check(String(acc.get("pattern_equipment", "")) == "W11" and int(_duel.enemy_armor) == 25
				and absf((float(acc["pierce"]) - p0) - (bi + bd) * 0.25) < 0.01,
				"W11 冻蚀碎甲：削甲 15（40→%d）＋冰暗伤害 25%% 转穿透（%.2f）" % [
					int(_duel.enemy_armor), float(acc["pierce"]) - p0])
		elif wid == "W12":
			# 正常治疗 + 穿透转换
			var s: Array = _cross_hand_and_setup(wid)
			var acc: Dictionary = _make_hand(s.slice(0, 3), s[3], s[4])
			_duel.player_hp_max = 100
			_duel.player_hp = 50
			var ld := float((acc["dmg_by_elem"] as Dictionary).get("light", 0.0))
			var dd := float((acc["dmg_by_elem"] as Dictionary).get("dark", 0.0))
			var bl := float((acc["dmg_bucket_by_elem"] as Dictionary).get("light", 0.0))
			var bd2 := float((acc["dmg_bucket_by_elem"] as Dictionary).get("dark", 0.0))
			var p0 := float(acc["pierce"])
			var hp0 := int(_duel.player_hp)
			_duel.combat._apply_patterns(acc)
			var want_heal := mini(12, int(round((ld + dd) * 0.1)))
			_check(String(acc.get("pattern_equipment", "")) == "W12"
				and absf((float(acc["pierce"]) - p0) - (bl + bd2) * 0.3) < 0.01
				and want_heal > 0 and int(_duel.player_hp) - hp0 == want_heal,
				"W12 日月蚀：光暗 30%% 转穿透＋本轮光暗伤害 10%% 回血（回复 %d，上限 12）" % (int(_duel.player_hp) - hp0))

			# 满血溢出 → 走 on_heal_overflow 联动 redemption_heart（溢愈圣光转盾/光伤）
			_set_selected_charms(["res://resources/charms/redemption_heart.tres"])
			_check(bool(_duel.charm_effects.has_trigger("redemption_heart")), "前置：redemption_heart 已激活")
			var s2: Array = _cross_hand_and_setup(wid)
			var a2: Dictionary = _make_hand(s2.slice(0, 3), s2[3], s2[4])
			_duel.player_hp_max = 100
			_duel.player_hp = 100
			_duel.player_shield = 0
			_duel.enemy_hp_max = 10000
			_duel.enemy_hp = 10000
			_duel.enemy_armor = 0
			_duel.game_state = _duel.FlowState.PLAYING
			_duel.combat._apply_patterns(a2)
			_check(int(_duel.player_hp) == 100 and (int(_duel.player_shield) > 0 or int(_duel.enemy_hp) < 10000),
				"W12 满血治疗溢出经 on_heal_overflow 触发 redemption_heart（溢愈圣光：盾 %d / 敌损 %d）" % [
					int(_duel.player_shield), 10000 - int(_duel.enemy_hp)])
			_set_selected_charms([])
		elif wid == "W13":
			# 三种玩家负面形态逐一验证：霜 / 毒 / 可净化减益
			var modes := ["frost", "poison", "debuff"]
			for m in modes:
				var s: Array = _cross_hand_and_setup(wid)
				var acc: Dictionary = _make_hand(s.slice(0, 3), s[3], s[4])
				_duel.player_frost = 0
				_duel.player_status = {}
				_duel.debuffs.reset()
				if m == "frost":
					_duel.player_frost = 2
				elif m == "poison":
					_duel.player_status = {"poison": 3}
				else:
					_duel.debuffs.apply(_duel, "corrode", 3, 1)
				var deb_before: int = _duel.debuffs.active.size()
				_duel.enemy_status = {}
				var l0 := float((acc["dmg_by_elem"] as Dictionary).get("light", 0.0))
				var f0 := float((acc["dmg_by_elem"] as Dictionary).get("fire", 0.0))
				var d0 := float(acc["dmg"])
				_duel.combat._apply_patterns(acc)
				var pur_ok := false
				if m == "frost":
					pur_ok = int(_duel.player_frost) == 1
				elif m == "poison":
					pur_ok = int(_duel.player_status.get("poison", 0)) == 2
				else:
					pur_ok = _duel.debuffs.active.size() == deb_before - 1
				_check(String(acc.get("pattern_equipment", "")) == "W13" and pur_ok
					and int(acc.get("pattern_status", {}).get("burn", 0)) == 2
					and absf((float(acc["dmg"]) - d0) - (l0 + f0) * 0.15) < 0.05,
					"W13 烈阳净灼（%s 模式）：净化 1 层＋灼烧 +2＋光火伤害 +15%% 全部生效" % m)
		elif wid == "W14":
			var s: Array = _cross_hand_and_setup(wid)
			var acc: Dictionary = _make_hand(s.slice(0, 3), s[3], s[4])
			_duel.enemy_status = {}
			var po := float((acc["dmg_by_elem"] as Dictionary).get("poison", 0.0))
			var ic := float((acc["dmg_by_elem"] as Dictionary).get("ice", 0.0))
			var d0 := float(acc["dmg"])
			_duel.combat._apply_patterns(acc)
			_check(String(acc.get("pattern_equipment", "")) == "W14"
				and int(acc.get("pattern_status", {}).get("poison", 0)) == 2
				and int(acc.get("pattern_status", {}).get("frost", 0)) == 1
				and absf((float(acc["dmg"]) - d0) - (po + ic) * 0.15) < 0.05,
				"W14 迟滞剧毒：中毒 +2＋霜冻 +1＋毒冰伤害 +15%%（+%d）" % int(round(float(acc["dmg"]) - d0)))

	# 清理结算测试残留
	_duel.enemy_status = {}
	_duel.player_frost = 0
	_duel.player_status = {}
	_duel.debuffs.reset()
	_duel.room_element_mult = {}


func _test_cinder_heart_hook_all_six() -> void:
	for i in range(CROSS_IDS.size()):
		var wid := String(CROSS_IDS[i])
		_set_selected_charms(["res://resources/charms/cinder_heart.tres"])
		var setup: Array = _cross_hand_and_setup(wid)
		var acc: Dictionary = _make_hand(setup.slice(0, 3), setup[3], setup[4])
		# 在 _settle_hand 之后注入灼烧/毒，确保若 cinder 引爆只能来自 _apply_patterns 内的 on_pattern_triggered 回调。
		_duel.enemy_status = {"burn": 4, "poison": 4}
		_duel.enemy_status_pending.clear()
		_duel.enemy_hp_max = 100000
		_duel.enemy_hp = 100000
		_duel.enemy_armor = 0
		_duel.game_state = _duel.FlowState.PLAYING
		_duel.turn_count = 500 + i
		_duel.charm_effects.set("_cinder_fired_turn", -999)
		_duel.combat._apply_patterns(acc)
		_check(String(acc.get("pattern_equipment", "")) == wid
			and int(_duel.charm_effects.get("_cinder_fired_turn")) != -999,
			"%s 命中时正常回调 charm_effects.on_pattern_triggered（cinder_heart 牌谱触发引爆生效）" % wid)
	_set_selected_charms([])
	_duel.enemy_status = {}


func _test_zero_global_rng() -> void:
	# 先把所需手牌与 acc 模板准备好（构造阶段可在窗口外），窗口内只跑匹配/解锁/预览/牌谱效果纯函数。
	_set_selected_charms([])
	var setups := {}
	for wid in CROSS_IDS:
		setups[wid] = _cross_hand_and_setup(wid)
	_set_selected_weapons([_elem_weapon["fire"], _elem_weapon["ice"], _elem_weapon["dark"], _elem_weapon["light"], _elem_weapon["poison"]])
	var loadout: Array = _duel.selected_loadout.duplicate()
	var tag_cb := Callable(_duel, "_pattern_tag_of")
	var w_pool: Array = []
	for p in _duel._pattern_system.unlocked_patterns(loadout, tag_cb):
		if String(p.track) == "weapon_attack":
			w_pool.append(p)
	var sample_cards: Array = []
	for wid in CROSS_IDS:
		var s: Array = setups[wid]
		var hand: Array = []
		for r in range(3):
			hand.append(MATCHER.card_meta(_duel, s[r], String(s[3][r]), String(s[4][r])))
		sample_cards.append(hand)

	seed(20261229)
	var expect: Array = []
	for i in range(12):
		expect.append(randi())

	seed(20261229)
	for p in _duel._pattern_system.all_patterns():
		p.unlocked(loadout, tag_cb)
	_duel._pattern_system.unlocked_patterns(loadout, tag_cb)
	ComboCat.build_rows(_duel._pattern_system, loadout, tag_cb, {})
	for cards in sample_cards:
		MATCHER.match_rules(cards, w_pool)
		for p in w_pool:
			MATCHER.solve_rule(cards, p.match_rule)
	# 6 对效果结算函数本身（纯 acc/确定性状态写回，无 RNG）
	for wid in CROSS_IDS:
		var p = _duel._pattern_system.get_pattern(wid)
		var base_acc: Dictionary = _duel.combat._new_acc()
		base_acc["dmg"] = 120.0
		base_acc["dmg_by_elem"] = {"light": 40.0, "dark": 40.0, "fire": 40.0, "ice": 40.0, "poison": 40.0}
		base_acc["dmg_bucket_by_elem"] = {"light": 40.0, "dark": 40.0, "fire": 40.0, "ice": 40.0, "poison": 40.0}
		_duel.player_hp_max = 100
		_duel.player_hp = 100
		_duel.charm_effects.set("_cinder_fired_turn", -999)
		PEFFECTS.apply(base_acc, p, {"ctrl": _duel})

	var got: Array = []
	for i in range(12):
		got.append(randi())
	_check(got == expect, "全部解锁查询 / 匹配 / 目录预览 / 6 对效果执行前后全局 randi 序列逐位不变")
