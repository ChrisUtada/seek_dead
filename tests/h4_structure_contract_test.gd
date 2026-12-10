extends Node
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

# ============================================================================
# H4 结构契约 + 老档六技能验证（2026-11-30）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/h4_structure_contract_test.tscn
#
# C1 T 轨道只在「恰好 1 技能牌 + 2 武器牌」时进入（用合成 T_SYN 证明 gate 真在拦）。
# C2 具体 T 不双算（T04/T06 压 T02、T05 压 T01，补断言）。
# C3 属性攻击不被技能牌补位（W01 只看武器来源）。
# C4 老档六改造技能：加载后各产生 ≥1 张转轮牌、无空技能槽、入池无 status 牌。
# ============================================================================

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")
const PATTERN_SYSTEM := preload("res://scripts/battle/pattern_system.gd")
const PATTERN_DATA := preload("res://scripts/battle/pattern_data.gd")

const FIRE_SWORD := "res://resources/weapon_templates/fire_sword.tres"
const FLAME_STAFF := "res://resources/weapon_templates/flame_staff.tres"
const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const BATTLE_AXE := "res://resources/weapon_templates/battle_axe.tres"

const SYM_FIRE_SLASH := "res://resources/symbols/fire_slash.tres"
const SYM_IRON_SLASH := "res://resources/symbols/iron_slash.tres"
const SYM_AXE_SLASH := "res://resources/symbols/axe_slash.tres"
const SYM_GUARD := "res://resources/symbols/guard.tres"
const SYM_IRON_WALL := "res://resources/symbols/iron_wall.tres"
const SYM_FLAME_MARK := "res://resources/symbols/flame_mark.tres"
const SYM_GOLD := "res://resources/symbols/gold.tres"

const SKILL_GUARD := "res://resources/skills/guard.tres"
const SKILL_IRON_WALL := "res://resources/skills/iron_wall.tres"
const SKILL_EMBER := "res://resources/skills/ember.tres"
const SKILL_FIRE_BREATH := "res://resources/skills/fire_breath.tres"

# 六个改造技能（原状态技能，今日符号 kind=damage）。
const SIX_CONTROL := [
	"res://resources/skills/chill.tres",
	"res://resources/skills/ignite.tres",
	"res://resources/skills/blight.tres",
	"res://resources/skills/ember.tres",
	"res://resources/skills/holy_sear.tres",
	"res://resources/skills/shadow_curse.tres",
]

var _checks := 0
var _fails := 0
var _duel


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = await _boot()
	if _duel == null:
		_check(false, "战斗场景可实例化")
		_finish()
		return
	_test_t_gate()
	_test_t_no_double()
	_test_w_not_backfilled()
	await _test_old_save_six_skills()
	_finish()


func _finish() -> void:
	print("H4|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("H4|FAIL|" + what)


func _boot():
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	if scene == null:
		return null
	var duel = scene.instantiate()
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.selected_consumables.clear()
	duel.selected_charms.clear()
	duel.selected_skills.clear()
	duel.growth.perk_ids.clear()
	duel._reward_system.run_power_bonus = 0
	duel._confirm_loadout()
	# 2026-12-11 夹具迁移：节点模式下不再自动开首房，按资源路径直接进战斗房。
	TestRooms.start_battle(duel)
	duel.reel_system._timer.stop()
	return duel


func _equip(paths: Array, skills: Array = []) -> void:
	_duel.selected_skills.clear()
	for sk in skills:
		_duel.selected_skills.append(String(sk))
	_duel.selected_loadout.clear()
	for p in paths:
		_duel.selected_loadout.append(String(p))
	_duel._build_pool(_duel.selected_loadout)
	_duel.frozen_cols.clear()
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_chaos = false
	if _duel._synergy_system != null:
		_duel._synergy_system.refresh()


func _settle_cards(syms: Array, elems: Array, sources: Array) -> Dictionary:
	for r in 3:
		_duel.grid[r][0] = load(String(syms[r]))
		_duel.grid_elem[r][0] = String(elems[r])
		_duel.reel_system._set_grid_src(r, 0, String(sources[r]))
	_duel.enemy_element = "none"
	_duel.enemy_armor = 0
	_duel.charge_points = 0
	_duel.enemy_intent = {"data": null, "type": "attack", "value": 0}
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	acc["counts"] = _duel.combat._phase_symbols(acc)
	return acc


func _register_syn_t() -> void:
	var old_sys = _duel._pattern_system
	var sys = PATTERN_SYSTEM.new()
	for p in old_sys.all_patterns():
		sys.register(p)
	var syn = PATTERN_DATA.new()
	syn.id = "T_SYN"
	syn.name = "合成术式"
	syn.track = "skill_support"
	syn.priority = 99
	syn.effect_id = ""
	syn.match_rule = {"all": [{}, {}, {}]}
	sys.register(syn)
	_duel._pattern_system = sys


# C1：0 技能 / 2 技能 / 1 技能+1 武器+1 异常 —— 都不得进入 T 轨道。
# 合成 T_SYN 的条件对任何合法牌都成立，因此 pattern_skill 非空即证明 gate 被绕过。
func _test_t_gate() -> void:
	var old_sys = _duel._pattern_system
	_register_syn_t()

	_equip([FIRE_SWORD, FLAME_STAFF], [])
	var a: Dictionary = _settle_cards([SYM_FIRE_SLASH, SYM_IRON_SLASH, SYM_AXE_SLASH],
		["fire", "none", "none"], ["fire_sword", "iron_sword", "battle_axe"])
	_duel.combat._apply_patterns(a)
	_check(String(a.get("pattern_skill", "")) == "",
		"C1 0 技能牌不进入 T（实际 %s）" % String(a.get("pattern_skill", "")))

	_equip([FIRE_SWORD, FLAME_STAFF], [SKILL_GUARD, SKILL_IRON_WALL])
	var b: Dictionary = _settle_cards([SYM_GUARD, SYM_IRON_WALL, SYM_FIRE_SLASH],
		["none", "none", "fire"], ["skill:guard", "skill:iron_wall", "fire_sword"])
	_duel.combat._apply_patterns(b)
	_check(String(b.get("pattern_skill", "")) == "",
		"C1 2 技能牌不进入 T（实际 %s）" % String(b.get("pattern_skill", "")))

	_equip([FIRE_SWORD, FLAME_STAFF], [SKILL_GUARD])
	var c: Dictionary = _settle_cards([SYM_GUARD, SYM_FIRE_SLASH, SYM_GOLD],
		["none", "fire", "none"], ["skill:guard", "fire_sword", ""])
	_duel.combat._apply_patterns(c)
	_check(String(c.get("pattern_skill", "")) == ""
		and String(c.get("pattern_anomaly", "")) == "",
		"C1 1 技能+1 武器+1 异常不进入 T（skill=%s anomaly=%s）" % [
			String(c.get("pattern_skill", "")), String(c.get("pattern_anomaly", ""))])

	# 正例：恰好 1 技能 + 2 武器 → T_SYN 生效（证明上面的空不是合成牌谱失效）。
	_equip([FIRE_SWORD, IRON_SWORD], [SKILL_GUARD])
	var d: Dictionary = _settle_cards([SYM_GUARD, SYM_FIRE_SLASH, SYM_IRON_SLASH],
		["none", "fire", "none"], ["skill:guard", "fire_sword", "iron_sword"])
	_duel.combat._apply_patterns(d)
	_check(String(d.get("pattern_skill", "")) == "T_SYN",
		"C1 正例：1 技能 + 2 武器进入 T（实际 %s）" % String(d.get("pattern_skill", "")))
	_duel._pattern_system = old_sys


# C2：具体 T 不双算——T04/T06 命中时 T02 不结算；T05 命中时 T01 不结算。
func _test_t_no_double() -> void:
	_equip([BATTLE_AXE, IRON_SWORD], [SKILL_IRON_WALL])
	var a: Dictionary = _settle_cards([load(SKILL_IRON_WALL).symbol.resource_path,
		SYM_AXE_SLASH, SYM_IRON_SLASH],
		["none", "none", "none"], ["skill:iron_wall", "battle_axe", "iron_sword"])
	var sh0 := int(a["shield"])
	_duel.combat._apply_patterns(a)
	var lines := "\n".join(a.get("lines", []))
	_check(String(a.get("pattern_skill", "")) == "T04"
		and int(a["shield"]) - sh0 == 4
		and not lines.contains("防御术式"),
		"C2 T04 命中时 T02 不结算（skill=%s shield+%d lines含T02=%s）" % [
			String(a.get("pattern_skill", "")), int(a["shield"]) - sh0,
			str(lines.contains("防御术式"))])

	_equip([FIRE_SWORD, FLAME_STAFF], [SKILL_FIRE_BREATH])
	var b: Dictionary = _settle_cards([load(SKILL_FIRE_BREATH).symbol.resource_path,
		SYM_FIRE_SLASH, SYM_FLAME_MARK],
		["none", "fire", "fire"], ["skill:fire_breath", "fire_sword", "flame_staff"])
	_duel.combat._apply_patterns(b)
	var lines_b := "\n".join(b.get("lines", []))
	_check(String(b.get("pattern_skill", "")) == "T05" and not lines_b.contains("增伤术式"),
		"C2 T05 命中时 T01 不结算（skill=%s）" % String(b.get("pattern_skill", "")))


# C3：属性攻击不被技能牌补位。
func _test_w_not_backfilled() -> void:
	# 技能牌为 fire 元素 + 两张非火武器牌 → W01 不命中。
	_equip([IRON_SWORD, BATTLE_AXE], [SKILL_EMBER])
	var a: Dictionary = _settle_cards([SYM_FLAME_MARK, SYM_IRON_SLASH, SYM_AXE_SLASH],
		["fire", "none", "none"], ["skill:ember", "iron_sword", "battle_axe"])
	_duel.combat._apply_patterns(a)
	_check(String(a.get("pattern_weapon", "")) != "W01",
		"C3 技能牌 fire 不能补 W01 的武器位（实际 %s）" % String(a.get("pattern_weapon", "")))

	# 配装两张火武器 + 任意技能，手牌三张武器牌 → W01 命中（技能牌不占武器位/手牌格）。
	_equip([FIRE_SWORD, FLAME_STAFF], [SKILL_GUARD])
	var b: Dictionary = _settle_cards([SYM_FIRE_SLASH, SYM_FIRE_SLASH, SYM_FIRE_SLASH],
		["fire", "fire", "fire"], ["fire_sword", "flame_staff", "fire_sword"])
	_duel.combat._apply_patterns(b)
	_check(String(b.get("pattern_weapon", "")) == "W01",
		"C3 两把火武器 + 任意技能，三张武器牌仍命中 W01（实际 %s）" % String(b.get("pattern_weapon", "")))


# C4：老档装备六个改造技能 → 加载后六技能各产生 ≥1 张转轮牌、无空槽、无 status 牌。
func _test_old_save_six_skills() -> void:
	SaveSystem.reset_lobby_data()
	SaveSystem.save_lobby_data({"anvil_meta": {"owned_skills": SIX_CONTROL.duplicate()}})

	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel = scene.instantiate()
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.reel_system._timer.stop()

	var owned: Array = duel.meta.get("owned_skills", [])
	var missing_owned: Array[String] = []
	for p in SIX_CONTROL:
		if not owned.has(p):
			missing_owned.append(String(p).get_file())
	_check(missing_owned.is_empty(),
		"C4 老档加载后六个改造技能均在拥有池（缺 %s）" % str(missing_owned))

	duel.selected_loadout.clear()
	duel.selected_loadout.append(IRON_SWORD)
	duel.selected_loadout.append(BATTLE_AXE)
	duel.selected_skills.clear()
	for p in SIX_CONTROL:
		duel.selected_skills.append(String(p))
	duel._build_pool(duel.selected_loadout)

	var skill_items := 0
	var covered := {}
	var status_cards := 0
	for it in duel.pool_items:
		for s in (it["syms"] as Array):
			if s.size() > 3:
				var sid := String(s[3])
				if sid.begins_with("skill:"):
					skill_items += 1
					covered[sid] = true
			var sym = s[0]
			if sym != null and String(sym.kind) == "status":
				status_cards += 1
	_check(skill_items == 6,
		"C4 六技能各产生 1 张转轮牌、无空槽（实测 %d）" % skill_items)
	var missing_covered: Array[String] = []
	for p in SIX_CONTROL:
		var sid := "skill:" + String(p).get_file().get_basename()
		if not covered.has(sid):
			missing_covered.append(sid)
	_check(missing_covered.is_empty(),
		"C4 六技能来源均进池（缺 %s）" % str(missing_covered))
	_check(status_cards == 0,
		"C4 入池牌 kind=status 数量为 0（实测 %d）" % status_cards)
	duel.queue_free()
