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
const PATTERN_DIR := "res://resources/patterns"
const SYMBOL_DIR := "res://resources/symbols"

const RULE_KEYS := ["all", "same_symbol_min", "same_symbol_cross_source", "min_distinct_sources"]
const COND_KEYS := [
	"sym", "element", "source", "kind", "source_kind",
	"source_element", "skill_role", "symbol_category", "any",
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
	# 资源目录有 1 个历史遗留 s02_frostfire_dual（SIG02）：track=signature 但
	# 缺 base_pattern_id，find_signature 永远匹配不到，属「加载但不可触发」。
	# 其 2 条件不是上限违规（且本批不改其它牌谱），单独登记为死资源。
	var pattern_count := 0
	var bad_cond_count: Array[String] = []
	var over_cap: Array[String] = []
	var dead_resources: Array[String] = []
	var bad_keys: Array[String] = []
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
		if is_dead:
			dead_resources.append("%s=%d" % [f.get_basename(), conds.size()])
		if conds.size() > 3:
			over_cap.append("%s=%d" % [f.get_basename(), conds.size()])
		elif conds.size() != 3 and not is_dead:
			bad_cond_count.append("%s=%d" % [f.get_basename(), conds.size()])
		for k in rule.keys():
			if not (String(k) in RULE_KEYS):
				bad_keys.append("%s.rule.%s" % [f.get_basename(), String(k)])
		for c in conds:
			if not (c is Dictionary):
				bad_keys.append("%s.cond=<非字典>" % f.get_basename())
				continue
			for k in (c as Dictionary).keys():
				if not (String(k) in COND_KEYS):
					bad_keys.append("%s.cond.%s" % [f.get_basename(), String(k)])
	_check(pattern_count >= 21, "A1 扫描到全部牌谱（实测 %d 条）" % pattern_count)
	_check(over_cap.is_empty(),
		"A1 无牌谱超过 3 条件（三格上限；异常 %s）" % str(over_cap))
	_check(bad_cond_count.is_empty(),
		"A1 生效牌谱条件数恰为 3（异常 %s）" % str(bad_cond_count))
	_check(dead_resources == ["s02_frostfire_dual=2"],
		"A1 遗留死资源仅 SIG02（缺 base_pattern_id，加载但不可触发；本批不改）：%s"
			% str(dead_resources))
	_check(bad_keys.is_empty(),
		"A4 条件/规则键均在白名单内（异常 %s）" % str(bad_keys))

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
	_test_w08_w09_rules()
	_test_t04_t06_rules()
	_test_t07_t09_rules()
	_test_t10_t12_rules()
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


# E/F：W08 冰火二重 / W09 坚壁协同——资源字段与规则正反例。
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

	# SIG02 仍是缺 base_pattern_id 的死资源，未被 W08 冒充。
	var sig02 = load(PATTERN_DIR + "/s02_frostfire_dual.tres")
	_check(sig02 != null and String(sig02.id) == "SIG02"
		and String(sig02.base_pattern_id) == "",
		"SIG02 保持原 id 且 base_pattern_id 为空")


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
		_check(p != null and String(p.id) == pid and String(p.track) == "skill_support"
			and int(p.priority) == 20 and String(p.effect_id) == "power_support",
			"%s 注册：track=skill_support / priority=20 / power_support" % pid)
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
		_check(p != null and String(p.id) == pid and String(p.track) == "skill_support"
			and int(p.priority) == 20 and String(p.effect_id) == String(c[3]),
			"%s 注册：skill_support / priority20 / %s" % [pid, String(c[3])])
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
		_check(p != null and String(p.id) == pid and String(p.track) == "skill_support"
			and int(p.priority) == 20 and String(p.effect_id) == String(c[3]),
			"%s 注册：skill_support / priority20 / %s" % [pid, String(c[3])])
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


# 技能卡：来源 id 一律 "skill:<资源名>"，source_kind=skill。
func _skill_card(skill_id: String) -> Dictionary:
	var sd = load("res://resources/skills/%s.tres" % skill_id)
	return {
		"sym": sd.symbol,
		"element": String(sd.symbol.element),
		"source": "skill:" + skill_id,
		"source_kind": "skill",
		"source_element": String(sd.symbol.element),
		"valid": true,
	}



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
	_check(int((p3.match_rule as Dictionary).get("min_distinct_sources", 0)) == 2,
		"D1 W06 已声明 min_distinct_sources=2")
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
	duel.charge_points = 0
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
func _card(sym_id: String, elem: String, src_kind: String, src_elem: String,
		src_id: String = "") -> Dictionary:
	return {
		"sym": load(SYMBOL_DIR + "/" + sym_id + ".tres"),
		"element": elem,
		"source": src_id,
		"source_kind": src_kind,
		"source_element": src_elem,
		"valid": true,
	}
