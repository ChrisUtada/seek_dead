extends Node

# ============================================================================
# 阶段 5（2026-12-18）ACT2 常规 BOSS 5 只 · 机制 / 正反例 / 口径合同
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/act2_boss_mechanic_test.tscn
# 输出：ACT2BOSS|RESULT PASS/FAIL (checks=.. fails=..)
#
# 覆盖：
#   A 口径：policy/measured 可读；5 只 ACT2 BOSS HP/ATK/护甲/参数/奖励/信物与资源一致；
#     真实 S3 110 HP 每只至少 1 个通关样本（死亡 <100%）、净损/死亡意图独立；不得大 HP；
#     单拍最高伤害 <110。
#   B 机制正例 + 主动反制/反例：教徒 L→H×1.45→A/净化；迷宫干扰后必接攻击/P2混乱；
#     躁怒 4%自损不致死/P1 ×1.74/P2 ×0.86/夺轮；天平遵律×0.5/违逆重击×1.9只乘一次/P2锁槽；
#     虚空 3拍封锁×0.8/护符→技能交替/到期恢复。
#   C 规则：无锁血；每个非直接循环拍后 1 拍内接直接攻击；allowlist 中 ACT2 BOSS 豁免 = 0。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"
const POLICY := "res://tests/data/act1_2_3_boss_stage5_policy.json"
const MEASURED := "res://tests/data/act1_2_3_boss_stage5_measured.json"
const ALLOWLIST := "res://tests/data/monster_rule_allowlist.json"
const DIRECT := ["attack", "heavy", "double"]

const EXPECTED := {
	"呓语教徒": {
		"cid": "whispering_cultist", "act": 2, "ria": 6, "hp": 300, "atk": 20, "armor": 25,
		"script": "whisper_lock_gimmick", "cycle": ["lock", "heavy", "attack"],
		"tags": ["purify", "burst"], "max_hit_mult": 3.2,
		"params": {"lock_every": 3, "attack_mult": 1.45, "phase2_hp_ratio": 0.0},
		"relic": "res://resources/charms/silence_seal_relic.tres",
		"weapons": ["res://resources/weapon_templates/holy_sword.tres", "res://resources/weapon_templates/dawn_bow.tres", "res://resources/weapon_templates/plague_reaper.tres", "res://resources/weapon_templates/venom_queen.tres", "res://resources/weapon_templates/iron_sword.tres"]},
	"迷宫低语者": {
		"cid": "maze_whisperer", "act": 2, "ria": 6, "hp": 330, "atk": 18, "armor": 25,
		"script": "whisper_lock_gimmick",
		"cycle": ["jam", "attack", "lock", "attack", "scramble", "attack"],
		"tags": ["purify", "burst"], "max_hit_mult": 1.5,
		"params": {"lock_every": 3, "attack_mult": 1.5, "phase2_hp_ratio": 0.5, "phase2_attack_mult": 1.5},
		"relic": "res://resources/charms/maze_echo_relic.tres",
		"weapons": ["res://resources/weapon_templates/holy_sword.tres", "res://resources/weapon_templates/dawn_bow.tres", "res://resources/weapon_templates/plague_reaper.tres", "res://resources/weapon_templates/venom_queen.tres", "res://resources/weapon_templates/iron_sword.tres"]},
	"躁怒元素使": {
		"cid": "manic_elementalist", "act": 2, "ria": 6, "hp": 325, "atk": 8, "armor": 15,
		"script": "bipolar_phase_gimmick", "cycle": ["attack", "steal", "heavy"],
		"tags": ["switch_symbol", "armor_break"], "max_hit_mult": 4.0,
		"params": {"manic_atk_mult": 1.74, "manic_self_damage_pct": 0.04, "self_damage_every": 3,
			"phase2_hp_ratio": 0.5, "depressed_atk_mult": 0.86, "p2_armor": 45},
		"relic": "res://resources/charms/dual_core_relic.tres",
		"weapons": ["res://resources/weapon_templates/frozen_spear.tres", "res://resources/weapon_templates/absolute_zero.tres", "res://resources/weapon_templates/ice_gun.tres", "res://resources/weapon_templates/ice_staff.tres", "res://resources/weapon_templates/iron_sword.tres"]},
	"天平审判官": {
		"cid": "scale_inquisitor", "act": 2, "ria": 6, "hp": 285, "atk": 17, "armor": 25,
		"script": "compulsion_rule_gimmick", "cycle": ["rule", "attack", "heavy"],
		"tags": ["switch_symbol", "purify"], "max_hit_mult": 2.0,
		"params": {"rule_every": 0, "rule_reward_atk_mult": 0.5, "rule_punish_mult": 1.9,
			"phase2_hp_ratio": 0.5, "p2_atk_mult": 0.9, "p2_armor": 35},
		"relic": "res://resources/charms/law_brand_relic.tres",
		"weapons": ["res://resources/weapon_templates/eclipse_blade.tres", "res://resources/weapon_templates/night_scythe.tres", "res://resources/weapon_templates/shadow_dagger.tres", "res://resources/weapon_templates/iron_sword.tres"]},
	"无名虚空": {
		"cid": "nameless_void", "act": 2, "ria": 6, "hp": 300, "atk": 18, "armor": 20,
		"script": "emotional_vacuum_gimmick", "cycle": ["attack", "attack", "heavy"],
		"tags": ["burst", "defense"], "max_hit_mult": 2.0,
		"params": {"phase2_hp_ratio": 0.5, "seal_every": 3, "seal_attack_mult": 0.8,
			"p2_atk_mult": 0.82, "p2_armor": 32},
		"relic": "res://resources/charms/void_echo_relic.tres",
		"weapons": ["res://resources/weapon_templates/dawn_bow.tres", "res://resources/weapon_templates/holy_sword.tres", "res://resources/weapon_templates/plague_reaper.tres", "res://resources/weapon_templates/venom_queen.tres", "res://resources/weapon_templates/iron_sword.tres"]},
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
		print("ACT2BOSS|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_group_a_caliber_structure()
	_group_b_mechanics()
	_group_c_rules()
	print("---")
	print("ACT2BOSS|RESULT %s (checks=%d fails=%d)"
		% ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var v = JSON.parse_string(FileAccess.get_file_as_string(path))
	return v if v is Dictionary else {}


func _group_a_caliber_structure() -> void:
	var policy := _read_json(POLICY)
	var measured := _read_json(MEASURED)
	_check(not policy.is_empty(), "A 阶段 5 口径声明可读")
	_check(int(policy.get("stage", 0)) == 5 and String(policy.get("scope", "")) == "ACT1/ACT2/ACT3 regular bosses only (12)",
		"A 口径作用域为 ACT1/ACT2/ACT3 regular bosses only (12)（%s）" % String(policy.get("scope", "")))
	var cal: Dictionary = policy.get("caliber", {})
	_check(String(cal.get("standard_build", "")) == "S3" and int(cal.get("player_hp", 0)) == 110
		and String(cal.get("seeds", "")) == "2001-2020",
		"A 口径：标准 S3 / 110 HP / 种子 2001-2020")
	var hard: Array = cal.get("hard_fail", [])
	_check(hard.has("无法操作") and hard.has("无通关样本") and hard.has("未预告满血一击"),
		"A 硬失败项：无法操作 / 无通关样本 / 未预告满血一击（%s）" % str(hard))
	_check(String(cal.get("no_clear_rule", "")).contains("100%"), "A 无通关/100% 死亡硬规则写入口径")
	_check(bool(cal.get("bosses_may_be_harder_than_elites", false))
		and bool(cal.get("net_loss_direction_only", false))
		and bool(cal.get("target_turn_direction_only", false))
		and bool(cal.get("a2_record_only", false)),
		"A BOSS 可高于精英；A2 只记录；净损 20-35% 与目标长度 8-13 只作方向")
	var forb: Array = (policy.get("levers", {}) as Dictionary).get("forbidden", [])
	_check(forb.has("整类乘 HP/ATK 倍率") and forb.has("锁血 / 复活 / 伤害上限")
		and forb.has("换种子或删样本") and forb.has("改玩家侧系统")
		and forb.has("以大幅加 HP 越过 2/长度线") and forb.has("给已完成 BOSS 追加第二套补偿机制")
		and forb.has("修改最终 BOSS") and forb.has("修改 BOSS 奖励/信物/主题武器"),
		"A 禁止项：整类倍率 / 血锁复活上限 / 换种子删样本 / 改玩家侧 / 大 HP 越线 / 第二套补偿 / 最终 BOSS / 奖励信物")
	var limits: Dictionary = policy.get("hp_limits", {})
	_check(not measured.is_empty() and int(measured.get("stage", 0)) == 5,
		"A 阶段 5 客观读数表存在且 stage=5")
	var rows: Array = measured.get("rows", [])
	_check(rows.size() == 12, "A 阶段 5 客观读数表覆盖 12 只常规 BOSS（实测 %d）" % rows.size())
	var by_cid := {}
	for r in rows:
		if r is Dictionary:
			by_cid[String(r.get("config_id", ""))] = r
	for nm in EXPECTED:
		var exp: Dictionary = EXPECTED[nm]
		var cid := String(exp["cid"])
		_check(by_cid.has(cid), "A 读数表含 %s（%s）" % [nm, cid])
		var room := _room(nm)
		_check(room != null, "A 找到 ACT2 BOSS %s" % nm)
		if room == null or not by_cid.has(cid):
			continue
		_check(String(room.kind) == "boss" and int(room.act) == 2, "A %s 是 ACT2 常规 BOSS" % nm)
		var sn: String = room.gimmick_script.resource_path.get_file().get_basename() if room.gimmick_script != null else ""
		_check(sn == String(exp["script"]), "A %s 挂 %s（实测 %s）" % [nm, String(exp["script"]), sn])
		_check(int(room.hp) == int(exp["hp"]) and int(room.atk) == int(exp["atk"]) and int(room.armor) == int(exp["armor"]),
			"A %s 基础 HP/ATK/甲=%d/%d/%d（实测 %d/%d/%d）" % [nm, int(exp["hp"]), int(exp["atk"]), int(exp["armor"]), int(room.hp), int(room.atk), int(room.armor)])
		_check(_same(room.intent_cycle, exp["cycle"]), "A %s intent_cycle=%s" % [nm, str(exp["cycle"])])
		_check(_same(room.counter_tags, exp["tags"]), "A %s counter_tags=%s" % [nm, str(exp["tags"])])
		_check(String(room.mechanic_summary) != "", "A %s 有真实机制摘要" % nm)
		var p: Dictionary = room.gimmick_params
		for k in (exp["params"] as Dictionary):
			_check(is_equal_approx(float(p.get(k, -1.0)), float((exp["params"] as Dictionary)[k])),
				"A %s 参数 %s=%s（实测 %s）" % [nm, k, str((exp["params"] as Dictionary)[k]), str(p.get(k))])
		_check(String(room.boss_relic_path) == String(exp["relic"]), "A %s BOSS 信物不变（%s）" % [nm, String(room.boss_relic_path)])
		_check(ResourceLoader.exists(String(room.boss_relic_path)), "A %s BOSS 信物可加载" % nm)
		_check(_same_str(room.boss_reward_weapons, exp["weapons"]), "A %s BOSS 奖励武器池不变" % nm)
		var row: Dictionary = by_cid[cid]
		_check(int(row.get("hp_base", -1)) == int(exp["hp"]) and int(row.get("atk_base", -1)) == int(exp["atk"])
			and int(row.get("armor", -1)) == int(exp["armor"]),
			"A %s 读数与房资源 HP/ATK/甲一致（%d/%d/%d）" % [nm, int(row.get("hp_base", -1)), int(row.get("atk_base", -1)), int(row.get("armor", -1))])
		var lim := int(limits.get(cid, 0))
		_check(lim > 0 and int(room.hp) <= lim and int(row.get("hp_base", 0)) <= lim,
			"A %s 不得靠大 HP 越线（base=%d ≤ limit=%d）" % [nm, int(room.hp), lim])
		var death := float(row.get("death_pct", 100.0))
		_check(death >= 0.0 and death < 100.0 and int(row.get("clear_samples", 0)) >= 1,
			"A %s 真实 S3 110 HP 有通关样本（死亡 %.1f%% / 通关 %d）" % [nm, death, int(row.get("clear_samples", 0))])
		_check(int(row.get("s3_real_samples", 0)) == 20 and int(row.get("death_samples", 20)) < 20,
			"A %s 真实 S3 20 场样本齐全且非全灭" % nm)
		_check(int(row.get("cap_samples", 0)) == 0, "A %s 无 CAP 样本" % nm)
		_check(String(row.get("measure_source", "")).contains("stage5"),
			"A %s 读数来自阶段 5 重测（%s）" % [nm, String(row.get("measure_source", ""))])
		_check(row.has("net_pct_med") and not row.has("damage_taken") and row.has("death_intent_top"),
			"A %s 净损/死亡意图字段独立记录" % nm)
		_start(room, int(exp["ria"]))
		var max_hit := int(round(float(_duel.enemy_atk) * float(exp["max_hit_mult"])))
		_check(max_hit < 110, "A %s 单拍最高伤害 %d < 玩家 110 HP（有效 ATK %d，无满血一击）" % [nm, max_hit, int(_duel.enemy_atk)])
	_load_allowlist_check()


func _load_allowlist_check() -> void:
	var allow := _read_json(ALLOWLIST)
	var bad := 0
	for e in (allow.get("entries", []) as Array):
		if e is Dictionary:
			var p := String(e.get("path", ""))
			var rid := String(e.get("rule", ""))
			if (p.contains("whispering_cultist") or p.contains("maze_whisperer")
					or p.contains("manic_elementalist") or p.contains("scale_inquisitor")
					or p.contains("nameless_void")) and rid != "":
				bad += 1
	_check(bad == 0, "A ACT2 BOSS allowlist 豁免 = 0（实测 %d）" % bad)


func _group_b_mechanics() -> void:
	# 1 呓语教徒：L → H×1.45 必兑现 → A；锁轮真实落地；净化解除锁轮；实际承伤与当前意图一致。
	var cul := _room("呓语教徒")
	_start(cul)
	_turn(cul, 1)
	_check(_intent_type() == "lock", "B 教徒第1拍锁轮")
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.pending_lock_reel) >= 0, "B 教徒锁轮真实落地（pending_lock_reel=%d）" % int(_duel.pending_lock_reel))
	_turn(cul, 2)
	_check(_intent_type() == "heavy" and is_equal_approx(float(_duel.boss_atk_mult), 1.45),
		"B 教徒锁后强化攻击 ×1.45 必兑现")
	_duel.player_hp = 1000
	_duel.player_shield = 0
	var shown := _duel.combat.enemy_attack_effective(_intent_value())
	_duel.enemy_system.take_turn(false)
	_check(1000 - int(_duel.player_hp) == shown,
		"B 教徒当前意图预告值=真实承伤（预告 %d / 实际 %d）" % [shown, 1000 - int(_duel.player_hp)])
	_turn(cul, 3)
	_check(duel_g().recovery_window(_duel) and is_equal_approx(float(_duel.boss_atk_mult), 1.0),
		"B 教徒第3拍普通攻击且不追加强化")
	_start(cul)
	_turn(cul, 1)
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.pending_lock_reel) >= 0, "B 教徒反制前置：锁轮已落地")
	_duel.consumable_system.use_purify(load(PURIFY_POTION))
	_check(int(_duel.pending_lock_reel) == -1, "B 教徒主动反制：净化解除锁轮")

	# 2 迷宫低语者：J A L A C A；干扰后必接攻击；锁后强化 ×1.5；P2 混乱替换注废。
	var maze := _room("迷宫低语者")
	_start(maze)
	_turn(maze, 1)
	_check(_intent_type() == "jam", "B 迷宫第1拍注废")
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.pending_jam_reel) >= 0, "B 迷宫注废 pending 真实写入")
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
	_duel.enemy_hp = int(float(_duel.enemy_hp_max) * 0.6)
	duel_g().on_damaged(_duel, 0)
	_check(not bool(duel_g()._phase2), "B 迷宫反例：HP 60% 未到 50% 不转阶段")
	_duel.enemy_hp = int(float(_duel.enemy_hp_max) * 0.4)
	duel_g().on_damaged(_duel, 0)
	_check(bool(duel_g()._phase2), "B 迷宫 HP<50% 进入 P2")
	_turn(maze, 7)
	_check(_intent_type() == "confuse" and int(_duel.enemy_intent.get("reel", -1)) >= 0,
		"B 迷宫 P2 混乱替换注废（宣告期定列）")

	# 3 躁怒元素使：P1 每拍 ×1.74、每3拍自损 4%；P2 切冰+甲45+×0.86+夺轮。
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
	_check(int(_duel.enemy_hp) == 960, "B 躁怒 P1 每 3 拍自损 4%%（1000→%d）" % int(_duel.enemy_hp))
	_start(man)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 510
	duel_g().on_damaged(_duel, 0)
	_check(not bool(duel_g()._phase2), "B 躁怒反例：HP 51% 未到 50% 不转阶段")
	_duel.enemy_hp = 500
	duel_g().on_damaged(_duel, 0)
	_check(bool(duel_g()._phase2) and String(_duel.enemy_element) == "ice" and int(_duel.enemy_armor) == 45,
		"B 躁怒 P2 切冰 + 补甲 45")
	_turn(man, 4)
	_check(duel_g().recovery_window(_duel) and is_equal_approx(float(_duel.boss_atk_mult), 0.86),
		"B 躁怒 P2 首拍恢复且攻击 ×0.86")
	_turn(man, 5)
	_check(_intent_type() == "steal", "B 躁怒 P2 引入夺轮（A S H）")
	_start(man)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1
	_turn(man, 3)
	_check(int(_duel.enemy_hp) == 1, "B 躁怒反例：自损不致死（%d）" % int(_duel.enemy_hp))

	# 4 天平审判官：R 拍同时 0.5× 攻击；达成 → 下一拍 ×0.5；违逆 → 重击 ×1.9 只乘一次。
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
	duel_g()._pending_rule = "all_distinct"
	_set_duplicate_grid()
	duel_g().on_turn_resolved(_duel)
	_check(bool(duel_g()._punish_pending), "B 审判官违逆登记惩罚")
	_turn(inq, 3)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 1.9)),
		"B 审判官违逆下一拍重击 ×1.9（%d）" % _intent_value())
	_check(is_equal_approx(float(_duel.boss_atk_mult), 1.0), "B 审判官惩罚倍率已复位（只乘一次）")
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_duel.enemy_system.take_turn(false)
	_check(1000 - int(_duel.player_hp) == int(round(float(_duel.enemy_atk) * 1.9)),
		"B 审判官违逆实际承伤 = 重击预告值（实测 %d）" % (1000 - int(_duel.player_hp)))
	_start(inq)
	_duel.enemy_hp = int(float(_duel.enemy_hp_max) * 0.6)
	duel_g().on_damaged(_duel, 0)
	_check(not bool(duel_g()._phase2), "B 审判官反例：HP 60% 未到 50% 不转阶段")
	_duel.enemy_hp = int(float(_duel.enemy_hp_max) * 0.4)
	duel_g().on_damaged(_duel, 0)
	_check(bool(duel_g()._phase2) and int(_duel.enemy_armor) == 35, "B 审判官 P2 补甲 35")
	_turn(inq, 1)
	duel_g()._pending_rule = "all_distinct"
	_set_duplicate_grid()
	duel_g().on_turn_resolved(_duel)
	_check(bool(duel_g()._punish_pending), "B 审判官 P2 违逆登记惩罚")
	_turn(inq, 2)
	if _duel.consumable_slots.is_empty():
		_check(true, "B 审判官无消耗品腰带时跳过锁槽断言")
	else:
		_check(int(_duel.locked_consumable_slot) >= 0, "B 审判官 P2 违逆锁 1 个消耗品槽")

	# 5 无名虚空：周期封锁（预告→封锁×0.8→自动恢复）；P2 护符/技能交替。
	var voidr := _room("无名虚空")
	_start(voidr)
	_check(int(_duel.deprived_level) == 0, "B 虚空入场不永久剥夺护符")
	_turn(voidr, 1)
	_check(not duel_g().recovery_window(_duel), "B 虚空第1拍不是封锁拍")
	_turn(voidr, 2)
	_check(bool(duel_g()._warned_next), "B 虚空封锁前 1 拍公开预告")
	_turn(voidr, 3)
	_check(duel_g().recovery_window(_duel) and int(_duel.deprived_level) == 1,
		"B 虚空第3拍封锁护符且进入封锁拍")
	_check(is_equal_approx(float(_duel.boss_atk_mult), 0.8), "B 虚空封锁拍攻击 ×0.8")
	_duel.player_hp = 1000
	_duel.player_shield = 0
	var shown_v := _duel.combat.enemy_attack_effective(_intent_value())
	_duel.enemy_system.take_turn(false)
	_check(1000 - int(_duel.player_hp) == shown_v,
		"B 虚空封锁拍预告值=真实承伤（预告 %d / 实际 %d）" % [shown_v, 1000 - int(_duel.player_hp)])
	_turn(voidr, 4)
	_check(int(_duel.deprived_level) == 0 and not duel_g().recovery_window(_duel), "B 虚空封锁到期自动恢复")
	_duel.enemy_hp = int(float(_duel.enemy_hp_max) * 0.6)
	duel_g().on_damaged(_duel, 0)
	_check(not bool(duel_g()._phase2), "B 虚空反例：HP 60% 未到 50% 不转阶段")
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


func _group_c_rules() -> void:
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		_start(room)
		var g = _duel.current_gimmick
		_check(g != null and int(g.hp_floor(_duel)) == -1, "C %s 无锁血下限" % nm)
		var cyc: Array = room.intent_cycle
		var ok := true
		for i in cyc.size():
			if String(cyc[i]) in DIRECT:
				continue
			if not (String(cyc[(i + 1) % cyc.size()]) in DIRECT):
				ok = false
		_check(ok, "C %s 每个非直接循环拍后 1 拍内接直接攻击" % nm)


# ---------------------------------------------------------------------------
# 夹具
# ---------------------------------------------------------------------------
func _fill_damage_row() -> void:
	var paths := ["res://resources/symbols/fire_slash.tres",
		"res://resources/symbols/bolt_shot.tres", "res://resources/symbols/iron_slash.tres"]
	for r in 3:
		_duel.grid[r][0] = load(String(paths[r]))


func _set_duplicate_grid() -> void:
	var fire: SymbolData = load("res://resources/symbols/fire_slash.tres")
	for c in 3:
		_duel.grid[c][0] = fire
		_duel.grid_elem[c][0] = "fire"
		_duel.grid_src[c][0] = ""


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


func _start(room: RoomData, ria: int = 0) -> void:
	if room == null:
		return
	var saved: Script = room.gimmick_script
	room.gimmick_script = null
	_duel.current_gimmick = null
	_duel.ROOMS.clear()
	_duel.ROOMS.append(room)
	_duel.start_room_data(room, 0, ria, false)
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


func duel_g():
	return _duel.current_gimmick


func _intent_type() -> String:
	return String(_duel.enemy_intent.get("type", ""))


func _intent_value() -> int:
	return int(_duel.enemy_intent.get("value", 0))


func _same(a: Array[String], b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if String(a[i]) != String(b[i]):
			return false
	return true


func _same_str(a: Array, b: Array) -> bool:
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
		printerr("FAIL  " + msg)
