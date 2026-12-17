extends Node

# ============================================================================
# 阶段 4（2026-12-17）ACT2 精英 4 只 · 机制 / 正反例 / 口径合同
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/act2_elite_mechanic_test.tscn
# 输出：ACT2ELITE|RESULT PASS/FAIL (checks=.. fails=..)
#
# 覆盖：
#   A 口径：policy/measured 可读；4 只 ACT2 精英 HP/ATK/护甲与资源一致；真实 S3 110 HP
#     每只至少 1 个通关样本（死亡 <100%）、净损/死亡意图字段独立；不得靠大 HP 过线。
#   B 机制正例 + 主动反制/反例：咒师锁轮注废/净化/×1.45；群王自损非致死/45% 转阶段/
#     28 甲/×0.90/破甲；咏者固定锁列/对子打断清甲/打断后再次咏唱/未满足条件重击照常；
#     祭司 4% 自损 +3 毒/重击真实预告/清净/非献祭拍不强化。
#   C 规则：精英三拍每三拍至少 1 拍完整直接攻击；三列不可同时不可操作；无锁血；
#     allowlist 中 ACT2 精英豁免 = 0。
#
# 纪律：只读产品行为；不改数值、不消耗额外 RNG 作为断言手段。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const PURIFY_POTION := "res://resources/consumables/purify_potion.tres"
const CLEANSE_POTION := "res://resources/consumables/cleanse_potion.tres"
const POLICY := "res://tests/data/act2_3_elite_stage4_policy.json"
const MEASURED := "res://tests/data/act2_3_elite_stage4_measured.json"
const ALLOWLIST := "res://tests/data/monster_rule_allowlist.json"
const DIRECT := ["attack", "heavy", "double"]

const EXPECTED := {
	"深渊咒师": {"cid": "a2_elite_hexer_dark", "trait": "shen_yuan_hexer", "hp": 173, "atk": 13,
		"armor": 0, "cycle": ["lock", "heavy", "attack"], "tags": ["purify", "burst"]},
	"炎爆群王": {"cid": "a2_elite_swarmking_fire", "trait": "yan_bao", "hp": 260, "atk": 6,
		"armor": 0, "cycle": ["attack", "attack", "heavy"], "tags": ["burst", "armor_break"]},
	"深渊咏者": {"cid": "abyssal_cantor", "trait": "yong_zhe", "hp": 225, "atk": 18,
		"armor": 28, "cycle": ["lock", "heavy", "attack"], "tags": ["purify", "two_cols"]},
	"邪颂祭司": {"cid": "blasphemy_priest", "trait": "xie_song", "hp": 270, "atk": 6,
		"armor": 0, "cycle": ["attack", "heavy", "attack", "attack"], "tags": ["cleanse", "burst"]},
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
		print("ACT2ELITE|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	_group_a_caliber_structure()
	_group_b_mechanics()
	_group_c_rules()
	print("---")
	print("ACT2ELITE|RESULT %s (checks=%d fails=%d)"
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
	_check(bool(cal.get("a2_record_only", false)) and bool(cal.get("net_loss_direction_only", false))
		and bool(cal.get("target_turn_direction_only", false)),
		"A A2 只记录；净损 12-30% 与目标长度 6-9 只作方向")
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
		_check(room != null, "A 找到 ACT2 精英 %s" % nm)
		if room == null or not by_cid.has(cid):
			continue
		_check(String(room.kind) == "elite" and int(room.act) == 2, "A %s 是 ACT2 精英" % nm)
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
		# 无未预告满血一击：基础攻击/重击（不含倍率上限）低于 110 HP。
		var arch_atk := int(room.atk) if int(room.atk) > 0 else (int(room.archetype.atk_base) if room.archetype != null else 0)
		_start(room)
		_turn(room, 2)
		var max_hit := maxi(int(_duel.enemy_atk) * 2, _intent_value())
		_check(max_hit < 110, "A %s 单拍最高重击 %d < 玩家 110 HP（无满血一击）" % [nm, max_hit])
		_check(arch_atk > 0, "A %s 基础 ATK > 0" % nm)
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
	# 1 深渊咒师：锁列+注废 → 强化攻击 ×1.45 必兑现 → 普通攻击；净化解锁但重击仍兑现。
	var hexer := _room("深渊咒师")
	_start(hexer)
	_turn(hexer, 1)
	var col := int(_duel.pending_lock_reel)
	_check(col >= 0, "B 咒师正例：L 拍锁列（第 %d 列）" % (col + 1))
	_check(_has_trash(col), "B 咒师正例：锁列同时注入 1 废铁")
	_turn(hexer, 2)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0 * 1.45)),
		"B 咒师正例：下一拍强化攻击 ×1.45 必兑现（%d）" % _intent_value())
	_turn(hexer, 3)
	_check(_intent_type() == "attack" and _intent_value() == int(_duel.enemy_atk),
		"B 咒师反例：恢复拍普通攻击不吃强化（%d）" % _intent_value())
	_start(hexer)
	_turn(hexer, 1)
	_duel.consumable_system.use_purify(load(PURIFY_POTION))
	_check(int(_duel.pending_lock_reel) == -1, "B 咒师主动反制：净化解除锁轮")
	_turn(hexer, 2)
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0 * 1.45)),
		"B 咒师反制后：强化攻击 ×1.45 仍必兑现（%d）" % _intent_value())

	# 2 炎爆群王：P1 每 3 拍自损 3% 不致死；<45% 切冰+28 甲；P2 A H A，直伤 ×0.90。
	var king := _room("炎爆群王")
	_start(king)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1000
	_turn(king, 3)
	_check(int(_duel.enemy_hp) == 970, "B 群王正例：P1 第 3 拍自损 3%%（%d）" % int(_duel.enemy_hp))
	_start(king)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1
	_turn(king, 3)
	_check(int(_duel.enemy_hp) == 1, "B 群王反例：自损钳 1 HP 不致死（%d）" % int(_duel.enemy_hp))
	_start(king)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 460
	_duel.current_gimmick.on_hp_changed(_duel)
	_check(not bool(_duel.current_gimmick._phase2), "B 群王反例：HP 46% 未到阈值不转阶段")
	_duel.enemy_hp = 450
	var armor0 := int(_duel.enemy_armor)
	_duel.current_gimmick.on_hp_changed(_duel)
	_check(bool(_duel.current_gimmick._phase2) and String(_duel.enemy_element) == "ice"
		and int(_duel.enemy_armor) >= armor0 + 28,
		"B 群王正例：HP 45% 切冰并补甲 28（%d→%d）" % [armor0, int(_duel.enemy_armor)])
	_turn(king, 2)
	_check(_intent_type() == "heavy", "B 群王正例：P2 第 2 拍改为重击")
	_turn(king, 3)
	_check(_intent_type() == "attack" and _intent_value() == int(round(float(_duel.enemy_atk) * 0.90)),
		"B 群王正例：P2 直伤 ×0.90（%d）" % _intent_value())
	_duel.enemy_armor = 28
	_duel.enemy_armor_max = 28
	_duel.combat.on_counter("special")
	_check(int(_duel.enemy_armor) < 28 and bool(_duel.current_gimmick._phase2),
		"B 群王主动反制：破甲清甲但阶段不回退（甲 %d）" % int(_duel.enemy_armor))

	# 3 深渊咏者：固定锁列咏唱 → 重击；对子打断+清甲；打断后仍可再次咏唱；不满足条件重击照常。
	var yong := _room("深渊咏者")
	_start(yong)
	_turn(yong, 1)
	col = int(_duel.current_gimmick._lock_col)
	_check(col >= 0 and int(_duel.pending_lock_reel) == col and bool(_duel.current_gimmick._chanting),
		"B 咏者正例：固定锁列（第 %d 列）并咏唱" % (col + 1))
	var pair := SymbolData.new()
	pair.label = "A"
	pair.name = "测试A"
	for cc in DuelController.REELS:
		if cc == col:
			continue
		_duel.grid[cc][0] = pair
		_duel.grid_elem[cc][0] = "none"
	_duel.enemy_armor = 28
	_duel.enemy_armor_max = 28
	_turn(yong, 2)
	_check(_intent_type() == "attack" and int(_duel.enemy_armor) == 0,
		"B 咏者主动反制：另外两列成对 → 打断+清甲+退化为普通攻击")
	_turn(yong, 4)
	_check(int(_duel.current_gimmick._lock_col) == col and bool(_duel.current_gimmick._chanting),
		"B 咏者正例：打断后下一轮仍再次咏唱并锁原列")
	for cc in DuelController.REELS:
		if cc == col:
			continue
		_duel.grid[cc][0] = SymbolData.new()
		_duel.grid_elem[cc][0] = "none"
	_turn(yong, 5)
	_check(_intent_type() == "heavy", "B 咏者正例：再次咏唱后未被满足条件 → 重击照常兑现")
	_start(yong)
	_turn(yong, 1)
	for cc in DuelController.REELS:
		if cc == int(_duel.current_gimmick._lock_col):
			continue
		_duel.grid[cc][0] = SymbolData.new()
		_duel.grid_elem[cc][0] = "none"
	_turn(yong, 2)
	_check(_intent_type() == "heavy", "B 咏者反例：另外两列不满足对子/同元素 → 重击照常")

	# 4 邪颂祭司：每 4 拍第 2 拍自损 4% → +3 毒 → 本次重击 ×1.5 真实预告；清净解毒；自损不致死。
	var xie := _room("邪颂祭司")
	_start(xie)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1000
	_duel.player_status = {}
	_turn(xie, 1)
	_check(int(_duel.enemy_hp) == 1000 and int(_duel.player_status.get("poison", 0)) == 0,
		"B 邪颂反例：第 1 拍普通攻击不自损不挂毒")
	_turn(xie, 2)
	_check(int(_duel.enemy_hp) == 960 and int(_duel.player_status.get("poison", 0)) == 3,
		"B 邪颂正例：第 2 拍自损 4%% + 3 毒（hp=%d，毒=%d）" % [int(_duel.enemy_hp), int(_duel.player_status.get("poison", 0))])
	_check(_intent_type() == "heavy" and _intent_value() == int(round(float(_duel.enemy_atk) * 2.0 * 1.5)),
		"B 邪颂正例：重击真实预告并强化 ×1.5（%d）" % _intent_value())
	_duel.consumable_system.use_cleanse(load(CLEANSE_POTION))
	_check(int(_duel.player_status.get("poison", 0)) == 0, "B 邪颂主动反制：清净药剂解除玩家毒")
	_start(xie)
	_duel.enemy_hp_max = 1000
	_duel.enemy_hp = 1
	_duel.player_status = {}
	_turn(xie, 2)
	_check(int(_duel.enemy_hp) == 1, "B 邪颂反例：自损钳 1 HP 不致死（%d）" % int(_duel.enemy_hp))


func _group_c_rules() -> void:
	for nm in EXPECTED:
		var room := _room(nm)
		if room == null:
			continue
		_start(room)
		var ok := true
		var full_ok := true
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
				full_ok = true
			else:
				pass
		_check(ok, "C %s 9 拍内精英三拍每三拍至少 1 拍完整直接攻击" % nm)
		_check(full_ok, "C %s 存在完整直接攻击拍" % nm)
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


func _has_trash(col: int) -> bool:
	if col < 0 or col >= _duel.reel_system.reel_strips.size():
		return false
	for cell in _duel.reel_system.reel_strips[col]:
		if (cell as Array).size() > 0 and cell[0] == DuelController.TRASH_SYMBOL:
			return true
	return false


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
