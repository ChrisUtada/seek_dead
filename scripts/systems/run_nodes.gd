extends RefCounted

# ============================================================================
# RunNodes — 房间节点状态机（体验单 2026-12-10 B/C/D 组，纯数据，无 UI）
#
# 结构（每幕 10 节点）：
#   1     固定普通战（无候选、无卡片，章节头确认后直接进）
#   2..8  岔路（choice，三选一；精英最早出现在节点 2）
#   9     营地（camp，固定，不可被候选替换）
#   10    Boss（boss，固定）
#   三幕之后追加最终 Boss（沿用 run_include_final_boss 的现有流程）。
#
# 本文件只负责：节点骨架 / 候选生成与配额 / 精英延后与截止强制 / 准备岔路 /
# 候选冻结与序列化。不读写 HUD、不弹窗、不推进战斗；开关 run_node_mode 默认关闭。
#
# 确定性：普通战与精英抽怪只读本局专用流（seed = shop_run_seed ^ 0x0D07），
# 特殊房（宝箱/事件）只读 special 流（^ 0x5A17）。候选一旦生成即冻结，
# 重复读取 / to_dict→from_dict / 读档都不重掷。
# 固定普通战（节点 1）走独立派生种子（^ 0x0B47），不消耗候选流，读档也稳定。
# ============================================================================

const NODES_PER_ACT := 10
const OPENING_NODE := 1              # 固定普通战
const ELITE_FIRST_NODE := 2          # 精英最早出现的节点
const CHOICE_FIRST := 2
const CHOICE_LAST := 8
const CHOICE_NODES := 7              # 岔路数量（节点 2..8）
const FORCED_NORMAL_NODES: Array[int] = [2, 3]   # 这两屏候选必含普通战
const CAMP_NODE := 9
const BOSS_NODE := 10
const ELITES_PER_ACT := 2
const CANDIDATE_MAX := 3

const DUTY_RNG_XOR := 0x0D07
const SPECIAL_RNG_XOR := 0x5A17
const OPENING_RNG_XOR := 0x0B47

const NORMAL_DUTY_SEQ: Array[String] = ["base", "build", "operation"]
const ELITE_DUTY_SEQ: Array[String] = ["output", "operation"]

# 类型权重：精英/特殊按幕配额；普通战按「每幕 3 场」封顶（体验单 2026-12-11 ①），
# 其中节点 1 那场固定普通战占 1 场，所以玩家侧只剩 2 场可选（见 _type_legal）。
# 同屏每种至多 1 个。
const TYPE_WEIGHTS := {"normal": 10, "elite": 4, "shop": 3, "chest": 3, "event": 3}
const NORMALS_PER_ACT := 3
const FIXED_NORMALS_PER_ACT := 1     # 节点 1 固定普通战占用的保底名额

var _ctrl

var act := 1
var index := 1                       # 当前节点 1..10；11 = 本幕已走完
var nodes: Array = []                # 本幕 10 个节点（营地/Boss 固定）
var used: Dictionary = {"normal": 0, "shop": 0, "chest": 0, "event": 0, "camp_candidate": 0}
var act_elites: Array = []           # 本幕 2 只精英（room_path，顺序 = output → operation）
var pending: Array = []              # 尚未打完的精英（保留同一只，不重掷）
var used_elites: Array = []          # 整局已用精英（同一只整局只出现一次）
var used_normals: Array = []         # 整局已打过的普通怪 room_path（② 不重复；只在真正打过时登记）
var _events_used: Array = []         # 整局已用事件 id（同一事件不重复）
var _normal_slot := 0                # 普通战职责槽序号（base→build→operation）

var _rng_duty := RandomNumberGenerator.new()
var _rng_special := RandomNumberGenerator.new()
# 体验单（2026-12-10）A 组：两条候选生成流的种子随状态入档（state 用于「读档后继续同一条流」）。
var _rng_duty_seed := 1
var _rng_special_seed := 1


func _init(ctrl) -> void:
	_ctrl = ctrl
	var seed_v: int = 1
	if _ctrl != null:
		seed_v = maxi(1, int(_ctrl.shop_run_seed))
	_rng_duty_seed = maxi(1, seed_v ^ DUTY_RNG_XOR)
	_rng_special_seed = maxi(1, seed_v ^ SPECIAL_RNG_XOR)
	_rng_duty.seed = _rng_duty_seed
	_rng_special.seed = _rng_special_seed


func reset_run() -> void:
	act = 1
	index = 1
	nodes = []
	used = {"normal": 0, "shop": 0, "chest": 0, "event": 0, "camp_candidate": 0}
	act_elites = []
	pending = []
	used_elites = []
	used_normals = []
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
	used = {"normal": 0, "shop": 0, "chest": 0, "event": 0, "camp_candidate": 0}
	_normal_slot = 0
	act_elites = _pick_act_elites()
	pending = act_elites.duplicate()
	_generate_current()
	return true


func _make_nodes(a: int) -> Array:
	var out: Array = []
	for i in range(1, NODES_PER_ACT + 1):
		var kind := "choice"
		if i == OPENING_NODE:
			kind = "battle"
		elif i == CAMP_NODE:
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


# 本幕固定普通战（节点 1）：独立派生种子，不消耗候选流，读档后仍取同一只。
func opening_room() -> RoomData:
	if _ctrl == null:
		return null
	var pool := _act_rooms("normal")
	if pool.is_empty():
		return null
	var rng := RandomNumberGenerator.new()
	rng.seed = maxi(1, int(_ctrl.shop_run_seed) ^ (OPENING_RNG_XOR + act * 6151))
	return pool[rng.randi_range(0, pool.size() - 1)]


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
	if not bool(n.get("frozen", false)):
		_generate_current()
	return (n.get("candidates", []) as Array).duplicate(true)


func pending_candidates() -> Array:
	return candidates()


# 体验单（2026-12-11）C 组：给玩家的公开卡面（只含类型 + 允许公开的摘要）。
# 不泄露精英身份/元素/弱点/掉落，不泄露宝箱内容、商店货架、事件选项；
# 也不含 room_path / frozen 等内部字段。下标与 candidates() 一一对应。
func public_candidates() -> Array:
	var out: Array = []
	var cands := candidates()
	for i in cands.size():
		var c: Dictionary = cands[i]
		out.append(_public_view(String(c.get("kind", "")), i))
	return out


func _public_view(kind: String, i: int) -> Dictionary:
	match kind:
		"normal":
			return {"index": i, "kind": kind, "title": "普通战斗", "desc": "与敌人交战，胜利后获得战利品"}
		"elite":
			return {"index": i, "kind": kind, "title": "精英战斗", "desc": "强敌挡路，击败后获得强化"}
		"shop":
			return {"index": i, "kind": kind, "title": "商店", "desc": "购买补给，离开后继续"}
		"chest":
			return {"index": i, "kind": kind, "title": "宝箱", "desc": "内容未知，进入后揭示"}
		"event":
			return {"index": i, "kind": kind, "title": "事件", "desc": "遭遇未知事件"}
		"camp":
			return {"index": i, "kind": kind, "title": "营地", "desc": "休整恢复"}
	return {"index": i, "kind": kind, "title": "未知", "desc": ""}


# ---------------------------------------------------------------------------
# 选择 / 推进
# ---------------------------------------------------------------------------

# 选择当前岔路的候选（只记录，不推进；重复调用返回同一项，不消耗随机）。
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
	var c: Dictionary = (cands[i] as Dictionary).duplicate(true)
	_consume_quota(String(c.get("kind", "")))
	return c


func _consume_quota(kind: String) -> void:
	match kind:
		"normal":
			used["normal"] = int(used.get("normal", 0)) + 1
		"shop":
			used["shop"] = int(used.get("shop", 0)) + 1
		"chest":
			used["chest"] = int(used.get("chest", 0)) + 1
		"event":
			used["event"] = int(used.get("event", 0)) + 1
			var eid := String((candidate_frozen_for(kind) as Dictionary).get("id", ""))
			if eid != "" and not _events_used.has(eid):
				_events_used.append(eid)
		"camp":
			used["camp_candidate"] = int(used.get("camp_candidate", 0)) + 1


# 当前冻结候选里选中的一项（供 _consume_quota 读事件 id）。
func candidate_frozen_for(kind: String) -> Dictionary:
	var n := current_node()
	var idx := int(n.get("chosen", -1))
	if idx < 0:
		return {}
	var cands: Array = n.get("candidates", [])
	if idx >= cands.size():
		return {}
	var c: Dictionary = cands[idx]
	if String(c.get("kind", "")) != kind:
		return {}
	return c.get("frozen", {}) if c.get("frozen", {}) is Dictionary else {}


# 结算当前节点并前进到下一点；到达 Boss 之后 index=11（本幕结束）。
func advance() -> bool:
	var n := current_node()
	if n.is_empty():
		return false
	if String(n.get("kind", "")) == "choice":
		var idx := int(n.get("chosen", -1))
		if idx < 0:
			return false   # 未选择不可推进
		var c: Dictionary = (n.get("candidates", []) as Array)[idx]
		n["resolved_room"] = _room_descriptor(c)
		if String(c.get("kind", "")) == "elite":
			var path := String(c.get("room_path", ""))
			pending.erase(path)
		elif String(c.get("kind", "")) == "normal":
			# ② 只在本节点真正结算时登记；未选中的候选不占坑。
			var np := String(c.get("room_path", ""))
			if np != "" and not used_normals.has(np):
				used_normals.append(np)
	if index >= NODES_PER_ACT:
		index = NODES_PER_ACT + 1
		return true
	index += 1
	if is_choice_node():
		_generate_current()
	return true


# 当前节点选择后的实际 RoomData（战斗资源或内存哨兵；不进入流程，只做数据）。
func materialize_current() -> RoomData:
	var n := current_node()
	if n.is_empty() or String(n.get("kind", "")) != "choice":
		return null
	var idx := int(n.get("chosen", -1))
	if idx < 0:
		return null
	var c: Dictionary = (n.get("candidates", []) as Array)[idx]
	return _room_from_candidate(c)


# 体验单（2026-12-11）B 组：固定节点（营地 / Boss）也由本机生成实际 RoomData，
# 供 ROOMS 按节点逐步追加。岔路仍走 materialize_current()。
func materialize_node() -> RoomData:
	var n := current_node()
	if n.is_empty():
		return null
	var kind := String(n.get("kind", ""))
	if kind == "choice":
		return materialize_current()
	if kind == "battle":
		var r := opening_room()
		if r != null:
			var path := String(r.resource_path)
			if path != "" and not used_normals.has(path):
				used_normals.append(path)
			n["resolved_room"] = path
		return r
	if kind == "camp":
		return _ctrl.run_setup.make_camp_room(act)
	if kind == "boss":
		return act_boss()
	return null


# 本幕 Boss：固定节点 10 的房，提前用独立派生种子抽定（只读，不消耗候选流），
# 章节头需要在本幕第一个岔路之前公开它。
func act_boss() -> RoomData:
	var pool := _act_rooms("boss")
	if pool.is_empty() or _ctrl == null:
		return null
	var rng := RandomNumberGenerator.new()
	rng.seed = maxi(1, int(_ctrl.shop_run_seed) ^ (0xB055 + act * 7919))
	return _ctrl.run_setup.pick_boss(pool, rng)


func _room_descriptor(c: Dictionary) -> String:
	var kind := String(c.get("kind", ""))
	if kind == "normal" or kind == "elite":
		return String(c.get("room_path", ""))
	return "special:%s" % kind


# ---------------------------------------------------------------------------
# 候选生成（一次性冻结）
# ---------------------------------------------------------------------------

func _generate_current() -> void:
	var n := current_node()
	if n.is_empty() or String(n.get("kind", "")) != "choice":
		return
	if bool(n.get("frozen", false)):
		return
	var remaining: int = _remaining_forks()   # 含本节点
	var pending_n: int = pending.size()
	var picks: Array = []

	# D2 截止强制：剩余岔路 <= 未完成精英 → 只给精英（每屏 1 个，选中即用）。
	if pending_n > 0 and remaining <= pending_n:
		picks.append(_elite_candidate())
		n["candidates"] = picks
		n["frozen"] = true
		return

	var must_elite: bool = pending_n > 0 and remaining == pending_n + 1
	# D3 准备岔路（3-2）：强制精英前 1–2 个节点内必含补给。
	# ③ Boss 前补给（3-3）：本幕最后一个「非强制精英」岔路（remaining == pending+1；
	# pending 为 0 时即节点 8）也必含补给。若节点 7/8 被强制精英占用，这个条件
	# 自然把补给点提前到最近的、还能放补给的岔路。
	var prepared: bool = _is_prepared_fork(remaining, pending_n)
	var boss_prep: bool = _is_boss_prep_fork(remaining, pending_n)
	if prepared or boss_prep:
		var sk := _supply_kind()
		if sk != "" and not _has_kind(picks, sk):
			picks.append(_candidate(sk))

	if must_elite:
		picks.append(_elite_candidate())

	# A3（2026-12-11 节奏）：节点 2–3 候选必含普通战——经典开局前两屏一定给得出一场战斗。
	# 作为强制项先占位，其余照常补满 3 个候选。
	if index in FORCED_NORMAL_NODES and not _has_kind(picks, "normal") and _type_legal("normal"):
		picks.append(_candidate("normal"))

	# ① 最低战斗数：每幕非 Boss 战斗固定 5 场（普通 3 + 精英 2）；节点 1 的固定普通战
	# 已占掉 1 场普通战保底，所以这里只要求剩下 2 场。与精英截止同写法——remaining
	# 含本节点；只剩 need_normal+1 个岔路时，本屏候选必须含普通战，否则玩家可以把整幕
	# 的战斗数拖到 5 以下。精英截止（remaining <= pending）优先：那几格必须留给未完成的精英。
	var need_normal: int = maxi(0, NORMALS_PER_ACT - FIXED_NORMALS_PER_ACT - int(used.get("normal", 0)))
	if need_normal > 0 and remaining <= need_normal + 1 and not _has_kind(picks, "normal"):
		picks.append(_candidate("normal"))

	# 其余按合法类型加权补满 3；每种同屏至多 1 个（普通战按幕配额封顶）。
	while picks.size() < CANDIDATE_MAX:
		var t := _weighted_type(picks)
		if t == "":
			break
		picks.append(_candidate(t))

	n["candidates"] = picks
	n["frozen"] = true


# 当前节点起（含本节点）到本幕最后一个岔路之间还剩几个岔路。
func _remaining_forks() -> int:
	var count := 0
	for i in range(maxi(index, CHOICE_FIRST), CHOICE_LAST + 1):
		if i <= nodes.size() and String(nodes[i - 1].get("kind", "")) == "choice":
			count += 1
	return count


# D3：若接下来 1–2 个岔路内会触发 D2 强制（现在不打精英的情况下）。
func _is_prepared_fork(remaining: int, pending_n: int) -> bool:
	if pending_n <= 0:
		return false
	if remaining <= pending_n:
		return false   # 本节点已经是强制，不再叠加准备规则
	return (remaining - 1 <= pending_n) or (remaining - 2 <= pending_n)


# ③ 本幕最后一个非强制精英岔路：再往后一格就必须打精英了（pending=0 时是节点 8）。
func _is_boss_prep_fork(remaining: int, pending_n: int) -> bool:
	return remaining == pending_n + 1


# 补给类型：商店未用优先，商店已用 → 营地候选。营地候选每幕 ≤1，且只服务 3-2 / 3-3。
func _supply_kind() -> String:
	if int(used.get("shop", 0)) == 0:
		return "shop"
	if int(used.get("camp_candidate", 0)) == 0:
		return "camp"
	return ""


# 按权重从「合法且本屏未出现」的类型里抽一个。
func _weighted_type(picks: Array) -> String:
	var have := {}
	for c in picks:
		have[String((c as Dictionary).get("kind", ""))] = true
	var legal: Array = []
	var total := 0
	for t in ["normal", "elite", "shop", "chest", "event"]:
		if have.has(t) or not _type_legal(t):
			continue
		var w := int(TYPE_WEIGHTS.get(t, 1))
		if w <= 0:
			continue
		legal.append([t, w])
		total += w
	if legal.is_empty() or total <= 0:
		return ""
	var roll: int = _rng_duty.randi_range(0, total - 1)
	for pair in legal:
		roll -= int(pair[1])
		if roll < 0:
			return String(pair[0])
	return String((legal[legal.size() - 1] as Array)[0])


func _has_kind(picks: Array, kind: String) -> bool:
	for c in picks:
		if String((c as Dictionary).get("kind", "")) == kind:
			return true
	return false


func _type_legal(t: String) -> bool:
	match t:
		"normal":
			# 节点 1 的固定普通战占掉 1 场，玩家侧只剩 NORMALS_PER_ACT - 1 场。
			return int(used.get("normal", 0)) < NORMALS_PER_ACT - FIXED_NORMALS_PER_ACT \
				and not _act_rooms("normal").is_empty()
		"elite":
			# A2：精英最早出现在节点 2（节点 1 是固定普通战，天然不合法）。
			return index >= ELITE_FIRST_NODE and not pending.is_empty()
		"shop":
			return int(used.get("shop", 0)) < 1
		"chest":
			return int(used.get("chest", 0)) < 1
		"event":
			return int(used.get("event", 0)) < 1 and _has_fresh_event()
	return false


func _candidate(t: String) -> Dictionary:
	match t:
		"normal":
			return _normal_candidate()
		"elite":
			return _elite_candidate()
		"shop":
			return _shop_candidate()
		"chest":
			return _chest_candidate()
		"event":
			return _event_candidate()
		"camp":
			return {"kind": "camp", "room_path": "", "frozen": {"act": act}}
	return {}


# ---------------------------------------------------------------------------
# 具体内容冻结
# ---------------------------------------------------------------------------

func _act_rooms(kind: String) -> Array:
	var out: Array = []
	if _ctrl == null or _ctrl.ALL_ROOMS == null:
		return out
	for r in _ctrl.ALL_ROOMS:
		if r == null or bool(r.final_boss):
			continue
		if int(r.act) != act or String(r.kind) != kind:
			continue
		out.append(r)
	out.sort_custom(func(x, y): return String(x.resource_path) < String(y.resource_path))
	return out


func _normal_candidate() -> Dictionary:
	var pool := _act_rooms("normal")
	if pool.is_empty():
		return {}
	# ② 过滤已打过的普通怪；候选生成阶段不登记（未选中可以再出现）。
	var unused: Array = []
	for r in pool:
		if not used_normals.has(String(r.resource_path)):
			unused.append(r)
	var source: Array = unused if not unused.is_empty() else pool
	var duty := NORMAL_DUTY_SEQ[_normal_slot % NORMAL_DUTY_SEQ.size()]
	_normal_slot += 1
	var bucket: Array = []
	for r in source:
		if String(r.duty) == duty:
			bucket.append(r)
	if bucket.is_empty():
		# ② 职责桶已无未用怪 → 退到其他职责的未用怪。
		bucket = source
	if unused.is_empty():
		# ② 本幕普通怪全部打过：允许重复（避免候选为空卡死），并留日志。
		Debug.warn("本幕普通怪已全部打过，允许重复（act=%d）" % act)
	var pick: RoomData = bucket[_rng_duty.randi_range(0, bucket.size() - 1)]
	return {"kind": "normal", "room_path": String(pick.resource_path), "frozen": {}}


func _pick_act_elites() -> Array:
	var pool := _act_rooms("elite")
	var out: Array = []
	for duty in ELITE_DUTY_SEQ:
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
	# 池不足两只时的确定性兜底：补剩余未用精英。
	for r in pool:
		if out.size() >= ELITES_PER_ACT:
			break
		var p := String(r.resource_path)
		if not used_elites.has(p):
			out.append(p)
			used_elites.append(p)
	return out


func _elite_candidate() -> Dictionary:
	if pending.is_empty():
		return {}
	return {"kind": "elite", "room_path": String(pending[0]), "frozen": {}}


func _shop_candidate() -> Dictionary:
	var offers: Array = []
	if _ctrl != null and _ctrl._reward_system != null:
		var exclude: Array = []
		exclude.append_array(_ctrl.selected_charms)
		exclude.append_array(_ctrl.selected_skills)
		var ladder: Array = _ctrl._reward_system.roll_shop_ladder(act, {"exclude": exclude, "no_weapon_fallback": true})
		for slot in ladder:
			if slot is Dictionary and bool(slot.get("ok", false)):
				offers.append({"path": String(slot["path"]), "quality": String(slot.get("quality", ""))})
	return {"kind": "shop", "room_path": "", "frozen": {"special_kind": "shop", "offers": offers}}


func _chest_candidate() -> Dictionary:
	if _ctrl == null or _ctrl.run_setup == null:
		return {}
	var r: RoomData = _ctrl.run_setup.make_chest_room(act, _rng_special)
	return {"kind": "chest", "room_path": "", "frozen": (r.gimmick_params as Dictionary).duplicate(true)}


func _event_candidate() -> Dictionary:
	if _ctrl == null or _ctrl.run_setup == null:
		return {}
	var r: RoomData = _ctrl.run_setup.make_event_room(act, _rng_special, _events_used)
	return {"kind": "event", "room_path": "", "frozen": (r.gimmick_params as Dictionary).duplicate(true)}


func _has_fresh_event() -> bool:
	if _ctrl == null or _ctrl.run_setup == null:
		return false
	var pool: Array = _ctrl.run_setup._event_pool(act)
	for ev in pool:
		if not _events_used.has(String(ev.get("id", ""))):
			return true
	return false


func _room_from_candidate(c: Dictionary) -> RoomData:
	var kind := String(c.get("kind", ""))
	var frozen: Dictionary = c.get("frozen", {}) if c.get("frozen", {}) is Dictionary else {}
	match kind:
		"normal", "elite":
			var path := String(c.get("room_path", ""))
			if path == "" or not ResourceLoader.exists(path):
				return null
			return load(path) as RoomData
		"chest":
			var r := RoomData.new()
			r.name = "宝箱"
			r.kind = "chest"
			r.act = act
			r.gimmick_params = frozen.duplicate(true)
			r.mechanic_summary = "特殊房（进入时揭示内容）"
			return r
		"event":
			var r2 := RoomData.new()
			r2.name = "事件"
			r2.kind = "event"
			r2.act = act
			r2.gimmick_params = frozen.duplicate(true)
			r2.mechanic_summary = "特殊房（进入时揭示内容）"
			return r2
		"shop":
			return _ctrl.run_setup.make_shop_room(act, frozen.get("offers", []))
		"camp":
			return _ctrl.run_setup.make_camp_room(act)
	return null


# ---------------------------------------------------------------------------
# 序列化（E 组）：节点状态 + 当前岔路冻结候选；读档不重新生成
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"act": act,
		"index": index,
		"used": used.duplicate(true),
		"elites": act_elites.duplicate(),
		"pending": pending.duplicate(),
		"used_elites": used_elites.duplicate(),
		"used_normals": used_normals.duplicate(),
		"events_used": _events_used.duplicate(),
		"normal_slot": _normal_slot,
		# A 组：候选生成流的 {seed, state}。state 存十进制字符串（JSON double 会丢 64 位精度）。
		"rng": {
			"duty": {"seed": _rng_duty_seed, "state": str(_rng_duty.state)},
			"special": {"seed": _rng_special_seed, "state": str(_rng_special.state)},
		},
	}


func from_dict(state: Dictionary, frozen_candidates: Array) -> bool:
	if state.is_empty():
		return false
	act = maxi(1, int(state.get("act", 1)))
	index = clampi(int(state.get("index", 1)), 1, NODES_PER_ACT + 1)
	var u = state.get("used", {})
	used = (u as Dictionary).duplicate(true) if u is Dictionary else {"normal": 0, "shop": 0, "chest": 0, "event": 0, "camp_candidate": 0}
	if not used.has("normal"):
		used["normal"] = 0
	act_elites = _str_array(state.get("elites", []))
	pending = _str_array(state.get("pending", []))
	used_elites = _str_array(state.get("used_elites", []))
	used_normals = _str_array(state.get("used_normals", []))
	_events_used = _str_array(state.get("events_used", []))
	_normal_slot = int(state.get("normal_slot", 0))
	# A 组：随机流位置。先设 seed 再设 state；旧档无 rng → 按种子重建并提示。
	var rngd = state.get("rng", null)
	var sd := -1
	var ss := -1
	if rngd is Dictionary:
		sd = _restore_stream(_rng_duty, rngd.get("duty", null), _rng_duty_seed)
		ss = _restore_stream(_rng_special, rngd.get("special", null), _rng_special_seed)
	if sd <= 0 or ss <= 0:
		Debug.warn("本档不含随机流位置，未来路径可能与未中断局不同")
	else:
		_rng_duty_seed = sd
		_rng_special_seed = ss
	nodes = _make_nodes(act)
	var n := current_node()
	if not n.is_empty() and String(n.get("kind", "")) == "choice":
		n["candidates"] = _deep(frozen_candidates)
		n["frozen"] = true
	return true


# 读档恢复后当前岔路候选（原样，不重掷）。
func restored_candidates() -> Array:
	var n := current_node()
	if n.is_empty():
		return []
	return (n.get("candidates", []) as Array).duplicate(true)


# A 组：先设 seed 再设 state；返回实际使用的 seed（state 缺失/非法返回 -1 = 旧档回退）。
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
