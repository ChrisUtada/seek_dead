extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# T3-M1（2026-11-28）：护盾表现合并的等价与节奏验收。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3m1_shield_merge_test.tscn
#
# 验收：
#   C1 等价：同一固定输入/seed，合并开关（仅表现层）前后的护盾总量、HP、
#      伤害事件、状态事件、符号结果、RNG 消耗逐项一致。
#   C2 逐格可追溯：每护盾格一条明细（值/符号名/来源），条数 = 盾格数，
#      明细之和 = 汇总飘字 N。
#   C3 节奏：≥2 盾格的护盾段 planned 中位数较逐格路径降 ≥50%；2 格恰 50.0%。
#   C4 单盾格回合 planned 与改动前逐项一致（合并开关不改变单盾路径）。
# 只读结算：本套件只调用结算阶段与 _present_turn，不改任何数值/RNG/顺序。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"
const SEED := 20261128
const CELL_STEP := 0.32

var _duel: DuelController
var _shared: DuelController
var _checks := 0
var _fails := 0


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()

	# C1：2 盾 + 攻击（伤害事件）/ 2 盾 + 状态（状态事件）两种固定盘面。
	# 每个用例都新起一个 DuelController：避免前一用例的熟练度/结算副作用
	# 污染下一用例的起点（那会让「合并前/后」比较变成跨状态比较）。
	var base_atk := await _run_case(2, "attack", false, true, true)
	var merged_atk := await _run_case(2, "attack", true, true, true)
	_compare_outcome(base_atk, merged_atk, "2盾+攻击 合并前 vs 后")
	var base_st := await _run_case(2, "status", false, true, true)
	var merged_st := await _run_case(2, "status", true, true, true)
	_compare_outcome(base_st, merged_st, "2盾+状态 合并前 vs 后")

	# C2：逐格明细与汇总对账（2 格、3 格）。
	for n in [2, 3]:
		var r: Dictionary = merged_atk if n == 2 else await _run_case(3, "attack", true, true, true)
		var rows: Array = r["rows"]
		var row_sum := 0
		for row in rows:
			row_sum += int(row["value"])
			_check(String(row["symbol"]) != "" and String(row["source"]) != "",
				"%d盾 逐格明细含符号名与来源（护盾 +%d｜%s｜来源 %s）" % [
					n, int(row["value"]), String(row["symbol"]), String(row["source"])])
		_check(rows.size() == n, "%d盾 逐格明细条数 = 盾格数（%d）" % [n, rows.size()])
		_check(row_sum == r["popup_n"], "%d盾 明细之和 = 汇总 N（%d）" % [n, row_sum])
		_check(r["popup_text"] == "护盾 +%d" % row_sum,
			"%d盾 汇总飘字为「护盾 +N」（实际 %s）" % [n, String(r["popup_text"])])
		_check(int(r["groups"]) == 1 and int(r["cells"]) == n,
			"%d盾 只合并为一组（groups=%d cells=%d）" % [n, int(r["groups"]), int(r["cells"])])
		print("T3M1ROW|%d盾|%s|N=%d" % [n, String(r["popup_text"]), r["popup_n"]])

	# 单盾格：不走合并，仍走逐格路径（T4 起 0.32s）；开关前后 planned 完全一致。
	var one_off := await _run_case(1, "attack", false, true)
	var one_on := await _run_case(1, "attack", true, true)
	_check(int(one_on["groups"]) == 0 and int(one_on["cells"]) == 0,
		"单盾格不进入合并组（groups=%d cells=%d）" % [int(one_on["groups"]), int(one_on["cells"])])
	_check(is_equal_approx(float(one_on["shield_planned"]), CELL_STEP),
		"单盾格护盾段仍为 %.2fs（实测 %.2fs）" % [CELL_STEP, float(one_on["shield_planned"])])
	_check(is_equal_approx(float(one_off["planned"]), float(one_on["planned"])),
		"单盾格 planned 与改动前一致（%.3fs vs %.3fs）" % [float(one_off["planned"]), float(one_on["planned"])])

	# C3：护盾段 planned 降幅。
	var drops: Array[float] = []
	for n in [2, 3]:
		var off: Dictionary = await _run_case(n, "attack", false, true)
		var on: Dictionary = await _run_case(n, "attack", true, true)
		var before := float(off["shield_planned"])
		var after := float(on["shield_planned"])
		var drop := 0.0 if before <= 0.0 else (before - after) / before
		drops.append(drop)
		_check(is_equal_approx(after, CELL_STEP) and after <= CELL_STEP,
			"%d盾 合并等待不超过 %.2fs（实测 %.2fs）" % [n, CELL_STEP, after])
		_check(drop >= 0.5, "%d盾 护盾段降幅 ≥50%%（%.1f%%：%.2fs→%.2fs）" % [
			n, drop * 100.0, before, after])
	drops.sort()
	var median := (drops[0] + drops[1]) / 2.0 if drops.size() == 2 else drops[0]
	_check(median >= 0.5, "≥2 盾格护盾段 planned 中位数降幅 ≥50%%（%.1f%%）" % (median * 100.0))

	print("T3M1MERGE|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


func _spawn_duel() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel := scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.demo_config.enabled = false
	duel.selected_loadout.assign([FIRE_SWORD, FLAME_STAFF])
	duel.selected_consumables.clear()
	duel.selected_skills.clear()
	duel.selected_charms.clear()
	duel._confirm_loadout()
	# 2026-12-11 夹具迁移：节点模式下不再自动开首房，按资源路径直接进战斗房。
	TestRooms.start_battle(duel)
	await get_tree().process_frame
	return duel


func _run_case(shield_n: int, third: String, merge: bool, skip: bool, fresh := false) -> Dictionary:
	# 等价对照使用全新 DuelController（同一存档起点）；节奏对照复用同一个
	# DuelController，避免新开房间的运行时房间 RNG 改变 planned 构成。
	var duel: DuelController
	if fresh:
		duel = await _spawn_duel()
	else:
		if _shared == null or not is_instance_valid(_shared):
			_shared = await _spawn_duel()
		duel = _shared
	duel.enemy_hp = 5000
	duel.enemy_hp_max = 5000
	duel.enemy_armor = 10
	duel.player_hp = 100
	duel.player_hp_max = 100
	duel.player_shield = 0
	duel.charge_points = 0
	duel.enemy_status.clear()
	duel.enemy_status_pending.clear()
	duel.enemy_intent = {}   # 去掉重击意图倍率，固定盘面只比较合并表现
	duel.enemy_element = "none"   # 新开房间的敌人元素不同会让克制倍率漂移
	duel.current_gimmick = null
	if duel.debuffs != null:
		duel.debuffs.reset()   # 房间可能带腐蚀/禁疗，会让护盾/治疗倍率随房间漂移
	duel.damage_ledger.begin(0, 0)
	duel.combat.presentation_timing_enabled = true
	duel.combat.presentation_begin_run()
	duel.combat._reset_turn_state()
	duel.frozen_cols.clear()
	duel.pending_jam_reel = -1
	duel.pending_lock_reel = -1
	duel.pending_chaos = false
	duel.presentation_skip = skip
	duel.combat.shield_merge_enabled = merge

	# 固定盘面：左侧 shield_n 个盾格（来源各不相同），第 3 格按用例放攻击/状态。
	# 来源必须是武器 id（与真实转轮带一致），而不是资源路径。
	var shields := [
		["ember_ward", "fire", "fire_sword"],
		["frost_ward", "ice", "frost_dagger"],
		["radiant_ward", "light", "dawn_bow"],
	]
	for i in 3:
		if i < shield_n:
			_set_card(duel, i, String(shields[i][0]), String(shields[i][1]), String(shields[i][2]))
		elif third == "status":
			_set_card(duel, i, "burn", "fire", "flame_staff")
		else:
			_set_card(duel, i, "fire_slash", "fire", "flame_staff")

	seed(SEED)
	var hp_before := int(duel.enemy_hp)
	var armor_before := int(duel.enemy_armor)
	var acc: Dictionary = duel.combat._new_acc()
	var counts: Dictionary = duel.combat._phase_symbols(acc)
	duel.combat._phase_defense(acc)
	duel.combat._phase_counter(counts, acc)
	duel.combat._apply_patterns(acc)
	duel.combat._apply_circuits(acc, counts)
	duel.combat._phase_attack(counts, acc)
	duel.combat._phase_migrated_status(acc)
	duel.combat._phase_skill_status(acc)
	duel.combat._capture_enemy_preview(hp_before, armor_before)
	duel.hud.hold_enemy_preview()
	duel.last_settlement_acc = acc.duplicate(true)

	# 伤害事件：present 会 drain 账本，先在结算后、表现前快照（只读）。
	var events_before: Array = duel.damage_ledger.events.duplicate(true)
	# 等价字段在「结算完成、表现开始前」快照：skip 关的真实等待期间，房间机制/状态
	# 仍可能按帧 tick（与合并表现无关），表现后再读会引入实时漂移。
	var settle_player_shield := int(duel.player_shield)
	var settle_enemy_hp := int(duel.enemy_hp)
	var settle_enemy_armor := int(duel.enemy_armor)
	var settle_enemy_status: Dictionary = duel.enemy_status.duplicate(true)
	var rows: Array = duel.combat._shield_group_rows(duel.combat._shield_reels(), acc)

	await duel.combat._present_turn(acc, counts)

	var rng_after: Array = []
	for i in 5:
		rng_after.append(randi())
	var count_keys: Array[String] = []
	for k in counts.keys():
		count_keys.append(String(k))
	count_keys.sort()
	var snap: Dictionary = duel.combat.presentation_snapshot()
	var popup_text := String(duel.combat.shield_present_last_text)
	var out := {
		"player_shield": settle_player_shield,
		"enemy_hp": settle_enemy_hp,
		"enemy_armor": settle_enemy_armor,
		"enemy_status": settle_enemy_status,
		"acc_dmg": int(acc.get("dmg", 0)),
		"acc_shield": float(acc.get("shield", 0.0)),
		"acc_status": acc.get("status_stacks", {}).duplicate(true),
		"acc_lines": (acc.get("lines", []) as Array).duplicate(),
		"damage_events": events_before,
		"count_keys": count_keys,
		"rng": rng_after,
		"planned": float(snap["planned_turn"]),
		"shield_planned": float(snap["shield_turn"]),
		"groups": int(duel.combat.shield_present_groups_turn),
		"cells": int(duel.combat.shield_present_cells_turn),
		"popup_text": popup_text,
		"popup_n": _popup_n(popup_text),
		"rows": rows,
	}
	if fresh:
		duel.queue_free()
		await get_tree().process_frame
	return out


func _popup_n(text: String) -> int:
	if not text.begins_with("护盾 +"):
		return 0
	return int(text.trim_prefix("护盾 +"))


func _set_card(duel: DuelController, reel: int, sym_id: String, elem: String, src: String) -> void:
	duel.grid[reel][0] = load("res://resources/symbols/" + sym_id + ".tres")
	duel.grid_elem[reel][0] = elem
	duel.reel_system._set_grid_src(reel, 0, src)


func _compare_outcome(a: Dictionary, b: Dictionary, label: String) -> void:
	for key in ["player_shield", "enemy_hp", "enemy_armor", "enemy_status",
			"acc_dmg", "acc_shield", "acc_status", "acc_lines", "damage_events",
			"count_keys", "rng"]:
		_check(str(a[key]) == str(b[key]),
			"%s：%s 一致（%s vs %s）" % [label, key, str(a[key]), str(b[key])])


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
