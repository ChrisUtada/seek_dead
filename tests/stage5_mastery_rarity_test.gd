extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# 阶段5（2026-11-30）：熟练边界 / D5 16 把审计 / D7 稀有度门槛（装备位口径）/ 无倒挂表
#
# 口径：
#   - A：武器熟练只产生数值铭印；卸下休眠、重装恢复；槽位成长与武器熟练分离；
#        重复正式武器按 BALANCE.loot_duplicate_mastery 转熟练；归档不成长。
#   - B：只扫描，不新建资源。D5 表 16 行逐把核对资源存在 / base_pattern_id /
#        unlock_paths / 自身可参与；死签名资源为 0（SIG02 已 retired）。
#   - C：min_weapon_rarity 只看 selected_loadout（装备位）稀有度；技能、精华、异常格
#        与手牌分配不参与。C4 全部用真实构筑 + 真实转轮手牌，不用合成手牌。
#   - D：按元素族输出 common 与 uncommon/rare/epic 对照；倒挂只记录，不改数值。
# ============================================================================

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")

const WEAPON_DIR := "res://resources/weapon_templates/"
const PATTERN_DIR := "res://resources/patterns/"

const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const MACE := "res://resources/weapon_templates/mace.tres"
const FLINTLOCK := "res://resources/weapon_templates/flintlock.tres"
const CINDER_SABER := "res://resources/weapon_templates/cinder_saber.tres"
const ACOLYTE_BLADE := "res://resources/weapon_templates/acolyte_blade.tres"
const GLOOM_SABER := "res://resources/weapon_templates/gloom_saber.tres"
const VENOM_SICKLE := "res://resources/weapon_templates/venom_sickle.tres"
const FROST_DAGGER := "res://resources/weapon_templates/frost_dagger.tres"
const BATTLE_AXE := "res://resources/weapon_templates/battle_axe.tres"
const POISON_DAGGER := "res://resources/weapon_templates/poison_dagger.tres"
const SHADOW_DAGGER := "res://resources/weapon_templates/shadow_dagger.tres"
const DAWN_BOW := "res://resources/weapon_templates/dawn_bow.tres"
const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const HOLY_SWORD := "res://resources/weapon_templates/holy_sword.tres"
const NIGHT_SCYTHE := "res://resources/weapon_templates/night_scythe.tres"
const PLAGUE_REAPER := "res://resources/weapon_templates/plague_reaper.tres"
const ARCHIVED_WEAPON := "res://resources/weapon_templates/abyss_scythe.tres"

const SKILL_IRON_WALL := "res://resources/skills/iron_wall.tres"
const SKILL_FIRE_BREATH := "res://resources/skills/fire_breath.tres"
const SKILL_AEGIS := "res://resources/skills/aegis.tres"
const SKILL_VENOM_BOLT := "res://resources/skills/venom_bolt.tres"
const SKILL_RADIANT_LANCE := "res://resources/skills/radiant_lance.tres"
const SKILL_SHADOW_BOLT := "res://resources/skills/shadow_bolt.tres"
const SKILL_RAGE := "res://resources/skills/rage.tres"
const SKILL_METEOR := "res://resources/skills/meteor_judgment.tres"
const SKILL_STONE_SHOT := "res://resources/skills/stone_shot.tres"

const W07 := "res://resources/patterns/w07_enhanced_ember.tres"
const S02 := "res://resources/patterns/s02_frostfire_dual.tres"

const SAMPLE_ROUNDS := 600

# 正式池 30 把：10 common + 8 uncommon + 7 rare + 5 epic（2026-12-02 稀有度结构批）。
const POOL := [
	{"id": "acolyte_blade", "rarity": "common"},
	{"id": "cinder_saber", "rarity": "common"},
	{"id": "executioner_axe", "rarity": "common"},
	{"id": "flintlock", "rarity": "common"},
	{"id": "frost_dagger", "rarity": "common"},
	{"id": "gloom_saber", "rarity": "common"},
	{"id": "iron_sword", "rarity": "common"},
	{"id": "mace", "rarity": "common"},
	{"id": "plague_reaper", "rarity": "rare"},
	{"id": "venom_sickle", "rarity": "common"},
	{"id": "abyss_staff", "rarity": "uncommon"},
	{"id": "battle_axe", "rarity": "uncommon"},
	{"id": "cinder_cleaver", "rarity": "uncommon"},
	{"id": "dawn_bow", "rarity": "uncommon"},
	{"id": "frozen_spear", "rarity": "uncommon"},
	{"id": "miasma_staff", "rarity": "uncommon"},
	{"id": "poison_dagger", "rarity": "uncommon"},
	{"id": "shadow_dagger", "rarity": "uncommon"},
	{"id": "eclipse_blade", "rarity": "epic"},
	{"id": "fire_sword", "rarity": "rare"},
	{"id": "holy_sword", "rarity": "rare"},
	{"id": "ice_gun", "rarity": "rare"},
	{"id": "ice_staff", "rarity": "rare"},
	{"id": "night_scythe", "rarity": "rare"},
	{"id": "venom_queen", "rarity": "epic"},
	{"id": "absolute_zero", "rarity": "epic"},
	{"id": "flame_staff", "rarity": "epic"},
	{"id": "glacier_greatsword", "rarity": "common"},
	{"id": "inferno_axe", "rarity": "rare"},
	{"id": "sunforged_blade", "rarity": "epic"},
]

# D5 保证表（design baseline §D5）：16 把签名保留，但签名与稀有度解耦（2026-12-03）。
# 口径：降档对象为火/冰冗余 epic（inferno_axe / glacier_greatsword → rare），
# eclipse_blade / venom_queen 回 epic；executioner_axe 仍为 common（2026-12-03：毒系 rare 空档修正后
# plague_reaper 回 rare、glacier_greatsword 降 common），
# 专属签名资源继续有效；稀有度列只用于输出对照，不再作为「rare/epic 才配签名」的前置。
# 2026-12-03 补齐第 15、16 条：cinder_cleaver / frozen_spear（uncommon，两条中档签名）。
const D5 := [
	{"id": "fire_sword", "rarity": "rare", "sig": "SIG_W01_FIRESWORD"},
	{"id": "flame_staff", "rarity": "epic", "sig": "SIG_W01_FLAMESTAFF"},
	{"id": "inferno_axe", "rarity": "rare", "sig": "SIG_W01_INFERNO"},
	{"id": "ice_staff", "rarity": "rare", "sig": "SIG_W02_ICESTAFF"},
	{"id": "ice_gun", "rarity": "rare", "sig": "SIG_W02_ICEGUN"},
	{"id": "absolute_zero", "rarity": "epic", "sig": "SIG_W02_ZERO"},
	{"id": "glacier_greatsword", "rarity": "common", "sig": "SIG_W02_GLACIER"},
	{"id": "venom_queen", "rarity": "epic", "sig": "SIG_W03_VENOMQUEEN"},
	{"id": "plague_reaper", "rarity": "rare", "sig": "SIG_W03_REAPER"},
	{"id": "holy_sword", "rarity": "rare", "sig": "SIG_W04_HOLYSWORD"},
	{"id": "sunforged_blade", "rarity": "epic", "sig": "SIG_W04_SUNFORGED"},
	{"id": "night_scythe", "rarity": "rare", "sig": "SIG_W05_NIGHT"},
	{"id": "eclipse_blade", "rarity": "epic", "sig": "SIG_W05_ECLIPSE"},
	{"id": "executioner_axe", "rarity": "common", "sig": "SIG_W06_EXECAXE"},
	{"id": "cinder_cleaver", "rarity": "uncommon", "sig": "SIG_W01_CINDERCLEAVER"},
	{"id": "frozen_spear", "rarity": "uncommon", "sig": "SIG_W02_FROZENSPEAR"},
]

# C4 真实构筑：每条 T 一组“两把全 common + 对应技能”，以及门禁同款 uncommon+common 构筑。
const T_CASES := [
	{"id": "T04", "pattern": "T04", "common": [IRON_SWORD, MACE],
		"skill": SKILL_IRON_WALL, "official": [BATTLE_AXE, IRON_SWORD]},
	{"id": "T05", "pattern": "T05", "common": [CINDER_SABER, IRON_SWORD],
		"skill": SKILL_FIRE_BREATH, "official": [CINDER_SABER, BATTLE_AXE]},
	{"id": "T06", "pattern": "T06", "common": [IRON_SWORD, MACE],
		"skill": SKILL_AEGIS, "official": [BATTLE_AXE, IRON_SWORD]},
	{"id": "T07", "pattern": "T07", "common": [VENOM_SICKLE, IRON_SWORD],
		"skill": SKILL_VENOM_BOLT, "official": [PLAGUE_REAPER, POISON_DAGGER]},
	{"id": "T08", "pattern": "T08", "common": [ACOLYTE_BLADE, IRON_SWORD],
		"skill": SKILL_RADIANT_LANCE, "official": [HOLY_SWORD, DAWN_BOW]},
	{"id": "T09", "pattern": "T09", "common": [GLOOM_SABER, IRON_SWORD],
		"skill": SKILL_SHADOW_BOLT, "official": [NIGHT_SCYTHE, SHADOW_DAGGER]},
	{"id": "T10", "pattern": "T10", "common": [IRON_SWORD, MACE],
		"skill": SKILL_RAGE, "official": [BATTLE_AXE, IRON_SWORD]},
	{"id": "T11", "pattern": "T11", "common": [IRON_SWORD, MACE],
		"skill": SKILL_METEOR, "official": [PLAGUE_REAPER, POISON_DAGGER]},
	{"id": "T12", "pattern": "T12", "common": [IRON_SWORD, MACE],
		"skill": SKILL_STONE_SHOT, "official": [HOLY_SWORD, DAWN_BOW]},
]

const RANK := {"common": 0, "uncommon": 1, "rare": 2, "epic": 3}

var _checks := 0
var _fails := 0
var _group_checks := 0
var _group_fails := 0
var _duel
var _rng := RandomNumberGenerator.new()

# B 扫描用的卡池与当前目标武器
var _pool_cards: Array = []
var _target_id := ""


func _ready() -> void:
	seed(20261130)
	await _run()
	print("STAGE5|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	_group_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		_group_fails += 1
		print("FAIL  " + msg)


func _begin_group(name: String) -> void:
	_group_checks = 0
	_group_fails = 0
	print("=== 阶段5 %s ===" % name)


func _end_group(name: String) -> void:
	print("STAGE5|%s|RESULT %s (checks=%d fails=%d)" % [
		name, "PASS" if _group_fails == 0 else "FAIL", _group_checks, _group_fails])


func _run() -> void:
	_duel = await _boot()
	if _duel == null:
		_check(false, "战斗场景可实例化")
		return
	_rng.seed = 20261130
	await _test_a_mastery()
	await _test_b_d5_audit()
	await _test_c_rarity_gate()
	_test_d_no_inversion()
	_rng.seed = 20261130


func _boot():
	var duel = load("res://scenes/duel/duel.tscn").instantiate()
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.selected_consumables.clear()
	duel.selected_skills.clear()
	duel.growth.perk_ids.clear()
	duel._reward_system.run_power_bonus = 0
	duel.enemy_hp = 999999
	duel.player_hp = 999999
	duel.player_hp_max = 999999
	return duel


func _equip(weapons: Array, skills: Array = []) -> void:
	_duel.selected_skills.clear()
	for sk in skills:
		_duel.selected_skills.append(String(sk))
	_duel.selected_loadout.clear()
	for w in weapons:
		_duel.selected_loadout.append(String(w))
	_duel.selected_charms.clear()
	_duel._confirm_loadout()
	# 2026-12-11 夹具迁移：节点模式下不再自动开首房，按资源路径直接进战斗房。
	TestRooms.start_battle(_duel)
	_duel._build_pool(_duel.selected_loadout)
	_duel.frozen_cols.clear()
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_chaos = false


# 从真实转轮带每列随机取一格（与官方门禁同口径）。
func _draw_from_strips() -> void:
	_duel.reel_system.build_strips()
	var strips: Array = _duel.reel_system.reel_strips
	for c in 3:
		var strip: Array = strips[c] if strips.size() > c else []
		if strip.is_empty():
			continue
		var cell: Array = strip[_rng.randi_range(0, strip.size() - 1)]
		_duel.grid[c][0] = cell[0]
		_duel.grid_elem[c][0] = String(cell[1]) if cell.size() > 1 else "none"
		var src := String(cell[2]) if cell.size() > 2 else ""
		_duel.reel_system._set_grid_src(c, 0, src)


func _rule_without_gate(rule: Dictionary) -> Dictionary:
	var r: Dictionary = rule.duplicate(true)
	r.erase("min_weapon_rarity")
	return r


func _loadout_rarities() -> Array:
	var out: Array = []
	for p in _duel.selected_loadout:
		var wd = load(String(p))
		if wd != null:
			out.append(String(wd.rarity))
	return out


# ---------------------------------------------------------------------------
# A · D6 武器熟练边界
# ---------------------------------------------------------------------------
func _test_a_mastery() -> void:
	_begin_group("A 熟练边界")
	_test_a1_numeric_only()
	_test_a2_w07_fixed()
	_test_a3_weapon_owned()
	_test_a4_slot_separation()
	_test_a5_duplicate_rarity()
	_test_a6_contract()
	_end_group("A")


func _test_a1_numeric_only() -> void:
	_equip([BATTLE_AXE, IRON_SWORD])
	var m = _duel.mastery
	_check(int(m.grant_points(BATTLE_AXE, 3)) == 3, "A1 熟练升级只累计点数（+3）")
	_check(int(m.r_level(BATTLE_AXE)) == 2, "A1 累计 3 点达到 R2")
	var choices: Array = m.imprint_choices(BATTLE_AXE)
	var ids: Array = []
	for c in choices:
		ids.append(String(c["id"]))
	var allowed := ["forge", "tune", "calibrate", "tyrant"]
	var all_numeric := not ids.is_empty()
	for id in ids:
		if not allowed.has(String(id)):
			all_numeric = false
	_check(all_numeric, "A1 铭印候选只含数值铭印（%s）" % str(ids))
	_check(not m.choose(BATTLE_AXE, "form"), "A1 不存在「形态」铭印分支")
	_check(not m.choose(BATTLE_AXE, "variant"), "A1 不存在「变体」铭印分支")
	_check(not m.choose(BATTLE_AXE, "w07_branch"), "A1 不存在 W07 分支铭印")
	_check(not m.choose(BATTLE_AXE, "skill_tree"), "A1 不存在独立技能树")
	var pick := String(ids[0]) if not ids.is_empty() else "forge"
	var atk_before := int(_duel.weapon_power(BATTLE_AXE))
	_check(m.choose(BATTLE_AXE, pick), "A1 合法数值铭印可选取（%s）" % pick)
	var keys: Array = (m.imprints[BATTLE_AXE] as Dictionary).keys()
	var keys_ok := true
	for k in keys:
		if not allowed.has(String(k)):
			keys_ok = false
	_check(keys_ok, "A1 铭印账本只写数值键（%s）" % str(keys))
	if pick == "forge":
		var stp_a: int = maxi(4, int(ceil(float(load(BATTLE_AXE).base_power) * 0.25)))
		_check(int(_duel.weapon_power(BATTLE_AXE)) == atk_before + stp_a,
			"Sprint 2B A1 锋铸只按基础攻 +25%% 折算（+%d）" % stp_a)
	else:
		_check(not (m.imprints[BATTLE_AXE] as Dictionary).is_empty(),
			"A1 非锋铸铭印只写数值账本")
	var wd = load(BATTLE_AXE)
	_check(wd.get("variant") == null and wd.get("form") == null and wd.get("shape") == null,
		"A1 升级不产生新武器/形态/变体字段")


func _test_a2_w07_fixed() -> void:
	var w7 = load(W07)
	_check(w7 != null and String(w7.effect_id) == "flame_resonance", "A2 W07 效果为烈焰共鸣")
	_check(float(w7.effect_params.get("damage_mult", -1.0)) == 1.0, "A2 W07 不追加直伤（×1.00）")
	_check(int(w7.effect_params.get("burn_extra", 0)) == 1, "A2 W07 固定燃烧 +1")
	var only_two := (w7.effect_params as Dictionary).size() == 2
	_check(only_two, "A2 W07 无额外消耗/分支参数（%s）" % str(w7.effect_params))
	# 熟练升级后 W07 资源仍逐字不变（共享资源不被熟练写入）
	_equip([IRON_SWORD, MACE])
	var m = _duel.mastery
	m.grant_points(IRON_SWORD, 12)
	var again = load(W07)
	_check(float(again.effect_params.get("damage_mult", -1.0)) == 1.0
		and int(again.effect_params.get("burn_extra", 0)) == 1
		and (again.effect_params as Dictionary).size() == 2,
		"A2 熟练升级不写 W07 资源")


func _test_a3_weapon_owned() -> void:
	_equip([VENOM_SICKLE, IRON_SWORD])
	var m = _duel.mastery
	m.grant_points(VENOM_SICKLE, 3)
	var before := int(m.mastery.get(VENOM_SICKLE, 0))
	var tune_sym := ""
	var tgt: Dictionary = m.tune_target(VENOM_SICKLE)
	if not tgt.is_empty():
		tune_sym = String(tgt["sym"])
		m.choose(VENOM_SICKLE, "tune", tune_sym)
	var tune_before: float = 0.0
	if tune_sym != "":
		tune_before = float(m.tune_bonus(VENOM_SICKLE, tune_sym))
	# 卸下（原位换成另一把），熟练留在旧武器上，新武器从 0 开始
	_check(_duel.replace_weapon_at_slot(0, FLINTLOCK), "A3 可原位换下武器")
	_check(int(m.mastery.get(VENOM_SICKLE, 0)) == before, "A3 卸下后旧武器熟练值不变")
	_check(int(m.mastery.get(FLINTLOCK, 0)) == 0 and int(m.r_level(FLINTLOCK)) == 1,
		"A3 换上的武器从 0 开始（不转移熟练）")
	_check(m.tune_bonus(VENOM_SICKLE, tune_sym) == tune_before if tune_sym != "" else true,
		"A3 调律仍记在旧武器路径上")
	_duel.reel_system.build_strips()
	_check(not _strips_contain("viper_lash") and not _strips_contain("venom_bite"),
		"A3 卸下后旧武器符号离场（效果休眠）")
	# 重新装备：熟练值不变、效果恢复
	_check(_duel.replace_weapon_at_slot(0, VENOM_SICKLE), "A3 可重新装回武器")
	_check(int(m.mastery.get(VENOM_SICKLE, 0)) == before, "A3 卸下再装回熟练值不变")
	_check(m.tune_bonus(VENOM_SICKLE, tune_sym) == tune_before if tune_sym != "" else true,
		"A3 调律效果恢复")
	_duel.reel_system.build_strips()
	_check(_strips_contain("viper_lash") or _strips_contain("venom_bite"),
		"A3 重新装备后符号回到转轮（效果恢复）")


func _test_a4_slot_separation() -> void:
	_equip([BATTLE_AXE, IRON_SWORD])
	var m = _duel.mastery
	m.grant_points(BATTLE_AXE, 3)
	_check(m.choose(BATTLE_AXE, "forge"), "A4 通用铭印写入槽位")
	_check(int(_duel.weapon_slots.count(0, "forge")) == 1, "A4 槽位 0 锋铸计数 =1")
	_check(int(m.imprints.get(BATTLE_AXE, {}).get("forge", 0)) == 0,
		"A4 武器熟练账本不记通用铭印")
	_check(int(m._imprint_count(BATTLE_AXE, "forge")) == 1,
		"A4 通用铭印计数只从槽位读")
	var axe_pow := int(_duel.weapon_power(BATTLE_AXE))
	var stp_b: int = maxi(4, int(ceil(float(load(BATTLE_AXE).base_power) * 0.25)))
	_check(axe_pow == int((load(BATTLE_AXE) as WeaponData).base_power) + stp_b,
		"Sprint 2B A4 锋铸折算加成生效于当前槽武器（+%d）" % stp_b)
	# 换武器：槽位成长留在槽位并继承；武器熟练不跟过去
	_check(_duel.replace_weapon_at_slot(0, FIRE_SWORD), "A4 可换武器")
	_check(int(_duel.weapon_slots.count(0, "forge")) == 1, "A4 换武器后槽位锋铸不变")
	var stp_f: int = maxi(4, int(ceil(float(load(FIRE_SWORD).base_power) * 0.25)))
	_check(int(_duel.weapon_power(FIRE_SWORD)) == int((load(FIRE_SWORD) as WeaponData).base_power) + stp_f,
		"A4 新武器继承槽位成长并按其 base_power 折算（+%d）" % stp_f)
	_check(int(m.mastery.get(FIRE_SWORD, 0)) == 0 and int(m.r_level(FIRE_SWORD)) == 1,
		"A4 新武器不继承旧武器熟练")


func _test_a5_duplicate_rarity() -> void:
	_equip([IRON_SWORD, BATTLE_AXE])
	var m = _duel.mastery
	var probes := [
		{"path": IRON_SWORD, "rarity": "common"},
		{"path": BATTLE_AXE, "rarity": "uncommon"},
		{"path": FIRE_SWORD, "rarity": "rare"},
		{"path": "res://resources/weapon_templates/flame_staff.tres", "rarity": "epic"},
	]
	for probe in probes:
		var path := String(probe["path"])
		var rarity := String(probe["rarity"])
		var expect := int(DuelController.BALANCE.loot_duplicate_mastery.get(rarity, 0))
		var before := int(m.mastery.get(path, 0))
		var res: Dictionary = _duel._reward_system._apply_loot_option(
			{"kind": "item", "grant": "mastery", "path": path, "mastery": expect})
		_check(bool(res.get("ok", false)) and int(m.mastery.get(path, 0)) == before + expect,
			"A5 重复 %s（%s）按稀有度转熟练 +%d" % [path.get_file().get_basename(), rarity, expect])
		var bad: Dictionary = _duel._reward_system._apply_loot_option(
			{"kind": "item", "grant": "mastery", "path": path, "mastery": expect + 1})
		_check(not bool(bad.get("ok", true))
			and String(bad.get("reason", "")) == "mastery_rarity_mismatch",
			"A5 %s 品质口径不符被拒（mastery_rarity_mismatch）" % rarity)
	# 归档武器不成长
	var arch_before := int(m.mastery.get(ARCHIVED_WEAPON, 0))
	_check(int(m.grant_points(ARCHIVED_WEAPON, 2)) == 0, "A5 归档武器 grant_points 返回 0")
	_check(int(m.mastery.get(ARCHIVED_WEAPON, 0)) == arch_before, "A5 归档武器不新增熟练")
	# R4 后重复转化截断
	m.mastery[IRON_SWORD] = 12
	_check(int(m.grant_points(IRON_SWORD, 3)) == 0, "A5 满 R4 后重复转化返回 0")
	_check(int(m.mastery[IRON_SWORD]) == 12, "A5 满 R4 后不再累加隐藏点数")


func _test_a6_contract() -> void:
	_equip([BATTLE_AXE, IRON_SWORD])
	var m = _duel.mastery
	var loadout_before: Array = _duel.selected_loadout.duplicate()
	m.grant_points(BATTLE_AXE, 7)
	var slots_before: Array = _duel.weapon_slots.snapshot()
	# 合同1：升级不产生任何新武器/形态/变体字段
	var keys_ok := true
	for path in m.imprints:
		for k in (m.imprints[path] as Dictionary).keys():
			if not ["forge", "tune", "calibrate", "tyrant"].has(String(k)):
				keys_ok = false
	_check(keys_ok, "A6-1 熟练账本无新字段（只 forge/tune/calibrate/tyrant）")
	var mastery_int_only := true
	for path in m.mastery:
		if not (m.mastery[path] is int):
			mastery_int_only = false
	_check(mastery_int_only, "A6-1 熟练值均为整数，不夹带形态/变体对象")
	_check((_duel.selected_loadout as Array) == loadout_before, "A6-1 升级不新增/替换武器")
	# 合同2：卸下再装回，熟练值不变、效果恢复
	var before := int(m.mastery.get(BATTLE_AXE, 0))
	_duel.replace_weapon_at_slot(0, FLINTLOCK)
	var mid := int(m.mastery.get(BATTLE_AXE, 0))
	_duel.replace_weapon_at_slot(0, BATTLE_AXE)
	_check(mid == before and int(m.mastery.get(BATTLE_AXE, 0)) == before,
		"A6-2 卸下再装回熟练值不变")
	# 合同3：换武器后旧武器不变、新武器从 0
	_duel.replace_weapon_at_slot(0, FIRE_SWORD)
	_check(int(m.mastery.get(BATTLE_AXE, 0)) == before, "A6-3 旧武器熟练不变")
	_check(int(m.mastery.get(FIRE_SWORD, 0)) == 0, "A6-3 新武器从 0 开始")
	# 合同4：归档武器被拒（mastery_archived）
	var reason := String(_duel._reward_system._draft_resolver._preflight_effect(
		"mastery_gain", {"path": ARCHIVED_WEAPON, "amount": 1}))
	_check(reason == "mastery_archived", "A6-4 归档武器预检拒绝（%s）" % reason)
	# 合同5：换武器前后槽位等级不变
	_check(_duel.weapon_slots.snapshot() == slots_before, "A6-5 换武器前后槽位成长不变")


func _strips_contain(sym_id: String) -> bool:
	var want := "res://resources/symbols/%s.tres" % sym_id
	for c in _duel.reel_system.reel_strips:
		for cell in (c as Array):
			if cell.size() > 0 and cell[0] != null \
					and String(cell[0].resource_path) == want:
				return true
	return false


# ---------------------------------------------------------------------------
# B · D5 16 把保证审计（只扫描）
# ---------------------------------------------------------------------------
func _test_b_d5_audit() -> void:
	_begin_group("B D5 审计")
	# B1 正式池数量
	var counts := {"common": 0, "uncommon": 0, "rare": 0, "epic": 0}
	var weapon_ok := true
	for row in POOL:
		var wd = load(WEAPON_DIR + String(row["id"]) + ".tres")
		if wd == null or String(wd.rarity) != String(row["rarity"]):
			weapon_ok = false
			continue
		counts[String(row["rarity"])] += 1
	_check(weapon_ok and POOL.size() == 30, "B1 正式池 30 把资源与稀有度齐备")
	_check(int(counts["common"]) == 10 and int(counts["uncommon"]) == 8
		and int(counts["rare"]) == 7 and int(counts["epic"]) == 5,
		"B1 稀有度构成 = 10/8/7/5（%s）" % str(counts))
	# B3 死签名资源（2026-12-03：SIG02 已移入 retired 轨，签名轨不再允许空 base_pattern_id）
	var dead: Array = []
	for p in _duel._pattern_system.all_patterns():
		if String(p.track) == "signature" and String(p.get("base_pattern_id")) == "":
			dead.append(String(p.id))
	dead.sort()
	_check(dead.is_empty(), "B3 签名轨无死资源（空 base_pattern_id）：%s" % str(dead))
	# C2（Sprint 2A）：活跃签名轨为 0；17 条签名资源保留且 track=retired（其中 16 条 key_paths 仍指正式池未归档武器）。
	var sigs: Array = _duel._pattern_system.by_track("signature")
	var pool_paths := {}
	for row in POOL:
		pool_paths[WEAPON_DIR + String(row["id"]) + ".tres"] = true
	var bad_base: Array[String] = []
	var bad_weapon: Array[String] = []
	var retired_sig_rows: Array = []
	for ap in _duel._pattern_system.all_patterns():
		if String(ap.id).begins_with("SIG_"):
			retired_sig_rows.append(ap)
	var meta_sigs: Array = []
	for rs in retired_sig_rows:
		if String(rs.id) != "SIG_W01_EMBER":
			meta_sigs.append(rs)
	for s in meta_sigs:
		var sid := String(s.id)
		if String(s.get("base_pattern_id")) == "":
			bad_base.append(sid)
		for kp in s.key_paths:
			var wd = load(String(kp))
			if not pool_paths.has(String(kp)) or wd == null or bool(wd.get("archived")):
				bad_weapon.append("%s->%s" % [sid, String(kp)])
				break
	_check(sigs.size() == 0 and retired_sig_rows.size() == 17 and meta_sigs.size() == 16,
		"Sprint 2A C2 活跃签名轨 0 条，签名资源保留 17 条（活跃 %d / 资源 %d / 正式 16）" % [
			sigs.size(), retired_sig_rows.size(), meta_sigs.size()])
	_check(bad_base.is_empty(), "C2 16 条签名 base_pattern_id 均非空（异常 %s）" % str(bad_base))
	_check(bad_weapon.is_empty(), "C2 16 条签名 key_paths 均指向正式池且 archived=false（异常 %s）" % str(bad_weapon))
	# B1/B2/B4 逐把（2026-12-03：D5 16 把全部有专属签名资源，不再登记缺失）
	_pool_cards = _build_pool_cards()
	var reachable := 0
	var missing: Array = []
	for row in D5:
		var wid := String(row["id"])
		var wpath := WEAPON_DIR + wid + ".tres"
		var sig_id := String(row["sig"])
		var pat = _duel._pattern_system.get_pattern(sig_id)
		var path_txt := "—（资源缺失）"
		var reach := false
		var base_ok := false
		var unlock_ok := false
		if pat != null:
			path_txt = String(pat.resource_path)
			base_ok = String(pat.get("base_pattern_id")) != ""
			for up in pat.unlock_paths:
				if String(up) == wpath:
					unlock_ok = true
					break
			_target_id = wid
			reach = base_ok and unlock_ok and _sig_reachable(pat)
		if reach:
			reachable += 1
		else:
			missing.append(sig_id)
		print("STAGE5|B|%s|%s|%s|%s|%s" % [
			wid, String(row["rarity"]), sig_id, path_txt,
			"可达" if reach else "缺失"])
		_check(pat != null, "B2 %s 的组合资源存在（%s）" % [wid, sig_id])
		if pat != null:
			_check(base_ok, "B2 %s base_pattern_id 非空" % wid)
			_check(unlock_ok, "B2 %s unlock_paths 含该武器" % wid)
			_check(reach, "B2 %s 条件可被该武器满足（可达）" % wid)
	_check(reachable == 16, "B2 D5 可达 = 16 把（实测 %d）" % reachable)
	_check(missing.is_empty(), "B2 D5 缺失 = 0 个签名（实测 %s）" % str(missing))
	# B5 槽位冲突防复发（2026-12-01）：基础牌谱若靠 2 条 unlock_paths（AND）解锁，
	# 而签名 key_paths 不在其中，则「签名武器 + 基础牌谱要求的武器」需要 ≥3 槽，
	# 基础牌谱永远无法与签名同场命中。除非 base 还有非空 unlock_tags 通道
	# （W04 的 element:light 即为此类），否则即为结构性不可达。
	var slot_conflicts: Array = []
	for row in D5:
		var pat = _duel._pattern_system.get_pattern(String(row["sig"]))
		if pat == null:
			continue
		var base = _duel._pattern_system.get_pattern(String(pat.get("base_pattern_id")))
		if base == null:
			continue
		var base_paths: Array = base.unlock_paths
		if base_paths.size() < 2:
			continue
		var key_covered := false
		for kp in pat.key_paths:
			if base_paths.has(String(kp)):
				key_covered = true
				break
		var has_tag_channel := not (base.unlock_tags as Array).is_empty() \
			and int(base.unlock_count) > 0
		if not key_covered and not has_tag_channel:
			slot_conflicts.append("%s<-%s(paths=%d)" % [
				String(pat.id), String(base.id), base_paths.size()])
	_check(slot_conflicts.is_empty(),
		"B5 无「基础牌谱 2 条 path 解锁把签名武器挤掉」的槽位冲突（异常 %s）"
			% str(slot_conflicts))
	print("STAGE5|B|SLOTCHECK|冲突=%s|说明=2-path 基础牌谱必须让 key_paths 命中或有 tags 通道" % [
		str(slot_conflicts)])
	print("STAGE5|B|SUMMARY|可达=%d|缺失=%s|说明=D5 16/16 全部可用" % [
		reachable, str(missing)])
	# B3 common 不要求专属组合；但降档后签名仍保留（签名与稀有度解耦，2026-12-02）。
	# 只有显式登记的降档 common 可以绑定签名，其余 common 必须无签名，防止以后默默新增。
	var decoupled_common_sigs: Array = []   # Sprint 2A：签名全部退役，不再按 key_paths 绑定 common 武器
	var bound_common: Array[String] = []
	for row in POOL:
		if String(row["rarity"]) != "common":
			continue
		var wid := String(row["id"])
		for sig in _duel._pattern_system.by_track("signature"):
			var bound := false
			for kp in sig.key_paths:
				if String(kp) == WEAPON_DIR + wid + ".tres":
					bound = true
					break
			if bound and not bound_common.has(wid):
				bound_common.append(wid)
	bound_common.sort()
	_check(bound_common == decoupled_common_sigs,
		"B3 common 与签名解耦：仅降档保留签名的 %s 绑定（实测 %s）"
			% [str(decoupled_common_sigs), str(bound_common)])
	_end_group("B")


func _build_pool_cards() -> Array:
	var cards: Array = []
	for row in POOL:
		var wid := String(row["id"])
		var wd = load(WEAPON_DIR + wid + ".tres")
		if wd == null:
			continue
		var well := String(wd.element)
		for sw in wd.symbols:
			if sw == null or sw.symbol == null:
				continue
			var sym = sw.symbol
			var elem := String(sym.element)
			if elem == "none":
				elem = well
			cards.append({
				"sym": sym,
				"element": elem,
				"source": wid,
				"source_kind": "weapon",
				"source_element": well,
				"weapon_rarity": String(wd.rarity),
				"equipped_weapon_rarities": [String(wd.rarity)],
				"valid": true,
			})
	return cards


# 条件可被目标武器自身参与地满足：对每个条件取候选，回溯出互不重复的完整分配，
# 且分配中至少一张牌来自目标武器。
func _sig_reachable(pat) -> bool:
	var conds: Array = (pat.match_rule as Dictionary).get("all", [])
	if conds.is_empty() or _pool_cards.is_empty():
		return false
	var cands: Array = []
	for cond in conds:
		var idxs: Array = []
		for i in range(_pool_cards.size()):
			if MATCHER._card_satisfies(_pool_cards[i], cond):
				idxs.append(i)
		if idxs.is_empty():
			return false
		cands.append(idxs)
	return _dfs_assign(cands, 0, {}, false)


func _dfs_assign(cands: Array, idx: int, used: Dictionary, hit_target: bool) -> bool:
	if idx >= cands.size():
		return hit_target
	for ci in (cands[idx] as Array):
		var i := int(ci)
		if used.has(i):
			continue
		used[i] = true
		var next_hit := hit_target or String((_pool_cards[i] as Dictionary)["source"]) == _target_id
		var ok := _dfs_assign(cands, idx + 1, used, next_hit)
		used.erase(i)
		if ok:
			return true
	return false


# ---------------------------------------------------------------------------
# C · D7 稀有度门槛（装备位口径）
# ---------------------------------------------------------------------------
func _test_c_rarity_gate() -> void:
	_begin_group("C 稀有度门槛")
	_test_c_static()
	await _test_c_all_common()
	await _test_c_official_equal()
	await _test_c_skill_not_counted()
	_test_c_missing_info_fail_closed()
	_end_group("C")


func _test_c_static() -> void:
	var legal := ["common", "uncommon", "rare", "epic"]
	var declared: Array = []
	var value_ok := true
	var cond_keys_ok := true
	for p in _duel._pattern_system.all_patterns():
		var rule: Dictionary = p.match_rule
		for cond in (rule.get("all", []) as Array):
			if (cond as Dictionary).has("min_weapon_rarity"):
				cond_keys_ok = false
		if rule.has("min_weapon_rarity"):
			declared.append(String(p.id))
			if not legal.has(String(rule["min_weapon_rarity"])):
				value_ok = false
	declared.sort()
	_check(value_ok, "C3 min_weapon_rarity 取值合法（common/uncommon/rare/epic）")
	_check(cond_keys_ok, "C3 该键只在规则级，未混入条件级")
	_check(declared == ["T04", "T05", "T06", "T07", "T08", "T09", "T10", "T11", "T12"],
		"C3 仅 T04–T12 九条资源声明门槛（%s）" % str(declared))
	# G/W/U/签名未声明
	var undeclared_ok := true
	for p in _duel._pattern_system.all_patterns():
		var track := String(p.track)
		if track in ["signature", "weapon_attack", "weapon_public", "anomaly"] \
				and (p.match_rule as Dictionary).has("min_weapon_rarity"):
			undeclared_ok = false
	_check(undeclared_ok, "C4 G/W/U/签名均未声明该键，行为不变")


func _test_c_all_common() -> void:
	for case in T_CASES:
		var pat = _duel._pattern_system.get_pattern(String(case["pattern"]))
		_equip(case["common"], [case["skill"]])
		var rarities := _loadout_rarities()
		var all_common := true
		for r in rarities:
			if String(r) != "common":
				all_common = false
		_check(all_common, "C4 %s 装备位确为全 common（%s）" % [case["id"], str(rarities)])
		var on_hits := 0
		var off_hits := 0
		var off_rule := _rule_without_gate(pat.match_rule)
		for i in range(SAMPLE_ROUNDS):
			_draw_from_strips()
			_duel.enemy_element = "none"
			_duel.enemy_armor = 0
			var cards: Array = MATCHER.cards_from_grid(_duel)
			if MATCHER.solve_rule(cards, pat.match_rule):
				on_hits += 1
			if MATCHER.solve_rule(cards, off_rule):
				off_hits += 1
		_check(on_hits == 0, "C4 %s 全 common 真实手牌 → 0 命中（%d/%d）" %
			[case["id"], on_hits, SAMPLE_ROUNDS])
		var sk_arch := bool(load(String(case["skill"])).get("archived"))
		if sk_arch:
			_check(off_hits == 0 and on_hits == 0, "C4 %s 绑定技能已软归档 → 符号离轮后 off_hits=0（%d）" % [case["id"], off_hits])
		else:
			_check(off_hits > 0, "C4 %s 去掉门槛后同手牌可命中（证明规则本身可凑，%d）" % [case["id"], off_hits])
		print("STAGE5|C|%s|ALLCOMMON|on=%d|off=%d" % [case["id"], on_hits, off_hits])


func _test_c_official_equal() -> void:
	# 一把 uncommon + 一把 common（门禁同款构筑）：逐手门槛开关结果必须完全一致。
	for case in T_CASES:
		var pat = _duel._pattern_system.get_pattern(String(case["pattern"]))
		_equip(case["official"], [case["skill"]])
		var rarities := _loadout_rarities()
		var has_high := false
		for r in rarities:
			if int(RANK.get(String(r), -1)) >= 1:
				has_high = true
		_check(has_high, "C4 %s 装备位含 uncommon+（%s）" % [case["id"], str(rarities)])
		var off_rule := _rule_without_gate(pat.match_rule)
		var on_hits := 0
		var off_hits := 0
		var mismatches := 0
		var cells_ok := true
		for i in range(SAMPLE_ROUNDS):
			_draw_from_strips()
			_duel.enemy_element = "none"
			_duel.enemy_armor = 0
			var cards: Array = MATCHER.cards_from_grid(_duel)
			# 装备位口径：每张牌的装备列表 = 本场两把已装备武器，不随哪一格来自哪把变化
			var eqs = cards[0].get("equipped_weapon_rarities", [])
			if not (eqs is Array) or (eqs as Array).size() != rarities.size():
				cells_ok = false
			var on := MATCHER.solve_rule(cards, pat.match_rule)
			var off := MATCHER.solve_rule(cards, off_rule)
			if on:
				on_hits += 1
			if off:
				off_hits += 1
			if on != off:
				mismatches += 1
		_check(cells_ok, "C4 %s 装备稀有度按装备位附着，不按格重复" % case["id"])
		_check(mismatches == 0, "C4 %s 门槛开关逐手一致（不一致 %d 手）" %
			[case["id"], mismatches])
		var sk_arch2 := bool(load(String(case["skill"])).get("archived"))
		_check(on_hits == off_hits and (off_hits > 0 or sk_arch2),
			"C4 %s 命中与现在一致（on=%d off=%d，归档=%s）" % [case["id"], on_hits, off_hits, str(sk_arch2)])
		print("STAGE5|C|%s|UNCOMMON|on=%d|off=%d|mismatch=%d" %
			[case["id"], on_hits, off_hits, mismatches])


func _test_c_skill_not_counted() -> void:
	# 两把 common + uncommon/rare 技能：技能稀有度不得让门槛通过。
	var cases := [
		{"id": "T05", "pattern": "T05", "weapons": [CINDER_SABER, IRON_SWORD],
			"skill": SKILL_FIRE_BREATH, "skill_rarity": "epic"},   # Sprint 3B：炎息升阶 Epic
		{"id": "T10", "pattern": "T10", "weapons": [IRON_SWORD, MACE],
			"skill": SKILL_RAGE, "skill_rarity": "uncommon"},
	]
	for case in cases:
		var pat = _duel._pattern_system.get_pattern(String(case["pattern"]))
		_equip(case["weapons"], [case["skill"]])
		var skill_rar = String((load(String(case["skill"])) as SkillData).rarity)
		_check(skill_rar == String(case["skill_rarity"]),
			"C4 %s 技能确为 %s 稀有度" % [case["id"], skill_rar])
		var off_rule := _rule_without_gate(pat.match_rule)
		var on_hits := 0
		var off_hits := 0
		for i in range(SAMPLE_ROUNDS):
			_draw_from_strips()
			_duel.enemy_element = "none"
			_duel.enemy_armor = 0
			var cards: Array = MATCHER.cards_from_grid(_duel)
			if MATCHER.solve_rule(cards, pat.match_rule):
				on_hits += 1
			if MATCHER.solve_rule(cards, off_rule):
				off_hits += 1
		_check(on_hits == 0, "C4 %s 两把 common + %s 技能 → 不命中（%d）" %
			[case["id"], skill_rar, on_hits])
		_check(off_hits > 0, "C4 %s 去掉门槛后同手牌可命中（%d）" % [case["id"], off_hits])
		print("STAGE5|C|%s|SKILLRARITY|on=%d|off=%d" % [case["id"], on_hits, off_hits])


func _test_c_missing_info_fail_closed() -> void:
	# 合成手牌若完全没有装备信息，显式门槛必须 fail-closed。
	var sym = load("res://resources/symbols/iron_slash.tres")
	var skill_sym = load("res://resources/skills/iron_wall.tres").symbol
	var cards := [
		{"sym": skill_sym, "element": "none", "source": "skill:iron_wall",
			"source_kind": "skill", "source_element": "none", "valid": true},
		{"sym": sym, "element": "none", "source": "iron_sword",
			"source_kind": "weapon", "source_element": "none", "valid": true},
		{"sym": sym, "element": "none", "source": "iron_sword",
			"source_kind": "weapon", "source_element": "none", "valid": true},
	]
	var pat = _duel._pattern_system.get_pattern("T04")
	_check(not MATCHER.solve_rule(cards, pat.match_rule),
		"C4 无装备信息时门槛 fail-closed")
	_check(MATCHER.solve_rule(cards, _rule_without_gate(pat.match_rule)),
		"C4 同一手牌去掉门槛可命中（对照）")


# ---------------------------------------------------------------------------
# D · 无倒挂数据表（只输出，不改数值）
# ---------------------------------------------------------------------------
func _test_d_no_inversion() -> void:
	_begin_group("D 无倒挂表")
	var families := {}
	for row in POOL:
		var wd = load(WEAPON_DIR + String(row["id"]) + ".tres")
		if wd == null:
			continue
		var fam := String(wd.element)
		if fam == "":
			fam = "none"
		if not families.has(fam):
			families[fam] = []
		var syms: Array = []
		var dmg_w := 0.0
		var total_w := 0.0
		for sw in wd.symbols:
			if sw == null or sw.symbol == null:
				continue
			var w := float(sw.weight)
			total_w += w
			var kind := String(sw.symbol.kind)
			if kind == "damage" or kind == "special":
				dmg_w += w
			syms.append("%s %.1f（%s）" % [
				String(sw.symbol.resource_path).get_file().get_basename(), w, kind])
		var sig := _sig_for_weapon(String(row["id"]))
		var sig_txt := "无（common 允许无专属）" if String(row["rarity"]) == "common" else \
			("无（uncommon 走通用路线）" if String(row["rarity"]) == "uncommon" else sig)
		var gate_txt := "可（uncommon+）" if int(RANK.get(String(row["rarity"]), -1)) >= 1 \
			else "不可（common）"
		families[fam].append({
			"id": String(row["id"]), "rarity": String(row["rarity"]),
			"atk": int(wd.base_power), "n": syms.size(), "total_w": total_w,
			"dmg_w": dmg_w, "syms": syms, "sig": sig_txt, "gate": gate_txt,
		})
	var fam_keys: Array = families.keys()
	fam_keys.sort()
	for fam in fam_keys:
		var rows: Array = families[fam]
		rows.sort_custom(func(a, b): return int(RANK.get(String(a["rarity"]), 0)) < int(RANK.get(String(b["rarity"]), 0)))
		for r in rows:
			print("STAGE5|D|%s|%s|%s|atk=%d|符号=%d（%s）|伤符权重=%.1f|专属=%s|T门槛=%s" % [
				fam, String(r["id"]), String(r["rarity"]), int(r["atk"]), int(r["n"]),
				" / ".join(r["syms"]), float(r["dmg_w"]), String(r["sig"]), String(r["gate"])])
		# D2：common 是否在同族基础攻击 / 伤害符号权重上最高（只记录）
		var c_atk := 0
		var h_atk := 0
		var c_w := 0.0
		var h_w := 0.0
		for r in rows:
			if String(r["rarity"]) == "common":
				c_atk = maxi(c_atk, int(r["atk"]))
				c_w = maxf(c_w, float(r["dmg_w"]))
			else:
				h_atk = maxi(h_atk, int(r["atk"]))
				h_w = maxf(h_w, float(r["dmg_w"]))
		var atk_flag := c_atk > h_atk
		var w_flag := c_w > h_w
		var verdict := "疑似倒挂（common 攻与伤符权重均最高）" if (atk_flag and w_flag) else "未见倒挂"
		print("STAGE5|D|%s|VERDICT|common最高攻=%s（%d/%d）|common最高伤符权重=%s（%.1f/%.1f）|%s" % [
			fam, "是" if atk_flag else "否", c_atk, h_atk,
			"是" if w_flag else "否", c_w, h_w, verdict])
		_check(rows.size() > 0, "D1 族 %s 有对照行（%d 把）" % [fam, rows.size()])
	_end_group("D")


func _sig_for_weapon(wid: String) -> String:
	var wpath := WEAPON_DIR + wid + ".tres"
	for row in D5:
		if String(row["id"]) != wid:
			continue
		var pat = _duel._pattern_system.get_pattern(String(row["sig"]))
		return String(row["sig"]) if pat != null else "缺失(%s)" % String(row["sig"])
	for sig in _duel._pattern_system.by_track("signature"):
		for kp in sig.key_paths:
			if String(kp) == wpath:
				return String(sig.id)
	return "—"
