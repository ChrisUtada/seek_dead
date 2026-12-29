extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# W14-E1（2026-12-09）：攻击元素 / 守护状态 / 真实落定顺序契约。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/element_ward_contract_test.tscn
#
# 冻结口径：docs/全量怪物优化_W14_E0_规则冻结_2026-12-09.md §2.1–§2.4。
# 本套件只验证 E1 的状态与顺序，不改任何数值/结算；守护倍率消费在 E2。
#
# A 落定顺序（先写）：
#   A1 同 SPIN 多盾 + 自动落定（冻结/锁轮）+ 手动吸附；吸附中不算落定；
#      冻结列只占顺序位、不成为候选；锁轮列保留符号、可成为候选。
#   A2 夺轮 forced 按吸附完成时间入序，不与「宣告/请求」同时。
# B 免费重转：begin_spin 清空本次序列与守护，重新记录，不继承。
# C 同调失谐 / 勇者 P3 失败：不生成新守护（SPIN 开始清空 → 最终 none）。
# D 攻击元素：只由 attack/heavy/double 携带；房间数据默认 + 按类型覆盖；
#   机制显式声明优先；rule/attune/干扰恒 none；非法值回 none；不读 RoomData.element。
# E 投影：可选声明 attack_element，无声明即 none；绝不读 RoomData.element / enemy_element；P3 为 none。
# F 生命周期：新回合清空；BattleState 快照带 ward_element。
# ============================================================================

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const FROST_DAGGER := "res://resources/weapon_templates/frost_dagger.tres"
const DAWN_BOW := "res://resources/weapon_templates/dawn_bow.tres"
const SHADOW_GIMMICK := "res://scripts/battle/gimmicks/shadow_projection_gimmick.gd"

const DIRECT := ["attack", "heavy", "double"]

var _duel: DuelController
var _checks := 0
var _fails := 0


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = await _spawn_duel()
	if _duel == null:
		print("E1|RESULT FAIL (boot)")
		get_tree().quit(2)
		return

	await _group_a1_auto_landing_and_manual()
	await _group_a2_steal_true_completion()
	await _group_b_free_spin_recompute()
	await _group_c_no_ward_domains()
	_group_d_attack_element()
	_group_e_projection_declaration()
	_group_f_lifecycle()

	print("E1|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# A1 · 自动落定（锁轮 + 冻结）→ 手动吸附
# ---------------------------------------------------------------------------
func _group_a1_auto_landing_and_manual() -> void:
	_prepare()
	# 锁轮列 0（保留上一符号），冻结列 1（符号保留但格失效）。
	_duel.pending_lock_reel = 0
	_duel.frozen_cols.clear()
	_duel.frozen_cols.append(1)
	_set_grid_sym(0, "frost_ward", "ice")   # 锁轮列：冰盾，可成为候选
	_set_grid_sym(1, "ember_ward", "fire")  # 冻结列：火盾，但格失效，不可成为候选
	_set_grid_sym(2, "block", "none")
	_set_strip(2, "radiant_ward", "light", "dawn_bow")

	var rs = _duel.reel_system
	_start_spin()
	_check(rs.landed_events.size() == 2,
		"A1 自动落定先记录 2 列（实际 %d）" % rs.landed_events.size())
	if rs.landed_events.size() == 2:
		_check(int(rs.landed_events[0].get("col", -1)) == 0
				and String(rs.landed_events[0].get("reason", "")) == "lock"
				and bool(rs.landed_events[0].get("eligible", false)),
			"A1 锁轮列按列号先入序且为候选（%s）" % str(rs.landed_events[0]))
		_check(int(rs.landed_events[1].get("col", -1)) == 1
				and String(rs.landed_events[1].get("reason", "")) == "frozen"
				and not bool(rs.landed_events[1].get("eligible", true)),
			"A1 冻结列只占顺序位、非候选（%s）" % str(rs.landed_events[1]))
	_check(rs.compute_ward_element() == "ice",
		"A1 冻结列的火盾不改守护，当前为锁轮列冰（%s）" % rs.compute_ward_element())
	_check(_duel.ward_element == "none",
		"A1 begin_spin 已清空守护，落定本身不写守护状态（%s）" % _duel.ward_element)

	# 手动吸附请求：未完成前不进入落定序列。
	rs._begin_absorb(2, 0, "player")
	_check(rs.landed_events.size() == 2,
		"A1 吸附请求不提前落定（实际 %d）" % rs.landed_events.size())
	_check(rs.compute_ward_element() == "ice",
		"A1 吸附中守护仍为锁轮列冰（%s）" % rs.compute_ward_element())

	var ok := await _await_stopped([0, 1, 2])
	_check(ok, "A1 三列全部停稳")
	_check(rs.landed_events.size() == 3,
		"A1 吸附完成后追加第 3 条（实际 %d）" % rs.landed_events.size())
	if rs.landed_events.size() == 3:
		var ev: Dictionary = rs.landed_events[2]
		_check(int(ev.get("col", -1)) == 2 and String(ev.get("reason", "")) == "player"
				and bool(ev.get("eligible", false)),
			"A1 手动列最后入序（%s）" % str(ev))
	_check(rs.compute_ward_element() == "light",
		"A1 最后一个落定的元素盾决定守护（%s）" % rs.compute_ward_element())

	# 结算点才把候选写入 controller 状态（E1 只写状态，不改伤害）。
	await _duel.combat.evaluate()
	_check(_duel.ward_element == "light",
		"A1 结算后 ward_element = 最后落定元素盾（%s）" % _duel.ward_element)
	_cleanup_spin()


# ---------------------------------------------------------------------------
# A2 · 夺轮 forced 按吸附完成时间入序
# ---------------------------------------------------------------------------
func _group_a2_steal_true_completion() -> void:
	_prepare()
	_set_strip(0, "ember_ward", "fire", "fire_sword")
	_set_strip(1, "frost_ward", "ice", "frost_dagger")
	_set_strip(2, "radiant_ward", "light", "dawn_bow")
	var rs = _duel.reel_system
	_start_spin()

	rs._begin_absorb(0, 0, "player")
	await _frames(20)   # col0 先完成（吸附约 0.2s）
	_check(rs.landed_events.size() == 1 and int(rs.landed_events[0].get("col", -1)) == 0,
		"A2 手动列 0 先落定（%s）" % str(rs.landed_events))
	_check(rs.compute_ward_element() == "fire",
		"A2 当前守护 = 火（%s）" % rs.compute_ward_element())

	rs._begin_absorb(2, 0, "player")
	await _frames(3)
	# 夺轮：forced 同样只发起吸附，不是宣告即落定；此时列 2 的手动吸附也尚未完成。
	var before_forced: int = int(rs.landed_events.size())
	_check(before_forced == 1,
		"A2 列 2 手动吸附中不提前落定（实际 %d）" % before_forced)
	rs.lock_reel(1, false, "forced")
	_check(rs.landed_events.size() == before_forced,
		"A2 夺轮吸附中不提前落定（实际 %d）" % rs.landed_events.size())
	_check(rs.compute_ward_element() == "fire",
		"A2 夺轮吸附中守护仍为最后完成的手动列（%s）" % rs.compute_ward_element())

	var ok := await _await_stopped([0, 1, 2])
	_check(ok, "A2 三列全部停稳")
	var cols: Array[int] = []
	var reasons: Array[String] = []
	for ev in rs.landed_events:
		cols.append(int(ev.get("col", -1)))
		reasons.append(String(ev.get("reason", "")))
	_check(cols == [0, 2, 1],
		"A2 落定顺序按真实完成时间（0→2→1，实际 %s）" % str(cols))
	_check(reasons == ["player", "player", "forced"],
		"A2 夺轮以 forced 真实落定入序（%s）" % str(reasons))
	_check(rs.compute_ward_element() == "ice",
		"A2 最后完成的是夺轮列冰盾（%s）" % rs.compute_ward_element())
	_cleanup_spin()


# ---------------------------------------------------------------------------
# B · 免费重转：重新计算，不继承
# ---------------------------------------------------------------------------
func _group_b_free_spin_recompute() -> void:
	_prepare()
	_set_strip(0, "frost_ward", "ice", "frost_dagger")
	var rs = _duel.reel_system
	_start_spin()
	rs._begin_absorb(0, 0, "player")
	var ok := await _await_stopped([0])
	_check(ok, "B 首 SPIN 列 0 落定")
	_check(rs.compute_ward_element() == "ice",
		"B 首 SPIN 守护 = 冰（%s）" % rs.compute_ward_element())
	_duel.ward_element = "ice"
	_cleanup_spin()

	# 免费重转 = 再 begin_spin：序列与守护清空，重新记录。
	_set_strip(2, "ember_ward", "fire", "fire_sword")
	_start_spin()
	_check(rs.landed_events.is_empty(),
		"B 重转 begin_spin 清空落定序列（实际 %d）" % rs.landed_events.size())
	_check(_duel.ward_element == "none",
		"B 重转 begin_spin 清空守护（%s）" % _duel.ward_element)
	_check(rs.compute_ward_element() == "none",
		"B 重转后未落定前无候选（%s）" % rs.compute_ward_element())
	rs._begin_absorb(2, 0, "player")
	ok = await _await_stopped([2])
	_check(ok, "B 重转列 2 落定")
	_check(rs.compute_ward_element() == "fire",
		"B 重转按新 SPIN 重新计算为火（%s）" % rs.compute_ward_element())
	_cleanup_spin()


# ---------------------------------------------------------------------------
# C · 无守护无效域：同调失谐 / P3 失败
# ---------------------------------------------------------------------------
func _group_c_no_ward_domains() -> void:
	# C1 同调失谐：三列不同符号 → 不走 _phase_defense / 不更新守护。
	_prepare()
	_duel.pending_attune = true
	_set_strip(0, "ember_ward", "fire", "fire_sword")
	_set_strip(1, "fire_slash", "fire", "fire_sword")
	_set_strip(2, "block", "none", "guard")
	var rs = _duel.reel_system
	_start_spin()
	# 直接落定三列（顺序 0→1→2），最后落定的是白盾 block：Sprint 2C 白盾洗白规则 → 候选为 "none"。
	rs._lock_at(0, 0, "player")
	rs._lock_at(1, 0, "player")
	rs._lock_at(2, 0, "player")
	_check(rs.compute_ward_element() == "none",
		"C Sprint 2C 最后落定白盾 block 洗白候选为 none（%s）" % rs.compute_ward_element())
	await _duel.combat.evaluate()
	_check(bool(_duel.last_settlement_acc.get("detuned", false)),
		"C1 同调失谐标记写入结算")
	_check(_duel.ward_element == "none",
		"C1 失谐无效域不生成新守护（%s）" % _duel.ward_element)
	_duel.pending_attune = false
	_cleanup_spin()

	# C2 勇者 P3 失败：非有效三连 → _p3_fail_turn，不更新守护。
	_prepare()
	var g = load(SHADOW_GIMMICK).new()
	g._phase3 = true
	_duel.current_gimmick = g
	_set_strip(0, "ember_ward", "fire", "fire_sword")
	_set_strip(1, "fire_slash", "fire", "fire_sword")
	_set_strip(2, "block", "none", "guard")
	rs = _duel.reel_system
	_start_spin()
	rs._lock_at(0, 0, "player")
	rs._lock_at(1, 0, "player")
	rs._lock_at(2, 0, "player")
	await _duel.combat.evaluate()
	_check(bool(_duel.last_settlement_acc.get("p3_failed", false)),
		"C2 P3 失败标记写入结算")
	_check(_duel.ward_element == "none",
		"C2 P3 无效域不生成新守护（%s）" % _duel.ward_element)
	_duel.current_gimmick = null
	_cleanup_spin()


# ---------------------------------------------------------------------------
# D · 攻击元素：独立字段、类型白名单、显式优先、不读 RoomData.element
# ---------------------------------------------------------------------------
func _group_d_attack_element() -> void:
	_prepare()
	var d := _duel
	var saved: RoomData = d.ROOMS[d.room_index]
	var room := RoomData.new()
	room.name = "E1攻击元素探针"
	room.kind = "normal"
	room.element = "light"   # 敌人弱抗属性：绝不能被当成攻击元素
	room.intent_cycle = ["attack", "heavy", "double", "rule", "attune", "jam"]
	room.max_non_attack_streak = 0
	room.attack_element = "fire"
	room.attack_element_by_type = {"heavy": "ice"}
	d.ROOMS[d.room_index] = room
	d.boss_atk_mult = 1.0
	d.enemy_intent = {}

	for i in 6:
		d.turn_count = i + 1
		var base: Dictionary = d.intent_director.next_intent(room)
		d.enemy_intent = base
		var out: Dictionary = d.intent_director.finalize(base)
		var t := String(out.get("type", ""))
		if t in DIRECT:
			var want := "ice" if t == "heavy" else "fire"
			_check(String(out.get("attack_element", "")) == want,
				"D %s 携带房间攻击元素 %s（实际 %s；RoomData.element=%s 不得参与）"
					% [t, want, String(out.get("attack_element", "")), room.element])
		else:
			_check(String(out.get("attack_element", "")) == "none",
				"D %s 恒为 none（实际 %s）" % [t, String(out.get("attack_element", ""))])

	# 机制显式声明优先于房间默认。
	d.enemy_intent = {"type": "heavy", "value": 10, "attack_element": "dark"}
	var o1: Dictionary = d.intent_director.finalize({"type": "heavy", "value": 10})
	_check(String(o1.get("attack_element", "")) == "dark",
		"D 机制显式声明优先（%s）" % String(o1.get("attack_element", "")))
	# 非法声明回 none。
	d.enemy_intent = {"type": "attack", "value": 5, "attack_element": "banana"}
	var o2: Dictionary = d.intent_director.finalize({"type": "attack", "value": 5})
	_check(String(o2.get("attack_element", "")) == "none",
		"D 非法攻击元素回 none（%s）" % String(o2.get("attack_element", "")))
	# 非直接意图即使显式声明也强制 none。
	d.enemy_intent = {"type": "rule", "value": 5, "attack_element": "fire"}
	var o3: Dictionary = d.intent_director.finalize({"type": "rule", "value": 5})
	_check(String(o3.get("attack_element", "")) == "none",
		"D rule 显式元素被拒绝（%s）" % String(o3.get("attack_element", "")))

	d.ROOMS[d.room_index] = saved
	d.enemy_intent = {}
	d.turn_count = 1


# ---------------------------------------------------------------------------
# E · 投影：可选声明；不读 RoomData.element / enemy_element；P3 none
# ---------------------------------------------------------------------------
func _group_e_projection_declaration() -> void:
	_prepare()
	var d := _duel
	var g = load(SHADOW_GIMMICK).new()
	var saved: RoomData = d.ROOMS[d.room_index]
	var probe := RoomData.new()
	probe.element = "ice"          # 投影来源房属性：不得自动继承
	probe.attack_element = "poison" # 房间攻击元素：投影不得自动继承
	d.ROOMS[d.room_index] = probe
	d.enemy_element = "dark"       # 敌人弱抗：不得自动继承

	# 声明 fire → 继承 fire（即使来源房/敌人是别的元素）。
	g._projection_attack_elements = ["fire"]
	d.enemy_intent = {"type": "heavy", "value": 10}
	g._stamp_projection_attack_element(d, 0)
	_check(String(d.enemy_intent.get("attack_element", "")) == "fire",
		"E 投影声明 fire → 继承 fire（%s）" % String(d.enemy_intent.get("attack_element", "")))
	_check(String(d.enemy_intent.get("attack_element", "")) != String(probe.element)
			and String(d.enemy_intent.get("attack_element", "")) != String(d.enemy_element),
		"E 投影不读 RoomData.element / enemy_element")

	# 无声明 → none（不继承来源房 attack_element）。
	g._projection_attack_elements = []
	d.enemy_intent = {"type": "attack", "value": 10}
	g._stamp_projection_attack_element(d, 0)
	_check(String(d.enemy_intent.get("attack_element", "")) == "none",
		"E 投影无声明即 none（%s）" % String(d.enemy_intent.get("attack_element", "")))

	# 非直接意图不携带。
	g._projection_attack_elements = ["fire"]
	d.enemy_intent = {"type": "jam", "value": 0}
	g._stamp_projection_attack_element(d, 0)
	_check(String(d.enemy_intent.get("attack_element", "")) == "none",
		"E 投影非攻击拍恒 none（%s）" % String(d.enemy_intent.get("attack_element", "")))

	# P3：勇者自身攻击 none（即使投影表声明了元素）。
	g._turns = 0
	g._projection_attack_elements = ["fire"]
	g._apply_p3_intent(d)
	_check(String(d.enemy_intent.get("attack_element", "")) == "none",
		"E P3 勇者自身攻击为 none（%s）" % String(d.enemy_intent.get("attack_element", "")))

	d.ROOMS[d.room_index] = saved
	d.enemy_element = "none"
	d.enemy_intent = {}


# ---------------------------------------------------------------------------
# F · 生命周期：新回合清空 / 快照字段
# ---------------------------------------------------------------------------
func _group_f_lifecycle() -> void:
	_prepare()
	_duel.ward_element = "ice"
	_duel.turn_flow.begin_player_turn()
	_check(_duel.ward_element == "none",
		"F 新回合开始清空守护（%s）" % _duel.ward_element)
	_duel.ward_element = "dark"
	var st: BattleState = BattleState.build(_duel)
	_check(st.ward_element == "dark",
		"F BattleState 快照携带 ward_element（%s）" % st.ward_element)


# ---------------------------------------------------------------------------
# 夹具
# ---------------------------------------------------------------------------
func _spawn_duel() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel := scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.demo_config.enabled = false
	duel.selected_loadout.assign([FIRE_SWORD, FROST_DAGGER])
	duel.selected_consumables.clear()
	duel.selected_skills.clear()
	duel.selected_charms.clear()
	duel._confirm_loadout()
	# 2026-12-11 夹具迁移：节点模式下不再自动开首房，按资源路径直接进战斗房。
	TestRooms.start_battle(duel)
	await get_tree().process_frame
	return duel


func _prepare() -> void:
	var d := _duel
	d.combat.presentation_timing_enabled = false
	d.presentation_skip = true
	d.enemy_hp = 5000
	d.enemy_hp_max = 5000
	d.enemy_armor = 0
	d.player_hp = 100
	d.player_hp_max = 100
	d.player_shield = 0
	d.enemy_status.clear()
	d.enemy_status_pending.clear()
	d.enemy_intent = {}
	d.enemy_element = "none"
	d.current_gimmick = null
	d.boss_atk_mult = 1.0
	d.debuffs.reset()
	d.frozen_cols.clear()
	d.lock_cols.clear()
	d.confused_cols.clear()
	d.pending_jam_reel = -1
	d.pending_lock_reel = -1
	d.pending_steal_reel = -1
	d.pending_chaos = false
	d.pending_auto_stop = false
	d.pending_attune = false
	d.pending_confuse_reel = -1
	d.pending_interf_types.clear()
	d.ward_element = "none"
	var rs = d.reel_system
	rs._timer.stop()
	rs._spinning = false
	rs._clear_absorbs()
	rs.landed_events.clear()
	rs._pending_stops.clear()
	rs._steal_ticks = 0


func _start_spin() -> void:
	var rs = _duel.reel_system
	rs.begin_spin()
	rs._timer.stop()


func _cleanup_spin() -> void:
	var rs = _duel.reel_system
	rs._timer.stop()
	rs._spinning = false
	rs._clear_absorbs()


func _set_grid_sym(col: int, sym_id: String, elem: String) -> void:
	_duel.grid[col][0] = load("res://resources/symbols/" + sym_id + ".tres")
	_duel.grid_elem[col][0] = elem
	_duel.reel_system._set_grid_src(col, 0, "")


func _set_strip(col: int, sym_id: String, elem: String, src: String) -> void:
	_duel.reel_system.reel_strips[col] = [
		[load("res://resources/symbols/" + sym_id + ".tres"), elem, src]]


func _await_stopped(cols: Array) -> bool:
	var rs = _duel.reel_system
	for i in 240:
		var all := true
		for c in cols:
			if not bool(rs.reel_stopped[c]):
				all = false
				break
		if all:
			return true
		await get_tree().process_frame
	return false


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
