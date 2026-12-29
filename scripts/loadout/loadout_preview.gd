extends RefCounted

# 整备页 Phase 3：构筑预览纯计算模块（转轮带构成 + 可触发组合）。
#
# 铁律：
# - 纯只读、零 RNG（绝不调 randi()/randf()/build_strips()）、不写 controller / meta / 资源字段。
# - 左栏带长按工单读取 ReelPreview.compose(...)；传入技能先按 ReelSystem._collect_skill_items
#   的同一口径剔除 archived 与 symbol.kind == "status"（已退役技能状态符号不再入池）。
# - 真实带长：build_strips 对不足 _STRIP_MIN_CELLS(30) 的带整份平铺，故实际带长 = unit_total × mult，
#   各符号/MISS/金币格数同步 × mult，与首房 reel_strips 一致（m1_reward_reach_test 同口径）。
# - 右栏组合元数据来自 ComboCatalog.build_rows；「可触发」对齐战斗结算 CombatSystem：
#     G     ：PATTERN_MATCHER.match 作用于 weapon_cards（同源/同族/同元素， elem != none）
#     W     ：p.unlocked(selected_loadout, tag_of) + solve_rule(weapon_cards, match_rule)
#     T     ：p.unlocked(selected_skills, tag_of) + 带内存在技能符号格 + solve_rule(all_cards, match_rule)
#     签名  ：key_paths 命中已装备/护符/遗物 + 基础 W 已解锁且可凑 + 自身 match_rule 可在 weapon_cards 凑出
#           （与 PatternSystem.find_signature + CombatSystem 调用链一致）
#   solve_rule 的回合开始 enemy_status_min 传入满足其下限的快照，使判定只检验「带子结构能否凑齐」，
#   不被开局敌人 0 层状态误伤；对应状态门槛仍写入条件文案。

const PATTERN_MATCHER = preload("res://scripts/battle/pattern_matcher.gd")

const GROUP_ORDER := ["G", "W", "T", "SIG"]
const GROUP_TITLES := {
	"G": "G 通用牌型", "W": "W 武器牌谱", "T": "T 技能术式", "SIG": "签名组合",
}
const STATUS_NAMES := {
	"burn": "燃烧", "frost": "霜冻", "poison": "中毒",
	"holy_burn": "圣灼", "shadow_blight": "蚀影",
}
# 带子色条里非武器符号格专用色
const MISS_BAR_COLOR := Color(0.36, 0.33, 0.40)
const TRASH_BAR_COLOR := Color(0.48, 0.32, 0.28)


# 实际进入转轮的技能列表（与 _collect_skill_items 逐条对齐）
static func belt_skills(ctrl) -> Array:
	var out: Array = []
	if ctrl == null:
		return out
	for p in ctrl.selected_skills:
		var sd: SkillData = load(String(p))
		if sd == null or sd.archived or sd.symbol == null:
			continue
		if String(sd.symbol.kind) == "status":
			continue
		out.append(String(p))
	return out


# 左栏：转轮带真实构成 + 30 格色条数据
static var _compose_cache := {}
static var _combo_cache := {}


static func _compose_sig(ctrl) -> String:
	var run_bonus: Dictionary = ctrl._reward_system.run_symbol_bonus if ctrl._reward_system != null else {}
	var tune: Dictionary = ctrl.mastery.tune_map() if ctrl.mastery != null else {}
	var styles: Dictionary = ctrl._forge_styles.preview_map() if ctrl._forge_styles != null else {}
	var trim: Dictionary = ctrl._trim.trimmed if (ctrl.get("_trim") != null and ctrl._trim.get("trimmed") != null) else {}
	return "%s#%s#%s#%s#%d#%s#%d#%s#%s#%s" % [
		",".join(ctrl.selected_loadout), ",".join(belt_skills(ctrl)), ",".join(ctrl.selected_charms),
		hash(run_bonus), int(ctrl.deprived_level), str(bool(ctrl.pending_chaos)), int(ctrl.boss_trash),
		hash(tune), hash(styles), hash(trim)]


static func compose_belt(ctrl) -> Dictionary:
	var ck := _compose_sig(ctrl)
	if _compose_cache.has(ck):
		return _compose_cache[ck]
	var res := _compose_belt_uncached(ctrl, ck)
	_compose_cache.clear()
	_compose_cache[ck] = res
	return res


static func _compose_belt_uncached(ctrl, ck: String = "") -> Dictionary:
	if ctrl == null:
		return {}
	var weapons: Array = ctrl.selected_loadout.duplicate()
	var skills: Array = belt_skills(ctrl)
	var charms: Array = ctrl.selected_charms.duplicate()
	var run_bonus: Dictionary = {}
	if ctrl._reward_system != null:
		run_bonus = ctrl._reward_system.run_symbol_bonus
	var tune: Dictionary = ctrl.mastery.tune_map() if ctrl.mastery != null else {}
	var styles: Dictionary = ctrl._forge_styles.preview_map() if ctrl._forge_styles != null else {}
	var trim: Dictionary = {}
	if ctrl.get("_trim") != null and ctrl._trim.get("trimmed") != null:
		trim = ctrl._trim.trimmed
	# 首房进带基准：不带房间精华注入；局内若已带 chaos/boss_trash 则如实计入
	var comp: Dictionary = ReelPreview.compose(
		weapons, skills, charms, [], run_bonus, int(ctrl.deprived_level),
		bool(ctrl.pending_chaos), int(ctrl.boss_trash), tune, styles, trim)

	var unit_total := int(comp["total_cells"])
	var min_cells := int(ReelSystem._STRIP_MIN_CELLS)
	var mult := 1
	if unit_total > 0:
		while unit_total * mult < min_cells:
			mult += 1
	var real_total := unit_total * mult
	var real_symbol := int(comp["symbol_cells"]) * mult
	var real_miss := int(comp["miss_cells"]) * mult
	var real_gold := int(comp["gold_cells"]) * mult
	var real_trash := int(comp.get("trash_cells", 0)) * mult
	# 综合命中 = 非 MISS 格占比（MISS 在停轮时为空转）
	var hit_pct := (float(real_total - real_miss) / float(real_total) * 100.0) if real_total > 0 else 0.0

	var rows_info: Array[Dictionary] = []
	var bar_cells: Array[Color] = []
	for r in (comp["rows"] as Array):
		if not (r is Dictionary):
			continue
		var d: Dictionary = r
		var elem := String(d.get("elem", "none"))
		var kind := String(d.get("kind", ""))
		var unit_c := int(d.get("cells", 0))
		var cells := unit_c * mult
		var pct := (float(cells) / float(real_total) * 100.0) if real_total > 0 else 0.0
		var col: Color = ElementCounter.color(elem)
		if kind == "gold":
			col = Palette.ACCENT_GOLD
		rows_info.append({
			"key": String(d.get("key", "")),
			"path": String(d.get("path", "")),
			"name": String(d.get("name", "")),
			"elem": elem,
			"elem_label": ElementCounter.label(elem),
			"kind": kind,
			"color": col,
			"unit_cells": unit_c,
			"cells": cells,
			"pct": pct,
			"sources": (d.get("items", []) as Array).duplicate(),
		})
		for _i in range(cells):
			bar_cells.append(col)

	# 非符号格追加在色条末尾（金币 → MISS → 废铁），明细行同步列出
	var specials: Array[Dictionary] = [
		{"name": "金币格", "kind": "gold", "color": Palette.ACCENT_GOLD,
			"unit_cells": int(comp["gold_cells"]), "cells": real_gold,
			"pct": (float(real_gold) / float(maxi(1, real_total)) * 100.0), "desc": "停轮落金币格获得金币"},
		{"name": "MISS（无效格）", "kind": "miss", "color": Palette.ENEMY,
			"unit_cells": int(comp["miss_cells"]), "cells": real_miss,
			"pct": (float(real_miss) / float(maxi(1, real_total)) * 100.0), "desc": "停轮空转，不结算符号"},
	]
	if real_trash > 0:
		specials.append({"name": "废铁格（敌方注入）", "kind": "trash", "color": TRASH_BAR_COLOR,
			"unit_cells": int(comp.get("trash_cells", 0)), "cells": real_trash,
			"pct": (float(real_trash) / float(maxi(1, real_total)) * 100.0), "desc": "乱权/侵蚀注入的无效牌"})
	for sp in specials:
		var spcol: Color = MISS_BAR_COLOR if String(sp["kind"]) == "miss" else (
			TRASH_BAR_COLOR if String(sp["kind"]) == "trash" else Palette.ACCENT_GOLD)
		for _i in range(int(sp["cells"])):
			bar_cells.append(spcol)

	var syn_names: Array[String] = []
	for s in (comp["synergies"] as Array):
		var sd: SynergyData = (s as Dictionary)["def"]
		if sd != null:
			syn_names.append(sd.name)

	return {
		"cache_key": ck,
		"comp": comp,
		"unit_total": unit_total,
		"mult": mult,
		"total_cells": real_total,
		"symbol_cells": real_symbol,
		"miss_cells": real_miss,
		"gold_cells": real_gold,
		"trash_cells": real_trash,
		"hit_pct": hit_pct,
		"rows_info": rows_info,
		"specials": specials,
		"bar_cells": bar_cells,
		"synergies_text": "、".join(syn_names),
		"belt_skill_paths": skills,
	}


# 右栏：可触发组合 + 1–2 条尚未形成结构提示。belt 可传入已算好的 compose_belt 结果避免重算。
static var _tag_cache := {}
static var _cat_cache_key := ""
static var _cat_cache_rows: Array[Dictionary] = []
static var _meta_cache_ps_id := 0
static var _meta_pd_by_id := {}
static var _meta_enemy_status_snap := {}


static func build_combo_preview(ctrl, belt: Dictionary = {}) -> Dictionary:
	var belt_data_in: Dictionary = belt if not belt.is_empty() else compose_belt(ctrl)
	var relics: Array = ctrl.run_relics if ctrl.get("run_relics") != null else []
	var ck := "%s#%s#%s#%s#%d" % [
		String(belt_data_in.get("cache_key", "")), ",".join(ctrl.selected_skills),
		",".join(ctrl.selected_charms), ",".join(relics), int(belt_data_in.get("mult", 1))]
	if _combo_cache.has(ck):
		return _combo_cache[ck]
	var res := _build_combo_preview_uncached(ctrl, belt_data_in)
	_combo_cache.clear()
	_combo_cache[ck] = res
	return res


static func _build_combo_preview_uncached(ctrl, belt: Dictionary = {}) -> Dictionary:
	var out := {
		"groups": {"G": [], "W": [], "T": [], "SIG": []},
		"counts": {"G": 0, "W": 0, "T": 0, "SIG": 0},
		"ready_total": 0,
		"missing_hints": [],
	}
	if ctrl == null or ctrl._pattern_system == null:
		return out
	var ps = ctrl._pattern_system
	var raw_tag_cb := Callable(ctrl, "_pattern_tag_of")
	var tag_cb := func(pth: String) -> Array:
		return _tags_for(pth, raw_tag_cb)
	var sel_w: Array = ctrl.selected_loadout.duplicate()
	var sel_s: Array = ctrl.selected_skills.duplicate()
	var all_equip: Array = sel_w.duplicate()
	all_equip.append_array(ctrl.selected_charms)
	if ctrl.get("run_relics") != null:
		all_equip.append_array(ctrl.run_relics)

	# 1) 真实 ComboCatalog 目录行（id/name/desc/condition_text 唯一来源）；仅随已装备武器集合变化
	var sorted_w: Array = sel_w.duplicate()
	sorted_w.sort()
	var cat_key := "%d|%s" % [ps.get_instance_id(), ",".join(sorted_w)]
	var cat_rows: Array[Dictionary]
	if cat_key == _cat_cache_key:
		cat_rows = _cat_cache_rows
	else:
		cat_rows = ComboCatalog.build_rows(ps, sel_w, tag_cb, {})
		_cat_cache_key = cat_key
		_cat_cache_rows = cat_rows
	if _meta_cache_ps_id != ps.get_instance_id():
		_meta_cache_ps_id = ps.get_instance_id()
		_meta_pd_by_id = {}
		_meta_enemy_status_snap = {}
		for p0 in (ps.all_patterns() as Array):
			if p0 == null:
				continue
			_meta_pd_by_id[String(p0.id)] = p0
			var es0: Dictionary = (p0.match_rule as Dictionary).get("enemy_status_min", {})
			for st0 in es0.keys():
				_meta_enemy_status_snap[String(st0)] = maxi(
					int(_meta_enemy_status_snap.get(String(st0), 0)), int(es0[st0]))
	var enemy_status_snap: Dictionary = _meta_enemy_status_snap

	# 2) 与 compose 同权重的来源格分配 → 去重来源桶（每桶带容量 cap=mini(real_cells,3)，纯函数）
	var belt_data: Dictionary = belt if not belt.is_empty() else compose_belt(ctrl)
	var syn_w := _syn_weights_from_comp(belt_data)
	var pool := _sample_belt_cards(ctrl, int(belt_data.get("mult", 1)), syn_w)
	var tag_map_w := _build_tag_map(sel_w, raw_tag_cb)
	var tag_map_s := _build_tag_map(sel_s, raw_tag_cb)
	var weapon_buckets: Array = pool["weapon_buckets"]
	var all_buckets: Array = pool["all_buckets"]

	# 3) G 系：真实 matcher 作用于 weapon_cards（G01/G02/G03 只依赖同 path/elem/src 计数，解析精确等价）
	var ready_g: Dictionary = {
		"G01": int(pool["max_src_sym_cells"]) >= 3,
		"G02": int(pool["max_fam_cells"]) >= 3,
		"G03": int(pool["max_elem_wcells"]) >= 3,
	}
	var g_effects := {
		"G01": "同源三连：连线伤害 × 该武器专精倍率",
		"G02": "同族三连：连线伤害 ×1.5",
		"G03": "三格同元素：共鸣增伤 ×1.15，本回合已有状态 +1",
	}

	var groups: Dictionary = out["groups"]
	var missing_candidates: Array[Dictionary] = []
	var pd_by_id: Dictionary = _meta_pd_by_id
	# 预缓存 W 基础牌谱解锁与牌型可满足结果（多个签名共享同一 base_pattern_id，避免重复求解）
	var w_unlock_cache := {}
	var w_form_cache := {}

	for r in cat_rows:
		var rid := String(r["id"])
		var track := String(r["track"])
		if track == "synthetic":
			var is_g_ready: bool = bool(ready_g.get(rid, false))
			if is_g_ready:
				(groups["G"] as Array).append(_combo_entry(
					rid, String(r["name"]), "G", _g_condition_text(rid), String(g_effects.get(rid, "")), 0))
			else:
				var miss_desc := "需三张同来源同族武器牌" if rid == "G01" else (
					"需三张同族同元素武器牌" if rid == "G02" else "需三张同非无元素武器牌")
				missing_candidates.append({"tier": 2, "priority": 0, "id": rid, "name": String(r["name"]),
					"reason": miss_desc})
			continue
		var p: PatternData = pd_by_id.get(rid, null)
		if p == null:
			continue
		var prio := int(p.priority)
		var cond_text := String(r["condition_text"])
		var es_min: Dictionary = (p.match_rule as Dictionary).get("enemy_status_min", {})
		for st in es_min.keys():
			var tag := "需敌方%s≥%d" % [String(STATUS_NAMES.get(String(st), String(st))), int(es_min[st])]
			if not cond_text.contains(tag):
				cond_text += "（%s）" % tag
		var eff_text := _effect_from_desc(String(p.desc))
		if eff_text == "":
			eff_text = String(r["effect_text"])

		match track:
			"weapon_attack":
				var w_unlocked: bool = _fast_unlocked(p, sel_w, tag_map_w)
				w_unlock_cache[rid] = w_unlocked
				var w_form: bool = w_unlocked and _can_solve_buckets(weapon_buckets, p.match_rule, enemy_status_snap)
				w_form_cache[rid] = w_form
				if w_form:
					(groups["W"] as Array).append(_combo_entry(rid, String(p.name), "W", cond_text, eff_text, prio))
				else:
					missing_candidates.append({"tier": 0 if w_unlocked else 3,
						"priority": prio, "id": rid, "name": String(p.name),
						"kind": "W", "p": p, "no_skill": false})
			"skill_support":
				var t_unlocked: bool = _fast_unlocked(p, sel_s, tag_map_s)
				var has_skill_cards: bool = int(pool["skill_card_kinds"]) > 0
				var t_form: bool = t_unlocked and has_skill_cards and _can_solve_buckets(
					all_buckets, p.match_rule, enemy_status_snap)
				if t_form:
					(groups["T"] as Array).append(_combo_entry(rid, String(p.name), "T", cond_text, eff_text, prio))
				else:
					missing_candidates.append({"tier": 0 if t_unlocked else 3,
						"priority": prio, "id": rid, "name": String(p.name),
						"kind": "T", "p": p, "no_skill": not has_skill_cards})
			"signature":
				var has_key: bool = (p.key_paths as Array).is_empty()
				for kp in p.key_paths:
					if all_equip.has(String(kp)):
						has_key = true
				# 短路：未带专属武器时不跑任何牌型回溯
				if has_key:
					var bid := String(p.base_pattern_id)
					var bp: PatternData = ps.get_pattern(bid)
					var base_unlocked: bool = bool(bp != null and not bool(bp.archived) and bool(_fast_unlocked(bp, sel_w, tag_map_w)))
					var base_ok: bool = false
					if base_unlocked:
						if w_form_cache.has(bid):
							base_ok = bool(w_form_cache[bid])
						else:
							base_ok = _can_solve_buckets(weapon_buckets, bp.match_rule, enemy_status_snap)
							w_form_cache[bid] = base_ok
							w_unlock_cache[bid] = true
					var sig_rule_ok: bool = base_ok and ((p.match_rule as Dictionary).is_empty() \
						or _can_solve_buckets(weapon_buckets, p.match_rule, enemy_status_snap))
					if base_ok and sig_rule_ok:
						(groups["SIG"] as Array).append(_combo_entry(rid, String(p.name), "签名", cond_text, eff_text, prio))
					else:
						missing_candidates.append({"tier": 1, "priority": prio, "id": rid, "name": String(p.name),
							"kind": "SIG", "p": p, "base_unlocked": base_unlocked, "base_ok": base_ok,
							"base_name": bp.name if bp != null else bid, "base_id": bid})
				else:
					missing_candidates.append({"tier": 4, "priority": prio, "id": rid, "name": String(p.name),
						"kind": "SIG_NOKEY", "key_paths": p.key_paths})

	# 排序：priority 降序 → id 升序（与 PatternSystem 确定性一致）
	for k in groups.keys():
		(groups[k] as Array).sort_custom(func(a, b):
			if int(a["priority_sort"]) != int(b["priority_sort"]):
				return int(a["priority_sort"]) > int(b["priority_sort"])
			return String(a["id"]) < String(b["id"]))
		(out["counts"] as Dictionary)[k] = (groups[k] as Array).size()
		out["ready_total"] = int(out["ready_total"]) + int((out["counts"] as Dictionary)[k])

	# 尚未形成：优先已解锁但带子缺件的 W/T（tier 0），再专属武器已带的签名（tier 1），
	# 再 G 缺口（tier 2），最后未解锁装备门槛（tier 3/4）；同原因合并展示，精简 1–2 条。
	missing_candidates.sort_custom(func(a, b):
		if int(a["tier"]) != int(b["tier"]):
			return int(a["tier"]) < int(b["tier"])
		if int(a["priority"]) != int(b["priority"]):
			return int(a["priority"]) > int(b["priority"])
		return String(a["id"]) < String(b["id"]))
	# 只为排序后的前 12 个候选计算缺件原因（避免对全部 ~150 个候选跑 diagnose）
	var w_rep_cards: Array = []
	var all_rep_cards: Array = []
	for ci in range(mini(12, missing_candidates.size())):
		var mc: Dictionary = missing_candidates[ci]
		var reason := ""
		match String(mc.get("kind", "")):
			"W":
				if w_rep_cards.is_empty():
					w_rep_cards = _buckets_to_cards(weapon_buckets)
				reason = _missing_reason(mc["p"], sel_w, tag_map_w, w_rep_cards)
			"T":
				if bool(mc["no_skill"]):
					reason = "带内无技能符号格，凑不出技能牌"
				else:
					if all_rep_cards.is_empty():
						all_rep_cards = _buckets_to_cards(all_buckets)
					reason = _missing_reason(mc["p"], sel_s, tag_map_s, all_rep_cards)
			"SIG":
				if not bool(mc["base_unlocked"]):
					reason = "基础牌谱未解锁（%s）" % String(mc["base_name"])
				elif not bool(mc["base_ok"]):
					reason = "基础牌型未凑齐（%s）" % String(mc["base_name"])
				else:
					if w_rep_cards.is_empty():
						w_rep_cards = _buckets_to_cards(weapon_buckets)
					reason = _missing_reason(mc["p"], sel_w, tag_map_w, w_rep_cards)
			_:
				reason = String(mc["reason"]) if mc.has("reason") else ("未携带专属武器（需 %s）" % _key_weapon_names(mc.get("key_paths", [])))
		mc["reason"] = reason
	missing_candidates = missing_candidates.slice(0, mini(12, missing_candidates.size()))
	var reason_order: Array[String] = []
	var names_by_reason := {}
	for c in missing_candidates:
		var rkey := String(c["reason"])
		if not names_by_reason.has(rkey):
			names_by_reason[rkey] = []
			reason_order.append(rkey)
		(names_by_reason[rkey] as Array).append(String(c["name"]))
	var hints: Array[String] = []
	for reason_key in reason_order:
		var arr: Array = names_by_reason[reason_key]
		var label := ""
		if arr.size() <= 2:
			label = "、".join(arr)
		else:
			label = "%s、%s 等%d项" % [String(arr[0]), String(arr[1]), arr.size()]
		hints.append("%s：%s" % [label, reason_key])
		if hints.size() >= 2:
			break
	out["missing_hints"] = hints
	return out


static func _combo_entry(id: String, nm: String, badge: String,
		cond: String, eff: String, prio: int) -> Dictionary:
	return {
		"id": id, "name": nm, "badge": badge,
		"condition_text": cond, "effect_text": eff,
		"ready": true, "priority_sort": prio,
	}


static func _g_condition_text(gid: String) -> String:
	match gid:
		"G01": return "三张同族符号且同一武器来源"
		"G02": return "三张同族符号（来源不限）"
		"G03": return "三张同元素武器牌（非无元素）"
	return ""


# desc 中「条件 → 效果」拆出实际效果；无箭头时取冒号后的收益段，纯收益句原样保留
static func _effect_from_desc(desc: String) -> String:
	var t := desc.strip_edges()
	if t == "":
		return ""
	var arrow := t.rfind("→")
	if arrow >= 0:
		return t.substr(arrow + 1).strip_edges()
	var colon := t.find("：")
	if colon >= 0 and colon + 1 < t.length():
		return t.substr(colon + 1).strip_edges()
	return t


static var _key_name_cache := {}

static func _key_weapon_names(key_paths: Array) -> String:
	var ck := ",".join(key_paths.map(func(x): return String(x)))
	if _key_name_cache.has(ck):
		return String(_key_name_cache[ck])
	var names: Array[String] = []
	for kp in key_paths:
		var wd: WeaponData = load(String(kp))
		if wd != null and not names.has(wd.weapon_name):
			names.append(wd.weapon_name)
	var out := " / ".join(names) if not names.is_empty() else "指定专属武器"
	_key_name_cache[ck] = out
	return out


static func _tag_label(tag: String) -> String:
	if tag.begins_with("element:"):
		return ElementCounter.label(tag.substr(8)) + "系装备"
	if tag.begins_with("family:"):
		return tag.substr(7) + "族装备"
	return tag



# 标签查询：静态缓存 + 纯字典查表，避免 unlocked 内层循环反复 Callable.call
static func _tags_for(pth: String, raw_tag_cb: Callable) -> Array:
	if not _tag_cache.has(pth):
		_tag_cache[pth] = raw_tag_cb.call(pth)
	return _tag_cache[pth]


static func _build_tag_map(paths: Array, raw_tag_cb: Callable) -> Dictionary:
	var m := {}
	for pth in paths:
		m[String(pth)] = _tags_for(String(pth), raw_tag_cb)
	return m


# 与 PatternData.unlocked 逐行等价的查表版
static func _fast_unlocked(p: PatternData, loadout_paths: Array, tag_map: Dictionary) -> bool:
	if p.is_universal():
		return true
	if (p.unlock_paths as Array).is_empty() and (p.unlock_tags as Array).is_empty():
		return true
	if not (p.unlock_paths as Array).is_empty():
		var all_have := true
		for up in p.unlock_paths:
			if not loadout_paths.has(String(up)):
				all_have = false
				break
		if all_have:
			return true
	if not (p.unlock_tags as Array).is_empty():
		var need := maxi(1, int(p.unlock_count))
		var ok_all := true
		for t in p.unlock_tags:
			var matched := 0
			for lp in loadout_paths:
				var tags: Array = tag_map.get(String(lp), [])
				if tags.has(String(t)):
					matched += 1
			if matched < need:
				ok_all = false
				break
		if ok_all:
			return true
	return false


# 直接复用 compose 已算出的 synergies 列表，避免第二次 active_synergies（单次约 13ms）
static func _syn_weights_from_comp(belt_data: Dictionary) -> Dictionary:
	var out := {}
	var comp: Dictionary = belt_data.get("comp", {})
	for s in (comp.get("synergies", []) as Array):
		var sd: SynergyData = (s as Dictionary).get("def", null)
		if sd == null:
			continue
		for sp in sd.weight_bonus.keys():
			out[String(sp)] = float(out.get(String(sp), 0.0)) + float(sd.weight_bonus[sp])
	return out


# 生成未满足结构的短原因（不给购买/换装建议，只陈述规则缺口）
static func _missing_reason(p: PatternData, unlock_scope: Array, tag_map: Dictionary, cards: Array) -> String:
	if not _fast_unlocked(p, unlock_scope, tag_map):
		if not (p.unlock_tags as Array).is_empty():
			var need := maxi(1, int(p.unlock_count))
			var parts: Array[String] = []
			for t in p.unlock_tags:
				var have := 0
				for lp in unlock_scope:
					var tags: Array = tag_map.get(String(lp), [])
					if tags.has(String(t)):
						have += 1
				parts.append("%s %d/%d" % [_tag_label(String(t)), have, need])
			return "解锁标签不足（" + "、".join(parts) + "）"
		if not (p.unlock_paths as Array).is_empty():
			return "指定装备未齐（" + _key_weapon_names(p.unlock_paths) + "）"
	var diag: Dictionary = PATTERN_MATCHER.diagnose(cards, p.match_rule)
	var conds: Array = (p.match_rule as Dictionary).get("all", [])
	var miss_parts: Array[String] = []
	for idx in (diag["missing"] as Array):
		var i := int(idx)
		if i >= 0 and i < conds.size():
			var ctext := PATTERN_MATCHER.describe_condition(conds[i] as Dictionary)
			if not miss_parts.has(ctext):
				miss_parts.append(ctext)
	if not miss_parts.is_empty():
		return "缺：" + "、".join(miss_parts.slice(0, 3))
	var same_min := int((p.match_rule as Dictionary).get("same_symbol_min", 0))
	if same_min > 0:
		return "需至少 %d 张同符号牌（跨来源约束未满足）" % same_min
	var min_src := int((p.match_rule as Dictionary).get("min_distinct_sources", 0))
	if min_src > 0:
		return "需来自至少 %d 个不同来源的牌" % min_src
	return "单线三格暂未凑齐该牌型"


# 与 ReelPreview.compose 同权重构建按来源分配的带格抽样牌池。
# mult 直接取自 compose_belt 的结果，保证真实格数倍数完全一致。
static func _sample_belt_cards(ctrl, mult: int, syn_w: Dictionary = {}) -> Dictionary:
	var weapons: Array = ctrl.selected_loadout.duplicate()
	var skills: Array = belt_skills(ctrl)
	var charms: Array = ctrl.selected_charms.duplicate()
	var run_bonus: Dictionary = {}
	if ctrl._reward_system != null:
		run_bonus = ctrl._reward_system.run_symbol_bonus
	var tune: Dictionary = ctrl.mastery.tune_map() if ctrl.mastery != null else {}
	var styles: Dictionary = ctrl._forge_styles.preview_map() if ctrl._forge_styles != null else {}
	var trim: Dictionary = {}
	if ctrl.get("_trim") != null and ctrl._trim.get("trimmed") != null:
		trim = ctrl._trim.trimmed

	var eq_rarities: Array = []
	var w_data_by_src := {}
	for wp0 in weapons:
		var wd0: WeaponData = load(String(wp0))
		if wd0 != null:
			w_data_by_src[String(wd0.resource_path).get_file().get_basename()] = wd0
			eq_rarities.append(String(wd0.rarity))

	# key = sym.resource_path + "|" + elem → {sym, elem, w, src_weights}
	var agg := {}
	for wp in weapons:
		var wd: WeaponData = w_data_by_src.get(String(wp).get_file().get_basename(), null)
		if wd == null or wd.symbols == null:
			continue
		var wid: String = String(wd.resource_path).get_file().get_basename()
		var st: Dictionary = styles.get(String(wp), {})
		var st_w: Dictionary = st.get("weights", {})
		for sw in wd.symbols:
			if sw == null or sw.symbol == null:
				continue
			var sym: SymbolData = sw.symbol
			if wd.status_migrated and String(sym.kind) == "status":
				continue
			var elem: String = ReelSystem.effective_element(sym, wd.element, wd.reel_element)
			var sp := sym.resource_path
			var w := maxf(0.0, float(sw.weight) + float(tune.get(String(wp), {}).get(sp, 0.0))
				+ float(st_w.get(sp, 0.0)) + float(run_bonus.get(sp, 0.0)) + float(syn_w.get(sp, 0.0)))
			_accum(agg, sym, elem, wid, w)
	if int(ctrl.deprived_level) < 2:
		for skp in skills:
			var sd: SkillData = load(String(skp))
			if sd == null or sd.symbol == null:
				continue
			var sym2: SymbolData = sd.symbol
			var elem2: String = sym2.element if sym2.element != "none" else "none"
			var sp2 := sym2.resource_path
			var w2 := maxf(0.0, float(sd.weight) + float(run_bonus.get(sp2, 0.0)) + float(syn_w.get(sp2, 0.0)))
			_accum(agg, sym2, elem2, "skill:" + skp.get_file().get_basename(), w2)

	var weapon_buckets: Array = []
	var all_buckets: Array = []
	var fam_cells := {}
	var elem_wcells := {}
	var max_src_sym_cells := 0
	var skill_card_kinds := {}

	var keys: Array = agg.keys()
	keys.sort()
	for k in keys:
		var g: Dictionary = agg[k]
		var sym3: SymbolData = g["sym"]
		var elem3 := String(g["elem"])
		var cnt := ReelSystem.cells_for(float(g["w"]))
		var cut := int(trim.get(String(k), 0))
		if cut > 0:
			cnt = maxi(1, cnt - cut)
		var alloc: Dictionary = ReelSystem.allocate_source_cells(g["src_weights"], cnt)
		for src_id in alloc.keys():
			var sid := String(src_id)
			var real_c := int(alloc[src_id]) * mult
			if real_c <= 0:
				continue
			var cap := mini(real_c, 3)
			if sid.begins_with("skill:"):
				var scard := _skill_card_meta(sym3, elem3, sid, eq_rarities)
				skill_card_kinds[String(sym3.resource_path)] = true
				all_buckets.append({"card": scard, "cap": cap, "sym_path": String(sym3.resource_path)})
			elif w_data_by_src.has(sid):
				var wcard := _weapon_card_meta(sym3, elem3, sid, w_data_by_src[sid], eq_rarities)
				var wb := {"card": wcard, "cap": cap, "sym_path": String(sym3.resource_path)}
				weapon_buckets.append(wb)
				all_buckets.append(wb)
				fam_cells[String(g["key"])] = int(fam_cells.get(String(g["key"]), 0)) + real_c
				elem_wcells[elem3] = int(elem_wcells.get(elem3, 0)) + real_c
				max_src_sym_cells = maxi(max_src_sym_cells, real_c)

	var max_fam := 0
	for fv in fam_cells.values():
		max_fam = maxi(max_fam, int(fv))
	var max_elem := 0
	for ek in elem_wcells.keys():
		if String(ek) != "none":
			max_elem = maxi(max_elem, int(elem_wcells[ek]))

	return {
		"weapon_buckets": weapon_buckets,
		"all_buckets": all_buckets,
		"max_src_sym_cells": max_src_sym_cells,
		"max_fam_cells": max_fam,
		"max_elem_wcells": max_elem,
		"skill_card_kinds": skill_card_kinds.size(),
	}


static func _buckets_to_cards(buckets: Array) -> Array:
	# 供 diagnose 贪心诊断缺件用：按桶可用格数展开（≤3 张），保证同符号对子提示准确
	var out: Array = []
	for b in buckets:
		var d: Dictionary = b
		for _i in range(int(d["cap"])):
			out.append(d["card"])
	return out


# 与 PatternMatcher.solve_rule 等价的桶索引回溯：同桶同卡片只按真实剩余格数（≤3）限制取用，
# 不展开重复副本，避免笛卡尔积里对称排列重复搜索。判定规则与 _post_checks 逐项对齐。
static func _can_solve_buckets(buckets: Array, rule: Dictionary, status_snap: Dictionary) -> bool:
	var conds: Array = rule.get("all", [])
	if conds.is_empty():
		return false
	var status_min: Dictionary = rule.get("enemy_status_min", {})
	for st in status_min.keys():
		if int(status_snap.get(String(st), 0)) < int(status_min[st]):
			return false
	var valid: Array = []
	for b in buckets:
		var card: Dictionary = (b as Dictionary)["card"]
		var sym: SymbolData = card.get("sym", null)
		if sym == null or String(sym.kind) == "trash":
			continue
		if int((b as Dictionary)["cap"]) <= 0:
			continue
		valid.append(b)
	if valid.size() < conds.size():
		return false
	# O(B) 必要条件预检：不满足直接 false，避免全 any 规则在大量桶上做无效排列回溯
	var min_sources := int(rule.get("min_distinct_sources", 0))
	if min_sources > 0:
		var src_set := {}
		for vb in valid:
			var s0 := String(((vb as Dictionary)["card"] as Dictionary).get("source", ""))
			if s0 != "":
				src_set[s0] = true
		if src_set.size() < min_sources:
			return false
	var min_rarity := String(rule.get("min_weapon_rarity", ""))
	if min_rarity != "":
		var need := int(PATTERN_MATCHER.RARITY_RANK.get(min_rarity, -1))
		if need < 0:
			return false
		var rar_ok := false
		for vb2 in valid:
			var rars = ((vb2 as Dictionary)["card"] as Dictionary).get("equipped_weapon_rarities", [])
			if rars is Array:
				for r in (rars as Array):
					if int(PATTERN_MATCHER.RARITY_RANK.get(String(r), -1)) >= need:
						rar_ok = true
						break
			if rar_ok:
				break
		if not rar_ok:
			return false
	var same_min := int(rule.get("same_symbol_min", 0))
	if same_min > 0:
		var cross := bool(rule.get("same_symbol_cross_source", false))
		var sym_cap := {}
		for vb3 in valid:
			var d3: Dictionary = vb3
			var pth := String(((d3["card"]) as Dictionary)["sym"].resource_path)
			if cross:
				var key3 := pth + "|" + String(((d3["card"]) as Dictionary).get("source", ""))
				# cross_source 按来源去重，桶内 cap 取 min(cap, same_min) 不影响上限计数
				sym_cap[key3] = true
			else:
				sym_cap[pth] = int(sym_cap.get(pth, 0)) + int(d3["cap"])
		if cross:
			var cnt_by_sym := {}
			for k3 in sym_cap.keys():
				var full_sym := String(k3).substr(0, String(k3).rfind("|"))
				cnt_by_sym[full_sym] = int(cnt_by_sym.get(full_sym, 0)) + 1
				if int(cnt_by_sym[full_sym]) >= same_min:
					break
			var best_cross := 0
			for v in cnt_by_sym.values():
				best_cross = maxi(best_cross, int(v))
			if best_cross < same_min:
				return false
		else:
			var best_same := 0
			for v2 in sym_cap.values():
				best_same = maxi(best_same, int(v2))
			if best_same < same_min:
				return false
	var matches: Array = []
	for k in range(conds.size()):
		var mk: Array = []
		var cond: Dictionary = conds[k]
		for j in range(valid.size()):
			var bj: Dictionary = valid[j]
			if PATTERN_MATCHER._card_satisfies(bj["card"], cond, false):
				mk.append(j)
		if mk.is_empty():
			return false
		matches.append(mk)
	var used := {}
	var chosen := []
	chosen.resize(conds.size())
	return _bt_buckets(0, valid, matches, used, chosen, rule)


static func _bt_buckets(idx: int, valid: Array, matches: Array, used: Dictionary, chosen: Array, rule: Dictionary) -> bool:
	if idx >= chosen.size():
		return _buckets_post_ok(valid, chosen, rule)
	for j in (matches[idx] as Array):
		var bj := int(j)
		var cap: int = int((valid[bj] as Dictionary)["cap"])
		if int(used.get(bj, 0)) >= cap:
			continue
		used[bj] = int(used.get(bj, 0)) + 1
		chosen[idx] = bj
		if _bt_buckets(idx + 1, valid, matches, used, chosen, rule):
			return true
		used[bj] = int(used.get(bj, 0)) - 1
	return false


static func _buckets_post_ok(valid: Array, chosen: Array, rule: Dictionary) -> bool:
	var same_min := int(rule.get("same_symbol_min", 0))
	var cross_source := bool(rule.get("same_symbol_cross_source", false))
	var min_sources := int(rule.get("min_distinct_sources", 0))
	var min_rarity := String(rule.get("min_weapon_rarity", ""))
	if same_min <= 0 and min_sources <= 0 and min_rarity == "":
		return true
	var cards: Array = []
	for b in chosen:
		cards.append(((valid[int(b)]) as Dictionary)["card"])
	if same_min > 0:
		var counts := {}
		var sym_srcs := {}
		var best := 0
		var best_srcs := 0
		for c in cards:
			var path := String((c as Dictionary)["sym"].resource_path)
			counts[path] = int(counts.get(path, 0)) + 1
			best = maxi(best, int(counts[path]))
			if not sym_srcs.has(path):
				sym_srcs[path] = {}
			((sym_srcs[path]) as Dictionary)[String((c as Dictionary).get("source", ""))] = true
			best_srcs = maxi(best_srcs, ((sym_srcs[path]) as Dictionary).size())
		if best < same_min:
			return false
		if cross_source and best_srcs < same_min:
			return false
	if min_sources > 0:
		var distinct := {}
		for c2 in cards:
			var src := String((c2 as Dictionary).get("source", ""))
			if src != "":
				distinct[src] = true
		if distinct.size() < min_sources:
			return false
	if min_rarity != "":
		var need := int(PATTERN_MATCHER.RARITY_RANK.get(min_rarity, -1))
		if need < 0:
			return false
		var qualified := false
		for c3 in cards:
			var rarities = (c3 as Dictionary).get("equipped_weapon_rarities", [])
			if rarities is Array:
				for r in (rarities as Array):
					if int(PATTERN_MATCHER.RARITY_RANK.get(String(r), -1)) >= need:
						qualified = true
						break
		if not qualified:
			return false
	return true


static func _accum(agg: Dictionary, sym: SymbolData, elem: String, src_id: String, w: float) -> void:
	if w <= 0.0:
		return
	var key := sym.resource_path + "|" + elem
	if not agg.has(key):
		agg[key] = {"key": key, "sym": sym, "elem": elem, "w": 0.0, "src_weights": {}}
	var g: Dictionary = agg[key]
	g["w"] = float(g["w"]) + w
	g["src_weights"][src_id] = float((g["src_weights"] as Dictionary).get(src_id, 0.0)) + w


# 与 PatternMatcher.card_meta 同字段口径（不依赖可能未刷新的 ctrl._source_element_map）
static func _weapon_card_meta(sym: SymbolData, elem: String, src_id: String, wd: WeaponData, eq_rarities: Array) -> Dictionary:
	return {
		"sym": sym,
		"element": elem,
		"source": src_id,
		"source_path": String(wd.resource_path),
		"source_kind": "weapon",
		"source_element": String(wd.element),
		"skill_role": "",
		"weapon_rarity": String(wd.rarity),
		"equipped_weapon_rarities": eq_rarities.duplicate(),
		"valid": true,
	}


static func _skill_card_meta(sym: SymbolData, elem: String, src_id: String, eq_rarities: Array = []) -> Dictionary:
	var b := String(sym.buff_effect)
	var k := String(sym.kind)
	var role := ""
	if b == "power" or b == "damage_mult":
		role = "power"
	elif k == "shield" or b == "shield":
		role = "shield"
	elif k == "heal" or b == "regen":
		role = "heal"
	return {
		"sym": sym,
		"element": elem,
		"source": src_id,
		"source_path": "",
		"source_kind": "skill" if src_id.begins_with("skill:") else "resource",
		"source_element": String(sym.element) if src_id.begins_with("skill:") else "none",
		"skill_role": role if src_id.begins_with("skill:") else "",
		"weapon_rarity": "",
		"equipped_weapon_rarities": eq_rarities.duplicate(),
		"valid": true,
	}
