extends Node

# ============================================================================
# I4 八项卡面信息与领取语义验证（2026-11-30，只验证/只报告，不重写卡面系统）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/i4_card_info_test.tscn
#
# C1 八项：名称/类别/真实稀有度、触发条件与实际效果、是否已持有/已装备、
#          是否新获得、对当前转轮或组合的具体影响、满槽时的实际替换对象、
#          是否需要支付代价、领取后能否撤销。
# C2 真实语义：不可撤销标注、免费/付费真实代价、满槽实际替换对象。
# C3 领取：只结算一次；取消确认不推进房间；跳过零收益。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"

var _duel: DuelController
var _checks := 0
var _fails := 0
var _gaps := 0


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	_duel._confirm_loadout()
	await get_tree().process_frame
	_test_c1_draft_fields()
	_test_c1_item_fields()
	_test_c2_semantics()
	_test_c3_settlement()
	_test_d2_circuit_full_slots()
	_test_b9_reroll_cap()
	_finish()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("I4|PASS|" + msg)
	else:
		_fails += 1
		print("I4|FAIL|" + msg)


func _gap(msg: String) -> void:
	_gaps += 1
	print("I4|GAP|" + msg)


func _has_any(d: Dictionary, keys: Array) -> bool:
	for k in keys:
		if d.has(k):
			return true
	return false


func _reset_equip(paths: Array) -> void:
	_duel.selected_loadout.clear()
	_duel.selected_loadout.assign(paths)
	_duel.selected_skills.clear()
	_duel.selected_consumables.clear()
	_duel.selected_charms.clear()
	_duel._build_pool(_duel.selected_loadout)
	_duel.mastery.reset_run()
	_duel.gold = 1000


func _draft_option() -> Dictionary:
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	var v: Dictionary = _duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true}, "common")
	var opts: Array = v.get("options", [])
	return opts[0] if not opts.is_empty() else {}


func _item_option(path: String, quality: String) -> Dictionary:
	var lo = load("res://scripts/systems/loot_offer.gd").new(_duel, LootPool.new(_duel))
	lo.quality = quality
	return lo._item_option(path)


# C1：Draft 卡八项读取（结构化字段断言真实值）。
func _test_c1_draft_fields() -> void:
	var o := _draft_option()
	if o.is_empty():
		_gap("C1 无法取得 Draft 卡样本")
		return
	var tag := "Draft「%s」" % String(o.get("title", "?"))
	# 1 名称/真实稀有度
	_check(String(o.get("title", "")) != "" and String(o.get("quality_name", "")) != "",
		"C1 %s 名称与稀有度可读" % tag)
	# 类别：必须来自 RewardDefinition.effective_category()
	_check(RewardDefinition.VALID_CATEGORIES.has(String(o.get("category", ""))),
		"C1 %s 类别为真实一级类别（%s）" % [tag, String(o.get("category", ""))])
	# 2 触发条件与实际效果
	_check(String(o.get("condition", "")) != ""
		and (String(o.get("result", "")) != "" or String(o.get("desc", "")) != ""),
		"C1 %s 触发条件与实际效果可读" % tag)
	# 3 已持有/已装备：布尔真实值
	_check(o.has("owned") and typeof(o["owned"]) == TYPE_BOOL
		and o.has("equipped") and typeof(o["equipped"]) == TYPE_BOOL,
		"C1 %s 已持有/已装备为布尔字段" % tag)
	# 4 是否新获得
	_check(o.has("is_new") and typeof(o["is_new"]) == TYPE_BOOL,
		"C1 %s 是否新获得为布尔字段" % tag)
	# 5 转轮/构筑影响：结构化字典，且带真实 effect_id
	var impact: Dictionary = o.get("reel_impact", {})
	_check(not impact.is_empty() and String(impact.get("effect_id", "")) != "",
		"C1 %s 转轮影响为结构化字段（%s）" % [tag, String(impact.get("effect_id", ""))])
	# 7 领取代价：免费也要显式 free
	var cost: Dictionary = o.get("cost", {})
	_check(cost.has("free") and cost.has("cost_text"),
		"C1 %s 领取代价为结构化字段（%s）" % [tag, String(cost.get("cost_text", ""))])
	# 8 撤销：Draft 领取不可撤销，必须显式标注
	_check(bool(o.get("revocable", true)) == false and bool(o.get("irrevocable", false)) == true
		and String(o.get("revocable_text", "")).contains("不可撤销"),
		"C1 %s 不可撤销显式标注" % tag)
	# 6 满槽实际替换对象：满 2 武器槽 + 未拥有的 epic 武器（Draft 卡）。
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	var d := RewardDefinition.new()
	d.id = "probe_weapon_acquire"
	d.name = "克制武器 · 火焰法杖"
	d.desc = "获得火焰法杖"
	d.category = "weapon"
	d.effect_family = "weapon_acquire"
	d.effects = [{"effect_id": "weapon_acquire", "params": {"weapon_path": FLAME_STAFF}}]
	d.purposes.assign(["build"])
	var dw: Dictionary = RewardPresentation.definition_to_option(d, _duel)
	_check(bool(dw.get("needs_replace", false)), "C1 满槽 Draft 武器卡标记 needs_replace")
	_check_replace_target(dw, [FIRE_SWORD, IRON_SWORD], "C1 满槽 Draft 武器卡")


# C1：旧路径（宝箱/商店）item 卡八项读取。
func _test_c1_item_fields() -> void:
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	var o := _item_option(FLAME_STAFF, "epic")
	if o.is_empty():
		_gap("C1 无法取得 item 卡样本")
		return
	var tag := "item「%s」" % String(o.get("title", "?"))
	_check(String(o.get("title", "")) != "" and String(o.get("quality_name", "")) != "",
		"C1 %s 名称与稀有度可读" % tag)
	_check(String(o.get("category", "")) == "weapon", "C1 %s 类别为真实物品类别" % tag)
	_check(String(o.get("condition", "")) != "" and String(o.get("result", "")) != "",
		"C1 %s 触发条件与实际效果可读" % tag)
	# 未拥有的武器：owned=false / equipped=false / is_new=true
	_check(bool(o.get("owned", true)) == false and bool(o.get("equipped", true)) == false
		and bool(o.get("is_new", false)) == true,
		"C1 %s 未拥有武器状态真实（owned=false/equipped=false/is_new=true）" % tag)
	# 已装备的重复武器：owned=true / equipped=true / is_new=false（转熟练）
	var dup := _item_option(FIRE_SWORD, "epic")
	_check(bool(dup.get("owned", false)) and bool(dup.get("equipped", false))
		and bool(dup.get("is_new", true)) == false,
		"C1 重复武器状态真实（owned=true/equipped=true/is_new=false）")
	# 转轮影响：结构化物品身份
	var impact: Dictionary = o.get("reel_impact", {})
	_check(String(impact.get("kind", "")) == "weapon"
		and String(impact.get("path", "")) == FLAME_STAFF
		and String(impact.get("rarity", "")) != "",
		"C1 %s 转轮影响为结构化物品字段" % tag)
	# 满槽替换对象：具体武器名
	_check(bool(o.get("needs_replace", false)), "C1 满槽 item 卡标记 needs_replace")
	_check_replace_target(o, [FIRE_SWORD, IRON_SWORD], "C1 满槽 item 卡")
	# 代价：宝箱/商店领取免费，必须显式写 free
	var cost: Dictionary = o.get("cost", {})
	_check(bool(cost.get("free", false)) and String(cost.get("cost_text", "")) == "免费",
		"C1 %s 免费领取显式标注（%s）" % [tag, String(cost.get("cost_text", ""))])
	# 撤销
	_check(bool(o.get("revocable", true)) == false
		and String(o.get("revocable_text", "")).contains("不可撤销"),
		"C1 %s 不可撤销显式标注" % tag)


# 替换对象必须是当前已装备武器的具体名字，不能是“替换某个”。
func _check_replace_target(o: Dictionary, equipped: Array, tag: String) -> void:
	var rt: Dictionary = o.get("replace_target", {})
	var cands: Array = rt.get("candidates", [])
	var names_ok := cands.size() == equipped.size()
	if names_ok:
		for i in range(cands.size()):
			var c: Dictionary = cands[i]
			if String(c.get("path", "")) != String(equipped[i]):
				names_ok = false
			var wd: Resource = load(String(c.get("path", "")))
			var real := String(wd.get("weapon_name")) if wd != null and wd.has_method("get") else ""
			if real.is_empty() or String(c.get("name", "")) != real:
				names_ok = false
	_check(String(rt.get("kind", "")) == "weapon" and names_ok,
		"%s 写出真实替换对象名单（%s）" % [tag, str(cands.map(func(c): return (c as Dictionary).get("name", "")))])


# C2：真实语义。
func _test_c2_semantics() -> void:
	# 不可撤销：所有真实卡面都必须显式 revocable=false，而不是靠文案推断。
	var o := _draft_option()
	_check(bool(o.get("revocable", true)) == false and bool(o.get("irrevocable", false)) == true,
		"C2 真实卡面写 revocable=false / irrevocable=true")
	_check(String(o.get("revocable_text", "")).contains("不可撤销"),
		"C2 不可撤销有明确文本标注")

	# 付费：构造带真实 risk_cost 的卡，必须写真实数字而非笼统“付费”。
	var paid := RewardDefinition.new()
	paid.id = "probe_paid"
	paid.name = "付费样本"
	paid.desc = "支付 20 金"
	paid.effects = [{"effect_id": "run_power_bonus", "params": {"amount": 1}}]
	paid.risk_cost = {"gold": 20}
	paid.purposes.assign(["damage"])
	var po: Dictionary = RewardPresentation.definition_to_option(paid, _duel)
	var pcost: Dictionary = po.get("cost", {})
	_check(int(pcost.get("gold", 0)) == 20 and bool(pcost.get("free", true)) == false
		and String(pcost.get("cost_text", "")).contains("20"),
		"C2 付费卡显示真实数字（%s）" % String(pcost.get("cost_text", "")))
	# 免费：无 risk_cost 必须写 free / 免费。
	_check(bool((o.get("cost", {}) as Dictionary).get("free", false))
		and String((o.get("cost", {}) as Dictionary).get("cost_text", "")) == "免费",
		"C2 免费卡写 free 与“免费”")

	# 免费/付费真实代价：重抽按钮与 view 的费用必须一致且真实扣款。
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	_duel.gold = 1000
	var v: Dictionary = _duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true}, "common")
	var cost0 := int(v.get("reroll_cost", -1))
	var gold0 := int(_duel.gold)
	var r: Dictionary = _duel._reward_system.reroll_loot_offer()
	_check(cost0 == 5 and int(r.get("reroll_paid", -1)) == 5
		and int(_duel.gold) == gold0 - 5 and int(r.get("reroll_cost", -1)) == 10,
		"C2 重抽显示真实费用并真实扣款（5→10）")

	# 跳过免费：view 不标费用，结算后金币不变。
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	_duel.gold = 777
	_duel._reward_system.build_loot_offer("normal", 1, {"growth_only": true}, "common")
	var gold1 := int(_duel.gold)
	var sk: Dictionary = _duel._reward_system.settle_loot_skip()
	_check(bool(sk.get("ok", false)) and int(sk.get("gold", -1)) == int(_duel._reward_system.skip_gold_amount())
		and int(_duel.gold) == gold1 + int(_duel._reward_system.skip_gold_amount()),
		"C2 跳过发放当前幕补偿金币且不扣费（Sprint 3A）")


# C3：领取语义。
func _test_c3_settlement() -> void:
	# 只结算一次：找一个可成功结算的选项，第二次必须 already_settled。
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	var rs = _duel._reward_system
	var v: Dictionary = rs.build_loot_offer("normal", 1, {"growth_only": true}, "common")
	var first_idx := -1
	var first_res := {}
	for i in range((v.get("options", []) as Array).size()):
		var r: Dictionary = rs.settle_loot_offer(i)
		if bool(r.get("ok", false)):
			first_idx = i
			first_res = r
			break
	if first_idx >= 0:
		_check(true, "C3 首次领取成功（%s）" % String(first_res.get("kind", "")))
		var again: Dictionary = rs.settle_loot_offer(first_idx)
		_check(not bool(again.get("ok", true)) and String(again.get("reason", "")) == "already_settled",
			"C3 同一组第二次领取被拒（already_settled）")
	else:
		_gap("C3 三张 Draft 均无法成功结算，无法验证只结算一次")

	# 取消确认不推进房间：战利品阶段 ESC 只吞输入，不结算、不关屏、不改房间。
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	var v2: Dictionary = rs.build_loot_offer("normal", 1, {"growth_only": true}, "common")
	var screen = _duel.hud.reward_screen
	screen.show_loot_offer(v2)
	var room0 := int(_duel.room_index)
	var ev := InputEventAction.new()
	ev.action = "ui_cancel"
	ev.pressed = true
	screen._unhandled_input(ev)
	_check(not rs._loot_settled and int(_duel.room_index) == room0 and screen.visible,
		"C3 取消确认不结算、不关屏、不推进房间")
	screen.hide_screen()

	# 跳过零收益。
	_reset_equip([FIRE_SWORD])
	rs.build_loot_offer("normal", 1, {"growth_only": true}, "common")
	var gold0 := int(_duel.gold)
	var m0: Dictionary = _duel.mastery.mastery.duplicate()
	var sym0: Dictionary = rs.run_symbol_bonus.duplicate()
	var sk: Dictionary = rs.settle_loot_skip()
	_check(bool(sk.get("ok", false)) and int(_duel.gold) == gold0 + int(rs.skip_gold_amount())
		and _duel.mastery.mastery == m0 and rs.run_symbol_bonus == sym0,
		"C3 跳过发补偿金币、熟练/符号不变（Sprint 3A）")
	var again2: Dictionary = rs.settle_loot_skip()
	_check(not bool(again2.get("ok", true)) and String(again2.get("reason", "")) == "already_settled",
		"C3 跳过同样只结算一次")


# D2（2026-11-30）：回路满 2 槽的替换流——候选标注、真实替换、取消、幂等、未满槽直接获得。
func _test_d2_circuit_full_slots() -> void:
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	var rs = _duel._reward_system
	var c = _duel.circuit_system
	var ids: Array = CircuitSystem.DEFINITIONS.keys()
	c.inventory.clear()
	c.equipped.clear()
	var e1 := String(ids[0])
	var e2 := String(ids[1])
	var incoming := String(ids[2])
	c.inventory.append(e1)
	c.inventory.append(e2)
	c.equipped.append(e1)
	c.equipped.append(e2)
	var def := _circuit_def(incoming)
	if def == null:
		_gap("D2 找不到回路候选定义（%s）" % incoming)
		return
	_check(c.equipped.size() == CircuitSystem.MAX_SLOTS, "D2 构造满 2 槽样本")

	# D1 契约：满槽候选必须带 needs_replace + 两个真实替换对象（id + name）。
	var o: Dictionary = RewardPresentation.definition_to_option(def, _duel)
	_check(String(o.get("category", "")) == "rule_mod" and bool(o.get("needs_replace", false)),
		"D2 满 2 槽回路候选标记 needs_replace")
	var targets: Array = o.get("replace_target", [])
	var targets_ok: bool = targets.size() == 2
	if targets_ok:
		for i in range(2):
			var t: Dictionary = targets[i]
			var tid := String(t.get("id", ""))
			var defd: Dictionary = CircuitSystem.DEFINITIONS.get(tid, {})
			if tid != String(c.equipped[i]) or String(t.get("name", "")) != String(defd.get("name", "")):
				targets_ok = false
	_check(targets_ok, "D2 replace_target 为两个真实已装备回路（%s）" % str(targets))
	var names_ok := String(o.get("replace_text", "")).begins_with("将替换：") \
		and String(o.get("replace_text", "")).contains(String(CircuitSystem.DEFINITIONS[e1]["name"])) \
		and String(o.get("replace_text", "")).contains(String(CircuitSystem.DEFINITIONS[e2]["name"]))
	_check(names_ok and String(o.get("result", "")).contains("将替换："),
		"D2 卡面文案写出「将替换：X 或 Y」")

	# 满槽缺 replace_id / 非法目标：拒绝且不消耗结算机会、不改状态。
	_stage_circuit_draft(def, o)
	var inv0: Array = c.inventory.duplicate()
	var eq0: Array = c.equipped.duplicate()
	var rej: Dictionary = rs.settle_loot_circuit_replace(0, "")
	_check(not bool(rej.get("ok", true)) and String(rej.get("reason", "")) == "replace_required"
		and not rs._loot_settled and c.inventory == inv0 and c.equipped == eq0,
		"D2 满槽未选替换对象被拒且不消耗结算机会（%s）" % String(rej.get("reason", "")))
	var rej2: Dictionary = rs.settle_loot_circuit_replace(0, "circuit_not_equipped")
	_check(not bool(rej2.get("ok", true)) and String(rej2.get("reason", "")) == "invalid_replace_target"
		and not rs._loot_settled and c.inventory == inv0 and c.equipped == eq0,
		"D2 非法替换目标被拒且不消耗结算机会（%s）" % String(rej2.get("reason", "")))

	# D3 取消：弹层关闭，不结算、不推进房间、不改仓库/装备。
	var room0 := int(_duel.room_index)
	var settle_called := [false]
	_duel.hud.request_circuit_replace("战利品：替换回路", "新回路：%s" % def.name,
		targets, func(_old_id: String) -> void: settle_called[0] = true)
	_duel.hud._on_replace_cancelled()
	_check(not settle_called[0] and not rs._loot_settled and int(_duel.room_index) == room0
		and c.inventory == inv0 and c.equipped == eq0 and not _duel.hud._replace_dialog.visible,
		"D3 取消替换不结算、不推进房间、仓库/装备不变")

	# D2 真实替换：先 acquire 再 equip；被换下的回路由仓库保留。
	var res: Dictionary = rs.settle_loot_circuit_replace(0, e1)
	var eq_expect: Array = [incoming, e2]
	_check(bool(res.get("ok", false)) and c.equipped == eq_expect,
		"D2 替换后装备为 [%s, %s]（实际 %s）" % [incoming, e2, str(c.equipped)])
	_check(c.inventory.has(incoming) and c.inventory.has(e1)
		and c.equipped.size() <= CircuitSystem.MAX_SLOTS,
		"D2 新回路进仓库、被换下的 %s 仍在仓库、装备数 ≤2（仓库 %s）" % [e1, str(c.inventory)])
	# D4 幂等：同一 Draft 重复提交只结算一次。
	var again: Dictionary = rs.settle_loot_circuit_replace(0, e2)
	_check(not bool(again.get("ok", true)) and String(again.get("reason", "")) == "already_settled"
		and c.equipped == eq_expect, "D4 同一 Draft 重复提交只结算一次")

	# D5 未满槽：候选不带 needs_replace，选择即直接获得（进仓库，不自动装备）。
	c.inventory.clear()
	c.equipped.clear()
	var o2: Dictionary = RewardPresentation.definition_to_option(def, _duel)
	_check(not bool(o2.get("needs_replace", false)) and not o2.has("replace_target"),
		"D5 未满槽回路候选不带 needs_replace")
	var res2 = rs._draft_resolver.resolve(def)
	_check(bool(res2.ok) and c.inventory.has(incoming) and c.equipped.is_empty(),
		"D5 未满槽选择直接获得进仓库（不自动装备）")


func _circuit_def(circuit_id: String) -> RewardDefinition:
	for d in RewardRegistry.load_valid():
		if String(d.id) == circuit_id:
			return d
	return null


func _stage_circuit_draft(def: RewardDefinition, opt: Dictionary) -> void:
	var rs = _duel._reward_system
	rs._draft_active = true
	rs._draft_result = DraftResult.new([def], "i4_circuit_probe")
	rs._loot_view = {"options": [opt], "draft_id": "i4_circuit_probe", "growth_only": true}
	rs._loot_settled = false


# B9（2026-11-30）：每 Draft 最多 3 次重抽；失败不计次；重开同 Draft 不回退；新 Draft 重置。
func _test_b9_reroll_cap() -> void:
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	var rs = _duel._reward_system
	var screen = _duel.hud.reward_screen
	_duel.gold = 1000
	var v: Dictionary = rs.build_loot_offer("normal", 1, {"growth_only": true}, "common")
	_check(int(v.get("rerolls_left", -1)) == 3
		and String(v.get("reroll_disabled_reason", "x")) == "",
		"B9 新 Draft 剩余 3 次重抽且未禁用")
	var gold0 := int(_duel.gold)
	for i in range(3):
		var r: Dictionary = rs.reroll_loot_offer()
		_check(bool(r.get("ok", false)) and int(r.get("reroll_paid", -1)) == 5 + 5 * i
			and int(r.get("rerolls_left", -1)) == 2 - i,
			"B9 第 %d 次重抽成功并真实扣费 %d 金（剩余 %d）" % [i + 1, 5 + 5 * i, 2 - i])
	_check(int(_duel.gold) == gold0 - 30, "B9 三次成功重抽共扣 30 金")
	var v3: Dictionary = rs.loot_offer_view()
	_check(int(v3.get("rerolls_left", -1)) == 0
		and String(v3.get("reroll_disabled_reason", "")) == "reroll_limit",
		"B9 第 3 次后 view 标记 rerolls_left=0 / reroll_limit")
	screen.show_loot_offer(v3)
	_check(screen._reroll_btn.disabled and screen._reroll_btn.text == "重抽次数已用完",
		"B9 按钮禁用并显示「重抽次数已用完」（%s）" % screen._reroll_btn.text)
	screen.hide_screen()
	var ids3 := _opt_ids(v3)
	var r4: Dictionary = rs.reroll_loot_offer()
	_check(not bool(r4.get("ok", true)) and String(r4.get("reason", "")) == "reroll_limit"
		and int(r4.get("rerolls_left", -1)) == 0 and int(_duel.gold) == gold0 - 30
		and _opt_ids(rs.loot_offer_view()) == ids3,
		"B9 第 4 次重抽被拒、不扣费、候选不变")

	# F2 金币不足：不计次、不扣费、候选不变。
	_duel.gold = 3
	var v4: Dictionary = rs.build_loot_offer("normal", 1, {"growth_only": true}, "common")
	var ids4 := _opt_ids(v4)
	var r5: Dictionary = rs.reroll_loot_offer()
	_check(not bool(r5.get("ok", true)) and String(r5.get("reason", "")) == "insufficient_gold"
		and rs._draft_composer.paid_rerolls_used == 0 and int(_duel.gold) == 3
		and _opt_ids(rs.loot_offer_view()) == ids4,
		"B9 金币不足不计次、不扣费、候选不变")
	# F3 补足金币后可继续；只对成功重抽计数。
	_duel.gold = 100
	var r6: Dictionary = rs.reroll_loot_offer()
	_check(bool(r6.get("ok", false)) and rs._draft_composer.paid_rerolls_used == 1
		and int(_duel.gold) == 95, "B9 补足金币后可继续且只计成功次数")
	# F4 重开同一 Draft（不重建）：计数/费用不回退，下一次费用为 10。
	var reopened: Dictionary = rs.loot_offer_view()
	screen.show_loot_offer(reopened)
	screen.hide_screen()
	_check(rs._draft_composer.paid_rerolls_used == 1
		and int(reopened.get("reroll_cost", -1)) == 10 and int(reopened.get("rerolls_left", -1)) == 2,
		"B9 重开同一 Draft 计数/费用不回退（费用 %d）" % int(reopened.get("reroll_cost", -1)))
	var r7: Dictionary = rs.reroll_loot_offer()
	_check(bool(r7.get("ok", false)) and int(r7.get("reroll_paid", -1)) == 10
		and rs._draft_composer.paid_rerolls_used == 2,
		"B9 重开后继续重抽按第 2 次计费 10 金")
	# F5 房间切换/新 Draft：计数与费用重置。
	var v5: Dictionary = rs.build_loot_offer("normal", 1, {"growth_only": true}, "common")
	_check(rs._draft_composer.paid_rerolls_used == 0 and int(v5.get("reroll_cost", -1)) == 5
		and int(v5.get("rerolls_left", -1)) == 3,
		"B9 新 Draft 重置计数与费用（费用 5，剩余 3）")


func _opt_ids(view: Dictionary) -> Array:
	var out: Array = []
	for o in view.get("options", []):
		out.append(String((o as Dictionary).get("id", "")))
	return out


func _finish() -> void:
	print("I4|RESULT %s (checks=%d fails=%d gaps=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails, _gaps])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
