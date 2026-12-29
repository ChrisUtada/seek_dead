extends Node

# ============================================================================
# 牌谱条件契约：三格上限 / [A,B,B] 分配 / 条件键白名单 / any 语义
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/pattern_contract_3slot_test.tscn
#
# 0.1 事实：PAYLINES 只有 1 行 3 格；PatternMatcher.solve_rule 在
#     valid.size() < conds.size() 时直接 false。因此任何 4 条件规则在实际
#     三格语境永远不可达。本套件把该限制固化为契约，而不是改 matcher 行为。
# 0.2 条件键（本套件统一）：
#     A = {symbol_category:flame, kind:damage, source_kind:weapon}
#     B = {kind:damage, source_element:fire}
#     C = {source_kind:weapon}
#     D = {symbol_category:flame, kind:damage}
#     E = {sym:flame_special}
#     F = {any:true}   ← 仅「任意合法牌」，不是通用匹配运算符
# ============================================================================

const MATCHER := preload("res://scripts/battle/pattern_matcher.gd")
const TestRooms := preload("res://tests/helpers/test_rooms.gd")
const PATTERN_DIR := "res://resources/patterns"
const SYMBOL_DIR := "res://resources/symbols"

const RULE_KEYS := ["all", "same_symbol_min", "same_symbol_cross_source",
	"min_distinct_sources", "min_weapon_rarity", "enemy_status_min"]
const COND_KEYS := [
	"sym", "element", "source", "kind", "source_kind",
	"source_element", "skill_role", "symbol_category", "any", "kinds",
]

var _checks := 0
var _fails := 0
var _duel


func _ready() -> void:
	await get_tree().process_frame
	await _run()
	print("PAT3SLOT|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(ok: bool, msg: String) -> void:
	_checks += 1
	if ok:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _run() -> void:
	# 三格事实：实际支付线仅 3 格。
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	_duel = scene.instantiate()
	add_child(_duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(_duel.PAYLINES.size() == 1 and (_duel.PAYLINES[0] as Array).size() == 3,
		"0.1 支付线恰为 1 行 3 格（实测 %d 行 / %d 格）" % [
			_duel.PAYLINES.size(), (_duel.PAYLINES[0] as Array).size()])
	_duel.queue_free()
	await get_tree().process_frame

	# A1 + A4：扫描全部牌谱，条件数上限 3、生效牌谱恰为 3，键白名单。
	# 资源目录有 2 个历史遗留（s02_frostfire_dual / sig_ember_sword）：2026-12-03 起
	# track=retired，只保留资源、不进入任何目录/匹配；条件数不再按生效牌谱口径要求。
	var pattern_count := 0
	var bad_cond_count: Array[String] = []
	var over_cap: Array[String] = []
	var dead_resources: Array[String] = []
	var retired_resources: Array[String] = []
	var bad_keys: Array[String] = []
	var illegal_kinds: Array[String] = []
	var dir := DirAccess.open(PATTERN_DIR)
	var files: Array[String] = []
	if dir != null:
		for f in dir.get_files():
			if f.ends_with(".tres"):
				files.append(f)
	files.sort()
	for f in files:
		var p = load(PATTERN_DIR + "/" + f)
		if p == null:
			continue
		pattern_count += 1
		var rule: Dictionary = p.match_rule
		var conds: Array = rule.get("all", [])
		var is_dead := String(p.track) == "signature" \
			and String(p.get("base_pattern_id")) == ""
		var is_retired := String(p.track) == "retired"
		if is_dead:
			dead_resources.append("%s=%d" % [f.get_basename(), conds.size()])
		if is_retired:
			retired_resources.append("%s=%d" % [f.get_basename(), conds.size()])
		if conds.size() > 3:
			over_cap.append("%s=%d" % [f.get_basename(), conds.size()])
		elif conds.size() != 3 and not is_dead and not is_retired:
			bad_cond_count.append("%s=%d" % [f.get_basename(), conds.size()])
		for k in rule.keys():
			if not (String(k) in RULE_KEYS):
				bad_keys.append("%s.rule.%s" % [f.get_basename(), String(k)])
		for c in conds:
			if not (c is Dictionary):
				bad_keys.append("%s.cond=<非字典>" % f.get_basename())
				continue
			# A2 静态检查：同一条件不得同时写 kind 与 kinds（运行时也会拒，但不能静默写错）。
			if (c as Dictionary).has("kind") and (c as Dictionary).has("kinds"):
				illegal_kinds.append("%s.cond[%d]" % [f.get_basename(), conds.find(c)])
			for k in (c as Dictionary).keys():
				if not (String(k) in COND_KEYS):
					bad_keys.append("%s.cond.%s" % [f.get_basename(), String(k)])
	_check(pattern_count >= 21, "A1 扫描到全部牌谱（实测 %d 条）" % pattern_count)
	_check(over_cap.is_empty(),
		"A1 无牌谱超过 3 条件（三格上限；异常 %s）" % str(over_cap))
	_check(bad_cond_count.is_empty(),
		"A1 生效牌谱条件数恰为 3（异常 %s）" % str(bad_cond_count))
	_check(dead_resources.is_empty(),
		"A1 无缺 base_pattern_id 的签名死资源（异常 %s）" % str(dead_resources))
	_check(retired_resources == [
		"s02_frostfire_dual=2",
		"sig_absolute_zero=3",
		"sig_cinder_cleaver=3",
		"sig_eclipse=3",
		"sig_ember_sword=3",
		"sig_exec_axe=3",
		"sig_fire_sword=3",
		"sig_flame_staff=3",
		"sig_frozen_spear=3",
		"sig_glacier=3",
		"sig_holy_sword=3",
		"sig_ice_gun=3",
		"sig_ice_staff=3",
		"sig_inferno=3",
		"sig_night_scythe=3",
		"sig_plague_reaper=3",
		"sig_sunforged=3",
		"sig_venom_queen=3",
		"t04_iron_wall=3",
		"t05_fire_breath=3",
		"t06_aegis=3",
		"t07_venom_bolt=3",
		"t08_radiant_lance=3",
		"t09_shadow_bolt=3",
		"t10_rage=3",
		"t11_meteor=3",
		"t12_stone_shot=3",
		"w07_enhanced_ember=3",
		"w09_bulwark=3"
	],
		"A1 全部退役资源（29 个文件）均移入 retired 轨：%s" % str(retired_resources))
	_check(bad_keys.is_empty(),
		"A4 条件/规则键均在白名单内（异常 %s）" % str(bad_keys))
	_check(illegal_kinds.is_empty(),
		"A2 全仓 match_rule 无「同条件 kind+kinds」非法组合（异常 %s）" % str(illegal_kinds))

	# A2：4 条件反例。
	# 注意：条件 B 要求 kind=damage，故 B 卡必须用伤害符号。
	# flame_special 是 kind=special，只能满足 symbol_category 条件，不能顶 B。
	var fire_a := _card("fire_slash", "fire", "weapon", "fire")
	var fire_b := _card("ember_spark", "fire", "weapon", "fire")
	var fire_c := _card("ember_spark", "fire", "weapon", "fire")
	var ice := _card("ice_crystal", "ice", "weapon", "ice")
	var rule4 := {"all": [
		{"symbol_category": "flame", "kind": "damage", "source_kind": "weapon"},
		{"kind": "damage", "source_element": "fire"},
		{"kind": "damage", "source_element": "fire"},
		{"source_kind": "weapon"},
	]}
	_check(not MATCHER.solve_rule([fire_a, fire_b, fire_c], rule4),
		"A2 4 条件规则 + 3 张合法牌 → false（三格语境不可达）")
	# matcher 本身按传入牌数求解；给 4 张牌会成立，说明限制来自牌数而非硬编码 3。
	_check(MATCHER.solve_rule([fire_a, fire_b, fire_c, ice], rule4),
		"A2 4 条件规则 + 4 张合法牌 → true（限制来自三格牌数，不是 matcher 特判）")

	# A3：[A,B,B] 分配语义。
	var rule_abb := {"all": [
		{"symbol_category": "flame", "kind": "damage", "source_kind": "weapon"},
		{"kind": "damage", "source_element": "fire"},
		{"kind": "damage", "source_element": "fire"},
	]}
	_check(MATCHER.solve_rule([fire_a, fire_b, fire_c], rule_abb),
		"A3 三张不同牌（flame 伤害武器牌 + 两张火伤牌）→ 命中")
	_check(not MATCHER.solve_rule([fire_a, fire_c, ice], rule_abb),
		"A3 两张火伤牌 + 一张非火伤牌 → 不命中")
	# 只有两张火伤牌时，第三张不可复用：同一张牌不能顶两个 B 条件。
	_check(not MATCHER.solve_rule([fire_a, fire_c, _card("ember_ward", "fire", "weapon", "fire")], rule_abb),
		"A3 仅两张火伤牌、第三张为护盾牌 → 不命中（同一张牌不顶两个条件）")

	# A5：{"any":true} 任意合法牌；valid=false / trash / miss 不命中。
	var any_rule := {"all": [{"any": true}]}
	_check(MATCHER.solve_rule([_card("ember_ward", "fire", "weapon", "fire")], any_rule),
		"A5 any 命中合法护盾牌")
	_check(MATCHER.solve_rule([ice], any_rule), "A5 any 命中合法伤害牌")
	var invalid := _card("fire_slash", "fire", "weapon", "fire")
	invalid["valid"] = false
	_check(not MATCHER.solve_rule([invalid], any_rule), "A5 any 不命中 valid=false")
	_check(not MATCHER.solve_rule([_card("miss", "none", "resource", "none")], any_rule),
		"A5 any 不命中 MISS")
	_check(not MATCHER.solve_rule([_card("trash", "none", "resource", "none")], any_rule),
		"A5 any 不命中废铁")

	# A6：{"source": ...} 只按来源 id 匹配，不支持完整路径；无来源牌不命中。
	# 武器 id = 资源名（fire_sword），技能 id = "skill:<资源名>"；
	# 完整路径只存在于卡片字段 source_path，条件不支持按路径匹配。
	var weapon_path := "res://resources/weapon_templates/fire_sword.tres"
	var src_card := _card("fire_slash", "fire", "weapon", "fire", "fire_sword")
	_check(not MATCHER.solve_rule([src_card], {"all": [{"source": weapon_path}]}),
		"A6 武器卡 + source 传完整路径 → 不命中（source 只认 id）")
	_check(MATCHER.solve_rule([src_card], {"all": [{"source": "fire_sword"}]}),
		"A6 武器卡 + source 传 \"fire_sword\" → 命中")
	var skill_card := _card("arcane_bolt", "arcane", "skill", "none", "skill:magic_bolt")
	_check(MATCHER.solve_rule([skill_card], {"all": [{"source": "skill:magic_bolt"}]}),
		"A6 技能卡 + source 传 \"skill:<技能名>\" → 命中")
	_check(not MATCHER.solve_rule([skill_card],
		{"all": [{"source": "res://resources/skills/magic_bolt.tres"}]}),
		"A6 技能卡 + source 传完整技能路径 → 不命中")
	for no_src in [
		_card("essence_fire", "fire", "resource", "none"),
		_card("gold", "none", "resource", "none"),
		_card("miss", "none", "resource", "none"),
		_card("trash", "none", "resource", "none"),
	]:
		var sym_name := String(no_src["sym"].resource_path).get_file().get_basename()
		_check(not MATCHER.solve_rule([no_src], {"all": [{"source": "fire_sword"}]}),
			"A6 无来源牌（%s）不命中 source 条件" % sym_name)

	# B：卡面文案（走真实 ComboCatalog._condition_text，不只测 matcher）。
	var sig_fs = load(PATTERN_DIR + "/sig_fire_sword.tres")
	var sig_staff = load(PATTERN_DIR + "/sig_flame_staff.tres")
	var fs_text := ComboCatalog._condition_text(sig_fs)
	var staff_text := ComboCatalog._condition_text(sig_staff)
	# 注：签名第三条条件当前是 {"source":"fire_sword"}（无 kind），按 A1 规则文案为
	# 「火焰剑牌」；不能写成「火焰剑伤害牌」——该条件并不要求 kind=damage（燃烧牌也能顶）。
	var fs_expect := "火焰 + 火系伤害 + 火焰剑牌"
	var staff_expect := "火斩＋余烬迸发＋火系伤害"
	_check(fs_text == fs_expect,
		"B1 火焰剑签名完整文案：%s（期望 %s）" % [fs_text, fs_expect])
	_check(fs_text.contains("火焰") and fs_text.contains("火系伤害")
			and fs_text.contains("火焰剑牌"),
		"B1 火焰剑签名文案含「火焰」「火系伤害」「火焰剑牌」：%s" % fs_text)
	_check(staff_text == staff_expect,
		"B1 焚世法杖签名完整文案：%s（期望 %s）" % [staff_text, staff_expect])
	_check(staff_text.contains("余烬迸发"),
		"B1 焚世法杖签名文案含「余烬迸发」：%s" % staff_text)
	_check(not staff_text.contains("炎爆") and not staff_text.contains("无属性")
			and not staff_text.contains("任意牌"),
		"B1 焚世法杖文案不含「炎爆」「无属性」「任意牌」：%s" % staff_text)
	_check(not fs_text.contains("任意牌") and not staff_text.contains("任意牌"),
		"B2 两条签名文案不出现「任意牌」（%s / %s）" % [fs_text, staff_text])
	# 纯展示改动证明：match_rule 行文本哈希与改动前一致。
	var staff_rule_sha := "405ebfb589117b1bb53f2ef55c3d38cab00f3cc497875667c1f369ff95cdf2f1"
	var sf := FileAccess.open(PATTERN_DIR + "/sig_flame_staff.tres", FileAccess.READ)
	_check(sf != null, "B1 焚世法杖签名文件可读")
	if sf != null:
		var rule_text := ""
		while not sf.eof_reached():
			var l := sf.get_line()
			if l.begins_with("match_rule = "):
				rule_text = l.trim_prefix("match_rule = ").trim_suffix("\r")
				break
		sf.close()
		var hctx := HashingContext.new()
		hctx.start(HashingContext.HASH_SHA256)
		hctx.update(rule_text.to_utf8_buffer())
		var got_sha := hctx.finish().hex_encode()
		_check(rule_text != "" and got_sha == staff_rule_sha,
			"B1 焚世法杖 match_rule 未变（sha256 %s）" % got_sha)
	_check(not fs_text.contains("flame") and not staff_text.contains("flame"),
		"B2 两条签名文案不再出现英文类别 flame")
	var blade_p = _pattern_with({"all": [{"symbol_category": "blade", "kind": "damage"}]})
	var proj_p = _pattern_with({"all": [{"symbol_category": "projectile", "kind": "damage"}]})
	var blade_text := ComboCatalog._condition_text(blade_p)
	var proj_text := ComboCatalog._condition_text(proj_p)
	_check(blade_text.contains("刀刃"), "B3 blade 类别文案为「刀刃」：%s" % blade_text)
	_check(proj_text.contains("projectile") and not proj_text.contains("刀刃"),
		"B3 未映射类别 projectile 保持原文：%s" % proj_text)

	# C：solve_rule 真值表（改动前冻结；本段只改显示，结果必须逐项相同）。
	var sets := [
		[_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("burn", "fire", "weapon", "fire", "fire_sword"),
			_card("fire_slash", "fire", "weapon", "fire", "flame_staff")],
		[_card("flame_special", "fire", "weapon", "fire", "flame_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("fire_slash", "fire", "weapon", "fire", "flame_staff")],
		[_card("flame_special", "fire", "weapon", "fire", "flame_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("flame_special", "fire", "weapon", "fire", "flame_staff")],
		[_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword")],
		[_card("ice_crystal", "ice", "weapon", "ice", "ice_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("flame_special", "fire", "weapon", "fire", "flame_staff")],
	]
	var expect_fs := [true, false, false, true, false]
	for i in sets.size():
		_check_MATCHER_truth(sets[i], sig_fs.match_rule, expect_fs[i],
			"C3 真值表 SIG_W01_FIRESWORD 组 %d" % (i + 1))

	# C4：焚世法杖新规则（余烬迸发）真值表——2026-11-29 采用时冻结。
	# 规则：[火焰类别伤害牌] + [ember_spark] + [火系伤害牌]，三张不同牌。
	# 旧规则 S1/S2′ 官方 12.3% 的历史结论保留在 docs/_evidence，不在此删除。
	var staff_sym := ""
	for c in (sig_staff.match_rule.get("all", []) as Array):
		if (c as Dictionary).has("sym"):
			staff_sym = String(c["sym"])
	_check(staff_sym == SYMBOL_DIR + "/ember_spark.tres",
		"C4 焚世法杖签名精确符号条件为 ember_spark（实测 %s）" % staff_sym)
	var staff_sets := [
		# 1 双 ember_spark（第三张火斩顶第一条件）
		[_card("ember_spark", "fire", "weapon", "fire", "flame_staff"),
			_card("ember_spark", "fire", "weapon", "fire", "flame_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "inferno_axe")],
		# 2 ember_spark + fire_slash（火斩顶第一/第三条件）
		[_card("ember_spark", "fire", "weapon", "fire", "flame_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "inferno_axe"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword")],
		# 3 无 ember_spark
		[_card("fire_slash", "fire", "weapon", "fire", "inferno_axe"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("fire_slash", "fire", "weapon", "fire", "inferno_axe")],
		# 4 含余烬壁垒（护盾，不能顶第二条件）
		[_card("ember_ward", "fire", "weapon", "fire", "flame_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "inferno_axe"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword")],
		# 5 含 flame_special（旧身份符号不再满足）
		[_card("flame_special", "fire", "weapon", "fire", "flame_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "inferno_axe"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword")],
		# 6 三张 ember_spark：ember_spark 无 flame 类别，不能顶第一条件
		[_card("ember_spark", "fire", "weapon", "fire", "flame_staff"),
			_card("ember_spark", "fire", "weapon", "fire", "flame_staff"),
			_card("ember_spark", "fire", "weapon", "fire", "flame_staff")],
	]
	var expect_staff_new := [true, true, false, false, false, false]
	for i in staff_sets.size():
		_check_MATCHER_truth(staff_sets[i], sig_staff.match_rule, expect_staff_new[i],
			"C4 真值表 SIG_W01_FLAMESTAFF（余烬迸发）组 %d" % (i + 1))
	var path_rule := {"all": [{"source": "res://resources/weapon_templates/fire_sword.tres"}]}
	var id_rule := {"all": [{"source": "fire_sword"}]}
	var fs_card := _card("fire_slash", "fire", "weapon", "fire", "fire_sword")
	_check(not MATCHER.solve_rule([fs_card], path_rule),
		"C3 source 路径不命中（真值表口径）")
	_check(MATCHER.solve_rule([fs_card], id_rule),
		"C3 source id 命中（真值表口径）")

	_test_min_distinct_sources()
	_test_enemy_status_min()
	_test_w08_w09_rules()
	_test_t04_t06_rules()
	_test_t07_t09_rules()
	_test_t10_t12_rules()
	_test_anomaly_matching()
	_test_anomaly_resources()
	_test_kinds_key()
	_test_undeclared_zero_behavior()
	await _test_scene_unchanged()


# D：min_distinct_sources 规则级字段——正反例、空来源、回溯继续性。
func _test_min_distinct_sources() -> void:
	var base := {"all": [{"source_kind": "weapon"}, {"source_kind": "weapon"}, {"any": true}]}
	var r2 := base.duplicate(true)
	r2["min_distinct_sources"] = 2
	var c_a := _card("fire_slash", "fire", "weapon", "fire", "fire_sword")
	var c_b := _card("fire_slash", "fire", "weapon", "fire", "fire_sword")
	var c_c := _card("fire_slash", "fire", "weapon", "fire", "flame_staff")
	var c_same3 := _card("fire_slash", "fire", "weapon", "fire", "fire_sword")
	_check(MATCHER.solve_rule([c_a, c_b, c_c], r2),
		"D2 =2：两张同源 + 一张异源 → 命中")
	_check(not MATCHER.solve_rule([c_a, c_b, c_same3], r2),
		"D2 =2：三张同源 → 不命中")

	var c_empty := _card("fire_slash", "fire", "weapon", "fire", "")
	_check(not MATCHER.solve_rule([c_a, c_b, c_empty], r2),
		"D3 =2：空来源不计入（仅 1 个非空来源）→ 不命中")
	_check(MATCHER.solve_rule([c_a, c_empty, c_c], r2),
		"D3 =2：空来源 + 两个不同非空来源 → 命中")

	var r3 := base.duplicate(true)
	r3["min_distinct_sources"] = 3
	_check(not MATCHER.solve_rule([c_a, c_b, c_same3], r3),
		"D4 =3：三张同源 → 不命中")
	var c_d := _card("fire_slash", "fire", "weapon", "fire", "inferno_axe")
	_check(MATCHER.solve_rule([c_a, c_c, c_d], r3),
		"D4 =3：三张异源 → 命中")

	# 首个完整分配（cond0→n_x, cond1→n_x2）来源只有 iron_sword，应继续回溯
	# 到 cond1→n_y（mace）后命中；若提前剪枝会漏解。
	var cont_rule := {"all": [
		{"source_kind": "weapon"},
		{"kind": "damage", "source_element": "none"},
	], "min_distinct_sources": 2}
	var n_x := _card("iron_slash", "none", "weapon", "none", "iron_sword")
	var n_x2 := _card("iron_slash", "none", "weapon", "none", "iron_sword")
	var n_y := _card("iron_slash", "none", "weapon", "none", "mace")
	_check(MATCHER.solve_rule([n_x, n_x2, n_y], cont_rule),
		"D5 首个完整解来源不足、换分配可满足 → 命中（回溯未提前剪枝）")


# E：enemy_status_min 规则键（2026-12-01）——满足 / 不满足 / 未声明三态。
# 只读调用方传入的「回合开始前」状态快照，绝不读取本回合新挂的层。
func _test_enemy_status_min() -> void:
	var one := _card("fire_slash", "fire", "weapon", "fire", "fire_sword")
	var rule := {"all": [{"kind": "damage"}], "enemy_status_min": {"poison": 4}}
	_check(MATCHER.solve_rule([one], rule, false, {"poison": 4}),
		"D6 enemy_status_min 满足（回合开始毒 4）→ 命中")
	_check(MATCHER.solve_rule([one], rule, false, {"poison": 6}),
		"D6 enemy_status_min 超过阈值（毒 6）→ 命中")
	_check(not MATCHER.solve_rule([one], rule, false, {"poison": 3}),
		"D6 enemy_status_min 不满足（毒 3）→ 不命中")
	_check(not MATCHER.solve_rule([one], rule, false, {}),
		"D6 enemy_status_min 声明了但无快照 → fail-closed 不命中")
	# 默认不检查：unknow 规则未声明该键时，空快照照样命中。
	var no_key := {"all": [{"kind": "damage"}]}
	_check(MATCHER.solve_rule([one], no_key, false, {}),
		"D6 未声明 enemy_status_min → 默认不检查，空快照命中")
	# 本回合新挂的层不参与：快照仍是回合开始值（3），即使实时毒层已到 5 也不命中。
	_check(not MATCHER.solve_rule([one], rule, false, {"poison": 3}),
		"D6 实时层数被本回合污染也不看，只看回合开始快照")
	# 规则静态声明检查：四条新签名都恰为 3 条件且键在白名单内（A4 已覆盖全仓）。
	var sig = load(PATTERN_DIR + "/sig_venom_queen.tres")
	_check(sig != null and (sig.match_rule as Dictionary).has("enemy_status_min"),
		"D6 SIG_W03_VENOMQUEEN 资源声明 enemy_status_min")
	_check(sig != null and int((sig.match_rule as Dictionary)["enemy_status_min"].get("poison", 0)) == 4,
		"D6 SIG_W03_VENOMQUEEN 门槛为毒 ≥4")



func _test_w08_w09_rules() -> void:
	var w08 = load(PATTERN_DIR + "/w08_frostfire.tres")
	var w09 = load(PATTERN_DIR + "/w09_bulwark.tres")
	_check(w08 != null and String(w08.id) == "W08", "W08 资源已注册")
	_check(w09 != null and String(w09.id) == "W09", "W09 资源已注册")
	if w08 == null or w09 == null:
		return
	_check(int(w08.priority) == 15 and String(w08.pattern_tier) == "build",
		"W08 priority=15 / tier=build")
	_check(String(w08.effect_id) == "frostfire_dual", "W08 复用 frostfire_dual")
	_check((w08.unlock_paths as Array).is_empty()
		and (w08.unlock_tags as Array) == ["element:fire", "element:ice"]
		and int(w08.unlock_count) == 1,
		"W08 解锁改为通用火冰 tags=%s count=1（paths=%s）" % [
			str(w08.unlock_tags), str(w08.unlock_paths)])
	_check(int(w09.priority) == 20 and String(w09.effect_id) == "bulwark_synergy",
		"W09 priority=20 / effect=bulwark_synergy")
	_check((w09.unlock_paths as Array) == ["res://resources/weapon_templates/mace.tres"],
		"W09 unlock_paths 仅 mace")

	var fire := _card("fire_slash", "fire", "weapon", "fire", "fire_sword")
	var ice := _card("ice_crystal", "ice", "weapon", "ice", "frost_dagger")
	var fire2 := _card("fire_slash", "fire", "weapon", "fire", "fire_sword")
	var gold := _card("gold", "none", "resource", "none")
	_check(MATCHER.solve_rule([fire, ice, fire2], w08.match_rule),
		"W08 火伤＋冰伤＋任意武器 → 命中")
	_check(not MATCHER.solve_rule([fire, fire2, gold], w08.match_rule),
		"W08 缺冰伤 / 第三张非武器 → 不命中")

	var iron_a := _card("iron_slash", "none", "weapon", "none", "mace")
	var iron_b := _card("iron_slash", "none", "weapon", "none", "iron_sword")
	var wall := _card("iron_wall", "none", "weapon", "none", "mace")
	_check(MATCHER.solve_rule([iron_a, wall, iron_b], w09.match_rule),
		"W09 铁斩＋铁壁＋任意武器 → 命中")
	_check(MATCHER.solve_rule([iron_a, wall, gold], w09.match_rule) == false,
		"W09 第三张非武器 → 不命中")
	_check(not MATCHER.solve_rule([iron_a, iron_b, fire], w09.match_rule),
		"W09 缺 iron_wall → 不命中")
	_check(not MATCHER.solve_rule([wall, wall, fire], w09.match_rule),
		"W09 缺 iron_slash → 不命中")

	# A2/A3：解锁四组正反例——走真实 PatternData.unlocked + DuelController._pattern_tag_of。
	# unlock_count=1 的语义是「每个标签各需 ≥1 件」，不是「总共 1 件」。
	var ctrl := DuelController.new()
	var tag_of := Callable(ctrl, "_pattern_tag_of")
	var CS := "res://resources/weapon_templates/cinder_saber.tres"
	var FD := "res://resources/weapon_templates/frost_dagger.tres"
	var IA := "res://resources/weapon_templates/inferno_axe.tres"
	var BA := "res://resources/weapon_templates/battle_axe.tres"
	var MACE_T := "res://resources/weapon_templates/mace.tres"
	_check(not bool(w08.unlocked([CS, BA], tag_of)),
		"W08 解锁组1 只带火武器（cinder_saber + battle_axe）→ 不解锁")
	_check(not bool(w08.unlocked([FD, BA], tag_of)),
		"W08 解锁组2 只带冰武器（frost_dagger + battle_axe）→ 不解锁")
	_check(bool(w08.unlocked([CS, FD], tag_of)),
		"W08 解锁组3 火 + 冰各一把（cinder_saber + frost_dagger）→ 解锁")
	_check(not bool(w08.unlocked([MACE_T, CS], tag_of)),
		"W08 解锁组4 无元素 + 火（mace + cinder_saber）→ 不解锁")
	# 两把火武器合计 2 件，但冰标签 0 件 → 仍不解锁；若把 count 读成「总共 N 件」就会错判通过。
	_check(not bool(w08.unlocked([CS, IA], tag_of)),
		"W08 两把火武器（共 2 件）不解锁：count=1 是每标签各 1 件")
	var w08_c2 = w08.duplicate()
	w08_c2.unlock_count = 2
	_check(not bool(w08_c2.unlocked([CS, FD], tag_of)),
		"W08 count=2 反证：火冰各 1 件（共 2 件）→ 不解锁（count 按标签计）")
	_check(not bool(w08_c2.unlocked([CS, IA, FD], tag_of)),
		"W08 count=2 反证：火 2 件 + 冰 1 件 → 仍不解锁（冰 1 < 2）")
	ctrl.free()

	# SIG02 保持原 id / base_pattern_id 为空，但已于 2026-12-03 移出签名轨（retired）；
	# 未被 W08 冒充。
	var sig02 = load(PATTERN_DIR + "/s02_frostfire_dual.tres")
	_check(sig02 != null and String(sig02.id) == "SIG02"
		and String(sig02.base_pattern_id) == "" and String(sig02.track) == "retired",
		"SIG02 保持原 id、base_pattern_id 为空且 track=retired")


# G：T04 铁壁协同 / T05 烈焰吐息 / T06 圣盾协同——具体技能来源与正反例。
# 三条都复用 power_support，按 priority 20 压过 T01/T02（priority 10）。
func _test_t04_t06_rules() -> void:
	var cases := [
		["T04", "iron_wall", "t04_iron_wall.tres"],
		["T05", "fire_breath", "t05_fire_breath.tres"],
		["T06", "aegis", "t06_aegis.tres"],
	]
	var rules := {}
	for c in cases:
		var pid := String(c[0])
		var skill_id := String(c[1])
		var p = load(PATTERN_DIR + "/" + String(c[2]))
		rules[pid] = p
		_check(p != null and String(p.id) == pid and String(p.track) == "retired"
			and int(p.priority) == 20 and String(p.effect_id) == "power_support",
			"%s 退役注册：track=retired / priority=20 / power_support 保留" % pid)
		if p == null:
			continue
		var conds: Array = (p.match_rule as Dictionary).get("all", [])
		var src_ok := conds.size() == 3 \
			and String((conds[0] as Dictionary).get("source", "")) == "skill:" + skill_id \
			and String((conds[0] as Dictionary).get("source_kind", "")) == "skill"
		var no_forbidden := true
		for cond in conds:
			if (cond as Dictionary).has("sym") or (cond as Dictionary).has("skill_role"):
				no_forbidden = false
		_check(src_ok and no_forbidden,
			"%s 只用具体来源 skill:%s，无 sym / skill_role" % [pid, skill_id])

	var axe := _card("axe_slash", "none", "weapon", "none", "battle_axe")
	var iron := _card("iron_slash", "none", "weapon", "none", "iron_sword")
	var fire_w := _card("fire_slash", "fire", "weapon", "fire", "cinder_saber")

	# E1：只装目标技能时命中；未装该技能时不命中。
	_check(MATCHER.solve_rule([_skill_card("iron_wall"), axe, iron], rules["T04"].match_rule),
		"T04 铁誓技能牌＋两张武器牌 → 命中")
	_check(not MATCHER.solve_rule([_skill_card("guard"), axe, iron], rules["T04"].match_rule),
		"T04 未装 iron_wall（guard 技能牌）→ 不命中")
	_check(MATCHER.solve_rule([_skill_card("aegis"), axe, iron], rules["T06"].match_rule),
		"T06 守护祷言技能牌＋两张武器牌 → 命中")
	_check(not MATCHER.solve_rule([_skill_card("guard"), axe, iron], rules["T06"].match_rule),
		"T06 未装 aegis（guard 技能牌）→ 不命中")
	_check(MATCHER.solve_rule([_skill_card("fire_breath"), fire_w, axe], rules["T05"].match_rule),
		"T05 炎息技能牌＋火系武器伤害牌＋武器牌 → 命中")
	_check(not MATCHER.solve_rule([_skill_card("focus"), fire_w, axe], rules["T05"].match_rule),
		"T05 未装 fire_breath（focus 技能牌）→ 不命中")

	# E2：六个改造技能（卡）不得触发 T04–T06。
	var converted := ["holy_sear", "shadow_curse", "blight", "chill", "ember", "ignite"]
	for sid in converted:
		var sc := _skill_card(String(sid))
		var hit04 := MATCHER.solve_rule([sc, axe, iron], rules["T04"].match_rule)
		var hit06 := MATCHER.solve_rule([sc, axe, iron], rules["T06"].match_rule)
		var hit05 := MATCHER.solve_rule([sc, fire_w, axe], rules["T05"].match_rule)
		_check(not hit04 and not hit06 and not hit05,
			"E2 改造技能 %s 不能触发 T04/T05/T06" % String(sid))

	# E3：T05 非火系武器攻击牌 → 不命中。
	_check(not MATCHER.solve_rule([_skill_card("fire_breath"), iron, axe], rules["T05"].match_rule),
		"T05 非火系武器伤害牌（iron_slash）→ 不命中")

	# E4：T04/T06 无武器攻击牌（技能牌 + 护符/资源牌）→ 不命中。
	var gold := _card("gold", "none", "resource", "none")
	var essence := _card("essence_fire", "fire", "resource", "none")
	_check(not MATCHER.solve_rule([_skill_card("iron_wall"), gold, essence], rules["T04"].match_rule),
		"T04 只有技能牌 + 资源牌 → 不命中")
	_check(not MATCHER.solve_rule([_skill_card("aegis"), gold, essence], rules["T06"].match_rule),
		"T06 只有技能牌 + 资源牌 → 不命中")


# H：T07 毒矢连携 / T08 光耀连击 / T09 暗影连击——具体技能来源与同符号反例。
func _test_t07_t09_rules() -> void:
	var cases := [
		["T07", "venom_bolt", "t07_venom_bolt.tres", "venom_burst"],
		["T08", "radiant_lance", "t08_radiant_lance.tres", "elem_strike"],
		["T09", "shadow_bolt", "t09_shadow_bolt.tres", "elem_strike"],
	]
	var rules := {}
	for c in cases:
		var pid := String(c[0])
		var skill_id := String(c[1])
		var p = load(PATTERN_DIR + "/" + String(c[2]))
		rules[pid] = p
		_check(p != null and String(p.id) == pid and String(p.track) == "retired"
			and int(p.priority) == 20 and String(p.effect_id) == String(c[3]),
			"%s 退役注册：retired / priority20 / %s 保留" % [pid, String(c[3])])
		if p == null:
			continue
		var conds: Array = (p.match_rule as Dictionary).get("all", [])
		var src_ok := conds.size() == 3 \
			and String((conds[0] as Dictionary).get("source", "")) == "skill:" + skill_id \
			and String((conds[0] as Dictionary).get("source_kind", "")) == "skill"
		var no_forbidden := true
		for cond in conds:
			if (cond as Dictionary).has("sym") or (cond as Dictionary).has("skill_role"):
				no_forbidden = false
		_check(src_ok and no_forbidden,
			"%s 只用具体来源 skill:%s，无 sym / skill_role" % [pid, skill_id])

	var poison := _card("venom_bite", "poison", "weapon", "poison", "poison_dagger")
	var light := _card("holy_slash", "light", "weapon", "light", "holy_sword")
	var dark := _card("shadow_slash", "dark", "weapon", "dark", "night_scythe")
	var axe := _card("axe_slash", "none", "weapon", "none", "battle_axe")

	# D1：T07 毒系武器伤害 + venom_bolt；换 shadow_bolt 技能不命中。
	_check(MATCHER.solve_rule([_skill_card("venom_bolt"), poison, axe], rules["T07"].match_rule),
		"T07 毒液侵蚀＋毒系武器伤害牌＋武器牌 → 命中")
	_check(not MATCHER.solve_rule([_skill_card("shadow_bolt"), poison, axe], rules["T07"].match_rule),
		"D1 T07 换成 shadow_bolt 技能（同样伤害牌）→ 不命中")

	# D2 核心：holy_sear 与 radiant_lance 同符号，但只有 radiant_lance 能触发。
	var sear_sym := String((load("res://resources/skills/holy_sear.tres") as SkillData).symbol.resource_path)
	var lance_sym := String((load("res://resources/skills/radiant_lance.tres") as SkillData).symbol.resource_path)
	_check(sear_sym == lance_sym,
		"D2 前提：holy_sear 与 radiant_lance 共用符号（%s）" % lance_sym)
	_check(MATCHER.solve_rule([_skill_card("radiant_lance"), light, axe], rules["T08"].match_rule),
		"T08 辉耀裁决＋光系武器伤害牌＋武器牌 → 命中")
	_check(not MATCHER.solve_rule([_skill_card("holy_sear"), light, axe], rules["T08"].match_rule),
		"D2 同符号 holy_sear 技能牌 → 不命中（条件不是符号匹配）")
	_check(not MATCHER.solve_rule([_skill_card("radiant_lance"), dark, axe], rules["T08"].match_rule),
		"D2 暗系武器伤害 + radiant_lance → 不命中")

	# D3 核心：shadow_curse 与 shadow_bolt 同符号，但只有 shadow_bolt 能触发。
	var curse_sym := String((load("res://resources/skills/shadow_curse.tres") as SkillData).symbol.resource_path)
	var bolt_sym := String((load("res://resources/skills/shadow_bolt.tres") as SkillData).symbol.resource_path)
	_check(curse_sym == bolt_sym,
		"D3 前提：shadow_curse 与 shadow_bolt 共用符号（%s）" % bolt_sym)
	_check(MATCHER.solve_rule([_skill_card("shadow_bolt"), dark, axe], rules["T09"].match_rule),
		"T09 暗影噬咬＋暗系武器伤害牌＋武器牌 → 命中")
	_check(not MATCHER.solve_rule([_skill_card("shadow_curse"), dark, axe], rules["T09"].match_rule),
		"D3 同符号 shadow_curse 技能牌 → 不命中（条件不是符号匹配）")

	# D4：未装对应技能时均不命中。
	_check(not MATCHER.solve_rule([_skill_card("guard"), poison, axe], rules["T07"].match_rule),
		"D4 T07 未装 venom_bolt → 不命中")
	_check(not MATCHER.solve_rule([_skill_card("guard"), light, axe], rules["T08"].match_rule),
		"D4 T08 未装 radiant_lance → 不命中")
	_check(not MATCHER.solve_rule([_skill_card("guard"), dark, axe], rules["T09"].match_rule),
		"D4 T09 未装 shadow_bolt → 不命中")


# I：T10 狂怒连斩 / T11 陨星破甲 / T12 碎石收益——具体技能来源与正反例。
func _test_t10_t12_rules() -> void:
	var cases := [
		["T10", "rage", "t10_rage.tres", "elem_strike"],
		["T11", "meteor_judgment", "t11_meteor.tres", "meteor_break"],
		["T12", "stone_shot", "t12_stone_shot.tres", "stone_support"],
	]
	var rules := {}
	for c in cases:
		var pid := String(c[0])
		var skill_id := String(c[1])
		var p = load(PATTERN_DIR + "/" + String(c[2]))
		rules[pid] = p
		_check(p != null and String(p.id) == pid and String(p.track) == "retired"
			and int(p.priority) == 20 and String(p.effect_id) == String(c[3]),
			"%s 退役注册：retired / priority20 / %s 保留" % [pid, String(c[3])])
		if p == null:
			continue
		var conds: Array = (p.match_rule as Dictionary).get("all", [])
		var src_ok := conds.size() == 3 \
			and String((conds[0] as Dictionary).get("source", "")) == "skill:" + skill_id \
			and String((conds[0] as Dictionary).get("source_kind", "")) == "skill"
		var no_forbidden := true
		for cond in conds:
			if (cond as Dictionary).has("sym") or (cond as Dictionary).has("skill_role"):
				no_forbidden = false
		_check(src_ok and no_forbidden,
			"%s 只用具体来源 skill:%s，无 sym / skill_role" % [pid, skill_id])

	var axe := _card("axe_slash", "none", "weapon", "none", "battle_axe")
	var iron := _card("iron_slash", "none", "weapon", "none", "iron_sword")
	var fire_w := _card("fire_slash", "fire", "weapon", "fire", "cinder_saber")
	var light_w := _card("holy_slash", "light", "weapon", "light", "holy_sword")
	var gold := _card("gold", "none", "resource", "none")
	var essence := _card("essence_fire", "fire", "resource", "none")

	# T10：rage + 无元素武器伤害 + 武器；无无元素武器伤害时不命中。
	_check(MATCHER.solve_rule([_skill_card("rage"), axe, iron], rules["T10"].match_rule),
		"T10 狂怒印记＋无元素武器伤害＋武器牌 → 命中")
	_check(not MATCHER.solve_rule([_skill_card("stone_shot"), axe, iron], rules["T10"].match_rule),
		"T10 未装 rage（stone_shot 技能牌）→ 不命中")
	_check(not MATCHER.solve_rule([_skill_card("rage"), fire_w, light_w], rules["T10"].match_rule),
		"T10 无无元素武器伤害牌（火 + 光）→ 不命中")

	# T11：meteor_judgment + 任意武器伤害 + 武器；仅资源牌不命中。
	_check(MATCHER.solve_rule([_skill_card("meteor_judgment"), axe, iron], rules["T11"].match_rule),
		"T11 陨星审判＋武器伤害＋武器牌 → 命中")
	_check(not MATCHER.solve_rule([_skill_card("guard"), axe, iron], rules["T11"].match_rule),
		"T11 未装 meteor_judgment（guard 技能牌）→ 不命中")
	_check(not MATCHER.solve_rule([_skill_card("meteor_judgment"), gold, essence], rules["T11"].match_rule),
		"T11 只有技能牌 + 资源牌 → 不命中")

	# T12：stone_shot + 任意武器伤害 + 武器；换技能不命中。
	_check(MATCHER.solve_rule([_skill_card("stone_shot"), axe, iron], rules["T12"].match_rule),
		"T12 碎岩坠＋武器伤害＋武器牌 → 命中")
	_check(not MATCHER.solve_rule([_skill_card("rage"), axe, iron], rules["T12"].match_rule),
		"T12 未装 stone_shot（rage 技能牌）→ 不命中")
	_check(not MATCHER.solve_rule([_skill_card("stone_shot"), gold, essence], rules["T12"].match_rule),
		"T12 只有技能牌 + 资源牌 → 不命中")

	# 六个改造技能（卡）不得触发 T10–T12。
	var converted := ["holy_sear", "shadow_curse", "blight", "chill", "ember", "ignite"]
	for sid in converted:
		var sc := _skill_card(String(sid))
		var hit10 := MATCHER.solve_rule([sc, axe, iron], rules["T10"].match_rule)
		var hit11 := MATCHER.solve_rule([sc, axe, iron], rules["T11"].match_rule)
		var hit12 := MATCHER.solve_rule([sc, axe, iron], rules["T12"].match_rule)
		_check(not hit10 and not hit11 and not hit12,
			"改造技能 %s 不能触发 T10/T11/T12" % String(sid))


# J：异常匹配能力——allow_invalid 入口 / 异常格硬限制 / 分配确定性。
# 口径：allow_invalid=false 与旧入口逐字一致（trash 在入口过滤）；
# allow_invalid=true 时异常格（trash/gold）只能被带精确 sym 的条件命中，
# any / kind / source / source_kind / source_element / symbol_category / skill_role
# 这类通配条件一律不命中；MISS 与废铁同为 kind=trash，只能靠 sym 区分。
func _test_anomaly_matching() -> void:
	var MISS := SYMBOL_DIR + "/miss.tres"
	var TRASH := SYMBOL_DIR + "/trash.tres"
	var GOLD := SYMBOL_DIR + "/gold.tres"
	var miss := _card("miss", "none", "resource", "none")
	var trash := _card("trash", "none", "resource", "none")
	var gold := _card("gold", "none", "resource", "none")
	var weapon := _card("fire_slash", "fire", "weapon", "fire", "fire_sword")

	# —— allow_invalid=false：与现在一致，MISS/废铁对任何条件都不命中 ——
	_check(not MATCHER.solve_rule([miss], {"all": [{"sym": MISS}]}),
		"J1 默认 false：精确 sym=miss 也不命中 MISS（入口过滤）")
	_check(not MATCHER.solve_rule([trash], {"all": [{"sym": TRASH}]}),
		"J1 默认 false：精确 sym=trash 也不命中废铁（入口过滤）")
	_check(not MATCHER.solve_rule([miss], {"all": [{"any": true}]}),
		"J1 默认 false：any 不命中 MISS")

	# —— allow_invalid=true：精确 sym 区分 MISS / 废铁 ——
	_check(MATCHER.solve_rule([miss], {"all": [{"sym": MISS}]}, true),
		"J2 true：精确 sym=miss 命中 MISS")
	_check(not MATCHER.solve_rule([trash], {"all": [{"sym": MISS}]}, true),
		"J2 true：sym=miss 不命中废铁")
	_check(MATCHER.solve_rule([trash], {"all": [{"sym": TRASH}]}, true),
		"J2 true：精确 sym=trash 命中废铁")
	_check(not MATCHER.solve_rule([miss], {"all": [{"sym": TRASH}]}, true),
		"J2 true：sym=trash 不命中 MISS（同为 kind=trash 靠 sym 区分）")

	# —— 硬限制：any / 各类通配条件都不得命中原生异常格 ——
	_check(not MATCHER.solve_rule([miss], {"all": [{"any": true}]}, true),
		"J3 true：any 不命中 MISS")
	_check(not MATCHER.solve_rule([trash], {"all": [{"any": true}]}, true),
		"J3 true：any 不命中废铁")
	_check(not MATCHER.solve_rule([gold], {"all": [{"any": true}]}, true),
		"J3 true：any 不命中金币")
	_check(not MATCHER.solve_rule([miss], {"all": [{"kind": "trash"}]}, true),
		"J3 true：kind=trash 不命中 MISS")
	_check(not MATCHER.solve_rule([trash], {"all": [{"kind": "trash"}]}, true),
		"J3 true：kind=trash 不命中废铁")
	_check(not MATCHER.solve_rule([gold], {"all": [{"kind": "gold"}]}, true),
		"J3 true：kind=gold 不命中金币")
	_check(not MATCHER.solve_rule([gold], {"all": [{"source_kind": "resource"}]}, true),
		"J3 true：source_kind 通配不命中金币")
	_check(not MATCHER.solve_rule([gold], {"all": [{"source_element": "none"}]}, true),
		"J3 true：source_element 通配不命中金币")
	_check(not MATCHER.solve_rule([gold], {"all": [{"element": "none"}]}, true),
		"J3 true：element 条件不命中金币")
	_check(not MATCHER.solve_rule([miss], {"all": [{"skill_role": "power"}]}, true),
		"J3 true：skill_role 通配不命中 MISS")
	_check(not MATCHER.solve_rule([gold], {"all": [{"symbol_category": "none"}]}, true),
		"J3 true：symbol_category 通配不命中金币")
	# 精确 sym 之外再叠通配字段：sym 优先，仍按精确符号判定。
	_check(MATCHER.solve_rule([gold], {"all": [{"sym": GOLD, "kind": "gold"}]}, true),
		"J3 true：精确 sym + 相符字段可命中金币")

	# 冻结列仍不参与（valid=false）。
	var miss_frozen: Dictionary = miss.duplicate()
	miss_frozen["valid"] = false
	_check(not MATCHER.solve_rule([miss_frozen], {"all": [{"sym": MISS}]}, true),
		"J4 true：valid=false 的 MISS（冻结列）不参与")

	# —— solve_rule_assignment：按条件顺序、互不重复、确定性 ——
	var u01 = load(PATTERN_DIR + "/u01_gold_bullet.tres")
	if u01 == null:
		_check(false, "J5 无法加载 U01 资源")
		return
	var gold_a := _card("gold", "none", "resource", "none")
	var gold_b := _card("gold", "none", "resource", "none")
	gold_a["tag"] = 0
	gold_b["tag"] = 1
	var weapon_t := _card("fire_slash", "fire", "weapon", "fire", "fire_sword")
	weapon_t["tag"] = 2
	var assign: Array = MATCHER.solve_rule_assignment([weapon_t, gold_a, gold_b],
		u01.match_rule, true)
	_check(assign.size() == 3, "J5 U01 分配长度 = 条件数 3（实测 %d）" % assign.size())
	if assign.size() == 3:
		_check(String((assign[0] as Dictionary)["sym"].resource_path) == GOLD
			and String((assign[1] as Dictionary)["sym"].resource_path) == GOLD,
			"J5 分配按条件顺序：条件 0/1 都是金币")
		_check(String((assign[2] as Dictionary).get("source", "")) == "fire_sword",
			"J5 分配条件 2 = 武器牌（fire_sword）")
		var tags := [int((assign[0] as Dictionary).get("tag", -1)),
			int((assign[1] as Dictionary).get("tag", -1)),
			int((assign[2] as Dictionary).get("tag", -1))]
		tags.sort()
		_check(tags == [0, 1, 2], "J5 分配的三张牌互不重复（tag %s）" % str(tags))
	var assign2: Array = MATCHER.solve_rule_assignment([weapon_t, gold_a, gold_b],
		u01.match_rule, true)
	var same_sig := assign2.size() == 3
	if same_sig:
		for i in 3:
			var t1 := int((assign[i] as Dictionary).get("tag", -1))
			var t2 := int((assign2[i] as Dictionary).get("tag", -1))
			if t1 != t2:
				same_sig = false
	_check(same_sig, "J5 分配确定性：同样输入两次调用返回同一组牌")
	# 未命中返回空数组。
	_check(MATCHER.solve_rule_assignment([gold, gold, gold], u01.match_rule, true).is_empty(),
		"J5 未命中返回空数组（金币×3 缺武器伤害牌）")

	# —— solve_rule(allow_invalid) 与 assignment 同源：命中 ⇔ 分配非空 ——
	var probe := [[weapon, gold, gold], [gold, gold, gold], [miss, trash, gold]]
	for i in probe.size():
		var hit := MATCHER.solve_rule(probe[i], u01.match_rule, true)
		var asg := MATCHER.solve_rule_assignment(probe[i], u01.match_rule, true)
		_check(hit == not asg.is_empty(), "J6 组 %d：solve_rule 与 assignment 同源" % (i + 1))

	# —— 默认入口逐字不变：10 组手牌 × 代表牌谱，默认 == 显式 false == true（无异常卡）——
	var p_w01 = load(PATTERN_DIR + "/w01_flame_resonance.tres")
	var p_w06 = load(PATTERN_DIR + "/w06_plain_grind.tres")
	var p_w08 = load(PATTERN_DIR + "/w08_frostfire.tres")
	var p_fs = load(PATTERN_DIR + "/sig_fire_sword.tres")
	var p_staff = load(PATTERN_DIR + "/sig_flame_staff.tres")
	var p_t01 = load(PATTERN_DIR + "/t01_power_support.tres")
	var p_t10 = load(PATTERN_DIR + "/t10_rage.tres")
	var rules := [p_w01.match_rule, p_w06.match_rule, p_w08.match_rule,
		p_fs.match_rule, p_staff.match_rule, p_t01.match_rule, p_t10.match_rule]
	var hands := [
		[_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword")],
		[_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("flame_special", "fire", "weapon", "fire", "flame_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "inferno_axe")],
		[_card("ember_spark", "fire", "weapon", "fire", "flame_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("ember_spark", "fire", "weapon", "fire", "inferno_axe")],
		[_card("ice_crystal", "ice", "weapon", "ice", "frost_dagger"),
			_card("fire_slash", "fire", "weapon", "fire", "cinder_saber"),
			_card("iron_slash", "none", "weapon", "none", "mace")],
		[_card("iron_slash", "none", "weapon", "none", "iron_sword"),
			_card("iron_slash", "none", "weapon", "none", "mace"),
			_card("axe_slash", "none", "weapon", "none", "battle_axe")],
		[_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("ice_crystal", "ice", "weapon", "ice", "ice_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "ember_sword")],
		[_skill_card("iron_wall"),
			_card("axe_slash", "none", "weapon", "none", "battle_axe"),
			_card("iron_slash", "none", "weapon", "none", "iron_sword")],
		[_skill_card("rage"),
			_card("axe_slash", "none", "weapon", "none", "battle_axe"),
			_card("iron_slash", "none", "weapon", "none", "iron_sword")],
		[_skill_card("guard"),
			_card("fire_slash", "fire", "weapon", "fire", "cinder_saber"),
			_card("axe_slash", "none", "weapon", "none", "battle_axe")],
		[_card("venom_bite", "poison", "weapon", "poison", "poison_dagger"),
			_card("venom_bite", "poison", "weapon", "poison", "plague_reaper"),
			_card("axe_slash", "none", "weapon", "none", "battle_axe")],
	]
	var drift := 0
	for h in hands:
		for r in rules:
			var d0: bool = MATCHER.solve_rule(h, r)
			var d1: bool = MATCHER.solve_rule(h, r, false)
			var d2: bool = MATCHER.solve_rule(h, r, true)
			if d0 != d1 or d0 != d2:
				drift += 1
	_check(drift == 0,
		"J7 W/T/签名 10 手 × 7 规则：默认 == 显式 false == true（无异常卡，漂移 %d）" % drift)


# K：U01/U04 资源注册与规则真值（配对到此套，效果对账在 matcher 套）。
func _test_anomaly_resources() -> void:
	var u01 = load(PATTERN_DIR + "/u01_gold_bullet.tres")
	var u04 = load(PATTERN_DIR + "/u04_scrap_gold.tres")
	_check(u01 != null and String(u01.id) == "U01" and String(u01.name) == "黄金弹"
		and String(u01.track) == "anomaly" and int(u01.priority) == 30
		and String(u01.effect_id) == "gold_bullet",
		"K1 U01 注册：anomaly / priority30 / gold_bullet")
	_check(u04 != null and String(u04.id) == "U04" and String(u04.name) == "垃圾淘金"
		and String(u04.track) == "anomaly" and int(u04.priority) == 30
		and String(u04.effect_id) == "scrap_gold",
		"K1 U04 注册：anomaly / priority30 / scrap_gold")
	if u01 == null or u04 == null:
		return
	var c01: Array = (u01.match_rule as Dictionary).get("all", [])
	var c04: Array = (u04.match_rule as Dictionary).get("all", [])
	_check(c01.size() == 3 and c04.size() == 3, "K2 两条 U 都是 3 条件（三格上限）")
	_check(String((c01[0] as Dictionary).get("sym", "")) == SYMBOL_DIR + "/gold.tres"
		and String((c01[1] as Dictionary).get("sym", "")) == SYMBOL_DIR + "/gold.tres"
		and String((c01[2] as Dictionary).get("kind", "")) == "damage"
		and String((c01[2] as Dictionary).get("source_kind", "")) == "weapon",
		"K2 U01 条件 = 金币×2 + 武器伤害牌")
	var all_sym := true
	for cond in c04:
		if not (cond as Dictionary).has("sym"):
			all_sym = false
	_check(all_sym and String((c04[0] as Dictionary).get("sym", "")) == SYMBOL_DIR + "/miss.tres"
		and String((c04[1] as Dictionary).get("sym", "")) == SYMBOL_DIR + "/trash.tres"
		and String((c04[2] as Dictionary).get("sym", "")) == SYMBOL_DIR + "/gold.tres",
		"K2 U04 条件 = MISS + 废铁 + 金币（全部精确 sym）")

	var gold := _card("gold", "none", "resource", "none")
	var miss := _card("miss", "none", "resource", "none")
	var trash := _card("trash", "none", "resource", "none")
	var weapon := _card("fire_slash", "fire", "weapon", "fire", "fire_sword")

	# U01：金币×2 + 武器伤害；金币×3 或只有 1 金币不命中。
	_check(MATCHER.solve_rule([gold, gold, weapon], u01.match_rule, true),
		"K3 U01 金币×2＋武器伤害 → 命中")
	_check(not MATCHER.solve_rule([gold, gold, gold], u01.match_rule, true),
		"K3 U01 金币×3 缺武器伤害 → 不命中")
	_check(not MATCHER.solve_rule([gold, weapon, weapon], u01.match_rule, true),
		"K3 U01 只有 1 金币 → 不命中")
	_check(not MATCHER.solve_rule([miss, trash, gold], u01.match_rule, true),
		"K3 U01 缺两枚金币 → 不命中")

	# U04：MISS+废铁+金币；集合匹配不要求顺序；缺任一项不命中；默认 false 不命中。
	_check(MATCHER.solve_rule([miss, trash, gold], u04.match_rule, true),
		"K4 U04 MISS＋废铁＋金币 → 命中")
	_check(MATCHER.solve_rule([trash, gold, miss], u04.match_rule, true),
		"K4 U04 位置互换（集合匹配）仍命中")
	_check(not MATCHER.solve_rule([miss, miss, gold], u04.match_rule, true),
		"K4 U04 只有 MISS×2 + 金币 → 不命中")
	_check(not MATCHER.solve_rule([trash, gold, weapon], u04.match_rule, true),
		"K4 U04 缺 MISS（废铁+金币+武器）→ 不命中")
	_check(not MATCHER.solve_rule([miss, trash, gold], u04.match_rule),
		"K4 U04 默认入口（false）过滤 MISS/废铁 → 不命中")

	# —— K5/K6/K7：U02 / U03 / U05 资源注册与规则真值（2026-11-30）——
	var u02 = load(PATTERN_DIR + "/u02_missed_shield.tres")
	var u03 = load(PATTERN_DIR + "/u03_scrap_bulwark.tres")
	var u05 = load(PATTERN_DIR + "/u05_last_stand.tres")
	_check(u02 != null and String(u02.id) == "U02" and String(u02.name) == "漏网之盾"
		and String(u02.track) == "anomaly" and int(u02.priority) == 30
		and String(u02.effect_id) == "missed_shield",
		"K5 U02 注册：anomaly / priority30 / missed_shield")
	_check(u03 != null and String(u03.id) == "U03" and String(u03.name) == "废铁壁垒"
		and String(u03.track) == "anomaly" and int(u03.priority) == 30
		and String(u03.effect_id) == "scrap_bulwark",
		"K6 U03 注册：anomaly / priority30 / scrap_bulwark")
	_check(u05 != null and String(u05.id) == "U05" and String(u05.name) == "绝地反击"
		and String(u05.track) == "anomaly" and int(u05.priority) == 30
		and String(u05.effect_id) == "last_stand",
		"K7 U05 注册：anomaly / priority30 / last_stand")
	if u02 == null or u03 == null or u05 == null:
		return

	var c02: Array = (u02.match_rule as Dictionary).get("all", [])
	var c03: Array = (u03.match_rule as Dictionary).get("all", [])
	var c05: Array = (u05.match_rule as Dictionary).get("all", [])
	_check(c02.size() == 3 and c03.size() == 3 and c05.size() == 3,
		"K5–K7 三条 U 都是 3 条件")
	_check(String((c02[0] as Dictionary).get("sym", "")) == SYMBOL_DIR + "/miss.tres"
		and String((c02[1] as Dictionary).get("source_kind", "")) == "skill"
		and String((c02[1] as Dictionary).get("skill_role", "")) == "shield"
		and String((c02[2] as Dictionary).get("source_kind", "")) == "weapon",
		"K5 U02 条件 = MISS + 护盾技能 + 武器")
	_check(String((c03[0] as Dictionary).get("sym", "")) == SYMBOL_DIR + "/trash.tres"
		and String((c03[1] as Dictionary).get("source_kind", "")) == "skill"
		and String((c03[1] as Dictionary).get("skill_role", "")) == "shield"
		and String((c03[2] as Dictionary).get("source_kind", "")) == "weapon",
		"K6 U03 条件 = 废铁 + 护盾技能 + 武器")
	_check(String((c05[0] as Dictionary).get("sym", "")) == SYMBOL_DIR + "/miss.tres"
		and String((c05[1] as Dictionary).get("sym", "")) == SYMBOL_DIR + "/miss.tres"
		and String((c05[2] as Dictionary).get("source_kind", "")) == "skill"
		and not (c05[2] as Dictionary).has("kind")
		and (c05[2] as Dictionary).has("kinds"),
		"K7 U05 条件 = MISS×2 + 攻击技能牌（kinds 白名单）")
	var c05_kinds: Array = (c05[2] as Dictionary).get("kinds", [])
	_check(c05_kinds.has("damage") and c05_kinds.has("special"),
		"K7 U05 kinds = [damage, special]")

	var shield_card := _skill_card("guard", "shield")
	var power_card := _skill_card("fire_breath", "power")
	var heal_card := _skill_card("mend", "heal")
	var atk_card := _skill_card("magic_bolt")
	var miss2 := _card("miss", "none", "resource", "none")
	var trash2 := _card("trash", "none", "resource", "none")
	var weapon2 := _card("fire_slash", "fire", "weapon", "fire", "fire_sword")

	# U02：miss + 护盾技能 + 武器；换废铁只属于 U03；换 power/heal 不命中。
	_check(MATCHER.solve_rule([miss2, shield_card, weapon2], u02.match_rule, true),
		"K5 U02 MISS＋护盾技能＋武器 → 命中")
	_check(not MATCHER.solve_rule([trash2, shield_card, weapon2], u02.match_rule, true),
		"K5 U02 同位置换废铁 → 不命中（MISS/废铁不混淆）")
	_check(MATCHER.solve_rule([trash2, shield_card, weapon2], u03.match_rule, true),
		"K6 U03 废铁＋护盾技能＋武器 → 命中")
	_check(not MATCHER.solve_rule([miss2, shield_card, weapon2], u03.match_rule, true),
		"K6 U03 同位置换 MISS → 不命中")
	_check(not MATCHER.solve_rule([miss2, power_card, weapon2], u02.match_rule, true),
		"K5 U02 换 power 技能 → 不命中")
	_check(not MATCHER.solve_rule([miss2, heal_card, weapon2], u02.match_rule, true),
		"K5 U02 换 heal 技能 → 不命中")
	_check(not MATCHER.solve_rule([miss2, shield_card, miss2], u02.match_rule, true),
		"K5 U02 缺武器 → 不命中")
	_check(not MATCHER.solve_rule([trash2, power_card, weapon2], u03.match_rule, true),
		"K6 U03 换 power 技能 → 不命中")
	_check(MATCHER.solve_rule([weapon2, shield_card, trash2], u03.match_rule, true),
		"K6 U03 集合匹配不要求顺序")
	_check(not MATCHER.solve_rule([miss2, shield_card, weapon2], u02.match_rule),
		"K5 U02 默认入口（false）过滤 MISS → 不命中")
	_check(not MATCHER.solve_rule([trash2, shield_card, weapon2], u03.match_rule),
		"K6 U03 默认入口（false）过滤废铁 → 不命中")

	# U05：miss×2 + 攻击技能；MISS/废铁互换、护盾技能、金币存在都不误判。
	_check(MATCHER.solve_rule([miss2, miss2, atk_card], u05.match_rule, true),
		"K7 U05 MISS×2＋攻击技能 → 命中")
	_check(not MATCHER.solve_rule([miss2, trash2, atk_card], u05.match_rule, true),
		"K7 U05 MISS＋废铁＋攻击技能 → 不命中")
	_check(not MATCHER.solve_rule([miss2, miss2, shield_card], u05.match_rule, true),
		"K7 U05 MISS×2＋护盾技能 → 不命中")
	_check(not MATCHER.solve_rule([miss2, miss2, power_card], u05.match_rule, true),
		"K7 U05 MISS×2＋power 技能 → 不命中（须 kind=damage）")
	_check(not MATCHER.solve_rule([gold, miss2, atk_card], u05.match_rule, true),
		"K7 U05 金币不在条件里，存在也不误判")
	_check(not MATCHER.solve_rule([miss2, trash2, weapon2], u05.match_rule, true),
		"K7 U05 废铁不在条件里，存在也不误判")
	_check(not MATCHER.solve_rule([miss2, miss2, atk_card], u05.match_rule),
		"K7 U05 默认入口（false）过滤 MISS → 不命中")

	# U05 分配：按条件顺序定位第三张技能牌，互不重复、确定性。
	var miss_a := _card("miss", "none", "resource", "none")
	var miss_b := _card("miss", "none", "resource", "none")
	miss_a["tag"] = 10
	miss_b["tag"] = 11
	var atk_t := _skill_card("magic_bolt")
	atk_t["tag"] = 12
	var asg: Array = MATCHER.solve_rule_assignment([atk_t, miss_a, miss_b], u05.match_rule, true)
	_check(asg.size() == 3, "K7 U05 分配长度 = 3（实测 %d）" % asg.size())
	if asg.size() == 3:
		_check(String((asg[0] as Dictionary)["sym"].resource_path) == SYMBOL_DIR + "/miss.tres"
			and String((asg[1] as Dictionary)["sym"].resource_path) == SYMBOL_DIR + "/miss.tres"
			and String((asg[2] as Dictionary).get("source", "")) == "skill:magic_bolt",
			"K7 分配按条件顺序：两张 MISS + 攻击技能牌")
		var tags := [int((asg[0] as Dictionary).get("tag", -1)),
			int((asg[1] as Dictionary).get("tag", -1)),
			int((asg[2] as Dictionary).get("tag", -1))]
		tags.sort()
		_check(tags == [10, 11, 12], "K7 分配互不重复（tag %s）" % str(tags))
	var asg2: Array = MATCHER.solve_rule_assignment([atk_t, miss_a, miss_b], u05.match_rule, true)
	var same := asg2.size() == 3
	if same:
		for i in 3:
			if int((asg[i] as Dictionary).get("tag", -1)) != int((asg2[i] as Dictionary).get("tag", -1)):
				same = false
	# —— B3/B4/B5：U05 技能覆盖与 special 护栏（2026-11-30）——
	var special_fixture := _card("holy_verdict", "light", "resource", "none")
	_check(not MATCHER.solve_rule([miss2, miss2, special_fixture], u05.match_rule, true),
		"B4 非技能 special 卡不命中 U05（source_kind=skill 门槛；技能 special 由 B5 护栏把关）")
	var skill_ids: Array[String] = []
	var special_skills: Array[String] = []
	var skill_dir := DirAccess.open("res://resources/skills")
	if skill_dir != null:
		var skill_files: Array[String] = []
		for f in skill_dir.get_files():
			if f.ends_with(".tres"):
				skill_files.append(f)
		skill_files.sort()
		for f in skill_files:
			var sd = load("res://resources/skills/" + f)
			if sd == null or sd.symbol == null:
				continue
			var sc := _skill_card(f.get_basename())
			if MATCHER.solve_rule([miss2, miss2, sc], u05.match_rule, true):
				skill_ids.append(f.get_basename())
			if String(sd.symbol.kind) == "special":
				special_skills.append(f.get_basename())
	_check(skill_ids.size() == 19,
		"B3 U05 覆盖攻击技能恰 19 个（实测 %d）" % skill_ids.size())
	print("U05SKILLS|count=%d|%s" % [skill_ids.size(), ",".join(skill_ids)])
	var expect_19 := ["abyssal_nova", "blight", "chill", "ember", "ember_spark",
		"flame_mark", "frost_shard", "glacier_spear", "holy_sear", "holy_verdict",
		"ignite", "magic_bolt", "meteor_judgment", "plague_orb", "radiant_lance",
		"shadow_bolt", "shadow_curse", "stone_shot", "venom_bolt"]
	var missing_skills: Array[String] = []
	for e in expect_19:
		if not skill_ids.has(e):
			missing_skills.append(e)
	var extra_skills: Array[String] = []
	for i in skill_ids:
		if not expect_19.has(i):
			extra_skills.append(i)
	_check(missing_skills.is_empty() and extra_skills.is_empty(),
		"B3 U05 清单与预期一致（缺 %s；多 %s）" % [str(missing_skills), str(extra_skills)])
	_check(special_skills == ["holy_verdict"],
		"B5 special 技能护栏：当前恰为 {holy_verdict}（实测 %s）；新增 special 必须重审 U05 口径"
			% str(special_skills))

	_check(same, "K7 分配确定性：同输入两次返回同一组牌")


# A3：条件级 kinds 白名单（2026-11-30）。
# kinds = 卡片 symbol.kind ∈ 数组；同条件 kind+kinds 非法（运行时 false + A2 静态拦截）。
# 未声明 kinds 的规则必须逐项保持改动前结果：10 手 × 3 条牌谱的真值表见 KINDTABLE 常量。
func _test_kinds_key() -> void:
	var damage_card := _card("fire_slash", "fire", "weapon", "fire", "fire_sword")
	var special_card := _card("flame_special", "fire", "weapon", "fire", "flame_staff")
	var buff_card := _skill_card("rage", "power")
	var heal_card := _skill_card("mend", "heal")
	var shield_card := _skill_card("guard", "shield")

	var kinds_rule := {"all": [{"kinds": ["damage", "special"]}]}
	_check(MATCHER.solve_rule([damage_card], kinds_rule),
		"K8 kinds=[damage,special] 命中 damage 牌")
	_check(MATCHER.solve_rule([special_card], kinds_rule),
		"K8 kinds=[damage,special] 命中 special 牌")
	_check(not MATCHER.solve_rule([buff_card], kinds_rule),
		"K8 kinds=[damage,special] 不命中 buff 牌")
	_check(not MATCHER.solve_rule([heal_card], kinds_rule),
		"K8 kinds=[damage,special] 不命中 heal 牌")
	_check(not MATCHER.solve_rule([shield_card], kinds_rule),
		"K8 kinds=[damage,special] 不命中 shield 牌")
	# 空数组 / 非数组：不命中，不静默当成「任意」。
	_check(not MATCHER.solve_rule([damage_card], {"all": [{"kinds": []}]}),
		"K8 空 kinds 不命中")
	_check(not MATCHER.solve_rule([damage_card], {"all": [{"kinds": "damage"}]}),
		"K8 非数组 kinds 不命中")
	# kind 行为不变。
	_check(MATCHER.solve_rule([damage_card], {"all": [{"kind": "damage"}]}),
		"K8 原 kind=damage 行为不变（命中）")
	_check(not MATCHER.solve_rule([special_card], {"all": [{"kind": "damage"}]}),
		"K8 原 kind=damage 行为不变（special 不命中）")
	# 非法组合：同条件 kind + kinds → 不命中（不是接受 kind 或 kinds 之一）。
	_check(not MATCHER.solve_rule([damage_card],
		{"all": [{"kind": "damage", "kinds": ["damage"]}]}),
		"K8 kind+kinds 同条件 → 非法，不命中")
	_check(not MATCHER.solve_rule([damage_card],
		{"all": [{"kind": "special", "kinds": ["damage"]}]}),
		"K8 kind+kinds 非法组合不按 kind 兜底")

	# 10 手 × 3 牌谱：未声明 kinds，结果必须与改动前一致（真值表锁定）。
	var p_w01 = load(PATTERN_DIR + "/w01_flame_resonance.tres")
	var p_w06 = load(PATTERN_DIR + "/w06_plain_grind.tres")
	var p_t01 = load(PATTERN_DIR + "/t01_power_support.tres")
	var rules := [p_w01.match_rule, p_w06.match_rule, p_t01.match_rule]
	var hands := [
		[_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword")],
		[_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("flame_special", "fire", "weapon", "fire", "flame_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "inferno_axe")],
		[_card("ice_crystal", "ice", "weapon", "ice", "frost_dagger"),
			_card("fire_slash", "fire", "weapon", "fire", "cinder_saber"),
			_card("iron_slash", "none", "weapon", "none", "mace")],
		[_card("iron_slash", "none", "weapon", "none", "iron_sword"),
			_card("iron_slash", "none", "weapon", "none", "mace"),
			_card("axe_slash", "none", "weapon", "none", "battle_axe")],
		[_skill_card("guard", "shield"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("axe_slash", "none", "weapon", "none", "battle_axe")],
		[_skill_card("fire_breath", "power"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("fire_slash", "fire", "weapon", "fire", "flame_staff")],
		[_skill_card("rage", "power"),
			_card("axe_slash", "none", "weapon", "none", "battle_axe"),
			_card("iron_slash", "none", "weapon", "none", "iron_sword")],
		[_skill_card("mend", "heal"),
			_card("holy_slash", "light", "weapon", "light", "holy_sword"),
			_card("fire_slash", "fire", "weapon", "fire", "cinder_saber")],
		[_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("ice_crystal", "ice", "weapon", "ice", "ice_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "ember_sword")],
		[_card("miss", "none", "resource", "none"),
			_card("gold", "none", "resource", "none"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword")],
	]
	var results: Array = []
	for h in hands:
		for r in rules:
			results.append(MATCHER.solve_rule(h, r))
	print("KINDTABLE|" + JSON.stringify(results))
	var expect := [true, false, false, true, false, false, false, false, false, false,
		true, false, false, false, false, false, false, true, false, false,
		true, false, false, false, true, false, false, false, false, false]
	var drift := 0
	for i in results.size():
		if bool(results[i]) != bool(expect[i]):
			drift += 1
	_check(drift == 0,
		"A3 10 手 × 3 牌谱真值与改动前一致（漂移 %d）" % drift)


# 技能卡：来源 id 一律 "skill:<资源名>"，source_kind=skill。
# skill_role 由实盘 card_meta 从符号推导；测试里显式传入以避免复制那份推导规则。
func _skill_card(skill_id: String, skill_role := "") -> Dictionary:
	var sd = load("res://resources/skills/%s.tres" % skill_id)
	var out := {
		"sym": sd.symbol,
		"element": String(sd.symbol.element),
		"source": "skill:" + skill_id,
		"source_kind": "skill",
		"source_element": String(sd.symbol.element),
		"valid": true,
	}
	if skill_role != "":
		out["skill_role"] = skill_role
	return out



# D1：未声明 min_distinct_sources 的 10 手 × 3 牌谱真值与改动前逐项一致
# （2026-11-29 改动前捕获；FS/STAFF 仍未声明，W06 已声明=2，故 W06 用字段抹除版对照）。
func _test_undeclared_zero_behavior() -> void:
	var p1 = load(PATTERN_DIR + "/sig_fire_sword.tres")
	var p2 = load(PATTERN_DIR + "/sig_flame_staff.tres")
	var p3 = load(PATTERN_DIR + "/w06_plain_grind.tres")
	for p in [p1, p2]:
		_check(not (p.match_rule as Dictionary).has("min_distinct_sources"),
			"D1 %s 未声明 min_distinct_sources" % String(p.id))
	# W06 已于 2026-11-29 声明 =2；默认0参照用「抹掉该字段」的同一规则重建，
	# 继续证明未声明/显式0 下真值与改动前一致。
	_check(int((p3.match_rule as Dictionary).get("min_distinct_sources", 0)) == 0 and not (p3.match_rule as Dictionary).has("min_distinct_sources"),
		"D1 Sprint 2A W06 已移除 min_distinct_sources 门槛")
	var w06_plain: Dictionary = (p3.match_rule as Dictionary).duplicate(true)
	w06_plain.erase("min_distinct_sources")
	var hands: Array = [
		[_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword")],
		[_card("flame_special", "fire", "weapon", "fire", "flame_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("fire_slash", "fire", "weapon", "fire", "flame_staff")],
		[_card("flame_special", "fire", "weapon", "fire", "flame_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("flame_special", "fire", "weapon", "fire", "flame_staff")],
		[_card("ember_spark", "fire", "weapon", "fire", "flame_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "inferno_axe"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword")],
		[_card("ember_ward", "fire", "weapon", "fire", "flame_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "inferno_axe"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword")],
		[_card("iron_slash", "none", "weapon", "none", "iron_sword"),
			_card("iron_slash", "none", "weapon", "none", "iron_sword"),
			_card("iron_slash", "none", "weapon", "none", "iron_sword")],
		[_card("iron_slash", "none", "weapon", "none", "iron_sword"),
			_card("iron_slash", "none", "weapon", "none", "mace"),
			_card("iron_wall", "none", "weapon", "none", "mace")],
		[_card("iron_slash", "none", "weapon", "none", "iron_sword"),
			_card("axe_slash", "none", "weapon", "none", "battle_axe"),
			_card("iron_wall", "none", "weapon", "none", "mace")],
		[_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("iron_slash", "none", "weapon", "none", "iron_sword"),
			_card("ice_crystal", "ice", "weapon", "ice", "ice_staff")],
		[_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
			_card("flame_special", "fire", "weapon", "fire", "flame_staff"),
			_card("fire_slash", "fire", "weapon", "fire", "fire_sword")],
	]
	var expect_fs := [true, false, false, true, false, false, false, false, false, false]
	var expect_staff := [false, false, false, true, false, false, false, false, false, false]
	var expect_w06 := [false, false, false, false, false, true, true, true, false, false]
	for i in hands.size():
		_check(MATCHER.solve_rule(hands[i], p1.match_rule) == expect_fs[i],
			"D1 FS 组 %d：期望 %s" % [i + 1, str(expect_fs[i])])
		_check(MATCHER.solve_rule(hands[i], p2.match_rule) == expect_staff[i],
			"D1 STAFF 组 %d：期望 %s" % [i + 1, str(expect_staff[i])])
		_check(MATCHER.solve_rule(hands[i], w06_plain) == expect_w06[i],
			"D1 W06 组 %d：期望 %s（字段抹除后）" % [i + 1, str(expect_w06[i])])
		# 显式 0 与未声明等价（W06 以字段抹除版为参照）。
		for p in [p1, p2]:
			var with_zero: Dictionary = (p.match_rule as Dictionary).duplicate(true)
			with_zero["min_distinct_sources"] = 0
			_check(MATCHER.solve_rule(hands[i], with_zero) == MATCHER.solve_rule(hands[i], p.match_rule),
				"D1 组 %d 显式 0 与未声明等价（%s）" % [i + 1, String(p.id)])
		var w06_zero: Dictionary = w06_plain.duplicate(true)
		w06_zero["min_distinct_sources"] = 0
		_check(MATCHER.solve_rule(hands[i], w06_zero) == MATCHER.solve_rule(hands[i], w06_plain),
			"D1 组 %d 显式 0 与未声明等价（W06 字段抹除版）" % [i + 1])


# D6：固定场景（未声明字段）护盾/伤害/状态/牌谱与改动前逐项一致，
# 并隔离证明 solve_rule 不消耗全局 RNG。
func _test_scene_unchanged() -> void:
	var duel = load("res://scenes/duel/duel.tscn").instantiate()
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.selected_consumables.clear()
	duel.selected_skills.clear()
	duel.selected_charms.clear()
	duel.growth.perk_ids.clear()
	duel._reward_system.run_power_bonus = 0
	duel.selected_loadout.clear()
	duel.selected_loadout.append("res://resources/weapon_templates/fire_sword.tres")
	duel.selected_loadout.append("res://resources/weapon_templates/flame_staff.tres")
	duel._confirm_loadout()
	# 节点模式确认配装不再自动开首房：D6 写 grid / 跑 _phase_symbols 前需要一间真实战斗房。
	TestRooms.start_battle(duel)
	duel._build_pool(duel.selected_loadout)
	duel.frozen_cols.clear()
	duel.pending_jam_reel = -1
	duel.pending_lock_reel = -1
	duel.pending_chaos = false
	if duel._synergy_system != null:
		duel._synergy_system.refresh()

	seed(20261115)
	var syms := ["res://resources/symbols/fire_slash.tres",
		"res://resources/symbols/flame_special.tres",
		"res://resources/symbols/fire_slash.tres"]
	var srcs := ["fire_sword", "flame_staff", "fire_sword"]
	for r in 3:
		duel.grid[r][0] = load(syms[r])
		duel.grid_elem[r][0] = "fire"
		duel.reel_system._set_grid_src(r, 0, srcs[r])
	duel.enemy_element = "none"
	duel.enemy_armor = 0
	var acc: Dictionary = duel.combat._new_acc()
	duel.combat._reset_turn_state()
	acc["counts"] = duel.combat._phase_symbols(acc)
	duel.combat._apply_patterns(acc)
	duel.combat._phase_defense(acc)
	duel.combat._phase_attack(acc["counts"], acc)
	# 2026-11-29 matcher 改动前捕获的固定值。
	_check(is_equal_approx(float(acc.get("dmg", 0.0)), 52.5),
		"D6 固定场景伤害 52.5 不变（%.2f）" % float(acc.get("dmg", 0.0)))
	_check(is_equal_approx(float(acc.get("special", 0.0)), 30.0),
		"D6 固定场景特殊伤害 30.0 不变（%.2f）" % float(acc.get("special", 0.0)))
	_check(is_equal_approx(float(acc.get("shield_gain", 0.0)), 0.0),
		"D6 固定场景护盾 0.0 不变（%.2f）" % float(acc.get("shield_gain", 0.0)))
	_check(String(acc.get("pattern_signature", "")) == "",
		"D6 固定场景签名不变（%s）" % String(acc.get("pattern_signature", "")))
	_check(String(acc.get("pattern_equipment", "")) == "W01",
		"D6 固定场景基础牌谱 W01 不变（%s）" % String(acc.get("pattern_equipment", "")))
	_check(JSON.stringify(acc.get("pattern_status", {})) == "{\"burn\":1}",
		"D6 固定场景状态不变（%s）" % JSON.stringify(acc.get("pattern_status", {})))

	var hand := [_card("fire_slash", "fire", "weapon", "fire", "fire_sword"),
		_card("fire_slash", "fire", "weapon", "fire", "flame_staff"),
		_card("fire_slash", "fire", "weapon", "fire", "inferno_axe")]
	var plain := {"all": [{"source_kind": "weapon"}, {"source_kind": "weapon"}, {"any": true}]}
	var with_two: Dictionary = plain.duplicate(true)
	with_two["min_distinct_sources"] = 2
	seed(777)
	var base_r := randi()
	seed(777)
	MATCHER.solve_rule(hand, plain)
	var after_r := randi()
	_check(base_r == after_r, "D6 未声明字段时 solve_rule 不消耗全局 RNG")
	seed(777)
	base_r = randi()
	seed(777)
	MATCHER.solve_rule(hand, with_two)
	after_r = randi()
	_check(base_r == after_r, "D6 声明 min_distinct_sources=2 时 solve_rule 不消耗全局 RNG")

	duel.queue_free()
	await get_tree().process_frame


# 直接跑 matcher 真值表（不改 matcher，只冻结「改动前」的判定结果）。
func _check_MATCHER_truth(cards: Array, rule: Dictionary, expected: bool, msg: String) -> void:
	var got := MATCHER.solve_rule(cards, rule)
	_check(got == expected, "%s：期望 %s，实测 %s" % [msg, str(expected), str(got)])


# 合成最小牌谱（只给 match_rule，用于类别文案反例；不落资源）。
func _pattern_with(rule: Dictionary):
	var p = preload("res://scripts/battle/pattern_data.gd").new()
	p.match_rule = rule
	p.card_desc = ""
	return p


# 构造最小牌卡：只填 _card_satisfies / solve_rule 会读的字段。
# 阶段5 D7（装备位口径）：合成牌卡没有 DuelController，用本卡武器稀有度充当
# 「本手可见的已装备武器稀有度」；资源不存在（夹具占位武器）时留空，
# 等价于「没有装备信息」，不通过显式门槛（fail-closed）。
func _card(sym_id: String, elem: String, src_kind: String, src_elem: String,
		src_id: String = "") -> Dictionary:
	var rarity := ""
	if src_kind == "weapon" and src_id != "":
		var wpn = load("res://resources/weapon_templates/" + src_id + ".tres")
		if wpn != null:
			rarity = String(wpn.rarity)
	return {
		"sym": load(SYMBOL_DIR + "/" + sym_id + ".tres"),
		"element": elem,
		"source": src_id,
		"source_kind": src_kind,
		"source_element": src_elem,
		"weapon_rarity": rarity,
		"equipped_weapon_rarities": [rarity] if rarity != "" else [],
		"valid": true,
	}
