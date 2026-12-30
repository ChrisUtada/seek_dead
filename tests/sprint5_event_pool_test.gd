extends Node

# Sprint 5 专属契约测试：事件池 14 → 24（6 类配额）、5 种新效果冻结/结算/幂等/边界禁用、
# 10 个新事件 prepare + 实机 apply + HUD 弹窗确认/取消/放弃链路、技能 19 软归档与 UnlockSystem/信物过滤、零全局 RNG。
# 运行：Godot --headless --fixed-fps 60 --path . res://tests/sprint5_event_pool_test.tscn

const EventDataScript = preload("res://scripts/events/event_data.gd")
const EventRuntimeScript = preload("res://scripts/events/event_runtime.gd")
const SG = preload("res://scripts/systems/weapon_slot_growth.gd")

const NEW_IDS: Array[String] = [
	"blood_mint", "vitality_spring", "anvil_forge", "wheelwright_craft",
	"tactical_alchemist", "cataclysm_flasks", "cursed_peddler", "skill_shrine",
	"circuit_overclock", "boss_sanctum",
]
const NEW_EFFECTS: Array[String] = [
	"slot_imprint", "circuit_upgrade", "reel_control_grant", "max_hp_bonus", "gold_grant",
]
const CONTROL_IDS: Array[String] = [
	"trash_reroll", "mercy", "slow_ramp", "first_slow",
	"pair_focus", "triple_tempo", "scrap_guard", "heavy_ward",
]

var _checks := 0
var _fails := 0
var _duel = null
var _rt = null


func _ready() -> void:
	get_tree().create_timer(900.0).timeout.connect(func() -> void:
		print("S5EVENT|RESULT FAIL (timeout guard)")
		get_tree().quit(2))
	_run()


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _new_rng(s: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = s
	return r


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
	_duel.presentation_skip = true
	_duel.combat.presentation_timing_enabled = false
	_duel.reel_system._timer.stop()
	_rt = EventRuntimeScript.new(_duel)

	_test_catalog_24_and_schema()
	_test_slot_imprint_e2e()
	_test_circuit_upgrade_e2e()
	_test_reel_control_grant_e2e()
	_test_hp_and_gold_e2e()
	_test_10_new_events_and_hud_flow()
	_test_skill_and_charm_filters()
	_test_zero_global_rng()

	_duel.reel_system._timer.stop()
	print("---")
	print("S5EVENT|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _base_state() -> void:
	_duel.gold = 500
	_duel.player_hp = 100
	_duel.player_hp_max = 100
	_duel.consumable_slots.clear()
	_duel.weapon_slots.reset_run()
	_duel.mastery.reset_run()
	_duel._reward_system.run_shield_next = 0


func _pick_two_nonarchived_weapons() -> Array[String]:
	var out: Array[String] = []
	for p in ResourceScan.scan_paths("res://resources/weapon_templates"):
		var w = load(String(p))
		if w != null and not bool(w.get("archived")) and float(w.get("crit_mult")) > 1.0:
			out.append(String(p))
			if out.size() >= 2:
				break
	return out


# ---------------------------------------------------------------------------
# 1) validate_catalog 24 项 / 6 类配额 / 16 效果 / 无 give/get + 新参数强校验
# ---------------------------------------------------------------------------
func _test_catalog_24_and_schema() -> void:
	EventDataScript.clear_catalog_cache()
	var cat: Array = EventDataScript.load_catalog()
	var verdict: Dictionary = EventDataScript.validate_catalog(cat)
	_check(cat.size() == 24 and bool(verdict.get("ok", false)) and (verdict["errors"] as Array).is_empty()
		and EventDataScript.catalog_errors().is_empty(),
		"validate_catalog 24 事件全过：零错误、零 push_error 目录缓存（实测 %d，errors=%s）" % [cat.size(), str(verdict.get("errors", []))])
	var quota_ok := true
	var cat_n := {"basic": 0, "symbol": 0, "equipment": 0, "consumable": 0, "circuit": 0, "boss": 0}
	var ids_ok := true
	var no_give_get := true
	for ev in cat:
		var c := String(ev.category)
		cat_n[c] = int(cat_n.get(c, 0)) + 1
		if not EventDataScript.EXPECTED_IDS.has(String(ev.id)):
			ids_ok = false
		if ev.options.size() != 2:
			ids_ok = false
		for o in ev.options:
			if o.has("give") or o.has("get"):
				no_give_get = false
			var p: Dictionary = o.get("params", {})
			if p.has("give") or p.has("get"):
				no_give_get = false
	for k in cat_n.keys():
		if int(cat_n[k]) != int(EventDataScript.CATEGORY_QUOTA[k]):
			quota_ok = false
	for new_id in NEW_IDS:
		if not EventDataScript.EXPECTED_IDS.has(new_id):
			ids_ok = false
	for eff in NEW_EFFECTS:
		if not EventDataScript.ALLOWED_EFFECTS.has(eff):
			ids_ok = false
	_check(quota_ok and ids_ok and EventDataScript.EXPECTED_COUNT == 24 and EventDataScript.ALLOWED_EFFECTS.size() == 16,
		"配额精确 basic4/symbol6/equipment5/consumable4/circuit3/boss2、10 新 ID 与 5 新效果齐备（counts=%s）" % str(cat_n))
	_check(no_give_get, "全部 48 个选项及 params 均无旧 give/get 键")

	var errs: Array[String] = []
	EventDataScript._validate_params("slot_imprint", {"imprint_id": "calibrate"}, "t0", errs)
	EventDataScript._validate_params("slot_imprint", {"imprint_id": "forge", "bad": 1}, "t1", errs)
	EventDataScript._validate_params("circuit_upgrade", {"amount": 1}, "t2", errs)
	EventDataScript._validate_params("max_hp_bonus", {"amount": 0}, "t3", errs)
	EventDataScript._validate_params("gold_grant", {"amount": -5}, "t4", errs)
	_check(errs.size() == 5, "5 种新效果非法 params（错误 imprint_id / 未知键 / 非正数）全部被强校验拒绝（捕获 %d/5）" % errs.size())


# ---------------------------------------------------------------------------
# 2) slot_imprint：forge/tyrant 生效、耗预算、幂等、换装继承、满预算禁用
# ---------------------------------------------------------------------------
func _test_slot_imprint_e2e() -> void:
	_base_state()
	var ws := _pick_two_nonarchived_weapons()
	_duel.selected_loadout.assign(ws)
	_duel._build_pool(_duel.selected_loadout)
	_duel.weapon_slots.reset_run()

	var p0 := String(ws[0])
	var bp0 := float(load(p0).base_power)
	var atk_before := int(_duel.weapon_power(p0))
	var inst: Dictionary = _rt.prepare("anvil_forge", 1, _new_rng(101))
	_check(bool(inst["selectable"][0]) and not (inst["target_candidates"][0] as Array).is_empty(),
		"anvil_forge option0 锋铸可选且槽位候选非空")
	var slot_f := int((inst["target_candidates"][0] as Array)[0])
	var r1: Dictionary = _rt.apply(inst, 0, {"slot": slot_f})
	var atk_after := int(_duel.weapon_power(p0))
	var step_expected := SG.forge_step_for(bp0)
	_check(bool(r1.get("ok", false)) and int(_duel.weapon_slots.total(slot_f)) == 1
		and atk_after == atk_before + step_expected,
		"slot_imprint forge 真实生效并消耗 1 槽位预算（锋铸 +25%% 保底+4 折算 atk %d→%d，step=%d）" % [atk_before, atk_after, step_expected])
	var r2: Dictionary = _rt.apply(inst, 0, {"slot": slot_f})
	_check(not bool(r2.get("ok", true)) and String(r2.get("reason", "")) == "already_settled"
		and int(_duel.weapon_slots.total(slot_f)) == 1,
		"slot_imprint 重复 apply 幂等拒绝（already_settled）不双发不加预算")

	# 换装继承：槽内换另一把武器后锋铸仍在槽位并折算
	var swap_w := ""
	for p in ResourceScan.scan_paths("res://resources/weapon_templates"):
		var wp := String(p)
		var wd = load(wp)
		if wd != null and not bool(wd.get("archived")) and wp != String(ws[0]) and wp != String(ws[1]):
			swap_w = wp
			break
	_duel.selected_loadout[slot_f] = swap_w
	_duel._build_pool(_duel.selected_loadout)
	_check(int(_duel.weapon_slots.total(slot_f)) == 1 and int(_duel.weapon_slots.forge_bonus(slot_f, float(load(swap_w).base_power))) > 0,
		"slot_imprint 槽位锋铸换装直接继承（总预算 %d 保留）" % int(_duel.weapon_slots.total(slot_f)))

	# tyrant 暴虐 +0.50
	_base_state()
	_duel.weapon_slots.reset_run()
	_duel.selected_loadout.assign(ws)
	_duel._build_pool(_duel.selected_loadout)
	var inst_t: Dictionary = _rt.prepare("anvil_forge", 1, _new_rng(102))
	var t_targets: Array = inst_t["target_candidates"][1]
	_check(bool(inst_t["selectable"][1]) and not t_targets.is_empty(), "anvil_forge option1 暴虐可选且槽位候选非空")
	if not t_targets.is_empty():
		var slot_t := int(t_targets[0])
		var cb_before := float(_duel.weapon_slots.crit_bonus(slot_t))
		var rt_ok: Dictionary = _rt.apply(inst_t, 1, {"slot": slot_t})
		var cb_after := float(_duel.weapon_slots.crit_bonus(slot_t))
		_check(bool(rt_ok.get("ok", false)) and absf(cb_after - cb_before - 0.50) < 0.0001
			and int(_duel.weapon_slots.total(slot_t)) == 1,
			"slot_imprint tyrant 三连暴倍 +0.50 生效（%.2f→%.2f）并耗 1 预算" % [cb_before, cb_after])

	# 满预算禁用并提示「精锻已达上限」，apply 不扣费
	_base_state()
	_duel.weapon_slots.reset_run()
	_duel.selected_loadout.assign(ws)
	for s in range(2):
		_duel.weapon_slots.choose(s, "forge")
		_duel.weapon_slots.choose(s, "forge")
	_duel.gold = 500
	var inst_full: Dictionary = _rt.prepare("anvil_forge", 1, _new_rng(103))
	var re_full: Dictionary = _rt.revalidate(inst_full)
	var reasons_f: Array = inst_full["disabled_reason"]
	_check(not bool(inst_full["selectable"][0]) and not bool(inst_full["selectable"][1])
		and String(reasons_f[0]).contains("精锻已达上限") and String(reasons_f[1]).contains("精锻已达上限")
		and not _rt.eligible(1, []).has("anvil_forge") and bool(re_full.is_empty()) == false,
		"两槽满预算时 slot_imprint 两选项均禁用并提示「精锻已达上限」且事件不入 eligible")
	var r_dis: Dictionary = _rt.apply(inst_full, 0, {"slot": 0})
	_check(not bool(r_dis.get("ok", true)) and int(_duel.gold) == 500, "禁用选项 apply 拒绝且不扣金币（gold=500）")


# ---------------------------------------------------------------------------
# 3) circuit_upgrade：Lv1→Lv2 原地升阶、幂等、无 Lv1 禁用、已 Lv2 不入候选
# ---------------------------------------------------------------------------
func _test_circuit_upgrade_e2e() -> void:
	_base_state()
	var cs = _duel.circuit_system
	cs.reset_run()
	cs.reset_lv_for_test()
	var keys: Array = CircuitSystem.DEFINITIONS.keys()
	keys.sort()
	var c0 := String(keys[0])
	var c1 := String(keys[1])
	cs.acquire(c0)
	cs.equip(c0)
	_duel.gold = 500
	var inst: Dictionary = _rt.prepare("circuit_overclock", 2, _new_rng(201))
	var tgts: Array = inst["target_candidates"][0]
	_check(bool(inst["selectable"][0]) and tgts.size() == 1 and String(tgts[0]) == c0,
		"circuit_upgrade 只列出已装备 Lv1 回路作为目标（targets=%s）" % str(tgts))
	var inv_n: int = int(cs.inventory.size())
	var r1: Dictionary = _rt.apply(inst, 0, {"replace_id": c0})
	_check(bool(r1.get("ok", false)) and cs.lv_of(c0) == 2 and cs.inventory.size() == inv_n
		and cs.equipped.has(c0) and cs.equipped.size() == 1,
		"circuit_upgrade 原地 Lv1→Lv2 升阶生效且不扩容装备/inventory（lv=%d）" % int(cs.lv_of(c0)))
	var r2: Dictionary = _rt.apply(inst, 1, {"replace_id": c0})
	_check(not bool(r2.get("ok", true)) and String(r2.get("reason", "")) == "already_settled" and cs.lv_of(c0) == 2,
		"circuit_upgrade 重复 apply 幂等拒绝（already_settled）")

	# 两槽 Lv1 + Lv2 混合：Lv2 不入候选
	cs.reset_run()
	cs.reset_lv_for_test()
	cs.acquire(c0)
	cs.acquire(c1)
	cs.equip(c0)
	cs.equip(c1)
	cs.upgrade(c1)
	var inst_m: Dictionary = _rt.prepare("circuit_overclock", 2, _new_rng(202))
	var tm: Array = inst_m["target_candidates"][1]
	_check(tm.has(c0) and not tm.has(c1) and tm.size() == 1, "已 Lv2 回路不进 circuit_upgrade 候选（仅 Lv1 的 %s）" % c0)

	# 全部 Lv2 与无回路两种边界：禁用并提示「没有可升阶回路」
	cs.upgrade(c0)
	_duel.gold = 500
	_duel.player_hp = 100
	var inst_all2: Dictionary = _rt.prepare("circuit_overclock", 2, _new_rng(203))
	_check(not bool(inst_all2["selectable"][0]) and not bool(inst_all2["selectable"][1])
		and String(inst_all2["disabled_reason"][0]) == "没有可升阶回路"
		and String(inst_all2["disabled_reason"][1]) == "没有可升阶回路",
		"全部已装备回路均 Lv2 时禁用并提示「没有可升阶回路」")
	cs.reset_run()
	cs.reset_lv_for_test()
	var inst_none: Dictionary = _rt.prepare("circuit_overclock", 2, _new_rng(204))
	_check(String(inst_none["disabled_reason"][0]) == "没有可升阶回路" and not bool(inst_none["selectable"][1]),
		"无已装备回路时禁用并提示「没有可升阶回路」")
	cs.reset_run()
	cs.reset_lv_for_test()


# ---------------------------------------------------------------------------
# 4) reel_control_grant：双选项共享冻结、写入 reel_controls、幂等、8/8 禁用
# ---------------------------------------------------------------------------
func _test_reel_control_grant_e2e() -> void:
	_base_state()
	_duel.reel_controls.clear()
	var inst: Dictionary = _rt.prepare("wheelwright_craft", 1, _new_rng(301))
	var shared_cid := String((inst["shared"] as Dictionary).get("control_cid", ""))
	var f0 := String((inst["frozen"][0] as Dictionary).get("cid", ""))
	var f1 := String((inst["frozen"][1] as Dictionary).get("cid", ""))
	_check(shared_cid != "" and CONTROL_IDS.has(shared_cid) and f0 == shared_cid and f1 == shared_cid,
		"reel_control_grant 在 shared 冻结同一 cid，两选项共享同一冻结操控（cid=%s）" % shared_cid)
	var gold_before := int(_duel.gold)
	var r1: Dictionary = _rt.apply(inst, 1, {})
	_check(bool(r1.get("ok", false)) and bool(_duel.reel_controls.get(shared_cid, false)),
		"reel_control_grant 选项 1（HP 支付）写入 controller.reel_controls[cid]=true（cid=%s）" % shared_cid)
	# 精确核对 HP 支付未扣错金币
	_check(int(_duel.gold) == gold_before and int(_duel.player_hp) == 88,
		"reel_control_grant 选项 1 扣 12 HP 不扣金币（HP=%d gold=%d）" % [int(_duel.player_hp), int(_duel.gold)])
	var r2: Dictionary = _rt.apply(inst, 1, {})
	_check(not bool(r2.get("ok", true)) and String(r2.get("reason", "")) == "already_settled" and _duel.reel_controls.size() == 1,
		"reel_control_grant 重复 apply 幂等不双发（reel_controls=%d）" % _duel.reel_controls.size())

	# revalidate：冻结操控在确认前被别处获得 → 重算禁用且不扣费（不重 Roll cid）
	_duel.reel_controls.clear()
	_duel.gold = 500
	_duel.player_hp = 100
	var inst2: Dictionary = _rt.prepare("wheelwright_craft", 1, _new_rng(302))
	var cid2 := String((inst2["shared"] as Dictionary).get("control_cid", ""))
	_duel.reel_controls[cid2] = true
	var rev: Dictionary = _rt.revalidate(inst2)
	_check(String((rev["shared"] as Dictionary).get("control_cid", "")) == cid2
		and not bool(rev["selectable"][0]) and not bool(rev["selectable"][1]),
		"revalidate 保留冻结 control_cid 不重 Roll，已拥有后实时翻为不可选")
	_check(not bool(_rt.apply(inst2, 0, {}).get("ok", true)) and int(_duel.gold) == 500, "revalidate 禁用后 apply 拒绝且不扣费")

	# 7/8 拥有时只从剩余 1 张冻结
	_duel.reel_controls.clear()
	for i in range(7):
		_duel.reel_controls[String(CONTROL_IDS[i])] = true
	var inst7: Dictionary = _rt.prepare("wheelwright_craft", 1, _new_rng(303))
	_check(String((inst7["shared"] as Dictionary).get("control_cid", "")) == String(CONTROL_IDS[7]),
		"已拥有 7/8 操控时只从未拥有的最后 1 张冻结")

	# 8/8 全拥有禁用并提示「已拥有全部操控」
	for cid in CONTROL_IDS:
		_duel.reel_controls[cid] = true
	_duel.gold = 500
	_duel.player_hp = 100
	var inst_all: Dictionary = _rt.prepare("wheelwright_craft", 1, _new_rng(304))
	_check(not bool(inst_all["selectable"][0]) and not bool(inst_all["selectable"][1])
		and String(inst_all["disabled_reason"][0]).contains("已拥有全部操控")
		and String(inst_all["disabled_reason"][1]).contains("已拥有全部操控")
		and not _rt.eligible(1, []).has("wheelwright_craft"),
		"8/8 全拥有操控时禁用并提示「已拥有全部操控」且事件不入 eligible")
	_duel.reel_controls.clear()


# ---------------------------------------------------------------------------
# 5) max_hp_bonus 与 gold_grant：精确数值、回血上限、可选下房盾、幂等
# ---------------------------------------------------------------------------
func _test_hp_and_gold_e2e() -> void:
	_base_state()
	_duel.player_hp_max = 100
	_duel.player_hp = 50
	_duel.gold = 100
	var inst: Dictionary = _rt.prepare("vitality_spring", 1, _new_rng(401))
	_check(bool(inst["selectable"][0]) and bool(inst["selectable"][1]), "vitality_spring 双选项均可选")
	var r0: Dictionary = _rt.apply(inst, 0, {})
	_check(bool(r0.get("ok", false)) and int(_duel.player_hp_max) == 114 and int(_duel.player_hp) == 64
		and int(_duel.gold) == 82,
		"max_hp_bonus 选项 0：上限 100→114、回血 +14（50→64）、扣 18 金币（gold=%d）" % int(_duel.gold))
	var r_dup: Dictionary = _rt.apply(inst, 0, {})
	_check(not bool(r_dup.get("ok", true)) and int(_duel.player_hp_max) == 114, "max_hp_bonus 幂等重复不叠加")

	_duel.player_hp_max = 100
	_duel.player_hp = 103
	var inst2: Dictionary = _rt.prepare("vitality_spring", 1, _new_rng(402))
	_rt.apply(inst2, 1, {})
	_check(int(_duel.player_hp_max) == 106 and int(_duel.player_hp) == 106,
		"max_hp_bonus 选项 1：上限 +6、回血不超新上限（98+6 钳至 106，HP=%d 上限=%d）" % [int(_duel.player_hp), int(_duel.player_hp_max)])

	_base_state()
	var b_inst: Dictionary = _rt.prepare("blood_mint", 1, _new_rng(403))
	var g0 := int(_duel.gold)
	var rb0: Dictionary = _rt.apply(b_inst, 0, {})
	_check(bool(rb0.get("ok", false)) and int(_duel.gold) == g0 + 25 and int(_duel.player_hp) == 90,
		"gold_grant 选项 0 血换金：扣 10 HP（100→90）得 25 金（%d→%d）" % [g0, int(_duel.gold)])
	var sh0 := int(_duel._reward_system.run_shield_next)
	var b_inst2: Dictionary = _rt.prepare("blood_mint", 1, _new_rng(404))
	var rb1: Dictionary = _rt.apply(b_inst2, 1, {})
	_check(bool(rb1.get("ok", false)) and int(_duel.gold) == g0 + 25 + 40 and int(_duel.player_hp) == 90 - 18
		and int(_duel._reward_system.run_shield_next) == sh0 + 10,
		"gold_grant 选项 1：扣 18 HP、得 40 金并加下房护盾 run_shield_next +10（+%d）" % (int(_duel._reward_system.run_shield_next) - sh0))
	_rt.apply(b_inst2, 1, {})
	_check(int(_duel.gold) == g0 + 65, "gold_grant 重复 apply 不重复发金（gold=%d）" % int(_duel.gold))


# ---------------------------------------------------------------------------
# 6) 10 个新事件逐一 prepare + 实机 apply + HUD 确认/取消/放弃链路
# ---------------------------------------------------------------------------
func _seed_rich_state() -> void:
	_base_state()
	_duel.reel_controls.clear()
	var ws := _pick_two_nonarchived_weapons()
	_duel.selected_loadout.assign(ws)
	_duel._build_pool(_duel.selected_loadout)
	# 1 个非遗物普通护符入装备栏（供 charm_replace 目标）
	for p in _duel.ITEM_POOL:
		var cd = load(String(p))
		if cd != null and String(cd.get("category")) == "passive" and String(cd.rarity) != "relic" and cd.get("archived") != true:
			_duel.selected_charms.assign([String(p)])
			break
	# 1 个活跃技能入装备栏，owned_skills 填全 23 活跃技能（供 skill_replace）
	var owned_act: Array = []
	for sp in ResourceScan.scan_paths("res://resources/skills"):
		var sd = load(String(sp))
		if sd != null and not sd.get("archived") == true:
			owned_act.append(String(sp))
	_duel.meta["owned_skills"] = owned_act
	if not owned_act.is_empty():
		_duel.selected_skills.assign([String(owned_act[0])])
	# 装备 1 枚 Lv1 回路（供 circuit_upgrade）
	var cs = _duel.circuit_system
	cs.reset_run()
	cs.reset_lv_for_test()
	var ckeys: Array = CircuitSystem.DEFINITIONS.keys()
	ckeys.sort()
	if not ckeys.is_empty():
		cs.acquire(String(ckeys[0]))
		cs.equip(String(ckeys[0]))
	_duel.run_relics.clear()
	_duel.damage_preview.reset(_duel.turn_count)


func _pick_apply_target(inst: Dictionary, oi: int) -> Dictionary:
	var tgts: Array = (inst["target_candidates"] as Array)[oi]
	if tgts.is_empty():
		return {}
	var t0 = tgts[0]
	if t0 is int:
		return {"slot": int(t0)}
	var effect := String((inst["options"] as Array)[oi].get("effect_id", ""))
	if t0 is String:
		if effect in ["circuit_draft", "circuit_replace", "circuit_upgrade"]:
			return {"replace_id": String(t0)}
		return {"path": String(t0)}
	if t0 is Dictionary:
		var d: Dictionary = t0
		if d.has("path"):
			return {"path": String(d.get("path"))}
	return {}


func _test_10_new_events_and_hud_flow() -> void:
	for i in range(NEW_IDS.size()):
		_run_one_event_flow(String(NEW_IDS[i]), i)


func _run_one_event_flow(eid: String, seed_i: int) -> void:
	_seed_rich_state()
	var act := int(EventDataScript.load_catalog().filter(func(e): return String(e.id) == eid)[0].min_act)
	var inst: Dictionary = _rt.prepare(eid, act, _new_rng(5000 + seed_i))
	_check(not inst.is_empty() and (inst["options"] as Array).size() == 2
		and bool(inst["selectable"][0] or bool(inst["selectable"][1])),
		"新事件 %s prepare 双选项且至少一项合法可选（selectable=%s reasons=%s）" % [eid, str(inst.get("selectable", [])), str(inst.get("disabled_reason", []))])

	# HUD 弹窗按钮与目标标签无空白/未识别；取消链路不结算
	var flags := {"cancel": 0, "abandon": 0}
	var hud = _duel.hud
	hud.show_event_v2(inst, _make_choose_cb(inst), _make_cancel_cb(flags), _make_abandon_cb(flags))
	var btn_ok: bool = hud._event_v2_active and hud._event_v2_option_buttons.size() == 2
	for b in hud._event_v2_option_buttons:
		if String(b.text).strip_edges() == "":
			btn_ok = false
	var oi := 0 if bool(inst["selectable"][0]) else 1
	var eff := String((inst["options"] as Array)[oi].get("effect_id", ""))
	for t in (inst["target_candidates"] as Array)[oi]:
		if String(hud._event_v2_target_text(eff, t)).strip_edges() == "":
			btn_ok = false
	_check(btn_ok and hud._event_v2_option_buttons[oi].text.contains(String((inst["options"] as Array)[oi]["label"])),
		"HUD %s 弹窗两选项按钮与目标标签完整非空（含 effect_id=%s）" % [eid, eff])

	hud._event_v2_press_cancel()
	_check(int(flags["cancel"]) == 1 and not bool(inst["settled"]),
		"HUD %s 取消链路回调触发且不消耗/不结算事件实例" % eid)

	# 重开展示 → 走真实按钮确认链路执行 rt.apply → 成功关闭并置 settled
	hud.show_event_v2(inst, _make_choose_cb(inst), _make_cancel_cb(flags), _make_abandon_cb(flags))
	hud._on_event_v2_option(oi)
	if not ((inst["target_candidates"] as Array)[oi] as Array).is_empty():
		hud._event_v2_select_target(0)
	_check(hud._event_v2_confirm_btn != null and not hud._event_v2_confirm_btn.disabled,
		"HUD %s 选定选项与目标后确认按钮可点（payload=%s）" % [eid, str(hud._event_v2_selected_payload())])
	hud._event_v2_press_confirm()
	var err_txt := String(hud._event_v2_error_lbl.text) if hud._event_v2_error_lbl != null else ""
	_check(bool(inst["settled"]) and not hud._event_v2_active,
		"新事件 %s 至少一条实机 apply 成功（经 HUD 确认链路结算，err=%s）" % [eid, err_txt])

	# 放弃链路：HUD abandon 回调 + Runtime.abandon 幂等（旧档/放弃后不可再结算）
	_seed_rich_state()
	var inst_ab: Dictionary = _rt.prepare(eid, act, _new_rng(9000 + seed_i))
	hud.show_event_v2(inst_ab, _make_choose_cb(inst_ab), _make_cancel_cb(flags), _make_abandon_cb(flags))
	var ab_before := int(flags["abandon"])
	hud._event_v2_press_abandon()
	_check(int(flags["abandon"]) == ab_before + 1 and not hud._event_v2_active,
		"HUD %s 放弃按钮链路回调触发并关闭弹层" % eid)
	var inst_ab2: Dictionary = _rt.prepare(eid, act, _new_rng(9100 + seed_i))
	var r_ab: Dictionary = _rt.abandon(inst_ab2)
	var r_after: Dictionary = _rt.apply(inst_ab2, 0, {})
	_check(bool(r_ab.get("ok", false)) and not bool(r_after.get("ok", true))
		and String(r_after.get("reason", "")) == "already_settled",
		"Runtime %s abandon 幂等兼容：放弃后 settled 且 apply 被拒" % eid)


func _make_choose_cb(inst: Dictionary) -> Callable:
	return func(idx: int, tgt: Dictionary):
		return _rt.apply(inst, idx, tgt)


func _make_cancel_cb(flags: Dictionary) -> Callable:
	return func() -> void:
		flags["cancel"] = int(flags["cancel"]) + 1


func _make_abandon_cb(flags: Dictionary) -> Callable:
	return func() -> void:
		flags["abandon"] = int(flags["abandon"]) + 1


# ---------------------------------------------------------------------------
# 7) skill_shrine 不吐 19 软归档 + cursed_peddler 遵循 UnlockSystem 且不碰信物/遗物
# ---------------------------------------------------------------------------
func _test_skill_and_charm_filters() -> void:
	_seed_rich_state()
	var all_skills: Array = []
	var active_skills: Array = []
	var archived_skills: Array = []
	for p in ResourceScan.scan_paths("res://resources/skills"):
		var sp := String(p)
		if not sp.ends_with(".tres"):
			continue
		all_skills.append(sp)
		if bool(load(sp).get("archived")):
			archived_skills.append(sp)
		else:
			active_skills.append(sp)
	_duel.meta["owned_skills"] = all_skills.duplicate()   # 故意把 19 个归档技能也塞进 owned，验证绝不吐归档
	var bad_skill := ""
	var picked_set := {}
	for act in [1, 2, 3]:
		for s in range(1, 25):
			var inst: Dictionary = _rt.prepare("skill_shrine", act, _new_rng(3000 + s))
			var np := String((inst["frozen"][0] as Dictionary).get("new_path", ""))
			if np == "" or load(np).get("archived") == true or _duel.selected_skills.has(np):
				bad_skill = np
			picked_set[np] = true
	_check(all_skills.size() == 42 and active_skills.size() == 23 and archived_skills.size() == 19
		and bad_skill == "" and picked_set.size() > 0,
		"Sprint 3B 技能 42=23活跃+19软归档：skill_shrine 72 次抽样全部非归档、不与已装备重复（覆盖 %d 个活跃技能）" % picked_set.size())

	# cursed_peddler：新护符非遗物/非信物且 UnlockSystem.is_unlocked；新武器 UnlockSystem 已解锁；run_relics 不动
	_seed_rich_state()
	_duel.run_relics.assign(["res://resources/charms/redemption_heart.tres"])
	var relics_before: Array = _duel.run_relics.duplicate()
	var bad_charm := ""
	var checked_charm_n := 0
	var bad_w := ""
	for s in range(1, 25):
		var inst_c: Dictionary = _rt.prepare("cursed_peddler", 2, _new_rng(7000 + s))
		var cp := String((inst_c["frozen"][0] as Dictionary).get("new_path", ""))
		if cp != "":
			checked_charm_n += 1
			var cd = load(cp)
			if cd == null or String(cd.get("category")) != "passive" or String(cd.rarity) == "relic" \
					or _duel.run_relics.has(cp) or (_duel._unlock_system != null and not _duel._unlock_system.is_unlocked("passive", cp)):
				bad_charm = cp
		var wp := String((inst_c["frozen"][1] as Dictionary).get("new_path", ""))
		if wp != "" and (_duel._unlock_system != null and not _duel._unlock_system.is_unlocked("weapon", wp)):
			bad_w = wp
	_check(bad_charm == "" and bad_w == "" and checked_charm_n > 0,
		"cursed_peddler 冻结护符全部常规非遗物且过 UnlockSystem（样本 %d），武器全部已解锁且非归档（bad_c=%s bad_w=%s）" % [
			checked_charm_n, bad_charm, bad_w])

	# 实机护符替换不碰 run_relics / 信物
	_seed_rich_state()
	_duel.run_relics.assign(["res://resources/charms/redemption_heart.tres"])
	var inst_apply: Dictionary = _rt.prepare("cursed_peddler", 2, _new_rng(7999))
	if bool(inst_apply["selectable"][0]):
		var tg: Array = inst_apply["target_candidates"][0]
		if not tg.is_empty():
			_rt.apply(inst_apply, 0, {"path": String(tg[0])})
	_check(_duel.run_relics == relics_before, "cursed_peddler 替换护符全程不触碰 Boss 遗物/信物 run_relics")


# ---------------------------------------------------------------------------
# 8) 全程零全局 RNG（eligible / prepare / freeze / revalidate / apply / abandon）
# ---------------------------------------------------------------------------
func _test_zero_global_rng() -> void:
	_seed_rich_state()
	_rt.prepare("anvil_forge", 1, _new_rng(1))
	hud_warmup()
	seed(987654)
	var seq_a: Array = []
	for i in range(12):
		seq_a.append(randi())
	seed(987654)
	_rt.eligible(1, [])
	_rt.eligible(2, [])
	_rt.eligible(3, ["blood_mint"])
	_rt.prepare("wheelwright_craft", 1, _new_rng(11))
	_rt.prepare("wheelwright_craft", 1, null)
	_rt.prepare("anvil_forge", 2, _new_rng(12))
	_rt.freeze(1, _new_rng(13), [])
	var inst_r: Dictionary = _rt.prepare("circuit_overclock", 2, _new_rng(14))
	_rt.revalidate(inst_r)
	var inst_hp: Dictionary = _rt.prepare("vitality_spring", 1, _new_rng(15))
	_rt.apply(inst_hp, 1, {})
	var inst_ab: Dictionary = _rt.prepare("blood_mint", 1, _new_rng(16))
	_rt.abandon(inst_ab)
	hud_warmup()
	var seq_b: Array = []
	for i in range(12):
		seq_b.append(randi())
	_check(seq_a == seq_b, "eligible/prepare/freeze/revalidate/apply/abandon 与 HUD 目标文案全程零全局 randi 消耗")


func hud_warmup() -> void:
	var hud = _duel.hud
	for eid in NEW_IDS:
		var inst: Dictionary = _rt.prepare(eid, 2, _new_rng(77))
		for oi in range(2):
			var eff := String((inst["options"] as Array)[oi].get("effect_id", ""))
			for t in (inst["target_candidates"] as Array)[oi]:
				hud._event_v2_target_text(eff, t)
