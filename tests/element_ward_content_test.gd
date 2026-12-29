extends Node

# ============================================================================
# W14-E4（2026-12-09）：攻击元素内容接入与防御符号核对。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/element_ward_content_test.tscn
#
# 冻结名单：W14-E0 §3.1–§3.4。
# 本套件只读 RoomData / 符号资源 / 机制声明，不改结算。
#
# A 普通：11/36 只在 heavy/double 携带约定元素；其余 25 只 none。
# B 精英：7/12 只在 heavy 携带；heavy 不是首拍且前面有普通攻击/教学拍。
# C Boss：冰封铁瓮 heavy 冰；躁怒元素使 P1 火 / P2 冰 / steal none；
#   碎裂魔王 P1 火 / P2 冰 / P3 毒；勇者的阴影自身 none，投影表为空。
# D 防御符号（Sprint 2C）：火/冰/毒/光/暗五系均有对应元素盾（新增 poison = venom_ward）。
# E 不按 RoomData.element 自动映射：未列入名单的房间即使主题元素非 none 也保持 none。
# ============================================================================

const NORMAL_TABLE := {
	"炎锋群蝠": ["a2_swarm_fire", "double", "fire"],
	"毒针群蝠": ["a3_swarm_poison", "double", "poison"],
	"圣辉游侠": ["a3_striker_light", "heavy", "light"],
	"湮灭使徒": ["annihilation_apostle", "heavy", "fire"],
	"熔壳壁垒": ["a3_bulwark_fire", "heavy", "fire"],
	"辉光游侠": ["a1_striker_light", "heavy", "light"],
	"坍缩星核": ["collapsing_core", "heavy", "light"],
	"虚空回响": ["void_echo", "heavy", "dark"],
	"暮色蛮兵": ["a2_brute_dark", "heavy", "dark"],
	"圣壳壁垒": ["a2_bulwark_light", "heavy", "light"],
	"毒壳壁垒": ["a1_bulwark_poison", "heavy", "poison"],
}

const ELITE_TABLE := {
	"寒铁精英": ["a1_elite_brute_ice", "ice"],
	"炎爆群王": ["a2_elite_swarmking_fire", "fire"],
	"终末庄家": ["a3_elite_trickster_dark", "dark"],
	"圣盾守关": ["a3_elite_warden_light", "light"],
	"锈铁傀儡": ["acid_golem", "ice"],
	"邪颂祭司": ["blasphemy_priest", "poison"],
	"终焉守望": ["final_watcher", "light"],
}

const DEFENSE_TABLE := {
	"fire": ["ember_ward"],
	"ice": ["frost_ward"],
	"light": ["aegis", "radiant_ward", "sanctuary"],
	"dark": ["umbral_ward"],
	"poison": ["venom_ward"],
	"none": ["block", "guard", "iron_wall"],
}

var _duel: DuelController
var _checks := 0
var _fails := 0


func _ready() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	_duel = await _spawn_duel()
	if _duel == null:
		print("E4|RESULT FAIL (boot)")
		get_tree().quit(2)
		return

	_group_a_normals()
	_group_b_elites()
	_group_c_bosses()
	_group_d_defense_symbols()
	_group_e_no_auto_map()

	print("E4|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# A · 普通 11/36
# ---------------------------------------------------------------------------
func _group_a_normals() -> void:
	for nm in NORMAL_TABLE:
		var row: Array = NORMAL_TABLE[nm]
		var room := _room(String(row[0]))
		_check(room != null and String(room.name) == nm,
			"A 找到普通 %s（%s）" % [nm, row[0]])
		if room == null:
			continue
		var by_type: Dictionary = room.attack_element_by_type
		_check(String(by_type.get(String(row[1]), "none")) == String(row[2]),
			"A %s：%s 携带 %s（实际 %s）" % [nm, row[1], row[2], String(by_type.get(String(row[1]), "none"))])
		_check(by_type.size() == 1 and String(room.attack_element) == "none",
			"A %s：只在该类型投放，其余 none（%s）" % [nm, str(by_type)])

	var missing: Array[String] = []
	for nm in NORMAL_TABLE:
		if _room(String(NORMAL_TABLE[nm][0])) == null:
			missing.append(nm)
	_check(missing.is_empty(), "A 11 只普通全部落盘（缺 %s）" % str(missing))


# ---------------------------------------------------------------------------
# B · 精英 7/12 + 教学前置
# ---------------------------------------------------------------------------
func _group_b_elites() -> void:
	for nm in ELITE_TABLE:
		var row: Array = ELITE_TABLE[nm]
		var room := _room(String(row[0]))
		_check(room != null and String(room.name) == nm,
			"B 找到精英 %s（%s）" % [nm, row[0]])
		if room == null:
			continue
		var by_type: Dictionary = room.attack_element_by_type
		_check(String(by_type.get("heavy", "none")) == String(row[1]),
			"B %s：heavy = %s（实际 %s）" % [nm, row[1], String(by_type.get("heavy", "none"))])
		_check(by_type.size() == 1 and String(room.attack_element) == "none",
			"B %s：只给 heavy，其余 none（%s）" % [nm, str(by_type)])
		# 用户口径：元素 heavy 前必须有普通攻击/教学拍，且不是首拍。
		var cycle: Array[String] = room.intent_cycle
		var hi: int = cycle.find("heavy")
		_check(hi > 0, "B %s：heavy 不是首拍（index=%d，%s）" % [nm, hi, str(cycle)])
		var teach := ""
		for i in range(0, maxi(0, hi)):
			if String(cycle[i]) != "heavy":
				teach = String(cycle[i])
				break
		_check(teach in ["attack", "lock", "jam", "rule"],
			"B %s：heavy 前有普通攻击/教学拍（%s → heavy，%s）" % [nm, teach, str(cycle)])
		_check(hi > 0 and String(cycle[hi - 1]) in ["attack", "lock", "jam", "rule"],
			"B %s：heavy 紧前一拍也是普通/教学（%s，%s）" % [
				nm, String(cycle[hi - 1]) if hi > 0 else "无", str(cycle)])


# ---------------------------------------------------------------------------
# C · Boss
# ---------------------------------------------------------------------------
func _group_c_bosses() -> void:
	# C1 冰封铁瓮：heavy = ice，attack 无元素。
	var urn := _room("frozen_urn")
	_check(urn != null and String(urn.attack_element_by_type.get("heavy", "none")) == "ice",
		"C1 冰封铁瓮 heavy = ice（%s）" % (str(urn.attack_element_by_type) if urn != null else "缺失"))
	_check(urn != null and String(urn.attack_element_by_type.get("attack", "none")) == "none",
		"C1 冰封铁瓮 attack 保持 none")

	# C2 躁怒元素使：房间默认 fire；P2 机制显式切 ice；steal 拍 finalize 后 none。
	var manic := _room("manic_elementalist")
	_check(manic != null and String(manic.attack_element) == "fire",
		"C2 躁怒元素使 P1 默认 fire（%s）" % (String(manic.attack_element) if manic != null else "缺失"))
	var bg = load("res://scripts/battle/gimmicks/bipolar_phase_gimmick.gd").new()
	_duel.enemy_intent = {"type": "heavy", "value": 10}
	bg._phase2 = false
	bg._turns = 1
	bg._stamp_phase_attack_element(_duel, "ice")
	_check(_duel.enemy_intent.get("attack_element", "") == "ice",
		"C2 躁怒元素使 P2 机制声明 ice（%s）" % str(_duel.enemy_intent))
	_duel.enemy_intent = {"type": "steal", "value": 0}
	bg._stamp_phase_attack_element(_duel, "ice")
	_check(not _duel.enemy_intent.has("attack_element"),
		"C2 躁怒元素使 steal 不写元素（%s）" % str(_duel.enemy_intent))

	# C3 碎裂魔王：P1 火 / P2 冰 / P3 毒（机制显式声明）。
	var sg = load("res://scripts/battle/gimmicks/split_ego_gimmick.gd").new()
	_duel.turn_count = 1
	_duel.enemy_atk = 20
	sg._phase2 = false
	sg._phase3 = false
	sg._force_cycle(_duel, ["attack", "heavy"])
	_check(_duel.enemy_intent.get("attack_element", "") == "fire",
		"C3 碎裂魔王 P1 = fire（%s）" % str(_duel.enemy_intent))
	sg._phase2 = true
	sg._force_cycle(_duel, ["attack", "heavy"])
	_check(_duel.enemy_intent.get("attack_element", "") == "ice",
		"C3 碎裂魔王 P2 = ice（%s）" % str(_duel.enemy_intent))
	sg._phase3 = true
	sg._force_cycle(_duel, ["attack", "heavy"])
	_check(_duel.enemy_intent.get("attack_element", "") == "poison",
		"C3 碎裂魔王 P3 = poison（%s）" % str(_duel.enemy_intent))

	# C4 勇者的阴影：自身 none；投影表为空且无参数声明。
	var hero := _room("hero_shadow")
	_check(hero != null and String(hero.attack_element) == "none"
			and (hero.attack_element_by_type as Dictionary).is_empty(),
		"C4 勇者自身攻击 none（%s）" % (str(hero.attack_element_by_type) if hero != null else "缺失"))
	_check(hero != null and not (hero.gimmick_params as Dictionary).has("projection_attack_elements"),
		"C4 投影攻击元素表保持空（未声明 = none）")


# ---------------------------------------------------------------------------
# D · 防御符号
# ---------------------------------------------------------------------------
func _group_d_defense_symbols() -> void:
	for elem in DEFENSE_TABLE:
		for sym_id in DEFENSE_TABLE[elem]:
			var sym = load("res://resources/symbols/%s.tres" % sym_id)
			_check(sym != null and String(sym.kind) == "shield" and String(sym.element) == elem,
				"D %s：%s = %s 盾（实际 %s/%s）" % [
					elem, String(sym_id), elem,
					String(sym.kind) if sym != null else "缺失",
					String(sym.element) if sym != null else "缺失"])
	# 毒没有防御符号：扫描全部盾符号确认。
	var poison_shields: Array[String] = []
	for f in _files("res://resources/symbols"):
		if not f.ends_with(".tres"):
			continue
		var sym = load("res://resources/symbols/" + f)
		if sym != null and String(sym.kind) == "shield" and String(sym.element) == "poison":
			poison_shields.append(String(sym.name))
	_check(poison_shields.size() == 1 and poison_shields.has("毒瘴壁垒"),
		"D Sprint 2C 补齐唯一毒系防御符号「毒瘴壁垒」（%s）" % str(poison_shields))


# ---------------------------------------------------------------------------
# E · 不按 RoomData.element 自动映射
# ---------------------------------------------------------------------------
func _group_e_no_auto_map() -> void:
	var roster := {}
	for nm in NORMAL_TABLE:
		roster[String(NORMAL_TABLE[nm][0])] = true
	for nm in ELITE_TABLE:
		roster[String(ELITE_TABLE[nm][0])] = true
	var leaked: Array[String] = []
	var themed_none: Array[String] = []
	for f in _files("res://resources/rooms"):
		if not f.ends_with(".tres"):
			continue
		var stem := f.trim_suffix(".tres")
		if roster.has(stem):
			continue
		var room: RoomData = load("res://resources/rooms/" + f)
		if room == null or not (String(room.kind) in ["normal", "elite"]):
			continue
		if String(room.element) != "none" and String(room.element) != "":
			themed_none.append(String(room.name))
		if String(room.attack_element) != "none" or not (room.attack_element_by_type as Dictionary).is_empty():
			leaked.append("%s(%s)" % [String(room.name), str(room.attack_element_by_type)])
	_check(leaked.is_empty(),
		"E 名单外普通/精英一律 none，不按主题元素映射（泄漏 %s）" % str(leaked))
	_check(not themed_none.is_empty(),
		"E 确有主题元素非 none 但未入名单的房间保持 none（%d 只）" % themed_none.size())


# ---------------------------------------------------------------------------
# 夹具
# ---------------------------------------------------------------------------
func _room(stem: String) -> RoomData:
	return load("res://resources/rooms/%s.tres" % stem)


func _files(dir_path: String) -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	dir.list_dir_begin()
	var f := dir.get_next()
	while f != "":
		if not dir.current_is_dir():
			out.append(f)
		f = dir.get_next()
	dir.list_dir_end()
	return out


func _spawn_duel() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel := scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.demo_config.enabled = false
	duel.selected_loadout.assign(["res://resources/weapon_templates/fire_sword.tres",
		"res://resources/weapon_templates/frost_dagger.tres"])
	duel.selected_consumables.clear()
	duel.selected_skills.clear()
	duel.selected_charms.clear()
	duel._confirm_loadout()
	await get_tree().process_frame
	return duel


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
