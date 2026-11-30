extends Node

# ============================================================================
# T3-K 敌人机制可读性（2026-11-30）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3k_intent_profile_test.tscn
#
# 覆盖：
#   A · K3 legal_intent_profile 单一真源：同 room 幂等；零 RNG 消耗；roll_intent 大样本分布一致；
#       Act1/2/3 按幕过滤；抗扰折扣；房间显式表逃生口
#   B · K4 可能行动标签：HUD 标签集合 == 唯一来源；单一合法行动不堆叠；收起/展开不改结果
#   C · K5 首遇导览：首遇弹一次；再次不弹；可跳过/可重看；跳过与查看前后战斗逐字段一致；
#       旧档缺字段按空、其它字段不变
#   D · K6 边界：低血普通怪一回合击杀、玩家先结算敌人后执行、敌人死亡中断本回合、
#       精英/Boss 压力仍在、展示不延长战斗；四条禁止逐条反证
#   E · 敌人数值快照哈希（HP/攻击/意图权重/按幕开放/抗扰行为）本轮前后一致
#
# 纯信息展示：本测试不修改敌人血量/攻击/意图权重/按幕规则/抗扰数值，不新增保护或奖励。
# ============================================================================

const DUEL_SCENE := preload("res://scenes/duel/duel.tscn")
const FIRE := "res://resources/weapon_templates/fire_sword.tres"
const IRON := "res://resources/weapon_templates/iron_sword.tres"
const HASTE := "res://resources/skills/haste.tres"
const BOLT := "res://resources/skills/magic_bolt.tres"
const HEAL := "res://resources/consumables/heal_potion.tres"
const PURIFY := "res://resources/consumables/purify_potion.tres"
const JAM := "res://resources/intents/jam.tres"
const LOCK := "res://resources/intents/lock.tres"

# E1 护栏：全部敌人配置 + 按幕/抗扰行为的稳定哈希（本轮改动前后必须一致）。
# 首次采集后钉死；任何敌人 HP/攻击/意图权重/按幕开放/抗扰公式变化都会使其变红。
const EXPECTED_SNAPSHOT := "dd49a7ed7a5028e9d07d3a6e86b413d0f132af80586c6a5fc1e54efad46c623a"

var _checks := 0
var _fails := 0


class FakeCtrl:
	var deprived_level: int = 0
	var _interf_resist_rf: float = 1.0
	var enemy_atk: int = 10


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_test_profile_single_source()
	_test_act_gating()
	_test_explicit_escape_hatch()
	_test_distribution_consistency()
	await _test_hud_tags()
	await _test_first_encounter()
	await _test_battle_equality()
	await _test_k6_boundaries()
	_test_enemy_snapshot()
	_finish()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("T3K|PASS|" + msg)
	else:
		_fails += 1
		print("T3K|FAIL|" + msg)


func _fake(rf: float = 1.0, deprived: int = 0) -> StatusSystem:
	var c := FakeCtrl.new()
	c._interf_resist_rf = rf
	c.deprived_level = deprived
	return StatusSystem.new(c)


func _synthetic(kind: String, act: int, arch: EnemyArchetype = null) -> RoomData:
	var r := RoomData.new()
	r.kind = kind
	r.act = act
	r.name = "synthetic_%s_%d" % [kind, act]
	r.archetype = arch
	return r


# ---------------------------------------------------------------------------
# A · K3 单一真源
# ---------------------------------------------------------------------------
func _test_profile_single_source() -> void:
	var st := _fake()
	var room := _synthetic("normal", 2)
	var p1 := st.legal_intent_profile(room)
	var p2 := st.legal_intent_profile(room)
	var idem: bool = p1 == p2 and not p1.is_empty()
	# 返回的是副本：修改 profile 不得污染下一次调用
	p1["attack"] = 999.0
	var stable: bool = float(st.legal_intent_profile(room)["attack"]) != 999.0
	# 零 RNG：调用前后全局随机流位置不变（逐值比较）
	seed(424242)
	var before: Array = [randi(), randi(), randi()]
	seed(424242)
	st.legal_intent_profile(room)
	st.legal_intent_profile(room)
	var after: Array = [randi(), randi(), randi()]
	_check(idem and stable and before == after,
		"A1/A4 legal_intent_profile 同 room 幂等、返回副本、调用前后 RNG 流不变")
	# 对照：roll_intent 确实消耗 RNG（证明上面的检查有效）
	seed(424242)
	var base_next: int = randi()
	seed(424242)
	st.roll_intent(room)
	var after_roll: int = randi()
	_check(base_next != after_roll, "A4 对照：roll_intent 确实消耗随机（检测方法有效）")


func _test_act_gating() -> void:
	var st := _fake()
	var p1 := st.legal_intent_profile(_synthetic("normal", 1))
	var p2 := st.legal_intent_profile(_synthetic("normal", 2))
	var p3 := st.legal_intent_profile(_synthetic("normal", 3))
	var e1 := st.legal_intent_profile(_synthetic("elite", 1))
	var act1_ok: bool = _keys(p1) == ["attack", "heavy"] and _keys(e1) == ["attack", "heavy"]
	var act2_ok: bool = _has_all(p2, ["attack", "heavy", "jam", "lock", "chaos"]) and not p2.has("auto_stop")
	var act3_ok: bool = _has_all(p3, ["attack", "heavy", "jam", "lock", "chaos", "auto_stop"])
	print("T3K|ACT1|%s" % _fmt(p1))
	print("T3K|ACT1E|%s" % _fmt(e1))
	print("T3K|ACT2|%s" % _fmt(p2))
	print("T3K|ACT3|%s" % _fmt(p3))
	_check(act1_ok and act2_ok and act3_ok,
		"A4 Act1 只有 attack/heavy；Act2 增 jam/lock/chaos 且无 auto_stop；Act3 增 auto_stop")
	# 行为族剖面同样按幕过滤；Act1 纯干扰剖面回落默认表（仍只有 attack/heavy）
	var arch := EnemyArchetype.new()
	arch.id = "probe_jammer"
	arch.intent_weights = {"jam": 100.0}
	var arch_room := _synthetic("normal", 1, arch)
	var pa := st.legal_intent_profile(arch_room)
	_check(_keys(pa) == ["attack", "heavy"], "A4 行为族纯干扰剖面在 Act1 被过滤并回落默认表")
	# 抗扰：可净化意图按系数打折，攻击不变
	var st_half := _fake(0.5)
	var ph := st_half.legal_intent_profile(_synthetic("normal", 2))
	_check(is_equal_approx(float(ph["jam"]), 8.0 * 0.5) and is_equal_approx(float(ph["attack"]), 65.0),
		"A1 抗扰系数只折扣可净化意图（jam 8→4，attack 65 不变）")
	# 无名虚空剥夺抗扰：deprived>=1 时系数强制 1.0
	var st_dep := _fake(0.5, 1)
	var pd := st_dep.legal_intent_profile(_synthetic("normal", 2))
	_check(is_equal_approx(float(pd["jam"]), 8.0), "A1 deprived>=1 时抗扰被剥离（jam 恢复 8）")


func _test_explicit_escape_hatch() -> void:
	var st := _fake()
	var room := _synthetic("boss", 1)
	var jd: IntentData = (load(JAM) as IntentData).duplicate()
	var ld: IntentData = (load(LOCK) as IntentData).duplicate()
	jd.weight = 10.0
	ld.weight = 5.0
	room.intents.append(jd)
	room.intents.append(ld)
	var p := st.legal_intent_profile(room)
	_check(bool(p.has("jam")) and bool(p.has("lock")),
		"A1 房间显式表保持逃生口优先级（Act1 BOSS 显式 jam/lock 不被幕过滤）")


func _test_distribution_consistency() -> void:
	var st := _fake()
	var room := _synthetic("normal", 2)
	var profile := st.legal_intent_profile(room)
	var total := 0.0
	for k in profile:
		total += float(profile[k])
	var n := 20000
	seed(987654)
	var counts := {}
	for i in range(n):
		var it: Dictionary = st.roll_intent(room)
		var t := String(it.get("type", ""))
		counts[t] = int(counts.get(t, 0)) + 1
	var max_diff := 0.0
	var lines: Array[String] = []
	for k in profile:
		var expect := float(profile[k]) / total
		var got := float(counts.get(k, 0)) / float(n)
		max_diff = maxf(max_diff, absf(got - expect))
		lines.append("%s %.3f/%.3f" % [String(k), got, expect])
	var same_set: bool = counts.size() == profile.size()
	print("T3K|DIST|n=%d|max_diff=%.4f|%s" % [n, max_diff, " ".join(lines)])
	_check(same_set and max_diff <= 0.015,
		"A4 roll_intent 大样本分布与 legal_intent_profile 一致（n=%d，最大偏差 %.4f）" % [n, max_diff])
	# 抗扰状态下也一致（防止两处折扣实现漂移）
	var st2 := _fake(0.5)
	var prof2 := st2.legal_intent_profile(room)
	var total2 := 0.0
	for k in prof2:
		total2 += float(prof2[k])
	var counts2 := {}
	seed(112233)
	for i in range(n):
		var it2: Dictionary = st2.roll_intent(room)
		var t2 := String(it2.get("type", ""))
		counts2[t2] = int(counts2.get(t2, 0)) + 1
	var diff2 := 0.0
	for k in prof2:
		diff2 = maxf(diff2, absf(float(counts2.get(k, 0)) / float(n) - float(prof2[k]) / total2))
	print("T3K|DIST_RF|max_diff=%.4f" % diff2)
	_check(diff2 <= 0.015, "A4 抗扰折扣下抽样分布仍与 profile 一致（最大偏差 %.4f）" % diff2)


# ---------------------------------------------------------------------------
# B · K4 可能行动标签
# ---------------------------------------------------------------------------
func _test_hud_tags() -> void:
	var d: DuelController = await _boot(777)
	if d == null:
		_check(false, "B 可启动战斗实例")
		return
	# 显式取一个多意图普通房（Act2 默认表 5 种），避免首房恰好是单一意图行为族（如 swarmer）。
	var multi_room := _synthetic("normal", 2)
	multi_room.hp = 60
	multi_room.atk = 8
	d.start_room_data(multi_room, d.room_index)
	await get_tree().process_frame
	var rows: Array = d.hud.legal_intent_rows_ui()
	var expect: Array = d.intent_share_rows(d.current_room)
	var same := rows.size() == expect.size() and rows.size() >= 2
	for i in range(mini(rows.size(), expect.size())):
		if String(rows[i].get("id", "")) != String(expect[i].get("id", "")) \
				or int(rows[i].get("pct", 0)) != int(expect[i].get("pct", 0)):
			same = false
	var text: String = d.hud.legal_intent_ui_text()
	print("T3K|TAGS|%s" % text)
	_check(same and d.hud.is_legal_intent_visible(),
		"B2/B5 HUD 标签集合与 legal_intent_profile 完全一致（id+百分比），多行动时可见")
	# B3：每个标签的悬浮说明读取对应 IntentData.desc（当前资源未填则用实际效果兜底）
	var tips: Array = []
	for c in d.hud._legal_intent_flow.get_children():
		if c is Label and String((c as Label).tooltip_text) != "":
			tips.append(String((c as Label).tooltip_text))
	var tips_ok: bool = tips.size() == expect.size()
	var tip_detail := ""
	for i in range(tips.size()):
		var desc := String(expect[i].get("desc", ""))
		if desc == "" or not String(tips[i]).contains(desc):
			tips_ok = false
			tip_detail += "%s|" % String(expect[i].get("id", ""))
	print("T3K|TAGS_TIP|n=%d|bad=%s" % [tips.size(), tip_detail])
	_check(tips_ok, "B3 每个可能行动标签的悬浮说明来自对应意图条目（%d 个）" % tips.size())
	# 收起/展开只影响显示，标签数据不变
	d.hud.set_legal_intent_expanded(false)
	var collapsed_ok: bool = not d.hud.is_legal_intent_expanded() \
		and d.hud.legal_intent_rows_ui().size() == rows.size()
	d.hud.set_legal_intent_expanded(true)
	var expanded_ok: bool = d.hud.is_legal_intent_expanded()
	_check(collapsed_ok and expanded_ok, "B4 信息面板可收起/展开，标签数据不随显示状态变化")
	# B4 单一合法行动：真实开始一个只有 attack 的合成房，标签区隐藏
	var single := _synthetic("normal", 1)
	single.hp = 30
	single.atk = 5
	var atk_def: IntentData = (load("res://resources/intents/attack.tres") as IntentData).duplicate()
	atk_def.weight = 1.0
	single.intents.append(atk_def)
	d.start_room_data(single, d.room_index)
	await get_tree().process_frame
	var single_hidden: bool = not d.hud.is_legal_intent_visible() and d.hud.legal_intent_rows_ui().size() == 1
	_check(single_hidden, "B4 只有一种合法行动时不堆叠标签（标签区隐藏）")
	d.queue_free()
	await get_tree().process_frame


# ---------------------------------------------------------------------------
# C · K5 首遇导览
# ---------------------------------------------------------------------------
func _test_first_encounter() -> void:
	SaveSystem.reset_lobby_data()
	var d: DuelController = await _boot(888)
	if d == null:
		_check(false, "C 可启动战斗实例")
		return
	var pid: String = d.enemy_profile_id(d.current_room)
	var popped: bool = d.hud.is_enemy_tour_visible()
	var marked: bool = saw_seen(d, pid)
	SaveSystem.flush_lobby_data()
	var lb: Dictionary = SaveSystem.load_lobby_data()
	var persisted: bool = ((lb.get("seen_enemy_profiles", {}) as Dictionary).has(pid))
	print("T3K|FIRST|id=%s|popped=%s|marked=%s" % [pid, str(popped), str(marked)])
	var card: String = ""
	if d.hud._enemy_tour_vbox != null and d.hud._enemy_tour_vbox.get_child_count() > 0:
		var title_lbl := d.hud._enemy_tour_vbox.get_child(0) as Label
		if title_lbl != null:
			card = String(title_lbl.text)
	_check(popped and marked and persisted and card.begins_with("首次遭遇："),
		"C2/C6 首遇弹出导览卡并写入 seen_enemy_profiles（lobby_data.json 持久化）")
	d.hud.hide_enemy_tour()
	var closed: bool = not d.hud.is_enemy_tour_visible()
	# 再次进入同一配置：不自动弹
	d._start_room(d.room_index)
	await get_tree().process_frame
	var no_second_pop: bool = not d.hud.is_enemy_tour_visible()
	# 可从敌人信息区再次查看
	d.open_enemy_tour()
	var manual_open: bool = d.hud.is_enemy_tour_visible()
	d.hud.hide_enemy_tour()
	_check(closed and no_second_pop and manual_open,
		"C3/C4 跳过只关面板；第二次同配置不自动弹；可手动再次查看")
	d.queue_free()
	await get_tree().process_frame
	# 旧档：缺字段按空、不新增键、其它字段原样（bootstrap 不自动确认整备，避免首遇写入）
	SaveSystem.reset_lobby_data()
	SaveSystem.save_lobby_data({"keep_me": 13})
	SaveSystem.flush_lobby_data()
	var d2: DuelController = await _boot(889, [], false)
	var empty: bool = d2 != null and d2.seen_enemy_profiles.is_empty()
	var lb2: Dictionary = SaveSystem.load_lobby_data()
	var old_ok: bool = empty and int(lb2.get("keep_me", 0)) == 13 and not lb2.has("seen_enemy_profiles")
	_check(old_ok, "C6 旧档缺 seen_enemy_profiles：加载正常、集合为空、不新增键、其它字段不变")
	if d2 != null:
		d2.queue_free()
	await get_tree().process_frame


func saw_seen(d: DuelController, pid: String) -> bool:
	return d.seen_enemy_profiles.has(pid)


# ---------------------------------------------------------------------------
# C7/B5/D2 · 跳过/查看/收起与战斗结果逐字段一致
# ---------------------------------------------------------------------------
# 对照房：合成高血量 Act2 普通房（4000 HP）——保证 6 回合内不结束，意图序列覆盖
# attack/heavy/jam/lock/chaos 与护甲/护盾/金币/干扰标记等中间字段。
const TANK_PID := "room:2:normal:synthetic_normal_2"


func _start_equal_room(d: DuelController) -> void:
	var tank := _synthetic("normal", 2)
	tank.hp = 4000
	tank.atk = 3
	d.start_room_data(tank, d.room_index)
	await get_tree().process_frame


func _test_battle_equality() -> void:
	SaveSystem.reset_lobby_data()
	var dA: DuelController = await _boot(4242, [TANK_PID])   # 首遇：跳过
	var popA: bool = dA.hud.is_enemy_tour_visible()
	var pid: String = dA.enemy_profile_id(dA.current_room)
	dA.hud.hide_enemy_tour()
	await _start_equal_room(dA)
	var logA: Array = await _play_turns(dA, 6)
	dA.queue_free()
	await get_tree().process_frame

	SaveSystem.reset_lobby_data()   # 复制“首遇”现场：B 也必须弹出导览
	var dB: DuelController = await _boot(4242, [TANK_PID])   # 首遇：先看一会儿再关
	var popB: bool = dB.hud.is_enemy_tour_visible()
	await get_tree().process_frame
	await get_tree().process_frame
	dB.hud.hide_enemy_tour()
	await _start_equal_room(dB)
	var logB: Array = await _play_turns(dB, 6)
	dB.queue_free()
	await get_tree().process_frame

	var dC: DuelController = await _boot(4242, [pid, TANK_PID])   # 已看过：不弹
	var popC: bool = dC.hud.is_enemy_tour_visible()
	await _start_equal_room(dC)
	var logC: Array = await _play_turns(dC, 6)
	dC.queue_free()
	await get_tree().process_frame

	var dD: DuelController = await _boot(4242, [pid, TANK_PID])   # 已看过 + 面板收起
	dD.hud.set_legal_intent_expanded(false)
	await _start_equal_room(dD)
	var logD: Array = await _play_turns(dD, 6)
	dD.queue_free()
	await get_tree().process_frame

	var eq_skip_view: bool = _logs_equal(logA, logB)
	var eq_no_pop: bool = _logs_equal(logA, logC)
	var eq_collapsed: bool = _logs_equal(logA, logD)
	print("T3K|EQL|turns=%d|skip_vs_view=%s|skip_vs_seen=%s|expanded_vs_collapsed=%s" % [
		logA.size(), str(eq_skip_view), str(eq_no_pop), str(eq_collapsed)])
	print("T3K|EQL_SAMPLE|" + JSON.stringify(logA.slice(0, 2)))
	_check(popA and popB and not popC and eq_skip_view and eq_no_pop and eq_collapsed,
		"C7/B5 跳过 vs 查看 vs 已看过 vs 收起面板：6 回合逐字段一致（意图/数值/HP/护甲/金币/干扰标记）")
	# D2 首遇额外奖励反证：同种子首遇（跳过）与已看过分别打掉 1 HP 房，金币/结算状态一致
	var w1: DuelController = await _boot(5150)
	w1.hud.hide_enemy_tour()
	var win1: Dictionary = await _win_low_hp_room(w1)
	w1.queue_free()
	await get_tree().process_frame
	var w2: DuelController = await _boot(5150, [w1_pid_seen])
	var win2: Dictionary = await _win_low_hp_room(w2)
	w2.queue_free()
	await get_tree().process_frame
	print("T3K|WIN|first=%s|seen=%s" % [JSON.stringify(win1), JSON.stringify(win2)])
	_check(win1 == win2 and not win1.is_empty(),
		"D2 首遇与已看过在胜利结算上逐字段一致（无首遇奖励/补偿/血锁）")


var w1_pid_seen := ""


func _win_low_hp_room(d: DuelController) -> Dictionary:
	var r: RoomData = d.current_room.duplicate() as RoomData
	r.hp = 1
	r.armor = 0
	var before_gold: int = d.gold
	d.start_room_data(r, d.room_index)
	await get_tree().process_frame
	var hp_before: int = d.player_hp
	var res: String = await _one_turn(d)
	var out := {
		"turn": res, "won": d.game_state == DuelController.FlowState.WON,
		"gold_delta": int(d.gold) - before_gold, "hp_same": d.player_hp == hp_before,
		"enemy_dead": d.enemy_hp <= 0,
		"reward_visible": bool(d.hud.reward_screen.visible),
		"reward_count": int(d.reward_choices.size()) if d.reward_choices != null else 0,
	}
	w1_pid_seen = d.enemy_profile_id(d.current_room)
	return out


func _logs_equal(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in range(a.size()):
		if a[i] != b[i]:
			return false
	return true


func _play_turns(d: DuelController, n: int) -> Array:
	var out: Array = []
	for i in range(n):
		if d.game_state != DuelController.FlowState.PLAYING:
			break
		var r: String = await _one_turn(d)
		if r != "OK":
			out.append({"error": r})
			break
		out.append({
			"turn": int(d.turn_count),
			"intent": String(d.enemy_intent.get("type", "")),
			"value": int(d.enemy_intent.get("value", 0)),
			"hp": int(d.player_hp),
			"shield": int(d.player_shield),
			"enemy_hp": int(d.enemy_hp),
			"enemy_hp_max": int(d.enemy_hp_max),
			"enemy_armor": int(d.enemy_armor),
			"gold": int(d.gold),
			"jam": int(d.pending_jam_reel),
			"lock": int(d.pending_lock_reel),
			"chaos": bool(d.pending_chaos),
			"auto_stop": bool(d.pending_auto_stop),
		})
	return out


# 与 I7 驱动同口径的完美目押（既有 readability 目标），不改伤害/数值。
func _one_turn(d: DuelController) -> String:
	d._on_spin_pressed()
	var frames := 0
	var target: String = d.readability.target_symbol_path
	while frames < 900:
		frames += 1
		if d.reel_system.spinning:
			var r: int = -1
			if d.debuffs != null and d.debuffs.entangle_active():
				r = d.debuffs.entangle_next(d.reel_system)
			else:
				r = _next_reel(d)
			if r >= 0 and not d.reel_system.reel_stopped[r] and not d.reel_system.is_absorbing(r):
				var strip: Array = d.reel_system.reel_strips[r]
				if not strip.is_empty():
					var idx := 0
					for i in range(strip.size()):
						if String(strip[i][0].resource_path) == target:
							idx = i
							break
					d.reel_system.reel_cursor[r] = idx
					d.reel_system.lock_reel(r, false, "player")
		elif not d._busy:
			return "OK"
		await get_tree().process_frame
	return "TURN_TIMEOUT"


func _next_reel(d: DuelController) -> int:
	for r in range(d.reel_system.reel_stopped.size()):
		if not d.reel_system.reel_stopped[r] and not d.reel_system.has_pending_stop(r):
			return r
	return -1


# ---------------------------------------------------------------------------
# D · K6 边界（保留项 + 禁止项反证）
# ---------------------------------------------------------------------------
func _test_k6_boundaries() -> void:
	SaveSystem.reset_lobby_data()
	var d: DuelController = await _boot(6060)
	if d == null:
		_check(false, "D 可启动战斗实例")
		return
	d.hud.hide_enemy_tour()
	# D1①④：低血普通怪一回合击杀；玩家先结算、敌人死亡中断本回合
	var r: RoomData = d.current_room.duplicate() as RoomData
	r.hp = 1
	r.armor = 0
	d.start_room_data(r, d.room_index)
	await get_tree().process_frame
	var hp_before: int = d.player_hp
	var res: String = await _one_turn(d)
	var one_kill: bool = res == "OK" and d.enemy_hp <= 0 \
		and d.game_state == DuelController.FlowState.WON and d.turn_count == 1 and d.player_hp == hp_before
	print("T3K|K6_ONEKILL|res=%s|turn=%d|enemy_hp=%d|hp=%d/%d|state=%d" % [
		res, d.turn_count, d.enemy_hp, d.player_hp, d.player_hp_max, int(d.game_state)])
	_check(one_kill, "D1 低血普通怪一回合击杀；玩家先结算、敌人死亡后本回合不再行动、展示不延长战斗")
	d.queue_free()
	await get_tree().process_frame
	# D1③：干扰意图按幕开放（真实房间序列中 Act1 首房 profile 无未开放意图）
	var d2: DuelController = await _boot(111)
	var pid_ok: bool = true
	for room in d2.ROOMS:
		if room == null or (room.kind != "normal" and room.kind != "elite" and room.kind != "boss"):
			continue
		var p: Dictionary = d2.status_system.legal_intent_profile(room)
		if int(room.act) < 2 and (p.has("jam") or p.has("lock") or p.has("chaos") or p.has("auto_stop")):
			# 仅房间显式表（BOSS 逃生口）允许；普通/精英默认表不允许
			if room.intents.is_empty() or room.kind != "boss":
				pid_ok = false
	print("T3K|K6_ACT|ok=%s" % str(pid_ok))
	_check(pid_ok, "D1 干扰意图按幕开放（Act1 普通/精英无 jam/lock/chaos/auto_stop）")
	# D1⑤：精英/Boss 压力仍在（机制实例化 + 数值/合法意图非空）
	var boss: RoomData = null
	var elite: RoomData = null
	for room in d2.ALL_ROOMS:
		if room == null:
			continue
		if boss == null and room.kind == "boss" and room.gimmick_script != null:
			boss = room
		if elite == null and room.kind == "elite":
			elite = room
	var pressure_ok: bool = boss != null and elite != null
	var boss_rows := 0
	if boss != null:
		d2.start_room_data(boss, d2.room_index)
		await get_tree().process_frame
		boss_rows = d2.intent_share_rows(boss).size()
		pressure_ok = pressure_ok and d2.current_gimmick != null and d2.enemy_hp_max > 0 \
			and d2.enemy_atk > 0 and boss_rows >= 1
	print("T3K|K6_PRESSURE|boss_gimmick=%s|hp=%d|atk=%d|rows=%d" % [
		str(d2.current_gimmick != null), d2.enemy_hp_max, d2.enemy_atk, boss_rows])
	_check(pressure_ok, "D1 精英/Boss 压力保留（Boss 机制仍实例化、HP/攻击/合法意图非空）")
	d2.queue_free()
	await get_tree().process_frame
	# D2 禁止项静态反证：seen_enemy_profiles 只在首遇/图鉴 UI 路径出现，伤害/奖励路径不得引用
	var src := FileAccess.get_file_as_string("res://scripts/battle/duel_controller.gd")
	var hits := 0
	for line in src.split("\n"):
		if line.contains("seen_enemy_profiles"):
			hits += 1
	var forbidden_refs: bool = false
	for bad in ["_deal_damage", "apply_damage", "award_gold", "_settle_kill", "on_reward"]:
		var idx := src.find(bad)
		while idx >= 0:
			var line_start: int = src.rfind("\n", idx)
			var line_end: int = src.find("\n", idx)
			var chunk := src.substr(line_start + 1, line_end - line_start - 1)
			if chunk.contains("seen_enemy_profiles"):
				forbidden_refs = true
			idx = src.find(bad, idx + 1)
	print("T3K|K6_FORBID|seen_refs=%d|forbidden_refs=%s" % [hits, str(forbidden_refs)])
	_check(hits > 0 and not forbidden_refs,
		"D2 反证：seen 集合只用于首遇/UI；伤害/结算/奖励路径无引用（无血锁/无首遇减伤/无额外奖励）")


# ---------------------------------------------------------------------------
# E · 敌人数值快照哈希
# ---------------------------------------------------------------------------
func _test_enemy_snapshot() -> void:
	var snap := _enemy_snapshot()
	var text := _snap_text(snap)
	var h := text.sha256_text()
	print("T3K|SNAPSHOT|hash=%s|rooms=%d|archetypes=%d|probes=%d|chars=%d" % [
		h, int(snap["rooms"].size()), int(snap["archetypes"].size()),
		int(snap["profiles"].size()), text.length()])
	if EXPECTED_SNAPSHOT == "":
		print("T3K|SNAPSHOT_UNPINNED")
	else:
		_check(h == EXPECTED_SNAPSHOT, "E1 敌人数值/意图/按幕/抗扰快照哈希与基线一致")


func _enemy_snapshot() -> Dictionary:
	var rooms: Array = []
	for p in _scan("res://resources/rooms"):
		var r: RoomData = load(p)
		if r == null:
			continue
		var intents: Array = []
		for it in r.intents:
			if it != null:
				intents.append("%s:%s" % [String(it.id), str(it.weight)])
		rooms.append({
			"path": p, "name": r.name, "hp": r.hp, "atk": r.atk, "armor": r.armor,
			"element": r.element, "kind": r.kind, "act": r.act, "final": r.final_boss,
			"archetype": r.archetype.resource_path if r.archetype != null else "",
			"gimmick": r.gimmick_script.resource_path if r.gimmick_script != null else "",
			"intents": intents,
			"params": JSON.stringify(r.gimmick_params),
		})
	var archetypes: Array = []
	for p in _scan("res://resources/archetypes"):
		var a: EnemyArchetype = load(p)
		if a == null:
			continue
		var keys: Array = a.intent_weights.keys()
		keys.sort()
		var weights: Array = []
		for k in keys:
			weights.append("%s:%s" % [String(k), str(a.intent_weights[k])])
		archetypes.append({
			"path": p, "id": a.id, "hp": a.hp_base, "atk": a.atk_base, "armor": a.armor_base,
			"weights": weights,
		})
	# 行为探针：按幕开放 + 抗扰 + 显式表逃生口（同一 profile 代码路径）
	var probes: Array = []
	var st := _fake()
	for act in [1, 2, 3]:
		for kind in ["normal", "elite"]:
			probes.append("p:%s:%d:%s" % [kind, act, _fmt(st.legal_intent_profile(_synthetic(kind, act)))])
	probes.append("p:boss:1:%s" % _fmt(st.legal_intent_profile(_synthetic("boss", 1))))
	for p in _scan("res://resources/archetypes"):
		var a: EnemyArchetype = load(p)
		if a == null:
			continue
		for act in [1, 2, 3]:
			probes.append("a:%s:%d:%s" % [a.id, act, _fmt(st.legal_intent_profile(_synthetic("normal", act, a)))])
	var escape := _synthetic("boss", 1)
	var ej: IntentData = (load(JAM) as IntentData).duplicate()
	var el: IntentData = (load(LOCK) as IntentData).duplicate()
	ej.weight = 10.0
	el.weight = 5.0
	escape.intents.append(ej)
	escape.intents.append(el)
	probes.append("x:escape:%s" % _fmt(st.legal_intent_profile(escape)))
	for rf in [1.0, 0.76, 0.52]:
		probes.append("r:%.2f:%s" % [rf, _fmt(_fake(rf).legal_intent_profile(_synthetic("normal", 2)))])
	probes.append("r:dep:%s" % _fmt(_fake(0.5, 1).legal_intent_profile(_synthetic("normal", 2))))
	return {"rooms": rooms, "archetypes": archetypes, "profiles": probes}


func _snap_text(snap: Dictionary) -> String:
	# 稳定序列化：rooms/archetypes 已按路径扫描顺序（ResourceScan 排序），字段顺序固定。
	return JSON.stringify(snap)


func _scan(dir_path: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(dir_path)
	if d == null:
		return out
	d.list_dir_begin()
	var f := d.get_next()
	while f != "":
		if not d.current_is_dir() and f.ends_with(".tres"):
			out.append(dir_path.trim_suffix("/") + "/" + f)
		f = d.get_next()
	d.list_dir_end()
	out.sort()
	return out


func _fmt(p: Dictionary) -> String:
	var keys: Array = p.keys()
	keys.sort()
	var parts: Array[String] = []
	for k in keys:
		parts.append("%s=%s" % [String(k), str(p[k])])
	return ",".join(parts)


func _keys(p: Dictionary) -> Array:
	var keys: Array = p.keys()
	keys.sort()
	return keys


func _has_all(p: Dictionary, keys: Array) -> bool:
	for k in keys:
		if not p.has(k):
			return false
	return true


# ---------------------------------------------------------------------------
# 启动/收尾
# ---------------------------------------------------------------------------
func _boot(s: int, seen_ids: Array = [], confirm: bool = true) -> DuelController:
	if not seen_ids.is_empty():
		var lb: Dictionary = SaveSystem.load_lobby_data()
		var m: Dictionary = (lb.get("seen_enemy_profiles", {}) as Dictionary).duplicate()
		for id in seen_ids:
			m[String(id)] = true
		lb["seen_enemy_profiles"] = m
		SaveSystem.save_lobby_data(lb)
		SaveSystem.flush_lobby_data()
	seed(s)
	var d: DuelController = DUEL_SCENE.instantiate() as DuelController
	add_child(d)
	await get_tree().process_frame
	await get_tree().process_frame
	d.demo_config.enabled = false
	if d.reel_system != null:
		d.reel_system._timer.stop()
	d.selected_loadout.assign([FIRE, IRON])
	d.selected_skills.assign([HASTE, BOLT])
	d.selected_charms.clear()
	d.selected_consumables.assign([HEAL, PURIFY])
	d.readability.apply_preset("readable")
	if confirm:
		d._confirm_loadout()
		await get_tree().process_frame
	return d


func _finish() -> void:
	print("T3K|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
