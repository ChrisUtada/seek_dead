extends Node

# ============================================================================
# 阶段 4（2026-12-17）ACT3 精英 4 只 · 机制 / 正反例 / 口径合同
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/act3_elite_mechanic_test.tscn
# 输出：ACT3ELITE|RESULT PASS/FAIL (checks=.. fails=..)
#
# 覆盖：
#   A 口径：policy/measured 可读；4 只 ACT3 精英 HP/ATK/护甲与资源一致；真实 S3 110 HP
#     每只至少 1 个通关样本（死亡 <100%）、净损/死亡意图字段独立；不得靠大 HP 过线。
#   B 机制正例 + 主动反制/反例：庄家反噬 1.5% maxHP/换符号结束/收注重击 ×0.8；守关入场 30 甲/
#     ×1.05/破甲取消强化并开恢复窗；领主 20% 自损不致死/虚弱 ×0.5/成长上限 +5%/眩晕打断；
#     终焉目盲普攻→锁列→锁后重击 10% 穿透/净化目盲/眩晕打断重击。
#   C 规则：精英三拍每三拍至少 1 拍完整直接攻击；三列不可同时不可操作；无锁血；
#     allowlist 中 ACT3 精英豁免 = 0。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"
const POLICY := "res://tests/data/act2_3_elite_stage4_policy.json"
const MEASURED := "res://tests/data/act2_3_elite_stage4_measured.json"
const ALLOWLIST := "res://tests/data/monster_rule_allowlist.json"
const DIRECT := ["attack", "heavy", "double"]

const EXPECTED := {
	"终末庄家": {"cid": "a3_elite_trickster_dark", "trait": "zhuang_jia", "hp": 178, "atk": 15,
		"armor": 0, "cycle": ["jam", "attack", "heavy"], "tags": ["switch_symbol", "purify"]},
	"圣盾守关": {"cid": "a3_elite_warden_light", "trait": "sheng_dun", "hp": 190, "atk": 14,
		"armor": 0, "cycle": ["lock", "attack", "heavy"], "tags": ["armor_break", "purify"]},
	"湮灭领主": {"cid": "annihilation_lord", "trait": "yan_mie", "hp": 360, "atk": 10,
		"armor": 0, "cycle": ["heavy", "attack", "attack"], "tags": ["defense", "burst"]},
	"终焉守望": {"cid": "final_watcher", "trait": "zhong_yan", "hp": 285, "atk": 10,
		"armor": 32, "cycle": ["attack", "lock", "heavy"], "tags": ["purify", "defense"]},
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
		print("ACT3ELITE|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_group_a_caliber_structure()
	_group_b_mechanics()
	_group_c_rules()
	print("---")
	print("ACT3ELITE|RESULT %s (checks=%d fails=%d)"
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
	_check(not policy.is_empty(), "A 阶段 4 口径声明可读")
	_check(int(policy.get("stage", 0)) == 4 and String(policy.get("scope", "")) == "ACT2/ACT3 elites only",
		"A 口径作用域为 ACT2/ACT3 elites only（%s）" % String(policy.get("scope", "")))
	var cal: Dictionary = policy.get("caliber", {})
	_check(String(cal.get("standard_build", "")) == "S3" and int(cal.get("player_hp", 0)) == 110
		and String(cal.get("seeds", "")) == "2001-2020",
		"A 口径：标准 S3 / 110 HP / 种子 2001-2020")
	var hard: Array = cal.get("hard_fail", [])
	_check(hard.has("无法操作") and hard.has("无通关样本") and hard.has("未预告满血一击"),
		"A 硬失败项：无法操作 / 无通关样本 / 未预告满血一击（%s）" % str(hard))
	_check(String(cal.get("no_clear_rule", "")).contains("100%"), "A 无通关/100% 死亡硬规则写入口径")
	_check(bool(cal.get("net_loss_direction_only", false)) and bool(cal.get("target_turn_direction_only", false)),
		"A 净损 12-30% 与目标长度 6-9 只作方向")
	var limits: Dictionary = policy.get("hp_limits", {})
	var forb: Array = (policy.get("levers", {}) as Dictionary).get("forbidden", [])
	_check(forb.has("整类乘 HP/ATK 倍率") and forb.has("锁血 / 复活 / 伤害上限")
		and forb.has("换种子或删样本") and forb.has("改玩家侧系统")
		and forb.has("以大幅加 HP 越过 2/长度线"),
		"A 禁止项：整类倍率 / 血锁复活上限 / 换种子删样本 / 改玩家侧 / 大 HP 越线")
	_check(not measured.is_empty() and int(measured.get("stage", 0)) == 4,
		"A 阶段 4 客观读数表存在且 stage=4")
	var rows: Array = measured.get("rows", [])
	_check(rows.size() == 8, "A 阶段 4 客观读数表覆盖 8 只精英（实测 %d）" % rows.size())
	var by_cid := {}
	for r in rows:
		if r is Dictionary:
			by_cid[String(r.get("config_id", ""))] = r
	for nm in EXPECTED:
		var exp: Dictionary = EXPECTED[nm]
		var cid := String(exp["cid"])
		_check(by_cid.has(cid), "A 读数表含 %s（%s）" % [nm, cid])
		var room := _room(nm)
		_check(room != null, "A 找到 ACT3 精英 %s" % nm)
		if room == null or not by_cid.has(cid):
			continue
		_check(String(room.kind) == "elite" and int(room.act) == 3, "A %s 是 ACT3 精英" % nm)
		var bh := int(room.hp) if int(room.hp) > 0 else (int(room.archetype.hp_base) if room.archetype != null else 0)
		var ba := int(room.atk) if int(room.atk) > 0 else (int(room.archetype.atk_base) if room.archetype != null else 0)
		_check(bh == int(exp["hp"]) and ba == int(exp["atk"]) and int(room.armor) == int(exp["armor"]),
			"A %s 基础 HP/ATK/甲=%d/%d/%d（实测 %d/%d/%d）" % [nm, int(exp["hp"]), int(exp["atk"]), int(exp["armor"]), bh, ba, int(room.armor)])
		_check(String(room.gimmick_params.get("trait", "")) == String(exp["trait"]), "A %s trait=%s" % [nm, String(exp["trait"])])
		_check(_same(room.intent_cycle, exp["cycle"]), "A %s intent_cycle=%s" % [nm, str(exp["cycle"])])
		_check(_same(room.counter_tags, exp["tags"]), "A %s counter_tags=%s" % [nm, str(exp["tags"])])
		_check(String(room.mechanic_summary) != "", "A %s 有真实机制摘要" % nm)
		var row: Dictionary = by_cid[cid]
		_check(int(row.get("hp_base", -1)) == bh and int(row.get("atk_base", -1)) == ba,
			"A %s 读数与房资源 HP/ATK 一致（%d/%d）" % [nm, int(row.get("hp_base", -1)), int(row.get("atk_base", -1))])
		var lim := int(limits.get(cid, 0))
		_check(lim > 0 and bh <= lim and int(row.get("hp_base", 0)) <= lim,
			"A %s 不得靠大 HP 越线（base=%d ≤ limit=%d）" % [nm, bh, lim])
		var death := float(row.get("death_pct", 100.0))
		_check(death >= 0.0 and death < 100.0 and int(row.get("clear_samples", 0)) >= 1,
			"A %s 真实 S3 110 HP 有通关样本（死亡 %.1f%% / 通关 %d）" % [nm, death, int(row.get("clear_samples", 0))])
		_check(int(row.get("s3_real_samples", 0)) == 20 and int(row.get("death_samples", 20)) < 20,
			"A %s 真实 S3 20 场样本齐全且非全灭" % nm)
		_check(String(row.get("measure_source", "")).contains("stage4"),
			"A %s 读数来自阶段 4 重测（%s）" % [nm, String(row.get("measure_source", ""))])
		_check(row.has("net_pct_med") and not row.has("damage_taken") and row.has("death_intent_top"),
			"A %s 净损/死亡意图字段独立记录" % nm)
		# 无未预告满血一击：最大单拍重击（含锁后强化/穿透）低于 110 HP。
		_start(room)
		_turn(room, 1)
		var max_hit := int(_duel.enemy_atk) * 2
		if nm == "终末庄家":
			max_hit = int(round(float(_duel.enemy_atk) * 2.0 * 0.8))
		elif nm == "圣盾守关":
			max_hit = int(round(float(_duel.enemy_atk) * 2.0 * 1.05))
		_check(max_hit < 110, "A %s 单拍最高重击 %d < 玩家 110 HP（无满血一击）" % [nm, max_hit])
	_load_allowlist_check()


func _load_allowlist_check() -> void:
	var allow := _read_json(ALLOWLIST)
	var bad := 0
	for e in (allow.get("entries", []) as Array):
		if e is Dictionary:
			var p := String(e.get("path", ""))
			var rid := String(e.get("rule", ""))
			if (p.contains("a2_elite_") or p.contains("abyssal_cantor") or p.contains("blasphemy_priest")
					or p.contains("a3_elite_") or p.contains("annihilation_lord") or p.contains("final_watcher")) \
					and rid != "":
				bad += 1
	_check(bad == 0, "A ACT2/ACT3 精英 allowlist 豁免 = 0（实测 %d）" % bad)


func _group_b_mechanics() -> void:
	# 1 终末庄家：J 注废+反噬 2 回合，代价 1.5% maxHP；换符号结束反噬；收注重击 ×0.8。
	var zhuang := _room("终末庄家")
	_start(zhuang)
	_turn(zhuang, 1)
	_check(int(_duel.pending_jam_reel) >= 0 and _duel.debuffs.has("backlash"),
		"B 庄家正例：J 拍注废 1 列并施加反噬 2 回合")
	_check(is_equal_approx(float(_duel.backlash_hp_pct), 0.015),
		"B 庄家正例：反噬代价为 1.5%% maxHP（%s）" % str(_duel.backlash_hp_pct))
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_duel.debuffs._apply_backlash_cost(_duel)
	_check(int(_duel.player_hp) == 985, "B 庄家正例：同符号反噬扣 1.5%% maxHP（1000→%d）" % int(_duel.player_hp))
	_start(zhuang)
	_duel.debuffs.note_turn_symbols(_duel, ["fire"])
	_duel.apply_debuff("backlash", 2)
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_duel.turn_count = 2
	_duel.debuffs.note_turn_symbols(_duel, ["ice"])
	_check(not _duel.debuffs.has("backlash") and int(_duel.player_hp) == 1000,
		"B 庄家主动反制：换符号立即结束反噬且不扣血")
	_start(zhuang)
	_duel.debuffs.note_turn_symbols(_duel, ["fire"])
	_duel.apply_debuff("backlash", 2)
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_duel.turn_count = 2
	_duel.debuffs.note_turn_symbols(_duel, ["fire"])
	_check(_duel.debuffs.has("backlash") and int(_duel.player_hp) <= 985,
		"B 庄家反例：连续同符号真实支付 1.5%% maxHP 代价（HP=%d）" % int(_duel.player_hp))
	_start(zhuang)
	_turn(zhuang, 2)
	_check(_intent_type() == "attack" and _intent_value() == int(_duel.enemy_atk),
		"B 庄家反例：跟注拍普通攻击不吃收注倍率（%d）" % _intent_value())
	_turn(zhuang, 3)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0 * 0.8)),
		"B 庄家正例：收注重击 ×0.8（%d）" % _intent_value())

	# 2 圣盾守关：入场 30 甲；L 补甲+锁列；A 真实攻击；H 强化重击 ×1.05；破甲取消强化并开恢复窗。
	var dun := _room("圣盾守关")
	_start(dun)
	_check(int(dun.gimmick_params.get("entry_armor", 0)) == 30 and int(_duel.enemy_armor) >= 30,
		"B 守关正例：入场护甲 30（实测 %d）" % int(_duel.enemy_armor))
	var base_armor := int(_duel.enemy_armor)
	_turn(dun, 1)
	_check(int(_duel.enemy_armor) == base_armor + 10 and int(_duel.pending_lock_reel) >= 0
		and bool(_duel.current_gimmick._empowered),
		"B 守关正例：L 拍补甲 +10、锁列并进入强化待兑现")
	_turn(dun, 2)
	_check(_intent_type() == "attack" and _intent_value() == int(_duel.enemy_atk),
		"B 守关正例：真实攻击拍必兑现（%d）" % _intent_value())
	_turn(dun, 3)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0 * 1.05)),
		"B 守关正例：强化重击 ×1.05（%d）" % _intent_value())
	_start(dun)
	_turn(dun, 1)
	_duel.enemy_armor = 50
	_duel.enemy_armor_max = 50
	_duel.combat.on_counter("special")
	_check(not bool(_duel.current_gimmick._empowered), "B 守关主动反制：破甲取消强化")
	_turn(dun, 2)
	_check(_intent_type() == "attack" and bool(_duel.current_gimmick.recovery_window(_duel)),
		"B 守关主动反制：破甲后下一拍进入恢复窗")
	_turn(dun, 3)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0)),
		"B 守关反例：破甲后重击回到基准 ×2.0（%d）" % _intent_value())

	# 3 湮灭领主：H 重击每循环 +1% 上限 +5%，自损 20% 不致死；虚弱拍 ×0.5；眩晕打断。
	var lord := _room("湮灭领主")
	_start(lord)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1000
	_turn(lord, 1)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0))
		and int(_duel.enemy_self_damage_after) == 200,
		"B 领主正例：H 拍基准重击 + 行动后自损 20%%（%d）" % int(_duel.enemy_self_damage_after))
	_turn(lord, 2)
	_check(_intent_type() == "attack" and _intent_value() == int(round(float(_duel.enemy_atk) * 0.5)),
		"B 领主正例：虚弱拍 ×0.5（%d）" % _intent_value())
	_start(lord)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1000
	_turn(lord, 16)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0)),
		"B 领主正例：全域递增期（第16拍 lv≥1）屏蔽原生 +5%% 防叠乘（%d）" % _intent_value())
	_start(lord)
	_turn(lord, 2)
	_check(_intent_type() == "attack" and _intent_value() == int(_duel.enemy_atk),
		"B 领主反例：未先重击的 A 拍不吃虚弱（%d）" % _intent_value())
	_start(lord)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1
	_turn(lord, 1)
	_sandbox()
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.enemy_hp) == 1, "B 领主反例：自损钳 1 HP 不致死（%d）" % int(_duel.enemy_hp))
	_start(lord)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1000
	_turn(lord, 1)
	_sandbox()
	_duel.enemy_stunned = 1
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000 and int(_duel.enemy_self_damage_after) == 0
		and int(_duel.enemy_hp) == 1000,
		"B 领主主动反制：眩晕打断重击并跳过行动后自损（HP=%d）" % int(_duel.player_hp))

	# 4 终焉守望：A 目盲普攻 → L 锁列 → H 重击+10% 护盾穿透；净化目盲；眩晕打断重击。
	var zhong := _room("终焉守望")
	_start(zhong)
	_turn(zhong, 1)
	_check(_duel.debuffs.has("blind") and _intent_type() == "attack"
		and is_equal_approx(float(_duel.enemy_attack_pierce_pct), 0.0),
		"B 终焉正例：目盲拍只普通攻击且无穿透")
	_duel.consumable_system.use_purify(load(PURIFY_POTION))
	_check(not _duel.debuffs.has("blind"), "B 终焉主动反制：净化药剂解除目盲")
	_turn(zhong, 2)
	_check(int(_duel.pending_lock_reel) >= 0 and _intent_type() == "lock",
		"B 终焉正例：L 拍锁 1 列（第 %d 列）" % (int(_duel.pending_lock_reel) + 1))
	_turn(zhong, 3)
	var hval := _intent_value()
	_check(_intent_type() == "heavy" and is_equal_approx(float(_duel.enemy_attack_pierce_pct), 0.1),
		"B 终焉正例：锁后重击附加 10%% 护盾穿透（重击 %d）" % hval)
	_sandbox()
	_duel.player_shield = 500
	var pierce := int(round(float(hval) * 0.1))
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000 - pierce and int(_duel.player_shield) < 500,
		"B 终焉正例：穿透直击 HP -%d，剩余由护盾吸收（HP=%d，盾=%d）" % [pierce, int(_duel.player_hp), int(_duel.player_shield)])
	_start(zhong)
	_sandbox()
	_duel.player_shield = 500
	_turn(zhong, 1)
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000 and int(_duel.player_shield) == 500 - int(_duel.enemy_atk),
		"B 终焉反例：普通攻击无穿透，全部由护盾吸收（HP=%d，盾=%d）" % [int(_duel.player_hp), int(_duel.player_shield)])
	_start(zhong)
	_sandbox()
	_duel.player_shield = 500
	_turn(zhong, 3)
	_duel.enemy_stunned = 1
	_duel.enemy_system.take_turn(false)
	_check(int(_duel.player_hp) == 1000 and int(_duel.player_shield) == 500
		and is_equal_approx(float(_duel.enemy_attack_pierce_pct), 0.0),
		"B 终焉主动反制：眩晕打断锁后重击并清穿透")


func _group_c_rules() -> void:
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		_start(room)
		var ok := true
		var any_direct := false
		for n in range(1, 10):
			var it := _turn(room, n)
			var t := String(it.get("type", ""))
			var compound := int(it.get("compound_attack", 0)) > 0
			if compound:
				_check(false, "C %s 第 %d 拍出现未登记复合拍" % [nm, n])
			_duel.intent_director.note_executed(t, compound)
			var bad: String = _duel.intent_director.rhythm_violation("elite")
			if bad != "":
				ok = false
				_check(false, "C %s 第 %d 拍精英三拍规则违规（%s）" % [nm, n, bad])
			if t in DIRECT:
				any_direct = true
		_check(ok, "C %s 9 拍内精英三拍每三拍至少 1 拍完整直接攻击" % nm)
		_check(any_direct, "C %s 存在完整直接攻击拍" % nm)
		_start(room)
		var g = _duel.current_gimmick
		_check(g != null and int(g.hp_floor(_duel)) == -1, "C %s 无锁血下限" % nm)
		_duel.frozen_cols = [0]
		_duel.pending_jam_reel = 1
		_duel.pending_lock_reel = 2
		_check(not _duel.validate_operable_columns().is_empty(), "C 冻结+注废+锁轮覆盖三列 → 违规被拦")
		_duel.pending_lock_reel = -1
		_check(_duel.validate_operable_columns().is_empty(), "C %s 留一列可操作 → 合法" % nm)
		_duel.pending_jam_reel = -1
		_duel.frozen_cols.clear()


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
	_duel.player_hp_max = 1000
	_duel.player_hp = 1000
	_duel.player_shield = 0
	_duel.player_status = {}
	_duel.player_frost = 0
	_duel.frozen_cols.clear()
	_duel.player_buffs.clear()
	_duel.debuffs.reset()
	_duel.pending_attune = false
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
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
		printerr("FAIL  " + msg)
