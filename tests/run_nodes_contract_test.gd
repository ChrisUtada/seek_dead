extends Node

# ============================================================================
# 体验单（2026-12-10）F 组：房间节点状态机契约（纯逻辑，无 UI）
#
# F1 骨架：每幕 10 节点；营地恒在 9、Boss 恒在 10；三幕 + 最终 Boss。
# F2 配额：商店/宝箱/事件各不超过 1；用完后不再出现在候选。
# F3 自适应：合法类型 ≤3 时候选数 = 合法数（只有普通战时为 1）。
# F4 精英：2 只必打；延后保留同一只；remaining<=pending 时只剩精英。
# F5 准备岔路：强制精英前 1–2 节点内候选必含商店；商店已用 → 营地兜底。
# F6 冻结：同一节点重复读取候选逐字节一致。
# F7 存档：nodes/pending_candidates 入档；跨进程 from_dict 后候选不变。
# F8 开关：run_node_mode=false 时 25 房序列与快照一致。
# F9/F10/F11 为反例判据（日志见 docs/_evidence/run_nodes_2026-12-10/）。
#
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/run_nodes_contract_test.tscn
# 子进程：同一场景带 -- --mode=nodes-child，读 user://run_save.json 写
#         user://nodes_child_candidates.json（F7 跨进程）。
# 隔离 APPDATA 运行。
# ============================================================================

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const RUN_NODES = preload("res://scripts/systems/run_nodes.gd")
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

const SEED := 20261210
const CHILD_OUT := "user://nodes_child_candidates.json"

# F8 快照：run_node_mode=false、forced_run_seed=SEED 时的 25 房序列（res:// 路径）。
# 由本套件首次运行的实际输出固化；任何走新逻辑/改布局的改动都会让它变红。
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
	"synthetic:event:3",
	"res://resources/rooms/annihilation_lord.tres",
	"res://resources/rooms/void_echo.tres",
	"res://resources/rooms/final_watcher.tres",
	"synthetic:camp:3",
	"res://resources/rooms/shattered_king.tres",
	"res://resources/rooms/hero_shadow.tres",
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
	if _mode == "readout":
		await _readout()
		get_tree().quit(0)
		return
	await _run()
	print("NODES|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	RUN_SAVE.clear_save()
	get_tree().quit(1 if _fails > 0 else 0)


# 开关开/关两种模式的结构读数（供回报 §2 引用；不改流程、不写档）。
func _readout() -> void:
	_duel = (load(DUEL_SCENE) as PackedScene).instantiate()
	add_child(_duel)
	await _frames(3)
	_duel.demo_config.enabled = false
	_duel.demo_config.act_only = false
	_duel.forced_run_seed = SEED
	_duel.node_mode_override = false
	var off_rooms: int = 0
	var off_nodes = _duel.run_nodes
	_duel._confirm_loadout()
	await _frames(3)
	off_rooms = _duel.ROOMS.size()
	var off_has_nodes: bool = _duel.run_nodes != null
	# 开启：同一进程内用覆盖位重建第一幕节点（不改 ROOMS）。
	_duel.node_mode_override = true
	var rn = RUN_NODES.new(_duel)
	rn.begin_act(1)
	var kinds := {}
	for n in rn.nodes:
		kinds[String(n["kind"])] = int(kinds.get(String(n["kind"]), 0)) + 1
	var cands: Array = rn.candidates()
	var on_rooms: int = _duel.ROOMS.size()
	print("NODES|READOUT " + JSON.stringify({
		"off": {"rooms": off_rooms, "run_nodes": off_has_nodes},
		"on": {
			"nodes_per_act": rn.nodes.size(),
			"kinds": kinds,
			"elites_pending": rn.pending.size(),
			"candidates": _kinds(cands),
			"rooms": on_rooms,
		},
	}))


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
	_duel.node_mode_override = false   # 数据层套件：默认旧口径；开关侧用覆盖位单独验证
	_duel._confirm_loadout()
	await _frames(3)
	_duel.reel_system._timer.stop()


func _kinds(cands: Array) -> Array:
	var out: Array = []
	for c in cands:
		out.append(String((c as Dictionary).get("kind", "")))
	return out


# JSON 数字在 Godot 侧统一变 float（15 → 15.0）；比较前把整数值归一，
# 保证「存档写出 → 读回」与内存冻结候选可以逐字节比较。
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


# 选一个非精英的候选下标（没有则 -1）。
func _pick_non_elite(cands: Array, avoid: Array = []) -> int:
	for i in cands.size():
		var k := String((cands[i] as Dictionary).get("kind", ""))
		if k != "elite" and not avoid.has(k):
			return i
	return -1


func _pick_kind(cands: Array, kind: String) -> int:
	for i in cands.size():
		if String((cands[i] as Dictionary).get("kind", "")) == kind:
			return i
	return -1


# 走一步：选 index → advance。返回是否成功。
func _walk(rn, i: int) -> bool:
	if i < 0:
		return false
	rn.choose(i)
	return bool(rn.advance())


func _run() -> void:
	await _boot()

	# ---- F1 骨架 ----
	var rn = RUN_NODES.new(_duel)
	for a in [1, 2, 3]:
		_check(rn.begin_act(a), "F1 begin_act(%d) 成功" % a)
		_check(rn.nodes.size() == RUN_NODES.NODES_PER_ACT, "F1 第 %d 幕 10 节点（实为 %d）" % [a, rn.nodes.size()])
		_check(String(rn.nodes[RUN_NODES.CAMP_NODE - 1]["kind"]) == "camp", "F1 第 %d 幕节点 9 是营地" % a)
		_check(String(rn.nodes[RUN_NODES.BOSS_NODE - 1]["kind"]) == "boss", "F1 第 %d 幕节点 10 是 Boss" % a)
		_check(String(rn.nodes[RUN_NODES.OPENING_NODE - 1]["kind"]) == "battle", "F1 第 %d 幕节点 1 是固定普通战" % a)
		for j in range(RUN_NODES.CHOICE_FIRST, RUN_NODES.CHOICE_LAST + 1):
			if String(rn.nodes[j - 1]["kind"]) != "choice":
				_check(false, "F1 第 %d 幕节点 %d 不是岔路" % [a, j])
	_check(bool(_duel.BALANCE.run_include_final_boss), "F1 最终 Boss 沿用 run_include_final_boss")
	var has_final := false
	for r in _duel.ALL_ROOMS:
		if bool(r.final_boss):
			has_final = true
			break
	_check(has_final, "F1 房间池存在最终 Boss 房（三幕之后追加）")

	# ---- A1/A2/A3/A4 开局节奏（2026-12-11）----
	var rnA = RUN_NODES.new(_duel)
	rnA.begin_act(1)
	_check(int(rnA.index) == RUN_NODES.OPENING_NODE, "A1 开局节点 = 1（%d）" % int(rnA.index))
	_check(String(rnA.current_node().get("kind", "")) == "battle", "A1 节点 1 类型 battle")
	# A4①：节点 1 无候选、无卡片、直接进普通战。
	_check(rnA.candidates().is_empty(), "A4① 节点 1 无候选")
	_check(rnA.public_candidates().is_empty(), "A4① 节点 1 无公开卡面")
	_check(not rnA.is_choice_node(), "A4① 节点 1 不是岔路")
	_check(rnA.choose(0).is_empty(), "A4① 节点 1 不可选卡")
	_check(int(rnA.current_node().get("chosen", -1)) < 0, "A4① 节点 1 无 chosen 记录")
	var open1: RoomData = rnA.materialize_node()
	_check(open1 != null and String(open1.kind) == "normal" and int(open1.act) == 1,
		"A4① 节点 1 直接材质化为普通战房")
	_check(rnA.materialize_node() == open1, "A1 节点 1 重复取房仍是同一只（读档稳定）")
	# A4②：不计入岔路普通战已选数，但仍占 3 场保底之一。
	_check(int(rnA.used.get("normal", 0)) == 0,
		"A4② 节点 1 不计入岔路已选数（%d）" % int(rnA.used.get("normal", 0)))
	_check(rnA.used_normals.has(String(open1.resource_path)), "A4② 节点 1 的房已登记（不重复抽）")
	_check(RUN_NODES.NORMALS_PER_ACT == 3 and RUN_NODES.FIXED_NORMALS_PER_ACT == 1,
		"A4② 普通战保底 3 场 = 固定 1 + 岔路 2")
	_check(rnA._type_legal("normal"), "A4② 节点 1 之后仍允许 2 场岔路普通战")
	# A2：精英最早节点 2。
	_check(not rnA._type_legal("elite"), "A2 节点 1 不允许精英")
	_check(rnA.advance(), "A1 节点 1 可直接推进")
	_check(int(rnA.index) == RUN_NODES.CHOICE_FIRST, "A1 节点 1 推进到节点 2（%d）" % int(rnA.index))
	_check(rnA._type_legal("elite"), "A2 节点 2 起允许精英")
	# A4③：节点 2–3 每屏候选必含普通战（仍 3 张）。
	var cA2: Array = rnA.candidates()
	_check(cA2.size() == 3, "A3 节点 2 仍是 3 张候选（%d）" % cA2.size())
	_check(_kinds(cA2).has("normal"), "A3 节点 2 候选必含普通战")
	var pickA2 := _pick_kind(cA2, "normal")
	_check(pickA2 >= 0 and rnA.choose(pickA2), "A3 节点 2 选中普通战")
	rnA.advance()
	_check(int(rnA.index) == RUN_NODES.FORCED_NORMAL_NODES[1], "A3 到达节点 3（%d）" % int(rnA.index))
	var cA3: Array = rnA.candidates()
	_check(cA3.size() == 3, "A3 节点 3 仍是 3 张候选（%d）" % cA3.size())
	_check(_kinds(cA3).has("normal"), "A3 节点 3 候选必含普通战")
	_check(int(rnA.used.get("normal", 0)) == 1,
		"A4② 岔路普通战已选 1（%d）" % int(rnA.used.get("normal", 0)))
	# 强制只在合法时生效：岔路配额用满后不再造第 3 场普通战。
	rnA.used["normal"] = RUN_NODES.NORMALS_PER_ACT - RUN_NODES.FIXED_NORMALS_PER_ACT
	rnA.nodes[RUN_NODES.FORCED_NORMAL_NODES[1] - 1]["frozen"] = false
	rnA.nodes[RUN_NODES.FORCED_NORMAL_NODES[1] - 1]["candidates"] = []
	_check(not _kinds(rnA.candidates()).has("normal"), "A3 配额用满后不再给普通战")
	# A4④ 敏感性：A3 是「强制」而非「碰巧」——扫 120 个候选流种子，
	# 节点 2–3 每屏都必须有普通战；去掉 A3 后此处必然缺屏（反例已实测）。
	var a3_miss2 := 0
	var a3_miss3 := 0
	for s in range(1, 121):
		var rnS = RUN_NODES.new(_duel)
		rnS._rng_duty.seed = s
		rnS._rng_special.seed = s * 31 + 7
		rnS.begin_act(1)
		rnS.advance()   # 节点 1 固定普通战 → 节点 2
		var k2 := _kinds(rnS.candidates())
		if not k2.has("normal"):
			a3_miss2 += 1
		var p2 := _pick_kind(rnS.candidates(), "normal")
		rnS.choose(p2 if p2 >= 0 else 0)
		rnS.advance()   # 节点 2 → 节点 3
		if not _kinds(rnS.candidates()).has("normal"):
			a3_miss3 += 1
	_check(a3_miss2 == 0, "A3 120 种子节点 2 缺普通战屏数 = 0（实为 %d）" % a3_miss2)
	_check(a3_miss3 == 0, "A3 120 种子节点 3 缺普通战屏数 = 0（实为 %d）" % a3_miss3)

	# ---- F2 配额 ----
	var rn2 = RUN_NODES.new(_duel)
	rn2.begin_act(1)
	rn2.advance()   # 节点 1 是固定普通战：无候选，直接过一次
	var seen := {"shop": 0, "chest": 0, "event": 0}
	for step in RUN_NODES.CHOICE_NODES:
		var cands: Array = rn2.candidates()
		_check(cands.size() >= 1 and cands.size() <= 3, "F2 节点 %d 候选数 1..3（实为 %d）" % [rn2.index, cands.size()])
		var kinds := _kinds(cands)
		var uniq := {}
		for k in kinds:
			_check(not uniq.has(k), "F2 节点 %d 同屏无重复类型（%s）" % [rn2.index, k])
			uniq[k] = true
		for k in ["shop", "chest", "event"]:
			if kinds.has(k):
				_check(seen[k] < 1, "F2 节点 %d 已用过的 %s 不再出现" % [rn2.index, k])
		# 优先消耗特殊房，其次普通；精英只在被迫时选。
		var pick := _pick_non_elite(cands, ["elite"])
		if pick < 0:
			pick = 0
		var c: Dictionary = cands[pick]
		var ck := String(c.get("kind", ""))
		if seen.has(ck):
			seen[ck] += 1
		_check(int(rn2.used.get(ck, 0)) == 0 or ck == "normal", "F2 节点 %d 选 %s 前配额未超" % [rn2.index, ck])
		rn2.choose(pick)
		rn2.advance()
	_check(int(rn2.used.get("shop", 0)) <= 1, "F2 商店本幕 ≤1")
	_check(int(rn2.used.get("chest", 0)) <= 1, "F2 宝箱本幕 ≤1")
	_check(int(rn2.used.get("event", 0)) <= 1, "F2 事件本幕 ≤1")

	# ---- F3 自适应 ----
	var rn3 = RUN_NODES.new(_duel)
	rn3.begin_act(1)
	rn3.index = RUN_NODES.CHOICE_FIRST
	rn3.used = {"shop": 1, "chest": 1, "event": 1, "camp_candidate": 1}
	rn3.pending = []
	rn3.nodes[RUN_NODES.CHOICE_FIRST - 1]["frozen"] = false
	rn3.nodes[RUN_NODES.CHOICE_FIRST - 1]["candidates"] = []
	var c3: Array = rn3.candidates()
	_check(c3.size() == 1, "F3 只剩普通战时候选数 = 1（实为 %d）" % c3.size())
	_check(c3.size() > 0 and String(c3[0]["kind"]) == "normal", "F3 只剩普通战时候选是普通战")
	rn3.pending = ["res://dummy"]
	rn3.nodes[RUN_NODES.CHOICE_FIRST - 1]["frozen"] = false
	c3 = rn3.candidates()
	_check(c3.size() == 2, "F3 合法 2 类时候选数 = 2（实为 %d）" % c3.size())

	# ---- F4 精英延后 / 截止强制 ----
	var rn4 = RUN_NODES.new(_duel)
	rn4.begin_act(1)
	rn4.advance()   # 节点 1 固定普通战
	_check(rn4.pending.size() == 2, "F4 本幕 2 只精英待打（实为 %d）" % rn4.pending.size())
	var elite_path := ""
	var reached := true
	for step in 4:   # 节点 2..5
		var cands: Array = rn4.candidates()
		var pick := _pick_non_elite(cands)
		if pick < 0:
			reached = false
			break
		rn4.choose(pick)
		rn4.advance()
	_check(reached, "F4 前 4 个岔路可避开精英")
	if reached:
		_check(int(rn4.index) == 6, "F4 到达节点 6（实为 %d）" % int(rn4.index))
		var cands6: Array = rn4.candidates()
		var elite6 := _pick_kind(cands6, "elite")
		_check(elite6 >= 0, "F4 remaining==pending+1 时精英必在候选")
		_check(_kinds(cands6).count("elite") == 1, "F4 同屏最多 1 个精英（节点 6）")
		if elite6 >= 0:
			elite_path = String(cands6[elite6].get("room_path", ""))
			_check(elite_path == String(rn4.pending[0]), "F4 精英延后保留同一只")
		var pick6 := _pick_non_elite(cands6, ["elite"])
		_check(pick6 >= 0, "F4 节点 6 仍可选非精英")
		if pick6 >= 0:
			rn4.choose(pick6)
			rn4.advance()
			var cands7: Array = rn4.candidates()
			_check(cands7.size() == 1, "F4 强制节点候选数 = 1（实为 %d）" % cands7.size())
			_check(String(cands7[0]["kind"]) == "elite", "F4 remaining<=pending 时只剩精英")
			_check(String(cands7[0].get("room_path", "")) == elite_path, "F4 强制时仍是同一只精英")
			rn4.choose(0)
			rn4.advance()
			_check(rn4.pending.size() == 1, "F4 打完一只后待办 1（实为 %d）" % rn4.pending.size())
			if not rn4.act_done():
				var cands8: Array = rn4.candidates()
				_check(cands8.size() == 1 and String(cands8[0]["kind"]) == "elite", "F4 节点 8 仍强制精英")
				rn4.choose(0)
				rn4.advance()
			_check(rn4.pending.is_empty(), "F4 两只精英全部打完")
			rn4.advance()   # 营地
			rn4.advance()   # Boss
			_check(rn4.act_done(), "F4 Boss 后本幕结束")

	# ---- F5 准备岔路 ----
	var rn5 = RUN_NODES.new(_duel)
	rn5.begin_act(1)
	rn5.advance()   # 节点 1 固定普通战
	for step in 3:   # 节点 2..4：不选商店
		var cands: Array = rn5.candidates()
		var pick := _pick_non_elite(cands, ["shop"])
		_check(pick >= 0, "F5 节点 %d 可避开商店" % rn5.index)
		if pick < 0:
			break
		rn5.choose(pick)
		rn5.advance()
	if int(rn5.index) == 5:
		var cands5: Array = rn5.candidates()
		_check(_kinds(cands5).has("shop"), "F5 强制前 2 节点的岔路必含商店（节点 5）")
		var shop5 := _pick_kind(cands5, "shop")
		if shop5 >= 0:
			rn5.choose(shop5)
			rn5.advance()
			var cands6: Array = rn5.candidates()
			_check(_kinds(cands6).has("camp"), "F5 商店已用 → 营地兜底（节点 6）")
			_check(int(rn5.used.get("camp_candidate", 0)) == 0, "F5 营地候选尚未消耗")
			var camp6 := _pick_kind(cands6, "camp")
			if camp6 >= 0:
				rn5.choose(camp6)
				_check(int(rn5.used.get("camp_candidate", 0)) == 1, "F5 选中后营地名额被占用")

	# ---- F6 冻结 ----
	var rn6 = RUN_NODES.new(_duel)
	rn6.begin_act(1)
	rn6.advance()   # 节点 1 固定普通战：冻结判定从节点 2 开始
	var c60 := JSON.stringify(rn6.candidates())
	var c61 := JSON.stringify(rn6.candidates())
	_check(c60 == c61, "F6 重复读取候选逐字节一致")
	rn6.choose(0)
	_check(JSON.stringify(rn6.candidates()) == c60, "F6 选择后候选不变")
	_check(bool(rn6.current_node().get("frozen", false)), "F6 当前节点已标记冻结")

	# ---- F7 存档 + 跨进程 ----
	_duel.run_nodes = rn6
	var saved := RUN_SAVE.save_run(_duel, int(_duel.room_index))
	_check(saved, "F7 存档写入成功")
	var txt := ""
	if FileAccess.file_exists(RUN_SAVE.SAVE_PATH):
		var f := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.READ)
		txt = f.get_as_text()
		f.close()
	var parsed = JSON.parse_string(txt)
	_check(parsed is Dictionary, "F7 存档可解析")
	if parsed is Dictionary:
		var d: Dictionary = parsed
		_check(d.get("nodes", null) is Dictionary, "F7 存档含 nodes")
		_check(d.get("pending_candidates", []) is Array and not (d["pending_candidates"] as Array).is_empty(), "F7 存档含当前岔路候选")
		var nd: Dictionary = d.get("nodes", {})
		for k in ["act", "index", "used", "elites", "pending", "used_normals"]:
			_check(nd.has(k), "F7 nodes 含字段 %s" % k)
		_check(_canon(JSON.stringify(d.get("pending_candidates", []))) == _canon(c60), "F7 存档候选与冻结候选一致")
		var rn7 = RUN_NODES.new(null)
		_check(rn7.from_dict(nd, d.get("pending_candidates", [])), "F7 from_dict 成功")
		_check(_canon(JSON.stringify(rn7.restored_candidates())) == _canon(c60), "F7 from_dict 后候选不变")
	# 跨进程：子进程只 from_dict 并写出候选，父进程比对。
	var proj := ProjectSettings.globalize_path("res://")
	var args := ["--headless", "--fixed-fps", "60", "--path", proj,
		"res://tests/run_nodes_contract_test.tscn", "--", "--mode=nodes-child"]
	var out: Array = []
	var code := OS.execute(OS.get_executable_path(), args, out, true)
	_check(code == 0, "F7 子进程 from_dict 成功（exit=%d）" % code)
	var child_txt := ""
	if FileAccess.file_exists(CHILD_OUT):
		var cf := FileAccess.open(CHILD_OUT, FileAccess.READ)
		child_txt = cf.get_as_text()
		cf.close()
		DirAccess.remove_absolute(CHILD_OUT)
	_check(child_txt == "" or _canon(child_txt) == _canon(c60), "F7 跨进程恢复候选一致")
	_check(child_txt != "", "F7 子进程写出恢复候选")

	# ---- F8 开关关闭：25 房快照 ----
	_duel.node_mode_override = false
	_check(not _duel.node_mode_enabled(), "F8 覆盖位关闭时走旧口径")
	var rooms: Array = _duel._build_run()
	var paths: Array = []
	for r in rooms:
		paths.append(_room_key(r))
	if ROOM_SNAPSHOT.is_empty():
		print("NODES|SNAPSHOT " + JSON.stringify(paths))
	else:
		_check(paths == ROOM_SNAPSHOT, "F8 关闭时 25 房序列与快照一致（实为 %d 房）" % paths.size())
		if paths != ROOM_SNAPSHOT:
			print("NODES|SNAPSHOT-ACTUAL " + JSON.stringify(paths))

	# ---- F12 普通怪不重复（②）----
	var rn12 = RUN_NODES.new(_duel)
	rn12.begin_act(1)
	rn12.advance()   # 节点 1 固定普通战（不计入玩家侧普通战已选数）
	var fought: Array = []
	var unselected_registered := false
	var saw_offer := false
	for step in RUN_NODES.CHOICE_NODES:
		var cands12: Array = rn12.candidates()
		var pick12 := _pick_kind(cands12, "normal")
		# 第一次遇到「普通 + 其他」同屏时，故意选其他，验证未选中的普通候选不登记。
		if not saw_offer and pick12 >= 0 and cands12.size() > 1:
			var other := _pick_non_elite(cands12, ["normal"])
			if other >= 0:
				saw_offer = true
				var offered_path := String((cands12[pick12] as Dictionary).get("room_path", ""))
				rn12.choose(other)
				rn12.advance()
				unselected_registered = rn12.used_normals.has(offered_path)
				continue
		if pick12 < 0:
			pick12 = _pick_non_elite(cands12, ["normal"])
		if pick12 < 0:
			pick12 = 0
		if String((cands12[pick12] as Dictionary).get("kind", "")) == "normal":
			var p12 := String((cands12[pick12] as Dictionary).get("room_path", ""))
			_check(not fought.has(p12), "F12 本幕普通怪不重复（%s）" % p12)
			fought.append(p12)
		rn12.choose(pick12)
		rn12.advance()
	_check(saw_offer, "F12 构造到「普通 + 其他」同屏")
	_check(not unselected_registered, "F12 未选中的普通候选不登记")
	_check(fought.size() == RUN_NODES.NORMALS_PER_ACT - RUN_NODES.FIXED_NORMALS_PER_ACT,
		"F12 玩家侧普通战打满 %d 只且互不重复（%d；节点 1 固定战另占 1 场）"
		% [RUN_NODES.NORMALS_PER_ACT - RUN_NODES.FIXED_NORMALS_PER_ACT, fought.size()])

	# 兜底：整幕普通怪全用过时仍给普通候选（允许重复，不卡死）。
	var rn12b = RUN_NODES.new(_duel)
	rn12b.begin_act(1)
	rn12b.index = RUN_NODES.CHOICE_FIRST
	var all_normals: Array = []
	for r in rn12b._act_rooms("normal"):
		all_normals.append(String(r.resource_path))
	rn12b.used_normals = all_normals.duplicate()
	rn12b.nodes[RUN_NODES.CHOICE_FIRST - 1]["frozen"] = false
	rn12b.nodes[RUN_NODES.CHOICE_FIRST - 1]["candidates"] = []
	_check(_kinds(rn12b.candidates()).has("normal"), "F12 普通怪全用过时仍给普通候选（允许重复）")

	# 过滤的确定性判据：只留 1 只未用普通怪时，连续三次候选都必须是它。
	# 去掉过滤后这里会抽到已用过的怪 → 变红。
	var rn12d = RUN_NODES.new(_duel)
	rn12d.begin_act(1)
	var pool_d: Array = rn12d._act_rooms("normal")
	var keep := String((pool_d[pool_d.size() - 1] as RoomData).resource_path)
	var used_all: Array = []
	for r in pool_d:
		var pp := String((r as RoomData).resource_path)
		if pp != keep:
			used_all.append(pp)
	rn12d.used_normals = used_all
	rn12d._normal_slot = 0
	for k in 3:
		var cd: Dictionary = rn12d._normal_candidate()
		_check(String(cd.get("room_path", "")) == keep,
			"F12 仅剩 1 只未用普通怪时候选必是它（第 %d 次，实为 %s）" % [k + 1, String(cd.get("room_path", ""))])

	# 存档往返：used_normals 随节点状态落档并还原。
	var nd12: Dictionary = rn12.to_dict()
	_check(nd12.has("used_normals") and not (nd12["used_normals"] as Array).is_empty(), "F12 used_normals 入档")
	var rn12c = RUN_NODES.new(_duel)
	rn12c.from_dict(nd12, rn12.restored_candidates())
	_check(rn12c.used_normals == rn12.used_normals, "F12 used_normals 读档后逐项一致")

	# ---- F13 补给节奏（③：3-1 / 3-2 / 3-3 + 营地只服务补给）----
	# 3-1 主动选择的精英：第 1 个岔路不触发任何补给强制（不替玩家保底）。
	var rn13 = RUN_NODES.new(_duel)
	rn13.begin_act(1)
	rn13.advance()   # 节点 1 固定普通战
	_check(not rn13._is_prepared_fork(7, 2), "F13 3-1 主动精英前的岔路不是准备岔路")
	_check(not rn13._is_boss_prep_fork(7, 2), "F13 3-1 主动精英前的岔路不是 Boss 前补给点")
	var c13_1: Array = rn13.candidates()
	_check(not _kinds(c13_1).has("camp"), "F13 营地候选不出现在普通岔路（只服务 3-2/3-3）")

	# 3-2 截止强制：强行拖到最后，强制精英前一屏必含商店。
	var rn13b = RUN_NODES.new(_duel)
	rn13b.begin_act(1)
	rn13b.advance()   # 节点 1 固定普通战
	for step in 3:    # 节点 2..4 不拿补给
		var cb: Array = rn13b.candidates()
		var pb := _pick_non_elite(cb)
		if pb < 0:
			break
		rn13b.choose(pb)
		rn13b.advance()
	_check(int(rn13b.index) == 5, "F13 3-2 到达强制精英前的准备岔路（节点 %d）" % int(rn13b.index))
	var c13b: Array = rn13b.candidates()
	_check(_kinds(c13b).has("shop") or _kinds(c13b).has("camp"), "F13 3-2 强制精英前必含补给")

	# 3-3 Boss 前补给：pending=2 时补给点在节点 6；节点 7/8 被强制精英占满。
	var rn13c = RUN_NODES.new(_duel)
	rn13c.begin_act(1)
	rn13c.advance()   # 节点 1 固定普通战
	for step in 4:    # 节点 2..5 刻意不拿补给，验证补给点确实被推到节点 6
		var cc: Array = rn13c.candidates()
		var pc := _pick_non_elite(cc, ["shop", "camp"])
		if pc < 0:
			break
		rn13c.choose(pc)
		rn13c.advance()
	_check(int(rn13c.index) == 6, "F13 3-3 到达最后一个非强制精英岔路（节点 %d）" % int(rn13c.index))
	_check(rn13c._is_boss_prep_fork(3, 2), "F13 3-3 节点 6 被判定为 Boss 前补给点")
	var c13c: Array = rn13c.candidates()
	_check(_kinds(c13c).has("elite"), "F13 3-3 节点 6 同时含强制精英")
	_check(_kinds(c13c).has("shop") or _kinds(c13c).has("camp"), "F13 3-3 节点 6 必含补给（节点 7/8 将被精英占满）")
	# 确认 7/8 确实被强制精英占满（补给只能提前到这里）。
	rn13c.choose(_pick_non_elite(c13c, ["elite"]) if _pick_non_elite(c13c, ["elite"]) >= 0 else 0)
	rn13c.advance()
	_check(int(rn13c.index) == 7 and rn13c.candidates().size() == 1
		and String(rn13c.candidates()[0]["kind"]) == "elite", "F13 3-3 节点 7 只剩精英")
	rn13c.choose(0)
	rn13c.advance()
	_check(int(rn13c.index) == 8 and rn13c.candidates().size() == 1
		and String(rn13c.candidates()[0]["kind"]) == "elite", "F13 3-3 节点 8 只剩精英")

	# 3-3 无待办精英（pending=0）时，补给点落在节点 8。
	var rn13d = RUN_NODES.new(_duel)
	rn13d.begin_act(1)
	rn13d.index = 8
	rn13d.pending = []
	rn13d.used["shop"] = 1   # 商店已用：只剩营地兜底，排除加权随机商店的干扰
	rn13d.nodes[7]["frozen"] = false
	rn13d.nodes[7]["candidates"] = []
	_check(int(rn13d.index) == 8, "F13 3-3 无精英时构造到节点 8（%d）" % int(rn13d.index))
	_check(rn13d._is_boss_prep_fork(1, 0), "F13 3-3 无精英时节点 8 是 Boss 前补给点")
	var c13d: Array = rn13d.candidates()
	_check(_kinds(c13d).has("camp"), "F13 3-3 节点 8 必含 Boss 前补给（商店已用 → 营地）")
	# 补给类型：商店已用 → 营地；营地名额也已用 → 无补给（不新造补给站）。
	var rn13e = RUN_NODES.new(_duel)
	rn13e.begin_act(1)
	rn13e.used["shop"] = 1
	_check(rn13e._supply_kind() == "camp", "F13 商店已用 → 补给退到营地候选")
	rn13e.used["camp_candidate"] = 1
	_check(rn13e._supply_kind() == "", "F13 营地名额也用完后不再新造补给类型")

	# ---- F14 测试取房接口（2026-12-11 迁移台账 C 组）----
	var r14: RoomData = TestRooms.by_path("res://resources/rooms/a1_brute_none.tres")
	_check(r14 != null and String(r14.kind) == "normal" and int(r14.act) == 1,
		"F14 by_path 按路径取房（%s）" % (String(r14.name) if r14 != null else "null"))
	_check(TestRooms.by_path("res://resources/rooms/__missing__.tres") == null,
		"F14 by_path 缺失路径返回 null")
	var n14: RoomData = TestRooms.by_name(_duel, String(r14.name))
	_check(n14 == r14, "F14 by_name 从 ALL_ROOMS 按显示名取到同一房")
	var e14: RoomData = TestRooms.first_by(_duel, 2, "elite")
	_check(e14 != null and int(e14.act) == 2 and String(e14.kind) == "elite",
		"F14 first_by 按幕+类型取房")
	var s1: RoomData = TestRooms.scenario(_duel, 1, 1)
	var s2: RoomData = TestRooms.scenario(_duel, 1, 1)
	_check(s1 != null and s2 != null and String(s1.resource_path) == String(s2.resource_path),
		"F14 scenario 固定种子可复现（%s）" % (String(s1.resource_path) if s1 != null else "null"))
	# 反例②：跳过标记必须可见（清空标记文案 → 本断言红）。
	var notice: String = TestRooms.legacy_skip_notice("原因")
	_check(notice.begins_with("LEGACYONLY|SKIP|") and notice.ends_with("原因"),
		"F14 legacy-only 跳过必须带可见标记（%s）" % notice)
	_check(TestRooms.legacy_skip_notice("  ").strip_edges() != "", "F14 跳过原因不可为空")
	var is_legacy := OS.get_environment("SEEK_DEAD_LEGACY_NODES") == "1"
	_check(TestRooms.legacy_only("F14 口径检查") == not is_legacy,
		"F14 legacy_only 只在旧口径返回 false（env=%s）" % OS.get_environment("SEEK_DEAD_LEGACY_NODES"))
