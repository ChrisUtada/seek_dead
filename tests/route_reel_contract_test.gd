extends Node

# 路线单带转轮与十节点契约套件（2026-12-27）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/route_reel_contract_test.tscn

const DUEL_SCENE := "res://scenes/duel/duel.tscn"
const RUN_NODES = preload("res://scripts/systems/run_nodes.gd")
const ROUTE_REEL = preload("res://scripts/systems/route_reel.gd")
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")
const EventRuntimeScript = preload("res://scripts/events/event_runtime.gd")
const SEED := 20261227

var _checks := 0
var _fails := 0
var _duel = null


func _ready() -> void:
	await _run()
	print("ROUTEREEL|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	RUN_SAVE.clear_save()
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("ROUTEREEL|FAIL|" + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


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


static func _ring_max_run(cells: Array, key: String) -> int:
	var n := cells.size()
	if n == 0:
		return 0
	var best := 0
	for i in n:
		var kv := String((cells[i] as Dictionary).get(key, ""))
		var run := 0
		for step in n:
			if String((cells[posmod(i + step, n)] as Dictionary).get(key, "")) == kv:
				run += 1
			else:
				break
		best = maxi(best, run)
	return best


static func _count_by_duty(cells: Array, ctrl) -> Dictionary:
	var out := {"base": 0, "build": 0, "operation": 0}
	var duties := {}
	for r in ctrl.ALL_ROOMS:
		duties[String(r.resource_path)] = String(r.duty)
	for c in cells:
		var p := String((c as Dictionary).get("room_path", ""))
		var d := String(duties.get(p, ""))
		if out.has(d):
			out[d] = int(out[d]) + 1
	return out


func _run() -> void:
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

	# ---- 1. 速度曲线 / 锁定期 / 确定性积分 / 停轮吸附 / 无自动停轮 ----
	var rr = ROUTE_REEL.new()
	var dummy_cells: Array = []
	for i in 9:
		dummy_cells.append({"cell_id": "c%d" % i, "kind": "enemy", "room_path": "p%d" % (i % 3),
			"special_kind": "", "title": "敌%d" % i, "art_path": ""})
	rr.setup("enemy", dummy_cells, 0.0, "control")
	_check(rr.frozen and rr.state == "idle" and rr.spin(), "RR1 冻结后 idle 可开转")
	rr.advance(0.2)
	_check(not rr.can_stop() and rr.stop().is_empty(), "RR1 0.2s 锁定期内拒绝停轮且仍旋转")
	rr.advance(0.15)
	_check(rr.can_stop(), "RR1 0.35s 且位移≥1.5 格后可停")
	_check(absf(rr.speed_at(1.0) - 4.5) < 1e-6 and absf(rr.speed_at(6.0) - 8.0) < 1e-6
		and absf(rr.speed_at(30.0) - 8.0) < 1e-6, "RR1 敌人巡航 4.5、峰值 8.0 不突然变速")
	var max_jump := 0.0
	var prev_v: float = rr.speed_at(0.01)
	for i in range(1, 200):
		var v: float = rr.speed_at(float(i) * 0.05)
		max_jump = maxf(max_jump, absf(v - prev_v))
		prev_v = v
	_check(max_jump < 0.25, "RR1 1.5→6.0s 平滑爬升无阶跃（max Δv=%.4f）" % max_jump)
	rr.advance(20.0)
	_check(rr.state == "spinning", "RR1 不设自动停轮（长转 20s 仍在 spinning）")
	var pos_before: float = rr.position
	var expected := floori(fposmod(pos_before, 9.0) + 0.5) % 9
	var chosen: Dictionary = rr.stop()
	_check(rr.stopped_index == expected and chosen == rr.cells[expected], "RR1 落点严格服从 floor(pos+0.5)%n")
	_check(rr.stop().is_empty() and not rr.spin(), "RR1 锁定后拒绝二次停轮与重开")
	rr.advance(0.05)
	_check(rr.state == "absorbing" and rr.stopped_index == expected and rr.chosen == chosen,
		"RR1 吸附中途不改已锁定格子")
	rr.advance(0.08)
	_check(rr.state == "stopped" and rr.center_index() == expected and rr.stopped_index == expected,
		"RR1 ≤0.12s 吸附完成后视觉居中且落点不变")

	# 30/60/120fps 同时间同位置
	var p30 = ROUTE_REEL.new()
	var p60 = ROUTE_REEL.new()
	var p120 = ROUTE_REEL.new()
	for r in [p30, p60, p120]:
		r.setup("enemy", dummy_cells, 1.3, "control")
		r.spin()
	p30.advance(3.0)
	for i in 180:
		p60.advance(1.0 / 60.0)
	for i in 360:
		p120.advance(1.0 / 120.0)
	_check(absf(p30.position - p60.position) < 1e-6 and absf(p30.position - p120.position) < 1e-6,
		"RR1 30/60/120fps 同时间同位置")

	var sp = ROUTE_REEL.new()
	sp.setup("special", dummy_cells, 0.0, "control")
	_check(absf(sp.speed_at(0.5) - 6.0) < 1e-6 and absf(sp.speed_at(10.0) - 10.0) < 1e-6,
		"RR1 特殊房巡航 6.0 峰值 10.0")
	var sps = ROUTE_REEL.new()
	sps.setup("special", dummy_cells, 0.0, "readable")
	var rre = ROUTE_REEL.new()
	rre.setup("enemy", dummy_cells, 0.0, "readable")
	_check(absf(sps.speed_at(10.0) - 8.2) < 1e-6 and absf(rre.speed_at(10.0) - 6.8) < 1e-6,
		"RR1 readable 预设峰值 8.2/6.8 生效")

	# ---- 2. 十节点表 / 权重 / 最多 2 连 / 节点 7 退场 base / 不同停时 RNG 不变 ----
	var rn = RUN_NODES.new(_duel)
	rn.begin_act(1)
	var expected_kinds := ["enemy_reel", "enemy_reel", "special_reel", "enemy_reel", "elite",
		"special_reel", "enemy_reel", "elite", "camp", "boss"]
	_check(rn.nodes.size() == 10 and RUN_NODES.NODES_PER_ACT == 10, "RR2 每幕 10 节点")
	var got_kinds: Array = []
	for n in rn.nodes: got_kinds.append(String(n.kind))
	_check(got_kinds == expected_kinds, "RR2 节点顺序普普特普精特普精营首")
	rn.index = 1
	rn.prepare_current()
	var c1: Array = rn.route_reel.cells
	var cnt1 := _count_by_duty(c1, _duel)
	_check(int(cnt1["base"]) == 16 and int(cnt1["build"]) == 8 and int(cnt1["operation"]) == 4,
		"RR2 节点 1 格数 4:2:1（16/8/4，实 %s）" % str(cnt1))
	_check(_max_run(c1, "room_path") <= 2, "RR2 同 room_path 最多连续 2 格（%d）" % _max_run(c1, "room_path"))
	# 同一冻结条带不同合法停轮时刻结果可不同，且 route RNG 状态严格不变。
	var rA = ROUTE_REEL.new()
	var rB = ROUTE_REEL.new()
	rA.restore(rn.route_reel.to_dict())
	rB.restore(rn.route_reel.to_dict())
	rA.setup("enemy", c1, float(rn.route_reel.initial_phase), "control")
	rB.setup("enemy", c1, float(rn.route_reel.initial_phase), "control")
	var rstate_before: int = rn._rng_route.state
	rA.spin()
	rA.advance(0.4)
	rA.stop()
	var idx_b := -1
	for trial in range(0, 80):
		var probe = ROUTE_REEL.new()
		probe.setup("enemy", c1, float(rn.route_reel.initial_phase), "control")
		probe.spin()
		probe.advance(0.4 + float(trial) * 0.05)
		var cc: Dictionary = probe.stop()
		if cc != rA.chosen:
			rB = probe
			idx_b = trial
			break
	_check(idx_b >= 0 and rB.chosen != rA.chosen and rn._rng_route.state == rstate_before,
		"RR2 同条带不同停时不同落点且 RNG 状态零消耗")

	# 节点 7 退场 base；全 build+op 击败后回退 base 权重 1。
	var rn7 = RUN_NODES.new(_duel)
	rn7.begin_act(1)
	for r in rn7._act_rooms("normal"):
		if String(r.duty) == "base":
			rn7.used_normals.append(String(r.resource_path))
	rn7.index = 7
	rn7.prepare_current()
	var cnt7 := _count_by_duty(rn7.route_reel.cells, _duel)
	_check(int(cnt7["base"]) == 0 and rn7.route_reel.cells.size() > 0,
		"RR2 节点 7 退场 base（实 %s）" % str(cnt7))
	# 另建状态：仅 2 只 base 已击败 + 全部 build/op 已击败 → 未击败池只剩 2 只 base
	var rnf = RUN_NODES.new(_duel)
	rnf.begin_act(1)
	var marked_base := 0
	for r in rnf._act_rooms("normal"):
		var d := String(r.duty)
		if d != "base" or marked_base < 2:
			rnf.used_normals.append(String(r.resource_path))
			if d == "base":
				marked_base += 1
	rnf.index = 7
	rnf.prepare_current()
	_check(rnf.route_reel.cells.size() == 2 and _count_by_duty(rnf.route_reel.cells, _duel)["base"] == 2,
		"RR2 build+op 全空时回退剩余未击败 base 且每格 1 副本")

	# 特殊房 9/6 格与不可变载荷跨节点不变
	var rns = RUN_NODES.new(_duel)
	rns.begin_act(1)
	rns.index = 3
	rns.prepare_current()
	_check(rns.route_reel.cells.size() == 9 and _max_run(rns.route_reel.cells, "special_kind") <= 2,
		"RR2 特殊 A 3 类 9 格且最多 2 连（size=%d）" % rns.route_reel.cells.size())
	var cache_a := JSON.stringify(rns.act_special_cache)
	var ev_payload_a := JSON.stringify(rns.act_special_cache.get("event", {}))
	# 锁定停中 shop 并进入
	rns.route_reel.stopped_index = 0
	for i in rns.route_reel.cells.size():
		if String((rns.route_reel.cells[i] as Dictionary).get("special_kind", "")) == "shop":
			rns.route_reel.stopped_index = i
			rns.route_reel.chosen = (rns.route_reel.cells[i] as Dictionary).duplicate(true)
			break
	rns.commit_reel_result()
	var shop_room: RoomData = rns.materialize_node()
	rns.current_node()["entered"] = true
	rns.commit_entry()
	rns.advance()
	# 快进到节点 6（经 4、5）
	rns.index = 6
	rns.route_reel = null
	rns.prepare_current()
	var kinds6 := {}
	for c in rns.route_reel.cells:
		var k := String((c as Dictionary).get("special_kind", ""))
		kinds6[k] = int(kinds6.get(k, 0)) + 1
	_check(rns.route_reel.cells.size() == 6 and not kinds6.has("shop")
		and int(kinds6.get("event", 0)) == 3 and int(kinds6.get("chest", 0)) == 3
		and _max_run(rns.route_reel.cells, "special_kind") <= 2,
		"RR2 特殊 B 排除已进 shop → 2 类各 3 格共 6 格（%s）" % str(kinds6))
	_check(JSON.stringify(rns.act_special_cache.get("event", {})) == ev_payload_a
		and rns.act_special_cache.size() >= 2, "RR2 未进事件载荷在节点 6 逐字节不变（%s）" % cache_a.substr(0, 0))
	# 1 类 / 0 类自适应
	rns.entered_specials = ["shop", "chest"]
	rns.route_reel = null
	rns.prepare_current()
	_check(rns.route_reel.cells.size() == 1 and not rns.reel_requires_spin(), "RR2 仅 1 类合法 → 单格确认卡不空转")
	rns.entered_specials = ["shop", "chest", "event"]
	rns.route_reel = null
	rns.prepare_current()
	_check(rns.route_reel.cells.is_empty(), "RR2 0 类合法 → 空条带（由控制器自动跳过）")

	# 任务6：环形 _enforce_max_run 尾部 3 连与首尾接缝 3–4 连拆开、计数守恒
	for case_arr in [
		[{"room_path": "C"}, {"room_path": "E"}, {"room_path": "C"},
		 {"room_path": "E"}, {"room_path": "E"}, {"room_path": "E"}],
		[{"room_path": "E"}, {"room_path": "E"}, {"room_path": "C"},
		 {"room_path": "C"}, {"room_path": "E"}, {"room_path": "E"}],
	]:
		var work: Array = case_arr.duplicate(true)
		var cnt_c0 := 0
		var cnt_e0 := 0
		for item in work:
			if String((item as Dictionary)["room_path"]) == "C": cnt_c0 += 1
			else: cnt_e0 += 1
		ROUTE_REEL._enforce_max_run(work, "room_path")
		var cnt_c1 := 0
		var cnt_e1 := 0
		for item2 in work:
			if String((item2 as Dictionary)["room_path"]) == "C": cnt_c1 += 1
			else: cnt_e1 += 1
		_check(_ring_max_run(work, "room_path") <= 2 and cnt_c0 == cnt_c1 and cnt_e0 == cnt_e1,
			"RR6 环形连长修复拆开尾部/接缝 3+ 连且计数守恒（max_ring=%d）" % _ring_max_run(work, "room_path"))
	# 不可行全同键分布安全退出不死循环且计数不变
	var uniform_bad: Array = []
	for u in 6:
		uniform_bad.append({"room_path": "U"})
	ROUTE_REEL._enforce_max_run(uniform_bad, "room_path")
	_check(uniform_bad.size() == 6, "RR6 单元素不可行分布安全返回不死循环")
	# 各普通节点新局敌人带与 6/9 格特殊房带环形 max_run <= 2
	for node_w in [1, 2, 4, 7]:
		var rnw = RUN_NODES.new(_duel)
		rnw.begin_act(1)
		rnw.index = node_w
		rnw.prepare_current()
		_check(_ring_max_run(rnw.route_reel.cells, "room_path") <= 2,
			"RR6 节点 %d 敌人带环形最大连长 <=2（实 %d）" % [node_w, _ring_max_run(rnw.route_reel.cells, "room_path")])
	var sp_ring_rng := RandomNumberGenerator.new()
	sp_ring_rng.seed = 77
	var sp9 = ROUTE_REEL.build_special_cells(["shop", "event", "chest"], sp_ring_rng)
	_check(_ring_max_run(sp9, "special_kind") <= 2, "RR6 9 格特殊房带环形最大连长 <=2")
	# 2 类 6 格带直接构造验证
	var sp6 = ROUTE_REEL.build_special_cells(["event", "chest"], sp_ring_rng)
	_check(sp6.size() == 6 and _ring_max_run(sp6, "special_kind") <= 2, "RR6 6 格特殊房带环形最大连长 <=2")

	# 任务6：特殊房图标存在且资源有效（3 类与单类分支均带图标）
	var icon_expect := {
		"shop": "res://assets/icons/16/board_shop.png",
		"event": "res://assets/icons/16/board_shrine.png",
		"chest": "res://assets/icons/16/board_treasure.png",
	}
	var sp_icons = ROUTE_REEL.build_special_cells(["shop", "event", "chest"], sp_ring_rng)
	var icons_ok := true
	for ic in sp_icons:
		var skn := String((ic as Dictionary).get("special_kind", ""))
		var apn := String((ic as Dictionary).get("art_path", ""))
		if apn != String(icon_expect.get(skn, "")) or not ResourceLoader.exists(apn) or load(apn) == null:
			icons_ok = false
	for one_k in ["shop", "event", "chest"]:
		var one_c = ROUTE_REEL.build_special_cells([one_k], sp_ring_rng)
		if String((one_c[0] as Dictionary).get("art_path", "")) != String(icon_expect[one_k]):
			icons_ok = false
	_check(icons_ok, "RR6 三类特殊房（含单类）art_path 均为有效现有图标路径")

	# 事件入房实时资格：已持有冻结新物品 → 不可选原因“已持有”，不耗 RNG，不重 Roll
	var rt = EventRuntimeScript.new(_duel)
	var ev_found := {}
	for eid in rt.eligible(1, []):
		var inst: Dictionary = rt.prepare(eid, 1, _duel.run_setup.special_rng)
		for i in 2:
			var fr: Dictionary = (inst.get("frozen", []) as Array)[i]
			var np := String(fr.get("new_path", ""))
			if np != "":
				ev_found = inst
				break
		if not ev_found.is_empty():
			break
	if not ev_found.is_empty():
		var hit_i := 0
		for i in 2:
			if String(((ev_found["frozen"] as Array)[i] as Dictionary).get("new_path", "")) != "":
				hit_i = i
		var np := String(((ev_found["frozen"] as Array)[hit_i] as Dictionary).get("new_path", ""))
		var eff := String(((ev_found["options"] as Array)[hit_i] as Dictionary).get("effect_id", ""))
		var bak = _duel.selected_loadout.duplicate()
		var bak_w = _duel.run_weapon_inventory.duplicate()
		if eff == "weapon_replace":
			_duel.run_weapon_inventory.append(np)
		elif eff == "skill_replace":
			_duel.selected_skills.append(np)
		elif eff == "charm_replace":
			_duel.selected_charms.append(np)
		var st_before: int = _duel.run_setup.special_rng.state
		var rev: Dictionary = rt.revalidate(ev_found)
		_check(not bool((rev["selectable"] as Array)[hit_i])
			and String((rev["disabled_reason"] as Array)[hit_i]) == "已持有"
			and String(((rev["frozen"] as Array)[hit_i] as Dictionary).get("new_path", "")) == np
			and _duel.run_setup.special_rng.state == st_before,
			"RR2 事件入房重算已持有不可选且不耗 RNG/不改冻结物品")
		_duel.selected_loadout.assign(bak)
		_duel.run_weapon_inventory.assign(bak_w)

	# 任务6：circuit_draft 跨节点入房实时已持有校验（不耗 RNG、不重 Roll shared.drafts）
	var cd_bak_inv: Array = _duel.circuit_system.inventory.duplicate()
	var cd_bak_eq: Array = _duel.circuit_system.equipped.duplicate()
	_duel.circuit_system.inventory.clear()
	_duel.circuit_system.equipped.clear()
	var cd_rng := RandomNumberGenerator.new()
	cd_rng.seed = 4242
	var cd_inst: Dictionary = rt.prepare("circuit_draft", 2, cd_rng)
	var cd_drafts: Array = (cd_inst.get("shared", {}) as Dictionary).get("drafts", [])
	var cd_oi := -1
	for i in 2:
		if int(((cd_inst["options"] as Array)[i] as Dictionary).get("params", {}).get("draft", -1)) == 0:
			cd_oi = i
	_check(cd_inst.size() > 0 and cd_oi >= 0 and cd_drafts.size() >= 2, "RR6 circuit_draft 测试实例含 2 个冻结回路候选")
	if cd_oi >= 0 and cd_drafts.size() >= 2:
		var held_cid := String(cd_drafts[0])
		_duel.circuit_system.inventory.append(held_cid)
		var cd_st0: int = _duel.run_setup.special_rng.state
		var cd_rev: Dictionary = rt.revalidate(cd_inst)
		_check(not bool((cd_rev["selectable"] as Array)[cd_oi])
			and String((cd_rev["disabled_reason"] as Array)[cd_oi]) == "已持有"
			and _duel.run_setup.special_rng.state == cd_st0
			and String(((cd_rev["shared"] as Dictionary)["drafts"] as Array)[0]) == held_cid,
			"RR6 circuit_draft 入 inventory 后 revalidate 置已持有且不耗 RNG/不重 Roll")
	_duel.circuit_system.inventory.assign(cd_bak_inv)
	_duel.circuit_system.equipped.assign(cd_bak_eq)

	# used_normals 只在 advance 后写
	var rnu = RUN_NODES.new(_duel)
	rnu.begin_act(1)
	rnu.index = 1
	rnu.prepare_current()
	if rnu.reel_requires_spin():
		rnu.route_reel.spin()
		rnu.route_reel.advance(0.5)
		rnu.route_reel.stop()
	else:
		rnu.route_reel.lock_single()
	rnu.commit_reel_result()
	var picked_path := String(rnu.route_reel.chosen.get("room_path", ""))
	rnu.materialize_node()
	_check(not rnu.used_normals.has(picked_path), "RR2 停轮/材质化未战后前不写 used_normals")
	rnu.advance()
	_check(rnu.used_normals.has(picked_path), "RR2 advance 推进后登记 used_normals")

	# ---- 3. 生产清理与 RIA 逐项核对 ----
	_check(RUN_SAVE.SAVE_VERSION == 3, "RR3 SAVE_VERSION = 3")
	_check(_duel.get("node_reward_tag") == null and not _duel._reward_system.has_method("current_reward_tag"),
		"RR3 node_reward_tag / current_reward_tag 已删除")
	_check(RewardSystem.REWARD_TAG.size() > 0, "RR3 RewardSystem.REWARD_TAG 旧常量保留")
	_check(_duel._shop_system.get("node_stock_act") == null and not _duel.hud.has_signal("shop_requested")
		and _duel.hud.get_node_or_null("Margin/Content/TopBar/ShopBtn") == null,
		"RR3 常驻商店字段/信号/按钮全部移除")
	_check(int(_duel.NODE_RIA_TABLE[1][1]) == 2 and int(_duel.NODE_RIA_TABLE[1][7]) == 4
		and int(_duel.NODE_RIA_TABLE[1][10]) == 5 and int(_duel.NODE_RIA_TABLE[3][10]) == 7
		and int(_duel.NODE_RIA_TABLE[2][6]) == -1 and int(_duel.NODE_RIA_TABLE[3][3]) == -1
		and int(_duel.NODE_RIA_TABLE[2][9]) == -1, "RR3 NODE_RIA_TABLE 抽查一致")

	# ---- 4. 控制器集成：章节头 → 节点 1 待机 → 旋转禁存 → 停轮即落盘 → 强退恢复锁定结果 ----
	RUN_SAVE.clear_save()
	_duel.node_mode_override = true
	_duel.forced_run_seed = SEED
	_duel._confirm_loadout()
	await _frames(4)
	if _duel._chapter_intro != null and _duel._chapter_intro.visible:
		_duel._chapter_intro.auto_continue("power")
		await _frames(3)
	_duel._node_present_current()
	await _frames(2)
	_check(_duel.run_nodes.index == 1 and _duel.in_interroom and _duel.room_index == -1,
		"RR4 章节头后节点 1 待机态（in_interroom=true，room_index=-1）")
	_check(_duel.hud.route_reel_visible(), "RR4 RouteReelView 已显示")
	var frozen_cells: Array = _duel.run_nodes.route_reel.cells.duplicate(true)
	var frozen_phase: float = float(_duel.run_nodes.route_reel.initial_phase)
	_check(_duel.node_reel_spin(), "RR4 node_reel_spin 开转成功")
	_duel.run_nodes.route_reel.advance(0.2)
	_check(RUN_SAVE.save_block_reason(_duel) == "转轮旋转中无法保存" and not _duel.hud.open_esc_menu(),
		"RR4 旋转中禁止 ESC/手动保存并提示")
	# 模拟旋转中异常强退：盘上仍是待机态存档
	_check(RUN_SAVE.load_run(_duel), "RR4 旋转中强退读档成功")
	await _frames(3)
	_check(_duel.run_nodes.route_reel.state == "idle"
		and JSON.stringify(_duel.run_nodes.route_reel.cells) == JSON.stringify(frozen_cells)
		and is_equal_approx(float(_duel.run_nodes.route_reel.initial_phase), frozen_phase),
		"RR4 异常强退读档回同一冻结条带待机态与 initial_phase")
	# 正常 spin → advance → stop：当帧落盘后立即读档应直接恢复锁定结果并进入同一敌人
	_duel.node_reel_spin()
	_duel.run_nodes.route_reel.advance(0.8)
	var locked: Dictionary = _duel.node_reel_stop()
	_check(not locked.is_empty() and _duel.run_nodes.route_reel.state == "absorbing", "RR4 停轮当帧锁定且处于吸附态")
	_check(RUN_SAVE.save_block_reason(_duel) != "" and not _duel.hud.open_esc_menu(),
		"RR4 absorbing 吸附期同样禁止手动保存与 ESC 菜单")
	var f := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.READ)
	var raw := f.get_as_text()
	f.close()
	_check(raw.contains("\"stopped_index\":") and raw.contains("\"chosen\":"), "RR4 吸附前存档已写入 stopped_index/chosen")
	_check(RUN_SAVE.load_run(_duel), "RR4 停轮后强退读档成功")
	await _frames(3)
	_check(_duel.current_room != null and String(_duel.current_room.resource_path) == String(locked.get("room_path", ""))
		and not _duel.in_interroom and String(_duel.run_nodes.route_reel.state) == "stopped",
		"RR4 读档直接恢复同一锁定敌人战斗，不重转（%s）" % (String(_duel.current_room.resource_path) if _duel.current_room else ""))
	# 普通战胜利推进后才写 used_normals
	var won_path := String(_duel.current_room.resource_path)
	_duel.enemy_hp = 0
	_duel.game_state = DuelController.FlowState.PLAYING
	await _duel.turn_flow._settle_kill_async("ROUTEREEL 强制击杀")
	await _frames(3)
	_duel._on_reward_skip_pressed()
	await _frames(4)
	_check(_duel.run_nodes.used_normals.has(won_path) and int(_duel.run_nodes.index) == 2,
		"RR4 普通战胜利结算推进后写 used_normals 并到节点 2")

	# ---- 5. UI 格面纯净与窗口尺寸 ----
	await _frames(2)
	_check(int(_duel.run_nodes.index) == 2 and _duel.hud.route_reel_visible(),
		"RR5 节点 1 战后推进到节点 2 敌人转轮展示")
	var view = _duel.hud.route_reel_panel
	_check(view != null and view.position.x >= 0 and view.position.x + view.size.x <= 480
		and view.position.y + view.size.y <= 250, "RR5 RouteReelView 面板位于 480×270 内框内")
	_check(String(view.title_lbl.text) == "敌人转轮"
		and (view._slots[0]["icon"] as TextureRect).texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST,
		"RR6 标题无开发注释且图标 TEXTURE_FILTER_NEAREST")
	# 任务6：待机态 F8 切 readable 后开转实时同步 preset
	_duel.readability.apply_preset("readable")
	_check(_duel.node_reel_spin() and String(_duel.run_nodes.route_reel.preset) == "readable"
		and is_equal_approx(float(_duel.run_nodes.route_reel.speed_at(10.0)), 6.8),
		"RR6 待机态切 readable 后 node_reel_spin 同步 preset 与峰值")
	_duel.readability.apply_preset("control")
	# v2 旧档判过期清理、保留 meta
	var meta_before: Dictionary = _duel.meta.duplicate(true)
	var f2 := FileAccess.open(RUN_SAVE.SAVE_PATH, FileAccess.WRITE)
	f2.store_string(JSON.stringify({"save_version": 2, "run_seed": SEED}))
	f2.close()
	_check(not RUN_SAVE.load_run(_duel) and not RUN_SAVE.has_save()
		and JSON.stringify(_duel.meta) == JSON.stringify(meta_before),
		"RR5 v2 旧档判过期清理且大厅 meta 不变")
