extends Node

# ============================================================================
# 体验单（2026-12-11）C 组：歇期三选一 UI 契约
#
# C1 公开卡面：候选 ≤3 自适应；只给类型 + 允许公开的摘要；不泄露精英身份 /
#    元素 / 弱点 / 掉落、宝箱内容、商店货架、事件选项；不出现「下一个节点」提示。
# C2 交互：鼠标点击 / 键盘焦点 + 确认；确认后锁定防重复；取消（ESC）不推进；
#    单候选直接进入、不显示选择界面；强制精英不可取消。
# E6 验收：3/2/1 三种形态 / 强制精英 / 不泄露。
#
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/node_fork_ui_contract_test.tscn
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
	print("NODEFORKUI|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	RUN_SAVE.clear_save()
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("NODEFORKUI|FAIL|" + msg)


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
		_check(false, "C 前置：节点状态机存在")
		return

	# A1：节点 1 是固定普通战（无卡片、直接进房）。先把它推进过去，
	# 让 UI 契约在节点 2 的真实岔路上验证。
	_check(_duel.node_pending_candidates().is_empty(), "A4① 节点 1 无候选（不出卡）")
	_check(_duel.run_nodes.advance(), "A1 节点 1 可直接推进")
	_duel._node_present_current()
	await _frames(3)

	# ---- E6 形态 3：三张卡 ----
	var cands: Array = _duel.node_pending_candidates()
	_check(cands.size() == 3, "E6 常规岔路 3 个候选（%d）" % cands.size())
	_check(_duel.hud.node_fork_visible(), "C1 歇期叉路面板可见")
	_check(_duel.hud._node_fork_cards.size() == cands.size(),
		"C1 卡片数与候选数一致（%d/%d）" % [_duel.hud._node_fork_cards.size(), cands.size()])
	_check(_duel.hud.node_fork_row.get_child_count() == cands.size(), "C1 卡片已挂到歇页行内")

	# ---- ④ 歇页单入口：岔路逐帧只出卡，绝不同帧出现「下一房」 ----
	var both_frames := 0
	var cards_only := true
	for i in 8:
		await get_tree().process_frame
		var fv: bool = _duel.hud.node_fork_visible()
		var bv: bool = _duel.hud.interroom_next_btn.visible
		if fv and bv:
			both_frames += 1
		if not fv or bv:
			cards_only = false
	_check(both_frames == 0, "④ 逐帧无「卡片 + 下一房按钮」同帧（%d 帧）" % both_frames)
	_check(cards_only, "④ 岔路帧只显示候选卡（无按钮）")
	_check(not _duel.hud.interroom_next_btn.visible, "④ 岔路不暴露按钮")

	# ---- C1 公开摘要：只有 index/kind/title/desc，无内部字段与泄露 ----
	var views: Array = _duel.run_nodes.public_candidates()
	_check(views.size() == cands.size(), "C1 公开卡面数量与候选一致")
	var allowed := ["index", "kind", "title", "desc"]
	allowed.sort()
	for v in views:
		var d: Dictionary = v
		var keys: Array = d.keys()
		keys.sort()
		_check(keys == allowed, "C1 卡面字段仅公开四项（%s）" % str(keys))
		var blob: String = JSON.stringify(d)
		_check(not blob.contains("res://"), "C1 卡面不含房资源路径或不泄露内部内容")
		_check(not blob.contains("下一个") and not blob.contains("下一间"),
			"C4 卡面不提示下一个节点（%s）" % blob)
		var k := String(d.get("kind", ""))
		if k == "elite":
			_check(String(d.get("title", "")) == "精英战斗", "C1 精英只写「精英战斗」（%s）" % d.get("title"))
			for r in _duel.ALL_ROOMS:
				if r != null and String(r.kind) == "elite" and String(r.name) != "":
					_check(not String(d.get("desc", "")).contains(String(r.name)),
						"C1 精英卡不泄露身份（%s）" % r.name)
		if k == "chest":
			_check(String(d.get("desc", "")).contains("未知"), "C1 宝箱不写内容")
		if k == "shop":
			_check(not String(d.get("desc", "")).contains("金"), "C1 商店不展示货架")
		if k == "event":
			_check(not String(d.get("desc", "")).contains("选项"), "C1 事件不展示选项")

	# ---- C2 取消（ESC）不推进 ----
	var idx_before: int = int(_duel.run_nodes.index)
	var rooms_before: int = int(_duel.ROOMS.size())
	_check(_duel.hud.open_esc_menu(), "C2 叉路期可打开 ESC 菜单（取消入口）")
	_duel.hud.esc_menu.close()
	await _frames(2)
	_check(int(_duel.run_nodes.index) == idx_before, "C2 取消不推进节点")
	_check(int(_duel.ROOMS.size()) == rooms_before, "C2 取消不生成房间")
	_check(_duel.hud.node_fork_visible(), "C2 取消后仍停留在三选一")

	# ---- C2 键盘焦点 + 确认锁定 ----
	_check(_duel.hud._node_fork_cards.size() > 0
		and (_duel.hud._node_fork_cards[0] as Button).focus_mode == Control.FOCUS_ALL,
		"C2 卡片可获键盘焦点")
	_check(_duel.hud._node_fork_cards[0].has_focus(), "C2 首张卡默认获得焦点")
	var cand_list: Array = _duel.node_pending_candidates()
	# §13 特殊房曝光队列每屏最多放 1 张特殊卡；这里选第一张非特殊卡，
	# 避免打开商店/宝箱/事件弹层挡住后面的固定节点检查。
	var chosen_idx := -1
	for i in cand_list.size():
		var k0 := String((cand_list[i] as Dictionary).get("kind", ""))
		if k0 == "normal" or k0 == "elite":
			chosen_idx = i
			break
	if chosen_idx < 0:
		chosen_idx = 0
	var chosen_kind := String((cand_list[chosen_idx] as Dictionary).get("kind", ""))
	_duel.hud._on_node_fork_card_pressed(chosen_idx)
	await _frames(3)
	_check(not _duel.hud.node_fork_visible(), "C2 确认后卡片收起")
	_check(int(_duel.run_nodes.current_node().get("chosen", -1)) == chosen_idx,
		"C2 确认写入 chosen=%d" % chosen_idx)
	_check(int(_duel.ROOMS.size()) == rooms_before + 1, "C2 确认只生成一间房")
	var n_after: Dictionary = _duel.run_nodes.current_node()
	var rooms_after: int = int(_duel.ROOMS.size())
	# 锁定后重复点击 / 重复确认：不新增房、不换房。
	_duel.hud._on_node_fork_card_pressed(chosen_idx)
	_duel._on_node_choice_confirmed(chosen_idx)
	await _frames(2)
	_check(int(_duel.ROOMS.size()) == rooms_after, "C2 锁定后重复确认不再生成房间")
	_check(int(_duel.run_nodes.current_node().get("chosen", -1)) == int(n_after.get("chosen", -1)),
		"C2 锁定后选择不变")
	_check(not _duel.node_choose(chosen_idx), "C2 已确认节点再次选择被拒")
	_check(String(_duel.current_room.kind) == chosen_kind or chosen_kind == "camp",
		"C2 进入的是选中的房型（%s/%s）" % [_duel.current_room.kind, chosen_kind])

	# ---- E6 形态 2：二张卡（同一展示路径，数量自适应） ----
	_duel.hud.show_node_fork([
		{"index": 0, "kind": "normal", "title": "普通战斗", "desc": "与敌人交战，胜利后获得战利品"},
		{"index": 1, "kind": "event", "title": "事件", "desc": "遭遇未知事件"},
	])
	await _frames(2)
	_check(_duel.hud._node_fork_cards.size() == 2, "E6 二候选展示 2 张卡")
	_check(_duel.hud.node_fork_panel.position.y > 0, "C3 复用歇页区域（非全屏弹窗）")

	# ---- E6 形态 1 + 强制精英不可取消：单候选直接进入，不弹选择界面 ----
	var rn = RUN_NODES.new(_duel)
	rn.begin_act(1)
	rn.index = 7
	var nd: Dictionary = rn.nodes[6]
	nd["frozen"] = false
	nd["candidates"] = []
	nd["chosen"] = -1
	rn.pending = rn.act_elites.duplicate()
	_check(rn.candidates().size() == 1 and String((rn.candidates()[0] as Dictionary).get("kind", "")) == "elite",
		"E6 强制精英叉路只有 1 个候选（精英）")
	_duel.run_nodes = rn
	_duel.ROOMS.clear()
	for i in 6:
		_duel.ROOMS.append(RoomData.new())   # 幕1前 6 个节点已生成（只为节点序号/ria 定位）
	_duel.room_index = 5
	_duel.current_room = _duel.ROOMS[5]
	_duel.current_act = 1
	_duel._chapter_pending_next_idx = -1
	_duel._node_present_current()
	await _frames(3)
	_check(int(rn.current_node().get("chosen", -1)) == 0, "C2 单候选自动选定（不可取消）")
	_check(not _duel.hud.node_fork_visible(), "C2 单候选不显示选择界面")
	_check(String(_duel.current_room.kind) == "elite", "C2 单候选直接进入精英房")
	_check(int(_duel.ROOMS.size()) == 7, "C2 单候选只生成一间房")
	_check(int(_duel.current_room_ria) == DuelController.NODE_RIA_ELITE,
		"B2 幕1节点7 精英 ria=4（%d）" % int(_duel.current_room_ria))

	# ---- ④ 固定节点：只出按钮，文案按类型 ----
	_duel.run_nodes.index = 9   # 营地固定节点
	_duel.in_interroom = true
	_duel.current_room = _duel.run_setup.make_camp_room(1)
	_duel._chapter_pending_next_idx = -1
	_duel.hud.hide_linear_camp()
	_duel.hud.hide_special_room()
	_duel._refresh_interroom_entry()
	await _frames(2)
	_check(_duel.hud.interroom_next_btn.visible, "④ 固定节点（营地后）显示按钮")
	_check(_duel.hud.interroom_next_btn.text == "挑战首领",
		"④ Boss 前按钮文案 = 挑战首领（%s）" % _duel.hud.interroom_next_btn.text)
	_check(not _duel.hud.node_fork_visible(), "④ 固定节点不显示岔路卡片")
	var both_fixed := 0
	for i in 5:
		await get_tree().process_frame
		if _duel.hud.node_fork_visible() and _duel.hud.interroom_next_btn.visible:
			both_fixed += 1
	_check(both_fixed == 0, "④ 固定节点逐帧无「卡片 + 按钮」同帧（%d 帧）" % both_fixed)
	_check(_duel.hud.interroom_next_btn.text != "下一房", "④ 固定节点不出现通用「下一房」")

	# 宝箱 / 事件：按钮文案「继续」。
	var ev_room := RoomData.new()
	ev_room.name = "事件"
	ev_room.kind = "event"
	ev_room.act = 1
	_duel.current_room = ev_room
	_duel._refresh_interroom_entry()
	_check(_duel.hud.interroom_next_btn.visible and _duel.hud.interroom_next_btn.text == "继续",
		"④ 事件按钮文案 = 继续（%s）" % _duel.hud.interroom_next_btn.text)
	var chest_room := RoomData.new()
	chest_room.name = "宝箱"
	chest_room.kind = "chest"
	chest_room.act = 1
	_duel.current_room = chest_room
	_duel._refresh_interroom_entry()
	_check(_duel.hud.interroom_next_btn.visible and _duel.hud.interroom_next_btn.text == "继续",
		"④ 宝箱按钮文案 = 继续（%s）" % _duel.hud.interroom_next_btn.text)

	# 商店：货架自己的离开按钮文案统一为「离开商店」。
	_check(_duel.hud.shop_screen != null and _duel.hud.shop_screen.leave_btn.text == "离开商店",
		"④ 商店离开按钮文案 = 离开商店")

	# 营地弹层：明确继续入口文案「休整完毕，继续」（不选也可直接继续）。
	_duel.hud.request_linear_camp(false, 0, Callable(), Callable(), Callable())
	var vb = _duel.hud._linear_camp_vbox
	_check(vb != null and vb.get_child_count() > 0
		and String(vb.get_child(vb.get_child_count() - 1).text) == "休整完毕，继续",
		"④ 营地继续入口文案 = 休整完毕，继续")
	_duel.hud.hide_linear_camp()
