extends Node

# ============================================================================
# W14-E3（2026-12-09）：元素守护的 HUD 与反馈。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/element_ward_hud_test.tscn
#
# 口径：方案 §8.1（单护盾 + 守护小图标）、§4.3（攻击元素/基础值/穿透/多段在
# SPIN 前可见）、§8.2（逐段预览：原始/守护倍率/盾挡/穿透/最终损失）、
# §8.3（盾破与守护失效归因）。
# 本套件只读 HUD 文本/可见性与账本，不改结算。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const FROST_DAGGER := "res://resources/weapon_templates/frost_dagger.tres"

var _duel: DuelController
var _hud: BattleHud
var _checks := 0
var _fails := 0


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = await _spawn_duel()
	if _duel == null:
		print("E3|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_hud = _duel.hud

	_group_a_shield_badge()
	_group_b_intent_element()
	_group_c_intent_tooltip()
	_group_d_breakdown()

	print("E3|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# A · 护盾盾段按守护元素着色（2026-12-24：取代 WardBadge 文字徽标）
# ---------------------------------------------------------------------------
func _group_a_shield_badge() -> void:
	_fresh(10)
	_check(_hud.find_child("WardBadge", true, false) == null,
		"A 条尾汉字徽标 WardBadge 已移除")
	_check(_hud.player_hp_bar.base.is_equal_approx(BattleHud.HP_BAR_RED),
		"A 血条为鲜红（%s）" % _hud.player_hp_bar.base.to_html(false))
	_duel.ward_element = "fire"
	_duel.invalidate_state()
	_hud._refresh_meta()
	_check(_hud.player_hp_bar.shield_color.is_equal_approx(BattleHud.WARD_SHIELD_COLORS["fire"]),
		"A 火守护 → 盾段橙红（%s）" % _hud.player_hp_bar.shield_color.to_html(false))
	_check(_hud.player_hp_bar.tooltip_text.contains("元素守护：火"),
		"A 血条 tooltip 说明守护元素（%s）" % _hud.player_hp_bar.tooltip_text)

	_duel.ward_element = "none"
	_duel.invalidate_state()
	_hud._refresh_meta()
	_check(_hud.player_hp_bar.shield_color.is_equal_approx(BattleHud.SHIELD_COLOR_PLAIN),
		"A 无守护 → 盾段钢蓝（%s）" % _hud.player_hp_bar.shield_color.to_html(false))

	# 盾为 0：守护状态保留到敌方行动结束，颜色仍跟随守护；tooltip 标明暂不生效。
	_fresh(0)
	_duel.ward_element = "ice"
	_duel.invalidate_state()
	_hud._refresh_meta()
	_check(_hud.player_hp_bar.shield_color.is_equal_approx(BattleHud.WARD_SHIELD_COLORS["ice"]),
		"A 冰守护 → 盾段冰青（%s）" % _hud.player_hp_bar.shield_color.to_html(false))
	_check(_hud.player_hp_bar.tooltip_text.contains("暂不生效"),
		"A 盾=0 tooltip 标明不生效（%s）" % _hud.player_hp_bar.tooltip_text)
	_check(_hud.enemy_hp_bar.shield_color.is_equal_approx(BattleHud.SHIELD_COLOR_ENEMY_ARMOR),
		"A 敌人护甲与玩家盾异色（%s）" % _hud.enemy_hp_bar.shield_color.to_html(false))


# ---------------------------------------------------------------------------
# B · 意图显示攻击元素
# ---------------------------------------------------------------------------
func _group_b_intent_element() -> void:
	_fresh(10)
	_duel.enemy_intent = {"data": _duel.status_system.intent_def("attack"),
		"type": "attack", "value": 24, "attack_element": "fire"}
	_duel.invalidate_state()
	_hud._refresh_meta()
	_check(_hud.enemy_intent_label.text.begins_with("火 "),
		"B 攻击意图带元素前缀（%s）" % _hud.enemy_intent_label.text)
	_check(_hud.enemy_intent_label.text.contains("24"),
		"B 攻击意图仍显示基础数值（%s）" % _hud.enemy_intent_label.text)

	_duel.enemy_intent = {"data": _duel.status_system.intent_def("double"),
		"type": "double", "value": 10, "attack_element": "ice"}
	_duel.invalidate_state()
	_hud._refresh_meta()
	_check(_hud.enemy_intent_label.text.begins_with("冰 ") and _hud.enemy_intent_label.text.contains("×2"),
		"B 多段意图显示元素与 ×2（%s）" % _hud.enemy_intent_label.text)

	_duel.enemy_intent = {"data": _duel.status_system.intent_def("attack"),
		"type": "attack", "value": 24, "attack_element": "none"}
	_duel.invalidate_state()
	_hud._refresh_meta()
	_check(not _hud.enemy_intent_label.text.begins_with("火 ")
			and not _hud.enemy_intent_label.text.begins_with("冰 "),
		"B 无元素意图不加前缀（%s）" % _hud.enemy_intent_label.text)


# ---------------------------------------------------------------------------
# C · 意图 tooltip：元素 / 穿透 / 多段
# ---------------------------------------------------------------------------
func _group_c_intent_tooltip() -> void:
	_fresh(10)
	_duel.enemy_intent = {"data": _duel.status_system.intent_def("attack"),
		"type": "attack", "value": 24, "attack_element": "fire"}
	_duel.enemy_attack_pierce_pct = 0.25
	_duel.invalidate_state()
	var tip: String = _hud._intent_cycle_tooltip()
	_check(tip.contains("攻击元素：火"), "C tooltip 显示攻击元素（%s）" % tip)
	_check(tip.contains("穿透：25%"), "C tooltip 显示穿透比例（%s）" % tip)
	_check(tip.contains("不吃守护/护盾"), "C tooltip 说明穿透不吃守护（%s）" % tip)

	_duel.enemy_intent = {"data": _duel.status_system.intent_def("double"),
		"type": "double", "value": 10, "attack_element": "ice"}
	_duel.invalidate_state()
	tip = _hud._intent_cycle_tooltip()
	_check(tip.contains("攻击元素：冰"), "C 多段 tooltip 显示元素（%s）" % tip)
	_check(tip.contains("多段：2 段") and tip.contains("每段独立判盾"),
		"C 多段 tooltip 说明两段独立判盾（%s）" % tip)
	_duel.enemy_attack_pierce_pct = 0.0


# ---------------------------------------------------------------------------
# D · 受击分项：原始/守护倍率/盾挡/受/穿/盾破
# ---------------------------------------------------------------------------
func _group_d_breakdown() -> void:
	# D1 单段火守护：24→19，盾挡 19，受 0。
	_fresh(20)
	_duel.ward_element = "fire"
	_duel.combat.enemy_deal_damage(24, "attack", "", "fire")
	var txt: String = _hud.player_hit_breakdown_text(_duel.damage_preview)
	_check(txt.contains("攻24"), "D1 分项保留原始攻击（%s）" % txt)
	_check(txt.contains("火守×0.7") and txt.contains("抵御 ×0.7"), "D1 分项显示守护元素倍率与抵御标签（%s）" % txt)
	_check(txt.contains("盾挡17") and txt.contains("受0"),
		"D1 分项显示盾挡与最终 HP 损失（%s）" % txt)

	# D2 多段盾破：第 1 段 ×0.8 全挡，第 2 段无守护 12，附带盾破归因。
	_fresh(8)
	_duel.ward_element = "fire"
	_duel.enemy_system._do_double({"type": "double", "value": 12, "attack_element": "fire"})
	txt = _hud.player_hit_breakdown_text(_duel.damage_preview)
	_check(txt.contains("火守×0.7") and txt.contains("盾挡8") and txt.contains("受12"),
		"D2 多段分项：倍率/盾挡/受（%s）" % txt)
	_check(txt.contains("盾破·守护失效"),
		"D2 多段盾破显示守护失效（%s）" % txt)

	# D3 穿透段：分项带穿透值，守护只作用于可格挡段。
	_fresh(30)
	_duel.ward_element = "fire"
	_duel.enemy_attack_pierce_pct = 0.25
	_duel.enemy_system._do_attack({"type": "attack", "value": 40, "attack_element": "fire"})
	txt = _hud.player_hit_breakdown_text(_duel.damage_preview)
	_check(txt.contains("穿10"), "D3 分项显示穿透旁路（%s）" % txt)
	_check(txt.contains("盾挡28") and txt.contains("受0"),
		"D3 可格挡段按 ×0.7 守护倍率（盾挡 28、攻击通道受 0，穿透 10 另计）（%s）" % txt)

	# D4 无守护：保持旧口径，不出现「守」。
	_fresh(40)
	_duel.ward_element = "none"
	_duel.combat.enemy_deal_damage(100, "attack", "", "fire")
	txt = _hud.player_hit_breakdown_text(_duel.damage_preview)
	_check(txt == "攻100 盾挡40 受60",
		"D4 无守护保持旧分项（%s）" % txt)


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
	d.invalidate_state()


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
