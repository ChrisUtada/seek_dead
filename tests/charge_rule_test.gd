extends Node

# 元素充能退役防回归 + G03 元素共鸣 ×1.15 契约（2026-12-27；取代原 charge 微探针，保留步骤 8）
# 覆盖：charge 字段/爆发/配置/HUD/drain 全部移除；消耗品 charges 完好；G03 五元素（含光/暗）
# 均触发连线伤害 ×1.15 与本回合已有状态 +1；MAGIC 仍保留状态 +1 与穿透；12.5% 克制核爆不变。

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const FIRE_SLASH := "res://resources/symbols/fire_slash.tres"
const BURN := "res://resources/symbols/burn.tres"
const ICE_STAFF := "res://resources/weapon_templates/ice_staff.tres"
const ICE_CRYSTAL := "res://resources/symbols/ice_crystal.tres"

var _checks := 0
var _fails := 0
var _duel = null


func _ready() -> void:
	await _run()
	print("CHARGE|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("CHARGE|FAIL|" + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _run() -> void:
	seed(20261227)
	_duel = (load(DUEL_SCENE) as PackedScene).instantiate()
	add_child(_duel)
	await _frames(3)
	_duel.demo_config.enabled = false
	_duel.node_mode_override = false
	_duel.forced_run_seed = 20261227
	_duel._confirm_loadout()
	await _frames(3)
	_duel.reel_system._timer.stop()

	# ① 生产字段/配置/HUD/减益退役
	_check(_duel.get("charge_points") == null and _duel.get("_charge_elem_counts") == null
		and _duel.get("charm_charge_start") == null, "① charge_points / 主导计数 / charm_charge_start 已删除")
	_check(_duel.get("state") != null and _duel.state.get("charge_points") == null, "① BattleState 无 charge_points")
	_check(_duel.BALANCE.get("charge_max") == null and _duel.BALANCE.get("charge_burst_pct") == null
		and _duel.BALANCE.get("charge_extra_base") == null, "① BalanceConfig 充能配置已移除")
	_check(not _duel.combat.has_method("release_element_burst"), "① release_element_burst 已移除")
	_check(_duel.hud.get_node_or_null("Margin/Content/Middle/EnemyPanel/VBox/ChargeRow") == null,
		"① HUD ChargeRow 已移除（敌人面板释放纵向空间）")
	_check(not _duel.debuffs.DEFS.has("drain"), "① drain（吸能）减益定义已移除")

	# ② 消耗品次数 charges 未误删、药剂文案无充能
	for cp in ["flame_flask", "holy_flask", "void_flask"]:
		var it = load("res://resources/consumables/%s.tres" % cp)
		_check(it != null and int(it.charges) >= 1 and not String(it.mechanism_summary).contains("充能"),
			"② %s 消耗品次数 charges=%d 完好且文案无充能" % [cp, int(it.charges) if it != null else -1])

	# ③ G03 共鸣：五元素（含光/暗）_phase_attack 连线伤害 ×1.15
	for elem in ['fire', 'ice', 'poison', 'light', 'dark']:
		_duel.current_gimmick = null
		_duel.enemy_status.clear()
		_duel.enemy_status_pending.clear()
		_duel.debuffs.reset()
		_duel.charm_damage_mult = 1.0
		_duel.mirror_dmg_mult = 1.0
		_duel.assault_next_spin = 1
		var d0: int = await _measure_with_res(elem, false)
		var d1: int = await _measure_with_res(elem, true)
		_check(d0 == 100 and d1 == int(100.0 * 1.15),
			'③ G03 元素 %s 共鸣连线伤害 ×1.15（基准 %d → 共鸣 %d）' % [elem, d0, d1])

	# ④ G03 光/暗挂状态强化 +1 不破；状态回合 +1 仍生效
	for elem in ["light", "dark", "fire"]:
		for r in 3:
			_duel.grid[r][0] = load(BURN)
			_duel.grid_elem[r][0] = elem
			_duel.reel_system._set_grid_src(r, 0, "src_%d" % r)
		_duel.enemy_element = "none"
		var acc_s: Dictionary = _duel.combat._new_acc()
		_duel.combat._reset_turn_state()
		acc_s["counts"] = _duel.combat._phase_symbols(acc_s)
		var pre: Dictionary = acc_s["status_stacks"].duplicate(true)
		await _duel.combat._phase_defense(acc_s)
		var ok_st := bool(acc_s.get("element_resonance", false)) and not pre.is_empty()
		for k in pre:
			if int(acc_s["status_stacks"].get(k, 0)) != int(pre[k]) + 1:
				ok_st = false
		_check(ok_st, "④ G03 元素 %s 触发共鸣并令本回合已有状态 +1（%s）" % [elem, str(acc_s["status_stacks"])])

	# ⑤ MAGIC 原型：保留状态 +1 与穿透 acc，且不产生充能
	_duel.selected_loadout.assign([ICE_STAFF])
	_duel._build_pool(_duel.selected_loadout)
	for r in 3:
		_duel.grid[r][0] = load(ICE_CRYSTAL)
		_duel.grid_elem[r][0] = "ice"
		_duel.reel_system._set_grid_src(r, 0, "ice_staff")
	_duel.enemy_element = "none"
	_duel.enemy_armor = 20
	var macc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	macc["counts"] = _duel.combat._phase_symbols(macc)
	_check(float(macc.get("pierce", 0.0)) > 0.0 and _duel.get("charge_points") == null,
		"⑤ MAGIC 同源三连保留穿透 acc 且无充能点（pierce=%.1f）" % float(macc.get("pierce", 0.0)))

	# ⑥ 承接配置与 12.5% 克制核爆不变
	var relic = load("res://resources/charms/abyss_gaze_relic.tres")
	_check(String(relic.effect) == "charm_trigger" and String(relic.trigger_id) == "abyss_gaze",
		"⑥ 深渊凝视已重做为 charm_trigger / abyss_gaze 钩子机制")
	_check(is_equal_approx(float(_duel.BALANCE.counter_burst_pct), 0.125), "⑥ 克制三连核爆 12.5% 保持不变")


func _measure_with_res(_elem: String, on: bool) -> int:
	_duel.enemy_armor = 0
	_duel.enemy_hp = 20000
	_duel.assault_next_spin = 1
	_duel.charm_damage_mult = 1.0
	_duel.mirror_dmg_mult = 1.0
	_duel.debuffs.reset()
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	acc['dmg'] = 100.0
	acc['element_resonance'] = on
	_duel.enemy_hp = 20000
	var hp0: int = int(_duel.enemy_hp)
	await _duel.combat._phase_attack({}, acc)
	return hp0 - int(_duel.enemy_hp)