extends Node

# ============================================================================
# W8（2026-12-07）ACT3 12 只普通怪 · 机制循环合同（闸门第 104 步）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/act3_mechanic_test.tscn
# 输出：ACT3M|RESULT PASS/FAIL (checks=.. fails=..)
#
# 覆盖（W8 §2.3 A–I + 阶段 3 J–L）：
#   A 结构：12 只 ACT3 普通怪；trait / intent_cycle / duty / counter_tags 与逐敌定稿一致；
#     mechanic_summary 非空；无锁血；C1 三只护甲（深渊 24 / 熔壳 24 / 黑曜 20）。
#   B 首触发：每只的机制在首个应触发拍真实生效。
#   C 循环第二次触发：周期机制在下一轮循环再次生效（不是一次性）。
#   D 两种应对：counter_tags 的每个标签都有一条真实可执行的应对路径。
#   E C1 修复：三只护甲房 armor > 0、入场护甲非 0、破甲钩子真的触发；
#     共享行为族（heavy_brawler / bulwark）保持 armor_base=0；三只 ACT3 专用行为族只含攻击/重击。
#   F R2 计数：ACT3 回退房 fallback_attack_to_nonattack_overrides == 0；其余分类计数打印。
#   G 双拍：ACT3 不得出现「同一回合两次干扰落地」或「连续两拍同类干扰」。
#   H 复制口径：虚空回响只复制直接攻击；上一拍为干扰时退化为普通攻击。
#   I 同调口径：attune 只由 intent_cycle 产出；宣告拍同时造成直接攻击并挂下一回合约束。
#   J 阶段 3：无复合声明；三拍规则/三列可操作/allowlist 清零。
#   K 阶段 3 口径声明 + 实测读数（12 行、主动降厚目标 HP 不得加回、中位硬线）。
#   L 12 只逐只机制正例 + 主动反制/未满足条件反例。
#
# 纪律：本套件只读产品行为；不改数值、不消耗额外 RNG 作为断言手段。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const IntentDirector := preload("res://scripts/battle/intent_director.gd")
const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"
const CLEANSE_POTION := "res://resources/consumables/cleanse_potion.tres"
const HEAL_POTION := "res://resources/consumables/heal_potion.tres"
const STAGE3_POLICY := "res://tests/data/act3_stage3_policy.json"
const STAGE3_MEASURED := "res://tests/data/act3_stage3_measured.json"

# W8 §2.3 逐只基准（全部 12 只都挂 1 个 trait；机制拍由 intent_cycle 承载）。
const EXPECTED := {
	"辉铁蛮兵": {"trait": "weak_self", "cycle": ["attack", "heavy", "attack"], "duty": "base",
		"tags": ["burst", "defense"], "armor": 0},
	"深渊蛮兵": {"trait": "heavy_pause", "cycle": ["heavy", "attack"], "duty": "base",
		"tags": ["armor_break", "burst"], "armor": 24},
	"熔壳壁垒": {"trait": "burn_on_hit", "cycle": ["attack", "attack", "heavy"], "duty": "build",
		"tags": ["armor_break", "cleanse"], "armor": 24},
	"黑曜壁垒": {"trait": "armor_periodic", "cycle": ["attack", "heavy", "attack"], "duty": "build",
		"tags": ["armor_break", "burst"], "armor": 20},
	"霜语术士": {"trait": "frost_two_cycle", "cycle": ["attack", "attack", "attack"], "duty": "operation",
		"tags": ["cleanse", "two_cols"], "armor": 0},
	"圣辉游侠": {"trait": "pierce_heavy", "cycle": ["attack", "attack", "heavy"], "duty": "base",
		"tags": ["defense", "heal"], "armor": 0},
	"毒针群蝠": {"trait": "double_poison", "cycle": ["attack", "attack", "double"], "duty": "build",
		"tags": ["shield", "cleanse"], "armor": 0},
	"深渊诡匠": {"trait": "drain_cycle", "cycle": ["attack", "attack", "attack"], "duty": "operation",
		"tags": ["burst", "defense"], "armor": 0},
	"湮灭使徒": {"trait": "big_heavy_self", "cycle": ["attack", "attack", "heavy", "attack"], "duty": "base",
		"tags": ["shield", "burst"], "armor": 0},
	"坍缩星核": {"trait": "vulnerable_phase", "cycle": ["attack", "heavy", "attack"], "duty": "build",
		"tags": ["burst", "focus_fire"], "armor": 0},
	"裂界游魂": {"trait": "attune_value", "cycle": ["attack", "attack", "attune"], "duty": "operation",
		"tags": ["purify", "shield"], "armor": 0},
	"虚空回响": {"trait": "echo_full", "cycle": ["attack", "attack", "heavy", "attack"], "duty": "operation",
		"tags": ["heal", "shield"], "armor": 0},
}

const VOCAB := ["armor_break", "purify", "cleanse", "shield", "burst", "two_cols",
	"defense", "heal", "switch_symbol", "wait_out", "focus_fire"]

var _checks := 0
var _fails := 0
var _duel: DuelController


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	_duel = await _boot()
	if _duel == null:
		print("ACT3M|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_group_a_structure()
	_group_b_first()
	_group_c_second()
	_group_d_counters()
	_group_e_c1_armor()
	_group_f_r2_counter()
	_group_g_no_double_interf()
	_group_h_echo_direct_only()
	_group_i_attune_cycle_only()
	_group_j_stage3_compound_rhythm()
	_group_k_stage3_policy()
	_group_l_mechanics_pos_neg()
	print("---")
	print("ACT3M|RESULT %s (checks=%d fails=%d)"
		% ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# A · 结构
# ---------------------------------------------------------------------------
func _group_a_structure() -> void:
	var count := 0
	for nm in EXPECTED:
		var room := _room(nm)
		_check(room != null, "A 找到 %s" % nm)
		if room == null:
			continue
		count += 1
		var exp: Dictionary = EXPECTED[nm]
		_check(String(room.kind) == "normal" and int(room.act) == 3, "A %s 是 ACT3 普通怪" % nm)
		_check(room.intent_cycle.size() > 0, "A %s 配置非空 intent_cycle" % nm)
		_check(_same(room.intent_cycle, exp["cycle"]), "A %s 循环 = %s（实测 %s）" % [nm, str(exp["cycle"]), str(room.intent_cycle)])
		for id in room.intent_cycle:
			_check(StatusSystem.INTENT_DEFS.has(String(id)), "A %s 循环意图已注册（%s）" % [nm, String(id)])
		var trait_id := String(room.gimmick_params.get("trait", ""))
		_check(trait_id == String(exp["trait"]), "A %s trait=%s（实测 %s）" % [nm, String(exp["trait"]), trait_id])
		_check(not room.gimmick_params.has("triggers"), "A %s 只挂 1 个机制（无 triggers 叠加）" % nm)
		_check(String(room.duty) == String(exp["duty"]), "A %s duty=%s（实测 %s）" % [nm, String(exp["duty"]), String(room.duty)])
		_check(String(room.mechanic_summary) != "", "A %s 机制摘要非空" % nm)
		_check(room.counter_tags.size() >= 2, "A %s counter_tags ≥2（实测 %d）" % [nm, room.counter_tags.size()])
		_check(room.counter_tags == _arr(exp["tags"]), "A %s counter_tags = %s（实测 %s）" % [nm, str(exp["tags"]), str(room.counter_tags)])
		for tag in room.counter_tags:
			_check(String(tag) in VOCAB, "A %s 应对标签在词表内（%s）" % [nm, String(tag)])
		_check(int(room.armor) == int(exp["armor"]), "A %s armor=%d（实测 %d）" % [nm, int(exp["armor"]), int(room.armor)])
		_start(room)
		var g = _duel.current_gimmick
		_check(g != null, "A %s 实例化机制模块" % nm)
		if g != null:
			_check(int(g.hp_floor(_duel)) == -1, "A %s 无锁血下限" % nm)
	_check(count == 12, "A ACT3 普通怪 12 只（实测 %d）" % count)
	# W9/A3 偏差定性：黑曜摘要按「当前护甲」表述；坍缩把 +40% 窗口写进 mechanic_beats。
	var obs := _room("黑曜壁垒")
	_check(obs != null and String(obs.mechanic_summary).contains("当前护甲"),
		"A 黑曜摘要按「当前护甲每点」表述（实测 %s）" % (String(obs.mechanic_summary) if obs != null else "-"))
	var core := _room("坍缩星核")
	_check(core != null and not core.mechanic_beats.is_empty(), "A 坍缩 mechanic_beats 非空")
	if core != null:
		var beats := " ".join(core.mechanic_beats)
		_check(beats.contains("下一拍") and beats.contains("+40%"),
			"A 坍缩 beats 写死「下一拍 +40%%」（实测 %s）" % beats)


# ---------------------------------------------------------------------------
# B · 首触发
# ---------------------------------------------------------------------------
func _group_b_first() -> void:
	# 1 辉铁蛮兵：第 1 拍自身攻击 ×0.75，第 2 拍回重击
	var brute := _room("辉铁蛮兵")
	_start(brute)
	_turn(brute, 1)
	_check(_intent_type() == "attack" and _intent_value() == maxi(1, int(round(float(_duel.enemy_atk) * 0.75))),
		"B 辉铁第 1 拍自身攻击 ×0.75（%d）" % _intent_value())
	_check(not _duel.debuffs.has("weak"), "B 辉铁不给玩家挂虚弱")
	_turn(brute, 2)
	_check(_intent_type() == "heavy", "B 辉铁第 2 拍恢复重击循环")

	# 2 深渊蛮兵：入场 24 甲；第 1 拍重击；破甲让下一次重击延后 1 拍
	var abyss_brute := _room("深渊蛮兵")
	_start(abyss_brute)
	_check(int(_duel.enemy_armor) >= 24, "B 深渊蛮兵入场 ≥24 甲（实测 %d）" % int(_duel.enemy_armor))
	_turn(abyss_brute, 1)
	_check(_intent_type() == "heavy", "B 深渊第 1 拍重击（%s）" % _intent_type())
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_check(bool(_duel.current_gimmick._paused), "B 深渊破甲登记重击延后")
	_turn(abyss_brute, 3)
	_check(_intent_type() == "attack", "B 深渊破甲后第 3 拍重击延后（%s）" % _intent_type())
	_turn(abyss_brute, 4)
	_check(_intent_type() == "heavy", "B 深渊延后的重击第 4 拍兑现")

	# 3 熔壳壁垒：入场 24 甲；有甲首次受击灼烧 +1；破甲后不触发
	var shell := _room("熔壳壁垒")
	_start(shell)
	_check(int(_duel.enemy_armor) >= 24, "B 熔壳入场 ≥24 甲（实测 %d）" % int(_duel.enemy_armor))
	_duel.player_status = {}
	_turn(shell, 1)
	_duel.current_gimmick.on_damaged(_duel, 5)
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.player_status.get("burn", 0)) == 1, "B 熔壳同回合首次受击只灼烧 +1")
	_duel.player_status = {}
	_duel.enemy_armor = 0
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.player_status.get("burn", 0)) == 0, "B 熔壳破甲后不触发灼烧")

	# 4 黑曜壁垒：入场 20 甲；第 5 拍补 10；未破甲重击按甲加成（+2%/点，上限 +50%）
	var obsidian := _room("黑曜壁垒")
	_start(obsidian)
	_check(int(_duel.enemy_armor) >= 20, "B 黑曜入场 ≥20 甲（实测 %d）" % int(_duel.enemy_armor))
	_duel.enemy_armor = 25
	_duel.enemy_armor_max = 25
	_turn(obsidian, 2)
	var hbase := int(round(float(_duel.enemy_atk) * 2.0))
	var bonus := minf(0.5, float(25) * 0.02)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(hbase) * (1.0 + bonus))),
		"B 黑曜未破甲重击 +%d%%（%d）" % [int(round(bonus * 100.0)), _intent_value()])
	_duel.enemy_armor = 10
	_duel.enemy_armor_max = 10
	_turn(obsidian, 5)
	_check(int(_duel.enemy_armor) == 20, "B 黑曜第 5 拍补 10 甲（实测 %d）" % int(_duel.enemy_armor))

	# 5 霜语术士：第 3 拍冻结 2 列；下一拍直接攻击 ×1.25
	var caster := _room("霜语术士")
	_start(caster)
	_duel.player_frost = 0
	_turn(caster, 3)
	_check(int(_duel.player_frost) == 2, "B 霜语第 3 拍冻结 2 列（实测 %d）" % int(_duel.player_frost))
	_turn(caster, 4)
	_check(_intent_type() == "attack" and _intent_value() == maxi(1, int(round(float(_duel.enemy_atk) * 1.25))),
		"B 霜语冻结后下一拍直接攻击 ×1.25（%d）" % _intent_value())

	# 6 圣辉游侠：第 3 拍重击 + 35% 穿透
	var ranger := _room("圣辉游侠")
	_start(ranger)
	_turn(ranger, 3)
	_check(_intent_type() == "heavy", "B 圣辉第 3 拍重击（%s）" % _intent_type())
	_check(is_equal_approx(float(_duel.enemy_attack_pierce_pct), 0.35), "B 圣辉重击附 35% 穿透")
	_sandbox()
	_duel.player_shield = 500
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_shield) < 500 and int(_duel.player_hp) < 1000, "B 圣辉穿透：护盾与 HP 同时受损")

	# 7 毒针群蝠：第 3 拍双段 + 每段 1 层毒
	var swarm := _room("毒针群蝠")
	_start(swarm)
	_turn(swarm, 3)
	var dv := maxi(1, int(round(float(_duel.enemy_atk) * 0.6)))
	_check(_intent_type() == "double" and _intent_value() == dv, "B 毒针第 3 拍双段（%d）" % _intent_value())
	_check(int(_duel.enemy_attack_poison) == 1, "B 毒针每段附 1 层毒")
	_sandbox()
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_status.get("poison", 0)) == 2, "B 毒针结算后玩家 2 层毒")
	_check(int(_duel.player_hp) == 1000 - dv * 2, "B 毒针双段共 %d 伤害（实测 %d）" % [dv * 2, 1000 - int(_duel.player_hp)])

	# 8 深渊诡匠：每 3 拍第 1 拍吸能 -3（当拍仍直接攻击）
	var trickster := _room("深渊诡匠")
	_start(trickster)
	_duel.charge_points = 5
	_turn(trickster, 4)
	_check(int(_duel.charge_points) == 2, "B 诡匠吸能 -3（实测 %d）" % int(_duel.charge_points))
	_check(_intent_type() == "attack", "B 诡匠吸能拍仍是直接攻击（%s）" % _intent_type())

	# 9 湮灭使徒：第 3 拍 250% 重击 + 自损 3%
	var apostle := _room("湮灭使徒")
	_start(apostle)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1000
	_turn(apostle, 3)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.5)),
		"B 湮灭第 3 拍 250%% 重击（%d）" % _intent_value())
	_check(int(_duel.enemy_self_damage_after) == 30, "B 湮灭自损 3%%（%d）" % int(_duel.enemy_self_damage_after))
	_sandbox()
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.enemy_hp) == 970, "B 湮灭行动后自损落地（剩余 %d）" % int(_duel.enemy_hp))

	# 10 坍缩星核：HP 首次 <40%：敌人易伤 2 回合 + 攻击 +40%
	var core := _room("坍缩星核")
	_start(core)
	_duel.enemy_hp_max = 100
	_duel.enemy_hp = 45
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.enemy_vulnerable_turns) == 0, "B 坍缩 HP > 40% 不触发")
	_duel.enemy_hp = 39
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.enemy_vulnerable_turns) == 2, "B 坍缩 <40% 进入易伤 2 回合")
	var hv0 := int(round(float(_duel.enemy_atk) * 2.0))
	_turn(core, 2)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(hv0) * 1.4)),
		"B 坍缩易伤期间攻击 +40%%（%d）" % _intent_value())

	# 11 裂界游魂：第 3 拍宣告同调（宣告拍同时直接攻击）
	var riftsoul := _room("裂界游魂")
	_start(riftsoul)
	_turn(riftsoul, 3)
	_check(_intent_type() == "attune", "B 裂界第 3 拍宣告同调（%s）" % _intent_type())
	_check(_intent_value() == int(_duel.enemy_atk), "B 裂界宣告拍预告伤害 = ATK（%d）" % _intent_value())
	_sandbox()
	_duel.pending_attune = false
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000 - int(_duel.enemy_atk), "B 裂界宣告拍真实造成一次直接伤害（-%d）" % (1000 - int(_duel.player_hp)))
	_check(bool(_duel.pending_attune), "B 裂界同调约束挂到下一回合")

	# 12 虚空回响：第 4 拍完整重复上一拍直接攻击
	var echo := _room("虚空回响")
	_start(echo)
	_duel.last_enemy_intent = {"data": _duel.status_system.intent_def("attack"), "type": "attack", "value": 77}
	_turn(echo, 4)
	_check(_intent_type() == "attack" and _intent_value() == 77, "B 虚空第 4 拍完整重复（77）")


# ---------------------------------------------------------------------------
# C · 循环第二次触发
# ---------------------------------------------------------------------------
func _group_c_second() -> void:
	var brute := _room("辉铁蛮兵")
	_start(brute)
	_turn(brute, 1)
	_check(_intent_value() == maxi(1, int(round(float(_duel.enemy_atk) * 0.75))), "C 辉铁第一轮首拍自弱")
	_turn(brute, 4)
	_check(_intent_type() == "attack" and _intent_value() == maxi(1, int(round(float(_duel.enemy_atk) * 0.75))),
		"C 辉铁第二轮首拍再次自弱（%d）" % _intent_value())

	var abyss_brute := _room("深渊蛮兵")
	_start(abyss_brute)
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_turn(abyss_brute, 1)
	_check(_intent_type() == "attack", "C 深渊第一次破甲延后重击")
	_turn(abyss_brute, 2)
	_check(_intent_type() == "heavy", "C 深渊第一次延后兑现")
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_turn(abyss_brute, 3)
	_check(_intent_type() == "attack", "C 深渊第二次破甲再次延后重击")
	_turn(abyss_brute, 4)
	_check(_intent_type() == "heavy", "C 深渊第二次延后兑现")

	var shell := _room("熔壳壁垒")
	_start(shell)
	_duel.player_status = {}
	_turn(shell, 1)
	_duel.current_gimmick.on_damaged(_duel, 5)
	_duel.player_status = {}
	_turn(shell, 2)
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.player_status.get("burn", 0)) == 1, "C 熔壳下一回合再次灼烧 +1")

	var obsidian := _room("黑曜壁垒")
	_start(obsidian)
	_duel.enemy_armor = 0
	_duel.enemy_armor_max = 0
	_turn(obsidian, 5)
	_check(int(_duel.enemy_armor) == 10, "C 黑曜第一轮补甲（%d）" % int(_duel.enemy_armor))
	_turn(obsidian, 9)
	_check(int(_duel.enemy_armor) == 20, "C 黑曜第二轮再补甲（%d）" % int(_duel.enemy_armor))

	var caster := _room("霜语术士")
	_start(caster)
	_duel.player_frost = 0
	_turn(caster, 3)
	_check(int(_duel.player_frost) == 2, "C 霜语第一次冻结")
	_duel.player_frost = 0
	_turn(caster, 6)
	_check(int(_duel.player_frost) == 2, "C 霜语第二次冻结（每 3 拍）")
	_turn(caster, 7)
	_check(_intent_value() == maxi(1, int(round(float(_duel.enemy_atk) * 1.25))),
		"C 霜语第二次冻结后下一拍追击 ×1.25（%d）" % _intent_value())

	var ranger := _room("圣辉游侠")
	_start(ranger)
	_turn(ranger, 3)
	_check(is_equal_approx(float(_duel.enemy_attack_pierce_pct), 0.35), "C 圣辉第一次穿透重击")
	_turn(ranger, 6)
	_check(is_equal_approx(float(_duel.enemy_attack_pierce_pct), 0.35), "C 圣辉第二次穿透重击")

	var swarm := _room("毒针群蝠")
	_start(swarm)
	_turn(swarm, 3)
	_check(_intent_type() == "double", "C 毒针第一次双段")
	_turn(swarm, 6)
	_check(_intent_type() == "double" and int(_duel.enemy_attack_poison) == 1, "C 毒针第二次双段仍附毒")

	var trickster := _room("深渊诡匠")
	_start(trickster)
	_duel.charge_points = 5
	_turn(trickster, 4)
	_check(int(_duel.charge_points) == 2, "C 诡匠第一次吸能")
	_turn(trickster, 7)
	_check(int(_duel.charge_points) == 0, "C 诡匠第二次吸能（2→0）")

	var apostle := _room("湮灭使徒")
	_start(apostle)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1000
	_turn(apostle, 3)
	_check(int(_duel.enemy_self_damage_after) > 0, "C 湮灭第一次自损登记")
	_turn(apostle, 7)
	_check(int(_duel.enemy_self_damage_after) == 30, "C 湮灭第二次自损登记（%d）" % int(_duel.enemy_self_damage_after))

	var core := _room("坍缩星核")
	_start(core)
	_duel.enemy_hp_max = 100
	_duel.enemy_hp = 39
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.enemy_vulnerable_turns) == 2, "C 坍缩首次触发")
	_duel.enemy_vulnerable_turns = 0
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.enemy_vulnerable_turns) == 0, "C 坍缩只触发一次（_done 锁）")

	var riftsoul := _room("裂界游魂")
	_start(riftsoul)
	_turn(riftsoul, 3)
	_check(_intent_type() == "attune", "C 裂界第一次同调")
	_sandbox()
	_duel.pending_attune = false
	_duel.enemy_system.take_turn(false)
	_turn(riftsoul, 6)
	_check(_intent_type() == "attune" and _intent_value() == int(_duel.enemy_atk), "C 裂界第二次同调（%d）" % _intent_value())

	var echo := _room("虚空回响")
	_start(echo)
	_duel.last_enemy_intent = {"data": _duel.status_system.intent_def("attack"), "type": "attack", "value": 80}
	_turn(echo, 4)
	_check(_intent_value() == 80, "C 虚空第一次完整回声（%d）" % _intent_value())
	_duel.last_enemy_intent = {"data": _duel.status_system.intent_def("heavy"), "type": "heavy", "value": 90}
	_turn(echo, 8)
	_check(_intent_type() == "heavy" and _intent_value() == 90, "C 虚空第二次回声并保留重击类型（%d）" % _intent_value())


# ---------------------------------------------------------------------------
# D · 两种应对真实可执行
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
		"focus_fire":
			_duel.enemy_armor = 0
			_duel.enemy_armor_max = 0
			_duel.enemy_hp = 30
			_duel.combat.apply_enemy_damage(40.0, false)
			return int(_duel.enemy_hp) <= 0
		"two_cols":
			_duel.request_jam(1)
			return int(_duel.pending_jam_reel) == 1 and _duel.frozen_cols.is_empty()
		"heal":
			_duel.player_hp_max = 1000
			_duel.player_hp = 500
			_duel.debuffs.reset()
			_duel.consumable_system.use_heal(load(HEAL_POTION))
			return int(_duel.player_hp) > 500
		"switch_symbol":
			for e in ["fire", "ice", "light", "dark", "poison"]:
				if not is_equal_approx(ElementCounter.multiplier(String(e), String(room.element)), 1.0):
					return true
			return false
		"wait_out":
			return int(_duel.pending_jam_reel) == -1
	return false


# ---------------------------------------------------------------------------
# E · C1 修复（三只 ACT3 护甲房 + 行为族隔离）
# ---------------------------------------------------------------------------
func _group_e_c1_armor() -> void:
	for nm in ["深渊蛮兵", "熔壳壁垒", "黑曜壁垒"]:
		var room := _room(nm)
		if room == null:
			continue
		_check(int(room.armor) > 0, "E %s RoomData.armor > 0（%d）" % [nm, int(room.armor)])
		_start(room)
		_check(int(_duel.enemy_armor) > 0, "E %s 入场护甲真的非 0（%d）" % [nm, int(_duel.enemy_armor)])
		_duel.enemy_armor = 50
		_duel.enemy_armor_max = 50
		_duel.combat.on_counter("special")
		_check(int(_duel.enemy_armor) < 50, "E %s 破甲钩子真的触发（破甲后 %d）" % [nm, int(_duel.enemy_armor)])
	# 共享行为族保持原样（护甲只来自 RoomData，不写进共享行为族）。
	for an in ["heavy_brawler", "bulwark"]:
		var arch: EnemyArchetype = load("res://resources/archetypes/%s.tres" % an)
		_check(arch != null and int(arch.armor_base) == 0, "E 共享行为族 %s armor_base 仍为 0" % an)
	# 三只 ACT3 专用行为族：只含攻击/重击，避免把干扰权重带进 ACT3。
	for pair in [["圣辉游侠", "striker_act3"], ["霜语术士", "status_sower_act3"], ["深渊诡匠", "trickster_act3"]]:
		var room2 := _room(String(pair[0]))
		_check(room2 != null and room2.archetype != null and String(room2.archetype.id) == String(pair[1]),
			"E %s 使用 ACT3 专用行为族 %s" % [String(pair[0]), String(pair[1])])
		if room2 != null and room2.archetype != null:
			var w: Dictionary = room2.archetype.intent_weights
			var only_direct := true
			for k in w:
				if not (String(k) in ["attack", "heavy"]):
					only_direct = false
			_check(only_direct, "E %s 专用行为族只含攻击/重击（%s）" % [String(pair[0]), str(w.keys())])


# ---------------------------------------------------------------------------
# F · R2 回退房计数
# ---------------------------------------------------------------------------
func _group_f_r2_counter() -> void:
	seed(20261208)
	var act2_normal := 0
	var act3_normal := 0
	var elite := 0
	var boss := 0
	for room in _duel.ALL_ROOMS:
		if room == null:
			continue
		var kind := String(room.kind)
		if kind != "normal" and kind != "elite" and kind != "boss":
			continue
		_start(room)
		for n in range(1, 9):
			_turn(room, n)
		var c := int(_duel.fallback_attack_to_nonattack_overrides)
		if kind == "normal" and int(room.act) == 2:
			act2_normal += c
		elif kind == "normal" and int(room.act) == 3:
			act3_normal += c
		elif kind == "elite":
			elite += c
		elif kind == "boss":
			boss += c
	_check(act3_normal == 0, "F ACT3 回退房覆写计数 = 0（实测 %d）" % act3_normal)
	print("ACT3M|R2|ACT2=%d|ACT3=%d|elite=%d|boss=%d" % [act2_normal, act3_normal, elite, boss])


# ---------------------------------------------------------------------------
# G · 双拍 / 连续同类干扰
# ---------------------------------------------------------------------------
func _group_g_no_double_interf() -> void:
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		_start(room)
		var prev_inf := ""
		var ok := true
		for n in range(1, 10):
			var it := _turn(room, n)
			var v := _duel.validate_interference_stack()
			if not v.is_empty():
				ok = false
				_check(false, "G %s 第 %d 拍禁搭校验为空（实测 %s）" % [nm, n, str(v)])
			var t := String(it.get("type", ""))
			_sandbox()
			_duel.enemy_system.take_turn(false)
			var pend := _duel._collect_pending_interf()
			if pend.size() > 1:
				ok = false
				_check(false, "G %s 第 %d 拍同回合两次干扰落地（%s）" % [nm, n, str(pend)])
			var cur := String(pend[0]) if pend.size() == 1 else ""
			if cur != "" and cur == prev_inf:
				ok = false
				_check(false, "G %s 第 %d 拍连续两拍同类干扰（%s）" % [nm, n, cur])
			prev_inf = cur
			_duel.intent_director.note_executed(t)
		_check(ok, "G %s 9 拍内无双拍/连续同类干扰" % nm)


# ---------------------------------------------------------------------------
# H · 复制口径（问题清单 #24）
# ---------------------------------------------------------------------------
func _group_h_echo_direct_only() -> void:
	var echo := _room("虚空回响")
	for t in ["heavy", "attack", "double"]:
		_start(echo)
		_duel.last_enemy_intent = {"data": _duel.status_system.intent_def(t), "type": t, "value": 100}
		_turn(echo, 4)
		_check(_intent_type() == t, "H 虚空复制直接攻击「%s」（实测 %s）" % [t, _intent_type()])
	for t in ["scramble", "steal", "attune", "confuse", "jam", "lock", "none"]:
		_start(echo)
		_duel.last_enemy_intent = {"data": _duel.status_system.intent_def(t) if t != "none" else null,
			"type": t, "value": 100}
		_turn(echo, 4)
		_check(_intent_type() == "attack" and _intent_value() == int(_duel.enemy_atk),
			"H 虚空上一拍为「%s」时退化为普通攻击（实测 %s %d）" % [t, _intent_type(), _intent_value()])
	# 真实执行链：上一拍为 steal 时，第 4 拍复制不得产出干扰。
	_start(echo)
	_duel.last_enemy_intent = {"data": _duel.status_system.intent_def("steal"), "type": "steal", "value": 0, "reel": 1}
	_turn(echo, 4)
	_check(_intent_type() == "attack", "H 虚空真实 execution 后上一拍 steal → 本拍普通攻击")


# ---------------------------------------------------------------------------
# I · 同调口径：仅 intent_cycle 产出，宣告拍附带直接攻击
# ---------------------------------------------------------------------------
func _group_i_attune_cycle_only() -> void:
	var hits := 0
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		var has_attune := false
		for id in room.intent_cycle:
			if String(id) == "attune":
				has_attune = true
		if has_attune:
			hits += 1
			_check(int(room.act) == 3, "I %s 循环含 attune 且 act=3（仅循环产出）" % nm)
			_check(String(room.intent_cycle[0]) != "attune", "I %s 同调不在首拍（先有攻击铺垫）" % nm)
	_check(hits == 1, "I ACT3 只有裂界游魂的循环含 attune（实测 %d 只）" % hits)
	# 随机加权表任何一幕都不产出 attune（只靠显式循环声明）。
	var no_attune_in_weights := true
	for act in StatusSystem.ACT_INTENT_WEIGHTS:
		for kind in StatusSystem.ACT_INTENT_WEIGHTS[act]:
			if (StatusSystem.ACT_INTENT_WEIGHTS[act][kind] as Dictionary).has("attune"):
				no_attune_in_weights = false
	_check(no_attune_in_weights, "I 随机加权表不含 attune（未改表）")
	_check(int(StatusSystem.INTENT_UNLOCK_ACT.get("attune", 0)) == 2,
		"I attune 解锁幕仍为 2（未修改 INTENT_UNLOCK_ACT）")
	# 宣告拍 = 直接攻击：预告值与真实扣血一致，并挂下一回合约束。
	var riftsoul := _room("裂界游魂")
	_start(riftsoul)
	_turn(riftsoul, 3)
	var preview := _intent_value()
	_sandbox()
	_duel.pending_attune = false
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000 - preview, "I 裂界宣告拍实伤 = 预告（%d）" % (1000 - int(_duel.player_hp)))
	_check(bool(_duel.pending_attune), "I 裂界宣告拍挂上下一回合同调约束")


# ---------------------------------------------------------------------------
# J · 阶段 3（2026-12-15）：ACT3 复合声明 / 三拍 / 三列可操作 / allowlist 清零
# ---------------------------------------------------------------------------
func _group_j_stage3_compound_rhythm() -> void:
	var declared: Array = []
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		for t in room.compound_intents:
			var tid := String(t)
			_check(room.intent_cycle.has(tid) and not (tid in IntentDirector.DIRECT_TYPES),
				"J %s 复合声明 %s 在循环内且非直接" % [nm, tid])
			declared.append(nm)
	_check(declared.is_empty(), "J ACT3 普通怪无复合声明（实测 %s）" % str(declared))
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		_start(room)
		var ok := true
		for n in range(1, 10):
			var it := _turn(room, n)
			var t := String(it.get("type", ""))
			var compound := int(it.get("compound_attack", 0)) > 0
			_duel.intent_director.note_executed(t, compound)
			var bad: String = _duel.intent_director.rhythm_violation("normal")
			if bad != "":
				ok = false
				_check(false, "J %s 第 %d 拍三拍规则违规（%s）" % [nm, n, bad])
		_check(ok, "J %s 9 拍内三拍规则通过" % nm)
	_start(_room("辉铁蛮兵"))
	_duel.frozen_cols = [0]
	_duel.pending_jam_reel = 1
	_duel.pending_lock_reel = 2
	_check(not _duel.validate_operable_columns().is_empty(), "J 冻结+注废+锁轮覆盖三列 → 违规")
	_duel.pending_lock_reel = -1
	_check(_duel.validate_operable_columns().is_empty(), "J 留一列可操作 → 合法")
	_duel.pending_jam_reel = -1
	_duel.frozen_cols = [0, 1]
	_check(_duel.validate_operable_columns().is_empty(), "J 冻结两列仍留一列可操作（霜语口径）")
	_duel.frozen_cols.clear()
	var allow := {}
	if FileAccess.file_exists("res://tests/data/monster_rule_allowlist.json"):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string("res://tests/data/monster_rule_allowlist.json"))
		if parsed is Dictionary:
			allow = parsed
	var act3_entries := 0
	for e in (allow.get("entries", []) as Array):
		if e is Dictionary:
			var p := String(e.get("path", ""))
			if p.contains("a3_") or p.contains("riftsoul_wanderer") or p.contains("annihilation_apostle") \
					or p.contains("collapsing_core") or p.contains("void_echo"):
				act3_entries += 1
	_check(act3_entries == 0, "J ACT3 allowlist 豁免 = 0（实测 %d）" % act3_entries)


# ---------------------------------------------------------------------------
# K · 阶段 3 口径声明 + 实测读数（主动降厚不得把 HP 加回、S3 中位 >2 硬线）
# ---------------------------------------------------------------------------
func _group_k_stage3_policy() -> void:
	var policy: Dictionary = {}
	if FileAccess.file_exists(STAGE3_POLICY):
		var p = JSON.parse_string(FileAccess.get_file_as_string(STAGE3_POLICY))
		if p is Dictionary:
			policy = p
	_check(not policy.is_empty(), "K 阶段 3 口径声明可读")
	_check(int(policy.get("stage", 0)) == 3 and String(policy.get("scope", "")) == "ACT3 normal only",
		"K 口径作用域为 ACT3 normal only（%s）" % String(policy.get("scope", "")))
	var cal: Dictionary = policy.get("caliber", {})
	_check(String(cal.get("standard_build", "")) == "S3" and int(cal.get("player_hp", 0)) == 110
		and String(cal.get("seeds", "")) == "2001-2020",
		"K 口径：标准 S3 / 110 HP / 种子 2001-2020")
	var band_arr: Array = cal.get("net_loss_band_pct", [])
	_check(band_arr.size() == 2 and int(band_arr[0]) == 8 and int(band_arr[1]) == 16
		and bool(cal.get("net_loss_direction_only", false)),
		"K 净损参考带 8-16%% 只作方向（%s）" % str(band_arr))
	var hard: Array = cal.get("hard_fail", [])
	_check(hard.has("死亡") and hard.has("无法操作") and hard.has("无通关样本"),
		"K 硬失败项：死亡 / 无法操作 / 无通关样本（%s）" % str(hard))
	var hbe: Dictionary = cal.get("high_burst_exception", {})
	_check(bool(hbe.get("allowed", false)) and not (hbe.get("requires", []) as Array).is_empty(),
		"K 高爆发例外必须写明条件")
	var forbidden: Array = (policy.get("levers", {}) as Dictionary).get("forbidden", [])
	_check(forbidden.has("整类乘 HP/ATK 倍率") and forbidden.has("锁血 / 复活 / 伤害上限")
		and forbidden.has("换种子或删样本") and forbidden.has("改玩家侧系统"),
		"K 禁止项：整类倍率 / 血锁复活上限 / 换种子删样本 / 改玩家侧")
	var thin: Dictionary = policy.get("high_hp_thinning", {})
	var thin_cfgs: Array = thin.get("configs", [])
	var thin_targets: Dictionary = thin.get("target_hp", {})
	_check(thin_cfgs.size() == 3 and thin_cfgs.has("a3_swarm_poison")
		and thin_cfgs.has("a3_caster_ice") and thin_cfgs.has("riftsoul_wanderer"),
		"K 主动降厚名单为毒针/霜语/裂界（%s）" % str(thin_cfgs))
	_check(int(thin_targets.get("a3_swarm_poison", 0)) == 520
		and int(thin_targets.get("a3_caster_ice", 0)) == 380
		and int(thin_targets.get("riftsoul_wanderer", 0)) == 360,
		"K 主动降厚目标 HP 520/380/360（%s）" % str(thin_targets))
	var exc_map: Dictionary = policy.get("median_exceptions", {})
	var measured: Dictionary = {}
	if FileAccess.file_exists(STAGE3_MEASURED):
		var m = JSON.parse_string(FileAccess.get_file_as_string(STAGE3_MEASURED))
		if m is Dictionary:
			measured = m
	_check(not measured.is_empty(), "K 阶段 3 ACT3 普通客观读数表存在")
	_check(int(measured.get("stage", 0)) == 3 and String(measured.get("scope", "")) == "ACT3 normal",
		"K 客观读数表 stage=3 / scope=ACT3 normal")
	var rows: Array = measured.get("rows", [])
	_check(rows.size() == 12, "K ACT3 普通读数 12 行（实测 %d）" % rows.size())
	var seen := {}
	for r in rows:
		if not (r is Dictionary):
			continue
		var nm := String(r.get("name", r.get("config_id", "?")))
		var cid := String(r.get("config_id", ""))
		seen[cid] = true
		var td := float(r.get("turn_med", 0.0))
		var near := float(r.get("near_pct", 0.0))
		var hp := int(r.get("hp_base", 0))
		var atk := int(r.get("atk_base", 0))
		var death := float(r.get("death_pct", 100.0))
		var reason := String(r.get("exception_reason", ""))
		var exc := (bool(r.get("high_burst_exception", false)) or bool(r.get("median_exception", false))) and reason != ""
		if bool(r.get("median_exception", false)):
			_check(exc_map.has(cid) and String(exc_map.get(cid, "")) == reason,
				"K %s 口径例外已登记在 policy.median_exceptions" % nm)
		_check(td > 2.0 or exc,
			"K %s 标准 S3 中位 >2（实测 %.2f，例外=%s）" % [nm, td, str(exc)])
		_check(near >= 80.0, "K %s ±1 覆盖 ≥80%%（%.1f%%）" % [nm, near])
		var room := _room(nm)
		var base_hp := 0
		var base_atk := 0
		if room != null:
			base_hp = int(room.hp) if int(room.hp) > 0 else (int(room.archetype.hp_base) if room.archetype != null else 0)
			base_atk = int(room.atk) if int(room.atk) > 0 else (int(room.archetype.atk_base) if room.archetype != null else 0)
		_check(room != null and hp == base_hp and atk == base_atk,
			"K %s 读数与房资源 HP/ATK 一致（%d/%d vs %d/%d）" % [nm, hp, atk, base_hp, base_atk])
		if thin_targets.has(cid):
			var cap_hp := int(thin_targets[cid])
			_check(hp <= cap_hp and base_hp <= cap_hp,
				"K %s 主动降厚不得加回 HP（≤%d，实测读数 %d / 资源 %d）" % [nm, cap_hp, hp, base_hp])
		_check(String(r.get("measure_source", "")).contains("stage3"),
			"K %s 读数来自阶段 3 重测（%s）" % [nm, String(r.get("measure_source", ""))])
		_check(r.has("net_pct_med") and not r.has("damage_taken"),
			"K %s 净损字段独立命名" % nm)
		_check(r.has("death_pct") and death >= 0.0 and death < 100.0,
			"K %s 真实 110 HP 通关样本存在（死亡 %.1f%%，全灭=硬失败）" % [nm, death])
	_check(seen.size() == 12, "K 12 只 ACT3 普通读数 config_id 唯一（%d）" % seen.size())


# ---------------------------------------------------------------------------
# L · 12 只逐只机制正例 + 主动反制/未满足条件反例
# ---------------------------------------------------------------------------
func _group_l_mechanics_pos_neg() -> void:
	# 1 辉铁蛮兵：首拍自弱 ×0.75；眩晕打断首拍；非首拍重击不吃自弱
	var brute := _room("辉铁蛮兵")
	_start(brute)
	_turn(brute, 1)
	_check(_intent_type() == "attack" and _intent_value() == maxi(1, int(round(float(_duel.enemy_atk) * 0.75))),
		"L 辉铁正例：首拍自弱 ×0.75（%d）" % _intent_value())
	_duel.enemy_stunned = 1
	_sandbox()
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000, "L 辉铁反例：眩晕打断首拍攻击（伤害 0）")
	_start(brute)
	_turn(brute, 2)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0)),
		"L 辉铁反例：非首拍重击不自弱（%d）" % _intent_value())

	# 2 深渊蛮兵：破甲延后下一次重击；未破甲重击照常
	var abyss := _room("深渊蛮兵")
	_start(abyss)
	_turn(abyss, 1)
	_check(_intent_type() == "heavy", "L 深渊正例：第 1 拍重击")
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_check(bool(_duel.current_gimmick._paused), "L 深渊正例：主动破甲挂起重击延后")
	_turn(abyss, 3)
	_check(_intent_type() == "attack", "L 深渊正例：破甲后第 3 拍延后重击（%s）" % _intent_type())
	_turn(abyss, 4)
	_check(_intent_type() == "heavy", "L 深渊正例：延后重击第 4 拍兑现")
	_start(abyss)
	_turn(abyss, 3)
	_check(_intent_type() == "heavy", "L 深渊反例：未破甲第 3 拍重击不延后")

	# 3 熔壳壁垒：有甲首次受击灼烧 +1；主动破甲后不再触发
	var shell := _room("熔壳壁垒")
	_start(shell)
	_check(int(_duel.enemy_armor) >= 24, "L 熔壳正例：入场 24 甲（%d）" % int(_duel.enemy_armor))
	_duel.player_status = {}
	_turn(shell, 1)
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.player_status.get("burn", 0)) == 1, "L 熔壳正例：有甲首次受击灼烧 +1")
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_duel.player_status = {}
	_duel.turn_count = 2
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.player_status.get("burn", 0)) == 0, "L 熔壳反例：主动破甲后不再触发灼烧")

	# 4 黑曜壁垒：高甲重击封顶 +50%；破甲后无加成；第 5 拍补 10 甲
	var obsidian := _room("黑曜壁垒")
	_start(obsidian)
	_check(int(_duel.enemy_armor) >= 20, "L 黑曜正例：入场 ≥20 甲（%d）" % int(_duel.enemy_armor))
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_turn(obsidian, 2)
	var hbase_l := int(round(float(_duel.enemy_atk) * 2.0))
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(hbase_l) * 1.5)),
		"L 黑曜正例：高甲重击封顶 +50%%（%d）" % _intent_value())
	_start(obsidian)
	_duel.enemy_armor = 0
	_duel.enemy_armor_max = 0
	_turn(obsidian, 2)
	_check(_intent_type() == "heavy" and _intent_value() == hbase_l,
		"L 黑曜反例：主动破甲后重击无护甲加成（%d）" % _intent_value())
	_start(obsidian)
	_duel.enemy_armor = 10
	_duel.enemy_armor_max = 10
	_turn(obsidian, 5)
	_check(int(_duel.enemy_armor) == 20, "L 黑曜正例：第 5 拍补 10 甲（%d）" % int(_duel.enemy_armor))

	# 5 霜语术士：第 3 拍冻结 2 列，下一拍直接攻击 ×1.25；清净解除冻结；非冻结拍不追击
	var caster := _room("霜语术士")
	_start(caster)
	_duel.player_frost = 0
	_turn(caster, 3)
	_check(int(_duel.player_frost) == 2, "L 霜语正例：第 3 拍冻结 2 列")
	_duel.consumable_system.use_cleanse(load(CLEANSE_POTION))
	_check(int(_duel.player_frost) == 0, "L 霜语反例：清净药剂解除冻结")
	_turn(caster, 4)
	_check(_intent_type() == "attack" and _intent_value() == maxi(1, int(round(float(_duel.enemy_atk) * 1.25))),
		"L 霜语正例：冻结后下一拍追击 ×1.25（%d）" % _intent_value())
	_start(caster)
	_turn(caster, 1)
	_check(_intent_type() == "attack" and _intent_value() == int(_duel.enemy_atk),
		"L 霜语反例：非冻结后下一拍不追击（%d）" % _intent_value())

	# 6 圣辉游侠：第 3 拍重击 35% 穿透；普通拍无穿透，由盾吸收
	var ranger := _room("圣辉游侠")
	_start(ranger)
	_sandbox()
	_duel.player_shield = 500
	_turn(ranger, 3)
	var hval := _intent_value()
	var pierce := int(round(float(hval) * 0.35))
	_check(_intent_type() == "heavy" and is_equal_approx(float(_duel.enemy_attack_pierce_pct), 0.35),
		"L 圣辉正例：第 3 拍重击 35%% 穿透")
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_shield) < 500 and int(_duel.player_hp) == 1000 - pierce,
		"L 圣辉正例：穿透直击 HP -%d（HP=%d，盾=%d）" % [pierce, int(_duel.player_hp), int(_duel.player_shield)])
	_start(ranger)
	_sandbox()
	_duel.player_shield = 500
	_turn(ranger, 1)
	_check(is_equal_approx(float(_duel.enemy_attack_pierce_pct), 0.0), "L 圣辉反例：普通拍无穿透")
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000 and int(_duel.player_shield) == 500 - int(_duel.enemy_atk),
		"L 圣辉反例：普通拍由护盾完全吸收（HP=%d，盾=%d）" % [int(_duel.player_hp), int(_duel.player_shield)])

	# 7 毒针群蝠：第 3 拍双段 60%×2，每段附 1 层毒；净化清零；非双段不附毒
	var swarm := _room("毒针群蝠")
	_start(swarm)
	_turn(swarm, 3)
	var dv := maxi(1, int(round(float(_duel.enemy_atk) * 0.6)))
	_check(_intent_type() == "double" and _intent_value() == dv,
		"L 毒针正例：第 3 拍双段 %d×2" % dv)
	_sandbox()
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_status.get("poison", 0)) == 2 and int(_duel.player_hp) == 1000 - dv * 2,
		"L 毒针正例：两段各挂 1 层毒并扣血 %d（毒=%d，HP=%d）" % [dv * 2, int(_duel.player_status.get("poison", 0)), int(_duel.player_hp)])
	_duel.consumable_system.use_cleanse(load(CLEANSE_POTION))
	_check(int(_duel.player_status.get("poison", 0)) == 0, "L 毒针反例：清净药剂清零中毒")
	_start(swarm)
	_turn(swarm, 1)
	var neg_type := _intent_type()
	_sandbox()
	_duel.enemy_system.take_turn(false)
	_check(neg_type == "attack" and int(_duel.player_status.get("poison", 0)) == 0,
		"L 毒针反例：非双段拍不附毒（%s）" % neg_type)

	# 8 深渊诡匠：每 3 拍第 1 拍吸能 -3 且当拍直接攻击；非吸能拍不扣；提前释放后不为负
	var trickster := _room("深渊诡匠")
	_start(trickster)
	_duel.charge_points = 5
	_turn(trickster, 4)
	_check(int(_duel.charge_points) == 2, "L 诡匠正例：第 4 拍吸能 -3（5→2，实测 %d）" % int(_duel.charge_points))
	_check(_intent_type() == "attack", "L 诡匠正例：吸能拍仍为直接攻击")
	_sandbox()
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000 - int(_duel.enemy_atk), "L 诡匠正例：吸能拍真实攻击扣血（HP=%d）" % int(_duel.player_hp))
	_start(trickster)
	_duel.charge_points = 5
	_turn(trickster, 5)
	_check(int(_duel.charge_points) == 5, "L 诡匠反例：非吸能拍不扣充能（%d）" % int(_duel.charge_points))
	_start(trickster)
	_duel.charge_points = 0
	_turn(trickster, 4)
	_check(int(_duel.charge_points) == 0, "L 诡匠反例：提前释放后吸能不低于 0（%d）" % int(_duel.charge_points))

	# 9 湮灭使徒：第 3 拍 250% 重击 + 自损 3%；自损不致死；非重击拍不自损
	var apostle := _room("湮灭使徒")
	_start(apostle)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1000
	_turn(apostle, 3)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.5)),
		"L 湮灭正例：第 3 拍 250%% 重击（%d）" % _intent_value())
	_check(int(_duel.enemy_self_damage_after) == 30, "L 湮灭正例：重击后自损 3%%（%d）" % int(_duel.enemy_self_damage_after))
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.enemy_hp) == 970, "L 湮灭正例：自损落地（%d）" % int(_duel.enemy_hp))
	_duel.enemy_hp = 1
	_turn(apostle, 3)
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.enemy_hp) == 1, "L 湮灭反例：自损不致死（钳 1 HP，实测 %d）" % int(_duel.enemy_hp))
	_start(apostle)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1000
	_turn(apostle, 4)
	_check(int(_duel.enemy_self_damage_after) == 0, "L 湮灭反例：非重击拍不自损")

	# 10 坍缩星核：HP<40% 触发易伤 2 回合，易伤期重击 +40%；HP>40% 不触发、结束后回基准
	var core := _room("坍缩星核")
	_start(core)
	_duel.enemy_hp_max = 100
	_duel.enemy_hp = 45
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.enemy_vulnerable_turns) == 0, "L 坍缩反例：HP>40%% 不触发易伤")
	_duel.enemy_hp = 39
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.enemy_vulnerable_turns) == 2, "L 坍缩正例：HP<40%% 触发易伤 2 回合")
	var hv0 := int(round(float(_duel.enemy_atk) * 2.0))
	_turn(core, 2)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(hv0) * 1.4)),
		"L 坍缩正例：易伤期重击 +40%%（%d）" % _intent_value())
	_duel.enemy_vulnerable_turns = 0
	_turn(core, 5)
	_check(_intent_type() == "heavy" and _intent_value() == hv0,
		"L 坍缩反例：易伤结束后重击回基准（%d）" % _intent_value())

	# 11 裂界游魂：第 3 拍同调宣告附带 ATK 直接伤害并挂约束；净化抵消约束；不追加重击
	var riftsoul := _room("裂界游魂")
	_start(riftsoul)
	_turn(riftsoul, 3)
	_check(_intent_type() == "attune" and _intent_value() == int(_duel.enemy_atk),
		"L 裂界正例：第 3 拍同调宣告附带 ATK 伤害（%d）" % _intent_value())
	_sandbox()
	_duel.pending_attune = false
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000 - int(_duel.enemy_atk) and bool(_duel.pending_attune),
		"L 裂界正例：宣告拍直接扣血并挂起同调（HP=%d，pending=%s）" % [int(_duel.player_hp), str(_duel.pending_attune)])
	_duel.consumable_system.use_purify(load(PURIFY_POTION))
	_check(not bool(_duel.pending_attune), "L 裂界反例：净化药剂抵消同调约束")
	_turn(riftsoul, 4)
	_check(_intent_type() == "attack" and _intent_value() == int(_duel.enemy_atk),
		"L 裂界反例：宣告后下一拍为普通攻击，不追加重击（%s %d）" % [_intent_type(), _intent_value()])

	# 12 虚空回响：第 4 拍完整重复上一拍直接攻击并真实扣血；上一拍非攻击退化为普攻且不落干扰
	var echo := _room("虚空回响")
	_start(echo)
	_duel.last_enemy_intent = {"data": _duel.status_system.intent_def("heavy"), "type": "heavy", "value": 90}
	_turn(echo, 4)
	_check(_intent_type() == "heavy" and _intent_value() == 90,
		"L 虚空正例：第 4 拍完整重复上一拍重击（%s %d）" % [_intent_type(), _intent_value()])
	_sandbox()
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000 - 90, "L 虚空正例：重复攻击真实扣血 90（HP=%d）" % int(_duel.player_hp))
	_start(echo)
	_duel.last_enemy_intent = {"data": null, "type": "scramble", "value": 100}
	_turn(echo, 4)
	_check(_intent_type() == "attack" and _intent_value() == int(_duel.enemy_atk),
		"L 虚空反例：上一拍非攻击退化为普攻，不复制干扰（%s %d）" % [_intent_type(), _intent_value()])
	_sandbox()
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000 - int(_duel.enemy_atk) and not bool(_duel.pending_chaos),
		"L 虚空反例：退化普攻真实扣血且不落干扰（HP=%d）" % int(_duel.player_hp))


# ---------------------------------------------------------------------------
# 夹具
# ---------------------------------------------------------------------------
func _boot() -> DuelController:
	var scene: PackedScene = load(DUEL_SCENE)
	if scene == null:
		return null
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
	_duel.ROOMS.clear()
	_duel.ROOMS.append(room)
	_duel.start_room_data(room, 0, 0, false)
	_duel.turn_count = 0
	_duel.boss_atk_mult = 1.0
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
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_duel.player_status = {}
	_duel.player_frost = 0
	_duel.frozen_cols.clear()
	_duel.pending_attune = false
	_duel.intent_director.begin_room()
	# start_room_data 末尾已跑一次 begin_player_turn（首拍机制可能已消费）；这里回到「尚未触发」。
	var g = _duel.current_gimmick
	if g != null and g.get("_done") != null:
		g._done = false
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
