extends Node

# T3-H 补丁契约：技能强度必须按「符号|skill:<id>」来源键取值（2026-11-28）
#   A1/A2 改造后的 ember/chill 在共享符号时不得继承其它技能的更高强度（改前红）
#   A3 武器牌与现有伤害技能仍取各自强度（改动前后均绿）
#   C1 六技能伤害/命中状态/每 SPIN 一次
#   C2 现有伤害技能不退化；C3 共享符号的武器牌不回退
# 只测取数口径，不改任何 .tres 数值、不改武器侧逻辑。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3_h_skill_convert_test.tscn

const WEAPONS := [
	"res://resources/weapon_templates/flame_staff.tres",
	"res://resources/weapon_templates/ice_staff.tres",
	"res://resources/weapon_templates/ice_gun.tres",
]
const CONVERTED := [
	{"id": "blight", "sym": "res://resources/symbols/plague_bolt.tres", "elem": "poison", "base": 18, "status": "poison"},
	{"id": "chill", "sym": "res://resources/symbols/frost_shard.tres", "elem": "ice", "base": 12, "status": "frost"},
	{"id": "ember", "sym": "res://resources/symbols/ember_spark.tres", "elem": "fire", "base": 18, "status": "burn"},
	{"id": "holy_sear", "sym": "res://resources/symbols/radiant_lance.tres", "elem": "light", "base": 18, "status": "holy_burn"},
	{"id": "ignite", "sym": "res://resources/symbols/flame_mark.tres", "elem": "fire", "base": 12, "status": "burn"},
	{"id": "shadow_curse", "sym": "res://resources/symbols/shadow_bolt.tres", "elem": "dark", "base": 18, "status": "shadow_blight"},
]
const DAMAGE_SKILLS := [
	"venom_bolt", "radiant_lance", "frost_shard", "ember_spark", "flame_mark",
	"meteor_judgment", "magic_bolt", "stone_shot", "abyssal_nova", "holy_verdict",
]

var _checks := 0
var _fails := 0
var _duel: DuelController


func _ready() -> void:
	await _run()
	print("T3HCVT|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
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
	# 同池装备：三把共享符号武器 + 六个改造技能 + 十个现有伤害技能。
	# 只有「同符号、不同来源」同时在场，才能复现 symbol-path max 回退串值。
	_duel.selected_loadout.clear()
	for w in WEAPONS:
		_duel.selected_loadout.append(w)
	_duel.selected_skills.clear()
	for c in CONVERTED:
		_duel.selected_skills.append("res://resources/skills/%s.tres" % String(c["id"]))
	for sid in DAMAGE_SKILLS:
		_duel.selected_skills.append("res://resources/skills/%s.tres" % sid)
	_duel._build_pool(_duel.selected_loadout)
	_duel.reel_system.reset_grid()

	# A1 / A2：改前应取到共享符号上的最高强度（22），因此红。
	var a1 := _settle("res://resources/symbols/ember_spark.tres", "fire", "skill:ember", 1)
	_check(int(a1["damage"]) == 18,
		"A1 ember 单张伤害 = 自身 base_power 18（实际 %d）" % int(a1["damage"]))
	var a2 := _settle("res://resources/symbols/frost_shard.tres", "ice", "skill:chill", 1)
	_check(int(a2["damage"]) == 12,
		"A2 chill 单张伤害 = 自身 base_power 12（实际 %d）" % int(a2["damage"]))

	# A3：对照组必须始终绿。
	var a3a := _settle("res://resources/symbols/ember_spark.tres", "fire", "flame_staff", 1)
	_check(int(a3a["damage"]) == 15,
		"A3 flame_staff 的 ember_spark 取武器强度 15（实际 %d）" % int(a3a["damage"]))
	var a3b := _settle("res://resources/symbols/venom_bolt.tres", "poison", "skill:venom_bolt", 1)
	_check(int(a3b["damage"]) == 22,
		"A3 venom_bolt 取自身 base_power 22（实际 %d）" % int(a3b["damage"]))
	var a3c := _settle("res://resources/symbols/holy_verdict.tres", "light", "skill:holy_verdict", 1)
	_check(int(a3c["damage"]) == 30,
		"A3 holy_verdict 取自身 base_power 30（实际 %d）" % int(a3c["damage"]))

	# C1：六个改造技能逐条。
	for c in CONVERTED:
		var sid := String(c["id"])
		var sym := String(c["sym"])
		var base := int(c["base"])
		var st := String(c["status"])
		var one := _settle(sym, String(c["elem"]), "skill:" + sid, 1)
		_check(int(one["damage"]) == base,
			"C1 %s 单张伤害 = %d（实际 %d）" % [sid, base, int(one["damage"])])
		_check(int(one["status"].get(st, 0)) == 1,
			"C1 %s 命中施加 1 层 %s（实际 %d）" % [sid, st, int(one["status"].get(st, 0))])
		var three := _settle(sym, String(c["elem"]), "skill:" + sid, 3)
		_check(int(three["status"].get(st, 0)) == 1,
			"C1 %s 三张同符号只叠 1 层（实际 %d）" % [sid, int(three["status"].get(st, 0))])

	# C2：现有伤害技能取自身 base_power。
	for sid in DAMAGE_SKILLS:
		var sd: SkillData = load("res://resources/skills/%s.tres" % sid)
		var want := int(round(sd.base_power))
		var r := _settle(String(sd.symbol.resource_path), String(sd.symbol.element), "skill:" + sid, 1)
		_check(int(r["damage"]) == want,
			"C2 %s 伤害 = 自身 base_power %d（实际 %d）" % [sid, want, int(r["damage"])])

	# C3：共享符号的武器牌不回退。
	var c3a := _settle("res://resources/symbols/ember_spark.tres", "fire", "flame_staff", 1)
	_check(int(c3a["damage"]) == 15, "C3 flame_staff/ember_spark = 15（实际 %d）" % int(c3a["damage"]))
	var c3b := _settle("res://resources/symbols/frost_shard.tres", "ice", "ice_staff", 1)
	_check(int(c3b["damage"]) == 14, "C3 ice_staff/frost_shard = 14（实际 %d）" % int(c3b["damage"]))
	var c3c := _settle("res://resources/symbols/glacier_spear.tres", "ice", "ice_gun", 1)
	_check(int(c3c["damage"]) == 11, "C3 ice_gun/glacier_spear = 11（实际 %d）" % int(c3c["damage"]))

	_duel.queue_free()
	await get_tree().process_frame


# 铺 `copies` 张同符号牌（其余格金币），跑符号→防御→攻击→命中赋状态。
func _settle(sym_path: String, elem: String, source: String, copies: int) -> Dictionary:
	var sym: SymbolData = load(sym_path)
	_duel.enemy_status.clear()
	_duel.enemy_status_pending.clear()
	_duel.enemy_element = "none"
	_duel.enemy_armor = 0
	_duel.enemy_hp = 500
	_duel.enemy_hp_max = 500
	_duel.charge_points = 0
	_duel.turn_resolved = false
	for r in 3:
		if r < copies:
			_duel.grid[r][0] = sym
			_duel.grid_elem[r][0] = elem
			_duel.reel_system._set_grid_src(r, 0, source)
		else:
			_duel.grid[r][0] = DuelController.GOLD_SYMBOL
			_duel.grid_elem[r][0] = "none"
			_duel.reel_system._set_grid_src(r, 0, "")
	# 单张伤害断言只验确定性强度，关闭暴击随机（不改 BALANCE）。
	var sk: String = ReelSystem.source_key(sym_path, source)
	_duel._item_crit_chance_map[sk] = -1.0
	_duel._item_crit_chance_map[sym_path] = -1.0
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
