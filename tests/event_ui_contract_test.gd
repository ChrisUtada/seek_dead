extends Node

# ============================================================================
# 段 3：事件 v2 UI 契约（唯一事件 UI）。
# 验收 1–8：选项/支付/禁用原因可见；无目标可直接确认；有目标必须先选目标；
# 取消重置选择留在页；失败留在页并显示原因；放弃无收支推进；
# 旧事件只有放弃；键盘与鼠标同效；UI 不消耗 RNG；冻结目标只读；480×270 不溢出。
# ============================================================================

const TestRooms = preload("res://tests/helpers/test_rooms.gd")
const EventRuntimeScript = preload("res://scripts/events/event_runtime.gd")

var _fails := 0
var _checks := 0
var _duel: DuelController


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	_duel.shop_run_seed = 20261212
	_duel.node_mode_override = false
	_duel._confirm_loadout()
	await get_tree().process_frame
	await _run()
	_finish()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	await _case_options_payment_disabled()
	await _case_no_target_confirm()
	await _case_target_then_confirm()
	await _case_cancel_resets()
	await _case_failure_stays()
	await _case_abandon()
	await _case_legacy()
	await _case_keyboard()
	await _case_frozen_targets_and_rng()
	await _case_layout_480x270()


func _reset_base() -> void:
	_duel.run_nodes = null
	_duel._linear_special_idx = 0
	_duel._linear_special_done = false
	_duel._linear_events_used = []
	_duel.in_interroom = false
	_duel.gold = 100
	_duel.player_hp = 80
	_duel.player_hp_max = 100
	_duel._reward_system.run_power_bonus = 0
	_duel._reward_system.run_shield_next = 0


func _prep(event_id: String, seed_value: int = 1, act: int = 1) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	return EventRuntimeScript.new(_duel).prepare(event_id, act, rng)


func _enter(inst: Dictionary) -> void:
	var r: RoomData = TestRooms.special_room(_duel, "event", inst, 0)
	_duel.start_room_data(r, 0)


func _buttons(node: Node, out: Array = []) -> Array:
	if node == null:
		return out
	if node is Button:
		out.append(node)
	for c in node.get_children():
		_buttons(c, out)
	return out


func _button(kw: String) -> Button:
	for b in _buttons(_duel.hud._special_dialog):
		if not (b as Button).visible:
			continue
		if String((b as Button).text).contains(kw):
			return b
	return null


func _labels(node: Node, out: Array = []) -> Array:
	if node == null:
		return out
	if node is Label:
		out.append(String((node as Label).text))
	for c in node.get_children():
		_labels(c, out)
	return out


func _all_text() -> String:
	return "\n".join(_labels(_duel.hud._special_dialog))


func _pick_selectable(inst: Dictionary) -> int:
	var sel: Array = inst.get("selectable", [])
	for i in sel.size():
		if bool(sel[i]):
			return i
	return -1


func _press(b: Button) -> void:
	if b != null and not b.disabled:
		b.pressed.emit()


func _key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	_duel.hud._event_v2_handle_key(ev)


# 1) 选项 / 支付 / 禁用原因可见；双选项行存在。
func _case_options_payment_disabled() -> void:
	_reset_base()
	_duel.gold = 0
	var inst := _prep("power_wager", 101)
	_enter(inst)
	await get_tree().process_frame
	var txt := _all_text()
	_check((inst.get("options") as Array).size() == 2 and _duel.hud._event_v2_option_buttons.size() == 2,
		"UI1 两个选项行")
	_check(String(inst.get("name", "")) != "" and txt.contains(String(inst.get("name", ""))),
		"UI1 标题显示事件名")
	_check(String(inst.get("summary", "")) != "" and txt.contains(String(inst.get("summary", ""))),
		"UI1 标题下一行摘要")
	_check(txt.contains("金币 -15") and txt.contains("生命 -12"),
		"UI1 支付文本可见（金币/生命）")
	var b0: Button = _duel.hud._event_v2_option_buttons[0]
	_check(b0.disabled and String(b0.text).contains("金币不足"),
		"UI1 不可用选项禁用并显示原因（%s）" % b0.text)


# 2) 无目标选项：选中后确认可用；未选选项时确认禁用。
func _case_no_target_confirm() -> void:
	_reset_base()
	var inst := _prep("power_wager", 102)
	_enter(inst)
	_check(_duel.hud._event_v2_confirm_btn.disabled, "UI2 未选选项时确认禁用")
	_duel.hud._on_event_v2_option(0)
	_check(not _duel.hud._event_v2_confirm_btn.disabled,
		"UI2 无目标选项选中后确认可用")
	_check(_duel.hud._event_v2_targets.is_empty(), "UI2 无目标选项不显示目标列表")


# 3) 有目标：确认在选目标前禁用；选中目标后确认；确认成功结算。
func _case_target_then_confirm() -> void:
	_reset_base()
	var inst := _prep("symbol_infusion", 103)
	_enter(inst)
	_duel.hud._on_event_v2_option(0)
	_check(not _duel.hud._event_v2_targets.is_empty(), "UI3 目标选项显示冻结候选")
	_check(_duel.hud._event_v2_confirm_btn.disabled, "UI3 未选目标时确认禁用")
	_check(_duel.hud._event_v2_target_buttons.size() == _duel.hud._event_v2_targets.size(),
		"UI3 每个候选一个目标按钮")
	var tbtn: Button = _duel.hud._event_v2_target_buttons[0]
	_check(String(tbtn.text).contains("→"), "UI3 目标显示 before→after（%s）" % tbtn.text)
	_press(tbtn)
	_check(_duel.hud._event_v2_target_idx == 0 and not _duel.hud._event_v2_confirm_btn.disabled,
		"UI3 选中目标后确认可用")
	_press(_duel.hud._event_v2_confirm_btn)
	_check(_duel._linear_special_done and _duel.in_interroom and not _duel.hud._event_v2_active,
		"UI3 确认成功 → 结算并进入歇期")


# 4) 取消：清空选项/目标选择，仍留在事件页，不结算。
func _case_cancel_resets() -> void:
	_reset_base()
	var inst := _prep("symbol_infusion", 104)
	_enter(inst)
	_duel.hud._on_event_v2_option(0)
	_duel.hud._event_v2_select_target(0)
	_check(not _duel.hud._event_v2_confirm_btn.disabled, "UI4 取消前已选目标可确认")
	_press(_button("取消"))
	_check(_duel.hud._event_v2_active and _duel.hud._special_dialog.visible,
		"UI4 取消后仍留在事件页")
	_check(_duel.hud._event_v2_option == -1 and _duel.hud._event_v2_target_idx == -1
		and _duel.hud._event_v2_targets.is_empty(),
		"UI4 取消清空选项/目标选择")
	_check(_duel.hud._event_v2_confirm_btn.disabled, "UI4 取消后确认禁用")
	_check(not _duel._linear_special_done, "UI4 取消不结算")


# 5) 结算失败：留在事件页，显示失败原因，不推进。
func _case_failure_stays() -> void:
	_reset_base()
	var inst := _prep("trim_trade", 105)
	# 构造一个冻结目标但 apply 会失败：候选 kind 被破坏（模拟目标失效）。
	var cands: Array = (inst.get("target_candidates") as Array)[0]
	var bad: Dictionary = (cands[0] as Dictionary).duplicate(true)
	bad["kind"] = "bogus"
	cands[0] = bad
	_enter(inst)
	_duel.hud._on_event_v2_option(0)
	_duel.hud._event_v2_select_target(0)
	_press(_duel.hud._event_v2_confirm_btn)
	_check(_duel.hud._event_v2_active and _duel.hud._special_dialog.visible,
		"UI5 失败后留在事件页")
	_check(not _duel._linear_special_done, "UI5 失败不推进")
	_check(_duel.hud._event_v2_error_lbl != null
		and String(_duel.hud._event_v2_error_lbl.text).contains("未结算"),
		"UI5 显示失败原因（%s）" % ("" if _duel.hud._event_v2_error_lbl == null else _duel.hud._event_v2_error_lbl.text))


# 6) 放弃：无支付、无收益、推进、不记 used。
func _case_abandon() -> void:
	_reset_base()
	var inst := _prep("shield_contract", 106)
	_enter(inst)
	var g0: int = _duel.gold
	var hp0: int = _duel.player_hp
	var pw0: int = _duel._reward_system.run_power_bonus
	_press(_button("放弃事件"))
	_check(_duel._linear_special_done and _duel.in_interroom, "UI6 放弃推进")
	_check(_duel.gold == g0 and _duel.player_hp == hp0
		and _duel._reward_system.run_power_bonus == pw0,
		"UI6 放弃无支付/无收益")
	_check(_duel._linear_events_used.is_empty(), "UI6 放弃不记 used")


# 7) 旧事件实例：只有失效说明 + 放弃事件，没有选项/确认。
func _case_legacy() -> void:
	_reset_base()
	var legacy := {"special_kind": "event", "id": "blood_pact", "legacy": true,
		"settled": false, "options": [], "empty": true}
	_enter(legacy)
	_check(_duel.hud._event_v2_legacy, "UI7 legacy 面板标记")
	var txt := _all_text()
	_check(txt.contains("旧事件已失效"), "UI7 显示旧事件已失效")
	_check(_button("放弃事件") != null, "UI7 只有放弃事件入口")
	_check(_button("确认") == null and _button("取消") == null
		and _duel.hud._event_v2_option_buttons.is_empty(),
		"UI7 不显示选项/确认/取消")
	_press(_button("放弃事件"))
	_check(_duel._linear_special_done and _duel._linear_events_used.is_empty(),
		"UI7 放弃推进且不记 used")


# 8) 键盘与鼠标同效：1 选选项、↓ 选目标、回车确认；Esc 取消。
func _case_keyboard() -> void:
	_reset_base()
	var inst := _prep("symbol_infusion", 108)
	_enter(inst)
	_key(KEY_1)
	_check(_duel.hud._event_v2_option == 0, "UI8 键盘 1 选中选项 1")
	_check(_duel.hud._event_v2_confirm_btn.disabled, "UI8 键盘选选项后目标未选仍禁用")
	_key(KEY_DOWN)
	_check(_duel.hud._event_v2_target_idx == 0 and not _duel.hud._event_v2_confirm_btn.disabled,
		"UI8 键盘 ↓ 选中目标后可确认")
	_key(KEY_ESCAPE)
	_check(_duel.hud._event_v2_option == -1 and _duel.hud._event_v2_active,
		"UI8 键盘 Esc 取消重置且留在页")
	_key(KEY_1)
	_key(KEY_DOWN)
	_key(KEY_ENTER)
	_check(_duel._linear_special_done, "UI8 键盘回车确认结算（与鼠标同效）")


# 冻结目标只读 + UI 不消耗 RNG + 未选选项不泄露目标名。
func _case_frozen_targets_and_rng() -> void:
	_reset_base()
	# P0-2：先清灌注余额再 prepare（前序用例已消耗 run_symbol_bonus，原 clear 在 prepare 后会导致目标池触顶为空）。
	_duel._reward_system.run_symbol_bonus.clear()
	var inst := _prep("symbol_infusion", 109)
	var frozen_targets: Array = (inst.get("target_candidates") as Array)[0].duplicate(true)
	var s0: int = _duel.run_setup.special_rng.state
	var d0: int = _duel.run_setup.duty_rng.state
	_enter(inst)
	var before := _all_text()
	_duel._reward_system.run_symbol_bonus.clear()
	var extra := _first_unowned_skill()
	if extra != "":
		_duel.selected_skills.append(extra)
		_duel.meta["owned_skills"].append(extra)
		_duel._build_pool(_duel.selected_loadout)
	_duel.hud._on_event_v2_option(0)
	_check(_duel.hud._event_v2_targets.size() == frozen_targets.size()
		and JSON.stringify(_duel.hud._event_v2_targets) == JSON.stringify(frozen_targets),
		"UI 目标列表只读冻结实例（状态变化不重算）")
	var target_name := String((frozen_targets[0] as Dictionary).get("name", ""))
	_check(target_name == "" or not before.contains(target_name),
		"UI 未选选项前不泄露目标名")
	_duel.hud._event_v2_press_cancel()
	_check(_duel.run_setup.special_rng.state == s0 and _duel.run_setup.duty_rng.state == d0,
		"UI 打开/选择/取消不消耗 special/duty RNG")


# 480×270 不溢出。
func _case_layout_480x270() -> void:
	_reset_base()
	var inst := _prep("symbol_infusion", 110)
	_enter(inst)
	_duel.hud._on_event_v2_option(0)
	await get_tree().process_frame
	await get_tree().process_frame
	var sz: Vector2 = _duel.hud._special_dialog.size
	_check(sz.x <= 480.0 and sz.y <= 270.0,
		"UI 480×270 不溢出（实测 %.0f×%.0f）" % [sz.x, sz.y])
	var title_lbl: Label = null
	for c in _duel.hud._special_vbox.get_children():
		if c is Label:
			title_lbl = c
			break
	_check(title_lbl != null and title_lbl.autowrap_mode != TextServer.AUTOWRAP_OFF,
		"UI 长标题启用换行")


func _first_unowned_skill() -> String:
	for p in _duel.SKILL_POOL:
		if _duel.selected_skills.has(String(p)):
			continue
		var sd = load(String(p))
		if sd != null and not bool(sd.get("archived")) and int(sd.get("act_min")) <= 1:
			return String(p)
	return ""


func _finish() -> void:
	print("---")
	print("EVENTUI RESULT: %d checks, %d fails" % [_checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
