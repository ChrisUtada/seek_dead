extends Node

# ============================================================================
# 房间节点状态机契约（九节点骨架，2026-12-12）
#
# 结构：每幕 9 个实际节点、固定 7 战（4 普通 + 2 精英 + 1 Boss）：
#   1 battle / 2 reward_battle / 3 reward_battle / 4 elite / 5 interlude /
#   6 reward_battle / 7 elite / 8 camp / 9 boss；三幕后追加最终 Boss。
# 普通职责：base / build / operation / operation；精英：output / operation。
# 幕间：商店 / 事件 / 宝箱按 3/2/1/0 自适应。
# ria：普通 2 / 精英 4 / 幕底 Boss 5 / 最终 Boss 6（平档，节点号不驱动）。
# 存档：nodes/pending_candidates 入档；跨进程 from_dict 后候选不变。
# 旧 §13 曝光队列与 F15–F22 断言已随旧算法删除。
#
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/run_nodes_contract_test.tscn
# 子进程：同一场景带 -- --mode=nodes-child。
# 隔离 APPDATA 运行。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const RUN_NODES = preload("res://scripts/systems/run_nodes.gd")
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")
const EventRuntimeScript = preload("res://scripts/events/event_runtime.gd")
const TestRooms = preload("res://tests/helpers/test_rooms.gd")
const RunTelemetryScript = preload("res://scripts/systems/run_telemetry.gd")

const SEED := 20261210
const CHILD_OUT := "user://nodes_child_candidates.json"

# F8 快照：run_node_mode=false、forced_run_seed=SEED 时的线性 25 房序列。
# 线性（legacy）口径本段不变，快照用于确认九节点改动没有波及旧布局。
const ROOM_SNAPSHOT: Array = [
	"res://resources/rooms/a1_swarm_ice.tres",
	"res://resources/rooms/toxin_spore.tres",
	"synthetic:chest:1",
	"res://resources/rooms/acid_golem.tres",
	"res://resources/rooms/cracked_statue.tres",
	"res://resources/rooms/a1_elite_caster_poison.tres",
	"synthetic:camp:1",
	"res://resources/rooms/frozen_urn.tres",
	"res://resources/rooms/a2_brute_dark.tres",
	"res://resources/rooms/a2_trickster_none.tres",
	"synthetic:event:2",
	"res://resources/rooms/blasphemy_priest.tres",
	"res://resources/rooms/a2_caster_poison.tres",
	"res://resources/rooms/abyssal_cantor.tres",
	"synthetic:camp:2",
	"res://resources/rooms/manic_elementalist.tres",
	"res://resources/rooms/a3_brute_none.tres",
	"res://resources/rooms/collapsing_core.tres",
	"synthetic:chest:3",
	"res://resources/rooms/annihilation_lord.tres",
	"res://resources/rooms/void_echo.tres",
	"res://resources/rooms/final_watcher.tres",
	"synthetic:camp:3",
	"res://resources/rooms/shattered_king.tres",
	"res://resources/rooms/hero_shadow.tres",
]

const EXPECTED_KINDS: Array[String] = [
	"battle", "reward_battle", "reward_battle", "elite", "interlude",
	"reward_battle", "elite", "camp", "boss",
]

var _checks := 0
var _fails := 0
var _duel = null
var _mode := ""


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var s := String(a)
		if s.begins_with("--mode="):
			_mode = s.trim_prefix("--mode=")
	if _mode == "nodes-child":
		_child()
		return
	await _run()
	print("NODES|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	RUN_SAVE.clear_save()
	get_tree().quit(1 if _fails > 0 else 0)


func _child() -> void:	# 跨进程：只做 from_dict，不读 controller / 不重掷。
	var f := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.READ)
	if f == null:
		print("NODES|CHILD FAIL no save")
		get_tree().quit(1)
		return
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Dictionary):
		print("NODES|CHILD FAIL parse")
		get_tree().quit(1)
		return
	var d: Dictionary = parsed
	var rn = RUN_NODES.new(null)
	var ok: bool = rn.from_dict(d.get("nodes", {}), d.get("pending_candidates", []))
	var out := FileAccess.open(CHILD_OUT, FileAccess.WRITE)
	out.store_string(JSON.stringify(rn.restored_candidates()))
	out.close()
	print("NODES|CHILD %s" % ("PASS" if ok else "FAIL"))
	get_tree().quit(0 if ok else 1)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("NODES|FAIL|" + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _boot() -> void:
	RUN_SAVE.clear_save()
	seed(SEED)
	_duel = (load(DUEL_SCENE) as PackedScene).instantiate()
	add_child(_duel)
	await _frames(3)
	_duel.demo_config.enabled = false
	_duel.demo_config.act_only = false
	_duel.forced_run_seed = SEED
	_duel.node_mode_override = false   # 数据层套件默认线性；节点状态机单独构造
	_duel._confirm_loadout()
	await _frames(3)
	_duel.reel_system._timer.stop()


func _kinds(cands: Array) -> Array:
	var out: Array = []
	for c in cands:
		out.append(String((c as Dictionary).get("kind", "")))
	return out


static func _norm(v):
	if v is float and is_equal_approx(v, roundf(v)):
		return int(v)
	if v is Dictionary:
		var d := {}
		for k in v:
			d[String(k)] = _norm(v[k])
		return d
	if v is Array:
		var a: Array = []
		for x in v:
			a.append(_norm(x))
		return a
	return v


static func _canon(text: String) -> String:
	var parsed = JSON.parse_string(text)
	if parsed == null:
		return text
	return JSON.stringify(_norm(parsed))


func _room_key(r: RoomData) -> String:
	var p := String(r.resource_path)
	if p == "":
		return "synthetic:%s:%d" % [String(r.kind), int(r.act)]
	return p


# 走完整一幕：固定节点直接材质化；reward_battle 选唯一候选；幕间按偏好选特殊房。
# 返回本幕实际房序列（kind）。
func _walk_act(rn, special_pref: String = "shop") -> Array:
	var seq: Array = []
	for node in range(1, RUN_NODES.NODES_PER_ACT + 1):
		_check(int(rn.index) == node, "N1 当前节点 = %d（实为 %d）" % [node, int(rn.index)])
		var kind := RUN_NODES.kind_for_node(node)
		_check(String(rn.current_node().get("kind", "")) == kind,
			"N1 节点 %d 类型 %s（实为 %s）" % [node, kind, String(rn.current_node().get("kind", ""))])
		if rn.is_choice_node():
			var cands: Array = rn.candidates()
			var pick := 0
			if kind == "interlude":
				pick = _pick_kind(cands, special_pref)
				if pick < 0:
					pick = 0
			_check(pick >= 0 and not rn.choose(pick).is_empty(),
				"N1 节点 %d 选择候选 %d" % [node, pick])
		var r: RoomData = rn.materialize_node()
		_check(r != null, "N1 节点 %d 可材质化" % node)
		if r != null:
			seq.append(String(r.kind))
		_check(rn.advance(), "N1 节点 %d 可推进" % node)
	_check(rn.act_done(), "N1 第 9 节点后本幕结束")
	return seq


func _pick_kind(cands: Array, kind: String) -> int:
	for i in cands.size():
		if String((cands[i] as Dictionary).get("kind", "")) == kind:
			return i
	return -1


func _all_event_ids(act: int) -> Array:
	var out: Array = []
	for e in EventRuntimeScript.new(_duel).catalog_pool(act):
		out.append(String(e.id))
	return out


# 在当前幕节点 5 上强制重新生成幕间候选（清冻结点）。
func _interlude(rn) -> Array:
	rn.index = RUN_NODES.INTERLUDE_NODE
	var n: Dictionary = rn.current_node()
	n["frozen"] = false
	n["candidates"] = []
	n["chosen"] = -1
	return rn.candidates()


func _run() -> void:
	await _boot()

	# ---- N1 九节点骨架 / 固定 7 战 / 职责 / 平档 ria ----
	var rn_seq = RUN_NODES.new(_duel)
	for a in [1, 2, 3]:
		var rn = rn_seq
		_check(rn.begin_act(a), "N1 begin_act(%d) 成功" % a)
		_check(rn.nodes.size() == 9, "N1 第 %d 幕 9 节点（实为 %d）" % [a, rn.nodes.size()])
		var kinds: Array = []
		for n in rn.nodes:
			kinds.append(String(n.get("kind", "")))
		_check(kinds == EXPECTED_KINDS, "N1 第 %d 幕节点类型固定（%s）" % [a, str(kinds)])
		var counts := {"normal": 0, "elite": 0, "boss": 0, "camp": 0, "interlude": 0}
		for n in rn.nodes:
			var k := String(n.get("kind", ""))
			if k == "battle" or k == "reward_battle":
				counts["normal"] += 1
			elif counts.has(k):
				counts[k] += 1
		_check(int(counts["normal"]) == 4, "N1 第 %d 幕 4 普通战（%d）" % [a, int(counts["normal"])])
		_check(int(counts["elite"]) == 2, "N1 第 %d 幕 2 精英（%d）" % [a, int(counts["elite"])])
		_check(int(counts["boss"]) == 1, "N1 第 %d 幕 1 Boss（%d）" % [a, int(counts["boss"])])
		_check(int(counts["camp"]) == 1, "N1 第 %d 幕 1 营地（节点 8）" % a)
		_check(int(counts["interlude"]) == 1, "N1 第 %d 幕 1 幕间（节点 5）" % a)
		var duties: Array = []
		for n in rn.nodes:
			duties.append(String(n.get("duty", "")))
		_check(duties[0] == "base" and duties[1] == "build" and duties[2] == "operation"
			and duties[5] == "operation",
			"N1 第 %d 幕普通职责 base/build/operation/operation（%s）" % [a, str(duties)])
		_check(duties[3] == "output" and duties[6] == "operation",
			"N1 第 %d 幕精英职责 output/operation（%s）" % [a, str(duties)])
		_check(rn.act_elites.size() == 2, "N1 第 %d 幕开始时冻结 2 只精英（%d）" % [a, rn.act_elites.size()])
		for p in rn.act_elites:
			var er := load(String(p)) as RoomData
			_check(er != null and String(er.kind) == "elite", "N1 精英路径有效（%s）" % String(p))
		# 整只精英整局不重复：第 a 幕新增的 2 只不与前面重复。
		var seen_e := {}
		for i in rn.used_elites.size():
			_check(not seen_e.has(String(rn.used_elites[i])), "N1 精英整局不重复（%s）" % String(rn.used_elites[i]))
			seen_e[String(rn.used_elites[i])] = true
		_check(rn.used_elites.size() == 2 * a, "N1 第 %d 幕累计 %d 只不重复精英（%d）" % [a, 2 * a, rn.used_elites.size()])
		_test_ria(rn, a)

	# ---- N2 固定节点直接推进（节点 1/4/7/8/9 无候选、无单选项界面）----
	var rn2 = RUN_NODES.new(_duel)
	rn2.begin_act(1)
	_check(not rn2.is_choice_node(), "N2 节点 1 不是候选节点")
	_check(rn2.candidates().is_empty(), "N2 节点 1 无候选")
	_check(rn2.public_candidates().is_empty(), "N2 节点 1 无公开卡面")
	var open1: RoomData = rn2.materialize_node()
	_check(open1 != null and String(open1.kind) == "normal", "N2 节点 1 直接进入普通战")
	_check(rn2.materialize_node() == open1, "N2 节点 1 重复取房仍是同一只")
	_check(rn2.used_normals.has(String(open1.resource_path)), "N2 节点 1 的房已登记（不重复抽）")
	_check(rn2.advance(), "N2 节点 1 直接推进")
	_check(rn2.index == 2 and rn2.is_choice_node(), "N2 节点 2 是方向战候选节点")
	var legal_tags: Array = _legal_tags()
	_check(legal_tags.size() >= 1, "N2 四方向至少一个合法（%d）" % legal_tags.size())
	var want2: int = mini(2, legal_tags.size())
	var c2: Array = rn2.candidates()
	_check(c2.size() == want2, "N2 节点 2 生成 %d 个方向候选（%d）" % [want2, c2.size()])
	if c2.size() == 2:
		_check(String(c2[0].get("room_path", "")) == String(c2[1].get("room_path", "")),
			"N2 节点 2 两候选同一敌人路径")
		_check(String(c2[0].get("reward_tag", "")) != String(c2[1].get("reward_tag", "")),
			"N2 节点 2 两方向不同（%s/%s）" % [c2[0].get("reward_tag", ""), c2[1].get("reward_tag", "")])
	for c in c2:
		_check(RUN_NODES.REWARD_TAGS.has(String(c.get("reward_tag", ""))),
			"N2 方向属于四类（%s）" % c.get("reward_tag", ""))
	_check(not rn2.choose(0).is_empty(), "N2 节点 2 选择方向")
	_check(String(rn2.current_node().get("reward_tag", "")) == String(c2[0].get("reward_tag", "")),
		"N2 选择后节点写入 reward_tag")
	_check(String((rn2.materialize_node() as RoomData).kind) == "normal", "N2 节点 2 材质化为普通战")
	rn2.advance()
	_check(rn2.index == 3 and rn2.candidates().size() == want2, "N2 节点 3 同口径方向候选")
	rn2.choose(0)
	rn2.advance()
	_check(rn2.index == 4 and not rn2.is_choice_node(), "N2 节点 4 精英无候选")
	var e4: RoomData = rn2.materialize_node()
	_check(e4 != null and String(e4.kind) == "elite" and String(e4.duty) == "output",
		"N2 节点 4 = output 精英（%s/%s）" % [String(e4.kind) if e4 else "", String(e4.duty) if e4 else ""])
	_check(String(e4.resource_path) == String(rn2.act_elites[0]), "N2 节点 4 使用本幕第 1 只精英")
	rn2.advance()
	_check(rn2.index == 5 and rn2.is_choice_node(), "N2 节点 5 = 幕间候选节点")
	var i5: Array = rn2.candidates()
	_check(i5.size() >= 1 and i5.size() <= 3, "N2 幕间候选 1..3（%d）" % i5.size())
	var kinds5 := _kinds(i5)
	_check(kinds5 == ["shop", "event", "chest"] or kinds5 == ["shop", "chest"]
		or kinds5 == ["event", "chest"] or kinds5 == ["chest"],
		"N2 幕间候选只含 shop/event/chest 且顺序固定（%s）" % str(kinds5))
	rn2.choose(0)
	rn2.advance()
	_check(rn2.index == 6 and rn2.candidates().size() == want2, "N2 节点 6 方向候选")
	rn2.choose(0)
	rn2.advance()
	_check(rn2.index == 7 and not rn2.is_choice_node(), "N2 节点 7 精英无候选")
	var e7: RoomData = rn2.materialize_node()
	_check(e7 != null and String(e7.kind) == "elite" and String(e7.duty) == "operation",
		"N2 节点 7 = operation 精英（%s/%s）" % [String(e7.kind) if e7 else "", String(e7.duty) if e7 else ""])
	_check(String(e7.resource_path) == String(rn2.act_elites[1]), "N2 节点 7 使用本幕第 2 只精英")
	rn2.advance()
	_check(rn2.index == 8 and not rn2.is_choice_node(), "N2 节点 8 营地无候选")
	var camp8: RoomData = rn2.materialize_node()
	_check(camp8 != null and String(camp8.kind) == "camp", "N2 节点 8 直接进入营地")
	rn2.advance()
	_check(rn2.index == 9 and not rn2.is_choice_node(), "N2 节点 9 Boss 无候选")
	var boss9: RoomData = rn2.materialize_node()
	_check(boss9 != null and String(boss9.kind) == "boss", "N2 节点 9 直接进入 Boss")
	rn2.advance()
	_check(rn2.act_done() and int(rn2.index) == 10, "N2 Boss 后本幕结束")

	# ---- N3 整幕真实走完：4 普通 + 2 精英 + 1 Boss，普通/精英不重复 ----
	var rn3 = RUN_NODES.new(_duel)
	rn3.begin_act(1)
	var seq3 := _walk_act(rn3)
	var n_normal := 0
	var n_elite := 0
	var n_boss := 0
	for k in seq3:
		match String(k):
			"normal": n_normal += 1
			"elite": n_elite += 1
			"boss": n_boss += 1
	_check(n_normal == 4, "N3 第 1 幕普通战 4 场（%d）" % n_normal)
	_check(n_elite == 2, "N3 第 1 幕精英 2 场（%d）" % n_elite)
	_check(n_boss == 1, "N3 第 1 幕 Boss 1 场（%d）" % n_boss)
	_check(seq3.size() == 9, "N3 第 1 幕 9 个节点（%d）" % seq3.size())

	# ---- N4 幕间 3/2/1/0 自适应 ----
	var rn4 = RUN_NODES.new(_duel)
	rn4.begin_act(1)
	var i3 := _interlude(rn4)
	_check(i3.size() == 2 and _kinds(i3) == ["event", "chest"],
		"N4 两类合法 → 事件/宝箱二选一（%s）" % str(_kinds(i3)))
	# 1 类：把本幕全部事件标记 used → 只剩宝箱。
	var rn4b = RUN_NODES.new(_duel)
	rn4b.begin_act(1)
	rn4b._events_used = _all_event_ids(1)
	var i2 := _interlude(rn4b)
	_check(i2.size() == 1 and _kinds(i2) == ["chest"],
		"N4 单类合法 → 只剩宝箱（%s）" % str(_kinds(i2)))
	# 1 类（空奖励层）：商店已不占卡位；事件已用完 → 仍只剩宝箱。
	var real_rs = _duel._reward_system
	_duel._reward_system = _StubReward.new(real_rs)
	var rn4c = RUN_NODES.new(_duel)
	rn4c.begin_act(1)
	rn4c._events_used = _all_event_ids(1)
	var i1 := _interlude(rn4c)
	_duel._reward_system = real_rs
	_check(i1.size() == 1 and _kinds(i1) == ["chest"],
		"N4 单类合法 → 只剩宝箱（直接进入）（%s）" % str(_kinds(i1)))
	# 0 类：商店/事件/宝箱都无合法内容 → 候选为空，控制器跳过幕间。
	var stub = _StubCtrl.new()
	stub.ALL_ROOMS = _duel.ALL_ROOMS
	stub.shop_run_seed = SEED
	var rn4d = RUN_NODES.new(stub)
	rn4d.begin_act(1)
	var i0 := _interlude(rn4d)
	_check(i0.is_empty(), "N4 零类合法 → 无候选（跳过幕间，不补发）（%d）" % i0.size())

	# ---- N5 事件 seen/used（幕间进入 / 改选 / 换幕）----
	var rn5 = RUN_NODES.new(_duel)
	rn5.begin_act(1)
	var i5b := _interlude(rn5)
	var ev_i := _pick_kind(i5b, "event")
	_check(ev_i >= 0, "N5 幕间存在事件卡")
	if ev_i >= 0:
		var ev_id := String(((i5b[ev_i] as Dictionary).get("frozen", {}) as Dictionary).get("id", ""))
		_check(rn5.event_seen_ids().is_empty() and rn5.event_used_ids().is_empty(),
			"N5 未进入事件前不写 seen/used")
		rn5.choose(ev_i)
		_check(rn5.event_seen_ids().has(ev_id), "N5 进入事件 → 写本幕 seen（%s）" % ev_id)
		_check(not rn5.event_used_ids().has(ev_id), "N5 进入事件未结算 → 不写 used")
		rn5.mark_event_used(ev_id)
		_check(rn5.event_used_ids().has(ev_id), "N5 成功结算 → 写 used（%s）" % ev_id)
	# 改选宝箱：事件卡只是被展示，不写 seen/used。
	var rn5b = RUN_NODES.new(_duel)
	rn5b.begin_act(1)
	var i5c := _interlude(rn5b)
	var chest_i := _pick_kind(i5c, "chest")
	_check(chest_i >= 0, "N5 幕间存在宝箱卡")
	rn5b.choose(chest_i)
	_check(rn5b.event_seen_ids().is_empty() and rn5b.event_used_ids().is_empty(),
		"N5 改选宝箱 → 事件 seen/used 均不写")
	# 换幕：seen 清空；used 跨幕保留。
	var rn5c = RUN_NODES.new(_duel)
	rn5c.begin_act(1)
	var i5d := _interlude(rn5c)
	var ev_i2 := _pick_kind(i5d, "event")
	if ev_i2 >= 0:
		var eid2 := String(((i5d[ev_i2] as Dictionary).get("frozen", {}) as Dictionary).get("id", ""))
		rn5c.choose(ev_i2)
		rn5c.mark_event_used(eid2)
		rn5c.begin_act(2)
		_check(rn5c.event_seen_ids().is_empty(), "N5 换幕 → seen 清空")
		_check(rn5c.event_used_ids().has(eid2), "N5 used 跨幕保留（%s）" % eid2)

	# ---- N6 冻结 / 存档 / 跨进程 ----
	var rn6 = RUN_NODES.new(_duel)
	rn6.begin_act(1)
	var c60 := JSON.stringify(_interlude(rn6))
	var c61 := JSON.stringify(rn6.candidates())
	_check(c60 == c61, "N6 重复读取候选逐字节一致")
	rn6.choose(0)
	_check(JSON.stringify(rn6.candidates()) == c60, "N6 选择后候选不变")
	_check(bool(rn6.current_node().get("frozen", false)), "N6 当前节点已标记冻结")
	# 存到事件房前（room_index = -1）：写档后跨进程 from_dict。
	_duel.run_nodes = rn6
	var saved := RUN_SAVE.save_run(_duel, int(_duel.room_index))
	_check(saved, "N6 存档写入成功")
	var txt := ""
	if FileAccess.file_exists(RUN_SAVE.SAVE_PATH):
		var f := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.READ)
		txt = f.get_as_text()
		f.close()
	var parsed = JSON.parse_string(txt)
	_check(parsed is Dictionary, "N6 存档可解析")
	if parsed is Dictionary:
		var d: Dictionary = parsed
		_check(int(d.get("save_version", 0)) == 2, "N6 存档版本 = 2")
		_check(d.get("nodes", null) is Dictionary, "N6 存档含 nodes")
		var fc = d.get("pending_candidates", [])
		_check(fc is Array and not (fc as Array).is_empty(), "N6 存档含当前幕间候选")
		var nd: Dictionary = d.get("nodes", {})
		for k in ["act", "index", "used", "elites", "used_normals", "rng"]:
			_check(nd.has(k), "N6 nodes 含字段 %s" % k)
		_check(_canon(JSON.stringify(fc)) == _canon(c60), "N6 存档候选与冻结候选一致")
		var rn7 = RUN_NODES.new(null)
		_check(rn7.from_dict(nd, fc), "N6 from_dict 成功")
		_check(_canon(JSON.stringify(rn7.restored_candidates())) == _canon(c60),
			"N6 from_dict 后候选不变")
	# 跨进程：子进程只 from_dict 并写出候选，父进程比对。
	var proj := ProjectSettings.globalize_path("res://")
	var args := ["--headless", "--fixed-fps", "60", "--path", proj,
		"res://tests/run_nodes_contract_test.tscn", "--", "--mode=nodes-child"]
	var out: Array = []
	var code := OS.execute(OS.get_executable_path(), args, out, true)
	_check(code == 0, "N6 子进程 from_dict 成功（exit=%d）" % code)
	var child_txt := ""
	if FileAccess.file_exists(CHILD_OUT):
		var cf := FileAccess.open(CHILD_OUT, FileAccess.READ)
		child_txt = cf.get_as_text()
		cf.close()
		DirAccess.remove_absolute(CHILD_OUT)
	_check(child_txt != "", "N6 子进程写出恢复候选")
	_check(child_txt == "" or _canon(child_txt) == _canon(c60), "N6 跨进程恢复候选一致")

	# ---- N7 线性口径不受影响（25 房快照）----
	_duel.node_mode_override = false
	_check(not _duel.node_mode_enabled(), "N7 覆盖位关闭时走线性口径")
	var rooms: Array = _duel._build_run()
	var paths: Array = []
	for r in rooms:
		paths.append(_room_key(r))
	if ROOM_SNAPSHOT.is_empty():
		print("NODES|SNAPSHOT " + JSON.stringify(paths))
	else:
		_check(paths == ROOM_SNAPSHOT, "N7 线性 25 房序列与快照一致（实为 %d 房）" % paths.size())
		if paths != ROOM_SNAPSHOT:
			print("NODES|SNAPSHOT-ACTUAL " + JSON.stringify(paths))

	# ---- N8 测试取房接口 ----
	var r14: RoomData = TestRooms.by_path("res://resources/rooms/a1_brute_none.tres")
	_check(r14 != null and String(r14.kind) == "normal" and int(r14.act) == 1,
		"N8 by_path 按路径取房")
	_check(TestRooms.by_path("res://resources/rooms/__missing__.tres") == null,
		"N8 by_path 缺失路径返回 null")
	_check(TestRooms.by_name(_duel, String(r14.name)) == r14, "N8 by_name 取到同一房")
	var e8: RoomData = TestRooms.first_by(_duel, 2, "elite")
	_check(e8 != null and int(e8.act) == 2 and String(e8.kind) == "elite", "N8 first_by 按幕+类型取房")
	var s1: RoomData = TestRooms.scenario(_duel, 1, 2)
	var s2: RoomData = TestRooms.scenario(_duel, 1, 2)
	_check(s1 != null and s2 != null and String(s1.resource_path) == String(s2.resource_path),
		"N8 scenario 固定种子可复现（%s）" % (String(s1.resource_path) if s1 != null else "null"))
	_check(s1 != null and String(s1.kind) == "normal", "N8 scenario 节点 2 = 普通战")
	var se: RoomData = TestRooms.scenario(_duel, 1, 4)
	_check(se != null and String(se.kind) == "elite", "N8 scenario 节点 4 = 精英")
	var notice: String = TestRooms.legacy_skip_notice("原因")
	_check(notice.begins_with("LEGACYONLY|SKIP|") and notice.ends_with("原因"),
		"N8 legacy-only 跳过必须带可见标记（%s）" % notice)
	var is_legacy := OS.get_environment("SEEK_DEAD_LEGACY_NODES") == "1"
	_check(TestRooms.legacy_only("N8 口径检查") == not is_legacy,
		"N8 legacy_only 只在旧口径返回 false（env=%s）" % OS.get_environment("SEEK_DEAD_LEGACY_NODES"))


	# ---- N9 奖励方向（Stage 2）：合法查询 / ×2.5 / 同敌人 / 重抽 / 存档 ----
	var rs = _duel._reward_system
	var comp = rs._draft_composer
	var snap = RunStateAnalyzer.capture(_duel)
	comp.set_owned_ids([])
	for tag in RUN_NODES.REWARD_TAGS:
		_check(rs.has_legal_category(tag), "N9 四方向合法查询：%s" % tag)
	_check(not rs.has_legal_category("bogus"), "N9 非方向类别返回 false")
	var all_ids: Array = []
	for d in RewardRegistry.load_valid():
		all_ids.append(String(d.id))
	comp.set_owned_ids(all_ids)
	for tag in RUN_NODES.REWARD_TAGS:
		_check(not comp.has_legal_category(snap, tag, []), "N9 无合法候选时 %s = false" % tag)
	comp.set_owned_ids([])
	_check(RewardRegistry.count() == 18, "N9 奖励定义数量未变（%d）" % RewardRegistry.count())

	# ×2.5 只放大 tag 类别并在归一化前生效；槽位/品质/数量/上限不变。
	var base_draft = comp.compose(snap, 3, false, [], false, "")
	var w0: Dictionary = comp._last_category_weights.duplicate(true)
	var tag_draft = comp.compose(snap, 3, false, [], false, "rule_mod")
	var w1: Dictionary = comp._last_category_weights.duplicate(true)
	print("N9|WEIGHTS|base=%s|tagged=%s" % [JSON.stringify(w0), JSON.stringify(w1)])
	_check(comp.last_reward_tag == "rule_mod" and comp.last_reward_tag_applied,
		"N9 compose 记录并应用 tag")
	_check(base_draft.rewards.size() == 3 and tag_draft.rewards.size() == 3,
		"N9 ×2.5 不改槽位数量（3/3）")
	_check(abs(_sum_weights(w0) - 100.0) < 1e-6 and abs(_sum_weights(w1) - 100.0) < 1e-6,
		"N9 tag 前后类别权重均归一化到 100")
	var scale: float = float(w1["symbol_mod"]) / float(w0["symbol_mod"])
	_check(abs(float(w1["rule_mod"]) - float(w0["rule_mod"]) * scale * 2.5) < 1e-6,
		"N9 tag 类别 ×2.5（%.4f→%.4f）" % [float(w0["rule_mod"]), float(w1["rule_mod"])])
	var only_tag := true
	for c in w0:
		if String(c) == "rule_mod":
			continue
		if abs(float(w1[c]) - float(w0[c]) * scale) > 1e-6:
			only_tag = false
	_check(only_tag, "N9 非 tag 类别同比例缩放（未改槽位/品质/上限）")
	var bad_boost: Dictionary = CategoryResolver.apply_tag_boost(w0, "bogus")
	_check(not bool(bad_boost.get("applied", true)), "N9 非方向 tag 不放大")
	_check(_sum_weights(bad_boost.get("weights", {})) == _sum_weights(w0),
		"N9 非方向 tag 权重不变")
	# tag 作用于三个槽（不是只 Slot C）：同一随机种子跑 80 对，逐槽比较 tag 类别出现率。
	var base_hits := [0, 0, 0]
	var tag_hits := [0, 0, 0]
	for i in 80:
		comp._rng.seed = 9000 + i
		comp.compose(snap, 3, false, [], false, "")
		for slot in 3:
			if slot < comp._last_slot_trace.size() and String(comp._last_slot_trace[slot]).contains(":rule_mod/"):
				base_hits[slot] += 1
		comp._rng.seed = 9000 + i
		comp.compose(snap, 3, false, [], false, "rule_mod")
		for slot in 3:
			if slot < comp._last_slot_trace.size() and String(comp._last_slot_trace[slot]).contains(":rule_mod/"):
				tag_hits[slot] += 1
	for slot in 3:
		_check(int(tag_hits[slot]) > int(base_hits[slot]),
			"N9 ×2.5 作用于槽 %d（%d→%d/80）" % [slot, int(base_hits[slot]), int(tag_hits[slot])])

	# 重抽保留同一 tag；tag 无合法候选时移除类别、其余重归一化、遥测 unavailable。
	var prev_ids: Array = []
	for d in tag_draft.rewards:
		prev_ids.append(String(d.id))
	var rr_draft = comp.compose_reroll(snap, prev_ids, 3, false, [], false, "rule_mod")
	_check(comp.last_reward_tag == "rule_mod" and comp.last_reward_tag_applied,
		"N9 重抽保留同一 tag 并继续 ×2.5")
	_check(rr_draft != null and rr_draft.rewards.size() == 3, "N9 重抽仍出 3 张")
	var rule_ids: Array = []
	for d in RewardRegistry.load_valid():
		if String(d.effective_category()) == "rule_mod":
			rule_ids.append(String(d.id))
	comp.set_owned_ids(rule_ids)
	var none_draft = comp.compose(snap, 3, false, [], false, "rule_mod")
	var w_none: Dictionary = comp._last_category_weights.duplicate(true)
	_check(not comp.last_reward_tag_applied, "N9 tag 无合法候选 → applied=false")
	_check(none_draft.rewards.size() == 3, "N9 tag 失效仍出 3 张（其余类别）")
	_check(not w_none.has("rule_mod"), "N9 tag 失效类别被移除")
	_check(abs(_sum_weights(w_none) - 100.0) < 1e-6, "N9 移除后其余类别重新归一化")
	comp.set_owned_ids([])
	var tel = RunTelemetryScript.new()
	tel.on_reward_tag("rule_mod", true)
	tel.on_reward_tag("rule_mod", false)
	_check(tel.draft_reward_tag_applied == 1 and tel.draft_reward_tag_unavailable == 1,
		"N9 遥测 applied/unavailable 各 1")

	# 固定种子可复现；方向流独立，不消费战斗（duty）流。
	var rn9a = RUN_NODES.new(_duel)
	rn9a.begin_act(1)
	rn9a.advance()
	var c9a: Array = rn9a.candidates()
	_check(c9a.size() == 2, "N9 节点 2 两方向（%d）" % c9a.size())
	var rn9b = RUN_NODES.new(_duel)
	rn9b.begin_act(1)
	rn9b._rng_reward_tag.seed = 777
	rn9b.advance()
	_check(String(rn9a.current_node().get("enemy_path", "")) == String(rn9b.current_node().get("enemy_path", "")),
		"N9 改方向流种子不影响敌人（同一冻结路径）")
	_check(rn9a._rng_duty.state == rn9b._rng_duty.state, "N9 方向流不消费战斗 RNG")
	var rn9c = RUN_NODES.new(_duel)
	rn9c.begin_act(1)
	rn9c.advance()
	_check(JSON.stringify(rn9c.candidates()) == JSON.stringify(c9a), "N9 固定种子方向可复现")

	# 固定节点（1/4/7/8/9）不生成卡、不带 reward_tag。
	var rn9f = RUN_NODES.new(_duel)
	rn9f.begin_act(1)
	for fixed_idx in [1, 4, 7, 8, 9]:
		rn9f.index = fixed_idx
		_check(rn9f.public_candidates().is_empty(),
			"N9 固定节点 %d 无公开卡面（不出单选项）" % fixed_idx)
		_check(String(rn9f.current_node().get("reward_tag", "")) == "",
			"N9 固定节点 %d 无 reward_tag" % fixed_idx)
	# 方向卡公开面不泄露敌人/奖励定义。
	var leak_blob := ""
	for v in rn9a.public_candidates():
		leak_blob += JSON.stringify(v) + "|"
	var leaked := false
	for r in _duel.ALL_ROOMS:
		var rn_name := String(r.name)
		if rn_name != "" and leak_blob.contains(rn_name):
			leaked = true
	for d in RewardRegistry.load_valid():
		if leak_blob.contains(String(d.id)) or leak_blob.contains(String(d.name)):
			leaked = true
	_check(not leaked, "N9 方向卡不泄露敌人名/奖励定义（%s）" % leak_blob)

	# 一方向直接 / 零方向原始 Draft（数据层；控制器侧见 NODEFLOW P0b）。
	var rs_real = _duel._reward_system
	_duel._reward_system = _StubTagReward.new(["rule_mod"])
	var rn9one = RUN_NODES.new(_duel)
	rn9one.begin_act(1)
	rn9one.advance()
	var c_one: Array = rn9one.candidates()
	_check(c_one.size() == 1 and String(c_one[0].get("reward_tag", "")) == "rule_mod",
		"N9 单合法方向 → 1 张卡")
	rn9one.choose(0)
	_check(String(rn9one.current_node().get("reward_tag", "")) == "rule_mod",
		"N9 单方向选择写入 reward_tag")
	var r_one: RoomData = rn9one.materialize_node()
	_check(r_one != null and String(r_one.kind) == "normal", "N9 单方向材质化普通战")
	_duel._reward_system = _StubTagReward.new([])
	var rn9zero = RUN_NODES.new(_duel)
	rn9zero.begin_act(1)
	rn9zero.advance()
	_check(rn9zero.candidates().is_empty(), "N9 零合法方向 → 无候选")
	var r_zero: RoomData = rn9zero.materialize_node()
	_check(r_zero != null and String(r_zero.kind) == "normal", "N9 零方向直接进战斗")
	_check(String(r_zero.resource_path) == String(rn9zero.current_node().get("enemy_path", "")),
		"N9 零方向使用冻结敌人")
	_check(String(rn9zero.current_node().get("reward_tag", "")) == "",
		"N9 零方向 reward_tag 为空（原始 Draft）")
	_duel._reward_system = rs_real

	# 战斗后、领取前读档：节点方向与 reward_tag 入档，from_dict 不重掷。
	var rn9s = RUN_NODES.new(_duel)
	rn9s.begin_act(1)
	rn9s.advance()
	var tag9 := String((rn9s.candidates()[0] as Dictionary).get("reward_tag", ""))
	rn9s.choose(0)
	_duel.run_nodes = rn9s
	_duel.node_reward_tag = tag9
	RUN_SAVE.clear_save()
	_check(RUN_SAVE.save_run(_duel, -1), "N9 方向战存档成功")
	var txt9 := ""
	if FileAccess.file_exists(RUN_SAVE.SAVE_PATH):
		var f9 := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.READ)
		txt9 = f9.get_as_text()
		f9.close()
	var p9 = JSON.parse_string(txt9)
	_check(p9 is Dictionary, "N9 存档可解析")
	if p9 is Dictionary:
		var d9: Dictionary = p9
		_check(String(d9.get("node_reward_tag", "")) == tag9,
			"N9 存档保留 node_reward_tag（%s）" % tag9)
		var nd9 = d9.get("nodes", {})
		var cur9 = (nd9 as Dictionary).get("current", {}) if nd9 is Dictionary else {}
		_check(cur9 is Dictionary and int((cur9 as Dictionary).get("index", -1)) == 2,
			"N9 存档含当前节点 2")
		_check(cur9 is Dictionary and String((cur9 as Dictionary).get("reward_tag", "")) == tag9,
			"N9 当前节点已选方向入档")
		var fc9 = d9.get("pending_candidates", [])
		var rn9r = RUN_NODES.new(null)
		_check(rn9r.from_dict(nd9, fc9), "N9 from_dict 成功")
		_check(int(rn9r.index) == 2 and String(rn9r.current_node().get("reward_tag", "")) == tag9,
			"N9 读档恢复节点 2 与方向（不重掷）")
		_check(_canon(JSON.stringify(rn9r.restored_candidates())) == _canon(JSON.stringify(rn9s.candidates())),
			"N9 读档候选与冻结候选一致")
	RUN_SAVE.clear_save()


func _legal_tags() -> Array:
	var out: Array = []
	for tag in RUN_NODES.REWARD_TAGS:
		if _duel._reward_system.has_legal_category(tag):
			out.append(tag)
	return out


func _test_ria(rn, a: int) -> void:
	# 2026-12-13 中档爬坡：按幕 × 节点取值（普通 2/2/3/4 → 3/3/4/5 → 4/4/5/6）。
	var n = rn
	var normal_by_act := {1: 2, 2: 3, 3: 4}
	var elite_by_act := {1: 4, 2: 5, 3: 6}
	var boss_by_act := {1: 5, 2: 6, 3: 7}
	n.index = 1
	var r1: RoomData = n.materialize_node()
	_check(_duel.node_ria_for(r1) == int(normal_by_act[a]),
		"N1 幕 %d 节点 1 普通 ria=%d（%d）" % [a, int(normal_by_act[a]), _duel.node_ria_for(r1)])
	n.index = 2
	n._generate_current()
	n.current_node()["chosen"] = 0
	var r2: RoomData = n.materialize_node()
	_check(_duel.node_ria_for(r2) == int(normal_by_act[a]),
		"N1 幕 %d 节点 2 普通 ria=%d（%d）" % [a, int(normal_by_act[a]), _duel.node_ria_for(r2)])
	n.index = 3
	n._generate_current()
	n.current_node()["chosen"] = 0
	var r3: RoomData = n.materialize_node()
	_check(_duel.node_ria_for(r3) == int(normal_by_act[a]) + 1,
		"N1 幕 %d 节点 3 普通 ria=%d（%d）" % [a, int(normal_by_act[a]) + 1, _duel.node_ria_for(r3)])
	n.index = 6
	n._generate_current()
	n.current_node()["chosen"] = 0
	var r6: RoomData = n.materialize_node()
	_check(_duel.node_ria_for(r6) == int(normal_by_act[a]) + 2,
		"N1 幕 %d 节点 6 普通 ria=%d（%d）" % [a, int(normal_by_act[a]) + 2, _duel.node_ria_for(r6)])
	n.index = 4
	var r4: RoomData = n.materialize_node()
	_check(_duel.node_ria_for(r4) == int(elite_by_act[a]),
		"N1 幕 %d 节点 4 精英 ria=%d（%d）" % [a, int(elite_by_act[a]), _duel.node_ria_for(r4)])
	n.index = 7
	var r7: RoomData = n.materialize_node()
	_check(_duel.node_ria_for(r7) == int(elite_by_act[a]),
		"N1 幕 %d 节点 7 精英 ria=%d（%d）" % [a, int(elite_by_act[a]), _duel.node_ria_for(r7)])
	n.index = 9
	var rb: RoomData = n.materialize_node()
	_check(_duel.node_ria_for(rb) == int(boss_by_act[a]),
		"N1 幕 %d 节点 9 Boss ria=%d（%d）" % [a, int(boss_by_act[a]), _duel.node_ria_for(rb)])
	n.index = 5
	n._generate_current()
	n.current_node()["chosen"] = 0
	var ri: RoomData = n.materialize_node()
	_check(_duel.node_ria_for(ri) == -1, "N1 幕 %d 节点 5 幕间 ria=-1（%d）" % [a, _duel.node_ria_for(ri)])
	n.index = 8
	var rc: RoomData = n.materialize_node()
	_check(_duel.node_ria_for(rc) == -1, "N1 幕 %d 节点 8 营地 ria=-1（%d）" % [a, _duel.node_ria_for(rc)])
	var fb := TestRooms.final_boss(_duel)
	_check(_duel.node_ria_for(fb) == 8, "N1 最终 Boss ria=8（%d）" % _duel.node_ria_for(fb))
	# 上限：普通/精英 6、Boss 7、最终 8，不上 10。
	_check(int(normal_by_act[a]) + 2 <= 6 and int(elite_by_act[a]) <= 6 and int(boss_by_act[a]) <= 7,
		"N1 幕 %d ria 未超过中档上限（普通 6 / 精英 6 / Boss 7）" % a)
	_check(n.NODES_PER_ACT == 9, "N1 节点总数为 9（不是 10）")


class _StubReward:
	var _real
	func _init(real):
		_real = real
	func roll_shop_ladder(_act: int, _opts: Dictionary = {}) -> Array:
		return []
	func pick_explore_loot(category: String, act: int, rng, exclude: Array = []) -> String:
		return _real.pick_explore_loot(category, act, rng, exclude)


static func _sum_weights(w: Dictionary) -> float:
	var total := 0.0
	for v in w.values():
		total += float(v)
	return total


class _StubTagReward:
	var _tags: Array = []
	func _init(tags: Array) -> void:
		_tags = tags.duplicate()
	func has_legal_category(tag: String) -> bool:
		return _tags.has(tag)
	func roll_shop_ladder(_act: int, _opts: Dictionary = {}) -> Array:
		return []
	func pick_explore_loot(_category: String, _act: int, _rng, _exclude: Array = []) -> String:
		return ""


class _StubCtrl:
	var ALL_ROOMS: Array = []
	var shop_run_seed := 20261210
	var run_setup = null
	var _reward_system = null
