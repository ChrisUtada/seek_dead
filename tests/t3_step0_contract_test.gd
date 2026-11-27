extends Node

# ============================================================================
# T3 Step 0 契约测试（2026-11-26）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3_step0_contract_test.tscn
# 覆盖（T3-0A Q1 / Q5）：
#   0A-1 铁誓共享符号：mace 产出的铁誓牌判 weapon；技能位铁誓牌判 skill
#   0A-2 T04：仅 mace 的铁誓牌不能充当技能牌；技能铁誓 + 两把武器成立
#   0A-3 W09：mace + 铁剑下「任意武器牌」条件成立
#   0A-4 圣裁共享符号：武器牌与技能牌不可互相顶替
#   0A-5 普通非共享符号判定不变
#   0B 牌卡来源路径（T3-0A Q1）：武器牌 source_path = WeaponData.resource_path，
#       技能 / 金币 / MISS / 废铁 / 精华一律空串；实盘与预览同源；同武器两格同路径。
#   0C 基础攻击契约（T3-0A Q2）：熟练不入 weapon_power；槽位锻造 / 铸式按公式进入；
#       不读取遗留字段 WeaponData.damage。
#   0F 归档牌谱（T3-0A Q3）：SIG_W01_EMBER archived=true；目录不含它、匹配不命中它；
#       其它 10 个签名仍在目录中。
# ============================================================================

const MACE := "res://resources/weapon_templates/mace.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const HOLY_SWORD := "res://resources/weapon_templates/holy_sword.tres"
const EMBER_SWORD := "res://resources/weapon_templates/ember_sword.tres"
const IRON_WALL_SKILL := "res://resources/skills/iron_wall.tres"
const HOLY_VERDICT_SKILL := "res://resources/skills/holy_verdict.tres"
const GUARD_SKILL := "res://resources/skills/guard.tres"
const SY_IRON_WALL := "res://resources/symbols/iron_wall.tres"
const SY_IRON_SLASH := "res://resources/symbols/iron_slash.tres"
const SY_HOLY_VERDICT := "res://resources/symbols/holy_verdict.tres"
const SY_GUARD := "res://resources/symbols/guard.tres"
const SY_BURN := "res://resources/symbols/burn.tres"
const SY_FIRE_SLASH := "res://resources/symbols/fire_slash.tres"
const SY_HOLY_BURN := "res://resources/symbols/holy_burn.tres"
const SY_RADIANT_LANCE := "res://resources/symbols/radiant_lance.tres"
const SY_SHADOW_BLIGHT := "res://resources/symbols/shadow_blight.tres"
const SY_SHADOW_BOLT := "res://resources/symbols/shadow_bolt.tres"
const SY_HOLY_SLASH := "res://resources/symbols/holy_slash.tres"
const SY_SHADOW_SLASH := "res://resources/symbols/shadow_slash.tres"
const NIGHT_SCYTHE := "res://resources/weapon_templates/night_scythe.tres"
const SY_GOLD := "res://resources/symbols/gold.tres"
const SY_MISS := "res://resources/symbols/miss.tres"
const SY_TRASH := "res://resources/symbols/trash.tres"
const SY_ESSENCE_FIRE := "res://resources/symbols/essence_fire.tres"

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")

var _fails := 0
var _checks := 0
var _duel: DuelController


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = (load("res://scenes/duel/duel.tscn") as PackedScene).instantiate() as DuelController
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.demo_config.enabled = false
	_duel._confirm_loadout()
	_duel.reel_system._timer.stop()

	_test_0a_iron_wall()
	_test_0a_t04()
	_test_0a_w09()
	_test_0a_holy_verdict()
	_test_0a_normal()
	_test_0a_skill_source_exact()
	_test_0a_specific_skill_no_spoof()
	_test_0a_skill_dmg_key_skip()
	_test_0b_source_path()
	_test_0f_archived()
	_test_0c_weapon_power()

	print("T3STEP0|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


# 只重建来源元数据（card_meta 的唯一输入），不建池、不起转。
func _setup(weapons: Array, skills: Array) -> void:
	_duel.selected_loadout.clear()
	for w in weapons:
		_duel.selected_loadout.append(String(w))
	_duel.selected_skills.clear()
	for s in skills:
		_duel.selected_skills.append(String(s))
	_duel._sync_pattern_source_meta()


# 建池（预览候选需要 pool_items）+ 来源元数据。
func _setup_pool(weapons: Array, skills: Array) -> void:
	_setup(weapons, skills)
	_duel._build_pool(_duel.selected_loadout)
	_duel._sync_pattern_source_meta()


func _meta(sym_path: String, elem: String, src: String) -> Dictionary:
	return MATCHER.card_meta(_duel, load(sym_path), elem, src)


func _desc(card: Dictionary) -> String:
	return "source=%s kind=%s elem=%s role=%s" % [
		String(card.get("source", "")), String(card.get("source_kind", "")),
		String(card.get("source_element", "")), String(card.get("skill_role", ""))]


# 0A-1：铁誓同符号来自 mace（武器）与技能位（技能），来源判定必须分开。
func _test_0a_iron_wall() -> void:
	_setup([MACE], [IRON_WALL_SKILL])
	var w := _meta(SY_IRON_WALL, "none", "mace")
	_check(String(w.get("source", "")) == "mace" and String(w.get("source_kind", "")) == "weapon" \
			and String(w.get("source_path", "")) == MACE,
		"0A-1 铁誓：mace 产出的牌判 weapon（%s）" % _desc(w))
	var s := _meta(SY_IRON_WALL, "none", "skill:iron_wall")
	_check(String(s.get("source", "")) == "skill:iron_wall" \
			and String(s.get("source_kind", "")) == "skill" \
			and String(s.get("source_path", "")) == "" \
			and String(s.get("skill_role", "")) == "shield",
		"0A-1 铁誓：技能位牌判 skill/shield 且 source=skill:iron_wall（%s）" % _desc(s))


# 0A-2：T04 = 铁誓技能牌 + 任意武器攻击牌 + 任意武器牌（此处按设计行本地构造规则）。
# TODO(阶段 4)：T04 / W09 的真实 .tres 建好后，必须把下面的合成规则替换为真实资源，
# 并保留同一组断言（见 docs/T3_阶段1_冻结表_2026-11-26.md）。
func _test_0a_t04() -> void:
	_setup([MACE], [IRON_WALL_SKILL])
	var rule := {"all": [
		{"source": "skill:iron_wall"},
		{"kind": "damage", "source_kind": "weapon"},
		{"source_kind": "weapon"},
	]}
	var mace_cards := [
		_meta(SY_IRON_WALL, "none", "mace"),
		_meta(SY_IRON_SLASH, "none", "mace"),
		_meta(SY_IRON_SLASH, "none", "mace"),
	]
	_check(not MATCHER.solve_rule(mace_cards, rule),
		"0A-2 T04：仅 mace 的铁誓牌不充当技能牌（不得命中）")

	_setup([MACE, IRON_SWORD], [IRON_WALL_SKILL])
	var cards := [
		_meta(SY_IRON_WALL, "none", "skill:iron_wall"),
		_meta(SY_IRON_SLASH, "none", "mace"),
		_meta(SY_IRON_SLASH, "none", "iron_sword"),
	]
	_check(MATCHER.solve_rule(cards, rule),
		"0A-2 T04：技能铁誓 + 两把武器的攻击牌成立")


# 0A-3：W09 = mace 的铁斩 + 铁誓 + 任意武器牌。
func _test_0a_w09() -> void:
	_setup([MACE, IRON_SWORD], [])
	var rule := {"all": [
		{"sym": SY_IRON_SLASH},
		{"sym": SY_IRON_WALL},
		{"source_kind": "weapon"},
	]}
	var cards := [
		_meta(SY_IRON_SLASH, "none", "mace"),
		_meta(SY_IRON_WALL, "none", "mace"),
		_meta(SY_IRON_SLASH, "none", "iron_sword"),
	]
	_check(MATCHER.solve_rule(cards, rule),
		"0A-3 W09：mace+铁剑下「任意武器牌」条件成立")
	var w := _meta(SY_IRON_WALL, "none", "mace")
	_check(String(w.get("source_kind", "")) == "weapon",
		"0A-3 W09：mace 的铁誓牌计入武器牌（%s）" % _desc(w))


# 0A-4：圣裁同符号来自 holy_sword（武器）与技能位（技能），不可互相顶替。
func _test_0a_holy_verdict() -> void:
	_setup([HOLY_SWORD], [HOLY_VERDICT_SKILL])
	var hw := _meta(SY_HOLY_VERDICT, "light", "holy_sword")
	var hs := _meta(SY_HOLY_VERDICT, "light", "skill:holy_verdict")
	_check(String(hw.get("source_kind", "")) == "weapon" \
			and String(hw.get("source_element", "")) == "light",
		"0A-4 圣裁：holy_sword 产出的牌判 weapon/light（%s）" % _desc(hw))
	_check(String(hs.get("source_kind", "")) == "skill" \
			and String(hs.get("source_element", "")) == "light",
		"0A-4 圣裁：技能位牌判 skill/light（%s）" % _desc(hs))
	var only_weapon := {"all": [{"sym": SY_HOLY_VERDICT, "source_kind": "weapon"}]}
	_check(MATCHER.solve_rule([hw], only_weapon), "0A-4 武器版圣裁满足武器条件")
	_check(not MATCHER.solve_rule([hs], only_weapon), "0A-4 技能版圣裁不能顶替武器条件")
	var only_skill := {"all": [{"sym": SY_HOLY_VERDICT, "source_kind": "skill"}]}
	_check(MATCHER.solve_rule([hs], only_skill), "0A-4 技能版圣裁满足技能条件")
	_check(not MATCHER.solve_rule([hw], only_skill), "0A-4 武器版圣裁不能顶替技能条件")


# 0A-5：普通非共享符号（铁斩 / 守备）判定不变。
func _test_0a_normal() -> void:
	_setup([IRON_SWORD], [GUARD_SKILL])
	var nw := _meta(SY_IRON_SLASH, "none", "iron_sword")
	var ns := _meta(SY_GUARD, "none", "skill:guard")
	_check(String(nw.get("source_kind", "")) == "weapon" \
			and String(nw.get("source_element", "")) == "none",
		"0A-5 铁斩：武器牌判定不变（%s）" % _desc(nw))
	_check(String(ns.get("source_kind", "")) == "skill" \
			and String(ns.get("skill_role", "")) == "shield",
		"0A-5 守备：技能牌判定不变（%s）" % _desc(ns))


# 0A-6：同一符号上的两张技能牌，必须能用 source 精确区分。
func _test_0a_skill_source_exact() -> void:
	_setup([IRON_SWORD], [IRON_WALL_SKILL, HOLY_VERDICT_SKILL])
	var a := _meta(SY_IRON_WALL, "none", "skill:iron_wall")
	var b := _meta(SY_IRON_WALL, "none", "skill:holy_verdict")
	var only_a := {"all": [{"source": "skill:iron_wall"}]}
	var only_b := {"all": [{"source": "skill:holy_verdict"}]}
	_check(MATCHER.solve_rule([a], only_a) and not MATCHER.solve_rule([b], only_a),
		"0A-6 同符号技能牌：source=skill:iron_wall 只中 iron_wall")
	_check(MATCHER.solve_rule([b], only_b) and not MATCHER.solve_rule([a], only_b),
		"0A-6 同符号技能牌：source=skill:holy_verdict 只中 holy_verdict")
	_check(String(a.get("source_kind", "")) == "skill" and String(b.get("source_kind", "")) == "skill",
		"0A-6 同符号两张技能牌都判 skill（%s / %s）" % [_desc(a), _desc(b)])


# 0A-7：T08/T09 的「具体技能」必须用 source 精确锁定；
# 若写成 source_kind=skill + source_element，会被同元素的其它技能冒充。
func _test_0a_specific_skill_no_spoof() -> void:
	_setup([HOLY_SWORD], [])
	var lance := _meta(SY_RADIANT_LANCE, "light", "skill:radiant_lance")
	var sear := _meta(SY_HOLY_BURN, "light", "skill:holy_sear")
	var light_dmg := _meta(SY_HOLY_SLASH, "light", "holy_sword")
	var any_weapon := _meta(SY_IRON_SLASH, "none", "holy_sword")
	var t08 := {"all": [
		{"source": "skill:radiant_lance"},
		{"kind": "damage", "source_kind": "weapon", "source_element": "light"},
		{"source_kind": "weapon"},
	]}
	var loose08 := {"all": [
		{"source_kind": "skill", "source_element": "light"},
		{"kind": "damage", "source_kind": "weapon", "source_element": "light"},
		{"source_kind": "weapon"},
	]}
	_check(MATCHER.solve_rule([lance, light_dmg, any_weapon], t08),
		"0A-7 T08：radiant_lance 技能牌 + 光系武器攻击成立")
	_check(not MATCHER.solve_rule([sear, light_dmg, any_weapon], t08),
		"0A-7 T08：holy_sear 不能冒充 radiant_lance")
	_check(MATCHER.solve_rule([sear, light_dmg, any_weapon], loose08),
		"0A-7 T08 反证：宽泛「光系技能」条件会被 holy_sear 满足")

	_setup([NIGHT_SCYTHE], [])
	var bolt := _meta(SY_SHADOW_BOLT, "dark", "skill:shadow_bolt")
	var curse := _meta(SY_SHADOW_BLIGHT, "dark", "skill:shadow_curse")
	var dark_dmg := _meta(SY_SHADOW_SLASH, "dark", "night_scythe")
	var any_dark_weapon := _meta(SY_IRON_SLASH, "none", "night_scythe")
	var t09 := {"all": [
		{"source": "skill:shadow_bolt"},
		{"kind": "damage", "source_kind": "weapon", "source_element": "dark"},
		{"source_kind": "weapon"},
	]}
	var loose09 := {"all": [
		{"source_kind": "skill", "source_element": "dark"},
		{"kind": "damage", "source_kind": "weapon", "source_element": "dark"},
		{"source_kind": "weapon"},
	]}
	_check(MATCHER.solve_rule([bolt, dark_dmg, any_dark_weapon], t09),
		"0A-7 T09：shadow_bolt 技能牌 + 暗系武器攻击成立")
	_check(not MATCHER.solve_rule([curse, dark_dmg, any_dark_weapon], t09),
		"0A-7 T09：shadow_curse 不能冒充 shadow_bolt")
	_check(MATCHER.solve_rule([curse, dark_dmg, any_dark_weapon], loose09),
		"0A-7 T09 反证：宽泛「暗系技能」条件会被 shadow_curse 满足")


# 0A-8：技能键进入 source_dmg 后，状态迁移按武器 id 查不到时必须安全跳过。
func _test_0a_skill_dmg_key_skip() -> void:
	_setup([MACE], [IRON_WALL_SKILL])
	var acc: Dictionary = _duel.combat._new_acc()
	acc["source_dmg"] = {"skill:iron_wall": 12.0, "mace": 3.0}
	_duel.enemy_status.clear()
	_duel.combat._migrated_status_done.clear()
	_duel.combat._phase_migrated_status(acc)
	_duel.combat._phase_migrated_status(acc)
	_check(_duel.enemy_status.is_empty(),
		"0A-8 技能键 source_dmg 被状态迁移安全跳过（enemy_status=%s）" % str(_duel.enemy_status))


# 0B：牌卡来源路径（T3-0A Q1）。
func _test_0b_source_path() -> void:
	_setup_pool([IRON_SWORD], [GUARD_SKILL])
	_duel.frozen_cols.clear()
	# 三格：铁斩（铁剑）/ 守备（技能位）/ 铁斩（铁剑第二格）
	var syms := [SY_IRON_SLASH, SY_GUARD, SY_IRON_SLASH]
	var srcs := ["iron_sword", "skill:guard", "iron_sword"]
	for c in 3:
		_duel.grid[c][0] = load(String(syms[c]))
		_duel.grid_elem[c][0] = "none"
		_duel.reel_system._set_grid_src(c, 0, String(srcs[c]))
	var cards: Array = MATCHER.cards_from_grid(_duel)
	_check(cards.size() == 3, "0B 实盘取 3 张牌（实测 %d）" % cards.size())
	if cards.size() != 3:
		return
	var c0: Dictionary = cards[0]
	var c1: Dictionary = cards[1]
	var c2: Dictionary = cards[2]
	_check(String(c0.get("source_path", "")) == IRON_SWORD \
			and load(String(c0.get("source_path", ""))) is WeaponData,
		"0B 武器牌 source_path = WeaponData.resource_path（%s）" % String(c0.get("source_path", "")))
	_check(String(c0.get("source_path", "")) == String(c2.get("source_path", "")),
		"0B 同一武器两格 → 同一 source_path（%s / %s）" % [
			String(c0.get("source_path", "")), String(c2.get("source_path", ""))])
	_check(String(c1.get("source", "")) == "skill:guard" \
			and String(c1.get("source_kind", "")) == "skill" \
			and String(c1.get("source_path", "")) == "",
		"0B 技能牌 source=skill:guard / source_path 为空串（%s）" % _spath(c1))

	# 建池元组：技能段与武器段同形（第 4 位来源 id，第 5 位 base_power）。
	var skill_item: Dictionary = {}
	for it in _duel.pool_items:
		if String((it as Dictionary).get("name", "")).begins_with("技能"):
			skill_item = it
			break
	if not skill_item.is_empty():
		var s0: Array = (skill_item["syms"] as Array)[0]
		var sd: SkillData = load(GUARD_SKILL)
		_check(s0.size() == 5 and String(s0[3]) == "skill:guard" \
				and is_equal_approx(float(s0[4]), float(sd.base_power)),
			"0B 技能池元组 = [symbol, weight, elem, skill:guard, base_power]（实测 %s）" % str(s0))
	else:
		_check(false, "0B 建池后找到技能段（未找到）")

	var all_weapon_ok := true
	var all_skill_ok := true
	for card in cards:
		var d: Dictionary = card
		if String(d.get("source_kind", "")) == "weapon":
			var sp := String(d.get("source_path", ""))
			if sp == "" or not (load(sp) is WeaponData):
				all_weapon_ok = false
		elif String(d.get("source_kind", "")) == "skill":
			if String(d.get("source_path", "")) != "":
				all_skill_ok = false
	_check(all_weapon_ok, "0B 所有武器牌 source_path 非空且可载入 WeaponData")
	_check(all_skill_ok, "0B 所有技能牌 source_path 为空串")

	# 预览候选与实盘同源：同一符号的 source_kind / source_path 必须一致。
	var cands: Array[Dictionary] = _duel._preview_candidate_cards()
	var wcand := _find_cand(cands, SY_IRON_SLASH)
	var scand := _find_cand(cands, SY_GUARD)
	_check(not wcand.is_empty(), "0B 预览候选含铁斩")
	_check(not scand.is_empty(), "0B 预览候选含守备")
	if not wcand.is_empty():
		_check(String(wcand.get("source_kind", "")) == String(c0.get("source_kind", "")) \
				and String(wcand.get("source_path", "")) == String(c0.get("source_path", "")),
			"0B 实盘与预览武器牌一致（实盘 %s / 预览 %s）" % [
				_spath(c0), _spath(wcand)])
	if not scand.is_empty():
		_check(String(scand.get("source_kind", "")) == String(c1.get("source_kind", "")) \
				and String(scand.get("source_path", "")) == String(c1.get("source_path", "")),
			"0B 实盘与预览技能牌一致（实盘 %s / 预览 %s）" % [
				_spath(c1), _spath(scand)])

	# 非武器来源：金币 / MISS / 废铁 / 精华一律空串。
	for p in [SY_GOLD, SY_MISS, SY_TRASH, SY_ESSENCE_FIRE]:
		var m := _meta(String(p), "none", "")
		_check(String(m.get("source_path", "")) == "",
			"0B 非武器牌 source_path 为空串（%s → %s）" % [String(p).get_file(), _spath(m)])


func _find_cand(cands: Array[Dictionary], path: String) -> Dictionary:
	for c in cands:
		if String(c.get("path", "")) == path:
			return c
	return {}


func _spath(card: Dictionary) -> String:
	return "kind=%s path=%s" % [
		String(card.get("source_kind", "")), String(card.get("source_path", ""))]


# 0F：归档牌谱（T3 阶段 1 裁决）。
# SIG_W01_EMBER 绑定已归档的 ember_sword：资源保留、目录隐藏、匹配跳过。
const SIG_EMBER := "SIG_W01_EMBER"
const SIG_KEPT := [
	"SIG_W01_FIRESWORD", "SIG_W01_FLAMESTAFF", "SIG_W02_ZERO", "SIG_W02_ICEGUN",
	"SIG_W02_GLACIER", "SIG_W03_REAPER", "SIG_W04_HOLYSWORD", "SIG_W05_ECLIPSE",
	"SIG_W05_NIGHT", "SIG_W06_EXECAXE",
]


func _test_0f_archived() -> void:
	_setup_pool([EMBER_SWORD], [])
	var ember = _duel._pattern_system.get_pattern(SIG_EMBER)
	_check(ember != null and bool(ember.archived),
		"0F SIG_W01_EMBER 资源保留且 archived=true")
	var rows: Array[Dictionary] = ComboCatalog.build_rows(
		_duel._pattern_system, _duel.selected_loadout, Callable(_duel, "_pattern_tag_of"), {})
	var ids := {}
	for r in rows:
		ids[String(r.get("id", ""))] = true
	_check(not ids.has(SIG_EMBER), "0F 组合目录不含已归档 SIG_W01_EMBER")
	var missing: Array[String] = []
	for sid in SIG_KEPT:
		if not ids.has(String(sid)):
			missing.append(String(sid))
	_check(missing.is_empty(),
		"0F 其它 10 个签名仍在目录（缺 %s）" % str(missing))

	# 即使直接构造 ember_sword 与满足条件的牌，签名也不得参与匹配。
	var cards := [
		_meta(SY_FIRE_SLASH, "fire", "ember_sword"),
		_meta(SY_BURN, "fire", "ember_sword"),
		_meta(SY_FIRE_SLASH, "fire", "ember_sword"),
	]
	var sig = _duel._pattern_system.find_signature("W01", [EMBER_SWORD], cards)
	_check(sig == null,
		"0F 直接构造 ember_sword 时 SIG_W01_EMBER 不参与匹配（%s）" % (
			"null" if sig == null else String(sig.id)))


# 0C：基础攻击契约（T3-0A Q2）。
# weapon_power = WeaponData.base_power + 槽位锻造 + 铸式攻击；不含熟练，不读 damage。
func _test_0c_weapon_power() -> void:
	_setup([IRON_SWORD], [])
	_duel.weapon_slots.reset_run()
	var slot := int(_duel.slot_of(IRON_SWORD))
	var p0: int = _duel.weapon_power(IRON_SWORD)
	_duel.mastery.mastery[IRON_SWORD] = 100
	var p1: int = _duel.weapon_power(IRON_SWORD)
	_check(p1 == p0, "0C-1 熟练 0→100 不改变 weapon_power（%d / %d）" % [p0, p1])
	_duel.mastery.mastery.erase(IRON_SWORD)

	_check(bool(_duel.weapon_slots.choose(slot, "forge")), "0C-2 槽位锻造第 1 次可选")
	var p2: int = _duel.weapon_power(IRON_SWORD)
	_check(p2 == p0 + 2, "0C-2 槽位锻造 +1 次 → 基础攻击 +2（%d → %d）" % [p0, p2])
	_check(bool(_duel.weapon_slots.choose(slot, "forge")), "0C-2 槽位锻造第 2 次可选")
	var p3: int = _duel.weapon_power(IRON_SWORD)
	_check(p3 == p0 + 4, "0C-2 槽位锻造 +2 次 → 基础攻击 +4（%d → %d）" % [p0, p3])
	_check(p3 == _formula(IRON_SWORD),
		"0C-2 weapon_power == base_power + 槽位锻造 + 铸式（实测 %d / 公式 %d）" % [
			p3, _formula(IRON_SWORD)])

	_duel.weapon_slots.reset_run()
	_setup([FIRE_SWORD], [])
	var base: int = int((load(FIRE_SWORD) as WeaponData).base_power)
	var before: int = _duel.weapon_power(FIRE_SWORD)
	_check(before == base, "0C-3 铸式前 weapon_power == base_power（%d / %d）" % [before, base])
	_unlock_codex(FIRE_SWORD)
	_check(bool(_duel._forge_styles.set_style(FIRE_SWORD, "lie_ren")), "0C-3 铸式「烈刃」可选")
	var style_power: int = int(_duel._forge_styles.style_def(FIRE_SWORD).get("power", 0))
	var after: int = _duel.weapon_power(FIRE_SWORD)
	_check(style_power == 2 and after == before + style_power,
		"0C-3 铸式攻击加成进入 weapon_power（%d → %d，铸式 +%d）" % [before, after, style_power])
	_check(after == _formula(FIRE_SWORD),
		"0C-3 weapon_power == base_power + 槽位锻造 + 铸式（实测 %d / 公式 %d）" % [
			after, _formula(FIRE_SWORD)])
	_duel._forge_styles.set_style(FIRE_SWORD, "")

	_duel.weapon_slots.reset_run()
	_setup([HOLY_SWORD], [])
	var wd: WeaponData = load(HOLY_SWORD)
	_check(int(wd.base_power) == 18 and is_equal_approx(float(wd.damage), 45.0),
		"0C-4 前提：圣辉长剑 base_power=%d / damage=%s" % [int(wd.base_power), str(wd.damage)])
	var p4: int = _duel.weapon_power(HOLY_SWORD)
	_check(p4 == 18, "0C-4 weapon_power 不读 WeaponData.damage（实测 %d，damage=45）" % p4)
	_check(p4 == _formula(HOLY_SWORD),
		"0C-4 weapon_power == base_power + 槽位锻造 + 铸式（实测 %d / 公式 %d）" % [
			p4, _formula(HOLY_SWORD)])
	_restore_meta()


func _formula(path: String) -> int:
	var wd: WeaponData = load(path)
	if wd == null:
		return 0
	var slot := int(_duel.slot_of(path))
	var forge: int = _duel.weapon_slots.forge_bonus(slot) if slot >= 0 else 0
	var style: int = _duel._forge_styles.power_bonus(path)
	return int(wd.base_power) + forge + style


# 铸式解锁按图鉴历史：只在本测试内存里注入 R2 记录，结束后整体还原 meta。
var _meta_backup: Dictionary = {}


func _unlock_codex(path: String) -> void:
	if _meta_backup.is_empty():
		_meta_backup = _duel.meta.duplicate(true)
	if not (_duel.meta.get("codex") is Dictionary):
		_duel.meta["codex"] = {}
	_duel.meta["codex"][path] = {"uses": 1, "best_rank": 2, "best_mastery": 3, "forge": 0, "tune": {}}
	_duel._codex = preload("res://scripts/systems/codex_system.gd").new(_duel)


func _restore_meta() -> void:
	if _meta_backup.is_empty():
		return
	_duel.meta.clear()
	for k in _meta_backup:
		_duel.meta[k] = _meta_backup[k]
	_duel._codex = preload("res://scripts/systems/codex_system.gd").new(_duel)
	_duel._meta_store.save_meta()
