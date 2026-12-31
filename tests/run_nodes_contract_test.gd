extends Node

# 房间节点状态机契约（十节点单带转轮，2026-12-27）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/run_nodes_contract_test.tscn

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const RUN_NODES = preload("res://scripts/systems/run_nodes.gd")
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")
const EventRuntimeScript = preload("res://scripts/events/event_runtime.gd")
const TestRooms = preload("res://tests/helpers/test_rooms.gd")

const SEED := 20261210
const RN_STATE := "user://nodes_rn_state.json"
const CHILD_OUT := "user://nodes_child_reel.json"

# 线性（legacy）25 房序列快照：本单零改动。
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
	"enemy_reel", "enemy_reel", "special_reel", "enemy_reel", "elite",
	"special_reel", "enemy_reel", "elite", "camp", "boss",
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


func _child() -> void:
	var f := FileAccess.open(RN_STATE, FileAccess.READ)
	if f == null:
		print("NODES|CHILD FAIL no state")
		get_tree().quit(1)
		return
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Dictionary):
		get_tree().quit(1)
		return
	var rn = RUN_NODES.new(null)
	var ok: bool = rn.from_dict(parsed as Dictionary, [])
	var out := FileAccess.open(CHILD_OUT, FileAccess.WRITE)
	var rdo: Dictionary = rn.route_reel.to_dict() if rn.route_reel != null else {}
	out.store_string(JSON.stringify({"cells": rdo.get("cells", []), "si": rdo.get("stopped_index", -1),
		"chosen": rdo.get("chosen", {}), "phase": rdo.get("initial_phase", 0.0)}))
	out.close()
	get_tree().quit(0 if ok and rn.route_reel != null else 1)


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
	_duel.node_mode_override = false
	_duel._confirm_loadout()
	await _frames(3)
	_duel.reel_system._timer.stop()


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
	return text if parsed == null else JSON.stringify(_norm(parsed))


static func _max_run(cells: Array, key: String) -> int:
	var best := 0
	var cur := 0
	var prev := ""
	for c in cells:
		var v := String((c as Dictionary).get(key, ""))
		cur = cur + 1 if v == prev else 1
		prev = v
		best = maxi(best, cur)
	return best


static func _lock_current(rn, dt: float = 0.55) -> Dictionary:
	rn.prepare_current()
	var rr = rn.route_reel
	if rr == null or rr.cells.is_empty():
		return {}
	if rn.reel_requires_spin():
		rr.spin()
		rr.advance(dt)
		if rr.stop().is_empty():
			return {}
		rr.advance(0.15)
		return rn.commit_reel_result()
	return rn.choose(0)


func _room_key(r: RoomData) -> String:
	var p := String(r.resource_path)
	return p if p != "" else "synthetic:%s:%d" % [String(r.kind), int(r.act)]


func _test_ria(a: int, rn) -> void:
	var norms := {1: [2, 2, 3, 4], 2: [3, 3, 4, 5], 3: [4, 4, 5, 6]}
	var elites := {1: 4, 2: 5, 3: 6}
	var bosses := {1: 5, 2: 6, 3: 7}
	var arr: Array = norms[a]
	var enemy_nodes := [1, 2, 4, 7]
	for i in 4:
		rn.index = int(enemy_nodes[i])
		_lock_current(rn)
		var r: RoomData = rn.materialize_node()
		_check(r != null and _duel.node_ria_for(r) == int(arr[i]),
			"N1 幕 %d 节点 %d 普通 ria=%d（实 %d）" % [a, int(enemy_nodes[i]), int(arr[i]), _duel.node_ria_for(r) if r != null else -99])
	rn.index = 5
	var e5: RoomData = rn.materialize_node()
	rn.index = 8
	var e8: RoomData = rn.materialize_node()
	_check(_duel.node_ria_for(e5) == int(elites[a]) and _duel.node_ria_for(e8) == int(elites[a]),
		"N1 幕 %d 精英节点 5/8 ria=%d" % [a, int(elites[a])])
	rn.index = 10
	var b10: RoomData = rn.materialize_node()
	_check(_duel.node_ria_for(b10) == int(bosses[a]), "N1 幕 %d Boss 节点 10 ria=%d" % [a, int(bosses[a])])
	rn.index = 3
	_lock_current(rn)
	var sp3: RoomData = rn.materialize_node()
	rn.index = 9
	var cp: RoomData = rn.materialize_node()
	_check(_duel.node_ria_for(sp3) == -1 and _duel.node_ria_for(cp) == -1,
		"N1 特殊房 3/6 与营地 9 ria=-1 不套 ante")


func _run() -> void:
	await _boot()

	# ---- N1 十节点骨架 / 固定 7 战 / 精英职责 / RIA / 整局精英不重复 ----
	var rn_seq = RUN_NODES.new(_duel)
	for a in [1, 2, 3]:
		var rn = rn_seq
		_check(rn.begin_act(a), "N1 begin_act(%d) 成功" % a)
		_check(rn.nodes.size() == 10, "N1 第 %d 幕 10 节点" % a)
		var kinds: Array = []
		for n in rn.nodes: kinds.append(String(n.kind))
		_check(kinds == EXPECTED_KINDS, "N1 第 %d 幕节点类型固定（%s）" % [a, str(kinds)])
		_check(rn.act_elites.size() == 2 and rn.used_elites.size() == 2 * a,
			"N1 第 %d 幕冻结 2 只精英且整局累计不重复（%d）" % [a, rn.used_elites.size()])
		var seen_e := {}
		for p in rn.used_elites:
			_check(not seen_e.has(String(p)), "N1 精英路径不重复（%s）" % String(p))
			seen_e[String(p)] = true
		_test_ria(a, rn)
		_check(rn.NODES_PER_ACT == 10, "N1 NODES_PER_ACT = 10")
	_check(_duel.node_ria_for(TestRooms.final_boss(_duel)) == 8, "N1 最终 Boss ria=8")

	# ---- N2 敌人转轮：权重、2 连、落线直接成房、used_normals 时机、无属性泄露 ----
	var rn2 = RUN_NODES.new(_duel)
	rn2.begin_act(1)
	for ni in [1, 2, 4, 7]:
		rn2.index = int(ni)
		rn2.route_reel = null
		# 节点 7 前不人为加 used_normals，只测权重基数：节点 7 另在干净实例测
		if int(ni) == 7:
			var fresh7 = RUN_NODES.new(_duel)
			fresh7.begin_act(1)
			fresh7.index = 7
			fresh7.prepare_current()
			var paths7 := {}
			for c in fresh7.route_reel.cells:
				var p := String((c as Dictionary).get("room_path", ""))
				var rd: RoomData = load(p)
				_check(String(rd.duty) != "base", "N2 节点 7 条带无 base 职责怪")
				paths7[p] = true
			_check(_max_run(fresh7.route_reel.cells, "room_path") <= 2, "N2 节点 7 最多 2 连")
			continue
		rn2.prepare_current()
		var cells: Array = rn2.route_reel.cells
		_check(_max_run(cells, "room_path") <= 2, "N2 节点 %d 同 room_path 最多 2 连" % ni)
		for c in cells:
			var cd: Dictionary = c
			_check(cd.size() == 6 and cd.has("cell_id") and cd.has("title") and cd.has("art_path")
				and not cd.has("hp") and not cd.has("duty") and not cd.has("atk"),
				"N2 敌人格只含路径/名称/立绘等白名单字段（%s）" % str(cd.keys()))
		var ch: Dictionary = _lock_current(rn2)
		_check(not ch.is_empty() and String(ch.get("room_path", "")) != "", "N2 停轮锁定 room_path（节点 %d）" % ni)
		var before_u: int = rn2.used_normals.size()
		var mat: RoomData = rn2.materialize_node()
		_check(mat != null and String(mat.resource_path) == String(ch.get("room_path", ""))
			and rn2.used_normals.size() == before_u, "N2 直接用落线 room_path 成房且进房前不写 used_normals")
		rn2.advance()
		_check(rn2.used_normals.has(String(ch.get("room_path", ""))), "N2 advance 后登记 used_normals")

	# 固定节点：5 output / 8 operation / 9 camp / 10 boss，确认卡不泄露精英身份
	var rnf = RUN_NODES.new(_duel)
	rnf.begin_act(1)
	rnf.index = 5
	var e5: RoomData = rnf.materialize_node()
	rnf.index = 8
	var e8: RoomData = rnf.materialize_node()
	_check(String(e5.duty) == "output" and String(e8.duty) == "operation", "N2 节点 5 output / 8 operation 精英")
	var elite_names := ""
	for r in _duel.ALL_ROOMS:
		if String(r.kind) == "elite": elite_names += String(r.name)
	rnf.index = 5
	_check(String(rnf.fixed_node_view().get("title", "")) == "精英战斗"
		and not elite_names.contains(String(rnf.fixed_node_view().get("title", ""))),
		"N2 精英确认卡标题不泄露身份")

	# ---- N3 特殊房条带 3/2/1/0、载荷复用、事件 seen/used ----
	var rns = RUN_NODES.new(_duel)
	rns.begin_act(1)
	rns.index = 3
	rns.prepare_current()
	_check(rns.route_reel.cells.size() == 9 and _max_run(rns.route_reel.cells, "special_kind") <= 2,
		"N3 特殊 A 默认 3 类 9 格（%d）" % rns.route_reel.cells.size())
	var ev_cache0 := JSON.stringify(rns.act_special_cache.get("event", {}))
	# 锁定 shop
	for i in rns.route_reel.cells.size():
		if String((rns.route_reel.cells[i] as Dictionary).get("special_kind", "")) == "shop":
			rns.route_reel.stopped_index = i
			rns.route_reel.chosen = (rns.route_reel.cells[i] as Dictionary).duplicate(true)
			break
	rns.commit_reel_result()
	var sr: RoomData = rns.materialize_node()
	rns.commit_entry()
	rns.advance()
	_check(String(sr.kind) == "shop" and rns.entered_specials.has("shop"), "N3 进入 shop 记入 entered_specials")
	rns.index = 6
	rns.route_reel = null
	rns.prepare_current()
	var cnt6 := {}
	for c in rns.route_reel.cells:
		var k := String((c as Dictionary).get("special_kind", ""))
		cnt6[k] = int(cnt6.get(k, 0)) + 1
	_check(rns.route_reel.cells.size() == 6 and not cnt6.has("shop") and int(cnt6.get("event", 0)) == 3
		and _max_run(rns.route_reel.cells, "special_kind") <= 2, "N3 特殊 B 2 类 6 格且排除 shop（%s）" % str(cnt6))
	_check(JSON.stringify(rns.act_special_cache.get("event", {})) == ev_cache0, "N3 未进事件跨节点载荷不变")

	var rnev = RUN_NODES.new(_duel)
	rnev.act = 1
	rnev._events_seen.clear()
	_check(rnev.event_seen_ids().is_empty(), "N3 事件未停中进入不写 seen/used")
	rnev.mark_event_seen("ev_x")
	_check(rnev.event_seen_ids().has("ev_x") and rnev.event_used_ids().is_empty(), "N3 进入放弃写 seen 不写 used")
	rnev.mark_event_used("ev_x")
	_check(rnev.event_used_ids().has("ev_x"), "N3 成功结算写 used")

	# ---- N4 整幕数据层走通：4 普通互不重复、2 精英固定、2 特殊房、营地/Boss 固定 ----
	var walk = RUN_NODES.new(_duel)
	walk.begin_act(1)
	var seq: Array = []
	var normals_seen := {}
	for i in 10:
		var nidx: int = int(walk.index)
		if walk.is_reel_node():
			_lock_current(walk, 0.45 + 0.13 * float(i))
		var r: RoomData = walk.materialize_node()
		_check(r != null, "N4 节点 %d 可材质化" % nidx)
		if r != null:
			seq.append(String(r.kind))
			if String(r.kind) == "normal":
				normals_seen[String(r.resource_path)] = true
			if String(r.kind) == "elite":
				_check(nidx == 5 or nidx == 8, "N4 精英只在节点 5/8（%d）" % nidx)
		walk.advance()
	_check(walk.act_done() and int(walk.index) == 11 and seq.size() == 10, "N4 第 10 节点后本幕结束")
	_check(normals_seen.size() == 4, "N4 4 场普通怪整幕互不重复（%d）" % normals_seen.size())
	_check(walk.entered_specials.size() == 2, "N4 本幕实际进入 2 个不同特殊房（%s）" % str(walk.entered_specials))

	# ---- N6 冻结 / 跨进程 from_dict 恢复 ----
	var rnc = RUN_NODES.new(_duel)
	rnc.begin_act(1)
	rnc.index = 4
	rnc.prepare_current()
	_lock_current(rnc, 0.62)
	rnc.commit_reel_result()
	var rd_orig: Dictionary = rnc.route_reel.to_dict()
	var expected_reel := JSON.stringify({"cells": rd_orig["cells"], "si": rd_orig["stopped_index"],
		"chosen": rd_orig["chosen"], "phase": rd_orig["initial_phase"]})
	var wf := FileAccess.open(RN_STATE, FileAccess.WRITE)
	wf.store_string(JSON.stringify(rnc.to_dict()))
	wf.close()
	var rn_after = RUN_NODES.new(null)
	_check(rn_after.from_dict(rnc.to_dict(), []), "N6 from_dict 成功")
	var rd_rt: Dictionary = rn_after.route_reel.to_dict()
	var rt_sum := JSON.stringify({"cells": rd_rt["cells"], "si": rd_rt["stopped_index"],
		"chosen": rd_rt["chosen"], "phase": rd_rt["initial_phase"]})
	_check(_canon(rt_sum) == _canon(expected_reel), "N6 同进程 from_dict 冻结条带与锁定结果不变")
	var proj := ProjectSettings.globalize_path("res://")
	var args := ["--headless", "--fixed-fps", "60", "--path", proj,
		"res://tests/run_nodes_contract_test.tscn", "--", "--mode=nodes-child"]
	var out: Array = []
	var code := OS.execute(OS.get_executable_path(), args, out, true)
	_check(code == 0, "N6 子进程 from_dict 退出码 0（%d）" % code)
	var child_txt := ""
	if FileAccess.file_exists(CHILD_OUT):
		var cf := FileAccess.open(CHILD_OUT, FileAccess.READ)
		child_txt = cf.get_as_text()
		cf.close()
		DirAccess.remove_absolute(CHILD_OUT)
	_check(child_txt != "" and _canon(child_txt) == _canon(expected_reel), "N6 跨进程恢复冻结条带/锁定现场一致")

	# ---- N7 线性口径不受影响（25 房快照零漂移）----
	_duel.node_mode_override = false
	# Sprint 6A 夹具：N7 守「已解锁整局 25 房快照」，仅本次建图临时预置 12 常规首领记录（同步前后还原 meta，不动 career 内存）
	var saved_car7 = _duel.meta.get("career", {})
	var inj_cd7: Dictionary = (saved_car7 as Dictionary).duplicate() if saved_car7 is Dictionary else {}
	inj_cd7["bosses"] = _duel.regular_boss_paths()
	_duel.meta["career"] = inj_cd7
	var rooms: Array = _duel._build_run()
	_duel.meta["career"] = saved_car7
	var paths: Array = []
	for r in rooms: paths.append(_room_key(r))
	_check(paths == ROOM_SNAPSHOT, "N7 线性 25 房序列与快照一致（实为 %d 房）" % paths.size())

	# ---- N8 测试取房接口 ----
	_check(TestRooms.by_path("res://resources/rooms/a1_brute_none.tres") != null, "N8 by_path 有效")
	_check(TestRooms.by_path("res://resources/rooms/__missing__.tres") == null, "N8 by_path 缺失返回 null")
	var s4: RoomData = TestRooms.scenario(_duel, 1, 4)
	var se: RoomData = TestRooms.scenario(_duel, 1, 5)
	_check(s4 != null and String(s4.kind) == "normal", "N8 scenario 节点 4 = 普通战")
	_check(se != null and String(se.kind) == "elite", "N8 scenario 节点 5 = 精英")
	_check(TestRooms.legacy_only("x") == not (OS.get_environment("SEEK_DEAD_LEGACY_NODES") == "1"), "N8 legacy_only 标记正确")
