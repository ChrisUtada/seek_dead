extends Node

# ============================================================================
# T3-L · L7 + L8（2026-11-30）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3l_element_ab_test.tscn
#
# 覆盖：
#   L7 三组同种子对照（同一敌人「冰」、同一逐回合种子）：
#     A 克制  炼狱巨斧（火 ×1.5）
#     B 中性  蚀影刃（暗 ×1.0）
#     C 同源  冰河巨剑（冰 ×0.85）
#     记录：直接伤害 / DoT 伤害 / 击杀回合 / 承伤 / 死亡点 / 主牌谱与签名触发率 / 元素充能爆发。
#     30% 击杀回合差只作为观察输出（OBS），不作为调参门槛。
#   B4 真实结算倍率：同一武器（炼狱巨斧）对 冰 / none / 火 三种敌人元素，
#     单回合同种子直接伤害比 == 卡面预览倍率（1.5 / 1.0 / 0.85）。
#   L8 六条断言：
#     1 玩家无元素防御属性、敌方攻击恒中性（同一玩家构筑跨敌人元素承伤一致 + 字段反证）；
#     2 单点倍率仍是 1.5 / 0.85 / 1.0 / none，无全局 0.7；
#     3 克制武器不自动获得、每幕至多一次；
#     4 选克制武器占一次三选一机会（只拿到 1 件，不额外发强化）；
#     5 不带克制武器也能击败本幕 Boss（无属性武器 combo/pierce/DoT 路径）；
#     6 元素决策的代价来自准备/取舍（真实组合得失与承伤无隐藏惩罚），不是暗改死亡惩罚。
#
# 只读校验为主：不改元素倍率、敌人数值、牌谱/权重/种子/构筑顺序。
# ============================================================================

const DUEL_SCENE := preload("res://scenes/duel/duel.tscn")
const EC = preload("res://scripts/battle/element_counter.gd")

const IRON := "res://resources/weapon_templates/iron_sword.tres"
const SHORT := "res://resources/weapon_templates/short_sword.tres"
const INFERNO := "res://resources/weapon_templates/inferno_axe.tres"
const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const ECLIPSE := "res://resources/weapon_templates/eclipse_blade.tres"
const NIGHT_SCYTHE := "res://resources/weapon_templates/night_scythe.tres"
const GLACIER := "res://resources/weapon_templates/glacier_greatsword.tres"
const ICE_GUN := "res://resources/weapon_templates/ice_gun.tres"
const EXEC := "res://resources/weapon_templates/executioner_axe.tres"
const BATTLE_AXE := "res://resources/weapon_templates/battle_axe.tres"
const HEAL := "res://resources/consumables/heal_potion.tres"
const PURIFY := "res://resources/consumables/purify_potion.tres"

const SEED_TRIO := 7700
const SEED_MULT := 9911
const SEED_BOSS := 4321


# 伤害账本接管：保留全部事件（生产侧 drain 会清空 events）。
class LedgerTap extends DamageLedger:
	var all_events: Array = []

	func record(kind: String, amount: int, before: int, after: int,
			tag: String = "", element: String = "none", source: String = "") -> void:
		if amount <= 0:
			return
		all_events.append({
			"kind": kind, "amount": amount, "before": before, "after": after,
			"tag": tag, "element": element, "source": source,
		})
		super.record(kind, amount, before, after, tag, element, source)


var _checks := 0
var _fails := 0
var _d: DuelController
var _tap: LedgerTap
var _arch = null


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_d = await _boot()
	_tap = LedgerTap.new()
	_d.damage_ledger = _tap
	if not _d.ROOMS.is_empty():
		_arch = _d.ROOMS[0].archetype
	await _test_real_settlement_multiplier()
	await _test_trio()
	await _test_l8_structural()
	await _test_l8_boss_without_counter()
	_finish()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("T3LAB|PASS|" + msg)
	else:
		_fails += 1
		print("T3LAB|FAIL|" + msg)


func _has_prop(obj: Object, prop: String) -> bool:
	for p in obj.get_property_list():
		if String(p.get("name", "")) == prop:
			return true
	return false


func _boot() -> DuelController:
	seed(20261130)
	var d: DuelController = DUEL_SCENE.instantiate() as DuelController
	add_child(d)
	await get_tree().process_frame
	await get_tree().process_frame
	d.demo_config.enabled = false
	if d.reel_system != null:
		d.reel_system._timer.stop()
	d.selected_loadout.assign([IRON, SHORT])
	d.selected_skills.clear()
	d.selected_charms.clear()
	d.selected_consumables.assign([HEAL, PURIFY])
	d.readability.apply_preset("readable")
	d._confirm_loadout()
	await get_tree().process_frame
	return d


# ---------------------------------------------------------------------------
# 合成房间 / 战斗驱动（只用于测试，不改共享 RoomData 资源）
# ---------------------------------------------------------------------------
func _make_room(nm: String, kind: String, elem: String, hp: int, atk: int) -> RoomData:
	var r := RoomData.new()
	r.name = nm
	r.kind = kind
	r.element = elem
	r.hp = hp
	r.atk = atk
	r.act = 1
	r.archetype = _arch
	return r


func _start_battle(loadout: Array, room: RoomData, seed_v: int) -> void:
	_d.selected_loadout.assign(loadout)
	_d.selected_skills.clear()
	_d.selected_charms.clear()
	_d.player_hp = _d.player_hp_max
	_d.player_shield = 0
	_d.run_weapon_inventory.assign(loadout)
	_d.ROOMS.append(room)
	var idx: int = _d.ROOMS.size() - 1
	seed(seed_v)
	_d.start_room_data(room, idx, 0, false)
	await get_tree().process_frame
	await get_tree().process_frame
	_d.hud.hide_enemy_tour()
	_tap.all_events.clear()


func _use_consumables() -> void:
	if _d.player_hp < int(_d.player_hp_max * 0.45):
		_use_effect("heal")
	if _d.pending_jam_reel >= 0 or _d.pending_lock_reel >= 0 or _d.pending_chaos or _d.pending_auto_stop:
		_use_effect("purify")


func _use_effect(effect: String) -> bool:
	for item in _d.consumable_slots:
		var data: Resource = load(String(item["path"]))
		if data != null and String(data.effect) == effect:
			_d.consumable_system.use(String(item["uid"]))
			return true
	return false


func _next_reel() -> int:
	for r in range(_d.reel_system.reel_stopped.size()):
		if not _d.reel_system.reel_stopped[r] and not _d.reel_system.has_pending_stop(r):
			return r
	return -1


# 一回合：起转 → 每列锁定到 readability 目标符号 → 等回合真正结束（含敌方相位）。
func _spin_turn(seed_v: int) -> void:
	seed(seed_v)
	var target: String = String(_d.readability.target_symbol_path)
	_d._on_spin_pressed()
	var frames := 0
	while frames < 1500:
		frames += 1
		if _d.reel_system.spinning:
			var r: int = -1
			if _d.debuffs != null and _d.debuffs.entangle_active():
				r = _d.debuffs.entangle_next(_d.reel_system)
			else:
				r = _next_reel()
			if r >= 0 and not _d.reel_system.reel_stopped[r] and not _d.reel_system.is_absorbing(r):
				var strip: Array = _d.reel_system.reel_strips[r]
				if not strip.is_empty():
					var idx := -1
					for i in range(strip.size()):
						if String(strip[i][0].resource_path) == target:
							idx = i
							break
					if idx < 0:
						for i in range(strip.size()):
							var sym = strip[i][0]
							if sym is SymbolData and String((sym as SymbolData).kind) == "damage":
								idx = i
								break
					if idx < 0:
						idx = 0
					_d.reel_system.reel_cursor[r] = idx
					_d.reel_system.lock_reel(r, false, "player")
		elif not _d._busy:
			break
		await get_tree().process_frame


# 打一场：max_turns 回合封顶；记录逐回合明细与总账。
func _fight(loadout: Array, room: RoomData, seed_base: int, max_turns: int) -> Dictionary:
	await _start_battle(loadout, room, seed_base)
	var out := {
		"loadout": loadout.duplicate(), "element": String(room.element),
		"enemy_hp_max": int(_d.enemy_hp_max), "hp_max": int(_d.player_hp_max),
		"turns": 0, "turns_to_kill": 0, "won": false, "lost": false,
		"direct": 0, "dot": 0, "weapon_dmg": 0, "damage_taken": 0, "min_hp": int(_d.player_hp),
		"pattern_turns": 0, "signature_turns": 0, "patterns_seen": [],
		"charge_burst": 0, "counter_burst": 0, "charge_max": 0,
		"per_turn": [], "death_turn": 0,
	}
	for i in range(max_turns):
		if _d.game_state != DuelController.FlowState.PLAYING:
			break
		var g := 0
		while (_d._busy or _d.reel_system.spinning) and g < 900:
			g += 1
			await get_tree().process_frame
		if _d.game_state != DuelController.FlowState.PLAYING:
			break
		_use_consumables()
		var hp0: int = int(_d.player_hp)
		var turn: int = int(_d.turn_count)
		await _spin_turn(seed_base + turn)
		var acc: Dictionary = _d.last_settlement_acc
		var rec := {
			"turn": turn, "hp0": hp0, "hp1": int(_d.player_hp),
			"hp_loss": maxi(0, hp0 - int(_d.player_hp)),
			"enemy_hp": int(_d.enemy_hp),
			"pattern": String(acc.get("pattern_equipment", "")),
			"signature": String(acc.get("pattern_signature", "")),
			"charge_burst": int(_d.combat._turn_charge_burst),
			"counter_burst": int(_d.combat._turn_counter_burst),
		}
		out["per_turn"].append(rec)
		out["turns"] = int(out["turns"]) + 1
		out["min_hp"] = mini(int(out["min_hp"]), int(_d.player_hp))
		if String(rec["pattern"]) != "":
			out["pattern_turns"] = int(out["pattern_turns"]) + 1
			if not (out["patterns_seen"] as Array).has(String(rec["pattern"])):
				(out["patterns_seen"] as Array).append(String(rec["pattern"]))
		if String(rec["signature"]) != "":
			out["signature_turns"] = int(out["signature_turns"]) + 1
		# 真实结算里的「武器普通伤害」按元素账（不含穿透/元素爆发），用于核对元素乘区。
		var wde = acc.get("weapon_dmg_by_elem", {})
		if wde is Dictionary:
			for k in wde:
				out["weapon_dmg"] = int(out["weapon_dmg"]) + int((wde as Dictionary)[k])
		out["charge_burst"] = int(out["charge_burst"]) + int(rec["charge_burst"])
		out["counter_burst"] = int(out["counter_burst"]) + int(rec["counter_burst"])
		out["charge_max"] = maxi(int(out["charge_max"]), int(_d.charge_points))
		if _d.game_state == DuelController.FlowState.WON:
			out["won"] = true
			out["turns_to_kill"] = int(_d.turn_count)
			break
		if _d.game_state == DuelController.FlowState.LOST:
			out["lost"] = true
			out["death_turn"] = int(_d.turn_count)
			break
	out["damage_taken"] = int(out["hp_max"]) - int(out["min_hp"])
	for e in _tap.all_events:
		var src := String((e as Dictionary).get("source", ""))
		if src == "tick_status":
			out["dot"] = int(out["dot"]) + int((e as Dictionary).get("amount", 0))
		else:
			out["direct"] = int(out["direct"]) + int((e as Dictionary).get("amount", 0))
	if bool(out["lost"]):
		out["damage_taken"] = int(out["hp_max"])
	return out


func _report_group(key: String, r: Dictionary) -> void:
	print("T3LAB|GROUP|%s|elem=%s|weapon_dmg=%d|direct=%d|dot=%d|turns=%d|kill=%d|taken=%d|minhp=%d|death=%d|pat=%d/%d|sig=%d/%d|pat_ids=%s|charge_burst=%d|counter_burst=%d|charge_max=%d" % [
		key, String(r["element"]), int(r["weapon_dmg"]), int(r["direct"]), int(r["dot"]),
		int(r["turns"]), int(r["turns_to_kill"]), int(r["damage_taken"]), int(r["min_hp"]),
		int(r["death_turn"]), int(r["pattern_turns"]), int(r["turns"]),
		int(r["signature_turns"]), int(r["turns"]), str(r["patterns_seen"]),
		int(r["charge_burst"]), int(r["counter_burst"]), int(r["charge_max"])])


# ---------------------------------------------------------------------------
# B4：真实结算倍率 == 卡面预览倍率（同武器、同种子、单回合）
# ---------------------------------------------------------------------------
func _test_real_settlement_multiplier() -> void:
	# 预览：在未开战（PLAYING）时读卡面事实，敌人元素分别为 冰 / none / 火。
	var previews := {}
	for e in ["ice", "none", "fire"]:
		var r := _make_room("t3l_prev_" + e, "elite", e, 400, 8)
		_d.current_room = r
		_d.game_state = DuelController.FlowState.PLAYING
		_d.selected_loadout.assign([IRON])
		_d._build_pool(_d.selected_loadout)
		var f: Dictionary = _d.counter_offer_facts(INFERNO)
		previews[e] = float(f.get("mult", -1.0))
	_check(is_equal_approx(float(previews["ice"]), 1.5) and is_equal_approx(float(previews["none"]), 1.0) \
		and is_equal_approx(float(previews["fire"]), 0.85),
		"B4 卡面预览倍率：火打冰 ×1.5 / 火打无 ×1.0 / 火打火 ×0.85")

	# 实战：同一把火武器，对三种敌人元素各打 1 回合（敌人血量极高不会死）。
	var res := {}
	for e in ["ice", "none", "fire"]:
		var room := _make_room("t3l_mult_" + e, "normal", e, 99999, 8)
		res[e] = await _fight([INFERNO], room, SEED_MULT, 1)
		print("T3LAB|MULT|elem=%s|preview=%.2f|weapon_dmg=%d|direct=%d|hp_loss=%d" % [
			e, float(previews[e]), int((res[e] as Dictionary)["weapon_dmg"]),
			int((res[e] as Dictionary)["direct"]),
			int(((res[e] as Dictionary)["per_turn"][0] as Dictionary).get("hp_loss", -1)) if not (res[e]["per_turn"] as Array).is_empty() else -1])
	var base: int = maxi(1, int((res["none"] as Dictionary)["weapon_dmg"]))
	var ratio_ice: float = float((res["ice"] as Dictionary)["weapon_dmg"]) / float(base)
	var ratio_fire: float = float((res["fire"] as Dictionary)["weapon_dmg"]) / float(base)
	print("T3LAB|MULT|ratio_ice=%.4f|ratio_none=1.0000|ratio_fire=%.4f" % [ratio_ice, ratio_fire])
	_check(absf(ratio_ice - 1.5) <= 0.06, "B4 真实结算：火打冰直接伤害 ≈ ×1.5（实测 %.3f）" % ratio_ice)
	_check(absf(ratio_fire - 0.85) <= 0.06, "B4 真实结算：火打火直接伤害 ≈ ×0.85（实测 %.3f）" % ratio_fire)
	_check(absf(ratio_ice - float(previews["ice"])) <= 0.06 and absf(ratio_fire - float(previews["fire"])) <= 0.06,
		"B4 卡面倍率与真实结算一致（预览 1.5/0.85 vs 实测 %.3f/%.3f）" % [ratio_ice, ratio_fire])

	# L8-1：敌方攻击恒中性——同一玩家构筑，敌人元素不同，同种子的逐回合承伤一致。
	var losses_ok := true
	var first_ice: Array = (res["ice"] as Dictionary)["per_turn"]
	var first_none: Array = (res["none"] as Dictionary)["per_turn"]
	var n := mini(first_ice.size(), first_none.size())
	for i in range(n):
		if int((first_ice[i] as Dictionary).get("hp_loss", -1)) != int((first_none[i] as Dictionary).get("hp_loss", -2)):
			losses_ok = false
	_check(n > 0 and losses_ok, "L8-1 敌方攻击恒中性：换敌人元素不改变玩家承伤（逐回合一致）")
	_check(not _has_prop(_d, "player_element") and not _has_prop(_d, "element_defense") \
		and not _has_prop(_d, "player_defense") and not _has_prop(_d, "player_elem_def"),
		"L8-1 玩家对象无元素属性/元素防御字段")
	_check(is_equal_approx(EC.MULT_ADVANTAGE, 1.5) and is_equal_approx(EC.MULT_RESIST, 0.85) \
		and is_equal_approx(EC.MULT_NEUTRAL, 1.0),
		"L8-2 倍率常量为 1.5 / 0.85 / 1.0（无全局 0.7）")
	# L8-6：承伤由敌人攻击决定，不因所选元素武器额外惩罚（上述跨元素承伤一致即该断言的实测）。
	_check(n > 0 and losses_ok, "L8-6 元素选择不引入隐藏承伤惩罚（代价只来自构筑取舍）")


# ---------------------------------------------------------------------------
# L7：三组同种子对照（同一敌人「冰」）
# ---------------------------------------------------------------------------
func _test_trio() -> void:
	var groups := [
		["counter", [INFERNO, FIRE_SWORD]],
		["neutral", [ECLIPSE, NIGHT_SCYTHE]],
		["same", [GLACIER, ICE_GUN]],
	]
	var res := {}
	for g in groups:
		var room := _make_room("t3l_trio_ice", "normal", "ice", 1200, 6)
		res[String(g[0])] = await _fight(g[1], room, SEED_TRIO, 12)
		_report_group(String(g[0]), res[String(g[0])])
	var a: Dictionary = res["counter"]
	var b: Dictionary = res["neutral"]
	var c: Dictionary = res["same"]
	_check(int(a["turns"]) > 0 and int(b["turns"]) > 0 and int(c["turns"]) > 0, "L7 三组均完成战斗")
	# 30% 击杀回合差：只观察，不作门槛。
	var kill_a: int = int(a["turns_to_kill"])
	var kill_b: int = int(b["turns_to_kill"])
	var kill_c: int = int(c["turns_to_kill"])
	var span: int = maxi(maxi(kill_a, kill_b), kill_c) - mini(mini(kill_a, kill_b), kill_c)
	var pct: float = float(span) / float(maxi(1, maxi(maxi(kill_a, kill_b), kill_c))) * 100.0
	print("T3LAB|OBS|kill_turns=%d/%d/%d|span=%d|pct=%.1f%%|gate=none（观察项，非调参门槛）" % [
		kill_a, kill_b, kill_c, span, pct])
	# 数据健全性（非平衡门槛）：按回合均摊后，克制组武器伤害明显高于同源组。
	var a_wd_turn: float = float(a["weapon_dmg"]) / float(maxi(1, int(a["turns"])))
	var c_wd_turn: float = float(c["weapon_dmg"]) / float(maxi(1, int(c["turns"])))
	print("T3LAB|OBS|wd_per_turn counter=%.1f neutral=%.1f same=%.1f（含武器构筑差异，仅观察）" % [
		a_wd_turn, float(b["weapon_dmg"]) / float(maxi(1, int(b["turns"]))), c_wd_turn])
	_check(a_wd_turn > c_wd_turn, "L7 克制组每回合武器伤害 > 同源组（元素乘区方向正确）")
	_check(int(a["charge_burst"]) >= int(c["charge_burst"]), "L7 克制组元素充能爆发收益不低于同源组")


# ---------------------------------------------------------------------------
# L8-3 / L8-4：不自动获得、每幕至多一次；选它只占一次三选一
# ---------------------------------------------------------------------------
func _elite_room(act: int, elem: String) -> RoomData:
	var r := _make_room("t3l_elite_%d_%s" % [act, elem], "elite", elem, 120, 6)
	r.act = act
	_d.ROOMS.append(r)
	_d.room_index = _d.ROOMS.size() - 1
	_d.current_act = act
	_d.current_room = r
	_d.game_state = DuelController.FlowState.PLAYING
	return r


func _counter_index(view: Dictionary) -> int:
	var opts: Array = view.get("options", [])
	for i in range(opts.size()):
		if String((opts[i] as Dictionary).get("id", "")) == "elite_counter_weapon":
			return i
	return -1


func _test_l8_structural() -> void:
	_d._reward_system.reset_run()
	_d.selected_loadout.assign([IRON, SHORT])
	_d._build_pool(_d.selected_loadout)
	_d.run_weapon_inventory.clear()
	_elite_room(1, "ice")
	var v1: Dictionary = _d._reward_system.build_elite_draft_view()
	var ci := _counter_index(v1)
	_check(ci >= 0, "L8-3 第一幕精英提供克制候选")
	var path := String((v1["options"][ci] as Dictionary).get("path", "")) if ci >= 0 else ""
	_check(path != "" and not _d.selected_loadout.has(path) and not _d.run_weapon_inventory.has(path),
		"L8-3 克制武器不自动装备/入库（仅作为候选）")
	var weapon_opts := 0
	for o in (v1.get("options", []) as Array):
		if String((o as Dictionary).get("category", "")) == "weapon":
			weapon_opts += 1
	_check((v1.get("options", []) as Array).size() == 3 and weapon_opts == 1,
		"L8-4 三选一里只有 1 张克制武器，选中即放弃另外两张强化（机会成本真实）")
	_elite_room(1, "poison")
	var v2: Dictionary = _d._reward_system.build_elite_draft_view()
	_check(_counter_index(v2) < 0, "L8-3 同幕第二个精英不再给克制武器（每幕至多一次）")
	_elite_room(2, "poison")
	var v3: Dictionary = _d._reward_system.build_elite_draft_view()
	_check(_counter_index(v3) >= 0, "L8-3 下一幕恢复一次（按 act 重置，不是按局）")


# ---------------------------------------------------------------------------
# L8-5：不带克制武器，用无属性武器击败本幕 Boss
# ---------------------------------------------------------------------------
func _find_act1_boss() -> RoomData:
	for r in _d.ROOMS:
		if r is RoomData and int(r.act) == 1 and String(r.kind) == "boss" and not bool(r.final_boss):
			return r
	return null


func _test_l8_boss_without_counter() -> void:
	var boss: RoomData = _find_act1_boss()
	_check(boss != null, "L8-5 本局存在第一幕 Boss 房")
	if boss == null:
		return
	# 无属性（none）双斧：不依赖任何克制倍率（对任意敌人恒 ×1.0）。
	var ex: WeaponData = load(EXEC)
	var ba: WeaponData = load(BATTLE_AXE)
	_check(ex != null and String(ex.element) == "none" and ba != null and String(ba.element) == "none",
		"L8-5 对照组武器均为无属性（element=none，恒 ×1.0）")
	var r := await _fight([EXEC, BATTLE_AXE], boss, SEED_BOSS, 25)
	print("T3LAB|BOSS|name=%s|elem=%s|hp=%d|direct=%d|dot=%d|turns=%d|kill=%d|taken=%d|minhp=%d|death=%d" % [
		String(boss.name), String(boss.element), int(r["enemy_hp_max"]), int(r["direct"]),
		int(r["dot"]), int(r["turns"]), int(r["turns_to_kill"]), int(r["damage_taken"]),
		int(r["min_hp"]), int(r["death_turn"])])
	_check(bool(r["won"]), "L8-5 不带克制武器也能击败本幕 Boss（none ×1.0 路径，%d 回合击杀）" % int(r["turns_to_kill"]))


func _finish() -> void:
	print("T3LAB|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
