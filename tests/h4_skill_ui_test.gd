extends Node

# ============================================================================
# P2／技能 H-Step 4（UI 验收）：六个改造技能在组合面板 / 卡面 / 第三格预览的呈现契约。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/h4_skill_ui_test.tscn
#
# 契约来源（docs/Seek_Dead_统一设计基线与总体进度_2026-11-22.md）：
#   §994  T04–T12 一律以 source="skill:<id>" 锁定具体技能；holy_sear / shadow_curse /
#         blight / chill / ember / ignite 六个改造技能不得触发 T04–T12。
#   §1240 卡面、组合面板、仓库、换装预览和图鉴使用同一描述。
#   §512  组合面板必须明确写出触发、收益和次数上限。
#
# 口径：期望值一律从资源读出（技能 buff_name / description / on_hit_text、牌谱 name /
# match_rule 的条件文本），测试里不写死中文期望串。唯一的中文断言是「不得出现
# 内部 id」这类反向检查。
#
# 本套件同时输出 GAP 行（不判红）：它们记录 B 组工单预期与当前产品/资源之间的差距，
# 供回报定性；断言只覆盖今天成立的契约。
# ============================================================================

const SIX := ["blight", "chill", "ember", "holy_sear", "ignite", "shadow_curse"]
const SKILL_DIR := "res://resources/skills/"
const PATTERN_DIR := "res://resources/patterns/"
const PANEL_SCENE := "res://scenes/ui/combo_panel.tscn"

const PM = preload("res://scripts/battle/pattern_matcher.gd")
const PATTERN_SYSTEM = preload("res://scripts/battle/pattern_system.gd")
const CATALOG = preload("res://scripts/battle/combo_catalog.gd")
const TOOLTIP = preload("res://scripts/utils/item_tooltip.gd")

const SYM_IRON_SLASH := "res://resources/symbols/iron_slash.tres"
const SYM_AXE_SLASH := "res://resources/symbols/axe_slash.tres"
const SYM_MISS := "res://resources/symbols/miss.tres"

var _fails := 0
var _checks := 0
var _gaps: Array[String] = []
var _ps
var _patterns_by_id := {}
var _panel: ComboPanel


func _ready() -> void:
	await get_tree().process_frame
	_panel = (load(PANEL_SCENE) as PackedScene).instantiate() as ComboPanel
	add_child(_panel)
	await get_tree().process_frame
	_build_pattern_system()
	_run()
	print("H4SKILLUI|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


func _gap(msg: String) -> void:
	_gaps.append(msg)
	print("GAP   " + msg)


# ---------------------------------------------------------------- 资源与牌卡

func _skill(id: String) -> SkillData:
	return load(SKILL_DIR + id + ".tres") as SkillData


func _build_pattern_system() -> void:
	_ps = PATTERN_SYSTEM.new()
	for f in DirAccess.get_files_at(PATTERN_DIR):
		if not f.ends_with(".tres"):
			continue
		var p = load(PATTERN_DIR + f)
		if p == null:
			continue
		_ps.register(p)
		if not _patterns_by_id.has(String(p.id)):
			_patterns_by_id[String(p.id)] = p


func _tag_of(_path: String) -> Array:
	return []


func _skill_card(sd: SkillData) -> Dictionary:
	var id := sd.resource_path.get_file().get_basename()
	return PM.card_meta(null, sd.symbol, String(sd.symbol.element), "skill:" + id)


func _weapon_card(sym_path: String, elem: String, src: String) -> Dictionary:
	var card := PM.card_meta(null, load(sym_path), elem, src)
	card["source_kind"] = "weapon"
	card["source_element"] = elem
	card["equipped_weapon_rarities"] = ["uncommon"]
	return card


func _miss_cards() -> Array:
	var m = load(SYM_MISS)
	return [
		PM.card_meta(null, m, "none", ""),
		PM.card_meta(null, m, "none", ""),
	]


func _t_pattern_ids() -> Array[String]:
	var out: Array[String] = []
	for id in _patterns_by_id.keys():
		if String(id).begins_with("T") and String(id).length() == 3:
			out.append(String(id))
	out.sort()
	return out


# 递归收集规则里所有 "source" 值（条件可能嵌在 all/any 里）。
func _rule_sources(node, out: Array) -> void:
	if node is Dictionary:
		for k in node.keys():
			if String(k) == "source":
				out.append(String(node[k]))
			else:
				_rule_sources(node[k], out)
	elif node is Array:
		for v in node:
			_rule_sources(v, out)


func _catalog_rows(last_acc: Dictionary) -> Array[Dictionary]:
	return CATALOG.build_rows(_ps, [], Callable(self, "_tag_of"), last_acc)


func _row(rows: Array[Dictionary], id: String) -> Dictionary:
	for r in rows:
		if String(r.get("id", "")) == id:
			return r
	return {}


func _rendered_line(texts: Array[String], needle: String) -> String:
	for t in texts:
		if t.contains(needle):
			return t
	return ""


# ---------------------------------------------------------------- 断言

func _run() -> void:
	await _test_card_face()
	await _test_combo_attribution()
	await _test_panel_text()
	await _test_preview_same_source()
	await _test_six_preview_gap()
	_test_no_resource_binds_six()


# 1) 卡面：名称来自技能资源，描述是资源文本，不退化、不暴露内部 id。
func _test_card_face() -> void:
	for id in SIX:
		var sd := _skill(id)
		_check(sd != null, "卡面资源存在：%s.tres" % id)
		if sd == null:
			continue
		var title := String(sd.buff_name)
		_check(title != "" and title != id,
			"卡面名称来自资源且不是内部 id（%s → %s）" % [id, title])
		var tip := TOOLTIP.for_resource(sd)
		_check(tip.contains(title), "悬停首行含资源 buff_name（%s）" % title)
		# 悬停描述按产品口径截断到 26 字；断言截断串是资源描述的前缀，证明同源。
		var cap_len := 26
		var shown := String(sd.description) if String(sd.description).length() <= cap_len \
			else String(sd.description).left(cap_len)
		_check(shown != "" and String(sd.description).begins_with(shown) and tip.contains(shown),
			"卡面/悬停描述是资源 description 的前缀（%s：%s…）" % [id, shown])
		var hit := String(sd.on_hit_text())
		_check(hit != "" and tip.contains(hit),
			"命中赋状态文案与资源一致（%s：%s）" % [id, hit])
		_check(not tip.contains("skill:") and not tip.contains("res://")
			and not tip.contains("任意牌"),
			"卡面不暴露来源前缀/资源路径/「任意牌」（%s）" % id)


# 2) 组合归属：六个改造技能不得触发 T04–T12（§994），正例 T04 证明夹具有效。
func _test_combo_attribution() -> void:
	var t_ids := _t_pattern_ids()
	_check(t_ids.size() > 0, "读到 T 轨牌谱 %d 条（%s）" % [t_ids.size(), str(t_ids)])

	# 正例：iron_wall + 两张罕见武器牌 → T04 必须命中，否则下面的「不命中」是空断言。
	var iron := _skill("iron_wall")
	var weapons := [
		_weapon_card(SYM_IRON_SLASH, "none", "iron_sword"),
		_weapon_card(SYM_AXE_SLASH, "none", "battle_axe"),
	]
	var t04 = _patterns_by_id.get("T04", null)
	_check(t04 != null and PM.solve_rule(
		[weapons[0], weapons[1], _skill_card(iron)], t04.match_rule),
		"正例：铁誓技能牌＋两张武器牌命中 T04（夹具有效）")

	for id in SIX:
		var sd := _skill(id)
		if sd == null:
			continue
		var cards := [weapons[0], weapons[1], _skill_card(sd)]
		var hit: Array[String] = []
		for pid in t_ids:
			var p = _patterns_by_id.get(pid, null)
			if p != null and PM.solve_rule(cards, p.match_rule):
				hit.append(pid)
		_check(hit.is_empty(),
			"§994 %s 不得触发任何 T 轨组合（实际命中 %s）" % [id, str(hit)])

		# 该技能在本手牌下唯一可命中的通用组合是 U05（攻击技能牌）。
		# U05 是 anomaly 轨：MISS 属异常格，必须 allow_invalid=true 才进入候选，
		# 与实盘 _apply_patterns 对 anomaly 轨的传参一致。
		var u05 = _patterns_by_id.get("U05", null)
		var u_cards := _miss_cards()
		u_cards.append(_skill_card(sd))
		_check(u05 != null and PM.solve_rule(u_cards, u05.match_rule, true),
			"%s 作为攻击技能牌命中 U05" % id)


# 3) 面板文本：条件文本由资源条件生成，不出现内部 id；六个技能不被专属归属。
func _test_panel_text() -> void:
	var rows: Array[Dictionary] = _catalog_rows({"patterns_universal": [{"id": "U05"}]})
	var u05 = _patterns_by_id.get("U05", null)
	var u05_row := _row(rows, "U05")
	_check(not u05_row.is_empty() and bool(u05_row.get("matched_now", false)),
		"面板有 U05 行且标记已触发")
	if u05 != null and not u05_row.is_empty():
		var cond_text := String(u05_row.get("condition_text", ""))
		var seen: Array[String] = []
		for c in (u05.match_rule.get("all", []) as Array):
			var label := PM.describe_condition(c)
			if label == "" or seen.has(label):
				continue
			seen.append(label)
			_check(cond_text.contains(label),
				"U05 条件文本含资源条件标签「%s」（实测 %s）" % [label, cond_text])
		_check(cond_text != "任意牌" and not cond_text.contains("res://")
			and not cond_text.contains("skill:") and not cond_text.contains("U05")
			and not cond_text.contains(".tres"),
			"U05 条件文本不退化、不暴露内部 id（%s）" % cond_text)
		_check(String(u05_row.get("name", "")) == String(u05.name),
			"U05 行名来自资源（%s）" % String(u05_row.get("name", "")))

	# 面板渲染：行文本消费同一份 condition_text（同一来源，不做二次硬编码）。
	_panel.open(rows)
	var line := _rendered_line(_panel.rendered_texts, String(u05_row.get("name", "")))
	_check(line != "" and line.contains(String(u05_row.get("condition_text", ""))),
		"面板渲染行含同一条件文本（%s）" % line)
	_panel.close()

	# 六个技能不得被任何专属组合行「认领」。判据读牌谱规则里的 source，
	# 不扫展示文本：武器/符号可以同名（如「余烬」），文本命中会误报。
	for id in SIX:
		var owners: Array[String] = []
		for r in rows:
			var p = _patterns_by_id.get(String(r.get("id", "")), null)
			if p == null:
				continue
			var srcs: Array = []
			_rule_sources(p.match_rule, srcs)
			if srcs.has("skill:" + id):
				owners.append(String(r.get("id", "")))
		_check(owners.is_empty(),
			"%s 未被专属组合行认领（规则绑该技能的行：%s）" % [id, str(owners)])

	# §512：面板行必须能写出触发与收益。触发（condition_text）有；收益/次数上限只在
	# contribution_text（结算行）里，且仅命中时出现。这是 G3 的现状证据。
	if not u05_row.is_empty():
		var desc := String(u05.desc) if u05 != null else ""
		if desc != "" and not String(u05_row.get("condition_text", "")).contains(desc):
			_gap("G3 U05 行只展示触发条件（%s），未展示收益/次数上限（desc=%s）" % [
				String(u05_row.get("condition_text", "")), desc])


# 4) 同源：同一 T04 在「面板行」与「第三格预览」两处文案一致，均来自资源。
func _test_preview_same_source() -> void:
	var iron := _skill("iron_wall")
	var base := [
		_weapon_card(SYM_IRON_SLASH, "none", "iron_sword"),
		_weapon_card(SYM_AXE_SLASH, "none", "battle_axe"),
	]
	var cand := _skill_card(iron)
	cand["path"] = iron.resource_path
	cand["name"] = String(iron.buff_name)
	var preview: Array[Dictionary] = CATALOG.preview_third_slot(
		base, [cand], _ps, Callable(self, "_tag_of"))
	_check(preview.size() == 1, "预览为候选产出一行（实测 %d）" % preview.size())
	var preview_t04 := {}
	for m in (preview[0].get("matched", []) if preview.size() > 0 else []):
		if m is Dictionary and String((m as Dictionary).get("id", "")) == "T04":
			preview_t04 = m
	_check(not preview_t04.is_empty(), "预览命中 T04")

	var rows: Array[Dictionary] = _catalog_rows({})
	var row_t04 := _row(rows, "T04")
	var t04 = _patterns_by_id.get("T04", null)
	var res_name := String(t04.name) if t04 != null else ""
	_check(res_name != "" and String(row_t04.get("name", "")) == res_name,
		"面板 T04 行名 == 资源 name（%s）" % res_name)
	_check(not preview_t04.is_empty() and String(preview_t04.get("name", "")) == res_name,
		"预览 T04 名 == 资源 name（%s）" % String(preview_t04.get("name", "")))

	_panel.open(rows, [], preview)
	var pline := _rendered_line(_panel.rendered_preview_texts, String(iron.buff_name))
	_check(pline != "" and pline.contains(res_name),
		"预览渲染行含同一 T04 名（%s）" % pline)
	_panel.close()


# 5) 六个技能的第三格预览：U05 属 anomaly 轨，预览只跑 weapon_attack/skill_support，
#    因此 U05 永不出现在预览；记录为 G4（B2 的 U05 两处一致不可验证）。
func _test_six_preview_gap() -> void:
	var six_without_u05 := 0
	for id in SIX:
		var sd := _skill(id)
		if sd == null:
			continue
		var cand := _skill_card(sd)
		cand["path"] = sd.resource_path
		cand["name"] = String(sd.buff_name)
		var preview: Array[Dictionary] = CATALOG.preview_third_slot(
			_miss_cards(), [cand], _ps, Callable(self, "_tag_of"))
		var has_u05 := false
		for m in (preview[0].get("matched", []) if preview.size() > 0 else []):
			if m is Dictionary and String((m as Dictionary).get("id", "")) == "U05":
				has_u05 = true
		if not has_u05:
			six_without_u05 += 1
	_check(six_without_u05 == SIX.size(),
		"U05（anomaly 轨）不出现在任何六个技能的第三格预览（%d/%d）" % [
			six_without_u05, SIX.size()])
	_gap("G4 第三格预览只跑 weapon_attack/skill_support，U05（anomaly）不出现，B2 的 U05 两处一致不可验证")


# 6) 资源层普查：没有任何牌谱把六个技能作为条件 → B1「每技能一条组合」无资源支撑。
func _test_no_resource_binds_six() -> void:
	var offenders: Array[String] = []
	for id in _patterns_by_id.keys():
		var p = _patterns_by_id[id]
		var srcs: Array = []
		_rule_sources(p.match_rule, srcs)
		for s in srcs:
			if not String(s).begins_with("skill:"):
				continue
			if SIX.has(String(s).substr(6)):
				offenders.append("%s→%s" % [String(id), String(s)])
	_check(offenders.is_empty(),
		"资源层无牌谱以六个改造技能为条件（越界：%s）" % str(offenders))
	_gap("G1 六个改造技能没有任何专属组合资源；§994 明确禁止它们触发 T04–T12，B1 的「每个技能各一条组合」与冻结设计冲突")
	_gap("G2 面板行字段只有 名称｜条件｜状态[｜贡献]，没有效果/收益字段，B1「效果文本与 desc 一致」只能在卡面/悬停层验收")
