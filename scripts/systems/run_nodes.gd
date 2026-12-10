extends RefCounted

# ============================================================================
# RunNodes — 房间节点状态机（体验单 2026-12-10 B 组骨架，纯数据，无 UI）
#
# 结构（每幕 10 节点）：
#   1..8  岔路（choice，三选一）
#   9     营地（camp，固定，不可被候选替换）
#   10    Boss（boss，固定）
#   三幕之后追加最终 Boss（沿用 run_include_final_boss 的现有流程）。
#
# 本提交只落骨架与开关：节点序列、当前节点、推进接口、序列化占位。
# 候选生成/配额、精英延后与强制、准备岔路在后续提交补齐；
# run_node_mode 默认关闭，关闭时本文件不会被创建。
# ============================================================================

const NODES_PER_ACT := 10
const CHOICE_NODES := 8
const CAMP_NODE := 9
const BOSS_NODE := 10
const ELITES_PER_ACT := 2
const CANDIDATE_MAX := 3

const DUTY_RNG_XOR := 0x0D07
const SPECIAL_RNG_XOR := 0x5A17
const NORMAL_DUTY_SEQ: Array[String] = ["base", "build", "operation"]
const ELITE_DUTY_SEQ: Array[String] = ["output", "operation"]

var _ctrl

var act := 1
var index := 1                       # 当前节点 1..10；11 = 本幕已走完
var nodes: Array = []                # 本幕 10 个节点（营地/Boss 固定）
var used: Dictionary = {"shop": 0, "chest": 0, "event": 0, "camp_candidate": 0}
var act_elites: Array = []           # 本幕 2 只精英（room_path，顺序 = output → operation）
var pending: Array = []              # 尚未打完的精英（保留同一只，不重掷）
var used_elites: Array = []          # 整局已用精英（同一只整局只出现一次）
var _events_used: Array = []         # 整局已用事件 id（同一事件不重复）
var _normal_slot := 0                # 普通战职责槽序号（base→build→operation）

var _rng_duty := RandomNumberGenerator.new()
var _rng_special := RandomNumberGenerator.new()


func _init(ctrl) -> void:
	_ctrl = ctrl
	var seed_v: int = 1
	if _ctrl != null:
		seed_v = maxi(1, int(_ctrl.shop_run_seed))
	_rng_duty.seed = maxi(1, seed_v ^ DUTY_RNG_XOR)
	_rng_special.seed = maxi(1, seed_v ^ SPECIAL_RNG_XOR)


func reset_run() -> void:
	act = 1
	index = 1
	nodes = []
	used = {"shop": 0, "chest": 0, "event": 0, "camp_candidate": 0}
	act_elites = []
	pending = []
	used_elites = []
	_events_used = []
	_normal_slot = 0


# ---------------------------------------------------------------------------
# 骨架
# ---------------------------------------------------------------------------

func begin_act(a: int) -> bool:
	if _ctrl == null:
		return false
	act = maxi(1, a)
	index = 1
	nodes = _make_nodes(act)
	used = {"shop": 0, "chest": 0, "event": 0, "camp_candidate": 0}
	_normal_slot = 0
	act_elites = []
	pending = []
	return true


func _make_nodes(a: int) -> Array:
	var out: Array = []
	for i in range(1, NODES_PER_ACT + 1):
		var kind := "choice"
		if i == CAMP_NODE:
			kind = "camp"
		elif i == BOSS_NODE:
			kind = "boss"
		out.append({
			"index": i,
			"act": a,
			"kind": kind,
			"resolved_room": "",
			"candidates": [],
			"chosen": -1,
			"frozen": kind != "choice",
		})
	return out


func current_node() -> Dictionary:
	if index < 1 or index > nodes.size():
		return {}
	return nodes[index - 1]


func is_choice_node() -> bool:
	var n := current_node()
	return not n.is_empty() and String(n.get("kind", "")) == "choice"


func act_done() -> bool:
	return index > NODES_PER_ACT


func candidates() -> Array:
	var n := current_node()
	if n.is_empty():
		return []
	if String(n.get("kind", "")) != "choice":
		return []
	return (n.get("candidates", []) as Array).duplicate(true)


func pending_candidates() -> Array:
	return candidates()


# ---------------------------------------------------------------------------
# 选择 / 推进
# ---------------------------------------------------------------------------

func choose(i: int) -> Dictionary:
	var n := current_node()
	if n.is_empty() or String(n.get("kind", "")) != "choice":
		return {}
	var cands: Array = candidates()
	if i < 0 or i >= cands.size():
		return {}
	if int(n.get("chosen", -1)) >= 0:
		return (cands[int(n["chosen"])] as Dictionary).duplicate(true)
	n["chosen"] = i
	return (cands[i] as Dictionary).duplicate(true)


# 结算当前节点并前进到下一点；到达 Boss 之后 index=11（本幕结束）。
func advance() -> bool:
	var n := current_node()
	if n.is_empty():
		return false
	if String(n.get("kind", "")) == "choice":
		var idx := int(n.get("chosen", -1))
		if idx < 0:
			return false   # 未选择不可推进
	if index >= NODES_PER_ACT:
		index = NODES_PER_ACT + 1
		return true
	index += 1
	return true


# ---------------------------------------------------------------------------
# 序列化（E 组骨架）：节点状态；候选随后续提交补入
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"act": act,
		"index": index,
		"used": used.duplicate(true),
		"elites": act_elites.duplicate(),
		"pending": pending.duplicate(),
		"used_elites": used_elites.duplicate(),
		"events_used": _events_used.duplicate(),
		"normal_slot": _normal_slot,
	}


func from_dict(state: Dictionary, frozen_candidates: Array) -> bool:
	if state.is_empty():
		return false
	act = maxi(1, int(state.get("act", 1)))
	index = clampi(int(state.get("index", 1)), 1, NODES_PER_ACT + 1)
	var u = state.get("used", {})
	used = (u as Dictionary).duplicate(true) if u is Dictionary else {"shop": 0, "chest": 0, "event": 0, "camp_candidate": 0}
	act_elites = _str_array(state.get("elites", []))
	pending = _str_array(state.get("pending", []))
	used_elites = _str_array(state.get("used_elites", []))
	_events_used = _str_array(state.get("events_used", []))
	_normal_slot = int(state.get("normal_slot", 0))
	nodes = _make_nodes(act)
	var n := current_node()
	if not n.is_empty() and String(n.get("kind", "")) == "choice":
		n["candidates"] = _deep(frozen_candidates)
		n["frozen"] = true
	return true


func restored_candidates() -> Array:
	var n := current_node()
	if n.is_empty():
		return []
	return (n.get("candidates", []) as Array).duplicate(true)


static func _str_array(v) -> Array:
	var out: Array = []
	if v is Array:
		for x in v:
			out.append(String(x))
	return out


static func _deep(v):
	if v is Dictionary:
		var d := {}
		for k in v:
			d[String(k)] = _deep(v[k])
		return d
	if v is Array:
		var a: Array = []
		for x in v:
			a.append(_deep(x))
		return a
	return v
