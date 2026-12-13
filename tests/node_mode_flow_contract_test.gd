extends Node

# ============================================================================
# 九节点流程契约（集成层，2026-12-12）
#
# B1 结构：开关打开后 ROOMS 逐步生成；每幕 9 节点：
#   1 固定普通战 / 2,3 方向战（两方向同敌人）/ 4 精英 / 5 幕间 /
#   6 方向战 / 7 精英 / 8 营地 / 9 Boss；三幕 + 最终 Boss。
# B2 强度：中档爬坡 ria——按幕 × 节点（普通 2/2/3/4 → 4/4/5/6；精英 4→6；
#   幕底 Boss 5/6/7；最终 8）；营地与特殊房不套 ante。
# B3 顺序：进入新一幕 → 章节头（含幕间锻魂）→ 确认 → 该幕节点 1。
# B4 存档：幕间候选生成后、选择前自动存档；读档回到同一幕间。
# E1/E2：每幕 4 普通 + 2 精英 + 1 Boss；幕间只结算一种特殊房。
# P0：单合法幕间直接进入；零合法幕间跳过到节点 6，不补发、不改战斗。
#
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/node_mode_flow_contract_test.tscn
# 隔离 APPDATA 运行。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")
const RUN_NODES = preload("res://scripts/systems/run_nodes.gd")
const SEED := 20261210
const NODES_PER_ACT := 9

var _checks := 0
var _fails := 0
var _duel = null
var _last_loot_tag := ""
var _rt_after_battle := ""
var _rt_camp_after := false


func _ready() -> void:
	await _run()
	print("NODEFLOW|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	RUN_SAVE.clear_save()
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("NODEFLOW|FAIL|" + msg)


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
	_duel.node_mode_override = true   # 必须在开局（_confirm_loadout → full_reset）之前打开
	_duel._confirm_loadout()
	await _frames(3)
	_duel.reel_system._timer.stop()


func _confirm_chapter() -> void:
	var ci = _duel._chapter_intro
	if ci != null and ci.visible:
		ci.auto_continue("power")
		await _frames(3)


func _resolve_and_next() -> void:
	var kind := String(_duel.current_room.kind)
	if kind in ["normal", "elite", "boss"]:
		_duel.enemy_hp = 0
		_duel.game_state = DuelController.FlowState.PLAYING
		await _duel.turn_flow._settle_kill_async("NODEFLOW 测试强制击杀")
		await _frames(3)
		var lv: Dictionary = _duel._reward_system._loot_view
		_last_loot_tag = String(lv.get("reward_tag", ""))
		if _rt_after_battle != "":
			var fp0 := _room_fingerprint()
			await _roundtrip(_rt_after_battle)
			var fp1 := _room_fingerprint()
			_check(fp0["path"] == fp1["path"] and fp0["kind"] == fp1["kind"]
				and fp0["enemy"] == fp1["enemy"] and fp0["hp_max"] == fp1["hp_max"]
				and fp0["tag"] == fp1["tag"] and fp0["rooms"] == fp1["rooms"]
				and fp0["node"] == fp1["node"],
				"L %s 读档逐字段一致（%s / %s）" % [_rt_after_battle, str(fp0), str(fp1)])
			_rt_after_battle = ""
		_duel._on_reward_skip_pressed()
		await _frames(4)
		# Boss 遗物用特殊弹层展示；测试直接跳奖励，需替玩家收起，否则会遮挡后续歇页入口。
		if _duel.hud._special_dialog != null and _duel.hud._special_dialog.visible:
			_duel.hud.hide_special_room()
	elif kind == "chest":
		_duel._linear_chest_reveal()
		_duel._linear_chest_open()
		await _frames(3)
	elif kind == "event":
		var eid := String((_duel.run_nodes.candidate_frozen_for("event") as Dictionary).get("id", ""))
		_duel._linear_event_skip()
		await _frames(2)
		_check(_duel.run_nodes.event_seen_ids().has(eid), "L 事件放弃写 seen（%s）" % eid)
		_check(not _duel.run_nodes.event_used_ids().has(eid), "L 事件放弃不写 used（%s）" % eid)
		if _duel.hud.interroom_next_btn.visible:
			_duel.hud.interroom_next_btn.pressed.emit()
		await _frames(3)
	elif kind == "camp":
		_duel._linear_camp_continue()
		await _frames(2)
		if _rt_camp_after:
			var cf0 := _room_fingerprint()
			await _roundtrip("营地休整后")
			var cf1 := _room_fingerprint()
			_check(cf0["path"] == cf1["path"] and cf0["kind"] == cf1["kind"]
				and cf0["rooms"] == cf1["rooms"] and cf0["node"] == cf1["node"],
				"L 营地休整后读档逐字段一致（%s / %s）" % [str(cf0), str(cf1)])
			_rt_camp_after = false
		_duel._on_next_room_pressed()
		await _frames(3)
	elif kind == "shop":
		_duel._linear_shop_leave()
		await _frames(3)


func _room_fingerprint() -> Dictionary:
	var r: RoomData = _duel.current_room
	return {
		"rooms": int(_duel.ROOMS.size()),
		"index": int(_duel.room_index),
		"node": int(_duel.run_nodes.index) if _duel.run_nodes != null else -1,
		"path": String(r.resource_path) if r != null else "",
		"kind": String(r.kind) if r != null else "",
		"enemy": String(_duel.enemy_name),
		"hp_max": int(_duel.enemy_hp_max),
		"tag": String(_duel.node_reward_tag),
	}


func _room_frozen() -> Dictionary:
	var r: RoomData = _duel.current_room
	if r == null:
		return {}
	var out := {"kind": String(r.kind), "params": (r.gimmick_params as Dictionary).duplicate(true)}
	if String(r.kind) == "shop":
		out["offers"] = _duel._shop_system.shop_offers.duplicate(true)
	return out


func _roundtrip(label: String) -> void:
	_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)), "L %s 存档成功" % label)
	_check(RUN_SAVE.load_run(_duel), "L %s 读档成功" % label)
	await _frames(3)


func _cmp(v) -> String:
	if v is float and is_equal_approx(v, round(v)):
		return str(int(round(v)))
	if v is int:
		return str(v)
	if v is Array:
		var parts: Array[String] = []
		for e in v:
			parts.append(_cmp(e))
		return "[" + ",".join(parts) + "]"
	if v is Dictionary:
		var keys: Array[String] = []
		for k in v:
			keys.append(String(k))
		keys.sort()
		var bits: Array[String] = []
		for k in keys:
			bits.append(k + "=" + _cmp(v[k]))
		return "{" + ",".join(bits) + "}"
	return str(v)


func _force_present(rn, cands: Array) -> void:
	rn.index = RUN_NODES.INTERLUDE_NODE
	var n: Dictionary = rn.current_node()
	n["frozen"] = true
	n["candidates"] = cands
	n["chosen"] = -1
	# 合成状态：先清掉上一段可能残留的覆盖层，避免歇页入口被判定遮挡。
	_duel.hud.hide_special_room()
	_duel.hud.hide_linear_camp()
	_duel.hud.hide_shop_screen()
	_duel.run_nodes = rn
	_duel.ROOMS.clear()
	_duel.room_index = -1
	_duel.current_room = null
	_duel.current_act = int(rn.act)
	_duel._chapter_pending_next_idx = -1
	_duel.in_interroom = false
	_duel._node_present_current()


func _run() -> void:
	await _boot()
	if _duel.run_nodes == null:
		_check(false, "B 前置：开关打开后节点状态机存在")
		return

	# ---- P0 单合法幕间：一张确认卡，点击才进 / 零合法幕间跳过 ----
	var rn0 = RUN_NODES.new(_duel)
	rn0.begin_act(1)
	_force_present(rn0, [rn0._chest_candidate()])
	await _frames(3)
	_check(int(rn0.current_node().get("chosen", -1)) == -1, "P0 单合法幕间点击前不选定")
	_check(_duel.hud.node_fork_visible() and _duel.hud._node_fork_cards.size() == 1,
		"P0 单合法幕间显示一张确认卡")
	_check(_duel.ROOMS.is_empty(), "P0 单合法幕间点击前不生成房")
	_duel.hud._on_node_fork_card_pressed(0)
	await _frames(3)
	_check(int(rn0.current_node().get("chosen", -1)) == 0, "P0 单合法幕间点击后选定（不可取消）")
	_check(String(_duel.current_room.kind) == "chest", "P0 单合法幕间点击后进入宝箱")
	_check(int(rn0.index) == RUN_NODES.INTERLUDE_NODE, "P0 单合法幕间仍停在节点 5")
	var rn0b = RUN_NODES.new(_duel)
	rn0b.begin_act(1)
	_force_present(rn0b, [])
	await _frames(3)
	_check(int(rn0b.index) == RUN_NODES.REWARD_BATTLE_NODES[2],
		"P0 零合法幕间跳过到节点 6（%d）" % int(rn0b.index))
	# 节点 6 本身是方向战：四方向合法时照常出两张方向卡（幕间跳过不补发、不改战斗）。
	var rb6: Array = _duel.node_pending_candidates()
	_check(rb6.size() == 2, "P0 幕间跳过后节点 6 仍是方向战（%d 张卡）" % rb6.size())
	_duel.node_choose(0)
	await _frames(3)
	_check(String(_duel.current_room.kind) == "normal", "P0 零合法幕间不补发、不改成战斗（仍为普通战）")

	# ---- P0b 单方向：一张确认卡，点击才进 / 零方向：单张普通战斗确认卡 ----
	var rn1d = RUN_NODES.new(_duel)
	rn1d.begin_act(1)
	rn1d.advance()   # 生成节点 2 方向战
	var n2d: Dictionary = rn1d.current_node()
	var c2d: Array = (n2d.get("candidates", []) as Array).duplicate(true)
	_check(c2d.size() == 2, "P0b 节点 2 初始两方向（%d）" % c2d.size())
	# 单方向：截断成一张卡 → 控制器出卡，点击才进入。
	n2d["candidates"] = [c2d[0]]
	n2d["frozen"] = true
	n2d["chosen"] = -1
	_duel.hud.hide_special_room()
	_duel.hud.hide_linear_camp()
	_duel.hud.hide_shop_screen()
	_duel.run_nodes = rn1d
	_duel.ROOMS.clear()
	_duel.room_index = -1
	_duel.current_room = null
	_duel.current_act = 1
	_duel._chapter_pending_next_idx = -1
	_duel.in_interroom = false
	_duel._node_present_current()
	await _frames(3)
	_check(int(rn1d.current_node().get("chosen", -1)) == -1, "P0b 单方向点击前不选定")
	_check(_duel.hud.node_fork_visible() and _duel.hud._node_fork_cards.size() == 1,
		"P0b 单方向显示一张方向卡")
	_duel.hud._on_node_fork_card_pressed(0)
	await _frames(3)
	_check(int(rn1d.current_node().get("chosen", -1)) == 0, "P0b 单方向点击后选定（不可取消）")
	_check(String(_duel.current_room.kind) == "normal", "P0b 单方向点击后进入普通战")
	_check(_duel.node_reward_tag == String(c2d[0].get("reward_tag", "")),
		"P0b 单方向绑定 reward_tag（%s）" % _duel.node_reward_tag)
	# 零方向：清空候选 → 单张普通战斗确认卡，点击后进同一敌人战斗，本次原始 Draft（无 tag）。
	var rn0c = RUN_NODES.new(_duel)
	rn0c.begin_act(1)
	rn0c.advance()
	var n2e: Dictionary = rn0c.current_node()
	var ep_zero := String(n2e.get("enemy_path", ""))
	n2e["candidates"] = []
	n2e["frozen"] = true
	n2e["chosen"] = -1
	_duel.hud.hide_special_room()
	_duel.hud.hide_linear_camp()
	_duel.hud.hide_shop_screen()
	_duel.run_nodes = rn0c
	_duel.ROOMS.clear()
	_duel.room_index = -1
	_duel.current_room = null
	_duel.current_act = 1
	_duel._chapter_pending_next_idx = -1
	_duel.in_interroom = false
	_duel._node_present_current()
	await _frames(3)
	_check(int(rn0c.current_node().get("chosen", -1)) == -1, "P0b 零方向不写入选择")
	_check(_duel.hud.node_fork_visible() and _duel.hud._node_fork_cards.size() == 1,
		"P0b 零方向显示一张普通战斗确认卡")
	_duel.hud._on_node_fork_card_pressed(0)
	await _frames(3)
	_check(_duel.current_room != null and String(_duel.current_room.kind) == "normal",
		"P0b 零方向点击后进入普通战")
	_check(String(_duel.current_room.resource_path) == ep_zero,
		"P0b 零方向使用冻结的同一敌人（%s）" % ep_zero)
	_check(_duel.node_reward_tag == "", "P0b 零方向原始 Draft（无 tag）")

	# 重新开局，跑真实三幕流程。
	if _duel != null:
		_duel.queue_free()
		await _frames(2)
	await _boot()

	# ---- B1：开局不铺满；章节头先于第一个节点 ----
	_check(_duel.ROOMS.is_empty(), "B1 开局 ROOMS 为空（未铺满）")
	_check(int(_duel.room_index) == -1, "B1 开局 room_index = -1（尚无房）")
	_check(_duel._chapter_pending_next_idx >= 0, "B3 开局先挂起章节头")
	_check(_duel._chapter_intro != null and _duel._chapter_intro.visible, "B3 章节头可见")
	_check(int(_duel.run_nodes.index) == 1, "B1 开局停在节点 1（%d）" % int(_duel.run_nodes.index))
	_check(String(_duel.run_nodes.current_node().get("kind", "")) == "battle", "B1 节点 1 类型 battle")
	_check(_duel.node_pending_candidates().is_empty(), "B1 节点 1 无候选（不出卡）")
	await _confirm_chapter()
	_check(_duel._chapter_pending_next_idx < 0, "B3 章节头确认后解除挂起")
	_check(not _duel.in_interroom, "B1 确认后直接进节点 1 普通战")
	_check(not _duel.hud.node_shop_btn.visible, "B1 节点 1 战前不显示商店按钮")
	_check(String(_duel.current_room.kind) == "normal", "B1 节点 1 直接进入普通战房")
	_check(int(_duel.ROOMS.size()) == 1, "B1 节点 1 只追加一间房（%d）" % int(_duel.ROOMS.size()))

	var total_nodes := 0
	var expected_rooms := 0
	var total_battles := 0
	var node_scales := {}
	var seen_normals := {}
	var seen_elites := {}
	for act in range(1, 4):
		var act_kinds: Array = []
		var act_scales: Array = []
		node_scales[act] = act_scales
		for node in range(1, NODES_PER_ACT + 1):
			total_nodes += 1
			var rn = _duel.run_nodes
			_check(int(rn.act) == act and int(rn.index) == node,
				"B1 幕 %d 当前节点 %d（实为 %d-%d）" % [act, node, int(rn.act), int(rn.index)])
			var want_kind := RUN_NODES.kind_for_node(node)
			_check(String(rn.current_node().get("kind", "")) == want_kind,
				"B1 幕 %d 节点 %d 类型 %s（实为 %s）" % [act, node, want_kind, String(rn.current_node().get("kind", ""))])
			# 常驻商店库存：本幕开始库存 1；精英 1 结算后库存 2。
			if node == RUN_NODES.OPENING_NODE and act > 1:
				_check(int(_duel._shop_system.node_stock_act) == act
					and int(_duel._shop_system.node_stock_gen) == 1,
					"S 幕 %d 开始库存 1（act=%d gen=%d）" % [act,
						int(_duel._shop_system.node_stock_act), int(_duel._shop_system.node_stock_gen)])
			if node == RUN_NODES.INTERLUDE_NODE and act == 1:
				_check(int(_duel._shop_system.node_stock_gen) == 2,
					"S 精英 1 结算后库存 2（gen=%d）" % int(_duel._shop_system.node_stock_gen))
				for c in _duel.node_pending_candidates():
					_check(String((c as Dictionary).get("kind", "")) != "shop",
						"N 节点 5 不含 shop 卡")
			# 固定节点（4/7/8/9；节点 1 章节头确认后直接进）：先出一张确认卡，点击才进。
			if not rn.is_choice_node() and node != RUN_NODES.OPENING_NODE:
				_check(_duel.hud.node_fork_visible() and _duel.hud._node_fork_cards.size() == 1,
					"B1 幕 %d 节点 %d 进入前一张确认卡" % [act, node])
				_duel.hud._on_node_fork_card_pressed(0)
				await _frames(3)
			if rn.is_choice_node():
				var auto: bool = int(rn.current_node().get("chosen", -1)) >= 0
				var cands: Array = _duel.node_pending_candidates()
				var is_rb: bool = node in RUN_NODES.REWARD_BATTLE_NODES
				if cands.is_empty():
					# 零合法方向：单张普通战斗确认卡，点击后进冻结敌人（原始 Draft）。
					_check(is_rb, "B1 幕 %d 节点 %d 空候选只允许出现在方向战" % [act, node])
					_check(_duel.hud.node_fork_visible() and _duel.hud._node_fork_cards.size() == 1,
						"B1 幕 %d 节点 %d 零方向显示确认卡" % [act, node])
					_duel.hud._on_node_fork_card_pressed(0)
					await _frames(3)
				elif auto:
					_check(cands.size() == 1, "B1 幕 %d 节点 %d 单候选直接进入（%d）" % [act, node, cands.size()])
				else:
					var ok_n := (cands.size() <= 2) if is_rb else (cands.size() >= 1 and cands.size() <= 3)
					_check(ok_n, "B1 幕 %d 节点 %d 候选数合法（%d）" % [act, node, cands.size()])
					if cands.size() == 1:
						_check(_duel.hud.node_fork_visible() and _duel.hud._node_fork_cards.size() == 1,
							"B1 幕 %d 节点 %d 单候选显示一张卡" % [act, node])
					if act == 1 and node == RUN_NODES.INTERLUDE_NODE:
						# B4：幕间候选生成后自动存档；读档回到同一候选。
						var before: Array = _duel.node_pending_candidates()
						var n_before: int = int(_duel.ROOMS.size())
						var idx_before: int = int(rn.index)
						_check(RUN_SAVE.has_save(), "B4 幕间候选生成后已自动存档")
						_check(RUN_SAVE.load_run(_duel), "B4 幕间读档成功")
						await _frames(3)
						_check(int(_duel.run_nodes.index) == idx_before
							and int(_duel.run_nodes.act) == 1,
							"B4 读档后节点位置不变（%d-%d）" % [int(_duel.run_nodes.act), int(_duel.run_nodes.index)])
						_check(int(_duel.ROOMS.size()) == n_before,
							"B4 读档后 ROOMS 数量不变（%d）" % int(_duel.ROOMS.size()))
						_check(_cmp(_duel.node_pending_candidates()) == _cmp(before),
							"B4 读档后幕间候选逐项一致")
						_check(_duel.in_interroom and int(_duel._chapter_pending_next_idx) < 0,
							"B4 读档后回到幕间选择")
						rn = _duel.run_nodes
					var pick := 0
					for i in cands.size():
						if String((cands[i] as Dictionary).get("kind", "")) == "shop":
							pick = i
							break
					_check(_duel.node_choose(pick), "B1 幕 %d 节点 %d 选择幕间 %d" % [act, node, pick])
					if act == 1:
						var frozen_before := _room_frozen()
						var cands_before := _cmp(_duel.node_pending_candidates())
						var tag_before: String = String(_duel.node_reward_tag)
						await _roundtrip("幕间选择后")
						_check(_cmp(_room_frozen()) == _cmp(frozen_before),
							"L 幕间选择后特殊房内容不重掷（%s / %s）" % [str(_room_frozen()), str(frozen_before)])
						_check(_cmp(_duel.node_pending_candidates()) == cands_before,
							"L 幕间选择后候选逐项一致")
						_check(_duel.node_reward_tag == tag_before, "L 幕间选择后方向字段一致")
			var kind := String(_duel.current_room.kind)
			act_kinds.append(kind)
			expected_rooms += 1
			_check(int(_duel.ROOMS.size()) == expected_rooms,
				"B1 幕 %d 节点 %d 只追加一间房（%d）" % [act, node, int(_duel.ROOMS.size())])
			if kind == "normal" or kind == "elite":
				if node in RUN_NODES.REWARD_BATTLE_NODES:
					_check(String(rn.current_node().get("reward_tag", "")) in RUN_NODES.REWARD_TAGS,
						"B1 幕 %d 节点 %d 方向战已绑定 reward_tag（%s）" % [act, node, rn.current_node().get("reward_tag", "")])
				if kind == "normal":
					var np := String(_duel.current_room.resource_path)
					_check(not seen_normals.has(np), "V3 普通怪整局不重复（幕 %d 节点 %d：%s）" % [act, node, np])
					seen_normals[np] = true
				else:
					var ep := String(_duel.current_room.resource_path)
					_check(not seen_elites.has(ep), "V3 精英整局不重复（幕 %d 节点 %d：%s）" % [act, node, ep])
					seen_elites[ep] = true
				var want_ria: int = int(DuelController.NODE_RIA_TABLE[act][node])
				_check(int(_duel.current_room_ria) == want_ria,
					"B2 幕 %d 节点 %d %s ria=%d（实为 %d）" % [act, node, kind, want_ria, int(_duel.current_room_ria)])
				var s: Dictionary = _duel._ante_scale(_duel.current_room, int(_duel.room_index))
				act_scales.append([float(s["hp_scale"]), float(s["atk_scale"]), int(_duel.current_room_ria), kind])
				total_battles += 1
			elif kind == "boss":
				_check(node == RUN_NODES.BOSS_NODE, "B1 幕 %d 节点 %d 是幕底 Boss" % [act, node])
				var want_boss_ria: int = int(DuelController.NODE_RIA_TABLE[act][RUN_NODES.BOSS_NODE])
				_check(int(_duel.current_room_ria) == want_boss_ria,
					"B2 幕 %d Boss ria=%d（实为 %d）" % [act, want_boss_ria, int(_duel.current_room_ria)])
				var sb: Dictionary = _duel._ante_scale(_duel.current_room, int(_duel.room_index))
				act_scales.append([float(sb["hp_scale"]), float(sb["atk_scale"]), int(_duel.current_room_ria), "boss"])
				total_battles += 1
				_check(not _duel._is_run_final(int(_duel.room_index)),
					"B1 幕 %d Boss 不是整局末尾（还有下一幕/最终 Boss）" % act)
			elif kind == "camp":
				_check(node == RUN_NODES.CAMP_NODE, "B1 幕 %d 节点 %d 是营地" % [act, node])
			# 固定节点（1/4/7/8/9）点卡进入后不再残留确认卡。
			if want_kind in ["battle", "elite", "camp", "boss"]:
				_check(not _duel.hud.node_fork_visible(),
					"B1 幕 %d 节点 %d 固定节点进入后收起确认卡（%s）" % [act, node, want_kind])
			var node_tag := String(rn.current_node().get("reward_tag", ""))
			if act == 1 and node in [1, 4, 8, 9]:
				var label: String = String({1: "节点 1 战前", 4: "精英战前", 8: "营地前", 9: "幕底 Boss 前"}[node])
				var b0 := _room_fingerprint()
				await _roundtrip(label)
				var b1 := _room_fingerprint()
				_check(b0["path"] == b1["path"] and b0["kind"] == b1["kind"]
					and b0["enemy"] == b1["enemy"] and b0["rooms"] == b1["rooms"]
					and b0["node"] == b1["node"] and b0["tag"] == b1["tag"],
					"L %s 读档逐字段一致（%s / %s）" % [label, str(b0), str(b1)])
			_rt_after_battle = ""
			_rt_camp_after = false
			if act == 1 and node == 4:
				_rt_after_battle = "精英战后"
			elif act == 1 and node == 9:
				_rt_after_battle = "幕底 Boss 战后"
			elif act == 3 and node == 9:
				_rt_after_battle = "第三幕 Boss 战后"
			elif act == 1 and node == 8:
				_rt_camp_after = true
			await _resolve_and_next()
			if kind in ["normal", "elite", "boss"]:
				if node in RUN_NODES.REWARD_BATTLE_NODES and kind == "normal":
					_check(_last_loot_tag == node_tag and _last_loot_tag in RUN_NODES.REWARD_TAGS,
						"B1 幕 %d 节点 %d 方向战战后 Draft 带同 tag（%s/%s）" % [act, node, _last_loot_tag, node_tag])
				else:
					_check(_last_loot_tag == "",
						"B1 幕 %d 节点 %d %s 战后奖励不带 tag（%s）" % [act, node, kind, _last_loot_tag])
			elif kind in ["shop", "event", "chest"]:
				_check(_duel.node_reward_tag == "" and String(rn.current_node().get("reward_tag", "")) == "",
					"B1 幕 %d 节点 %d %s 奖励不带 tag" % [act, node, kind])
			if node == NODES_PER_ACT and act < 3:
				_check(_duel._chapter_pending_next_idx >= 0, "B3 幕 %d 结束后先挂起章节头" % (act + 1))
				_check(_duel._chapter_intro != null and _duel._chapter_intro.visible,
					"B3 幕 %d 章节头可见" % (act + 1))
				_check(int(_duel.run_nodes.act) == act + 1,
					"B3 章节头对应即将进入的一幕（%d）" % int(_duel.run_nodes.act))
				await _confirm_chapter()
		# ---- E2：本幕配额 ----
		var shops := 0
		var chests := 0
		var events := 0
		var elites := 0
		var normals := 0
		var bosses := 0
		var camps := 0
		for k in act_kinds:
			match String(k):
				"shop": shops += 1
				"chest": chests += 1
				"event": events += 1
				"elite": elites += 1
				"normal": normals += 1
				"boss": bosses += 1
				"camp": camps += 1
		_check(shops + chests + events == 1, "E2 幕 %d 幕间只结算一种特殊房（%d）" % [act, shops + chests + events])
		_check(shops <= 1 and chests <= 1 and events <= 1, "E2 幕 %d 商店/宝箱/事件各 ≤1" % act)
		_check(normals == 4, "E2 幕 %d 普通战 4 场（%d）" % [act, normals])
		_check(elites == 2, "E2 幕 %d 精英 2 只必打（%d）" % [act, elites])
		_check(bosses == 1, "E2 幕 %d Boss 1 场（%d）" % [act, bosses])
		_check(camps == 1, "E2 幕 %d 营地 1 个（%d）" % [act, camps])
		_check(act_kinds.size() == 9, "E1 幕 %d 9 个节点（%d）" % [act, act_kinds.size()])

	# ---- V1：整局战斗数 ----
	_check(total_nodes == 27, "E1 三幕共 27 节点（%d）" % total_nodes)
	_check(total_battles == 21, "E1 三幕 21 场战斗（4+2+1）×3（%d）" % total_battles)
	_check(int(_duel.ROOMS.size()) == 28, "E1 三幕 27 节点 + 最终 Boss = 28 间房（%d）" % int(_duel.ROOMS.size()))
	_check(bool(_duel.current_room.final_boss), "E1 最终 Boss 已进入")
	_check(int(_duel.current_room_ria) == DuelController.NODE_RIA_FINAL,
		"B2 最终 Boss ria=8（实为 %d）" % int(_duel.current_room_ria))
	_check(int(_duel._run_room_total()) == 28, "E1 概览总房数 = 28（%d）" % int(_duel._run_room_total()))

	# ---- B4：中档爬坡契约（按幕 × 节点）----
	var step_hp: float = float(_duel.BALANCE.ante_room_step_hp)
	for a in range(1, 4):
		var rows: Array = node_scales[a]
		var normals: Array = []
		var elites: Array = []
		for row in rows:
			var kind := String(row[3])
			print("NODEFLOW|NODESCALE|act=%d|kind=%s|ria=%d|hp=%.8f|atk=%.8f" % [
				a, kind, int(row[2]), float(row[0]), float(row[1])])
			if kind == "normal":
				normals.append([int(row[2]), float(row[0])])
			elif kind == "elite":
				elites.append([int(row[2]), float(row[0])])
		_check(normals.size() == 4, "B4 幕 %d 普通战 4 场（%d）" % [a, normals.size()])
		_check(elites.size() == 2, "B4 幕 %d 精英 2 场（%d）" % [a, elites.size()])
		var row_t: Dictionary = DuelController.NODE_RIA_TABLE[a]
		# 普通节点顺序 1 → 2 → 3 → 6；逐项对表。
		var want_by_slot: Array = [int(row_t[1]), int(row_t[2]), int(row_t[3]), int(row_t[6])]
		for i in normals.size():
			_check(int(normals[i][0]) == int(want_by_slot[i]),
				"B4 幕 %d 普通第 %d 场 ria=%d（实为 %d）" % [a, i + 1, int(want_by_slot[i]), int(normals[i][0])])
		for i in range(1, normals.size()):
			var want_ratio_n: float = pow(step_hp, float(int(normals[i][0]) - int(normals[0][0])))
			var got_ratio_n: float = float(normals[i][1]) / float(normals[0][1])
			_check(is_equal_approx(got_ratio_n, want_ratio_n),
				"B4 幕 %d 普通 hp_scale 随 ria 递增（第 %d 场 %.6f vs %.6f）" % [a, i + 1, got_ratio_n, want_ratio_n])
		_check(int(row_t[6]) == int(row_t[1]) + 2,
			"B4 幕 %d 节点 6 比节点 1 高 2 档（%d vs %d）" % [a, int(row_t[6]), int(row_t[1])])
		if elites.size() == 2:
			_check(int(elites[0][0]) == int(row_t[4]) and int(elites[1][0]) == int(row_t[7]),
				"B4 幕 %d 精英 4/7 ria 对表（%d/%d）" % [a, int(elites[0][0]), int(elites[1][0])])
			_check(is_equal_approx(float(elites[1][1]), float(elites[0][1])),
				"B4 幕 %d 两个精英 hp_scale 同值（%.8f vs %.8f）" % [a, float(elites[1][1]), float(elites[0][1])])
		if not normals.is_empty() and not elites.is_empty():
			var want_ratio: float = pow(step_hp, float(int(row_t[4]) - int(row_t[1])))
			var got_ratio: float = float(elites[0][1]) / float(normals[0][1])
			_check(got_ratio >= want_ratio - 1e-9,
				"B4 幕 %d 精英/普通 hp_scale 比 %.6f ≥ %.6f（按新表档差）" % [a, got_ratio, want_ratio])

	var fb0 := _room_fingerprint()
	_check(bool(_duel.current_room.final_boss), "L 终局 Boss 前已在最终房")
	await _roundtrip("终局 Boss 前")
	var fb1 := _room_fingerprint()
	_check(fb0["path"] == fb1["path"] and fb0["kind"] == fb1["kind"]
		and fb0["enemy"] == fb1["enemy"] and fb0["rooms"] == fb1["rooms"]
		and fb0["tag"] == fb1["tag"] and bool(_duel.current_room.final_boss),
		"L 终局 Boss 前读档逐字段一致（%s / %s）" % [str(fb0), str(fb1)])
	await _resolve_and_next()
	_check(not RUN_SAVE.has_save(), "E1 通关最终 Boss 后无存档")
