extends RefCounted

# ============================================================================
# RunNodes — 房间节点状态机（九节点骨架，2026-12-12）
#
# 每幕 9 个实际节点（固定类型）：
#   1 battle         固定普通战（base 职责，无候选）
#   2 reward_battle  普通战 2（build 职责；Stage 1 直接进入，Stage 2 加方向卡）
#   3 reward_battle  普通战 3（operation 职责）
#   4 elite          固定精英 1（output）
#   5 interlude      幕间：商店 / 事件 / 宝箱（3/2/1/0 自适应）
#   6 reward_battle  普通战 4（operation 职责）
#   7 elite          固定精英 2（operation）
#   8 camp           固定营地
#   9 boss           幕底 Boss
# 三幕之后追加真·最终 Boss（沿用 run_include_final_boss）。
#
# 固定 7 战 = 4 普通 + 2 精英 + 1 Boss；普通/精英整局不重复。
# ria 不在此处：node_ria_for() 按「幕 × 节点」取值（2026-12-13 中档爬坡）。
#
# 确定性：普通/精英抽怪只读本局 duty 流（seed = shop_run_seed ^ 0x0D07）；
# 宝箱/事件内容只读 special 流（^ 0x5A17）；候选一旦生成即冻结，读档不重掷。
# 节点 1 固定普通战走独立派生种子（^ 0x0B47），不消耗候选流。
# ============================================================================

const NODES_PER_ACT := 9
const OPENING_NODE := 1
const INTERLUDE_NODE := 5
const CAMP_NODE := 8
const BOSS_NODE := 9
const REWARD_BATTLE_NODES: Array[int] = [2, 3, 6]
const ELITE_NODES: Array[int] = [4, 7]
const ELITES_PER_ACT := 2
const NORMALS_PER_ACT := 4
const INTERLUDE_TYPES: Array[String] = ["shop", "event", "chest"]

# 普通职责按节点固定：1 base / 2 build / 3 operation / 6 operation。
const NORMAL_DUTY_BY_NODE := {1: "base", 2: "build", 3: "operation", 6: "operation"}
# 精英职责按节点固定：4 output / 7 operation。
const ELITE_DUTY_BY_NODE := {4: "output", 7: "operation"}

const DUTY_RNG_XOR := 0x0D07
const SPECIAL_RNG_XOR := 0x5A17
const OPENING_RNG_XOR := 0x0B47
# 2026-12-12 奖励方向：节点 2/3/6 的方向流，独立于战斗/候选流。
const REWARD_TAG_RNG_XOR := 0x7A61
const REWARD_TAGS: Array[String] = ["symbol_mod", "rule_mod", "reel_control", "survival_resource"]
const REWARD_TAG_LABELS := {
	"symbol_mod": "符号改造",
	"rule_mod": "回路",
	"reel_control": "转轮操控",
	"survival_resource": "生存资源",
}

var _ctrl

# 事件系统段 3：事件唯一走 EventRuntime（旧 3 事件/开关已删除）。
const EventRuntimeScript = preload("res://scripts/events/event_runtime.gd")

var act := 1
var index := 1                       # 当前节点 1..9；10 = 本幕已走完
var nodes: Array = []                # 本幕 9 个节点（固定类型）
var used: Dictionary = {"normal": 0, "shop": 0, "chest": 0, "event": 0}
var act_elites: Array = []           # 本幕 2 只精英（room_path，顺序 = output → operation）
var used_elites: Array = []          # 整局已用精英（同一只整局只出现一次）
var used_normals: Array = []         # 整局已打过的普通怪 room_path（只在真正打过时登记）
var _events_used: Array = []         # 整局已结算事件 id（成功 apply 后才登记）
var _events_seen: Array = []         # 本幕已进入过的事件 id（放弃也算；换幕清空）

var _rng_duty := RandomNumberGenerator.new()
var _rng_special := RandomNumberGenerator.new()
var _rng_reward_tag := RandomNumberGenerator.new()
var _rng_duty_seed := 1
var _rng_special_seed := 1
var _rng_reward_tag_seed := 1


func _init(ctrl) -> void:
	_ctrl = ctrl
	var seed_v: int = 1
	if _ctrl != null:
		seed_v = maxi(1, int(_ctrl.shop_run_seed))
	_rng_duty_seed = maxi(1, seed_v ^ DUTY_RNG_XOR)
	_rng_special_seed = maxi(1, seed_v ^ SPECIAL_RNG_XOR)
	_rng_reward_tag_seed = maxi(1, seed_v ^ REWARD_TAG_RNG_XOR)
	_rng_duty.seed = _rng_duty_seed
	_rng_special.seed = _rng_special_seed
	_rng_reward_tag.seed = _rng_reward_tag_seed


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


# ---------------------------------------------------------------------------
# 骨架
# ---------------------------------------------------------------------------

func begin_act(a: int) -> bool:
	if _ctrl == null:
		return false
	act = maxi(1, a)
	index = 1
	nodes = _make_nodes(act)
	used = {"normal": 0, "shop": 0, "chest": 0, "event": 0}
	act_elites = _pick_act_elites()
	# 段 2 修正：seen 是本幕展示记账；换幕后放弃过的事件重新入池（used 仍跨幕）。
	_events_seen = []
	_generate_current()
	return true


static func kind_for_node(i: int) -> String:
	if i == OPENING_NODE:
		return "battle"
	if REWARD_BATTLE_NODES.has(i):
		return "reward_battle"
	if ELITE_NODES.has(i):
		return "elite"
	if i == INTERLUDE_NODE:
		return "interlude"
	if i == CAMP_NODE:
		return "camp"
	if i == BOSS_NODE:
		return "boss"
	return ""


static func needs_choice(kind: String) -> bool:
	return kind == "reward_battle" or kind == "interlude"


func _make_nodes(a: int) -> Array:
	var out: Array = []
	for i in range(1, NODES_PER_ACT + 1):
		var kind := kind_for_node(i)
		var duty := ""
		if NORMAL_DUTY_BY_NODE.has(i):
			duty = String(NORMAL_DUTY_BY_NODE[i])
		elif ELITE_DUTY_BY_NODE.has(i):
			duty = String(ELITE_DUTY_BY_NODE[i])
		out.append({
			"index": i,
			"act": a,
			"kind": kind,
			"duty": duty,
			"resolved_room": "",
			"candidates": [],
			"chosen": -1,
			"entered": false,   # 2026-12-13：固定节点确认卡点击后才置 true（存档随节点保存）
			"frozen": not needs_choice(kind),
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
	return not n.is_empty() and needs_choice(String(n.get("kind", "")))


func act_done() -> bool:
	return index > NODES_PER_ACT


func candidates() -> Array:
	var n := current_node()
	if n.is_empty():
		return []
	if not needs_choice(String(n.get("kind", ""))):
		return []
	if not bool(n.get("frozen", false)):
		_generate_current()
	return (n.get("candidates", []) as Array).duplicate(true)


func pending_candidates() -> Array:
	return candidates()


# 给玩家的公开卡面（只含类型 + 允许公开的摘要）。
# 不泄露精英身份/元素/弱点/掉落，不泄露宝箱内容、商店货架、事件名/选项；
# 也不含 room_path / frozen 等内部字段。下标与 candidates() 一一对应。
func public_candidates() -> Array:
	var out: Array = []
	var cands := candidates()
	var n := current_node()
	var node_kind := String(n.get("kind", "")) if not n.is_empty() else ""
	for i in cands.size():
		var c: Dictionary = cands[i]
		var view_kind := "reward_battle" if node_kind == "reward_battle" else String(c.get("kind", ""))
		out.append(_public_view(view_kind, i))
	return out


func _public_view(kind: String, i: int) -> Dictionary:
	match kind:
		"reward_battle":
			# 最小方向卡：只显示“普通战斗 + 方向名”，不泄露敌人/奖励/品质/概率。
			var n2 := current_node()
			var cands2: Array = n2.get("candidates", []) if not n2.is_empty() else []
			if i < 0 or i >= cands2.size():
				# 零合法方向：固定确认卡，只说是普通战斗。
				return {"index": i, "kind": "normal", "title": "普通战斗",
					"desc": "与敌人交战，胜利后获得战利品"}
			var tag := String((cands2[i] as Dictionary).get("reward_tag", ""))
			return {"index": i, "kind": "normal", "title": "普通战斗",
				"desc": "方向：%s\n本次战后奖励偏向该方向" % String(REWARD_TAG_LABELS.get(tag, tag)),
				"reward_tag": tag}
		"battle", "normal":
			return {"index": i, "kind": "normal", "title": "普通战斗", "desc": "与敌人交战，胜利后获得战利品"}
		"elite":
			return {"index": i, "kind": kind, "title": "精英战斗", "desc": "强敌挡路，击败后获得强化"}
		"boss":
			return {"index": i, "kind": kind, "title": "挑战首领", "desc": "迎战本幕首领"}
		"shop":
			return {"index": i, "kind": kind, "title": "购买补给", "desc": "进入商店购买补给"}
		"chest":
			return {"index": i, "kind": kind, "title": "一件未知物品", "desc": "内容未知，进入后揭示"}
		"event":
			return {"index": i, "kind": kind, "title": "未知遭遇", "desc": "遭遇未知事件"}
		"camp":
			return {"index": i, "kind": kind, "title": "营地", "desc": "休整恢复"}
	return {"index": i, "kind": kind, "title": "未知", "desc": ""}


# 固定节点（精英 / 营地 / Boss / 固定普通战）的确认卡：只公开类型与通用说明，
# 不泄露敌人身份、属性、机制。点击后由控制器直接进入，不走 node_choose。
func fixed_node_view() -> Dictionary:
	var n := current_node()
	if n.is_empty():
		return {}
	return _public_view(String(n.get("kind", "")), -1)



# ---------------------------------------------------------------------------
# 选择 / 推进
# ---------------------------------------------------------------------------

# 选择当前节点的候选（只记录，不推进；重复调用返回同一项，不消耗随机）。
func choose(i: int) -> Dictionary:
	var n := current_node()
	if n.is_empty() or not needs_choice(String(n.get("kind", ""))):
		return {}
	var cands: Array = candidates()
	if i < 0 or i >= cands.size():
		return {}
	if int(n.get("chosen", -1)) >= 0:
		return (cands[int(n["chosen"])] as Dictionary).duplicate(true)
	n["chosen"] = i
	var c: Dictionary = (cands[i] as Dictionary).duplicate(true)
	n["reward_tag"] = String(c.get("reward_tag", ""))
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
			# 进入事件房只算「已展示」，成功 apply 才记 used；放弃不记 used（seen 本幕有效）。
			mark_event_seen(eid)


# 段 2：事件记账。used = 成功结算（apply）后才写；seen = 进入过（放弃也写，本幕不再展示）。
func mark_event_used(id: String) -> void:
	mark_event_seen(id)
	if id != "" and not _events_used.has(id):
		_events_used.append(id)


func mark_event_seen(id: String) -> void:
	if id != "" and not _events_seen.has(id):
		_events_seen.append(id)


# 候选冻结/资格过滤用：已结算 + 已展示（放弃过）都不再出现。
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


# 结算当前节点并前进到下一点；到达 Boss 之后 index=10（本幕结束）。
func advance() -> bool:
	var n := current_node()
	if n.is_empty():
		return false
	if needs_choice(String(n.get("kind", ""))):
		var cands: Array = candidates()
		if cands.is_empty():
			# 零合法候选：幕间自动跳过；方向战照样进战斗（原始 Draft，不带 tag）。
			if String(n.get("kind", "")) == "reward_battle":
				var ep := String(n.get("enemy_path", ""))
				if ep != "":
					n["resolved_room"] = ep
		else:
			var idx := int(n.get("chosen", -1))
			if idx < 0:
				return false   # 未选择不可推进
			if idx >= cands.size():
				return false
			var c: Dictionary = cands[idx]
			n["resolved_room"] = _room_descriptor(c)
			if String(c.get("kind", "")) == "normal":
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
	if n.is_empty() or not needs_choice(String(n.get("kind", ""))):
		return null
	var idx := int(n.get("chosen", -1))
	if idx < 0:
		return null
	var c: Dictionary = (n.get("candidates", []) as Array)[idx]
	return _room_from_candidate(c)


# 固定节点（普通战 / 精英 / 营地 / Boss）也由本机生成实际 RoomData，
# 供 ROOMS 按节点逐步追加；幕间 / 方向战走 materialize_current()。
func materialize_node() -> RoomData:
	var r: RoomData = _materialize_node_inner()
	if r != null:
		r.node_index = int(index)
	return r


func _materialize_node_inner() -> RoomData:
	var n := current_node()
	if n.is_empty():
		return null
	var kind := String(n.get("kind", ""))
	if kind == "reward_battle" and (n.get("candidates", []) as Array).is_empty():
		# 零合法方向：用已冻结的同一敌人进战斗，reward_tag 为空（原始 Draft）。
		n["reward_tag"] = ""
		var ep := String(n.get("enemy_path", ""))
		if ep == "":
			return null
		return _room_from_candidate({"kind": "normal", "room_path": ep})
	if needs_choice(kind):
		return materialize_current()
	match kind:
		"battle":
			var r := opening_room()
			if r != null:
				var path := String(r.resource_path)
				if path != "" and not used_normals.has(path):
					used_normals.append(path)
				n["resolved_room"] = path
			return r
		"elite":
			return _elite_room_for_node(int(n.get("index", index)))
		"camp":
			return _ctrl.run_setup.make_camp_room(act)
		"boss":
			return act_boss()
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


# 本幕 Boss：固定节点 9 的房，提前用独立派生种子抽定（只读，不消耗候选流），
# 章节头需要在本幕第一个节点之前公开它。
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
	if n.is_empty():
		return
	var kind := String(n.get("kind", ""))
	if not needs_choice(kind):
		return
	if bool(n.get("frozen", false)):
		return
	if kind == "reward_battle":
		_generate_reward_battle(n)
	else:
		n["candidates"] = _interlude_candidates()
	n["frozen"] = true


# 节点 2/3/6：先冻结一场普通战（同一敌人），再从四个方向的无合法项里
# 无放回抽两个不同方向；两候选绑定同一 room_path。方向流独立，不消费 duty/战斗 RNG。
func _generate_reward_battle(n: Dictionary) -> void:
	var duty := String(NORMAL_DUTY_BY_NODE.get(int(n.get("index", index)), ""))
	var base := _normal_candidate(duty)
	var path := String(base.get("room_path", ""))
	n["enemy_path"] = path
	var legal := _legal_reward_tags()
	var picked: Array = []
	var pool: Array = legal.duplicate()
	var take := mini(2, pool.size())
	for i in take:
		var k := _rng_reward_tag.randi_range(0, pool.size() - 1)
		picked.append(String(pool[k]))
		pool.remove_at(k)
	n["reward_tags"] = picked.duplicate()
	var cands: Array = []
	if path != "":
		for tag in picked:
			cands.append({"kind": "normal", "room_path": path, "reward_tag": tag, "frozen": {}})
	n["candidates"] = cands
	if picked.is_empty():
		# 零合法方向：节点照样进战斗，但本次 Draft 不加 tag（原始 Draft）。
		n["reward_tag"] = ""
	elif int(n.get("chosen", -1)) >= 0:
		var idx := int(n["chosen"])
		if idx < cands.size():
			n["reward_tag"] = String((cands[idx] as Dictionary).get("reward_tag", ""))


# 只读查询四个方向；不生成卡、不消耗 RNG（奖励系统复用 Draft 合法性过滤）。
func _legal_reward_tags() -> Array:
	var out: Array = []
	for tag in REWARD_TAGS:
		if _reward_tag_legal(tag):
			out.append(tag)
	return out


func _reward_tag_legal(tag: String) -> bool:
	if _ctrl == null or _ctrl._reward_system == null:
		return false
	if not _ctrl._reward_system.has_method("has_legal_category"):
		return false
	return bool(_ctrl._reward_system.has_legal_category(tag))


# 幕间：事件 / 宝箱按合法内容 2/1/0 生成；商店改走每战歇页常驻入口，不再占卡位。
# 顺序固定为 事件→宝箱；两者都非法时返回空，控制器直接跳过节点 5。
func _interlude_candidates() -> Array:
	var picks: Array = []
	var ev := _event_candidate()
	if not _event_empty(ev):
		picks.append(ev)
	var chest := _chest_candidate()
	if not chest.is_empty():
		picks.append(chest)
	return picks


func _shop_legal(c: Dictionary) -> bool:
	var f = c.get("frozen", {})
	if not (f is Dictionary):
		return false
	var offers = (f as Dictionary).get("offers", [])
	return offers is Array and not (offers as Array).is_empty()


func _event_empty(c: Dictionary) -> bool:
	if c.is_empty():
		return true
	var f = c.get("frozen", {})
	if not (f is Dictionary):
		return true
	var d: Dictionary = f
	if bool(d.get("empty", false)):
		return true
	var eid := String(d.get("id", ""))
	return eid == "" or eid == "none"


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


func _normal_candidate(duty: String = "") -> Dictionary:
	var pool := _act_rooms("normal")
	if pool.is_empty():
		return {}
	# ② 过滤已打过的普通怪；候选生成阶段不登记（未选中可以再出现）。
	var unused: Array = []
	for r in pool:
		if not used_normals.has(String(r.resource_path)):
			unused.append(r)
	var source: Array = unused if not unused.is_empty() else pool
	var bucket: Array = []
	if duty != "":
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
	# 池不足两只时的确定性兜底：补剩余未用精英。
	for r in pool:
		if out.size() >= ELITES_PER_ACT:
			break
		var p := String(r.resource_path)
		if not used_elites.has(p):
			out.append(p)
			used_elites.append(p)
	return out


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
	var frozen: Dictionary = _ctrl.run_setup._freeze_event(act, _rng_special, event_ids_excluded())
	return {"kind": "event", "room_path": "", "frozen": frozen.duplicate(true)}


func _has_fresh_event() -> bool:
	if _ctrl == null or _ctrl.run_setup == null:
		return false
	return not EventRuntimeScript.new(_ctrl).eligible(act, event_ids_excluded()).is_empty()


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
# 序列化：节点状态 + 当前候选；读档不重新生成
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
		# 当前节点完整现场：候选/已选下标/敌人路径/方向/tag/结算状态。
		"current": _serialize_node(current_node()),
		# 候选生成流的 {seed, state}。state 存十进制字符串（JSON double 会丢 64 位精度）。
		"rng": {
			"duty": {"seed": _rng_duty_seed, "state": str(_rng_duty.state)},
			"special": {"seed": _rng_special_seed, "state": str(_rng_special.state)},
			"reward_tag": {"seed": _rng_reward_tag_seed, "state": str(_rng_reward_tag.state)},
		},
	}


func _serialize_node(n: Dictionary) -> Dictionary:
	if n.is_empty():
		return {}
	var out: Dictionary = {}
	for k in ["index", "act", "kind", "duty", "resolved_room", "chosen", "entered", "frozen",
			"enemy_path", "reward_tag"]:
		out[k] = n.get(k)
	out["candidates"] = _deep(n.get("candidates", []))
	out["reward_tags"] = _deep(n.get("reward_tags", []))
	return out


func from_dict(state: Dictionary, frozen_candidates: Array) -> bool:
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
	# 随机流位置。先设 seed 再设 state；旧档无 rng → 按种子重建并提示。
	var rngd = state.get("rng", null)
	var sd := -1
	var ss := -1
	var sr := -1
	if rngd is Dictionary:
		sd = _restore_stream(_rng_duty, rngd.get("duty", null), _rng_duty_seed)
		ss = _restore_stream(_rng_special, rngd.get("special", null), _rng_special_seed)
		sr = _restore_stream(_rng_reward_tag, rngd.get("reward_tag", null), _rng_reward_tag_seed)
	if sd <= 0 or ss <= 0:
		Debug.warn("本档不含随机流位置，未来路径可能与未中断局不同")
	else:
		_rng_duty_seed = sd
		_rng_special_seed = ss
	if sr > 0:
		_rng_reward_tag_seed = sr
	nodes = _make_nodes(act)
	var n := current_node()
	var cur = state.get("current", null)
	var cur_ok: bool = cur is Dictionary and int((cur as Dictionary).get("index", -1)) == index
	if not n.is_empty() and cur_ok and (cur as Dictionary).has("entered"):
		n["entered"] = bool((cur as Dictionary)["entered"])
	if not n.is_empty() and needs_choice(String(n.get("kind", ""))):
		n["candidates"] = _deep(frozen_candidates)
		n["frozen"] = true
		# 2026-12-12：恢复当前节点现场（方向/敌人/已选下标/结算状态），读档不重掷。
		if cur_ok:
			for k in ["resolved_room", "chosen", "enemy_path", "reward_tag"]:
				if (cur as Dictionary).has(k):
					n[k] = cur[k]
			if (cur as Dictionary).has("candidates"):
				n["candidates"] = _deep((cur as Dictionary).get("candidates", []))
			if (cur as Dictionary).has("reward_tags"):
				n["reward_tags"] = _deep((cur as Dictionary).get("reward_tags", []))
	return true


# 读档恢复后当前节点候选（原样，不重掷）。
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
