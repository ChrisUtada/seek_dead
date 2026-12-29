extends RefCounted

# 整备页 Phase 2：只读目录 / 筛选排序 / 四类真实详情文案生成器。
#
# 铁律：纯只读、零 RNG、不写 controller 或 meta；所有数值与文案直接读真实资源与
# 运行时状态（controller.weapon_power / weapon_hit / _forge_styles / ComboCatalog 同源）。
# 通过 preload 引入，不注册 class_name（避免全局类缓存刷新问题）。

const WA_PASSIVE = preload("res://scripts/systems/weapon_awakening.gd")
const ELEMENTS := ["fire", "ice", "poison", "light", "dark", "none"]
const ELEMENT_LABELS := {
	"fire": "火", "ice": "冰", "poison": "毒",
	"light": "光", "dark": "暗", "none": "无",
}
const RARITY_ORDER := {"relic": 0, "epic": 1, "rare": 2, "uncommon": 3, "common": 4}
const ARCHETYPE_LABELS := {0: "LIGHT", 1: "MEDIUM", 2: "HEAVY", 3: "MAGIC"}
const SKILL_ROLE_LABELS := {
	"damage": "攻击", "defense": "防护", "recovery": "恢复",
	"control": "控制", "utility": "辅助",
}
const STATUS_LABELS := {
	"burn": "灼烧", "frost": "霜冻", "poison": "中毒",
	"holy_burn": "圣灼", "shadow_blight": "蚀影",
}
const CHARM_TIMING := {
	"room_shield": "开房", "first_hit": "首击",
	"shield": "每回合", "heal": "每回合", "dot_reduce": "每回合",
	"dot_amp": "每回合", "thorns": "常驻",
	"damage_bonus": "常驻", "damage_mult": "常驻",
	"interference_resist": "常驻", "armor_pierce": "常驻",
	"element_boost": "常驻", "status_boost": "常驻",
	"free_reroll": "常驻", "charm_trigger": "触发",
}
const EFFECT_LABELS := {
	"damage_bonus": "伤害符号 +%d",
	"room_shield": "开局护盾 +%d",
	"interference_resist": "抗扰 +%d",
	"shield": "每回合护盾 +%d",
	"heal": "每回合回血 +%d",
	"damage_mult": "所有伤害 ×%s",
	"armor_pierce": "破甲穿透 %d%%",
	"element_boost": "元素优势 +%s",
	"status_boost": "状态伤害 ×%s",
	"dot_reduce": "挂毒量 -%d/回合",
	"thorns": "荆棘反弹 %d%%",
	"dot_amp": "挂状态层数 +%d",
	"free_reroll": "免费刷新 +%d",
	"first_hit": "首击伤害 ×%s",
}
const DOWNSIDE_LABELS := {
	"damage_bonus": "伤害符号 -%d",
	"damage_mult": "所有伤害 ×%s",
	"shield": "每回合护盾 -%d",
	"heal": "每回合回血 -%d",
	"room_shield": "开局护盾 -%d",
	"interference_resist": "抗扰 -%d",
	"armor_pierce": "破甲穿透 -%d%%",
	"element_boost": "元素优势 -%s",
	"status_boost": "状态加成 -%s",
	"dot_reduce": "受挂毒量减少 -%d/回合",
	"thorns": "荆棘反弹 -%s",
	"dot_amp": "挂状态层数 -%d",
	"free_reroll": "免费刷新 -%d",
	"first_hit": "首击倍率 -%s",
}

static var _patterns_cache: Array = []
# P0-2：只读资源缓存，避免同帧筛选/排序/详情对同一路径重复 load()
static var _res_cache: Dictionary = {}


static func res_at(path: String) -> Resource:
	if path == "":
		return null
	if _res_cache.has(path):
		return _res_cache[path]
	var r: Resource = load(path)
	if r != null:
		_res_cache[path] = r
	return r


# §5 预留的只读锁态契约：本单默认全解锁，下一单由 UnlockSystem 提供真实查询。
static func default_lock() -> Dictionary:
	return {
		"unlocked": true,
		"loadout_allowed": true,
		"clue": "",
		"progress": "",
		"can_direct": false,
	}


# 筛选条选项。收藏少 / 维度单一时返回空数组（自动精简隐藏筛选条）。
static func filter_options(cat: String, owned: Array) -> Array[Dictionary]:
	if owned.size() <= 4:
		return []
	var out: Array[Dictionary] = []
	match cat:
		"weapon":
			var present := {}
			for p in owned:
				var w: WeaponData = res_at(String(p)) as WeaponData
				if w != null:
					present[String(w.element)] = true
			var elems: Array[String] = []
			for e in ELEMENTS:
				if present.has(e):
					elems.append(e)
			if elems.size() <= 1:
				return []
			out.append({"id": "all", "label": "全部"})
			for e in elems:
				out.append({"id": e, "label": String(ELEMENT_LABELS.get(e, e))})
		"passive":
			var has_pure := false
			var has_curse := false
			for p in owned:
				var it: ItemData = res_at(String(p)) as ItemData
				if it == null:
					continue
				if it.downside_effect != "":
					has_curse = true
				else:
					has_pure = true
			if not (has_pure and has_curse):
				return []
			out.append({"id": "all", "label": "全部"})
			out.append({"id": "pure", "label": "纯增益"})
			out.append({"id": "curse", "label": "诅咒"})
	return out


static func pass_filter(cat: String, path: String, filter_id: String) -> bool:
	if filter_id == "" or filter_id == "all":
		return true
	var res: Resource = res_at(path)
	if res == null:
		return false
	match cat:
		"weapon":
			if res is WeaponData:
				return String((res as WeaponData).element) == filter_id
		"passive":
			if res is ItemData:
				var is_curse: bool = (res as ItemData).downside_effect != ""
				return (filter_id == "curse" and is_curse) or (filter_id == "pure" and not is_curse)
	return true


# P0-2 稳定排序：已带 → 已解锁可携带 → 已解锁仅局内 → 未解锁锁态 → 稀有度 → 路径字典序。
# lock_lookup 预建 rank_cache（每路径只查一次锁态），比较器内零重复计算、零 RNG。
static func sort_paths(cat: String, paths: Array, sel: Array, lock_lookup: Callable = Callable()) -> Array:
	var out := paths.duplicate()
	var rank_cache := {}
	for p in out:
		var s := String(p)
		var res: Resource = res_at(s)
		var r: int = 4
		if res != null and res.get("rarity") != null:
			r = int(RARITY_ORDER.get(String(res.rarity), 4))
		var sel_idx: int = sel.find(s)
		if cat == "weapon" and sel_idx == 1:
			sel_idx = 0
		var group := 0 if sel.has(s) else 1
		if lock_lookup.is_valid() and not sel.has(s):
			var lk: Dictionary = lock_lookup.call(cat, s)
			var u := bool(lk.get("unlocked", true))
			var la := bool(lk.get("loadout_allowed", true))
			if u and la:
				group = 1
			elif u:
				group = 2
			else:
				group = 3
		rank_cache[s] = {
			"group": group,
			"sel_pos": sel_idx if sel_idx >= 0 else 99,
			"rarity": r,
			"path": s,
		}
	out.sort_custom(func(a, b):
		var ka: Dictionary = rank_cache[String(a)]
		var kb: Dictionary = rank_cache[String(b)]
		if ka["group"] != kb["group"]:
			return int(ka["group"]) < int(kb["group"])
		if ka["group"] == 0 and ka["sel_pos"] != kb["sel_pos"]:
			return int(ka["sel_pos"]) < int(kb["sel_pos"])
		if ka["rarity"] != kb["rarity"]:
			return int(ka["rarity"]) < int(kb["rarity"])
		return String(ka["path"]) < String(kb["path"])
	)
	return out


static func status_badge(cat: String, path: String, sel: Array, lock: Dictionary) -> String:
	if not bool(lock.get("unlocked", true)):
		return "🔒局内池"
	if not bool(lock.get("loadout_allowed", true)):
		return "局内获取"
	if cat == "weapon":
		var i: int = sel.find(path)
		if i == 0:
			return "主手"
		if i == 1:
			return "副手"
	elif sel.has(path):
		return "已带"
	return ""


static func res_name(cat: String, res: Resource, path: String) -> String:
	var nm := ""
	if res is WeaponData:
		nm = (res as WeaponData).weapon_name
	elif res is SkillData:
		nm = (res as SkillData).buff_name
	elif res is ItemData:
		nm = (res as ItemData).item_name
	if nm == "":
		nm = String(path).get_file().get_basename()
	return nm


static func short_desc(s: String, max_chars: int = 34) -> String:
	var dash: int = s.find("——")
	if dash >= 6:
		s = s.left(dash)
	if s.length() <= max_chars:
		return s
	var cut: String = s.left(max_chars)
	for sep in ["。", "；", "！", "？"]:
		var p: int = cut.rfind(sep)
		if p >= 6:
			return cut.left(p + 1)
	return cut + "…"


static func effect_text(effect: String, value: int, mult: float) -> String:
	if effect == "" or effect == "charm_trigger":
		return ""   # Sprint 1A：钩子型护符由详情面板回落显示中文 description，不显示英文 effect id
	var fmt: String = String(EFFECT_LABELS.get(effect, ""))
	if fmt == "":
		return effect
	if fmt.contains("%s"):
		return fmt % ElementCounter.fmt_mult(mult)
	return fmt % value


static func downside_text(it: ItemData) -> String:
	var eff: String = it.downside_effect
	if eff == "":
		return ""
	var fmt: String = String(DOWNSIDE_LABELS.get(eff, eff))
	if fmt.contains("%s"):
		return fmt % ElementCounter.fmt_mult(it.downside_mult)
	return fmt % it.downside_value


static func charm_timing(effect: String) -> String:
	return String(CHARM_TIMING.get(effect, "常驻"))


# 只从真实资源扫 pattern：签名组合 key_paths / unlock_paths 指向该武器，
# 或技能组合的 skill_role 与之匹配。目录扫描用 ResourceLoader.list_directory（PCK 安全）。
static func related_patterns(cat: String, res: Resource, path: String) -> Array:
	if _patterns_cache.is_empty():
		var dirs := ResourceLoader.list_directory("res://resources/patterns")
		for f in dirs:
			if not String(f).ends_with(".tres"):
				continue
			var p: Resource = load("res://resources/patterns/" + String(f))
			if p is PatternData:
				_patterns_cache.append(p)
	var out: Array = []
	for p in _patterns_cache:
		var pd: PatternData = p as PatternData
		if pd == null:
			continue
		if cat == "weapon" and String(pd.track) == "signature":
			if pd.key_paths.has(path) or pd.unlock_paths.has(path):
				out.append(pd)
		elif cat == "skill" and String(pd.track) == "skill_support":
			var rule: Dictionary = pd.match_rule
			for c in (rule.get("all", []) as Array):
				if c is Dictionary and String((c as Dictionary).get("skill_role", "")) != "":
					var role := String((res as SkillData).role)
					if String((c as Dictionary).get("skill_role", "")) == role:
						out.append(pd)
					break
	return out


# 右栏真实详情行。每项 {"kind": title|text|gold|muted|good|bad, "text": String}
# good / bad 会渲染为独立带色框，满足护符正面收益与负面代价强制分栏。
static func detail_lines(cat: String, path: String, ctrl, lock: Dictionary) -> Array[Dictionary]:
	var lines: Array[Dictionary] = []
	var res: Resource = res_at(path)
	if res == null:
		return lines
	var name: String = res_name(cat, res, path)
	var rarity := "common"
	if res.get("rarity") != null and String(res.get("rarity")) != "":
		rarity = String(res.get("rarity"))
	var qname: String = LootSourceTable.quality_label(rarity)
	var qcol: Color = Palette.quality_color(rarity)
	lines.append({"kind": "title", "text": name})
	if cat == "weapon" and res is WeaponData:
		# P1-3：武器头部第 2 行合并稀有度 · 元素 · 原型 · 近/远程（共 2 行头部）
		var w0 := res as WeaponData
		var arch0: String = String(ARCHETYPE_LABELS.get(int(w0.archetype), "MEDIUM"))
		var rng0 := "近战" if w0.weapon_type == WeaponData.WeaponType.MELEE else "远程"
		lines.append({"kind": "rarity", "text": "%s · %s · %s · %s" % [
			qname, ElementCounter.label(w0.element), arch0, rng0], "color": qcol})
	else:
		lines.append({"kind": "rarity", "text": qname, "color": qcol})

	# §5 锁态分支：未解锁给条件线索与进度；已解锁仅局内武器单独说明（不可整备开局携带）。
	if not bool(lock.get("unlocked", true)):
		lines.append({"kind": "bad", "text": "🔒 未解锁 · 仅局内掉落池"})
		var clue: String = String(lock.get("clue", ""))
		if clue != "":
			lines.append({"kind": "text", "text": clue})
		var prog: String = String(lock.get("progress", ""))
		if prog != "":
			lines.append({"kind": "muted", "text": "进度：" + prog})
		if bool(lock.get("can_direct", false)):
			lines.append({"kind": "muted", "text": "定向解封：下一单接入生涯余额"})
		return lines
	if not bool(lock.get("loadout_allowed", true)):
		lines.append({"kind": "bad", "text": "已解锁 · 局内获取"})
		lines.append({"kind": "muted", "text": "Rare / Epic 武器不可整备开局携带，可在局内掉落、商店与奖励中获取。"})

	match cat:
		"weapon":
			_lines_weapon(lines, path, res as WeaponData, ctrl)
		"passive":
			_lines_passive(lines, res as ItemData)
		"skill":
			_lines_skill(lines, path, res as SkillData)
		"active":
			_lines_active(lines, res as ItemData)
	return lines


static func _lines_weapon(lines: Array[Dictionary], path: String, w: WeaponData, ctrl) -> void:
	if w == null:
		return
	var power: int = int(ctrl.weapon_power(path)) if ctrl != null else int(w.base_power)
	var hit: int = int(round((ctrl.weapon_hit(path) if ctrl != null else w.hit_rate) * 100.0))
	var forge_n: int = int(ctrl.mastery.forge_bonus(path)) if (ctrl != null and ctrl.mastery != null) else 0
	var atk_line := "基础攻击 %d" % power
	if forge_n > 0:
		atk_line += "（锋铸 +%d）" % forge_n
	lines.append({"kind": "gold", "text": atk_line + " · 命中 %d%%" % hit})
	# 实际存在的能力才列，不打一堆 0
	var crit_total: int = int((ctrl.BALANCE.crit_chance if ctrl != null else 0.05) * 100.0 + w.crit_chance * 100.0)
	var caps: Array[String] = ["暴击 %d%%" % crit_total, "三连 ×%s" % ElementCounter.fmt_mult(w.crit_mult)]
	if w.triple_pierce:
		caps.append("三连破甲")
	lines.append({"kind": "text", "text": " · ".join(caps)})
	var pline: String = WA_PASSIVE.passive_line_for(path)
	if pline != "":
		lines.append({"kind": "gold", "text": pline})
	# 转轮符号清单（按权重降序稳定排列）
	if not w.symbols.is_empty():
		var arr := w.symbols.duplicate()
		arr.sort_custom(func(a, b): return a.weight > b.weight)
		lines.append({"kind": "muted", "text": "转轮符号（自带）："})
		for sw in arr:
			if sw == null or sw.symbol == null:
				continue
			var s: SymbolData = sw.symbol
			lines.append({"kind": "text", "text": "  %s %s · %s · 权重%d · %s" % [
				s.label, s.name, ElementCounter.label(s.element), int(sw.weight), s.kind]})
	# 命中后概率状态（T3-1 迁移管道）
	if w.status_migrated and w.status_chance > 0.0:
		var stlabel: String = String(STATUS_LABELS.get(w.status_family, w.status_family))
		lines.append({"kind": "gold", "text": "命中后 %d%% 施加 %d 层%s（每把武器每 SPIN 至多一次）" % [
			int(round(w.status_chance * 100.0)), w.status_stacks, stlabel]})
	# 专属签名组合
	for pd in related_patterns("weapon", w, path):
		lines.append({"kind": "good", "text": "签名组合 · %s：%s" % [pd.name, short_desc(pd.desc, 40)]})


static func _lines_passive(lines: Array[Dictionary], it: ItemData) -> void:
	if it == null:
		return
	lines.append({"kind": "muted", "text": "生效时机：" + charm_timing(it.effect)})
	# 正面收益：准确数值独立框
	# P1-4：有结构化 effect_text 时不再复读 it.description；仅未知效果回退 short_desc
	# Sprint 1A：带 trigger_id 的钩子机制同时改显示完整中文描述（含双轨静态字段物品）
	var positive := short_desc(it.description, 60) if String(it.trigger_id) != "" else effect_text(it.effect, it.value, it.mult_value)
	if positive == "":
		positive = short_desc(it.description, 42)
	lines.append({"kind": "good", "text": "正面收益：" + positive})
	# 负面代价：强制单独红框，绝不与正面混行
	if it.downside_effect != "":
		lines.append({"kind": "bad", "text": "负面代价：" + downside_text(it)})
	else:
		lines.append({"kind": "muted", "text": "无负面代价"})


static func _lines_skill(lines: Array[Dictionary], path: String, sd: SkillData) -> void:
	if sd == null:
		return
	var role: String = String(SKILL_ROLE_LABELS.get(sd.role, sd.role))
	if role != "":
		lines.append({"kind": "text", "text": "作用定位：" + role})
	if sd.description != "":
		lines.append({"kind": "text", "text": short_desc(sd.description, 46)})
	if sd.symbol != null:
		var s: SymbolData = sd.symbol
		lines.append({"kind": "gold", "text": "%s %s · 权重%d · %s · 攻%d · 命中%d%%" % [
			s.label, s.name, int(sd.weight), ElementCounter.label(s.element),
			int(sd.base_power), int(round(sd.hit_rate * 100.0))]})
		if s.buff_effect != "":
			lines.append({"kind": "text", "text": "落线：%s %s（%d 回合）" % [
				s.buff_effect, ElementCounter.fmt_mult(s.buff_value), s.buff_turns]})
	if sd.on_hit_text() != "":
		lines.append({"kind": "gold", "text": sd.on_hit_text()})
	for pd in related_patterns("skill", sd, path):
		lines.append({"kind": "good", "text": "指定技能组合 · %s：%s" % [pd.name, short_desc(pd.desc, 36)]})


static func _lines_active(lines: Array[Dictionary], it: ItemData) -> void:
	if it == null:
		return
	lines.append({"kind": "gold", "text": "每房可用 %d 次" % it.charges})
	if it.description != "":
		lines.append({"kind": "text", "text": short_desc(it.description, 46)})
	if it.element != "":
		lines.append({"kind": "muted", "text": "元素：" + ElementCounter.label(it.element)})
