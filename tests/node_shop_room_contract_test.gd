extends Node

# 特殊房商店契约（2026-12-27）：商店只能由特殊房转轮进入；货架/目录价冻结；
# 保留买入/替换/卖出（50% 或 3 金）与付费刷新（4/6/8 递增、上限 3、武器冻结、迷宫回声免费刷新）；
# 未购买直接离开也完成本次特殊房并推进节点；不触发战斗 Draft/清房金/熟练。

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")
const RUN_NODES = preload("res://scripts/systems/run_nodes.gd")
const ROUTE_REEL = preload("res://scripts/systems/route_reel.gd")
const SEED := 20261212

var _checks := 0
var _fails := 0
var _duel = null


func _ready() -> void:
	await _run()
	print("NODESHOP|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	RUN_SAVE.clear_save()
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("NODESHOP|FAIL|" + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


# 用独立 RouteReel 克隆执行 spin → advance → stop 搜索目标 special_kind，再写回当前转轮（不耗 RNG）。
func _land_special(sk_target: String) -> bool:
	var rn = _duel.run_nodes
	rn.prepare_current()
	var orig: Dictionary = rn.route_reel.to_dict()
	var rstate0: int = rn._rng_route.state
	for k in 400:
		var probe = ROUTE_REEL.new()
		probe.setup(orig.get("route_kind", "special"), orig.get("cells", []), float(orig.get("initial_phase", 0.0)), String(orig.get("preset", "control")))
		probe.spin()
		probe.advance(0.36 + float(k) * 0.011)
		if not probe.can_stop():
			continue
		probe.stop()
		if String(probe.chosen.get("special_kind", "")) == sk_target:
			rn.route_reel.restore(probe.to_dict())
			rn.commit_reel_result()
			_check(rn._rng_route.state == rstate0, "S 停轮落地过程不消费路线 RNG")
			_duel._on_route_reel_settled()
			return true
	return false


func _run() -> void:
	RUN_SAVE.clear_save()
	seed(SEED)
	_duel = (load(DUEL_SCENE) as PackedScene).instantiate()
	add_child(_duel)
	await _frames(3)
	_duel.demo_config.enabled = false
	_duel.demo_config.act_only = false
	_duel.forced_run_seed = SEED
	_duel.node_mode_override = true
	_duel._confirm_loadout()
	await _frames(3)
	_duel.reel_system._timer.stop()
	if _duel._chapter_intro != null and _duel._chapter_intro.visible:
		_duel._chapter_intro.auto_continue("power")
		await _frames(3)

	# 直接跳到节点 3（特殊房 A）并通过转轮停中 shop
	_duel.hud.hide_node_fork()
	_duel.hud.hide_route_reel()
	_duel.run_nodes.index = 3
	_duel.run_nodes.route_reel = null
	_duel.ROOMS.clear()
	_duel.room_index = -1
	_duel.current_room = null
	_duel._node_present_current()
	await _frames(2)
	_check(_duel.run_nodes.route_reel != null and _duel.run_nodes.reel_requires_spin(), "S 特殊房 A 需要实际转轮")
	_check(_land_special("shop"), "S 通过 spin→advance→stop 停中商店")
	await _frames(3)
	var shop = _duel._shop_system
	_check(String(_duel.current_room.kind) == "shop" and _duel.hud.shop_screen_is_open(),
		"S 停中商店后进入商店货架界面")
	_check(_duel.run_nodes.entered_specials.has("shop") and _duel.run_nodes.index == 3,
		"S 商店在本幕 entered_specials 中，节点号仍为 3（离开才推进）")
	_check(_duel.hud.get_node_or_null("Margin/Content/TopBar/ShopBtn") == null and not _duel.hud.has_signal("shop_requested"),
		"S 歇页常驻商店按钮与信号已删除（商店唯一入口为特殊房转轮）")
	_check(shop.shop_offers.size() == 4, "S 货架 4 格（%d）" % shop.shop_offers.size())
	var frozen_offers: Array = _duel.current_room.gimmick_params.get("offers", [])
	var price_ok := true
	for i in mini(shop.shop_offers.size(), frozen_offers.size()):
		if int(shop.shop_offers[i].get("price", 0)) != int(frozen_offers[i].get("price", 0)):
			price_ok = false
	_check(price_ok, "S 进店货架价格沿用冻结锁定目录价")

	# 已持有物品不可重复买（中途已获同件不刷新货架）
	_duel.gold = 200
	var dup_target := {}
	for o in shop.shop_offers:
		if String(o.get("kind", "")) in ["weapon", "passive", "skill"] and String(o.get("path", "")) != "":
			dup_target = o
			break
	if not dup_target.is_empty():
		var k0 := String(dup_target["kind"])
		var p0 := String(dup_target["path"])
		if k0 == "passive": _duel.selected_charms.append(p0)
		elif k0 == "skill": _duel.selected_skills.append(p0)
		elif k0 == "weapon": _duel.selected_loadout.append(p0)
		var g_before: int = _duel.gold
		_duel._on_shop_buy_pressed(dup_target)
		_check(_duel.gold == g_before and not bool(dup_target.get("sold", false)),
			"S is_held_this_run：中途已获同件物品拒绝购买且不刷新货架")

	# 付费刷新：4/6/8 递增、上限 3 次、武器格冻结
	var weapons_before: Array = []
	for o in shop.shop_offers:
		if String(o.get("kind", "")) == "weapon":
			weapons_before.append({"path": o["path"], "price": o["price"], "sold": o.get("sold", false)})
	# 将货架中非武器格准备干净 sold 状态以便观察刷新
	shop.reroll_used = 0
	_duel.gold = 200
	var prices: Array = []
	for i in 3:
		prices.append(shop.reroll_price())
		_duel._on_shop_reroll_pressed()
	_check(prices == [4, 6, 8] and not shop.can_reroll() and int(shop.reroll_used) == 3,
		"S 付费刷新 4/6/8 递增且上限 3 次（%s）" % str(prices))
	var weapons_after: Array = []
	for o in shop.shop_offers:
		if String(o.get("kind", "")) == "weapon":
			weapons_after.append({"path": o["path"], "price": o["price"], "sold": o.get("sold", false)})
	_check(JSON.stringify(weapons_before) == JSON.stringify(weapons_after), "S 刷新时武器格对象与价格冻结")

	# 迷宫回声免费刷新照常生效
	_duel.charm_free_reroll = 1
	shop.reroll_used = 0
	_check(shop.reroll_price() == 0 and shop.can_reroll(), "S 迷宫回声前 1 次免费刷新价格 0")
	_duel.charm_free_reroll = 0
	shop.reroll_used = 0

	# 卖出：免费品 3 金 / 有购入价 50%
	_check(shop.sell_price("passive", "res://nonexistent_paid_marker") == 3, "S 无购入价物品卖出固定 3 金")
	shop.paid_price["test_charm_x"] = 20
	_check(shop.sell_price("passive", "test_charm_x") == 10, "S 有购入价 20 卖出返还 10（50%）")

	# 不触发战斗 Draft / 清房金 / 熟练：battles_fought 不变
	var bf0: int = int(_duel.battles_fought)
	# 未购买直接离开 → 推进到节点 4 且标记 shop 本幕已进
	_duel._linear_shop_leave()
	await _frames(3)
	_check(int(_duel.run_nodes.index) == 4 and not _duel.hud.shop_screen_is_open()
		and _duel.run_nodes.entered_specials.has("shop") and int(_duel.battles_fought) == bf0,
		"S 直接离开商店也完成特殊房并推进到节点 4（不推进/不触发战斗结算）")

	# 推进到节点 6 验证特殊 B 排除 shop
	_duel.run_nodes.index = 6
	_duel.run_nodes.route_reel = null
	_duel.run_nodes.entered_specials = ["shop"]
	_duel._node_present_current()
	await _frames(2)
	var has_shop_cell := false
	for c in _duel.run_nodes.route_reel.cells:
		if String((c as Dictionary).get("special_kind", "")) == "shop":
			has_shop_cell = true
	_check(not has_shop_cell and _duel.run_nodes.route_reel.cells.size() == 6,
		"S 节点 6 特殊房 B 条带排除本幕已进商店（6 格）")
