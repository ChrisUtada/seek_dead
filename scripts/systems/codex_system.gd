extends RefCounted

# G6-04 图鉴详情：装备路线 / 机制 / 真实来源 / 使用次数 / 最高熟练 / 铭印组合。
#
# 职责：
# - 读静态资源生成「路线 / 机制」文本；
# - 读 meta.item_sources 生成真实来源；
# - 维护 meta.codex 的跨局使用统计（使用次数 / 最高熟练 / 铭印组合）；
# - 给图鉴面板提供分类列表与详情行。
#
# 边界：
# - 只读战斗与资源；不改数值、奖励、掉落、RNG。
# - meta.codex 只新增键，老档缺键按空统计处理；不删除已有收藏/来源。
# - 使用统计只在整备确认（装备）与消耗品实际使用、BOSS 结算/战败时写入。

const META_KEY := "codex"
# 历史 item_sources 里 mode=board 的老档条目仍带 node_type，按静态标签表渲染；
# 该表从已删除的 board_node_data.gd 迁入，只保留来源展示所需语义。
const LEGACY_NODE_TYPE_LABEL := {
	"start": "起点", "normal": "普通", "elite": "精英", "boss": "BOSS",
	"weapon": "武器", "charm": "护符", "shop": "商店", "rest": "休整",
	"treasure": "宝箱", "shrine": "神龛", "armory": "武器藏库",
}

const KIND_LABEL := {"weapon": "武器", "passive": "护符", "active": "消耗品", "skill": "技能", "boss": "首领"}
const KIND_ICON := {"weapon": "🗡", "passive": "📿", "active": "🧪", "skill": "✨", "boss": "👑"}
const SYMBOL_KIND_LABEL := {
	"damage": "伤害", "shield": "护盾", "heal": "回复", "status": "状态",
	"special": "特殊", "buff": "增益", "trash": "无效格",   # F-03：统称无效格（含未命中/废铁两来源）
}
const STATUS_LABEL := {"burn": "灼烧", "frost": "霜冻", "poison": "中毒", "holy_burn": "圣灼", "shadow_blight": "蚀影"}
const RARITY_LABEL := {"common": "普通", "uncommon": "精良", "rare": "稀有", "epic": "史诗"}
# Step 6：战利品来源与普通房间 / 棋盘节点来源分开显示，保证图鉴来源与实际获得通道一致。
const LOOT_SOURCE_LABEL := {
	"normal": "普通战利品", "elite": "精英战利品", "boss": "BOSS 战利品", "chest": "探索宝箱",
}

var _ctrl
var _stats: Dictionary = {}


func _init(ctrl) -> void:
	_ctrl = ctrl
	_load()


func _load() -> void:
	var raw = _ctrl.meta.get(META_KEY, {})
	_stats = raw.duplicate(true) if raw is Dictionary else {}
	# 自愈：只保留字典条目；非法条目丢弃（不主动删除老档其它键）。
	for p in _stats.keys():
		if not (_stats[p] is Dictionary):
			_stats.erase(p)
	_write()   # 老档缺键自动补空，便于图鉴与后续统计直接读 meta


func _write() -> void:
	_ctrl.meta[META_KEY] = _stats.duplicate(true)


func _save() -> void:
	_write()
	if _ctrl._meta_store != null:
		_ctrl._meta_store.save_meta()


func _stat(path: String) -> Dictionary:
	if not _stats.has(path) or not (_stats[path] is Dictionary):
		_stats[path] = {}
	return _stats[path]


# 只读查询：不创建空条目，避免浏览图鉴把全池写进存档。
func _read_stat(path: String) -> Dictionary:
	var st = _stats.get(path, {})
	return st if st is Dictionary else {}


# ---------------------------------------------------------------------------
# 统计写入
# ---------------------------------------------------------------------------

# 整备确认：武器/护符/技能按「被带进一局」计一次使用（G7-C 起技能也进图鉴）。
func note_equipped(weapons: Array, charms: Array, skills: Array = []) -> void:
	var changed := false
	for p in weapons:
		var st := _stat(String(p))
		st["uses"] = int(st.get("uses", 0)) + 1
		changed = true
	for p in charms:
		var st := _stat(String(p))
		st["uses"] = int(st.get("uses", 0)) + 1
		changed = true
	for p in skills:
		var st := _stat(String(p))
		st["uses"] = int(st.get("uses", 0)) + 1
		changed = true
	if changed:
		_save()


# G2-3：图鉴「首次发现」独立标记。与 meta.owned_weapons（局外解锁资格）及
# 本局仓库（本局实际拥有）三者分离：这是跨局持久的图鉴发现结果，不重复覆盖。
func note_discovered(path: String) -> void:
	if path == "":
		return
	var st := _stat(path)
	if bool(st.get("discovered", false)):
		return
	st["discovered"] = true
	_save()


# 只读：该武器是否已被图鉴记录过首次发现。
func is_discovered(path: String) -> bool:
	return bool(_read_stat(path).get("discovered", false))


# 消耗品实际消耗一次。
func note_used(path: String) -> void:
	if path == "":
		return
	var st := _stat(path)
	st["uses"] = int(st.get("uses", 0)) + 1
	_save()


# 本局结算：记录武器历史最高熟练与当时的铭印组合（只在刷新纪录时覆盖）。
func record_run(mastery) -> void:
	if mastery == null:
		return
	var changed := false
	for p in mastery.mastery:
		var pts := int(mastery.mastery[p])
		if pts <= 0:
			continue
		var path := String(p)
		var rank := int(mastery.r_level(path))
		var st := _stat(path)
		var best_pts := int(st.get("best_mastery", 0))
		var best_rank := int(st.get("best_rank", 0))
		if pts < best_pts and rank <= best_rank:
			continue
		st["best_rank"] = maxi(rank, best_rank)
		st["best_mastery"] = maxi(pts, best_pts)
		var im: Dictionary = mastery.imprints.get(path, {})
		st["forge"] = int(im.get("forge", 0))
		var tune: Dictionary = im.get("tune", {})
		st["tune"] = tune.duplicate(true) if tune is Dictionary else {}
		st["calibrate"] = int(im.get("calibrate", 0))   # G7-A S2
		st["tyrant"] = int(im.get("tyrant", 0))
		changed = true
	if changed:
		_save()


func uses_of(path: String) -> int:
	return int(_read_stat(path).get("uses", 0))


# G7-1：铸式行为条件——记录武器「本局出场」次数（每局第一房记一次，跨局累计）。
# 与熟练 R 等级解耦：G7-2 删除局内熟练后，铸式解锁不再依赖历史 R2。
func note_style_use(path: String) -> void:
	if path == "":
		return
	var st := _stat(path)
	st["style_uses"] = int(st.get("style_uses", 0)) + 1
	_save()


func style_uses_of(path: String) -> int:
	return int(_read_stat(path).get("style_uses", 0))


func best_rank_of(path: String) -> int:
	return int(_read_stat(path).get("best_rank", 0))


func best_mastery_of(path: String) -> int:
	return int(_read_stat(path).get("best_mastery", 0))


# ---------------------------------------------------------------------------
# 查询：分类列表
# ---------------------------------------------------------------------------

# 池内全部装备（含未拥有），按「已拥有优先、名称」排序；未拥有行只显示占位名。
func list_entries(kind: String) -> Array:
	if kind == "boss":
		return _boss_entries()
	var out: Array = []
	var pool: Array = _ctrl.SKILL_POOL if kind == "skill" else (_ctrl.WEAPON_POOL if kind == "weapon" else _ctrl.ITEM_POOL)
	for p in pool:
		var path := String(p)
		var res = load(path)
		if res == null:
			continue
		if kind == "weapon":
			if not (res is WeaponData):
				continue
		elif kind == "skill":
			if not (res is SkillData):
				continue
		else:
			if not (res is ItemData and String(res.category) == kind):
				continue
		var owned := _owned(path)
		out.append({
			"path": path,
			"kind": kind,
			"name": _display_name(path) if owned else "？？？",
			"owned": owned,
			"uses": uses_of(path),
			"rank": best_rank_of(path),
			"rarity": String(res.get("rarity")),
			"archived": res.get("archived") == true,
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if bool(a["owned"]) != bool(b["owned"]):
			return bool(a["owned"])
		return String(a["name"]) < String(b["name"]))
	return out


# P0-1（2026-12-28）：轻量合法池缓存。kind -> {"fp", "paths", "set"}
# 首次查询 load 一次归类；之后 owned_count / total_count 零 load()、零排序、零字典分配，
# 结果与 list_entries(kind) 的统计口径严格一致（池长度 + 首/中/尾指纹失效）。
static var _count_pool_cache: Dictionary = {}


static func _pool_fingerprint(pool: Array) -> String:
	var n := pool.size()
	if n == 0:
		return "0"
	return "%d|%s|%s|%s" % [n, String(pool[0]), String(pool[n / 2]), String(pool[n - 1])]


func _count_pool(kind: String) -> Dictionary:
	var pool: Array = _ctrl.SKILL_POOL if kind == "skill" else (_ctrl.WEAPON_POOL if kind == "weapon" else _ctrl.ITEM_POOL)
	var fp := _pool_fingerprint(pool)
	var cached: Dictionary = _count_pool_cache.get(kind, {})
	if not cached.is_empty() and String(cached.get("fp", "")) == fp:
		return cached
	var paths: Array[String] = []
	var set_d := {}
	for p in pool:
		var path := String(p)
		if set_d.has(path):
			continue
		var res = load(path)
		if res == null:
			continue
		if kind == "weapon":
			if not (res is WeaponData):
				continue
		elif kind == "skill":
			if not (res is SkillData):
				continue
		else:
			if not (res is ItemData and String(res.category) == kind):
				continue
		paths.append(path)
		set_d[path] = true
	cached = {"fp": fp, "paths": paths, "set": set_d}
	_count_pool_cache[kind] = cached
	return cached


func owned_count(kind: String) -> int:
	if kind == "boss":
		var n_b := 0
		for e in _boss_entries():
			if bool(e.get("owned", false)):
				n_b += 1
		return n_b
	var valid: Dictionary = _count_pool(kind)["set"]
	var n := 0
	for p in valid:
		if _owned(String(p)):
			n += 1
	return n


func total_count(kind: String) -> int:
	if kind == "boss":
		return 13
	return (_count_pool(kind)["paths"] as Array).size()


# ---------------------------------------------------------------------------
# 查询：详情行（UI 与测试共用）
# ---------------------------------------------------------------------------

func detail_lines(a: String, b: String = "") -> Array[String]:
	var path := b if b != "" else a
	var res = load(path)
	if res == null:
		return []
	var kind := _kind_of(res)
	if kind == "boss":
		return _boss_detail_lines(path, res)
	var out: Array[String] = []
	out.append("类别：%s · 稀有度 %s" % [
		String(KIND_LABEL.get(kind, kind)), String(RARITY_LABEL.get(String(res.get("rarity")), String(res.get("rarity"))))])
	# T3 阶段 1：归档内容保留在图鉴，明确标注，不隐藏。
	if res.get("archived") == true:
		out.append("状态：已归档（不进入新获取与匹配；已装备可完成当前跑局）")
	out.append("路线：" + _route_text(res, kind))
	out.append("机制：" + _mechanism_text(res, kind))
	var srcs := source_lines(path)
	if srcs.is_empty():
		out.append("来源：未记录（老档或尚未获取）")
	else:
		for s in srcs:
			out.append("来源：" + s)
	out.append("使用：%d 次" % uses_of(path))
	if kind == "weapon":
		var rank := best_rank_of(path)
		if rank > 0:
			out.append("熟练：历史最高 R%d · %d 点" % [rank, best_mastery_of(path)])
		else:
			out.append("熟练：暂无记录")
		out.append("铭印：" + _imprint_text(path))
	else:
		out.append("熟练 / 铭印：不适用")
	return out


# —— Sprint 6A：首领图鉴（固定 12 常规 + 第 13 席纯 ？？？ 占位；未击败零剧透）——
func _final_boss_room_path() -> String:
	for r in _ctrl.ALL_ROOMS:
		if r != null and bool(r.final_boss):
			return String(r.resource_path)
	return "res://resources/rooms/hero_shadow.tres"


func _boss_entries() -> Array:
	var out: Array = []
	var defeated: Dictionary = _ctrl.defeated_regular_boss_set()
	for p in _ctrl.regular_boss_paths():
		var path := String(p)
		var r = load(path)
		if r == null:
			continue
		var is_d := defeated.has(path)
		out.append({
			"path": path,
			"kind": "boss",
			"name": String(r.name) if is_d else "？？？",
			"owned": is_d,
			"uses": 0,
			"rank": 0,
			"is_final": false,
			"act": int(r.act) if is_d else 0,
			"element": String(r.element) if is_d else "",
		})
	var fb_path := _final_boss_room_path()
	var fb = load(fb_path)
	var f_def: bool = _ctrl.is_final_boss_defeated()
	out.append({
		"path": fb_path,
		"kind": "boss",
		"name": String(fb.name) if (f_def and fb != null) else "？？？",
		"owned": f_def,
		"uses": 0,
		"rank": 0,
		"is_final": true,
		"act": int(fb.act) if (f_def and fb != null) else 0,
		"element": String(fb.element) if (f_def and fb != null) else "",
	})
	return out


func _boss_detail_lines(path: String, res) -> Array[String]:
	var out: Array[String] = []
	var is_d := false
	if bool(res.final_boss):
		is_d = _ctrl.is_final_boss_defeated()
	else:
		is_d = _ctrl.defeated_regular_boss_set().has(path)
	if not is_d:
		return ["？？？"]
	out.append("名称：" + String(res.name))
	if bool(res.final_boss):
		out.append("幕次：终局")
	else:
		out.append("幕次：第 %d 幕" % int(res.act))
	out.append("元素：" + ElementCounter.label(String(res.element)))
	out.append("机制：" + String(res.mechanic_summary))
	var rp := String(res.boss_relic_path)
	if rp != "" and ResourceLoader.exists(rp):
		var relic = load(rp)
		if relic != null and String(relic.get("item_name")) != "":
			out.append("信物：" + String(relic.get("item_name")))
	return out


# 真实来源：meta.item_sources 的最近 3 条不同来源。
func source_lines(path: String) -> Array[String]:
	var all: Dictionary = _ctrl.meta.get("item_sources", {})
	var arr: Array = all.get(path, []) if all is Dictionary else []
	var seen := {}
	var texts: Array[String] = []
	for i in range(arr.size() - 1, -1, -1):
		var e: Dictionary = arr[i]
		var t := _source_text(e)
		if t == "" or seen.has(t):
			continue
		seen[t] = true
		texts.append(t)
		if texts.size() >= 3:
			break
	return texts


# ---------------------------------------------------------------------------
# 内部：静态描述
# ---------------------------------------------------------------------------

func _kind_of(res) -> String:
	if res is RoomData:
		return "boss"
	if res is WeaponData:
		return "weapon"
	if res is SkillData:
		return "skill"
	if res is ItemData:
		return String(res.category)
	return ""


func _owned(path: String) -> bool:
	for key in ["owned_weapons", "owned_charms", "owned_consumables", "owned_skills"]:
		var arr: Array = _ctrl.meta.get(key, [])
		if arr.has(path):
			return true
	return false


func _display_name(path: String) -> String:
	var res = load(path)
	if res is WeaponData:
		return String(res.weapon_name)
	if res is SkillData:
		return String(res.buff_name) if String(res.buff_name) != "" else path.get_file().get_basename()
	if res is ItemData:
		return String(res.item_name)
	return path.get_file().get_basename()


func _route_text(res, kind: String) -> String:
	if kind == "skill":
		var s = res.symbol
		if s == null:
			return "技能"
		var sk := String(SYMBOL_KIND_LABEL.get(String(s.kind), String(s.kind)))
		var se := ElementCounter.label(String(s.element))
		return "技能 · " + sk + (" · " + se if se != "" and se != "无" else "")
	if kind != "weapon":
		var elem := ElementCounter.label(String(res.element))
		return String(KIND_LABEL.get(kind, kind)) + (" · " + elem if elem != "" and elem != "无" else "")
	var bits: Array[String] = []
	var elem := ElementCounter.label(String(res.element))
	if elem != "" and elem != "无":
		bits.append(elem)
	var syms: Array[String] = []
	for sw in res.symbols:
		if sw == null or sw.symbol == null:
			continue
		var s = sw.symbol
		var nm := String(s.name)
		if nm == "":
			nm = String(s.label)
		var k := String(SYMBOL_KIND_LABEL.get(String(s.kind), String(s.kind)))
		syms.append("%s(%s)" % [nm, k])
		if syms.size() >= 4:
			break
	if not syms.is_empty():
		bits.append("、".join(syms))
	return " · ".join(bits) if not bits.is_empty() else "无"


func _mechanism_text(res, kind: String) -> String:
	if kind == "skill":
		# 技能没有 downside_effect 字段；只给描述，避免按 ItemData 读键报错。
		var sd := String(res.description)
		var on_hit := String(res.on_hit_text()) if res.has_method("on_hit_text") else ""
		if on_hit != "":
			return (sd + "\n" + on_hit) if sd != "" else on_hit
		return sd if sd != "" else "无"
	if kind != "weapon":
		var desc := String(res.description)
		var bits: Array[String] = []
		if desc != "":
			bits.append(desc)
		if String(res.downside_effect) != "":
			bits.append("有代价")
		return " · ".join(bits) if not bits.is_empty() else "无"
	var bits: Array[String] = []
	bits.append("攻%d" % int(res.base_power))
	bits.append("命中%d%%" % int(round(res.hit_rate * 100.0)))
	bits.append("三连×%.1f" % float(res.crit_mult))
	var pierce := bool(res.triple_pierce)
	var has_status := false
	var has_shield := false
	var has_heal := false
	for sw in res.symbols:
		if sw == null or sw.symbol == null:
			continue
		var s = sw.symbol
		if bool(s.pierce_armor):
			pierce = true
		var sk := String(s.kind)
		if sk == "status":
			has_status = true
		elif sk == "shield":
			has_shield = true
		elif sk == "heal":
			has_heal = true
	if pierce:
		bits.append("破甲")
	if has_status:
		bits.append("状态")
	if has_shield:
		bits.append("护盾")
	if has_heal:
		bits.append("回复")
	return " · ".join(bits)


func _imprint_text(path: String) -> String:
	var st := _read_stat(path)
	var bits: Array[String] = []
	var forge := int(st.get("forge", 0))
	if forge > 0:
		bits.append("锋铸×%d" % forge)
	var tune: Dictionary = st.get("tune", {})
	for sym_path in tune:
		var n := int(tune[sym_path])
		if n <= 0:
			continue
		bits.append("调律 %s×%d" % [_sym_name(String(sym_path)), n])
	var calibrate := int(st.get("calibrate", 0))
	if calibrate > 0:
		bits.append("校准×%d" % calibrate)
	var tyrant := int(st.get("tyrant", 0))
	if tyrant > 0:
		bits.append("暴虐×%d" % tyrant)
	if bits.is_empty():
		return "暂无记录"
	return " · ".join(bits)


func _sym_name(sym_path: String) -> String:
	var s = load(sym_path)
	if s is SymbolData:
		return String(s.name) if String(s.name) != "" else String(s.label)
	return sym_path.get_file().get_basename()


func _source_text(e: Dictionary) -> String:
	if e.is_empty():
		return ""
	var bits: Array[String] = []
	bits.append("ACT%d" % int(e.get("act", 1)))
	bits.append("棋盘" if String(e.get("mode", "")) == "board" else "线性")
	var loot := String(e.get("loot_source", ""))
	if loot != "":
		bits.append(String(LOOT_SOURCE_LABEL.get(loot, loot)))
	var nt := String(e.get("node_type", ""))
	if nt != "":
		bits.append(String(LEGACY_NODE_TYPE_LABEL.get(nt, nt)))
	else:
		var rk := String(e.get("room_kind", ""))
		if rk == "boss":
			bits.append("BOSS 房")
		elif rk == "elite":
			bits.append("精英房")
		elif rk == "normal":
			bits.append("普通房")
	var where := String(e.get("room", ""))
	if where == "":
		where = String(e.get("item", ""))
	if where != "":
		bits.append(where)
	return " · ".join(bits)
