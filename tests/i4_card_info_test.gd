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


# C1：Draft 卡八项读取。
func _test_c1_draft_fields() -> void:
	var o := _draft_option()
	if o.is_empty():
		_gap("C1 无法取得 Draft 卡样本")
		return
	var tag := "Draft「%s」" % String(o.get("title", "?"))
	# 1 名称/类别/真实稀有度
	_check(String(o.get("title", "")) != "" and String(o.get("quality_name", "")) != "",
		"C1 %s 名称与稀有度可读" % tag)
	if not o.has("category"):
		_gap("C1 %s 缺类别字段（RewardDefinition.category 未进入卡面 view）" % tag)
	else:
		_check(true, "C1 %s 类别可读" % tag)
	# 2 触发条件与实际效果
	_check(String(o.get("condition", "")) != ""
		and (String(o.get("result", "")) != "" or String(o.get("desc", "")) != ""),
		"C1 %s 触发条件与实际效果可读" % tag)
	# 3 是否已持有/已装备
	if not _has_any(o, ["owned", "equipped", "is_owned", "is_equipped", "held"]):
		_gap("C1 %s 缺已持有/已装备字段" % tag)
	else:
		_check(true, "C1 %s 已持有/已装备可读" % tag)
	# 4 是否新获得
	if not _has_any(o, ["is_new", "new", "newly_acquired"]):
		_gap("C1 %s 缺是否新获得字段" % tag)
	else:
		_check(true, "C1 %s 是否新获得可读" % tag)
	# 5 对当前转轮/组合的具体影响
	if not _has_any(o, ["impact", "reel_delta", "reel_impact", "pattern_impact", "build_impact"]):
		_gap("C1 %s 缺转轮/组合影响的结构化字段（仅描述文本，无法逐卡读取）" % tag)
	else:
		_check(true, "C1 %s 转轮/组合影响可读" % tag)
	# 7 是否需要支付代价
	if not _has_any(o, ["cost", "price", "gold_cost", "free"]):
		_gap("C1 %s 缺领取代价字段（卡面无法区分免费/付费）" % tag)
	else:
		_check(true, "C1 %s 领取代价可读" % tag)
	# 8 领取后能否撤销
	if not _has_any(o, ["undoable", "irreversible", "can_undo", "undo"]):
		_gap("C1 %s 缺可撤销/不可逆字段" % tag)
	else:
		_check(true, "C1 %s 可撤销性可读" % tag)
	# 6 满槽实际替换对象：构造满 2 武器槽 + 未拥有的 epic 武器。
	_reset_equip([FIRE_SWORD, IRON_SWORD])
	var w := _item_option(FLAME_STAFF, "epic")
	_check(bool(w.get("needs_replace", false)), "C1 满槽武器卡标记 needs_replace")
	if not _has_any(w, ["replace_target", "replace_with", "replacement", "target_path"]):
		_gap("C1 满槽武器卡只标 needs_replace，未写实际替换对象")
	else:
		_check(true, "C1 满槽武器卡实际替换对象可读")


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
	_check(o.has("category"), "C1 %s 类别可读" % tag)
	_check(String(o.get("condition", "")) != "" and String(o.get("result", "")) != "",
		"C1 %s 触发条件与实际效果可读" % tag)
	if not _has_any(o, ["owned", "equipped", "is_owned", "is_equipped", "held"]):
		_gap("C1 %s 缺已持有/已装备字段（grant 只是结算状态，不是卡面字段）" % tag)
	# 是否新获得
	if not _has_any(o, ["is_new", "new", "newly_acquired"]):
		_gap("C1 %s 缺是否新获得字段" % tag)
	# 转轮/组合影响
	if not _has_any(o, ["impact", "reel_delta", "reel_impact", "pattern_impact", "build_impact"]):
		_gap("C1 %s 缺转轮/组合影响的结构化字段" % tag)
	# 满槽替换对象
	_check(bool(o.get("needs_replace", false)), "C1 满槽 item 卡标记 needs_replace")
	if not _has_any(o, ["replace_target", "replace_with", "replacement", "target_path"]):
		_gap("C1 满槽 item 卡未写实际替换对象")
	# 代价
	if not _has_any(o, ["cost", "price", "gold_cost", "free"]):
		_gap("C1 %s 缺领取代价字段" % tag)
	# 撤销
	if not _has_any(o, ["undoable", "irreversible", "can_undo", "undo"]):
		_gap("C1 %s 缺可撤销/不可逆字段" % tag)


# C2：真实语义。
func _test_c2_semantics() -> void:
	# 不可撤销标注：Draft 领取后不可撤销，但卡面没有任何不可逆标记。
	var o := _draft_option()
	var undo_text := String(o.get("desc", "")) + String(o.get("condition", "")) \
		+ String(o.get("tooltip", "")) + String(o.get("result", ""))
	if undo_text.contains("不可撤销") or undo_text.contains("不可逆"):
		_check(true, "C2 不可撤销在卡面有明确标注")
	else:
		_gap("C2 不可撤销未在卡面标注（所有 Draft 卡领取后不可回退）")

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
	_check(bool(sk.get("ok", false)) and int(sk.get("gold", -1)) == 0 and int(_duel.gold) == gold1,
		"C2 跳过显示为零收益且不扣费")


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
	_check(bool(sk.get("ok", false)) and int(_duel.gold) == gold0
		and _duel.mastery.mastery == m0 and rs.run_symbol_bonus == sym0,
		"C3 跳过零收益（金币/熟练/符号不变）")
	var again2: Dictionary = rs.settle_loot_skip()
	_check(not bool(again2.get("ok", true)) and String(again2.get("reason", "")) == "already_settled",
		"C3 跳过同样只结算一次")


func _finish() -> void:
	print("I4|RESULT %s (checks=%d fails=%d gaps=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails, _gaps])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
