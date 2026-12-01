extends Node

# ============================================================================
# T3-M0 B 组（2026-11-28）：表现等待只读累计器的等价与对账验收。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3m0_hook_equivalence_test.tscn
#
# 验收（B5）：
#   1. 钩子开启 / 关闭，同一固定输入同一 seed：护盾总量、伤害、状态事件、
#      符号结果、RNG 状态逐项一致（记账不碰结算）。
#   2. planned 与 presentation_skip 开关无关：skip 开/关两次运行 planned 相等。
#   3. skip 开时 actual 显著更小（实测 0），duration 走 process_frame。
#   4. skipped = planned - actual 对得上账。
# 固定输入：fire_sword + flame_staff，三格 ember_ward / fire_slash / burn，
# 同源按武器标注；seed 固定 20261128。只读，不改任何结算/RNG/时长。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"
const SEED := 20261128

var _duel: DuelController
var _checks := 0
var _fails := 0


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	_duel = scene.instantiate() as DuelController
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	_duel.selected_loadout.assign([FIRE_SWORD, FLAME_STAFF])
	_duel.selected_consumables.clear()
	_duel.selected_skills.clear()
	_duel.selected_charms.clear()
	_duel._confirm_loadout()
	await get_tree().process_frame

	var base := await _run_case(false, true)    # 钩子开、不跳过
	var skip_on := await _run_case(true, true)  # 钩子开、跳过
	var hook_off := await _run_case(true, false)  # 钩子关、跳过

	# 1. 钩子开/关：结算结果与 RNG 逐项一致。
	# 两次都在 skip 开启下比较：skip 关会真实等待 2 秒级时间，期间敌人身上
	# 已施加的燃烧等状态会照常 tick，改变 HP；这是实时演出副作用，不是结算差异，
	# 因此跨 skip 只比较 planned/actual（第 2–4 点），不再比较 HP 等结算字段。
	_compare_outcome(skip_on, hook_off, "钩子开 vs 关（skip 开）")

	# 2. planned 与 skip 开关无关。
	var p_off := float(base["snapshot"]["planned_run"])
	var p_on := float(skip_on["snapshot"]["planned_run"])
	_check(is_equal_approx(p_off, p_on),
		"planned 与 skip 开关无关（skip 关 %.3fs / 开 %.3fs）" % [p_off, p_on])
	_check(p_off > 0.0, "planned 非零（%.3fs）" % p_off)

	# 3. skip 开时 actual 显著更小。
	var a_off := float(base["snapshot"]["actual_waited"])
	var a_on := float(skip_on["snapshot"]["actual_waited"])
	_check(a_off > 0.0, "skip 关 actual > 0（%.3fs）" % a_off)
	_check(a_on == 0.0, "skip 开 actual == 0（实测 %.3fs）" % a_on)
	_check(a_on < a_off * 0.1, "skip 开 actual 显著更小（%.3f vs %.3f）" % [a_on, a_off])

	# 4. skipped = planned - actual 对账；skip 开时 skipped 等于全部 planned。
	var s_off := float(base["snapshot"]["skipped_seconds"])
	var s_on := float(skip_on["snapshot"]["skipped_seconds"])
	_check(is_equal_approx(s_off + a_off, p_off),
		"skip 关对账 skipped+actual=planned（%.3f+%.3f=%.3f）" % [s_off, a_off, p_off])
	_check(is_equal_approx(s_on + a_on, p_on),
		"skip 开对账 skipped+actual=planned（%.3f+%.3f=%.3f）" % [s_on, a_on, p_on])
	_check(is_equal_approx(s_on, p_on), "skip 开 skipped == planned（%.3f）" % s_on)

	# 关闭钩子时不记账，但 planned 相关字段全 0（行为无变化）。
	var h_snap: Dictionary = hook_off["snapshot"]
	_check(not bool(h_snap["enabled"])
		and float(h_snap["planned_run"]) == 0.0
		and float(h_snap["actual_waited"]) == 0.0,
		"钩子关闭：只停止记账（planned/actual 均 0）")

	print("T3M0HOOK|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


func _run_case(skip: bool, hook: bool) -> Dictionary:
	# 复位战斗状态到同一固定起点（不改任何数值常量）。
	_duel.enemy_hp = 5000
	_duel.enemy_hp_max = 5000
	_duel.enemy_armor = 10
	_duel.player_hp = 100
	_duel.player_hp_max = 100
	_duel.player_shield = 0
	_duel.charge_points = 0
	_duel.enemy_status.clear()
	_duel.enemy_status_pending.clear()
	_duel.damage_ledger.begin(0, 0)
	_duel.combat.presentation_timing_enabled = hook
	_duel.combat.presentation_begin_run()
	_duel.combat._reset_turn_state()
	_duel.presentation_skip = skip

	_set_card(0, "ember_ward", "fire", FIRE_SWORD)
	_set_card(1, "fire_slash", "fire", FIRE_SWORD)
	_set_card(2, "burn", "fire", FLAME_STAFF)

	seed(SEED)
	var hp_before := int(_duel.enemy_hp)
	var armor_before := int(_duel.enemy_armor)
	# 夹具确定性：显式声明无冻结列，避免 _boot() 随机房间残留（2026-12-01）。
	_duel.frozen_cols.clear()
	var acc: Dictionary = _duel.combat._new_acc()
	var counts: Dictionary = _duel.combat._phase_symbols(acc)
	_duel.combat._phase_defense(acc)
	_duel.combat._phase_counter(counts, acc)
	_duel.combat._apply_patterns(acc)
	_duel.combat._apply_circuits(acc, counts)
	_duel.combat._phase_attack(counts, acc)
	_duel.combat._phase_migrated_status(acc)
	_duel.combat._phase_skill_status(acc)
	_duel.combat._capture_enemy_preview(hp_before, armor_before)
	_duel.hud.hold_enemy_preview()
	_duel.last_settlement_acc = acc.duplicate(true)

	await _duel.combat._present_turn(acc, counts)

	var rng_after: Array = []
	for i in 5:
		rng_after.append(randi())
	var count_keys: Array[String] = []
	for k in counts.keys():
		count_keys.append(String(k))
	count_keys.sort()
	return {
		"player_shield": int(_duel.player_shield),
		"enemy_hp": int(_duel.enemy_hp),
		"enemy_armor": int(_duel.enemy_armor),
		"enemy_status": _duel.enemy_status.duplicate(true),
		"acc_dmg": int(acc.get("dmg", 0)),
		"acc_shield": float(acc.get("shield", 0.0)),
		"acc_status": acc.get("status_stacks", {}).duplicate(true),
		"acc_lines": (acc.get("lines", []) as Array).duplicate(),
		"count_keys": count_keys,
		"rng": rng_after,
		"snapshot": _duel.combat.presentation_snapshot(),
	}


func _set_card(reel: int, sym_id: String, elem: String, src: String) -> void:
	_duel.grid[reel][0] = load("res://resources/symbols/" + sym_id + ".tres")
	_duel.grid_elem[reel][0] = elem
	_duel.reel_system._set_grid_src(reel, 0, src)


func _compare_outcome(a: Dictionary, b: Dictionary, label: String) -> void:
	for key in ["player_shield", "enemy_hp", "enemy_armor", "enemy_status",
			"acc_dmg", "acc_shield", "acc_status", "acc_lines", "count_keys", "rng"]:
		_check(str(a[key]) == str(b[key]),
			"%s：%s 一致（%s vs %s）" % [label, key, str(a[key]), str(b[key])])


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
