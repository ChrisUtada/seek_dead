extends Node

# ============================================================================
# 阶段 5（2026-12-18）ACT1 常规 BOSS 4 只 · 机制 / 正反例 / 口径合同
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/act1_boss_mechanic_test.tscn
# 输出：ACT1BOSS|RESULT PASS/FAIL (checks=.. fails=..)
#
# 覆盖：
#   A 口径：policy/measured 可读；4 只 ACT1 BOSS HP/ATK/护甲/机制参数/奖励/信物与资源一致；
#     真实 S3 110 HP 每只至少 1 个通关样本（死亡 <100%）、净损/死亡意图字段独立；
#     不得靠大 HP 过线；单拍最高伤害 <110。
#   B 机制正例 + 主动反制/反例：铁瓮 +10 叠甲/冻结/破甲解冻取消强化；恶鬼毒液/纯毒/10层爆炸/暴露仍攻击；
#     石像鬼反弹/展开/击杀不反弹；石雕 50 甲/回血4/第4拍开合强制重击/破甲提前。
#   C 规则：无锁血；循环每个非直接拍后 1 拍内接直接攻击；allowlist 中 ACT1 BOSS 豁免 = 0。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const POLICY := "res://tests/data/act1_2_3_boss_stage5_policy.json"
const MEASURED := "res://tests/data/act1_2_3_boss_stage5_measured.json"
const ALLOWLIST := "res://tests/data/monster_rule_allowlist.json"
const DIRECT := ["attack", "heavy", "double"]

const EXPECTED := {
	"冰封铁瓮": {
		"cid": "frozen_urn", "act": 1, "ria": 5, "hp": 220, "atk": 17, "armor": 24,
		"script": "rust_armor_gimmick", "cycle": ["attack", "attack", "heavy"],
		"tags": ["armor_break", "cleanse"], "max_hit_mult": 2.0,
		"params": {"per_stack": 10, "interval": 3, "max_stacks": 3},
		"relic": "res://resources/charms/frost_core_relic.tres",
		"weapons": ["res://resources/weapon_templates/cinder_cleaver.tres", "res://resources/weapon_templates/fire_sword.tres", "res://resources/weapon_templates/flame_staff.tres", "res://resources/weapon_templates/iron_sword.tres"]},
	"酸蚀恶鬼": {
		"cid": "acid_ghoul", "act": 1, "ria": 5, "hp": 220, "atk": 15, "armor": 10,
		"script": "acid_bomb_gimmick", "cycle": ["attack", "poison", "heavy"],
		"tags": ["cleanse", "burst"], "max_hit_mult": 2.0,
		"params": {"bomb_stacks": 10, "bomb_dmg": 30, "dot_per_turn": 2, "dot_base": 1},
		"relic": "res://resources/charms/venom_gland_relic.tres",
		"weapons": ["res://resources/weapon_templates/fire_sword.tres", "res://resources/weapon_templates/flame_staff.tres", "res://resources/weapon_templates/holy_sword.tres", "res://resources/weapon_templates/dawn_bow.tres", "res://resources/weapon_templates/iron_sword.tres"]},
	"碎裂石像鬼": {
		"cid": "brittle_gargoyle", "act": 1, "ria": 5, "hp": 270, "atk": 25, "armor": 8,
		"script": "glass_cannon_gimmick", "cycle": ["attack", "attack", "heavy"],
		"tags": ["shield", "burst"], "max_hit_mult": 2.0,
		"params": {"reflect_ratio": 0.15, "reflect_cap": 5},
		"relic": "res://resources/charms/stone_shard_relic.tres",
		"weapons": ["res://resources/weapon_templates/cinder_cleaver.tres", "res://resources/weapon_templates/fire_sword.tres", "res://resources/weapon_templates/flame_staff.tres", "res://resources/weapon_templates/iron_sword.tres"]},
	"茧居石雕": {
		"cid": "cocoon_sentinel", "act": 1, "ria": 5, "hp": 205, "atk": 16, "armor": 50,
		"script": "cocoon_cycle_gimmick", "cycle": ["attack", "attack", "jam", "heavy"],
		"tags": ["burst", "defense"], "max_hit_mult": 2.0,
		"params": {"cycle_period": 4, "shell_armor": 50, "heal_per_turn": 4, "open_heavy_mult": 2.0},
		"relic": "res://resources/charms/rhythm_shell_relic.tres",
		"weapons": ["res://resources/weapon_templates/cinder_cleaver.tres", "res://resources/weapon_templates/fire_sword.tres", "res://resources/weapon_templates/flame_staff.tres", "res://resources/weapon_templates/iron_sword.tres"]},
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
		print("ACT1BOSS|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_group_a_caliber_structure()
	_group_b_mechanics()
	_group_c_rules()
	print("---")
	print("ACT1BOSS|RESULT %s (checks=%d fails=%d)"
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
		_check(room != null, "A 找到 ACT1 BOSS %s" % nm)
		if room == null or not by_cid.has(cid):
			continue
		_check(String(room.kind) == "boss" and int(room.act) == 1, "A %s 是 ACT1 常规 BOSS" % nm)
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
		# 无未预告满血一击：按实际 node ria 有效 ATK × 最大机制倍率 < 110。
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
			if (p.contains("frozen_urn") or p.contains("acid_ghoul") or p.contains("brittle_gargoyle")
					or p.contains("cocoon_sentinel")) and rid != "":
				bad += 1
	_check(bad == 0, "A ACT1 BOSS allowlist 豁免 = 0（实测 %d）" % bad)


func _group_b_mechanics() -> void:
	# 1 冰封铁瓮：入场甲 24，加压拍 +10 甲并冻结 1 列；P2 预告/2列；破甲解冻取消下一次强化重击。
	var urn := _room("冰封铁瓮")
	_start(urn)
	_check(int(_duel.enemy_armor) == 24, "B 铁瓮入场护甲 24（实测 %d）" % int(_duel.enemy_armor))
	var armor0 := int(_duel.enemy_armor)
	_turn(urn, 1)
	_check(int(_duel.enemy_armor) == armor0 + 10 and int(_duel.player_frost) == 1,
		"B 铁瓮第1拍加压：+10 甲、冻结 1 列（甲 %d→%d，冻 %d）" % [armor0, int(_duel.enemy_armor), int(_duel.player_frost)])
	_turn(urn, 2)
	_check(duel_g().recovery_window(_duel), "B 铁瓮加压后次拍是熔铸间隙")
	_duel.enemy_hp = int(float(_duel.enemy_hp_max) * 0.6)
	duel_g().on_damaged(_duel, 0)
	_check(not bool(duel_g()._phase2), "B 铁瓮反例：HP 60% 未到 50% 不转阶段")
	_duel.enemy_hp = int(float(_duel.enemy_hp_max) * 0.4)
	duel_g().on_damaged(_duel, 0)
	_check(bool(duel_g()._phase2), "B 铁瓮正例：HP<50% 进入寒潮升级")
	_turn(urn, 3)
	_check(bool(duel_g()._warned_two_cols), "B 铁瓮加压前一拍公开「冻结 2 列」预告")
	_turn(urn, 4)
	_check(int(_duel.player_frost) == 2 and int(_duel.enemy_armor) == armor0 + 20,
		"B 铁瓮 P2 加压拍冻结 2 列且再 +10 甲（冻 %d，甲 %d）" % [int(_duel.player_frost), int(_duel.enemy_armor)])
	_duel.player_frost = 1
	duel_g().on_armor_break(_duel)
	_check(int(_duel.player_frost) == 0, "B 铁瓮破甲立即解冻")
	_turn(urn, 5)
	_turn(urn, 6)
	_check(_intent_type() == "attack", "B 铁瓮破甲取消下一次强化重击（第6拍降级为普通攻击，实测 %s）" % _intent_type())

	# 2 酸蚀恶鬼：A 拍毒液攻击、P 拍纯挂毒；10 层爆炸；暴露拍仍会攻击。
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
	_start(acid)
	_duel.player_status["poison"] = 5
	_turn(acid, 1)
	_check(not duel_g().recovery_window(_duel) and int(_duel.player_status.get("poison", 0)) > 0,
		"B 酸蚀反例：5 层未到爆炸阈值不爆炸")

	# 3 碎裂石像鬼：奇数拍反弹、偶数拍展开且改多段；击杀一击不反弹。
	var gar := _room("碎裂石像鬼")
	_start(gar)
	_turn(gar, 1)
	_check(not duel_g().recovery_window(_duel), "B 石像鬼第1拍为石壳反弹拍")
	_duel.player_hp = 1000
	duel_g().on_damaged(_duel, 100)
	var hp1 := int(_duel.player_hp)
	_check(hp1 == 995, "B 石像鬼受击反弹上限 5（1000→%d）" % hp1)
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

	# 4 茧居石雕：闭合补甲 50+回血 4 → 第4拍开合甲0强制重击；破甲提前开合。
	var coc := _room("茧居石雕")
	_start(coc)
	_check(int(_duel.enemy_armor) == 50, "B 茧居入场甲 50（实测 %d）" % int(_duel.enemy_armor))
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 950
	_turn(coc, 1)
	_check(int(_duel.enemy_hp) == 954 and int(_duel.enemy_armor) == 50,
		"B 茧居闭合期补甲 50 + 回血 4（HP %d，甲 %d）" % [int(_duel.enemy_hp), int(_duel.enemy_armor)])
	_duel.enemy_hp = 1000
	_turn(coc, 2)
	_check(int(_duel.enemy_hp) == 1000, "B 茧居反例：满血不溢出回血")
	_turn(coc, 3)
	_turn(coc, 4)
	_check(duel_g().recovery_window(_duel) and int(_duel.enemy_armor) == 0, "B 茧居第4拍开合：甲归零")
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0)),
		"B 茧居开合拍强制重击 %d" % _intent_value())
	_start(coc)
	_turn(coc, 1)
	duel_g().on_armor_break(_duel)
	_turn(coc, 2)
	_check(duel_g().recovery_window(_duel), "B 茧居主动破甲使闭合期缩短 1 拍（第2拍提前开合）")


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
