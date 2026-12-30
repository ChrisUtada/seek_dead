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
# 2026-12-06 W6：ACT1 12 只普通怪的 intent_cycle / gimmick_params / mechanic_summary / counter_tags
# 按 W6 §2/§4 正式改写（HP/ATK/护甲未动），快照哈希按新内容重钉一次：
#   旧 dd49a7ed...623a → 新 85c63bbe...29fd（同一工作树两次运行一致）。
# 2026-12-07 W7：ACT2 12 只普通怪写入 intent_cycle / duty / counter_tags / mechanic_summary，
# 圣壳/石壳补起始护甲并改用专用 bulwark_act2；新增 striker_act2 / status_sower_act2。
#   HP/ATK 未动；快照哈希重钉一次（同一工作树两次运行一致）：
#   旧 85c63bbe...29fd → 新 846df9ae...908c（archetypes 15→18）。
# 2026-12-07 W8：ACT3 12 只普通怪写入 intent_cycle / duty / counter_tags / mechanic_summary，
# 深渊蛮兵 20 甲 / 熔壳 20 甲 / 黑曜 15 甲；新增 striker_act3 / status_sower_act3 / trickster_act3。
#   HP/ATK 均未动；快照哈希重钉一次（同一工作树两次运行一致）：
#   旧 846df9ae...908c → 新 9cd42e05...a1c2（archetypes 18→21）。
# 2026-12-07 W10：9 个 ACT1+ACT2 BOSS 写入 intent_cycle / duty / counter_tags / mechanic_summary
#   并补齐阶段字段（冰封铁瓮/迷宫/躁怒/天平/无名虚空 P2，呓语教徒单阶段）；HP/ATK 未动。
#   快照哈希重钉一次（同一工作树两次运行一致）：
#   旧 9a8462f3...3f01 → 新 60b02a9c...17be（rooms 61 / archetypes 21 不变）。
# 2026-12-08 W12 阶段二：按分幕带宽校准 HP/ATK（ACT1/2/3，含毒针群蝠 HP 定位修复）。
#   机制/意图/按幕/抗扰规则未改，但数值进入快照，故重钉一次（同一工作树两次运行一致）：
#   旧 60b02a9c...17be → 新 746713a3...f184（rooms 61 / archetypes 21 不变）。
#   同单修正 D1 非确定性：_boot 现设 forced_run_seed=s（原取墙钟，首房跨进程随机，
#   会抽到首拍零伤害的普通怪导致 D1 随机红；HEAD 上同样可复现）。
# 2026-12-09 W16：B2 数值离群落点 + A2 开场压力（5 只离群怪 HP 上调、11 只开场 ATK 下调），
#   机制/意图/按幕/抗扰规则未改，但数值进入快照，故重钉一次（同一工作树两次运行一致）：
#   旧 746713a3...f184 → 新 1a09d159...831c（rooms 61 / archetypes 21 不变）。
# 2026-12-12 W12 目标带重定：3 只房 HP 下调（重锤蛮兵 0→120 / 寒铁精英 113→102 /
#   圣盾守关 155→140；ria、机制、意图、按幕、抗扰规则均未改），数值进入快照，重钉一次：
#   旧 1a09d159...831c → 新 ab60527b...f970（两次独立进程读数一致；rooms 61 / archetypes 21 不变）。
# 2026-12-14 阶段 1 ACT1 重做：12 普通 + 4 精英 HP/甲/意图复合声明进入快照（机制类型不改），
#   旧 ab60527b...f970 → 新 200e495c...198d（两次独立进程读数一致；rooms 61 / archetypes 21 不变）。
# 2026-12-14 追加毒壳壁垒 stun=1 参数字段后快照再次变化：
#   200e495c...198d → bbce63a4...724eb（两次独立进程读数一致；rooms 61 / archetypes 21 不变）。
# 2026-12-14 阶段 2 ACT2 普通重做：12 只 ACT2 普通 HP/ATK/甲/意图复合声明/参数进入快照
#   （机制类型不改），bbce63a4...724eb → e741b25c...1a5（以两次独立进程复核为准；rooms 61 / archetypes 21 不变）。
# 2026-12-15 复核 A：毒雾/暗行/亵渎 HP 回退方案值（120/120/155）进入快照，
#   e741b25c...1a5 → 76ca8677...8ef4（两次独立进程复核一致；rooms 61 / archetypes 21 / probes 75 / chars 28161 不变）。
# 2026-12-15 阶段 3 ACT3 普通重做：12 只 ACT3 普通 HP/ATK/护甲/机制参数与摘要进入快照
#   （机制类型不改），76ca8677...8ef4 → 168a2c9e...f7cfa（两次独立进程复核一致；
#   rooms 61 / archetypes 21 / probes 75 / chars 28280）。
# 2026-12-16 阶段 3 复核修复：虚空回响 ATK 20→10（仅本只，HP 160/机制不变）进入快照，
#   168a2c9e...f7cfa → 04ce810f...c514（两次独立进程复核一致；
#   rooms 61 / archetypes 21 / probes 75 / chars 28280）。
# 2026-12-17 阶段 4 ACT2/ACT3 精英 8 只重做：HP/ATK/护甲/机制参数与摘要进入快照
#   （机制类型不改；领主/守望因真实 110 HP 原 100% 死亡各下调本只 ATK 至 10），
#   04ce810f...c514 → d3abeceb...1b8a（两次独立进程复核一致；
#   rooms 61 / archetypes 21 / probes 75 / chars 28353）。
# 2026-12-20 阶段 6 最终 BOSS：勇者的阴影 HP 515→535（唯一数值改动）进入快照，旧 f1e6ca8f...3359 → 新 8522297f...447a（两次独立进程复核一致；rooms 61 / archetypes 21 / probes 75 / chars 28348）。
# 2026-12-23 阶段 9B 目标平衡调值收口（12 只仅怪物侧 gimmick_params/摘要进入快照；基础 HP/ATK/护甲未动），8522297f...447a → e3ec50fa...c3（两次独立进程复核一致；rooms 61 / archetypes 21 / probes 75 / chars 28357）。
# 2026-12-28 充能退役承接与 P0-1 三只 ACT3 血牛 hp 清理（520→175 / 380→165 / 360→180）重钉；其余 HP/ATK/护甲未动。
# 2026-12-29 P1-1 怪物曲线校准：22 个房间 .tres 显式 hp/atk 调值（不含共享 archetype 改动、不含 intent_cycle 入哈希）
# 实测快照哈希重钉：3aed85f754fc84361be69d470768a7e6af17131147d28903a225cd4b807620df → 下列新值
# （rooms=61 | archetypes=21 | probes=75 | chars=28325；其余字段均未变化）。
# Stage 9C 收口重钉（两次全新独立 APPDATA 进程读数均为 697f1250…f4f，旧 9e1296cf…；rooms=61 archetypes=21 probes=75 chars=28328）。
const EXPECTED_SNAPSHOT := "697f1250b87a9b2933e745ecc540b095ad8e1aed7c8a2e6fe9b437db6972ef4f"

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
	await _test_ui_removed()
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
func _test_ui_removed() -> void:
	# 2026-12-01：用户裁定删除全部攻略式 UI——首遇导览、可行动比例、机制 tooltip、
	# 重击/净化提示、🎯 目标建议、局末建议。这里用真实实例 + 源码反证确认它们不存在。
	var d: DuelController = await _boot(777)
	_check(d != null, "F 可启动战斗实例")
	if d == null:
		return
	var hud = d.hud
	_check(not hud.has_method("show_enemy_tour") and not hud.has_method("is_enemy_tour_visible"),
		"F1 首遇导览 API 已移除")
	_check(not hud.has_method("legal_intent_rows_ui") and not hud.has_method("legal_intent_ui_text"),
		"F2 可行动比例标签 API 已移除")
	_check(not hud.has_method("set_legal_intent_expanded"), "F3 可行动面板展开状态已移除")
	_check(not d.has_method("open_enemy_tour") and not d.has_method("enemy_tour_info"),
		"F4 敌情按钮与导览内容接口已移除")
	_check(not d.has_method("intent_share_rows"), "F5 意图比例归一化接口已移除")
	_check(not ("seen_enemy_profiles" in d), "F6 seen_enemy_profiles 持久化已移除")
	_check(String(hud.enemy_mechanic_label.tooltip_text) == "", "F7 敌人机制说明 tooltip 为空")
	# W2（2026-12-06）：固定短循环房会在 tooltip 显示「循环 k/n」进度（§3.5），
	# 这不是攻略式建议；F8 的原意是禁止对策提示，故允许空串或纯循环进度。
	var intent_tip := String(hud.enemy_intent_label.tooltip_text)
	_check(intent_tip == "" or intent_tip.begins_with("循环 "),
		"F8 下一意图不再附对策提示（仅允许循环进度；实测「%s」）" % intent_tip)
	_check(String(hud.p1_target_label.text) == "" and String(hud.p1_target_label.tooltip_text) == "",
		"F9 目标推荐行不输出任何建议")
	var rs_src := FileAccess.get_file_as_string("res://scripts/systems/run_summary.gd")
	_check(not rs_src.contains("下一局建议"), "F10 局末不再给下一局建议")
	var ob_src := FileAccess.get_file_as_string("res://scripts/systems/onboarding_assist.gd")
	_check(not ob_src.contains("hint(") and not ob_src.contains("STEPS"), "F11 首局四条教学已移除")
	var sf_src := FileAccess.get_file_as_string("res://scripts/battle/room_flow.gd")
	_check(not sf_src.contains("boss_public_info"), "F12 清房后不再公开首领机制")
	d.queue_free()
	await get_tree().process_frame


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


func _test_k6_boundaries() -> void:
	SaveSystem.reset_lobby_data()
	var d: DuelController = await _boot(6060)
	if d == null:
		_check(false, "D 可启动战斗实例")
		return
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
		boss_rows = d2.status_system.legal_intent_profile(boss).size()
		pressure_ok = pressure_ok and d2.current_gimmick != null and d2.enemy_hp_max > 0 \
			and d2.enemy_atk > 0 and boss_rows >= 1
	print("T3K|K6_PRESSURE|boss_gimmick=%s|hp=%d|atk=%d|rows=%d" % [
		str(d2.current_gimmick != null), d2.enemy_hp_max, d2.enemy_atk, boss_rows])
	_check(pressure_ok, "D1 精英/Boss 压力保留（Boss 机制仍实例化、HP/攻击/合法意图非空）")
	d2.queue_free()
	await get_tree().process_frame
	# D2：2026-12-01 删除首遇集合——控制器源码不得再出现 seen_enemy_profiles
	var src := FileAccess.get_file_as_string("res://scripts/battle/duel_controller.gd")
	_check(not src.contains("seen_enemy_profiles"), "D2 首遇集合与持久化已从控制器移除")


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
			"compound": r.compound_intents,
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
func _boot(s: int, confirm: bool = true) -> DuelController:
	seed(s)
	var d: DuelController = DUEL_SCENE.instantiate() as DuelController
	add_child(d)
	await get_tree().process_frame
	await get_tree().process_frame
	d.demo_config.enabled = false
	# W12（2026-12-08）：未设 forced_run_seed 时 shop_run_seed 取墙钟（Time.get_ticks_msec），
	# 同一进程内也会因启动时刻不同而抽到不同首房，D1「低血普通怪一回合击杀」曾因此随机红。
	# 固定为传入种子，让整条链路（房序列/条带/意图）跨进程可复现；生产默认行为不变。
	d.forced_run_seed = s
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
		# 节点模式确认配装不再自动开首房：按真实节点路径进入本幕第一个节点房
		# （等价线性口径的「房 0」，保留同一 RNG 流与房内容）。线性口径下本函数为空转。
		await _enter_first_node(d)
		await get_tree().process_frame
	return d


# 节点模式：章节头确认 → 岔路选第一项 → 进房；线性模式什么也不做（已自动开房）。
func _enter_first_node(d: DuelController) -> void:
	if d.run_nodes == null:
		return
	var ci = d._chapter_intro
	if ci != null and ci.visible:
		ci.auto_continue("power")
	if d._chapter_pending_next_idx >= 0:
		d._chapter_pending_next_idx = -1
	d._node_present_current()
	if d.run_nodes.is_reel_node():
		if d.run_nodes.reel_requires_spin():
			d.node_reel_spin()
			d.run_nodes.route_reel.advance(0.5)
			d.node_reel_stop()
			d._on_route_reel_settled()
		else:
			d.node_choose(0)
	elif d.current_room == null:
		d._node_enter_current()


func _finish() -> void:
	print("T3K|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)
