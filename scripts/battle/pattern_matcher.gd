extends RefCounted

# ============================================================================
# PatternMatcher —— 纯牌型判定（2026-11-15，转轮凑牌 Step 1）
# 方案：docs/转轮凑牌战斗重构_24种牌型与制作执行方案_2026-11-15.md §9.2
#
# 边界：只读输入，不写任何战斗状态、不修改 grid、不碰 RNG。
# 输入是「最终三格」，不是结算累加器；调用方负责把结果喂给 CombatSystem。
#
# 与现有实现的对应关系（Step 1 验收要求两者结果一致）：
#   现有 combat_system.contribute 里
#     raw >= 3        → 同源三连（用该武器专精倍率）      ← 本类 triple_kind = "source"
#     combo_raw >= 3  → 同族三连（固定 ×1.5）             ← 本类 triple_kind = "family"
#   _phase_symbols 里
#     elem_total >= 3 → 元素共鸣（共鸣增伤 ×1.15、本回合状态+1）  ← 本类 G03
# ============================================================================

# 不参与牌型的符号类型：MISS 与废铁同为 trash
const INVALID_KINDS := ["trash"]
# 2026-11-29 异常赛道：金币/废铁/MISS 这类「异常格」。
# allow_invalid=true 时才进匹配池，且只能被带精确 sym 的条件命中（见 _card_satisfies）。
const ANOMALY_KINDS := ["trash", "gold"]
# 武器稀有度序（阶段5 D7 门槛用）。未知/空稀有度秩为 -1，不能通过任何显式门槛。
const RARITY_RANK := {"common": 0, "uncommon": 1, "rare": 2, "epic": 3}
# 通用牌型 id
const G_SOURCE := "G01"    # 同源刻
const G_FAMILY := "G02"    # 同族刻
const G_COLOR := "G03"     # 清一色


# cards: Array[Dictionary]，每项 {
#   "sym": SymbolData,      # 该格的符号（null 视为无效）
#   "element": String,      # 该格的有效元素（grid_elem）
#   "source": String,       # 产生该符号的来源 id（grid_src），空串 = 无来源
#   "valid": bool           # 可选；冻结列传 false
# }
# 返回 {
#   "ok": bool, "reason": String,
#   "valid_count": int,
#   "triple_kind": "source" | "family" | "",
#   "patterns": Array[Dictionary]   # 命中的通用牌型（G01/G02/G03，可同时命中）
# }
static func match(cards: Array) -> Dictionary:
	var out := {"ok": false, "reason": "", "valid_count": 0, "triple_kind": "", "patterns": []}
	var valid: Array = []
	for c in cards:
		if not bool(c.get("valid", true)):
			continue
		var sym = c.get("sym")
		if sym == null:
			continue
		if String(sym.kind) in INVALID_KINDS:
			continue
		valid.append(c)
	out["valid_count"] = valid.size()
	if valid.size() < 3:
		out["reason"] = "not_enough_valid"
		# 单牌/双牌：没有牌型，但不是错误
		out["ok"] = true
		return out
	# 只判前三张有效牌（本项目是固定三列）
	var a: Dictionary = valid[0]
	var fam_same := true
	var src_same := true
	var elem_same := true
	for i in range(1, 3):
		var c: Dictionary = valid[i]
		if String(c["sym"].resource_path) != String(a["sym"].resource_path) \
				or String(c.get("element", "none")) != String(a.get("element", "none")):
			fam_same = false
		if String(c.get("source", "")) != String(a.get("source", "")):
			src_same = false
		if String(c.get("element", "none")) != String(a.get("element", "none")):
			elem_same = false
	var src: String = String(a.get("source", ""))
	# 同源刻：三个同族符号且同一来源（来源必须非空，否则只是「同族」）
	if fam_same and src_same and src != "":
		out["triple_kind"] = "source"
		out["patterns"].append({"id": G_SOURCE, "name": "同源刻"})
	# 同族刻：三个同族符号、来源不限。同源时同样满足，但不额外叠加倍率
	# （同源已经在上面设了 triple_kind = "source"，这里只在没有更精确分类时降级为 family）。
	if fam_same:
		out["patterns"].append({"id": G_FAMILY, "name": "同族刻"})
		if String(out["triple_kind"]) == "":
			out["triple_kind"] = "family"
	# 清一色：三个有效牌同元素且非 none（与三连互不排斥）
	var elem: String = String(a.get("element", "none"))
	if elem_same and elem != "none":
		out["patterns"].append({"id": G_COLOR, "name": "清一色"})
	out["ok"] = true
	return out


# 按牌谱的 match_rule 求解：match_rule = {"all": [条件, ...]}，每个条件必须分配到
# 一张「未被其它条件占用」的有效牌。三张牌对三个条件，用回溯匹配即可（规模固定为 3）。
# 条件形式：
#   {"sym": "res://...tres"}      精确符号
#   {"element": "fire"}           指定元素的有效牌
#   {"any": true}                 任意有效牌
#   {"source": "来源 id"}        按来源 id 精确匹配：武器 = 资源名（如 fire_sword）；
#                                技能 = "skill:<资源名>"；完整路径在卡片字段 source_path，
#                                条件不支持按路径匹配（source 只认 id，不兼容 res:// 路径）。
#   {"symbol_category": "flame"}  符号类别（SymbolData.symbol_category，默认 none 不误命中）
# 条件值必须与 SymbolData.symbol_category 严格相等；"none" 是可匹配类别（命中未分类符号），
# 不是通配；已打标 blade/flame/frost/guard/projectile，arcane 尚未打标（写进来会永不命中）。
# 规则级可选字段：same_symbol_min / same_symbol_cross_source / min_distinct_sources /
# min_weapon_rarity / enemy_status_min。
# min_distinct_sources 默认 0；>0 时要求「分配到条件的牌」至少有 N 个不同非空来源。
# enemy_status_min 默认空（不检查）；形如 {"poison": 4}，只对**回合开始前**的敌人状态层数
# 做门槛。状态快照由调用方传入（signature 走 CombatSystem 的回合开始快照；静态可达性
# 测试可显式传入一个满足条件的快照）。键存在而快照不满足时 fail-closed，不命中。
# min_weapon_rarity 默认 ""（不检查）；非空时只看本场**已装备武器**的稀有度：
# 至少一把达到阈值才算命中。装备稀有度由 card_meta 从 ctrl._weapon_data_by_id 填充到
# 每张牌的 equipped_weapon_rarities；技能、精华、异常格与手牌分配都不参与判定。
# 合成牌卡不填该字段时视为「没有可用装备信息」，显式门槛一律不通过（fail-closed）。
#
# allow_invalid（2026-11-29 异常赛道）：默认 false，入口过滤 kind=="trash"，
# 与旧行为逐字一致；true 时把金币/废铁/MISS 一并纳入，但异常格只能被带精确
# sym 的条件命中（见 _card_satisfies），any / kind / source 等通配条件仍不得命中原生异常格。
static func solve_rule(cards: Array, rule: Dictionary, allow_invalid := false,
		enemy_status: Dictionary = {}) -> bool:
	return not solve_rule_assignment(cards, rule, allow_invalid, enemy_status).is_empty()


# 与 solve_rule 同一套回溯，但返回「按条件顺序排列的卡片数组」：
# 下标 k 的卡片满足 conds[k]，且互不重复；未命中返回空数组。
# 同一输入同一输出（分配确定性）：条件顺序固定、候选按下标升序、命中即返回第一组完整解。
# enemy_status：规则级 enemy_status_min 读取的「回合开始前敌人状态层数」快照。
static func solve_rule_assignment(cards: Array, rule: Dictionary,
		allow_invalid := false, enemy_status: Dictionary = {}) -> Array:
	var conds: Array = rule.get("all", [])
	if conds.is_empty():
		return []
	# 规则级状态门槛（2026-12-01）：只读调用方传入的回合开始快照，不看本回合新挂的层。
	# 未声明该键 = 不检查；声明了但快照不满足 = 不命中（fail-closed）。
	var status_min: Dictionary = rule.get("enemy_status_min", {})
	if not status_min.is_empty():
		for st in status_min.keys():
			if int(enemy_status.get(String(st), 0)) < int(status_min[st]):
				return []
	var valid: Array = []
	for c in cards:
		if not bool(c.get("valid", true)):
			continue
		var sym = c.get("sym")
		if sym == null:
			continue
		if not allow_invalid and String(sym.kind) in INVALID_KINDS:
			continue
		valid.append(c)
	if valid.size() < conds.size():
		return []
	var used := {}
	var out := {}
	var ok := _solve(valid, conds, 0, used, out, allow_invalid,
		int(rule.get("same_symbol_min", 0)),
		bool(rule.get("same_symbol_cross_source", false)),
		int(rule.get("min_distinct_sources", 0)),
		String(rule.get("min_weapon_rarity", "")))
	if not ok:
		return []
	var assigned: Array = []
	for k in range(conds.size()):
		if not out.has(k):
			return []
		assigned.append(valid[int(out[k])])
	return assigned


# 回溯分配；分配完成后若 same_min > 0，再校验「至少 N 张牌共享同一符号」。
# cross_source=true 时，这 N 张同符号牌还必须来自至少 N 个不同来源（W03 用：
# 同符号对子要由两把毒武器共同凑出，而不是同一把武器重复出格）。
# min_sources > 0 时，再校验「已分配到条件的牌」里至少 N 个不同非空来源
# （空 source 不计；未占用牌不计）。两种校验都只在完整分配后判定，
# 不满足时继续回溯（不能提前剪枝，否则会漏解）。
# out：条件下标 → valid 下标；回溯失败的分支会被覆盖/清除。
static func _solve(valid: Array, conds: Array, idx: int, used: Dictionary, out: Dictionary,
		allow_invalid: bool = false, same_min: int = 0, cross_source: bool = false,
		min_sources: int = 0, min_rarity: String = "") -> bool:
	if idx >= conds.size():
		return _post_checks(valid, used, same_min, cross_source, min_sources, min_rarity)
	var cond: Dictionary = conds[idx]
	for i in range(valid.size()):
		if used.has(i):
			continue
		if not _card_satisfies(valid[i], cond, allow_invalid):
			continue
		used[i] = true
		out[idx] = i
		if _solve(valid, conds, idx + 1, used, out, allow_invalid,
				same_min, cross_source, min_sources, min_rarity):
			return true
		used.erase(i)
		out.erase(idx)
	return false


# 完整分配后的规则级校验（same_symbol_min / min_distinct_sources / min_weapon_rarity）。
static func _post_checks(valid: Array, used: Dictionary, same_min: int,
		cross_source: bool, min_sources: int, min_rarity: String = "") -> bool:
	if same_min > 0:
		var counts := {}
		var sym_srcs := {}
		var best := 0
		var best_srcs := 0
		for i in used:
			var card: Dictionary = valid[int(i)]
			var path := String(card["sym"].resource_path)
			counts[path] = int(counts.get(path, 0)) + 1
			best = maxi(best, int(counts[path]))
			if not sym_srcs.has(path):
				sym_srcs[path] = {}
			(sym_srcs[path] as Dictionary)[String(card.get("source", ""))] = true
			best_srcs = maxi(best_srcs, (sym_srcs[path] as Dictionary).size())
		if best < same_min:
			return false
		if cross_source and best_srcs < same_min:
			return false
	if min_sources > 0:
		var distinct := {}
		for i in used:
			var src := String((valid[int(i)] as Dictionary).get("source", ""))
			if src != "":
				distinct[src] = true
		if distinct.size() < min_sources:
			return false
	if min_rarity != "":
		var need := int(RARITY_RANK.get(min_rarity, -1))
		# 阈值本身拼错/未知时不能放行：否则会把「门槛写错」静默变成无门槛。
		if need < 0:
			return false
		# 装备位口径（2026-11-30 修订）：只看本场已装备武器的稀有度。
		# 每张牌携带同一份 equipped_weapon_rarities（card_meta 从 _weapon_data_by_id 取），
		# 技能、精华、异常格不参与；没有装备信息时 fail-closed。
		var qualified := false
		for i in used:
			var rarities = (valid[int(i)] as Dictionary).get("equipped_weapon_rarities", [])
			if not (rarities is Array):
				continue
			for r in rarities:
				if int(RARITY_RANK.get(String(r), -1)) >= need:
					qualified = true
					break
			if qualified:
				break
		if not qualified:
			return false
	return true


# 单卡是否满足单条件。
# allow_invalid=true（异常赛道）时额外硬限制：异常格（kind=trash/gold）只能被
# 带精确 sym 且符号路径相等的条件命中；any / kind / source / source_kind /
# source_element / symbol_category / skill_role 这类通配条件一律不得命中原生异常格。
# 限制落在「条件侧」判定：不是先把异常卡放进来再靠其它字段兜底。
# 条件级 kinds（2026-11-30）：kind 白名单数组；与 kind 同条件出现视为非法，直接不命中。
static func _card_satisfies(card: Dictionary, cond: Dictionary,
		allow_invalid: bool = false) -> bool:
	var sym_obj = card.get("sym")
	if sym_obj == null:
		return false
	if allow_invalid and String(sym_obj.kind) in ANOMALY_KINDS:
		if not cond.has("sym"):
			return false
		if String(sym_obj.resource_path) != String(cond["sym"]):
			return false
	if cond.has("sym") and String(card["sym"].resource_path) != String(cond["sym"]):
		return false
	if cond.has("element") and String(card.get("element", "none")) != String(cond["element"]):
		return false
	if cond.has("source") and String(card.get("source", "")) != String(cond["source"]):
		return false
	if cond.has("kinds"):
		# 条件级 kind 白名单（2026-11-30）：同一条件同时写 kind 与 kinds 视为非法，
		# 直接不命中；未声明 kinds 的规则不受影响，继续走下面的原 kind 分支。
		if cond.has("kind"):
			return false
		var kinds_val = cond["kinds"]
		if not (kinds_val is Array):
			return false
		var kinds_arr: Array = kinds_val
		if kinds_arr.is_empty():
			return false
		if not kinds_arr.has(String(sym_obj.kind)):
			return false
	if cond.has("kind") and String(card["sym"].kind) != String(cond["kind"]):
		return false
	if cond.has("source_kind") and String(card.get("source_kind", "")) != String(cond["source_kind"]):
		return false
	if cond.has("source_element") and String(card.get("source_element", "none")) != String(cond["source_element"]):
		return false
	if cond.has("skill_role") and String(card.get("skill_role", "")) != String(cond["skill_role"]):
		return false
	if cond.has("symbol_category"):
		# T3-3 B 轮：类别相等才命中；sym 为空或未知类别不回退成「任意」。
		var cat: String = ""
		if sym_obj is Dictionary:
			cat = String((sym_obj as Dictionary).get("symbol_category", "none"))
		else:
			cat = String(sym_obj.symbol_category)
		if cat != String(cond["symbol_category"]):
			return false
	return true


# 诊断一条 match_rule：哪些条件被满足、哪些没有（供常驻面板显示「缺什么」）。
# 用贪心分配：按条件顺序各取一张未占用的牌，与 solve_rule 的回溯结果可能略有差异，
# 但只在「无解」时才用于展示缺失项，不影响判定本身。
# 返回 {"done": bool, "satisfied": Array[int], "missing": Array[int]}
static func diagnose(cards: Array, rule: Dictionary) -> Dictionary:
	var conds: Array = rule.get("all", [])
	var out := {"done": false, "satisfied": [], "missing": []}
	if conds.is_empty():
		return out
	var valid: Array = []
	for c in cards:
		if not bool(c.get("valid", true)):
			continue
		var sym = c.get("sym")
		if sym == null or String(sym.kind) in INVALID_KINDS:
			continue
		valid.append(c)
	var used := {}
	for i in range(conds.size()):
		var cond: Dictionary = conds[i]
		var hit := false
		for j in range(valid.size()):
			if used.has(j):
				continue
			if _card_satisfies(valid[j], cond):
				used[j] = true
				hit = true
				break
		if hit:
			(out["satisfied"] as Array).append(i)
		else:
			(out["missing"] as Array).append(i)
	out["done"] = (out["missing"] as Array).is_empty()
	return out


# 把一条结构化条件翻成玩家看得懂的短标签（常驻面板用）。
static func describe_condition(cond: Dictionary) -> String:
	if cond.has("sym"):
		var path := String(cond["sym"])
		var res = load(path)
		if res != null and String(res.get("name")) != "":
			return String(res.get("name"))
		return path.get_file().get_basename()
	if cond.has("skill_role"):
		match String(cond["skill_role"]):
			"power": return "增伤技能"
			"shield": return "护盾技能"
			"heal": return "治疗技能"
		return "技能牌"
	if cond.has("kinds"):
		var kinds_list: Array = cond["kinds"]
		return "攻击技能牌" if (kinds_list.has("damage") or kinds_list.has("special")) else "技能牌"
	if cond.has("source_kind") and String(cond["source_kind"]) == "skill":
		return "技能牌"
	if cond.has("kind") and String(cond["kind"]) == "shield":
		return "护盾牌"
	if cond.has("kind") and String(cond["kind"]) == "buff":
		return "增益牌"
	if cond.has("source_element"):
		var el := String(cond["source_element"])
		var label := ElementCounter.label(el) if el != "none" else "无"
		if cond.has("kind") and String(cond["kind"]) == "damage":
			return "%s系伤害" % label
		return "%s系武器牌" % label
	# source 只认来源 id：武器 = 资源名（fire_sword），技能 = "skill:<资源名>"。
	# 仅用于卡面显示，不影响匹配；解析失败必须落「指定来源牌」，不得回退成「任意牌」。
	if cond.has("source"):
		var src_id := String(cond["source"])
		var want_damage := cond.has("kind") and String(cond["kind"]) == "damage"
		if src_id.begins_with("skill:"):
			var skill_res = load("res://resources/skills/%s.tres" % src_id.substr(6))
			if skill_res != null and String(skill_res.get("buff_name")) != "":
				return "%s%s" % [String(skill_res.get("buff_name")),
					"伤害技能牌" if want_damage else "技能牌"]
			return "指定来源牌"
		if src_id != "":
			var wpn_res = load("res://resources/weapon_templates/%s.tres" % src_id)
			if wpn_res != null and String(wpn_res.get("weapon_name")) != "":
				return "%s%s" % [String(wpn_res.get("weapon_name")),
					"伤害牌" if want_damage else "牌"]
		return "指定来源牌"
	if cond.has("source_kind") and String(cond["source_kind"]) == "weapon":
		return "任意武器牌"
	return "任意牌"


# 返回命中 match_rule 的牌谱 id 列表（顺序与传入一致）。
# allow_invalid 透传给 solve_rule：异常赛道（track=anomaly）传 true，其余轨保持默认 false。
static func match_rules(cards: Array, patterns: Array, allow_invalid := false) -> Array:
	var out: Array = []
	for p in patterns:
		if bool(p.is_universal()):
			continue
		if solve_rule(cards, p.match_rule, allow_invalid):
			out.append(String(p.id))
	return out


# 单格 → 牌卡元数据（T3-3 C 轮修正：预览与实盘共用同一构造口径）。
# sym 为符号资源，elem 为该格有效元素，src 为来源 id（武器 id / "skill:<技能名>" / 空串）。
# source_kind/source_element/skill_role 由来源前缀与 ctrl 的来源元数据解析；valid 恒为 true，
# 冻结列由 cards_from_grid 按列覆盖（预览候选格不冻结）。
# source_path 仅武器牌填完整 res:// 路径（T3-0A Q1），其余来源一律空串。
static func card_meta(ctrl, sym, elem: String, src: String) -> Dictionary:
	var entry := {
		"sym": sym,
		"element": String(elem),
		"source": String(src),
		"source_path": "",
		"source_kind": "resource",
		"source_element": "none",
		"skill_role": "",
		"weapon_rarity": "",
		"equipped_weapon_rarities": [],
		"valid": true,
	}
	# 阶段5 D7（装备位口径）：每张牌携带本场已装备武器的稀有度列表。
	# _weapon_data_by_id 只包含 selected_loadout 里的武器，且每次池重建时刷新；
	# 技能 / 精华 / 异常格不进入该表，因此天然不参与门槛。
	if ctrl != null and ctrl._weapon_data_by_id != null:
		for wid in ctrl._weapon_data_by_id:
			var wd = ctrl._weapon_data_by_id[wid]
			if wd != null:
				(entry["equipped_weapon_rarities"] as Array).append(String(wd.rarity))
	if sym != null:
		var src_id := String(entry["source"])
		# T3 阶段 2 Q5 方案 A：只按来源前缀判定。
		#   1) "skill:<技能资源名>" → 技能牌，source_element 取符号自身元素；
		#   2) 非空且装备来源表命中 → 武器牌，source_path 填武器资源路径；
		#   3) 其余 → resource（金币 / MISS / 废铁 / 精华 / 未装备来源）。
		# _skill_sym_kind 仅作元数据，不再参与 kind 判定。
		if src_id.begins_with("skill:"):
			entry["source_kind"] = "skill"
			entry["source_element"] = String(sym.element)
			# 技能能力角色：三个术式各认一种，避免用「两张增益」这类凑不出的条件
			var b := String(sym.buff_effect)
			var k := String(sym.kind)
			if b == "power" or b == "damage_mult":
				entry["skill_role"] = "power"
			elif k == "shield" or b == "shield":
				entry["skill_role"] = "shield"
			elif k == "heal" or b == "regen":
				entry["skill_role"] = "heal"
		elif src_id != "" and ctrl != null and ctrl._source_element_map != null \
				and ctrl._source_element_map.has(src_id):
			entry["source_kind"] = "weapon"
			entry["source_element"] = String(ctrl._source_element_map[src_id])
			# T3-0A Q1：武器牌同时记录完整资源路径（"基础攻击和"按此去重并读 weapon_power）。
			if ctrl._weapon_data_by_id != null and ctrl._weapon_data_by_id.has(src_id):
				entry["source_path"] = String(ctrl._weapon_data_by_id[src_id].resource_path)
				# 阶段5 D7：规则级 min_weapon_rarity 只读这个字段（WeaponData.rarity）。
				entry["weapon_rarity"] = String(ctrl._weapon_data_by_id[src_id].rarity)
	return entry


# 从 DuelController 的 grid 构造输入（供战斗与测试共用同一份口径）。
# 冻结列按「无效牌」处理：不参与牌型，与 combat_system 跳过 frozen_cols 一致。
static func cards_from_grid(ctrl, reel: int = 0) -> Array:
	var cards: Array = []
	var paylines: Array = ctrl.PAYLINES[0]
	for p in paylines:
		var col: int = int(p[0])
		var row: int = int(p[1])
		var sym = ctrl.grid[col][row]
		# 先取元素与来源，再判来源类别（顺序错了会永远判成 resource）
		var elem := "none"
		if ctrl.grid_elem.size() > col and ctrl.grid_elem[col].size() > row:
			elem = String(ctrl.grid_elem[col][row])
		var src := ""
		if ctrl.grid_src.size() > col and ctrl.grid_src[col].size() > row:
			src = String(ctrl.grid_src[col][row])
		var entry := card_meta(ctrl, sym, elem, src)
		# 冻结列按「无效牌」处理：不参与牌型，与 combat_system 跳过 frozen_cols 一致。
		# W3（2026-12-06）：锁轮列同样组合无效（不参与牌谱/签名/回路），基础值由
		# combat_system 的「锁轮基础通道」单独补发。lock_cols 对旧 FakeCtrl 可能不存在，容错读取。
		var locks = ctrl.get("lock_cols")
		var lock_hit: bool = locks != null and col in locks
		entry["valid"] = not (col in ctrl.frozen_cols) and not lock_hit
		cards.append(entry)
	return cards
