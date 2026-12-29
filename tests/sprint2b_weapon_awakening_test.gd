extends Node

# Sprint 2B：横向铸式下线 + R1~R4 武器觉醒与视觉进化契约测试。
# 运行：Godot --headless --fixed-fps 60 --path . res://tests/sprint2b_weapon_awakening_test.tscn
# 必须在隔离 APPDATA / TEMP 下运行；所有战斗对账使用同种子 A/B 真实 evaluate()。

const AW = preload("res://scripts/systems/weapon_awakening.gd")
const SG = preload("res://scripts/systems/weapon_slot_growth.gd")
const MatchLib = preload("res://scripts/battle/pattern_matcher.gd")

const W_DIR := "res://resources/weapon_templates/"
const IRON := "res://resources/weapon_templates/iron_sword.tres"
const FIRE_S := "res://resources/weapon_templates/fire_sword.tres"

var _checks := 0
var _fails := 0
var _duel = null
var _weapons30: Array = []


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
	_duel.reel_system._timer.stop()
	_duel.game_state = _duel.FlowState.PLAYING
	_index_weapons()

	_test_roster_30()
	_test_forge_offline_and_legacy()
	_test_r2_forge_and_inheritance()
	await _test_r3_awakenings_live()
	await _test_r4_godforge()
	_test_act_floor_and_banners()
	await _test_fix1_regressions()
	await _test_visuals_and_zero_rng()

	_duel.selected_charms.clear()
	_duel.enemy_status = {}
	print("---")
	print("S2BWA|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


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


func _find_weapon(el: String, rar: String = "") -> String:
	for p in _weapons30:
		var w = load(p)
		if String(w.element) == el and (rar == "" or String(w.rarity) == rar):
			return String(p)
	return String(_weapons30[0])


func _dmg_sym(wpath: String) -> SymbolData:
	var w = load(wpath)
	for sw in w.symbols:
		if sw != null and sw.symbol != null and String(sw.symbol.kind) == "damage":
			return sw.symbol
	return load("res://resources/symbols/iron_slash.tres")


func _any_non_damage_sym() -> SymbolData:
	return load("res://resources/symbols/iron_wall.tres")


func _reset_battle_state() -> void:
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
	if _duel.debuffs != null:
		_duel.debuffs.reset()
	_duel.mastery.enabled = true


# A/B 同种子真实 evaluate：先跑未选觉醒基线（或指定 baseline_r 熟练），再重置同状态跑觉醒版。
func _run_ab(wpath: String, aw_id: String, grid_syms: Array, grid_elems: Array, grid_srcs: Array,
		pre: Dictionary = {}, extra_w: String = "") -> Dictionary:
	var wa = _duel._weapon_awakening
	var m = _duel.mastery
	# A：基线（R3 熟练但不选觉醒）
	wa.reset_run()
	_duel.mastery.reset_run()
	_duel.mastery.mastery[wpath] = 7
	_duel.weapon_slots.reset_run()
	_set_loadout_two(wpath, extra_w)
	_apply_grid(grid_syms, grid_elems, grid_srcs)
	_apply_pre(pre)
	seed(20261230)
	await _duel.combat.evaluate()
	var base := _snapshot_result()

	# B：同熟练选觉醒
	wa.reset_run()
	_duel.mastery.reset_run()
	_duel.mastery.mastery[wpath] = 7
	_duel.weapon_slots.reset_run()
	_set_loadout_two(wpath, extra_w)
	# 选择写在 _build_pool 之前或之后均可（choose 内会刷新一次池）
	m.owed_awaken.clear()
	var ok_pick: bool = wa.choose(wpath, aw_id)
	_apply_grid(grid_syms, grid_elems, grid_srcs)
	_apply_pre(pre)
	seed(20261230)
	await _duel.combat.evaluate()
	var exp := _snapshot_result()
	return {"ok_pick": ok_pick, "base": base, "exp": exp, "aw": aw_id, "path": wpath}


func _set_loadout_two(w1: String, w2: String = "") -> void:
	var arr: Array[String] = [w1]
	if w2 != "" and w2 != w1:
		arr.append(w2)
	_duel.selected_loadout = arr
	_duel._build_pool(_duel.selected_loadout)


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
		"hp_loss": 1000000 - int(_duel.enemy_hp),
		"armor_now": int(_duel.enemy_armor),
		"enemy_status": _duel.enemy_status.duplicate(true),
		"player_hp": int(_duel.player_hp),
		"player_shield": int(_duel.player_shield),
		"total_damage": int(acc.get("total_damage", 0)),
		"dmg": float(acc.get("dmg", 0.0)),
		"pierce": float(acc.get("pierce", 0.0)),
		"pops": pops,
		"acc_pierce": float(acc.get("pierce", 0.0)),
		"triggers": _duel._weapon_awakening.last_turn_triggers.duplicate(),
		"debuff_n": deb_n,
		"has_corrode": has_corr,
	}


func _wid(p: String) -> String:
	return String(p).get_file().get_basename()


func _test_roster_30() -> void:
	var wa = _duel._weapon_awakening
	_check(_weapons30.size() == 30, "正式非归档武器 30/30（实测 %d）" % _weapons30.size())
	var left_ids := {}
	var elem_right_ids := {}
	var sig_right_ids := {}
	var bad: Array[String] = []
	var all_aw_ids := {}
	for p in _weapons30:
		var wd = load(p)
		var l: Dictionary = wa.left_card(String(p))
		var r: Dictionary = wa.right_card(String(p))
		var expected_l_id: String = String(AW.ARCH_CARDS.get(int(wd.archetype), {})["id"]) if AW.ARCH_CARDS.has(int(wd.archetype)) else ""
		if String(l.get("id", "")) != expected_l_id:
			bad.append(String(p) + ":left")
		var rar := String(wd.rarity)
		if rar == "rare" or rar == "epic":
			var wid := String(p).get_file().get_basename()
			if not AW.SIG_CARDS.has(wid) or String(r.get("id", "")) != String(AW.SIG_CARDS[wid]["id"]):
				bad.append(String(p) + ":right_sig")
			sig_right_ids[String(r.get("id", ""))] = true
		else:
			if String(r.get("id", "")) != String(AW.ELEM_CARDS.get(String(wd.element), {})["id"]):
				bad.append(String(p) + ":right_elem")
			elem_right_ids[String(r.get("id", ""))] = true
		left_ids[String(l["id"])] = true
		all_aw_ids[String(l["id"])] = true
		all_aw_ids[String(r["id"])] = true
		_check(bool(String(p).ends_with(".tres")), "正式路径合法 %s" % String(p).get_file())
	_check(bad.is_empty(), "30 把武器左/右卡按原型/稀有度/元素精确匹配（异常 %s）" % str(bad))
	_check(left_ids.size() == 4 and elem_right_ids.size() == 6 and sig_right_ids.size() == 12,
		"左卡原型 4 / 元素右卡 6 / Rare-Epic 专属右卡 12（实测 %d/%d/%d）" % [
			left_ids.size(), elem_right_ids.size(), sig_right_ids.size()])
	_check(all_aw_ids.size() == 22, "全觉醒定义共 22 个不同觉醒 id（实测 %d）" % all_aw_ids.size())


func _test_forge_offline_and_legacy() -> void:
	var fs = _duel._forge_styles
	var legacy_paths := [W_DIR + "fire_sword.tres", W_DIR + "battle_axe.tres", W_DIR + "ice_staff.tres"]
	var ok_all := true
	for p in legacy_paths:
		if fs.is_supported(String(p)) or String(fs.selected_id(String(p))) != "" \
				or fs.power_bonus(String(p)) != 0 or not is_zero_approx(float(fs.hit_delta(String(p)))) \
				or not is_zero_approx(float(fs.weight_delta(String(p), "x"))) or fs.pierce_at(String(p)) != 3 \
				or fs.status_bonus(String(p)) != 0 or String(fs.describe(String(p))) != "" \
				or fs.set_style(String(p), "x"):
			ok_all = false
	_check(ok_all and fs.preview_map().is_empty(), "ForgeStyleSystem 所有查询/修正/写入方法全部退化为退役默认")
	var orig_fs = _duel.meta.get("forge_styles")
	var sample_old := {W_DIR + "fire_sword.tres": "lie_ren", "legacy_extra": "keep_me"}
	_duel.meta["forge_styles"] = sample_old.duplicate(true)
	fs._ensure_meta()
	var preserved: Dictionary = _duel.meta["forge_styles"]
	_check(preserved.get("res://resources/weapon_templates/fire_sword.tres") == "lie_ren"
		and preserved.get("legacy_extra") == "keep_me" and fs.selected_id(W_DIR + "fire_sword.tres") == "",
		"老档 meta.forge_styles 字段原样保留不丢失、selected_id 恒空不生效")
	_duel.meta["forge_styles"] = orig_fs if orig_fs is Dictionary else {}

	# 整备详情页不渲染铸式按钮与区块
	var lo = _duel.hud.loadout_screen
	_duel.selected_loadout.clear()
	_duel.selected_loadout.append(FIRE_S)
	lo._enter_workbench("weapon")
	lo._show_detail("weapon", FIRE_S)
	lo._refresh_workbench()
	var txt := ""
	for c in lo.detail_vbox.get_children():
		if c is Label:
			txt += String((c as Label).text) + "\n"
	var std_nodes = lo.find_children("ForgeStdBtn", "Button", true, false)
	var var_nodes = lo.find_children("ForgeVarBtn", "Button", true, false)
	_check(lo.forge_std_btn == null and lo.forge_var_btn == null and std_nodes.is_empty()
		and var_nodes.is_empty() and not txt.contains("横向铸式"),
		"整备武器详情不再渲染 ForgeStdBtn/ForgeVarBtn/横向铸式（btn 变量均 null）")
	lo.hide_screen()


func _test_r2_forge_and_inheritance() -> void:
	_duel.weapon_slots.reset_run()
	_duel.mastery.reset_run()
	var w1 := IRON
	var w2 := _find_weapon("fire")
	if w2 == w1:
		w2 = _weapons30[2]
	_duel.selected_loadout.clear()
	_duel.selected_loadout.append(w1)
	_duel._build_pool(_duel.selected_loadout)
	var bp1 := float(load(w1).base_power)
	var step1 := SG.forge_step_for(bp1)
	_duel.weapon_slots.choose(0, "forge")
	_check(int(_duel.weapon_power(w1)) == int(bp1) + step1 and step1 >= 4,
		"R2 锋铸按 base_power +25%% 向上取整保底+4：%.0f → %d（step=%d）" % [bp1, int(_duel.weapon_power(w1)), step1])
	# 换装到同槽另一把武器：按新武器 base_power 重新折算并继承次数
	_duel.selected_loadout[0] = w2
	_duel._build_pool(_duel.selected_loadout)
	var bp2 := float(load(w2).base_power)
	var step2 := SG.forge_step_for(bp2)
	_check(int(_duel.weapon_power(w2)) == int(bp2) + step2 and not _duel.selected_loadout.has(w1),
		"锋铸槽位继承：换装后按新武器 base_power=%.0f 折算（+%d）" % [bp2, step2])

	# 调律 +2
	var tune_target: Dictionary = _duel.mastery.tune_target(w2)
	var sym_p := String(tune_target.get("sym", ""))
	_check(sym_p != "", "调律存在可增格目标符号")
	if sym_p != "":
		_duel.mastery.imprints[w2] = {"forge": 0, "tune": {}, "calibrate": 0, "tyrant": 0}
		var im: Dictionary = _duel.mastery.imprints[w2]
		im["tune"][sym_p] = int(im["tune"].get(sym_p, 0)) + _duel.mastery.TUNE_STEP
		_check(int(_duel.mastery.tune_bonus(w2, sym_p)) == 2 and int(_duel.mastery.TUNE_STEP) == 2,
			"R2 调律目标符号权重 +2（实测 +%d）" % int(_duel.mastery.tune_bonus(w2, sym_p)))

	# 校准 +8% 命中 + 非三连单格暴击 +10%
	_duel.weapon_slots.reset_run()
	_duel.weapon_slots.choose(0, "calibrate")
	var h_base := float(load(w2).hit_rate)
	var h_now := float(_duel.weapon_hit(w2))
	var wid2 := _wid(w2)
	_check(absf(h_now - minf(1.0, h_base + 0.08)) < 0.001
		and absf(float(_duel.mastery.single_crit_bonus_for_source(wid2)) - 0.10) < 0.001,
		"校准命中 +8%% 且非三连单格暴击 +10%%（hit %.2f→%.3f）" % [h_base, h_now])

	# 暴虐 +0.50 与 reel_system 暴击表同源
	_duel.weapon_slots.reset_run()
	_duel.weapon_slots.choose(0, "tyrant")
	_duel._build_pool(_duel.selected_loadout)
	var crit_mult_w := float(load(w2).crit_mult)
	_check(absf(float(_duel.mastery.crit_bonus(w2)) - 0.50) < 0.001,
		"暴虐三连暴击倍率 +0.50（crit_bonus=%.2f）" % float(_duel.mastery.crit_bonus(w2)))


# ---------------- R3 全 22 项真实 evaluate A/B 对账 ----------------

func _base_hand(wpath: String) -> Dictionary:
	var wid := _wid(wpath)
	var ds := _dmg_sym(wpath)
	return {"syms": [ds, ds, ds], "els": _els3(String(load(wpath).element)), "srcs": [wid, wid, wid]}


func _check_aw_fire(wpath: String, aid: String, r: Dictionary, extra_ok: bool, label: String) -> void:
	_check(bool(r["ok_pick"]) and r["base"].get("triggers", []).has(aid) == false
		and r["exp"].get("triggers", []).has(aid) and extra_ok,
		"R3 %s（%s）真实 evaluate 触发且结算符合（triggers=%s）" % [label, aid, str(r["exp"].get("triggers", []))])


func _test_r3_awakenings_live() -> void:
	var wa = _duel._weapon_awakening
	# —— 1) 四原型左卡 ——
	# 连影：恰好 2 个本武器攻击格 + 第 3 格其它来源护盾 → 2 连 1.4×
	var w_light := _find_weapon("", "common")
	for wp in _weapons30:
		if int(load(wp).archetype) == 0:
			w_light = wp
			break
	var nonatk := _any_non_damage_sym()
	var wl_ds := _dmg_sym(w_light)
	var r_pair: Dictionary = await _run_ab(w_light, "arch_shadow_pair",
		[wl_ds, wl_ds, nonatk], _els3(String(load(w_light).element)),
		[_wid(w_light), _wid(w_light), "iron_sword"])
	_check_aw_fire(w_light, "arch_shadow_pair", r_pair,
		int(r_pair["exp"]["hp_loss"]) > int(r_pair["base"]["hp_loss"]), "左卡 LIGHT 连影 2连增伤")

	# 借势：MEDIUM 本武器 + 副手，本回合有护盾（借护盾符号或给前态？用含护盾符号来源触发 acc["shield"]）
	var w_med := ""
	for wp in _weapons30:
		if int(load(wp).archetype) == 1:
			w_med = wp
			break
	if w_med == "":
		w_med = _weapons30[0]
	# 用第三格放一个护盾符号来源为 offhand（元素任意），先直接测 acc shield 条件：用 A/B 中 evaluate 护盾（找一把带护盾符号武器太绕——利用 player shield 由 _phase_defense 结算，提前用一把 shield 符号在 grid 第3格来源 offhand）
	var sh_sym := _find_shield_symbol()
	var w_off := _off_weapon(w_med)
	if sh_sym != null and w_off != "":
		var r_fu: Dictionary = await _run_ab(w_med, "arch_follow_up",
			[_dmg_sym(w_med), sh_sym, sh_sym], [String(load(w_med).element), "none", "none"],
			[_wid(w_med), _wid(w_off), _wid(w_off)], {}, w_off)
		_check_aw_fire(w_med, "arch_follow_up", r_fu,
			int(r_fu["exp"]["total_damage"]) > int(r_fu["base"]["total_damage"]), "左卡 MEDIUM 借势追击")

	# 破城：2 个本武器攻击格 + 1 非攻击，带护甲时先验证 2连破甲（对比无觉醒 A 组不清甲/少清甲或 armor 变化）且无甲增伤
	var w_heavy := ""
	for wp in _weapons30:
		if int(load(wp).archetype) == 2:
			w_heavy = wp
			break
	var wh_ds := _dmg_sym(w_heavy)
	var r_sg: Dictionary = await _run_ab(w_heavy, "arch_siege_break",
		[wh_ds, wh_ds, nonatk], ["none", "none", "none"],
		[_wid(w_heavy), _wid(w_heavy), "iron_sword"], {"enemy_armor": 0})
	_check_aw_fire(w_heavy, "arch_siege_break", r_sg,
		int(r_sg["exp"]["total_damage"]) > int(r_sg["base"]["total_damage"]), "左卡 HEAVY 破城无甲 +30%")

	# 破城 2连破甲专项：构造一把原本无 triple_pierce 或普通攻击符 2 格来自该武器 → 检查 enemy_armor 被清/额外削减
	# 用真实 _phase_counter 路径对比 need：直接验证 choose 后 reel_system 的 _item_pierce_at 对该武器 = 2 且 pierce_map true
	wa.reset_run()
	_duel.mastery.mastery[w_heavy] = 7
	wa.choose(w_heavy, "arch_siege_break")
	_duel._build_pool(_duel.selected_loadout)
	var sk_check := ""
	var wd_h = load(w_heavy)
	for sw in wd_h.symbols:
		if sw != null and sw.symbol != null and String(sw.symbol.kind) == "damage":
			sk_check = String(sw.symbol.resource_path) + "|" + _wid(w_heavy)
			break
	_check(sk_check != "" and int(_duel._item_pierce_at.get(sk_check, 0)) == 2
		and bool(_duel._item_pierce_map.get(sk_check, false)),
		"破城觉醒后本武器破甲连数映射 pierce_at=2 且 pierce 标记开启（无需旧铸式）")

	# 涌流：MAGIC 3 格本武器攻击 → 无 DoT 时挂 1 层异常（中毒/霜冻/灼烧之一增加）
	var w_magic := ""
	for wp in _weapons30:
		if int(load(wp).archetype) == 3:
			w_magic = wp
			break
	var r_surge: Dictionary = await _run_ab(w_magic, "arch_arcane_surge", _base_hand(w_magic)["syms"],
		_base_hand(w_magic)["els"], _base_hand(w_magic)["srcs"])
	var st_before: int = _status_sum(r_surge["base"]["enemy_status"])
	var st_after: int = _status_sum(r_surge["exp"]["enemy_status"])
	_check_aw_fire(w_magic, "arch_arcane_surge", r_surge, st_after > st_before,
		"左卡 MAGIC 涌流 3 连追加异常挂层（%d→%d）" % [st_before, st_after])

	# —— 2) 6 元素右卡（统一用 3 张本武器攻击符命中，另按机制给 pre 状态/血量）——
	var elem_cases := {
		"fire": {"aid": "elem_ember_flare", "pre": {"burn": 5}, "kind": "hp_more"},
		"ice": {"aid": "elem_frost_chime", "pre": {"frost": 4}, "kind": "frost_more"},
		"poison": {"aid": "elem_rot_spread", "pre": {"poison": 5}, "kind": "poison_more_and_pierce"},
		"light": {"aid": "elem_holy_aegis", "pre": {}, "kind": "shield"},
		"dark": {"aid": "elem_shadow_cull", "pre": {"enemy_hp": 100000}, "kind": "hp_more"},
		"none": {"aid": "elem_tempered_edge", "pre": {"enemy_armor": 100000}, "kind": "armor_cut"},
	}
	for el in ["fire", "ice", "poison", "light", "dark", "none"]:
		var we := _elem_common_weapon(String(el))
		# 保证 light/dark 元素在测试里用元素武器（_find_weapon 找不到回退第0把时跳过防御——30把覆盖所有元素）
		var ec: Dictionary = elem_cases[el]
		var h: Dictionary = _base_hand(we)
		if String(el) == "none":
			var nds := _any_non_damage_sym()
			h["syms"] = [h["syms"][0], h["syms"][0], nds]
			h["srcs"] = [_wid(we), _wid(we), "iron_sword"]
		var r_el: Dictionary = await _run_ab(we, String(ec["aid"]), h["syms"], h["els"], h["srcs"], ec["pre"])
		var ok_extra := false
		match String(ec["kind"]):
			"hp_more":
				ok_extra = int(r_el["exp"]["total_damage"]) > int(r_el["base"]["total_damage"])
			"frost_more":
				var f0 := int(r_el["base"]["enemy_status"].get("frost", 0))
				var f1 := int(r_el["exp"]["enemy_status"].get("frost", 0))
				ok_extra = f1 > f0 or int(r_el["exp"]["total_damage"]) > int(r_el["base"]["total_damage"])
			"poison_more_and_pierce":
				ok_extra = int(r_el["exp"]["enemy_status"].get("poison", 0)) >= int(r_el["base"]["enemy_status"].get("poison", 0))
			"shield":
				ok_extra = int(r_el["exp"]["player_shield"]) > int(r_el["base"]["player_shield"])
			"armor_cut":
				# 穿透绕过 10 万护甲直击 HP，真实 HP 损失提升 + 削甲转化共同成立
				ok_extra = int(r_el["exp"]["hp_loss"]) > int(r_el["base"]["hp_loss"])
		_check_aw_fire(we, String(ec["aid"]), r_el, ok_extra, "右卡元素 %s" % el)

	# —— 3) 12 把 Rare / Epic 专属招牌觉醒 ——
	# fire_sword 火伤 +25% + 命中灼烧+1
	var h_fs: Dictionary = _base_hand(W_DIR + "fire_sword.tres")
	var r_fs: Dictionary = await _run_ab(W_DIR + "fire_sword.tres", "sig_fire_sword", h_fs["syms"], h_fs["els"], h_fs["srcs"])
	_check_aw_fire(W_DIR + "fire_sword.tres", "sig_fire_sword", r_fs,
		int(r_fs["exp"]["enemy_status"].get("burn", 0)) > int(r_fs["base"]["enemy_status"].get("burn", 0)),
		"专属 fire_sword 烈焰裁刃火伤+灼烧")

	# inferno_axe 削10甲+灼烧×4穿透
	var h_ia: Dictionary = _base_hand(W_DIR + "inferno_axe.tres")
	var r_ia: Dictionary = await _run_ab(W_DIR + "inferno_axe.tres", "sig_inferno_axe", h_ia["syms"], h_ia["els"], h_ia["srcs"], {"enemy_armor": 100000, "burn": 6})
	_check_aw_fire(W_DIR + "inferno_axe.tres", "sig_inferno_axe", r_ia,
		int(r_ia["exp"]["hp_loss"]) > int(r_ia["base"]["hp_loss"]),
		"专属 inferno_axe 炼狱裂甲削甲+穿透")

	# ice_gun 35%转穿透 + 霜>0 加伤
	var h_ig: Dictionary = _base_hand(W_DIR + "ice_gun.tres")
	var r_ig: Dictionary = await _run_ab(W_DIR + "ice_gun.tres", "sig_ice_gun", h_ig["syms"], h_ig["els"], h_ig["srcs"], {"frost": 3})
	_check_aw_fire(W_DIR + "ice_gun.tres", "sig_ice_gun", r_ig,
		int(r_ig["exp"]["total_damage"]) > int(r_ig["base"]["total_damage"]), "专属 ice_gun 极寒穿刺")

	# ice_staff 挂霜+1 + 霜≥4 敌攻×0.85
	var h_is: Dictionary = _base_hand(W_DIR + "ice_staff.tres")
	var r_is: Dictionary = await _run_ab(W_DIR + "ice_staff.tres", "sig_ice_staff", h_is["syms"], h_is["els"], h_is["srcs"], {"frost": 4})
	_check_aw_fire(W_DIR + "ice_staff.tres", "sig_ice_staff", r_is,
		int(r_is["exp"]["enemy_status"].get("frost", 0)) > int(r_is["base"]["enemy_status"].get("frost", 0)),
		"专属 ice_staff 霜晶共鸣挂霜+减攻")

	# holy_sword 齐射穿透 + 净化 debuff
	var h_hs: Dictionary = _base_hand(W_DIR + "holy_sword.tres")
	var r_hs: Dictionary = await _run_ab(W_DIR + "holy_sword.tres", "sig_holy_sword", h_hs["syms"], h_hs["els"], h_hs["srcs"], {"debuff": "corrode"})
	var deb_base := int(r_hs["base"].get("debuff_n", -1))
	var deb_exp := int(r_hs["exp"].get("debuff_n", -1))
	var r_hs_deb_ok: bool = int(r_hs["exp"]["total_damage"]) > int(r_hs["base"]["total_damage"]) \
		and deb_exp < deb_base and not bool(r_hs["exp"].get("has_corrode", true))
	_check_aw_fire(W_DIR + "holy_sword.tres", "sig_holy_sword", r_hs, r_hs_deb_ok,
		"专属 holy_sword 圣辉裁决穿透齐射并真实净化 corrode（减益层 %d → %d，残留 corrode=%s）" % [
			deb_base, deb_exp, str(r_hs["exp"].get("has_corrode"))])

	# plague_reaper 毒爆不消层（无毒时保底 8；有毒时按 40% 且不扣当前毒层）
	var h_pr: Dictionary = _base_hand(W_DIR + "plague_reaper.tres")
	var r_pr: Dictionary = await _run_ab(W_DIR + "plague_reaper.tres", "sig_plague_reaper", h_pr["syms"], h_pr["els"], h_pr["srcs"], {"poison": 4})
	var p_base_pr := int(r_pr["base"]["enemy_status"].get("poison", 0))
	var p_exp_pr := int(r_pr["exp"]["enemy_status"].get("poison", 0))
	_check_aw_fire(W_DIR + "plague_reaper.tres", "sig_plague_reaper", r_pr,
		int(r_pr["exp"]["total_damage"]) > int(r_pr["base"]["total_damage"]) and p_exp_pr == p_base_pr,
		"专属 plague_reaper 瘟疫收割毒爆不消层")

	# night_scythe HP<50% 加伤+45%转穿透
	var h_ns: Dictionary = _base_hand(W_DIR + "night_scythe.tres")
	var r_ns: Dictionary = await _run_ab(W_DIR + "night_scythe.tres", "sig_night_scythe", h_ns["syms"], h_ns["els"], h_ns["srcs"], {"enemy_hp": 100000})
	_check_aw_fire(W_DIR + "night_scythe.tres", "sig_night_scythe", r_ns,
		int(r_ns["exp"]["total_damage"]) > int(r_ns["base"]["total_damage"]), "专属 night_scythe 夜幕收割处决")

	# flame_staff 废铁/未命中余震（2 格 trash + 1 格本武器火伤 → 额外穿透与 2 灼烧）
	var w_trash := _trash_symbol_path()
	var ff := _dmg_sym(W_DIR + "flame_staff.tres")
	var r_fl: Dictionary = await _run_ab(W_DIR + "flame_staff.tres", "sig_flame_staff",
		[ff, load(w_trash), load(w_trash)], ["fire", "none", "none"], ["flame_staff", "flame_staff", "flame_staff"])
	_check_aw_fire(W_DIR + "flame_staff.tres", "sig_flame_staff", r_fl,
		int(r_fl["exp"]["total_damage"]) > int(r_fl["base"]["total_damage"]),
		"专属 flame_staff 焚世余震废铁穿透余震")

	# absolute_zero 命中叠2霜（本身命中带霜时≥5 触发穿透/减攻）
	var h_az: Dictionary = _base_hand(W_DIR + "absolute_zero.tres")
	var r_az: Dictionary = await _run_ab(W_DIR + "absolute_zero.tres", "sig_absolute_zero", h_az["syms"], h_az["els"], h_az["srcs"], {"frost": 4})
	_check_aw_fire(W_DIR + "absolute_zero.tres", "sig_absolute_zero", r_az,
		int(r_az["exp"]["enemy_status"].get("frost", 0)) > int(r_az["base"]["enemy_status"].get("frost", 0)),
		"专属 absolute_zero 零度领域叠霜与穿透")

	# venom_queen 挂2毒+60%毒爆不消层
	var h_vq: Dictionary = _base_hand(W_DIR + "venom_queen.tres")
	var r_vq: Dictionary = await _run_ab(W_DIR + "venom_queen.tres", "sig_venom_queen", h_vq["syms"], h_vq["els"], h_vq["srcs"], {"poison": 5})
	var p_vq_b := int(r_vq["base"]["enemy_status"].get("poison", 0))
	var p_vq_e := int(r_vq["exp"]["enemy_status"].get("poison", 0))
	_check_aw_fire(W_DIR + "venom_queen.tres", "sig_venom_queen", r_vq,
		p_vq_e > p_vq_b and int(r_vq["exp"]["total_damage"]) > int(r_vq["base"]["total_damage"]),
		"专属 venom_queen 毒后降临毒层增加+毒爆穿透")

	# sunforged_blade 50%穿透齐射+回5HP（满血溢出测 redemption 或无 redemption 回 5HP）
	var h_sb: Dictionary = _base_hand(W_DIR + "sunforged_blade.tres")
	var r_sb: Dictionary = await _run_ab(W_DIR + "sunforged_blade.tres", "sig_sunforged_blade", h_sb["syms"], h_sb["els"], h_sb["srcs"], {"player_hp": 50})
	_check_aw_fire(W_DIR + "sunforged_blade.tres", "sig_sunforged_blade", r_sb,
		int(r_sb["exp"]["player_hp"]) > int(r_sb["base"]["player_hp"]) and int(r_sb["exp"]["total_damage"]) > int(r_sb["base"]["total_damage"]),
		"专属 sunforged_blade 日铸圣光齐射+回血")

	# sunforged 满血溢出联动 redemption_heart（另起满血场景）
	_duel.selected_charms.clear()
	_duel.selected_charms.append("res://resources/charms/redemption_heart.tres")
	_duel._apply_charms()
	_duel.charm_effects.reset_room()
	wa.reset_run()
	_duel.mastery.reset_run()
	var sb_path := W_DIR + "sunforged_blade.tres"
	_duel.mastery.mastery[sb_path] = 7
	wa.choose(sb_path, "sig_sunforged_blade")
	_set_loadout_two(sb_path)
	_apply_grid(h_sb["syms"], h_sb["els"], h_sb["srcs"])
	_apply_pre({})
	_duel.player_hp_max = 100
	_duel.player_hp = 100
	_duel.player_shield = 0
	_duel.enemy_hp = 1000000
	seed(20261230)
	await _duel.combat.evaluate()
	_check(int(_duel.player_hp) == 100 and int(_duel.player_shield) > 0 and _duel.charm_effects.has_trigger("redemption_heart"),
		"sunforged 满血溢出治疗经 on_heal_overflow 触发 redemption_heart（盾 %d）" % int(_duel.player_shield))
	_duel.selected_charms.clear()
	_duel._apply_charms()

	# eclipse_blade 削10甲+HP<60%伤害+50%转穿透
	var h_ec: Dictionary = _base_hand(W_DIR + "eclipse_blade.tres")
	var r_ec: Dictionary = await _run_ab(W_DIR + "eclipse_blade.tres", "sig_eclipse_blade", h_ec["syms"], h_ec["els"], h_ec["srcs"], {"enemy_armor": 100000, "enemy_hp": 100000})
	_check_aw_fire(W_DIR + "eclipse_blade.tres", "sig_eclipse_blade", r_ec,
		int(r_ec["exp"]["hp_loss"]) > int(r_ec["base"]["hp_loss"]),
		"专属 eclipse_blade 蚀日终焉削甲+处决穿透")

	# 精确削甲点数直调对账（隔离普通伤害破甲噪声：账本给固定 10 普通伤，转化前后差值核对削甲额）
	wa.reset_run()
	var w_axe := W_DIR + "inferno_axe.tres"
	_duel.selected_loadout.clear()
	_duel.selected_loadout.append(w_axe)
	_duel.enemy_armor = 100
	_apply_grid([_dmg_sym(w_axe), _dmg_sym(w_axe), _dmg_sym(w_axe)], ["fire", "fire", "fire"], [_wid(w_axe), _wid(w_axe), _wid(w_axe)])
	wa.chosen[w_axe] = "sig_inferno_axe"
	var unit_acc: Dictionary = _duel.combat._new_acc()
	unit_acc["dmg"] = 10.0
	unit_acc["_aw_src_elem"] = {_wid(w_axe): {"fire": 10.0}}
	wa.apply_turn(unit_acc)
	# inferno_axe R3 不转穿透（只追加穿透伤），削甲恰为 10 → 护甲 90
	_check(int(_duel.enemy_armor) == 90, "炼狱裂甲精确削甲 10 点（100 → %d，不被普攻吃甲干扰）" % int(_duel.enemy_armor))
	wa.reset_run()

	# R3 觉醒不抢 R2 槽位普通铭印名额 + owed_awaken 消耗校验
	wa.reset_run()
	_duel.mastery.reset_run()
	_duel.weapon_slots.reset_run()
	_duel.mastery.mastery[FIRE_S] = 7
	_duel.mastery.owed_awaken.append(FIRE_S)
	_set_loadout_two(FIRE_S)
	_check(wa.choose(FIRE_S, String(wa.right_card(FIRE_S)["id"])) and not wa.has_awakening("") \
		and _duel.mastery.owed_awaken.is_empty() and _duel.weapon_slots.total(0) == 0,
		"R3 选择绑定武器路径并清 owed_awaken，不占 R2 槽位普通铭印预算（slot_total=0）")


func _test_r4_godforge() -> void:
	var wa = _duel._weapon_awakening
	# 达 12 熟练自动激活（不弹窗、无 R4 owed）；测试有甲 +20% 转穿透与 R3 强化档位
	var we := _find_weapon("dark")
	wa.reset_run()
	_duel.mastery.reset_run()
	_duel.weapon_slots.reset_run()
	_duel.mastery.mastery[we] = 12
	_check(wa.is_r4(we) and _duel.mastery.r_level(we) == 4 and _duel.mastery.owed_awaken.is_empty(),
		"R4 达 12 熟练自动激活、无弹窗欠选队列")
	# 选 R3 右卡后验证 is_r4 强化比例 helper
	wa.choose(we, String(wa.right_card(we)["id"]))
	_check(absf(AW.r_ratio(0.40, true) - 0.50) < 0.0001 and AW.r_flat(2, true) == 3,
		"R4 强化档位：比例类 ×1.25（40%→50%）与固定层数 +1（2→3）")

	# 同种子 A/B：R4（已选觉醒） vs R3（同觉醒未达 R4）在有护甲下的穿透转化对比
	var h: Dictionary = _base_hand(we)
	# 有甲：R4 应比 R3 多 20% 转穿透——直接验证结算后敌人 HP 损失占比或桶转换：跑两次比较同状态下总穿透伤害
	wa.reset_run()
	_duel.mastery.reset_run()
	_duel.mastery.mastery[we] = 7
	wa.choose(we, String(wa.right_card(we)["id"]))
	_set_loadout_two(we)
	_apply_grid(h["syms"], h["els"], h["srcs"])
	_apply_pre({"enemy_armor": 5000})
	seed(20261230)
	await _duel.combat.evaluate()
	var acc_r3: Dictionary = _duel.last_settlement_acc
	var r3_pierce_part := int(acc_r3.get("total_damage", 0))

	_duel.mastery.mastery[we] = 12
	_set_loadout_two(we)
	_apply_grid(h["syms"], h["els"], h["srcs"])
	_apply_pre({"enemy_armor": 5000})
	seed(20261230)
	await _duel.combat.evaluate()
	var acc_r4: Dictionary = _duel.last_settlement_acc
	# R4 比 R3 更强（且日志含神铸/触发 R3 强化），护甲未被击穿时总伤相同也不应更弱——这里用超大护甲差直接看普通伤穿透后进 HP 的量不可读，用总伤害+护盾外净收益校验触发记录
	_check(wa.fire_count("R4_GODFORGE") >= 1 and int(acc_r4.get("total_damage", 0)) >= int(r3_pierce_part),
		"R4 神铸自动进入 evaluate 结算并触发（R3总伤 %d → R4总伤 %d）" % [r3_pierce_part, int(acc_r4.get("total_damage", 0))])

	# R4 无甲 +20% 直接增伤（无 R3 觉醒纯 R4 也生效）
	wa.reset_run()
	_duel.mastery.reset_run()
	_duel.mastery.mastery[we] = 12
	_set_loadout_two(we)
	_apply_grid(h["syms"], h["els"], h["srcs"])
	_apply_pre({"enemy_armor": 0})
	_duel.mastery.mastery[we] = 0
	seed(20261230)
	await _duel.combat.evaluate()
	var no_r4_dmg := int(_duel.enemy_hp_max) - int(_duel.enemy_hp)

	_duel.mastery.mastery[we] = 12
	_apply_grid(h["syms"], h["els"], h["srcs"])
	_apply_pre({"enemy_armor": 0})
	seed(20261230)
	await _duel.combat.evaluate()
	var r4_dmg := int(_duel.enemy_hp_max) - int(_duel.enemy_hp)
	_check(r4_dmg > no_r4_dmg and _duel.last_settlement_acc["pending_enemy_pops"].size() >= 0,
		"R4 无甲目标本武器直接伤害 +20%%（无 R3 觉醒亦生效：%d → %d）" % [no_r4_dmg, r4_dmg])


func _test_act_floor_and_banners() -> void:
	_duel.mastery.reset_run()
	_duel.weapon_slots.reset_run()
	var w_a = _weapons30[0]
	var w_b = _weapons30[1]
	# ACT1=0
	_duel.mastery.ensure_act_floor(w_a, 1)
	_check(int(_duel.mastery.mastery.get(w_a, 0)) == 0 and int(_duel.mastery.r_level(w_a)) == 1,
		"ACT1 起步熟练 0（R1）")
	# ACT2=3 且槽位未消耗 R2 → 入 owed
	_duel.selected_loadout.clear()
	_duel.selected_loadout.append(w_a)
	_duel.mastery.ensure_act_floor(w_a, 2)
	_check(int(_duel.mastery.mastery[w_a]) == 3 and int(_duel.mastery.r_level(w_a)) == 2
		and _duel.mastery.owed.has(w_a),
		"ACT2 起步熟练 3（R2），空槽未消耗 R2 精锻时入 owed 提供一次选择")
	# 幂等：重复调用不重复入 owed、不抬熟练
	_duel.mastery.ensure_act_floor(w_a, 2)
	_check(_duel.mastery.owed.count(w_a) == 1 and int(_duel.mastery.mastery[w_a]) == 3,
		"ensure_act_floor 幂等（owed 不重复、熟练只抬不降）")
	# 槽位已消耗 R2 → 继承不重复入 owed
	_duel.mastery.owed.clear()
	_duel.mastery.mastery.erase(w_b)
	_duel.selected_loadout[0] = w_b
	_duel.weapon_slots.choose(0, "forge")
	_duel.mastery.ensure_act_floor(w_b, 2)
	_check(int(_duel.mastery.mastery[w_b]) == 3 and not _duel.mastery.owed.has(w_b),
		"槽位已消耗过 R2 精锻时直接继承，不重复入 owed")
	# ACT3=5
	var w_c = _weapons30[2]
	_duel.mastery.ensure_act_floor(w_c, 3)
	_check(int(_duel.mastery.mastery[w_c]) == 5 and int(_duel.mastery.r_level(w_c)) == 2,
		"ACT3 起步熟练 5（距 R3 仅差 2 熟练）")

	# 归档武器不生效
	var arch_p := ""
	for p in ResourceScan.scan_paths(W_DIR):
		if load(String(p)).get("archived") == true:
			arch_p = String(p)
			break
	if arch_p != "":
		_duel.mastery.ensure_act_floor(arch_p, 3)
		_check(int(_duel.mastery.mastery.get(arch_p, 0)) == 0, "归档武器 ensure_act_floor 不生效")

	# 跨 R2 / R3 / R4 横幅事件序列
	_duel.mastery.reset_run()
	_duel.mastery.banner_events.clear()
	_duel.mastery.grant_points(w_a, 3, "测试")
	_duel.mastery.grant_points(w_a, 4, "测试")
	_duel.mastery.grant_points(w_a, 5, "测试")
	var be: Array = _duel.mastery.banner_events
	var joined := "\n".join(be)
	_check(joined.contains("精锻就绪") and joined.contains("R2") and joined.contains("觉醒就绪")
		and joined.contains("R3") and joined.contains("神铸达成") and joined.contains("R4"),
		"跨 R2/R3/R4 均推送升级横幅文案入队（实测 %d 条）" % be.size())
	_duel.mastery.reset_run()


func _test_fix1_regressions() -> void:
	var wa = _duel._weapon_awakening
	var m = _duel.mastery
	# ① elem_frost_chime / sig_ice_staff 在 0 命中（3 格全废铁）时不挂霜、不触发 fired
	var ice_common := ""
	for p in _weapons30:
		var wd = load(p)
		if String(wd.element) == "ice" and (String(wd.rarity) == "common" or String(wd.rarity) == "uncommon"):
			ice_common = String(p)
			break
	var wt := _trash_symbol_path()
	for pair in [[ice_common, "elem_frost_chime"], [W_DIR + "ice_staff.tres", "sig_ice_staff"]]:
		var wp := String(pair[0])
		var aid := String(pair[1])
		var wid := _wid(wp)
		var r0: Dictionary = await _run_ab(wp, aid,
			[load(wt), load(wt), load(wt)], ["ice", "ice", "ice"], [wid, wid, wid], {"frost": 4})
		var f_b := int(r0["base"]["enemy_status"].get("frost", 0))
		var f_e := int(r0["exp"]["enemy_status"].get("frost", 0))
		_check(not ice_common.is_empty() and bool(r0["ok_pick"])
			and not r0["exp"]["triggers"].has(aid) and not r0["base"]["triggers"].has(aid) and f_e == f_b,
			"fix1 ① %s 0 命中（全废铁）不挂霜不触发（frost %d→%d，triggers=%s）" % [
				aid, f_b, f_e, str(r0["exp"]["triggers"])])

	# ② 纯 R4（无 R3 觉醒）打无甲敌人：直接伤害精确 +20%（而非 +25%）
	var we := _find_weapon("dark")
	var h := _base_hand(we)
	wa.reset_run()
	m.reset_run()
	_duel.weapon_slots.reset_run()
	m.mastery[we] = 0
	_set_loadout_two(we)
	_apply_grid(h["syms"], h["els"], h["srcs"])
	_apply_pre({"enemy_armor": 0})
	seed(20261230)
	await _duel.combat.evaluate()
	var base_d := float(_duel.last_settlement_acc.get("dmg", 0.0))
	var base_total := int(_duel.last_settlement_acc.get("total_damage", 0))

	wa.reset_run()
	m.reset_run()
	_duel.weapon_slots.reset_run()
	m.mastery[we] = 12
	_set_loadout_two(we)
	_apply_grid(h["syms"], h["els"], h["srcs"])
	_apply_pre({"enemy_armor": 0})
	seed(20261230)
	await _duel.combat.evaluate()
	var r4_d := float(_duel.last_settlement_acc.get("dmg", 0.0))
	var r4_total := int(_duel.last_settlement_acc.get("total_damage", 0))
	var src_map: Dictionary = ((_duel.last_settlement_acc.get("_aw_src_elem", {}) as Dictionary).get(_wid(we), {}) as Dictionary)
	var src_sum := 0.0
	for sk in src_map.keys():
		src_sum += float(src_map[sk])
	var delta := r4_d - base_d
	_check(base_d > 0.0 and src_sum > 0.0 and absf(delta - 0.20 * src_sum) < 0.01
		and absf(delta - 0.20 * src_sum) < absf(delta - 0.25 * src_sum)
		and r4_total > base_total and wa.chosen_id(we) == "",
		"fix1 ② 纯 R4 无甲精确 +20%% 本武器基础份额增伤（acc.dmg %.2f→%.2f，Δ=%.2f，src_sum=%.2f，期望 0.2*src_sum=%.2f，total %d→%d）" % [
			base_d, r4_d, delta, src_sum, 0.20 * src_sum, base_total, r4_total])

	# ③ ensure_act_floor：入仓未入槽不入 owed；入空槽入一次；选完 tune 绝不重发
	m.reset_run()
	_duel.weapon_slots.reset_run()
	var wf: String = String(_weapons30[5])
	var others: Array[String] = [String(_weapons30[0]), String(_weapons30[1])]
	_duel.selected_loadout = others
	_duel._build_pool(_duel.selected_loadout)
	m.ensure_act_floor(wf, 2)
	_check(int(m.mastery.get(wf, 0)) == 3 and not m.owed.has(wf) and m.owed.is_empty(),
		"fix1 ③ 入仓未入槽 ACT2 ensure_act_floor 只抬熟练 3 不入 owed（owed=%d）" % m.owed.size())
	_duel.selected_loadout[0] = wf
	_duel._build_pool(_duel.selected_loadout)
	m.ensure_act_floor(wf, 2)
	_check(int(m.mastery.get(wf, 0)) == 3 and m.owed.count(wf) == 1,
		"fix1 ③ 装入空槽后按目标槽状态补入 owed 恰 1 次（实测 %d）" % m.owed.count(wf))
	var tgt: Dictionary = m.tune_target(wf)
	var sym_p := String(tgt.get("sym", ""))
	if sym_p == "":
		for sw in load(wf).symbols:
			if sw != null and sw.symbol != null:
				sym_p = String(sw.symbol.resource_path)
				break
	var chose_t: bool = m.choose(wf, "tune", sym_p)
	m.owed.clear()
	m.ensure_act_floor(wf, 2)
	m.ensure_act_floor(wf, 3)
	# 再抹掉 _floor_r2_checked 标记单独压测 _tune_count 判据本身
	m._floor_r2_checked.erase(wf)
	m.ensure_act_floor(wf, 2)
	m.ensure_act_floor(wf, 3)
	_check(chose_t and m._tune_count(wf) > 0 and not m.owed.has(wf) and int(m.mastery.get(wf, 0)) == 5,
		"fix1 ③ 选完 tune 后重调 ensure_act_floor(2/3) 绝不重发 owed（tune=%d，owed=%d，熟练=%d）" % [
			m._tune_count(wf), m.owed.count(wf), int(m.mastery.get(wf, 0))])
	m.reset_run()
	_duel.weapon_slots.reset_run()


func _test_visuals_and_zero_rng() -> void:
	# 底栏武器卡 R 角标 + 边框色 + tooltip
	_duel.mastery.reset_run()
	var w1 := W_DIR + "iron_sword.tres"
	_duel.selected_loadout.clear()
	_duel.selected_loadout.append(w1)
	_duel.mastery.mastery[w1] = 12
	_duel._weapon_awakening.reset_run()
	_duel._weapon_awakening.chosen[w1] = "arch_siege_break" if _wid(w1) == "" else String(_duel._weapon_awakening.right_card(w1)["id"])
	_duel.hud.panel_view.refresh_gear_icons()
	var hud_panel = _duel.hud.panel_view
	var found_card: Control = null
	if hud_panel != null and hud_panel.weapons_row != null:
		for c in hud_panel.weapons_row.get_children():
			if String(c.name).begins_with("WCard_") and not String(c.name).ends_with("empty"):
				found_card = c
				break
	_check(found_card != null and int(found_card.get_meta("r_level", 0)) == 4,
		"底栏武器卡携带 R4 元数据（实测 r_level meta）")
	if found_card != null:
		var ov = found_card.get_node_or_null("ROverlay")
		var badge = ov.get_node_or_null("RLevelBadge") if ov != null else null
		var border = ov.get_node_or_null("RBorder") if ov != null else null
		_check(badge != null and String(badge.text) == "R4" and border != null
			and border.border_color.is_equal_approx(Color(1.0, 0.84, 0.24, 1.0)),
			"底栏 R4 角标文本与亮金边框颜色一致")
		_check(String(found_card.tooltip_text).contains("R4 神铸") and String(found_card.tooltip_text).contains("R3 觉醒"),
			"武器 tooltip 列出 R3 觉醒与 R4 神铸状态")

	# 触发短词跳字入 pending_enemy_pops（last_settlement_acc 在表现前快照保留）
	var pops_txt := ""
	for p in (_duel.last_settlement_acc.get("pending_enemy_pops", []) as Array):
		pops_txt += String((p as Dictionary).get("text", "")) + " "
	# 跑一次明确触发觉醒的回合确认短词入队
	_duel._weapon_awakening.reset_run()
	_duel.mastery.mastery[w1] = 7
	var aid := String(_duel._weapon_awakening.right_card(w1)["id"])
	_duel._weapon_awakening.choose(w1, aid)
	var ds := _dmg_sym(w1)
	_apply_grid([ds, ds, ds], ["none", "none", "none"], [_wid(w1), _wid(w1), _wid(w1)])
	_apply_pre({})
	seed(77)
	await _duel.combat.evaluate()
	var pop_str := ""
	for p in (_duel.last_settlement_acc.get("pending_enemy_pops", []) as Array):
		pop_str += String((p as Dictionary).get("text", "")) + " "
	_check(pop_str.contains("!"), "R3 触发短词跳字进入战斗 pending_enemy_pops（实测：%s）" % pop_str.strip_edges())

	# 全局 randi 序列零消耗：查询 / 排序 / 预览 / tooltip 前后逐位一致
	seed(31337)
	var seq_a: Array = []
	for i in range(12):
		seq_a.append(randi())
	seed(31337)
	for p in _weapons30:
		var wa = _duel._weapon_awakening
		wa.choices_for(String(p))
		wa.left_card(String(p))
		wa.right_card(String(p))
		wa.is_r4(String(p))
		wa.pierce_at_for(String(p))
		wa.tooltip_text(String(p))
		_duel.mastery.progress_text(String(p))
	_duel._forge_styles.preview_map()
	var seq_b: Array = []
	for i in range(12):
		seq_b.append(randi())
	_check(seq_a == seq_b, "觉醒查询/tooltip/R 查询与铸式空壳全程零全局 randi 消耗（序列逐位一致）")


func _status_sum(d: Dictionary) -> int:
	var n := 0
	for k in d.keys():
		n += int(d[k])
	return n


func _find_shield_symbol() -> SymbolData:
	for p in ResourceScan.scan_paths("res://resources/symbols/"):
		var s = load(String(p))
		if s != null and String(s.kind) == "shield":
			return s
	return null


func _off_weapon(wpath: String) -> String:
	for p in _weapons30:
		if String(p) != wpath:
			return String(p)
	return ""


func _trash_symbol_path() -> String:
	return "res://resources/symbols/miss.tres"


func _els3(e: String) -> Array:
	return [e, e, e]


func _elem_common_weapon(el: String) -> String:
	for p in _weapons30:
		var wd = load(p)
		var rar := String(wd.rarity)
		if String(wd.element) == el and (rar == "common" or rar == "uncommon"):
			return String(p)
	return String(_weapons30[0])
