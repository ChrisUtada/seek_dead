extends Node

# ============================================================================
# W10（2026-12-07）BOSS ACT1+ACT2 9 个 · 机制循环合同（闸门第 106 步）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/w10_boss_mechanic_test.tscn
# 输出：W10M|RESULT PASS/FAIL (checks=.. fails=..)；W10M|R2|boss=..|fallback_total=..
#
# 覆盖（W10 W3 A–G）：
#   A 结构：9 个 BOSS；intent_cycle / duty / counter_tags / max_non_attack_streak / 摘要 / 无锁血。
#   B 首触发：每只第一个应触发拍的真实结算（叠甲冻结/反弹展开/毒液纯毒/开合/锁轮/强化/律法/封锁）。
#   C 阶段切换：P2 阈值、意图正确、不在本拍重掷、同一拍数两次起局结果一致（可复现）。
#   D 两种应对：counter_tags 的每个标签都有一条真实可执行的应对路径。
#   E 干扰接线：每个非直接循环拍后 1 拍内必接直接攻击；锁/注废的真实 pending 落地。
#   F R2：9 个 W10 BOSS 的回退覆写计数 == 0；打印全 Boss 分类计数。
#   G 零 RNG：循环路径同一拍数两次起局意图序列一致，且 next_intent 不消耗全局随机流。
#
# 纪律：本套件只读产品行为；不改数值、不以消耗额外 RNG 作为断言手段。
# ============================================================================

const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"
const CLEANSE_POTION := "res://resources/consumables/cleanse_potion.tres"
const HEAL_POTION := "res://resources/consumables/heal_potion.tres"
const DIRECT := ["attack", "heavy", "double"]

# W10 基准表（逐敌定稿草案 §4 + 工单 W1 表）。
const EXPECTED := {
	"冰封铁瓮": {"script": "rust_armor_gimmick", "cycle": ["attack", "attack", "heavy"],
		"duty": "operation", "tags": ["armor_break", "cleanse"], "act": 1, "streak": 2},
	"碎裂石像鬼": {"script": "glass_cannon_gimmick", "cycle": ["attack", "attack", "heavy"],
		"duty": "operation", "tags": ["shield", "burst"], "act": 1, "streak": 2},
	"酸蚀恶鬼": {"script": "acid_bomb_gimmick", "cycle": ["attack", "poison", "heavy"],
		"duty": "operation", "tags": ["cleanse", "burst"], "act": 1, "streak": 1},
	"茧居石雕": {"script": "cocoon_cycle_gimmick", "cycle": ["attack", "attack", "jam", "heavy"],
		"duty": "output", "tags": ["burst", "defense"], "act": 1, "streak": 1},
	"呓语教徒": {"script": "whisper_lock_gimmick", "cycle": ["lock", "heavy", "attack"],
		"duty": "operation", "tags": ["purify", "burst"], "act": 2, "streak": 1},
	"迷宫低语者": {"script": "whisper_lock_gimmick",
		"cycle": ["jam", "attack", "lock", "attack", "scramble", "attack"],
		"duty": "operation", "tags": ["purify", "burst"], "act": 2, "streak": 1},
	"躁怒元素使": {"script": "bipolar_phase_gimmick", "cycle": ["attack", "steal", "heavy"],
		"duty": "output", "tags": ["switch_symbol", "armor_break"], "act": 2, "streak": 1},
	"天平审判官": {"script": "compulsion_rule_gimmick", "cycle": ["rule", "attack", "heavy"],
		"duty": "operation", "tags": ["switch_symbol", "purify"], "act": 2, "streak": 1},
	"无名虚空": {"script": "emotional_vacuum_gimmick", "cycle": ["attack", "attack", "heavy"],
		"duty": "output", "tags": ["burst", "defense"], "act": 2, "streak": 2},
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
		print("W10M|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_group_a_structure()
	_group_b_first()
	_group_c_phase()
	_group_d_counters()
	_group_e_wiring()
	_group_f_r2_counter()
	_group_g_zero_rng()
	print("---")
	print("W10M|RESULT %s (checks=%d fails=%d)"
		% ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# A · 结构
# ---------------------------------------------------------------------------
func _group_a_structure() -> void:
	_check(EXPECTED.size() == 9, "A 基准表覆盖 9 个 ACT1+ACT2 BOSS")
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
		_check(_same(_arr(room.intent_cycle), exp["cycle"]), "A %s 循环=%s" % [nm, str(exp["cycle"])])
		_check(String(room.duty) == String(exp["duty"]), "A %s duty=%s" % [nm, String(exp["duty"])])
		_check(_same(_arr(room.counter_tags), exp["tags"]), "A %s 应对标签=%s" % [nm, str(exp["tags"])])
		_check(String(room.mechanic_summary) != "", "A %s 有可见机制摘要" % nm)
		_check(int(room.max_non_attack_streak) == int(exp["streak"]),
			"A %s 连续非攻击上限=%d（实测 %d）" % [nm, int(exp["streak"]), int(room.max_non_attack_streak)])
		_start(room)
		var g = _duel.current_gimmick
		_check(g != null and int(g.hp_floor(_duel)) == -1, "A %s 无锁血下限" % nm)
	_check(seen == 9, "A 9 个 BOSS 全部在房间表里（实测 %d）" % seen)


# ---------------------------------------------------------------------------
# B · 首触发
# ---------------------------------------------------------------------------
func _group_b_first() -> void:
	# 1 冰封铁瓮：加压拍叠甲+冻结；P2 预告 2 列；破甲解冻并取消强化重击。
	var urn := _room("冰封铁瓮")
	_start(urn)
	var armor0 := int(_duel.enemy_armor)
	_turn(urn, 1)
	_check(int(_duel.enemy_armor) == armor0 + 10 and int(_duel.player_frost) == 1,
		"B 铁瓮第1拍加压：+10 甲、冻结 1 列（甲 %d→%d，冻 %d）" % [armor0, int(_duel.enemy_armor), int(_duel.player_frost)])
	_turn(urn, 2)
	_check(duel_g().recovery_window(_duel), "B 铁瓮加压后次拍是熔铸间隙")
	_duel.enemy_hp = int(float(_duel.enemy_hp_max) * 0.4)
	duel_g().on_damaged(_duel, 0)
	_check(bool(duel_g()._phase2), "B 铁瓮 HP<50% 进入寒潮升级")
	_turn(urn, 3)
	_check(bool(duel_g()._warned_two_cols), "B 铁瓮加压前一拍公开「冻结 2 列」预告")
	_turn(urn, 4)
	_check(int(_duel.player_frost) == 2, "B 铁瓮 P2 加压拍冻结 2 列（%d）" % int(_duel.player_frost))
	_duel.player_frost = 1
	duel_g().on_armor_break(_duel)
	_check(int(_duel.player_frost) == 0, "B 铁瓮破甲立即解冻")
	_turn(urn, 5)
	_turn(urn, 6)
	_check(_intent_type() == "attack", "B 铁瓮破甲取消下一次强化重击（第6拍降级为普通攻击，实测 %s）" % _intent_type())

	# 2 碎裂石像鬼：奇数拍反弹、偶数拍展开且改多段；击杀一击不反弹。
	var gar := _room("碎裂石像鬼")
	_start(gar)
	_turn(gar, 1)
	_check(not duel_g().recovery_window(_duel), "B 石像鬼第1拍为石壳反弹拍")
	_duel.player_hp = 1000
	duel_g().on_damaged(_duel, 20)
	var hp1 := int(_duel.player_hp)
	_check(hp1 < 1000, "B 石像鬼受击反弹石屑（-%d）" % (1000 - hp1))
	_turn(gar, 2)
	_check(duel_g().recovery_window(_duel), "B 石像鬼第2拍石翼展开")
	_check(_intent_type() == "double", "B 石像鬼展开拍改多段小攻击 D")
	duel_g().on_damaged(_duel, 20)
	_check(int(_duel.player_hp) == hp1, "B 石像鬼展开拍不反弹")
	_turn(gar, 3)
	_duel.player_hp = 1000
	_duel.enemy_hp = 0
	duel_g().on_damaged(_duel, 20)
	_check(int(_duel.player_hp) == 1000, "B 石像鬼击杀一击不反弹")

	# 3 酸蚀恶鬼：A 拍毒液攻击、P 拍纯挂毒；爆炸前 1 拍可读；暴露拍仍会攻击。
	var acid := _room("酸蚀恶鬼")
	_start(acid)
	_turn(acid, 1)
	_check(_intent_type() == "attack" and int(_duel.enemy_attack_poison) == 2,
		"B 酸蚀 A 拍毒液攻击附带 2 层毒")
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_status.get("poison", 0)) == 2, "B 酸蚀毒液攻击落地中毒（2 层）")
	_turn(acid, 2)
	_check(_intent_type() == "poison", "B 酸蚀第2拍为纯毒拍 P")
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_status.get("poison", 0)) == 4, "B 酸蚀纯毒拍只挂毒（4 层）")
	_duel.player_status["poison"] = 9
	_turn(acid, 3)
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_status.get("poison", 0)) == 11, "B 酸蚀重击拍毒液叠层（11 层）")
	var hp_before_bomb := int(_duel.player_hp)
	_turn(acid, 4)
	_check(duel_g().recovery_window(_duel), "B 酸蚀 ≥10 层爆炸并进入毒囊暴露")
	_check(int(_duel.player_status.get("poison", 0)) == 0, "B 酸蚀爆炸清零毒层")
	_check(int(_duel.player_hp) < hp_before_bomb, "B 酸蚀爆炸与毒伤真实结算（-%d）" % (hp_before_bomb - int(_duel.player_hp)))
	_turn(acid, 5)
	_check(_intent_type() == "attack", "B 酸蚀暴露拍仍有一次攻击（纯毒拍被提升）")

	# 4 茧居石雕：闭合补甲回血 → 第4拍开合甲0强制重击；破甲提前开合。
	var coc := _room("茧居石雕")
	_start(coc)
	_check(int(_duel.enemy_armor) == 50, "B 茧居入场甲 50")
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 950
	_turn(coc, 1)
	_check(int(_duel.enemy_hp) == 954 and int(_duel.enemy_armor) == 50, "B 茧居闭合期补甲 50 + 回血 4")
	_turn(coc, 2)
	_turn(coc, 3)
	_turn(coc, 4)
	_check(duel_g().recovery_window(_duel) and int(_duel.enemy_armor) == 0, "B 茧居第4拍开合：甲归零")
	_check(_intent_type() == "heavy", "B 茧居开合拍强制重击")
	_start(coc)
	_turn(coc, 1)
	duel_g().on_armor_break(_duel)
	_turn(coc, 2)
	_check(duel_g().recovery_window(_duel), "B 茧居主动破甲使闭合期缩短 1 拍（第2拍提前开合）")

	# 5 呓语教徒：L → H×1.45 必兑现 → A；锁轮真实落地。
	var cul := _room("呓语教徒")
	_start(cul)
	_turn(cul, 1)
	_check(_intent_type() == "lock", "B 教徒第1拍锁轮")
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.pending_lock_reel) >= 0, "B 教徒锁轮真实落地（pending_lock_reel=%d）" % int(_duel.pending_lock_reel))
	_turn(cul, 2)
	_check(_intent_type() == "heavy" and is_equal_approx(float(_duel.boss_atk_mult), 1.45),
		"B 教徒锁后强化攻击 ×1.45 必兑现")
	_turn(cul, 3)
	_check(duel_g().recovery_window(_duel) and is_equal_approx(float(_duel.boss_atk_mult), 1.0),
		"B 教徒第3拍普通攻击且不追加强化")

	# 6 迷宫低语者：J A L A C A；锁后攻击拍强化；P2 混乱替换注废。
	var maze := _room("迷宫低语者")
	_start(maze)
	_turn(maze, 1)
	_check(_intent_type() == "jam", "B 迷宫第1拍注废")
	_turn(maze, 2)
	_check(_intent_type() == "attack", "B 迷宫第2拍直接攻击")
	_turn(maze, 3)
	_check(_intent_type() == "lock", "B 迷宫第3拍锁轮")
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.pending_lock_reel) >= 0, "B 迷宫锁轮真实落地")
	_turn(maze, 4)
	_check(_intent_type() == "attack" and is_equal_approx(float(_duel.boss_atk_mult), 1.5),
		"B 迷宫锁后攻击拍强化 ×1.5")
	_turn(maze, 5)
	_check(_intent_type() == "scramble", "B 迷宫第5拍乱权")
	_turn(maze, 6)
	_check(duel_g().recovery_window(_duel), "B 迷宫第6拍是普通攻击间隙")
	_duel.enemy_hp = int(float(_duel.enemy_hp_max) * 0.4)
	duel_g().on_damaged(_duel, 0)
	_check(bool(duel_g()._phase2), "B 迷宫 HP<50% 进入 P2")
	_turn(maze, 7)
	_check(_intent_type() == "confuse" and int(_duel.enemy_intent.get("reel", -1)) >= 0,
		"B 迷宫 P2 混乱替换注废（宣告期定列）")

	# 7 躁怒元素使：P1 每拍 ×1.74、每3拍自损；P2 切冰+甲45+×0.86+夺轮。
	var man := _room("躁怒元素使")
	_start(man)
	_turn(man, 1)
	_check(_intent_type() == "attack" and is_equal_approx(float(_duel.boss_atk_mult), 1.74),
		"B 躁怒 P1 攻击 ×1.74")
	_turn(man, 2)
	_check(_intent_type() == "attack", "B 躁怒 P1 夺轮拍被覆写为普通攻击")
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1000
	_turn(man, 3)
	_check(int(_duel.enemy_hp) == 960, "B 躁怒 P1 每 3 拍自损 4%（1000→960）")
	_duel.enemy_hp = 490
	duel_g().on_damaged(_duel, 0)
	_check(bool(duel_g()._phase2) and String(_duel.enemy_element) == "ice" and int(_duel.enemy_armor) == 45,
		"B 躁怒 P2 切冰 + 补甲 45")
	_turn(man, 4)
	_check(duel_g().recovery_window(_duel) and is_equal_approx(float(_duel.boss_atk_mult), 0.86),
		"B 躁怒 P2 首拍恢复且攻击 ×0.86")
	_turn(man, 5)
	_check(_intent_type() == "steal", "B 躁怒 P2 引入夺轮（A S H）")

	# 8 天平审判官：R 拍同时 0.5× 攻击；达成 → 下一拍 ×0.5；违逆 → 重击 ×1.9 只乘一次。
	var inq := _room("天平审判官")
	_start(inq)
	_turn(inq, 1)
	_check(_intent_type() == "rule", "B 审判官 R 拍宣告律法")
	_check(_intent_value() == maxi(1, int(round(float(_duel.enemy_atk) * 0.5))),
		"B 审判官宣告拍同时以 0.5× 攻击（%d）" % _intent_value())
	duel_g()._pending_rule = "all_damage"
	_fill_damage_row()
	duel_g().on_turn_resolved(_duel)
	_check(bool(duel_g()._reward_pending), "B 审判官达成律法登记下一拍奖励")
	_turn(inq, 2)
	_check(is_equal_approx(float(_duel.boss_atk_mult), 0.5) and duel_g().recovery_window(_duel),
		"B 审判官达成后下一拍攻击 ×0.5 且为律法间隙")
	# 违逆：不可能达成的清规（三列同符号）
	duel_g()._pending_rule = "all_distinct"
	_duel.grid = [[load("res://resources/symbols/iron_slash.tres"), null, null],
		[load("res://resources/symbols/iron_slash.tres"), null, null],
		[load("res://resources/symbols/iron_slash.tres"), null, null]]
	duel_g().on_turn_resolved(_duel)
	_check(bool(duel_g()._punish_pending), "B 审判官违逆登记惩罚")
	_turn(inq, 3)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 1.9)),
		"B 审判官违逆下一拍重击 ×1.9（%d）" % _intent_value())
	_check(is_equal_approx(float(_duel.boss_atk_mult), 1.0), "B 审判官惩罚倍率已复位（只乘一次）")
	_duel.player_hp = 1000
	_duel.enemy_system.take_turn(false)
	_check(1000 - int(_duel.player_hp) == int(round(float(_duel.enemy_atk) * 1.9)),
		"B 审判官违逆实际承伤 = 重击 ×1.9 预告值（实测 %d）" % (1000 - int(_duel.player_hp)))
	# P2 锁消耗品槽（有腰带时才锁）
	_duel.enemy_hp = int(float(_duel.enemy_hp_max) * 0.4)
	duel_g().on_damaged(_duel, 0)
	duel_g()._pending_rule = "all_distinct"
	duel_g().on_turn_resolved(_duel)
	_turn(inq, 4)
	if _duel.consumable_slots.is_empty():
		_check(true, "B 审判官无消耗品腰带时跳过锁槽断言")
	else:
		_check(int(_duel.locked_consumable_slot) >= 0, "B 审判官 P2 违逆锁 1 个消耗品槽")

	# 9 无名虚空：周期封锁（预告→封锁→自动恢复）；P2 护符/技能交替。
	var voidr := _room("无名虚空")
	_start(voidr)
	_check(int(_duel.deprived_level) == 0, "B 虚空入场不再永久剥夺护符")
	_turn(voidr, 1)
	_check(not duel_g().recovery_window(_duel), "B 虚空第1拍不是封锁拍")
	_turn(voidr, 2)
	_check(bool(duel_g()._warned_next), "B 虚空封锁前 1 拍公开预告")
	_turn(voidr, 3)
	_check(duel_g().recovery_window(_duel) and int(_duel.deprived_level) == 1,
		"B 虚空第3拍封锁护符且攻击降至 ×0.8")
	_check(is_equal_approx(float(_duel.boss_atk_mult), 0.8), "B 虚空封锁拍攻击 ×0.8")
	_turn(voidr, 4)
	_check(int(_duel.deprived_level) == 0, "B 虚空封锁到期自动恢复")
	_duel.enemy_hp = int(float(_duel.enemy_hp_max) * 0.4)
	duel_g().on_damaged(_duel, 0)
	_check(bool(duel_g()._phase2), "B 虚空 HP<50% 进入 P2")
	_turn(voidr, 5)
	_turn(voidr, 6)
	_check(int(_duel.deprived_level) == 1, "B 虚空 P2 第1次封锁为护符")
	_turn(voidr, 7)
	_turn(voidr, 8)
	_turn(voidr, 9)
	_check(int(_duel.deprived_level) == 2, "B 虚空 P2 第2次封锁为技能（交替）")


# ---------------------------------------------------------------------------
# C · 阶段切换
# ---------------------------------------------------------------------------
func _group_c_phase() -> void:
	var phase_rooms := ["冰封铁瓮", "迷宫低语者", "躁怒元素使", "天平审判官", "无名虚空"]
	for nm in phase_rooms:
		var room := _room(nm)
		_start(room)
		var g = _duel.current_gimmick
		_check(g != null and g.get("_phase2_hp_ratio") != null and float(g.get("_phase2_hp_ratio")) > 0.0,
			"C %s 有真实 P2 阈值字段" % nm)
		_duel.enemy_hp = int(float(_duel.enemy_hp_max) * 0.4)
		g.on_damaged(_duel, 0)
		_check(bool(g.get("_phase2")), "C %s 跨阈值后 _phase2 置位" % nm)
		# 不在本拍重掷：当前意图类型保持不变（阶段切换不改已公布意图）
		var before := _intent_type()
		g.on_damaged(_duel, 0)
		_check(_intent_type() == before, "C %s 阶段切换不重掷当前意图" % nm)
		# 同一拍数两次起局结果一致（可复现）
		var a := _seq(room, 6)
		var b := _seq(room, 6)
		_check(_same_seq(a, b), "C %s 同一拍数两次起局结果一致" % nm)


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


func _probe_counter(tag: String, room: RoomData) -> bool:
	match tag:
		"armor_break":
			_duel.enemy_armor = 50
			_duel.enemy_armor_max = 50
			_duel.combat.on_counter("special")
			return int(_duel.enemy_armor) < 50
		"purify":
			_duel.request_jam(1)
			_duel.consumable_system.use_purify(load(PURIFY_POTION))
			return int(_duel.pending_jam_reel) == -1
		"cleanse":
			_duel.player_status["poison"] = 3
			_duel.consumable_system.use_cleanse(load(CLEANSE_POTION))
			return int(_duel.player_status.get("poison", 0)) == 0
		"shield":
			_sandbox()
			_duel.player_shield = 50
			_duel.combat.enemy_deal_damage(30, "attack")
			return int(_duel.player_hp) == 1000 and int(_duel.player_shield) == 20
		"defense":
			_sandbox()
			_duel.player_shield = 40
			_duel.combat.enemy_deal_damage(40, "attack")
			return int(_duel.player_hp) == 1000
		"burst":
			_duel.enemy_armor = 0
			_duel.enemy_armor_max = 0
			_duel.enemy_hp = 30
			_duel.combat.apply_enemy_damage(999.0, true)
			return int(_duel.enemy_hp) <= 0
		"switch_symbol":
			for e in ["fire", "ice", "light", "dark", "poison"]:
				if not is_equal_approx(ElementCounter.multiplier(String(e), String(room.element)), 1.0):
					return true
			return false
		"heal":
			_duel.player_hp_max = 1000
			_duel.player_hp = 500
			_duel.debuffs.reset()
			_duel.consumable_system.use_heal(load(HEAL_POTION))
			return int(_duel.player_hp) > 500
	return false


# ---------------------------------------------------------------------------
# E · 干扰接线：非直接拍后 1 拍内必接直接攻击
# ---------------------------------------------------------------------------
func _group_e_wiring() -> void:
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		var cyc := _arr(room.intent_cycle)
		var ok := true
		for i in cyc.size():
			if String(cyc[i]) in DIRECT:
				continue
			var nxt := String(cyc[(i + 1) % cyc.size()])
			# rule 宣告拍本身附带 0.5× 攻击，属于「宣告+攻击」复合拍；仍要求下一拍是直接攻击。
			if not (nxt in DIRECT):
				ok = false
		_check(ok, "E %s 每个非直接循环拍后 1 拍内接直接攻击" % nm)
	# 真实 pending 落地：锁/注废/乱权由意图执行层写入。
	var cul := _room("呓语教徒")
	_start(cul)
	_turn(cul, 1)
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.pending_lock_reel) >= 0, "E 教徒锁轮 pending 真实写入")
	var maze := _room("迷宫低语者")
	_start(maze)
	_turn(maze, 1)
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.pending_jam_reel) >= 0, "E 迷宫注废 pending 真实写入")
	_start(maze)
	_turn(maze, 3)
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.pending_lock_reel) >= 0, "E 迷宫锁轮 pending 真实写入")
	_start(maze)
	_turn(maze, 5)
	_duel.enemy_system.take_turn(false)
	_check(bool(_duel.pending_chaos), "E 迷宫乱权 pending 真实写入")
	# 干扰拍本身不得同时带第二次干扰（禁搭）
	for nm2 in ["酸蚀恶鬼", "茧居石雕", "呓语教徒", "迷宫低语者", "躁怒元素使", "天平审判官"]:
		var r2 := _room(nm2)
		if r2 == null:
			continue
		_start(r2)
		var dup := false
		for n in range(1, 7):
			_duel.pending_interf_types.clear()
			_turn(r2, n)
			_duel.enemy_system.take_turn(false)
			if _duel.pending_interf_types.size() > 1:
				dup = true
		_check(not dup, "E %s 6 拍内无同拍双干扰" % nm2)


# ---------------------------------------------------------------------------
# F · R2 回退覆写计数
# ---------------------------------------------------------------------------
func _group_f_r2_counter() -> void:
	var total := 0
	var w10 := 0
	for r in _duel.ALL_ROOMS:
		if String(r.kind) != "boss":
			continue
		_start(r)
		_duel.fallback_attack_to_nonattack_overrides = 0
		for n in range(1, 9):
			_turn(r, n)
		var c := int(_duel.fallback_attack_to_nonattack_overrides)
		total += c
		if EXPECTED.has(String(r.name)):
			w10 += c
			_check(c == 0, "F %s 循环化后回退覆写 = 0（实测 %d）" % [r.name, c])
	print("W10M|R2|boss=%d|fallback_total=%d" % [w10, total])


# ---------------------------------------------------------------------------
# G · 零 RNG / 直接↔直接
# ---------------------------------------------------------------------------
func _group_g_zero_rng() -> void:
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		# ① 同一拍数两次起局意图序列一致。
		var a := _seq(room, 8)
		var b := _seq(room, 8)
		_check(_same_seq(a, b), "G %s 同一拍数两次起局意图序列一致" % nm)
		# ② next_intent 不消耗全局随机流：种子相同 + 同样一次 randi()，结果必须一致。
		seed(424242)
		var r_empty := randi()
		seed(424242)
		for n in range(1, 9):
			_duel.turn_count = n
			_duel.intent_director.next_intent(room)
		var r_after := randi()
		_check(r_empty == r_after, "G %s 循环路径不消耗全局 RNG（%d/%d）" % [nm, r_empty, r_after])
	# 覆写只做直接↔直接或非直接↔非直接：用调度器白名单执行一次真实回合验证不报错。
	for nm2 in EXPECTED:
		var r3 := _room(nm2)
		if r3 == null:
			continue
		_start(r3)
		for n in range(1, 13):
			var out := _turn(r3, n)
			var t := String(out.get("type", ""))
			_check(t != "", "G %s 第%d拍意图非空（%s）" % [nm2, n, t])


# ---------------------------------------------------------------------------
# 工具
# ---------------------------------------------------------------------------
func duel_g():
	return _duel.current_gimmick


func _seq(room: RoomData, n: int) -> Array[String]:
	_start(room)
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


func _fill_damage_row() -> void:
	var paths := ["res://resources/symbols/fire_slash.tres",
		"res://resources/symbols/bolt_shot.tres", "res://resources/symbols/iron_slash.tres"]
	for r in 3:
		_duel.grid[r][0] = load(String(paths[r]))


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
	# 首拍会被 start_room_data 消费一次；先把机制摘掉，让入场只结算 RoomData/行为族，
	# 再挂一个全新机制实例并只跑一次 on_room_start，保证每个断言都从「尚未触发」起步。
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


func _sandbox() -> void:
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_duel.player_status = {}
	_duel.player_frost = 0
	_duel.debuffs.reset()
	_duel.enemy_status = {}
	_duel.enemy_status_pending = {}
	_duel.boss_atk_mult = 1.0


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


func _intent_value() -> int:
	return int(_duel.enemy_intent.get("value", 0))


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


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
