class_name CircuitSystem
extends RefCounted

# ============================================================================
# 本局回路系统（G4-2，2026-11-20）
#
# 权威方案 §5.3「固有牌谱 / 本局回路双层结构」+ G4-2「回路状态、2 槽替换、
# 触发限制和来源日志」。
#
# 回路 ≠ 牌谱：牌谱由装备驱动、固有、不占槽；回路由战后三选一获得、按声明事件
# 触发、最多占 2 槽。详见 docs/G4-1_结算顺序契约_2026-11-20.md。
#
# 由 controller 在 _ready 实例化并注入：CircuitSystem.new(ctrl)。
# 首版回路定义为代码内白名单（G4-3 再扩到 ≥6 并资源化）；不做开放递归脚本。
# ============================================================================

const MAX_SLOTS := 2

# 回路定义表（G4-6 扩到 6 个，覆盖 ≥4 类组合条件：三连/状态/破甲/牌型/元素/资源）。
# event: 白名单触发事件名；payout: 赔付类型（由结算层解释，本系统只记录"该触发"）；
# limits: {spin, turn, room} 每SPIN/回合/房间上限；chain: 是否允许由追加结果再次触发。
const DEFINITIONS: Dictionary = {
	"circuit_triple_echo": {
		"name": "三连回响", "event": "triple", "target": "damage",
		"payout": "bonus_damage", "limits": {"spin": 1, "turn": 2, "room": 8}, "chain": false,
		"combo_class": "triple", "desc": "同族三连时追加一次固定伤害回响",
		"lv1": {"bonus": 5.0}, "lv2": {"bonus": 8.0},
		"lv2_desc": "同族三连时追加 8 点固定伤害回响（Lv1 为 5）",
	},
	"circuit_status_react": {
		"name": "状态反应", "event": "status_applied", "target": "status",
		"payout": "extra_stack", "limits": {"spin": 1, "turn": 3, "room": 10}, "chain": false,
		"combo_class": "status", "desc": "施加状态时额外叠一层",
		"lv1": {"stacks": 1.0}, "lv2": {"stacks": 2.0},
		"lv2_desc": "施加状态时额外叠 2 层（Lv1 为 1 层）",
	},
	"circuit_armor_break": {
		"name": "破甲余波", "event": "armor_break", "target": "damage",
		"payout": "pierce_damage", "limits": {"spin": 1, "turn": 1, "room": 5}, "chain": false,
		"combo_class": "break", "desc": "破甲时追加穿透伤害",
		"lv1": {"pierce": 4.0}, "lv2": {"pierce": 6.0},
		"lv2_desc": "破甲时追加 6 点穿透伤害（Lv1 为 4）",
	},
	"circuit_pair": {
		"name": "对子赔付", "event": "pair", "target": "damage",
		"payout": "pair_bonus", "limits": {"spin": 1, "turn": 2, "room": 8}, "chain": false,
		"combo_class": "pattern", "desc": "恰好一对同族伤害时追加 35% 效能（不与三连同时触发）",
		"lv1": {"ratio": 0.35}, "lv2": {"ratio": 0.50},
		"lv2_desc": "恰好一对同族伤害时追加 50% 效能（Lv1 为 35%）",
	},
	"circuit_tri_color": {
		"name": "异色协奏", "event": "tri_color", "target": "damage",
		"payout": "tri_color_pierce", "limits": {"spin": 1, "turn": 2, "room": 6}, "chain": false,
		"combo_class": "element", "desc": "三列三种不同有效元素时追加本次伤害 20% 穿透",
		"lv1": {"ratio": 0.20}, "lv2": {"ratio": 0.30},
		"lv2_desc": "三列三种不同有效元素时追加本次伤害 30% 穿透（Lv1 为 20%）",
	},
	"circuit_damage_shield": {
		"name": "攻守转换", "event": "damage_and_shield", "target": "damage",
		"payout": "damage_shield_pierce", "limits": {"spin": 1, "turn": 2, "room": 6}, "chain": false,
		"combo_class": "resource", "desc": "同 SPIN 同时产生伤害与护盾时追加护盾 30% 穿透",
		"lv1": {"ratio": 0.30}, "lv2": {"ratio": 0.45},
		"lv2_desc": "同 SPIN 同时产生伤害与护盾时追加护盾 45% 穿透（Lv1 为 30%）",
	},
	"circuit_cross_elem": {
		"name": "跨界回响", "event": "cross_elem", "target": "damage",
		"payout": "cross_elem", "limits": {"spin": 1, "turn": 2, "room": 30}, "chain": false,
		"combo_class": "element", "desc": "触发跨元素牌谱（W08/W10~W14）时追加 6 护盾并造成 8 点穿透追击",
		"lv1": {"shield": 6.0, "pierce": 8.0}, "lv2": {"shield": 10.0, "pierce": 14.0},
		"lv2_desc": "触发跨元素牌谱时追加 10 护盾并造成 14 点穿透追击（Lv1 为 6/8）",
	},
	"circuit_status_burst": {
		"name": "异况迸发", "event": "status_burst", "target": "status",
		"payout": "status_burst", "limits": {"spin": 1, "turn": 1, "room": 30}, "chain": false,
		"combo_class": "status", "desc": "敌燃烧+中毒+霜冻总层数≥6 时，每次攻击结算额外造成 6 点穿透跳伤（不消层）",
		"lv1": {"pierce": 6.0, "threshold": 6.0}, "lv2": {"pierce": 11.0, "threshold": 6.0},
		"lv2_desc": "敌三种异常总层数≥6 时额外造成 11 点穿透跳伤（Lv1 为 6）",
	},
	"circuit_full_block_counter": {
		"name": "铁壁反震", "event": "full_block", "target": "defense",
		"payout": "full_block", "limits": {"turn": 4, "room": 30}, "chain": false,
		"combo_class": "resource", "desc": "敌方直接攻击被护盾完全挡下（生命无损）时反弹 8 点穿透伤害",
		"lv1": {"damage": 8.0}, "lv2": {"damage": 14.0},
		"lv2_desc": "敌方直接攻击被完全挡下时反弹 14 点穿透伤害（Lv1 为 8）",
	},
	"circuit_low_hp_crit": {
		"name": "背水锐击", "event": "low_hp_crit", "target": "damage",
		"payout": "low_hp_crit", "limits": {}, "chain": false,
		"combo_class": "pattern", "desc": "玩家生命≤50% 时，每次 SPIN 第 1 个有效伤害格必暴（倍率额外 +0）",
		"lv1": {"crit_bonus": 0.0}, "lv2": {"crit_bonus": 0.25},
		"lv2_desc": "生命≤50% 时每次 SPIN 第 1 个有效伤害格必暴且暴伤倍率额外 +0.25（Lv1 无额外加成）",
	},
	"circuit_ward_reflect": {
		"name": "元素护幕反制", "event": "ward_reflect", "target": "status",
		"payout": "ward_reflect", "limits": {"turn": 2, "room": 30}, "chain": false,
		"combo_class": "element", "desc": "元素护幕减伤触发时反制：火/冰/毒附 1 层对应异常，光回 4 HP，暗造成 6 穿透",
		"lv1": {"stacks": 1.0, "heal": 4.0, "pierce": 6.0}, "lv2": {"stacks": 2.0, "heal": 7.0, "pierce": 10.0},
		"lv2_desc": "元素护幕减伤触发时：火/冰/毒附 2 层异常，光回 7 HP，暗造成 10 穿透（Lv1 为 1 层/4/6）",
	},
	"circuit_multi_weapon": {
		"name": "双兵共鸣", "event": "multi_weapon", "target": "damage",
		"payout": "multi_weapon", "limits": {}, "chain": false,
		"combo_class": "weapon", "desc": "同 SPIN 同时落定主手与副手武器的有效符号时，本回合常规伤害 +15%",
		"lv1": {"ratio": 0.15}, "lv2": {"ratio": 0.25},
		"lv2_desc": "同 SPIN 同时落定主手与副手武器有效符号时常规伤害 +25%（Lv1 为 15%）",
	},
}

const SAVE_KEY_INVENTORY := "circuit_inventory"   # lobby_data.json：全部拥有
const SAVE_KEY_EQUIPPED := "circuit_equipped"      # lobby_data.json：当前装备（≤2）

var _ctrl: DuelController
var inventory: Array[String] = []        # 本局拥有的回路 id（仓库）
var equipped: Array[String] = []         # 当前装备（最多 MAX_SLOTS）
var levels: Dictionary = {}              # 回路 id → 本局等级（1 或 2；Sprint 3A）
# 存档持久化开关：由 DuelController 读档后打开；打开后 acquire/equip/unequip 自动写回 lobby_data。
# 关闭时（默认）只改运行态，供纯逻辑测试与候选表导出使用。
var persist_enabled := false
var log: Array[Dictionary] = []           # 来源日志：每次触发记录 {id, event, spin, turn, room, acked}
var _count_spin: Dictionary = {}          # id → 本SPIN触发次数
var _count_turn: Dictionary = {}          # id → 本回合触发次数
var _count_room: Dictionary = {}          # id → 本房间触发次数
var _resolving := false                   # 递归防护：结算追加结果时不再触发回路


func _init(ctrl: DuelController) -> void:
	_ctrl = ctrl


# ---------------------------------------------------------------------------
# 仓库与 2 槽
# ---------------------------------------------------------------------------

func acquire(id: String) -> bool:
	if not DEFINITIONS.has(id) or inventory.has(id):
		return false
	inventory.append(id)
	_persist()
	return true


func equip(id: String, replace_id: String = "") -> Dictionary:
	"""装备回路。槽未满直接装；槽满须指定 replace_id（必须在 equipped 中）。
	返回 {ok: bool, reason: String}。"""
	if not inventory.has(id):
		return _fail("not_in_inventory")
	if equipped.has(id):
		return _fail("already_equipped")
	if equipped.size() < MAX_SLOTS:
		equipped.append(id)
		_persist()
		return _ok()
	if replace_id.is_empty() or not equipped.has(replace_id):
		return _fail("need_replace")
	equipped[equipped.find(replace_id)] = id
	_persist()
	return _ok()


func unequip(id: String) -> bool:
	if not equipped.has(id):
		return false
	equipped.erase(id)
	_persist()
	return true


# ---------------------------------------------------------------------------
# 触发与限制
# ---------------------------------------------------------------------------

# 尝试触发某事件。返回本次"应触发"的回路 id 数组（结算层据此应用 payout）。
# 只响应白名单原始事件；递归防护期间直接返回空。
func try_trigger(event: String) -> Array[String]:
	if _resolving or event.is_empty():
		return []
	var fired: Array[String] = []
	for id in equipped:
		if not DEFINITIONS.has(id):
			continue
		var def: Dictionary = DEFINITIONS[id]
		if String(def["event"]) != event:
			continue
		if not _within_limits(id, def):
			continue
		_bump(id)
		fired.append(id)
		log.append({"id": id, "event": event,
			"spin": int(_count_spin.get(id, 0)), "turn": int(_count_turn.get(id, 0)),
			"room": int(_count_room.get(id, 0))})
	return fired


# 在结算层应用回路追加结果时调用：期间 try_trigger 不再触发（防自触发/递归）。
func begin_resolve() -> void:
	_resolving = true


func end_resolve() -> void:
	_resolving = false


func _within_limits(id: String, def: Dictionary) -> bool:
	var limits: Dictionary = def.get("limits", {})
	if limits.has("spin") and int(_count_spin.get(id, 0)) >= int(limits["spin"]):
		return false
	if limits.has("turn") and int(_count_turn.get(id, 0)) >= int(limits["turn"]):
		return false
	if limits.has("room") and int(_count_room.get(id, 0)) >= int(limits["room"]):
		return false
	return true


func _bump(id: String) -> void:
	_count_spin[id] = int(_count_spin.get(id, 0)) + 1
	_count_turn[id] = int(_count_turn.get(id, 0)) + 1
	_count_room[id] = int(_count_room.get(id, 0)) + 1


# ---------------------------------------------------------------------------
# 生命周期重置（与 controller 阶段对齐）
# ---------------------------------------------------------------------------

func reset_spin() -> void:
	_count_spin.clear()


func reset_turn() -> void:
	_count_turn.clear()
	reset_spin()


func reset_room() -> void:
	_count_room.clear()
	reset_turn()


func reset_run() -> void:
	inventory.clear()
	equipped.clear()
	levels.clear()
	log.clear()
	reset_room()


# ---------------------------------------------------------------------------
# 存档持久化（I7 GAP2，2026-11-30）
# ---------------------------------------------------------------------------
# lobby_data.json 只追加两个字段，不覆盖其它大厅数据；旧档缺字段按空处理。
# 读档校验：id 合法、去重、equipped ⊆ inventory、equipped ≤ MAX_SLOTS；
# 损坏项被丢弃并记录（Debug.warn），修正后的状态写回磁盘。

func to_save() -> Dictionary:
	return {
		"inventory": _valid_ids(inventory),
		"equipped": _valid_ids(equipped),
	}


# 新一局开始：清运行态（触发计数/日志），再从大厅存档恢复仓库与装备。
# 与 reset_run 的区别：后者是纯清零（供测试/导出），本方法保留跨局持久化的回路。
func restore_for_run() -> Dictionary:
	levels.clear()
	log.clear()
	reset_room()
	return load_from_lobby()


func save_to_lobby(flush: bool = true) -> Dictionary:
	var lb: Dictionary = SaveSystem.load_lobby_data()
	var snap := to_save()
	lb[SAVE_KEY_INVENTORY] = snap["inventory"]
	lb[SAVE_KEY_EQUIPPED] = snap["equipped"]
	SaveSystem.save_lobby_data(lb)
	if flush:
		SaveSystem.flush_lobby_data()
	return snap


func load_from_lobby() -> Dictionary:
	return load_from_save(SaveSystem.load_lobby_data())


# 从任意存档字典恢复（dictionary 可为空/缺字段/损坏）；返回 {ok, repaired, repairs}。
func load_from_save(data: Dictionary) -> Dictionary:
	var repairs: Array[String] = []
	var had_inv: bool = data.has(SAVE_KEY_INVENTORY)
	var had_eq: bool = data.has(SAVE_KEY_EQUIPPED)
	var inv: Array[String] = _sanitize_ids(data.get(SAVE_KEY_INVENTORY, []), "inventory", repairs)
	var eq_raw: Array[String] = _sanitize_ids(data.get(SAVE_KEY_EQUIPPED, []), "equipped", repairs)
	var eq: Array[String] = []
	for id in eq_raw:
		if not inv.has(id):
			repairs.append("equipped_not_in_inventory:" + id)
			continue
		eq.append(id)
	if eq.size() > MAX_SLOTS:
		repairs.append("equipped_over_cap:%d" % eq.size())
		while eq.size() > MAX_SLOTS:
			eq.remove_at(eq.size() - 1)
	inventory.clear()
	inventory.assign(inv)
	equipped.clear()
	equipped.assign(eq)
	if not repairs.is_empty():
		Debug.warn("CircuitSystem: 回路存档已修正 - " + "; ".join(repairs))
		# 有原始字段才写回；旧档完全缺字段时保持“空”且不新增键。
		if had_inv or had_eq:
			save_to_lobby(true)
	return {"ok": true, "repaired": not repairs.is_empty(), "repairs": repairs}


func _persist() -> void:
	if persist_enabled:
		save_to_lobby(true)


func _valid_ids(src: Array) -> Array:
	var out: Array = []
	for v in src:
		var id := String(v)
		if DEFINITIONS.has(id) and not out.has(id):
			out.append(id)
	return out


func _sanitize_ids(raw, field: String, repairs: Array[String]) -> Array[String]:
	var out: Array[String] = []
	if not (raw is Array):
		repairs.append("%s_not_array" % field)
		return out
	for v in raw:
		var id := String(v)
		if not DEFINITIONS.has(id):
			repairs.append("%s_unknown:%s" % [field, id])
			continue
		if out.has(id):
			repairs.append("%s_duplicate:%s" % [field, id])
			continue
		out.append(id)
	return out


# ---------------------------------------------------------------------------
# 查询（构筑摘要 / 调试）
# ---------------------------------------------------------------------------

func definition(id: String) -> Dictionary:
	return DEFINITIONS.get(id, {})


func lv_of(id: String) -> int:
	if not DEFINITIONS.has(id):
		return 1
	return clampi(int(levels.get(id, 1)), 1, 2)


func upgrade(id: String) -> bool:
	if not equipped.has(id) or lv_of(id) >= 2:
		return false
	levels[id] = 2
	return true


func value_of(id: String, key: String, default_val: float = 0.0) -> float:
	var def: Dictionary = DEFINITIONS.get(id, {})
	var bucket: String = "lv2" if lv_of(id) >= 2 else "lv1"
	var tbl: Dictionary = def.get(bucket, {})
	if tbl.has(key):
		return float(tbl[key])
	var alt: Dictionary = def.get("lv1", {})
	return float(alt.get(key, default_val))


func reset_lv_for_test() -> void:
	levels.clear()


# G4-4 可达性：该回路声明的事件在当前构筑下是否"可能产生"。
# 与"本回合是否已触发"不同——可达性是构筑层判定，用于过滤"合法展示但整局无法触发"的死回路。
# 返回 {ok: bool, reason: String}。
func is_reachable(id: String) -> Dictionary:
	var def: Dictionary = DEFINITIONS.get(id, {})
	if def.is_empty():
		return {"ok": false, "reason": "unknown_id"}
	if _ctrl == null:
		return {"ok": false, "reason": "no_controller"}
	var event: String = String(def.get("event", ""))
	var reason: String = _event_source_reason(event)
	if reason.is_empty():
		return {"ok": true, "reason": ""}
	return {"ok": false, "reason": reason}


# 事件源可达性判定：当前构筑是否具备产生该事件的条件。
# 三连→需某符号族格数≥3；状态→需 status 类符号；破甲→需破甲机制或重武器三连。
func _event_source_reason(event: String) -> String:
	var pool: Array = _ctrl.pool_items if _ctrl.pool_items != null else []
	if pool.is_empty():
		return "event_unreachable:empty_pool"
	match event:
		"triple":
			# 任一符号族的聚合格数 ≥3（用基础权重 round，与 cells_for 同口径）
			var agg: Dictionary = {}
			for it in pool:
				if not (it is Dictionary):
					continue
				for s in it.get("syms", []):
					if not (s is Array) or s.is_empty() or s[0] == null:
						continue
					var key: String = String(s[0].resource_path) + "|" + String(s[2])
					agg[key] = float(agg.get(key, 0.0)) + maxf(0.0, float(s[1]))
			for k in agg:
				if ReelSystem.cells_for(float(agg[k])) >= 3:
					return ""
			return "event_unreachable:no_triple_source"
		"status_applied":
			for it in pool:
				if not (it is Dictionary):
					continue
				for s in it.get("syms", []):
					if not (s is Array) or s.is_empty() or s[0] == null:
						continue
					if String(s[0].kind) == "status" and float(s[1]) > 0.0:
						return ""
			# 阶段 3：状态符号已全部离池；迁移后的武器（status_migrated）与
			# 带 on_hit_status 的技能仍会在命中时施加状态，同样构成状态事件源。
			for wp in _ctrl.selected_loadout:
				var wd = load(wp)
				if wd != null and bool(wd.get("status_migrated")) and float(wd.get("status_chance")) > 0.0:
					return ""
			for sk in _ctrl.selected_skills:
				var sd = load(sk)
				if sd != null and String(sd.get("on_hit_status")) != "" and int(sd.get("on_hit_status_stacks")) > 0:
					return ""
			return "event_unreachable:no_status_source"
		"armor_break":
			# 破甲机制武器（_item_pierce_map 有 true）或重武器三连（选 >=3 格的重武器符号）
			for k in _ctrl._item_pierce_map:
				if bool(_ctrl._item_pierce_map[k]):
					return ""
			# 重武器三连兜底：有重武器 archetype 的符号族 ≥3 格
			for it in pool:
				if not (it is Dictionary):
					continue
				for s in it.get("syms", []):
					if not (s is Array) or s.size() < 4 or s[0] == null:
						continue
					var wid: String = String(s[3]) if s.size() > 3 else ""
					if wid != "" and int(_ctrl._source_archetype_map.get(wid, -1)) == WeaponData.Archetype.HEAVY \
						and ReelSystem.cells_for(float(s[1])) >= 3:
						return ""
			return "event_unreachable:no_pierce_source"
		"pair":
			# 2026-11-21 修复对子可达性 false negative（评审裁定保持真实结算语义）：
			# 真实 combat_system._has_pair_damage 的条件是「某 damage 族恰 2 格 + 另一个不同的有效符号族 ≥1 格」，
			# 第三符号不限 kind（状态/护盾亦可，卡面未要求必须是伤害）。
			# 旧构筑层判定只看「≥2 个 damage 族」，会漏报「damage 对子 + status/shield 第三符号」的构筑。
			# 新判定与真实语义对齐：≥1 个 damage 族（可凑成一对）+ ≥1 个与之不同的任意有效符号族。
			var families := {}          # 所有有效符号族（任意 kind）
			var damage_families := {}   # damage 符号族
			for it in pool:
				if not (it is Dictionary):
					continue
				for s in it.get("syms", []):
					if not (s is Array) or s.is_empty() or s[0] == null:
						continue
					if float(s[1]) <= 0.0:
						continue
					var key: String = String(s[0].resource_path)
					families[key] = true
					if String(s[0].kind) == "damage":
						damage_families[key] = true
			var has_pair_base := not damage_families.is_empty()
			var has_third := false
			for dk in damage_families:
				# 存在一个与某 damage 族不同的有效族（任意 kind）即可作第三符号
				for fk in families:
					if String(fk) != String(dk):
						has_third = true
						break
				if has_third:
					break
			return "" if has_pair_base and has_third else "event_unreachable:no_pair_source"
		"tri_color":
			# 至少 3 种不同有效元素（排除 none）
			var elems := {}
			for it in pool:
				if not (it is Dictionary):
					continue
				for s in it.get("syms", []):
					if not (s is Array) or s.is_empty() or s[0] == null:
						continue
					var e: String = String(s[2])
					if e != "none" and e != "" and float(s[1]) > 0.0:
						elems[e] = true
			return "" if elems.size() >= 3 else "event_unreachable:no_tri_color_source"
		"damage_and_shield":
			# 同时有 damage 符号与 shield/heal 符号
			var has_dmg := false
			var has_def := false
			for it in pool:
				if not (it is Dictionary):
					continue
				for s in it.get("syms", []):
					if not (s is Array) or s.is_empty() or s[0] == null:
						continue
					var kd: String = String(s[0].kind)
					if float(s[1]) <= 0.0:
						continue
					if kd == "damage":
						has_dmg = true
					if kd == "shield" or kd == "heal":
						has_def = true
			return "" if has_dmg and has_def else "event_unreachable:no_damage_shield_source"
		"cross_elem":
			var elems2 := {}
			for it in pool:
				if not (it is Dictionary):
					continue
				for s in it.get("syms", []):
					if s is Array and not s.is_empty() and s[0] != null and float(s[1]) > 0.0:
						var e2: String = String(s[2])
						if e2 != "none" and e2 != "":
							elems2[e2] = true
			return "" if elems2.size() >= 2 else "event_unreachable:no_cross_elem_source"
		"status_burst", "full_block", "low_hp_crit", "ward_reflect", "multi_weapon":
			return ""
		_:
			return "event_unreachable:unknown_event"
	return ""


# G4-4/G4-6 可达性报告：所有回路的当前可达状态 + 门槛汇总，供 G4-6 验收与构筑摘要。
func reachability_report() -> Dictionary:
	var out: Dictionary = {}
	var classes := {}
	var reachable_count := 0
	for id in DEFINITIONS:
		var r: Dictionary = is_reachable(id)
		var def: Dictionary = DEFINITIONS[id]
		var cc: String = String(def.get("combo_class", "other"))
		classes[cc] = true
		if bool(r["ok"]):
			reachable_count += 1
		out[id] = {
			"reachable": bool(r["ok"]),
			"reason": String(r["reason"]),
			"owned": inventory.has(id),
			"equipped": equipped.has(id),
			"combo_class": cc,
		}
	return {
		"circuits": out,
		"total": DEFINITIONS.size(),
		"combo_classes": classes.keys(),
		"combo_class_count": classes.size(),
		"reachable_count": reachable_count,
	}


func why_not_triggered(id: String) -> String:
	"""G4-4 调试信息：为什么该回路当前未触发（可达性优先于上限与等待事件）。"""
	if not equipped.has(id):
		return "not_equipped"
	var def: Dictionary = DEFINITIONS.get(id, {})
	if def.is_empty():
		return "unknown_id"
	# 可达性优先：事件源构不成的死回路，比"等待事件"更根本
	var reach: Dictionary = is_reachable(id)
	if not bool(reach["ok"]):
		return String(reach["reason"])
	var limits: Dictionary = def.get("limits", {})
	if limits.has("spin") and int(_count_spin.get(id, 0)) >= int(limits["spin"]):
		return "spin_limit"
	if limits.has("turn") and int(_count_turn.get(id, 0)) >= int(limits["turn"]):
		return "turn_limit"
	if limits.has("room") and int(_count_room.get(id, 0)) >= int(limits["room"]):
		return "room_limit"
	return "waiting_for_event:" + String(def["event"])


func _ok() -> Dictionary:
	return {"ok": true, "reason": ""}


func _fail(reason: String) -> Dictionary:
	return {"ok": false, "reason": reason}
