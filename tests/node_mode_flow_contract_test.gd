extends Node

# ============================================================================
# 体验单（2026-12-11）B 组：节点模式接管 ROOMS（集成层，含一次完整三幕 + 最终 Boss）
#
# B1 结构：开关打开后 ROOMS 逐步生成；每幕 10 节点（1 固定普通战 / 2..8 岔路 / 9 营地 / 10 Boss）；
#    三幕 + 最终 Boss；开局不再铺满（首个节点前 ROOMS 为空、room_index = -1）。
# A1/A2/A3：节点 1 无候选直接进普通战；精英最早节点 2；节点 2–3 候选必含普通战。
# B2 强度（2026-12-11 B 组重定）：节点模式固定强度档，不再按幕内战斗序号爬升——
#    普通 2 / 精英 4 / Boss 5 / 最终 Boss 6；营地与特殊房不套 ante。
#    同幕同类型必须同值；精英比同幕普通高 ≥2 档（ria 4 vs 2）。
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
const RUN_NODES = preload("res://scripts/systems/run_nodes.gd")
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


# 体验单 2026-12-11 ①：测试机器人优先选战斗房，验证「每幕 5 场非 Boss 战斗」。
# 普通战优先，其次是精英；都不在时避开商店，最后才接受商店。
func _choose_next() -> int:
	var cands: Array = _duel.node_pending_candidates()
	for want in ["normal", "elite"]:
		for i in cands.size():
			if String((cands[i] as Dictionary).get("kind", "")) == want:
				return i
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
		await _frames(4)
		# ④：战斗结算后歇页直接推进到下一节点（岔路出卡 / 固定节点进房），不再点「下一房」。
	elif kind == "chest":
		_duel._linear_chest_reveal()
		var chest_node_before: int = int(_duel.run_nodes.index)
		_duel._linear_chest_open()
		await _frames(3)   # 宝箱自动推进到下一节点
		_check(int(_duel.run_nodes.index) != chest_node_before or not _duel.in_interroom,
			"P0 宝箱结算后自动推进，不卡在歇页")
	elif kind == "event":
		_duel._linear_event_skip()
		await _frames(2)
		# P0：事件房是 choice 节点；chosen >= 0 后仍必须出现「继续」入口。
		_check(_duel.hud.interroom_next_btn.visible and _duel.hud.interroom_next_btn.text == "继续",
			"P0 事件结算后出现「继续」按钮")
		_duel.hud.interroom_next_btn.pressed.emit()
		await _frames(3)
	elif kind == "camp":
		_duel._linear_camp_continue()
		await _frames(2)
		_duel._on_next_room_pressed()
		await _frames(3)
	elif kind == "shop":
		_duel._linear_shop_leave()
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

	# ---- B1：开局不铺满；章节头先于第一个节点 ----
	_check(_duel.ROOMS.is_empty(), "B1 开局 ROOMS 为空（未铺满）")
	_check(int(_duel.room_index) == -1, "B1 开局 room_index = -1（尚无房）")
	_check(_duel._chapter_pending_next_idx >= 0, "B3 开局先挂起章节头")
	_check(_duel._chapter_intro != null and _duel._chapter_intro.visible, "B3 章节头可见")
	_check(int(_duel.run_nodes.index) == RUN_NODES.OPENING_NODE, "A1 开局停在节点 1（%d）" % int(_duel.run_nodes.index))
	_check(String(_duel.run_nodes.current_node().get("kind", "")) == "battle",
		"A1 节点 1 类型固定为 battle（%s）" % String(_duel.run_nodes.current_node().get("kind", "")))
	_check(_duel.node_pending_candidates().is_empty(), "A4① 节点 1 无候选（不出卡）")
	_check(_duel.ROOMS.is_empty(), "B3 章节头期间未提前生成房间")
	await _confirm_chapter()
	_check(_duel._chapter_pending_next_idx < 0, "B3 章节头确认后解除挂起")
	_check(not _duel.in_interroom, "A4① 确认后直接进节点 1 普通战（不经歇期三选一）")
	_check(String(_duel.current_room.kind) == "normal", "A1 节点 1 直接进入普通战房（%s）" % String(_duel.current_room.kind))
	_check(int(_duel.ROOMS.size()) == 1, "A4① 节点 1 只追加一间房（%d）" % int(_duel.ROOMS.size()))

	var total_nodes := 0
	var expected_rooms := 0
	var total_battles := 0
	var node_scales := {}   # act -> [[hp, atk, ria], ...]（含 Boss）
	var normal_seq: Array = []
	var seen_normals := {}
	for act in range(1, 4):
		var act_kinds: Array = []
		var act_battles := 0   # 本幕已打战斗数（含 Boss 前累计）
		var act_scales: Array = []
		var act_used_normal := -1   # 末个岔路时的普通战已选数（advance 进下一幕后会被重置）
		node_scales[act] = act_scales
		for node in range(1, NODES_PER_ACT + 1):
			total_nodes += 1
			var rn = _duel.run_nodes
			_check(int(rn.act) == act and int(rn.index) == node,
				"B1 幕 %d 当前节点 %d（实为 %d-%d）" % [act, node, int(rn.act), int(rn.index)])
			if node == RUN_NODES.OPENING_NODE:
				# A1/A4①：固定普通战，无候选、无卡片；章节头确认即直接进入。
				_check(not rn.is_choice_node(), "A1 幕 %d 节点 1 不是岔路" % act)
				_check(_duel.node_pending_candidates().is_empty(), "A4① 幕 %d 节点 1 无候选" % act)
				var okind := String(_duel.current_room.kind)
				_check(okind == "normal", "A1 幕 %d 节点 1 为普通战（%s）" % [act, okind])
				act_kinds.append(okind)
				expected_rooms += 1
				_check(int(_duel.ROOMS.size()) == expected_rooms,
					"B1 固定节点只追加一间房（%d）" % int(_duel.ROOMS.size()))
				var onp := String(_duel.current_room.resource_path)
				_check(not seen_normals.has(onp), "V3 节点 1 普通怪不重复（幕 %d：%s）" % [act, onp])
				seen_normals[onp] = true
				normal_seq.append("a%d:%s" % [act, onp.get_file()])
				# B2：节点 1 也是普通战档 → ria 2（固定档，不随位置变）。
				_check(int(_duel.current_room_ria) == DuelController.NODE_RIA_NORMAL,
					"B2 幕 %d 节点 1 普通 ria=2（实为 %d）" % [act, int(_duel.current_room_ria)])
				var s1: Dictionary = _duel._ante_scale(_duel.current_room, int(_duel.room_index))
				act_scales.append([float(s1["hp_scale"]), float(s1["atk_scale"]),
					int(_duel.current_room_ria), okind, false])
				_check(int((rn.used as Dictionary).get("normal", 0)) == 0,
					"A4② 节点 1 战斗不计入岔路普通战已选数（%d）" % int((rn.used as Dictionary).get("normal", 0)))
				act_battles += 1
				total_battles += 1
			elif node <= CHOICE_NODES:
				# A2：精英最早出现在节点 2，节点 1 不可能有候选。
				_check(node >= RUN_NODES.ELITE_FIRST_NODE, "A2 幕 %d 节点 %d 仍在岔路区（≥2）" % [act, node])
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
					if node in RUN_NODES.FORCED_NORMAL_NODES:
						# A3：节点 2–3 每屏候选必含「普通战」（仍 3 张）。
						var has_normal := false
						for c in cands:
							if String((c as Dictionary).get("kind", "")) == "normal":
								has_normal = true
						_check(has_normal, "A3 幕 %d 节点 %d 候选必含普通战" % [act, node])
						_check(cands.size() == 3, "A3 幕 %d 节点 %d 仍为 3 张候选（%d）" % [act, node, cands.size()])
				if node == 3 and act == 1 and not auto:
					await _check_fork_reload("B4 幕1节点3")
					# 读档后候选仍在，继续走同一个岔路
					_check(_duel.node_pending_candidates().size() >= 1, "B4 读档后仍可继续选择")
				if not auto:
					var pick := _choose_next()
					_check(pick >= 0 and _duel.node_choose(pick), "B1 幕 %d 节点 %d 选择成功" % [act, node])
				var kind := String(_duel.current_room.kind)
				act_kinds.append(kind)
				expected_rooms += 1
				_check(int(_duel.ROOMS.size()) == expected_rooms,
					"B1 每节点只追加一间房（%d）" % int(_duel.ROOMS.size()))
				if node == CHOICE_NODES:
					act_used_normal = int((rn.used as Dictionary).get("normal", 0))
				if kind == "normal" or kind == "elite":
					if kind == "normal":
						# ② 固定种子整局：普通怪互不重复（按 room_path）。
						var np := String(_duel.current_room.resource_path)
						_check(not seen_normals.has(np), "V3 普通怪不重复（幕 %d 节点 %d：%s）" % [act, node, np])
						seen_normals[np] = true
						normal_seq.append("a%d:%s" % [act, np.get_file()])
					# B2：固定强度档——普通 2 / 精英 4。
					var want_ria: int = DuelController.NODE_RIA_NORMAL if kind == "normal" else DuelController.NODE_RIA_ELITE
					_check(int(_duel.current_room_ria) == want_ria,
						"B2 幕 %d 节点 %d %s ria=%d（实为 %d）" % [act, node, kind, want_ria, int(_duel.current_room_ria)])
					var s: Dictionary = _duel._ante_scale(_duel.current_room, int(_duel.room_index))
					act_scales.append([float(s["hp_scale"]), float(s["atk_scale"]),
						int(_duel.current_room_ria), kind, false])
					act_battles += 1
					total_battles += 1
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
					# B2：Boss 固定 ria 5（与幕无关）。
					_check(int(_duel.current_room_ria) == DuelController.NODE_RIA_BOSS,
						"B2 幕 %d Boss ria=5（实为 %d）" % [act, int(_duel.current_room_ria)])
					var sb: Dictionary = _duel._ante_scale(_duel.current_room, int(_duel.room_index))
					act_scales.append([float(sb["hp_scale"]), float(sb["atk_scale"]),
						int(_duel.current_room_ria), "boss", false])
					act_battles += 1
					total_battles += 1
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
		var normals := 0
		for k in act_kinds:
			match String(k):
				"shop": shops += 1
				"chest": chests += 1
				"event": events += 1
				"elite": elites += 1
				"normal": normals += 1
		_check(shops <= 1, "E2 幕 %d 商店 ≤1（%d）" % [act, shops])
		_check(chests <= 1, "E2 幕 %d 宝箱 ≤1（%d）" % [act, chests])
		_check(events <= 1, "E2 幕 %d 事件 ≤1（%d）" % [act, events])
		_check(elites == 2, "E2 幕 %d 精英 2 只必打（%d）" % [act, elites])
		_check(normals >= 3 and normals <= 6,
			"V1 幕 %d 普通战 3..6 场（%d；§13 特殊房被跳过后普通战可上浮）" % [act, normals])
		# A4②：节点 1 的固定战占 3 场保底之一；§13 起岔路侧不再封顶（下限 2）。
		_check(act_used_normal >= 2 and act_used_normal <= 5,
			"A4② 幕 %d 岔路普通战已选数 2..5（%d）" % [act, act_used_normal])
		_check(act_battles >= 6 and act_battles <= 9,
			"V1 幕 %d 战斗数含 Boss 6..9（%d）" % [act, act_battles])

	# ---- ② 整局普通怪序列（固定种子实测；供回报 §2）----
	print("NODEFLOW|NORMALSEQ " + JSON.stringify(normal_seq))
	_check(seen_normals.size() >= 9 and seen_normals.size() <= 18,
		"V3 整局普通怪 9..18 只互不重复（%d）" % seen_normals.size())

	# ---- V1：整局战斗数（含每幕 Boss 与最终 Boss）----
	_check(total_battles >= 18 and total_battles <= 27,
		"V1 三幕战斗数（含 Boss）18..27（%d）" % total_battles)

	# ---- 最终 Boss ----
	_check(total_nodes == 30, "E1 三幕共 30 节点（%d）" % total_nodes)
	_check(int(_duel.ROOMS.size()) == 31, "E1 三幕 30 节点 + 最终 Boss = 31 间房（%d）" % int(_duel.ROOMS.size()))
	_check(bool(_duel.current_room.final_boss), "E1 最终 Boss 已进入")
	_check(int(_duel.current_room_ria) == DuelController.NODE_RIA_FINAL,
		"B2 最终 Boss ria=6（实为 %d）" % int(_duel.current_room_ria))
	var sf: Dictionary = _duel._ante_scale(_duel.current_room, int(_duel.room_index))
	(node_scales[3] as Array).append([float(sf["hp_scale"]), float(sf["atk_scale"]),
		int(_duel.current_room_ria), "boss", true])
	_check(_duel._is_run_final(int(_duel.room_index)), "E1 最终 Boss 是整局末尾")
	_check(int(_duel._run_room_total()) == 31, "E1 概览总房数 = 31（%d）" % int(_duel._run_room_total()))

	# ---- B4：固定强度档契约（节点模式不再与旧线性模式逐场对齐）----
	# ① 同幕同类型 hp_scale 完全同值（不随节点位置爬升）。
	# ② 精英 hp_scale 比同幕普通高 ≥2 档（ria 4 vs 2）。
	var step_hp: float = float(_duel.BALANCE.ante_room_step_hp)
	for a in range(1, 4):
		var rows: Array = node_scales[a]
		var normals_hp: Array = []
		var elites_hp: Array = []
		var boss_ria := -1
		var final_ria := -1
		for row in rows:
			var kind := String(row[3])
			var ria := int(row[2])
			print("NODEFLOW|NODESCALE|act=%d|kind=%s|ria=%d|hp=%.8f|atk=%.8f|final=%s" % [
				a, kind, ria, float(row[0]), float(row[1]), str(bool(row[4]))])
			if kind == "normal":
				normals_hp.append(float(row[0]))
			elif kind == "elite":
				elites_hp.append(float(row[0]))
			elif kind == "boss" and bool(row[4]):
				final_ria = ria
			elif kind == "boss":
				boss_ria = ria
		_check(normals_hp.size() >= 3 and normals_hp.size() <= 6,
			"B4① 幕 %d 普通战 3..6 场（%d）" % [a, normals_hp.size()])
		_check(elites_hp.size() == 2, "B4① 幕 %d 精英 2 场（%d）" % [a, elites_hp.size()])
		for i in range(1, normals_hp.size()):
			_check(is_equal_approx(float(normals_hp[i]), float(normals_hp[0])),
				"B4① 幕 %d 普通战 hp_scale 同值（%.8f vs %.8f）" % [a, float(normals_hp[i]), float(normals_hp[0])])
		for i in range(1, elites_hp.size()):
			_check(is_equal_approx(float(elites_hp[i]), float(elites_hp[0])),
				"B4① 幕 %d 精英 hp_scale 同值（%.8f vs %.8f）" % [a, float(elites_hp[i]), float(elites_hp[0])])
		_check(boss_ria == DuelController.NODE_RIA_BOSS, "B4① 幕 %d Boss ria=5（%d）" % [a, boss_ria])
		if not normals_hp.is_empty() and not elites_hp.is_empty():
			var want_ratio: float = pow(step_hp, float(DuelController.NODE_RIA_ELITE - DuelController.NODE_RIA_NORMAL))
			var got_ratio: float = float(elites_hp[0]) / float(normals_hp[0])
			_check(got_ratio >= want_ratio - 1e-9,
				"B4② 幕 %d 精英/普通 hp_scale 比 %.6f ≥ %.6f（≥2 档）" % [a, got_ratio, want_ratio])
		if a == 3:
			_check(final_ria == DuelController.NODE_RIA_FINAL, "B2 最终 Boss ria=6（%d）" % final_ria)
	_check(total_battles + 1 >= 19 and total_battles + 1 <= 28,
		"V1 整局战斗数（含最终 Boss）19..28（%d）" % (total_battles + 1))
	var end_normals := int((_duel.run_nodes.used as Dictionary).get("normal", 0))
	_check(end_normals >= RUN_NODES.NORMALS_PER_ACT - RUN_NODES.FIXED_NORMALS_PER_ACT
		and end_normals <= RUN_NODES.CHOICE_NODES,
		"V1/A4② 末幕岔路普通战已选数 ≥ 保底 2 且 ≤ 岔路数（%d）" % end_normals)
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
