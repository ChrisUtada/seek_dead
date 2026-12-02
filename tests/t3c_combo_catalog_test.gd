extends Node

# ============================================================================
# T3-3 C 轮前置：ComboCatalog 只读数据契约验收
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3c_combo_catalog_test.tscn
# ============================================================================

const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"

# 身份白名单：已登记牌谱 id 必须始终存在。新增内容不需要登记（数量由资源推导），
# 但任何一条被误删都会立刻红——只有数量推导时，删掉一条推导值也会跟着变小。
const REQUIRED_IDS := [
	"W01", "W02", "W03", "W04", "W05", "W06", "W07", "W08", "W09",
	"T01", "T02", "T03", "T04", "T05", "T06", "T07", "T08", "T09", "T10", "T11", "T12",
	"SIG_W01_FIRESWORD", "SIG_W01_FLAMESTAFF", "SIG_W01_INFERNO",
	"SIG_W02_GLACIER", "SIG_W02_ICEGUN", "SIG_W02_ICESTAFF", "SIG_W02_ZERO",
	"SIG_W03_REAPER", "SIG_W03_VENOMQUEEN",
	"SIG_W04_HOLYSWORD", "SIG_W04_SUNFORGED",
	"SIG_W05_ECLIPSE", "SIG_W05_NIGHT", "SIG_W06_EXECAXE",
	"SIG_W01_CINDERCLEAVER", "SIG_W02_FROZENSPEAR",
	"U01", "U02", "U03", "U04", "U05",
]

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
	await _run()
	print("T3CCAT|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _rows(loadout: Array, acc: Dictionary) -> Array[Dictionary]:
	return ComboCatalog.build_rows(_duel._pattern_system, loadout, _duel._pattern_tag_of, acc)


func _row(rows: Array[Dictionary], id: String) -> Dictionary:
	for r in rows:
		if String(r["id"]) == id:
			return r
	return {}


func _run() -> void:
	var loadout: Array = [IRON_SWORD, "res://resources/weapon_templates/dagger.tres"]
	var rows: Array[Dictionary] = _rows(loadout, {})

	# 数量从资源推导：非归档 PatternData + 3 条 G 系合成行。
	# 扩容自动跟随，不再写死 24；误删由 REQUIRED_IDS 身份白名单兜住。
	var expected := {"main": 0, "aux": 0, "signature": 0, "universal": 0}
	var pattern_count := 0
	for p in (_duel._pattern_system.all_patterns() as Array):
		if p == null or bool(p.get("archived")) or String(p.track) == "retired":
			continue
		pattern_count += 1
		match String(p.track):
			"weapon_attack":
				expected["main"] = int(expected["main"]) + 1
			"skill", "skill_support":
				expected["aux"] = int(expected["aux"]) + 1
			"signature":
				expected["signature"] = int(expected["signature"]) + 1
			_:
				expected["universal"] = int(expected["universal"]) + 1
	var g_count := ComboCatalog.G_ROWS.size()
	_check(rows.size() == pattern_count + g_count,
		"行数 == 资源推导值（%d PatternData + %d G，实测 %d）" % [
			pattern_count, g_count, rows.size()])

	# 分组计数同样对照资源推导值（track → 分组映射是本套件要守的契约，独立重算）。
	var counts := {"main": 0, "aux": 0, "signature": 0, "base": 0, "universal": 0}
	for r in rows:
		var g: String = String(r["group"])
		counts[g] = int(counts.get(g, 0)) + 1
	_check(int(counts["main"]) == int(expected["main"]),
		"main == 资源推导值（实测 %d / 推导 %d）" % [int(counts["main"]), int(expected["main"])])
	_check(int(counts["aux"]) == int(expected["aux"]),
		"aux == 资源推导值（实测 %d / 推导 %d）" % [int(counts["aux"]), int(expected["aux"])])
	_check(int(counts["signature"]) == int(expected["signature"]),
		"signature == 资源推导值（实测 %d / 推导 %d）" % [int(counts["signature"]), int(expected["signature"])])
	_check(int(counts["universal"]) == int(expected["universal"]),
		"universal == 资源推导值（实测 %d / 推导 %d）" % [int(counts["universal"]), int(expected["universal"])])
	_check(int(counts["base"]) == g_count,
		"base == G 系合成行数（实测 %d / 推导 %d）" % [int(counts["base"]), g_count])
	Debug.log("T3CCAT|GROUPS " + str(counts))

	# 身份白名单：登记 id 全在，且 id 不重复。
	var ids := {}
	var dup := ""
	for r in rows:
		var rid := String(r["id"])
		if ids.has(rid):
			dup = rid
		ids[rid] = true
	var missing: Array[String] = []
	for rid in REQUIRED_IDS:
		if not ids.has(rid):
			missing.append(rid)
	_check(missing.is_empty(),
		"身份白名单：%d 个登记 id 全在目录（缺 %s）" % [REQUIRED_IDS.size(), str(missing)])
	_check(dup == "", "身份白名单：目录 id 无重复（重复 %s）" % dup)

	# W07 unlocked：含 iron_sword true、不含 false
	_check(bool(_row(rows, "W07").get("unlocked", false)), "W07 unlocked（含 iron_sword）=true")
	var rows_no: Array[Dictionary] = _rows(["res://resources/weapon_templates/dagger.tres",
		"res://resources/weapon_templates/short_sword.tres"], {})
	_check(not bool(_row(rows_no, "W07").get("unlocked", false)), "W07 unlocked（不含 iron_sword）=false")

	# matched_now：acc.pattern_weapon = W07
	var acc: Dictionary = {"pattern_weapon": "W07", "lines": ["🗂 武器牌谱 W07 强化燃刃", "   🔥 强化燃刃：燃烧 +1 层"]}
	var rows_m: Array[Dictionary] = _rows(loadout, acc)
	_check(bool(_row(rows_m, "W07").get("matched_now", false)), "acc 命中时 W07 matched_now=true")
	var other_main := 0
	for r in rows_m:
		if String(r["group"]) == "main" and String(r["id"]) != "W07" and bool(r["matched_now"]):
			other_main += 1
	_check(other_main == 0, "其余 main 行 matched_now=false（实测 %d 条误命中）" % other_main)
	_check(String(_row(rows_m, "W07").get("condition_text", "")) != "", "W07 condition_text 非空")
	# 2026-11-28：W07 使用资源里的卡面短版 card_desc（纯展示），替换自动折叠文案。
	_check(String(_row(rows_m, "W07").get("condition_text", "")) == "刀刃×1＋火焰牌×2（含余烬壁垒）",
		"W07 condition_text 为卡面短版（实测 %s）" % String(_row(rows_m, "W07").get("condition_text", "")))
	var w07_res: PatternData = load("res://resources/patterns/w07_enhanced_ember.tres")
	_check(String(w07_res.desc) == "需装备铁剑：刀刃牌×1＋火焰牌×2，余烬壁垒也计入火焰牌；燃烧＋1，不增加直接伤害。",
		"W07 desc 为完整描述（实测 %s）" % String(w07_res.desc))
	_check(String(w07_res.card_desc) == "刀刃×1＋火焰牌×2（含余烬壁垒）",
		"W07 card_desc 为卡面短版（实测 %s）" % String(w07_res.card_desc))
	# W03 同符号/跨来源约束必须进目录文案，不能只显示「毒伤×3」。
	_check(String(_row(rows, "W03").get("condition_text", "")) \
		== "毒伤×3（至少两张同符号，且来自两把不同武器）",
		"W03 condition_text 含同符号与跨来源（实测 %s）" % String(_row(rows, "W03").get("condition_text", "")))
	_check(String(_row(rows_m, "W07").get("contribution_text", "")).contains("强化燃刃"),
		"W07 contribution_text 含名称（实测 %s）" % String(_row(rows_m, "W07").get("contribution_text", "")))

	# B2 反向：空 acc → 所有 matched_now=false
	var all_false := true
	for r in rows:
		if bool(r["matched_now"]):
			all_false = false
			break
	_check(all_false, "B2 空 acc 时所有 matched_now=false")

	# G 系命中接线：acc.pattern_match.patterns（同源刻）
	var acc_g: Dictionary = {"pattern_match": {"patterns": [{"id": "G01", "name": "同源刻"}]}}
	var rows_g: Array[Dictionary] = _rows(loadout, acc_g)
	_check(bool(_row(rows_g, "G01").get("matched_now", false)), "G01 命中（来自 acc.pattern_match）")
	_check(not bool(_row(rows_g, "G02").get("matched_now", false)), "G02 未命中")
	_check(not bool(_row(rows_g, "G03").get("matched_now", false)), "G03 未命中")
	var resource_hits := 0
	for r in rows_g:
		if String(r["group"]) != "base" and bool(r["matched_now"]):
			resource_hits += 1
	_check(resource_hits == 0, "G 命中时资源行全部 false（实测 %d）" % resource_hits)

	# G01+G02 可并存（同源刻与同族刻互不排斥）
	var acc_gg: Dictionary = {"pattern_match": {"patterns": [
		{"id": "G01", "name": "同源刻"}, {"id": "G02", "name": "同族刻"}]}}
	var rows_gg: Array[Dictionary] = _rows(loadout, acc_gg)
	_check(bool(_row(rows_gg, "G01").get("matched_now", false)) and bool(_row(rows_gg, "G02").get("matched_now", false)),
		"G01+G02 同时命中（同源+同族并存）")

	# 只读证明：seed / enemy_hp / enemy_armor 不变
	var seed0: int = _duel._reward_system._loot.seed_value()
	var hp0: int = _duel.enemy_hp
	var armor0: int = _duel.enemy_armor
	var _ignored: Array[Dictionary] = _rows(loadout, acc)
	_check(_duel._reward_system._loot.seed_value() == seed0, "只读：_loot.seed_value() 不变（%d）" % seed0)
	_check(_duel.enemy_hp == hp0, "只读：enemy_hp 不变（%d）" % hp0)
	_check(_duel.enemy_armor == armor0, "只读：enemy_armor 不变（%d）" % armor0)
