extends Node

# ============================================================================
# 节点模式常驻商店契约（2026-12-12 组合 A）
#
# D 常驻入口：歇页「商店」按钮存在；战斗/覆盖层中不可用；打开/离开不推进；
#   ESC 只关商店；购买/重抽只改金币与货架，不结算战斗。
# S 库存：本幕开始库存 1；精英 1 结算后库存 2（每幕各一次）；打开/关闭/读档不重掷；
#   重抽次数按库存重置；售罄仍可打开，不自动补货；下一幕重新库存 1。
# N 节点 5：只含 event/chest（2/1/0），不再有 shop 卡；旧 shop 房分支仅留给 legacy。
#
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/node_shop_room_contract_test.tscn
# 隔离 APPDATA 运行。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")
const RUN_NODES = preload("res://scripts/systems/run_nodes.gd")
const SEED := 20261210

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


func _boot() -> void:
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
	_duel._chapter_intro.auto_continue("power")
	await _frames(3)


func _paths() -> Array:
	var out: Array = []
	for o in _duel._shop_system.shop_offers:
		out.append(String((o as Dictionary).get("path", "")))
	return out


func _kill_and_skip() -> void:
	_duel.enemy_hp = 0
	_duel.game_state = DuelController.FlowState.PLAYING
	await _duel.turn_flow._settle_kill_async("NODESHOP 测试强制击杀")
	await _frames(3)
	if _duel.hud.reward_screen.visible:
		_check(not _duel.hud.node_shop_btn.visible, "D 战斗奖励覆盖层期间入口隐藏")
	_duel._on_reward_skip_pressed()
	await _frames(4)


func _key(code: int) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	return e


func _run() -> void:
	await _boot()
	if _duel.run_nodes == null:
		_check(false, "D 前置：节点状态机存在")
		return
	var shop = _duel._shop_system
	var hud = _duel.hud

	# ---- D：常驻入口 ----
	_check(hud.get_node_or_null("Margin/Content/TopBar/ShopBtn") != null, "D 常驻商店按钮存在")
	_check(hud.has_signal("shop_requested"), "D shop_requested 信号存在")
	_check(shop.node_stock_act == 1 and shop.node_stock_gen == 1, "S 本幕开始库存 1")
	var offers0 := _paths()
	_check(not offers0.is_empty(), "S 库存 1 有货（%d 格）" % offers0.size())
	_check(shop.reroll_used == 0, "S 库存 1 重抽次数从 0 起")
	_check(not hud.node_shop_btn.visible, "D 节点 1 固定战斗时不显示商店入口")

	# 节点 1 战后 → 节点 2 岔路卡（歇页）→ 商店入口可见
	await _kill_and_skip()
	_check(int(_duel.run_nodes.index) == 2, "D 节点 1 战后推进到节点 2（%d）" % int(_duel.run_nodes.index))
	_check(hud.node_fork_visible(), "D 节点 2 岔路卡可见")
	_check(hud.node_shop_btn.visible, "D 歇页常驻商店入口可见")

	# 事件/宝箱覆盖层：入口收起，且信号直发也不开店
	hud._ensure_special_dialog()
	hud._special_dialog.visible = true
	_duel._refresh_interroom_entry()
	_check(not hud.node_shop_btn.visible, "D 事件/宝箱覆盖层期间入口隐藏")
	hud.shop_requested.emit()
	await _frames(2)
	_check(not hud.shop_screen_is_open(), "D 覆盖层期间不打开商店")
	hud._special_dialog.visible = false
	_duel._refresh_interroom_entry()
	_check(hud.node_shop_btn.visible, "D 覆盖层关闭后入口恢复")

	# 打开：不推进、不重掷
	var idx0: int = int(_duel.run_nodes.index)
	var rooms0: int = int(_duel.ROOMS.size())
	hud.shop_requested.emit()
	await _frames(2)
	_check(hud.shop_screen_is_open(), "D 点击入口打开商店屏")
	_check(not hud.node_shop_btn.visible, "D 商店打开时收起歇页入口")
	_check(int(_duel.run_nodes.index) == idx0 and int(_duel.ROOMS.size()) == rooms0,
		"D 打开商店不推进节点/不建房间")
	_check(_paths() == offers0, "S 打开商店不重掷库存")
	_check(not hud.node_fork_visible(), "D 商店打开时岔路卡收起")

	# 购买：只扣金/加物，不结算战斗
	_duel.gold = 999
	var bought := false
	var mast0: Dictionary = _duel.mastery.mastery.duplicate(true)
	var used0: Array = _duel.run_nodes.used_normals.duplicate()
	var seen0: Array = _duel.run_nodes.event_seen_ids()
	var gs0: int = int(_duel.game_state)
	var php0: int = int(_duel.player_hp)
	for o in shop.shop_offers:
		if bool((o as Dictionary).get("sold", false)):
			continue
		var g0: int = int(_duel.gold)
		_duel._on_shop_buy_pressed(o)
		await _frames(2)
		if bool((o as Dictionary).get("sold", false)):
			bought = true
			_check(int(_duel.gold) < g0, "D 购买只扣金币（%d→%d）" % [g0, int(_duel.gold)])
			break
	_check(bought, "D 至少可购买一件货品")
	_check(int(_duel.game_state) == gs0 and int(_duel.player_hp) == php0,
		"D 购买不结算战斗、不改血量")
	_check(_duel.mastery.mastery == mast0, "D 购买不触发武器精通")
	_check(_duel.run_nodes.used_normals == used0 and _duel.run_nodes.event_seen_ids() == seen0,
		"D 购买不消耗 Draft/事件配额")
	_check(int(_duel.run_nodes.index) == idx0 and int(_duel.ROOMS.size()) == rooms0,
		"D 购买不推进节点/不建战斗房")
	var sold_path := ""
	for o in shop.shop_offers:
		if bool((o as Dictionary).get("sold", false)):
			sold_path = String((o as Dictionary).get("path", ""))
			break
	_check(sold_path != "", "D 购买后标记 sold（%s）" % sold_path)

	# 离开：回歇页，不推进；再开 sold 保留
	hud.shop_leave_requested.emit()
	await _frames(2)
	_check(not hud.shop_screen_is_open(), "D 离开关闭商店屏")
	_check(int(_duel.run_nodes.index) == idx0 and int(_duel.ROOMS.size()) == rooms0,
		"D 离开商店不推进节点")
	_check(hud.node_fork_visible(), "D 离开后岔路卡恢复")
	hud.shop_requested.emit()
	await _frames(2)
	var sold_after := false
	for o in shop.shop_offers:
		if String((o as Dictionary).get("path", "")) == sold_path and bool((o as Dictionary).get("sold", false)):
			sold_after = true
			break
	_check(sold_after, "S 重新打开仍保留 sold")
	_check(not hud.node_fork_visible(), "D 重新打开不显示岔路卡")

	# 重抽：按库存计数，关闭/重开不重掷
	_duel.gold = 999
	var ru0: int = int(shop.reroll_used)
	hud.shop_reroll_requested.emit()
	await _frames(2)
	_check(int(shop.reroll_used) == ru0 + 1, "S 重抽计数 +1（%d）" % int(shop.reroll_used))
	var after_reroll := _paths()
	hud.shop_leave_requested.emit()
	await _frames(2)
	hud.shop_requested.emit()
	await _frames(2)
	_check(_paths() == after_reroll, "S 关闭/重开不再重掷")
	# 付费规则沿用既有：递增价扣金、到上限后不可再刷
	var max_total: int = int(shop.SHOP_CONFIG.reroll_max) + int(shop.free_reroll_count())
	while int(shop.reroll_used) < max_total:
		_duel.gold = 999
		var price: int = int(shop.reroll_price())
		var gg: int = int(_duel.gold)
		hud.shop_reroll_requested.emit()
		await _frames(1)
		_check(int(_duel.gold) == gg - price and int(shop.reroll_used) <= max_total,
			"S 重抽按递增价扣金（-%d）" % price)
	_check(not shop.can_reroll(), "S 重抽到上限（%d）后不可再刷" % max_total)
	_duel.gold = 999
	var ru_max: int = int(shop.reroll_used)
	hud.shop_reroll_requested.emit()
	await _frames(1)
	_check(int(shop.reroll_used) == ru_max and int(_duel.gold) == 999,
		"S 上限后重抽不扣金、不增次")
	hud.shop_leave_requested.emit()
	await _frames(2)

	# 售罄：仍可打开，不自动补货
	for o in shop.shop_offers:
		(o as Dictionary)["sold"] = true
	_check(shop.node_stock_sold_out(), "S 全 sold 判定售罄")
	hud.shop_requested.emit()
	await _frames(2)
	_check(hud.shop_screen_is_open(), "S 售罄后入口仍可打开")
	hud.shop_leave_requested.emit()
	await _frames(2)

	# ESC：只关商店，不推进
	hud.shop_requested.emit()
	await _frames(2)
	hud._unhandled_input(_key(KEY_ESCAPE))
	await _frames(2)
	_check(not hud.shop_screen_is_open(), "D ESC 关闭商店")
	_check(int(_duel.run_nodes.index) == idx0 and int(_duel.ROOMS.size()) == rooms0,
		"D ESC 不推进节点")

	# 存档：库存/售罄/重抽逐字段恢复
	_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)), "S 库存存档成功")
	var gen_before: int = int(shop.node_stock_gen)
	var ru_before: int = int(shop.reroll_used)
	var paths_before := _paths()
	_check(RUN_SAVE.load_run(_duel), "S 库存读档成功")
	await _frames(3)
	shop = _duel._shop_system
	_check(int(shop.node_stock_gen) == gen_before and int(shop.reroll_used) == ru_before,
		"S 读档恢复库存代数/重抽次数（%d/%d）" % [int(shop.node_stock_gen), int(shop.reroll_used)])
	_check(_paths() == paths_before, "S 读档恢复同一货架（不重掷）")
	var all_sold := true
	for o in shop.shop_offers:
		if not bool((o as Dictionary).get("sold", false)):
			all_sold = false
	_check(all_sold, "S 读档保留售罄状态")

	# v2 旧档缺少 node_shop：按幕/节点重建一次，重抽归零，并写回字段（不抬版本）
	var f := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.READ)
	var old_raw: Dictionary = JSON.parse_string(f.get_as_text())
	f.close()
	old_raw.erase("node_shop")
	f = FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(old_raw))
	f.close()
	_check(RUN_SAVE.load_run(_duel), "S 无 node_shop 的 v2 旧档可读")
	await _frames(3)
	shop = _duel._shop_system
	_check(int(shop.node_stock_act) == int(_duel.run_nodes.act) and int(shop.node_stock_gen) == 1,
		"S 旧档按节点位置重建库存 1（act=%d gen=%d）" % [int(shop.node_stock_act), int(shop.node_stock_gen)])
	_check(int(shop.reroll_used) == 0 and not shop.shop_offers.is_empty(),
		"S 旧档重建后重抽归零且有货")
	_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)), "S 旧档重建后可写回")
	var f2 := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.READ)
	var new_raw := f2.get_as_text()
	f2.close()
	_check(new_raw.contains("\"node_shop\"") and new_raw.contains("\"save_version\": 2"),
		"S 写回带 node_shop 且版本仍为 2")

	# 精英 1 后刷新库存 2；重复调用不重掷
	var paths_v1 := _paths()
	shop.refresh_node_stock_after_elite1(1)
	_check(int(shop.node_stock_gen) == 2 and bool(shop.node_stock_refreshed),
		"S 精英 1 后刷新为库存 2")
	_check(int(shop.reroll_used) == 0, "S 库存 2 重抽次数重置")
	var paths_v2 := _paths()
	shop.refresh_node_stock_after_elite1(1)
	_check(_paths() == paths_v2, "S 库存 2 重复刷新不重掷")
	_check(paths_v2 != paths_v1 or paths_v1.is_empty(), "S 库存 2 是新的货架")

	# 下一幕重新库存 1
	shop.ensure_node_stock(2)
	_check(shop.node_stock_act == 2 and int(shop.node_stock_gen) == 1 and int(shop.reroll_used) == 0,
		"S 下一幕重新库存 1")

	# ---- N：节点 5 只含 event/chest ----
	for act in [1, 2, 3]:
		var rn = RUN_NODES.new(_duel)
		rn.begin_act(act)
		rn.index = RUN_NODES.INTERLUDE_NODE
		rn._generate_current()
		var kinds: Array = []
		for c in rn.candidates():
			kinds.append(String((c as Dictionary).get("kind", "")))
		_check(not kinds.has("shop"), "N 幕 %d 节点 5 不含 shop 卡（%s）" % [act, str(kinds)])
		_check(kinds.size() <= 2, "N 幕 %d 节点 5 最多 2 张卡（%d）" % [act, kinds.size()])
		for k in kinds:
			_check(k == "event" or k == "chest", "N 幕 %d 节点 5 只有 event/chest（%s）" % [act, k])
