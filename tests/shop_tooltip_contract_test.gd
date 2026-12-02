extends Node

# ============================================================================
# 商店卡悬停信息窗契约（T4.2 窄做的一部分，2026-12-02）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/shop_tooltip_contract_test.tscn
# 反例：追加 `-- --negative` 会清空第一张卡的 tooltip，契约必须变红。
#
# 覆盖：
#   1. 每张商品卡 tooltip 四要素齐全且逐项有值（名称/触发条件/效果/剩余次数）
#   2. 每张卡键盘焦点可达（FOCUS_ALL）且 focus stylebox 可见
#   3. hover/聚焦只读：金币、货架、持有/装备不因悬停或聚焦改变
# ============================================================================

var _checks := 0
var _fails := 0
var _duel: DuelController
var _negative := false


func _ready() -> void:
	_negative = OS.get_cmdline_user_args().has("--negative")
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	_duel._confirm_loadout()
	await get_tree().process_frame
	_duel._shop_system.roll_shop()
	_duel.hud._show_shop_screen()
	await _frames(4)
	await _run()
	print("SHOPTOOLTIP|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _run() -> void:
	var shop: ShopScreen = _duel.hud.shop_screen
	_check(shop != null, "商店屏存在")
	if shop == null:
		return
	var cards := shop.shop_grid.get_children()
	var offers: Array = _duel.state.shop_offers
	_check(cards.size() > 0, "货架有商品卡（%d）" % cards.size())
	_check(cards.size() == offers.size(), "卡数与货架报价一致（%d/%d）" % [cards.size(), offers.size()])

	if _negative and cards.size() > 0:
		(cards[0] as Button).tooltip_text = ""
		print("NEGATIVE|已清空第 1 张卡 tooltip")

	for i in cards.size():
		if i >= offers.size():
			break
		_audit_card(i, cards[i] as Button, offers[i] as Dictionary)
	_audit_read_only(cards)


func _audit_card(idx: int, card: Button, offer: Dictionary) -> void:
	var kind := String(offer.get("kind", ""))
	var text := card.tooltip_text
	var name_v := _field(text, "名称：")
	var trigger_v := _field(text, "触发条件：")
	var effect_v := _field(text, "效果：")
	var left_v := _field(text, "剩余次数：")

	_check(name_v == String(offer.get("name", "")) and name_v != "",
		"卡%d[%s] 名称有值且与货架一致（%s）" % [idx, kind, name_v])
	_check(trigger_v != "", "卡%d[%s] 触发条件有值（%s）" % [idx, kind, trigger_v])
	var trigger_ok := false
	match kind:
		"weapon", "skill":
			trigger_ok = trigger_v.contains("转轮")
		"passive":
			trigger_ok = trigger_v.contains("被动")
		"active":
			trigger_ok = trigger_v.contains("主动")
		_:
			trigger_ok = trigger_v != ""
	_check(trigger_ok, "卡%d[%s] 触发条件语义正确" % [idx, kind])
	_check(effect_v != "", "卡%d[%s] 效果有值（%s）" % [idx, kind, effect_v.left(24)])
	_check(left_v != "", "卡%d[%s] 剩余次数有值（%s）" % [idx, kind, left_v])
	if kind == "active":
		_check(left_v.contains("次"), "卡%d[active] 剩余次数写成使用次数（%s）" % [idx, left_v])
	else:
		_check(left_v.contains("常驻") or left_v.contains("不限"),
			"卡%d[%s] 非消耗品写明常驻/不限（%s）" % [idx, kind, left_v])

	_check(card.focus_mode != Control.FOCUS_NONE, "卡%d[%s] 键盘焦点可达" % [idx, kind])
	var fb := card.get_theme_stylebox("focus")
	var fb_ok := fb is StyleBoxFlat and (fb as StyleBoxFlat).border_width_top > 0
	_check(fb_ok, "卡%d[%s] 焦点态有可见描边" % [idx, kind])


func _audit_read_only(cards: Array) -> void:
	var gold0 := int(_duel.gold)
	var offers0: Array = _duel.state.shop_offers.duplicate(true)
	var inv0: Array = _duel.run_weapon_inventory.duplicate()
	var sel0: Array = _duel.selected_loadout.duplicate()
	for c in cards:
		var card := c as Button
		if card == null:
			continue
		card.grab_focus()
		card.mouse_entered.emit()
	await _frames(3)
	_check(int(_duel.gold) == gold0, "hover/聚焦不改变金币（%d）" % _duel.gold)
	_check(str(_duel.state.shop_offers) == str(offers0), "hover/聚焦不改变货架内容")
	_check(_duel.run_weapon_inventory == inv0, "hover/聚焦不改变本局武器仓库")
	_check(_duel.selected_loadout == sel0, "hover/聚焦不改变已装备武器")
	for c in cards:
		(c as Button).mouse_exited.emit()


func _field(text: String, label: String) -> String:
	for line in text.split("\n"):
		if line.begins_with(label):
			return line.substr(label.length()).strip_edges()
	return ""


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if ok:
		print("PASS  ", what)
	else:
		_fails += 1
		print("FAIL  ", what)
