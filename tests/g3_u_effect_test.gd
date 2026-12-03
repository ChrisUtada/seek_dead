extends Node

# ============================================================================
# G3（2026-12-03）：组合面板 U01–U05 行三要素契约——触发 / 收益 / 次数上限（§512）。
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/g3_u_effect_test.tscn
#
# 口径：
#   - 收益数值一律从 PatternData.effect_params 派生；本套件自带一张独立期望表
#     （字段 → 中文单位 / 是否百分比），不复用产品映射表，避免同错同过。
#   - 未登记字段必须可见（「未知收益字段：<key>」）且守卫变红，不许静默吞掉。
#   - 次数上限是无 per-pattern 字段的全局规则：显示 ComboCatalog.ANOMALY_CAP_TEXT。
#   - 只有异常轨（U）行显示收益与上限；W/T/G 行不得出现这两类字段（B5）。
# ============================================================================

const PATTERN_DIR := "res://resources/patterns/"
const PANEL_SCENE := "res://scenes/ui/combo_panel.tscn"
const PATTERN_SYSTEM = preload("res://scripts/battle/pattern_system.gd")
const CATALOG = preload("res://scripts/battle/combo_catalog.gd")

const U_IDS := ["U01", "U02", "U03", "U04", "U05"]

# 独立期望表：字段 → [中文单位, 是否百分比]。与产品 EFFECT_FIELD_SPECS 分开维护。
const EXPECT := {
	"bonus_ratio": ["金币", true],
	"pierce_ratio": ["穿透", true],
	"shield_flat": ["护盾", false],
	"gold_flat": ["金币", false],
	"damage_ratio": ["伤害", true],
}

var _fails := 0
var _checks := 0
var _ps
var _patterns := {}
var _panel: ComboPanel


func _ready() -> void:
	await get_tree().process_frame
	_panel = (load(PANEL_SCENE) as PackedScene).instantiate() as ComboPanel
	add_child(_panel)
	await get_tree().process_frame
	_ps = PATTERN_SYSTEM.new()
	for f in DirAccess.get_files_at(PATTERN_DIR):
		if not String(f).ends_with(".tres"):
			continue
		var p = load(PATTERN_DIR + f)
		if p == null:
			continue
		_ps.register(p)
		if not _patterns.has(String(p.id)):
			_patterns[String(p.id)] = p

	_test_rows_three_elements()
	_test_panel_render()
	_test_reverse_ratio()
	_test_reverse_unknown_field()
	_test_reverse_missing_cap()
	_test_non_anomaly_regression()

	print("G3UEFFECT|RESULT %s (checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)


# ---------------------------------------------------------------- 夹具

func _tag_of(_path: String) -> Array:
	return []


func _rows(acc: Dictionary = {}) -> Array[Dictionary]:
	return CATALOG.build_rows(_ps, [], Callable(self, "_tag_of"), acc)


func _row(rows: Array[Dictionary], id: String) -> Dictionary:
	for r in rows:
		if String(r.get("id", "")) == id:
			return r
	return {}


# 独立推导期望收益文本（不复用产品 effect_text）。
func _expected_effect(p) -> String:
	var params: Dictionary = p.effect_params
	var parts: Array[String] = []
	for key in params:
		var k := String(key)
		if not EXPECT.has(k):
			parts.append("未知收益字段：%s" % k)
			continue
		var spec: Array = EXPECT[k]
		var n: int = int(roundf(float(params[key]) * 100.0)) if bool(spec[1]) \
			else int(roundf(float(params[key])))
		var suffix := "%" if bool(spec[1]) else ""
		parts.append("%s +%d%s" % [String(spec[0]), n, suffix])
	if parts.is_empty():
		return "收益：无"
	return "收益：" + "、".join(parts)


# 三要素守卫：缺哪一项就返回哪一项。空数组 = 三要素齐全。
func _missing_elements(r: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if String(r.get("condition_text", "")).strip_edges() == "":
		out.append("condition")
	var eff := String(r.get("effect_text", "")).strip_edges()
	if eff == "" or eff == "收益：无":
		out.append("effect")
	if String(r.get("cap_text", "")).strip_edges() == "":
		out.append("cap")
	return out


func _unknown_fields(rows: Array[Dictionary]) -> Array[String]:
	var out: Array[String] = []
	for r in rows:
		if not U_IDS.has(String(r.get("id", ""))):
			continue
		var eff := String(r.get("effect_text", ""))
		var pos := eff.find("未知收益字段：")
		while pos >= 0:
			var rest := eff.substr(pos + "未知收益字段：".length())
			var cut := rest.find("、")
			out.append(rest if cut < 0 else rest.substr(0, cut))
			pos = eff.find("未知收益字段：", pos + 1)
	return out


func _line_of(name: String) -> String:
	for t in _panel.rendered_texts:
		if String(t).contains(name):
			return String(t)
	return ""


# ---------------------------------------------------------------- B1

func _test_rows_three_elements() -> void:
	var rows := _rows()
	for id in U_IDS:
		var p = _patterns.get(id, null)
		_check(p != null, "%s 资源已加载" % id)
		if p == null:
			continue
		var r := _row(rows, id)
		_check(not r.is_empty(), "%s 行存在" % id)
		if r.is_empty():
			continue
		_check(_missing_elements(r).is_empty(),
			"%s 三要素齐全（缺 %s）" % [id, str(_missing_elements(r))])
		var eff := String(r.get("effect_text", ""))
		_check(eff == _expected_effect(p),
			"%s 收益 == effect_params 独立派生（实测 %s / 期望 %s）" % [id, eff, _expected_effect(p)])
		_check(String(r.get("cap_text", "")) == "上限：" + String(CATALOG.ANOMALY_CAP_TEXT),
			"%s 上限文本来自集中常量（%s）" % [id, String(r.get("cap_text", ""))])
		_check(not eff.contains("未知"), "%s 无未登记收益字段（%s）" % [id, eff])
	_check(_unknown_fields(rows).is_empty(),
		"B1 全量 U 行无未登记字段（实测 %s）" % str(_unknown_fields(rows)))


# ---------------------------------------------------------------- A3 / B1 渲染

func _test_panel_render() -> void:
	var rows := _rows()
	_panel.open(rows)
	for id in U_IDS:
		var p = _patterns.get(id, null)
		if p == null:
			continue
		var line := _line_of(String(p.name))
		_check(line.contains("条件：") and line.contains("收益：") and line.contains("上限："),
			"%s 面板行含三要素（%s）" % [id, line])
	# 战斗内抽屉与间歇期全屏消费同一份 rows：渲染文本必须一致。
	var battle_lines: Array[String] = []
	_panel.open(rows, [], true)
	battle_lines.assign(_panel.rendered_texts)
	var full_lines: Array[String] = []
	_panel.open(rows, [], false)
	full_lines.assign(_panel.rendered_texts)
	_check(battle_lines == full_lines, "A3 战斗内/间歇期面板行文本同源（%d 行）" % full_lines.size())
	_panel.close()


# ---------------------------------------------------------------- B2

func _test_reverse_ratio() -> void:
	var u05 = _patterns.get("U05", null)
	if u05 == null:
		_check(false, "B2 U05 缺失，无法做数值反例")
		return
	var orig: float = float(u05.effect_params["damage_ratio"])
	u05.effect_params["damage_ratio"] = 0.8   # 临时改：0.5 → 0.8
	var eff8 := String(_row(_rows(), "U05").get("effect_text", ""))
	_check(eff8.contains("伤害 +80%"),
		"B2 反向：damage_ratio 0.5→0.8 时显示 +80%%（实测 %s）" % eff8)
	u05.effect_params["damage_ratio"] = orig   # 还原
	var eff5 := String(_row(_rows(), "U05").get("effect_text", ""))
	_check(eff5.contains("伤害 +50%") and not eff5.contains("+80%"),
		"B2 还原：回到 +50%%（实测 %s）" % eff5)


# ---------------------------------------------------------------- B3

func _test_reverse_unknown_field() -> void:
	var u02 = _patterns.get("U02", null)
	if u02 == null:
		_check(false, "B3 U02 缺失，无法做未知字段反例")
		return
	u02.effect_params["crit_ratio"] = 0.1   # 临时塞未登记字段
	var rows := _rows()
	var eff := String(_row(rows, "U02").get("effect_text", ""))
	_check(eff.contains("未知收益字段：crit_ratio"),
		"B3 反向：未登记字段在行内可见（实测 %s）" % eff)
	_check(not _unknown_fields(rows).is_empty(),
		"B3 守卫会因未知字段变红（实测 %s）" % str(_unknown_fields(rows)))
	u02.effect_params.erase("crit_ratio")   # 还原
	_check(_unknown_fields(_rows()).is_empty(),
		"B3 还原：未知字段清零（实测 %s）" % str(_unknown_fields(_rows())))


# ---------------------------------------------------------------- B4

func _test_reverse_missing_cap() -> void:
	var rows := _rows()
	var good := _row(rows, "U03")
	_check(not good.is_empty() and _missing_elements(good).is_empty(),
		"B4 正例：完整 U03 行三要素齐全")
	var broken := good.duplicate(true)
	broken["cap_text"] = ""
	var miss := _missing_elements(broken)
	_check(miss.has("cap"), "B4 反向：去掉上限后守卫报缺 cap（实测 %s）" % str(miss))
	# 实测产品侧：上限字段确实来自 catalog，删掉就只是空串，不会回退成其它文案。
	var broken2 := good.duplicate(true)
	broken2.erase("cap_text")
	_check(_missing_elements(broken2).has("cap"),
		"B4 反向：缺 cap_text 键同样报缺（实测 %s）" % str(_missing_elements(broken2)))


# ---------------------------------------------------------------- B5

func _test_non_anomaly_regression() -> void:
	var rows := _rows()
	var offenders: Array[String] = []
	for r in rows:
		if U_IDS.has(String(r.get("id", ""))):
			continue
		if String(r.get("effect_text", "")) != "" or String(r.get("cap_text", "")) != "":
			offenders.append(String(r.get("id", "")))
	_check(offenders.is_empty(),
		"B5 W/T/G 行不带收益/上限字段（越界 %s）" % str(offenders))
	_panel.open(rows)
	var cap_lines := 0
	for t in _panel.rendered_texts:
		if String(t).contains("上限："):
			cap_lines += 1
	_check(cap_lines == U_IDS.size(),
		"B5 面板只有 %d 条 U 行显示上限（实测 %d）" % [U_IDS.size(), cap_lines])
	_panel.close()
