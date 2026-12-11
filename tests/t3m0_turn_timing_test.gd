extends Node

# ============================================================================
# T3-M0 C 组（2026-11-28）：固定回合表——护盾格数 vs 护盾段 planned 时长。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3m0_turn_timing_test.tscn
#
# 固定构筑 4 种、每种预注册 1 个种子、固定 12 回合；转轮输入按种子从真实转轮带取格
# （与 t3_phase3 同法，确定性），结算走真实阶段链，表现走 _present_turn（skip 开，
# 只把等待压到 0，planned 仍在 skip 判断之前累计）。
# 断言：每回合 planned > 0；护盾段 planned ==（有盾则 0.32s，否则 0）。
# T3-M1 起 ≥2 护盾格合并为一次短等待（T4 起 0.32s，单盾格同样 0.32s），不再按格数线性累加。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const TestRooms := preload("res://tests/helpers/test_rooms.gd")
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"
const HOLY_SWORD := "res://resources/weapon_templates/holy_sword.tres"
const DAWN_BOW := "res://resources/weapon_templates/dawn_bow.tres"
const NIGHT_SCYTHE := "res://resources/weapon_templates/night_scythe.tres"
const SHADOW_DAGGER := "res://resources/weapon_templates/shadow_dagger.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const BATTLE_AXE := "res://resources/weapon_templates/battle_axe.tres"

const TURNS := 12
const CELL_STEP := 0.32

# 预注册：构筑 → 种子（跑之前冻结，写入 docs/_evidence 同表）。
const BUILDS := [
	{"id": "F1 火焰剑双火", "weapons": [FIRE_SWORD, FLAME_STAFF], "seed": 20261201},
	{"id": "L1 光系双武器", "weapons": [HOLY_SWORD, DAWN_BOW], "seed": 20261202},
	{"id": "D1 暗系双武器", "weapons": [NIGHT_SCYTHE, SHADOW_DAGGER], "seed": 20261203},
	{"id": "N1 无盾", "weapons": [IRON_SWORD, BATTLE_AXE], "seed": 20261204},
]

var _duel: DuelController
var _rng := RandomNumberGenerator.new()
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
	_duel.selected_consumables.clear()
	_duel.selected_skills.clear()
	_duel.selected_charms.clear()

	for b in BUILDS:
		await _measure_build(b)

	# A1：守卫放在计时循环之后，避免影响既有 96 条 planned 读数与随机流顺序。
	_test_heal_sfx_hold()

	print("T3M0TURN|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


func _test_heal_sfx_hold() -> void:
	# 防常量与素材再次脱钩：素材可加载、时长合理、停留覆盖可听主体。
	const HEAL_SFX_PATH := "res://assets/audio/reel/sym_heal.wav"
	var stream = load(HEAL_SFX_PATH)
	_check(stream != null and stream is AudioStreamWAV,
		"治愈音素材可加载且为 AudioStreamWAV（%s）" % HEAL_SFX_PATH)
	var length := 0.0
	if stream is AudioStreamWAV:
		length = float((stream as AudioStreamWAV).get_length())
	_check(length >= 1.40 and length <= 1.60,
		"治愈音素材时长在 1.40–1.60s（实测 %.3fs）" % length)
	var hold := float(CombatSystem.HEAL_SFX_HOLD)
	var cells := float(CombatSystem.CELL_PRESENT_STEP)
	# 0.06s 为允许的衰减尾重叠；当前 1.45 vs 1.50 恰通过。
	_check(hold >= length - 0.06,
		"HEAL_SFX_HOLD 停留未覆盖素材时长（hold %.2fs，素材 %.2fs，允许尾差 0.06s）" % [hold, length])
	_check(hold > cells,
		"HEAL_SFX_HOLD 必须大于逐格间隔（hold %.2fs > cells %.2fs）" % [hold, cells])
	print("T3M0|HEALSFX|hold=%.2f|len=%.2f|cells=%.2f" % [hold, length, cells])


func _measure_build(b: Dictionary) -> void:
	var id := String(b["id"])
	# 全局 RNG 与独立 RNG 都按预注册种子重置：build_strips 走全局，取格走独立。
	seed(int(b["seed"]))
	_equip(b["weapons"] as Array)
	_rng.seed = int(b["seed"])
	_duel.enemy_hp = 999999
	_duel.enemy_hp_max = 999999
	_duel.player_hp = 999999
	_duel.player_hp_max = 999999
	_duel.player_shield = 0
	_duel.enemy_element = "none"
	_duel.enemy_armor = 0
	_duel.combat.presentation_begin_run()
	# T3M0_MERGE=0：临时关闭 T3-M1 护盾合并（仅表现层），用于复核 M0 逐格基线。
	_duel.combat.shield_merge_enabled = OS.get_environment("T3M0_MERGE") != "0"

	print("=== %s（seed %d）===" % [id, int(b["seed"])])
	print("T3M0TURN|%s|turn|shield_cells|planned_s|shield_planned_s" % id)
	var total_cells := 0
	var total_planned := 0.0
	var total_shield := 0.0
	for t in range(TURNS):
		_draw_from_strips()
		_duel.enemy_armor = 0
		_duel.enemy_element = "none"
		var acc: Dictionary = _duel.combat._new_acc()
		_duel.combat._reset_turn_state()
		var counts: Dictionary = _duel.combat._phase_symbols(acc)
		_duel.combat._phase_defense(acc)
		_duel.combat._phase_counter(counts, acc)
		_duel.combat._apply_patterns(acc)
		_duel.combat._apply_circuits(acc, counts)
		_duel.combat._phase_attack(counts, acc)
		_duel.combat._phase_migrated_status(acc)
		_duel.combat._phase_skill_status(acc)
		_duel.last_settlement_acc = acc.duplicate(true)

		var shield_cells := 0
		for reel in DuelController.REELS:
			if _duel.combat._cell_kind(reel) == "shield":
				shield_cells += 1

		_duel.presentation_skip = true
		await _duel.combat._present_turn(acc, counts)
		var snap: Dictionary = _duel.combat.presentation_snapshot()
		var planned := float(snap["planned_turn"])
		var shield_planned := float(snap["shield_turn"])

		print("T3M0TURN|%s|%d|%d|%.2f|%.2f" % [id, t + 1, shield_cells, planned, shield_planned])
		_check(planned > 0.0, "%s 回合%d planned > 0（%.2fs）" % [id, t + 1, planned])
		var expected_shield := CELL_STEP if shield_cells > 0 else 0.0
		if not _duel.combat.shield_merge_enabled:
			expected_shield = CELL_STEP * float(shield_cells)   # M0 逐格路径（复核用）
		_check(is_equal_approx(shield_planned, expected_shield),
			"%s 回合%d 护盾段 planned = %.2fs（盾格 %d，实测 %.2fs）" % [
				id, t + 1, expected_shield, shield_cells, shield_planned])
		total_cells += shield_cells
		total_planned += planned
		total_shield += shield_planned

	print("T3M0TURNSUM|%s|盾格 %d|planned %.2fs|护盾段 %.2fs|占比 %.1f%%" % [
		id, total_cells, total_planned, total_shield,
		100.0 * total_shield / maxf(0.001, total_planned)])


func _equip(weapons: Array) -> void:
	_duel.selected_loadout.clear()
	for w in weapons:
		_duel.selected_loadout.append(String(w))
	_duel.selected_consumables.clear()
	_duel.selected_skills.clear()
	_duel.selected_charms.clear()
	_duel._confirm_loadout()
	# 节点模式确认配装不再自动开首房：build_strips/取格都依赖真实战斗房已建好的条带。
	TestRooms.start_battle(_duel)
	_duel.frozen_cols.clear()
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_chaos = false


func _draw_from_strips() -> void:
	_duel.reel_system.build_strips()
	var strips: Array = _duel.reel_system.reel_strips
	for c in 3:
		var strip: Array = strips[c] if strips.size() > c else []
		if strip.is_empty():
			continue
		var cell: Array = strip[_rng.randi_range(0, strip.size() - 1)]
		_duel.grid[c][0] = cell[0]
		_duel.grid_elem[c][0] = String(cell[1]) if cell.size() > 1 else "none"
		var src := String(cell[2]) if cell.size() > 2 else ""
		_duel.reel_system._set_grid_src(c, 0, src)


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
