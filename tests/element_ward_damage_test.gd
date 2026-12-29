extends Node

# ============================================================================
# W14-E2（2026-12-09）：元素守护的结算与伤害账本。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/element_ward_damage_test.tscn
#
# 冻结口径：E0 §1 倍率、§5.2 结算顺序、§2.3 每段独立判盾、§5.1 裁定 1（穿透旁路叠加）。
# 本套件只读结算结果与 damage_preview 账本；不改任何数值配置。
#
# A 倍率映射（Sprint 2C）：ElementCounter.ward_multiplier = 0.70 / 1.00 / 1.25（含毒×火守护 0.70）。
# B 单段：守护减伤 → 护盾吸收 → HP 溢出；盾=0 不生效；无守护走原口径。
# C 多段：每段独立判盾，盾破后后续段 1.00；多段共用同一攻击元素。
# D 穿透：旁路直扣不吃守护/护盾；可格挡段仍按守护倍率。
# E 排除项：DoT / 反弹不吃守护。
# F 意图接线：take_turn 从意图 attack_element 取元素；敌方行动结束清空守护。
# G 账本：逐段明细与聚合值、预览 = 结算。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const FROST_DAGGER := "res://resources/weapon_templates/frost_dagger.tres"

var _duel: DuelController
var _checks := 0
var _fails := 0


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = await _spawn_duel()
	if _duel == null:
		print("E2|RESULT FAIL (boot)")
		get_tree().quit(2)
		return

	_group_a_multipliers()
	_group_b_single_segment()
	_group_c_multi_segment()
	_group_d_pierce()
	_group_e_excluded()
	_group_f_intent_wiring()
	_group_g_ledger()

	print("E2|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# A · 倍率映射（关系读取沿用 ElementCounter.multiplier）
# ---------------------------------------------------------------------------
func _group_a_multipliers() -> void:
	_check(is_equal_approx(ElementCounter.ward_multiplier("fire", "fire"), 0.70),
		"A 同元素 → 0.70（Sprint 2C）")
	_check(is_equal_approx(ElementCounter.ward_multiplier("poison", "fire"), 0.70),
		"A 毒攻击 × 火守护（被消毒/抵抗）→ 0.70（Sprint 2C）")
	_check(is_equal_approx(ElementCounter.ward_multiplier("fire", "ice"), 1.25),
		"A 火攻击 × 冰守护（克制）→ 1.25")
	_check(is_equal_approx(ElementCounter.ward_multiplier("poison", "dark"), 1.25),
		"A 毒攻击 × 暗守护（克制）→ 1.25")
	_check(is_equal_approx(ElementCounter.ward_multiplier("poison", "ice"), 1.00),
		"A 毒攻击 × 冰守护（中性）→ 1.00")
	_check(is_equal_approx(ElementCounter.ward_multiplier("fire", "light"), 1.00),
		"A 火攻击 × 光守护（中性）→ 1.00")
	_check(is_equal_approx(ElementCounter.ward_multiplier("none", "fire"), 1.00)
			and is_equal_approx(ElementCounter.ward_multiplier("fire", "none"), 1.00),
		"A 任一方 none → 1.00")


# ---------------------------------------------------------------------------
# B · 单段：守护 → 护盾 → HP
# ---------------------------------------------------------------------------
func _group_b_single_segment() -> void:
	# B1 无守护：24 攻击 / 20 盾 → 盾挡 20，HP -4。
	_fresh(20)
	_duel.combat.enemy_deal_damage(24, "attack", "", "fire")
	_check(int(_duel.player_hp) == 96 and int(_duel.player_shield) == 0,
		"B1 无守护：24/20盾 → HP 96 / 盾 0（HP %d 盾 %d）" % [_duel.player_hp, _duel.player_shield])
	var pv = _duel.damage_preview
	_check(pv.player_raw_attack == 24 and pv.player_ward_adjusted == 24
			and pv.player_shield_blocked == 20 and pv.player_hp_loss == 4,
		"B1 无守护账本：raw/adjusted/blocked/loss = 24/24/20/4（%d/%d/%d/%d）"
			% [pv.player_raw_attack, pv.player_ward_adjusted, pv.player_shield_blocked, pv.player_hp_loss])

	# B2 火守护 × 火攻击（Sprint 2C ×0.70）：24 → round(16.8)=17，盾 20 → 盾剩 3，HP 不变。
	_fresh(20)
	_duel.ward_element = "fire"
	_duel.combat.enemy_deal_damage(24, "attack", "", "fire")
	_check(int(_duel.player_hp) == 100 and int(_duel.player_shield) == 3,
		"B2 同元素守护：24→17，盾 20→3，HP 100（HP %d 盾 %d）" % [_duel.player_hp, _duel.player_shield])
	pv = _duel.damage_preview
	_check(pv.player_raw_attack == 24 and pv.player_ward_adjusted == 17
			and pv.player_ward_element == "fire" and is_equal_approx(pv.player_segments[0]["mult"], 0.7),
		"B2 账本保留原始 24 / 守护后 17 / 火守护 / ×0.7")

	# B3 冰守护 × 火攻击：24 → 30，盾 20 → HP -10。
	_fresh(20)
	_duel.ward_element = "ice"
	_duel.combat.enemy_deal_damage(24, "attack", "", "fire")
	_check(int(_duel.player_hp) == 90 and int(_duel.player_shield) == 0,
		"B3 被克：24→30，盾挡 20，HP -10（HP %d）" % _duel.player_hp)

	# B4 护盾为 0：守护不生效，按 24 扣血。
	_fresh(0)
	_duel.ward_element = "fire"
	_duel.combat.enemy_deal_damage(24, "attack", "", "fire")
	_check(int(_duel.player_hp) == 76,
		"B4 盾=0 守护不生效（HP %d，预期 76）" % _duel.player_hp)

	# B5 中性守护：fire 攻击 × light 守护 = 1.00，与原口径一致。
	_fresh(20)
	_duel.ward_element = "light"
	_duel.combat.enemy_deal_damage(24, "attack", "", "fire")
	_check(int(_duel.player_hp) == 96 and int(_duel.player_shield) == 0,
		"B5 中性守护：24 全额（HP %d 盾 %d）" % [_duel.player_hp, _duel.player_shield])


# ---------------------------------------------------------------------------
# C · 多段：每段独立判盾，盾破后 1.00
# ---------------------------------------------------------------------------
func _group_c_multi_segment() -> void:
	_fresh(8)
	_duel.ward_element = "fire"
	_duel.enemy_system._do_double({"type": "double", "value": 12, "attack_element": "fire"})
	# Sprint 2C：第 1 段 round(12×0.7)=8 → 盾 8 全挡打空，ward_element 立即归 none；第 2 段无守护 12 全额。
	_check(int(_duel.player_hp) == 88 and int(_duel.player_shield) == 0 and _duel.ward_element == "none",
		"C 多段盾破并立即清守护：HP 88 / 盾 0 / ward=%s（HP %d 盾 %d）" % [_duel.ward_element, _duel.player_hp, _duel.player_shield])
	var pv = _duel.damage_preview
	_check(pv.player_segment_count == 2,
		"C 多段账本 2 段（%d）" % pv.player_segment_count)
	if pv.player_segment_count == 2:
		var s1: Dictionary = pv.player_segments[0]
		var s2: Dictionary = pv.player_segments[1]
		_check(int(s1["adjusted"]) == 8 and int(s1["blocked"]) == 8 and int(s1["dealt"]) == 0
				and is_equal_approx(float(s1["mult"]), 0.7),
			"C 第 1 段 12→8 全挡 ×0.7（%s）" % str(s1))
		_check(int(s2["adjusted"]) == 12 and int(s2["blocked"]) == 0 and int(s2["dealt"]) == 12
				and is_equal_approx(float(s2["mult"]), 1.0),
			"C 第 2 段盾破后 12 全额 ×1.0（%s）" % str(s2))
		_check(String(s1["element"]) == "fire" and String(s2["element"]) == "fire",
			"C 多段共用同一攻击元素（%s / %s）" % [s1["element"], s2["element"]])


# ---------------------------------------------------------------------------
# D · 穿透：旁路不吃守护/护盾（E0 裁定 1：叠加保留）
# ---------------------------------------------------------------------------
func _group_d_pierce() -> void:
	_fresh(30)
	_duel.ward_element = "fire"
	_duel.enemy_attack_pierce_pct = 0.25
	_duel.enemy_system._do_attack({"type": "attack", "value": 40, "attack_element": "fire"})
	# Sprint 2C ×0.70：穿透旁路仍 10 直扣 HP（不受守护）；可格挡段守护后 28 由 30 盾全挡 → 盾剩 2，攻击通道受 0。
	_check(int(_duel.player_hp) == 90 and int(_duel.player_shield) == 2,
		"D 穿透+守护（×0.70）：HP 90 / 盾 2（HP %d 盾 %d）" % [_duel.player_hp, _duel.player_shield])
	var pv = _duel.damage_preview
	_check(pv.player_pierce_bypass == 10,
		"D 穿透旁路全额 10，不吃守护（%d）" % pv.player_pierce_bypass)
	_check(pv.player_ward_adjusted == 28 and pv.player_shield_blocked == 28 and pv.player_hp_loss == 0
			and (100 - int(_duel.player_hp)) == 10,
		"D 可格挡段守护后 28 盾挡 28（攻击通道 HP 损 %d，总 HP 损含穿透为 10）"
			% [pv.player_hp_loss])
	_check(pv.player_segments.size() == 2 and String(pv.player_segments[0]["kind"]) == "pierce"
			and String(pv.player_segments[1]["kind"]) == "attack",
		"D 账本把穿透段与可格挡段分开（%s）" % str(pv.player_segments))


# ---------------------------------------------------------------------------
# E · 排除项：DoT / 反弹不吃守护
# ---------------------------------------------------------------------------
func _group_e_excluded() -> void:
	_fresh(100)
	_duel.ward_element = "fire"
	_duel.combat.enemy_deal_damage(24, "dot", "☣ 中毒")
	_check(int(_duel.player_shield) == 76,
		"E DoT 不吃守护：24 全额扣盾（盾 %d）" % _duel.player_shield)
	_check(_duel.damage_preview.player_segment_count == 0,
		"E DoT 不入攻击账本（%d）" % _duel.damage_preview.player_segment_count)

	_fresh(100)
	_duel.ward_element = "fire"
	_duel.combat.enemy_deal_damage(24, "reflect", "🪨 石屑反弹")
	_check(int(_duel.player_shield) == 76,
		"E 反弹不吃守护：24 全额扣盾（盾 %d）" % _duel.player_shield)


# ---------------------------------------------------------------------------
# F · 意图接线：take_turn 读取 attack_element；行动结束清守护
# ---------------------------------------------------------------------------
func _group_f_intent_wiring() -> void:
	_fresh(20)
	_duel.ward_element = "fire"
	_duel.enemy_intent = {"type": "attack", "value": 24, "attack_element": "fire"}
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 100 and int(_duel.player_shield) == 3,
		"F take_turn 读取意图攻击元素并应用 ×0.70 守护（HP %d 盾 %d）"
			% [_duel.player_hp, _duel.player_shield])
	_check(_duel.ward_element == "fire",
		"F Sprint 2C 口径 A：护盾未破（剩 3）敌方行动结束保留火守护（%s）" % _duel.ward_element)
	var pv = _duel.damage_preview
	_check(pv.player_segments.size() == 1 and String(pv.player_segments[0]["element"]) == "fire",
		"F 账本记录意图攻击元素（%s）" % str(pv.player_segments))

	# F2 无元素意图：即使有火守护也按 1.00。
	_fresh(20)
	_duel.ward_element = "fire"
	_duel.enemy_intent = {"type": "attack", "value": 24}
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 96 and int(_duel.player_shield) == 0,
		"F2 攻击元素 none 时守护 1.00（HP %d 盾 %d）" % [_duel.player_hp, _duel.player_shield])


# ---------------------------------------------------------------------------
# G · 账本：聚合 = 逐段之和；原始攻击不受守护修改
# ---------------------------------------------------------------------------
func _group_g_ledger() -> void:
	_fresh(50)
	_duel.ward_element = "fire"
	_duel.combat.enemy_deal_damage(100, "attack", "", "fire")   # ×0.7=70，盾 50 被打空 → 立即清守护，本段受 20
	_duel.combat.enemy_deal_damage(100, "attack", "", "fire")   # 已无守护无盾 → 100 全额
	var pv = _duel.damage_preview
	_check(pv.player_raw_attack == 200,
		"G 原始攻击聚合不被守护改写（%d）" % pv.player_raw_attack)
	_check(pv.player_ward_adjusted == 170,
		"G 守护后聚合 = 70+100（首段 ×0.7 破盾后次段回 1.0，实测 %d）" % pv.player_ward_adjusted)
	_check(pv.player_shield_blocked == 50 and pv.player_hp_loss == 120,
		"G 盾挡/HP 损失聚合对账（%d/%d，预期 50/120）" % [pv.player_shield_blocked, pv.player_hp_loss])
	_check(int(_duel.player_hp) == 100 - pv.player_total_hp_loss(),
		"G 预览总损失 = 实际 HP 损失（HP %d 损失 %d）"
			% [_duel.player_hp, pv.player_total_hp_loss()])
	_check(pv.player_segments.size() == 2
			and int(pv.player_segments[0]["adjusted"]) + int(pv.player_segments[1]["adjusted"]) == 170
			and is_equal_approx(float(pv.player_segments[0]["mult"]), 0.7)
			and is_equal_approx(float(pv.player_segments[1]["mult"]), 1.0),
		"G 逐段明细之和 = 聚合且首段 0.7 / 破盾后次段 1.0（%s）" % str(pv.player_segments))


# ---------------------------------------------------------------------------
# 夹具
# ---------------------------------------------------------------------------
func _spawn_duel() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel := scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.demo_config.enabled = false
	duel.selected_loadout.assign([FIRE_SWORD, FROST_DAGGER])
	duel.selected_consumables.clear()
	duel.selected_skills.clear()
	duel.selected_charms.clear()
	duel._confirm_loadout()
	await get_tree().process_frame
	return duel


func _fresh(shield: int) -> void:
	var d := _duel
	d.player_hp = 100
	d.player_hp_max = 100
	d.player_shield = shield
	d.enemy_hp = 5000
	d.enemy_hp_max = 5000
	d.enemy_armor = 0
	d.enemy_armor_max = 0
	d.boss_atk_mult = 1.0
	d._pattern_enemy_atk_mult = 1.0
	d.enemy_attack_pierce_pct = 0.0
	d.enemy_attack_poison = 0
	d.enemy_extra_attacks = []
	d.ward_element = "none"
	d.enemy_intent = {}
	if d.debuffs != null:
		d.debuffs.reset()
	d.enemy_status.clear()
	d.damage_preview.reset(d.turn_count)
	d.combat._reset_turn_state()


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
