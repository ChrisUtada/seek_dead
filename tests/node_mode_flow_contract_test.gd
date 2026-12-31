extends Node

# 十节点单带转轮流程契约（集成层，2026-12-27）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/node_mode_flow_contract_test.tscn

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")
const RUN_NODES = preload("res://scripts/systems/run_nodes.gd")
const SEED := 20261210

var _checks := 0
var _fails := 0
var _duel = null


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


static func _canon_num(v):
	if v is float and is_equal_approx(v, roundf(v)):
		return int(v)
	if v is Dictionary:
		var d := {}
		for k in v: d[String(k)] = _canon_num(v[k])
		return d
	if v is Array:
		var a: Array = []
		for x in v: a.append(_canon_num(x))
		return a
	return v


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
	# Sprint 6A 夹具：本契约覆盖三幕走完后进入真·最终 Boss，预置 12 常规首领击败记录（零 RNG、unbeaten 空不影响抽取）
	var nb_paths: Array[String] = _duel.regular_boss_paths()
	var nb_car: Dictionary = _duel.meta["career"] if _duel.meta.get("career", {}) is Dictionary else {}
	nb_car["bosses"] = nb_paths.duplicate()
	_duel.meta["career"] = nb_car
	if _duel._career != null:
		_duel._career._bosses.assign(nb_paths)
	_duel._confirm_loadout()
	await _frames(3)
	_duel.reel_system._timer.stop()
	_check(_duel.run_nodes != null, "B0 节点模式 run_nodes 已建立")
	_check(not _duel._chapter_intro.visible, "B3/S7 ACT1 开局零弹窗直进节点 1（不显示章节头）")

	var tbl: Dictionary = _duel.NODE_RIA_TABLE
	var expect_tbl := {
		1: {1: 2, 2: 2, 3: -1, 4: 3, 5: 4, 6: -1, 7: 4, 8: 4, 9: -1, 10: 5},
		2: {1: 3, 2: 3, 3: -1, 4: 4, 5: 5, 6: -1, 7: 5, 8: 5, 9: -1, 10: 6},
		3: {1: 4, 2: 4, 3: -1, 4: 5, 5: 6, 6: -1, 7: 6, 8: 6, 9: -1, 10: 7},
	}
	var tbl_ok := true
	for a in [1, 2, 3]:
		for k in 10:
			if int(tbl[a].get(k + 1, -999)) != int(expect_tbl[a][k + 1]):
				tbl_ok = false
	_check(tbl_ok, "B2 NODE_RIA_TABLE 与策划第 6 节逐项一致")

	var chapters_seen := []
	var guard := 0
	var final_boss_seen := false
	var rt_node1_done := false
	var rt_special_idle_done := false

	while guard < 400:
		guard += 1
		await _frames(1)
		if _duel._chapter_intro != null and _duel._chapter_intro.visible:
			var act_of_ch: int = int(_duel.run_nodes.act)
			if not chapters_seen.has(act_of_ch):
				chapters_seen.append(act_of_ch)
				_check(int(_duel.run_nodes.index) == 1, "B3 ACT%d 章节头挂起时节点号=1" % act_of_ch)
			_duel._chapter_intro.auto_continue("power")
			await _frames(3)
			continue
		if _duel.current_room != null and bool(_duel.current_room.final_boss):
			final_boss_seen = true
			_check(_duel.ROOMS.size() == 31 and _duel.node_ria_for(_duel.current_room) == 8,
				"B1 三幕后追加最终 Boss（ROOMS=%d，ria=%d）" % [_duel.ROOMS.size(), _duel.node_ria_for(_duel.current_room)])
			break

		var cr = _duel.current_room
		var ck := String(cr.kind) if cr != null else ""
		# ① 正在进行的特殊房/营地弹层优先处理（它们内部 in_interroom 也为 true）
		if ck == "shop" and _duel.hud.shop_screen_is_open():
			_check(_duel.run_nodes.entered_specials.has("shop"), "B1 特殊商店记入 entered_specials")
			_duel._linear_shop_leave()
			await _frames(3)
			continue
		if ck == "chest" and not _duel._linear_special_done:
			_duel._linear_chest_reveal()
			_duel._linear_chest_open()
			await _frames(3)
			continue
		if ck == "event" and not _duel._linear_special_done:
			var eid := String(_duel.event_instance().get("id", ""))
			_duel.event_abandon()
			await _frames(2)
			_check(_duel.run_nodes.event_seen_ids().has(eid) and not _duel.run_nodes.event_used_ids().has(eid),
				"B1 特殊事件放弃写 seen 不写 used（%s）" % eid)
			_duel._on_next_room_pressed()
			await _frames(3)
			continue
		if ck == "camp" and not _duel._linear_camp_done:
			_duel._linear_camp_rest()
			await _frames(3)
			_check(int(_duel.run_nodes.index) == 10 and _duel.hud.node_fork_visible(),
				"B1 营地结算后回到 Boss 单张确认卡")
			continue
		if ck in ["normal", "elite", "boss"] and not _duel.in_interroom:
			var ria_expect := int(tbl.get(int(cr.act), {}).get(int(cr.node_index), -2))
			_check(_duel.current_room_ria == ria_expect,
				"B2 房 %s ria 按节点 %d 取值（current=%d expect=%d）" % [ck, int(cr.node_index), int(_duel.current_room_ria), ria_expect])
			_duel.enemy_hp = 0
			_duel.game_state = DuelController.FlowState.PLAYING
			await _duel.turn_flow._settle_kill_async("NODEFLOW 测试击杀")
			await _frames(3)
			var lv: Dictionary = _duel._reward_system._loot_view
			_check(not lv.has("reward_tag") and not lv.has("reward_tag_applied"), "B1 战后 Draft 无 reward_tag")
			_duel._on_reward_skip_pressed()
			await _frames(4)
			if _duel.hud._special_dialog != null and _duel.hud._special_dialog.visible:
				_duel.hud.hide_special_room()
			continue

		# ② 节点歇页（转轮待机 / 单卡 / 继续按钮）
		if _duel.in_interroom and _duel.run_nodes != null:
			var rn = _duel.run_nodes
			var n: Dictionary = rn.current_node()
			if n.is_empty():
				_check(false, "B 节点表已结束但仍卡歇页")
				break
			if _duel.hud.interroom_next_btn != null and _duel.hud.interroom_next_btn.visible \
					and _duel._node_entered(n):
				_duel._on_next_room_pressed()
				await _frames(3)
				continue
			if _duel._node_entered(n):
				# 当前节点已进入但仍在歇页且无可用按钮：仅特殊弹层残留时给出失败并跳出，防空转
				_check(false, "B 已进入节点卡在歇页 node=%d kind=%s ck=%s shop_open=%s sp_done=%s" % [
					int(rn.index), String(n.kind), ck, str(_duel.hud.shop_screen_is_open()), str(_duel._linear_special_done)])
				break
			var nkind := String(n.kind)
			if nkind == "special_reel" and int(rn.index) == 3 and not rt_special_idle_done \
					and rn.route_reel != null and rn.route_reel.state == "idle":
				rt_special_idle_done = true
				var cells0: String = JSON.stringify(rn.route_reel.cells)
				var cache0: String = JSON.stringify(_canon_num(rn.act_special_cache))
				_check(RUN_SAVE.save_run(_duel, int(_duel.room_index)) and RUN_SAVE.load_run(_duel),
					"B4 节点 3 待机态自动/手动存档并读档成功")
				await _frames(3)
				_check(JSON.stringify(_duel.run_nodes.route_reel.cells) == cells0
					and JSON.stringify(_canon_num(_duel.run_nodes.act_special_cache)) == cache0
					and _duel.run_nodes.route_reel.state == "idle",
					"B4 读档恢复同一特殊房冻结条带与缓存（不重 Roll）")
				continue
			if not rn.is_reel_node() or not rn.reel_requires_spin():
				if not _duel.hud.node_fork_visible():
					_duel._refresh_interroom_entry()
					await _frames(2)
				_check(_duel.hud.node_fork_visible(), "B 固定/单结果节点展示单张确认卡（node=%d）" % int(rn.index))
				if not _duel.hud.node_fork_visible():
					break
				_duel.hud._on_node_fork_card_pressed(0)
				await _frames(3)
				continue
			if int(rn.index) == 1 and not rt_node1_done and int(rn.act) == 1:
				rt_node1_done = true
				_check(_duel.in_interroom and _duel.room_index == -1 and _duel.hud.route_reel_visible(),
					"B3 ACT1 章节头确认后进节点 1 转轮待机而非直接开战")
				_check(RUN_SAVE.save_block_reason(_duel) == "", "B4 节点 1 首个转轮前允许存档（room_index=-1）")
			_check(_duel.node_reel_spin(), "B 转轮 spin() 成功")
			rn.route_reel.advance(0.45 + 0.07 * float(int(rn.index)))
			_check(not _duel.node_reel_stop().is_empty(), "B 转轮 stop() 锁定成功")
			rn.route_reel.advance(0.2)
			_duel._on_route_reel_settled()
			await _frames(3)
			continue

		_check(false, "B 未处理的流程状态 ck=%s in_interroom=%s" % [ck, str(_duel.in_interroom)])
		break

	var per_act_counts := {1: {"normal": 0, "elite": 0, "boss": 0}, 2: {"normal": 0, "elite": 0, "boss": 0}, 3: {"normal": 0, "elite": 0, "boss": 0}}
	for rm in _duel.ROOMS:
		if bool(rm.final_boss):
			continue
		var a := int(rm.act)
		var k := String(rm.kind)
		if per_act_counts.has(a) and per_act_counts[a].has(k):
			per_act_counts[a][k] = int(per_act_counts[a][k]) + 1
	for a in [1, 2, 3]:
		_check(int(per_act_counts[a]["normal"]) == 4 and int(per_act_counts[a]["elite"]) == 2
			and int(per_act_counts[a]["boss"]) == 1,
			"E1 ACT%d 恰好 4 普通 + 2 精英 + 1 Boss（实 %s）" % [a, str(per_act_counts[a])])
		var idxs: Array = []
		for rm2 in _duel.ROOMS:
			if int(rm2.act) == a and not bool(rm2.final_boss):
				idxs.append(int(rm2.node_index))
		idxs.sort()
		_check(idxs == [1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
			"B1 ACT%d 精确依次生成节点 1..10 各一次（实 %s）" % [a, str(idxs)])
	_check(final_boss_seen, "B3 三幕 10 节点走完后进入最终 Boss")
	_check(chapters_seen == [2, 3], "B3/S7 ACT2/3 幕间圣所均展示并确认，ACT1 不弹（%s）" % str(chapters_seen))

	# 0 类合法特殊房自动跳过到下一节点，不补发、不生成房
	var rn_zero = RUN_NODES.new(_duel)
	rn_zero.begin_act(1)
	rn_zero.index = 3
	_duel.run_nodes = rn_zero
	_duel.run_nodes.act_special_cache = {"chest": {"special_kind": "chest", "category": "gold", "fallback_gold": 15}}
	_duel.run_nodes._special_cache_frozen = true
	_duel.run_nodes.entered_specials = ["chest", "event", "shop"]
	var rooms_before: int = _duel.ROOMS.size()
	_duel._node_present_current()
	_check(int(_duel.run_nodes.index) == 4 and _duel.ROOMS.size() == rooms_before,
		"P0 特殊房 0 类合法自动跳过到节点 4 且不生成房/补发奖励")
