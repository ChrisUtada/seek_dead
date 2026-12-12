extends Node

# ============================================================================
# 体验单（2026-12-10）F 组：房间节点状态机契约（纯逻辑，无 UI）
#
# F1 骨架：每幕 10 节点；营地恒在 9、Boss 恒在 10；三幕 + 最终 Boss。
# F2 配额：商店/宝箱/事件各不超过 1；用完后不再出现在候选。
# F3 自适应：合法类型 ≤3 时候选数 = 合法数（只有普通战时为 1）。
# F4 精英：2 只必打；延后保留同一只；remaining<=pending 时只剩精英。
# F5 准备岔路：强制精英前 1–2 节点内候选必含补给（§13：队列有商店出商店，否则营地）。
# F6 冻结：同一节点重复读取候选逐字节一致。
# F7 存档：nodes/pending_candidates 入档；跨进程 from_dict 后候选不变。
# F8 开关：run_node_mode=false 时 25 房序列与快照一致。
# F9/F10/F11 为反例判据（日志见 docs/_evidence/run_nodes_2026-12-10/）。
# F15–F22（§13 特殊房曝光队列）：队列构成/确定性/存档；每屏 ≤1 特殊卡；
#       队列空后补位不抽特殊房；强制精英屏不碰队列；补给屏商店/营地兜底；
#       展示即消费但未选不记 used/事件 id；非法内容移除不伪造；3/2/1 退化。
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
	"synthetic:chest:3",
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
	# 强制只在合法时生效。§13：普通战不再设「岔路配额封顶」，配额用满后仍可作为
	# 兜底候选出现（特殊房被跳过/耗尽时每屏仍要有战斗可打；上限见定稿 §6）。
	rnA.used["normal"] = RUN_NODES.NORMALS_PER_ACT - RUN_NODES.FIXED_NORMALS_PER_ACT
	rnA.nodes[RUN_NODES.FORCED_NORMAL_NODES[1] - 1]["frozen"] = false
	rnA.nodes[RUN_NODES.FORCED_NORMAL_NODES[1] - 1]["candidates"] = []
	_check(_kinds(rnA.candidates()).has("normal"), "A3 配额用满后仍给普通战兜底")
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

	# ---- F5 准备岔路（§13：队列里还有商店就出商店卡，否则营地兜底） ----
	var rn5 = RUN_NODES.new(_duel)
	rn5.begin_act(1)
	rn5.advance()   # 节点 1 固定普通战
	for step in 3:   # 节点 2..4：不选商店（商店可能在更早的屏被展示过 → 本屏没有商店卡）
		var cands: Array = rn5.candidates()
		var pick := _pick_non_elite(cands, ["shop"])
		_check(pick >= 0, "F5 节点 %d 可避开商店" % rn5.index)
		if pick < 0:
			break
		rn5.choose(pick)
		rn5.advance()
	if int(rn5.index) == 5:
		var cands5: Array = rn5.candidates()
		var kinds5 := _kinds(cands5)
		_check(kinds5.has("shop") or kinds5.has("camp"),
			"F5 准备岔路必含补给（商店或营地，节点 5：%s）" % str(kinds5))
		# §13：商店卡若已在前面屏展示过，队列里就没有商店了 → 本屏给营地。
		if kinds5.has("shop"):
			_check(not bool(rn5.special_shown.get("shop", false)),
				"F5 本屏有商店卡 → 商店此前未被展示")
		else:
			_check(bool(rn5.special_shown.get("shop", false)),
				"F5 本屏无商店卡 → 商店此前已展示（队列已消费）")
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
	# §13：特殊房走曝光队列后，普通战不再有「岔路配额封顶」，这里验证的是
	# 「保底至少 2 只且互不重复」，实际数量随队列/补给屏占用而变（≤5）。
	_check(fought.size() >= RUN_NODES.NORMALS_PER_ACT - RUN_NODES.FIXED_NORMALS_PER_ACT,
		"F12 玩家侧普通战至少 %d 只且互不重复（%d；节点 1 固定战另占 1 场）"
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

	# ========================================================================
	# §13 特殊房曝光队列（F15–F22）
	# ========================================================================

	# ---- F15 队列构成 / 确定性 / 存档往返 ----
	var rn15 = RUN_NODES.new(_duel)
	rn15.begin_act(1)
	_check(rn15.special_queue.size() >= 2 and rn15.special_queue.size() <= 3,
		"F15 队列构成 2–3 张（%s）" % str(rn15.special_queue))
	var uniq15 := {}
	for t15 in rn15.special_queue:
		_check(RUN_NODES.SPECIAL_TYPES.has(String(t15)),
			"F15 队列只含 shop/chest/event（%s）" % t15)
		_check(not uniq15.has(String(t15)), "F15 队列同类型至多 1 张（%s）" % t15)
		uniq15[String(t15)] = true
	_check(rn15.special_shown.is_empty(), "F15 新幕 shown 为空")
	# 同种子两份队列逐项一致（洗牌只读本局 special 流）。
	var rn15b = RUN_NODES.new(_duel)
	rn15b.begin_act(1)
	_check(rn15b.special_queue == rn15.special_queue, "F15 同种子队列顺序一致（%s）" % str(rn15b.special_queue))
	# 换种子后至少有一个种子给出不同顺序（证明洗牌真的读流，而非固定顺序）。
	var shuffled15 := false
	for s15 in range(1, 7):
		var rn15s = RUN_NODES.new(_duel)
		rn15s._rng_special.seed = 1000 + s15 * 17
		rn15s.begin_act(1)
		if rn15s.special_queue != rn15.special_queue:
			shuffled15 = true
			break
	_check(shuffled15, "F15 换种子队列顺序变化（洗牌读 special 流）")
	# 存档往返：队列与 shown 原样入档，读回不重洗。
	rn15.advance()   # 节点 1 固定普通战
	var cd15: Array = rn15.candidates()   # 节点 2：消费队首一张
	var d15: Dictionary = rn15.to_dict()
	_check(d15.has("special_queue") and d15.has("special_shown"), "F15 队列/shown 入档")
	var rn15d = RUN_NODES.new(_duel)
	_check(rn15d.from_dict(d15, cd15), "F15 队列档 from_dict 成功")
	_check(rn15d.special_queue == rn15.special_queue,
		"F15 读档队列不重洗（%s vs %s）" % [str(rn15d.special_queue), str(rn15.special_queue)])
	_check(rn15d.special_shown == rn15.special_shown, "F15 读档 shown 逐项一致")
	var pick15 := _pick_non_elite(rn15.candidates())
	if pick15 < 0:
		pick15 = 0
	rn15.choose(pick15)
	rn15.advance()
	rn15d.choose(pick15)
	rn15d.advance()
	# 商店货架走 reward_system 的全局流（不在 run_nodes 存档里），读档后重出时
	# 具体货物可以不同；这里只比队列决定的结构（类型 + 战斗 room_path）。
	var next15a: Array = rn15.candidates()
	var next15b: Array = rn15d.candidates()
	_check(_kinds(next15a) == _kinds(next15b),
		"F15 读档后下一屏候选类型一致（%s vs %s）" % [str(_kinds(next15a)), str(_kinds(next15b))])
	var paths15a: Array = []
	var paths15b: Array = []
	for c in next15a:
		paths15a.append(String((c as Dictionary).get("room_path", "")))
	for c in next15b:
		paths15b.append(String((c as Dictionary).get("room_path", "")))
	_check(paths15a == paths15b, "F15 读档后下一屏战斗房一致（%s vs %s）" % [str(paths15a), str(paths15b)])
	_check(rn15d.special_queue == rn15.special_queue, "F15 读档后续消费队列同步")

	# ---- F16 每屏至多 1 张特殊卡，同一张卡本幕只展示一次 ----
	var rn16 = RUN_NODES.new(_duel)
	rn16.begin_act(1)
	rn16.advance()   # 节点 1 固定普通战
	var shown16 := {}
	var multi16 := 0
	var repeat16 := 0
	for step in RUN_NODES.CHOICE_NODES:
		var cs16: Array = rn16.candidates()
		var specials16 := 0
		for c in cs16:
			var k16 := String((c as Dictionary).get("kind", ""))
			if RUN_NODES.SPECIAL_TYPES.has(k16):
				specials16 += 1
				if shown16.has(k16):
					repeat16 += 1
				shown16[k16] = true
		if specials16 > 1:
			multi16 += 1
		var p16 := _pick_kind(cs16, "normal")
		if p16 < 0:
			p16 = _pick_non_elite(cs16, RUN_NODES.SPECIAL_TYPES)
		if p16 < 0:
			p16 = 0
		rn16.choose(p16)
		rn16.advance()
	_check(multi16 == 0, "F16 每屏特殊房卡 ≤1（违例 %d 屏）" % multi16)
	_check(repeat16 == 0, "F16 同一特殊房卡本幕不重复展示（%d）" % repeat16)
	_check(shown16.size() <= RUN_NODES.SPECIAL_TYPES.size(),
		"F16 整幕特殊房展示 ≤%d 种（%d）" % [RUN_NODES.SPECIAL_TYPES.size(), shown16.size()])

	# ---- F17 队列耗尽后补位只用普通/精英（权重循环不抽特殊房）----
	var leaks17 := 0
	for s17 in 20:
		var rn17 = RUN_NODES.new(_duel)
		rn17.begin_act(1)
		rn17.special_queue.clear()   # 清在节点 2 生成之前，确保整幕没有特殊房可出
		rn17.advance()   # 节点 1 固定普通战
		for step in RUN_NODES.CHOICE_NODES:
			var cs17: Array = rn17.candidates()
			for c in cs17:
				if RUN_NODES.SPECIAL_TYPES.has(String((c as Dictionary).get("kind", ""))):
					leaks17 += 1
			var p17 := _pick_non_elite(cs17, RUN_NODES.SPECIAL_TYPES)
			if p17 < 0:
				p17 = 0
			rn17.choose(p17)
			rn17.advance()
	_check(leaks17 == 0, "F17 队列空后候选不含特殊房（泄漏 %d）" % leaks17)

	# ---- F18 强制精英屏不碰曝光队列 ----
	var rn18 = RUN_NODES.new(_duel)
	rn18.begin_act(1)
	rn18.index = 8
	rn18.pending = rn18.act_elites.duplicate()
	rn18.nodes[7]["frozen"] = false
	rn18.nodes[7]["candidates"] = []
	var q18: Array = rn18.special_queue.duplicate()
	var s18: Dictionary = rn18.special_shown.duplicate(true)
	var c18: Array = rn18.candidates()
	_check(c18.size() == 1 and String((c18[0] as Dictionary).get("kind", "")) == "elite",
		"F18 强制精英屏只给 1 张精英卡（%s）" % str(_kinds(c18)))
	_check(rn18.special_queue == q18, "F18 强制精英屏不消耗队列（%s vs %s）" % [str(rn18.special_queue), str(q18)])
	_check(rn18.special_shown == s18, "F18 强制精英屏不写 shown")

	# ---- F19 补给屏：商店卡优先，其次营地，不伪造补给 ----
	var rn19 = RUN_NODES.new(_duel)
	rn19.begin_act(1)
	rn19.index = 8
	rn19.pending = []
	rn19.special_queue.assign(["shop"])
	rn19.special_shown = {}
	rn19.nodes[7]["frozen"] = false
	rn19.nodes[7]["candidates"] = []
	var c19: Array = rn19.candidates()
	_check(_kinds(c19).has("shop"), "F19 队列有商店 → 准备屏出商店卡（%s）" % str(_kinds(c19)))
	_check(not rn19.special_queue.has("shop"), "F19 商店出卡后离队")
	_check(bool(rn19.special_shown.get("shop", false)), "F19 商店出卡即记 shown")
	var rn19b = RUN_NODES.new(_duel)
	rn19b.begin_act(1)
	rn19b.index = 8
	rn19b.pending = []
	rn19b.special_queue.assign(["chest"])
	rn19b.special_shown = {}
	rn19b.nodes[7]["frozen"] = false
	var c19b: Array = rn19b.candidates()
	_check(_kinds(c19b).has("camp"), "F19 队列无商店 → 营地兜底（%s）" % str(_kinds(c19b)))
	_check(not _kinds(c19b).has("shop"), "F19 不伪造商店卡")
	var rn19c = RUN_NODES.new(_duel)
	rn19c.begin_act(1)
	rn19c.index = 8
	rn19c.pending = []
	rn19c.used["camp_candidate"] = 1
	rn19c.special_queue.clear()
	rn19c.nodes[7]["frozen"] = false
	var c19c: Array = rn19c.candidates()
	_check(not _kinds(c19c).has("shop") and not _kinds(c19c).has("camp"),
		"F19 商店/营地名额都用完 → 不新造补给（%s）" % str(_kinds(c19c)))

	# ---- F20 展示过但没选：本幕不再出现，且不记 used / 事件 id ----
	var rn20 = RUN_NODES.new(_duel)
	rn20.begin_act(1)
	rn20.advance()   # 节点 1 固定普通战
	var c20: Array = rn20.candidates()
	var skip_kind20 := ""
	var skip_id20 := ""
	for c in c20:
		var k20 := String((c as Dictionary).get("kind", ""))
		if RUN_NODES.SPECIAL_TYPES.has(k20):
			skip_kind20 = k20
			var fz20 = (c as Dictionary).get("frozen", {})
			if fz20 is Dictionary:
				skip_id20 = String((fz20 as Dictionary).get("id", ""))
			break
	_check(skip_kind20 != "", "F20 节点 2 展示特殊房卡（%s）" % str(_kinds(c20)))
	var pick20 := _pick_kind(c20, "normal")
	if pick20 < 0:
		pick20 = _pick_non_elite(c20, RUN_NODES.SPECIAL_TYPES)
	if pick20 < 0:
		pick20 = 0
	rn20.choose(pick20)
	rn20.advance()
	_check(int(rn20.used.get(skip_kind20, 0)) == 0,
		"F20 未选的 %s 不记 used（%d）" % [skip_kind20, int(rn20.used.get(skip_kind20, 0))])
	_check(bool(rn20.special_shown.get(skip_kind20, false)),
		"F20 未选的 %s 仍记 shown" % skip_kind20)
	if skip_id20 != "":
		_check(not rn20._events_used.has(skip_id20),
			"F20 跳过事件不写 _events_used（%s）" % skip_id20)
	var recur20 := 0
	for step in RUN_NODES.CHOICE_NODES - 1:
		if _kinds(rn20.candidates()).has(skip_kind20):
			recur20 += 1
		var p20 := _pick_kind(rn20.candidates(), "normal")
		if p20 < 0:
			p20 = _pick_non_elite(rn20.candidates(), RUN_NODES.SPECIAL_TYPES)
		if p20 < 0:
			p20 = 0
		rn20.choose(p20)
		rn20.advance()
	_check(recur20 == 0, "F20 已展示未选的 %s 本幕不再出现（%d 屏）" % [skip_kind20, recur20])

	# ---- F21 事件 id 只在选择并结算后登记 ----
	var rn21 = RUN_NODES.new(_duel)
	rn21.begin_act(1)
	rn21.advance()   # 节点 1 固定普通战
	var event_offered21 := false
	var chosen_ev_id21 := ""
	for step in RUN_NODES.CHOICE_NODES:
		var cs21: Array = rn21.candidates()
		var pe21 := _pick_kind(cs21, "event")
		if pe21 >= 0 and chosen_ev_id21 == "":
			event_offered21 = true
			var fz21 = (cs21[pe21] as Dictionary).get("frozen", {})
			if fz21 is Dictionary:
				chosen_ev_id21 = String((fz21 as Dictionary).get("id", ""))
			_check(chosen_ev_id21 != "", "F21 事件候选带事件 id（%s）" % chosen_ev_id21)
			_check(not rn21._events_used.has(chosen_ev_id21),
				"F21 事件出卡时未登记 id（%s）" % chosen_ev_id21)
			rn21.choose(pe21)
			_check(int(rn21.used.get("event", 0)) == 1, "F21 选中事件记 used=1")
			_check(rn21.event_seen_ids().has(chosen_ev_id21)
				and not rn21.event_used_ids().has(chosen_ev_id21),
				"F21 选中事件只记 seen，不记 used（成功 apply 才记 used）")
			rn21.mark_event_used(chosen_ev_id21)
			_check(rn21.event_used_ids().has(chosen_ev_id21),
				"F21 成功结算后登记 used id（%s）" % chosen_ev_id21)
			rn21.advance()
			continue
		var p21 := _pick_kind(cs21, "normal")
		if p21 < 0:
			p21 = _pick_non_elite(cs21, RUN_NODES.SPECIAL_TYPES)
		if p21 < 0:
			p21 = 0
		rn21.choose(p21)
		rn21.advance()
	_check(event_offered21, "F21 第一幕展示了事件卡（shown=%s）" % str(rn21.special_shown))

	# ---- F22 非法内容移除且不伪造 / 3-2-1 退化 ----
	var rn22 = RUN_NODES.new(_duel)
	_check(not rn22._special_content_legal({"kind": "shop", "frozen": {}}),
		"F22 空商店内容判为非法")
	_check(rn22._special_content_legal({"kind": "shop", "frozen": {"offers": [{"path": "x"}]}}),
		"F22 有货商店判为合法")
	_check(rn22._special_content_legal({"kind": "chest", "frozen": {"act": 1}}),
		"F22 宝箱内容判为合法")
	rn22.begin_act(1)
	rn22.special_queue.assign(["shop"])
	rn22.used["shop"] = 1
	_check(rn22._take_special_card("shop").is_empty(), "F22 used=1 的卡移除且不出候选")
	_check(not rn22.special_queue.has("shop"), "F22 非法/已完成卡从队列移除")
	# 无未用事件 → 事件卡不入队。
	var rn22b = RUN_NODES.new(_duel)
	rn22b.begin_act(1)
	for ev in _duel.run_setup._event_pool(1):
		var eid22 := String((ev as Dictionary).get("id", ""))
		if not rn22b._events_used.has(eid22):
			rn22b._events_used.append(eid22)
	_check(not rn22b._has_fresh_event(), "F22 构造：第一幕事件全部用过")
	_check(not rn22b._build_special_queue().has("event"), "F22 无 fresh 事件 → 事件卡不入队")
	# 3/2/1：候选数随合法类型退化。
	var rn22c = RUN_NODES.new(_duel)
	rn22c.begin_act(1)
	rn22c.advance()   # 节点 1 固定普通战
	_check(rn22c.candidates().size() <= 3, "F22 常规屏 ≤3 张（%d）" % rn22c.candidates().size())
	rn22c.special_queue.clear()
	rn22c.used = {"normal": 0, "shop": 1, "chest": 1, "event": 1, "camp_candidate": 1}
	rn22c.pending = []
	rn22c.index = RUN_NODES.CHOICE_FIRST
	rn22c.nodes[RUN_NODES.CHOICE_FIRST - 1]["frozen"] = false
	_check(rn22c.candidates().size() == 1, "F22 只剩普通战 → 1 张（%d）" % rn22c.candidates().size())
	rn22c.nodes[RUN_NODES.CHOICE_FIRST - 1]["frozen"] = false
	rn22c.pending = ["res://dummy"]
	_check(rn22c.candidates().size() == 2, "F22 普通+精英 → 2 张（%d）" % rn22c.candidates().size())
	var rn22d = RUN_NODES.new(_duel)
	rn22d.begin_act(1)
	rn22d.index = 8
	rn22d.pending = rn22d.act_elites.duplicate()
	rn22d.nodes[7]["frozen"] = false
	_check(rn22d.candidates().size() == 1, "F22 强制精英 → 1 张（%d）" % rn22d.candidates().size())
