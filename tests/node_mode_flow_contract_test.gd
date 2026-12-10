extends Node

# ============================================================================
# 体验单（2026-12-11）B 组：节点模式接管 ROOMS（集成层，含一次完整三幕 + 最终 Boss）
#
# B1 结构：开关打开后 ROOMS 逐步生成；每幕 10 节点（1..8 岔路 / 9 营地 / 10 Boss）；
#    三幕 + 最终 Boss；开局不再铺满（首个岔路前 ROOMS 为空、room_index = -1）。
# B2 强度：节点 1..8 → ria 0..6（末个岔路封顶 6）；营地不参与；Boss 固定 7。
# B3 顺序：进入新一幕 → 章节头（含幕间锻魂）→ 确认 → 该幕第一个岔路；
#    章节头挂起期间不进房、不叠加三选一。
# B4 存档：岔路候选生成后、选择前自动存档；进入每间房前自动存档；读档回到同一岔路。
# E1/E2 结构/配额：营地恒 9、Boss 恒 10；商店/宝箱/事件各 ≤1；精英 2 只。
#
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/node_mode_flow_contract_test.tscn
# 隔离 APPDATA 运行。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")
const SEED := 20261210
const NODES_PER_ACT := 10
const CHOICE_NODES := 8

var _checks := 0
var _fails := 0
var _duel = null
var _act1_elite: RoomData = null
var _act1_elite_ria := -1
var _act1_elite_node := -1
var _act1_boss: RoomData = null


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


func _choose_non_shop() -> int:
	var cands: Array = _duel.node_pending_candidates()
	for i in cands.size():
		if String((cands[i] as Dictionary).get("kind", "")) != "shop":
			return i
	return 0 if not cands.is_empty() else -1


func _resolve_and_next() -> void:
	var kind := String(_duel.current_room.kind)
	if kind in ["normal", "elite", "boss"]:
		_duel.enemy_hp = 0
		_duel.game_state = DuelController.FlowState.PLAYING
		await _duel.turn_flow._settle_kill_async("NODEFLOW 测试强制击杀")
		await _frames(3)
		_duel._on_reward_skip_pressed()   # 普通战 → 跳过战后；Boss → finish_room
		await _frames(2)
		_duel._on_next_room_pressed()
		await _frames(3)
	elif kind == "chest":
		_duel._linear_chest_reveal()
		_duel._linear_chest_open()
		await _frames(3)   # 宝箱自动推进到下一节点
	elif kind == "event":
		_duel._linear_event_skip()
		await _frames(2)
		_duel._on_next_room_pressed()
		await _frames(3)
	elif kind == "camp":
		_duel._linear_camp_continue()
		await _frames(2)
		_duel._on_next_room_pressed()
		await _frames(3)


# 当前岔路候选的存档往返：读档后候选、节点位置、ROOMS 数量都不变。
func _check_fork_reload(tag: String) -> void:
	var before: Array = _duel.node_pending_candidates()
	var n_before: int = int(_duel.ROOMS.size())
	var idx_before: int = int(_duel.run_nodes.index)
	var act_before: int = int(_duel.run_nodes.act)
	_check(RUN_SAVE.has_save(), "%s 岔路候选生成后已自动存档" % tag)
	_check(RUN_SAVE.load_run(_duel), "%s 读档成功" % tag)
	await _frames(3)
	_check(int(_duel.run_nodes.index) == idx_before and int(_duel.run_nodes.act) == act_before,
		"%s 读档后节点位置不变（%d-%d）" % [tag, int(_duel.run_nodes.act), int(_duel.run_nodes.index)])
	_check(int(_duel.ROOMS.size()) == n_before, "%s 读档后 ROOMS 数量不变（%d）" % [tag, int(_duel.ROOMS.size())])
	_check(_cmp(_duel.node_pending_candidates()) == _cmp(before), "%s 读档后岔路候选逐项一致" % tag)
	_check(_duel.in_interroom and int(_duel._chapter_pending_next_idx) < 0,
		"%s 读档后回到歇期三选一（未被章节头拦截）" % tag)


func _run() -> void:
	await _boot()
	if _duel.run_nodes == null:
		_check(false, "B 前置：开关打开后节点状态机存在")
		return

	# ---- B1：开局不铺满；章节头先于第一个岔路 ----
	_check(_duel.ROOMS.is_empty(), "B1 开局 ROOMS 为空（未铺满）")
	_check(int(_duel.room_index) == -1, "B1 开局 room_index = -1（尚无房）")
	_check(_duel._chapter_pending_next_idx >= 0, "B3 开局先挂起章节头")
	_check(_duel._chapter_intro != null and _duel._chapter_intro.visible, "B3 章节头可见")
	_check(_duel.node_pending_candidates().size() >= 1, "B1 第一个岔路候选已生成（未展示）")
	_check(_duel.ROOMS.is_empty(), "B3 章节头期间未提前生成房间")
	await _confirm_chapter()
	_check(_duel._chapter_pending_next_idx < 0, "B3 章节头确认后解除挂起")
	_check(_duel.in_interroom, "B3 确认后进入歇期三选一")
	_check(_duel.ROOMS.is_empty(), "B3 确认后仍未生成房间（等玩家选择）")

	var total_nodes := 0
	var expected_rooms := 0
	for act in range(1, 4):
		var act_kinds: Array = []
		for node in range(1, NODES_PER_ACT + 1):
			total_nodes += 1
			var rn = _duel.run_nodes
			_check(int(rn.act) == act and int(rn.index) == node,
				"B1 幕 %d 当前节点 %d（实为 %d-%d）" % [act, node, int(rn.act), int(rn.index)])
			if node <= CHOICE_NODES:
				var cands: Array = _duel.node_pending_candidates()
				var auto: bool = int(_duel.run_nodes.current_node().get("chosen", -1)) >= 0
				if auto:
					# C2：单候选（强制精英）不弹选择界面，候选生成即直接进入。
					_check(cands.size() == 1, "C2 幕 %d 节点 %d 单候选直接进入（%d）" % [act, node, cands.size()])
				else:
					_check(cands.size() >= 1 and cands.size() <= 3,
						"B1 幕 %d 节点 %d 候选数 1..3（%d）" % [act, node, cands.size()])
					_check(not _duel.ROOMS.is_empty() or int(_duel.room_index) == -1,
						"B1 幕 %d 节点 %d 选择前未生成该房" % [act, node])
				if node == 3 and act == 1 and not auto:
					await _check_fork_reload("B4 幕1节点3")
					# 读档后候选仍在，继续走同一个岔路
					_check(_duel.node_pending_candidates().size() >= 1, "B4 读档后仍可继续选择")
				if not auto:
					var pick := _choose_non_shop()
					_check(pick >= 0 and _duel.node_choose(pick), "B1 幕 %d 节点 %d 选择成功" % [act, node])
				var kind := String(_duel.current_room.kind)
				act_kinds.append(kind)
				expected_rooms += 1
				_check(int(_duel.ROOMS.size()) == expected_rooms,
					"B1 每节点只追加一间房（%d）" % int(_duel.ROOMS.size()))
				if kind == "normal" or kind == "elite":
					var want_ria: int = mini(node - 1, 6)
					_check(int(_duel.current_room_ria) == want_ria,
						"B2 幕 %d 节点 %d %s ria=%d（实为 %d）" % [act, node, kind, want_ria, int(_duel.current_room_ria)])
					if act == 1 and kind == "elite" and _act1_elite == null:
						_act1_elite = _duel.current_room
						_act1_elite_ria = int(_duel.current_room_ria)
						_act1_elite_node = node
			else:
				# 营地 / Boss：推进时已自动生成并进入
				var nk := String(_duel.current_room.kind)
				act_kinds.append(nk)
				expected_rooms += 1
				_check(int(_duel.ROOMS.size()) == expected_rooms,
					"B1 固定节点追加一间房（%d）" % int(_duel.ROOMS.size()))
				if node == 9:
					_check(nk == "camp", "B1 幕 %d 节点 9 恒为营地（%s）" % [act, nk])
				else:
					_check(nk == "boss", "B1 幕 %d 节点 10 恒为 Boss（%s）" % [act, nk])
					_check(int(_duel.current_room_ria) == 7,
						"B2 幕 %d Boss ria=7（实为 %d）" % [act, int(_duel.current_room_ria)])
					if act == 1:
						_act1_boss = _duel.current_room
					_check(not _duel._is_run_final(int(_duel.room_index)),
						"B1 幕 %d Boss 不是整局末尾（还有下一幕/最终 Boss）" % act)
			# 结算当前节点并推进
			await _resolve_and_next()
			if node == NODES_PER_ACT and act < 3:
				# B3：章节头先出，确认后才显示下一幕第一个岔路
				_check(_duel._chapter_pending_next_idx >= 0, "B3 幕 %d 结束后先挂起章节头" % (act + 1))
				_check(_duel._chapter_intro != null and _duel._chapter_intro.visible,
					"B3 幕 %d 章节头可见" % (act + 1))
				_check(int(_duel.run_nodes.act) == act + 1, "B3 章节头对应即将进入的一幕（%d）" % int(_duel.run_nodes.act))
				_check(int(_duel.ROOMS.size()) == expected_rooms, "B3 章节头期间未生成下一幕房间")
				await _confirm_chapter()
				_check(_duel._chapter_pending_next_idx < 0, "B3 幕 %d 章节头确认后解除挂起" % (act + 1))
		# ---- E2：本幕配额 ----
		var shops := 0
		var chests := 0
		var events := 0
		var elites := 0
		for k in act_kinds:
			match String(k):
				"shop": shops += 1
				"chest": chests += 1
				"event": events += 1
				"elite": elites += 1
		_check(shops <= 1, "E2 幕 %d 商店 ≤1（%d）" % [act, shops])
		_check(chests <= 1, "E2 幕 %d 宝箱 ≤1（%d）" % [act, chests])
		_check(events <= 1, "E2 幕 %d 事件 ≤1（%d）" % [act, events])
		_check(elites == 2, "E2 幕 %d 精英 2 只必打（%d）" % [act, elites])

	# ---- B2 对照表：同一 Boss / 同一精英在不同 ria 口径下的缩放（act1 步长取 BALANCE）----
	var step_hp: float = float(_duel.BALANCE.ante_room_step_hp)
	var step_atk: float = float(_duel.BALANCE.ante_room_step_atk)
	if _act1_boss != null:
		var bhp: int = _act1_boss.hp if _act1_boss.hp > 0 else int(_act1_boss.archetype.hp_base)
		var batk: int = _act1_boss.atk if _act1_boss.atk > 0 else int(_act1_boss.archetype.atk_base)
		print("NODEFLOW|METRIC boss=%s base=%d/%d legacy_ria=5 hp_scale=%.4f hp=%d | naive_ria=9 hp_scale=%.4f hp=%d | node_ria=7 hp_scale=%.4f hp=%d" % [
			String(_act1_boss.name), bhp, batk,
			pow(step_hp, 5), int(round(bhp * pow(step_hp, 5))),
			pow(step_hp, 9), int(round(bhp * pow(step_hp, 9))),
			pow(step_hp, 7), int(round(bhp * pow(step_hp, 7)))])
	if _act1_elite != null:
		var ehp: int = _act1_elite.hp if _act1_elite.hp > 0 else int(_act1_elite.archetype.hp_base)
		var eatk: int = _act1_elite.atk if _act1_elite.atk > 0 else int(_act1_elite.archetype.atk_base)
		var naive_ria: int = maxi(_act1_elite_node - 1, 0)
		print("NODEFLOW|METRIC elite=%s node=%d base=%d/%d node_ria=%d hp_scale=%.4f hp=%d atk_scale=%.4f atk=%d | naive_ria=%d hp_scale=%.4f hp=%d" % [
			String(_act1_elite.name), _act1_elite_node, ehp, eatk, _act1_elite_ria,
			pow(step_hp, _act1_elite_ria), int(round(ehp * pow(step_hp, _act1_elite_ria))),
			pow(step_atk, _act1_elite_ria), int(round(eatk * pow(step_atk, _act1_elite_ria))),
			naive_ria, pow(step_hp, naive_ria), int(round(ehp * pow(step_hp, naive_ria)))])

	# ---- 最终 Boss ----
	_check(total_nodes == 30, "E1 三幕共 30 节点（%d）" % total_nodes)
	_check(int(_duel.ROOMS.size()) == 31, "E1 三幕 30 节点 + 最终 Boss = 31 间房（%d）" % int(_duel.ROOMS.size()))
	_check(bool(_duel.current_room.final_boss), "E1 最终 Boss 已进入")
	_check(int(_duel.current_room_ria) == 7, "B2 最终 Boss ria=7（实为 %d）" % int(_duel.current_room_ria))
	_check(_duel._is_run_final(int(_duel.room_index)), "E1 最终 Boss 是整局末尾")
	_check(int(_duel._run_room_total()) == 31, "E1 概览总房数 = 31（%d）" % int(_duel._run_room_total()))
	await _resolve_and_next()
	_check(not RUN_SAVE.has_save(), "E1 通关最终 Boss 后无存档")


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
