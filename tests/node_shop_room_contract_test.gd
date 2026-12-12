extends Node

# ============================================================================
# 商店房型契约（九节点骨架，2026-12-12）
#
# D1：幕间选中商店 → start_room_data 的 shop 分支即开商店屏 → 离开推进到节点 6（方向战卡）；
#    绝不进入战斗建池 / 敌人逻辑；货架取候选生成时冻结的 offers，不重掷。
# D2：常驻商店按钮 / 信号 / 文本入口已删除（商店只经节点）。
# E7：商店只经节点进入；离开后正常推进；无战斗分支；重复离开不二次推进。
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


func _run() -> void:
	await _boot()
	if _duel.run_nodes == null:
		_check(false, "D 前置：节点状态机存在")
		return
	_check(_duel.hud.get_node_or_null("Margin/Content/TopBar/ShopBtn") == null,
		"D2 常驻商店按钮节点已删除")
	_check(not _duel.hud.has_method("set_shop_button_text"), "D2 商店按钮文本入口已删除")
	_check(not _duel.hud.has_signal("shop_requested"), "D2 shop_requested 信号已删除")

	# 构造「幕间已选定商店」的节点，带候选生成时冻结的 offers。
	var rn = RUN_NODES.new(_duel)
	rn.begin_act(1)
	var shop = rn._shop_candidate()
	_check(not shop.is_empty(), "D1 商店候选可生成")
	var frozen_offers: Array = (shop.get("frozen", {}) as Dictionary).get("offers", [])
	_check(not frozen_offers.is_empty(), "D1 商店候选冻结了货架（%d 格）" % frozen_offers.size())
	rn.index = RUN_NODES.INTERLUDE_NODE
	var nd: Dictionary = rn.current_node()
	nd["candidates"] = [shop]
	nd["chosen"] = 0
	nd["frozen"] = true
	_duel.run_nodes = rn
	_duel.ROOMS.clear()
	_duel.room_index = -1
	_duel.current_room = null
	_duel.current_act = 1
	_duel._chapter_pending_next_idx = -1
	_duel.enemy_name = ""
	var hp_max_before: int = int(_duel.enemy_hp_max)
	_duel._node_enter_current()
	await _frames(3)

	# ---- E7：进入商店房 = 开货架，不是战斗 ----
	_check(String(_duel.current_room.kind) == "shop", "E7 进入的是商店房（%s）" % _duel.current_room.kind)
	_check(_duel.hud.shop_screen_is_open(), "E7 进入商店房即打开商店屏")
	_check(_duel.enemy_name == "", "E7 商店房不走战斗建池（敌人名为空）")
	_check(int(_duel.enemy_hp_max) == hp_max_before, "E7 商店房不改敌人强度字段")
	_check(_duel.in_interroom, "E7 商店房属于非战斗节点")
	_check(int(_duel.ROOMS.size()) == 1, "E7 商店房只追加一间房")
	_check(not _duel.hud.interroom_next_btn.visible, "D2 商店房内不暴露下一房按钮（先离开商店）")
	_check(int(_duel.run_nodes.index) == RUN_NODES.INTERLUDE_NODE, "D1 进店时仍未推进节点")
	_check(RUN_SAVE.has_save(), "B4 进入商店房前已自动存档")

	# ---- 冻结货架：进入不重掷（路径与候选一致）----
	var shelf: Array = _duel._shop_system.shop_offers
	_check(shelf.size() == frozen_offers.size(), "D1 货架格数取自冻结候选（%d/%d）" % [shelf.size(), frozen_offers.size()])
	for i in mini(shelf.size(), frozen_offers.size()):
		_check(String((shelf[i] as Dictionary).get("path", "")) == String((frozen_offers[i] as Dictionary).get("path", "")),
			"D1 货架第 %d 格与冻结候选一致" % i)
		_check(String((shelf[i] as Dictionary).get("tier", "")) == String((frozen_offers[i] as Dictionary).get("quality", "")),
			"D1 货架第 %d 格品质与冻结候选一致" % i)

	# ---- 离开（走真实信号）→ 推进到节点 6，不进商店重复结算 ----
	_duel.hud.shop_leave_requested.emit()
	await _frames(3)
	_check(not _duel.hud.shop_screen_is_open(), "E7 离开后商店屏关闭")
	_check(int(_duel.run_nodes.index) == RUN_NODES.REWARD_BATTLE_NODES[2],
		"E7 离开商店推进到节点 6（%d）" % int(_duel.run_nodes.index))
	_check(int(_duel.ROOMS.size()) == 1, "E7 离开商店推进到节点 6 方向卡（尚未建战斗房，%d）" % int(_duel.ROOMS.size()))
	_check(_duel.hud.node_fork_visible(), "E7 节点 6 弹出两方向卡")
	var rb_cands: Array = _duel.node_pending_candidates()
	_check(rb_cands.size() == 2, "E7 节点 6 两方向候选（%d）" % rb_cands.size())
	_duel.node_choose(0)
	await _frames(3)
	_check(int(_duel.ROOMS.size()) == 2, "E7 选定方向后生成节点 6 普通战房（%d）" % int(_duel.ROOMS.size()))
	_check(String(_duel.current_room.kind) == "normal", "E7 选定方向进入节点 6 普通战")
	_check(_duel.enemy_name != "", "E7 节点 6 正常进入战斗建池")
	# 再触发一次离开：幂等，不重复推进。
	var idx_after: int = int(_duel.run_nodes.index)
	var rooms_after: int = int(_duel.ROOMS.size())
	_duel._linear_shop_leave()
	await _frames(2)
	_check(int(_duel.run_nodes.index) == idx_after, "D1 重复离开不会二次推进")
	_check(int(_duel.ROOMS.size()) == rooms_after, "D1 重复离开不会新增房间")
