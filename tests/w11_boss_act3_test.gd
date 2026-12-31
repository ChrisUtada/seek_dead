extends Node

# ============================================================================
# W11a（2026-12-07）ACT3 三只 BOSS · 机制循环合同（闸门第 107 步）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/w11_boss_act3_test.tscn
# 输出：W11M|RESULT PASS/FAIL (checks=.. fails=..)；W11M|R7/R8/R4/P2/P3 读数行
#
# 覆盖（W11a 工单 §6，G 组勇者专项属 W11b，本套件不碰 hero_shadow）：
#   A 结构：3 只 ACT3 BOSS；intent_cycle / duty / counter_tags / 摘要 / 无锁血 / 数值未改。
#   B 首触发：污染置入 / P2 切冰叠甲 / 罪业首次判定（空转 + 重复同符号；受击不加罪）。
#   C 阶段内第二次：第二次注废 / P2 第二段预告 / 第二次叠甲与挂毒 / 第二次罪业与第二段剥盾。
#   D 两种应对：counter_tags 的每个标签都有真实可执行路径。
#   E 阶段边界 + 切换拍仍攻击：切换不改已公布意图，切换拍 enemy_acted=true 且真实造成伤害。
#   F 深渊专项：污染上限 ≤20 / 净化 floor(30%) 且每房 ≤1 次 / P2 预告拍不重转 / P3 仍有应对拍。
#   H R7/R8/R4：Run D 覆盖源码守卫 / rule_every lint / 三列同符号异元素口径。
#   I 相位探针：P2/P3 阈值上下各一次（直接 HP 边界，不依赖免检清单）。
#
# 纪律：只读产品行为；循环路径零 RNG；不改数值、不消耗额外 RNG 作为断言手段。
# ============================================================================

const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"
const CLEANSE_POTION := "res://resources/consumables/cleanse_potion.tres"
const FIRE_PATH := "res://resources/symbols/fire_slash.tres"
const DIRECT := ["attack", "heavy", "double"]

const TripleRule = preload("res://scripts/battle/triple_rule.gd")

# W11a 基准表（工单 §2.1–§2.3；hero_shadow 属 W11b 不在此表）。
# W12 阶段二（2026-12-08）：碎裂魔王 HP 440 → 668（ACT3 BOSS 带 17–19 校准），
# 仅同步本表 HP；机制/循环/标签未改。
const EXPECTED := {
	"深渊监视者": {"script": "abyss_erosion_gimmick",
		"cycles": [["attack", "attack", "heavy"]],
		"duty": "operation", "tags": ["two_cols", "purify"], "act": 3,
		"hp": 480, "atk": 7, "armor": 35},
	"碎裂魔王": {"script": "split_ego_gimmick",
		"cycles": [["attack", "attack", "heavy"], ["attack", "heavy", "attack"], ["attack", "attack", "heavy"]],
		"duty": "output", "tags": ["armor_break", "cleanse"], "act": 3,
		"hp": 600, "atk": 7, "armor": 20},
	"耻辱审判官": {"script": "shame_counter_gimmick",
		"cycles": [["attack", "heavy", "attack"]],
		"duty": "operation", "tags": ["focus_fire", "switch_symbol"], "act": 3,
		"hp": 430, "atk": 7, "armor": 25},
}

var _checks := 0
var _fails := 0
var _duel: DuelController


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	_duel = await _boot()
	if _duel == null:
		print("W11M|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_group_a_structure()
	_group_b_first()
	_group_c_second()
	_group_d_counters()
	_group_e_phase_switch()
	_group_f_abyss()
	_group_h_r7_r8_r4()
	_group_i_phase_probe()
	print("---")
	print("W11M|RESULT %s (checks=%d fails=%d)"
		% ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# A · 结构
# ---------------------------------------------------------------------------
func _group_a_structure() -> void:
	_check(EXPECTED.size() == 3, "A 基准表覆盖 3 只 ACT3 BOSS（hero_shadow 归 W11b）")
	var seen := 0
	for nm in EXPECTED:
		var exp: Dictionary = EXPECTED[nm]
		var room := _room(nm)
		_check(room != null, "A 找到 BOSS %s" % nm)
		if room == null:
			continue
		seen += 1
		_check(String(room.kind) == "boss", "A %s kind=boss（%s）" % [nm, String(room.kind)])
		_check(int(room.act) == int(exp["act"]), "A %s 在 ACT%d" % [nm, int(exp["act"])])
		var script_name: String = room.gimmick_script.resource_path.get_file().get_basename() if room.gimmick_script != null else ""
		_check(script_name == String(exp["script"]), "A %s 挂 %s（实测 %s）" % [nm, exp["script"], script_name])
		_check(_same(_arr(room.intent_cycle), exp["cycles"][0]), "A %s 循环=%s" % [nm, str(exp["cycles"][0])])
		_check(String(room.duty) == String(exp["duty"]), "A %s duty=%s" % [nm, String(exp["duty"])])
		_check(_same(_arr(room.counter_tags), exp["tags"]), "A %s 应对标签=%s" % [nm, str(exp["tags"])])
		_check(String(room.mechanic_summary) != "", "A %s 有可见机制摘要" % nm)
		_check(int(room.max_non_attack_streak) == 2,
			"A %s 连续非攻击上限保持 2（未误设 0/1，实测 %d）" % [nm, int(room.max_non_attack_streak)])
		_check(int(room.hp) == int(exp["hp"]) and int(room.atk) == int(exp["atk"]) and int(room.armor) == int(exp["armor"]),
			"A %s 数值带未改（HP%d/ATK%d/甲%d）" % [nm, int(room.hp), int(room.atk), int(room.armor)])
		_check(is_equal_approx(float(room.gimmick_params.get("phase2_hp_ratio", 0.66)), 0.66)
			and is_equal_approx(float(room.gimmick_params.get("phase3_hp_ratio", 0.33)), 0.33),
			"A %s 阶段阈值字段保持 66%%/33%%" % nm)
		_start(room)
		var g = _duel.current_gimmick
		_check(g != null and int(g.hp_floor(_duel)) == -1, "A %s 无锁血下限" % nm)
		# 阶段内拍序可复现（每阶段两次起局一致；零 RNG）。
		var cycles: Array = exp["cycles"]
		for i in cycles.size():
			var a := _seq_phase(room, i + 1, 6)
			var b := _seq_phase(room, i + 1, 6)
			_check(_same_seq(a, b), "A %s P%d 内 6 拍循环可复现（%s）" % [nm, i + 1, str(a)])
			_check(_matches_cycle(a, cycles[i]),
				"A %s P%d 循环与配置一致（实测 %s）" % [nm, i + 1, str(a)])
	_check(seen == 3, "A 3 只 BOSS 全部在房间表里（实测 %d）" % seen)


# ---------------------------------------------------------------------------
# B · 首触发
# ---------------------------------------------------------------------------
func _group_b_first() -> void:
	# 1 深渊监视者：首拍注废（列号宣告期定）；P2 首段闪回预告→下一拍兑现。
	var abyss := _room("深渊监视者")
	_start(abyss)
	_turn(abyss, 1)
	_check(int(_duel.boss_trash) > 0, "B 深渊首拍注废 +%d" % int(_duel.boss_trash))
	_check(int(duel_g().last_trash_reel) == int(_duel.status_system.declared_reel()),
		"B 深渊注废列由 declared_reel 宣告（%d）" % int(duel_g().last_trash_reel))
	_check(int(_duel.enemy_intent.get("trash_reel", -1)) == int(duel_g().last_trash_reel),
		"B 深渊注废列随意图公开")
	_force_phase(abyss, 2)
	_check(bool(duel_g()._phase2) and int(_duel.enemy_armor) == 40, "B 深渊 P2 入场护甲 40")
	_turn(abyss, 1)
	_turn(abyss, 2)
	_turn(abyss, 3)
	_check(bool(duel_g()._flashback_armed), "B 深渊 P2 第 3 拍公开「下拍闪回」预告")
	_check(not bool(duel_g().consume_flashback()), "B 深渊预告当拍不重转")
	_turn(abyss, 4)
	_check(bool(duel_g().consume_flashback()), "B 深渊预告兑现：下一拍停轮强制重转")

	# 2 碎裂魔王：P2 切冰 + 首段叠甲；P3 切毒 + 首段挂毒。
	var sk := _room("碎裂魔王")
	_start(sk)
	_turn(sk, 1)
	_check(_intent_type() == "attack" and is_equal_approx(float(_duel.boss_atk_mult), 0.9),
		"B 魔王 P1 首拍攻击 ×0.9")
	_force_phase(sk, 2)
	_check(bool(duel_g()._phase2) and String(_duel.enemy_element) == "ice" and is_equal_approx(float(_duel.boss_atk_mult), 0.85),
		"B 魔王 P2 切冰且攻击 ×0.85")
	_duel.enemy_armor = 20
	_duel.enemy_armor_max = 20
	var armor0 := int(_duel.enemy_armor)
	_turn(sk, 2)
	_check(duel_g().recovery_window(_duel) and int(_duel.enemy_armor) == armor0,
		"B 魔王 P2 转换首拍僵直不叠甲")
	_turn(sk, 3)
	_check(int(_duel.enemy_armor) == armor0 + 6, "B 魔王 P2 首段叠甲 +6（%d→%d）" % [armor0, int(_duel.enemy_armor)])
	_force_phase(sk, 3)
	_check(bool(duel_g()._phase3) and String(_duel.enemy_element) == "poison", "B 魔王 P3 切毒")
	_turn(sk, 4)
	_check(int(_duel.player_status.get("poison", 0)) == 0, "B 魔王 P3 转换首拍僵直不挂毒")
	_turn(sk, 5)
	_check(int(_duel.player_status.get("poison", 0)) == 2, "B 魔王 P3 首段挂毒 2 层")

	# 3 耻辱审判官：受击不加罪；空转 + 重复同符号各 +1（每回合至多一次）。
	var inq := _room("耻辱审判官")
	_start(inq)
	_turn(inq, 1)
	_set_duplicate_grid(false)
	_duel.player_hp -= 10
	_duel.enemy_hp -= 5
	duel_g().on_turn_resolved(_duel)
	_check(int(duel_g()._sins) == 0, "B 审判官受击不再加罪（罪业 %d）" % int(duel_g()._sins))
	duel_g().on_turn_resolved(_duel)
	_check(int(duel_g()._sins) == 1, "B 审判官空转记罪 +1（%d）" % int(duel_g()._sins))
	_set_duplicate_grid(true)
	_duel.enemy_hp -= 5
	duel_g().on_turn_resolved(_duel)
	_check(int(duel_g()._sins) == 2, "B 审判官重复同符号记罪 +1（%d）" % int(duel_g()._sins))


# ---------------------------------------------------------------------------
# C · 阶段内第二次触发
# ---------------------------------------------------------------------------
func _group_c_second() -> void:
	# 深渊：第二次注废递增；P2 第二段预告 → 第二次强制重转。
	var abyss := _room("深渊监视者")
	_start(abyss)
	_turn(abyss, 1)
	var t1 := int(_duel.boss_trash)
	_turn(abyss, 2)
	_check(int(_duel.boss_trash) > t1, "C 深渊第二次注废递增（%d→%d）" % [t1, int(_duel.boss_trash)])
	_start(abyss)
	_force_phase(abyss, 2)
	for n in range(1, 8):
		_turn(abyss, n)
		if n == 3 or n == 6:
			_check(bool(duel_g()._flashback_armed), "C 深渊 P2 第 %d 拍第二次/第三次预告" % n)
		if n == 4:
			_check(bool(duel_g().consume_flashback()), "C 深渊 P2 第二次预告兑现")
		if n == 7:
			_check(bool(duel_g().consume_flashback()), "C 深渊 P2 第三次预告兑现")

	# 魔王：第二次叠甲、第二次挂毒。
	var sk := _room("碎裂魔王")
	_start(sk)
	_force_phase(sk, 2)
	_duel.enemy_armor = 20
	_duel.enemy_armor_max = 20
	_turn(sk, 1)
	_check(duel_g().recovery_window(_duel), "C 魔王 P2 僵直拍")
	_turn(sk, 2)
	var a1 := int(_duel.enemy_armor)
	_turn(sk, 3)
	_check(int(_duel.enemy_armor) == a1 + 6, "C 魔王 P2 第二次叠甲 +6（%d→%d）" % [a1, int(_duel.enemy_armor)])
	_force_phase(sk, 3)
	_turn(sk, 4)
	_turn(sk, 5)
	var p1 := int(_duel.player_status.get("poison", 0))
	_turn(sk, 6)
	_check(int(_duel.player_status.get("poison", 0)) == p1 + 2,
		"C 魔王 P3 第二次挂毒 +2（%d→%d）" % [p1, int(_duel.player_status.get("poison", 0))])

	# 审判官：第二次罪业 + P2 第二段剥盾（预告→执行各两次）。
	var inq := _room("耻辱审判官")
	_start(inq)
	_turn(inq, 1)
	_set_duplicate_grid(true)
	_duel.enemy_hp -= 5
	duel_g().on_turn_resolved(_duel)
	_check(int(duel_g()._sins) == 1, "C 审判官第一次重复记罪（%d）" % int(duel_g()._sins))
	_duel.enemy_hp -= 5
	duel_g().on_turn_resolved(_duel)
	_check(int(duel_g()._sins) == 2, "C 审判官第二次重复记罪（%d）" % int(duel_g()._sins))
	_force_phase(inq, 2)
	_check(bool(duel_g()._peel_pending), "C 审判官 P2 入场先宣告（盾未清）")
	_duel.player_shield = 10
	_turn(inq, 2)
	_check(int(_duel.player_shield) == 0, "C 审判官第一次剥盾执行（预告兑现）")
	_duel.player_shield = 10
	_turn(inq, 3)
	_check(bool(duel_g()._peel_pending) and int(_duel.player_shield) == 10,
		"C 审判官第二次剥盾先宣告且保留护盾")
	_turn(inq, 4)
	_check(int(_duel.player_shield) == 0, "C 审判官第二次剥盾执行（预告兑现）")


# ---------------------------------------------------------------------------
# D · 两种应对
# ---------------------------------------------------------------------------
func _group_d_counters() -> void:
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		for tag in room.counter_tags:
			_start(room)
			_check(_probe_counter(String(tag), room), "D %s 的应对「%s」真实可执行" % [nm, String(tag)])


func _probe_counter(tag: String, _room: RoomData) -> bool:
	match tag:
		"two_cols":
			# 注废列公开可读，另两列保持可操作（玩家把输出压在非注废列）。
			var r := _turn(_room("深渊监视者"), 1)
			var col := int(r.get("trash_reel", -1))
			return col >= 0 and col < DuelController.REELS and DuelController.REELS - 1 >= 2
		"purify":
			_duel.boss_trash = 24
			_duel.boss_trash_purify_used = false
			_duel.consumable_system.use_purify(load(PURIFY_POTION))
			var first := int(_duel.boss_trash)
			_duel.consumable_system.use_purify(load(PURIFY_POTION))
			return first == 17 and int(_duel.boss_trash) == 17
		"armor_break":
			_duel.enemy_armor = 50
			_duel.enemy_armor_max = 50
			_duel.combat.on_counter("special")
			return int(_duel.enemy_armor) < 50
		"cleanse":
			_duel.player_status["poison"] = 3
			_duel.consumable_system.use_cleanse(load(CLEANSE_POTION))
			return int(_duel.player_status.get("poison", 0)) == 0
		"focus_fire":
			var before := int(duel_g()._sins) if duel_g() != null else 0
			_set_duplicate_grid(false)
			_duel.enemy_hp -= 50
			duel_g().on_turn_resolved(_duel)
			return int(duel_g()._sins) == before
		"switch_symbol":
			_set_duplicate_grid(true)
			_duel.enemy_hp -= 50
			duel_g().on_turn_resolved(_duel)
			var after_dup := int(duel_g()._sins)
			_set_duplicate_grid(false)
			_duel.enemy_hp -= 50
			duel_g().on_turn_resolved(_duel)
			return after_dup == 1 and int(duel_g()._sins) == 1
	return false


# ---------------------------------------------------------------------------
# E · 阶段边界：切换拍仍攻击（enemy_acted == true 且真实伤害）
# ---------------------------------------------------------------------------
func _group_e_phase_switch() -> void:
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		_check(_switch_beat(room, 2), "E %s P2 切换拍仍攻击" % nm)
		_check(_switch_beat(room, 3), "E %s P3 切换拍仍攻击" % nm)


func _switch_beat(room: RoomData, phase: int) -> bool:
	_start(room)
	if phase >= 3:
		_force_phase(room, 2)
	_turn(room, 1)
	var before := _intent_type()
	if phase >= 3:
		var p2_type := before
		_check(p2_type in DIRECT, "E %s P2 切换前拍为直接攻击（%s）" % [room.name, p2_type])
	var ratio := 0.66 if phase == 2 else 0.33
	_duel.enemy_hp = int(float(_duel.enemy_hp_max) * ratio)
	duel_g().on_damaged(_duel, 0)
	var flag: bool = bool(duel_g()._phase2) if phase == 2 else bool(duel_g()._phase3)
	_check(flag, "E %s P%d 跨阈值置位" % [room.name, phase])
	_check(_intent_type() == before, "E %s P%d 切换不改本拍已公布意图（%s）" % [room.name, phase, before])
	var acted: bool = int(_duel.enemy_stunned) <= 0 and int(_duel.enemy_hp) > 0 \
		and _intent_type() != "" and _intent_type() != "none"
	_check(acted, "E %s P%d 切换拍 enemy_acted=true" % [room.name, phase])
	_duel.player_hp = 1000
	_duel.player_hp_max = 1000
	_duel.player_shield = 0
	_duel.enemy_stunned = 0
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) < 1000, "E %s P%d 切换拍真实造成伤害（-%d）" % [room.name, phase, 1000 - int(_duel.player_hp)])
	return acted and int(_duel.player_hp) < 1000


# ---------------------------------------------------------------------------
# F · 深渊监视者专项
# ---------------------------------------------------------------------------
func _group_f_abyss() -> void:
	var abyss := _room("深渊监视者")
	_start(abyss)
	_duel.pool.clear()
	for i in 10:
		_duel.pool.append([])          # 只用到池大小；保持 Array[Array] 类型
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1                 # 残血比例拉满（不触发阶段：on_turn_begin 不判阶段）
	_duel.boss_trash = 0
	for n in range(1, 13):
		_turn(abyss, n)
	_check(int(_duel.boss_trash) <= 20, "F 深渊 P1 污染上限 ≤20（实测 %d）" % int(_duel.boss_trash))
	# 净化：floor(30%) 至少 1，且每房仅 1 次。
	_duel.boss_trash = 20
	_duel.boss_trash_purify_used = false
	_duel.consumable_system.use_purify(load(PURIFY_POTION))
	_check(int(_duel.boss_trash) == 14, "F 深渊净化 20→14（floor 30%）")
	_duel.boss_trash = 20
	_duel.consumable_system.use_purify(load(PURIFY_POTION))
	_check(int(_duel.boss_trash) == 20, "F 深渊净化每房上限 1 次（第二次不减）")
	# P2 预告拍不重转（已在 B/C 断言），P3 仍保留应对拍：循环全为直接攻击。
	_start(abyss)
	_force_phase(abyss, 3)
	var all_direct := true
	for n in range(1, 5):
		var out := _turn(abyss, n)
		if not (String(out.get("type", "")) in DIRECT):
			all_direct = false
	_check(all_direct, "F 深渊 P3 四拍全为直接攻击（保留应对拍）")
	print("W11M|F|abyss_trash=%d|purify_limit=1" % int(_duel.boss_trash))


# ---------------------------------------------------------------------------
# H · R7 / R8 / R4
# ---------------------------------------------------------------------------
func _group_h_r7_r8_r4() -> void:
	# R7：行为守卫（不再 grep 源码字符串）。
	# 用与 Run D 相同的固定种子直接调用真实 _build_run()，断言房序列形态：
	# 3 幕 × 8 房 + 真·最终 = 25；ACT3 有常规 BOSS；末房为真·最终。
	# 回合/通关读数仍由 smoke_root 的 Run D 常量断言负责（本组只守覆盖结构）。
	var saved_seed: int = int(_duel.shop_run_seed)
	var saved_rooms: Array = _duel.ROOMS.duplicate()
	var saved_car = _duel.meta.get("career", {})
	# Sprint 6A 夹具：R7 守「已解锁整局 24+1 房」结构，仅在本次 _build_run 内临时注入 12 常规首领击败记录
	var inj_paths: Array[String] = _duel.regular_boss_paths()
	var inj_cd: Dictionary = (saved_car as Dictionary).duplicate() if saved_car is Dictionary else {}
	inj_cd["bosses"] = inj_paths.duplicate()
	_duel.meta["career"] = inj_cd
	_duel.shop_run_seed = 404
	var run: Array = _duel._build_run()
	_duel.meta["career"] = saved_car
	_duel.shop_run_seed = saved_seed
	_duel.ROOMS = saved_rooms
	_check(run.size() == 25, "H R7 Run D 种子 404 房序列 = 25（实测 %d）" % run.size())
	var act_counts := {}
	var has_act3_boss := false
	var last_final := false
	for i in run.size():
		var rr: RoomData = run[i]
		if not act_counts.has(int(rr.act)):
			act_counts[int(rr.act)] = 0
		act_counts[int(rr.act)] = int(act_counts[int(rr.act)]) + 1
		if int(rr.act) == 3 and String(rr.kind) == "boss":
			has_act3_boss = true
		if i == run.size() - 1:
			last_final = bool(rr.final_boss)
	_check(act_counts.get(1, 0) == 8 and act_counts.get(2, 0) == 8, "H R7 ACT1/ACT2 各 8 房（%s）" % str(act_counts))
	_check(int(act_counts.get(3, 0)) == 9, "H R7 ACT3 = 8 房 + 真·最终（%d）" % int(act_counts.get(3, 0)))
	_check(has_act3_boss, "H R7 ACT3 含常规 BOSS")
	_check(last_final, "H R7 末房为真·最终（勇者的阴影）")
	print("W11M|R7|behavior=build_run_seed404|rooms=%d|act_counts=%s|act3_boss=%s|last_final=%s|turns_guard=smoke_root RunD"
		% [run.size(), str(act_counts), str(has_act3_boss), str(last_final)])

	# R8：有 intent_cycle 的房，rule_every 必须为 0。
	var cycle_rooms := 0
	var violations := 0
	for r in _duel.ALL_ROOMS:
		if r == null or r.intent_cycle.is_empty():
			continue
		cycle_rooms += 1
		if r.gimmick_params.has("rule_every") and int(r.gimmick_params.get("rule_every", 0)) != 0:
			violations += 1
			_fail("H R8 循环房 rule_every 非 0：%s" % String(r.name))
	_check(violations == 0, "H R8 循环房 rule_every 全为 0（%d 房）" % cycle_rooms)
	print("W11M|R8|cycle_rooms=%d|violations=%d" % [cycle_rooms, violations])

	# R4：三列同符号（同 resource_path）但元素不同 → grid 口径有效、combat triple 不计。
	var probe := _triple_probe()
	var grid_ok: bool = TripleRule.is_valid_triple(_duel.grid, _duel.grid_elem)
	_check(grid_ok, "H R4 三列同符号异元素：TripleRule（P3/同调口径）判定有效")
	_check(not bool(probe["acc"].get("triple", true)), "H R4 同局面 acc[\"triple\"] == false（已知表现）")
	var hud_src := FileAccess.get_file_as_string("res://scripts/ui/battle_hud.gd")
	_check(hud_src.contains("（三列同符号）"), "H R4 HUD 明示「有效三连 = 三列同符号」")
	print("W11M|R4|grid=%s|combat_triple=%s|hud_text=三列同符号" % [str(grid_ok), str(bool(probe["acc"].get("triple", false)))])


# ---------------------------------------------------------------------------
# I · 相位探针：P2/P3 阈值上下各一次
# ---------------------------------------------------------------------------
func _group_i_phase_probe() -> void:
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		var r := _phase_probe(room)
		_check(bool(r["p2_above"]) and bool(r["p2_below"]), "I %s P2 阈值上下各一次" % nm)
		_check(bool(r["p3_above"]) and bool(r["p3_below"]), "I %s P3 阈值上下各一次" % nm)
		print("W11M|P2/P3|boss=%s|p2_above=%s|p2_below=%s|p3_above=%s|p3_below=%s"
			% [nm, str(r["p2_above"]), str(r["p2_below"]), str(r["p3_above"]), str(r["p3_below"])])


func _phase_probe(room: RoomData) -> Dictionary:
	_start(room)
	var g = _duel.current_gimmick
	var hp_max := int(_duel.enemy_hp_max)
	var p2 := int(float(hp_max) * float(g.get("_phase2_hp_ratio")))
	var p3 := int(float(hp_max) * float(g.get("_phase3_hp_ratio")))
	_duel.enemy_hp = p2 + 1
	g.on_damaged(_duel, 0)
	var p2_above := not bool(g.get("_phase2"))
	_duel.enemy_hp = p2
	g.on_damaged(_duel, 0)
	var p2_below := bool(g.get("_phase2"))
	_duel.enemy_hp = p3 + 1
	g.on_damaged(_duel, 0)
	var p3_above := not bool(g.get("_phase3"))
	_duel.enemy_hp = p3
	g.on_damaged(_duel, 0)
	var p3_below := bool(g.get("_phase3"))
	return {"p2_above": p2_above, "p2_below": p2_below, "p3_above": p3_above, "p3_below": p3_below}


# ---------------------------------------------------------------------------
# 工具
# ---------------------------------------------------------------------------
func duel_g():
	return _duel.current_gimmick


func _set_duplicate_grid(duplicate: bool) -> void:
	var fire: SymbolData = load(FIRE_PATH)
	var ice: SymbolData = load("res://resources/symbols/ice_shot.tres")
	var light: SymbolData = load("res://resources/symbols/holy_bolt.tres")
	for c in 3:
		_duel.grid[c][0] = fire if (duplicate or c == 0) else (ice if c == 1 else light)
		_duel.grid_elem[c][0] = "fire"
		_duel.grid_src[c][0] = ""


func _triple_probe() -> Dictionary:
	_start(_room("深渊监视者"))
	var fire: SymbolData = load(FIRE_PATH)
	for c in 3:
		_duel.grid[c][0] = fire
		_duel.grid_elem[c][0] = ["fire", "ice", "none"][c]
		_duel.grid_src[c][0] = ""
	_duel.lock_cols.clear()
	_duel.frozen_cols.clear()
	_duel.confused_cols.clear()
	_duel.pending_confuse_reel = -1
	_duel.enemy_hp_max = 99999
	_duel.enemy_hp = 99999
	_duel.enemy_armor = 0
	_duel.enemy_element = "none"
	_duel.enemy_status.clear()
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_duel.player_status.clear()
	_duel.player_buffs.clear()
	_duel.debuffs.reset()
	_duel._elem_triple = false
	_duel.enemy_intent = {"type": "attack", "value": 1}
	_duel.turn_resolved = true
	_duel.combat._intent_defense_mult = 1.0
	_duel.combat._reset_turn_state()
	var acc: Dictionary = _duel.combat._new_acc()
	var counts: Dictionary = _duel.combat._phase_symbols(acc)
	_duel.combat._phase_defense(acc)
	_duel.combat._phase_counter(counts, acc)
	_duel.combat._apply_patterns(acc)
	_duel.combat._phase_attack(counts, acc)
	return {"acc": acc, "counts": counts}


func _force_phase(room: RoomData, phase: int) -> void:
	if phase >= 2:
		_duel.enemy_hp_max = 1000
		_duel.enemy_hp = 650
		duel_g().on_damaged(_duel, 0)
	if phase >= 3:
		_duel.enemy_hp = 320
		duel_g().on_damaged(_duel, 0)


func _seq_phase(room: RoomData, phase: int, n: int) -> Array[String]:
	_start(room)
	if phase >= 2:
		_force_phase(room, phase)
	var out: Array[String] = []
	for i in range(1, n + 1):
		_turn(room, i)
		out.append(_intent_type())
	return out


func _same_seq(a: Array[String], b: Array[String]) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if String(a[i]) != String(b[i]):
			return false
	return true


func _boot() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel: DuelController = scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel._confirm_loadout()
	await get_tree().process_frame
	return duel


func _room(nm: String) -> RoomData:
	for r in _duel.ALL_ROOMS:
		if String(r.name) == nm:
			return r
	return null


func _start(room: RoomData) -> void:
	if room == null:
		return
	# 与 W10M 同口径：先摘掉机制跑入场，再挂全新实例只跑一次 on_room_start。
	var saved: Script = room.gimmick_script
	room.gimmick_script = null
	_duel.current_gimmick = null
	_duel.ROOMS.clear()
	_duel.ROOMS.append(room)
	_duel.start_room_data(room, 0, 0, false)
	room.gimmick_script = saved
	if saved != null:
		var g = saved.new()
		_duel.current_gimmick = g
		g.on_room_start(_duel)
	_duel.turn_count = 0
	_duel.boss_atk_mult = 1.0
	_duel.enemy_intent = {}
	_duel.enemy_status = {}
	_duel.enemy_status_pending = {}
	_duel.enemy_vulnerable_turns = 0
	_duel.enemy_stunned = 0
	_duel.enemy_extra_attacks.clear()
	_duel.enemy_attack_poison = 0
	_duel.enemy_attack_pierce_pct = 0.0
	_duel.enemy_self_damage_after = 0
	_duel.turn_damage_elems.clear()
	_duel.turn_damage_non_fire = false
	_duel.last_enemy_intent = {}
	_duel.mirror_dmg_mult = 1.0
	_duel.fallback_attack_to_nonattack_overrides = 0
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_duel.player_status = {}
	_duel.player_frost = 0
	_duel.frozen_cols.clear()
	_duel.lock_cols.clear()
	_duel.confused_cols.clear()
	_duel.player_buffs.clear()
	_duel.deprived_level = 0
	_duel.locked_consumable_slot = -1
	_duel.debuffs.reset()
	_duel.pending_attune = false
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_steal_reel = -1
	_duel.pending_confuse_reel = -1
	_duel.pending_chaos = false
	_duel.pending_interf_types.clear()
	_duel.intent_director.begin_room()
	_duel.invalidate_state()


func _turn(room: RoomData, n: int) -> Dictionary:
	_duel.turn_count = n
	_duel.turn_damage_elems.clear()
	_duel.turn_damage_non_fire = false
	_duel.boss_atk_mult = 1.0
	var base: Dictionary = _duel.intent_director.next_intent(room)
	_duel.enemy_intent = base
	if _duel.current_gimmick != null:
		_duel.current_gimmick.on_turn_begin(_duel)
	_duel.enemy_intent = _duel.intent_director.finalize(base)
	_duel.invalidate_state()
	return _duel.enemy_intent


func _intent_type() -> String:
	return String(_duel.enemy_intent.get("type", ""))


func _arr(v: Array) -> Array[String]:
	var out: Array[String] = []
	for s in v:
		out.append(String(s))
	return out


func _same(a: Array[String], b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if String(a[i]) != String(b[i]):
			return false
	return true


func _matches_cycle(seq: Array[String], cycle: Array) -> bool:
	if cycle.is_empty():
		return seq.is_empty()
	for i in seq.size():
		if String(seq[i]) != String(cycle[i % cycle.size()]):
			return false
	return true


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _fail(msg: String) -> void:
	_checks += 1
	_fails += 1
	print("FAIL  " + msg)
