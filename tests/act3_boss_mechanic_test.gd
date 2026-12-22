extends Node

# ============================================================================
# 阶段 5（2026-12-18）ACT3 常规 BOSS 3 只 · 机制 / 阶段 / 跨阶段同步 / 正反例
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/act3_boss_mechanic_test.tscn
# 输出：ACT3BOSS|RESULT PASS/FAIL (checks=.. fails=..)
#
# 覆盖：
#   A 口径：policy/measured/资源/奖励/信物/不得大 HP/真实 S3 通关样本/单拍最高伤害<110。
#   B 机制：深渊 P2 预告不重转→强制重转→喘息、P3 ×1.05/甲45/注废×1.6、注废上限20与净化；
#     魔王 P1 ×0.9/P2 切冰叠甲+6 上限36/攻击×0.85/P3 切毒挂毒、僵直拍不叠不挂；
#     审判官罪业 +9%/空转与重复、P2 预告剥盾交替、P3 清零/攻击×0.95/低血×1.7/攻击不停。
#   E 阶段切换拍仍攻击且不改已公布意图（P2/P3 各一次）。
#   S 跨阶段同步：直击/穿透/DoT 在最早扣血点同步 P2→P3，一击跨两阈值不跳过 P3；
#     常规 BOSS 无血锁（可被击杀），不出现「跨阶段 DoT 无效」。
#   C 规则：无锁血；循环无非直接拍；allowlist 中 ACT3 BOSS 豁免 = 0。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"
const CLEANSE_POTION := "res://resources/consumables/cleanse_potion.tres"
const POLICY := "res://tests/data/act1_2_3_boss_stage5_policy.json"
const MEASURED := "res://tests/data/act1_2_3_boss_stage5_measured.json"
const ALLOWLIST := "res://tests/data/monster_rule_allowlist.json"
const DIRECT := ["attack", "heavy", "double"]

const EXPECTED := {
	"深渊监视者": {
		"cid": "abyss_watcher", "act": 3, "ria": 7, "hp": 480, "atk": 7, "armor": 35,
		"script": "abyss_erosion_gimmick", "cycle": ["attack", "attack", "heavy"],
		"duty": "operation", "tags": ["two_cols", "purify"], "max_hit_mult": 2.8,
		"params": {"base_ratio": 0.10, "low_hp_bonus": 0.15, "max_trash": 20,
			"phase2_hp_ratio": 0.66, "phase2_trash_mult": 1.3, "phase2_armor": 40,
			"phase3_hp_ratio": 0.33, "phase3_trash_mult": 1.6, "phase3_atk_mult": 1.05, "phase3_armor": 45},
		"relic": "res://resources/charms/abyss_gaze_relic.tres",
		"weapons": ["res://resources/weapon_templates/eclipse_blade.tres", "res://resources/weapon_templates/night_scythe.tres", "res://resources/weapon_templates/shadow_dagger.tres", "res://resources/weapon_templates/iron_sword.tres"]},
	"碎裂魔王": {
		"cid": "shattered_king", "act": 3, "ria": 7, "hp": 600, "atk": 7, "armor": 20,
		"script": "split_ego_gimmick", "cycle": ["attack", "attack", "heavy"],
		"duty": "output", "tags": ["armor_break", "cleanse"], "max_hit_mult": 2.3,
		"params": {"phase2_hp_ratio": 0.66, "phase3_hp_ratio": 0.33, "anger_atk_mult": 0.9,
			"fear_atk_mult": 0.85, "fear_armor_step": 6, "fear_armor_cap": 36,
			"grief_dot_per_turn": 2, "grief_dot_base": 1},
		"relic": "res://resources/charms/crown_fragment_relic.tres",
		"weapons": ["res://resources/weapon_templates/frozen_spear.tres", "res://resources/weapon_templates/absolute_zero.tres", "res://resources/weapon_templates/ice_gun.tres", "res://resources/weapon_templates/fire_sword.tres", "res://resources/weapon_templates/iron_sword.tres"]},
	"耻辱审判官": {
		"cid": "grand_inquisitor", "act": 3, "ria": 7, "hp": 430, "atk": 7, "armor": 25,
		"script": "shame_counter_gimmick", "cycle": ["attack", "heavy", "attack"],
		"duty": "operation", "tags": ["focus_fire", "switch_symbol"], "max_hit_mult": 4.0,
		"params": {"sin_atk_per": 0.09, "phase2_hp_ratio": 0.66, "phase2_atk_mult": 0.9,
			"phase3_hp_ratio": 0.33, "phase3_atk_mult": 0.95, "low_hp_ratio": 0.5, "low_hp_mult": 1.7},
		"relic": "res://resources/charms/innocence_seal_relic.tres",
		"weapons": ["res://resources/weapon_templates/eclipse_blade.tres", "res://resources/weapon_templates/night_scythe.tres", "res://resources/weapon_templates/abyss_staff.tres", "res://resources/weapon_templates/iron_sword.tres"]},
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
		print("ACT3BOSS|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_group_a_caliber_structure()
	_group_b_mechanics()
	_group_e_phase_switch()
	_group_s_cross_phase_sync()
	_group_c_rules()
	print("---")
	print("ACT3BOSS|RESULT %s (checks=%d fails=%d)"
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
	var limits: Dictionary = policy.get("hp_limits", {})
	var rows: Array = measured.get("rows", [])
	_check(rows.size() == 12, "A 阶段 5 读数表覆盖 12 只常规 BOSS（实测 %d）" % rows.size())
	var by_cid := {}
	for r in rows:
		if r is Dictionary:
			by_cid[String(r.get("config_id", ""))] = r
	var allow := _read_json(ALLOWLIST)
	var bad_allow := 0
	for e in (allow.get("entries", []) as Array):
		if e is Dictionary:
			var p := String(e.get("path", ""))
			for nm in EXPECTED:
				var cid2 := String((EXPECTED[nm] as Dictionary)["cid"])
				var roompath := "res://resources/rooms/%s.tres" % cid2
				if p == roompath:
					bad_allow += 1
	_check(bad_allow == 0, "A ACT3 BOSS allowlist 豁免 = 0（实测 %d）" % bad_allow)
	for nm in EXPECTED:
		var exp: Dictionary = EXPECTED[nm]
		var cid := String(exp["cid"])
		var room := _room(nm)
		_check(room != null, "A 找到 ACT3 BOSS %s" % nm)
		if room == null or not by_cid.has(cid):
			_check(false, "A 读数表含 %s（%s）" % [nm, cid])
			continue
		_check(String(room.kind) == "boss" and int(room.act) == 3, "A %s 是 ACT3 常规 BOSS" % nm)
		var sn: String = room.gimmick_script.resource_path.get_file().get_basename() if room.gimmick_script != null else ""
		_check(sn == String(exp["script"]), "A %s 挂 %s（实测 %s）" % [nm, String(exp["script"]), sn])
		_check(_same(room.intent_cycle, exp["cycle"]), "A %s P1 循环=%s" % [nm, str(exp["cycle"])])
		_check(String(room.duty) == String(exp["duty"]), "A %s duty=%s" % [nm, String(exp["duty"])])
		_check(_same(room.counter_tags, exp["tags"]), "A %s 应对标签=%s" % [nm, str(exp["tags"])])
		_check(int(room.hp) == int(exp["hp"]) and int(room.atk) == int(exp["atk"]) and int(room.armor) == int(exp["armor"]),
			"A %s 基础 HP/ATK/甲=%d/%d/%d（实测 %d/%d/%d）" % [nm, int(exp["hp"]), int(exp["atk"]), int(exp["armor"]), int(room.hp), int(room.atk), int(room.armor)])
		_check(int(room.max_non_attack_streak) == 2, "A %s 连续非攻击上限保持 2" % nm)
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


func _group_b_mechanics() -> void:
	# 1 深渊监视者
	var abyss := _room("深渊监视者")
	_start(abyss)
	_turn(abyss, 1)
	_check(int(_duel.boss_trash) > 0, "B 深渊首拍注废 +%d" % int(_duel.boss_trash))
	_check(int(duel_g().last_trash_reel) == int(_duel.status_system.declared_reel()),
		"B 深渊注废列由 declared_reel 宣告（%d）" % int(duel_g().last_trash_reel))
	_check(int(_duel.enemy_intent.get("trash_reel", -1)) == int(duel_g().last_trash_reel),
		"B 深渊注废列随意图公开")
	_check(is_equal_approx(float(_duel.boss_atk_mult), 1.0), "B 深渊 P1 攻击 ×1.0")
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 661
	duel_g().on_damaged(_duel, 0)
	_check(not bool(duel_g()._phase2), "B 深渊反例：HP 66.1% 不转 P2")
	_duel.enemy_hp = 660
	duel_g().on_damaged(_duel, 0)
	_check(bool(duel_g()._phase2) and int(_duel.enemy_armor) == 40 and not bool(duel_g()._phase3),
		"B 深渊 HP≤66% 进入 P2（护甲 40）")
	for n in range(1, 4):
		_turn(abyss, n)
	_check(bool(duel_g()._flashback_armed), "B 深渊 P2 第3拍公开「下拍闪回」预告")
	_check(not bool(duel_g().consume_flashback()), "B 深渊预告当拍不重转")
	_turn(abyss, 4)
	_check(bool(duel_g().consume_flashback()), "B 深渊预告兑现：下一拍停轮强制重转")
	_duel.boss_trash = 0
	_turn(abyss, 5)
	_check(duel_g().recovery_window(_duel) and int(_duel.boss_trash) == 0,
		"B 深渊强制重转后下一拍喘息不追加注废（注废 %d）" % int(_duel.boss_trash))
	_start(abyss)
	_force_phase(abyss, 2)
	_duel.enemy_hp = 331
	duel_g().on_damaged(_duel, 0)
	_check(not bool(duel_g()._phase3), "B 深渊反例：HP 33.1% 不转 P3")
	_duel.enemy_hp = 330
	duel_g().on_damaged(_duel, 0)
	_check(bool(duel_g()._phase3) and int(_duel.enemy_armor) == 45 and is_equal_approx(float(_duel.boss_atk_mult), 1.05),
		"B 深渊 HP≤33% 进入 P3（护甲 45，攻击 ×1.05）")
	_turn(abyss, 1)
	_check(is_equal_approx(float(_duel.boss_atk_mult), 1.05), "B 深渊 P3 循环攻击 ×1.05")
	_check(duel_g().recovery_window(_duel) and int(_duel.boss_trash) == 0, "B 深渊 P3 吞噬后首拍喘息")
	# 注废上限与净化
	_start(abyss)
	_duel.pool.clear()
	for i in 10:
		_duel.pool.append([])
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1
	_duel.boss_trash = 0
	for n in range(1, 13):
		_turn(abyss, n)
	_check(int(_duel.boss_trash) <= 20, "B 深渊注废上限 ≤20（实测 %d）" % int(_duel.boss_trash))
	_duel.boss_trash = 20
	_duel.boss_trash_purify_used = false
	_duel.consumable_system.use_purify(load(PURIFY_POTION))
	_check(int(_duel.boss_trash) == 14, "B 深渊净化 20→14（floor 30%）")
	_duel.boss_trash = 20
	_duel.consumable_system.use_purify(load(PURIFY_POTION))
	_check(int(_duel.boss_trash) == 20, "B 深渊反例：净化每房仅 1 次（第二次不减）")
	_start(abyss)
	_force_phase(abyss, 3)
	var all_direct := true
	for n in range(1, 5):
		_turn(abyss, n)
		if not (_intent_type() in DIRECT):
			all_direct = false
	_check(all_direct, "B 深渊 P3 四拍全为直接攻击（保留应对拍）")

	# 2 碎裂魔王
	var sk := _room("碎裂魔王")
	_start(sk)
	_turn(sk, 1)
	_check(_intent_type() == "attack" and is_equal_approx(float(_duel.boss_atk_mult), 0.9),
		"B 魔王 P1 首拍攻击 ×0.9")
	_turn(sk, 2)
	_turn(sk, 3)
	_check(_intent_type() == "heavy", "B 魔王 P1 循环 A A H（第3拍重击）")
	_force_phase(sk, 1)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 661
	duel_g().on_damaged(_duel, 0)
	_check(not bool(duel_g()._phase2), "B 魔王反例：HP 66.1% 不转 P2")
	_duel.enemy_hp = 660
	duel_g().on_damaged(_duel, 0)
	_check(bool(duel_g()._phase2) and String(_duel.enemy_element) == "ice" and is_equal_approx(float(_duel.boss_atk_mult), 0.85),
		"B 魔王 P2 切冰且攻击 ×0.85")
	_duel.enemy_armor = 20
	_duel.enemy_armor_max = 20
	_turn(sk, 2)
	_check(duel_g().recovery_window(_duel) and int(_duel.enemy_armor) == 20 and _intent_type() == "heavy",
		"B 魔王 P2 僵直首拍不叠甲（循环 A H A）")
	_turn(sk, 3)
	_check(int(_duel.enemy_armor) == 26, "B 魔王 P2 首段叠甲 +6（20→%d）" % int(_duel.enemy_armor))
	_turn(sk, 4)
	_check(int(_duel.enemy_armor) == 32, "B 魔王 P2 第二次叠甲 +6（26→%d）" % int(_duel.enemy_armor))
	_duel.enemy_armor = 34
	_turn(sk, 5)
	_check(int(_duel.enemy_armor) == 36, "B 魔王 P2 叠甲上限 36（34→%d）" % int(_duel.enemy_armor))
	_force_phase(sk, 2)
	_duel.enemy_hp = 331
	duel_g().on_damaged(_duel, 0)
	_check(not bool(duel_g()._phase3), "B 魔王反例：HP 33.1% 不转 P3")
	_duel.enemy_hp = 330
	duel_g().on_damaged(_duel, 0)
	_check(bool(duel_g()._phase3) and String(_duel.enemy_element) == "poison" and is_equal_approx(float(_duel.boss_atk_mult), 1.0),
		"B 魔王 P3 切毒且攻击 ×1.0")
	_turn(sk, 4)
	_check(duel_g().recovery_window(_duel) and int(_duel.player_status.get("poison", 0)) == 0,
		"B 魔王 P3 僵直首拍不挂毒（循环 A A H）")
	_turn(sk, 5)
	_check(int(_duel.player_status.get("poison", 0)) == 2, "B 魔王 P3 首段挂毒 2 层")
	_turn(sk, 6)
	_check(int(_duel.player_status.get("poison", 0)) == 4, "B 魔王 P3 第二次挂毒 +2（4 层）")

	# 3 耻辱审判官
	var inq := _room("耻辱审判官")
	_start(inq)
	_turn(inq, 1)
	_check(_intent_type() == "attack" and is_equal_approx(float(_duel.boss_atk_mult), 1.0),
		"B 审判官 P1 无罪的攻击 ×1.0")
	_set_duplicate_grid(false)
	_duel.player_hp -= 10
	_duel.enemy_hp -= 5
	duel_g().on_turn_resolved(_duel)
	_check(int(duel_g()._sins) == 0, "B 审判官受击不加罪（罪业 %d）" % int(duel_g()._sins))
	duel_g().on_turn_resolved(_duel)
	_check(int(duel_g()._sins) == 1, "B 审判官空转记罪 +1（%d）" % int(duel_g()._sins))
	_set_duplicate_grid(true)
	_duel.enemy_hp -= 5
	duel_g().on_turn_resolved(_duel)
	_check(int(duel_g()._sins) == 2, "B 审判官重复同符号记罪 +1（%d）" % int(duel_g()._sins))
	_turn(inq, 2)
	_check(is_equal_approx(float(_duel.boss_atk_mult), 1.18), "B 审判官罪业 2 层攻击 ×1.18（+9%/层）")
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0)),
		"B 审判官 A H A 重击预告值（%d）" % _intent_value())
	_force_phase(inq, 1)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 661
	duel_g().on_damaged(_duel, 0)
	_check(not bool(duel_g()._phase2), "B 审判官反例：HP 66.1% 不转 P2")
	_duel.enemy_hp = 660
	duel_g().on_damaged(_duel, 0)
	_check(bool(duel_g()._phase2) and bool(duel_g()._peel_pending), "B 审判官 P2 入场先宣告剥盾（盾未清）")
	_duel.player_shield = 10
	_turn(inq, 2)
	_check(int(_duel.player_shield) == 0 and not bool(duel_g()._peel_pending),
		"B 审判官第一次剥盾执行（预告兑现）")
	_duel.player_shield = 10
	_turn(inq, 3)
	_check(bool(duel_g()._peel_pending) and int(_duel.player_shield) == 10 and duel_g().recovery_window(_duel),
		"B 审判官第二次剥盾先宣告且保留护盾")
	_turn(inq, 4)
	_check(int(_duel.player_shield) == 0 and not bool(duel_g()._peel_pending),
		"B 审判官第二次剥盾执行（预告兑现）")
	_force_phase(inq, 2)
	_duel.enemy_hp = 331
	duel_g().on_damaged(_duel, 0)
	_check(not bool(duel_g()._phase3), "B 审判官反例：HP 33.1% 不转 P3")
	_duel.enemy_hp = 330
	duel_g().on_damaged(_duel, 0)
	_check(bool(duel_g()._phase3) and int(duel_g()._sins) == 0 and not bool(duel_g()._peel_pending),
		"B 审判官 P3 进入清零罪业并取消剥盾")
	_duel.player_hp_max = 1000
	_duel.player_hp = 500
	_turn(inq, 1)
	_check(is_equal_approx(float(_duel.boss_atk_mult), 1.615), "B 审判官 P3 低血（≤50%）伤害额外 ×1.615（攻击×0.95×1.7）")
	_duel.player_hp = 501
	_turn(inq, 2)
	_check(is_equal_approx(float(_duel.boss_atk_mult), 0.95), "B 审判官反例：HP 50.1% 不触发低血（仅 ×0.95）")
	var inq_direct := true
	for n in range(1, 5):
		_turn(inq, n)
		if not (_intent_type() in DIRECT):
			inq_direct = false
	_check(inq_direct, "B 审判官 P3 循环 A H A 全为直接攻击（攻击不停）")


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
		_check(before in DIRECT, "E %s P2 切换前拍为直接攻击（%s）" % [room.name, before])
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


func _group_s_cross_phase_sync() -> void:
	# 深渊：穿透直击跨两阈值；灼烧 DoT 跨两阈值；常规 BOSS 无锁血可被击杀。
	var abyss := _room("深渊监视者")
	_start(abyss)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 700
	_duel.enemy_armor = 0
	_duel.combat.apply_enemy_damage(400.0, true)
	_check(bool(duel_g()._phase2) and bool(duel_g()._phase3) and int(_duel.enemy_armor) == 45
		and is_equal_approx(float(_duel.boss_atk_mult), 1.05),
		"S 深渊穿透一击跨 66%/33% 同拍进入 P2→P3（护甲 45，攻击 ×1.05）")
	_start(abyss)
	_duel.enemy_hp_max = 20
	_duel.enemy_hp = 14
	duel_g().on_turn_begin(_duel)
	_duel.enemy_status = {"burn": 1}
	_duel.combat.tick_status()
	_check(bool(duel_g()._phase2) and bool(duel_g()._phase3),
		"S 深渊跨阶段 DoT 生效：灼烧跨两阈值同拍进入 P2→P3（HP %d）" % int(_duel.enemy_hp))
	_start(abyss)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 100
	_duel.enemy_armor = 0
	_duel.combat.apply_enemy_damage(500.0, true)
	_check(int(_duel.enemy_hp) == 0 and int(duel_g().hp_floor(_duel)) == -1,
		"S 深渊无锁血：致死伤害可击杀（HP %d）" % int(_duel.enemy_hp))

	# 魔王：非穿透直击跨两阈值；DoT 跨两阈值；元素直接落位最终人格毒。
	var sk := _room("碎裂魔王")
	_start(sk)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 700
	_duel.enemy_armor = 0
	_duel.combat.apply_enemy_damage(400.0, false)
	_check(bool(duel_g()._phase2) and bool(duel_g()._phase3) and String(_duel.enemy_element) == "poison"
		and is_equal_approx(float(_duel.boss_atk_mult), 1.0),
		"S 魔王直击一击跨两阈值进入 P2→P3（最终人格毒，攻击 ×1.0）")
	_start(sk)
	_duel.enemy_hp_max = 20
	_duel.enemy_hp = 14
	_duel.enemy_status = {"burn": 1}
	_duel.combat.tick_status()
	_check(bool(duel_g()._phase2) and bool(duel_g()._phase3) and String(_duel.enemy_element) == "poison",
		"S 魔王跨阶段 DoT 生效：灼烧跨两阈值同拍进入 P2→P3（HP %d）" % int(_duel.enemy_hp))
	_start(sk)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 100
	_duel.enemy_armor = 0
	_duel.combat.apply_enemy_damage(500.0, false)
	_check(int(_duel.enemy_hp) == 0 and int(duel_g().hp_floor(_duel)) == -1,
		"S 魔王无锁血：致死伤害可击杀（HP %d）" % int(_duel.enemy_hp))

	# 审判官：穿透 + 罪业；跨两阈值清算罪业；DoT 跨两阈值。
	var inq := _room("耻辱审判官")
	_start(inq)
	duel_g()._sins = 3
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 700
	_duel.enemy_armor = 0
	_duel.combat.apply_enemy_damage(400.0, true)
	_check(bool(duel_g()._phase2) and bool(duel_g()._phase3) and int(duel_g()._sins) == 0
		and is_equal_approx(float(_duel.boss_atk_mult), 0.95),
		"S 审判官穿透一击跨两阈值进入 P2→P3（罪业清零，攻击 ×0.95）")
	_start(inq)
	duel_g()._sins = 2
	_duel.enemy_hp_max = 20
	_duel.enemy_hp = 14
	_duel.enemy_status = {"burn": 1}
	_duel.combat.tick_status()
	_check(bool(duel_g()._phase2) and bool(duel_g()._phase3) and int(duel_g()._sins) == 0,
		"S 审判官跨阶段 DoT 生效：灼烧跨两阈值同拍进入 P2→P3（HP %d）" % int(_duel.enemy_hp))
	_start(inq)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 100
	_duel.enemy_armor = 0
	_duel.combat.apply_enemy_damage(500.0, true)
	_check(int(_duel.enemy_hp) == 0 and int(duel_g().hp_floor(_duel)) == -1,
		"S 审判官无锁血：致死伤害可击杀（HP %d）" % int(_duel.enemy_hp))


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
			ok = false
		_check(ok, "C %s 循环全为直接攻击" % nm)


# ---------------------------------------------------------------------------
# 夹具
# ---------------------------------------------------------------------------
func _set_duplicate_grid(duplicate: bool) -> void:
	var fire: SymbolData = load("res://resources/symbols/fire_slash.tres")
	var ice: SymbolData = load("res://resources/symbols/ice_shot.tres")
	var light: SymbolData = load("res://resources/symbols/holy_bolt.tres")
	for c in 3:
		_duel.grid[c][0] = fire if (duplicate or c == 0) else (ice if c == 1 else light)
		_duel.grid_elem[c][0] = "fire"
		_duel.grid_src[c][0] = ""


func _force_phase(room: RoomData, phase: int) -> void:
	if phase >= 2:
		_duel.enemy_hp_max = 1000
		_duel.enemy_hp = 650
		duel_g().on_damaged(_duel, 0)
	if phase >= 3:
		_duel.enemy_hp = 320
		duel_g().on_damaged(_duel, 0)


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
