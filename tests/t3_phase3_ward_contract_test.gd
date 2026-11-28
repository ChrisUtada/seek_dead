extends Node

# ============================================================================
# T3 阶段 3（修正版 A）· 元素护盾符号契约（2026-11-28）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3_phase3_ward_contract_test.tscn
#
# 覆盖：
#   A2 四个 ward 符号存在且字段正确
#   A1 正式 + 归档武器都不再持有 kind=="status" 符号
#   四个 ward 只被 11 把正式武器引用，不进技能/增益/其它池
#   D1 护盾四档：单张 1 / 两张 2 / 同源三连 3×crit_mult / 跨来源三连 4.5
#   D2 护盾牌不产伤害/穿透/特殊/元素/充能/状态/on_hit_status
#   D3 护盾牌可作「任意武器牌」，不可作「攻击牌」或「防御技能牌」
#
# 改前（ward 未建、11 把仍带状态）本套件应为红；改后全绿。
# ============================================================================

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")
const WEAPON_DIR := "res://resources/weapon_templates"
const SYMBOL_DIR := "res://resources/symbols"

const WARDS := {
	"ember_ward": {"path": SYMBOL_DIR + "/ember_ward.tres", "label": "🔥🛡", "name": "余烬壁垒", "element": "fire", "category": "flame"},
	"frost_ward": {"path": SYMBOL_DIR + "/frost_ward.tres", "label": "❄🛡", "name": "霜盾", "element": "ice", "category": "none"},
	"radiant_ward": {"path": SYMBOL_DIR + "/radiant_ward.tres", "label": "✨🛡", "name": "辉光壁垒", "element": "light", "category": "none"},
	"umbral_ward": {"path": SYMBOL_DIR + "/umbral_ward.tres", "label": "🌑🛡", "name": "幽影壁垒", "element": "dark", "category": "none"},
}

# 11 把正式武器 → 本批替换进去的 ward。
const MIGRATED := {
	"fire_sword": "ember_ward",
	"cinder_saber": "ember_ward",
	"inferno_axe": "ember_ward",
	"frost_dagger": "frost_ward",
	"acolyte_blade": "radiant_ward",
	"dawn_bow": "radiant_ward",
	"holy_sword": "radiant_ward",
	"gloom_saber": "umbral_ward",
	"shadow_dagger": "umbral_ward",
	"night_scythe": "umbral_ward",
	"eclipse_blade": "umbral_ward",
}

var _checks := 0
var _fails := 0
var _duel


func _ready() -> void:
	await _run()
	print("PH3WARD|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	# A2：四个 ward 资源与字段。
	for id in WARDS:
		var spec: Dictionary = WARDS[id]
		var sym = load(String(spec["path"]))
		_check(sym != null, "A2 ward 存在：%s" % id)
		if sym == null:
			continue
		_check(String(sym.kind) == "shield", "%s kind=shield（实测 %s）" % [id, String(sym.kind)])
		_check(is_equal_approx(float(sym.base), 1.0), "%s base=1（实测 %.2f）" % [id, float(sym.base)])
		_check(String(sym.element) == String(spec["element"]),
			"%s element=%s（实测 %s）" % [id, String(spec["element"]), String(sym.element)])
		_check(String(sym.status_type) == "", "%s status_type 为空" % id)
		_check(String(sym.symbol_category) == String(spec["category"]),
			"%s symbol_category=%s（实测 %s）" % [id, String(spec["category"]), String(sym.symbol_category)])
		_check(not bool(sym.pierce_armor), "%s pierce_armor=false" % id)
		_check(String(sym.label) == String(spec["label"]), "%s label=%s" % [id, String(spec["label"])])
		_check(String(sym.name) == String(spec["name"]), "%s name=%s" % [id, String(spec["name"])])

	# A1：正式 + 归档武器都不能再持有 status 符号。
	var status_weapons: Array[String] = []
	var archived_status: Array[String] = []
	for w in _load_weapons():
		var wid := _weapon_id(w)
		if _has_status_symbol(w):
			if bool(w.get("archived")):
				archived_status.append(wid)
			else:
				status_weapons.append(wid)
	status_weapons.sort()
	archived_status.sort()
	_check(status_weapons.is_empty(), "A1 正式武器状态符号 == 0（实测 %d %s）" % [status_weapons.size(), str(status_weapons)])
	_check(archived_status.is_empty(), "A1 归档武器状态符号 == 0（实测 %d %s）" % [archived_status.size(), str(archived_status)])

	# 每个 ward 的引用文件：只允许 11 把武器中的对应项。
	var ref_files := _ward_reference_files()
	for id in WARDS:
		var want: Array[String] = []
		for wid in MIGRATED:
			if String(MIGRATED[wid]) == id:
				want.append(wid)
		want.sort()
		var got: Array = ref_files.get(id, [])
		got.sort()
		_check(got == want, "%s 只被 %s 引用（实测 %s）" % [id, str(want), str(got)])

	# 建池：11 把全装备后，四个 ward 都在池中，且没有 status 符号。
	await _boot()
	_check(_boot_ok(), "战斗场景可实例化")
	if not _boot_ok():
		return
	_duel.selected_skills.clear()
	_duel.selected_loadout.clear()
	for wid in MIGRATED:
		_duel.selected_loadout.append("%s/%s.tres" % [WEAPON_DIR, wid])
	_duel._build_pool(_duel.selected_loadout)

	var pool_paths := {}
	for item in _duel.pool_items:
		for s in item.get("syms", []):
			if s.size() > 0 and s[0] != null:
				pool_paths[String(s[0].resource_path)] = true
	for id in WARDS:
		_check(pool_paths.has(String(WARDS[id]["path"])), "建池含 %s" % id)
	for p in ["burn", "frost", "holy_burn", "shadow_blight"]:
		_check(not pool_paths.has(SYMBOL_DIR + "/" + p + ".tres"), "池中无状态符号 %s" % p)

	# D1：护盾四档。临时关闭随机暴击，跑完还原。
	var bal = load("res://resources/config/balance_config.tres")
	var old_crit: float = float(bal.crit_chance)
	bal.crit_chance = 0.0
	for sk in _ward_crit_keys():
		_duel._item_crit_chance_map[sk] = -1.0
	var ember := "res://resources/symbols/ember_ward.tres"
	_check(is_equal_approx(_shield_of([[ember, "fire", "fire_sword"]]), 1.0),
		"D1 单张护盾 = 1（实测 %.2f）" % _shield_of([[ember, "fire", "fire_sword"]]))
	_check(is_equal_approx(_shield_of([[ember, "fire", "fire_sword"], [ember, "fire", "fire_sword"]]), 2.0),
		"D1 两张护盾 = 2（实测 %.2f）" % _shield_of([[ember, "fire", "fire_sword"], [ember, "fire", "fire_sword"]]))
	_check(is_equal_approx(_shield_of([
		[ember, "fire", "fire_sword"], [ember, "fire", "fire_sword"], [ember, "fire", "fire_sword"]]), 6.0),
		"D1 同源三连 ×2.0 = 6（实测 %.2f）" % _shield_of([
			[ember, "fire", "fire_sword"], [ember, "fire", "fire_sword"], [ember, "fire", "fire_sword"]]))
	_check(is_equal_approx(_shield_of([
		[ember, "fire", "inferno_axe"], [ember, "fire", "inferno_axe"], [ember, "fire", "inferno_axe"]]), 7.5),
		"D1 同源三连 ×2.5 = 7.5（实测 %.2f）" % _shield_of([
			[ember, "fire", "inferno_axe"], [ember, "fire", "inferno_axe"], [ember, "fire", "inferno_axe"]]))
	_check(is_equal_approx(_shield_of([
		[ember, "fire", "fire_sword"], [ember, "fire", "inferno_axe"], [ember, "fire", "inferno_axe"]]), 4.5),
		"D1 跨来源三连 = 4.5（实测 %.2f）" % _shield_of([
			[ember, "fire", "fire_sword"], [ember, "fire", "inferno_axe"], [ember, "fire", "inferno_axe"]]))
	bal.crit_chance = old_crit

	# D2：单张护盾牌的结算面上只有 shield。
	var d2 := _settle_ward([[ember, "fire", "inferno_axe"]])
	var acc: Dictionary = d2["acc"]
	_check(int(acc.get("dmg", 0)) == 0, "D2 护盾牌 dmg=0（实测 %s）" % str(acc.get("dmg", 0)))
	_check(int(acc.get("pierce", 0)) == 0, "D2 护盾牌 pierce=0")
	_check(int(acc.get("special", 0)) == 0, "D2 护盾牌 special=0")
	_check((acc.get("dmg_by_elem", {}) as Dictionary).is_empty(), "D2 无 dmg_by_elem")
	_check((acc.get("source_dmg", {}) as Dictionary).is_empty(), "D2 无 source_dmg")
	_check(not bool(acc.get("element_resonance", false)), "D2 单张不触发元素共鸣")
	_check(not bool(_duel._eval_adv), "D2 无元素克制标记")
	_check((_duel._charge_elem_counts as Dictionary).is_empty(), "D2 无元素充能计数")
	_check(int(_duel.charge_points) == 0, "D2 充能点不变")
	_check((acc.get("status_stacks", {}) as Dictionary).is_empty(), "D2 无状态层数")
	_check(_duel.enemy_status.is_empty(), "D2 无 on_hit_status（实测 %s）" % str(_duel.enemy_status))
	_check((acc.get("source_shield", {}) as Dictionary).has("inferno_axe"), "D2 护盾按武器来源入账")

	# D3：牌面元数据与条件正反例。
	var mock := MockSourceCtrl.new()
	var ward = load(ember)
	var weapon_card: Dictionary = MATCHER.card_meta(mock, ward, "fire", "inferno_axe")
	_check(String(weapon_card["source_kind"]) == "weapon", "D3 护盾牌 source_kind=weapon（%s）" % String(weapon_card["source_kind"]))
	_check(MATCHER.solve_rule([weapon_card], {"all": [{"source_kind": "weapon"}]}),
		"D3 可满足「任意武器牌」")
	_check(not MATCHER.solve_rule([weapon_card], {"all": [{"kind": "damage"}]}),
		"D3 不可满足「攻击牌 damage」")
	_check(not MATCHER.solve_rule([weapon_card], {"all": [{"kind": "special"}]}),
		"D3 不可满足「攻击牌 special」")
	_check(not MATCHER.solve_rule([weapon_card], {"all": [{"kind": "shield", "source_kind": "skill"}]}),
		"D3 武器护盾牌不可冒充「防御技能牌」")

	_duel.queue_free()
	await get_tree().process_frame


func _boot() -> void:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	_duel = scene.instantiate()
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_duel.selected_consumables.clear()
	_duel.selected_charms.clear()
	_duel.selected_skills.clear()
	_duel.growth.perk_ids.clear()
	_duel._confirm_loadout()


func _boot_ok() -> bool:
	return _duel != null and is_instance_valid(_duel)


# 铺设 entries（[symbol, element, source]），跑符号→防御，返回 acc。
func _settle_ward(entries: Array) -> Dictionary:
	_duel.enemy_status.clear()
	_duel.enemy_status_pending.clear()
	_duel.enemy_element = "none"
	_duel.enemy_armor = 0
	_duel.enemy_hp = 500
	_duel.enemy_hp_max = 500
	_duel.player_hp = 500
	_duel.player_hp_max = 500
	_duel.player_shield = 0
	_duel.charge_points = 0
	_duel._eval_adv = false
	_duel._eval_dis = false
	_duel._charge_elem_counts = {}
	for r in 3:
		if r < entries.size():
			var e: Array = entries[r]
			_duel.grid[r][0] = load(String(e[0]))
			_duel.grid_elem[r][0] = String(e[1])
			_duel.reel_system._set_grid_src(r, 0, String(e[2]))
		else:
			_duel.grid[r][0] = DuelController.GOLD_SYMBOL
			_duel.grid_elem[r][0] = "none"
			_duel.reel_system._set_grid_src(r, 0, "")
	var acc: Dictionary = _duel.combat._new_acc()
	_duel.combat._reset_turn_state()
	acc["counts"] = _duel.combat._phase_symbols(acc)
	_duel.combat._phase_defense(acc)
	_duel.combat._phase_attack(acc["counts"], acc)
	_duel.combat._phase_migrated_status(acc)
	_duel.combat._phase_skill_status(acc)
	return {"acc": acc, "shield": float(acc.get("shield", 0.0))}


func _shield_of(entries: Array) -> float:
	return float(_settle_ward(entries)["shield"])


func _ward_crit_keys() -> Array[String]:
	var out: Array[String] = []
	for id in WARDS:
		var p := String(WARDS[id]["path"])
		out.append(p)
		for wid in MIGRATED:
			out.append(p + "|" + wid)
	return out


func _load_weapons() -> Array:
	var out: Array = []
	var dir := DirAccess.open(WEAPON_DIR)
	if dir == null:
		return out
	for f in dir.get_files():
		if f.ends_with(".tres"):
			var w = load(WEAPON_DIR + "/" + f)
			if w != null:
				out.append(w)
	return out


func _weapon_id(w) -> String:
	return String(w.resource_path).get_file().get_basename()


func _has_status_symbol(w) -> bool:
	for entry in w.symbols:
		if entry != null and entry.symbol != null and String(entry.symbol.kind) == "status":
			return true
	return false


# 扫描 resources/ 下所有 .tres，返回 ward id → 引用它的武器 id 列表。
func _ward_reference_files() -> Dictionary:
	var out := {}
	for id in WARDS:
		out[id] = []
	var files: Array[String] = []
	_scan_tres("res://resources", files)
	for path in files:
		if path == String(WARDS["ember_ward"]["path"]) or path == String(WARDS["frost_ward"]["path"]) \
				or path == String(WARDS["radiant_ward"]["path"]) or path == String(WARDS["umbral_ward"]["path"]):
			continue
		var text := FileAccess.get_file_as_string(path)
		for id in WARDS:
			if text.contains(String(WARDS[id]["path"])):
				var base := path.get_file().get_basename()
				(out[id] as Array).append(base)
	return out


func _scan_tres(dir_path: String, out: Array[String]) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for f in dir.get_files():
		if f.ends_with(".tres"):
			out.append(dir_path + "/" + f)
	for d in dir.get_directories():
		_scan_tres(dir_path + "/" + d, out)


# card_meta 只需要来源表；最小 mock 避免为本套件启动完整战斗。
class MockSourceCtrl:
	var _source_element_map := {"inferno_axe": "fire"}
	var _weapon_data_by_id := {}
