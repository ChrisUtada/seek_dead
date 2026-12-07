extends Node

# ============================================================================
# W2 意图调度器契约测试（2026-12-06）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/intent_director_test.tscn
#
# 覆盖：A 循环取模 / B 回退不变 / C 连续非攻击约束 / D 豁免清单 /
#       E 覆写白名单 / F 强化兜底并入 / G 内容与 lint / H 真实预告
# ============================================================================

var _checks := 0
var _fails := 0
var _ctrl: DuelController


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	_ctrl = await _boot()
	if _ctrl == null:
		print("DIRECTOR|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_test_a_cycle()
	_test_b_fallback()
	_test_c_streak()
	_test_d_whitelist()
	_test_e_attack_mult()
	_test_f_exemptions()
	_test_g_content()
	_test_h_tooltip()
	print("---")
	print("DIRECTOR|RESULT %s (checks=%d fails=%d)"
		% ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# A · 固定短循环取模
# ---------------------------------------------------------------------------
func _test_a_cycle() -> void:
	var room := _room_by_name("重锤蛮兵")
	_check(room != null and room.intent_cycle.size() == 3, "A 重锤蛮兵循环 3 拍")
	if room == null:
		return
	_start_room(room)
	var got: Array[String] = []
	for t in [1, 2, 3]:
		_ctrl.turn_count = t
		got.append(String(_ctrl.intent_director.next_intent(room).get("type", "")))
	_check(got == ["heavy", "attack", "attack"], "A 第1..3拍与 cycle 对齐（%s）" % "/".join(got))
	_ctrl.turn_count = 4
	_check(String(_ctrl.intent_director.next_intent(room).get("type", "")) == "heavy",
		"A 第4拍回绕到第1拍")
	# 循环路径不得消耗全局 RNG
	seed(4242)
	var r1 := randi()
	seed(4242)
	_ctrl.turn_count = 5
	_ctrl.intent_director.next_intent(room)
	var r2 := randi()
	_check(r1 == r2, "A 循环路径不消耗全局 RNG（%d/%d）" % [r1, r2])


# ---------------------------------------------------------------------------
# B · 无循环房间回退路径不变
# ---------------------------------------------------------------------------
func _test_b_fallback() -> void:
	# W10：先把回退取样从 ACT1/ACT2 BOSS 移到 ACT3；W11a 又把 ACT3 三只 BOSS 全部循环化，
	# 内容库已无「非循环」战斗房（仅剩 W11b 的勇者的阴影，不属本套件取样范围）。
	# 因此改用合成房：复制真实 BOSS 的 intents 权重，但 intent_cycle 为空，
	# 只验证调度器回退语义与 legal_intent_profile 分布，不依赖任何具体房间是否循环。
	var template := _room_by_name("耻辱审判官")
	var room := RoomData.new()
	room.kind = "normal"
	room.act = 3
	room.name = "fallback_director"
	if template != null:
		room.intents.assign(template.intents)
	room.max_non_attack_streak = 2
	_check(room.intent_cycle.is_empty(), "B 无循环房间走回退路径")
	if room.intents.is_empty():
		_check(false, "B 回退取样房缺少 intents（模板缺失）")
		return
	_use_fake_room(room)
	_ctrl.turn_count = 7
	seed(9001)
	var a: Dictionary = _ctrl.intent_director.next_intent(room)
	seed(9001)
	var b: Dictionary = _ctrl.intent_director.next_intent(room)
	_check(_same_intent(a, b), "B 回退路径同种子可复现")
	seed(9002)
	var c: Dictionary = _ctrl.intent_director.next_intent(room)
	seed(9002)
	var d: Dictionary = _ctrl.status_system.roll_intent(room)
	_check(_same_intent(c, d), "B 回退路径与 StatusSystem.roll_intent 同源")
	# 大样本分布仍与 legal_intent_profile 一致（复用 t3k 的判定方式）
	var prof: Dictionary = _ctrl.status_system.legal_intent_profile(room)
	var total := 0.0
	for k in prof:
		total += float(prof[k])
	var n := 4000
	var counts := {}
	seed(20261206)
	for i in range(n):
		var t := String(_ctrl.intent_director.next_intent(room).get("type", ""))
		counts[t] = int(counts.get(t, 0)) + 1
	var dmax := 0.0
	for k in prof:
		dmax = maxf(dmax, absf(float(counts.get(k, 0)) / float(n) - float(prof[k]) / total))
	_check(dmax <= 0.03, "B 大样本分布与 legal_intent_profile 一致（最大偏差 %.3f）" % dmax)


# ---------------------------------------------------------------------------
# C · 连续非攻击约束
# ---------------------------------------------------------------------------
func _test_c_streak() -> void:
	var room := _fake_room(["jam", "lock", "chaos", "attack"], 2)
	_use_fake_room(room)
	var t1 := _turn(room, 1)
	var t2 := _turn(room, 2)
	var t3 := _turn(room, 3)
	var t4 := _turn(room, 4)
	_check(t1 == "jam" and t2 == "lock" and t3 == "attack" and t4 == "attack",
		"C 第3拍越限被强制攻击（%s）" % "/".join([t1, t2, t3, t4]))
	var ok := _fake_room(["attack", "jam", "attack"], 2)
	_use_fake_room(ok)
	var seq: Array[String] = []
	for t in [1, 2, 3]:
		seq.append(_turn(ok, t))
	_check(seq == ["attack", "jam", "attack"], "C 合法循环不被改写（%s）" % "/".join(seq))


# ---------------------------------------------------------------------------
# F · 历史与打断：none 不计 streak；未记历史的拍不计；max=0 不约束
# ---------------------------------------------------------------------------
func _test_f_exemptions() -> void:
	var room := _fake_room(["jam", "none", "jam", "jam"], 2)
	_use_fake_room(room)
	var s: Array[String] = []
	for t in [1, 2, 3, 4]:
		s.append(_turn(room, t))
	_check(s[0] == "jam" and s[1] == "none" and s[2] == "jam" and s[3] == "attack",
		"F none 不计数：第3拍仍 jam、第4拍越限（%s）" % "/".join(s))
	var off := _fake_room(["jam", "jam", "jam"], 0)
	_use_fake_room(off)
	var s2: Array[String] = []
	for t in [1, 2, 3]:
		s2.append(_turn(off, t))
	_check(s2 == ["jam", "jam", "jam"], "F max=0 不约束（%s）" % "/".join(s2))
	# 被眩晕/击杀打断的拍不记历史
	var st := _fake_room(["jam", "jam", "jam"], 2)
	_use_fake_room(st)
	var a := _turn(st, 1)
	var b := _turn(st, 2, false)
	var c := _turn(st, 3)
	_check(a == "jam" and b == "jam" and c == "jam",
		"F 未记历史的拍不计入 streak（%s）" % "/".join([a, b, c]))


# ---------------------------------------------------------------------------
# D · 覆写白名单
# ---------------------------------------------------------------------------
func _test_d_whitelist() -> void:
	var room := _fake_room(["attack", "attack"], 2)
	_use_fake_room(room)
	var base := {"type": "attack", "value": 16}
	_ctrl.enemy_intent = {"type": "lock", "value": 0}
	var fin: Dictionary = _ctrl.intent_director.finalize(base)
	_check(String(fin.get("type", "")) == "attack", "D 攻击拍改成锁轮被拒（%s）" % String(fin.get("type", "")))
	_ctrl.enemy_intent = {"type": "jam", "value": 0}
	var fin2: Dictionary = _ctrl.intent_director.finalize(base)
	_check(String(fin2.get("type", "")) == "attack", "D 阶段重掷成干扰被拒（%s）" % String(fin2.get("type", "")))
	_ctrl.enemy_intent = {"type": "heavy", "value": 30}
	var fin3: Dictionary = _ctrl.intent_director.finalize(base)
	_check(String(fin3.get("type", "")) == "heavy", "D 攻击→重击允许（%s）" % String(fin3.get("type", "")))
	_ctrl.enemy_intent = {"type": "none", "value": 0}
	var fin4: Dictionary = _ctrl.intent_director.finalize(base)
	_check(String(fin4.get("type", "")) == "none", "D 攻击拍→none 停手允许")


# ---------------------------------------------------------------------------
# E · 强化拍兜底并入调度器（沿用 W1 五条）
# ---------------------------------------------------------------------------
func _test_e_attack_mult() -> void:
	var room := _fake_room(["attack"], 2)
	_use_fake_room(room)
	_ctrl.enemy_atk = 16
	var cases := [
		{"type": "lock", "mult": 1.5, "want": "attack"},
		{"type": "jam", "mult": 1.5, "want": "attack"},
		{"type": "chaos", "mult": 1.5, "want": "attack"},
		{"type": "auto_stop", "mult": 1.5, "want": "attack"},
		{"type": "jam", "mult": 0.85, "want": "jam"},
	]
	for c in cases:
		_ctrl.intent_director.begin_room()
		_ctrl.boss_atk_mult = float(c["mult"])
		_ctrl.enemy_intent = {"type": String(c["type"]), "value": 0}
		_ctrl._enforce_attack_mult_intent()
		_check(String(_ctrl.enemy_intent.get("type", "")) == String(c["want"]),
			"E 强化兜底 %s ×%.2f → %s" % [String(c["type"]), float(c["mult"]), String(c["want"])])
	_ctrl.boss_atk_mult = 1.5
	_ctrl.enemy_intent = {"type": "attack", "value": 16}
	_ctrl._enforce_attack_mult_intent()
	_check(int(_ctrl.enemy_intent.get("value", 0)) == 16, "E 攻击拍数值不被改写")


# ---------------------------------------------------------------------------
# G · ACT1 12 只循环内容 + id 合法性（lint 同口径）
# ---------------------------------------------------------------------------
func _test_g_content() -> void:
	var n := 0
	for r in _ctrl.ALL_ROOMS:
		if int(r.act) == 1 and String(r.kind) == "normal":
			n += 1
			_check(r.intent_cycle.size() > 0, "G %s 有 intent_cycle" % String(r.name))
			for id in r.intent_cycle:
				_check(StatusSystem.INTENT_DEFS.has(String(id)),
					"G %s 循环 id 已定义（%s）" % [String(r.name), String(id)])
	_check(n == 12, "G ACT1 普通怪 12 只（实测 %d）" % n)


# ---------------------------------------------------------------------------
# H · 真实预告：tooltip 循环 k/n；数值仍走单一真源
# ---------------------------------------------------------------------------
func _test_h_tooltip() -> void:
	var room := _room_by_name("重锤蛮兵")
	if room == null:
		_check(false, "H 缺少重锤蛮兵")
		return
	_start_room(room)
	_ctrl.turn_count = 1
	_ctrl.enemy_intent = _ctrl.intent_director.next_intent(room)
	_ctrl.hud._refresh_meta()
	var tip := String(_ctrl.hud.enemy_intent_label.tooltip_text)
	_check(tip.contains("循环 1/3"), "H tooltip 含循环 1/3（实测 %s）" % tip)
	_ctrl.turn_count = 2
	_ctrl.enemy_intent = _ctrl.intent_director.next_intent(room)
	_ctrl.hud._refresh_meta()
	var tip2 := String(_ctrl.hud.enemy_intent_label.tooltip_text)
	_check(tip2.contains("循环 2/3"), "H tooltip 进度随回合推进（实测 %s）" % tip2)
	_ctrl.boss_atk_mult = 1.5
	_ctrl.enemy_intent = {"data": _ctrl.status_system.intent_def("attack"), "type": "attack", "value": 100}
	_ctrl.hud._refresh_meta()
	var eff: int = _ctrl.combat.enemy_attack_effective(100)
	_check(String(_ctrl.hud.enemy_intent_label.text).contains(str(eff)),
		"H 预告数值同源（显示 %s，期望含 %d）" % [String(_ctrl.hud.enemy_intent_label.text), eff])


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


func _room_by_name(room_name: String) -> RoomData:
	for r in _ctrl.ALL_ROOMS:
		if String(r.name) == room_name:
			return r
	return null


func _start_room(r: RoomData) -> void:
	_ctrl.ROOMS.clear()
	_ctrl.ROOMS.append(r)
	_ctrl.start_room_data(r, 0, 0, false)


func _fake_room(cycle: Array, maxs: int) -> RoomData:
	var r := RoomData.new()
	r.kind = "normal"
	r.act = 1
	r.name = "fake_director"
	for id in cycle:
		r.intent_cycle.append(String(id))
	r.max_non_attack_streak = maxs
	return r


func _use_fake_room(r: RoomData) -> void:
	_ctrl.ROOMS.clear()
	_ctrl.ROOMS.append(r)
	_ctrl.room_index = 0
	_ctrl.turn_count = 0
	_ctrl.boss_atk_mult = 1.0
	_ctrl.enemy_intent = {}
	_ctrl.intent_director.begin_room()


func _turn(r: RoomData, t: int, note: bool = true) -> String:
	_ctrl.turn_count = t
	var base: Dictionary = _ctrl.intent_director.next_intent(r)
	_ctrl.enemy_intent = base
	var fin: Dictionary = _ctrl.intent_director.finalize(base)
	if note:
		_ctrl.intent_director.note_executed(String(fin.get("type", "")))
	return String(fin.get("type", ""))


func _same_intent(a: Dictionary, b: Dictionary) -> bool:
	return String(a.get("type", "")) == String(b.get("type", "")) \
		and int(a.get("value", 0)) == int(b.get("value", 0)) \
		and int(a.get("reel", -1)) == int(b.get("reel", -1))


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
