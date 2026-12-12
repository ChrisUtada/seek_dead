extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")
const EventRuntimeScript = preload("res://scripts/events/event_runtime.gd")
const RunNodesScript = preload("res://scripts/systems/run_nodes.gd")
const RunSaveScript = preload("res://scripts/systems/run_save.gd")

# ============================================================================
# T0-3 专项：事件取消、放弃与支付能力（docs/Seek_Dead_T0_当前缺陷返工与执行指令_2026-11-22.md §4）
#
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t0_event_semantics_test.tscn
# 隔离：必须由外部覆盖 APPDATA 到临时目录后再运行，绝不触碰真实存档。
#
# 目标语义：
#   取消 = 留在事件页、不结算、不推进，之后仍可选择；
#   放弃 = 不获得、不支付、推进；
#   合法选项 = 应用一次收益/代价后推进；
#   支付不足 = 选项禁用并说明原因（不展示到点击才失败）；
#   无合法选项 = 明确空状态并允许继续；
#   取消与放弃不得共用含义相反的按钮文案。
#
# 本测试只用 HUD 真实按钮 + 控制器公开状态驱动，不引用尚不存在的方法名，
# 以便修改前可编译运行、真实暴露缺陷。
# ============================================================================

const COIN_PACT := {"special_kind": "event", "id": "coin_pact", "options": [
	{"label": "付金币换最大生命", "give": "gold", "give_amount": 25, "get": "maxhp", "get_amount": 8},
	{"label": "拒绝交易", "give": "", "give_amount": 0, "get": "", "get_amount": 0}]}
const BLOOD_PACT := {"special_kind": "event", "id": "blood_pact", "options": [
	{"label": "献祭生命换金币", "give": "hp", "give_amount": 15, "get": "gold", "get_amount": 30},
	{"label": "拒绝交易", "give": "", "give_amount": 0, "get": "", "get_amount": 0}]}

var _fails := 0
var _checks := 0
var _duel: DuelController
var _base_loadout: Array[String] = []
var _base_skills: Array[String] = []
var _base_charms: Array[String] = []
var _base_owned_skills: Array = []


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	_duel.shop_run_seed = 20261123
	_duel._confirm_loadout()
	await get_tree().process_frame
	_base_loadout.assign(_duel.selected_loadout)
	_base_skills.assign(_duel.selected_skills)
	_base_charms.assign(_duel.selected_charms)
	_base_owned_skills = (_duel.meta.get("owned_skills", []) as Array).duplicate()
	_run()
	_finish()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _enter_event(params: Dictionary) -> void:
	_duel.room_index = 2
	_duel._linear_special_done = false
	var r: RoomData = TestRooms.special_room(_duel, "event", params, 2)
	_duel.start_room_data(r, 2)


# 收集事件弹层所有按钮 [{text, disabled, btn}]
func _special_buttons() -> Array:
	var out: Array = []
	var hud = _duel.hud
	if hud._special_dialog == null or hud._special_vbox == null:
		return out
	for c in hud._special_vbox.get_children():
		if c is Button:
			out.append({"text": String((c as Button).text), "disabled": (c as Button).disabled, "btn": c})
	return out


func _button_by_keyword(keyword: String) -> Dictionary:
	for b in _special_buttons():
		if String(b["text"]).contains(keyword):
			return b
	return {}


func _press_button(b: Dictionary) -> void:
	if not b.is_empty() and not bool(b["disabled"]):
		(b["btn"] as Button).pressed.emit()


func _labels_text() -> String:
	var out := ""
	var hud = _duel.hud
	if hud._special_dialog == null or hud._special_vbox == null:
		return out
	for c in hud._special_vbox.get_children():
		if c is Label:
			out += String((c as Label).text) + "\n"
	return out


func _run() -> void:
	_test_legal_and_refuse()
	_test_gold_shortage()
	_test_hp_shortage()
	_test_exact_boundary()
	_test_cancel_then_choose()
	_test_cancel_then_abandon()
	_test_hp_boundary()
	_test_abandon()
	_test_empty_options()
	_test_shortage_guard_no_advance()
	_test_no_battle_reward()
	_test_event_v2_catalog()
	_test_event_v2_eligibility()
	_test_event_v2_payment()
	_test_event_v2_effects()
	_test_event_v2_freeze_determinism()
	_test_event_v2_pool_isolation()
	_test_event_v2_legacy_instance()
	_test_event_v2_stage2_frozen_flow()
	_test_event_v2_stage2_controller()
	_test_event_v2_stage2_effects_via_controller()
	_test_event_v2_stage2_atomicity()
	_test_event_v2_stage2_seen_per_act()


# 合法支付 + 拒绝交易 + 重复点击
func _test_legal_and_refuse() -> void:
	_duel.gold = 100
	var hp_max0: int = _duel.player_hp_max
	_enter_event(COIN_PACT)
	var pay: Dictionary = _button_by_keyword("付金币换最大生命")
	_check(not pay.is_empty() and not bool(pay.get("disabled", true)), "合法 支付选项可用")
	_press_button(pay)
	_check(_duel.gold == 75, "合法 金币 -25（实测 %d）" % (_duel.gold - 100))
	_check(_duel.player_hp_max == hp_max0 + 8, "合法 最大生命 +8（实测 %d）" % (_duel.player_hp_max - hp_max0))
	_check(_duel._linear_special_done, "合法 结算一次后置守卫")
	var g_once: int = _duel.gold
	_duel._linear_event_choose(0)   # 重复点击
	_check(_duel.gold == g_once, "合法 重复点击不重复扣款（实测 %d）" % (_duel.gold - 100))


# 金币不足：选项禁用并说明，拒绝交易仍可用
func _test_gold_shortage() -> void:
	_duel.gold = 10
	_enter_event(COIN_PACT)
	var pay: Dictionary = _button_by_keyword("付金币换最大生命")
	_check(not pay.is_empty(), "金币不足 支付选项仍显示")
	_check(bool(pay.get("disabled", false)), "金币不足 支付选项被禁用")
	_check(String(pay.get("text", "")).contains("不足"), "金币不足 选项说明原因（实测：%s）" % String(pay.get("text", "")))
	var refuse: Dictionary = _button_by_keyword("拒绝交易")
	_check(not refuse.is_empty() and not bool(refuse.get("disabled", true)), "金币不足 拒绝交易仍可用")
	var g0: int = _duel.gold
	_press_button(refuse)
	_check(_duel.gold == g0, "金币不足 拒绝交易不扣款")
	_check(_duel._linear_special_done, "金币不足 拒绝交易推进")


# 生命不足：支付选项禁用并说明
func _test_hp_shortage() -> void:
	_duel.player_hp = 10
	_duel.player_hp_max = 100
	_enter_event(BLOOD_PACT)
	var pay: Dictionary = _button_by_keyword("献祭生命换金币")
	_check(not pay.is_empty(), "生命不足 支付选项仍显示")
	_check(bool(pay.get("disabled", false)), "生命不足 支付选项被禁用")
	_check(String(pay.get("text", "")).contains("不足"), "生命不足 选项说明原因（实测：%s）" % String(pay.get("text", "")))


# 边界：金币恰好等于代价应允许；金币少 1 点应禁用
func _test_exact_boundary() -> void:
	_duel.gold = 25
	_enter_event(COIN_PACT)
	var pay: Dictionary = _button_by_keyword("付金币换最大生命")
	_check(not pay.is_empty() and not bool(pay.get("disabled", true)), "金币恰好等于代价 选项可用")
	_press_button(pay)
	_check(_duel.gold == 0, "金币恰好等于代价 支付后为 0（实测 %d）" % _duel.gold)
	_duel.gold = 24
	_enter_event(COIN_PACT)
	var pay2: Dictionary = _button_by_keyword("付金币换最大生命")
	_check(bool(pay2.get("disabled", false)), "金币少 1 点 选项禁用")


# 取消：留在事件页、不结算、不推进，之后仍可选择
func _test_cancel_then_choose() -> void:
	_duel.gold = 100
	_enter_event(COIN_PACT)
	var cancel: Dictionary = _button_by_keyword("取消")
	_check(not cancel.is_empty(), "取消 找到取消按钮")
	_check(not String(cancel.get("text", "")).contains("继续"), "取消 按钮文案不含「继续」（避免语义混淆，实测：%s）" % String(cancel.get("text", "")))
	var g0: int = _duel.gold
	_press_button(cancel)
	_check(not _duel._linear_special_done, "取消 不推进（守卫未置位）")
	_check(_duel.gold == g0, "取消 不扣款")
	_check(_duel.hud._special_dialog.visible, "取消 事件弹层仍可见（留在事件页）")
	# 取消后仍可选择
	var pay: Dictionary = _button_by_keyword("付金币换最大生命")
	_check(not pay.is_empty() and not bool(pay.get("disabled", true)), "取消后 支付选项仍可选择")
	_press_button(pay)
	_check(_duel._linear_special_done, "取消后选择 正常结算推进")


# 审查修正②：取消后放弃入口仍存在、可用；点击后不扣资源、不发收益、推进且不重复领取
func _test_cancel_then_abandon() -> void:
	_duel.gold = 100
	var hp_max0: int = _duel.player_hp_max
	_enter_event(COIN_PACT)
	var cancel: Dictionary = _button_by_keyword("取消")
	_press_button(cancel)
	_check(_duel.hud._special_dialog.visible, "取消后放弃 仍在事件页")
	var abandon: Dictionary = _button_by_keyword("放弃")
	_check(not abandon.is_empty(), "取消后放弃 放弃按钮仍存在")
	_check(not bool(abandon.get("disabled", true)), "取消后放弃 放弃按钮可用")
	var g0: int = _duel.gold
	_press_button(abandon)
	_check(_duel.gold == g0, "取消后放弃 不扣资源（金币不变）")
	_check(_duel.player_hp_max == hp_max0, "取消后放弃 不发收益（最大生命不变）")
	_check(_duel._linear_special_done, "取消后放弃 正常推进（守卫置位）")
	_duel._linear_event_choose(0)
	_check(_duel.gold == g0, "取消后放弃 不能再次领取（不重复扣款/发放）")


# 审查修正③：HP 边界（BLOOD_PACT 代价 15 HP，收益 30 金币）
# HP=16 可用→支付后 HP=1、金币+30；HP=15 禁用（非致死支付）；HP=14 禁用。全走 HUD 按钮。
func _test_hp_boundary() -> void:
	# HP=16，代价 15：可用
	_duel.player_hp = 16
	_duel.player_hp_max = 100
	_duel.gold = 0
	_enter_event(BLOOD_PACT)
	var pay16: Dictionary = _button_by_keyword("献祭生命换金币")
	_check(not pay16.is_empty() and not bool(pay16.get("disabled", true)), "HP边界 HP=16 选项可用")
	_press_button(pay16)
	_check(_duel.player_hp == 1, "HP边界 HP=16 支付后 HP=1（实测 %d）" % _duel.player_hp)
	_check(_duel.gold == 30, "HP边界 HP=16 支付后金币 +30（实测 %d）" % _duel.gold)

	# HP=15，代价 15：恰好等于代价，按非致死支付规则禁用
	_duel.player_hp = 15
	_duel.player_hp_max = 100
	_duel.gold = 0
	_enter_event(BLOOD_PACT)
	var pay15: Dictionary = _button_by_keyword("献祭生命换金币")
	_check(not pay15.is_empty(), "HP边界 HP=15 选项仍显示")
	_check(bool(pay15.get("disabled", false)), "HP边界 HP=15 恰好等于代价 选项禁用")
	_check(String(pay15.get("text", "")).contains("不足"), "HP边界 HP=15 说明不足原因（实测：%s）" % String(pay15.get("text", "")))

	# HP=14，代价 15：禁用
	_duel.player_hp = 14
	_duel.player_hp_max = 100
	_enter_event(BLOOD_PACT)
	var pay14: Dictionary = _button_by_keyword("献祭生命换金币")
	_check(bool(pay14.get("disabled", false)), "HP边界 HP=14 选项禁用")


# 放弃：不获得、不支付、推进；有独立按钮且文案不混淆
func _test_abandon() -> void:
	_duel.gold = 100
	var hp_max0: int = _duel.player_hp_max
	_enter_event(COIN_PACT)
	var abandon: Dictionary = _button_by_keyword("放弃")
	_check(not abandon.is_empty(), "放弃 找到独立的放弃按钮")
	_check(String(abandon.get("text", "")).contains("放弃"), "放弃 按钮文案明确（实测：%s）" % String(abandon.get("text", "")))
	var g0: int = _duel.gold
	_press_button(abandon)
	_check(_duel.gold == g0, "放弃 不支付（金币不变）")
	_check(_duel.player_hp_max == hp_max0, "放弃 不获得（最大生命不变）")
	_check(_duel._linear_special_done, "放弃 推进（守卫置位）")
	# 放弃后不能再次领取
	_duel._linear_event_choose(0)
	_check(_duel.gold == g0, "放弃后 不能再次领取（不重复扣款/发放）")


# 无合法选项：明确空状态并允许继续
func _test_empty_options() -> void:
	_enter_event({"special_kind": "event", "id": "none", "options": [], "empty": true})
	var txt: String = _labels_text() + " "
	for b in _special_buttons():
		txt += String(b["text"]) + " "
	_check(txt.contains("没有合法选项") or txt.contains("空") or txt.contains("继续"), "无选项 显示明确空状态/继续入口（实测：%s）" % txt.replace("\n", " | "))
	var cont: Dictionary = _button_by_keyword("继续")
	if cont.is_empty():
		cont = _button_by_keyword("跳过")
	_check(not cont.is_empty(), "无选项 存在继续/跳过入口")
	_press_button(cont)
	_check(_duel._linear_special_done, "无选项 继续后推进")


# 支付不足的二次守护：不得白白推进（应留下让玩家重选）
func _test_shortage_guard_no_advance() -> void:
	_duel.gold = 10
	_enter_event(COIN_PACT)
	_duel._linear_event_choose(0)   # 绕过 UI 直接触发不足选项
	_check(not _duel._linear_special_done, "支付不足 二次守护不推进（守卫未置位）")
	var g: int = _duel.gold
	_check(g == 10, "支付不足 二次守护不扣款（实测 %d）" % g)
	_check(_duel.hud._special_dialog.visible, "支付不足 事件弹层仍可见（允许重选）")


# 事件不触发战斗结算
func _test_no_battle_reward() -> void:
	_duel.gold = 100
	_enter_event(COIN_PACT)
	var owned0: int = (_duel.meta.get("owned_weapons", []) as Array).size()
	var belt0: int = _duel.consumable_slots.size()
	var g0: int = _duel.gold
	_duel._linear_event_choose(0)
	_check((_duel.meta.get("owned_weapons", []) as Array).size() == owned0, "事件不写 owned/weapons")
	_check(_duel.consumable_slots.size() == belt0, "事件不发掉落/腰带")
	_check(_duel.gold == g0 - 25, "事件金币变化只来自代价（实测 %d）" % (_duel.gold - g0))


# ============================================================================
# 事件系统段 1：EventRuntime 数据 / 资格 / 支付 / 11 effect / freeze / 旧池隔离
# ============================================================================

func _rt():
	return EventRuntimeScript.new(_duel)


func _prep(event_id: String, act: int = 1, seed_value: int = 1) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	return _rt().prepare(event_id, act, rng)


func _reset_v2() -> void:
	EventRuntimeScript.ENABLED = false
	_duel.run_nodes = null
	_duel.current_room = null
	_duel._linear_special_done = false
	_duel.in_interroom = false
	_duel.gold = 100
	_duel.player_hp = 80
	_duel.player_hp_max = 100
	_duel.selected_loadout.assign(_base_loadout)
	_duel.selected_skills.assign(_base_skills)
	_duel.selected_charms.assign(_base_charms)
	_duel.meta["owned_skills"] = _base_owned_skills.duplicate()
	_duel._reward_system.run_power_bonus = 0
	_duel._reward_system.run_shield_next = 0
	_duel._reward_system.run_symbol_bonus.clear()
	_duel.consumable_slots.clear()
	_duel._trim.reset_run()
	_duel.weapon_slots.reset_run()
	_duel.circuit_system.reset_run()
	_duel.run_relics.clear()
	_duel._build_pool(_duel.selected_loadout)
	_duel._apply_charms()


func _test_event_v2_catalog() -> void:
	var cat := EventData.load_catalog()
	_check(cat.size() == 14, "EventV2 数据 14 个事件（实测 %d）" % cat.size())
	_check(EventData.catalog_errors().is_empty(), "EventV2 数据 校验无错（%s）" % str(EventData.catalog_errors()))
	var ids := {}
	var cats := {}
	var acts := {}
	var effects := {}
	var legacy := false
	var options_ok := true
	for ev in cat:
		ids[String(ev.id)] = true
		cats[String(ev.category)] = int(cats.get(String(ev.category), 0)) + 1
		acts[int(ev.min_act)] = int(acts.get(int(ev.min_act), 0)) + 1
		if ev.options.size() != 2:
			options_ok = false
		for opt in ev.options:
			effects[String(opt.get("effect_id", ""))] = true
			if opt.has("give") or opt.has("get"):
				legacy = true
			if String(opt.get("label", "")).contains("拒绝"):
				legacy = true
	_check(ids.size() == 14 and not ids.has("blood_pact"), "EventV2 数据 14 个唯一 id、旧 3 事件不在内")
	_check(options_ok, "EventV2 数据 每个事件 exactly 2 个选项")
	_check(effects.size() == 11, "EventV2 数据 恰好使用 11 种 effect_id（实测 %d）" % effects.size())
	_check(not legacy, "EventV2 数据 无 give/get 残留、无「拒绝交易」选项")
	_check(int(cats.get("basic", 0)) == 2 and int(cats.get("symbol", 0)) == 4
		and int(cats.get("equipment", 0)) == 3 and int(cats.get("consumable", 0)) == 2
		and int(cats.get("circuit", 0)) == 2 and int(cats.get("boss", 0)) == 1,
		"EventV2 数据 类别配额 2/4/3/2/2/1")
	_check(int(acts.get(1, 0)) == 9 and int(acts.get(2, 0)) == 4 and int(acts.get(3, 0)) == 1,
		"EventV2 数据 幕次分布 9/4/1")


func _test_event_v2_eligibility() -> void:
	_reset_v2()
	var e1 := _rt().eligible(1, [])
	_check(e1.has("power_wager"), "EventV2 资格 act1 含 power_wager")
	_check(not e1.has("charm_barter") and not e1.has("element_barter") and not e1.has("circuit_draft"),
		"EventV2 资格 act1 排除 min_act=2 事件")
	_check(not e1.has("boss_wager"), "EventV2 资格 act1 排除 boss_wager")
	_check(_rt().eligible(3, []).has("boss_wager"), "EventV2 资格 act3 开放 boss_wager")
	_check(not _rt().eligible(1, ["power_wager"]).has("power_wager"),
		"EventV2 资格 events_used 过滤已结算事件")
	# 单选项非法：无回路时 circuit_exchange 仍在池，但 A 禁用、B 可用
	var ci := _prep("circuit_exchange", 2, 3)
	_check(_rt().eligible(2, []).has("circuit_exchange"), "EventV2 资格 单选项非法事件仍可入池")
	_check(not bool(ci["selectable"][0]) and bool(ci["selectable"][1]),
		"EventV2 资格 单选项非法：A 禁用 / B 可用")
	_check(String((ci["disabled_reason"] as Array)[0]) == "没有合法目标",
		"EventV2 资格 非法选项写原因（%s）" % String((ci["disabled_reason"] as Array)[0]))
	# 两个选项都非法 → 不入池
	_duel.gold = 0
	_duel.player_hp = 1
	_check(not _rt().eligible(2, []).has("circuit_exchange"),
		"EventV2 资格 两选项都非法时事件不入池")
	# 未解锁技能不能成为 skill_replace 的新目标
	_reset_v2()
	var p := _first_skill()
	_duel.selected_skills.assign([p])
	_duel.meta["owned_skills"] = []
	var sb := _prep("skill_barter", 1, 4)
	_check(not bool(sb["selectable"][0]) and bool(sb["selectable"][1]),
		"EventV2 资格 未解锁技能不能作为新目标")


func _test_event_v2_payment() -> void:
	_reset_v2()
	_duel.player_hp = 12
	var inst := _prep("power_wager", 1, 5)
	_check(not bool(inst["selectable"][1]), "EventV2 支付 HP 等于代价 → 禁用（严格 >）")
	_duel.player_hp = 13
	inst = _prep("power_wager", 1, 5)
	var r := _rt().apply(inst, 1, {})
	_check(bool(r.get("ok", false)) and _duel.player_hp == 1,
		"EventV2 支付 HP=13 支付 12 后剩 1（实测 %d）" % _duel.player_hp)
	_duel.player_hp = 80
	_duel.gold = 14
	inst = _prep("power_wager", 1, 5)
	_check(not bool(inst["selectable"][0]), "EventV2 支付 金币不足 → 禁用")
	_duel.gold = 15
	inst = _prep("power_wager", 1, 5)
	r = _rt().apply(inst, 0, {})
	_check(bool(r.get("ok", false)) and _duel.gold == 0,
		"EventV2 支付 金币恰好等于代价可用（实测 %d）" % _duel.gold)
	_duel.gold = 0
	_duel.player_hp = 12
	_check(not _rt().eligible(1, []).has("power_wager"),
		"EventV2 支付 两选项都付不起 → 事件不入池")


func _test_event_v2_effects() -> void:
	_effect_power()
	_effect_shield()
	_effect_symbol()
	_effect_weapon()
	_effect_skill()
	_effect_charm()
	_effect_consumable()
	_effect_trim()
	_effect_calibrate()
	_effect_circuit_draft()
	_effect_circuit_replace()
	_effect_boss_counter()


func _effect_power() -> void:
	_reset_v2()
	var inst := _prep("power_wager", 1, 11)
	var r := _rt().apply(inst, 0, {})
	_check(bool(r.get("ok", false)) and _duel._reward_system.run_power_bonus == 2 and _duel.gold == 85,
		"effect run_power_bonus 正向 +2 / 扣15金")
	_check(not bool(_rt().apply(inst, 0, {}).get("ok", true)), "effect 结算幂等：重复 apply 拒绝")
	_duel.gold = 0
	inst = _prep("power_wager", 1, 11)
	_check(not bool(inst["selectable"][0]), "effect run_power_bonus 反例 金币不足禁用")


func _effect_shield() -> void:
	_reset_v2()
	var inst := _prep("shield_contract", 1, 12)
	var r := _rt().apply(inst, 0, {})
	_check(bool(r.get("ok", false)) and _duel._reward_system.run_shield_next == 12,
		"effect run_shield_next 正向 +12")
	_duel.gold = 0
	inst = _prep("shield_contract", 1, 12)
	_check(not bool(inst["selectable"][0]), "effect run_shield_next 反例 金币不足禁用")


func _effect_symbol() -> void:
	_reset_v2()
	var inst := _prep("symbol_infusion", 1, 13)
	var cands: Array = inst["target_candidates"][0]
	_check(bool(inst["selectable"][0]) and not cands.is_empty(), "effect run_symbol_bonus 正向 有合法符号")
	var c: Dictionary = cands[0]
	var p := String(c.get("path", ""))
	var r := _rt().apply(inst, 0, {"path": p})
	_check(bool(r.get("ok", false)) and int(_duel._reward_system.run_symbol_bonus.get(p, 0)) == 3,
		"effect run_symbol_bonus 正向 +3")
	# 反例：所有可灌注目标都压到 4（+3/+4 均超上限 6）→ 两选项均无候选
	_reset_v2()
	var caps := _prep("symbol_infusion", 1, 13)
	var paths := {}
	for cc in (caps["target_candidates"][0] as Array):
		paths[String(cc.get("path", ""))] = true
	for pp in paths:
		_duel._reward_system.run_symbol_bonus[pp] = 4
	inst = _prep("symbol_infusion", 1, 13)
	_check(not bool(inst["selectable"][0]) and not bool(inst["selectable"][1]),
		"effect run_symbol_bonus 反例 cap 6 超限禁用")


func _effect_weapon() -> void:
	_reset_v2()
	var inst := _prep("weapon_barter", 1, 14)
	var newp := String((inst["frozen"] as Array)[0].get("new_path", ""))
	var oldp := String(_duel.selected_loadout[0])
	_check(bool(inst["selectable"][0]) and newp != "", "effect weapon_replace 正向 冻结 1 把新武器")
	var r := _rt().apply(inst, 0, {"slot": 0})
	_check(bool(r.get("ok", false)) and String(_duel.selected_loadout[0]) == newp
		and not _duel.selected_loadout.has(oldp),
		"effect weapon_replace 正向 原位替换、旧武器不返还")
	var backup: Array = _duel.WEAPON_POOL.duplicate()
	_reset_v2()
	_duel.WEAPON_POOL.clear()
	inst = _prep("weapon_barter", 1, 14)
	_check(not bool(inst["selectable"][0]), "effect weapon_replace 反例 无合法武器禁用")
	_duel.WEAPON_POOL.assign(backup)


func _effect_skill() -> void:
	_reset_v2()
	var skins := _two_skills()
	_duel.selected_skills.assign([skins[0]])
	_duel.meta["owned_skills"] = skins.duplicate()
	_duel._build_pool(_duel.selected_loadout)
	var inst := _prep("skill_barter", 1, 15)
	var newp := String((inst["frozen"] as Array)[0].get("new_path", ""))
	_check(bool(inst["selectable"][0]) and newp != "" and newp != skins[0],
		"effect skill_replace 正向 冻结 1 个未拥有技能")
	var r := _rt().apply(inst, 0, {"path": skins[0]})
	_check(bool(r.get("ok", false)) and _duel.selected_skills.has(newp)
		and not _duel.selected_skills.has(skins[0]),
		"effect skill_replace 正向 原位替换、不留空槽")
	# remove 分支
	_reset_v2()
	_duel.selected_skills.assign([skins[0]])
	_duel.meta["owned_skills"] = skins.duplicate()
	_duel._build_pool(_duel.selected_loadout)
	inst = _prep("skill_barter", 1, 15)
	r = _rt().apply(inst, 1, {"path": skins[0]})
	_check(bool(r.get("ok", false)) and not _duel.selected_skills.has(skins[0])
		and _duel._reward_system.run_power_bonus == 3,
		"effect skill_replace 移除分支 +3")
	_reset_v2()
	_duel.selected_skills.clear()
	_duel.meta["owned_skills"] = []
	_duel._build_pool(_duel.selected_loadout)
	inst = _prep("skill_barter", 1, 15)
	_check(not bool(inst["selectable"][0]) and not bool(inst["selectable"][1]),
		"effect skill_replace 反例 无技能/无新技能 → 两选项禁用")


func _effect_charm() -> void:
	_reset_v2()
	var old_charm := _first_charm()
	_duel.selected_charms.assign([old_charm])
	_duel._apply_charms()
	var inst := _prep("charm_barter", 2, 16)
	var newp := String((inst["frozen"] as Array)[0].get("new_path", ""))
	_check(bool(inst["selectable"][0]) and newp != "", "effect charm_replace 正向 冻结 1 个未拥有护符")
	var r := _rt().apply(inst, 0, {"path": old_charm})
	_check(bool(r.get("ok", false)) and _duel.selected_charms.has(newp)
		and not _duel.selected_charms.has(old_charm),
		"effect charm_replace 正向 原位替换")
	# remove 分支 + 不改 Boss 遗物
	_reset_v2()
	_duel.selected_charms.assign([old_charm])
	_duel.run_relics.assign(["res://resources/charms/abyss_gaze_relic.tres"])
	_duel._apply_charms()
	inst = _prep("charm_barter", 2, 16)
	r = _rt().apply(inst, 1, {"path": old_charm})
	_check(bool(r.get("ok", false)) and not _duel.selected_charms.has(old_charm)
		and _duel._reward_system.run_power_bonus == 3
		and _duel.run_relics.size() == 1,
		"effect charm_replace 移除分支 +3、Boss 遗物不受影响")
	_reset_v2()
	_duel.selected_charms.clear()
	_duel._apply_charms()
	inst = _prep("charm_barter", 2, 16)
	_check(not bool(inst["selectable"][0]) and not bool(inst["selectable"][1]),
		"effect charm_replace 反例 无护符 → 两选项禁用")


func _effect_consumable() -> void:
	_reset_v2()
	var inst := _prep("supply_barter", 1, 17)
	var r := _rt().apply(inst, 0, {})
	_check(bool(r.get("ok", false)) and _duel.consumable_slots.size() == 1
		and String((_duel.consumable_slots[0] as Dictionary).get("item_id", "")) == "heal_potion",
		"effect consumable_grant 正向 治疗药剂入腰带")
	# 元素精华：两个选项共享同一冻结精华
	_reset_v2()
	inst = _prep("element_barter", 2, 18)
	var ess := String((inst["shared"] as Dictionary).get("essence", ""))
	_check(bool(inst["selectable"][0]) and ess != "", "effect consumable_grant 元素精华 冻结同种精华")
	r = _rt().apply(inst, 1, {})
	_check(bool(r.get("ok", false)) and _duel.consumable_slots.size() == 2
		and String((_duel.consumable_slots[0] as Dictionary).get("item_id", "")) == ess
		and String((_duel.consumable_slots[1] as Dictionary).get("item_id", "")) == ess,
		"effect consumable_grant B 选项获得 2 个同种精华")
	_reset_v2()
	var hp := _rt()._consumable_path("heal_potion")
	for i in 4:
		_duel.consumable_slots.append({"path": hp, "item_id": "heal_potion", "charges": 1, "uid": "t%d" % i})
	inst = _prep("supply_barter", 1, 17)
	_check(not bool(inst["selectable"][0]) and not bool(inst["selectable"][1]),
		"effect consumable_grant 反例 腰带满 → 两选项禁用")


func _effect_trim() -> void:
	_reset_v2()
	var inst := _prep("trim_trade", 1, 19)
	var cands: Array = inst["target_candidates"][0]
	_check(bool(inst["selectable"][0]) and not cands.is_empty(), "effect trim_symbol 正向 只读候选存在")
	var c: Dictionary = cands[0]
	var target := {"kind": String(c.get("kind", "")), "key": String(c.get("key", "")), "path": String(c.get("path", ""))}
	var g0: int = _duel.gold
	var r := _rt().apply(inst, 0, target)
	_check(bool(r.get("ok", false)) and _duel.gold == g0 + 15 and not _duel._trim.trimmed.is_empty(),
		"effect trim_symbol 正向 精简 1 次 +15 金")
	# B 选项（+2 本局伤害）
	_reset_v2()
	inst = _prep("trim_trade", 1, 19)
	c = (inst["target_candidates"][1] as Array)[0]
	target = {"kind": String(c.get("kind", "")), "key": String(c.get("key", "")), "path": String(c.get("path", ""))}
	r = _rt().apply(inst, 1, target)
	_check(bool(r.get("ok", false)) and _duel._reward_system.run_power_bonus == 2,
		"effect trim_symbol B 选项 +2 本局伤害")
	_reset_v2()
	_duel.selected_loadout.clear()
	_duel.selected_skills.clear()
	_duel._build_pool(_duel.selected_loadout)
	inst = _prep("trim_trade", 1, 19)
	_check(not bool(inst["selectable"][0]) and not bool(inst["selectable"][1]),
		"effect trim_symbol 反例 无合法候选 → 两选项禁用")


func _effect_calibrate() -> void:
	_reset_v2()
	var inst := _prep("precision_trade", 1, 20)
	_check(bool(inst["selectable"][0]) and (inst["target_candidates"][0] as Array).has(0),
		"effect calibrate_slot 正向 有合法槽")
	var r := _rt().apply(inst, 0, {"slot": 0})
	_check(bool(r.get("ok", false)) and int(_duel.weapon_slots.count(0, "calibrate")) == 1,
		"effect calibrate_slot 正向 真实消耗 1 次预算")
	# 反例：两槽预算耗尽
	_reset_v2()
	_duel.weapon_slots.choose(0, "forge")
	_duel.weapon_slots.choose(0, "forge")
	_duel.weapon_slots.choose(1, "forge")
	_duel.weapon_slots.choose(1, "forge")
	inst = _prep("precision_trade", 1, 20)
	_check(not bool(inst["selectable"][0]) and not bool(inst["selectable"][1]),
		"effect calibrate_slot 反例 预算耗尽 → 两选项禁用")


func _effect_circuit_draft() -> void:
	_reset_v2()
	var inst := _prep("circuit_draft", 2, 21)
	var drafts: Array = (inst["shared"] as Dictionary).get("drafts", [])
	_check(bool(inst["selectable"][0]) and drafts.size() == 2 and String(drafts[0]) != String(drafts[1]),
		"effect circuit_draft 正向 冻结 2 个不同未拥有回路")
	var r := _rt().apply(inst, 0, {})
	_check(bool(r.get("ok", false)) and _duel.circuit_system.inventory.has(String(drafts[0]))
		and _duel.circuit_system.equipped.has(String(drafts[0])),
		"effect circuit_draft 正向 获取并装备 A")
	# 槽满替换
	_reset_v2()
	var ids: Array = CircuitSystem.DEFINITIONS.keys()
	ids.sort()
	_duel.circuit_system.inventory.assign([String(ids[0]), String(ids[1])])
	_duel.circuit_system.equipped.assign([String(ids[0]), String(ids[1])])
	inst = _prep("circuit_draft", 2, 21)
	r = _rt().apply(inst, 0, {"replace_id": String(ids[0])})
	_check(bool(r.get("ok", false)) and _duel.circuit_system.equipped.size() == 2
		and not _duel.circuit_system.equipped.has(String(ids[0])),
		"effect circuit_draft 槽满时显式替换指定回路")
	# 反例：只剩 1 个未拥有回路
	_reset_v2()
	_duel.circuit_system.inventory.assign([String(ids[0]), String(ids[1]), String(ids[2]),
		String(ids[3]), String(ids[4])])
	inst = _prep("circuit_draft", 2, 21)
	_check(not bool(inst["selectable"][0]) and not bool(inst["selectable"][1]),
		"effect circuit_draft 反例 未拥有回路不足 2 个 → 两选项禁用")


func _effect_circuit_replace() -> void:
	_reset_v2()
	_duel.circuit_system.inventory.append("circuit_pair")
	_duel.circuit_system.equipped.append("circuit_pair")
	var inst := _prep("circuit_exchange", 2, 22)
	var newc := String((inst["frozen"] as Array)[0].get("new_circuit", ""))
	_check(bool(inst["selectable"][0]) and newc != "", "effect circuit_replace 正向 冻结 1 个未拥有回路")
	var r := _rt().apply(inst, 0, {"replace_id": "circuit_pair"})
	_check(bool(r.get("ok", false)) and _duel.circuit_system.equipped.has(newc)
		and not _duel.circuit_system.equipped.has("circuit_pair"),
		"effect circuit_replace 正向 替换指定已装备回路")
	_reset_v2()
	inst = _prep("circuit_exchange", 2, 22)
	_check(not bool(inst["selectable"][0]), "effect circuit_replace 反例 无已装备回路 → A 禁用")


func _effect_boss_counter() -> void:
	_reset_v2()
	var inst := _prep("boss_wager", 3, 23)
	var newp := String((inst["frozen"] as Array)[0].get("new_path", ""))
	var boss = _rt()._boss_room(3)
	_check(bool(inst["selectable"][0]) and newp != "" and boss != null,
		"effect boss_wager 正向 冻结 1 把克制武器")
	if newp != "" and boss != null:
		var wd = load(newp)
		_check(ElementCounter.multiplier(String(wd.element), String(boss.element)) == 1.5,
			"effect boss_wager 候选元素克制当前 Boss（%s vs %s）" % [String(wd.element), String(boss.element)])
	var r := _rt().apply(inst, 0, {"slot": 0})
	_check(bool(r.get("ok", false)) and String(_duel.selected_loadout[0]) == newp,
		"effect boss_wager 正向 原位替换")
	var backup: Array = _duel.WEAPON_POOL.duplicate()
	_reset_v2()
	_duel.WEAPON_POOL.clear()
	inst = _prep("boss_wager", 3, 23)
	_check(not bool(inst["selectable"][0]), "effect boss_wager 反例 无克制武器 → A 禁用")
	_duel.WEAPON_POOL.assign(backup)


func _test_event_v2_freeze_determinism() -> void:
	_reset_v2()
	var r1 := RandomNumberGenerator.new()
	r1.seed = 424242
	var a := _rt().freeze(1, r1, [])
	var state1: int = r1.state
	_duel.hud._log("事件 UI 预览不消耗随机")
	_duel.invalidate_state()
	var r2 := RandomNumberGenerator.new()
	r2.seed = 424242
	var b := _rt().freeze(1, r2, [])
	_check(not a.is_empty() and a == b, "EventV2 freeze 同种子同状态 → 同一实例（event/options/targets/frozen）")
	_check(state1 == r2.state, "EventV2 freeze 只消费传入 rng，UI/预览不额外消耗随机")
	_reset_v2()
	var r3 := RandomNumberGenerator.new()
	r3.seed = 424242
	var c := _rt().freeze(1, r3, [])
	_check(String(a.get("id", "")) == String(c.get("id", ""))
		and a.get("options", []) == c.get("options", [])
		and a.get("target_candidates", []) == c.get("target_candidates", []),
		"EventV2 freeze 重置状态后同种子可复现")


func _test_event_v2_pool_isolation() -> void:
	_reset_v2()
	EventRuntimeScript.ENABLED = false
	var old_pool: Array = _duel.run_setup._event_pool(1)
	var old_ids: Array = []
	for ev in old_pool:
		old_ids.append(String(ev.get("id", "")))
	_check(old_ids.has("blood_pact") and not old_ids.has("power_wager"),
		"EventV2 隔离 开关 false → 旧 3 事件池")
	var rng := RandomNumberGenerator.new()
	rng.seed = 31
	var old_frozen: Dictionary = _duel.run_setup._freeze_event(1, rng, [])
	_check(old_ids.has(String(old_frozen.get("id", ""))), "EventV2 隔离 false 路径冻结仍出旧事件")
	EventRuntimeScript.ENABLED = true
	var new_pool: Array = _duel.run_setup._event_pool(1)
	var new_ids: Array = []
	for ev in new_pool:
		new_ids.append(String(ev.get("id", "")))
	_check(new_ids.size() == 9 and new_ids.has("power_wager")
		and not new_ids.has("blood_pact") and not new_ids.has("coin_pact") and not new_ids.has("ember_pact"),
		"EventV2 隔离 开关 true → 14 事件池、旧 3 不在池")
	var rng2 := RandomNumberGenerator.new()
	rng2.seed = 32
	var new_frozen: Dictionary = _duel.run_setup._freeze_event(1, rng2, [])
	_check(new_ids.has(String(new_frozen.get("id", ""))), "EventV2 隔离 true 路径冻结出 EventData 事件")
	var rn = preload("res://scripts/systems/run_nodes.gd").new(_duel)
	rn.act = 1
	_check(rn._has_fresh_event(), "EventV2 隔离 run_nodes true 路径有新鲜事件")
	rn._events_used.assign(_rt().eligible(1, []))
	_check(not rn._has_fresh_event(), "EventV2 隔离 run_nodes true 路径 events_used 全用尽后无事件")
	EventRuntimeScript.ENABLED = false


func _test_event_v2_legacy_instance() -> void:
	_reset_v2()
	EventRuntimeScript.ENABLED = true
	var legacy := {"id": "blood_pact", "settled": false}
	var r := _rt().apply(legacy, 0, {})
	_check(not bool(r.get("ok", true)) and String(r.get("reason", "")) == "legacy_event",
		"EventV2 旧档 开关 true 时旧事件实例不可结算（只允许放弃）")
	var ab := _rt().abandon(legacy)
	_check(bool(ab.get("ok", false)) and bool(legacy.get("settled", false)),
		"EventV2 旧档 旧事件实例可放弃并推进")
	EventRuntimeScript.ENABLED = false


# ============================================================================
# 事件系统段 2：冻结入房/候选、控制器 apply/abandon、目标冻结、原子性
# ============================================================================

func _enter_v2(inst: Dictionary, idx: int = 2) -> void:
	EventRuntimeScript.ENABLED = true
	var r: RoomData = TestRooms.special_room(_duel, "event", inst, idx)
	_duel.room_index = idx
	_duel._linear_special_idx = idx
	_duel._linear_special_done = false
	_duel.start_room_data(r, idx)


func _json(d) -> String:
	return JSON.stringify(d)


func _test_event_v2_stage2_frozen_flow() -> void:
	_reset_v2()
	EventRuntimeScript.ENABLED = true
	var rng := RandomNumberGenerator.new()
	rng.seed = 5150
	var room: RoomData = _duel.run_setup.make_event_room(1, rng, [])
	var inst: Dictionary = room.gimmick_params
	var keys := ["special_kind", "id", "name", "act", "options", "target_candidates",
		"selectable", "disabled_reason", "frozen", "shared", "settled"]
	var all_keys := true
	for k in keys:
		if not inst.has(k):
			all_keys = false
	_check(all_keys and String(inst.get("special_kind", "")) == "event"
		and (inst["options"] as Array).size() == 2
		and (inst["target_candidates"] as Array).size() == 2
		and (inst["selectable"] as Array).size() == 2
		and (inst["disabled_reason"] as Array).size() == 2
		and (inst["frozen"] as Array).size() == 2
		and not bool(inst.get("settled", true)),
		"EventV2 段2 房内 gimmick_params = 完整 runtime 实例（11 字段/双选项）")

	var rn = RunNodesScript.new(_duel)
	rn.act = 1
	rn._rng_special.seed = 77
	var cand: Dictionary = rn._event_candidate()
	var frozen: Dictionary = cand.get("frozen", {})
	_check(String(cand.get("kind", "")) == "event" and String(frozen.get("special_kind", "")) == "event"
		and String(frozen.get("id", "")) != "" and frozen.has("target_candidates"),
		"EventV2 段2 候选 frozen = 完整实例")
	var room1: RoomData = rn._room_from_candidate(cand)
	var room2: RoomData = rn._room_from_candidate(cand)
	_check(room1 != null and room2 != null
		and _json(room1.gimmick_params) == _json(frozen)
		and _json(room2.gimmick_params) == _json(frozen),
		"EventV2 段2 候选进房/重开不重掷（两次同 frozen 逐字节一致）")

	var saved: Dictionary = RunSaveScript._room_state(room1)
	var back: RoomData = RunSaveScript._room_from_state(_duel, saved)
	_check(back != null and _json(back.gimmick_params) == _json(frozen),
		"EventV2 段2 存档/读档实例字段逐字节一致（不重冻结）")

	var rn2 = RunNodesScript.new(_duel)
	rn2.from_dict({"act": 1, "index": 1, "events_used": ["a"], "events_seen": ["b"]}, [])
	var d2: Dictionary = rn2.to_dict()
	_check((d2.get("events_used", []) as Array) == ["a"] and (d2.get("events_seen", []) as Array) == ["b"],
		"EventV2 段2 events_used/events_seen 随档保存与恢复")
	var legacy_nd = RunNodesScript.new(_duel)
	legacy_nd.from_dict({"act": 1, "index": 1, "events_used": ["a"]}, [])
	_check((legacy_nd.to_dict().get("events_seen", []) as Array).is_empty(),
		"EventV2 段2 旧档无 events_seen → 空数组兼容")


func _test_event_v2_stage2_controller() -> void:
	# 成功结算：支付 + apply + 记 used + 进歇期；重复调用拒绝。
	_reset_v2()
	var inst := _prep("power_wager", 1, 11)
	_enter_v2(inst)
	var rn = RunNodesScript.new(_duel)
	_duel.run_nodes = rn
	_check(_duel.event_instance() == inst and String(_duel.event_instance().get("id", "")) == "power_wager",
		"EventV2 段2 event_instance() 取自当前事件房")
	_check(_json(_duel.event_targets(0)) == _json(inst["target_candidates"][0]),
		"EventV2 段2 event_targets(0) 返回冻结目标副本")
	var r: Dictionary = _duel.event_choose(0, {})
	_check(bool(r.get("ok", false)) and _duel.gold == 85
		and _duel._reward_system.run_power_bonus == 2 and _duel._linear_special_done
		and _duel.in_interroom,
		"EventV2 段2 event_choose 支付+apply+进歇期")
	_check(rn.event_used_ids().has("power_wager") and rn.event_seen_ids().has("power_wager"),
		"EventV2 段2 成功 apply 才写 events_used")
	_check(String(_duel.event_choose(0, {}).get("reason", "")) == "already_settled"
		and String(_duel.event_abandon().get("reason", "")) == "already_settled",
		"EventV2 段2 已结算后 apply/abandon 均拒绝")
	_duel.run_nodes = null

	# 放弃：不支付、不获得、不记 used；记 seen；只结算一次。
	_reset_v2()
	var inst2 := _prep("shield_contract", 1, 12)
	_enter_v2(inst2)
	var rn2 = RunNodesScript.new(_duel)
	_duel.run_nodes = rn2
	var g0: int = _duel.gold
	var ab: Dictionary = _duel.event_abandon()
	_check(bool(ab.get("ok", false)) and _duel.gold == g0
		and _duel._reward_system.run_shield_next == 0 and _duel._linear_special_done
		and _duel.in_interroom,
		"EventV2 段2 event_abandon 无收益无代价并推进")
	_check(not rn2.event_used_ids().has("shield_contract") and rn2.event_seen_ids().has("shield_contract"),
		"EventV2 段2 放弃不写 events_used、只写 seen（本幕不再展示）")
	_check(String(_duel.event_choose(0, {}).get("reason", "")) == "already_settled"
		and String(_duel.event_abandon().get("reason", "")) == "already_settled",
		"EventV2 段2 放弃后 apply/abandon 均拒绝")
	_duel.run_nodes = null

	# 未选中候选不记 used/seen。
	_reset_v2()
	var rn3 = RunNodesScript.new(_duel)
	rn3.act = 1
	rn3._rng_special.seed = 9
	rn3._event_candidate()
	_check(rn3.event_used_ids().is_empty() and rn3.event_seen_ids().is_empty(),
		"EventV2 段2 候选展示未选中 → used/seen 均为空")

	# 旧事件实例：apply 拒绝，只有 abandon 可推进。
	_reset_v2()
	var legacy := BLOOD_PACT.duplicate(true)
	legacy["special_kind"] = "event"
	legacy["settled"] = false
	_enter_v2(legacy)
	var rn4 = RunNodesScript.new(_duel)
	_duel.run_nodes = rn4
	var lr: Dictionary = _duel.event_choose(0, {})
	_check(not bool(lr.get("ok", true)) and String(lr.get("reason", "")) == "legacy_event"
		and not _duel._linear_special_done,
		"EventV2 段2 旧事件经控制器 apply → legacy_event、不推进")
	var lab: Dictionary = _duel.event_abandon()
	_check(bool(lab.get("ok", false)) and _duel._linear_special_done
		and not rn4.event_used_ids().has("blood_pact") and rn4.event_seen_ids().has("blood_pact"),
		"EventV2 段2 旧事件只允许放弃（不写 used）")
	_duel.run_nodes = null

	# 目标必须命中冻结列表：symbol 传非冻结目标拒绝，不推进、不扣费。
	_reset_v2()
	var si := _prep("symbol_infusion", 1, 13)
	_enter_v2(si)
	var good_path := String((si["target_candidates"][0] as Array)[0].get("path", ""))
	var bad_path := "res://resources/symbols/trash.tres"
	if bad_path == good_path:
		bad_path = "res://resources/symbols/gold.tres"
	var bad: Dictionary = _duel.event_choose(0, {"path": bad_path})
	_check(not bool(bad.get("ok", true)) and String(bad.get("reason", "")) == "invalid_target"
		and not _duel._linear_special_done and not bool(si.get("settled", true)),
		"EventV2 段2 非冻结目标被拒（不推进、不结算）")
	var okr: Dictionary = _duel.event_choose(0, {"path": good_path})
	_check(bool(okr.get("ok", false)), "EventV2 段2 冻结目标可正常结算")


func _test_event_v2_stage2_effects_via_controller() -> void:
	var total := 0
	var ok_all := true

	_reset_v2()
	var r1: Dictionary = _choose_case(_prep("power_wager", 1, 11), 0, {})
	ok_all = ok_all and bool(r1.get("ok", false)); total += 1

	_reset_v2()
	var r2: Dictionary = _choose_case(_prep("shield_contract", 1, 12), 0, {})
	ok_all = ok_all and bool(r2.get("ok", false)); total += 1

	_reset_v2()
	var si := _prep("symbol_infusion", 1, 13)
	var r3: Dictionary = _choose_case(si, 0, {"path": String((si["target_candidates"][0] as Array)[0].get("path", ""))})
	ok_all = ok_all and bool(r3.get("ok", false)); total += 1

	_reset_v2()
	var ti := _prep("trim_trade", 1, 19)
	var tc: Dictionary = (ti["target_candidates"][0] as Array)[0]
	var r4: Dictionary = _choose_case(ti, 0, {"kind": String(tc.get("kind", "")), "key": String(tc.get("key", "")), "path": String(tc.get("path", ""))})
	ok_all = ok_all and bool(r4.get("ok", false)); total += 1

	_reset_v2()
	var r5: Dictionary = _choose_case(_prep("weapon_barter", 1, 14), 0, {"slot": 0})
	ok_all = ok_all and bool(r5.get("ok", false)); total += 1

	_reset_v2()
	var skins := _two_skills()
	_duel.selected_skills.assign([skins[0]])
	_duel.meta["owned_skills"] = skins.duplicate()
	_duel._build_pool(_duel.selected_loadout)
	var r6: Dictionary = _choose_case(_prep("skill_barter", 1, 15), 0, {"path": skins[0]})
	ok_all = ok_all and bool(r6.get("ok", false)); total += 1

	_reset_v2()
	var old_charm := _first_charm()
	_duel.selected_charms.assign([old_charm])
	_duel._apply_charms()
	var r7: Dictionary = _choose_case(_prep("charm_barter", 2, 16), 0, {"path": old_charm})
	ok_all = ok_all and bool(r7.get("ok", false)); total += 1

	_reset_v2()
	var r8: Dictionary = _choose_case(_prep("supply_barter", 1, 17), 0, {})
	ok_all = ok_all and bool(r8.get("ok", false)); total += 1

	_reset_v2()
	var r9: Dictionary = _choose_case(_prep("precision_trade", 1, 20), 0, {"slot": 0})
	ok_all = ok_all and bool(r9.get("ok", false)); total += 1

	_reset_v2()
	var r10: Dictionary = _choose_case(_prep("circuit_draft", 2, 21), 0, {})
	ok_all = ok_all and bool(r10.get("ok", false)); total += 1

	_reset_v2()
	_duel.circuit_system.inventory.append("circuit_pair")
	_duel.circuit_system.equipped.append("circuit_pair")
	var r11: Dictionary = _choose_case(_prep("circuit_exchange", 2, 22), 0, {"replace_id": "circuit_pair"})
	ok_all = ok_all and bool(r11.get("ok", false)); total += 1

	_reset_v2()
	var r12: Dictionary = _choose_case(_prep("boss_wager", 3, 23), 0, {"slot": 0})
	ok_all = ok_all and bool(r12.get("ok", false)); total += 1

	_check(ok_all and total == 12,
		"EventV2 段2 11 effect（含双 circuit / boss 克制）全经控制器入口正向结算")


func _choose_case(inst: Dictionary, oi: int, target: Dictionary) -> Dictionary:
	_enter_v2(inst)
	return _duel.event_choose(oi, target)


func _test_event_v2_stage2_atomicity() -> void:
	# 反例 A：trim 冻结目标命中后 apply 失败 → 授予次数必须回滚（不能白送精简次数）。
	_reset_v2()
	var ti := _prep("trim_trade", 1, 19)
	var bad_c: Dictionary = ((ti["target_candidates"][0] as Array)[0] as Dictionary).duplicate(true)
	bad_c["kind"] = "bogus"
	(ti["target_candidates"][0] as Array)[0] = bad_c
	_enter_v2(ti)
	var granted0: int = _duel._trim.granted
	var left0: int = _duel._trim.trims_left()
	var gold0: int = _duel.gold
	var tr: Dictionary = _duel.event_choose(0, {"kind": "bogus", "path": String(bad_c.get("path", ""))})
	_check(not bool(tr.get("ok", true)) and _duel._trim.granted == granted0
		and _duel._trim.trims_left() == left0 and _duel.gold == gold0
		and not _duel._linear_special_done,
		"EventV2 段2 反例A trim 失败后授予次数/支付不变（删回滚则红）")

	# 反例 B：consumable 多路径任一失效 → 整笔拒绝，腰带不得半发。
	_reset_v2()
	var ei := _prep("element_barter", 2, 18)
	var fr: Dictionary = ((ei["frozen"] as Array)[1] as Dictionary).duplicate(true)
	var hp := _rt()._consumable_path("heal_potion")
	fr["paths"] = [hp, "res://resources/items/__missing_item__.tres"]
	(ei["frozen"] as Array)[1] = fr
	_enter_v2(ei)
	var belt0: int = _duel.consumable_slots.size()
	var cg0: int = _duel.gold
	var cr: Dictionary = _duel.event_choose(1, {})
	_check(not bool(cr.get("ok", true)) and _duel.consumable_slots.size() == belt0
		and _duel.gold == cg0 and not _duel._linear_special_done,
		"EventV2 段2 反例B consumable 失败后腰带不变（删预验/回滚则红）")

	# 反例 C：trim 目标只能在冻结列表内；冻结后新增的合法技能不得被重算接受。
	_reset_v2()
	var new_skill := _skill_not_in(_base_skills)
	var fi := _prep("trim_trade", 1, 19)
	_enter_v2(fi)
	_duel.selected_skills.append(new_skill)
	_duel.meta["owned_skills"].append(new_skill)
	_duel._build_pool(_duel.selected_loadout)
	var fr2: Dictionary = _duel.event_choose(0, {"kind": "skill", "path": new_skill})
	_check(new_skill != "" and not bool(fr2.get("ok", true))
		and String(fr2.get("reason", "")) == "invalid_target"
		and not _duel._linear_special_done,
		"EventV2 段2 反例C 非冻结新目标被拒（删冻结校验则红）")


# 段 2 复核修正：events_seen 只按幕生效；放弃的事件下一幕可重新入池。
func _test_event_v2_stage2_seen_per_act() -> void:
	_reset_v2()
	EventRuntimeScript.ENABLED = true
	var rn = RunNodesScript.new(_duel)
	rn.begin_act(1)
	_duel.run_nodes = rn

	# ACT1：展示后放弃 A → 本幕排除，但不写 used。
	var ai := _prep("power_wager", 1, 11)
	_enter_v2(ai)
	var ab: Dictionary = _duel.event_abandon()
	_check(bool(ab.get("ok", false)) and rn.event_ids_excluded().has("power_wager")
		and not rn.event_used_ids().has("power_wager"),
		"EventV2 段2 幕作用域 ACT1 放弃 A → 本幕排除、used 不含 A")

	# 换幕：seen 清空，A 重新可入池；used 仍跨幕。
	rn.begin_act(2)
	_check(not rn.event_ids_excluded().has("power_wager"),
		"EventV2 段2 幕作用域 begin_act(2) 后 seen 清空、A 不再被排除")
	_check(_rt().eligible(2, rn.event_ids_excluded()).has("power_wager"),
		"EventV2 段2 幕作用域 eligible(2) 可再含 A（min_act=1）")

	# ACT2：成功结算 B → used 含 B；再次换幕仍排除 B。
	var bi := _prep("shield_contract", 2, 12)
	_enter_v2(bi)
	var br: Dictionary = _duel.event_choose(0, {})
	_check(bool(br.get("ok", false)) and rn.event_used_ids().has("shield_contract"),
		"EventV2 段2 幕作用域 B 成功 apply → used 含 B")
	rn.begin_act(3)
	_check(rn.event_ids_excluded().has("shield_contract"),
		"EventV2 段2 幕作用域 begin_act 后已结算 B 仍被排除（used 跨幕）")
	_duel.run_nodes = null
	EventRuntimeScript.ENABLED = false


func _first_skill() -> String:
	for p in _duel.SKILL_POOL:
		var sd = load(String(p))
		if sd != null and not bool(sd.get("archived")) and int(sd.get("act_min")) <= 1:
			return String(p)
	return ""


func _two_skills() -> Array[String]:
	var out: Array[String] = []
	for p in _duel.SKILL_POOL:
		if out.size() >= 2:
			break
		var sd = load(String(p))
		if sd == null or bool(sd.get("archived")) or int(sd.get("act_min")) > 1 or int(sd.get("act_max")) < 1:
			continue
		out.append(String(p))
	return out


func _skill_not_in(paths: Array) -> String:
	for p in _duel.SKILL_POOL:
		if paths.has(String(p)):
			continue
		var sd = load(String(p))
		if sd == null or bool(sd.get("archived")) or int(sd.get("act_min")) > 1 or int(sd.get("act_max")) < 1:
			continue
		return String(p)
	return ""


func _first_charm() -> String:
	for p in _duel.ITEM_POOL:
		var cd = load(String(p))
		if cd == null or String(cd.category) != "passive" or String(cd.rarity) == "relic":
			continue
		if cd.get("archived") == true or int(cd.get("act_min")) > 2:
			continue
		return String(p)
	return ""


func _finish() -> void:
	EventRuntimeScript.ENABLED = false
	print("---")
	print("T0-3 RESULT: %d checks, %d fails" % [_checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
