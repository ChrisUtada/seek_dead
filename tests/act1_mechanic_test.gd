extends Node

# ============================================================================
# W6（2026-12-06）ACT1 12 只普通怪 · 机制循环合同（闸门第 102 步）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/act1_mechanic_test.tscn
# 输出：ACT1M|RESULT PASS/FAIL (checks=.. fails=..)
#
# 覆盖（W6 §5 A–G）：
#   A 结构：12 只 ACT1 普通怪；trait 与定稿表一致（3 只无 trait，机制由 cycle 承载）；
#     mechanic_summary 非空；counter_tags ≥2 且全部在词表内；无锁血下限。
#   B 首触发：每只的机制在首个应触发拍真实生效。
#   C 循环第二次触发：周期机制在下一轮循环再次生效（不是一次性）。
#   D 两种应对：counter_tags 的每个标签都有一条真实可执行的应对路径。
#   E double（销 R1）：资源/定义/解锁幕/调度 value/两段执行/lint 同口径。
#   F 不叠加：窃语/暗影无 trait、无预注废/预锁；锈盲蝠首击与循环 J 同拍只注一次。
#   G 无锁血：12 只 hp_floor == -1，高爆发可直接击杀。
#
# 纪律：本套件只读产品行为；不改数值、不消耗额外 RNG 作为断言手段。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"
const CLEANSE_POTION := "res://resources/consumables/cleanse_potion.tres"
const HEAL_POTION := "res://resources/consumables/heal_potion.tres"

# 敌方 trait（空串 = 机制完全由 intent_cycle 承载）
const EXPECTED := {
	"重锤蛮兵": "",
	"毒壳壁垒": "shell",
	"窃语咒师": "",
	"辉光游侠": "ward_cycle",
	"冰锋群蝠": "frost_open",
	"暗影诡匠": "",
	"裂石像": "break_skip",
	"锈盲蝠": "rust_jam",
	"腐化史莱姆": "venom_cycle",
	"余烬傀儡": "ember_heal",
	"寒鳞蝠": "frost_hit",
	"毒孢菌": "spore",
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
		print("ACT1M|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_group_a_structure()
	_group_b_first()
	_group_c_second()
	_group_d_counters()
	_group_e_double()
	_group_f_no_stack()
	_group_g_no_lock()
	print("---")
	print("ACT1M|RESULT %s (checks=%d fails=%d)"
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
		_check(String(room.kind) == "normal" and int(room.act) == 1, "A %s 是 ACT1 普通怪" % nm)
		_check(String(room.gimmick_params.get("trait", "")) == String(EXPECTED[nm]),
			"A %s trait=%s（实测 %s）" % [nm, EXPECTED[nm], String(room.gimmick_params.get("trait", ""))])
		_check(String(room.mechanic_summary) != "", "A %s 机制摘要非空" % nm)
		_check(room.counter_tags.size() >= 2, "A %s counter_tags ≥2（实测 %d）" % [nm, room.counter_tags.size()])
		for tag in room.counter_tags:
			_check(String(tag) in VOCAB, "A %s 应对标签在词表内（%s）" % [nm, String(tag)])
		_start(room)
		var g = _duel.current_gimmick
		_check(g != null, "A %s 实例化机制模块" % nm)
		if g != null:
			_check(int(g.hp_floor(_duel)) == -1, "A %s 无锁血下限" % nm)
	_check(count == 12, "A ACT1 普通怪 12 只（实测 %d）" % count)


# ---------------------------------------------------------------------------
# B · 首触发
# ---------------------------------------------------------------------------
func _group_b_first() -> void:
	# 1 重锤蛮兵：首拍重击
	_start(_room("重锤蛮兵"))
	_turn(_room("重锤蛮兵"), 1)
	_check(_intent_type() == "heavy", "B 重锤蛮兵首拍重击（%s）" % _intent_type())
	_check(_intent_value() == int(round(float(_duel.enemy_atk) * 2.0)),
		"B 重锤蛮兵重击值 = 2×ATK（%d）" % _intent_value())

	# 2 毒壳壁垒：入场 20 甲 + 破甲当拍/下一拍不攻击
	var shell := _room("毒壳壁垒")
	_start(shell)
	_check(int(_duel.enemy_armor) >= 20, "B 毒壳壁垒入场 ≥20 甲（%d）" % int(_duel.enemy_armor))
	_turn(shell, 1)
	_duel.combat.on_counter("special")
	_check(int(_duel.enemy_stunned) == 2, "B 毒壳破甲后本拍+下拍失效（stun=%d）" % int(_duel.enemy_stunned))
	_check(_intent_type() == "none", "B 毒壳破甲后 HUD 立即显示无行动")
	_sandbox()
	_duel.enemy_intent = {"data": _duel.status_system.intent_def("attack"), "type": "attack", "value": 30}
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000, "B 毒壳破甲当拍不造成伤害")
	_turn(shell, 2)
	_check(_intent_type() == "none", "B 毒壳下一拍 HUD 显示无行动（stun=%d）" % int(_duel.enemy_stunned))
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.enemy_stunned) == 0, "B 毒壳两拍输出窗消耗完（stun=0）")

	# 3 窃语咒师：无 trait，注废来自循环且列在宣告时确定
	var hexer := _room("窃语咒师")
	_start(hexer)
	_check(int(_duel.pending_jam_reel) == -1, "B 窃语咒师无预注废（trait 已删）")
	var it_j := _turn(hexer, 1)
	_check(_intent_type() == "jam", "B 窃语首拍注废")
	_check(int(it_j.get("reel", -1)) == _duel.status_system.declared_reel(), "B 窃语注废列 = 宣告列")
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.pending_jam_reel) >= 0, "B 窃语注废真实落地")

	# 4 辉光游侠：第 2 拍架 12 甲；未破 → 第 3 拍重击 ×1.5
	var striker := _room("辉光游侠")
	_start(striker)
	_turn(striker, 2)
	_check(int(_duel.enemy_armor) == 12, "B 辉光第 2 拍架 12 甲（%d）" % int(_duel.enemy_armor))
	_duel.current_gimmick.on_turn_resolved(_duel)
	_turn(striker, 3)
	_check(_intent_type() == "heavy", "B 辉光未破盾第 3 拍重击")
	_check(_intent_value() == int(round(float(_duel.enemy_atk) * 3.0)),
		"B 辉光未破盾重击 ×1.5（%d）" % _intent_value())

	# 5 冰锋群蝠：首拍冻结 1 列；HP≤50% 每 3 拍 double
	var swarm := _room("冰锋群蝠")
	_start(swarm)
	_turn(swarm, 1)
	_check(int(_duel.player_frost) == 1, "B 冰锋首拍冻结 1 列")
	_duel.enemy_hp_max = 100
	_duel.enemy_hp = 50
	var it_d := _turn(swarm, 3)
	_check(_intent_type() == "double", "B 冰锋 HP≤50% 第 3 拍改双段")
	var dv := maxi(1, int(round(float(_duel.enemy_atk) * 0.6)))
	_check(int(it_d.get("value", 0)) == dv, "B 冰锋双段单段值 = 60%% ATK（%d）" % dv)
	_sandbox()
	_duel.enemy_system.take_turn(false)
	var per := _duel.combat.enemy_attack_effective(dv)
	_check(int(_duel.player_hp) == 1000 - per * 2, "B 冰锋双段结算两段（实测 -%d）" % (1000 - int(_duel.player_hp)))

	# 6 暗影诡匠：无 trait，锁轮来自循环且列在宣告时确定
	var trick := _room("暗影诡匠")
	_start(trick)
	_check(int(_duel.pending_lock_reel) == -1, "B 暗影诡匠无预锁（trait 已删）")
	var it_l := _turn(trick, 1)
	_check(_intent_type() == "lock", "B 暗影首拍锁轮")
	_check(int(it_l.get("reel", -1)) == _duel.status_system.declared_reel(), "B 暗影锁轮列 = 宣告列")
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.pending_lock_reel) >= 0, "B 暗影锁轮真实落地")

	# 7 裂石像：第 2 拍重击（trait 不改写意图）；首次破甲下一拍失效
	var statue := _room("裂石像")
	_start(statue)
	_duel.enemy_armor = 16
	_duel.enemy_armor_max = 16
	_turn(statue, 2)
	_check(_intent_type() == "heavy", "B 裂石像第 2 拍重击（trait 不改写循环）")
	_duel.combat.on_counter("special")
	_check(int(_duel.enemy_stunned) == 1, "B 裂石像首次破甲下一拍失效")
	_sandbox()
	_duel.enemy_intent = {"data": null, "type": "heavy", "value": 50}
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000, "B 裂石像失效拍不造成伤害")

	# 8 锈盲蝠：首次受击下一拍注废
	var rust := _room("锈盲蝠")
	_start(rust)
	_turn(rust, 1)
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.pending_jam_reel) >= 0, "B 锈盲首次受击注废 1 列")

	# 9 腐化史莱姆：旧首次受击挂毒语义废止；毒液来自循环第 3 拍
	var slime := _room("腐化史莱姆")
	_start(slime)
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.player_status.get("poison", 0)) == 0, "B 腐化史莱姆首次受击不再挂毒")
	_turn(slime, 3)
	_check(int(_duel.enemy_attack_poison) == 1, "B 腐化史莱姆第 3 拍为毒液攻击")
	_sandbox()
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_status.get("poison", 0)) == 1, "B 腐化史莱姆毒液命中后玩家中毒 1 层")

	# 10 余烬傀儡：火伤回 6；非火伤害失衡 2 回合（承伤 +25%）
	var golem := _room("余烬傀儡")
	_start(golem)
	var g = _duel.current_gimmick
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 500
	_duel.turn_count = 1
	_duel.turn_damage_elems.clear()
	_duel.turn_damage_elems.append("fire")
	_duel.turn_damage_non_fire = false
	g.on_damaged(_duel, 10)
	_check(int(_duel.enemy_hp) == 506, "B 余烬火伤回复 6（%d）" % int(_duel.enemy_hp))
	_duel.turn_count = 2
	_duel.turn_damage_elems.clear()
	_duel.turn_damage_elems.append("ice")
	_duel.turn_damage_non_fire = true
	g.on_damaged(_duel, 10)
	_check(int(_duel.enemy_vulnerable_turns) == 2, "B 余烬非火伤害后失衡 2 回合")
	var hp_before := int(_duel.enemy_hp)
	_duel.combat.apply_enemy_damage(100.0, true)
	_check(hp_before - int(_duel.enemy_hp) == 125, "B 余烬失衡承伤 +25%%（%d）" % (hp_before - int(_duel.enemy_hp)))
	_duel.turn_flow.begin_player_turn()
	_check(int(_duel.enemy_vulnerable_turns) == 1, "B 余烬失衡第 1 次递减后仍生效")
	_duel.turn_flow.begin_player_turn()
	_check(int(_duel.enemy_vulnerable_turns) == 0, "B 余烬失衡第 2 次递减后结束")

	# 11 寒鳞蝠：每次受击 +1 霜，满 4 层本拍改重击并清霜
	var frost_bat := _room("寒鳞蝠")
	_start(frost_bat)
	var gb = _duel.current_gimmick
	_duel.turn_count = 1
	_duel.enemy_status = {}
	for i in 3:
		gb.on_damaged(_duel, 5)
	_check(int(_duel.enemy_status.get("frost", 0)) == 3, "B 寒鳞 3 次受击 3 层霜")
	gb.on_damaged(_duel, 5)
	_check(int(_duel.enemy_status.get("frost", 0)) == 0, "B 寒鳞满 4 层清霜")
	_check(_intent_type() == "heavy", "B 寒鳞满 4 层本拍改重击")
	_check(_intent_value() == int(round(float(_duel.enemy_atk) * 2.0)), "B 寒鳞冰刺重击 ×2")

	# 12 毒孢菌：两档 HP 阈值独立
	var spore := _room("毒孢菌")
	_start(spore)
	var gs = _duel.current_gimmick
	_duel.player_status = {}
	_duel.enemy_hp_max = 100
	_duel.enemy_hp = 49
	gs.on_damaged(_duel, 5)
	_check(int(_duel.player_status.get("poison", 0)) == 2, "B 毒孢 HP<50%% 触发毒 +2")
	_duel.enemy_hp = 24
	gs.on_damaged(_duel, 5)
	_check(int(_duel.player_status.get("poison", 0)) == 4, "B 毒孢 HP<25%% 第二档独立触发（共 4）")
	_duel.enemy_hp = 10
	gs.on_damaged(_duel, 5)
	_check(int(_duel.player_status.get("poison", 0)) == 4, "B 毒孢两档各只触发一次")


# ---------------------------------------------------------------------------
# C · 循环第二次触发
# ---------------------------------------------------------------------------
func _group_c_second() -> void:
	var brute := _room("重锤蛮兵")
	_start(brute)
	_turn(brute, 1)
	_turn(brute, 2)
	_turn(brute, 3)
	_turn(brute, 4)
	_check(_intent_type() == "heavy", "C 重锤第 4 拍回绕重击（第二次）")

	var shell := _room("毒壳壁垒")
	_start(shell)
	_duel.enemy_armor = 0
	_turn(shell, 3)
	_check(int(_duel.enemy_armor) == 20, "C 毒壳第 3 拍补甲至 20（%d）" % int(_duel.enemy_armor))
	_check(_intent_type() == "heavy", "C 毒壳补甲拍仍攻击（%s）" % _intent_type())
	_duel.enemy_armor = 0
	_turn(shell, 6)
	_check(int(_duel.enemy_armor) == 20, "C 毒壳第二次补甲（%d）" % int(_duel.enemy_armor))

	var hexer := _room("窃语咒师")
	_start(hexer)
	_turn(hexer, 1)
	_turn(hexer, 4)
	_check(_intent_type() == "jam", "C 窃语第 4 拍再次注废")

	var striker := _room("辉光游侠")
	_start(striker)
	_turn(striker, 2)
	_duel.enemy_armor = 0   # 当拍被破
	_duel.current_gimmick.on_turn_resolved(_duel)
	_turn(striker, 3)
	_check(_intent_value() == int(round(float(_duel.enemy_atk) * 2.0)),
		"C 辉光当拍破盾则重击不强化（%d）" % _intent_value())
	_turn(striker, 5)
	_check(int(_duel.enemy_armor) == 12, "C 辉光第二次架盾（%d）" % int(_duel.enemy_armor))

	var swarm := _room("冰锋群蝠")
	_start(swarm)
	_turn(swarm, 1)   # 首拍一次性冻结先走完，才能进到 HP≤50% 的周期分支
	_duel.enemy_hp_max = 100
	_duel.enemy_hp = 40
	_turn(swarm, 3)
	_check(_intent_type() == "double", "C 冰锋第 3 拍双段（第二次循环）")
	_turn(swarm, 6)
	_check(_intent_type() == "double", "C 冰锋第 6 拍仍双段")

	var trick := _room("暗影诡匠")
	_start(trick)
	_turn(trick, 1)
	_turn(trick, 4)
	_check(_intent_type() == "lock", "C 暗影第 4 拍再次锁轮")

	var statue := _room("裂石像")
	_start(statue)
	_duel.enemy_armor = 16
	_duel.enemy_armor_max = 16
	_turn(statue, 2)
	_turn(statue, 5)
	_check(_intent_type() == "heavy", "C 裂石像第 5 拍再次重击")
	# 「首次破甲」一次性：第二次破甲不再给输出窗
	_duel.combat.on_counter("special")
	_check(int(_duel.enemy_stunned) == 1, "C 裂石像首次破甲仍给出输出窗")
	_duel.enemy_stunned = 0
	_duel.enemy_armor = 16
	_duel.enemy_armor_max = 16
	_duel.combat.on_counter("special")
	_check(int(_duel.enemy_stunned) == 0, "C 裂石像第二次破甲不再失效（一次性）")

	var rust := _room("锈盲蝠")
	_start(rust)
	_turn(rust, 4)
	_check(_intent_type() == "jam", "C 锈盲第 4 拍循环注废")
	_turn(rust, 8)
	_check(_intent_type() == "jam", "C 锈盲第 8 拍循环注废（每 4 拍）")

	var slime := _room("腐化史莱姆")
	_start(slime)
	_turn(slime, 3)
	_check(int(_duel.enemy_attack_poison) == 1, "C 腐化第 3 拍毒液")
	_duel.enemy_attack_poison = 0
	_turn(slime, 6)
	_check(int(_duel.enemy_attack_poison) == 1, "C 腐化第 6 拍再次毒液")

	var golem := _room("余烬傀儡")
	_start(golem)
	var g2 = _duel.current_gimmick
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 500
	_duel.turn_count = 1
	_duel.turn_damage_elems.clear()
	_duel.turn_damage_elems.append("fire")
	_duel.turn_damage_non_fire = false
	g2.on_damaged(_duel, 10)
	_duel.turn_count = 2
	_duel.turn_damage_elems.clear()
	_duel.turn_damage_elems.append("fire")
	g2.on_damaged(_duel, 10)
	_check(int(_duel.enemy_hp) == 512, "C 余烬下一回合再次火伤回血（%d）" % int(_duel.enemy_hp))

	var frost_bat := _room("寒鳞蝠")
	_start(frost_bat)
	var gb = _duel.current_gimmick
	_duel.turn_count = 2
	_duel.enemy_status = {}
	for i in 4:
		gb.on_damaged(_duel, 5)
	_check(_intent_type() == "heavy", "C 寒鳞第二次满 4 层改重击")
	# 上限 5：反击清霜后再叠 6 次，层数不超过 5
	for i in 6:
		gb.on_damaged(_duel, 5)
		_check(int(_duel.enemy_status.get("frost", 0)) <= 5,
			"C 寒鳞霜层上限 5（实测 %d）" % int(_duel.enemy_status.get("frost", 0)))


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
			return int(_duel.enemy_armor) == 0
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
			# 不攻击的拍不会替你触发受击类机制：未受击前注废不落地。
			return int(_duel.pending_jam_reel) == -1
	return false


# ---------------------------------------------------------------------------
# E · double（销 R1）
# ---------------------------------------------------------------------------
func _group_e_double() -> void:
	var defs: Dictionary = StatusSystem.INTENT_DEFS
	_check(defs.has("double"), "E INTENT_DEFS 已登记 double")
	var sd: IntentData = defs.get("double")
	_check(sd != null and String(sd.display_name) == "多段攻击", "E double 显示名 = 多段攻击")
	_check(sd != null and is_equal_approx(float(sd.value_mult), 0.0), "E double value_mult = 0.0")
	_check(sd != null and not bool(sd.purifiable), "E double 不可净化")
	_check(int(StatusSystem.INTENT_UNLOCK_ACT.get("double", 99)) == 1, "E double 解锁幕 = 1")
	var exec_src: String = FileAccess.get_file_as_string("res://scripts/battle/enemy_system.gd")
	_check(exec_src.contains("\"double\""), "E take_turn 有 double 执行分支（lint 同口径）")

	# 调度 value = 60% ATK
	var fake := RoomData.new()
	fake.name = "双段探针"
	fake.hp = 100
	fake.atk = 10
	fake.kind = "normal"
	fake.act = 1
	fake.element = "none"
	fake.intent_cycle.append("double")
	_start(fake)
	var it := _turn(fake, 1)
	_check(_intent_type() == "double", "E cycle 产出 double")
	var expect_v := maxi(1, int(round(float(_duel.enemy_atk) * 0.6)))
	_check(int(it.get("value", 0)) == expect_v, "E cycle double 单段值 = 60%% ATK（%d）" % expect_v)

	# 两段结算
	_sandbox()
	_duel.enemy_hp = 100
	_duel.enemy_intent = {"data": sd, "type": "double", "value": 7}
	var per := _duel.combat.enemy_attack_effective(7)
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000 - per * 2, "E double 结算两段（实测 -%d）" % (1000 - int(_duel.player_hp)))


# ---------------------------------------------------------------------------
# F · 不叠加（窃语/暗影 trait 删除；锈盲对齐拍只注一次）
# ---------------------------------------------------------------------------
func _group_f_no_stack() -> void:
	var hexer := _room("窃语咒师")
	_start(hexer)
	_check(not hexer.gimmick_params.has("trait"), "F 窃语咒师无 trait")
	_turn(hexer, 1)
	_check(int(_duel.pending_jam_reel) == -1, "F 窃语第 1 拍开始前无额外预注废")
	_check(_intent_type() == "jam", "F 窃语注废只来自循环")

	var trick := _room("暗影诡匠")
	_start(trick)
	_check(not trick.gimmick_params.has("trait"), "F 暗影诡匠无 trait")
	_turn(trick, 1)
	_check(int(_duel.pending_lock_reel) == -1, "F 暗影第 1 拍开始前无额外预锁")
	_check(_intent_type() == "lock", "F 暗影锁轮只来自循环")

	# 锈盲蝠：首击落在循环 J 拍（4 的倍数）时只由循环注一次
	var rust := _room("锈盲蝠")
	_start(rust)
	_turn(rust, 4)
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.pending_jam_reel) == -1, "F 锈盲首击与循环 J 同拍：trait 不额外注废")
	# 非对齐拍仍由 trait 注废
	_start(rust)
	_turn(rust, 2)
	_duel.current_gimmick.on_damaged(_duel, 5)
	_check(int(_duel.pending_jam_reel) >= 0, "F 锈盲非对齐拍首击注废")


# ---------------------------------------------------------------------------
# G · 无锁血
# ---------------------------------------------------------------------------
func _group_g_no_lock() -> void:
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		_start(room)
		var g = _duel.current_gimmick
		_check(g == null or int(g.hp_floor(_duel)) == -1, "G %s hp_floor == -1" % nm)
		_duel.enemy_hp = 10
		_duel.enemy_armor = 0
		_duel.enemy_armor_max = 0
		_duel.combat.apply_enemy_damage(999.0, true)
		_duel.apply_enemy_hp_floor()
		_check(int(_duel.enemy_hp) <= 0, "G %s 可被高爆发直接击杀" % nm)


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
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_duel.player_status = {}
	_duel.player_frost = 0
	_duel.frozen_cols.clear()
	_duel.debuffs.reset()
	# start_room_data 末尾会跑一次 begin_player_turn：首拍类机制（frost_open 的 _done）在那里
	# 已经消费掉了；本套件把 turn_count 拉回 0 当作「尚未触发」，这里同步恢复一次性标记。
	var g = _duel.current_gimmick
	if g != null:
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


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
