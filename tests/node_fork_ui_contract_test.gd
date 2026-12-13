extends Node

# ============================================================================
# 幕间 / 固定节点 UI 契约（九节点骨架，2026-12-13 战前单卡确认）
#
# C1 公开卡面：幕间候选 3/2 自适应；只给类型 + 允许公开的摘要；不泄露商店货架、
#    事件名/选项、宝箱内容；不出现后续节点提示。
# C2 交互：鼠标点击 / 键盘焦点 + 确认；确认后锁定防重复；取消（ESC）不推进；
#    单合法候选只出一张卡，点击才进入（不再自动选择）。
# C4 固定节点：普通战 / 精英 / 营地 / Boss 进入前只出一张确认卡（只公开类型，
#    不泄露敌人身份/属性）；点击才进入，不自动推进；营地结算后出「挑战首领」卡；
#    宝箱/事件「继续」，商店「离开商店」。
# C5 方向战（节点 2/3/6）：两方向卡只公开「普通战斗 + 方向名」，不泄露敌人/奖励/
#    品质/概率；两候选绑定同一敌人路径；选定后方向写入节点与 reward_tag。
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


func _key_event(code: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.pressed = true
	ev.keycode = code
	return ev


func _panel_text(root: Control) -> String:
	var out := ""
	if root == null:
		return out
	if root is Label:
		out += (root as Label).text
	elif root is Button:
		out += (root as Button).text
	for c in root.get_children():
		if c is Control:
			out += _panel_text(c) + " "
	return out


func _clear_fork_focus() -> void:
	for c in _duel.hud._node_fork_cards:
		if is_instance_valid(c):
			(c as Button).release_focus()


func _any_fork_focus() -> bool:
	for c in _duel.hud._node_fork_cards:
		if is_instance_valid(c) and (c as Button).has_focus():
			return true
	return false


func _resolve_battle() -> void:
	_duel.enemy_hp = 0
	_duel.game_state = DuelController.FlowState.PLAYING
	await _duel.turn_flow._settle_kill_async("NODEFORKUI 测试强制击杀")
	await _frames(3)
	_duel._on_reward_skip_pressed()
	await _frames(4)


func _walk_to_interlude() -> void:
	# 节点 1 普通战 → 2/3 方向战 → 4 精英（确认卡）→ 节点 5 幕间。
	for i in 12:
		if int(_duel.run_nodes.index) == RUN_NODES.INTERLUDE_NODE and _duel.hud.node_fork_visible():
			return
		if _duel.hud.node_fork_visible():
			# 单候选/方向卡走选择；固定节点单卡走专用回调，点击即进入。
			_duel.hud._on_node_fork_card_pressed(0)
			await _frames(2)
			continue
		if _duel.current_room != null and String(_duel.current_room.kind) in ["normal", "elite"]:
			await _resolve_battle()
		await _frames(2)


func _run() -> void:
	await _boot()
	if _duel.run_nodes == null:
		_check(false, "C 前置：节点状态机存在")
		return
	# 章节头已在 _boot 里确认，节点 1 已进入；先打掉节点 1，检查节点 2 方向卡。
	await _resolve_battle()
	_check(int(_duel.run_nodes.index) == RUN_NODES.REWARD_BATTLE_NODES[0],
		"C5 节点 1 战后进入方向战节点（%d）" % int(_duel.run_nodes.index))
	var rb_cands: Array = _duel.node_pending_candidates()
	_check(rb_cands.size() == 2, "C5 方向战生成 2 个候选（%d）" % rb_cands.size())
	_check(_duel.hud.node_fork_visible(), "C5 两方向时显示方向卡面板")
	if rb_cands.size() == 2:
		var p0 := String((rb_cands[0] as Dictionary).get("room_path", ""))
		var p1 := String((rb_cands[1] as Dictionary).get("room_path", ""))
		_check(p0 == p1 and p0 != "", "C5 两候选绑定同一敌人路径（%s / %s）" % [p0, p1])
	var rb_views: Array = _duel.run_nodes.public_candidates()
	_check(rb_views.size() == rb_cands.size(), "C5 方向卡数量与候选一致")
	var rb_allowed := ["desc", "index", "kind", "reward_tag", "title"]
	rb_allowed.sort()
	var tag_labels := {
		"symbol_mod": "符号改造", "rule_mod": "回路",
		"reel_control": "转轮操控", "survival_resource": "生存资源",
	}
	for v in rb_views:
		var d: Dictionary = v
		var keys: Array = d.keys()
		keys.sort()
		_check(keys == rb_allowed, "C5 方向卡字段仅五项（%s）" % str(keys))
		var tag := String(d.get("reward_tag", ""))
		_check(String(d.get("kind", "")) == "normal", "C5 方向卡房型 = 普通战斗")
		_check(String(d.get("title", "")) == "普通战斗", "C5 方向卡标题 = 普通战斗（%s）" % d.get("title"))
		_check(String(d.get("desc", "")) == "方向：%s\n本次战后奖励偏向该方向" % String(tag_labels.get(tag, tag)),
			"C5 方向卡只给方向名与战后偏向（%s）" % d.get("desc"))
		var blob: String = JSON.stringify(d)
		_check(not blob.contains("res://"), "C5 方向卡不泄露敌人路径")
		_check(not blob.contains("品质") and not blob.contains("%") and not blob.contains("概率")
			and not blob.contains("敌人") and not blob.contains("血") and not blob.contains("攻"),
			"C5 方向卡不泄露敌人/品质/概率（%s）" % blob)
	# 两卡外观同一套，不做颜色暗示。
	if _duel.hud._node_fork_cards.size() == 2:
		var c0 = _duel.hud._node_fork_cards[0]
		var c1 = _duel.hud._node_fork_cards[1]
		_check(c0.modulate == c1.modulate and c0.get_theme_color("font_color") == c1.get_theme_color("font_color"),
			"C5 两方向卡不使用颜色暗示优劣")
	var rb_tag := String((rb_cands[0] as Dictionary).get("reward_tag", ""))
	_duel.node_choose(0)
	await _frames(3)
	_check(String(_duel.run_nodes.current_node().get("reward_tag", "")) == rb_tag,
		"C5 选定方向写入节点 reward_tag（%s/%s）" % [_duel.run_nodes.current_node().get("reward_tag", ""), rb_tag])
	_check(String(_duel.current_room.kind) == "normal", "C5 方向战进入普通战斗")
	_check(_duel._reward_system.current_reward_tag() == rb_tag,
		"C5 战力草稿拿到同一 reward_tag（%s）" % _duel._reward_system.current_reward_tag())

	# ---- C5 战斗后 / 领取前：Draft 带 tag；读档不重掷、不丢方向 ----
	_duel.enemy_hp = 0
	_duel.game_state = DuelController.FlowState.PLAYING
	await _duel.turn_flow._settle_kill_async("NODEFORKUI 方向战击杀")
	await _frames(3)
	var loot_view: Dictionary = _duel._reward_system._loot_view
	_check(String(loot_view.get("reward_tag", "")) == rb_tag,
		"C5 战后 Draft 带 reward_tag（%s/%s）" % [loot_view.get("reward_tag", ""), rb_tag])
	_check(bool(loot_view.get("reward_tag_applied", false)), "C5 Draft 已应用 ×2.5（方向有合法候选）")
	_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)), "C5 领取前存档成功")
	_check(RUN_SAVE.load_run(_duel), "C5 领取前读档成功")
	await _frames(3)
	_check(int(_duel.run_nodes.index) == RUN_NODES.REWARD_BATTLE_NODES[0],
		"C5 读档回到节点 2（%d）" % int(_duel.run_nodes.index))
	_check(_duel.node_reward_tag == rb_tag,
		"C5 读档保留节点方向（%s/%s）" % [_duel.node_reward_tag, rb_tag])
	_check(_duel._reward_system.current_reward_tag() == rb_tag,
		"C5 读档不重掷、当前方向不丢（%s）" % _duel._reward_system.current_reward_tag())

	# ---- C6 三分辨率 / 数字键 / 无跳过 / UI 不消耗 RNG ----
	var fork_views := [
		{"index": 0, "kind": "normal", "title": "普通战斗",
			"desc": "方向：符号改造\n本次战后奖励偏向该方向", "reward_tag": "symbol_mod"},
		{"index": 1, "kind": "normal", "title": "普通战斗",
			"desc": "方向：回路\n本次战后奖励偏向该方向", "reward_tag": "rule_mod"},
	]
	_duel.hud.show_node_fork(fork_views)
	await _frames(2)
	for res in [Vector2i(480, 270), Vector2i(960, 540), Vector2i(1440, 810)]:
		get_window().size = res
		await _frames(2)
		var vr: Rect2 = get_viewport().get_visible_rect()
		var pr: Rect2 = _duel.hud.node_fork_panel.get_global_rect()
		_check(pr.position.x >= -0.5 and pr.position.y >= -0.5
			and pr.end.x <= vr.size.x + 0.5 and pr.end.y <= vr.size.y + 0.5,
			"C6 %dx%d 方向面板不越界（%s / %s）" % [res.x, res.y, str(pr), str(vr.size)])
		var row: Control = _duel.hud.node_fork_row
		for card in _duel.hud._node_fork_cards:
			var cr: Rect2 = card.get_global_rect()
			_check(row.get_global_rect().encloses(cr),
				"C6 %dx%d 卡片在行内（%s / %s）" % [res.x, res.y, str(cr), str(row.get_global_rect())])
			for lp in ["Center/VBox/TitleLabel", "Center/VBox/DescLabel"]:
				var lbl: Label = card.get_node(lp)
				_check(lbl.size.x + 0.5 >= lbl.get_minimum_size().x
					and lbl.size.y + 0.5 >= lbl.get_minimum_size().y,
					"C6 %dx%d 文字不裁切（%s：%s / %s）" % [res.x, res.y, lp, str(lbl.size), str(lbl.get_minimum_size())])
	get_window().size = Vector2i(480, 270)
	await _frames(2)
	_check(not _panel_text(_duel.hud.node_fork_panel).contains("跳过"), "C6 方向卡不提供跳过")
	var hits: Array = []
	var spy := func(i: int): hits.append(i)
	_duel.hud.node_choice_confirmed.connect(spy)
	_duel.hud._unhandled_input(_key_event(KEY_2))
	await _frames(1)
	_check(hits == [1], "C6 数字键 2 确认第二张（%s）" % str(hits))
	_duel.hud._unhandled_input(_key_event(KEY_1))
	_check(hits == [1], "C6 锁定后数字键不重复结算")
	# 方向键 + 回车：焦点移动后确认当前卡。
	_duel.hud.hide_node_fork()
	_duel.hud.show_node_fork(fork_views)
	await _frames(2)
	var hits_focus: Array = []
	var spy_focus := func(i: int): hits_focus.append(i)
	_duel.hud.node_choice_confirmed.connect(spy_focus)
	_duel.hud._node_fork_cards[0].grab_focus()
	await _frames(1)
	_duel.hud._unhandled_input(_key_event(KEY_RIGHT))
	await _frames(1)
	_check(_duel.hud._node_fork_cards[1].has_focus(),
		"C6 方向键移动焦点（%s）" % str(_duel.hud._node_fork_cards[1].has_focus()))
	_duel.hud._unhandled_input(_key_event(KEY_ENTER))
	await _frames(2)
	_check(hits_focus == [1], "C6 方向键+回车确认第二张（%s）" % str(hits_focus))
	_duel.hud.node_choice_confirmed.disconnect(spy_focus)
	_duel.hud.node_choice_confirmed.disconnect(spy)
	var dstate: int = int(_duel.run_nodes._rng_duty.state) if _duel.run_nodes != null else 0
	var sstate: int = int(_duel.run_nodes._rng_special.state) if _duel.run_nodes != null else 0
	var tstate: int = int(_duel.run_nodes._rng_reward_tag.state) if _duel.run_nodes != null else 0
	_duel.hud.hide_node_fork()
	_duel.hud.show_node_fork(fork_views)
	await _frames(1)
	_duel.hud.hide_node_fork()
	_check(int(_duel.run_nodes._rng_duty.state) == dstate
		and int(_duel.run_nodes._rng_special.state) == sstate
		and int(_duel.run_nodes._rng_reward_tag.state) == tstate,
		"C6 打开/取消方向卡不消耗节点 RNG")
	seed(24680)
	var g1 := randi()
	seed(24680)
	_duel.hud.show_node_fork(fork_views)
	await _frames(1)
	_duel.hud.hide_node_fork()
	var g2 := randi()
	_check(g1 == g2, "C6 UI 不消耗全局 RNG")

	# 继续：节点 2 战斗 → 节点 3 方向卡 → 节点 4 精英 → 幕间。
	await _walk_to_interlude()
	_check(int(_duel.run_nodes.index) == RUN_NODES.INTERLUDE_NODE,
		"C 到达幕间节点 5（%d）" % int(_duel.run_nodes.index))

	# ---- E6 形态 2：事件/宝箱两张幕间卡（商店改常驻入口） ----
	var cands: Array = _duel.node_pending_candidates()
	_check(cands.size() == 2, "E6 幕间 2 个候选（%d）" % cands.size())
	_check(_duel.hud.node_fork_visible(), "C1 幕间叉路面板可见")
	_check(_duel.hud._node_fork_cards.size() == cands.size(),
		"C1 卡片数与候选数一致（%d/%d）" % [_duel.hud._node_fork_cards.size(), cands.size()])
	_check(_duel.hud.node_fork_row.get_child_count() == cands.size(), "C1 卡片已挂到歇页行内")

	# ---- ④ 歇页单入口：逐帧只出卡，不同帧出现「下一房」 ----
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
	_check(cards_only, "④ 幕间帧只显示候选卡（无按钮）")
	_check(not _duel.hud.interroom_next_btn.visible, "④ 幕间不暴露按钮")

	# ---- C1 公开摘要 ----
	var views: Array = _duel.run_nodes.public_candidates()
	_check(views.size() == cands.size(), "C1 公开卡面数量与候选一致")
	var allowed := ["index", "kind", "title", "desc"]
	allowed.sort()
	for vi in views.size():
		var d: Dictionary = views[vi]
		var keys: Array = d.keys()
		keys.sort()
		_check(keys == allowed, "C1 卡面字段仅公开四项（%s）" % str(keys))
		var blob: String = JSON.stringify(d)
		_check(not blob.contains("res://"), "C1 卡面不含房资源路径或不泄露内部内容")
		var frozen: Dictionary = (cands[vi] as Dictionary).get("frozen", {}) if (cands[vi] as Dictionary).get("frozen", {}) is Dictionary else {}
		var secrets: Array = []
		if String(frozen.get("id", "")) not in ["", "none"]:
			secrets.append(String(frozen.get("id", "")))
		if String(frozen.get("item_path", "")) != "":
			secrets.append(String(frozen.get("item_path", "")).get_file().get_basename())
		for sec in secrets:
			_check(not blob.contains(String(sec)), "C1 卡面不泄露冻结事件名/物品（%s）" % sec)
		_check(not blob.contains("下一个") and not blob.contains("下一间"),
			"C4 卡面不提示下一个节点（%s）" % blob)
		var k := String(d.get("kind", ""))
		match k:
			"shop":
				_check(String(d.get("title", "")) == "购买补给", "C1 商店卡文案「购买补给」（%s）" % d.get("title"))
				_check(not String(d.get("desc", "")).contains("金"), "C1 商店不展示货架")
			"event":
				_check(String(d.get("title", "")) == "未知遭遇", "C1 事件卡文案「未知遭遇」（%s）" % d.get("title"))
				_check(not String(d.get("desc", "")).contains("选项"), "C1 事件不展示选项")
			"chest":
				_check(String(d.get("title", "")) == "一件未知物品", "C1 宝箱卡文案「一件未知物品」（%s）" % d.get("title"))

	# ---- C2 有合法候选必须选：任何推进入口都回到岔路，不跳过 ----
	var idx_forced: int = int(_duel.run_nodes.index)
	_duel._node_advance_and_present()
	await _frames(2)
	_check(int(_duel.run_nodes.index) == idx_forced and _duel.hud.node_fork_visible(),
		"C2 有合法候选时必须选择，不能跳过推进")

	# ---- C2 取消（ESC）不推进 ----
	var idx_before: int = int(_duel.run_nodes.index)
	var rooms_before: int = int(_duel.ROOMS.size())
	_check(_duel.hud.open_esc_menu(), "C2 幕间期可打开 ESC 菜单（取消入口）")
	_duel.hud.esc_menu.close()
	await _frames(2)
	_check(int(_duel.run_nodes.index) == idx_before, "C2 取消不推进节点")
	_check(int(_duel.ROOMS.size()) == rooms_before, "C2 取消不生成房间")
	_check(_duel.hud.node_fork_visible(), "C2 取消后仍停留在幕间选择")

	# ---- C2 键盘焦点 + 确认锁定（2026-12-13：无默认高亮） ----
	# 直接重开一次选卡，验证 show_node_fork 本身不预选。
	_duel.hud.hide_node_fork()
	_duel.hud.show_node_fork(_duel.run_nodes.public_candidates())
	await _frames(2)
	_check(_duel.hud._node_fork_cards.size() > 0
		and (_duel.hud._node_fork_cards[0] as Button).focus_mode == Control.FOCUS_ALL,
		"C2 卡片可获键盘焦点")
	_check(not _any_fork_focus(), "C2 初始无默认焦点/无预选")
	# 无焦点按右 → 第一张；清掉焦点后按左 → 最后一张。
	_duel.hud._unhandled_input(_key_event(KEY_RIGHT))
	await _frames(1)
	_check((_duel.hud._node_fork_cards[0] as Button).has_focus(),
		"C2 无焦点按右键落到第一张")
	_clear_fork_focus()
	_duel.hud._unhandled_input(_key_event(KEY_LEFT))
	await _frames(1)
	_check((_duel.hud._node_fork_cards[_duel.hud._node_fork_cards.size() - 1] as Button).has_focus(),
		"C2 无焦点按左键落到最后一张")
	# 无焦点按回车不推进、不选卡。
	_clear_fork_focus()
	var enter_hits: Array = []
	var spy_enter := func(i: int): enter_hits.append(i)
	_duel.hud.node_choice_confirmed.connect(spy_enter)
	_duel.hud._unhandled_input(_key_event(KEY_ENTER))
	await _frames(1)
	_check(enter_hits.is_empty() and int(_duel.run_nodes.current_node().get("chosen", -1)) == -1,
		"C2 无焦点回车不推进（hits=%s）" % str(enter_hits))
	_check(_duel.hud.node_fork_visible(), "C2 无焦点回车后仍停在选卡")
	_duel.hud.node_choice_confirmed.disconnect(spy_enter)
	# ESC 打开/关闭后仍无默认焦点。
	_duel.hud.open_esc_menu()
	await _frames(1)
	_duel.hud.esc_menu.close()
	await _frames(2)
	_check(not _any_fork_focus(), "C2 ESC 关闭后仍无默认焦点")
	var cand_list: Array = _duel.node_pending_candidates()
	var chosen_idx := 0
	for i in cand_list.size():
		if String((cand_list[i] as Dictionary).get("kind", "")) == "shop":
			chosen_idx = i
			break
	var chosen_kind := String((cand_list[chosen_idx] as Dictionary).get("kind", ""))
	_duel.hud._on_node_fork_card_pressed(chosen_idx)
	await _frames(3)
	_check(not _duel.hud.node_fork_visible(), "C2 确认后卡片收起")
	_check(int(_duel.run_nodes.current_node().get("chosen", -1)) == chosen_idx,
		"C2 确认写入 chosen=%d" % chosen_idx)
	_check(int(_duel.ROOMS.size()) == rooms_before + 1, "C2 确认只生成一间房")
	var n_after: Dictionary = _duel.run_nodes.current_node()
	var rooms_after: int = int(_duel.ROOMS.size())
	_duel.hud._on_node_fork_card_pressed(chosen_idx)
	_duel._on_node_choice_confirmed(chosen_idx)
	await _frames(2)
	_check(int(_duel.ROOMS.size()) == rooms_after, "C2 锁定后重复确认不再生成房间")
	_check(int(_duel.run_nodes.current_node().get("chosen", -1)) == int(n_after.get("chosen", -1)),
		"C2 锁定后选择不变")
	_check(not _duel.node_choose(chosen_idx), "C2 已确认节点再次选择被拒")
	_check(String(_duel.current_room.kind) == chosen_kind,
		"C2 进入的是选中的房型（%s/%s）" % [_duel.current_room.kind, chosen_kind])
	# 选中商店会打开商店屏；后续固定节点检查前先收起，避免遮挡歇页入口。
	_duel.hud.hide_shop_screen()
	await _frames(1)

	# ---- E6 形态 2：二张卡（同一展示路径，数量自适应） ----
	_duel.hud.show_node_fork([
		{"index": 0, "kind": "shop", "title": "购买补给", "desc": "进入商店购买补给"},
		{"index": 1, "kind": "chest", "title": "一件未知物品", "desc": "内容未知，进入后揭示"},
	])
	await _frames(2)
	_check(_duel.hud._node_fork_cards.size() == 2, "E6 二候选展示 2 张卡")
	_check(_duel.hud.node_fork_panel.position.y > 0, "C3 复用歇页区域（非全屏弹窗）")

	# ---- 单合法候选：一张卡，点击才进（2026-12-13） ----
	# 上一段选中了特殊房，弹层仍开着；本节替换为合成状态，先把覆盖层收干净。
	_duel.hud.hide_special_room()
	_duel.hud.hide_linear_camp()
	_duel.hud.hide_shop_screen()
	var rn = RUN_NODES.new(_duel)
	rn.begin_act(1)
	rn.index = RUN_NODES.INTERLUDE_NODE
	var nd: Dictionary = rn.current_node()
	nd["frozen"] = true
	nd["candidates"] = [rn._chest_candidate()]
	nd["chosen"] = -1
	_duel.run_nodes = rn
	_duel.ROOMS.clear()
	_duel.room_index = -1
	_duel.current_room = null
	_duel.current_act = 1
	_duel._chapter_pending_next_idx = -1
	_duel.in_interroom = false
	_duel._node_present_current()
	await _frames(3)
	_check(int(rn.current_node().get("chosen", -1)) == -1, "C2 单候选点击前不选定")
	_check(_duel.hud.node_fork_visible(), "C2 单候选显示一张确认卡")
	_check(_duel.hud._node_fork_cards.size() == 1, "C2 单候选只有一张卡")
	_check(int(_duel.ROOMS.size()) == 0, "C2 单候选点击前不生成房间")
	_check(_duel.in_interroom, "C2 单候选停在歇页")
	_duel.hud._on_node_fork_card_pressed(0)
	await _frames(3)
	_check(int(rn.current_node().get("chosen", -1)) == 0, "C2 点击后才选定单候选")
	_check(not _duel.hud.node_fork_visible(), "C2 点击后卡片收起")
	_check(_duel.current_room != null and String(_duel.current_room.kind) == "chest",
		"C2 单候选点击后进入宝箱")
	_check(int(_duel.ROOMS.size()) == 1, "C2 单候选只生成一间房")

	# ---- 固定节点：单张确认卡，只公开类型，不泄露敌人 ----
	var rn_f = RUN_NODES.new(_duel)
	rn_f.begin_act(1)
	_duel.run_nodes = rn_f
	_duel._chapter_pending_next_idx = -1
	_duel.in_interroom = true
	_duel.hud.hide_linear_camp()
	_duel.hud.hide_special_room()
	var fixed_expect := {
		RUN_NODES.ELITE_NODES[0]: "精英战斗",
		RUN_NODES.ELITE_NODES[1]: "精英战斗",
		RUN_NODES.CAMP_NODE: "营地",
		RUN_NODES.BOSS_NODE: "挑战首领",
	}
	for node_i in fixed_expect.keys():
		rn_f.index = int(node_i)
		_duel._refresh_interroom_entry()
		await _frames(2)
		_check(_duel.hud.node_fork_visible(), "C4 固定节点 %d 显示确认卡" % int(node_i))
		_check(_duel.hud._node_fork_cards.size() == 1, "C4 固定节点 %d 只有一张卡" % int(node_i))
		var want_title := String(fixed_expect[node_i])
		var card_text := _panel_text(_duel.hud.node_fork_panel)
		_check(card_text.contains(want_title), "C4 固定节点 %d 卡面「%s」（%s）" % [int(node_i), want_title, card_text])
		_check(not _duel.hud.interroom_next_btn.visible, "C4 固定节点 %d 不显示「下一房」按钮" % int(node_i))
		# 不泄露敌人身份/属性/机制：卡面不含房间资源、不出现当前怪物名。
		_check(not card_text.contains("res://"), "C4 固定节点 %d 不泄露房资源" % int(node_i))
		_check(not card_text.contains("血") and not card_text.contains("攻") and not card_text.contains("机制"),
			"C4 固定节点 %d 不泄露属性/机制（%s）" % [int(node_i), card_text])
		if int(node_i) == RUN_NODES.BOSS_NODE:
			_check(not card_text.contains(String(rn_f.act_boss().name)),
				"C4 首领卡不出现敌人名（%s）" % String(rn_f.act_boss().name))

	# 营地：点卡才进；结算后推进到节点 9 的「挑战首领」确认卡。
	rn_f.index = RUN_NODES.CAMP_NODE
	_duel._refresh_interroom_entry()
	await _frames(2)
	_check(_duel.hud.node_shop_btn.visible, "C4 固定节点歇页商店按钮可见")
	_duel.hud._on_node_fork_card_pressed(0)
	await _frames(3)
	_check(String(_duel.current_room.kind) == "camp", "C4 点击「营地」才进入营地")
	_check(_duel._linear_camp_idx >= 0, "C4 营地入口已建立")
	_check(_duel.hud._linear_camp_vbox != null and _duel.hud._linear_camp_vbox.visible,
		"C4 进入营地后出现休整/整理弹层")
	var rooms_before_boss := int(_duel.ROOMS.size())
	_duel._linear_camp_continue()
	await _frames(3)
	_check(int(rn_f.index) == RUN_NODES.BOSS_NODE, "C4 营地结算后推进到节点 9（%d）" % int(rn_f.index))
	_check(_duel.hud.node_fork_visible() and _duel.hud._node_fork_cards.size() == 1,
		"C4 营地后显示「挑战首领」确认卡")
	_check(_panel_text(_duel.hud.node_fork_panel).contains("挑战首领"), "C4 营地后卡片文案 = 挑战首领")
	_check(int(_duel.ROOMS.size()) == rooms_before_boss, "C4 营地后尚未点卡，不生成 Boss 房")
	_check(_duel.hud.node_shop_btn.visible, "C4 首领确认卡时商店按钮可见")

	# 固定节点歇页存档：读档回到同一张卡，不自动进战斗。
	var boss_card_rooms := int(_duel.ROOMS.size())
	_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)), "C4 首领确认卡存档成功")
	_check(RUN_SAVE.load_run(_duel), "C4 首领确认卡读档成功")
	await _frames(3)
	_check(int(_duel.run_nodes.index) == RUN_NODES.BOSS_NODE, "C4 读档后仍在节点 9")
	_check(int(_duel.ROOMS.size()) == boss_card_rooms, "C4 读档不自动生成 Boss 房")
	_check(_duel.hud.node_fork_visible() and _duel.hud._node_fork_cards.size() == 1,
		"C4 读档回到同一张「挑战首领」卡")
	_check(_panel_text(_duel.hud.node_fork_panel).contains("挑战首领"), "C4 读档卡面仍是挑战首领")

	# 商店：打开不推进节点，离开后卡片恢复。
	var idx_before_shop := int(_duel.run_nodes.index)
	_duel._on_node_shop_pressed()
	await _frames(2)
	_check(_duel.hud.shop_screen_is_open(), "C4 首领卡时可打开商店")
	_check(int(_duel.run_nodes.index) == idx_before_shop and int(_duel.ROOMS.size()) == boss_card_rooms,
		"C4 打开商店不推进节点/不生成房")
	_duel._close_node_shop_overlay()
	await _frames(2)
	_check(_duel.hud.node_fork_visible(), "C4 离开商店后确认卡恢复")

	# 点击确认卡才进入 Boss。
	_duel.hud._on_node_fork_card_pressed(0)
	await _frames(3)
	_check(int(_duel.ROOMS.size()) == boss_card_rooms + 1, "C4 点击确认卡才生成 Boss 房")
	_check(String(_duel.current_room.kind) == "boss", "C4 点击后进入 Boss 战")

	# ---- 宝箱 / 事件结算后：按钮文案「继续」（已选定的 choice 节点） ----
	var rn_ev = RUN_NODES.new(_duel)
	rn_ev.begin_act(1)
	rn_ev.index = RUN_NODES.INTERLUDE_NODE
	rn_ev.current_node()["chosen"] = 0
	_duel.run_nodes = rn_ev
	_duel.in_interroom = true
	_duel._chapter_pending_next_idx = -1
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
