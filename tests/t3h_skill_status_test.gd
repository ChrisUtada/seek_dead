extends Node

# T3-H H-Step 1–3 契约（2026-11-28）
# 覆盖：
#   A1/A3 六个改造技能应各产 1 张非状态攻击牌（改前 kind=status 被建池过滤 → 红）
#   A2 三张同技能落线：造成攻击伤害并只施加 1 层对应状态（改前无伤害/按状态牌叠 3 层 → 红）
#   E1 六个技能逐个：入池 1 张、单张伤害 = base_power、命中 1 层、三张只 1 层、
#      空转/MISS/废铁/金币/护盾/治疗/增益不赋状态
#   E2 同符号复用：source="skill:<id>" 精确区分 holy_sear 与 radiant_lance
# 只测规则与资源字段，不改其它技能、武器、权重、门禁。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3h_skill_status_test.tscn

const PM = preload("res://scripts/battle/pattern_matcher.gd")

const SKILLS := [
	{"id": "blight", "path": "res://resources/skills/blight.tres", "status": "poison", "base": 18},
	{"id": "chill", "path": "res://resources/skills/chill.tres", "status": "frost", "base": 12},
	{"id": "ember", "path": "res://resources/skills/ember.tres", "status": "burn", "base": 18},
	{"id": "holy_sear", "path": "res://resources/skills/holy_sear.tres", "status": "holy_burn", "base": 18},
	{"id": "ignite", "path": "res://resources/skills/ignite.tres", "status": "burn", "base": 12},
	{"id": "shadow_curse", "path": "res://resources/skills/shadow_curse.tres", "status": "shadow_blight", "base": 18},
]

const AEGIS := "res://resources/skills/aegis.tres"
const MEND := "res://resources/skills/mend.tres"
const RAGE := "res://resources/skills/rage.tres"
const MISS := "res://resources/symbols/miss.tres"
const RADIANT := "res://resources/symbols/radiant_lance.tres"

var _checks := 0
var _fails := 0
var _duel: DuelController


func _ready() -> void:
	await _run()
	print("T3H|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _boot() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel: DuelController = scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.selected_consumables.clear()
	duel.selected_charms.clear()
	duel.selected_skills.clear()
	duel.selected_loadout.clear()
	duel.growth.perk_ids.clear()
	duel._confirm_loadout()
	duel.reel_system._timer.stop()
	return duel


func _run() -> void:
	_duel = await _boot()

	# A1 / A3：改造前六个技能因 kind=status 被过滤，池中牌数应为 0（红）。
	for cfg in SKILLS:
		_equip_skill(String(cfg["path"]))
		var n := _skill_pool_count(String(cfg["id"]))
		_check(n == 1, "A1/A3 %s 入池 1 张（实际池中该技能牌数=%d）" % [String(cfg["id"]), n])
		_check(_duel.selected_skills.size() == 1, "A3 %s 老档仍装备该技能、不出现空槽" % String(cfg["id"]))

	# A2：改造前 blight 三张落线既无攻击伤害，也不是「命中只加 1 层」（红）。
	_equip_skill("res://resources/skills/blight.tres")
	var blight: SkillData = load("res://resources/skills/blight.tres")
	var a2 := _settle_skill(blight, 3)
	_check(int(a2["damage"]) > 0,
		"A2 blight 三张落线造成攻击伤害（实际伤害=%d）" % int(a2["damage"]))
	_check(int(a2["status"].get("poison", 0)) == 1,
		"A2 blight 三张只施加 1 层中毒（实际 %d 层）" % int(a2["status"].get("poison", 0)))

	# E1：六个技能逐个验证。
	for cfg in SKILLS:
		_test_skill(cfg)

	# E2：同符号复用必须按 source 区分具体技能。
	_test_source_precision()

	_duel.queue_free()
	await get_tree().process_frame


func _equip_skill(path: String) -> void:
	_duel.selected_skills.clear()
	_duel.selected_skills.append(path)
	_duel.selected_loadout.clear()
	_duel._build_pool(_duel.selected_loadout)
	_duel.reel_system.reset_grid()   # 建池只产带子；铺格前先让 grid 具备三行
	_duel.pending_jam_reel = -1
	_duel.pending_lock_reel = -1
	_duel.pending_chaos = false


func _skill_pool_count(id: String) -> int:
	var n := 0
	for it in _duel.pool_items:
		for s in it.get("syms", []):
			if s.size() > 3 and String(s[3]) == "skill:" + id:
				n += 1
	return n


func _clear_status() -> void:
	_duel.enemy_status.clear()
	_duel.enemy_status_pending.clear()


# 只把技能牌放进转轮格，其余格用金币占位；跑符号→防御→攻击→命中赋状态。
func _settle_skill(sd: SkillData, copies: int) -> Dictionary:
	_clear_status()
	_duel.enemy_element = "none"
	_duel.enemy_armor = 0
	_duel.enemy_hp = 500
	_duel.enemy_hp_max = 500
	_duel.charge_points = 0
	_duel.turn_resolved = false
	var id := String(sd.resource_path).get_file().get_basename()
	for r in 3:
		if r < copies:
			_duel.grid[r][0] = sd.symbol
			_duel.grid_elem[r][0] = String(sd.symbol.element)
			_duel.reel_system._set_grid_src(r, 0, "skill:" + id)
		else:
			_duel.grid[r][0] = DuelController.GOLD_SYMBOL
			_duel.grid_elem[r][0] = "none"
			_duel.reel_system._set_grid_src(r, 0, "")
	# 本用例只验确定性伤害：符号路径兜底键与 skill:<id> 来源键都要压掉暴击
	# （T3-H 来源键补丁后，攻击取数走来源键，零值会覆盖符号路径的 -1）。
	_duel._item_crit_chance_map[String(sd.symbol.resource_path)] = -1.0
	_duel._item_crit_chance_map[ReelSystem.source_key(String(sd.symbol.resource_path), "skill:" + id)] = -1.0
	# 夹具确定性：显式声明无冻结列，避免 _boot() 随机房间残留（2026-12-01）。
	_duel.frozen_cols.clear()
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	var counts: Dictionary = _duel.combat._phase_symbols(acc)
	_duel.combat._phase_defense(acc)
	_duel.combat._phase_attack(counts, acc)
	if _duel.combat.has_method("_phase_skill_status"):
		_duel.combat._phase_skill_status(acc)
	return {
		"damage": int(acc.get("total_damage", 0)),
		"status": _duel.enemy_status.duplicate(),
	}


# 铺满三格指定符号（不来自技能）并跑同一段结算；返回施加的状态。
func _settle_cards(syms: Array, elems: Array, srcs: Array) -> Dictionary:
	_clear_status()
	_duel.enemy_element = "none"
	_duel.enemy_armor = 0
	_duel.enemy_hp = 500
	_duel.enemy_hp_max = 500
	_duel.charge_points = 0
	_duel.turn_resolved = false
	for r in 3:
		_duel.grid[r][0] = syms[r]
		_duel.grid_elem[r][0] = String(elems[r])
		_duel.reel_system._set_grid_src(r, 0, String(srcs[r]))
	# 夹具确定性：显式声明无冻结列，避免 _boot() 随机房间残留（2026-12-01）。
	_duel.frozen_cols.clear()
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	var counts: Dictionary = _duel.combat._phase_symbols(acc)
	_duel.combat._phase_defense(acc)
	_duel.combat._phase_attack(counts, acc)
	if _duel.combat.has_method("_phase_skill_status"):
		_duel.combat._phase_skill_status(acc)
	return _duel.enemy_status.duplicate()


func _test_skill(cfg: Dictionary) -> void:
	var id := String(cfg["id"])
	var path := String(cfg["path"])
	var want_status := String(cfg["status"])
	var want_base := int(cfg["base"])
	_equip_skill(path)
	var sd: SkillData = load(path)
	_check(sd != null, "E1 %s 资源可加载" % id)
	if sd == null:
		return
	_check(String(sd.symbol.kind) == "damage",
		"E1 %s 符号已改为 damage（实际 kind=%s）" % [id, String(sd.symbol.kind)])
	_check(int(round(sd.base_power)) == want_base,
		"E1 %s base_power=%d（实际 %d）" % [id, want_base, int(round(sd.base_power))])
	_check(str(sd.get("on_hit_status")) == want_status,
		"E1 %s on_hit_status=%s（实际 %s）" % [id, want_status, str(sd.get("on_hit_status"))])
	_check(int(sd.get("on_hit_status_stacks")) == 1,
		"E1 %s on_hit_status_stacks=1（实际 %s）" % [id, str(sd.get("on_hit_status_stacks"))])

	var one := _settle_skill(sd, 1)
	_check(int(one["damage"]) == want_base,
		"E1 %s 单张伤害 = %d（实际 %d）" % [id, want_base, int(one["damage"])])
	_check(int(one["status"].get(want_status, 0)) == 1,
		"E1 %s 命中施加 1 层 %s（实际 %d）" % [id, want_status, int(one["status"].get(want_status, 0))])

	var three := _settle_skill(sd, 3)
	_check(int(three["damage"]) > 0,
		"E1 %s 三张仍造成攻击伤害（实际 %d）" % [id, int(three["damage"])])
	_check(int(three["status"].get(want_status, 0)) == 1,
		"E1 %s 三张同技能只叠 1 层（实际 %d）" % [id, int(three["status"].get(want_status, 0))])

	# 不触发族：护盾/治疗/增益/金币 与 MISS/废铁/空转都不产生技能伤害。
	var shield: SymbolData = load(AEGIS).symbol
	var heal: SymbolData = load(MEND).symbol
	var buff: SymbolData = load(RAGE).symbol
	var st_gain := _settle_cards([shield, heal, DuelController.GOLD_SYMBOL],
		["none", "none", "none"], ["", "", ""])
	_check(st_gain.is_empty(), "E1 %s 护盾/治疗/金币不赋状态（实际 %s）" % [id, str(st_gain)])
	var st_buff := _settle_cards([buff, DuelController.GOLD_SYMBOL, DuelController.GOLD_SYMBOL],
		["none", "none", "none"], ["", "", ""])
	_check(st_buff.is_empty(), "E1 %s 增益不赋状态（实际 %s）" % [id, str(st_buff)])
	var st_trash := _settle_cards([load(MISS), DuelController.TRASH_SYMBOL, DuelController.TRASH_SYMBOL],
		["none", "none", "none"], ["", "", ""])
	_check(st_trash.is_empty(), "E1 %s MISS/废铁/空转不赋状态（实际 %s）" % [id, str(st_trash)])


func _test_source_precision() -> void:
	var sym: SymbolData = load(RADIANT)
	var lance := PM.card_meta(_duel, sym, "light", "skill:radiant_lance")
	var holy := PM.card_meta(_duel, sym, "light", "skill:holy_sear")
	var rule_lance := {"all": [{"source": "skill:radiant_lance"}]}
	var rule_holy := {"all": [{"source": "skill:holy_sear"}]}
	_check(PM.solve_rule([lance], rule_lance), "E2 radiant_lance 牌命中 source=skill:radiant_lance")
	_check(not PM.solve_rule([holy], rule_lance),
		"E2 holy_sear 牌即使同符号也不冒充 radiant_lance")
	_check(PM.solve_rule([holy], rule_holy), "E2 holy_sear 牌命中 source=skill:holy_sear")
	_check(not PM.solve_rule([lance], rule_holy), "E2 radiant_lance 牌不命中 skill:holy_sear")
