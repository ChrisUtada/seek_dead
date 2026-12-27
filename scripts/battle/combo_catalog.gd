class_name ComboCatalog
extends RefCounted

# T3-3 C 轮前置（2026-11-25）：组合目录的只读数据契约。
#
# 全 static、无状态。唯一入口 build_rows() 产出固定字段的 Dictionary 数组，
# 供 C 轮面板消费；面板不得直接读 acc。
# 铁律：不读写 enemy_hp / enemy_status / 随机流 / RNG；不调用任何会改状态的方法。
# G01/G02/G03 是 pattern_matcher.gd 的脚本常量，这里合成三行只读展示行，不迁资源。

const MATCHER = preload("res://scripts/battle/pattern_matcher.gd")

# G 系合成行（非资源牌谱，仅展示用；字段与资源行同构）
const G_ROWS := [
	{"id": "G01", "name": "同源刻", "desc": "三张同族同来源（非资源牌谱）"},
	{"id": "G02", "name": "同族刻", "desc": "三张同族，来源不限（非资源牌谱）"},
	{"id": "G03", "name": "清一色", "desc": "三张同元素：连线伤害 ×1.15（共鸣增伤）＋本回合已有状态 +1"},
]


# group 映射（按 StepA §D 裁决）：
# base=G 系合成行；main=weapon_attack；aux=skill / skill_support；
# signature=signature；universal=其余。
static func _group_of(pattern) -> String:
	var track: String = String(pattern.track)
	match track:
		"weapon_attack": return "main"
		"skill", "skill_support": return "aux"   # 实际资源用 skill_support（T01–T03）
		"signature": return "signature"
		_: return "universal"


# 从 last_acc 只读取「当前命中」：装备位、技能位、通用位。
static func _matched_ids(last_acc: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var w: String = String(last_acc.get("pattern_weapon", ""))
	var s: String = String(last_acc.get("pattern_skill", ""))
	if w != "":
		out.append(w)
	if s != "" and s != w:
		out.append(s)
	var sig: String = String(last_acc.get("pattern_signature", ""))
	if sig != "" and not out.has(sig):
		out.append(sig)
	for u in (last_acc.get("patterns_universal", []) as Array):
		if u == null:
			continue
		var uid: String = String(u.id) if u is Resource else String(u.get("id", ""))
		if uid != "" and not out.has(uid):
			out.append(uid)
	# G 系命中来自 acc["pattern_match"]["patterns"]（matcher 的 {id,name} 列表）。
	# pattern_match 可能为空字典或缺 patterns 键，必须安全跳过。
	var pm = last_acc.get("pattern_match", null)
	if pm is Dictionary:
		var pats = (pm as Dictionary).get("patterns", [])
		if pats is Array:
			for p in (pats as Array):
				if not (p is Dictionary):
					continue
				var pid: String = String((p as Dictionary).get("id", ""))
				if pid != "" and not out.has(pid):
					out.append(pid)
	return out


# condition_text：复用 PatternMatcher.describe_condition()，多条件用「 + 」拼接。
# matcher 未覆盖 symbol_category，这里只在目录层补一句可读描述，不改 matcher。
static func _condition_text(pattern) -> String:
	# 2026-11-28：卡面短版优先。card_desc 是纯展示字段，不参与 match_rule 判定；
	# W07 用它把自动生成的英文类别折叠（blade×1 + flame×2）换成玩家可读的中文条件。
	var raw_card_desc = pattern.get("card_desc")
	var card_desc: String = "" if raw_card_desc == null else String(raw_card_desc)
	if card_desc != "":
		return card_desc
	var rule: Dictionary = pattern.match_rule
	var conds: Array = rule.get("all", []) as Array
	var parts: Array[String] = []
	for c in conds:
		if not (c is Dictionary):
			continue
		var text: String = MATCHER.describe_condition(c as Dictionary)
		var cat: String = String((c as Dictionary).get("symbol_category", ""))
		if cat != "":
			# 仅两处类别中文化（2026-11-29）：flame/blade；其余类别保持原文，不做通用本地化。
			match cat:
				"flame": parts.append("火焰")
				"blade": parts.append("刀刃")
				_: parts.append(cat)
		elif text != "":
			parts.append(text)
	# 相邻相同描述折叠为「描述×N」；没有重复时保留原描述（W01 三条不同描述用 " + " 拼接）。
	var has_dup := false
	for i in range(1, parts.size()):
		if parts[i] == parts[i - 1]:
			has_dup = true
			break
	if not has_dup:
		return _with_same_symbol_suffix(" + ".join(parts), rule)
	var folded: Array[String] = []
	for text in parts:
		if not folded.is_empty() and folded[folded.size() - 1].begins_with(text + "×"):
			var prev: String = folded[folded.size() - 1]
			var n: int = int(prev.substr(text.length() + 1))
			folded[folded.size() - 1] = "%s×%d" % [text, n + 1]
		else:
			folded.append(text + "×1")
	return _with_same_symbol_suffix(" + ".join(folded), rule)


# 规则级同符号约束的目录文案：W03 显示为
# 「毒伤×3（至少两张同符号，且来自两把不同武器）」。
# 只在 match_rule 显式声明 same_symbol_min 时追加；G01/G02 等不声明，不受影响。
static func _with_same_symbol_suffix(text: String, rule: Dictionary) -> String:
	var need := int(rule.get("same_symbol_min", 0))
	if need <= 0:
		return text
	# 同符号牌谱都是伤害牌，压缩「X系伤害」为「X伤」，避免文案过长。
	var base: String = text.replace("系伤害", "伤")
	var n := "两张" if need == 2 else "%d张" % need
	var suffix := "（至少%s同符号" % n
	if bool(rule.get("same_symbol_cross_source", false)):
		suffix += "，且来自两把不同武器"
	suffix += "）"
	return base + suffix


# contribution_text：只从 acc["lines"] 里按牌谱名匹配，取不到留空。
static func _contribution_text(pattern, last_acc: Dictionary) -> String:
	var name: String = String(pattern.name)
	if name == "":
		return ""
	for line in (last_acc.get("lines", []) as Array):
		if String(line).contains(name):
			return String(line)
	return ""


# G3（2026-12-03）：U 行收益文本的「字段名 → 中文单位」映射。
# 数值一律从 PatternData.effect_params 读出，UI 不硬编码任何数字。
# 未登记字段不得静默忽略：输出「未知收益字段：<key>」，并让 g3_u_effect_test 变红。
const EFFECT_FIELD_SPECS := {
	"bonus_ratio": {"label": "金币", "percent": true},
	"pierce_ratio": {"label": "穿透", "percent": true},
	"shield_flat": {"label": "护盾", "percent": false},
	"gold_flat": {"label": "金币", "percent": false},
	"damage_ratio": {"label": "伤害", "percent": true},
}

# 异常轨次数上限：资源没有 per-pattern 上限字段，统一为全局规则（§T3-0「每 SPIN 最多一次」）。
# 文案集中在此常量，UI 不得另写字面量。
const ANOMALY_CAP_TEXT := "每 SPIN 最多 1 次"


# U 行收益文本：「收益：金币 +20%、穿透 +10%」。非异常轨返回空串（W/T/G 行不显示收益）。
static func effect_text(pattern) -> String:
	if pattern == null or String(pattern.track) != "anomaly":
		return ""
	var params = pattern.get("effect_params")
	var parts: Array[String] = []
	if params is Dictionary:
		for key in (params as Dictionary):
			var k := String(key)
			var spec = EFFECT_FIELD_SPECS.get(k, null)
			if spec == null:
				parts.append("未知收益字段：%s" % k)
				continue
			parts.append("%s +%s" % [
				String(spec["label"]),
				_effect_value((params as Dictionary)[key], bool(spec["percent"]))])
	if parts.is_empty():
		return "收益：无"
	return "收益：" + "、".join(parts)


static func _effect_value(raw, percent: bool) -> String:
	if percent:
		return "%d%%" % int(roundf(float(raw) * 100.0))
	return "%d" % int(roundf(float(raw)))


# U 行次数上限文本。cap 只属于异常轨；W/T/G 行返回空串（B5 回归）。
static func cap_text(pattern) -> String:
	if pattern == null or String(pattern.track) != "anomaly":
		return ""
	return "上限：" + ANOMALY_CAP_TEXT


static func build_rows(pattern_system, loadout_paths: Array, tag_of: Callable,
		last_acc: Dictionary) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var matched: Array[String] = _matched_ids(last_acc)

	# 资源牌谱行：unlocked 直接复用 PatternData.unlocked()，不另写判定。
	# T3 阶段 1：归档牌谱资源保留，但目录不展示（SIG_W01_EMBER 等）。
	# 2026-12-03：retired 轨（S02 冰火二重 / SIG_W01_EMBER）同样只保留资源，
	# 不再作为任何可用牌谱/签名展示。
	for p in (pattern_system.all_patterns() as Array):
		if p == null or bool(p.get("archived")) or String(p.track) == "retired":
			continue
		var id: String = String(p.id)
		var unlocked: bool = bool(p.unlocked(loadout_paths, tag_of))
		rows.append({
			"id": id,
			"name": String(p.name),
			"desc": String(p.desc),
			"track": String(p.track),
			"group": _group_of(p),
			"priority": int(p.priority),
			"unlocked": unlocked,
			"matched_now": matched.has(id),
			"condition_text": _condition_text(p),
			"contribution_text": _contribution_text(p, last_acc),
			"effect_text": effect_text(p),
			"cap_text": cap_text(p),
		})

	# G 系三行（合成、非资源、恒定 unlocked，matched_now 读 acc["pattern_match"]）
	for g in G_ROWS:
		var gid: String = String(g["id"])
		var gname: String = String(g["name"])
		var gline: String = ""
		for line in (last_acc.get("lines", []) as Array):
			if String(line).contains(gname):
				gline = String(line)
				break
		rows.append({
			"id": gid,
			"name": gname,
			"desc": String(g["desc"]),
			"track": "synthetic",
			"group": "base",
			"priority": 0,
			"unlocked": true,
			"matched_now": matched.has(gid),
			"condition_text": "%s（非资源牌谱）" % String(g["desc"]),
			"contribution_text": gline,
		})
	return rows


# 体验单（2026-12-09）：ESC 菜单组合图鉴的分页口径（W/T/G/U）。
# 数据仍来自 build_rows()；这里只做「轨 → 页」归类，不重写筛/排/文案。
# 签名轨（SIG_W*）是武器签名，并入 W 页；G 系合成行单列 G 页。
const CODEX_PAGES: Array = ["W", "T", "G", "U"]
const CODEX_PAGE_TITLES := {
	"W": "W 武器",
	"T": "T 技能",
	"G": "G 构筑",
	"U": "U 异常",
}


static func codex_page_of(track: String) -> String:
	match track:
		"weapon_attack", "signature": return "W"
		"skill", "skill_support": return "T"
		"anomaly": return "U"
		_: return "G"


static func group_codex(rows: Array[Dictionary]) -> Dictionary:
	var out := {"W": [], "T": [], "G": [], "U": []}
	for r in rows:
		var page := codex_page_of(String(r.get("track", "")))
		(out[page] as Array).append(r)
	return out


# 2026-12-03 用户裁定：删除第三格预览。牌谱信息只走「停轮后横幅（自动）」与
# 「整本组合面板（点击才开、默认关闭）」两个出口；不得在停轮前跑 solve_rule
# 出候选表。原 preview_third_slot 已整体删除，不保留空壳。


# 状态键 → 展示名（与工单示例一致；未收录的键回退原文）。
const STATUS_LABELS := {
	"burn": "燃烧",
	"frost": "霜冻",
	"poison": "中毒",
	"holy_burn": "圣灼",
	"shadow_blight": "蚀影",
}


# T3-3 C 轮第 3 步（2026-11-26）：本轮来源分解（只读）。
# 消费 evaluate() 的只读快照 last_acc，不改任何字段。
# 键形态实测：source_dmg / source_heal / source_shield 的 key = 武器 id / "skill:<技能名>"
# / 无来源时的符号资源路径；value 为 float。
static func build_sources(last_acc: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if last_acc.is_empty():
		return out
	_append_source_rows(out, last_acc.get("source_dmg", {}), "damage", "点")
	_append_source_rows(out, last_acc.get("source_heal", {}), "heal", "点")
	_append_source_rows(out, last_acc.get("source_shield", {}), "shield", "点")

	# 牌谱追加的状态层（pattern_status），如 {"burn": 1} → 燃烧 +1 层。
	var pst = last_acc.get("pattern_status", {})
	if pst is Dictionary:
		for key in (pst as Dictionary):
			var n := int((pst as Dictionary)[key])
			if n <= 0:
				continue
			var sk := String(key)
			out.append({
				"kind": "status",
				"label": String(STATUS_LABELS.get(sk, sk)),
				"value": n,
				"unit": "层",
			})

	# 牌谱行：优先 pending_banners（形如 "<icon> <id> <名字>"），无 banner 时回退 lines。
	var seen: Array[String] = []
	for b in (last_acc.get("pending_banners", []) as Array):
		if not (b is Dictionary):
			continue
		var nm := _banner_pattern_name(String((b as Dictionary).get("text", "")))
		if nm != "" and not seen.has(nm):
			seen.append(nm)
			out.append({"kind": "pattern", "label": nm, "value": 1, "unit": "条"})
	if seen.is_empty():
		for line in (last_acc.get("lines", []) as Array):
			var nm2 := _line_pattern_name(String(line))
			if nm2 != "" and not seen.has(nm2):
				seen.append(nm2)
				out.append({"kind": "pattern", "label": nm2, "value": 1, "unit": "条"})
	return out


static func _append_source_rows(out: Array[Dictionary], by_source, kind: String, unit: String) -> void:
	if not (by_source is Dictionary):
		return
	for key in (by_source as Dictionary):
		var value := int(roundf(float((by_source as Dictionary)[key])))
		if value == 0:
			continue   # B5：不产生 "0 伤害" 这类噪声行
		out.append({
			"kind": kind,
			"label": _source_label(String(key)),
			"value": value,
			"unit": unit,
		})


# source_id 原文（"iron_sword" / "skill:iron_wall"）或资源路径 → 短标签。
static func _source_label(key: String) -> String:
	if key.begins_with("skill:"):
		return key.substr("skill:".length())
	var base := key.get_file().get_basename()
	return base if base != "" else key


# banner 形如 "<icon> <id> <name>[·signature][｜symbol·symbol·symbol]" → 取牌谱名。
# 2026-12-03：横幅尾缀加「｜三格符号」；名字在 "·"（签名）或 "｜"（符号尾缀）处截断。
static func _banner_pattern_name(text: String) -> String:
	var parts := text.strip_edges().split(" ", false)
	if parts.size() < 3:
		return ""
	var nm := String(parts[2]).strip_edges()
	var cut := nm.find("·")
	var bar := nm.find("｜")
	if cut < 0 or (bar >= 0 and bar < cut):
		cut = bar
	if cut >= 0:
		nm = nm.substr(0, cut)
	return nm


# lines 回退：只认「牌谱「name」」行，避免把伤害分解行误当牌谱。
static func _line_pattern_name(text: String) -> String:
	var t := text.strip_edges()
	if not t.contains("牌谱"):
		return ""
	var open := t.find("「")
	var close := t.find("」", open + 1)
	if open >= 0 and close > open:
		return t.substr(open + 1, close - open - 1)
	return ""


