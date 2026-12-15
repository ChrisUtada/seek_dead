extends Node

# ============================================================================
# 普通怪早期特性 · headless 回归（Step 4 建立；Step 2 ACT1；Step 3 ACT2/ACT3）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/normal_trait_test.tscn
#
# 覆盖：
# ① 36 只普通怪（ACT1/2/3 各 12）各挂且只挂 1 个早期特性（normal_trait_gimmick）；
# ② 特性在「入场 / 首次转轮前 / 首次受击 / 首次破甲 / 周期 / HP 阈值」就能看到；
# ③ 每只怪效果真实结算（重击 / 双段 / 穿透 / 补甲 / 缠绕 / 易伤 / 灼烧 / 吸能 / 回声…）；
# ④ 不加锁血 / 强制复活 / 阶段变化：hp_floor = -1，高爆发仍可直接击杀；
# ⑤ 每只怪 mechanic_summary 非空；36 个 trait 无重复。
# ============================================================================

const EXPECTED := {
	# —— ACT1（W6：重锤/窃语/暗影改为纯循环承载，无 trait）——
	"重锤蛮兵": ["", 1],
	"毒壳壁垒": ["shell", 1],
	"窃语咒师": ["", 1],
	"辉光游侠": ["ward_cycle", 1],
	"冰锋群蝠": ["frost_open", 1],
	"暗影诡匠": ["", 1],
	"腐化史莱姆": ["venom_cycle", 1],
	"裂石像": ["break_skip", 1],
	"余烬傀儡": ["ember_heal", 1],
	"寒鳞蝠": ["frost_hit", 1],
	"锈盲蝠": ["rust_jam", 1],
	"毒孢菌": ["spore", 1],
	# —— ACT2（W7：暮色/炎锋/迷魂改为纯循环承载，无 trait；其余 9 只机制周期化）——
	"暮色蛮兵": ["", 2],
	"铁臂蛮兵": ["iron_stomach", 2],
	"圣壳壁垒": ["armor_regen", 2],
	"石壳壁垒": ["break_heavy", 2],
	"毒雾术士": ["first_hit_poison", 2],
	"暗行游侠": ["blind_cycle", 2],
	"炎锋群蝠": ["", 2],
	"迷面诡匠": ["mirror_cycle", 2],
	"迷魂灯笼": ["", 2],
	"亵渎书吏": ["backlash_triple", 2],
	"暗影信徒": ["sacrifice_heavy", 2],
	"虚空低语者": ["echo_half", 2],
	# —— ACT3（W8：机制周期化；裂界游魂改为同调宣告，辉铁改为自弱首拍）——
	"辉铁蛮兵": ["weak_self", 3],
	"深渊蛮兵": ["heavy_pause", 3],
	"熔壳壁垒": ["burn_on_hit", 3],
	"黑曜壁垒": ["armor_periodic", 3],
	"霜语术士": ["frost_two_cycle", 3],
	"圣辉游侠": ["pierce_heavy", 3],
	"毒针群蝠": ["double_poison", 3],
	"深渊诡匠": ["drain_cycle", 3],
	"湮灭使徒": ["big_heavy_self", 3],
	"坍缩星核": ["vulnerable_phase", 3],
	"裂界游魂": ["attune_value", 3],
	"虚空回响": ["echo_full", 3],
}

var _checks := 0
var _fails := 0


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	var duel: DuelController = await _boot()
	if duel == null:
		print("RESULT FAIL (boot)")
		get_tree().quit(2)
		return

	_check(EXPECTED.size() == 36, "样本表覆盖 ACT1/ACT2/ACT3 全部 36 只普通怪")
	var seen_traits := {}
	var trait_count := 0
	for tid in EXPECTED.values():
		if String(tid[0]) == "":
			continue
		trait_count += 1
		seen_traits[tid[0]] = true
	_check(seen_traits.size() == trait_count, "非空 trait 互不重复（每只怪一个特性，共 %d 个）" % trait_count)
	_check(trait_count == 30, "30 只怪挂 trait；ACT1 3 只 + ACT2 3 只由循环承载（实测 %d）" % trait_count)

	var per_act := {1: 0, 2: 0, 3: 0}
	for r in duel.ALL_ROOMS:
		if String(r.kind) == "normal":
			var a := int(r.act)
			per_act[a] = int(per_act.get(a, 0)) + 1
	for a in [1, 2, 3]:
		_check(int(per_act[a]) == 12, "房间池中 ACT%d 普通怪 = 12（实测 %d）" % [a, int(per_act[a])])

	for monster in EXPECTED:
		var trait_id := String(EXPECTED[monster][0])
		var act := int(EXPECTED[monster][1])
		var r := _room_by_name(duel, monster)
		_check(r != null, "找到普通怪 %s" % monster)
		if r == null:
			continue
		_check(String(r.kind) == "normal" and int(r.act) == act, "%s 是 ACT%d 普通怪" % [monster, act])
		_check(String(r.gimmick_params.get("trait", "")) == trait_id, "%s 只配置 trait=%s" % [monster, trait_id])
		_check(not r.gimmick_params.has("triggers"),
			"%s 没有叠加多机制（params=%d）" % [monster, r.gimmick_params.size()])
		_check(String(r.mechanic_summary) != "", "%s 有可见机制摘要" % monster)
		_start_room(duel, r)
		var g = duel.current_gimmick
		_check(g != null, "%s 实例化特性" % monster)
		if g == null:
			continue
		_check(g.get_script().resource_path.get_file() == "normal_trait_gimmick.gd",
			"%s 使用普通特性脚本" % monster)
		_check(int(g.hp_floor(duel)) == -1, "%s 无锁血下限" % monster)
		_check(not bool(g.recovery_window(duel)), "%s 不是精英式恢复窗口" % monster)
		_behavior(duel, g, monster, trait_id)

	print("---")
	print("PASSED %d / FAILED %d" % [_checks - _fails, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _behavior(duel: DuelController, g, monster: String, trait_id: String) -> void:
	match trait_id:
		"shell":
			_check(int(duel.enemy_armor) >= 24, "毒壳壁垒入场 ≥24 护甲")
			duel.turn_count = 3
			duel.enemy_armor = 0
			g.on_turn_begin(duel)
			_check(int(duel.enemy_armor) == 24, "毒壳壁垒第 3 拍补甲至 24")
			duel.enemy_armor = 24
			duel.enemy_armor_max = maxi(int(duel.enemy_armor_max), 24)
			duel.combat.on_counter("special")
			_check(int(duel.enemy_armor) == 0 and int(duel.enemy_stunned) == 1,
				"毒壳破甲后只跳过下一次攻击（输出窗 1 拍）")
		"frost_open":
			_check(int(duel.player_frost) == 1, "冰锋群蝠首回合冻结 1 列（转轮前可见）")
			duel.turn_flow.begin_player_turn()
			_check(int(duel.player_frost) == 0, "冻结次回合自消，不形成永久封锁")
			duel.enemy_hp_max = 100
			duel.enemy_hp = 50
			duel.turn_count = 3
			duel.enemy_intent = {"data": duel.status_system.intent_def("attack"), "type": "attack", "value": int(duel.enemy_atk)}
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "double", "HP≤50% 后每 3 拍改双段")
		"ward_cycle":
			duel.enemy_armor = 0
			duel.enemy_armor_max = 0
			duel.turn_count = 2
			g.on_turn_begin(duel)
			_check(int(duel.enemy_armor) == 16, "辉光游侠第 2 拍架 16 甲")
			g.on_turn_resolved(duel)
			duel.turn_count = 3
			duel.enemy_intent = {"data": duel.status_system.intent_def("attack"), "type": "attack", "value": int(duel.enemy_atk)}
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy"
				and int(duel.enemy_intent.get("value", 0)) == int(round(float(duel.enemy_atk) * 3.0)),
				"辉光未破盾第 3 拍重击 ×1.5")
		"rust_jam":
			g.on_damaged(duel, 5)
			var rc := int(duel.pending_jam_reel)
			_check(rc >= 0 and rc < 3, "锈盲蝠首次受击后注废一列（第 %d 列）" % (rc + 1))
			duel.pending_jam_reel = -1
			g.on_damaged(duel, 5)
			_check(int(duel.pending_jam_reel) == -1, "注废只触发一次")
		"venom_cycle":
			duel.turn_count = 3
			duel.enemy_attack_poison = 0
			g.on_turn_begin(duel)
			_check(int(duel.enemy_attack_poison) == 1, "腐化史莱姆第 3 拍为毒液攻击（毒 +1）")
		"break_skip":
			duel.enemy_armor = 20
			duel.enemy_armor_max = 20
			duel.combat.on_counter("special")
			_check(int(duel.enemy_armor) == 0, "裂石像被破甲（护甲清零）")
			_check(int(duel.enemy_stunned) == 1, "破甲后下一次行动失效")
			duel.enemy_intent = {"data": null, "type": "heavy", "value": 50}
			duel.player_hp = 1000
			duel.player_hp_max = 1000
			duel.player_shield = 0
			duel.enemy_system.take_turn()
			_check(int(duel.player_hp) == 1000, "失效行动不造成伤害（输出窗口）")
			_check(int(duel.enemy_stunned) == 0, "行动失效只消耗一次")
			duel.combat.on_counter("special")
			_check(int(duel.enemy_stunned) == 0, "重复破甲不叠加行动失效")
		"ember_heal":
			duel.enemy_hp_max = 100
			duel.enemy_hp = 50
			duel.turn_damage_elems.clear()
			duel.turn_damage_elems.append("fire")
			g.on_damaged(duel, 10)
			_check(int(duel.enemy_hp) == 58, "余烬傀儡受火伤回复 8 HP（实测 %d）" % int(duel.enemy_hp))
			g.on_damaged(duel, 10)
			_check(int(duel.enemy_hp) == 58, "每回合只回一次")
			duel.turn_count += 1
			duel.turn_damage_elems.clear()
			duel.turn_damage_elems.append("ice")
			g.on_damaged(duel, 10)
			_check(int(duel.enemy_hp) == 58, "非火系伤害不触发回复")
		"frost_hit":
			duel.enemy_status = {}
			g.on_damaged(duel, 5)
			g.on_damaged(duel, 5)
			_check(int(duel.enemy_status.get("frost", 0)) == 2, "寒鳞蝠每次受击获得 1 层霜（共 2 层）")
			duel.player_hp = 1000
			duel.player_hp_max = 1000
			duel.player_shield = 0
			duel.combat.enemy_deal_damage(100)
			_check(int(duel.player_hp) == 940, "2 层霜使下一次攻击 -40%%（实测 -%d）" % (1000 - int(duel.player_hp)))
		"spore":
			duel.player_status = {}
			duel.enemy_hp_max = 100
			duel.enemy_hp = 60
			g.on_damaged(duel, 5)
			_check(int(duel.player_status.get("poison", 0)) == 0, "毒孢菌 HP > 50% 时不触发")
			duel.enemy_hp = 40
			g.on_damaged(duel, 5)
			_check(int(duel.player_status.get("poison", 0)) == 2, "HP 首次低于 50% 时中毒 2 层")
			duel.enemy_hp = 30
			g.on_damaged(duel, 5)
			_check(int(duel.player_status.get("poison", 0)) == 2, "毒孢只触发一次")
		# —— ACT2（W7 2026-12-07：周期化）——
		"iron_stomach":
			duel.turn_count = 1
			duel.enemy_intent = {"data": duel.status_system.intent_def("attack"), "type": "attack", "value": int(duel.enemy_atk)}
			g.on_damaged(duel, 5)
			_check(int(g._iron_stacks) == 1, "铁臂蛮兵首次受击 +1 层（%d/2）" % int(g._iron_stacks))
			g.on_damaged(duel, 5)
			_check(int(g._iron_stacks) == 1, "同回合多次受击只 +1 层")
			_check(String(duel.enemy_intent.get("type", "")) == "attack", "满层前不抢本拍")
			duel.turn_count = 2
			g.on_damaged(duel, 5)
			_check(bool(g._iron_pending), "满 2 层挂待发（下一拍重击）")
			duel.enemy_intent = {"data": duel.status_system.intent_def("attack"), "type": "attack", "value": int(duel.enemy_atk)}
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy" and int(g._iron_stacks) == 0,
				"下一拍转为重击并清层")
		"armor_regen":
			_check(int(duel.enemy_armor) >= 24, "圣壳壁垒入场 ≥24 甲（%d）" % int(duel.enemy_armor))
			_set_turn(duel, 1)
			duel.enemy_armor = 10
			duel.enemy_armor_max = 10
			g.on_armor_break(duel)
			_set_turn(duel, 2)
			g.on_turn_begin(duel)
			_check(int(duel.enemy_armor) == 10, "破甲当拍不立即补甲")
			_set_turn(duel, 3)
			g.on_turn_begin(duel)
			_check(int(duel.enemy_armor) == 24, "2 拍后补回 14 甲（实测 %d）" % int(duel.enemy_armor))
			# 可循环：第二次破甲再次排期
			duel.enemy_armor = 10
			duel.enemy_armor_max = 10
			g.on_armor_break(duel)
			_set_turn(duel, 5)
			g.on_turn_begin(duel)
			_check(int(duel.enemy_armor) == 24, "第二次破甲仍补回 14 甲（循环，实测 %d）" % int(duel.enemy_armor))
		"break_heavy":
			duel.enemy_armor = 0
			duel.enemy_armor_max = 0
			duel.enemy_intent = {"data": duel.status_system.intent_def("attack"), "type": "attack", "value": int(duel.enemy_atk)}
			g.on_armor_break(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy", "石壳壁垒破壳本拍改为重击")
			_check(int(duel.enemy_armor) == 10, "破壳后补回 10 甲（现 %d）" % int(duel.enemy_armor))
			duel.enemy_armor = 0
			duel.enemy_armor_max = 0
			duel.enemy_intent = {"data": duel.status_system.intent_def("attack"), "type": "attack", "value": int(duel.enemy_atk)}
			g.on_armor_break(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy", "第二次破壳仍重击（周期）")
			_check(int(duel.enemy_armor) == 10, "第二次破壳仍补回 10 甲（现 %d）" % int(duel.enemy_armor))
		"first_hit_poison":
			duel.player_status = {}
			g.on_damaged(duel, 5)
			_check(int(duel.player_status.get("poison", 0)) == 2, "毒雾术士首次受击中毒 2 层")
			g.on_damaged(duel, 5)
			_check(int(duel.player_status.get("poison", 0)) == 2, "首次受击只触发一次")
		"blind_cycle":
			_check(duel.debuffs.has("blind") and duel.debuffs.turns_left("blind") == 2,
				"暗行游侠入场目盲 2 回合")
			_check(duel.debuffs.preview_hidden(), "目盲隐藏后续预览（当前格仍可见）")
			duel.debuffs.reset()
			_set_turn(duel, 4)
			g.on_turn_begin(duel)
			_check(duel.debuffs.has("blind") and duel.debuffs.turns_left("blind") == 1,
				"每 4 拍短目盲 1 回合")
		"mirror_cycle":
			_set_turn(duel, 2)
			duel.player_shield = 20
			duel.enemy_armor = 0
			duel.mirror_dmg_mult = 1.0
			g.on_turn_resolved(duel)
			_check(duel.player_shield == 7 and duel.enemy_armor == 13,
				"迷面诡匠：夺走 65%% 护盾（20→7）转为自身护甲 13（实测盾%d甲%d）"
				% [duel.player_shield, duel.enemy_armor])
			duel.player_shield = 0
			duel.enemy_armor = 0
			duel.mirror_dmg_mult = 1.0
			g.on_turn_resolved(duel)
			_check(is_equal_approx(duel.mirror_dmg_mult, 0.7),
				"迷面夺盾无盾兜底：下回合伤害 ×0.7")
			duel.mirror_dmg_mult = 1.0
		"backlash_triple":
			g.on_special_triple(duel)
			_check(duel.debuffs.has("backlash") and duel.debuffs.turns_left("backlash") == 1,
				"亵渎书吏：三连后反噬 1 回合")
			duel.debuffs.clear_status(duel)
			g.on_special_triple(duel)
			_check(duel.debuffs.has("backlash"), "每次三连都触发反噬（周期，不再一次性）")
			duel.debuffs.clear_status(duel)
		"sacrifice_heavy":
			_set_turn(duel, 2)
			duel.enemy_hp_max = 1000
			duel.enemy_hp = 1000
			g.on_turn_begin(duel)
			_check(int(duel.enemy_hp) == 970, "暗影信徒第 2 拍自损 3%%（实测 -%d）" % (1000 - int(duel.enemy_hp)))
			_check(String(duel.enemy_intent.get("type", "")) == "heavy", "献祭后本次行动为重击")
			_set_turn(duel, 6)
			g.on_turn_begin(duel)
			_check(int(duel.enemy_hp) == 940, "第 6 拍再次自损 3%%（周期，现 %d）" % int(duel.enemy_hp))
		"echo_half":
			duel.last_enemy_intent = {"data": null, "type": "heavy", "value": 100}
			_set_turn(duel, 3)
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy"
				and int(duel.enemy_intent.get("value", 0)) == 65,
				"虚空低语者：以 65%% 数值重复上一拍攻击（实测 %d）" % int(duel.enemy_intent.get("value", 0)))
			duel.last_enemy_intent = {"data": null, "type": "scramble", "value": 100}
			_set_turn(duel, 6)
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "attack",
				"上一拍非攻击时改为普通攻击（不复制干扰）")
		# —— ACT3（W8：周期拍由 intent_cycle 承载，trait 只改本拍数值/附效）——
		"weak_self":
			_set_turn(duel, 1)
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			g.on_turn_begin(duel)
			var wv := maxi(1, int(round(float(duel.enemy_atk) * 0.75)))
			_check(String(duel.enemy_intent.get("type", "")) == "attack"
				and int(duel.enemy_intent.get("value", 0)) == wv, "辉铁第 1 拍自身攻击 ×0.75（%d）" % wv)
			_check(not duel.debuffs.has("weak"), "辉铁不再给玩家挂虚弱（只弱自身首拍）")
			_set_turn(duel, 2)
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy", "辉铁第 2 拍恢复重击循环")
		"heavy_pause":
			_set_turn(duel, 1)
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy", "深渊蛮兵第 1 拍重击（未破甲）")
			g.on_armor_break(duel)
			_set_turn(duel, 3)
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "attack", "破甲后第 3 拍重击延后（本拍普通攻击）")
			_set_turn(duel, 4)
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy", "延后的重击在第 4 拍兑现")
		"burn_on_hit":
			duel.player_status = {}
			duel.enemy_armor = 10
			duel.enemy_armor_max = 10
			_set_turn(duel, 10)
			g.on_damaged(duel, 5)
			_check(int(duel.player_status.get("burn", 0)) == 1, "熔壳壁垒：有甲时首次受击灼烧 +1")
			g.on_damaged(duel, 5)
			_check(int(duel.player_status.get("burn", 0)) == 1, "同一回合只触发一次")
			duel.player_hp = 1000
			duel.player_hp_max = 1000
			duel.player_shield = 0
			_set_turn(duel, 11)
			g.on_turn_begin(duel)
			_check(int(duel.player_hp) == 998, "灼烧回合开始结算 2 点（实测 -%d）" % (1000 - int(duel.player_hp)))
			_check(int(duel.player_status.get("burn", 0)) == 0, "灼烧每回合 -1 层，不会永久挂住")
			duel.enemy_armor = 0
			_set_turn(duel, 12)
			g.on_damaged(duel, 5)
			_check(int(duel.player_status.get("burn", 0)) == 0, "破甲后不再触发灼烧")
		"armor_periodic":
			duel.enemy_armor = 10
			duel.enemy_armor_max = 10
			_set_turn(duel, 5)
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			g.on_turn_begin(duel)
			_check(int(duel.enemy_armor) == 20, "黑曜壁垒每 4 拍第 1 拍补 10 甲（实测 %d）" % int(duel.enemy_armor))
			# 未破甲时重击吃护甲加成：25 甲 → +50%（上限）。
			duel.enemy_armor = 25
			duel.enemy_armor_max = 25
			_set_turn(duel, 2)
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			var hv0 := int(duel.enemy_intent.get("value", 0))
			g.on_turn_begin(duel)
			_check(int(duel.enemy_intent.get("value", 0)) == int(round(float(hv0) * 1.5)),
				"黑曜 25 甲重击 +50%%（%d → %d）" % [hv0, int(duel.enemy_intent.get("value", 0))])
			duel.enemy_armor = 0
			_set_turn(duel, 2)
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			hv0 = int(duel.enemy_intent.get("value", 0))
			g.on_turn_begin(duel)
			_check(int(duel.enemy_intent.get("value", 0)) == hv0, "黑曜无甲重击不强化")
		"frost_two_cycle":
			duel.player_frost = 0
			_set_turn(duel, 3)
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			g.on_turn_begin(duel)
			_check(int(duel.player_frost) == 2, "霜语术士每 3 拍第 3 拍冻结 2 列")
			_set_turn(duel, 4)
			duel.enemy_intent = {"data": duel.status_system.intent_def("attack"), "type": "attack", "value": int(duel.enemy_atk)}
			g.on_turn_begin(duel)
			_check(int(duel.enemy_intent.get("value", 0)) == maxi(1, int(round(float(duel.enemy_atk) * 1.25))),
				"霜语冻结后下一拍直接攻击 ×1.25（%d）" % int(duel.enemy_intent.get("value", 0)))
			duel.player_frost = 0
		"pierce_heavy":
			_set_turn(duel, 3)
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "heavy", "圣辉游侠第 3 拍重击")
			_check(is_equal_approx(float(duel.enemy_attack_pierce_pct), 0.35), "重击附带 35% 穿透护盾")
			duel.player_hp = 1000
			duel.player_hp_max = 1000
			duel.player_shield = 500
			duel.enemy_system.take_turn(false)
			_check(int(duel.player_shield) < 500 and int(duel.player_hp) < 1000, "穿透：护盾与 HP 同时受损")
		"double_poison":
			_set_turn(duel, 3)
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			g.on_turn_begin(duel)
			var pv := int(duel.enemy_intent.get("value", 0))
			_check(String(duel.enemy_intent.get("type", "")) == "double", "毒针群蝠第 3 拍双段意图（%s）" % String(duel.enemy_intent.get("type", "")))
			_check(pv == maxi(1, int(round(float(duel.enemy_atk) * 0.6))), "单段值 = 60%% ATK（%d）" % pv)
			_check(int(duel.enemy_attack_poison) == 1, "两段各附 1 层毒")
			duel.player_status = {}
			duel.player_hp = 1000
			duel.player_hp_max = 1000
			duel.player_shield = 0
			duel.enemy_status = {}
			duel.enemy_system.take_turn(false)
			_check(int(duel.player_status.get("poison", 0)) == 2, "结算后玩家共 2 层毒")
			_check(int(duel.player_hp) == 1000 - pv * 2, "双段共造成 %d 伤害（实测 %d）" % [pv * 2, 1000 - int(duel.player_hp)])
		"drain_cycle":
			duel.charge_points = 5
			_set_turn(duel, 4)
			g.on_turn_begin(duel)
			_check(int(duel.charge_points) == 2, "深渊诡匠每 3 拍第 1 拍吸能 -3（实测 %d）" % int(duel.charge_points))
		"big_heavy_self":
			_set_turn(duel, 3)
			duel.enemy_hp_max = 1000
			duel.enemy_hp = 1000
			duel.player_hp = 1000
			duel.player_hp_max = 1000
			duel.player_shield = 0
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			g.on_turn_begin(duel)
			var hv := int(round(float(duel.enemy_atk) * 2.5))
			_check(String(duel.enemy_intent.get("type", "")) == "heavy"
				and int(duel.enemy_intent.get("value", 0)) == hv, "湮灭使徒 250%% 重击（%d）" % hv)
			_check(int(duel.enemy_self_damage_after) == 30, "重击后自损 3%%（%d）" % int(duel.enemy_self_damage_after))
			duel.enemy_system.take_turn(false)
			_check(int(duel.enemy_hp) == 970, "行动结束后自损落地（剩余 %d）" % int(duel.enemy_hp))
		"vulnerable_phase":
			duel.enemy_vulnerable_turns = 0
			duel.enemy_hp_max = 100
			duel.enemy_hp = 45
			g.on_damaged(duel, 5)
			_check(int(duel.enemy_vulnerable_turns) == 0, "坍缩星核 HP > 40% 时不触发")
			duel.enemy_hp = 39
			g.on_damaged(duel, 5)
			_check(int(duel.enemy_vulnerable_turns) == 2, "HP 首次低于 40%% 时敌人易伤 2 回合")
			_set_turn(duel, 2)
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			var vh0 := int(duel.enemy_intent.get("value", 0))
			g.on_turn_begin(duel)
			_check(int(duel.enemy_intent.get("value", 0)) == int(round(float(vh0) * 1.4)),
				"易伤期间攻击 +40%%（%d → %d）" % [vh0, int(duel.enemy_intent.get("value", 0))])
			duel.enemy_vulnerable_turns = 0
			_set_turn(duel, 3)
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			vh0 = int(duel.enemy_intent.get("value", 0))
			g.on_turn_begin(duel)
			_check(int(duel.enemy_intent.get("value", 0)) == vh0, "易伤结束后不再强化")
		"attune_value":
			_set_turn(duel, 3)
			duel.enemy_intent = duel.intent_director.next_intent(duel.current_room)
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "attune", "裂界游魂第 3 拍宣告同调（%s）" % String(duel.enemy_intent.get("type", "")))
			_check(int(duel.enemy_intent.get("value", 0)) == int(duel.enemy_atk), "同调宣告拍附预告伤害 = ATK（%d）" % int(duel.enemy_intent.get("value", 0)))
			duel.player_hp = 1000
			duel.player_hp_max = 1000
			duel.player_shield = 0
			duel.pending_attune = false
			duel.enemy_system.take_turn(false)
			_check(int(duel.player_hp) == 1000 - int(duel.enemy_atk), "同调宣告拍真实造成一次直接伤害（-%d）" % (1000 - int(duel.player_hp)))
			_check(bool(duel.pending_attune), "同调约束已挂到下一回合")
		"echo_full":
			duel.last_enemy_intent = {"data": null, "type": "attack", "value": 77}
			_set_turn(duel, 4)
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "attack"
				and int(duel.enemy_intent.get("value", 0)) == 77,
				"虚空回响：完整重复上一行动（77）")


func _boot() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel: DuelController = scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel._confirm_loadout()
	await get_tree().process_frame
	return duel


func _start_room(duel: DuelController, r: RoomData) -> void:
	duel.ROOMS.clear()
	duel.ROOMS.append(r)
	duel.start_room_data(r, 0, 0, false)


func _set_turn(duel: DuelController, n: int) -> void:
	duel.turn_count = n


func _room_by_name(duel: DuelController, room_name: String) -> RoomData:
	for r in duel.ALL_ROOMS:
		if String(r.name) == room_name:
			return r
	return null


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
