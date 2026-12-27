extends RefCounted

# ============================================================================
# RunNodes — 十节点单带转轮状态机（2026-12-27）
# 每幕：普1(enemy_reel) → 普2(enemy_reel) → 特A(special_reel) → 普3(enemy_reel)
#       → 精1(elite/output) → 特B(special_reel) → 普4(enemy_reel)
#       → 精2(elite/operation) → 营地(camp) → Boss(boss)
# 固定 7 战 = 4 普通 + 2 精英 + 1 Boss；每幕 4 次敌人转轮 + 2 次特殊房转轮。
# 随机流：_rng_duty（精英抽取，^0x0D07）、_rng_special（特殊房不可变载荷，^0x5A17）、
#         _rng_route（路线条带洗牌与初始相位，^0x5E17）。旋转/停轮不消费任何 RNG。
# ============================================================================

const NODES_PER_ACT := 10
const OPENING_NODE := 1
const SPECIAL_A_NODE := 3
const SPECIAL_B_NODE := 6
const CAMP_NODE := 9
const BOSS_NODE := 10
const ENEMY_REEL_NODES: Array[int] = [1, 2, 4, 7]
const SPECIAL_REEL_NODES: Array[int] = [3, 6]
const ELITE_NODES: Array[int] = [5, 8]
const ELITES_PER_ACT := 2
const NORMALS_PER_ACT := 4
const SPECIAL_KINDS: Array[String] = ["shop", "event", "chest"]

const NORMAL_WEIGHTS_BY_NODE := {
	1: {"base": 4, "build": 2, "operation": 1},
	2: {"base": 2, "build": 3, "operation": 2},
	4: {"base": 1, "build": 2, "operation": 4},
	7: {"base": 0, "build": 2, "operation": 4},
}
const ELITE_DUTY_BY_NODE := {5: "output", 8: "operation"}

const DUTY_RNG_XOR := 0x0D07
const SPECIAL_RNG_XOR := 0x5A17
const ROUTE_REEL_RNG_XOR := 0x5E17

const RouteReelScript = preload("res://scripts/systems/route_reel.gd")
const EventRuntimeScript = preload("res://scripts/events/event_runtime.gd")

var _ctrl

var act := 1
var index := 1                       # 当前节点 1..10；11 = 本幕已走完
var nodes: Array = []
var used: Dictionary = {"normal": 0, "shop": 0, "chest": 0, "event": 0}
var act_elites: Array = []
var used_elites: Array = []
var used_normals: Array = []         # 只在普通战胜利完成并 advance() 时登记
var _events_used: Array = []
var _events_seen: Array = []
var entered_specials: Array = []     # 本幕已实际进入的特殊房类型
var act_special_cache: Dictionary = {}   # 本幕冻结的不可变载荷 {shop/event/chest: Dictionary}
var _special_cache_frozen: bool = false
var route_reel = null                # 当前节点 RouteReel 实例（或 null）
var route_obs: Array = []             # 只读观测：每转轮节点的条带出现、停中结果、停轮耗时与转速（不参与结算）

var _rng_duty := RandomNumberGenerator.new()
var _rng_special := RandomNumberGenerator.new()
var _rng_route := RandomNumberGenerator.new()
var _rng_duty_seed := 1
var _rng_special_seed := 1
var _rng_route_seed := 1


func _init(ctrl) -> void:
	_ctrl = ctrl
	var seed_v := 1
	if _ctrl != null and _ctrl.get("shop_run_seed") != null:
		seed_v = maxi(1, int(_ctrl.shop_run_seed))
	_rng_duty_seed = maxi(1, seed_v ^ DUTY_RNG_XOR)
	_rng_special_seed = maxi(1, seed_v ^ SPECIAL_RNG_XOR)
	_rng_route_seed = maxi(1, seed_v ^ ROUTE_REEL_RNG_XOR)
	_rng_duty.seed = _rng_duty_seed
	_rng_special.seed = _rng_special_seed
	_rng_route.seed = _rng_route_seed


func reset_run() -> void:
	act = 1
	index = 1
	nodes = []
	used = {"normal": 0, "shop": 0, "chest": 0, "event": 0}
	act_elites = []
	used_elites = []
	used_normals = []
	_events_used = []
	_events_seen = []
	entered_specials = []
	act_special_cache = {}
	_special_cache_frozen = false
	route_reel = null


func begin_act(a: int) -> bool:
	if _ctrl == null:
		return false
	act = maxi(1, a)
	index = 1
	nodes = _make_nodes(act)
	used = {"normal": 0, "shop": 0, "chest": 0, "event": 0}
	act_elites = _pick_act_elites()
	_events_seen = []
	entered_specials = []
	act_special_cache = {}
	_special_cache_frozen = false
	route_reel = null
	return true


static func kind_for_node(i: int) -> String:
	if ENEMY_REEL_NODES.has(i):
		return "enemy_reel"
	if SPECIAL_REEL_NODES.has(i):
		return "special_reel"
	if ELITE_NODES.has(i):
		return "elite"
	if i == CAMP_NODE:
		return "camp"
	if i == BOSS_NODE:
		return "boss"
	return ""


static func is_reel_kind(kind: String) -> bool:
	return kind == "enemy_reel" or kind == "special_reel"


static func needs_choice(kind: String) -> bool:
	return is_reel_kind(kind)


func _make_nodes(a: int) -> Array:
	var out: Array = []
	for i in range(1, NODES_PER_ACT + 1):
		var kind := kind_for_node(i)
		var duty := ""
		if ELITE_DUTY_BY_NODE.has(i):
			duty = String(ELITE_DUTY_BY_NODE[i])
		out.append({
			"index": i,
			"act": a,
			"kind": kind,
			"duty": duty,
			"resolved_room": "",
			"chosen": -1,
			"entered": false,
			"frozen": not is_reel_kind(kind),
		})
	return out


func current_node() -> Dictionary:
	if index < 1 or index > nodes.size():
		return {}
	return nodes[index - 1]


func is_choice_node() -> bool:
	var n := current_node()
	return not n.is_empty() and is_reel_kind(String(n.get("kind", "")))


func is_reel_node() -> bool:
	return is_choice_node()


func act_done() -> bool:
	return index > NODES_PER_ACT


# 当前节点转轮是否必须实际旋转（单合法结果 false → 单张确认卡直接锁定）。
func reel_requires_spin() -> bool:
	if route_reel == null or route_reel.cells.is_empty():
		return false
	if String(route_reel.route_kind) == "special":
		return route_reel.cells.size() > 1
	var seen := {}
	for c in route_reel.cells:
		seen[String((c as Dictionary).get("room_path", ""))] = true
	return seen.size() > 1


# ---------------------------------------------------------------------------
# 公开卡面
# ---------------------------------------------------------------------------

func _special_public_view(sk: String) -> Dictionary:
	match sk:
		"shop":
			return {"kind": "shop", "title": "购买补给", "desc": "进入商店购买补给"}
		"chest":
			return {"kind": "chest", "title": "一件未知物品", "desc": "内容未知，进入后揭示"}
		"event":
			return {"kind": "event", "title": "未知遭遇", "desc": "遭遇未知事件"}
	return {"kind": sk, "title": "未知", "desc": ""}


func _public_view(kind: String, i: int) -> Dictionary:
	match kind:
		"normal", "battle":
			return {"index": i, "kind": "normal", "title": "普通战斗", "desc": "与敌人交战，胜利后获得战利品"}
		"elite":
			return {"index": i, "kind": kind, "title": "精英战斗", "desc": "强敌挡路，击败后获得强化"}
		"boss":
			return {"index": i, "kind": kind, "title": "挑战首领", "desc": "迎战本幕首领"}
		"shop", "chest", "event":
			var v := _special_public_view(kind)
			v["index"] = i
			return v
		"camp":
			return {"index": i, "kind": kind, "title": "营地", "desc": "休整恢复"}
	return {"index": i, "kind": kind, "title": "未知", "desc": ""}


# 固定节点 / 单结果转轮的单张确认卡。敌人转轮确认卡不泄露停轮结果外的额外属性。
func fixed_node_view() -> Dictionary:
	var n := current_node()
	if n.is_empty():
		return {}
	var kind := String(n.get("kind", ""))
	if kind == "enemy_reel":
		return _public_view("normal", -1)
	if kind == "special_reel" and route_reel != null and not route_reel.cells.is_empty():
		var sk := String((route_reel.cells[0] as Dictionary).get("special_kind", ""))
		if reel_requires_spin():
			return {"index": -1, "kind": "special", "title": "特殊房转轮", "desc": "旋转并停轮决定本次特殊房"}
		var v := _special_public_view(sk)
		v["index"] = -1
		return v
	return _public_view(kind, -1)


func public_candidates() -> Array:
	if not is_choice_node():
		return []
	var v := fixed_node_view()
	return [v] if not v.is_empty() else []


func candidates() -> Array:
	return pending_candidates()


func pending_candidates() -> Array:
	if not is_choice_node() or route_reel == null or reel_requires_spin():
		return []
	return [fixed_node_view()]


func restored_candidates() -> Array:
	return pending_candidates()


# 兼容单结果确认入口：lock 锁定单结果并返回。
func choose(i: int) -> Dictionary:
	var n := current_node()
	if n.is_empty() or not is_reel_kind(String(n.get("kind", ""))):
		return {}
	prepare_current()
	if route_reel == null or reel_requires_spin() or i != 0:
		return {}
	if route_reel.stopped_index < 0:
		var c: Dictionary = route_reel.lock_single()
		_record_choice(c)
	return route_reel.chosen.duplicate(true)


# 玩家停轮锁定后由控制器调用：把 route_reel.chosen 写入节点（不推进、不记 used_normals）。
func commit_reel_result() -> Dictionary:
	if route_reel == null or route_reel.stopped_index < 0:
		return {}
	_record_choice(route_reel.chosen)
	return route_reel.chosen.duplicate(true)


func _record_choice(c: Dictionary) -> void:
	var n := current_node()
	if n.is_empty() or c.is_empty():
		return
	n["chosen"] = 0
	if not n.get("_obs_done", false) and route_reel != null:
		n["_obs_done"] = true
		var counts := {}
		for cell_d in route_reel.cells:
			var key := String((cell_d as Dictionary).get("room_path", ""))
			if key == "":
				key = "sp:" + String((cell_d as Dictionary).get("special_kind", ""))
			counts[key] = int(counts.get(key, 0)) + 1
		route_obs.append({
			"act": act, "node": index, "route_kind": String(route_reel.route_kind),
			"strip_counts": counts, "chosen": String(route_reel.chosen.get("room_path",
				"sp:" + String(route_reel.chosen.get("special_kind", "")))),
			"elapsed": float(route_reel.elapsed), "stop_speed": float(route_reel.get("stop_speed")),
		})
	if String(route_reel.route_kind) == "enemy":
		n["resolved_room"] = String(c.get("room_path", ""))
	else:
		n["resolved_room"] = "special:%s" % String(c.get("special_kind", ""))


# 节点实际生成并进入房间后调用：登记特殊房本幕已进入。
func commit_entry() -> void:
	var n := current_node()
	if n.is_empty():
		return
	var kind := String(n.get("kind", ""))
	if kind == "special_reel" and route_reel != null:
		var sk := String(route_reel.chosen.get("special_kind", ""))
		if sk != "" and not entered_specials.has(sk):
			entered_specials.append(sk)
		used[sk] = int(used.get(sk, 0)) + 1 if sk in ["shop", "chest", "event"] and int(n.get("_counted", 0)) == 0 else int(used.get(sk, 0))
		n["_counted"] = 1


func candidate_frozen_for(kind: String) -> Dictionary:
	if kind == "event" and act_special_cache.has("event"):
		return (act_special_cache["event"] as Dictionary).duplicate(true)
	return {}


# 事件资格/冻结辅助（与事件冻结共用 EventRuntime / special 流，不写 seen/used）。
func _has_fresh_event() -> bool:
	if _ctrl == null or _ctrl.get("run_setup") == null:
		return false
	return not EventRuntimeScript.new(_ctrl).eligible(act, event_ids_excluded()).is_empty()


func _event_candidate() -> Dictionary:
	if _ctrl == null or _ctrl.get("run_setup") == null:
		return {}
	var frozen: Dictionary = _ctrl.run_setup._freeze_event(act, _rng_special, event_ids_excluded())
	return {"kind": "event", "room_path": "", "frozen": frozen.duplicate(true)}


func _room_from_candidate(c: Dictionary) -> RoomData:
	var kind := String(c.get("kind", ""))
	var frozen: Dictionary = c.get("frozen", {}) if c.get("frozen", {}) is Dictionary else {}
	match kind:
		"normal", "elite":
			var path := String(c.get("room_path", ""))
			return load(path) as RoomData if path != "" and ResourceLoader.exists(path) else null
		"event":
			var r := RoomData.new()
			r.name = "事件"
			r.kind = "event"
			r.act = act
			r.gimmick_params = frozen.duplicate(true)
			r.mechanic_summary = "特殊房（进入时揭示内容）"
			return r
		"chest":
			var r2 := RoomData.new()
			r2.name = "宝箱"
			r2.kind = "chest"
			r2.act = act
			r2.gimmick_params = frozen.duplicate(true)
			r2.mechanic_summary = "特殊房（进入时揭示内容）"
			return r2
		"shop":
			return _ctrl.run_setup.make_shop_room(act, frozen.get("offers", []))
	return null


# ---------------------------------------------------------------------------
# 转轮构建与特殊房一次冻结
# ---------------------------------------------------------------------------

func prepare_current() -> void:
	var n := current_node()
	if n.is_empty() or not is_reel_kind(String(n.get("kind", ""))):
		return
	if route_reel != null:
		return
	var preset_name := "control"
	if _ctrl != null and _ctrl.get("readability") != null and _ctrl.readability.get("preset") != null:
		preset_name = String(_ctrl.readability.preset)
	var r_kind := "enemy" if String(n.get("kind", "")) == "enemy_reel" else "special"
	var cells: Array = []
	if r_kind == "enemy":
		var weights: Dictionary = (NORMAL_WEIGHTS_BY_NODE.get(index, {}) as Dictionary).duplicate(true)
		var unused := _unused_normals()
		var weighted: Array = []
		for r in unused:
			if int(weights.get(String(r.duty), 0)) > 0:
				weighted.append(r)
		if weighted.is_empty() and not unused.is_empty():
			# 节点 7 退场 base：仅当 build+operation 未击败池均空时回退全部未击败 base（权重 1）；
			# 其它节点或 base 也为空时兜底到未击败普通池（权重 1），绝不伪造房间。
			var base_pool: Array = []
			for r in unused:
				if String(r.duty) == "base":
					base_pool.append(r)
			if index == int(7) and not base_pool.is_empty():
				weighted = base_pool
				weights = {"base": 1}
			else:
				weighted = unused
				weights = {"base": 1, "build": 1, "operation": 1}
		cells = RouteReelScript.build_enemy_cells(weighted, weights, _rng_route)
	else:
		_ensure_act_special_cache()
		var legal: Array = []
		for sk in SPECIAL_KINDS:
			if act_special_cache.has(sk) and not entered_specials.has(sk):
				legal.append(sk)
		cells = RouteReelScript.build_special_cells(legal, _rng_route)
	var phase := 0.0
	if not cells.is_empty():
		phase = _rng_route.randf_range(0.0, float(cells.size()))
	route_reel = RouteReelScript.new()
	route_reel.setup(r_kind, cells, phase, preset_name)
	n["frozen"] = true


func _unused_normals() -> Array:
	var out: Array = []
	for r in _act_rooms("normal"):
		if not used_normals.has(String(r.resource_path)):
			out.append(r)
	out.sort_custom(func(x, y): return String(x.resource_path) < String(y.resource_path))
	return out


func _ensure_act_special_cache() -> void:
	if _special_cache_frozen:
		return
	_special_cache_frozen = true
	if _ctrl == null:
		return
	# 商店：冻结 4 格条目、tier、目录锁定报价。
	if _ctrl.get("_reward_system") != null and _ctrl.get("run_setup") != null:
		var offers: Array = []
		var exclude: Array = []
		if _ctrl.get("selected_charms") != null:
			exclude.append_array(_ctrl.selected_charms)
		if _ctrl.get("selected_skills") != null:
			exclude.append_array(_ctrl.selected_skills)
		var ladder: Array = _ctrl._reward_system.roll_shop_ladder(act, {"exclude": exclude, "no_weapon_fallback": true})
		for slot in ladder:
			if not (slot is Dictionary) or not bool((slot as Dictionary).get("ok", false)):
				continue
			var p := String((slot as Dictionary).get("path", ""))
			if p == "" or not ResourceLoader.exists(p):
				continue
			var kind := _item_kind(p)
			var tier := String((slot as Dictionary).get("quality", ""))
			var price := int(_ctrl._shop_price(kind, -1, p)) if _ctrl.has_method("_shop_price") else 10
			var nm := String(_ctrl._shop_name(p, kind)) if _ctrl.has_method("_shop_name") else p.get_file().get_basename()
			offers.append({"path": p, "kind": kind, "name": nm, "quality": tier, "tier": tier, "price": price})
		if not offers.is_empty():
			act_special_cache["shop"] = {"special_kind": "shop", "offers": offers}
	# 事件：冻结 event_id / 选项静态配置 / shared / 已 Roll 出的 new_path 等（EventRuntime.prepare 产物）。
	if _ctrl.get("run_setup") != null:
		var frozen_ev: Dictionary = _ctrl.run_setup._freeze_event(act, _rng_special, event_ids_excluded())
		if not _event_empty({"frozen": frozen_ev}):
			act_special_cache["event"] = frozen_ev.duplicate(true)
		# 宝箱：冻结 category / item_path / fallback_gold。
		var chest_r: RoomData = _ctrl.run_setup.make_chest_room(act, _rng_special)
		if chest_r != null and not chest_r.gimmick_params.is_empty():
			var cp: Dictionary = chest_r.gimmick_params.duplicate(true)
			cp["special_kind"] = "chest"
			act_special_cache["chest"] = cp


static func _item_kind(p: String) -> String:
	var d: Resource = load(p) if ResourceLoader.exists(p) else null
	if d is WeaponData:
		return "weapon"
	if d is SkillData:
		return "skill"
	if d is ItemData:
		return String((d as ItemData).category)
	return ""


static func _event_empty(c: Dictionary) -> bool:
	var f = c.get("frozen", {})
	if not (f is Dictionary) or (f as Dictionary).is_empty():
		return true
	var d: Dictionary = f
	if bool(d.get("empty", false)):
		return true
	var eid := String(d.get("id", ""))
	return eid == "" or eid == "none"


# ---------------------------------------------------------------------------
# 事件记账
# ---------------------------------------------------------------------------

func mark_event_used(id: String) -> void:
	mark_event_seen(id)
	if id != "" and not _events_used.has(id):
		_events_used.append(id)


func mark_event_seen(id: String) -> void:
	if id != "" and not _events_seen.has(id):
		_events_seen.append(id)


func event_ids_excluded() -> Array:
	var out: Array = []
	out.append_array(_events_used)
	for eid in _events_seen:
		if not out.has(eid):
			out.append(eid)
	return out


func event_used_ids() -> Array:
	return _events_used.duplicate()


func event_seen_ids() -> Array:
	return _events_seen.duplicate()


# ---------------------------------------------------------------------------
# 推进与材质化
# ---------------------------------------------------------------------------

# 结算当前节点并前进。普通怪只在此时登记 used_normals（战前/停轮时不写）。
func advance() -> bool:
	var n := current_node()
	if n.is_empty():
		return false
	var kind := String(n.get("kind", ""))
	if kind == "enemy_reel":
		if route_reel == null or route_reel.stopped_index < 0:
			return false
		var p := String(n.get("resolved_room", ""))
		if p == "":
			p = String(route_reel.chosen.get("room_path", ""))
		if p != "" and not used_normals.has(p):
			used_normals.append(p)
		used["normal"] = int(used.get("normal", 0)) + 1
	elif kind == "special_reel":
		if route_reel == null:
			return false
		if not route_reel.cells.is_empty():
			if route_reel.stopped_index < 0:
				return false
			commit_entry()
	if index >= NODES_PER_ACT:
		index = NODES_PER_ACT + 1
		route_reel = null
		return true
	index += 1
	route_reel = null
	return true


func materialize_node() -> RoomData:
	var n := current_node()
	if n.is_empty():
		return null
	var kind := String(n.get("kind", ""))
	var r: RoomData = null
	match kind:
		"enemy_reel":
			if route_reel == null or route_reel.stopped_index < 0:
				return null
			var p := String(route_reel.chosen.get("room_path", ""))
			if p == "" or not ResourceLoader.exists(p):
				return null
			r = load(p) as RoomData
			n["resolved_room"] = p
		"special_reel":
			if route_reel == null or route_reel.stopped_index < 0:
				return null
			var sk := String(route_reel.chosen.get("special_kind", ""))
			r = _materialize_special(sk)
		"elite":
			r = _elite_room_for_node(int(n.get("index", index)))
		"camp":
			r = _ctrl.run_setup.make_camp_room(act)
		"boss":
			r = act_boss()
	if r != null:
		r.node_index = int(index)
	return r


func materialize_current() -> RoomData:
	return materialize_node()


func _materialize_special(sk: String) -> RoomData:
	if not act_special_cache.has(sk) or _ctrl == null or _ctrl.get("run_setup") == null:
		return null
	var payload: Dictionary = (act_special_cache[sk] as Dictionary).duplicate(true)
	match sk:
		"shop":
			var r: RoomData = _ctrl.run_setup.make_shop_room(act, payload.get("offers", []))
			return r
		"chest":
			var r2 := RoomData.new()
			r2.name = "宝箱"
			r2.kind = "chest"
			r2.act = act
			payload["special_kind"] = "chest"
			r2.gimmick_params = payload
			r2.mechanic_summary = "特殊房（进入时揭示内容）"
			return r2
		"event":
			var inst: Dictionary = EventRuntimeScript.new(_ctrl).revalidate(payload)
			if inst.is_empty():
				return null
			var r3 := RoomData.new()
			r3.name = "事件"
			r3.kind = "event"
			r3.act = act
			r3.gimmick_params = inst
			r3.mechanic_summary = "特殊房（进入时揭示内容）"
			return r3
	return null


func _elite_room_for_node(node_i: int) -> RoomData:
	var slot := ELITE_NODES.find(node_i)
	if slot < 0 or slot >= act_elites.size():
		return null
	var path := String(act_elites[slot])
	if path == "" or not ResourceLoader.exists(path):
		return null
	var r := load(path) as RoomData
	var n := current_node()
	if r != null and not n.is_empty():
		n["resolved_room"] = path
	return r


func act_boss() -> RoomData:
	var pool := _act_rooms("boss")
	if pool.is_empty() or _ctrl == null:
		return null
	var rng := RandomNumberGenerator.new()
	rng.seed = maxi(1, int(_ctrl.shop_run_seed) ^ (0xB055 + act * 7919))
	return _ctrl.run_setup.pick_boss(pool, rng)


func _act_rooms(kind: String) -> Array:
	var out: Array = []
	if _ctrl == null or _ctrl.get("ALL_ROOMS") == null:
		return out
	for r in _ctrl.ALL_ROOMS:
		if r == null or bool(r.final_boss):
			continue
		if int(r.act) != act or String(r.kind) != kind:
			continue
		out.append(r)
	out.sort_custom(func(x, y): return String(x.resource_path) < String(y.resource_path))
	return out


func _pick_act_elites() -> Array:
	var pool := _act_rooms("elite")
	var out: Array = []
	for duty in ["output", "operation"]:
		if out.size() >= ELITES_PER_ACT:
			break
		var bucket: Array = []
		for r in pool:
			if String(r.duty) == duty and not used_elites.has(String(r.resource_path)):
				bucket.append(r)
		if bucket.is_empty():
			continue
		var pick: RoomData = bucket[_rng_duty.randi_range(0, bucket.size() - 1)]
		out.append(String(pick.resource_path))
		used_elites.append(String(pick.resource_path))
	for r in pool:
		if out.size() >= ELITES_PER_ACT:
			break
		var p := String(r.resource_path)
		if not used_elites.has(p):
			out.append(p)
			used_elites.append(p)
	return out


# ---------------------------------------------------------------------------
# 序列化
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"act": act,
		"index": index,
		"used": used.duplicate(true),
		"elites": act_elites.duplicate(),
		"used_elites": used_elites.duplicate(),
		"used_normals": used_normals.duplicate(),
		"events_used": _events_used.duplicate(),
		"events_seen": _events_seen.duplicate(),
		"entered_specials": entered_specials.duplicate(),
		"act_special_cache": _deep(act_special_cache),
		"special_cache_frozen": _special_cache_frozen,
		"route_reel": route_reel.to_dict() if route_reel != null else {},
		"current": _serialize_node(current_node()),
		"rng": {
			"duty": {"seed": _rng_duty_seed, "state": str(_rng_duty.state)},
			"special": {"seed": _rng_special_seed, "state": str(_rng_special.state)},
			"route_reel": {"seed": _rng_route_seed, "state": str(_rng_route.state)},
		},
	}


func _serialize_node(n: Dictionary) -> Dictionary:
	if n.is_empty():
		return {}
	var out: Dictionary = {}
	for k in ["index", "act", "kind", "duty", "resolved_room", "chosen", "entered", "frozen"]:
		out[k] = n.get(k)
	return out


func from_dict(state: Dictionary, _frozen_candidates: Array = []) -> bool:
	if state.is_empty():
		return false
	act = maxi(1, int(state.get("act", 1)))
	index = clampi(int(state.get("index", 1)), 1, NODES_PER_ACT + 1)
	var u = state.get("used", {})
	used = (u as Dictionary).duplicate(true) if u is Dictionary else {"normal": 0, "shop": 0, "chest": 0, "event": 0}
	for k in ["normal", "shop", "chest", "event"]:
		if not used.has(k):
			used[k] = 0
	act_elites = _str_array(state.get("elites", []))
	used_elites = _str_array(state.get("used_elites", []))
	used_normals = _str_array(state.get("used_normals", []))
	_events_used = _str_array(state.get("events_used", []))
	_events_seen = _str_array(state.get("events_seen", []))
	entered_specials = _str_array(state.get("entered_specials", []))
	var asc = state.get("act_special_cache", {})
	act_special_cache = _deep(asc) if asc is Dictionary else {}
	_special_cache_frozen = bool(state.get("special_cache_frozen", not act_special_cache.is_empty()))
	var rngd = state.get("rng", null)
	if rngd is Dictionary:
		_restore_stream(_rng_duty, (rngd as Dictionary).get("duty", null), _rng_duty_seed)
		_restore_stream(_rng_special, (rngd as Dictionary).get("special", null), _rng_special_seed)
		_restore_stream(_rng_route, (rngd as Dictionary).get("route_reel", null), _rng_route_seed)
	nodes = _make_nodes(act)
	var n := current_node()
	var cur = state.get("current", null)
	if not n.is_empty() and cur is Dictionary:
		var cd: Dictionary = cur
		if int(cd.get("index", -1)) == index:
			for k in ["resolved_room", "chosen", "entered", "frozen"]:
				if cd.has(k):
					n[k] = cd[k]
	route_reel = null
	var rd = state.get("route_reel", null)
	if rd is Dictionary and not (rd as Dictionary).is_empty() and not n.is_empty() \
			and is_reel_kind(String(n.get("kind", ""))):
		route_reel = RouteReelScript.new()
		route_reel.restore(rd as Dictionary)
	return true


func _restore_stream(rng: RandomNumberGenerator, d, fallback_seed: int) -> int:
	var seed_v := fallback_seed
	if d is Dictionary and int((d as Dictionary).get("seed", 0)) > 0:
		seed_v = int((d as Dictionary).get("seed", fallback_seed))
	rng.seed = maxi(1, seed_v)
	var st := ""
	if d is Dictionary:
		st = String((d as Dictionary).get("state", ""))
	if not st.is_valid_int():
		return -1
	rng.state = int(st)
	return seed_v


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


# 只读观测汇总：条带内出现占比、停中占比、平均停轮耗时与停轮瞬时转速（不修改任何状态）。
func obs_summary() -> Dictionary:
	var appear := {}
	var picked := {}
	var time_sum := 0.0
	var speed_sum := 0.0
	var n := 0
	for row_v in route_obs:
		var row: Dictionary = row_v
		var sc: Dictionary = row.get("strip_counts", {})
		var total_c := 0
		for k in sc: total_c += int(sc[k])
		for k2 in sc:
			appear[k2] = float(appear.get(k2, 0.0)) + float(sc[k2]) / float(maxi(1, total_c))
		var ch := String(row.get("chosen", ""))
		picked[ch] = int(picked.get(ch, 0)) + 1
		time_sum += float(row.get("elapsed", 0.0))
		speed_sum += float(row.get("stop_speed", 0.0))
		n += 1
	return {"reels": n, "strip_appearance_weight": appear, "stopped_counts": picked,
		"avg_stop_seconds": time_sum / float(maxi(1, n)), "avg_stop_speed": speed_sum / float(maxi(1, n))}
