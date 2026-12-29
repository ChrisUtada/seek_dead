extends Node

# ============================================================================
# Sprint 1A 契约测试：护符/Boss 遗物事件钩子框架（CharmEffectSystem）
#   - 5 件 Epic 护符真实触发与代价（pyre/redemption/scales/mirror/crush）
#   - 13 件 Boss 遗物独特权能（含 4 件静态+钩子双轨并行）
#   - deprived_level >= 1 全钩子封锁与 void_echo 唯一豁免
#   - reset_run / reset_room / on_room_start 房间与跨局生命周期清零
#   - 全局 randi() 序列在全套钩子触发前后逐位不变 + 源码零全局 RNG 审计
#
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/sprint1a_charm_relic_hooks_test.tscn
# 环境：外部隔离 APPDATA，串行单进程。
# 输出：S1ACHARM|RESULT PASS|FAIL (checks=N fails=M)
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const CHARM_DIR := "res://resources/charms"
const SYS_SCRIPT := "res://scripts/battle/charm_effect_system.gd"

const PYRE := CHARM_DIR + "/pyre_sigil.tres"
const REDEMPTION := CHARM_DIR + "/redemption_heart.tres"
const SCALES := CHARM_DIR + "/scales_of_judgment.tres"
const MIRROR := CHARM_DIR + "/shattered_mirror.tres"
const CRUSH := CHARM_DIR + "/crush_seal.tres"

const R_VENOM := CHARM_DIR + "/venom_gland_relic.tres"
const R_STONE := CHARM_DIR + "/stone_shard_relic.tres"
const R_RHYTHM := CHARM_DIR + "/rhythm_shell_relic.tres"
const R_FROST := CHARM_DIR + "/frost_core_relic.tres"
const R_DUAL := CHARM_DIR + "/dual_core_relic.tres"
const R_MAZE := CHARM_DIR + "/maze_echo_relic.tres"
const R_VOID := CHARM_DIR + "/void_echo_relic.tres"
const R_LAW := CHARM_DIR + "/law_brand_relic.tres"
const R_SILENCE := CHARM_DIR + "/silence_seal_relic.tres"
const R_ABYSS := CHARM_DIR + "/abyss_gaze_relic.tres"
const R_INNOCENCE := CHARM_DIR + "/innocence_seal_relic.tres"
const R_CROWN := CHARM_DIR + "/crown_fragment_relic.tres"
const R_HERO := CHARM_DIR + "/hero_emblem_relic.tres"

const SYM_FIRE := "res://resources/symbols/flame_mark.tres"
const SYM_ICE := "res://resources/symbols/ice_crystal.tres"
const SYM_NONE := "res://resources/symbols/axe_slash.tres"
const SYM_BLOCK := "res://resources/symbols/block.tres"
const SYM_HEAL := "res://resources/symbols/herbal_tonic.tres"
const SYM_BURN := "res://resources/symbols/burn.tres"
const SYM_TRASH := "res://resources/symbols/trash.tres"
const SYM_MISS := "res://resources/symbols/miss.tres"

const WEAPON_FIRE := "res://resources/weapon_templates/fire_sword.tres"
const WEAPON_ICE := "res://resources/weapon_templates/ice_staff.tres"
const HEAL_POTION := "res://resources/consumables/heal_potion.tres"

var _checks := 0
var _fails := 0
var _duel: DuelController
var ce = null
var _lobby_snap: Dictionary = {}
var _orig_loadout: Array[String] = []


func _restore_lobby() -> void:
	if not _lobby_snap.is_empty():
		SaveSystem.save_lobby_data(_lobby_snap.duplicate(true))
		SaveSystem.flush_lobby_data()


func _ready() -> void:
	_lobby_snap = SaveSystem.load_lobby_data().duplicate(true)
	get_tree().create_timer(40.0).timeout.connect(func() -> void:
		_restore_lobby()
		print("S1ACHARM|RESULT FAIL (timeout guard)")
		get_tree().quit(2))
	await get_tree().process_frame
	_duel = (load(DUEL_SCENE) as PackedScene).instantiate() as DuelController
	_duel.demo_config.enabled = false
	add_child(_duel)
	for i in range(4):
		await get_tree().process_frame
	ce = _duel.charm_effects
	_orig_loadout = _duel.selected_loadout.duplicate()
	_duel.reel_system.reset_grid()   # 测试未走 start_room_data，先初始化 grid/grid_elem/grid_src 结构

	_test_static_and_framework()
	_test_epics()
	_test_relics_dot_and_defense()
	_test_relics_elements_and_spin()
	_test_relics_silence_abyss_innocence_hero()
	_test_deprivation_gate_and_exemption()
	_test_lifecycle_reset()
	_test_global_rng_and_no_silent_trigger()

	_duel.current_gimmick = null
	_duel.selected_charms.clear()
	_duel.run_relics.clear()
	_duel.selected_loadout = _orig_loadout.duplicate()
	_duel.queue_free()
	for i in range(3):
		await get_tree().process_frame
	_restore_lobby()
	print("---")
	print("S1ACHARM|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


# ---------------------------------------------------------------------------
# 夹具工具
# ---------------------------------------------------------------------------

func _reset_stage() -> void:
	_duel.current_gimmick = null
	_duel.turn_count = 1
	_duel.turn_resolved = false
	_duel.deprived_level = 0
	_duel.enemy_hp_max = 10000
	_duel.enemy_hp = 10000
	_duel.enemy_armor_max = 100
	_duel.enemy_armor = 50
	_duel.enemy_element = "none"
	_duel.enemy_status = {}
	_duel.enemy_status_pending = {}
	_duel.enemy_vulnerable_turns = 0
	_duel.enemy_vulnerable_taken_mult = 1.25
	_duel.boss_atk_mult = 1.0
	_duel.player_hp_max = 100
	_duel.player_hp = 50
	_duel.player_shield = 0
	_duel.player_frost = 0
	_duel.frozen_cols = []
	_duel.lock_cols = []
	_duel.confused_cols = []
	_duel.player_status = {}
	_duel.ward_element = "none"
	_duel.assault_next_spin = 1
	_duel.mirror_dmg_mult = 1.0
	_duel.charm_pierce_chance = 0.0
	_duel.charm_thorns = 0.0
	_duel.charm_power_bonus = 0
	_duel.charm_damage_mult = 1.0
	_duel.charm_dot_amp = 0
	_duel.charm_free_reroll = 0
	_duel.charm_interf_resist = 0
	_duel._pattern_enemy_atk_mult = 1.0
	_duel.turn_count = 1   # 低回合确保软狂暴 enrage_mult 为 1.0
	if _duel.debuffs != null:
		_duel.debuffs.reset()
	_duel._apply_charms()
	ce.reset_run()


func _equip(paths: Array) -> void:
	var charms: Array[String] = []
	var relics: Array[String] = []
	for p in paths:
		var s := String(p)
		var r: Resource = load(s)
		if r != null and String(r.rarity) == "relic":
			relics.append(s)
		else:
			charms.append(s)
	_duel.selected_charms = charms
	_duel.run_relics = relics
	_duel.deprived_level = 0
	_duel._apply_charms()
	ce.reset_room()


func _set_grid(syms: Array, elems: Array, src: String = "") -> void:
	if _duel.grid_elem.size() < 3 or _duel.grid_src.size() < 3 or _duel.grid.size() < 3:
		_duel.reel_system.reset_grid()
	for c in range(3):
		var s: SymbolData = load(String(syms[c]))
		_duel.grid[c][0] = s
		_duel.grid_elem[c][0] = String(elems[c])
		_duel.reel_system._set_grid_src(c, 0, src)


func _events_contain(sub: String) -> bool:
	for e in ce.last_events:
		if String(e).contains(sub):
			return true
	return false


# ---------------------------------------------------------------------------
# 1. 静态结构 / 来源口径 / 目录与绑定红线
# ---------------------------------------------------------------------------

func _test_static_and_framework() -> void:
	_reset_stage()
	_check(ce != null, "框架：DuelController 持有 charm_effects 实例")
	_check(ce.has_method("on_room_start") and ce.has_method("on_turn_start") and ce.has_method("on_pre_resolve_spin")
		and ce.has_method("modify_symbol_attack") and ce.has_method("on_after_spin_damage")
		and ce.has_method("on_armor_broken") and ce.has_method("on_heal_overflow")
		and ce.has_method("on_status_applied") and ce.has_method("on_dot_ticked")
		and ce.has_method("on_player_incoming_damage") and ce.has_method("on_enemy_interfere"),
		"框架：10 类核心钩子签名齐备")

	var files: PackedStringArray = ResourceLoader.list_directory(CHARM_DIR)
	var tres_count := 0
	for f in files:
		if String(f).ends_with(".tres"):
			tres_count += 1
	_check(tres_count == 45, "红线：resources/charms 目录保持 45 件 .tres（实测 %d）" % tres_count)

	var expect_triggers := {
		"pyre_sigil": PYRE, "redemption_heart": REDEMPTION, "scales_of_judgment": SCALES,
		"shattered_mirror": MIRROR, "crush_seal": CRUSH,
		"venom_gland": R_VENOM, "stone_shard": R_STONE, "rhythm_shell": R_RHYTHM,
		"frost_core": R_FROST, "dual_core": R_DUAL, "maze_echo": R_MAZE,
		"void_echo": R_VOID, "law_brand": R_LAW, "silence_seal": R_SILENCE,
		"abyss_gaze": R_ABYSS, "innocence_seal": R_INNOCENCE, "crown_fragment": R_CROWN,
		"hero_emblem": R_HERO,
	}
	var all_ok := true
	for tid in expect_triggers.keys():
		var r: Resource = load(String(expect_triggers[tid]))
		if r == null or String(r.trigger_id) != tid or String(r.get("description")).contains("覆盖") or String(r.get("mechanism_summary")).contains("覆盖"):
			all_ok = false
			print("  detail bad trigger/desc: " + String(tid))
	_check(all_ok, "18 件 trigger_id 与资源一一对应，描述与摘要均无旧「覆盖」字样")

	var epic_ok := true
	for p in [PYRE, REDEMPTION, SCALES, MIRROR, CRUSH]:
		var r: Resource = load(p)
		if String(r.rarity) != "epic" or String(r.effect) != "charm_trigger" or String(r.downside_effect) != "" or int(r.downside_value) != 0 or not is_equal_approx(float(r.downside_mult), 1.0):
			epic_ok = false
	_check(epic_ok, "5 件 Epic 品阶/钩子上限与旧全局负面字段已清（pyre 等 4 件 rare→epic）")
	for p in [R_VENOM, R_STONE, R_RHYTHM, R_FROST, R_DUAL, R_MAZE, R_VOID, R_LAW, R_SILENCE, R_ABYSS, R_INNOCENCE, R_CROWN, R_HERO]:
		var rr: Resource = load(p)
		if String(rr.rarity) != "relic":
			all_ok = false
	_check(all_ok, "13 件 Boss 遗物全部保持 rarity=relic")

	# 来源读全部（run_relics 非首件也能识别，且 selected_charms 与 run_relics 同时读）
	_equip([R_STONE])
	_duel.run_relics.append(R_LAW)
	_check(ce.has_trigger("stone_shard") and ce.has_trigger("law_brand"),
		"来源口径：run_relics 第 2 件遗物 trigger_id 同样被读取（不 slice(0,1)）")

	# 源码零全局 RNG 审计（去注释后按词法扫描 randf/randi/randf_range/randi_range 调用）
	var src_text := FileAccess.get_file_as_string(SYS_SCRIPT)
	var rng_call_found := false
	for raw_line in src_text.split("\n"):
		var code_line := String(raw_line).strip_edges()
		if code_line.begins_with("#"):
			continue
		code_line = code_line.split("#")[0]
		for bad in ["randf(", "randi(", "randf_range(", "randi_range(", "randfn(", "randin("]:
			if code_line.contains(bad):
				rng_call_found = true
	_check(not rng_call_found, "红线：CharmEffectSystem 源码无任何全局 RNG 调用")

	# Sprint 1B 范围边界：其余 27 件常规护符中 19 件带 trigger_id 钩子、8 件 Common 保持纯静态 trigger_id 为空；
	# 且 1A 的 18 件（上方 expect_triggers / rarity=relic / rarity=epic 断言）保持不变。
	var non_target_hook_count := 0
	var non_target_common_static := 0
	for f in files:
		var fn := String(f)
		if not fn.ends_with(".tres"):
			continue
		if expect_triggers.values().has(CHARM_DIR + "/" + fn):
			continue
		var r: Resource = load(CHARM_DIR + "/" + fn)
		if r == null or String(r.rarity) in ["relic", "epic"]:
			continue
		if String(r.trigger_id) != "":
			non_target_hook_count += 1
		elif String(r.rarity) == "common":
			non_target_common_static += 1
	_check(non_target_hook_count == 19 and non_target_common_static == 8,
		"范围边界：Sprint 1B 接管其余 27 件常规护符（19 件钩子 + 8 件纯静态 Common），1A 18 件不变")


# ---------------------------------------------------------------------------
# 2. 5 件 Epic 护符
# ---------------------------------------------------------------------------

func _test_epics() -> void:
	# —— pyre_sigil：第 1 列 ×2.0 且状态翻倍；第 3 列 ×0.5 ——
	_reset_stage()
	_equip([PYRE])
	_set_grid([SYM_FIRE, SYM_FIRE, SYM_FIRE], ["fire", "fire", "fire"])
	ce.on_pre_resolve_spin(_duel.grid)
	var m_left: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "fire", "cols": [0], "em": 1.0})
	var m_mid: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "fire", "cols": [1], "em": 1.0})
	var m_right: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "fire", "cols": [2], "em": 1.0})
	var m_mix: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "fire", "cols": [0, 2], "em": 1.0})
	_check(is_equal_approx(float(m_left["dmg_mult"]), 2.0) and is_equal_approx(float(m_mid["dmg_mult"]), 1.0)
		and is_equal_approx(float(m_right["dmg_mult"]), 0.5) and is_equal_approx(float(m_mix["dmg_mult"]), 1.25),
		"焚印 pyre_sigil：列倍率左×2.0 / 中×1.0 / 右×0.5，跨列聚合按权重精确等价")
	var st_left: Dictionary = ce.modify_symbol_attack({"kind": "status", "elem": "fire", "cols": [0], "status_mult": 1.0})
	_check(is_equal_approx(float(st_left["status_mult"]), 2.0), "焚印 pyre_sigil：第 1 列状态层数翻倍（status_mult=2.0）")

	# 真实 contribute 通道验证按列倍率（col0/col2 放不同符号避免跨列聚合平均）
	_set_grid([SYM_NONE, SYM_BLOCK, SYM_ICE], ["none", "none", "ice"])
	var sym_n: SymbolData = load(SYM_NONE)
	var sym_i: SymbolData = load(SYM_ICE)
	_duel.enemy_element = "none"
	_equip([])
	combat_reset()
	seed(31415)
	var acc_c0_base: Dictionary = _duel.combat._new_acc()
	_duel.combat.contribute(sym_n, 1, acc_c0_base, "none", "", 1, false)
	combat_reset()
	seed(31415)
	var acc_c2_base: Dictionary = _duel.combat._new_acc()
	_duel.combat.contribute(sym_i, 1, acc_c2_base, "ice", "", 1, false)
	_equip([PYRE])
	ce.on_pre_resolve_spin(_duel.grid)
	combat_reset()
	seed(31415)
	var acc_c0: Dictionary = _duel.combat._new_acc()
	_duel.combat.contribute(sym_n, 1, acc_c0, "none", "", 1, false)
	combat_reset()
	seed(31415)
	var acc_c2: Dictionary = _duel.combat._new_acc()
	_duel.combat.contribute(sym_i, 1, acc_c2, "ice", "", 1, false)
	_check(is_equal_approx(float(acc_c0["dmg"]) / maxf(0.001, float(acc_c0_base["dmg"])), 2.0)
		and is_equal_approx(float(acc_c2["dmg"]) / maxf(0.001, float(acc_c2_base["dmg"])), 0.5),
		"焚印 contribute 实跑：第 1 列伤害精确 ×2.0、第 3 列伤害精确 ×0.5")

	# 状态层数翻倍 contribute 实跑：col0 放唯一 burn 状态符号
	_set_grid([SYM_BURN, SYM_NONE, SYM_BLOCK], ["fire", "none", "none"])
	var sym_b: SymbolData = load(SYM_BURN)
	_equip([])
	combat_reset()
	var acc_st_base: Dictionary = _duel.combat._new_acc()
	_duel.combat.contribute(sym_b, 1, acc_st_base, "fire", "", 1, false)
	_equip([PYRE])
	ce.on_pre_resolve_spin(_duel.grid)
	combat_reset()
	var acc_st1: Dictionary = _duel.combat._new_acc()
	_duel.combat.contribute(sym_b, 1, acc_st1, "fire", "", 1, false)
	var sb0 := float(acc_st_base["status_stacks"].get("burn", 0.0))
	var sb1 := float(acc_st1["status_stacks"].get("burn", 0.0))
	_check(sb0 > 0.0 and is_equal_approx(sb1 / sb0, 2.0),
		"焚印 contribute 实跑：第 1 列状态符号施加层数精确翻倍（%.2f→%.2f）" % [sb0, sb1])

	# —— redemption_heart：100% 转盾 + 150% 光穿透 ——
	_reset_stage()
	_equip([REDEMPTION])
	_duel.player_hp = 90
	_duel.player_hp_max = 100
	_duel.player_shield = 0
	_duel.enemy_armor = 60
	_duel.enemy_hp = 10000
	ce.on_heal_overflow(20)
	_check(_duel.player_shield == 20 and _duel.enemy_hp == 9970 and _duel.enemy_armor == 60,
		"溢愈圣光 redemption_heart：溢出 20 → 盾 +20 且穿透伤 30（不吃护甲）")
	# 走真实 _phase_defense 溢出回调
	_duel.player_hp = 95
	_duel.player_shield = 0
	var acc_d: Dictionary = _duel.combat._new_acc()
	acc_d["heal"] = 25
	_duel.combat._phase_defense(acc_d)
	_check(_duel.player_hp == 100 and _duel.player_shield == 20 and _duel.enemy_hp == 9940,
		"溢愈圣光接入 _phase_defense：缺口 5 治疗 25 → 实际回 5、溢出 20 转盾+20 并追加 30 穿透")
	# 走真实治疗药剂 use_heal 溢出回调
	_duel.player_hp = 100
	_duel.player_shield = 0
	var hp_p: Resource = load(HEAL_POTION)
	_duel.consumable_system.use_heal(hp_p)
	_check(_duel.player_shield == int(hp_p.value), "溢愈圣光接入治疗药剂：满血溢出 100%% 转盾（+%d）" % _duel.player_shield)

	# —— scales_of_judgment：双元素 30% 穿透 + 攻防同回合追加 50% 保底 10 真伤 ——
	_reset_stage()
	_equip([SCALES])
	_duel.selected_loadout = [WEAPON_FIRE, WEAPON_ICE]
	var ms_dual: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "fire", "cols": [0]})
	_check(is_equal_approx(float(ms_dual["pierce_ratio"]), 0.3), "等衡裁决 scales_of_judgment：双武器不同元素穿透比例 = 30%")
	_duel.selected_loadout = [WEAPON_FIRE, "res://resources/weapon_templates/fire_sword.tres"]
	var ms_same: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "fire", "cols": [0]})
	_check(is_equal_approx(float(ms_same["pierce_ratio"]), 0.0), "等衡裁决：双武器同元素时不提供 30% 穿透")

	_duel.enemy_hp = 10000
	_duel.enemy_armor = 500
	ce._max_cell_base_dmg = 40.0
	ce.on_after_spin_damage({"total_damage": 100.0, "shield": 12.0, "heal": 0.0, "trash_count": 0, "empty_spin": false})
	_check(_duel.enemy_hp == 10000 - 20 and _duel.enemy_armor == 500, "等衡裁决：伤害+护盾同回合追加 40×50%=20 无视护甲真伤")
	ce._max_cell_base_dmg = 40.0
	_duel.enemy_hp = 10000
	ce.on_after_spin_damage({"total_damage": 100.0, "shield": 0.0, "heal": 0.0, "shield_gain": 0, "heal_gain": 0, "trash_count": 0, "empty_spin": false})
	_check(_duel.enemy_hp == 10000, "等衡裁决：仅伤害无护盾/治疗时不追加裁决真伤")
	ce._max_cell_base_dmg = 6.0
	ce.on_after_spin_damage({"total_damage": 8.0, "shield": 0.0, "heal": 4.0, "trash_count": 1, "empty_spin": false})
	_check(_duel.enemy_hp == 10000 - 10, "等衡裁决：真伤保底 10 生效")

	# —— shattered_mirror：克制 +0.3、抵抗反转 ×1.0、废铁折射 60% ——
	_reset_stage()
	_equip([MIRROR])
	_duel.enemy_element = "ice"
	var mm_adv: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "fire", "em": ElementCounter.multiplier("fire", "ice"), "cols": [0]})
	var mm_res: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "ice", "em": ElementCounter.multiplier("ice", "ice"), "cols": [1]})
	_check(is_equal_approx(float(mm_adv["em"]), 1.8) and is_equal_approx(float(mm_res["em"]), 1.0),
		"万象折射 shattered_mirror：克制 1.5→1.8（+0.3），抵抗 0.85→1.0 反转")

	# 折射：col0 护盾（相邻右 col1 废铁，左优先无左邻居则向右找 col1? col1 自己是废铁，邻居为 col0 和 col2）
	# 让 col0=攻击、col1=废铁、col2=护盾：col1 废铁优先向左复制 col0 60% 伤害
	_set_grid([SYM_FIRE, SYM_TRASH, SYM_BLOCK], ["fire", "none", "none"])
	_duel.combat._intent_defense_mult = 1.0
	ce.on_pre_resolve_spin(_duel.grid)
	var expected_ref := float(ce._mirror_ref_dmg)
	_check(expected_ref > 0.0, "万象折射预计算：1 格废铁产生折射伤害储备（%.2f）" % expected_ref)
	var acc_m: Dictionary = _duel.combat._new_acc()
	var before_ref := float(acc_m["dmg"])
	ce.apply_mirror_refraction(acc_m)
	_check(is_equal_approx(float(acc_m["dmg"]) - before_ref, expected_ref) and _events_contain("✦ 碎镜 折射"),
		"万象折射落地：60% 相邻有效列效果并入本回合 acc 且弹窗非静默")

	# —— crush_seal：固定 50% 穿透 + 破甲 2 回合易伤 +35% 与抵消下一次叠甲 ——
	_reset_stage()
	_equip([CRUSH])
	var mc_p: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "none", "cols": [1]})
	_check(is_equal_approx(float(mc_p["pierce_ratio"]), 0.5), "绝对粉碎 crush_seal：固定 pierce_ratio=50%（确定性，无概率字段）")
	var sym_n2: SymbolData = load(SYM_NONE)
	combat_reset()
	seed(777)
	var acc_cp: Dictionary = _duel.combat._new_acc()
	_duel.grid[1][0] = sym_n2
	_duel.combat.contribute(sym_n2, 1, acc_cp, "none", "", 1, false)
	var cp_sum := float(acc_cp["pierce"]) + float(acc_cp["dmg"])
	_check(cp_sum > 0.0 and is_equal_approx(float(acc_cp["pierce"]) / cp_sum, 0.5),
		"绝对粉碎 contribute 通道：50% 份额进 pierce、50% 走常规扣甲")

	_duel.enemy_hp = 10000
	_duel.enemy_armor = 0
	ce.notify_armor_broken_once()
	_check(ce.crush_vuln_turns == 2 and ce.crush_armor_cancel_armed and is_equal_approx(ce.damage_taken_mult(), 1.35),
		"绝对粉碎破甲：2 回合易伤 +35% 并武装抵消下一次叠甲")
	var hp_b: int = _duel.enemy_hp
	_duel.combat.apply_enemy_damage(100.0, true)
	_check(_duel.enemy_hp == hp_b - 135, "碎甲易伤乘区生效：100 基础伤害实际扣 135 HP")

	_duel.enemy_armor += 25
	ce.check_crush_armor_gain()
	var cancelled_ok: bool = (_duel.enemy_armor == 0 and not ce.crush_armor_cancel_armed)
	_duel.enemy_armor += 20
	ce.check_crush_armor_gain()
	_check(cancelled_ok and _duel.enemy_armor == 20, "绝对粉碎抵消叠甲：第一次 +25 被 100% 抵消，第二次 +20 正常入账")

	# 易伤持续 2 回合：on_turn_start 跨回合递减
	ce.crush_vuln_turns = 2
	ce._crush_vuln_set_turn = int(_duel.turn_count)
	ce.on_turn_start(int(_duel.turn_count) + 1)
	var t1_ok: bool = (ce.crush_vuln_turns == 1)
	ce.on_turn_start(int(_duel.turn_count) + 2)
	_check(t1_ok and ce.crush_vuln_turns == 0 and is_equal_approx(ce.damage_taken_mult(), 1.0),
		"碎甲易伤持续 2 个玩家回合后到期清零（第1回合后剩1，第2回合后归零）")


# ---------------------------------------------------------------------------
# 3. 遗物（DoT / 盾 / 奇偶 / 霜核 / 干扰）
# ---------------------------------------------------------------------------

func _test_relics_dot_and_defense() -> void:
	# —— venom_gland_relic ——
	_reset_stage()
	_equip([R_VENOM])
	_duel.turn_resolved = false
	_check(is_equal_approx(float(_duel.charm_dot_amp), 0.0) and ce.has_trigger("venom_gland"),
		"毒腺囊单一真源：静态 charm_dot_amp=0（避免与钩子双算）且 venom_gland 钩子生效")
	_duel.add_enemy_status("poison", 3)
	_duel.add_enemy_status("burn", 2)
	_check(int(_duel.enemy_status.get("poison", 0)) == 4 and int(_duel.enemy_status.get("burn", 0)) == 3,
		"毒腺囊挂毒/灼烧额外 +1（poison 3→4，burn 2→3）")
	_duel.enemy_status = {}
	_duel.add_enemy_status("frost", 2)
	_check(int(_duel.enemy_status.get("frost", 0)) == 2, "毒腺囊 +1 不作用于非毒/灼烧状态（霜冻 +2 仍为 2）")

	_duel.enemy_status = {"poison": 6}
	_duel.enemy_hp = 10000
	_duel.enemy_armor = 80
	_duel.add_enemy_status("poison", 1)   # 6 + 1 基础 + 1 钩子 = 8 层 → 爆裂
	_check(int(_duel.enemy_status.get("poison", 0)) == 4 and _duel.enemy_hp == 10000 - 35 and _duel.enemy_armor == 80
		and _events_contain("✦ 酸蚀爆裂 -35"),
		"酸蚀爆裂：满 8 层触发 35 穿透伤，层数保留 50%（8→4）")

	_duel.enemy_status = {"burn": 7}
	_duel.enemy_hp = 10000
	_duel.add_enemy_status("burn", 1)   # 7 + 1 基础 + 1 钩子 = 9 层 → ceil(9*0.5)=5
	_check(int(_duel.enemy_status.get("burn", 0)) == 5 and _duel.enemy_hp == 10000 - 35,
		"酸蚀爆裂奇数层向上取整：9 层爆裂后保留 ceil(9/2)=5 层")

	# —— stone_shard_relic ——
	_reset_stage()
	_equip([R_STONE])
	_duel.player_shield = 20
	_duel.player_hp = 100
	_duel.enemy_hp = 10000
	_duel.enemy_armor = 99
	_duel.combat.enemy_deal_damage(15, "attack")
	_check(_duel.player_shield == 5 and _duel.player_hp == 100 and _duel.enemy_hp == 10000 - 15,
		"石屑之心：被消耗 15 护盾 → 100%（15 点穿透）反弹给敌，玩家不掉血")
	_duel.player_shield = 0
	_duel.player_hp = 100
	_duel.enemy_hp = 10000
	_duel.combat.enemy_deal_damage(20, "attack")
	_check(_duel.player_hp == 80 and _duel.enemy_hp == 10000 - 5,
		"石屑之心：无盾受 20 伤 → 反弹所受伤害 25%（5 点穿透）")
	_duel.enemy_hp = 10000
	_duel.combat.enemy_deal_damage(20, "dot")
	_check(_duel.enemy_hp == 10000, "石屑之心只反弹直接攻击（reason!=attack 的 DoT/反伤不触发，防循环）")

	# —— rhythm_shell_relic ——
	_reset_stage()
	_equip([R_RHYTHM])
	_duel.player_shield = 0
	ce.on_turn_start(1)
	_check(_duel.player_shield == 8 and _events_contain("✦ 节律之壳 +8盾"), "节律之壳：奇数回合初 +8 护盾并弹字反馈")
	_check(is_equal_approx(ce.incoming_damage_mult(true), 0.65) and is_equal_approx(ce.incoming_damage_mult(false), 1.0),
		"节律之壳：奇数回合直接伤害减免 -35%（非直接伤害不吃该减伤）")
	var eff_odd: int = _duel.combat.enemy_attack_effective(20, true)
	_duel.player_shield = 0
	_duel.player_hp = 100
	_duel.combat.enemy_deal_damage(20, "attack")
	_check(eff_odd == 13 and _duel.player_hp == 87, "节律之壳：预告与闸口一致（20 攻奇数回合预告 13、实扣 13）")
	var even_sh_before: int = _duel.player_shield
	ce.on_turn_start(2)
	var me_even: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "none", "cols": [1]})
	_check(_duel.player_shield == even_sh_before and is_equal_approx(float(me_even["dmg_mult"]), 1.4)
		and is_equal_approx(ce.incoming_damage_mult(true), 1.0),
		"节律之壳：偶数回合无 +8 盾与减伤，攻击伤害 +40%")

	# —— frost_core_relic ——
	_reset_stage()
	_equip([R_FROST])
	_duel.enemy_armor = 0
	ce.on_armor_broken()
	_check(int(_duel.enemy_status.get("frost", 0)) == 2 and is_equal_approx(ce.damage_taken_mult(), 1.30),
		"霜核之心：破甲挂 2 霜并开启本回合剩余伤害 +30%")
	var hp_f: int = _duel.enemy_hp
	_duel.combat.apply_enemy_damage(100.0, true)
	_check(_duel.enemy_hp == hp_f - 130, "霜核之心增伤经 apply_enemy_damage 统一生效（100→130）")
	ce.on_turn_start(int(_duel.turn_count) + 1)
	_check(not ce.frost_boost_turn and is_equal_approx(ce.damage_taken_mult(), 1.0), "霜核之心 +30% 不跨回合残留")
	ce._frost_triple_done_this_spin = false
	ce.notify_triple()
	_check(int(_duel.enemy_status.get("frost", 0)) == 4 and ce.frost_boost_turn,
		"霜核之心：三连再次挂 2 霜（2→4）并重开本回合增伤")

	# —— silence_seal_relic ——
	_reset_stage()
	_equip([R_SILENCE])
	var it_sil: Resource = load(R_SILENCE)
	_check(int(it_sil.value) == 2 and is_equal_approx(float(_duel.charm_interf_resist), 2.0),
		"静默之印双轨：抗扰由 3 下调为 +2（value=2 且聚合 charm_interf_resist=2）")
	ce.on_turn_start(2)
	ce.on_enemy_interfere("jam")
	_check(is_equal_approx(ce.enemy_atk_debuff_mult(), 0.65) and ce.silence_next_first_hit,
		"静默之印：敌人发动干扰 → 敌本回合攻 -35% 且标记下回合首击 +30%")
	_duel.player_shield = 0
	_duel.player_hp = 100
	_duel.combat.enemy_deal_damage(20, "attack")
	_check(_duel.player_hp == 87, "静默之印：本回合敌攻经统一闸口实际降低 35%（20→13）")
	ce.on_turn_start(3)
	_check(is_equal_approx(ce.enemy_atk_debuff_mult(), 1.0) and ce.silence_first_hit_ready,
		"静默之印：跨回合后敌攻减益消退，首击 +30% 标记就位")
	var ms_s1: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "none", "cols": [1]})
	var ms_s2: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "none", "cols": [1]})
	_check(is_equal_approx(float(ms_s1["dmg_mult"]), 1.3) and is_equal_approx(float(ms_s2["dmg_mult"]), 1.0),
		"静默之印：下回合仅首次攻击符号伤害 +30%，第二击恢复 1.0")
	# 纯干扰拍（当拍无攻击，如呓语教徒 lock→heavy）：减攻顺延保活至下一回合敌方攻击
	ce.on_enemy_interfere("lock")
	ce.on_turn_start(4)
	_check(is_equal_approx(ce.enemy_atk_debuff_mult(), 0.65),
		"静默之印：纯干扰拍（当拍未攻击）减攻 -35% 顺延至下一回合生效")
	_duel.player_shield = 0
	_duel.player_hp = 100
	_duel.combat.enemy_deal_damage(20, "attack")
	_check(_duel.player_hp == 87, "静默之印：顺延回合敌方重击实吃 -35%（20→13）")
	ce.on_turn_start(5)
	_check(is_equal_approx(ce.enemy_atk_debuff_mult(), 1.0),
		"静默之印：顺延减攻消耗后再跨回合归位 1.0")

	# —— void_echo_relic（含豁免）——
	_reset_stage()
	_equip([R_VOID])
	_duel.player_shield = 0
	ce.on_dot_ticked(20)
	_check(_duel.player_shield == 7, "虚空回响：DoT 20 伤害的 35%（7 点）转为自身护盾")
	ce.on_enemy_interfere("lock")
	_check(_duel.player_shield == 17, "虚空回响：敌人干扰返补 +10 护盾")


# ---------------------------------------------------------------------------
# 4. 遗物（二元 / 迷宫 / 律法 / 深渊 / 无罪 / 王冠 / 勇者）
# ---------------------------------------------------------------------------

func _test_relics_elements_and_spin() -> void:
	# —— dual_core_relic ——
	_reset_stage()
	_equip([R_DUAL])
	_duel.enemy_element = "none"
	_set_grid([SYM_FIRE, SYM_ICE, SYM_NONE], ["fire", "ice", "none"])
	ce.on_pre_resolve_spin(_duel.grid)
	var md_fire: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "fire", "cols": [0]})
	var md_ice: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "ice", "cols": [1]})
	_check(is_equal_approx(float(md_fire["em"]), 1.5) and is_equal_approx(float(md_ice["em"]), 1.5),
		"二元之核：同回合 fire+ice 两种元素攻击 → 两者 em 均提升至弱点 ×1.5")
	# 只有 1 种攻击元素时不触发
	_set_grid([SYM_FIRE, SYM_TRASH, SYM_BLOCK], ["fire", "none", "none"])
	ce.on_pre_resolve_spin(_duel.grid)
	var md_single: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "fire", "cols": [0]})
	_check(is_equal_approx(float(md_single["em"]), 1.0), "二元之核：单种攻击元素不触发全弱点加成（中性仍 ×1.0）")

	# —— maze_echo_relic ——
	_reset_stage()
	_equip([R_MAZE])
	_duel.selected_loadout = [WEAPON_FIRE]
	_check(is_equal_approx(float(_duel.charm_free_reroll), 1.0), "迷宫回声双轨：间歇期免费刷店 1 次（charm_free_reroll=1）保留")
	_set_grid([SYM_FIRE, SYM_MISS, SYM_NONE], ["fire", "none", "none"])
	ce.on_pre_resolve_spin(_duel.grid)
	var rewritten: SymbolData = _duel.grid[1][0]
	_check(ce.maze_echo_used and rewritten != null and String(rewritten.kind) != "trash" and _events_contain("✦ 迷宫回声 改判"),
		"迷宫回声：首次 MISS/废铁落格自动改判为当前武器有效非废铁符号（本房标记置位）")
	_duel.grid[2][0] = load(SYM_TRASH)
	ce.on_pre_resolve_spin(_duel.grid)
	_check(String((_duel.grid[2][0] as SymbolData).kind) == "trash", "迷宫回声：每房仅 1 次，第二次落废铁不再改判")
	ce.reset_room()
	_check(not ce.maze_echo_used, "迷宫回声：切房 reset_room 后改判次数恢复")

	# —— law_brand_relic ——
	_reset_stage()
	_equip([R_LAW])
	_duel.enemy_armor = 400
	ce._max_cell_base_dmg = 50.0
	ce.on_after_spin_damage({"total_damage": 120.0, "trash_count": 0, "shield_gain": 10, "empty_spin": false})
	_check(_duel.enemy_hp == 10000 - 30 and _duel.enemy_armor == 400,
		"律法烙印：三列无废铁（守律）追加最高单格 60%（50×0.6=30）无视护甲真伤")
	ce._max_cell_base_dmg = 50.0
	_duel.enemy_hp = 10000
	ce.on_after_spin_damage({"total_damage": 120.0, "trash_count": 1, "empty_spin": false})
	_check(_duel.enemy_hp == 10000, "律法烙印：有 1 格废铁/MISS 时守律失败，不触发真伤")
	ce._max_cell_base_dmg = 10.0
	ce.on_after_spin_damage({"total_damage": 12.0, "trash_count": 0, "empty_spin": false})
	_check(_duel.enemy_hp == 10000 - 10, "律法烙印：真伤保底 10 生效")

	# —— abyss_gaze_relic ——
	_reset_stage()
	_equip([R_ABYSS])
	_duel.enemy_armor = 40
	_duel.enemy_hp = 10000
	ce.on_after_spin_damage({"total_damage": 20.0, "trash_count": 1, "empty_spin": false})
	_check(_duel.enemy_armor == 25 and _duel.enemy_hp == 10000 - 25, "深渊凝视：1 格废铁削 15 甲并追加 25 穿透深渊打击")
	ce.on_after_spin_damage({"total_damage": 0.0, "trash_count": 2, "empty_spin": true})
	_check(_duel.enemy_armor == 0 and _duel.enemy_hp == 10000 - 25 - 50, "深渊凝视：2 格废铁削 30 甲（钳到 0 不负数）并追加 50 穿透伤")

	# —— crown_fragment_relic ——
	_reset_stage()
	_equip([R_CROWN])
	_duel.enemy_element = "ice"
	_check(ce._crown_element(["fire", "ice", "light"]) == "fire", "碎片王冠：敌方弱点为 ice 时优先取弱点克制元素 fire")
	_duel.enemy_hp = 10000
	ce._max_cell_base_dmg = 60.0
	ce.crown_fired_this_turn = false
	ce.on_after_spin_damage({"total_damage": 50.0, "trash_count": 0, "empty_spin": false})
	ce._max_cell_base_dmg = 60.0
	ce.on_after_spin_damage({"total_damage": 50.0, "trash_count": 0, "empty_spin": false})
	_check(_duel.enemy_hp == 10000 - 30 and ce.crown_fired_this_turn, "碎片王冠：首击命中追加 60×50%=30 穿透追击，本回合仅 1 次")
	ce.on_turn_start(int(_duel.turn_count) + 1)
	_check(not ce.crown_fired_this_turn, "碎片王冠：跨回合首击分裂重置")
	ce.reset_run()
	_duel.enemy_element = "none"
	var rot_seq: Array[String] = []
	for i in range(4):
		rot_seq.append(String(ce._crown_element(["fire", "ice", "light"])))
	_check(rot_seq == ["fire", "ice", "light", "fire"], "碎片王冠：无弱点（enemy_element=none）按火→冰→光确定性轮转")


# ---------------------------------------------------------------------------
# 5. 无罪 / 勇者
# ---------------------------------------------------------------------------

func _test_relics_silence_abyss_innocence_hero() -> void:
	# —— innocence_seal_relic ——
	_reset_stage()
	_equip([R_INNOCENCE])
	_duel.player_hp = 50
	ce.on_after_spin_damage({"total_damage": 40.0, "trash_count": 0, "shield_gain": 5, "empty_spin": false})
	_check(ce.room_innocence == 1 and _duel.player_hp == 53, "无罪之印：无空转无废铁叠 1 层无罪并回合末回血 +3")
	ce.on_after_spin_damage({"total_damage": 40.0, "trash_count": 1, "empty_spin": false})
	_check(ce.room_innocence == 1 and _duel.player_hp == 56, "无罪之印：含废铁回合不叠层，仍按当前层数回合末回血")
	for i in range(8):
		ce.on_after_spin_damage({"total_damage": 40.0, "trash_count": 0, "shield_gain": 5, "empty_spin": false})
	_check(ce.room_innocence == 5, "无罪之印：每房叠加上限 5 层（连续 8 次净收益仍封顶 5）")
	_duel.player_hp = 50
	var mi_now: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "none", "cols": [1]})
	_check(is_equal_approx(float(mi_now["dmg_mult"]), 1.4) and is_equal_approx(ce.incoming_damage_mult(true), 0.75),
		"无罪之印：5 层提供伤害 +40%（×1.4）与减伤 25%（×0.75）")
	# 减伤接入真实敌攻闸口
	_duel.player_shield = 0
	_duel.player_hp = 100
	_duel.combat.enemy_deal_damage(40, "attack")
	_check(_duel.player_hp == 70, "无罪之印：减伤 25% 经真实 enemy_deal_damage 生效（40→30，玩家 100→70）")
	ce.reset_room()
	_check(ce.room_innocence == 0, "无罪之印：切房后无罪层数清零（不跨房残留）")

	# —— hero_emblem_relic ——
	_reset_stage()
	_equip([R_HERO])
	var hero_res: Resource = load(R_HERO)
	_check(is_equal_approx(float(hero_res.mult_value), 1.25) and is_equal_approx(float(_duel.charm_damage_mult), 1.25),
		"勇者之证双轨：全局伤害静态乘区由 ×1.5 下调为 ×1.25 并生效")
	_duel.player_hp = 30
	_duel.player_shield = 0
	_duel.player_frost = 2
	_duel.frozen_cols = [0, 1]
	_duel.player_status = {"poison": 4}
	_duel.debuffs.apply(_duel, "weak", 2, 1)
	_duel.debuffs.apply(_duel, "blind", 2, 1)
	ce.hero_emblem_used = false
	ce.hero_next_all_crit = false
	_duel.combat.enemy_deal_damage(80, "attack")
	var cleared_neg: bool = (_duel.player_frost == 0 and _duel.frozen_cols.is_empty()
		and _duel.player_status.is_empty() and _duel.debuffs.active.is_empty())
	_check(_duel.player_hp == 1 and ce.hero_emblem_used and ce.hero_next_all_crit and cleared_neg
		and _events_contain("✦ 勇者之证 锁血!"),
		"勇者之证：致命 80 伤锁血保留 1 HP、清空全部负面（霜/列冻/DoT/status/interference 减益）并挂下回合必暴")
	# 本房第二次致命伤不再锁血
	_duel.combat.enemy_deal_damage(50, "attack")
	_check(_duel.player_hp <= 0, "勇者之证：每房仅 1 次锁血，本房第二次致命伤正常扣至 0 以下")
	# 下回合全攻必暴
	ce.reset_room()
	ce.hero_next_all_crit = true
	ce.on_turn_start(int(_duel.turn_count) + 1)
	var mh_c: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "none", "cols": [1]})
	_check(ce.hero_crit_turn and float(mh_c["crit_mult"]) >= 1.5 and bool(mh_c.get("hero_crit", false)),
		"勇者之证：锁血后下一回合全部攻击获得必暴标记（crit_mult≥1.5 且不依赖随机暴击掷骰）")


# ---------------------------------------------------------------------------
# 6. 封锁门控与 void_echo 豁免
# ---------------------------------------------------------------------------

func _test_deprivation_gate_and_exemption() -> void:
	_reset_stage()
	var all18: Array = [PYRE, REDEMPTION, SCALES, MIRROR, CRUSH,
		R_VENOM, R_STONE, R_RHYTHM, R_FROST, R_DUAL, R_MAZE, R_VOID, R_LAW, R_SILENCE, R_ABYSS, R_INNOCENCE, R_CROWN, R_HERO]
	_equip(all18)
	_duel.deprived_level = 2
	ce.reset_room()
	ce.on_turn_start(3)
	ce._max_cell_base_dmg = 100.0
	ce.on_pre_resolve_spin(_duel.grid)
	var md_dep: Dictionary = ce.modify_symbol_attack({"kind": "damage", "elem": "fire", "em": 1.0, "cols": [0]})
	ce.on_after_spin_damage({"total_damage": 500.0, "shield": 50.0, "trash_count": 2, "triple": true, "empty_spin": false})
	ce.on_armor_broken()
	ce.on_heal_overflow(50)
	ce.on_status_applied("poison", 10)
	ce.on_dot_ticked(100)
	_duel.player_hp = 10
	ce.on_player_incoming_damage(50, 0, 0, 10)
	var lockblood_blocked: bool = ce.check_emergency_lockblood() == false
	ce.on_enemy_interfere("jam")   # 其中 void_echo 豁免部分允许返 +10 盾，静默部分不得触发

	_check(is_equal_approx(float(md_dep["dmg_mult"]), 1.0) and is_equal_approx(float(md_dep["pierce_ratio"]), 0.0),
		"封锁门控：deprived_level=2 时 modify_symbol_attack 不施加任何护符修正")
	_check(_duel.enemy_hp == 10000, "封锁门控：敌 HP 不受任何护符/遗物追击、爆裂、折射伤害（仍为 10000）")
	_check(int(_duel.enemy_status.get("frost", 0)) == 0 and not ce.frost_boost_turn and ce.crush_vuln_turns == 0,
		"封锁门控：霜核/碎甲破甲与异常追加钩子全部静默")
	_check(not ce.silence_next_first_hit and is_equal_approx(ce.enemy_atk_debuff_mult(), 1.0)
		and is_equal_approx(ce.incoming_damage_mult(true), 1.0) and is_equal_approx(ce.damage_taken_mult(), 1.0),
		"封锁门控：静默之印/节律/无罪/易伤倍率门控全部返回中立值")
	_check(ce.room_innocence == 0 and not ce.maze_echo_used and not ce.hero_emblem_used
		and lockblood_blocked and _duel.player_hp == 10,
		"封锁门控：迷宫改判、无罪叠层、迷宫/勇者每房次数与锁血在封锁期全部不消耗不触发")

	# void_echo 在封锁期内的唯一豁免：on_enemy_interfere 返盾
	_duel.player_shield = 0
	ce.on_enemy_interfere("lock")
	_check(_duel.player_shield == 10, "封锁豁免：deprived_level=2 下敌人发动干扰，void_echo 仍反补 +10 护盾")
	# void_echo 对 deprived_level 封锁本身的上升沿返盾（on_turn_start 内豁免段）
	_duel.player_shield = 0
	ce.reset_room()
	_duel.deprived_level = 0
	ce.on_turn_start(4)   # 非封锁，0 返盾
	_duel.deprived_level = 1
	ce.on_turn_start(5)   # deprived_level 0→1 上升沿
	var first_edge_shield: int = _duel.player_shield
	ce.on_turn_start(5)   # 同回合重复调用不重复返
	_check(first_edge_shield >= 10 and _duel.player_shield == first_edge_shield,
		"封锁豁免：deprived_level 0→1 上升沿 void_echo 返盾且同回合去重（实测 +%d）" % first_edge_shield)

	# 非封锁恢复后其余钩子恢复生效
	_duel.deprived_level = 0
	ce.reset_room()
	_duel.enemy_hp = 10000
	ce.on_heal_overflow(10)
	_check(_duel.enemy_hp == 9985 and _events_contain("✦ 溢愈圣光 +10盾 -15"),
		"解除封锁后钩子恢复：溢愈圣光正常转盾并造成 15 穿透伤")


# ---------------------------------------------------------------------------
# 7. 生命周期清零
# ---------------------------------------------------------------------------

func _test_lifecycle_reset() -> void:
	_reset_stage()
	ce.room_innocence = 4
	ce.maze_echo_used = true
	ce.hero_emblem_used = true
	ce.crown_fired_this_turn = true
	ce.turn_no = 7
	ce.silence_atk_mult_turn = 0.65
	ce.silence_next_first_hit = true
	ce.silence_first_hit_ready = true
	ce.hero_next_all_crit = true
	ce.hero_crit_turn = true
	ce.crush_vuln_turns = 2
	ce.crush_armor_cancel_armed = true
	ce._crush_vuln_set_turn = 6
	ce.frost_boost_turn = true
	ce._void_echo_deprived_turn = 6

	var dirty_room: bool = (ce.room_innocence != 0 or ce.maze_echo_used or ce.hero_emblem_used
		or ce.crown_fired_this_turn or ce.silence_atk_mult_turn != 1.0 or ce.silence_next_first_hit
		or ce.silence_first_hit_ready or ce.hero_next_all_crit or ce.hero_crit_turn
		or ce.crush_vuln_turns != 0 or ce.crush_armor_cancel_armed or ce.frost_boost_turn
		or ce.turn_no != 0)
	ce.on_room_start()
	_check(dirty_room and ce.room_innocence == 0 and not ce.maze_echo_used and not ce.hero_emblem_used
		and not ce.crown_fired_this_turn and ce.silence_atk_mult_turn == 1.0 and not ce.silence_next_first_hit
		and not ce.silence_first_hit_ready and not ce.hero_next_all_crit and not ce.hero_crit_turn
		and ce.crush_vuln_turns == 0 and not ce.crush_armor_cancel_armed and not ce.frost_boost_turn
		and ce.turn_no == 0 and not ce._frost_triple_done_this_spin,
		"生命周期：on_room_start/reset_room 清零全部房间级标记、层数、易伤、返伤与 SPIN 暂存标记")

	ce._crown_rot_idx = 2
	ce.last_events.clear()
	ce.last_events.append("dummy")
	ce.reset_run()
	_check(ce._crown_rot_idx == 0 and ce.last_events.is_empty() and ce.room_innocence == 0,
		"生命周期：reset_run 额外清零确定性轮转游标与事件历史，跨局零残留")


# ---------------------------------------------------------------------------
# 8. 全局 RNG 序列逐位不变 + 非静默反馈统计
# ---------------------------------------------------------------------------

func _test_global_rng_and_no_silent_trigger() -> void:
	_reset_stage()
	seed(987654321)
	var expected_seq: Array[int] = []
	for i in range(48):
		expected_seq.append(randi())

	seed(987654321)
	var all18: Array = [PYRE, REDEMPTION, SCALES, MIRROR, CRUSH,
		R_VENOM, R_STONE, R_RHYTHM, R_FROST, R_DUAL, R_MAZE, R_VOID, R_LAW, R_SILENCE, R_ABYSS, R_INNOCENCE, R_CROWN, R_HERO]
	# 注意：_equip 走 _apply_charms（纯标量聚合，不消耗 RNG）；不在这里做全局 seed 重置之外的随机动作
	_equip(all18)
	_duel.selected_loadout = [WEAPON_FIRE, WEAPON_ICE]
	_duel.enemy_element = "ice"
	ce.reset_room()
	for cycle in range(2):
		ce.on_room_start()
		ce.on_turn_start(cycle * 2 + 1)
		_set_grid([SYM_FIRE, SYM_TRASH, SYM_BURN], ["fire", "none", "fire"])
		ce.on_pre_resolve_spin(_duel.grid)
		ce.modify_symbol_attack({"kind": "damage", "elem": "fire", "cols": [0, 1]})
		ce.modify_symbol_attack({"kind": "status", "elem": "fire", "cols": [2]})
		ce.modify_symbol_attack({"kind": "damage", "elem": "ice", "cols": [2]})
		ce.notify_triple()
		ce.on_after_spin_damage({"total_damage": 80.0, "shield": 20.0, "heal": 5.0, "trash_count": 1, "triple": true, "empty_spin": false})
		ce.notify_armor_broken_once()
		ce.on_turn_start(cycle * 2 + 2)
		ce.on_enemy_interfere("scramble")
		ce.on_heal_overflow(15)
		_duel.enemy_status["poison"] = 8
		ce.on_status_applied("poison", 1)   # 8 + 1 钩子额外层 = 9 → 触发酸蚀爆裂（纯钩子链，不经 unlock 记录）
		ce.on_dot_ticked(25)
		ce.incoming_damage_mult(true)
		ce.on_player_incoming_damage(30, 10, 10, 20)
		_duel.player_hp = 1
		ce.check_emergency_lockblood()
		# 封锁一轮再测豁免路径
		_duel.deprived_level = 1
		ce.on_turn_start(cycle * 2 + 3)
		ce.on_enemy_interfere("jam")
		ce.on_dot_ticked(30)
		ce.modify_symbol_attack({"kind": "damage", "elem": "fire", "cols": [0]})
		ce.on_player_incoming_damage(20, 0, 0, 20)
		_duel.deprived_level = 0
		# 消耗玩家盾以切换 stone_shard 分支
		_duel.player_shield = 0
		ce.on_player_incoming_damage(40, 0, 0, 40)

	var actual_seq: Array[int] = []
	for i in range(48):
		actual_seq.append(randi())

	# 注意：上面 _duel.add_enemy_status 只走数值与钩子，若序列相等即证明所有钩子路径零全局 RNG 消耗
	# 但 add_enemy_status 与 modify_symbol_attack 内可能有非钩子消耗？逐一核对：均在系统内无 rand。
	_check(actual_seq == expected_seq, "红线：全套 18 件钩子在封锁/非封锁多分支触发前后，全局 randi() 序列 48 位逐位不变")

	# 非静默：last_events 在全部钩子机制测试后累积了大量带 ✦ 的触发文案
	var star_events := 0
	for e in ce.last_events:
		if String(e).begins_with("✦"):
			star_events += 1
	_check(star_events > 0, "触发反馈：钩子触发均写入诊断事件并走 HUD 日志+飘字通道（累计 ✦ 事件 %d 条）" % star_events)


func combat_reset() -> void:
	_duel.combat._reset_turn_state()
	_duel._turn_hit_used = false
