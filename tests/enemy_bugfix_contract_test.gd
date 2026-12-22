extends Node

# ============================================================================
# W1 战斗共享层缺陷修复 · 契约测试（2026-12-06）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/enemy_bugfix_contract_test.tscn
#
# 依据：docs/全量怪物优化_W1_缺陷修复_工单_2026-12-06.md（C2/C3/C4/C5/C6/C7/C8/C9/C10/C11）
# 规则真源：docs/全量怪物优化_W0_规则冻结_2026-12-06.md
#
# 覆盖：十条修复各一组，每组都断言「修复前会红」的那个具体行为。
# 纪律：只断言产品行为，不复制产品公式（C8 用「预告 == 实测」而不是重算一遍）。
# ============================================================================

const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"

var _checks := 0
var _fails := 0
var _duel: DuelController


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	_duel = await _boot()
	if _duel == null:
		print("BUGFIX|RESULT FAIL (boot)")
		get_tree().quit(2)
		return

	_test_c2_self_damage()
	_test_c10_double_mult()
	_test_c11_purify_pending()
	_test_c5_purify_trash()
	_test_c6_no_reroll_on_phase()
	_test_c7_threshold_on_hp_changed()
	_test_c3_enforce_attack_mult()
	_test_c4_scramble()
	_test_c8_hud_matches_real()
	_test_c9_declared_reel()

	print("---")
	print("BUGFIX|RESULT %s (checks=%d fails=%d)"
		% ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# C2 · 自损统一不致死
# ---------------------------------------------------------------------------
func _test_c2_self_damage() -> void:
	var room := _room_by_name("湮灭领主")
	_start_room(room)
	_duel.enemy_hp_max = 200
	_duel.enemy_hp = 1
	var lost: int = _duel.enemy_self_damage(50, "测试自损")
	_check(lost == 0, "C2 自损在 HP=1 时不再扣血（返回 %d）" % lost)
	_check(int(_duel.enemy_hp) == 1, "C2 HP=1 自损后仍为 1（实测 %d）" % int(_duel.enemy_hp))
	_check(_duel.game_state == DuelController.FlowState.PLAYING, "C2 自损不判胜（旧实现 maxi(0) 会打死自己）")

	# 行动后自损（湮灭使徒/湮灭领主的路径）
	_duel.enemy_hp = 1
	_duel.enemy_self_damage_after = 50
	_duel.enemy_system._resolve_self_damage_after()
	_check(int(_duel.enemy_hp) == 1, "C2 行动后自损同样钳 1 HP（实测 %d）" % int(_duel.enemy_hp))

	# 正常情况仍然扣血
	_duel.enemy_hp = 200
	var lost2: int = _duel.enemy_self_damage(30, "测试自损")
	_check(lost2 == 30 and int(_duel.enemy_hp) == 170, "C2 正常自损照常扣血（扣 %d，剩 %d）" % [lost2, int(_duel.enemy_hp)])


# ---------------------------------------------------------------------------
# C10 · 天平审判官违逆重击只乘一次
# ---------------------------------------------------------------------------
func _test_c10_double_mult() -> void:
	var room := _room_by_name("天平审判官")
	_start_room(room)
	var g = _duel.current_gimmick
	_check(g != null, "C10 天平审判官 gimmick 已实例化")
	if g == null:
		return
	_duel.enemy_atk = 17
	_duel.boss_atk_mult = 1.0
	_duel.player_hp_max = 500
	_duel.player_hp = 500
	_duel.player_shield = 0
	# 构造「违逆」：宣告一条不可能达成的律法
	g._pending_rule = "all_distinct"
	_duel.grid = [[load("res://resources/symbols/iron_slash.tres"), null, null],
		[load("res://resources/symbols/iron_slash.tres"), null, null],
		[load("res://resources/symbols/iron_slash.tres"), null, null]]
	g.on_turn_resolved(_duel)
	_check(bool(g._punish_pending), "C10 违逆登记惩罚（W10：下一拍落地）")
	# W10：惩罚在宣告后的下一拍落地——下一拍直接被替换为重击。
	_duel.enemy_intent = {"type": "attack", "value": 17}
	g.on_turn_begin(_duel)
	_check(String(_duel.enemy_intent.get("type", "")) == "heavy", "C10 违逆下一拍改为重击")
	_check(int(_duel.enemy_intent.get("value", 0)) == 32,
		"C10 重击值 = atk×punish（17×1.9=32.3→32，实测 %d）" % int(_duel.enemy_intent.get("value", 0)))
	_check(is_equal_approx(float(_duel.boss_atk_mult), 1.0),
		"C10 boss_atk_mult 已复位为 1.0（实测 %.2f），否则闸口会二次乘算" % float(_duel.boss_atk_mult))
	# 走真实闸口，验证实际承伤就是 32
	_duel.player_hp = 500
	_duel.enemy_system.take_turn(false)
	_check(500 - int(_duel.player_hp) == 32, "C10 实际承伤 32（旧实现 ≈68，实测 %d）" % (500 - int(_duel.player_hp)))


# ---------------------------------------------------------------------------
# C11 · 净化覆盖已生效 pending 干扰
# ---------------------------------------------------------------------------
func _test_c11_purify_pending() -> void:
	var room := _room_by_name("重锤蛮兵")
	var potion: Resource = load(PURIFY_POTION)

	_start_room(room)
	_duel.pending_jam_reel = 2
	_duel.enemy_intent = {}
	_duel.consumable_system.use_purify(potion)
	_check(int(_duel.pending_jam_reel) == -1, "C11 净化清掉已生效的注废 pending")

	_start_room(room)
	_duel.pending_lock_reel = 1
	_duel.enemy_intent = {}
	_duel.consumable_system.use_purify(potion)
	_check(int(_duel.pending_lock_reel) == -1, "C11 净化清掉已生效的锁轮 pending")

	# 旧通道不回退：已宣告的干扰意图仍可被抵消
	_start_room(room)
	_duel.pending_jam_reel = -1
	_duel.enemy_intent = {"data": _duel.status_system.intent_def("jam"), "type": "jam", "value": 0}
	_duel.consumable_system.use_purify(potion)
	_check(String(_duel.enemy_intent.get("type", "")) == "none", "C11 已宣告的干扰意图仍能抵消（旧通道不回退）")


# ---------------------------------------------------------------------------
# C5 · 持续污染可被部分净化（每房 1 次）
# ---------------------------------------------------------------------------
func _test_c5_purify_trash() -> void:
	var room := _room_by_name("深渊监视者")
	_start_room(room)
	_duel.boss_trash = 24
	_duel.enemy_intent = {}
	_duel.consumable_system.use_purify(load(PURIFY_POTION))
	_check(int(_duel.boss_trash) == 17, "C5 净化减 30%% 污染（W11a 向下取整：24−7=17，实测 %d）" % int(_duel.boss_trash))
	_duel.boss_trash = 20
	_duel.consumable_system.use_purify(load(PURIFY_POTION))
	_check(int(_duel.boss_trash) == 20, "C5 每房一次额度：第二次净化不再减污染（实测 %d）" % int(_duel.boss_trash))
	_start_room(room)
	_duel.boss_trash = 10
	_duel.enemy_intent = {}
	_duel.consumable_system.use_purify(load(PURIFY_POTION))
	_check(int(_duel.boss_trash) < 10, "C5 新房间额度复位（10→%d）" % int(_duel.boss_trash))


# ---------------------------------------------------------------------------
# C6 · 阶段切换不推翻已公布意图
# ---------------------------------------------------------------------------
func _test_c6_no_reroll_on_phase() -> void:
	var room := _room_by_name("深渊监视者")
	_start_room(room)
	var g = _duel.current_gimmick
	if g == null:
		_check(false, "C6 深渊监视者 gimmick 已实例化")
		return
	_duel.enemy_hp_max = 1000
	_duel.enemy_intent = {"data": _duel.status_system.intent_def("heavy"), "type": "heavy", "value": 99}
	# 把 HP 压到 P2 阈值以下，再走 on_damaged（模拟玩家直击触发阶段）
	_duel.enemy_hp = 600
	g.on_damaged(_duel, 10)
	_check(bool(g._phase2), "C6 阶段确实已切换（P2）")
	_check(String(_duel.enemy_intent.get("type", "")) == "heavy",
		"C6 阶段切换不改本回合已公布意图（实测 %s）" % String(_duel.enemy_intent.get("type", "")))
	_check(int(_duel.enemy_intent.get("value", 0)) == 99,
		"C6 已公布意图数值不变（实测 %d）" % int(_duel.enemy_intent.get("value", 0)))


# ---------------------------------------------------------------------------
# C7 · 阶段阈值可从任何扣血路径推进（on_hp_changed）+ 幂等
# ---------------------------------------------------------------------------
func _test_c7_threshold_on_hp_changed() -> void:
	var room := _room_by_name("深渊监视者")
	_start_room(room)
	var g = _duel.current_gimmick
	if g == null:
		_check(false, "C7 深渊监视者 gimmick 已实例化")
		return
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 600            # 低于 P2 阈值 66%
	_duel.apply_enemy_hp_floor()    # DoT / 元素爆发 / 道具走的收口
	_check(bool(g._phase2), "C7 仅走 on_hp_changed 也能推进阶段（DoT 旁路修复）")
	var armor_after: int = int(_duel.enemy_armor)
	_check(armor_after > 0, "C7 阶段切换已写入护甲（%d）" % armor_after)
	_duel.apply_enemy_hp_floor()
	_check(int(_duel.enemy_armor) == armor_after, "C7 on_hp_changed 幂等：重复调用不重复切换")
	_check(not bool(g._phase3), "C7 未跨阈值时不提前进 P3")


# ---------------------------------------------------------------------------
# C3 · 强化拍中央兜底：倍率 > 1 时意图必须是直接攻击
# ---------------------------------------------------------------------------
func _test_c3_enforce_attack_mult() -> void:
	_start_room(_room_by_name("迷宫低语者"))
	_duel.enemy_atk = 16
	_duel.boss_atk_mult = 1.5
	_duel.enemy_intent = {"data": _duel.status_system.intent_def("lock"), "type": "lock", "value": 0}
	_duel._enforce_attack_mult_intent()
	_check(String(_duel.enemy_intent.get("type", "")) == "attack",
		"C3 强化拍把锁轮升级为直接攻击（实测 %s）" % String(_duel.enemy_intent.get("type", "")))
	_check(int(_duel.enemy_intent.get("value", 0)) == 16,
		"C3 升级后数值 = enemy_atk（实测 %d）" % int(_duel.enemy_intent.get("value", 0)))

	# 干扰全部覆盖
	for t in ["jam", "chaos", "auto_stop"]:
		_duel.boss_atk_mult = 1.5
		_duel.enemy_intent = {"data": _duel.status_system.intent_def(t), "type": t, "value": 0}
		_duel._enforce_attack_mult_intent()
		_check(String(_duel.enemy_intent.get("type", "")) == "attack", "C3 强化拍对「%s」同样兜底" % t)

	# 阶段减益（<1）不改意图，避免误伤低攻干扰拍
	_duel.boss_atk_mult = 0.85
	_duel.enemy_intent = {"data": _duel.status_system.intent_def("jam"), "type": "jam", "value": 0}
	_duel._enforce_attack_mult_intent()
	_check(String(_duel.enemy_intent.get("type", "")) == "jam", "C3 阶段减益（×0.85）不触发兜底")

	# 已经是攻击则不动
	_duel.boss_atk_mult = 1.5
	_duel.enemy_intent = {"data": _duel.status_system.intent_def("attack"), "type": "attack", "value": 16}
	_duel._enforce_attack_mult_intent()
	_check(int(_duel.enemy_intent.get("value", 0)) == 16, "C3 攻击拍不被改写")


# ---------------------------------------------------------------------------
# C4 · 乱权原地污染真实带并可还原
# ---------------------------------------------------------------------------
func _test_c4_scramble() -> void:
	_start_room(_room_by_name("毒雾术士"))
	var rs = _duel.reel_system
	_check(rs.reel_strips.size() == 3, "C4 条带已构建（3 列）")
	if rs.reel_strips.size() != 3:
		return
	var before := _deep_copy_strips(rs.reel_strips)
	var fam_before := _family_counts(rs.reel_strips)
	rs.apply_scramble()
	_check(rs.scramble_active(), "C4 乱权已生效（污染表非空）")
	var targets: Array = rs.scramble_targets()
	_check(targets.size() >= 1 and targets.size() <= 2, "C4 污染族数 1–2（实测 %d）" % targets.size())
	var fam_after := _family_counts(rs.reel_strips)
	var total_delta := 0
	for p in targets:
		var d: int = int(fam_before.get(p, 0)) - int(fam_after.get(p, 0))
		total_delta += d
		_check(d >= 1 and d <= 2, "C4 族「%s」污染 %d 格（每族 ≤2）" % [String(p).get_file(), d])
	_check(total_delta > 0, "C4 污染真实发生（共 %d 格）" % total_delta)
	# 非攻击功能符号不受影响
	var heal_before := _kind_counts(before)
	var heal_after := _kind_counts(rs.reel_strips)
	for k in ["heal", "shield", "buff"]:
		_check(int(heal_before.get(k, 0)) == int(heal_after.get(k, 0)),
			"C4 非攻击符号（%s）不被污染（前 %d / 后 %d）" % [k, int(heal_before.get(k, 0)), int(heal_after.get(k, 0))])
	rs.restore_scramble()
	_check(not rs.scramble_active(), "C4 回合结束已还原")
	_check(_strips_equal(rs.reel_strips, before), "C4 还原后条带与污染前完全一致")
	# 乱权不消耗全局 RNG
	seed(4242)
	var r1 := randi()
	seed(4242)
	rs.apply_scramble()
	rs.restore_scramble()
	var r2 := randi()
	_check(r1 == r2, "C4 乱权不消耗全局 RNG（同种子读数一致 %d/%d）" % [r1, r2])


# ---------------------------------------------------------------------------
# C8 · HUD 预告值 = 实际承伤（单一真源）
# ---------------------------------------------------------------------------
func _test_c8_hud_matches_real() -> void:
	_start_room(_room_by_name("重锤蛮兵"))
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_duel.boss_atk_mult = 1.5
	var eff: int = _duel.combat.enemy_attack_effective(100)
	_duel.enemy_system._do_attack({"value": 100})
	_check(1000 - int(_duel.player_hp) == eff,
		"C8 预告 %d == 实测 %d（含机制强化倍率）" % [eff, 1000 - int(_duel.player_hp)])

	# 敌人被霜削弱同样同源
	_duel.boss_atk_mult = 1.0
	_duel.enemy_status = {"frost": 2}
	_duel.player_hp = 1000
	_duel.player_shield = 0
	var eff2: int = _duel.combat.enemy_attack_effective(100)
	_duel.enemy_system._do_attack({"value": 100})
	_check(1000 - int(_duel.player_hp) == eff2, "C8 减攻乘区同样同源（预告 %d / 实测 %d）" % [eff2, 1000 - int(_duel.player_hp)])
	_duel.enemy_status = {}


# ---------------------------------------------------------------------------
# C9 · 注废/锁轮的列在宣告时确定，执行沿用同一列
# ---------------------------------------------------------------------------
func _test_c9_declared_reel() -> void:
	_start_room(_room_by_name("窃语咒师"))
	# 构造只有注废的房间表，逼 roll_intent 必出 jam
	var fake := RoomData.new()
	fake.kind = "normal"
	fake.act = 2
	var only_jam := IntentData.new()
	only_jam.id = "jam"
	only_jam.weight = 1.0
	fake.intents.append(only_jam)
	_duel.turn_count = 4
	_duel.room_index = 1
	var a: int = _duel.status_system.declared_reel()
	var b: int = _duel.status_system.declared_reel()
	_check(a == b, "C9 同一回合的宣告列号稳定（%d == %d）" % [a, b])
	_check(a >= 0 and a < 3, "C9 列号在 0..2（实测 %d）" % a)
	var it: Dictionary = _duel.status_system.roll_intent(fake)
	_check(it.has("reel"), "C9 注废意图自带 reel 字段")
	if it.has("reel"):
		_duel.pending_jam_reel = -1
		_duel.enemy_system._do_jam(it)
		_check(int(_duel.pending_jam_reel) == int(it["reel"]),
			"C9 执行时沿用宣告列（宣告 %d / 执行 %d）" % [int(it["reel"]), int(_duel.pending_jam_reel)])
	# 跨回合轮转（不是恒定列）
	_duel.turn_count = 5
	var c: int = _duel.status_system.declared_reel()
	_check(c != a, "C9 列号随回合轮转（%d → %d），不是恒列" % [a, c])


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
	await get_tree().process_frame
	return duel


func _start_room(r: RoomData) -> void:
	if r == null:
		return
	_duel.ROOMS.clear()
	_duel.ROOMS.append(r)
	_duel.start_room_data(r, 0, 0, false)


func _room_by_name(room_name: String) -> RoomData:
	for r in _duel.ALL_ROOMS:
		if String(r.name) == room_name:
			return r
	return null


func _deep_copy_strips(strips: Array) -> Array:
	var out := []
	for strip in strips:
		var col := []
		for cell in strip:
			col.append([cell[0], cell[1] if cell.size() > 1 else "none", String(cell[2]) if cell.size() > 2 else ""])
		out.append(col)
	return out


func _family_counts(strips: Array) -> Dictionary:
	var fam := {}
	for strip in strips:
		for cell in strip:
			if cell == null or cell[0] == null or not (cell[0] is SymbolData):
				continue
			if String(cell[0].kind) != "damage" and String(cell[0].kind) != "special":
				continue
			var k := String(cell[0].resource_path)
			fam[k] = int(fam.get(k, 0)) + 1
	return fam


func _kind_counts(strips: Array) -> Dictionary:
	var out := {}
	for strip in strips:
		for cell in strip:
			if cell == null or cell[0] == null or not (cell[0] is SymbolData):
				continue
			var k := String(cell[0].kind)
			out[k] = int(out.get(k, 0)) + 1
	return out


func _strips_equal(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for r in a.size():
		if (a[r] as Array).size() != (b[r] as Array).size():
			return false
		for i in (a[r] as Array).size():
			var ca = a[r][i]
			var cb = b[r][i]
			if ca[0] != cb[0]:
				return false
			if String(ca[1]) != String(cb[1]):
				return false
	return true


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
