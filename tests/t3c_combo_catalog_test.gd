extends Node

# ============================================================================
# T3-3 C 轮前置：ComboCatalog 只读数据契约验收
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/t3c_combo_catalog_test.tscn
# ============================================================================

const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"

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

	# 行数 24 = 21 PatternData（含 W07，且已归档的 SIG_W01_EMBER 不展示）+ 3 合成 G 行。
	# 历史：工单写的 24/21/11 是 W07 入库前的数字；W07 入库后 main 由 6→7、总数 25；
	# T3 阶段 1 归档 SIG_W01_EMBER 后 signature 12→11、总数回到 24。
	_check(rows.size() == 24, "行数 == 24（21 PatternData + 3 G，实测 %d）" % rows.size())

	# 分组计数
	var counts := {"main": 0, "aux": 0, "signature": 0, "base": 0, "universal": 0}
	for r in rows:
		var g: String = String(r["group"])
		counts[g] = int(counts.get(g, 0)) + 1
	_check(int(counts["main"]) == 7, "main 7（W01–W07，实测 %d）" % int(counts["main"]))
	_check(int(counts["aux"]) == 3, "aux 3（T01–T03，实测 %d）" % int(counts["aux"]))
	_check(int(counts["signature"]) == 11, "signature 11（10 sig_* + s02，归档 EMBER 不展示，实测 %d）" % int(counts["signature"]))
	_check(int(counts["base"]) == 3, "base 3（G01–G03，实测 %d）" % int(counts["base"]))
	Debug.log("T3CCAT|GROUPS " + str(counts))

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
