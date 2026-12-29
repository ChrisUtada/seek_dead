extends Node

# ============================================================================
# Sprint 1B 契约测试：27 件剩余常规护符机制分层收口（Common 8 + Uncommon 11 + Rare 8）
#   - 45 件最终品阶分布 Common 8 / Uncommon 11 / Rare 8 / Epic 5 / Relic 13
#   - 32 件常规护符 downside_effect/value/mult 全部清零，文案无「覆盖」「×0.9」旧词
#   - 8 件纯静态 Common 标量聚合准确
#   - 11 件 Uncommon 与 8 件 Rare 全部机制真实生效（含行为代价）
#   - 19 件 trigger_id 在 deprived_level >= 1 下全封锁、行为代价接口同步解封
#   - reset_room()/reset_run() 清零全部 15 个新增状态字段
#   - 全套触发前后全局 randi() 序列逐位相等 + CharmEffectSystem 零全局 RNG 源码审计
#
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/sprint1b_regular_charms_test.tscn
# 环境：外部隔离 APPDATA，串行单进程。
# 输出：S1BCHARM|RESULT PASS|FAIL (checks=N fails=M)
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const CHARM_DIR := "res://resources/charms"
const SYS_SCRIPT := "res://scripts/battle/charm_effect_system.gd"

const C_GUARD := CHARM_DIR + "/guard_charm.tres"
const C_PILGRIM := CHARM_DIR + "/pilgrim_ward.tres"
const C_REGEN := CHARM_DIR + "/regen_charm.tres"
const C_RESIST := CHARM_DIR + "/resist_charm.tres"
const C_BONE := CHARM_DIR + "/bone_splinter.tres"
const C_POISON_W := CHARM_DIR + "/poison_ward.tres"
const C_SHARP := CHARM_DIR + "/sharp_charm.tres"
const C_ELEMENT := CHARM_DIR + "/element_charm.tres"

const U_BULWARK := CHARM_DIR + "/bulwark_charm.tres"
const U_COUNTER := CHARM_DIR + "/counter_shield.tres"
const U_WARD := CHARM_DIR + "/ward_charm.tres"
const U_FROST_B := CHARM_DIR + "/frost_bulwark.tres"
const U_PIERCE := CHARM_DIR + "/pierce_charm.tres"
const U_SOUL := CHARM_DIR + "/soul_soothe.tres"
const U_BLOOD := CHARM_DIR + "/blood_pact.tres"
const U_GAMBLER := CHARM_DIR + "/gambler_mark.tres"
const U_GLASS := CHARM_DIR + "/glass_edge.tres"
const U_THORN := CHARM_DIR + "/thorn_plate.tres"
const U_VENOM_L := CHARM_DIR + "/venom_lattice.tres"

const R_BERSERKER := CHARM_DIR + "/berserker_nail.tres"
const R_SPORE := CHARM_DIR + "/spore_heart.tres"
const R_STATUS := CHARM_DIR + "/status_charm.tres"
const R_RAGE := CHARM_DIR + "/rage_charm.tres"
const R_ABYSS_B := CHARM_DIR + "/abyss_bulwark.tres"
const R_CINDER := CHARM_DIR + "/cinder_heart.tres"
const R_MIRROR := CHARM_DIR + "/mirror_charm.tres"
const R_OSSUARY := CHARM_DIR + "/ossuary_charm.tres"

const SYM_AXE := "res://resources/symbols/axe_slash.tres"
const SYM_FLAME := "res://resources/symbols/flame_mark.tres"
const SYM_BLOCK := "res://resources/symbols/block.tres"
const SYM_HEAL := "res://resources/symbols/herbal_tonic.tres"
const SYM_BURN := "res://resources/symbols/burn.tres"
const SYM_TRASH := "res://resources/symbols/trash.tres"

const HEAL_POTION := "res://resources/consumables/heal_potion.tres"
const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"
const SHIELD_POTION := "res://resources/consumables/aegis_potion.tres"

# 19 件新 trigger_id → 资源路径
const REG_TRIGGER_PATHS := {
	"bulwark": U_BULWARK, "counter_shield": U_COUNTER, "ward_vanguard": U_WARD,
	"frost_bulwark": U_FROST_B, "pierce_combo": U_PIERCE, "soul_soothe": U_SOUL,
	"blood_pact": U_BLOOD, "gambler_mark": U_GAMBLER, "glass_edge": U_GLASS,
	"thorn_plate": U_THORN, "venom_lattice": U_VENOM_L, "berserker_nail": R_BERSERKER,
	"spore_heart": R_SPORE, "status_plague": R_STATUS, "rage_ramp": R_RAGE,
	"abyss_bulwark": R_ABYSS_B, "cinder_heart": R_CINDER, "mirror_calm": R_MIRROR,
	"ossuary": R_OSSUARY,
}

var _checks := 0
var _fails := 0
var _duel: DuelController
var ce = null
var _lobby_snap: Dictionary = {}
var _orig_loadout: Array[String] = []
var _orig_game_state: int = 0


func _restore_lobby() -> void:
	if not _lobby_snap.is_empty():
		SaveSystem.save_lobby_data(_lobby_snap.duplicate(true))
		SaveSystem.flush_lobby_data()


func _ready() -> void:
	_lobby_snap = SaveSystem.load_lobby_data().duplicate(true)
	get_tree().create_timer(160.0).timeout.connect(func() -> void:
		_restore_lobby()
		print("S1BCHARM|RESULT FAIL (timeout guard)")
		get_tree().quit(2))
	await get_tree().process_frame
	_duel = (load(DUEL_SCENE) as PackedScene).instantiate() as DuelController
	_duel.demo_config.enabled = false
	add_child(_duel)
	for i in range(4):
		await get_tree().process_frame
	ce = _duel.charm_effects
	_orig_loadout = _duel.selected_loadout.duplicate()
	_orig_game_state = int(_duel.game_state)
	_duel.reel_system.reset_grid()

	_test_static_distribution_and_fields()
	_test_common_static_aggregation()
	_test_uncommon_part1()
	_test_uncommon_part2()
	_test_rare_part1()
	_test_rare_part2()
	_test_integration_wiring()
	_test_deprivation_gate()
	_test_lifecycle_reset_and_rng()

	# 现场还原
	_duel.current_gimmick = null
	_duel.deprived_level = 0
	_duel.selected_charms.clear()
	_duel.run_relics.clear()
	_duel.selected_loadout = _orig_loadout.duplicate()
	_duel.set("game_state", _orig_game_state)
	if _duel.debuffs != null:
		_duel.debuffs.reset()
	ce.reset_run()
	_duel.queue_free()
	for i in range(3):
		await get_tree().process_frame
	_restore_lobby()
	print("---")
	print("S1BCHARM|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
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
	_duel.in_loadout = false
	_duel.in_interroom = false
	_duel._busy = false
	_duel.game_state = DuelController.FlowState.PLAYING
	_duel.enemy_hp_max = 10000
	_duel.enemy_hp = 10000
	_duel.enemy_armor_max = 100
	_duel.enemy_armor = 50
	_duel.enemy_element = "none"
	_duel.enemy_status = {}
	_duel.enemy_status_pending = {}
	_duel.enemy_vulnerable_turns = 0
	_duel.enemy_vulnerable_taken_mult = 1.25
	_duel.enemy_intent = {"type": "attack", "value": 10}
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
	_duel.gold = 100
	_duel.assault_next_spin = 1
	_duel.mirror_dmg_mult = 1.0
	_duel.charm_pierce_chance = 0.0
	_duel.charm_thorns = 0.0
	_duel.charm_power_bonus = 0
	_duel.charm_damage_mult = 1.0
	_duel.charm_dot_amp = 0
	_duel.charm_dot_reduce = 0
	_duel.charm_free_reroll = 0
	_duel.charm_interf_resist = 0
	_duel.charm_status_boost = 1.0
	_duel.charm_element_boost = 0.0
	_duel.charm_shield_trickle = 0
	_duel.charm_heal_trickle = 0
	_duel.charm_room_shield = 0
	_duel._pattern_enemy_atk_mult = 1.0
	_duel.consumable_slots = []
	_duel.heal_consumable_used_this_room = false
	_duel._pattern_enemy_atk_mult = 1.0
	_duel.combat._charm_pulsed_this_turn = false
	_duel.combat._turn_enemy_pierce_damage = 0
	_duel.combat._turn_enemy_hp_direct = 0
	_duel.combat._turn_enemy_armor_consumed = 0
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


func _prep(path: String) -> void:
	_reset_stage()
	_equip([path])
	ce.on_turn_start(1)


func _set_grid(syms: Array, elems: Array = ["none", "none", "none"]) -> void:
	if _duel.grid_elem.size() < 3 or _duel.grid_src.size() < 3 or _duel.grid.size() < 3:
		_duel.reel_system.reset_grid()
	_duel.frozen_cols = []
	_duel.lock_cols = []
	_duel.confused_cols = []
	for c in range(3):
		var s: SymbolData = load(String(syms[c]))
		_duel.grid[c][0] = s
		_duel.grid_elem[c][0] = String(elems[c])
		_duel.reel_system._set_grid_src(c, 0, "")


func _events_contain(sub: String) -> bool:
	for e in ce.last_events:
		if String(e).contains(sub):
			return true
	return false


func _count_events(sub: String) -> int:
	var n := 0
	for e in ce.last_events:
		if String(e).contains(sub):
			n += 1
	return n


func _mod(kind: String = "damage", extra: Dictionary = {}) -> Dictionary:
	var ctx: Dictionary = {"kind": kind, "elem": "none", "dmg_mult": 1.0, "pierce_ratio": 0.0, "crit_mult": 1.0}
	for k in extra.keys():
		ctx[k] = extra[k]
	return ce.modify_symbol_attack(ctx)


func _expected_dot_now() -> float:
	var total := 0.0
	for st in _duel.enemy_status.keys():
		var base := float(_duel.status_system.status_base(String(st)))
		if base <= 0.0:
			continue
		var em := ElementCounter.multiplier(_duel.status_system.status_element(String(st)), String(_duel.enemy_element))
		total += float(int(_duel.enemy_status[st])) * base * em * float(_duel.charm_status_boost)
	return total


func _new_fields_snapshot() -> Array:
	return [
		bool(ce._bulwark_next_turn), bool(ce._bulwark_active_turn),
		int(ce.thorn_vuln_turns), int(ce._thorn_vuln_set_turn),
		int(ce._venom_lattice_turn), int(ce._blood_pact_self_turn), int(ce.blood_pact_bonus_turn),
		bool(ce._gambler_next_first), bool(ce._gambler_first_active),
		int(ce._glass_pause_turn), int(ce._cinder_fired_turn),
		bool(ce._ossuary_armor_used), bool(ce._ossuary_kill_used),
		bool(ce._spin_pair_or_triple), bool(ce._soul_soothe_cond),
	]


func _initial_new_fields_snapshot() -> Array:
	return [
		false, false, 0, -1, -1, -1, -1, false, false, -1, -1, false, false, false, false,
	]


func _line_flat(acc: Dictionary) -> int:
	if (acc["lines"] as Array).is_empty():
		return -1
	var s := String((acc["lines"] as Array)[-1])
	var idx := s.find("基础")
	if idx < 0:
		return -1
	var tail := s.substr(idx + 2)
	var stop := tail.find("(")
	if stop < 0:
		stop = tail.find(" ")
	if stop > 0:
		tail = tail.substr(0, stop)
	return tail.to_int()


# ---------------------------------------------------------------------------
# 1. 品阶分布 / 32 件零懒负面 / 19 件 trigger_id 对应
# ---------------------------------------------------------------------------

func _test_static_distribution_and_fields() -> void:
	_reset_stage()
	var files: PackedStringArray = ResourceLoader.list_directory(CHARM_DIR)
	var dist := {"common": 0, "uncommon": 0, "rare": 0, "epic": 0, "relic": 0}
	var tres_total := 0
	var regular_clean := true
	var text_clean := true
	var icon_ok := true
	for f in files:
		if not String(f).ends_with(".tres"):
			continue
		tres_total += 1
		var r: Resource = load(CHARM_DIR + "/" + String(f))
		if r == null:
			regular_clean = false
			continue
		var rr := String(r.rarity)
		dist[rr] = int(dist.get(rr, 0)) + 1
		if rr in ["common", "uncommon", "rare"]:
			if String(r.downside_effect) != "" or int(r.downside_value) != 0 or not is_equal_approx(float(r.downside_mult), 1.0):
				regular_clean = false
		var desc := String(r.description)
		var summ := String(r.mechanism_summary)
		if desc.contains("覆盖") or summ.contains("覆盖") or desc.contains("×0.9") or summ.contains("×0.9") or summ.length() < 12:
			text_clean = false
		if r.icon_tex == null or String(r.item_id) == "" or String(r.unique_group) == "":
			icon_ok = false
	_check(tres_total == 45, "红线：resources/charms 保持 45 件 .tres（实测 %d）" % tres_total)
	_check(int(dist["common"]) == 8 and int(dist["uncommon"]) == 11 and int(dist["rare"]) == 8 and int(dist["epic"]) == 5 and int(dist["relic"]) == 13,
		"品阶分布精确为 Common 8 / Uncommon 11 / Rare 8 / Epic 5 / Relic 13（实测 %s）" % str(dist))
	_check(regular_clean, "32 件常规护符 downside_effect/value/mult 全部清零（无懒负面残留）")
	_check(text_clean, "27 件文案/摘要无「覆盖」「×0.9」旧词且摘要长度 ≥12")
	_check(icon_ok, "全 45 件 icon_tex/item_id/unique_group 完整保留")

	# Common 8 全部 trigger_id == ""；其余 19 件 trigger_id 精确匹配
	var common_files := [C_GUARD, C_PILGRIM, C_REGEN, C_RESIST, C_BONE, C_POISON_W, C_SHARP, C_ELEMENT]
	var common_trig_empty := true
	for p in common_files:
		var r: Resource = load(p)
		if String(r.rarity) != "common" or String(r.trigger_id) != "":
			common_trig_empty = false
	_check(common_trig_empty, "8 件 Common 全部 rarity=common 且 trigger_id 为空（纯静态）")

	var trig_ok := true
	for tid in REG_TRIGGER_PATHS.keys():
		var r: Resource = load(String(REG_TRIGGER_PATHS[tid]))
		if r == null or String(r.trigger_id) != String(tid) or String(r.rarity) in ["common", "epic", "relic"]:
			trig_ok = false
	_check(trig_ok and REG_TRIGGER_PATHS.size() == 19, "19 件常规钩子护符 trigger_id 与资源路径一一对应，品阶均为 Uncommon/Rare")


# ---------------------------------------------------------------------------
# 2. 8 件 Common 纯静态聚合
# ---------------------------------------------------------------------------

func _test_common_static_aggregation() -> void:
	_reset_stage()
	_equip([C_GUARD, C_PILGRIM, C_REGEN, C_RESIST, C_BONE, C_POISON_W, C_SHARP, C_ELEMENT])
	_check(int(_duel.charm_shield_trickle) == 4, "Common 聚合：guard_charm 每回合护盾 +4")
	_check(int(_duel.charm_room_shield) == 8, "Common 聚合：pilgrim_ward 开局护盾 6→8（实测 %d）" % int(_duel.charm_room_shield))
	_check(int(_duel.charm_heal_trickle) == 5, "Common 聚合：regen_charm 每回合回血 6→5（实测 %d）" % int(_duel.charm_heal_trickle))
	_check(int(_duel.charm_interf_resist) == 1, "Common 聚合：resist_charm 抗扰 +1")
	_check(absf(float(_duel.charm_pierce_chance) - 0.18) < 0.001, "Common 聚合：bone_splinter 穿透 0.15→0.18（实测 %.2f）" % float(_duel.charm_pierce_chance))
	_check(int(_duel.charm_dot_reduce) == 1, "Common 聚合：poison_ward dot_reduce=1 且已降 common")
	_check(absf(float(_duel.charm_damage_mult) - 1.10) < 0.001, "Common 聚合：sharp_charm damage_mult ×1.10（实测 %.2f）" % float(_duel.charm_damage_mult))
	_check(absf(float(_duel.charm_element_boost) - 0.20) < 0.001, "Common 聚合：element_charm element_boost +0.2（实测 %.2f）" % float(_duel.charm_element_boost))
	_check(String(load(C_POISON_W).rarity) == "common" and String(load(C_SHARP).rarity) == "common" and String(load(C_ELEMENT).rarity) == "common",
		"poison_ward / sharp_charm / element_charm 品阶已由 uncommon 降为 common")


# ---------------------------------------------------------------------------
# 3. Uncommon 11（上：前 6 件）
# ---------------------------------------------------------------------------

func _test_uncommon_part1() -> void:
	# —— bulwark（铁壁续行）——
	_prep(U_BULWARK)
	_check(String(load(U_BULWARK).effect) == "charm_trigger" and float(_duel.charm_shield_trickle) == 0.0,
		"铁壁护符：纯钩子单一真源（静态 shield 涓流为 0）")
	_duel.player_shield = 0
	ce.on_turn_end_after_enemy()
	ce.on_turn_start(2)
	_duel.turn_count = 2
	_check(not bool(ce._bulwark_active_turn) and int(_duel.player_shield) == 0, "铁壁护符：敌方行动完护盾为 0 → 下回合不蓄能")
	_duel.player_shield = 8
	ce.on_turn_end_after_enemy()
	ce.on_turn_start(3)
	_duel.turn_count = 3
	_check(bool(ce._bulwark_active_turn) and int(_duel.player_shield) == 14, "铁壁护符：余盾 8 蓄能 → 下回合开始 +6 盾（实测 %d）" % int(_duel.player_shield))
	var m_sh: Dictionary = _mod("shield")
	_check(absf(float(m_sh["shield_mult"]) - 1.30) < 0.001, "铁壁护符：生效回合护盾符号效果 ×1.30（实测 %.2f）" % float(m_sh["shield_mult"]))
	# 真实 contribute 验证护盾符号 ×1.3
	_duel.combat._intent_defense_mult = 1.0
	var blk: SymbolData = load(SYM_BLOCK)
	seed(777)
	var acc0: Dictionary = _duel.combat._new_acc()
	ce._bulwark_active_turn = false
	_duel.combat.contribute(blk, 1, acc0, "none", "")
	seed(777)
	var acc1: Dictionary = _duel.combat._new_acc()
	ce._bulwark_active_turn = true
	_duel.combat.contribute(blk, 1, acc1, "none", "")
	_check(absf(float(acc1["shield"]) / maxf(0.001, float(acc0["shield"])) - 1.30) < 0.001,
		"铁壁护符：真实 contribute 护盾量 ×1.3（%.1f → %.1f）" % [float(acc0["shield"]), float(acc1["shield"])])

	# —— counter_shield（格挡反击）——
	_prep(U_COUNTER)
	var ehp0 := int(_duel.enemy_hp)
	ce.on_player_incoming_damage(20, 20, 20, 0)
	_check(int(_duel.enemy_hp) == ehp0 - 8, "反击之盾：盾损 20 ×40%% = 8 穿透反击（掉血 %d）" % (ehp0 - int(_duel.enemy_hp)))
	ehp0 = int(_duel.enemy_hp)
	ce.on_player_incoming_damage(60, 60, 50, 0)
	_check(int(_duel.enemy_hp) == ehp0 - 18, "反击之盾：单次反击上限 18（盾损 50 只反 18，掉血 %d）" % (ehp0 - int(_duel.enemy_hp)))
	ehp0 = int(_duel.enemy_hp)
	ce.on_player_incoming_damage(5, 0, 0, 5)
	_check(int(_duel.enemy_hp) == ehp0, "反击之盾：无盾损（纯本体掉血）不触发格挡反击")

	# —— ward_charm（先手壁垒 双轨）——
	_prep(U_WARD)
	_check(int(_duel.charm_room_shield) == 10, "守望护符：双轨静态每房开局护盾 10（实测 %d）" % int(_duel.charm_room_shield))
	_duel.player_shield = 0
	_duel.enemy_intent = {"type": "attack", "value": 10}
	ce.on_turn_start(1)
	_duel.turn_count = 1
	_check(int(_duel.player_shield) == 0, "守望护符：非 heavy 意图回合初不额外给盾")
	var m1: Dictionary = _mod("damage")
	_check(absf(float(m1["dmg_mult"]) - 1.20) < 0.001, "守望护符：第 1 回合攻击伤害 +20%%（实测 %.2f）" % float(m1["dmg_mult"]))
	_duel.enemy_intent = {"type": "heavy", "value": 20}
	ce.on_turn_start(2)
	_duel.turn_count = 2
	_check(int(_duel.player_shield) == 6, "守望护符：heavy 意图回合开始 +6 盾（实测 %d）" % int(_duel.player_shield))
	var m2: Dictionary = _mod("damage")
	_check(absf(float(m2["dmg_mult"]) - 1.0) < 0.001, "守望护符：第 2 回合起不再享首拍 +20% 增伤")

	# —— frost_bulwark（霜晶壁垒）——
	_prep(U_FROST_B)
	_duel.enemy_status = {"burn": 2, "frost": 1}
	ce.on_turn_start(1)
	_check(int(_duel.player_shield) == 9, "霜晶壁垒：3 层异常 ×3 = +9 盾（含霜层，实测 %d）" % int(_duel.player_shield))
	_duel.enemy_status = {"burn": 8}
	ce.on_turn_start(2)
	_check(int(_duel.player_shield) == 9 + 12, "霜晶壁垒：8 层异常封顶 +12 盾（实测护盾 %d）" % int(_duel.player_shield))

	# —— pierce_combo（连击穿甲）——
	_prep(U_PIERCE)
	_set_grid([SYM_AXE, SYM_AXE, SYM_BLOCK])
	ce.on_pre_resolve_spin(_duel.grid)
	_check(bool(ce._spin_pair_or_triple) and absf(float(_mod("damage")["pierce_ratio"]) - 0.45) < 0.001,
		"破甲符：出现对子 → 当次伤害获得 45% 确定性穿透")
	_set_grid([SYM_AXE, SYM_FLAME, SYM_BLOCK], ["none", "fire", "none"])
	ce.on_pre_resolve_spin(_duel.grid)
	_check(not bool(ce._spin_pair_or_triple) and float(_mod("damage")["pierce_ratio"]) == 0.0,
		"破甲符：三列互不相同无对子 → 不享 45% 穿透")
	_set_grid([SYM_AXE, SYM_AXE, SYM_AXE])
	ce.on_pre_resolve_spin(_duel.grid)
	_check(bool(ce._spin_pair_or_triple), "破甲符：三连同样触发对子/三连穿透标记")
	_duel.enemy_armor = 50
	var ehp1 := int(_duel.enemy_hp)
	ce.on_armor_broken()
	_check(int(_duel.enemy_hp) == ehp1 - 12 and int(_duel.enemy_armor) == 50, "破甲符：破甲追加 12 穿透伤且不吃护甲")

	# —— soul_soothe（灵魂安抚）——
	_prep(U_SOUL)
	_set_grid([SYM_BLOCK, SYM_FLAME, SYM_AXE], ["none", "fire", "none"])
	ce.on_pre_resolve_spin(_duel.grid)
	_duel.player_hp = 80
	ce.on_after_spin_damage({})
	_check(int(_duel.player_hp) == 87, "灵魂安抚：含护盾符号回复前 HP>50%% → 回 7 HP（实测 %d）" % int(_duel.player_hp))
	_set_grid([SYM_AXE, SYM_FLAME, SYM_HEAL], ["none", "fire", "none"])
	ce.on_pre_resolve_spin(_duel.grid)
	_duel.player_hp = 50
	ce.on_after_spin_damage({})
	_check(int(_duel.player_hp) == 64, "灵魂安抚：含治疗符号回复前 HP=50%%（≤50%%）翻倍回 14 HP（实测 %d）" % int(_duel.player_hp))
	_set_grid([SYM_AXE, SYM_FLAME, SYM_BURN], ["none", "fire", "fire"])
	ce.on_pre_resolve_spin(_duel.grid)
	_duel.player_hp = 40
	ce.on_after_spin_damage({})
	_check(int(_duel.player_hp) == 40, "灵魂安抚：无护盾/治疗且无对子 → 不触发回血")


# ---------------------------------------------------------------------------
# 3b. Uncommon 11（下：后 5 件）
# ---------------------------------------------------------------------------

func _test_uncommon_part2() -> void:
	# —— blood_pact（血契）——
	_prep(U_BLOOD)
	_duel.turn_count = 1
	ce.on_turn_start(1)
	_duel.player_hp = 3
	_set_grid([SYM_AXE, SYM_FLAME, SYM_BLOCK], ["none", "fire", "none"])
	ce.on_pre_resolve_spin(_duel.grid)
	_check(int(_duel.player_hp) == 1 and int(ce.blood_pact_bonus_turn) == 1, "血契：HP=3 自损最多扣至 1（保留 ≥1 不致死，实测 HP %d）" % int(_duel.player_hp))
	ce.on_pre_resolve_spin(_duel.grid)
	_check(int(_duel.player_hp) == 1, "血契：同回合第 2 次 SPIN 不重复自损")
	# 本回合基础攻击 +7 在真实 contribute 上验证
	_duel.charm_pierce_chance = 0.0
	var axe: SymbolData = load(SYM_AXE)
	ce.blood_pact_bonus_turn = -1
	seed(888)
	var acc_bp0: Dictionary = _duel.combat._new_acc()
	_duel.combat.contribute(axe, 1, acc_bp0, "none", "")
	ce.blood_pact_bonus_turn = 1
	seed(888)
	var acc_bp1: Dictionary = _duel.combat._new_acc()
	_duel.combat.contribute(axe, 1, acc_bp1, "none", "")
	_check(_line_flat(acc_bp1) - _line_flat(acc_bp0) == 7, "血契：真实 contribute 伤害符号基础攻击精确 +7（%d → %d）" % [_line_flat(acc_bp0), _line_flat(acc_bp1)])
	ce.blood_pact_bonus_turn = 2
	_check(float(_mod("damage")["flat_bonus"]) == 0.0, "血契：跨回合后旧回合 +7 基础攻击失效")
	# 自损不致死验证在 HP=1 时扣 0
	ce.on_turn_start(2)
	_duel.turn_count = 2
	_duel.player_hp = 1
	ce.on_pre_resolve_spin(_duel.grid)
	_check(int(_duel.player_hp) == 1, "血契：HP=1 时自损 0，不会自杀")

	# —— gambler_mark（赌徒烙记）——
	_prep(U_GAMBLER)
	_duel.player_shield = 5
	_duel.gold = 100
	ce.on_after_spin_damage({"trash_count": 2, "total_damage": 0.0})
	_check(int(_duel.gold) == 108 and int(_duel.player_shield) == 15, "赌徒烙记：2 格废铁立即 +8 金与 +10 盾（金 %d 盾 %d）" % [int(_duel.gold), int(_duel.player_shield)])
	_check(float(_mod("damage")["dmg_mult"]) == 1.0, "赌徒烙记：本回合尚未下回合，首伤加成不提前生效")
	ce.on_turn_start(2)
	_duel.turn_count = 2
	var gm_sh: Dictionary = _mod("shield")
	_check(float(gm_sh["dmg_mult"]) == 1.0 and bool(ce._gambler_first_active), "赌徒烙记：护盾符号不消耗下回合首伤加成")
	var gm_d1: Dictionary = _mod("damage")
	var gm_d2: Dictionary = _mod("damage")
	_check(absf(float(gm_d1["dmg_mult"]) - 1.25) < 0.001 and absf(float(gm_d2["dmg_mult"]) - 1.0) < 0.001,
		"赌徒烙记：下回合首个伤害符号 ×1.25，第二枚恢复 ×1.0（%.2f / %.2f）" % [float(gm_d1["dmg_mult"]), float(gm_d2["dmg_mult"])])

	# —— glass_edge（玻璃锋）——
	_prep(U_GLASS)
	_check(String(load(U_GLASS).rarity) == "uncommon", "玻璃锋：已由 common 升为 uncommon")
	var ge1: Dictionary = _mod("damage")
	_check(absf(float(ge1["pierce_ratio"]) - 1.0) < 0.001 and absf(float(ge1["dmg_mult"]) - 1.2) < 0.001,
		"玻璃锋：正常状态 100% 穿透且伤害 ×1.2")
	_duel.charm_pierce_chance = 0.0
	_duel.enemy_armor = 80
	seed(555)
	var acc_ge: Dictionary = _duel.combat._new_acc()
	_duel.combat.contribute(axe_sym(), 1, acc_ge, "none", "")
	_check(float(acc_ge["dmg"]) == 0.0 and float(acc_ge["pierce"]) > 0.0, "玻璃锋：真实 contribute 伤害全部进入穿透（pierce=%.1f dmg=%.1f）" % [float(acc_ge["pierce"]), float(acc_ge["dmg"])])
	ce.on_player_incoming_damage(10, 20, 20, 0)
	_check(bool(ce._glass_edge_active()), "玻璃锋：仅护盾挡下（hp_lost=0）不触发停效")
	ce.on_player_incoming_damage(10, 0, 0, 10)
	_check(bool(ce._glass_edge_active()), "玻璃锋：本体掉血当回合仍生效")
	ce.on_turn_start(2)
	_duel.turn_count = 2
	_check(not bool(ce._glass_edge_active()) and float(_mod("damage")["pierce_ratio"]) == 0.0, "玻璃锋：本体掉血后下一回合暂停生效")
	ce.on_turn_start(3)
	_duel.turn_count = 3
	_check(bool(ce._glass_edge_active()), "玻璃锋：暂停仅 1 回合，第 3 回合恢复生效")
	_duel.apply_debuff("vulnerable", 2)
	_check(not bool(ce._glass_edge_active()), "玻璃锋：处于易伤（vulnerable）惩戒态时暂停生效")
	_duel.debuffs.reset()
	_duel.apply_debuff("corrode", 2)
	_check(not bool(ce._glass_edge_active()), "玻璃锋：处于腐蚀破防（corrode）惩戒态时暂停生效")
	_duel.debuffs.reset()

	# —— thorn_plate（荆棘胸甲）——
	_reset_stage()
	_equip([U_THORN])
	_duel.player_shield = 18
	ce.on_room_start()
	_check(int(_duel.player_shield) == 0, "荆棘胸甲：行为代价每房开局盾归 0（18 → %d）" % int(_duel.player_shield))
	ce.on_turn_start(1)
	_duel.turn_count = 1
	var ehp_t := int(_duel.enemy_hp)
	ce.on_player_incoming_damage(20, 10, 10, 10)
	_check(int(_duel.enemy_hp) == ehp_t - 5, "荆棘胸甲：盾全挡/混合受损按至少 25%% 穿透反伤（20×25%%=5，掉血 %d）" % (ehp_t - int(_duel.enemy_hp)))
	_check(absf(float(ce.damage_taken_mult()) - 1.20) < 0.001, "荆棘胸甲：挂上 +20%% 易伤（damage_taken_mult=%.2f）" % float(ce.damage_taken_mult()))
	# 易伤需覆盖下一个完整玩家回合，并在再下一回合开始到期
	ce.on_turn_start(2)
	_duel.turn_count = 2
	_check(absf(float(ce.damage_taken_mult()) - 1.20) < 0.001, "荆棘胸甲：易伤在下一玩家回合 SPIN 前保持有效（不被回合初立即清零）")
	ce.on_turn_start(3)
	_duel.turn_count = 3
	_check(absf(float(ce.damage_taken_mult()) - 1.0) < 0.001, "荆棘胸甲：1 回合易伤在随后回合开始正常到期")

	# —— venom_lattice（蚀纹符，全部走真实 add_enemy_status 入口）——
	_prep(U_VENOM_L)
	_duel.enemy_status = {}
	_duel.enemy_status_pending = {}
	_duel.turn_resolved = false
	_duel.enemy_hp = 10000
	_duel.add_enemy_status("burn", 2)   # 挂完后仅 1 种异常 <2 → 不触发
	_check(int(_duel.enemy_status["burn"]) == 2 and int(_duel.enemy_hp) == 10000 and _count_events("蚀毒连锁") == 0,
		"蚀纹符：敌人不足 2 种异常时不触发额外 +1 层")
	_duel.add_enemy_status("poison", 1) # 挂完 poison=1，与 burn 共 2 种 → 触发：poison 额外 +1 变 2；DoT = 2*12 + 2*9 = 42 → round(42*0.3)=13
	_check(int(_duel.enemy_status["poison"]) == 2 and int(_duel.enemy_status["burn"]) == 2 and int(_duel.enemy_hp) == 10000 - 13,
		"蚀纹符：≥2 种异常共存时施加异常额外 +1 层并结算 30%% DoT 穿透伤（毒 %d，掉血 %d）" % [int(_duel.enemy_status["poison"]), 10000 - int(_duel.enemy_hp)])
	_duel.add_enemy_status("burn", 1)   # 同回合第 2 次施加：burn 仅正常 +1 → 3，不再额外加层
	_check(int(_duel.enemy_status["burn"]) == 3 and _count_events("蚀毒连锁") == 1,
		"蚀纹符：每回合最多触发 1 次且直接写 enemy_status 零递归（burn=%d 触发次数=%d）" % [int(_duel.enemy_status["burn"]), _count_events("蚀毒连锁")])
	ce.on_turn_start(2)
	_duel.turn_count = 2
	_duel.add_enemy_status("burn", 1)   # 下一回合额度恢复：burn 3+1(施加)+1(额外) = 5
	_check(int(_duel.enemy_status["burn"]) == 5 and _count_events("蚀毒连锁") == 2,
		"蚀纹符：跨回合后每回合 1 次额度恢复（burn=%d 触发次数=%d）" % [int(_duel.enemy_status["burn"]), _count_events("蚀毒连锁")])
	# turn_resolved=true 时 pending 同步：add_enemy_status 自身先 pending +1，钩子再同步 +1
	_duel.turn_resolved = true
	_duel.enemy_status = {"burn": 2, "poison": 1}
	_duel.enemy_status_pending = {"poison": 2}
	ce.reset_room()
	_duel.turn_count = 3
	ce.on_turn_start(3)
	_duel.add_enemy_status("poison", 1)
	_check(int(_duel.enemy_status["poison"]) == 3 and int(_duel.enemy_status_pending["poison"]) == 4,
		"蚀纹符：turn_resolved 时总层与 enemy_status_pending 同步递增（总 %d / pending %d）" % [int(_duel.enemy_status["poison"]), int(_duel.enemy_status_pending["poison"])])
	_duel.turn_resolved = false


func axe_sym() -> SymbolData:
	return load(SYM_AXE) as SymbolData


# ---------------------------------------------------------------------------
# 4. Rare 8（上：前 4 件）
# ---------------------------------------------------------------------------

func _test_rare_part1() -> void:
	# —— berserker_nail（狂战钉）——
	_prep(R_BERSERKER)
	_check(String(load(R_BERSERKER).rarity) == "rare", "狂战钉：品阶已由 uncommon 升为 rare")
	_check(bool(ce.blocks_passive_shield()), "狂战钉：blocks_passive_shield() 为 true")
	_duel.player_hp_max = 100
	_duel.player_hp = 100
	_check(absf(float(_mod("damage")["dmg_mult"]) - 1.0) < 0.001, "狂战钉：满血无增伤")
	_duel.player_hp = 91
	_check(absf(float(_mod("damage")["dmg_mult"]) - 1.0) < 0.001, "狂战钉：损血 9%%（不足 10%%）未跨档，仍 ×1.0")
	_duel.player_hp = 90
	_check(absf(float(_mod("damage")["dmg_mult"]) - 1.1) < 0.001, "狂战钉：损血 10%% → 攻击 +10%%")
	_duel.player_hp = 10
	_check(absf(float(_mod("damage")["dmg_mult"]) - 1.7) < 0.001, "狂战钉：损血 90%% 封顶 max_steps=7 → ×1.7（+70%%）")
	# 开局盾与符号盾拦截，消耗品盾保留
	_duel.player_shield = 30
	ce.on_room_start()
	_check(int(_duel.player_shield) == 0, "狂战钉：开局被动盾被清零")
	ce.on_turn_start(1)
	_duel.turn_count = 1
	var acc_bz: Dictionary = _duel.combat._new_acc()
	acc_bz["shield"] = 20
	_duel.player_hp = 100
	_duel.player_hp_max = 100
	_duel.combat._phase_defense(acc_bz)
	_check(int(_duel.player_shield) == 0 and float(acc_bz["shield"]) == 0.0, "狂战钉：_phase_defense 转轮符号护盾入账归零（实测盾 %d）" % int(_duel.player_shield))
	_duel.consumable_slots.assign([{"path": SHIELD_POTION, "item_id": "aegis_potion", "charges": 2, "uid": "bz_sh"}])
	_duel.consumable_system.use("bz_sh")
	_check(int(_duel.player_shield) > 0 and _duel.consumable_slots.size() == 1 and int(_duel.consumable_slots[0]["charges"]) == 1,
		"狂战钉：消耗品护盾保留且正常扣次（获得后护盾 %d）" % int(_duel.player_shield))

	# —— spore_heart（孢心）——
	_prep(R_SPORE)
	_check(String(load(R_SPORE).rarity) == "rare", "孢心：品阶已由 uncommon 升为 rare")
	var sp_crit: Dictionary = _mod("damage", {"crit_mult": 2.5})
	_check(absf(float(sp_crit["crit_mult"]) - 1.0) < 0.001, "孢心：行为代价暴击倍率锁 1.0（即使传入 2.5 也压回 1.0）")
	_duel.enemy_status = {"burn": 3, "poison": 1}   # 4 层 < 5
	_duel.enemy_hp = 10000
	ce.on_turn_end_after_enemy()
	_check(int(_duel.enemy_hp) == 10000 and not _events_contain("孢子爆裂"), "孢心：异常总层数 4 <5 不触发爆裂")
	_duel.enemy_status = {"burn": 3, "poison": 2}   # 5 层 → DoT = 3*12+2*9 = 54 → *1.2 = 64.8 → 65
	ce.on_turn_end_after_enemy()
	_check(int(_duel.enemy_hp) == 10000 - int(round(54.0 * 1.2)), "孢心：≥5 层触发预期 DoT ×1.2 穿透伤（预期掉血 %d，实测 %d）" % [int(round(54.0 * 1.2)), 10000 - int(_duel.enemy_hp)])
	_check(int(_duel.enemy_status["burn"]) == 3 and int(_duel.enemy_status["poison"]) == 2, "孢心：爆裂不消耗异常层数")

	# —— status_charm（疫病祭符 双轨）——
	_prep(R_STATUS)
	_check(absf(float(_duel.charm_status_boost) - 1.4) < 0.001, "疫病祭符：双轨静态 status_boost 1.5→1.4（实测 %.2f）" % float(_duel.charm_status_boost))
	_duel.enemy_status = {"burn": 2, "poison": 3, "frost": 0}
	ce.on_enemy_non_attack_intent("attack")
	_check(int(_duel.enemy_status["burn"]) == 2, "疫病祭符：普通攻击意图不触发瘟疫")
	ce.on_enemy_non_attack_intent("jam")
	_check(int(_duel.enemy_status["burn"]) == 3 and int(_duel.enemy_status["poison"]) == 4 and int(_duel.enemy_status["frost"]) == 0,
		"疫病祭符：干扰/非攻击意图使其全部已有正层异常各 +1（burn=%d poison=%d frost 0层保持%d）" % [int(_duel.enemy_status["burn"]), int(_duel.enemy_status["poison"]), int(_duel.enemy_status["frost"])])

	# —— rage_charm（狂怒护符 rage_ramp）——
	_prep(R_RAGE)
	ce.on_turn_start(1)
	_duel.turn_count = 1
	_check(absf(float(_mod("damage")["dmg_mult"]) - 1.0) < 0.001, "狂怒护符：第 1 回合无递增（×1.0）")
	ce.on_turn_start(2)
	_duel.turn_count = 2
	_check(absf(float(_mod("damage")["dmg_mult"]) - 1.1) < 0.001, "狂怒护符：第 2 回合 +10%（×1.1）")
	ce.on_turn_start(7)
	_duel.turn_count = 7
	_check(absf(float(_mod("damage")["dmg_mult"]) - 1.6) < 0.001, "狂怒护符：第 7 回合满层 +60%（×1.6）")
	ce.on_turn_start(10)
	_duel.turn_count = 10
	_check(absf(float(_mod("damage")["dmg_mult"]) - 1.6) < 0.001, "狂怒护符：第 10 回合仍封顶 ×1.6")
	# 禁疗消耗品：use() 拦截、零扣次、日志提示、不回血
	_duel.player_hp = 40
	_duel.player_hp_max = 100
	_duel.consumable_slots.assign([{"path": HEAL_POTION, "item_id": "heal_potion", "charges": 2, "uid": "rg_h"}])
	_duel.heal_consumable_used_this_room = false
	var hp_before := int(_duel.player_hp)
	_duel.consumable_system.use("rg_h")
	_check(int(_duel.player_hp) == hp_before and int(_duel.consumable_slots[0]["charges"]) == 2 and not bool(_duel.heal_consumable_used_this_room),
		"狂怒护符：use() 禁用治疗消耗品且零扣次、不置已用标记（HP %d / charges %d）" % [int(_duel.player_hp), int(_duel.consumable_slots[0]["charges"])])
	# 卸下后可用
	_equip([])
	_duel.consumable_system.use("rg_h")
	_check(int(_duel.consumable_slots[0]["charges"]) == 1 and int(_duel.player_hp) > hp_before,
		"狂怒护符：卸下后治疗消耗品恢复正常（charges %d / HP %d）" % [int(_duel.consumable_slots[0]["charges"]), int(_duel.player_hp)])


# ---------------------------------------------------------------------------
# 4b. Rare 8（下：后 4 件）
# ---------------------------------------------------------------------------

func _test_rare_part2() -> void:
	# —— abyss_bulwark（深渊壁垒）——
	_prep(R_ABYSS_B)
	_duel.player_shield = 14
	_duel.enemy_hp = 10000
	ce.on_after_spin_damage({})
	_check(int(_duel.player_shield) == 14 and int(_duel.enemy_hp) == 10000, "深渊壁垒：护盾 14 <15 不触发盾击")
	_duel.player_shield = 20
	ce.on_after_spin_damage({})
	# consume = round(20*0.3)=6 → shield 14，impact = round(6*2)=12
	_check(int(_duel.player_shield) == 14 and int(_duel.enemy_hp) == 10000 - 12,
		"深渊壁垒：盾 20 耗 30%%（6）→ 2.0× 穿透冲击 12（盾 %d，掉血 %d）" % [int(_duel.player_shield), 10000 - int(_duel.enemy_hp)])

	# —— cinder_heart（烬心）——
	_prep(R_CINDER)
	_duel.enemy_status = {"burn": 3, "poison": 5}
	_duel.enemy_hp = 10000
	# raw = 3*12 + 5*9 = 81；remain burn = ceil(1.5)=2，poison = ceil(2.5)=3
	ce.notify_triple()
	_check(int(_duel.enemy_hp) == 10000 - 81 and int(_duel.enemy_status["burn"]) == 2 and int(_duel.enemy_status["poison"]) == 3,
		"烬心：三连引爆灼烧/毒 100%% 穿透伤 81，层数保留半数向上取整（灼 %d / 毒 %d）" % [int(_duel.enemy_status["burn"]), int(_duel.enemy_status["poison"])])
	ce.on_pattern_triggered()
	ce.notify_triple()
	_check(int(_duel.enemy_hp) == 10000 - 81 and int(_duel.enemy_status["burn"]) == 2,
		"烬心：三连与牌谱共享每回合首次去重（同回合不二次引爆）")
	ce.on_turn_start(2)
	_duel.turn_count = 2
	ce.on_pattern_triggered()
	# 第 2 回合由牌谱触发：burn 2, poison 3 → raw = 2*12 + 3*9 = 51；remain burn=1, poison=2
	_check(int(_duel.enemy_hp) == 10000 - 81 - 51 and int(_duel.enemy_status["burn"]) == 1 and int(_duel.enemy_status["poison"]) == 2,
		"烬心：跨回合后 on_pattern_triggered 可再次引爆（再掉 51，灼剩 %d 毒剩 %d）" % [int(_duel.enemy_status["burn"]), int(_duel.enemy_status["poison"])])

	# —— mirror_charm（明镜护符 双轨）——
	_prep(R_MIRROR)
	_check(int(_duel.charm_interf_resist) == 2 and String(load(R_MIRROR).effect) == "interference_resist",
		"明镜护符：双轨静态抗扰 3→2（实测 %d）" % int(_duel.charm_interf_resist))
	_set_grid([SYM_AXE, SYM_BLOCK, SYM_BURN], ["none", "none", "fire"])
	_set_grid([SYM_AXE, SYM_BLOCK, SYM_BURN], ["none", "none", "fire"])
	_duel.player_shield = 0
	_duel.player_frost = 1
	_duel.frozen_cols = [0]
	_duel.player_status = {"poison": 2}
	_duel.apply_debuff("weak", 3)
	# frozen_cols 有冻结列时不算三异有效符；先验证封锁边界再清冻结测净化顺序
	ce.on_after_spin_damage({})
	_check(int(_duel.player_shield) == 0 and int(_duel.player_frost) == 1, "明镜止水：存在冻结列时三异有效符判定为 false")
	_duel.frozen_cols = []
	ce.on_after_spin_damage({})
	_check(int(_duel.player_shield) == 10 and int(_duel.player_frost) == 0 and int(_duel.player_status.get("poison", 0)) == 2 and _duel.debuffs.has("weak"),
		"明镜止水：三异有效符 +10 盾并优先净化霜（清霜后毒/debuff 未动）")
	# 再次触发净化毒（need reset freeze off, distinct still true）
	ce.on_after_spin_damage({})
	_check(int(_duel.player_status.get("poison", 0)) == 1 and _duel.debuffs.has("weak"), "明镜止水：霜清完后优先净化毒 1 层（毒剩 1）")
	_duel.player_status = {}
	ce.on_after_spin_damage({})
	_check(not _duel.debuffs.has("weak") and int(_duel.player_shield) == 30, "明镜止水：无霜无毒后净化 debuff（active=%s，3 次共 +30 盾实测 %d）" % [str(_duel.debuffs.active.keys()), int(_duel.player_shield)])
	_duel.player_shield = 0
	_set_grid([SYM_AXE, SYM_AXE, SYM_BLOCK])
	ce.on_after_spin_damage({})
	_check(int(_duel.player_shield) == 0, "明镜止水：两列 resource_path 相同（非两两不同）不给盾")
	_set_grid([SYM_AXE, SYM_TRASH, SYM_BLOCK])
	ce.on_after_spin_damage({})
	_check(int(_duel.player_shield) == 0, "明镜止水：含废铁/MISS 列不给盾")

	# —— ossuary_charm（骸骨护符 ossuary）——
	_prep(R_OSSUARY)
	_check(String(load(R_OSSUARY).rarity) == "rare" and String(load(R_OSSUARY).trigger_id) == "ossuary",
		"骸骨护符：rarity=rare 且 trigger_id=ossuary")
	var max0 := int(_duel.player_hp_max)
	_duel.player_shield = 0
	ce.on_armor_broken()
	ce.on_armor_broken()   # 同次重复破甲不叠加（每房最多 1 次）
	_check(int(_duel.player_hp_max) == max0 + 6 and int(_duel.player_shield) == 10, "骸骨护符：每房首次破甲 +6 生命上限并回 6、+10 盾，重复破甲不叠加")
	ce.on_enemy_killed()
	ce.on_enemy_killed()   # 击杀每房只 1 次
	_check(int(_duel.player_hp_max) == max0 + 12 and int(_duel.player_shield) == 20, "骸骨护符：击杀再 +6 上限/+10 盾且击杀至多 1 次（累计上限 +12）")
	ce.reset_room()
	ce.on_armor_broken()
	_check(int(_duel.player_hp_max) == max0 + 18, "骸骨护符：reset_room 重置每房额度后新房破甲可再触发")
	# 商店治疗价格 +50%，非治疗不变
	var p_heal_base: int = _duel._shop_system.shop_price("active", -1, HEAL_POTION)
	_duel.deprived_level = 1
	var p_heal_no_charm: int = _duel._shop_system.shop_price("active", -1, HEAL_POTION)
	_duel.deprived_level = 0
	var p_pur_base: int = _duel._shop_system.shop_price("active", -1, PURIFY_POTION)
	ce.reset_room() # 不影响 price mult
	_check(p_heal_base > p_heal_no_charm and float(p_heal_base) / maxf(1.0, float(p_heal_no_charm)) > 1.40,
		"骸骨护符：商店治疗类补给价格 +50%%（%d → %d，非剥夺基准 %d）" % [p_heal_no_charm, p_heal_base, p_heal_no_charm])
	_equip([])
	_check(_duel._shop_system.shop_price("active", -1, HEAL_POTION) == p_heal_no_charm and _duel._shop_system.shop_price("active", -1, PURIFY_POTION) == p_pur_base,
		"骸骨护符：卸下后治疗价格还原且非治疗类消耗品价格不受影响")


# ---------------------------------------------------------------------------
# 5. 主链接入源码接线核查
# ---------------------------------------------------------------------------

func _test_integration_wiring() -> void:
	var enemy_src := FileAccess.get_file_as_string("res://scripts/battle/enemy_system.gd")
	var combat_src := FileAccess.get_file_as_string("res://scripts/battle/combat_system.gd")
	var turn_src := FileAccess.get_file_as_string("res://scripts/battle/turn_flow.gd")
	var cons_src := FileAccess.get_file_as_string("res://scripts/systems/consumable_system.gd")
	var shop_src := FileAccess.get_file_as_string("res://scripts/systems/shop_system.gd")
	_check(enemy_src.count("on_turn_end_after_enemy()") >= 2 and enemy_src.contains("on_enemy_non_attack_intent"),
		"接线：EnemySystem 眩晕与普通行动末尾均接 on_turn_end_after_enemy，且接 on_enemy_non_attack_intent")
	_check(combat_src.contains("blocks_passive_shield()") and combat_src.contains("on_pattern_triggered()")
		and combat_src.contains("flat_bonus") and combat_src.contains("shield_mult"),
		"接线：CombatSystem 接入符号盾归零拦截、牌谱钩子、flat_bonus 与 shield_mult 消费")
	_check(turn_src.contains("charm_effects.on_enemy_killed()"), "接线：TurnFlow._settle_kill_async 统一死亡收口调用 on_enemy_killed")
	_check(cons_src.contains("blocks_heal_consumable()") and shop_src.contains("shop_heal_price_mult()"),
		"接线：ConsumableSystem 与 ShopSystem 分别接入禁疗与商店治疗价格钩子")


# ---------------------------------------------------------------------------
# 6. deprived_level >= 1 全 19 件封锁 + 行为代价同步解封
# ---------------------------------------------------------------------------

func _test_deprivation_gate() -> void:
	for tid in REG_TRIGGER_PATHS.keys():
		var path := String(REG_TRIGGER_PATHS[tid])
		_reset_stage()
		_equip([path])
		# 制造可触发环境
		_duel.player_shield = 20
		_duel.player_hp = 50
		_duel.enemy_status = {"burn": 3, "poison": 3}
		_set_grid([SYM_AXE, SYM_TRASH, SYM_BLOCK])
		_duel.deprived_level = 1
		var hp0 := int(_duel.player_hp)
		var max0 := int(_duel.player_hp_max)
		var sh0 := int(_duel.player_shield)
		var gold0 := int(_duel.gold)
		var ehp0 := int(_duel.enemy_hp)
		ce.on_room_start()   # reset_room 清零，但不清 game state
		_duel.player_shield = sh0
		_duel.player_hp = hp0
		_duel.enemy_status = {"burn": 3, "poison": 3}
		ce.on_turn_start(2)
		ce.on_pre_resolve_spin(_duel.grid)
		var m: Dictionary = _mod("damage")
		ce.on_after_spin_damage({"trash_count": 1, "triple": true})
		ce.notify_triple()
		ce.on_armor_broken()
		ce.on_status_applied("poison", 1)
		ce.on_player_incoming_damage(20, 20, 20, 0)
		ce.on_turn_end_after_enemy()
		ce.on_enemy_killed()
		ce.on_enemy_non_attack_intent("jam")
		ce.on_pattern_triggered()
		var neutral: bool = float(m["dmg_mult"]) == 1.0 and float(m["pierce_ratio"]) == 0.0 and float(m.get("flat_bonus", 0.0)) == 0.0 and float(m.get("shield_mult", 1.0)) == 1.0
		var fields_clean: bool = _new_fields_snapshot() == _initial_new_fields_snapshot()
		# on_room_start 后 _blood_pact_self_turn / 等均为初值；on_turn_start 轮转布尔仍 false
		var cost_neutral: bool = (not bool(ce.blocks_heal_consumable())) and (not bool(ce.blocks_passive_shield())) and absf(float(ce.shop_heal_price_mult()) - 1.0) < 0.001 and absf(float(ce.damage_taken_mult()) - 1.0) < 0.001
		_check(neutral and fields_clean and cost_neutral and int(_duel.player_hp) == hp0 and int(_duel.player_hp_max) == max0
			and int(_duel.player_shield) == sh0 and int(_duel.gold) == gold0 and int(_duel.enemy_hp) == ehp0
			and int(_duel.enemy_status["burn"]) == 3 and int(_duel.enemy_status["poison"]) == 3,
			"剥夺封锁：%s（%s）在 deprived_level=1 下钩子零收益、状态零写入、行为代价接口同步解封" % [path.get_file().get_basename(), String(tid)])


# ---------------------------------------------------------------------------
# 7. reset 清零 15 个新字段 + 全局 randi 序列逐位不变 + 源码零 RNG 审计
# ---------------------------------------------------------------------------

func _test_lifecycle_reset_and_rng() -> void:
	# 先弄脏全部 15 个新字段（通过真实钩子或组合状态）
	_reset_stage()
	_equip([U_BULWARK, U_THORN, U_VENOM_L, U_BLOOD, U_GAMBLER, U_GLASS, R_CINDER, R_OSSUARY, U_PIERCE])
	_duel.player_shield = 5
	_duel.player_hp = 60
	_duel.enemy_status = {"burn": 3, "poison": 3}
	_set_grid([SYM_AXE, SYM_AXE, SYM_TRASH])
	ce.on_turn_end_after_enemy()
	ce.on_turn_start(1)
	ce.on_player_incoming_damage(20, 10, 10, 10)
	ce.on_status_applied("poison", 1)
	ce.on_pre_resolve_spin(_duel.grid)
	ce.on_after_spin_damage({"trash_count": 1})
	ce.notify_triple()
	ce.on_armor_broken()
	ce.on_enemy_killed()
	ce.on_turn_start(2)
	var dirty: bool = _new_fields_snapshot() != _initial_new_fields_snapshot()
	ce.reset_room()
	_check(dirty and _new_fields_snapshot() == _initial_new_fields_snapshot(), "生命周期：触发弄脏后 reset_room() 将 15 个新字段 100% 清零")
	ce._bulwark_next_turn = true
	ce._cinder_fired_turn = 9
	ce.reset_run()
	_check(_new_fields_snapshot() == _initial_new_fields_snapshot(), "生命周期：reset_run() 同样清零全部 15 个新字段")

	# 全局 RNG 序列：同种子下「不装护符跑同一套固定动作」与「装全 19 件护符跑同一套固定动作」后的 48 位 randi() 逐位相等
	seed(20261229)
	_run_rng_battery(false)
	var seq_a: Array[int] = []
	for i in range(48):
		seq_a.append(randi())
	seed(20261229)
	_run_rng_battery(true)
	var seq_b: Array[int] = []
	for i in range(48):
		seq_b.append(randi())
	_check(seq_a == seq_b, "RNG 红线：装全套 19 件新钩子护符触发前后，48 位全局 randi() 序列逐位相等（0 全局 RNG 消耗）")

	# 源码零全局 RNG 审计（剥离 # 注释与字符串字面量中的注释后扫描代码）
	var src_text := FileAccess.get_file_as_string(SYS_SCRIPT)
	var rng_found := false
	for raw_line in src_text.split("\n"):
		var code_line := String(raw_line).strip_edges()
		if code_line.begins_with("#"):
			continue
		code_line = code_line.split("#")[0]
		for bad in ["randf(", "randi(", "randf_range(", "randi_range(", "randfn(", "randin("]:
			if code_line.contains(bad):
				rng_found = true
	_check(not rng_found, "RNG 红线：CharmEffectSystem 非注释代码零全局 randf()/randi() 调用")


func _run_rng_battery(with_charms: bool) -> void:
	var paths: Array = []
	if with_charms:
		for tid in REG_TRIGGER_PATHS.keys():
			paths.append(String(REG_TRIGGER_PATHS[tid]))
	_reset_stage()
	_equip(paths)
	ce.on_room_start()
	_duel.player_shield = 16
	_duel.player_hp = 80
	_duel.enemy_status = {"burn": 4, "poison": 3}
	_set_grid([SYM_AXE, SYM_AXE, SYM_TRASH])
	ce.on_turn_start(1)
	ce.on_turn_end_after_enemy()
	ce.on_turn_start(2)
	ce.on_pre_resolve_spin(_duel.grid)
	for k in ["damage", "shield", "status"]:
		ce.modify_symbol_attack({"kind": k, "elem": "fire", "crit_mult": 1.2})
	ce.notify_triple()
	ce.on_after_spin_damage({"trash_count": 1, "total_damage": 20.0})
	ce.on_armor_broken()
	ce.on_status_applied("burn", 1)
	ce.on_player_incoming_damage(25, 16, 16, 9)
	ce.on_enemy_non_attack_intent("jam")
	ce.on_pattern_triggered()
	ce.on_turn_end_after_enemy()
	ce.on_enemy_killed()
	ce.shop_heal_price_mult()
	ce.blocks_heal_consumable()
	ce.blocks_passive_shield()
	ce.damage_taken_mult()
