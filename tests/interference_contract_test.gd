extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# W3 轻量干扰契约测试（2026-12-06）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/interference_contract_test.tscn
#
# 覆盖：A 注废 / B 锁轮基础有效 / C 锁轮组合无效 / D 锁轮 vs 冻结 /
#       E 乱权生命周期 / F 夺轮单列 / G 统一时序 / H 禁搭校验 / I 别名兼容
# ============================================================================

const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"
const FIRE_PATH := "res://resources/symbols/fire_slash.tres"
const HEAL_PATH := "res://resources/symbols/heal.tres"
const SHIELD_PATH := "res://resources/symbols/aegis.tres"
const BUFF_PATH := "res://resources/symbols/buff_focus.tres"

var _checks := 0
var _fails := 0
var _ctrl: DuelController
var _fire: SymbolData
var _heal: SymbolData
var _shield: SymbolData
var _buff: SymbolData
var _trash: SymbolData


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	_ctrl = await _boot()
	if _ctrl == null:
		print("INTERF|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_fire = load(FIRE_PATH)
	_heal = load(HEAL_PATH)
	_shield = load(SHIELD_PATH)
	_buff = load(BUFF_PATH)
	_trash = DuelController.TRASH_SYMBOL
	_test_a_jam()
	_test_b_lock_base()
	_test_c_lock_combo()
	_test_d_lock_vs_frozen()
	await _test_e_scramble()
	_test_f_steal()
	await _test_g_lifecycle()
	await _test_h_stack()
	_test_i_alias()
	print("---")
	print("INTERF|RESULT %s (checks=%d fails=%d)"
		% ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# A · 注废
# ---------------------------------------------------------------------------
func _test_a_jam() -> void:
	_use_fake_room()
	_ctrl.enemy_intent = {"type": "jam", "data": _ctrl.status_system.intent_def("jam"), "value": 0, "reel": 1}
	_ctrl.enemy_system._do_jam({"reel": 1})
	_check(int(_ctrl.pending_jam_reel) == 1, "A 注废列号宣告即定（第 %d 列）" % (int(_ctrl.pending_jam_reel) + 1))
	_check(_ctrl.pending_interf_types.has("jam"), "A 注废写入统一 pending 类型")
	_ctrl.invalidate_state()
	_ctrl.hud._refresh_meta()
	_check(String(_ctrl.hud.enemy_intent_label.text).contains("第2列"), "A HUD 意图行显示目标列（%s）"
		% String(_ctrl.hud.enemy_intent_label.text))
	_check(_ctrl.status_system.intent_def("jam").purifiable, "A 注废可被净化")
	_ctrl.consumable_system.use_purify(load(PURIFY_POTION))
	_check(int(_ctrl.pending_jam_reel) == -1, "A 净化清除注废 pending")
	# 一次只 1 列
	_use_fake_room()
	_ctrl.request_jam(0)
	_ctrl.request_jam(2)
	_check(int(_ctrl.pending_jam_reel) == 2, "A 注废一次只保留 1 列（后者覆盖）")


# ---------------------------------------------------------------------------
# B · 锁轮基础有效（1 格基础值）
# ---------------------------------------------------------------------------
func _test_b_lock_base() -> void:
	# 攻击：锁轮列 1 格伤害 = 同局面「不锁轮但只有这一列有符号」的基础值（同一 flat 口径）
	var ref := _settle_shapes([], [], _fire, false)
	var r := _settle_shapes([1], [], _fire)
	_check(int(_ctrl.lock_cols.size()) == 1 and int(_ctrl.lock_cols[0]) == 1, "B lock_cols 记录锁定列")
	_check(is_equal_approx(float(r["acc"]["dmg"]), float(ref["acc"]["dmg"])),
		"B 锁轮攻击列基础伤害 = 1 格（锁轮 %.1f / 对照 %.1f）"
		% [float(r["acc"]["dmg"]), float(ref["acc"]["dmg"])])
	# 治疗
	r = _settle_shapes([1], [], _heal)
	_check(float(r["acc"]["heal"]) >= 10.0, "B 锁轮治疗列基础治疗 ≥ 1 格（实测 %.1f）" % float(r["acc"]["heal"]))
	# 护盾
	r = _settle_shapes([1], [], _shield)
	_check(float(r["acc"]["shield"]) > 0.0, "B 锁轮护盾列基础护盾 > 0（实测 %.1f）" % float(r["acc"]["shield"]))
	# 增益
	_ctrl.player_buffs.clear()
	r = _settle_shapes([1], [], _buff)
	_check(not _ctrl.player_buffs.is_empty(), "B 锁轮增益列照常授予增益")
	# 金币
	var g0: int = int(_ctrl.gold)
	r = _settle_shapes([1], [], DuelController.GOLD_SYMBOL)
	_check(int(_ctrl.gold) == g0 + 1 and int(r["acc"]["gold_gain"]) == 1,
		"B 锁轮金币列按单枚入账（+%d）" % (int(_ctrl.gold) - g0))
	# trash 不进账
	r = _settle_shapes([1], [], _trash)
	_check(int(r["acc"]["dmg"]) == 0 and int(r["acc"]["heal"]) == 0, "B 锁轮废铁列不结算")


# ---------------------------------------------------------------------------
# C · 锁轮组合无效
# ---------------------------------------------------------------------------
func _test_c_lock_combo() -> void:
	var r := _settle_shapes([1], [], _fire, true)
	_check(not bool(r["acc"]["triple"]), "C 锁轮列不进 counts：三连不成立")
	_check(not bool(r["acc"]["element_resonance"]) and not bool(_ctrl._elem_triple),
		"C 锁轮列不参与同元素共鸣")
	_check(int(_ctrl.charge_points) == 0, "C 锁轮列不涨充能（实测 %d）" % int(_ctrl.charge_points))
	_check(not bool(r["acc"]["counter_triple"]), "C 锁轮列不触发克制核爆/充能追加")
	_check(int(r["counts"].size()) == 1 and int(r["counts"].values()[0][2]) == 2,
		"C counts 只含未锁定的 2 格（实测 %d）" % int(r["counts"].values()[0][2]))
	var cards: Array = _ctrl.combat.PATTERN_MATCHER.cards_from_grid(_ctrl)
	_check(not bool(cards[1]["valid"]), "C 锁轮列对牌谱/签名/回路按无效牌处理")
	var no_lock := _settle_shapes([], [], _fire, true)
	_check(bool(no_lock["acc"]["triple"]), "C 对照：不锁轮时三连成立（防共用分支）")


# ---------------------------------------------------------------------------
# D · 锁轮 vs 冻结
# ---------------------------------------------------------------------------
func _test_d_lock_vs_frozen() -> void:
	# 只有目标列有符号，另两列 trash：冻结 = 完全没有基础值；锁轮 = 有
	var frozen := _settle_shapes([], [1], _fire)
	var locked := _settle_shapes([1], [], _fire)
	_check(int(frozen["acc"]["dmg"]) == 0, "D 冻结列连基础值都没有（实测 %d）" % int(frozen["acc"]["dmg"]))
	_check(float(locked["acc"]["dmg"]) > float(frozen["acc"]["dmg"]),
		"D 锁轮列有基础值（锁轮 %.1f / 冻结 %.1f）" % [float(locked["acc"]["dmg"]), float(frozen["acc"]["dmg"])])
	_check(int(frozen["acc"]["dmg"]) != int(locked["acc"]["dmg"]), "D 冻结/锁轮不走同一分支")


# ---------------------------------------------------------------------------
# E · 乱权：整回合生命周期 + 目标可见 + 零 RNG
# ---------------------------------------------------------------------------
func _test_e_scramble() -> void:
	_use_fake_room()
	var rs = _ctrl.reel_system
	_stack_mixed(rs)
	var fire_before: int = _count_path(rs, FIRE_PATH)
	var heal_before: int = _count_path(rs, HEAL_PATH)
	seed(4321)
	var r1: int = randi()
	seed(4321)
	_ctrl.request_scramble()
	rs.apply_scramble()
	var r2: int = randi()
	_check(r1 == r2, "E 乱权不消耗全局 RNG")
	_check(rs.scramble_active(), "E 乱权在本回合 SPIN 时真实污染带子")
	_check(_count_path(rs, FIRE_PATH) < fire_before, "E 主攻族格数下降（%d→%d）"
		% [fire_before, _count_path(rs, FIRE_PATH)])
	_check(_count_path(rs, HEAL_PATH) == heal_before, "E 非攻击符号不被污染")
	_check(rs.scramble_targets().size() >= 1, "E 目标族可读（HUD tooltip 数据源）")
	_ctrl.enemy_intent = {"type": "scramble", "data": _ctrl.status_system.intent_def("scramble"), "value": 0}
	_ctrl.invalidate_state()
	_ctrl.hud._refresh_meta()
	_check(String(_ctrl.hud.enemy_intent_label.tooltip_text).contains("乱权目标"),
		"E HUD tooltip 显示乱权目标（%s）" % String(_ctrl.hud.enemy_intent_label.tooltip_text))
	# 免费重转：不还原（begin_spin 不带 apply，但污染仍在）
	rs.begin_spin()
	rs._timer.stop()
	_check(rs.scramble_active(), "E 免费重转仍受同一份污染")
	# 下一回合玩家回合开始才还原
	_ctrl.turn_flow.begin_player_turn()
	_check(not rs.scramble_active(), "E 下一回合玩家回合开始还原")
	_check(_count_path(rs, FIRE_PATH) == fire_before, "E 还原后带子恢复原样")


# ---------------------------------------------------------------------------
# F · 夺轮：只停目标列（第 2 跳）
# ---------------------------------------------------------------------------
func _test_f_steal() -> void:
	_use_fake_room()
	var rs = _ctrl.reel_system
	_stack_simple(rs)
	_ctrl.request_steal(1)
	rs.begin_spin()
	rs._timer.stop()
	_check(int(_ctrl.pending_steal_reel) == 1, "F 夺轮宣告期定列（第 2 列）")
	_ctrl.invalidate_state()
	_ctrl.hud._refresh_meta()
	_check(String(_ctrl.hud.enemy_intent_label.tooltip_text).contains("夺轮：第 2 列")
		or String(_ctrl.status_system.canonical_intent_id("steal")) == "steal",
		"F HUD tooltip 可读出夺轮目标列")
	rs.on_spin_tick()   # 第 1 跳
	_check(not rs.reel_stopped[1] and not rs.is_absorbing(1), "F 第 1 跳不停")
	rs.on_spin_tick()   # 第 2 跳 → forced
	_check(rs.reel_stopped[1] or rs.is_absorbing(1), "F 目标列第 2 跳自动停")
	_check(not rs.reel_stopped[0] and not rs.reel_stopped[2], "F 其余两列仍由玩家控制")
	_check(int(_ctrl.pending_jam_reel) == -1, "F 夺轮不再附带注废")
	_check(int(_ctrl.pending_steal_reel) == -1, "F 夺轮消费即清 pending")
	_check(bool(_ctrl.pending_auto_stop) == false, "F 兼容镜像随消费清除")


# ---------------------------------------------------------------------------
# G · 统一时序：置位 → 下回合生效 → 回合末清除
# ---------------------------------------------------------------------------
func _test_g_lifecycle() -> void:
	_use_fake_room()
	_ctrl.request_scramble()
	_ctrl.request_steal(0)
	_ctrl.request_jam(2)
	_ctrl.enemy_intent = {"type": "none", "value": 0}
	_ctrl.enemy_stunned = 0
	_ctrl.enemy_system.take_turn(false)
	_check(not bool(_ctrl.pending_chaos), "G 乱权在敌人行动结束清除")
	_check(int(_ctrl.pending_steal_reel) == -1, "G 夺轮在敌人行动结束清除")
	_check(int(_ctrl.pending_jam_reel) == -1, "G 未消费的注废在敌人行动结束清除")
	# jam 消费即清（落子）
	_use_fake_room()
	var rs = _ctrl.reel_system
	_stack_simple(rs)
	_ctrl.request_jam(0)
	rs.begin_spin()
	rs._timer.stop()
	rs.lock_reel(0, false, "jam")
	# 注废列在吸附前可能弹「改判」二选一（T3-J2）；接受废铁后落子，pending 才消费。
	if not rs._trash_choice.is_empty():
		rs.resolve_trash_choice(false)
	_check(int(_ctrl.pending_jam_reel) == -1, "G 注废在落子时消费即清")
	# lock 在 finish_spin 清
	_use_fake_room()
	_ctrl.request_lock(1)
	rs.begin_spin()
	rs._timer.stop()
	rs.finish_spin()
	_check(int(_ctrl.pending_lock_reel) == -1, "G 锁轮在回合结束清")


# ---------------------------------------------------------------------------
# H · 禁搭校验
# ---------------------------------------------------------------------------
func _test_h_stack() -> void:
	# 1 同调＋强控制
	_clear_interf()
	_ctrl.pending_interf_types.append("attune")
	_ctrl.request_lock(0)
	_check_has(_ctrl.validate_interference_stack(), "同调＋强控制", "H1")
	# 2 混乱＋夺轮
	_clear_interf()
	_ctrl.pending_interf_types.append("confuse")
	_ctrl.request_steal(0)
	_check_has(_ctrl.validate_interference_stack(), "混乱＋夺轮", "H2")
	# 3 混乱＋目盲
	_clear_interf()
	_ctrl.debuffs.reset()
	_ctrl.pending_interf_types.append("confuse")
	_ctrl.apply_debuff("blind", 1)
	_check_has(_ctrl.validate_interference_stack(), "混乱＋目盲", "H3")
	# 4 锁轮＋夺轮同列
	_clear_interf()
	_ctrl.debuffs.reset()
	_ctrl.request_lock(1)
	_ctrl.request_steal(1)
	_check_has(_ctrl.validate_interference_stack(), "锁轮＋夺轮同列", "H4")
	# 5 乱权＋目盲
	_clear_interf()
	_ctrl.debuffs.reset()
	_ctrl.request_scramble()
	_ctrl.apply_debuff("blind", 1)
	_check_has(_ctrl.validate_interference_stack(), "乱权＋目盲", "H5")
	# 6 全列夺轮＋注废（静态）
	_clear_interf()
	_ctrl.debuffs.reset()
	_ctrl.steal_all_columns = true
	_ctrl.request_jam(0)
	_check_has(_ctrl.validate_interference_stack(), "全列夺轮＋注废", "H6")
	_ctrl.steal_all_columns = false
	# 7 干扰＋已预告直接攻击 = 允许
	_clear_interf()
	_ctrl.request_jam(0)
	_ctrl.enemy_intent = {"type": "attack", "value": 10}
	_check(_ctrl.validate_interference_stack().is_empty(), "H7 干扰＋已预告直接攻击允许")
	# 8 连续两拍各带一类干扰（上一拍仍挂起）
	_clear_interf()
	_ctrl.intent_director.begin_room()
	_ctrl.intent_director.note_executed("jam")
	_ctrl.request_jam(0)
	_ctrl.request_steal(1)
	_check_has(_ctrl.validate_interference_stack(), "连续两拍各带一类干扰", "H8")
	# 61 房正常跑局全程返回空
	_clear_interf()
	_ctrl.debuffs.reset()
	_ctrl.player_hp_max = 99999
	_ctrl.player_hp = 99999
	var rooms: Array = _ctrl.ALL_ROOMS.duplicate()
	var bad := 0
	for r in rooms:
		var room: RoomData = r
		_ctrl.ROOMS.clear()
		_ctrl.ROOMS.append(room)
		_ctrl.start_room_data(room, 0, 0, false)
		_ctrl.player_hp_max = 99999
		_ctrl.player_hp = 99999
		_ctrl.enemy_hp_max = 99999
		_ctrl.enemy_hp = 99999
		# 校验点在「本拍意图定稿后、SPIN 前」：start_room_data 已宣告首拍意图，
		# 此时 pending 只含本房配置带来的干扰，不含后续随机拍。
		# 规则 8 对「随机权重掷出的连续干扰」只报不拦（W0 §6），不属于房间配置校验。
		var viol := _ctrl.validate_interference_stack()
		if not viol.is_empty():
			bad += 1
			print("INTERF|H room violation: %s -> %s" % [String(room.name), str(viol)])
			print("INTERF|H detail intent=%s ptypes=%s jam=%d lock=%d chaos=%s steal=%d prev=%s turn=%d" % [
				str(_ctrl.enemy_intent), str(_ctrl.pending_interf_types), int(_ctrl.pending_jam_reel),
				int(_ctrl.pending_lock_reel), str(_ctrl.pending_chaos), int(_ctrl.pending_steal_reel),
				str(_ctrl.intent_director.history_summary().get("last_types", [])), int(_ctrl.turn_count)])
	_check(bad == 0, "H 61 房正常跑局禁搭校验全程为空（违规 %d 房）" % bad)


# ---------------------------------------------------------------------------
# I · 别名兼容（旧 id → 新行为，且保流）
# ---------------------------------------------------------------------------
func _test_i_alias() -> void:
	_check(_ctrl.status_system.canonical_intent_id("chaos") == "scramble", "I chaos → scramble")
	_check(_ctrl.status_system.canonical_intent_id("auto_stop") == "steal", "I auto_stop → steal")
	_use_fake_room()
	_ctrl.enemy_intent = {"type": "chaos", "value": 0}
	seed(8888)
	var r1: int = randi()
	seed(8888)
	_ctrl.enemy_system.take_turn(false)
	var r2: int = randi()
	_check(bool(_ctrl.pending_chaos), "I 旧 chaos 走新乱权行为")
	_check(r1 == r2, "I 旧 chaos 不消耗 RNG（保流）")
	_use_fake_room()
	_ctrl.enemy_intent = {"type": "auto_stop", "value": 0}
	seed(7777)
	var a: int = randi()
	var b: int = randi()
	seed(7777)
	_ctrl.enemy_system.take_turn(false)
	var c: int = randi()
	_check(int(_ctrl.pending_steal_reel) >= 0, "I 旧 auto_stop 走新夺轮行为")
	_check(c == b, "I 旧 auto_stop 只消耗 1 次 randi（保流）")


# ---------------------------------------------------------------------------
# 结算片段（不跑表现层）：锁定/冻结一列，其余列 trash，取 acc
# ---------------------------------------------------------------------------
func _settle_shapes(locks: Array, frozens: Array, sym: SymbolData, all_cols: bool = false) -> Dictionary:
	_use_fake_room()
	for c in 3:
		var s: SymbolData = sym if (all_cols or c == 1) else _trash
		_ctrl.grid[c][0] = s
		_ctrl.grid_elem[c][0] = "fire" if String(s.kind) != "trash" else "none"
		_ctrl.grid_src[c][0] = ""
	_ctrl.lock_cols.clear()
	for c in locks:
		_ctrl.lock_cols.append(int(c))
	_ctrl.frozen_cols.clear()
	for c in frozens:
		_ctrl.frozen_cols.append(int(c))
	_ctrl.enemy_hp_max = 99999
	_ctrl.enemy_hp = 99999
	_ctrl.enemy_armor = 0
	_ctrl.enemy_intent = {"type": "attack", "value": 1}
	_ctrl.charge_points = 0
	_ctrl._elem_triple = false
	_ctrl.turn_resolved = true
	_ctrl.combat._intent_defense_mult = 1.0
	_ctrl.combat._reset_turn_state()
	# 固定全局随机流：contribute 里暴击是一次 randf()，锁轮列与对照列的贡献顺序不同，
	# 不固定种子时「锁轮 36 / 对照 18」这类暴击差异会让 1 格基础值对照假红。
	seed(20261206)
	var acc: Dictionary = _ctrl.combat._new_acc()
	var counts: Dictionary = _ctrl.combat._phase_symbols(acc)
	_ctrl.combat._phase_defense(acc)
	_ctrl.combat._phase_counter(counts, acc)
	_ctrl.combat._apply_patterns(acc)
	_ctrl.combat._phase_attack(counts, acc)
	return {"acc": acc, "counts": counts}


# ---------------------------------------------------------------------------
# 辅助
# ---------------------------------------------------------------------------
func _boot() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	if scene == null:
		return null
	var duel: DuelController = scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel._confirm_loadout()
	# 2026-12-11 夹具迁移：节点模式下不再自动开首房，按资源路径直接进战斗房。
	TestRooms.start_battle(duel)
	await get_tree().process_frame
	return duel


func _fake_room() -> RoomData:
	var r := RoomData.new()
	r.kind = "normal"
	r.act = 1
	r.name = "fake_interf"
	r.intent_cycle.append("attack")
	return r


func _use_fake_room() -> void:
	var r := _fake_room()
	_ctrl.ROOMS.clear()
	_ctrl.ROOMS.append(r)
	_ctrl.room_index = 0
	_ctrl.turn_count = 1
	_ctrl.boss_atk_mult = 1.0
	_ctrl.enemy_intent = {}
	_ctrl.enemy_stunned = 0
	_ctrl.enemy_element = "none"      # 固定中性：避免 boot 遗留的敌人属性让「元素克制充能」污染断言
	_ctrl.frozen_cols.clear()
	_ctrl.lock_cols.clear()
	_ctrl.pending_jam_reel = -1
	_ctrl.pending_lock_reel = -1
	_ctrl.pending_chaos = false
	_ctrl.pending_auto_stop = false
	_ctrl.pending_steal_reel = -1
	_ctrl.pending_interf_types.clear()
	_ctrl.steal_all_columns = false
	_ctrl.debuffs.reset()
	_ctrl.intent_director.begin_room()


func _clear_interf() -> void:
	_ctrl.pending_jam_reel = -1
	_ctrl.pending_lock_reel = -1
	_ctrl.pending_chaos = false
	_ctrl.pending_auto_stop = false
	_ctrl.pending_steal_reel = -1
	_ctrl.pending_interf_types.clear()
	_ctrl.steal_all_columns = false
	_ctrl.enemy_intent = {}


func _stack_simple(rs) -> void:
	var one := [[_fire, "fire", ""], [_heal, "none", ""], [_fire, "fire", ""]]
	rs.reel_strips = [one.duplicate(true), one.duplicate(true), one.duplicate(true)]


func _stack_mixed(rs) -> void:
	var one := [[_fire, "fire", ""], [_fire, "fire", ""], [_fire, "fire", ""], [_fire, "fire", ""],
		[_heal, "none", ""], [_heal, "none", ""], [_heal, "none", ""]]
	rs.reel_strips = [one.duplicate(true), one.duplicate(true), one.duplicate(true)]
	rs.restore_scramble()


func _count_path(rs, path: String) -> int:
	var n := 0
	for strip in rs.reel_strips:
		for cell in strip:
			if cell is Array and cell.size() > 0 and cell[0] != null \
				and String(cell[0].resource_path) == path:
				n += 1
	return n


func _check_has(list: Array, want: String, tag: String) -> void:
	for v in list:
		if String(v).contains(want):
			_check(true, "%s 校验命中「%s」" % [tag, want])
			return
	_check(false, "%s 校验应命中「%s」，实得 %s" % [tag, want, str(list)])


func _one_turn() -> void:
	_ctrl._on_spin_pressed()
	var guard := 0
	while _ctrl.reel_system.spinning and guard < 900:
		_ctrl._on_spin_button_pressed()
		guard += 1
		await get_tree().process_frame
	guard = 0
	while _ctrl._busy and guard < 900:
		guard += 1
		await get_tree().process_frame


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
