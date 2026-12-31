extends Control
class_name ShopScreen

# shop_screen — 商店（购入 / 卖出 / 升级三页签）覆盖层（P3b-2 抽独立场景）
# 静态骨架由 shop_screen.tscn 提供；本脚本负责显隐 / 填数据 / 切页签 / 发信号。
# 卡片构造复用 HUD 的 _make_shop_card / _make_sell_card / _make_upgrade_card。

var controller
var hud: BattleHud
const DRAWER_W := 420          # 抽屉宽度（右侧 docked）
var _open := false             # 抽屉是否处于展开态（供外部 toggle 判断）
var _tween: Tween = null       # 当前滑入/滑出补间（新旧互斥，避免旧 hide 回调关掉刚展开的抽屉）
var _pending_offer: Dictionary = {}   # 待替换购买的武器货品（2026-08-07）

@onready var bg = $Bg
@onready var title_label = $Margin/Content/TitleLabel
@onready var gold_label = $Margin/Content/GoldLabel
@onready var buy_panel = $Margin/Content/BuyPanel
@onready var sell_panel = $Margin/Content/SellPanel
@onready var shop_grid = $Margin/Content/BuyPanel/ShopScroll/ShopGrid
@onready var weapon_list = $Margin/Content/SellPanel/SellScroll/SellBox/WeaponList
@onready var skill_list = $Margin/Content/SellPanel/SellScroll/SellBox/SkillList
@onready var charm_list = $Margin/Content/SellPanel/SellScroll/SellBox/CharmList
@onready var consum_list = $Margin/Content/SellPanel/SellScroll/SellBox/ConsumList
@onready var shop_tab_buy_btn = $Margin/Content/TabBar/BuyTab
@onready var shop_tab_sell_btn = $Margin/Content/TabBar/SellTab
@onready var reroll_btn = $Margin/Content/Bot/RerollBtn
@onready var leave_btn = $Margin/Content/Bot/LeaveBtn

func configure(ctrl, h: BattleHud) -> void:
	controller = ctrl
	hud = h
	bg.color = Palette.BG_REWARD
	title_label.text = "🛒 商店"
	# 两页签（T28：升级页已迁出为 BOSS 战后的训练房）
	shop_tab_buy_btn.connect("pressed", show_tab.bind("buy"))
	shop_tab_sell_btn.connect("pressed", show_tab.bind("sell"))
	reroll_btn.connect("pressed", hud.shop_reroll_requested.emit)
	leave_btn.connect("pressed", hud.shop_leave_requested.emit)
	hud.shop_card_pressed.connect(_on_shop_card_pressed)
	show_tab("buy")


# 商店卡片点击：武器且已带满 2 把 → 弹替换面板（换装，battle_hud 通用弹层）；否则正常购买
# I7 GAP1：技能槽满时同样弹替换面板（先选卸下哪个技能，再走替换购买）。
func _on_shop_card_pressed(offer: Dictionary) -> void:
	if bool(offer.get("sold", false)):
		hud._log("%s 已售出" % String(offer.get("name", "")))
		return
	var kind := String(offer.get("kind", ""))
	if kind == "weapon" and controller._loadout_system.sel_arr("weapon").size() >= 2:
		# G2-01：买不起就不弹替换层，避免“选完旧武器才被告知金币不足”。
		var price: int = int(offer.get("price", 0))
		if controller.gold < price:
			hud._log("金币不足（需 %d）" % price)
			return
		_pending_offer = offer
		# G0-02：统一走 _weapon_info（含锋铸后的真实攻击 / R 等级 / 铭印）
		var info: String = controller._weapon_info(String(offer.get("path", "")))
		hud.request_weapon_replace("替换武器", info, func(old_path: String):
			hud.buy_replace_requested.emit(_pending_offer, old_path), String(offer.get("path", "")))
		return
	if kind == "skill" and controller._shop_system.skill_slots_full():
		var price: int = int(offer.get("price", 0))
		if controller.gold < price:
			hud._log("金币不足（需 %d）" % price)
			return
		controller._shop_system.decorate_offer(offer)
		_pending_offer = offer
		var sd: SkillData = load(String(offer.get("path", "")))
		var info := "%s" % String(offer.get("name", ""))
		if sd != null and sd.description != "":
			info += "：" + sd.description
		hud.request_skill_replace("替换技能", info, offer.get("replace_target", []),
			func(old_path: String): hud.buy_replace_requested.emit(_pending_offer, old_path))
		return
	if kind == "passive" and controller._shop_system.charm_slots_full():
		var price: int = int(offer.get("price", 0))
		if controller.gold < price:
			hud._log("金币不足（需 %d）" % price)
			return
		_pending_offer = offer
		var np := String(offer.get("path", ""))
		var info: String = controller._charm_info(np)
		var cands: Array = []
		for cp in controller.selected_charms:
			var sp := String(cp)
			var cd = load(sp)
			cands.append({
				"path": sp,
				"name": String(cd.item_name) if cd != null else sp.get_file().get_basename(),
				"desc": String(cd.description) if cd != null else "",
			})
		hud.request_charm_replace("替换护符", info, cands,
			func(old_path: String): hud.buy_replace_requested.emit(_pending_offer, old_path))
		return
	if kind == "active" and controller._shop_system.consumable_slots_full():
		var price: int = int(offer.get("price", 0))
		if controller.gold < price:
			hud._log("金币不足（需 %d）" % price)
			return
		_pending_offer = offer
		var np_a := String(offer.get("path", ""))
		hud.request_consumable_replace("替换腰带道具", controller._consumable_item_info(np_a),
			controller._consumable_replace_cands(),
			func(old_uid: String): hud.buy_replace_requested.emit(_pending_offer, old_uid))
		return
	hud.buy_requested.emit(offer)

func show_screen() -> void:
	# 货架由 controller 在进入房间歇态时生成一次（_enter_interroom → _roll_shop），
	# 本屏只渲染——反复开关商店不刷新货架（防「买完再开刷货架」）
	refresh()
	visible = true
	_open = true
	# 从右缘滑入：收起态 offset_left=0（零宽），展开到 -DRAWER_W
	if _tween != null and _tween.is_valid():
		_tween.kill()
	offset_left = 0.0
	_tween = create_tween()
	_tween.tween_property(self, "offset_left", -DRAWER_W, 0.22).set_ease(Tween.EASE_OUT)


func is_shown() -> bool:
	return _open


func refresh() -> void:
	gold_label.text = "金币: %d" % controller.state.gold
	_refresh_reroll_btn()
	controller._shop_system.decorate_offers()   # 技能槽满 → 候选带需要替换的目标
	for c in shop_grid.get_children():
		shop_grid.remove_child(c)
		c.queue_free()
	for offer in controller.state.shop_offers:
		var card: Button = hud._make_shop_card(offer)
		_apply_card_accessibility(card, offer)
		shop_grid.add_child(card)
	_refresh_shop_sell()


# 商店卡悬停信息窗（T4.2 窄做）：四要素固定标签，便于契约测试逐项断言。
# 卡片原有的图标/价格/状态行不动，只补 tooltip 与键盘焦点可达。
func _apply_card_accessibility(card: Button, offer: Dictionary) -> void:
	var kind := String(offer.get("kind", ""))
	var res: Resource = load(String(offer.get("path", "")))
	var trigger: String = {
		"weapon": "装备后进入转轮池，按符号结算",
		"skill": "装备后进入转轮池，按符号结算",
		"passive": "佩戴后整局被动生效",
		"active": "战斗中主动使用，消耗次数",
	}.get(kind, "战斗中主动使用")
	var left := "不限（常驻）"
	if res is ItemData and String((res as ItemData).category) == "active":
		left = "%d 次/房" % int((res as ItemData).charges)
	card.tooltip_text = "名称：%s\n触发条件：%s\n效果：%s\n剩余次数：%s" % [
		String(offer.get("name", "")), trigger, ItemTooltip.for_resource(res, kind), left]
	card.focus_mode = Control.FOCUS_ALL
	# 焦点态可见反馈：金色 2px 描边（不新增版式，只覆盖 focus stylebox）。
	var fb := StyleBoxFlat.new()
	fb.bg_color = Color(0, 0, 0, 0)
	fb.border_color = Palette.ACCENT_GOLD
	fb.set_border_width_all(2)
	card.add_theme_stylebox_override("focus", fb)

# 刷新按钮：价格/上限统一走 ShopSystem 查询（免费重转·迷宫回声信物在此生效），达限置灰
func _refresh_reroll_btn() -> void:
	if reroll_btn == null:
		return
	if not controller._shop_system.can_reroll():
		reroll_btn.text = "刷新已达上限"
		reroll_btn.disabled = true
		return
	var price: int = controller._shop_system.reroll_price()
	reroll_btn.text = "🔄 刷新货架（%d 金）" % price
	reroll_btn.disabled = controller.state.gold < price

func _refresh_shop_sell() -> void:
	_sell_fill(weapon_list, "weapon")
	_sell_fill(skill_list, "skill")
	_sell_fill(charm_list, "passive")
	_sell_fill(consum_list, "active")

func _sell_fill(list: VBoxContainer, kind: String) -> void:
	for c in list.get_children():
		if c is Label:        # 保留列标题
			continue
		list.remove_child(c)
		c.queue_free()
	if kind == "active":
		for slot in controller.state.consumable_slots:
			var name = hud._source_tag(kind) + controller._shop_name(slot["path"], kind)
			var refund = controller._sell_price(kind, slot["uid"])
			var sub = "卖出 +%d 金" % refund
			list.add_child(hud._make_sell_card(name, sub, false, hud.sell_requested.emit.bind(slot["uid"], kind), load(slot["path"])))
		return
	var owned = controller._loadout_system.sel_arr(kind)
	for path in owned:
		var name = hud._source_tag(kind) + controller._shop_name(path, kind)
		var refund = controller._sell_price(kind, path)
		var last = (kind == "weapon" and owned.size() <= controller.state.LOADOUT_MIN)
		var sub: String
		if last:
			# 两行写死：宽 97 的四列里「最后一把 · 不可卖」会折成 3 行顶出卡片
			sub = "最后一把\n不可卖"
		else:
			sub = "卖出 +%d 金" % refund
		list.add_child(hud._make_sell_card(name, sub, last, hud.sell_requested.emit.bind(path, kind), load(path)))

func show_tab(tab: String) -> void:
	if buy_panel == null:
		return
	buy_panel.visible = (tab == "buy")
	sell_panel.visible = (tab == "sell")
	var active = Palette.ACCENT_GOLD
	var idle = Palette.MUTED
	if shop_tab_buy_btn != null:
		shop_tab_buy_btn.add_theme_color_override("font_color", active if tab == "buy" else idle)
	if shop_tab_sell_btn != null:
		shop_tab_sell_btn.add_theme_color_override("font_color", active if tab == "sell" else idle)

func hide_screen() -> void:
	if not visible:
		return
	_open = false
	# 滑回右缘后隐藏
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(self, "offset_left", 0.0, 0.18).set_ease(Tween.EASE_IN)
	_tween.tween_callback(func(): visible = false)
