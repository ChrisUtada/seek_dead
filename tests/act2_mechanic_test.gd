extends Node

# ============================================================================
# W7（2026-12-07）ACT2 12 只普通怪 · 机制循环合同（闸门第 103 步）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/act2_mechanic_test.tscn
# 输出：ACT2M|RESULT PASS/FAIL (checks=.. fails=..)
#
# 覆盖（W7 §4 A–H）：
#   A 结构：12 只 ACT2 普通怪；trait / intent_cycle / duty / counter_tags 与工单 §2 一致；
#     纯循环 3 只（暮色/炎锋/迷魂）无 trait；mechanic_summary 非空；无锁血。
#   B 首触发：每只的机制在首个应触发拍真实生效。
#   C 循环第二次触发：周期机制在下一轮循环再次生效（不是一次性）。
#   D 两种应对：counter_tags 的每个标签都有一条真实可执行的应对路径。
#   E C1 修复：圣壳/石壳 armor > 0、所引用壁垒行为族 armor_base > 0，破甲钩子真的触发；
#     共享 bulwark.tres 保持原样（不波及 ACT1 毒壳壁垒）。
#   F R2 计数：ACT2 回退房 fallback_attack_to_nonattack_overrides == 0；其余分类计数打印。
#   G 双拍：ACT2 不得出现「同一回合两次干扰落地」或「连续两拍同类干扰」。
#   H 复制口径：虚空低语者只复制直接攻击；上一拍为干扰时退化为普通攻击。
#   I steal 口径：ACT2 的 steal 只由 intent_cycle 产出；随机池 act≥3 才解锁（未改表）。
#
# 纪律：本套件只读产品行为；不改数值、不消耗额外 RNG 作为断言手段。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const IntentDirector := preload("res://scripts/battle/intent_director.gd")
const STAGE2_POLICY := "res://tests/data/act2_stage2_policy.json"
const STAGE2_MEASURED := "res://tests/data/act2_stage2_measured.json"
const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"
const CLEANSE_POTION := "res://resources/consumables/cleanse_potion.tres"
const HEAL_POTION := "res://resources/consumables/heal_potion.tres"

# W7 §2 逐只基准（trait 空串 = 机制完全由 intent_cycle 承载）。
const EXPECTED := {
	"暮色蛮兵": {"trait": "", "cycle": ["attack", "attack", "heavy"], "duty": "base",
		"tags": ["defense", "focus_fire"]},
	"铁臂蛮兵": {"trait": "iron_stomach", "cycle": ["attack", "attack", "heavy"], "duty": "base",
		"tags": ["defense", "burst"]},
	"圣壳壁垒": {"trait": "armor_regen", "cycle": ["attack", "attack", "heavy"], "duty": "build",
		"tags": ["armor_break", "burst"]},
	"石壳壁垒": {"trait": "break_heavy", "cycle": ["attack", "heavy", "attack"], "duty": "build",
		"tags": ["armor_break", "defense"]},
	"毒雾术士": {"trait": "first_hit_poison", "cycle": ["scramble", "attack", "attack"], "duty": "operation",
		"tags": ["switch_symbol", "purify"]},
	"暗行游侠": {"trait": "blind_cycle", "cycle": ["attack", "attack", "attack"], "duty": "operation",
		"tags": ["two_cols", "purify"]},
	"炎锋群蝠": {"trait": "", "cycle": ["attack", "attack", "double"], "duty": "base",
		"tags": ["shield", "defense"]},
	"迷面诡匠": {"trait": "mirror_cycle", "cycle": ["attack", "heavy", "attack"], "duty": "build",
		"tags": ["armor_break", "focus_fire"]},
	"迷魂灯笼": {"trait": "", "cycle": ["steal", "attack", "attack"], "duty": "operation",
		"tags": ["two_cols", "purify"]},
	"亵渎书吏": {"trait": "backlash_triple", "cycle": ["attack", "attack", "attack"], "duty": "operation",
		"tags": ["switch_symbol", "cleanse"]},
	"暗影信徒": {"trait": "sacrifice_heavy", "cycle": ["attack", "heavy", "attack", "attack"], "duty": "base",
		"tags": ["defense", "heal"]},
	"虚空低语者": {"trait": "echo_half", "cycle": ["attack", "attack", "attack"], "duty": "build",
		"tags": ["defense", "heal"]},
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
		print("ACT2M|RESULT FAIL (boot)")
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
	_group_i_steal_cycle_only()
	_group_j_stage2_compound_rhythm()
	_group_k_stage2_policy()
	print("---")
	print("ACT2M|RESULT %s (checks=%d fails=%d)"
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
		_check(String(room.kind) == "normal" and int(room.act) == 2, "A %s 是 ACT2 普通怪" % nm)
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
		_start(room)
		var g = _duel.current_gimmick
		_check(g != null, "A %s 实例化机制模块" % nm)
		if g != null:
			_check(int(g.hp_floor(_duel)) == -1, "A %s 无锁血下限" % nm)
	_check(count == 12, "A ACT2 普通怪 12 只（实测 %d）" % count)
	# W7 §1：纯循环 3 只（trait 空），机制全部由循环承载。
	_check(String(EXPECTED["暮色蛮兵"]["trait"]) == "" and String(EXPECTED["炎锋群蝠"]["trait"]) == ""
		and String(EXPECTED["迷魂灯笼"]["trait"]) == "", "A 纯循环 3 只 trait 为空")


# ---------------------------------------------------------------------------
# B · 首触发
# ---------------------------------------------------------------------------
func _group_b_first() -> void:
	# 1 暮色蛮兵：第 3 拍首次重击（纯循环）
	var dusk := _room("暮色蛮兵")
	_start(dusk)
	_turn(dusk, 1)
	_check(_intent_type() == "attack", "B 暮色第 1 拍普通攻击（%s）" % _intent_type())
	_turn(dusk, 2)
	_check(_intent_type() == "attack", "B 暮色第 2 拍普通攻击（%s）" % _intent_type())
	_turn(dusk, 3)
	_check(_intent_type() == "heavy", "B 暮色第 3 拍首次重击（%s）" % _intent_type())
	_check(_intent_value() == int(round(float(_duel.enemy_atk) * 2.0)),
		"B 暮色重击值 = 2×ATK（%d）" % _intent_value())

	# 2 铁臂蛮兵：每回合首次受击 +1；满 2 层下一拍重击
	var iron := _room("铁臂蛮兵")
	_start(iron)
	var gi = _duel.current_gimmick
	_turn(iron, 1)
	_check(_intent_type() == "attack", "B 铁臂第 1 拍普通攻击")
	gi.on_damaged(_duel, 5)
	gi.on_damaged(_duel, 5)
	_check(int(gi._iron_stacks) == 1, "B 铁臂同回合多次受击只 +1 层（实测 %d）" % int(gi._iron_stacks))
	_check(_intent_type() == "attack", "B 铁臂本拍不抢拍（仍为 %s）" % _intent_type())
	_turn(iron, 2)
	gi.on_damaged(_duel, 5)
	_check(int(gi._iron_stacks) == 2 and bool(gi._iron_pending), "B 铁臂满 2 层转待发（层数 %d）" % int(gi._iron_stacks))
	_check(_intent_type() == "attack", "B 铁臂满层仍不改本拍（%s）" % _intent_type())
	# 用全攻击循环的探针证明「下一拍」真的被改成重击（真实房第 3 拍本来就是重击，无法区分）。
	var probe := _cycle_probe("铁臂蛮兵", ["attack", "attack", "attack", "attack"])
	_start(probe)
	var gp = _duel.current_gimmick
	_turn(probe, 1)
	gp.on_damaged(_duel, 5)
	_turn(probe, 2)
	gp.on_damaged(_duel, 5)
	_turn(probe, 3)
	_check(_intent_type() == "heavy", "B 铁臂全攻击循环下一拍被改为重击（%s）" % _intent_type())
	_check(int(gp._iron_stacks) == 0 and not bool(gp._iron_pending), "B 铁臂重击后清层")

	# 3 圣壳壁垒：入场 24 甲；破甲 → 2 拍后补回 14 甲
	var shell := _room("圣壳壁垒")
	_start(shell)
	_check(int(_duel.enemy_armor) >= 24, "B 圣壳入场 ≥24 甲（实测 %d）" % int(_duel.enemy_armor))
	_turn(shell, 1)
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_check(int(_duel.enemy_armor) == 0, "B 圣壳被破甲（护甲清零）")
	_check(int(_duel.current_gimmick._regen_at) == 3, "B 圣壳破甲后登记 2 拍补甲（at=%d）" % int(_duel.current_gimmick._regen_at))
	_turn(shell, 2)
	_check(int(_duel.enemy_armor) == 0, "B 圣壳破甲次拍尚未补甲")
	_turn(shell, 3)
	_check(int(_duel.enemy_armor) == 14, "B 圣壳 2 拍后补回 14 甲（实测 %d）" % int(_duel.enemy_armor))
	_check(_intent_type() == "heavy", "B 圣壳补甲拍仍攻击（%s）" % _intent_type())

	# 4 石壳壁垒：入场 24 甲；破壳 → 本拍重击 + 补 10 甲
	var stone := _room("石壳壁垒")
	_start(stone)
	_check(int(_duel.enemy_armor) >= 24, "B 石壳入场 ≥24 甲（实测 %d）" % int(_duel.enemy_armor))
	_turn(stone, 1)
	_check(_intent_type() == "attack", "B 石壳第 1 拍是攻击（破壳前）")
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_check(_intent_type() == "heavy", "B 石壳破壳本拍改为重击（%s）" % _intent_type())
	_check(int(_duel.enemy_armor) == 10, "B 石壳破壳后补回 10 甲（实测 %d）" % int(_duel.enemy_armor))

	# 5 毒雾术士：循环第 1 拍乱权+0.5×攻击；首次受击挂 2 毒
	var mist := _room("毒雾术士")
	_start(mist)
	_turn(mist, 1)
	_check(_intent_type() == "scramble", "B 毒雾第 1 拍乱权（%s）" % _intent_type())
	_check(int(mist.compound_intents.size()) == 1 and mist.compound_intents.has("scramble"),
		"B 毒雾乱权拍声明复合 0.5× 攻击")
	_duel.player_status = {}
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.player_status.get("poison", 0)) == 2, "B 毒雾首次受击中毒 2 层")
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.player_status.get("poison", 0)) == 2, "B 毒雾首次受击每房只触发一次")

	# 6 暗行游侠：入场目盲 2；每 4 拍短目盲 1；目盲期攻击 ×1.25
	var ranger := _room("暗行游侠")
	_start(ranger)
	_check(_duel.debuffs.has("blind") and int(_duel.debuffs.turns_left("blind")) == 2,
		"B 暗行入场目盲 2 回合")
	_check(_duel.debuffs.preview_hidden(), "B 暗行目盲只藏预览（当前格仍可见）")
	_duel.debuffs.reset()
	_turn(ranger, 4)
	_check(_duel.debuffs.has("blind") and int(_duel.debuffs.turns_left("blind")) == 1,
		"B 暗行第 4 拍短目盲 1 回合")
	_check(_intent_type() == "attack", "B 暗行目盲拍仍是攻击（%s）" % _intent_type())
	_check(_intent_value() == maxi(1, int(round(float(_duel.enemy_atk) * 1.25))),
		"B 暗行目盲期攻击 ×1.25（%d vs atk %d）" % [_intent_value(), int(_duel.enemy_atk)])
	# 反例：目盲解除后同一拍不再加价。
	_duel.debuffs.reset()
	_turn(ranger, 2)
	_check(_intent_value() == int(_duel.enemy_atk),
		"B 暗行非目盲拍回到原值（反例，%d）" % _intent_value())

	# 7 炎锋群蝠：第 3 拍双段 65%×2
	var swarm := _room("炎锋群蝠")
	_start(swarm)
	var dv := maxi(1, int(round(float(_duel.enemy_atk) * 0.65)))
	_turn(swarm, 1)
	_check(_intent_type() == "attack" and _intent_value() == int(_duel.enemy_atk),
		"B 炎锋非双段拍为普通攻击（反例：%s %d）" % [_intent_type(), _intent_value()])
	_turn(swarm, 3)
	_check(_intent_type() == "double", "B 炎锋第 3 拍双段（%s）" % _intent_type())
	_check(_intent_value() == dv, "B 炎锋单段值 = 65%% ATK（%d）" % dv)

	# 8 迷面诡匠：每 3 拍第 2 拍夺盾 65%
	var mirror := _room("迷面诡匠")
	_start(mirror)
	_turn(mirror, 2)
	_check(_intent_type() == "heavy", "B 迷面第 2 拍是重击（%s）" % _intent_type())
	_duel.player_shield = 20
	_duel.enemy_armor = 0
	_duel.current_gimmick.on_turn_resolved(_duel)
	_check(int(_duel.player_shield) == 7 and int(_duel.enemy_armor) == 13,
		"B 迷面首次夺盾 65%%：玩家盾 20→%d，自身甲 %d" % [int(_duel.player_shield), int(_duel.enemy_armor)])

	# 9 迷魂灯笼：第 1 拍夺轮 1 列（宣告定列）+ 0.5×攻击
	var lantern := _room("迷魂灯笼")
	_start(lantern)
	var it_l := _turn(lantern, 1)
	_check(_intent_type() == "steal", "B 迷魂第 1 拍夺轮（%s）" % _intent_type())
	_check(int(it_l.get("reel", -1)) == _duel.status_system.declared_reel(),
		"B 迷魂夺轮列 = 宣告列（%d）" % int(it_l.get("reel", -1)))
	_check(int(it_l.get("compound_attack", 0)) == maxi(1, int(round(float(_duel.enemy_atk) * 0.5))),
		"B 迷魂夺轮拍追加 0.5×攻击（%d）" % int(it_l.get("compound_attack", 0)))
	_sandbox()
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.pending_steal_reel) >= 0, "B 迷魂夺轮真实落地（列 %d）" % int(_duel.pending_steal_reel))

	# 10 亵渎书吏：三连后下一拍反噬；重复同符号代价 3% maxHP
	var scribe := _room("亵渎书吏")
	_start(scribe)
	_duel.current_gimmick.on_special_triple(_duel)
	_check(_duel.debuffs.has("backlash") and int(_duel.debuffs.turns_left("backlash")) == 1,
		"B 亵渎首次三连后反噬 1 回合")
	_duel.player_hp_max = 110
	_duel.player_hp = 110
	_duel.player_shield = 0
	_duel.debuffs._apply_backlash_cost(_duel)
	_check(int(_duel.player_hp) == 110 - maxi(1, int(round(110.0 * 0.03))),
		"B 亵渎同符号反噬 3%% maxHP（110→%d）" % int(_duel.player_hp))
	# 反例：换符号立即结束反噬且不扣血。
	_start(scribe)
	_duel.debuffs.note_turn_symbols(_duel, ["fire"])
	_duel.apply_debuff("backlash", 1)
	_duel.player_hp_max = 110
	_duel.player_hp = 110
	_duel.player_shield = 0
	_duel.debuffs.note_turn_symbols(_duel, ["ice"])
	_check(not _duel.debuffs.has("backlash") and int(_duel.player_hp) == 110,
		"B 亵渎换符号结束反噬且不扣血（反例）")

	# 11 暗影信徒：第 2 拍先自损 3% 再重击 ×1.25
	var acolyte := _room("暗影信徒")
	_start(acolyte)
	var hp0 := int(_duel.enemy_hp)
	_turn(acolyte, 1)
	_check(int(_duel.enemy_hp) == hp0 and _intent_type() == "attack", "B 暗影第 1 拍不自损")
	_turn(acolyte, 2)
	var loss := maxi(1, int(round(float(_duel.enemy_hp_max) * 0.03)))
	_check(hp0 - int(_duel.enemy_hp) == loss, "B 暗影第 2 拍自损 3%%（-%d）" % (hp0 - int(_duel.enemy_hp)))
	_check(_intent_type() == "heavy", "B 暗影自损后为重击（%s）" % _intent_type())
	_check(_intent_value() == maxi(1, int(round(float(_duel.enemy_atk) * 2.0 * 1.25))),
		"B 暗影重击 ×1.25（%d vs atk %d）" % [_intent_value(), int(_duel.enemy_atk)])

	# 12 虚空低语者：第 3 拍以 65% 重复上一拍攻击
	var void_w := _room("虚空低语者")
	_start(void_w)
	_duel.last_enemy_intent = {"data": _duel.status_system.intent_def("attack"), "type": "attack", "value": 100}
	_turn(void_w, 3)
	_check(_intent_type() == "attack" and _intent_value() == 65,
		"B 虚空第 3 拍以 65%% 重复上一拍攻击（%d）" % _intent_value())


# ---------------------------------------------------------------------------
# C · 循环第二次触发
# ---------------------------------------------------------------------------
func _group_c_second() -> void:
	var dusk := _room("暮色蛮兵")
	_start(dusk)
	for n in [1, 2, 3, 4, 5, 6]:
		_turn(dusk, n)
	_check(_intent_type() == "heavy", "C 暮色第 6 拍回绕重击（第二次）")

	var probe := _cycle_probe("铁臂蛮兵", ["attack", "attack", "attack", "attack", "attack", "attack"])
	_start(probe)
	var gp = _duel.current_gimmick
	_turn(probe, 1)
	gp.on_damaged(_duel, 5)
	_turn(probe, 2)
	gp.on_damaged(_duel, 5)
	_turn(probe, 3)
	_check(_intent_type() == "heavy", "C 铁臂第一次满层重击（%s）" % _intent_type())
	_turn(probe, 4)
	gp.on_damaged(_duel, 5)
	_turn(probe, 5)
	gp.on_damaged(_duel, 5)
	_turn(probe, 6)
	_check(_intent_type() == "heavy", "C 铁臂第二次满层重击（%s）" % _intent_type())
	_check(int(gp._iron_stacks) == 0, "C 铁臂第二次重击后再次清层")

	var shell := _room("圣壳壁垒")
	_start(shell)
	_turn(shell, 1)
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_turn(shell, 3)
	_check(int(_duel.enemy_armor) == 14, "C 圣壳第一轮补甲（%d）" % int(_duel.enemy_armor))
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_turn(shell, 5)
	_check(int(_duel.enemy_armor) == 14, "C 圣壳第二次破甲后再次补甲（%d）" % int(_duel.enemy_armor))

	var stone := _room("石壳壁垒")
	_start(stone)
	_turn(stone, 1)
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_check(_intent_type() == "heavy", "C 石壳第一次破壳重击")
	_turn(stone, 3)
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_check(_intent_type() == "heavy" and int(_duel.enemy_armor) == 10, "C 石壳第二次破壳仍重击 + 补 10 甲")

	var mist := _room("毒雾术士")
	_start(mist)
	_turn(mist, 1)
	_check(_intent_type() == "scramble", "C 毒雾第 1 拍乱权")
	_duel.pending_chaos = false
	_turn(mist, 4)
	_check(_intent_type() == "scramble", "C 毒雾第 4 拍再次乱权（第二轮）")

	var ranger := _room("暗行游侠")
	_start(ranger)
	_duel.debuffs.reset()
	_turn(ranger, 4)
	_check(_duel.debuffs.has("blind"), "C 暗行第 4 拍目盲")
	_duel.debuffs.reset()
	_turn(ranger, 8)
	_check(_duel.debuffs.has("blind"), "C 暗行第 8 拍再次目盲（每 4 拍）")

	var swarm := _room("炎锋群蝠")
	_start(swarm)
	_turn(swarm, 3)
	_check(_intent_type() == "double", "C 炎锋第 3 拍双段")
	_turn(swarm, 6)
	_check(_intent_type() == "double", "C 炎锋第 6 拍再次双段")

	var mirror := _room("迷面诡匠")
	_start(mirror)
	_turn(mirror, 2)
	_duel.player_shield = 20
	_duel.enemy_armor = 0
	_duel.current_gimmick.on_turn_resolved(_duel)
	_check(int(_duel.player_shield) == 7, "C 迷面第一次夺盾 65%")
	_turn(mirror, 5)
	_duel.player_shield = 20
	_duel.enemy_armor = 0
	_duel.current_gimmick.on_turn_resolved(_duel)
	_check(int(_duel.player_shield) == 7 and int(_duel.enemy_armor) == 13, "C 迷面第二次夺盾 65%")
	# 无盾兜底
	_duel.player_shield = 0
	_duel.mirror_dmg_mult = 1.0
	_duel.current_gimmick.on_turn_resolved(_duel)
	_check(is_equal_approx(_duel.mirror_dmg_mult, 0.7), "C 迷面无盾兜底：下回合伤害 ×0.7")

	var lantern := _room("迷魂灯笼")
	_start(lantern)
	_turn(lantern, 1)
	_check(_intent_type() == "steal", "C 迷魂第 1 拍夺轮")
	var it2 := _turn(lantern, 4)
	_check(_intent_type() == "steal" and int(it2.get("reel", -1)) == _duel.status_system.declared_reel(),
		"C 迷魂第 4 拍再次夺轮且列在宣告期确定")

	var scribe := _room("亵渎书吏")
	_start(scribe)
	_duel.current_gimmick.on_special_triple(_duel)
	_check(_duel.debuffs.has("backlash"), "C 亵渎第一次三连反噬")
	_duel.debuffs.clear_status(_duel)
	_duel.current_gimmick.on_special_triple(_duel)
	_check(_duel.debuffs.has("backlash"), "C 亵渎第二次三连仍反噬（周期，不再一次性）")

	var acolyte := _room("暗影信徒")
	_start(acolyte)
	var hp1 := int(_duel.enemy_hp)
	_turn(acolyte, 2)
	_check(hp1 - int(_duel.enemy_hp) > 0, "C 暗影第 2 拍首次自损")
	hp1 = int(_duel.enemy_hp)
	_turn(acolyte, 6)
	_check(hp1 - int(_duel.enemy_hp) > 0 and _intent_type() == "heavy",
		"C 暗影第 6 拍第二次自损 + 重击（-%d）" % (hp1 - int(_duel.enemy_hp)))

	var void_w := _room("虚空低语者")
	_start(void_w)
	_duel.last_enemy_intent = {"data": _duel.status_system.intent_def("attack"), "type": "attack", "value": 80}
	_turn(void_w, 3)
	_check(_intent_value() == 52, "C 虚空第 3 拍 65%% 回声（%d）" % _intent_value())
	_duel.last_enemy_intent = {"data": _duel.status_system.intent_def("attack"), "type": "attack", "value": 80}
	_turn(void_w, 6)
	_check(_intent_value() == 52, "C 虚空第 6 拍再次 65%% 回声（%d）" % _intent_value())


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
			# 破甲真实发生即可；石壳的 break_heavy 会在钩子里补回 8 甲，不能强求归零。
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
# E · C1 修复（两只 ACT2 壁垒的护甲真的可破）
# ---------------------------------------------------------------------------
func _group_e_c1_armor() -> void:
	for nm in ["圣壳壁垒", "石壳壁垒"]:
		var room := _room(nm)
		if room == null:
			continue
		_check(int(room.armor) > 0, "E %s RoomData.armor > 0（%d）" % [nm, int(room.armor)])
		_check(room.archetype != null and int(room.archetype.armor_base) > 0,
			"E %s 壁垒行为族 armor_base > 0（%s）" % [nm, str(room.archetype.armor_base) if room.archetype != null else "-"])
		_check(room.archetype != null and String(room.archetype.id) == "bulwark_act2",
			"E %s 使用 ACT2 专用壁垒行为族（隔离 ACT1/ACT3）" % nm)
		_start(room)
		_check(int(_duel.enemy_armor) > 0, "E %s 入场护甲真的非 0（%d）" % [nm, int(_duel.enemy_armor)])
		_duel.enemy_armor = 50
		_duel.enemy_armor_max = 50
		_duel.combat.on_counter("special")
		_check(int(_duel.enemy_armor) < 50, "E %s 破甲钩子真的触发（破甲后 %d）" % [nm, int(_duel.enemy_armor)])
		if nm == "圣壳壁垒":
			_check(int(_duel.enemy_armor) == 0 and int(_duel.current_gimmick._regen_at) >= 0,
				"E 圣壳破甲归零并登记补甲计划")
		else:
			_check(int(_duel.enemy_armor) == 10, "E 石壳破甲后补回 10 甲（钩子已执行）")
	# 共享行为族保持原样：ACT1 毒壳壁垒仍走 bulwark.tres 且 armor_base = 0（入场甲由 shell trait 加）。
	var poison_wall := _room("毒壳壁垒")
	_check(poison_wall != null and poison_wall.archetype != null
		and String(poison_wall.archetype.id) == "bulwark" and int(poison_wall.archetype.armor_base) == 0,
		"E 共享 bulwark.tres 未被修改（ACT1 毒壳壁垒不变）")


# ---------------------------------------------------------------------------
# F · R2 回退房计数
# ---------------------------------------------------------------------------
func _group_f_r2_counter() -> void:
	seed(20261207)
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
	_check(act2_normal == 0, "F ACT2 回退房覆写计数 = 0（实测 %d）" % act2_normal)
	print("ACT2M|R2|ACT2=%d|ACT3=%d|elite=%d|boss=%d" % [act2_normal, act3_normal, elite, boss])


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
	var void_w := _room("虚空低语者")
	for t in ["heavy", "attack", "double"]:
		_start(void_w)
		_duel.last_enemy_intent = {"data": _duel.status_system.intent_def(t), "type": t, "value": 100}
		_turn(void_w, 3)
		_check(_intent_type() == t, "H 虚空复制直接攻击「%s」（实测 %s）" % [t, _intent_type()])
	for t in ["scramble", "steal", "attune", "confuse", "jam", "lock", "none"]:
		_start(void_w)
		_duel.last_enemy_intent = {"data": _duel.status_system.intent_def(t) if t != "none" else null,
			"type": t, "value": 100}
		_turn(void_w, 3)
		_check(_intent_type() == "attack" and _intent_value() == int(_duel.enemy_atk),
			"H 虚空上一拍为「%s」时退化为普通攻击（实测 %s %d）" % [t, _intent_type(), _intent_value()])
	# 真实执行链：上一拍为 steal 时，第 3 拍复制不得产出干扰。
	_start(void_w)
	_duel.last_enemy_intent = {"data": _duel.status_system.intent_def("steal"), "type": "steal", "value": 0, "reel": 1}
	_turn(void_w, 3)
	_check(_intent_type() == "attack", "H 虚空真实 execution 后上一拍 steal → 本拍普通攻击")


# ---------------------------------------------------------------------------
# I · steal 口径：仅 intent_cycle 产出，随机池 act≥3 才解锁（不改解锁表）
# ---------------------------------------------------------------------------
func _group_i_steal_cycle_only() -> void:
	# ① 循环里出现 steal 的 ACT2 房：act=2，且 steal 是房间显式声明的循环拍。
	var hits := 0
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		var has_steal := false
		for id in room.intent_cycle:
			if String(id) == "steal":
				has_steal = true
		if has_steal:
			hits += 1
			_check(int(room.act) == 2, "I %s 循环含 steal 且 act=2（仅循环产出）" % nm)
			_check(room.intent_cycle.size() > 0 and String(room.intent_cycle[0]) == "steal",
				"I %s 循环第 1 拍即 steal（房间显式声明，非随机池）" % nm)
	_check(hits == 1, "I ACT2 只有迷魂灯笼的循环含 steal（实测 %d 只）" % hits)
	# ② 随机池按幕过滤（与运行时 _gate_by_act 同一路径）：act=2 剔除 steal/auto_stop，act=3 保留。
	var probe_pool := {"attack": 60, "heavy": 20, "jam": 8, "lock": 5, "chaos": 4, "auto_stop": 5, "steal": 5}
	var p2: Dictionary = probe_pool.duplicate()
	_duel.status_system._gate_by_act(p2, 2)
	_check(not p2.has("steal") and not p2.has("auto_stop"),
		"I act=2 随机池过滤剔除 steal/auto_stop（%s）" % str(p2.keys()))
	_check(p2.has("jam") and p2.has("lock") and p2.has("chaos"),
		"I act=2 随机池过滤保留 jam/lock/chaos（%s）" % str(p2.keys()))
	var p3: Dictionary = probe_pool.duplicate()
	_duel.status_system._gate_by_act(p3, 3)
	_check(p3.has("steal") and p3.has("auto_stop"), "I act=3 随机池过滤保留 steal/auto_stop")
	# ③ 未改解锁表：steal 仍为 3。
	_check(int(StatusSystem.INTENT_UNLOCK_ACT.get("steal", 0)) == 3,
		"I steal 解锁幕仍为 3（未修改 INTENT_UNLOCK_ACT）")


# ---------------------------------------------------------------------------
# J · 阶段 2（2026-12-14）：ACT2 复合拍 / 三拍 / allowlist 清零
# ---------------------------------------------------------------------------
func _group_j_stage2_compound_rhythm() -> void:
	# ① 所有声明的复合意图都在循环内且是非直接类型（静态合法性由 lint 硬门禁兜底）。
	var declared: Array = []
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		for t in room.compound_intents:
			var tid := String(t)
			_check(room.intent_cycle.has(tid) and not (tid in IntentDirector.DIRECT_TYPES),
				"J %s 复合声明 %s 在循环内且非直接" % [nm, tid])
		if not room.compound_intents.is_empty():
			declared.append(nm)
	_check(declared.size() == 2 and declared.has("毒雾术士") and declared.has("迷魂灯笼"),
		"J ACT2 复合拍恰为 毒雾术士 + 迷魂灯笼（实测 %s）" % str(declared))
	# ② 有复合声明的房：预告 compound_attack = 0.5×ATK；真实执行多扣这 0.5×。
	for nm in declared:
		var room := _room(nm)
		var beat := _compound_beat(room)
		_check(beat > 0, "J %s 循环中存在可命中的复合拍" % nm)
		if beat <= 0:
			continue
		_start(room)
		var it := _turn(room, beat)
		var comp := int(it.get("compound_attack", 0))
		var exp := maxi(1, int(round(float(_duel.enemy_atk) * 0.5)))
		_check(comp == exp, "J %s 复合追加攻击 = 0.5×ATK（%d == %d）" % [nm, comp, exp])
		_sandbox()
		var hp0 := int(_duel.player_hp)
		_duel.enemy_system.take_turn(false)
		_check(hp0 - int(_duel.player_hp) == exp,
			"J %s 复合拍真实扣血 = 追加攻击（%d）" % [nm, hp0 - int(_duel.player_hp)])
		# 反例：把复合声明清空后，同一拍不再追加攻击伤害。
		var bare := room.duplicate() as RoomData
		bare.compound_intents = []
		_start(bare)
		var it2 := _turn(bare, beat)
		_check(not it2.has("compound_attack"), "J %s 去掉复合声明后不再追加（反例）" % nm)
		_sandbox()
		var hp1 := int(_duel.player_hp)
		_duel.enemy_system.take_turn(false)
		_check(hp1 == int(_duel.player_hp),
			"J %s 去掉 0.5× 复合后真实扣血为 0（反例，实测扣 %d）" % [nm, hp1 - int(_duel.player_hp)])
	# ③ 运行时三拍规则：9 拍内不出现普通三拍直接/复合 <2。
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
	# ④ ACT2 不允许再靠 allowlist 豁免。
	var allow := {}
	if FileAccess.file_exists("res://tests/data/monster_rule_allowlist.json"):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string("res://tests/data/monster_rule_allowlist.json"))
		if parsed is Dictionary:
			allow = parsed
	var act2_entries := 0
	for e in (allow.get("entries", []) as Array):
		if e is Dictionary and String(e.get("path", "")).contains("a2_"):
			act2_entries += 1
	_check(act2_entries == 0, "J ACT2 allowlist 豁免 = 0（实测 %d）" % act2_entries)


func _compound_beat(room: RoomData) -> int:
	for i in room.intent_cycle.size():
		if room.compound_intents.has(String(room.intent_cycle[i])):
			return i + 1
	return -1


# 阶段 2 口径断言：标准 S3 ACT2 普通中位 <=2 时不得宣称达标（除非显式例外且已登记）。
func _group_k_stage2_policy() -> void:
	var policy: Dictionary = {}
	if FileAccess.file_exists(STAGE2_POLICY):
		var p = JSON.parse_string(FileAccess.get_file_as_string(STAGE2_POLICY))
		if p is Dictionary:
			policy = p
	_check(not policy.is_empty(), "K 阶段 2 口径声明可读")
	_check(not (policy.get("caliber", {}) as Dictionary).is_empty(), "K 口径含标准 S3 回合规则")
	var measured: Dictionary = {}
	if FileAccess.file_exists(STAGE2_MEASURED):
		var m = JSON.parse_string(FileAccess.get_file_as_string(STAGE2_MEASURED))
		if m is Dictionary:
			measured = m
	_check(not measured.is_empty(), "K 阶段 2 ACT2 客观读数表存在")
	var rows: Array = measured.get("rows", [])
	_check(rows.size() == 12, "K ACT2 普通读数 12 行（实测 %d）" % rows.size())
	for r in rows:
		if not (r is Dictionary):
			continue
		var nm := String(r.get("name", r.get("config_id", "?")))
		var td: float = float(r.get("turn_med", 0.0))
		var reason := String(r.get("exception_reason", ""))
		var exc := (bool(r.get("high_burst_exception", false))
			or bool(r.get("median_exception", false))) and reason != ""
		var cid := String(r.get("config_id", ""))
		var registered := (policy.get("median_exceptions", {}) as Dictionary).has(cid)
		if bool(r.get("median_exception", false)):
			_check(registered, "K %s 口径例外已登记在 policy.median_exceptions" % nm)
		# 硬规则：S3 中位 <=2 且没有登记例外 => 红。
		_check(td > 2.0 or exc,
			"K %s 标准 S3 中位 >2（实测 %.2f，例外=%s）" % [nm, td, str(exc)])
		# 硬门槛：真实 110 HP 死亡必须为 0。
		_check(is_equal_approx(float(r.get("death_pct", 100.0)), 0.0),
			"K %s 真实 110 HP 无死亡（%.1f%%）" % [nm, float(r.get("death_pct", 100.0))])
		_check(String(r.get("measure_source", "")).contains("stage2"),
			"K %s 读数来自阶段 2 重测（%s）" % [nm, String(r.get("measure_source", ""))])
		# 净损记录必须分开命名（net_pct_med），不得用 damage_taken 冒充。
		_check(r.has("net_pct_med") and not r.has("damage_taken"),
			"K %s 净损字段独立命名" % nm)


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


# 复制一间房并替换循环（用来证明 trait 改写的是「下一拍」，而不是本就重合的循环拍）。
func _cycle_probe(nm: String, cycle: Array) -> RoomData:
	var src := _room(nm)
	if src == null:
		return null
	var probe := src.duplicate() as RoomData
	probe.intent_cycle = _arr(cycle)
	return probe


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
	_duel.intent_director.begin_room()
	# start_room_data 末尾已跑一次 begin_player_turn（首拍机制可能已消费）；这里回到「尚未触发」。
	# 只对普通怪特性脚本复位：BOSS/精英 gimmick 没有 _done 字段，盲写会产生 SCRIPT ERROR。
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
